import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/storage_scope.dart';
import 'barang_model.dart';

/// SIMWAR — Model Data Barang Masuk (Distributor & Titipan Warga)
/// Figma node: 2224:2 (Daftar Barang Masuk) & 2224:93 (Catat Barang Masuk)

enum JenisBarangMasuk { distributor, titipan }

enum StatusBayarPasokan { lunas, tempo, konsinyasi }

class BarangMasukItem {
  final String barangId;
  final String namaBarang;
  final int jumlah;
  final String satuan;
  final int hargaBeli;
  final int? hargaJual;
  final DateTime? tglKedaluwarsa;

  BarangMasukItem({
    required this.barangId,
    required this.namaBarang,
    required this.jumlah,
    this.satuan = 'pcs',
    required this.hargaBeli,
    this.hargaJual,
    this.tglKedaluwarsa,
  });

  int get subtotal => jumlah * hargaBeli;

  Map<String, dynamic> toMap() {
    return {
      'barang_id': barangId,
      'nama_barang': namaBarang,
      'jumlah': jumlah,
      'satuan': satuan,
      'harga_beli': hargaBeli,
      'harga_jual': hargaJual,
      if (tglKedaluwarsa != null)
        'tgl_kedaluwarsa': tglKedaluwarsa!.toIso8601String().split('T')[0],
    };
  }

  factory BarangMasukItem.fromMap(Map<String, dynamic> map) {
    final rawExp = map['tgl_kedaluwarsa'] ?? map['tanggal_kedaluwarsa'];
    return BarangMasukItem(
      barangId: (map['barang_id'] ?? '').toString(),
      namaBarang: (map['nama_barang'] ?? '').toString(),
      jumlah: (map['jumlah'] as num?)?.toInt() ?? 0,
      satuan: (map['satuan'] ?? 'pcs').toString(),
      hargaBeli: (map['harga_beli'] as num?)?.toInt() ?? 0,
      hargaJual: (map['harga_jual'] as num?)?.toInt(),
      tglKedaluwarsa: rawExp != null && rawExp.toString().trim().isNotEmpty
          ? DateTime.tryParse(rawExp.toString())
          : null,
    );
  }
}

class BarangMasukModel {
  final String id;
  final DateTime tanggal;
  final JenisBarangMasuk jenis;
  final String namaPemasok;
  final String? noFaktur;
  final List<BarangMasukItem> items;
  final int totalNilai;
  StatusBayarPasokan statusBayar;
  final DateTime? jatuhTempo;
  final String? catatan;
  final String dicatatOleh;

  int? sisaRetur;
  bool sudahDisetorKePenitip;

  BarangMasukModel({
    required this.id,
    required this.tanggal,
    required this.jenis,
    required this.namaPemasok,
    this.noFaktur,
    required this.items,
    required this.totalNilai,
    required this.statusBayar,
    this.jatuhTempo,
    this.catatan,
    this.dicatatOleh = 'Pemilik',
    this.sisaRetur = 0,
    this.sudahDisetorKePenitip = false,
  });

  bool get isDistributor => jenis == JenisBarangMasuk.distributor;
  bool get isTitipan => jenis == JenisBarangMasuk.titipan;

  int get totalItemCount => items.fold(0, (sum, i) => sum + i.jumlah);

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'tanggal': tanggal.toIso8601String(),
      'jenis': jenis.name,
      'nama_pemasok': namaPemasok,
      'no_faktur': noFaktur,
      'items': items.map((i) => i.toMap()).toList(),
      'total_nilai': totalNilai,
      'status_bayar': statusBayar.name,
      'jatuh_tempo': jatuhTempo?.toIso8601String(),
      'catatan': catatan,
      'dicatat_oleh': dicatatOleh,
      'sisa_retur': sisaRetur,
      'sudah_disetor': sudahDisetorKePenitip,
    };
  }

  factory BarangMasukModel.fromMap(Map<String, dynamic> map) {
    final rawItems = map['items'];
    final List<BarangMasukItem> parsedItems = [];
    if (rawItems is List) {
      for (var it in rawItems) {
        if (it is Map) {
          parsedItems
              .add(BarangMasukItem.fromMap(Map<String, dynamic>.from(it)));
        }
      }
    }

    final jenisStr = (map['jenis'] ?? 'distributor').toString();
    final jenisVal = jenisStr == 'titipan'
        ? JenisBarangMasuk.titipan
        : JenisBarangMasuk.distributor;

    final statusStr = (map['status_bayar'] ?? 'lunas').toString();
    StatusBayarPasokan statusVal = StatusBayarPasokan.lunas;
    if (statusStr == 'tempo') statusVal = StatusBayarPasokan.tempo;
    if (statusStr == 'konsinyasi') statusVal = StatusBayarPasokan.konsinyasi;

    return BarangMasukModel(
      id: (map['id'] ?? '').toString(),
      tanggal: DateTime.tryParse(map['tanggal']?.toString() ?? '') ??
          DateTime.now(),
      jenis: jenisVal,
      namaPemasok: (map['nama_pemasok'] ?? '').toString(),
      noFaktur: map['no_faktur']?.toString(),
      items: parsedItems,
      totalNilai: (map['total_nilai'] as num?)?.toInt() ?? 0,
      statusBayar: statusVal,
      jatuhTempo: map['jatuh_tempo'] != null
          ? DateTime.tryParse(map['jatuh_tempo'].toString())
          : null,
      catatan: map['catatan']?.toString(),
      dicatatOleh: (map['dicatat_oleh'] ?? 'Pemilik').toString(),
      sisaRetur: (map['sisa_retur'] as num?)?.toInt() ?? 0,
      sudahDisetorKePenitip: map['sudah_disetor'] == true,
    );
  }
}

