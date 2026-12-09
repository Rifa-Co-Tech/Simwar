import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/storage_scope.dart';

/// Helper mapping nama kategori <-> id_kategori di Supabase
int _kategoriToId(String kategori) {
  final k = kategori.toLowerCase();
  if (k.contains('rokok')) return 2;
  if (k.contains('minum')) return 3;
  if (k.contains('kosmetik') ||
      k.contains('rawat') ||
      k.contains('skincare') ||
      k.contains('mandi')) {
    return 4;
  }
  return 1; // Sembako / Makanan / Lainnya
}

String _idToKategori(dynamic idKategori) {
  final id = int.tryParse(idKategori.toString()) ?? 1;
  switch (id) {
    case 1:
      return 'Sembako';
    case 2:
      return 'Rokok';
    case 3:
      return 'Minuman';
    case 4:
      return 'Kosmetik & Perawatan';
    default:
      return 'Sembako';
  }
}

DateTime? _parseNullableDate(dynamic raw) {
  if (raw == null) return null;
  final s = raw.toString().trim();
  if (s.isEmpty || s.toLowerCase() == 'null') return null;
  return DateTime.tryParse(s);
}

/// SIMWAR — Model Data Barang & Stok Warung (Mendukung Multi-Batch Kedaluwarsa FEFO)
class BarangModel {
  String id;
  String nama;
  String barcode;
  String kategori; // 'Makanan', 'Minuman', 'Sembako', 'Rokok', 'Alat mandi', 'Skincare', 'Lainnya'
  int hargaBeli;
  int hargaJual;
  int stok;
  int batasMin;
  String satuan;
  DateTime? tglKedaluwarsa;
  bool isTitipan;
  String? namaPemasok;
  String? fotoPath;

  BarangModel({
    required this.id,
    required this.nama,
    required this.barcode,
    required this.kategori,
    required this.hargaBeli,
    required this.hargaJual,
    required this.stok,
    this.batasMin = 10,
    this.satuan = 'pcs',
    this.tglKedaluwarsa,
    this.isTitipan = false,
    this.namaPemasok,
    this.fotoPath,
  });

  factory BarangModel.fromMap(Map<String, dynamic> map) {
    // Kategori: bisa dari string langsung atau id_kategori dari Supabase
    String kat = 'Sembako';
    if (map['kategori'] != null && map['kategori'].toString().isNotEmpty) {
      kat = map['kategori'].toString();
    } else if (map['id_kategori'] != null) {
      kat = _idToKategori(map['id_kategori']);
    }

    final parsedExp = _parseNullableDate(
      map['tgl_kedaluwarsa'] ??
          map['tanggal_kedaluwarsa'] ??
          map['tglKedaluwarsa'],
    );

    final parsedBatasMin = (map['batas_min'] as num?)?.toInt() ??
        (map['stok_minimum'] as num?)?.toInt() ??
        (map['batasMin'] as num?)?.toInt() ??
        10;

    return BarangModel(
      id: (map['id_barang'] ?? map['id'] ?? '').toString(),
      nama: (map['nama_barang'] ?? map['nama'] ?? '').toString(),
      barcode: (map['barcode'] ?? '').toString(),
      kategori: kat,
      hargaBeli: (map['harga_beli'] as num?)?.toInt() ??
          (map['hargaBeli'] as num?)?.toInt() ??
          0,
      hargaJual: (map['harga_jual'] as num?)?.toInt() ??
          (map['hargaJual'] as num?)?.toInt() ??
          0,
      stok: (map['stok'] as num?)?.toInt() ?? 0,
      batasMin: parsedBatasMin,
      satuan: (map['satuan'] ?? 'pcs').toString(),
      isTitipan: map['is_titipan'] == true || map['isTitipan'] == true,
      tglKedaluwarsa: parsedExp,
      namaPemasok:
          map['nama_pemasok']?.toString() ?? map['namaPemasok']?.toString(),
      fotoPath: map['foto_data']?.toString() ??
          map['foto_path']?.toString() ??
          map['fotoPath']?.toString(),
    );
  }

  Map<String, dynamic> toMap() {
    final expIso = tglKedaluwarsa != null
        ? '${tglKedaluwarsa!.year.toString().padLeft(4, '0')}-${tglKedaluwarsa!.month.toString().padLeft(2, '0')}-${tglKedaluwarsa!.day.toString().padLeft(2, '0')}'
        : null;
    return {
      'id': id,
      'id_barang': id,
      'nama': nama,
      'nama_barang': nama,
      'barcode': barcode,
      'kategori': kategori,
      'harga_beli': hargaBeli,
      'harga_jual': hargaJual,
      'stok': stok,
      'batas_min': batasMin,
      'stok_minimum': batasMin,
      'satuan': satuan,
      'is_titipan': isTitipan,
      'tgl_kedaluwarsa': expIso,
      if (expIso != null) 'tanggal_kedaluwarsa': expIso,
      if (namaPemasok != null) 'nama_pemasok': namaPemasok,
      if (fotoPath != null) 'foto_path': fotoPath,
    };
  }

