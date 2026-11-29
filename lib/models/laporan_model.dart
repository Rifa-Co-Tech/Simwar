import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/storage_scope.dart';

/// SIMWAR — Model Data Laporan & Kotak Masuk (Full Online Multi-HP + Cache Lokal)
class LaporanModel {
  final String id;
  final String judul;
  final String pengirim;
  final String peranPengirim;
  final String waktu;
  final String pesan;
  final String? namaBarang;
  final int? sisaStok;
  String status; // 'Baru', 'Terkirim', 'Dibalas', 'Selesai'
  final List<String> lampiran;
  final List<String> balasan;
  final DateTime createdAt;

  LaporanModel({
    required this.id,
    required this.judul,
    required this.pengirim,
    this.peranPengirim = 'Penjaga',
    required this.waktu,
    required this.pesan,
    this.namaBarang,
    this.sisaStok,
    this.status = 'Baru',
    List<String>? lampiran,
    List<String>? balasan,
    DateTime? createdAt,
  })  : lampiran = lampiran ?? const [],
        balasan = balasan ?? [],
        createdAt = createdAt ?? DateTime.now();

  bool get isBaru =>
      status.toLowerCase() == 'baru' || status.toLowerCase() == 'terkirim';
  bool get isSelesai => status.toLowerCase() == 'selesai';
  bool get isDibalas => status.toLowerCase() == 'dibalas';

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'judul': judul,
      'pengirim': pengirim,
      'peran_pengirim': peranPengirim,
      'waktu': waktu,
      'pesan': pesan,
      'nama_barang': namaBarang,
      'sisa_stok': sisaStok,
      'status': status,
      'lampiran': lampiran,
      'balasan': balasan,
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory LaporanModel.fromMap(Map<String, dynamic> map) {
    return LaporanModel(
      id: (map['id'] ?? '').toString(),
      judul: (map['judul'] ?? '').toString(),
      pengirim: (map['pengirim'] ?? '').toString(),
      peranPengirim: (map['peran_pengirim'] ?? 'Penjaga').toString(),
      waktu: (map['waktu'] ?? '').toString(),
      pesan: (map['pesan'] ?? '').toString(),
      namaBarang: map['nama_barang']?.toString(),
      sisaStok: (map['sisa_stok'] as num?)?.toInt(),
      status: (map['status'] ?? 'Baru').toString(),
      lampiran: (map['lampiran'] is List)
          ? List<String>.from((map['lampiran'] as List).map((e) => e.toString()))
          : [],
      balasan: (map['balasan'] is List)
          ? List<String>.from((map['balasan'] as List).map((e) => e.toString()))
          : [],
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())
          : null,
    );
  }
}

/// Store laporan dengan dual-persistence (SharedPreferences + Supabase Cloud Realtime)
class LaporanStore {
  static final LaporanStore instance = LaporanStore._internal();
  factory LaporanStore() => instance;
  LaporanStore._internal();

  static String get _keyLocal => StorageScope.key('simwar_laporan_v2');
  final List<LaporanModel> _list = [];

  void resetInMemory() {
    _list.clear();
  }

  List<LaporanModel> get semua => List.unmodifiable(_list);

  List<LaporanModel> get baru => _list.where((l) => l.isBaru).toList();

  int get jumlahBaru => baru.length;

  List<LaporanModel> get selesai => _list.where((l) => l.isSelesai).toList();

  LaporanModel? cariById(String id) {
    if (id.isEmpty) return null;
    try {
      return _list.firstWhere((l) => l.id == id);
    } catch (_) {
      return null;
    }
  }

  Future<void> simpanKeLocalStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_list.map((l) => l.toMap()).toList());
      await prefs.setString(_keyLocal, encoded);
    } catch (e) {
      debugPrint('Gagal simpan laporan ke SharedPreferences: $e');
    }
  }

  Future<void> muatDariLocalStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyLocal);
      final List<LaporanModel> loaded = [];
      final Set<String> seenIds = {};
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = jsonDecode(jsonStr);
        if (decoded is List) {
          for (var item in decoded) {
            if (item is Map) {
              final model =
                  LaporanModel.fromMap(Map<String, dynamic>.from(item));
              if (model.id.isNotEmpty && seenIds.contains(model.id)) continue;
              if (model.id.isNotEmpty) seenIds.add(model.id);
              loaded.add(model);
            }
          }
        }
      }
      _list
        ..clear()
        ..addAll(loaded);
    } catch (e) {
      debugPrint('Gagal muat laporan dari SharedPreferences: $e');
    }
  }

  Map<String, dynamic> _toCloudRow(LaporanModel l, String scope) {
    return {
      ...l.toMap(),
      'owner_phone': scope,
      'updated_at': DateTime.now().toIso8601String(),
    };
  }

  Future<void> _upsertCloud(LaporanModel laporan) async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return;
    try {
      await Supabase.instance.client
          .from('simwar_laporan')
          .upsert(_toCloudRow(laporan, scope));
    } catch (e) {
      debugPrint('Sync laporan ke cloud dilewati: $e');
    }
  }

  Future<bool> sinkronkanDariCloud() async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return false;
    try {
      final rows = await Supabase.instance.client
          .from('simwar_laporan')
          .select()
          .eq('owner_phone', scope)
          .order('created_at', ascending: false);

      if (rows.isNotEmpty) {
        final List<LaporanModel> cloudList = [];
        final Set<String> seen = {};
        for (final row in rows) {
          final m = LaporanModel.fromMap(Map<String, dynamic>.from(row));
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
        final payload = _list.map((l) => _toCloudRow(l, scope)).toList();
        await Supabase.instance.client.from('simwar_laporan').upsert(payload);
      }
      return true;
    } catch (e) {
      debugPrint('Cloud simwar_laporan belum aktif/offline: $e');
      return false;
    }
  }

  void tambahLaporan(LaporanModel laporan) {
    _list.removeWhere((l) => l.id == laporan.id);
    _list.insert(0, laporan);
    simpanKeLocalStorage();
    _upsertCloud(laporan);
  }

  void balasLaporan(String id, String teksBalasan) {
    final idx = _list.indexWhere((l) => l.id == id);
    if (idx != -1) {
      _list[idx].balasan.add(teksBalasan);
      _list[idx].status = 'Dibalas';
      simpanKeLocalStorage();
      _upsertCloud(_list[idx]);
    }
  }

  void tandaiSelesai(String id) {
    final idx = _list.indexWhere((l) => l.id == id);
    if (idx != -1) {
      _list[idx].status = 'Selesai';
      simpanKeLocalStorage();
      _upsertCloud(_list[idx]);
    }
  }
}