/// Store transaksi barang masuk & pasokan dengan dual-persistence (SharedPreferences + Supabase Cloud)
class BarangMasukStore {
  static final BarangMasukStore instance = BarangMasukStore._internal();
  factory BarangMasukStore() => instance;
  BarangMasukStore._internal();

  static String get _keyLocal => StorageScope.key('simwar_barang_masuk_v2');
  final List<BarangMasukModel> _list = [];

  void resetInMemory() {
    _list.clear();
  }

  List<BarangMasukModel> get semua => List.unmodifiable(_list);

  List<BarangMasukModel> get distributorOnly =>
      _list.where((item) => item.isDistributor).toList();

  List<BarangMasukModel> get titipanOnly =>
      _list.where((item) => item.isTitipan).toList();

  int get totalNilaiBulanIni {
    final now = DateTime.now();
    return _list
        .where((item) =>
            item.tanggal.year == now.year && item.tanggal.month == now.month)
        .fold(0, (sum, item) => sum + item.totalNilai);
  }

  int get titipanAktifCount => _list
      .where((item) => item.isTitipan && !item.sudahDisetorKePenitip)
      .length;

  int get fakturTempoCount =>
      _list.where((item) => item.statusBayar == StatusBayarPasokan.tempo).length;

  Future<void> simpanKeLocalStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_list.map((b) => b.toMap()).toList());
      await prefs.setString(_keyLocal, encoded);
    } catch (e) {
      debugPrint('Gagal simpan barang masuk ke SharedPreferences: $e');
    }
  }

  Future<void> muatDariLocalStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyLocal);
      final List<BarangMasukModel> loaded = [];
      final Set<String> seen = {};
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = jsonDecode(jsonStr);
        if (decoded is List) {
          for (var item in decoded) {
            if (item is Map) {
              final model =
                  BarangMasukModel.fromMap(Map<String, dynamic>.from(item));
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
      debugPrint('Gagal muat barang masuk dari SharedPreferences: $e');
    }
  }

  Map<String, dynamic> _toCloudRow(BarangMasukModel m, String scope) {
    return {
      ...m.toMap(),
      'owner_phone': scope,
      'updated_at': DateTime.now().toIso8601String(),
    };
  }

  Future<void> _upsertCloud(BarangMasukModel m) async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return;
    try {
      await Supabase.instance.client
          .from('simwar_barang_masuk')
          .upsert(_toCloudRow(m, scope));
    } catch (e) {
      debugPrint('Sync barang masuk ke cloud dilewati: $e');
    }
  }

  Future<bool> sinkronkanDariCloud() async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return false;
    try {
      final rows = await Supabase.instance.client
          .from('simwar_barang_masuk')
          .select()
          .eq('owner_phone', scope)
          .order('tanggal', ascending: false);

      if (rows.isNotEmpty) {
        final List<BarangMasukModel> cloudList = [];
        final Set<String> seen = {};
        for (final row in rows) {
          final m = BarangMasukModel.fromMap(Map<String, dynamic>.from(row));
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
        final payload = _list.map((m) => _toCloudRow(m, scope)).toList();
        await Supabase.instance.client
            .from('simwar_barang_masuk')
            .upsert(payload);
      }
      return true;
    } catch (e) {
      debugPrint('Cloud simwar_barang_masuk belum aktif/offline: $e');
      return false;
    }
  }

  void tambahBarangMasuk(BarangMasukModel model) {
    _list.removeWhere((b) => b.id == model.id);
    _list.insert(0, model);
    simpanKeLocalStorage();
    _upsertCloud(model);

    // Otomatis update / sinkronisasi stok di BarangStore (mendukung multi-batch kedaluwarsa)
    int seq = 0;
    for (var item in model.items) {
      seq++;
      final matches = BarangStore.instance.semua.where((b) =>
          b.id == item.barangId ||
          (b.nama.trim().toLowerCase() ==
                  item.namaBarang.trim().toLowerCase() &&
              b.isTitipan == model.isTitipan)).toList();

      if (matches.isNotEmpty) {
        final acuan = matches.first;
        if (item.tglKedaluwarsa != null) {
          final incomingExpKey = BarangStore.expKey(item.tglKedaluwarsa);
          final sameExpIdx = matches.indexWhere(
            (b) => BarangStore.expKey(b.tglKedaluwarsa) == incomingExpKey,
          );
          if (sameExpIdx != -1) {
            final target = matches[sameExpIdx];
            target.stok += item.jumlah;
            if (item.hargaBeli > 0) target.hargaBeli = item.hargaBeli;
            if (item.hargaJual != null && item.hargaJual! > 0) {
              target.hargaJual = item.hargaJual!;
            }
            BarangStore.instance.ubahBarangAsync(target);
          } else if (matches.length == 1 &&
              acuan.tglKedaluwarsa == null &&
              acuan.stok <= 0) {
            acuan.stok = item.jumlah;
            acuan.tglKedaluwarsa = item.tglKedaluwarsa;
            if (item.hargaBeli > 0) acuan.hargaBeli = item.hargaBeli;
            if (item.hargaJual != null && item.hargaJual! > 0) {
              acuan.hargaJual = item.hargaJual!;
            }
            BarangStore.instance.ubahBarangAsync(acuan);
          } else {
            // Tanggal kedaluwarsa pasokan baru berbeda dari batch lama -> buat batch FEFO baru
            final newBatch = BarangModel(
              id: 'BM-BATCH-${DateTime.now().millisecondsSinceEpoch}-$seq',
              nama: acuan.nama,
              barcode: acuan.barcode,
              kategori: acuan.kategori,
              hargaBeli: item.hargaBeli > 0 ? item.hargaBeli : acuan.hargaBeli,
              hargaJual: (item.hargaJual != null && item.hargaJual! > 0)
                  ? item.hargaJual!
                  : acuan.hargaJual,
              stok: item.jumlah,
              batasMin: acuan.batasMin,
              satuan: item.satuan.isNotEmpty ? item.satuan : acuan.satuan,
              isTitipan: model.isTitipan,
              namaPemasok: model.namaPemasok,
              tglKedaluwarsa: item.tglKedaluwarsa,
              fotoPath: acuan.fotoPath,
            );
            BarangStore.instance.tambahBarangAsync(newBatch);
          }
        } else {
          acuan.stok += item.jumlah;
          BarangStore.instance.ubahBarangAsync(acuan);
        }
      } else {
        final newBarang = BarangModel(
          id: item.barangId.isNotEmpty
              ? item.barangId
              : 'BM-AUTO-${DateTime.now().millisecondsSinceEpoch}-$seq',
          nama: item.namaBarang,
          barcode: '',
          kategori: model.isTitipan ? 'Makanan' : 'Sembako',
          hargaBeli: item.hargaBeli,
          hargaJual: item.hargaJual ?? (item.hargaBeli * 1.2).toInt(),
          stok: item.jumlah,
          batasMin: 5,
          satuan: item.satuan,
          isTitipan: model.isTitipan,
          namaPemasok: model.namaPemasok,
          tglKedaluwarsa: item.tglKedaluwarsa ??
              (model.isTitipan
                  ? DateTime.now().add(const Duration(days: 2))
                  : null),
        );
        BarangStore.instance.tambahBarangAsync(newBarang);
      }
    }
  }

  void selesaikanKonsinyasi(String id, int sisaRetur) {
    final idx = _list.indexWhere((item) => item.id == id);
    if (idx != -1) {
      _list[idx].sisaRetur = sisaRetur;
      _list[idx].sudahDisetorKePenitip = true;
      _list[idx].statusBayar = StatusBayarPasokan.lunas;
      simpanKeLocalStorage();
      _upsertCloud(_list[idx]);
    }
  }

  void tandaiFakturLunas(String id) {
    final idx = _list.indexWhere((item) => item.id == id);
    if (idx != -1) {
      _list[idx].statusBayar = StatusBayarPasokan.lunas;
      simpanKeLocalStorage();
      _upsertCloud(_list[idx]);
    }
  }
}