  Map<String, dynamic> toCloudRow(String ownerPhone) {
    final expIso = tglKedaluwarsa != null
        ? '${tglKedaluwarsa!.year.toString().padLeft(4, '0')}-${tglKedaluwarsa!.month.toString().padLeft(2, '0')}-${tglKedaluwarsa!.day.toString().padLeft(2, '0')}'
        : null;
    return {
      'id': id,
      'owner_phone': ownerPhone,
      'nama': nama,
      'barcode': barcode,
      'kategori': kategori,
      'harga_beli': hargaBeli,
      'harga_jual': hargaJual,
      'stok': stok,
      'batas_min': batasMin,
      'satuan': satuan,
      'tgl_kedaluwarsa': expIso,
      'is_titipan': isTitipan,
      'nama_pemasok': namaPemasok,
      'foto_data': fotoPath,
      'updated_at': DateTime.now().toIso8601String(),
    };
  }

  bool get isStokMenipis => stok <= batasMin;
  bool get isKritis => stok <= (batasMin / 3).ceil();

  int get sisaHariKedaluwarsa {
    if (tglKedaluwarsa == null) return 999;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final expDay = DateTime(
      tglKedaluwarsa!.year,
      tglKedaluwarsa!.month,
      tglKedaluwarsa!.day,
    );
    return expDay.difference(today).inDays;
  }

  bool get isHampirKedaluwarsa =>
      tglKedaluwarsa != null && sisaHariKedaluwarsa <= 30;
  bool get isLewatKedaluwarsa =>
      tglKedaluwarsa != null && sisaHariKedaluwarsa < 0;
}

/// Ringkasan 1 produk tergabung (mengelompokkan beberapa batch kedaluwarsa dari produk
/// yang sama menjadi 1 kartu produk, serta otomatis menunjuk batch prioritas FEFO terdekat).
class GrupProdukFEFO {
  final BarangModel batchPrioritas;
  final List<BarangModel> batches;
  final int totalStok;
  final int totalSisaTersedia;

  const GrupProdukFEFO({
    required this.batchPrioritas,
    required this.batches,
    required this.totalStok,
    required this.totalSisaTersedia,
  });

  int get jumlahBatch => batches.length;
  bool get isMultiBatch => batches.length > 1;
  String get nama => batchPrioritas.nama;
  String get barcode => batchPrioritas.barcode;
  String get kategori => batchPrioritas.kategori;
  int get hargaBeli => batchPrioritas.hargaBeli;
  int get hargaJual => batchPrioritas.hargaJual;
  int get batasMin => batchPrioritas.batasMin;
  String get satuan => batchPrioritas.satuan;
  bool get isTitipan => batchPrioritas.isTitipan;
  DateTime? get tglKedaluwarsaPrioritas => batchPrioritas.tglKedaluwarsa;
  bool get isStokMenipis => totalStok <= batasMin;

  String? get fotoPath {
    for (final b in batches) {
      if (b.fotoPath != null && b.fotoPath!.isNotEmpty) {
        return b.fotoPath;
      }
    }
    return batchPrioritas.fotoPath;
  }
}

/// Store katalog barang warung dengan dual-persistence (SharedPreferences Offline + Supabase Cloud)
class BarangStore {
  static final BarangStore instance = BarangStore._internal();
  factory BarangStore() => instance;
  BarangStore._internal();

  static String get _keyLocalBarang =>
      StorageScope.key('simwar_katalog_barang_v2');
  static String get _keyOwnedIds =>
      StorageScope.key('simwar_owned_barang_ids_v2');
  final List<BarangModel> _list = [];
  final Set<String> _ownedSupabaseIds = {};
  final Map<String, BarangModel> _pendingUpserts = {};
  final Set<String> _pendingDeletes = {};
  bool _isLocalLoaded = false;
  Future<void>? _loadFuture;
  Future<bool>? _syncFuture;

  static String expKey(DateTime? d) {
    if (d == null) return '';
    return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  static String productGroupKey(BarangModel b) {
    return '${b.nama.trim().toLowerCase()}|${b.barcode.trim().toLowerCase()}|${b.isTitipan}';
  }

  Future<void> _upsertCloudBarang(BarangModel barang) async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return;
    try {
      await Supabase.instance.client
          .from('simwar_barang')
          .upsert(barang.toCloudRow(scope));
    } catch (e) {
      debugPrint('Sync simwar_barang upsert dilewati: $e');
    }
  }

