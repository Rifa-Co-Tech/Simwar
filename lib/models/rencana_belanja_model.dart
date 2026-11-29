import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/storage_scope.dart';
import 'barang_masuk_model.dart';
import 'barang_model.dart';

/// SIMWAR — Model Data Rencana Belanja Warung (Restock Planner)
/// Figma node: 2010:698

class ItemBelanja {
  final String id;
  final String? barangId;
  String nama;
  int jumlah;
  String satuan;
  int estimasiHarga;
  String tokoTujuan;
  bool isSudahDibeli;
  String alasan;

  ItemBelanja({
    required this.id,
    this.barangId,
    required this.nama,
    required this.jumlah,
    this.satuan = 'pcs',
    required this.estimasiHarga,
    this.tokoTujuan = 'Grosir Berkah',
    this.isSudahDibeli = false,
    this.alasan = 'Stok Menipis',
  });

  int get subtotal => jumlah * estimasiHarga;

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'barang_id': barangId,
      'nama': nama,
      'jumlah': jumlah,
      'satuan': satuan,
      'estimasi_harga': estimasiHarga,
      'toko_tujuan': tokoTujuan,
      'is_sudah_dibeli': isSudahDibeli,
      'alasan': alasan,
    };
  }

  factory ItemBelanja.fromMap(Map<String, dynamic> map) {
    return ItemBelanja(
      id: (map['id'] ?? '').toString(),
      barangId: map['barang_id']?.toString(),
      nama: (map['nama'] ?? '').toString(),
      jumlah: (map['jumlah'] as num?)?.toInt() ?? 1,
      satuan: (map['satuan'] ?? 'pcs').toString(),
      estimasiHarga: (map['estimasi_harga'] as num?)?.toInt() ?? 0,
      tokoTujuan: (map['toko_tujuan'] ?? 'Grosir Berkah').toString(),
      isSudahDibeli: map['is_sudah_dibeli'] == true,
      alasan: (map['alasan'] ?? 'Manual').toString(),
    );
  }
}

class RencanaBelanjaStore {
  static final RencanaBelanjaStore instance = RencanaBelanjaStore._internal();
  factory RencanaBelanjaStore() => instance;
  RencanaBelanjaStore._internal();

  static String get _keyLocal => StorageScope.key('simwar_rencana_belanja_v2');
  final List<ItemBelanja> _list = [];

  void resetInMemory() {
    _list.clear();
  }

  List<ItemBelanja> get semua => List.unmodifiable(_list);

  List<ItemBelanja> get perluDibeli =>
      _list.where((i) => !i.isSudahDibeli).toList();

  List<ItemBelanja> get sudahDibeli =>
      _list.where((i) => i.isSudahDibeli).toList();

  int get totalEstimasiAnggaran =>
      _list.fold(0, (sum, i) => sum + i.subtotal);

  int get totalAnggaranPerluDibeli =>
      perluDibeli.fold(0, (sum, i) => sum + i.subtotal);

  int get totalSudahDibelanjakan =>
      sudahDibeli.fold(0, (sum, i) => sum + i.subtotal);