  Future<void> _deleteCloudBarang(String id) async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return;
    try {
      await Supabase.instance.client
          .from('simwar_barang')
          .delete()
          .eq('id', id)
          .eq('owner_phone', scope);
    } catch (e) {
      debugPrint('Sync simwar_barang delete dilewati: $e');
    }
  }

  void resetInMemory() {
    _list.clear();
    _ownedSupabaseIds.clear();
    _pendingUpserts.clear();
    _pendingDeletes.clear();
    _isLocalLoaded = false;
    _loadFuture = null;
    _syncFuture = null;
  }

  List<BarangModel> _deduplicateItems(List<BarangModel> items) {
    final List<BarangModel> result = [];
    final Set<String> seenIds = {};
    final Map<String, BarangModel> seenClones = {};

    for (final b in items) {
      final cleanId = b.id.trim();
      if (cleanId.isNotEmpty && seenIds.contains(cleanId)) {
        final existing = result.firstWhere((x) => x.id.trim() == cleanId);
        if ((existing.fotoPath == null || existing.fotoPath!.isEmpty) &&
            b.fotoPath != null &&
            b.fotoPath!.isNotEmpty) {
          existing.fotoPath = b.fotoPath;
        }
        continue;
      }

      // Sertakan tanggal kedaluwarsa agar produk dengan barcode/nama sama namun beda
      // tanggal kedaluwarsa (multi-batch FEFO) tetap tersimpan terpisah.
      final cloneKey =
          '${b.nama.trim().toLowerCase()}|${b.barcode.trim().toLowerCase()}|${b.isTitipan}|${expKey(b.tglKedaluwarsa)}';
      if (seenClones.containsKey(cloneKey)) {
        final existing = seenClones[cloneKey]!;
        if ((existing.fotoPath == null || existing.fotoPath!.isEmpty) &&
            b.fotoPath != null &&
            b.fotoPath!.isNotEmpty) {
          existing.fotoPath = b.fotoPath;
        }
        if (int.tryParse(existing.id) == null &&
            int.tryParse(cleanId) != null) {
          existing.id = cleanId;
          seenIds.add(cleanId);
        }
        continue;
      }

      if (cleanId.isNotEmpty) {
        seenIds.add(cleanId);
      }
      seenClones[cloneKey] = b;
      result.add(b);
    }
    return result;
  }

  List<BarangModel> get semua => _list;

  /// Cari seluruh batch dari produk yang sama (nama, barcode, & status titipan sama)
  /// diurutkan secara FEFO (kedaluwarsa terdekat lebih dulu).
  List<BarangModel> cariSemuaBatchSejenis(BarangModel acuan) {
    final targetKey = productGroupKey(acuan);
    final batches =
        _list.where((b) => productGroupKey(b) == targetKey).toList();
    batches.sort((a, b) {
      final expA = a.tglKedaluwarsa;
      final expB = b.tglKedaluwarsa;
      if (expA != null && expB == null) return -1;
      if (expA == null && expB != null) return 1;
      if (expA != null && expB != null) {
        final cmp = expA.compareTo(expB);
        if (cmp != 0) return cmp;
      }
      return a.id.compareTo(b.id);
    });
    return batches;
  }

  /// Menghitung total stok gabungan lintas batch untuk produk yang sama.
  int totalStokSejenis(BarangModel acuan) {
    final targetKey = productGroupKey(acuan);
    return _list
        .where((b) => productGroupKey(b) == targetKey)
        .fold<int>(0, (sum, b) => sum + b.stok);
  }

  /// Daftar produk katalog yang sudah digabung per produk (1 produk = 1 entri walaupun
  /// memiliki 2+ tanggal kedaluwarsa), dengan `batchPrioritas` otomatis menunjuk
  /// batch yang paling dekat kedaluwarsa dan masih tersedia stoknya (FEFO).
  List<GrupProdukFEFO> daftarProdukTergabung({
    Map<String, int> qtyDiKeranjangById = const {},
  }) {
    final Map<String, List<BarangModel>> groups = {};
    for (final b in _list) {
      groups.putIfAbsent(productGroupKey(b), () => []).add(b);
    }

    int sisaTersedia(BarangModel b) {
      final sisa = b.stok - (qtyDiKeranjangById[b.id] ?? 0);
      return sisa > 0 ? sisa : 0;
    }

    int compareFefo(BarangModel a, BarangModel b) {
      final expA = a.tglKedaluwarsa;
      final expB = b.tglKedaluwarsa;
      if (expA != null && expB == null) return -1;
      if (expA == null && expB != null) return 1;
      if (expA != null && expB != null) {
        final cmp = expA.compareTo(expB);
        if (cmp != 0) return cmp;
      }
      return sisaTersedia(a).compareTo(sisaTersedia(b));
    }

    final List<GrupProdukFEFO> hasil = [];
    for (final rawBatches in groups.values) {
      final sortedBatches = List<BarangModel>.from(rawBatches)..sort(compareFefo);
      final available =
          sortedBatches.where((b) => sisaTersedia(b) > 0).toList();
      final prioritas =
          available.isNotEmpty ? available.first : sortedBatches.first;
      final totalStok =
          sortedBatches.fold<int>(0, (sum, item) => sum + item.stok);
      final totalSisa =
          sortedBatches.fold<int>(0, (sum, item) => sum + sisaTersedia(item));

      hasil.add(
        GrupProdukFEFO(
          batchPrioritas: prioritas,
          batches: sortedBatches,
          totalStok: totalStok,
          totalSisaTersedia: totalSisa,
        ),
      );
    }
    return hasil;
  }

  /// Daftar barang stok menipis (diagregasi per grup produk agar produk multi-batch
  /// tidak memicu peringatan palsu jika total stok seluruh batch masih aman,
  /// dan tidak duplikat di daftar Stok Menipis).
  List<BarangModel> get stokMenipis {
    final Map<String, List<BarangModel>> groups = {};
    for (final b in _list) {
      groups.putIfAbsent(productGroupKey(b), () => []).add(b);
    }

    final List<BarangModel> hasil = [];
    for (final batchList in groups.values) {
      if (batchList.length == 1) {
        final single = batchList.first;
        if (single.isStokMenipis) {
          hasil.add(single);
        }
      } else {
        final primary = batchList.first;
        final totalStok =
            batchList.fold<int>(0, (sum, item) => sum + item.stok);
        final batas = primary.batasMin;
        if (totalStok <= batas) {
          hasil.add(BarangModel(
            id: primary.id,
            nama: primary.nama,
            barcode: primary.barcode,
            kategori: primary.kategori,
            hargaBeli: primary.hargaBeli,
            hargaJual: primary.hargaJual,
            stok: totalStok,
            batasMin: batas,
            satuan: primary.satuan,
            tglKedaluwarsa: primary.tglKedaluwarsa,
            isTitipan: primary.isTitipan,
            namaPemasok: primary.namaPemasok,
            fotoPath: primary.fotoPath,
          ));
        }
      }
    }
    return hasil;
  }

  /// Seluruh batch yang mendekati atau sudah lewat kedaluwarsa (<= 30 hari), diurutkan FEFO.
  List<BarangModel> get hampirKedaluwarsa {
    final list = _list.where((b) => b.isHampirKedaluwarsa).toList();
    list.sort((a, b) => a.sisaHariKedaluwarsa.compareTo(b.sisaHariKedaluwarsa));
    return list;
  }

  /// Seluruh batch yang memiliki tanggal kedaluwarsa (baik lewat, <=30 hari, maupun >30 hari), diurutkan FEFO.
  List<BarangModel> get semuaBerKedaluwarsa {
    final list = _list.where((b) => b.tglKedaluwarsa != null).toList();
    list.sort((a, b) => a.sisaHariKedaluwarsa.compareTo(b.sisaHariKedaluwarsa));
    return list;
  }

  BarangModel? cariById(String id) {
    if (id.isEmpty) return null;
    try {
      return _list.firstWhere((b) => b.id == id);
    } catch (_) {
      return null;
    }
  }

  BarangModel? cari(String nama) {
    if (nama.isEmpty) return null;
    try {
      return _list.firstWhere(
        (b) => b.nama.trim().toLowerCase() == nama.trim().toLowerCase(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Pilih batch terbaik berdasarkan prioritas **FEFO (First Expired, First Out)**
  /// dan **stok paling sedikit duluan** saat ada beberapa produk/batch dengan barcode
  /// atau nama yang sama. Otomatis lanjut ke batch berikutnya jika batch prioritas
  /// sudah terambil penuh di keranjang (`qtyDiKeranjangById`).
  BarangModel? pilihBatchPrioritas({
    required String barcodeAtauNama,
    Map<String, int> qtyDiKeranjangById = const {},
  }) {
    final clean = barcodeAtauNama.trim();
    if (clean.isEmpty) return null;
    final lower = clean.toLowerCase();

    List<BarangModel> matches = _list
        .where((b) => b.barcode.trim().isNotEmpty && b.barcode.trim() == clean)
        .toList();

    if (matches.isEmpty) {
      matches =
          _list.where((b) => b.nama.trim().toLowerCase() == lower).toList();
    }
    if (matches.isEmpty) return null;

    int sisaTersedia(BarangModel b) =>
        b.stok - (qtyDiKeranjangById[b.id] ?? 0);

    int compareBatch(BarangModel a, BarangModel b) {
      final expA = a.tglKedaluwarsa;
      final expB = b.tglKedaluwarsa;
      if (expA != null && expB == null) return -1;
      if (expA == null && expB != null) return 1;
      if (expA != null && expB != null) {
        final cmpExp = expA.compareTo(expB);
        if (cmpExp != 0) return cmpExp;
      }
      return sisaTersedia(a).compareTo(sisaTersedia(b));
    }

    final available = matches.where((b) => sisaTersedia(b) > 0).toList();
    if (available.isNotEmpty) {
      available.sort(compareBatch);
      return available.first;
    }

    matches.sort(compareBatch);
    return matches.first;
  }

  // ── 1. Local Storage Persistence (SharedPreferences) ──────────────────────
  Future<void> simpanKeLocalStorage() async {
    try {
      final deduped = _deduplicateItems(List<BarangModel>.from(_list));
      if (deduped.length != _list.length) {
        _list
          ..clear()
          ..addAll(deduped);
      }
      final prefs = await SharedPreferences.getInstance();
      final maps = _list.map((b) => b.toMap()).toList();
      final jsonStr = jsonEncode(maps);
      await prefs.setString(_keyLocalBarang, jsonStr);
      await prefs.setStringList(_keyOwnedIds, _ownedSupabaseIds.toList());
    } catch (e) {
      debugPrint('Gagal simpan barang ke SharedPreferences: $e');
    }
  }

  Future<void> muatDariLocalStorage() {
    if (_loadFuture != null) return _loadFuture!;
    final fut = _performMuatDariLocalStorage();
    _loadFuture = fut;
    return fut.whenComplete(() {
      if (_loadFuture == fut) _loadFuture = null;
    });
  }

  Future<void> _performMuatDariLocalStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final Set<String> loadedOwned = {};
      final ownedList = prefs.getStringList(_keyOwnedIds);
      if (ownedList != null) {
        loadedOwned.addAll(ownedList);
      }
      final List<BarangModel> rawLoaded = [];
      final jsonStr = prefs.getString(_keyLocalBarang);
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = jsonDecode(jsonStr);
        if (decoded is List) {
          for (var item in decoded) {
            if (item is Map) {
              final model =
                  BarangModel.fromMap(Map<String, dynamic>.from(item));
              rawLoaded.add(model);
              if (int.tryParse(model.id) != null) {
                loadedOwned.add(model.id);
              }
            }
          }
        }
      }

      final deduped = _deduplicateItems(rawLoaded);
      _ownedSupabaseIds
        ..clear()
        ..addAll(loadedOwned);
      _list
        ..clear()
        ..addAll(deduped);
      _isLocalLoaded = true;

      if (deduped.length != rawLoaded.length) {
        await simpanKeLocalStorage();
      }
    } catch (e) {
      debugPrint('Gagal muat barang dari SharedPreferences: $e');
    }
  }

  // ── 2. Operasi Data (Tambah, Ubah, Hapus, Kurang Stok) ─────────────────────
  void tambahBarang(BarangModel barang) {
    final newExp = expKey(barang.tglKedaluwarsa);
    final existingIdx = _list.indexWhere((b) =>
        (barang.id.isNotEmpty && b.id == barang.id) ||
        (b.nama.trim().toLowerCase() == barang.nama.trim().toLowerCase() &&
            b.barcode.trim().toLowerCase() ==
                barang.barcode.trim().toLowerCase() &&
            b.isTitipan == barang.isTitipan &&
            expKey(b.tglKedaluwarsa) == newExp));
    if (existingIdx != -1) {
      final oldId = _list[existingIdx].id;
      if (int.tryParse(oldId) != null && int.tryParse(barang.id) == null) {
        barang.id = oldId;
      } else if (oldId.isNotEmpty && barang.id != oldId) {
        // Pertahankan ID existing jika batch (nama+barcode+exp) identik
        barang.id = oldId;
      }
      _list[existingIdx] = barang;
    } else {
      _list.insert(0, barang);
    }
    simpanKeLocalStorage();
  }

  Future<void> tambahBarangAsync(BarangModel barang) async {
    // Cek apakah sudah ada batch saudara untuk produk ini sebelum tambah
    final hasSiblingBatch = _list.any(
      (b) => b.id != barang.id && productGroupKey(b) == productGroupKey(barang),
    );

    // 1. Simpan lokal instan
    tambahBarang(barang);
    final initialId = barang.id;
    _pendingUpserts[initialId] = barang;

    try {
      // 2. Untuk batch pertama produk baru, sinkron juga ke tabel legacy `barang`
      //    (batch ke-2 dst cukup langsung disimpan sebagai batch mandiri di `simwar_barang`
      //    agar tidak tertahan constraint unique barcode di tabel legacy `barang`).
      if (!hasSiblingBatch && int.tryParse(barang.id) == null) {
        try {
          final client = Supabase.instance.client;
          final idKat = _kategoriToId(barang.kategori);

          final res = await client
              .from('barang')
              .insert({
                'id_kategori': idKat,
                'nama_barang': barang.nama,
                'barcode': barang.barcode.isNotEmpty ? barang.barcode : '',
                'harga_beli': barang.hargaBeli,
                'harga_jual': barang.hargaJual,
                'stok_minimum': barang.batasMin,
                'hari_peringatan': 30,
              })
              .select()
              .maybeSingle();

          if (res != null) {
            final rawId = res['id_barang'];
            final numId = rawId != null ? int.tryParse(rawId.toString()) : null;

            if (numId != null) {
              barang.id = numId.toString();
              _pendingUpserts[barang.id] = barang;
              _ownedSupabaseIds.add(barang.id);
              await simpanKeLocalStorage();

              final tglMasuk = DateTime.now().toIso8601String().split('T')[0];
              await client.from('kelompok_kedaluwarsa').insert({
                'id_barang': numId,
                'tanggal_masuk': tglMasuk,
                if (barang.tglKedaluwarsa != null)
                  'tanggal_kedaluwarsa':
                      barang.tglKedaluwarsa!.toIso8601String().split('T')[0],
                'jumlah_stok': barang.stok,
              });
            }
          }
        } catch (e) {
          debugPrint('Sync tabel legacy barang dilewati (simwar_barang tetap aktif): $e');
        }
      }

      // 3. Simpan ke tabel utama multi-tenant Full Online `simwar_barang`
      await _upsertCloudBarang(barang);
      if (initialId != barang.id) {
        await _deleteCloudBarang(initialId);
      }
    } finally {
      _pendingUpserts.remove(initialId);
      _pendingUpserts.remove(barang.id);
    }
  }

  void ubahBarang(BarangModel barang) {
    int idx = barang.id.isNotEmpty
        ? _list.indexWhere((b) => b.id == barang.id)
        : -1;
    if (idx == -1) {
      idx = _list.indexWhere(
        (b) => b.nama.trim().toLowerCase() == barang.nama.trim().toLowerCase(),
      );
    }
    if (idx != -1) {
      _list[idx] = barang;
    }
    simpanKeLocalStorage();
  }

  Future<void> ubahBarangAsync(BarangModel barang) async {
    ubahBarang(barang);
    _pendingUpserts[barang.id] = barang;

    try {
      // 1. Utamakan update instan ke tabel utama Full Online `simwar_barang`
      await _upsertCloudBarang(barang);

      // 2. Sinkron best-effort ke tabel legacy `barang` & `kelompok_kedaluwarsa`
      try {
        final client = Supabase.instance.client;
        final numId = int.tryParse(barang.id);
        final idKat = _kategoriToId(barang.kategori);

        if (numId != null) {
          await client.from('barang').update({
            'id_kategori': idKat,
            'nama_barang': barang.nama,
            'barcode': barang.barcode.isNotEmpty ? barang.barcode : '',
            'harga_beli': barang.hargaBeli,
            'harga_jual': barang.hargaJual,
            'stok_minimum': barang.batasMin,
          }).eq('id_barang', numId);

          final expIso = barang.tglKedaluwarsa != null
              ? '${barang.tglKedaluwarsa!.year.toString().padLeft(4, '0')}-${barang.tglKedaluwarsa!.month.toString().padLeft(2, '0')}-${barang.tglKedaluwarsa!.day.toString().padLeft(2, '0')}'
              : null;
          final batches = await client
              .from('kelompok_kedaluwarsa')
              .select()
              .eq('id_barang', numId);
          if (batches.isNotEmpty) {
            final firstBatchId = batches[0]['id_batch'];
            await client.from('kelompok_kedaluwarsa').update({
              'jumlah_stok': barang.stok,
              'tanggal_kedaluwarsa': expIso,
            }).eq('id_batch', firstBatchId);
          } else {
            final tglMasuk = DateTime.now().toIso8601String().split('T')[0];
            await client.from('kelompok_kedaluwarsa').insert({
              'id_barang': numId,
              'tanggal_masuk': tglMasuk,
              'tanggal_kedaluwarsa': expIso,
              'jumlah_stok': barang.stok,
            });
          }
        }
      } catch (e) {
        debugPrint('Sync ubah tabel legacy dilewati: $e');
      }
    } finally {
      _pendingUpserts.remove(barang.id);
    }
  }

  void hapusBarang(String id) {
    _list.removeWhere((b) => b.id == id);
    _ownedSupabaseIds.remove(id);
    simpanKeLocalStorage();
  }

  Future<void> hapusBarangAsync(String id) async {
    hapusBarang(id);
    _pendingDeletes.add(id);

    try {
      await _deleteCloudBarang(id);
      try {
        final client = Supabase.instance.client;
        final numId = int.tryParse(id);
        if (numId != null) {
          try {
            await client
                .from('kelompok_kedaluwarsa')
                .delete()
                .eq('id_barang', numId);
          } catch (_) {}
          await client.from('barang').delete().eq('id_barang', numId);
        }
      } catch (e) {
        debugPrint('Gagal hapus barang legacy di Supabase: $e');
      }
    } finally {
      _pendingDeletes.remove(id);
    }
  }

  void tambahStok(String id, String nama, int jumlah) {
    final target = cariById(id) ?? cari(nama);
    if (target != null && jumlah > 0) {
      target.stok += jumlah;
      simpanKeLocalStorage();
    }
  }

  Future<void> tambahStokAsync(String id, String nama, int jumlah) async {
    tambahStok(id, nama, jumlah);
    final targetAfter = cariById(id) ?? cari(nama);
    if (targetAfter != null) {
      _pendingUpserts[targetAfter.id] = targetAfter;
    }
    try {
      if (targetAfter != null) {
        await _upsertCloudBarang(targetAfter);
      }
      try {
        final client = Supabase.instance.client;
        final numId = int.tryParse(targetAfter?.id ?? id);
        if (numId != null && targetAfter != null) {
          final batches = await client
              .from('kelompok_kedaluwarsa')
              .select()
              .eq('id_barang', numId);
          if (batches.isNotEmpty) {
            final bId = batches[0]['id_batch'];
            final currentStok =
                (batches[0]['jumlah_stok'] as num?)?.toInt() ?? 0;
            await client
                .from('kelompok_kedaluwarsa')
                .update({'jumlah_stok': currentStok + jumlah})
                .eq('id_batch', bId);
          }
        }
      } catch (e) {
        debugPrint('Gagal kembalikan stok legacy di Supabase: $e');
      }
    } finally {
      if (targetAfter != null) {
        _pendingUpserts.remove(targetAfter.id);
      }
    }
  }

  void kurangiStok(String id, String nama, int jumlah) {
    int idx = id.isNotEmpty ? _list.indexWhere((b) => b.id == id) : -1;
    if (idx == -1) {
      idx = _list.indexWhere(
        (b) => b.nama.trim().toLowerCase() == nama.trim().toLowerCase(),
      );
    }
    if (idx != -1) {
      final b = _list[idx];
      b.stok = (b.stok - jumlah) >= 0 ? (b.stok - jumlah) : 0;
      simpanKeLocalStorage();
    }
  }

  Future<void> kurangiStokAsync(String id, String nama, int jumlah) async {
    kurangiStok(id, nama, jumlah);
    final targetAfter = cariById(id) ?? cari(nama);
    if (targetAfter != null) {
      _pendingUpserts[targetAfter.id] = targetAfter;
    }

    try {
      if (targetAfter != null) {
        await _upsertCloudBarang(targetAfter);
      }
      try {
        final client = Supabase.instance.client;
        final numId = int.tryParse(targetAfter?.id ?? id);
        if (numId != null) {
          final batches = await client
              .from('kelompok_kedaluwarsa')
              .select()
              .eq('id_barang', numId)
              .order('tanggal_kedaluwarsa', ascending: true);

          int sisaKurang = jumlah;
          for (var batch in batches) {
            if (sisaKurang <= 0) break;
            final bId = batch['id_batch'];
            final currentStok = (batch['jumlah_stok'] as num?)?.toInt() ?? 0;
            final potong = currentStok >= sisaKurang ? sisaKurang : currentStok;
            final newBatchStok = currentStok - potong;
            sisaKurang -= potong;
            await client
                .from('kelompok_kedaluwarsa')
                .update({'jumlah_stok': newBatchStok})
                .eq('id_batch', bId);
          }
        }
      } catch (e) {
        debugPrint('Gagal kurangi stok legacy di Supabase: $e');
      }
    } finally {
      if (targetAfter != null) {
        _pendingUpserts.remove(targetAfter.id);
      }
    }
  }

  // ── 3. Sinkronisasi Dua Arah dari Supabase Cloud (Multi-HP Full Online) ──
  Future<bool> sinkronkanDariSupabase() {
    if (_syncFuture != null) return _syncFuture!;
    final fut = _performSinkronkanDariSupabase();
    _syncFuture = fut;
    return fut.whenComplete(() {
      if (_syncFuture == fut) _syncFuture = null;
    });
  }

  Future<bool> _performSinkronkanDariSupabase() async {
    if (!_isLocalLoaded) {
      await muatDariLocalStorage();
    }

    final scope = StorageScope.activeScope;
    final client = Supabase.instance.client;

    // 2. Prioritas Utama: Tabel multi-tenant Full Online `simwar_barang` per owner_phone
    if (scope.isNotEmpty && scope != 'default') {
      try {
        final rows = await client
            .from('simwar_barang')
            .select()
            .eq('owner_phone', scope)
            .order('updated_at', ascending: false);

        if (rows.isNotEmpty || _pendingUpserts.isNotEmpty) {
          final List<BarangModel> cloudItems = [];
          // Utamakan mutasi lokal yang masih sedang berjalan (in-flight) agar tidak tertimpa SELECT lama
          for (final pending in _pendingUpserts.values) {
            if (!_pendingDeletes.contains(pending.id)) {
              cloudItems.add(pending);
            }
          }
          for (final row in rows) {
            final model = BarangModel.fromMap(Map<String, dynamic>.from(row));
            if (model.nama.isEmpty) continue;
            if (_pendingDeletes.contains(model.id)) continue;
            if (_pendingUpserts.containsKey(model.id)) continue;
            cloudItems.add(model);
            if (int.tryParse(model.id) != null) {
              _ownedSupabaseIds.add(model.id);
            }
          }
          final deduped = _deduplicateItems(cloudItems);
          _list
            ..clear()
            ..addAll(deduped);
          await simpanKeLocalStorage();
          return true;
        }

        // Cloud kosong tapi lokal ada barang -> unggah otomatis agar langsung Full Online
        if (_list.isNotEmpty) {
          final payload = _list.map((b) => b.toCloudRow(scope)).toList();
          await client.from('simwar_barang').upsert(payload);
        }
        return true;
      } catch (e) {
        debugPrint(
            'Tabel simwar_barang belum aktif, pakai fallback lokal/legacy: $e');
      }
    }

    // 3. Fallback Legacy (sebelum SQL Full Online dijalankan): hanya perbarui item milik lokal
    try {
      final resBarang = await client.from('barang').select();
      final resBatch = await client.from('kelompok_kedaluwarsa').select();

      final Map<int, int> stokMap = {};
      final Map<int, DateTime?> expiryMap = {};

      for (var b in resBatch) {
        final idB = (b['id_barang'] as num?)?.toInt();
        if (idB != null) {
          final jStok = (b['jumlah_stok'] as num?)?.toInt() ?? 0;
          stokMap[idB] = (stokMap[idB] ?? 0) + jStok;

          if (b['tanggal_kedaluwarsa'] != null) {
            final dt = DateTime.tryParse(b['tanggal_kedaluwarsa'].toString());
            if (dt != null) {
              final existing = expiryMap[idB];
              if (existing == null || dt.isBefore(existing)) {
                expiryMap[idB] = dt;
              }
            }
          }
        }
      }

      if (resBarang.isNotEmpty) {
        for (var row in resBarang) {
          final numId = (row['id_barang'] as num?)?.toInt();
          final strId = numId?.toString() ?? (row['id'] ?? '').toString();
          final nama = (row['nama_barang'] ?? row['nama'] ?? '').toString();
          if (nama.isEmpty) continue;

          final isOwnedLocally = strId.isNotEmpty &&
              (_ownedSupabaseIds.contains(strId) ||
                  _list.any((b) => b.id == strId));
          if (!isOwnedLocally) continue;

          final kat = _idToKategori(row['id_kategori']);
          final beli = (row['harga_beli'] as num?)?.toInt() ?? 0;
          final jual = (row['harga_jual'] as num?)?.toInt() ?? 0;
          final batasMin = (row['stok_minimum'] as num?)?.toInt() ?? 10;
          final barcode = (row['barcode'] ?? '').toString();

          final int calculatedStok = numId != null ? (stokMap[numId] ?? 0) : 0;
          final DateTime? calculatedExp =
              numId != null ? expiryMap[numId] : null;

          final idx = _list.indexWhere((b) => b.id == strId);

          if (idx != -1) {
            _list[idx].id = strId;
            _list[idx].nama = nama;
            if (barcode.isNotEmpty) _list[idx].barcode = barcode;
            final remoteKatId =
                int.tryParse(row['id_kategori'].toString()) ?? 1;
            if (_kategoriToId(_list[idx].kategori) != remoteKatId) {
              _list[idx].kategori = kat;
            }
            if (beli > 0) _list[idx].hargaBeli = beli;
            if (jual > 0) _list[idx].hargaJual = jual;
            _list[idx].batasMin = batasMin;
            if (stokMap.containsKey(numId)) {
              _list[idx].stok = calculatedStok;
            }
            if (calculatedExp != null) {
              _list[idx].tglKedaluwarsa = calculatedExp;
            }
          }
        }

        await simpanKeLocalStorage();
      }
    } catch (e) {
      debugPrint(
          'Gagal sinkron data barang dari Supabase (tetap pakai data lokal): $e');
    }
    return false;
  }
}