  Future<void> simpanKeLocalStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_list.map((i) => i.toMap()).toList());
      await prefs.setString(_keyLocal, encoded);
    } catch (e) {
      debugPrint('Gagal simpan rencana belanja ke SharedPreferences: $e');
    }
  }

  Future<void> muatDariLocalStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyLocal);
      final List<ItemBelanja> loaded = [];
      final Set<String> seen = {};
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = jsonDecode(jsonStr);
        if (decoded is List) {
          for (var item in decoded) {
            if (item is Map) {
              final model =
                  ItemBelanja.fromMap(Map<String, dynamic>.from(item));
              if (model.id.isNotEmpty && seen.contains(model.id)) continue;
              if (model.id.isNotEmpty) seen.add(model.id);
              loaded.add(model);
            }
          }
        }
      }
      _list
        ..clear()
        ..addAll(loaded);
    } catch (e) {
      debugPrint('Gagal muat rencana belanja dari SharedPreferences: $e');
    }
  }

  Map<String, dynamic> _toCloudRow(ItemBelanja i, String scope) {
    return {
      ...i.toMap(),
      'owner_phone': scope,
      'updated_at': DateTime.now().toIso8601String(),
    };
  }

  Future<void> _upsertCloud(ItemBelanja item) async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return;
    try {
      await Supabase.instance.client
          .from('simwar_rencana_belanja')
          .upsert(_toCloudRow(item, scope));
    } catch (e) {
      debugPrint('Sync rencana belanja ke cloud dilewati: $e');
    }
  }

  Future<void> _deleteCloud(String id) async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return;
    try {
      await Supabase.instance.client
          .from('simwar_rencana_belanja')
          .delete()
          .eq('id', id)
          .eq('owner_phone', scope);
    } catch (e) {
      debugPrint('Hapus rencana belanja di cloud dilewati: $e');
    }
  }

  Future<bool> sinkronkanDariCloud() async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return false;
    try {
      final rows = await Supabase.instance.client
          .from('simwar_rencana_belanja')
          .select()
          .eq('owner_phone', scope)
          .order('updated_at', ascending: false);

      if (rows.isNotEmpty) {
        final List<ItemBelanja> cloudList = [];
        final Set<String> seen = {};
        for (final row in rows) {
          final m = ItemBelanja.fromMap(Map<String, dynamic>.from(row));
          if (m.id.isNotEmpty && seen.contains(m.id)) continue;
          if (m.id.isNotEmpty) seen.add(m.id);
          cloudList.add(m);
        }
        _list
          ..clear()
          ..addAll(cloudList);
        await simpanKeLocalStorage();
        return true;
      }

      if (_list.isNotEmpty) {
        final payload = _list.map((i) => _toCloudRow(i, scope)).toList();
        await Supabase.instance.client
            .from('simwar_rencana_belanja')
            .upsert(payload);
      }
      return true;
    } catch (e) {
      debugPrint('Cloud simwar_rencana_belanja belum aktif/offline: $e');
      return false;
    }
  }

  void tambahItem(ItemBelanja item) {
    _list.removeWhere((i) => i.id == item.id);
    _list.insert(0, item);
    simpanKeLocalStorage();
    _upsertCloud(item);
  }

  void toggleStatus(String id) {
    final idx = _list.indexWhere((i) => i.id == id);
    if (idx != -1) {
      _list[idx].isSudahDibeli = !_list[idx].isSudahDibeli;
      simpanKeLocalStorage();
      _upsertCloud(_list[idx]);
    }
  }

  void hapusItem(String id) {
    _list.removeWhere((i) => i.id == id);
    simpanKeLocalStorage();
    _deleteCloud(id);
  }

  /// Sinkronisasi otomatis dari barang stok menipis
  void sinkronkanDariStokMenipis() {
    final menipis = BarangStore.instance.stokMenipis;
    final List<ItemBelanja> added = [];
    for (var b in menipis) {
      final exists = _list.any((item) =>
          item.barangId == b.id ||
          item.nama.trim().toLowerCase() == b.nama.trim().toLowerCase());
      if (!exists) {
        final itemBaru = ItemBelanja(
          id: 'rb-auto-${DateTime.now().millisecondsSinceEpoch}-${b.id}',
          barangId: b.id,
          nama: b.nama,
          jumlah: b.batasMin > 0 ? b.batasMin * 2 : 10,
          satuan: b.satuan,
          estimasiHarga: b.hargaBeli,
          tokoTujuan: b.namaPemasok ?? 'Grosir Berkah',
          isSudahDibeli: false,
          alasan: b.isKritis ? 'Stok Kritis' : 'Stok Menipis',
        );
        _list.add(itemBaru);
        added.add(itemBaru);
      }
    }
    simpanKeLocalStorage();
    for (final a in added) {
      _upsertCloud(a);
    }
  }

  /// Terapkan barang yang sudah dibeli menjadi BarangMasuk & update stok
  int selesaikanBelanjaDanUpdateStok(String dicatatOleh) {
    final itemsBeli = List<ItemBelanja>.from(sudahDibeli);
    if (itemsBeli.isEmpty) return 0;

    final masukItems = itemsBeli.map((ib) {
      return BarangMasukItem(
        barangId: ib.barangId ?? 'AUTO-${DateTime.now().millisecondsSinceEpoch}',
        namaBarang: ib.nama,
        jumlah: ib.jumlah,
        satuan: ib.satuan,
        hargaBeli: ib.estimasiHarga,
      );
    }).toList();

    final grandTotal = itemsBeli.fold(0, (sum, i) => sum + i.subtotal);

    final modelMasuk = BarangMasukModel(
      id: 'BM-BELANJA-${DateTime.now().millisecondsSinceEpoch % 10000}',
      tanggal: DateTime.now(),
      jenis: JenisBarangMasuk.distributor,
      namaPemasok: 'Kulakan Pasar & Grosir (Rencana Belanja)',
      items: masukItems,
      totalNilai: grandTotal,
      statusBayar: StatusBayarPasokan.lunas,
      catatan: 'Hasil belanja dari Rencana Belanja Warung',
      dicatatOleh: dicatatOleh,
    );

    BarangMasukStore.instance.tambahBarangMasuk(modelMasuk);

    for (final ib in itemsBeli) {
      _deleteCloud(ib.id);
    }
    _list.removeWhere((i) => i.isSudahDibeli);
    simpanKeLocalStorage();

    return itemsBeli.length;
  }
}
