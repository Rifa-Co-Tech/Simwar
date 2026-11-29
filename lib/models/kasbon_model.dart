import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/storage_scope.dart';
import '../utils/formatters.dart';

/// SIMWAR — Model Data Kasbon Warung
/// Figma node: 2055:2 (Daftar Pelanggan), 2055:110 (Detail Pelanggan), 2233:2 (Bayar Kasbon)
class RiwayatKasbonItem {
  final String id;
  final String judul;
  final String tanggal;
  final int nominal;
  final bool isBayar;

  RiwayatKasbonItem({
    required this.id,
    required this.judul,
    required this.tanggal,
    required this.nominal,
    required this.isBayar,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'judul': judul,
      'tanggal': tanggal,
      'nominal': nominal,
      'is_bayar': isBayar,
    };
  }

  factory RiwayatKasbonItem.fromMap(Map<String, dynamic> map) {
    return RiwayatKasbonItem(
      id: (map['id'] ?? '').toString(),
      judul: (map['judul'] ?? '').toString(),
      tanggal: (map['tanggal'] ?? '').toString(),
      nominal: (map['nominal'] as num?)?.toInt() ?? 0,
      isBayar: map['is_bayar'] == true,
    );
  }
}

class PelangganKasbonModel {
  final String id;
  final String nama;
  final String nomorHp;
  final String sejak;
  int totalUtang;
  final List<RiwayatKasbonItem> riwayat;

  PelangganKasbonModel({
    required this.id,
    required this.nama,
    required this.nomorHp,
    required this.sejak,
    required this.totalUtang,
    List<RiwayatKasbonItem>? riwayat,
  }) : riwayat = riwayat ?? [];

  int get jumlahTransaksi => riwayat.length;

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'nama': nama,
      'nomor_hp': nomorHp,
      'sejak': sejak,
      'total_utang': totalUtang,
      'riwayat': riwayat.map((r) => r.toMap()).toList(),
    };
  }

  factory PelangganKasbonModel.fromMap(Map<String, dynamic> map) {
    final rawRiwayat = map['riwayat'];
    final List<RiwayatKasbonItem> parsedRiwayat = [];
    if (rawRiwayat is List) {
      for (var r in rawRiwayat) {
        if (r is Map) {
          parsedRiwayat
              .add(RiwayatKasbonItem.fromMap(Map<String, dynamic>.from(r)));
        }
      }
    }

    return PelangganKasbonModel(
      id: (map['id'] ?? '').toString(),
      nama: (map['nama'] ?? '').toString(),
      nomorHp: (map['nomor_hp'] ?? '').toString(),
      sejak: (map['sejak'] ?? '').toString(),
      totalUtang: (map['total_utang'] as num?)?.toInt() ?? 0,
      riwayat: parsedRiwayat,
    );
  }
}

/// Store kasbon pelanggan warung dengan dual-persistence (SharedPreferences + Supabase Cloud)
class KasbonStore {
  static final KasbonStore instance = KasbonStore._internal();
  factory KasbonStore() => instance;
  KasbonStore._internal();

  static String get _keyLocal => StorageScope.key('simwar_kasbon_v2');
  final List<PelangganKasbonModel> _pelanggan = [];

  void resetInMemory() {
    _pelanggan.clear();
  }

  List<PelangganKasbonModel> get semua => _pelanggan;

  int get totalSemuaUtang =>
      _pelanggan.fold(0, (sum, p) => sum + p.totalUtang);

  Future<void> simpanKeLocalStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_pelanggan.map((p) => p.toMap()).toList());
      await prefs.setString(_keyLocal, encoded);
    } catch (e) {
      debugPrint('Gagal simpan kasbon ke SharedPreferences: $e');
    }
  }

  Future<void> muatDariLocalStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyLocal);
      final List<PelangganKasbonModel> loaded = [];
      final Set<String> seen = {};
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = jsonDecode(jsonStr);
        if (decoded is List) {
          for (var item in decoded) {
            if (item is Map) {
              final model =
                  PelangganKasbonModel.fromMap(Map<String, dynamic>.from(item));
              if (model.id.isNotEmpty && seen.contains(model.id)) continue;
              if (model.id.isNotEmpty) seen.add(model.id);
              loaded.add(model);
            }
          }
        }
      }
      _pelanggan
        ..clear()
        ..addAll(loaded);
    } catch (e) {
      debugPrint('Gagal muat kasbon dari SharedPreferences: $e');
    }
  }

  Map<String, dynamic> _toCloudRow(PelangganKasbonModel p, String scope) {
    return {
      'id': p.id,
      'owner_phone': scope,
      'nama': p.nama,
      'nomor_hp': p.nomorHp,
      'sejak': p.sejak,
      'total_utang': p.totalUtang,
      'riwayat': p.riwayat.map((r) => r.toMap()).toList(),
      'updated_at': DateTime.now().toIso8601String(),
    };
  }

  Future<void> _upsertCloud(PelangganKasbonModel p) async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return;
    try {
      await Supabase.instance.client
          .from('simwar_kasbon')
          .upsert(_toCloudRow(p, scope));
    } catch (e) {
      debugPrint('Sync kasbon ke cloud dilewati: $e');
    }
  }

  Future<bool> sinkronkanDariCloud() async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return false;
    try {
      final rows = await Supabase.instance.client
          .from('simwar_kasbon')
          .select()
          .eq('owner_phone', scope)
          .order('updated_at', ascending: false);

      if (rows.isNotEmpty) {
        final List<PelangganKasbonModel> cloudList = [];
        final Set<String> seen = {};
        for (final row in rows) {
          final m =
              PelangganKasbonModel.fromMap(Map<String, dynamic>.from(row));
          if (m.id.isNotEmpty && seen.contains(m.id)) continue;
          if (m.id.isNotEmpty) seen.add(m.id);
          cloudList.add(m);
        }
        _pelanggan
          ..clear()
          ..addAll(cloudList);
        await simpanKeLocalStorage();
        return true;
      }

      if (_pelanggan.isNotEmpty) {
        final payload = _pelanggan.map((p) => _toCloudRow(p, scope)).toList();
        await Supabase.instance.client.from('simwar_kasbon').upsert(payload);
      }
      return true;
    } catch (e) {
      debugPrint('Cloud simwar_kasbon belum aktif/offline: $e');
      return false;
    }
  }

  void bayarKasbon(String idPelanggan, int nominal, String metode) {
    final idx = _pelanggan.indexWhere((p) => p.id == idPelanggan);
    if (idx != -1) {
      final p = _pelanggan[idx];
      p.totalUtang -= nominal;
      if (p.totalUtang < 0) p.totalUtang = 0;
      final now = DateTime.now();
      p.riwayat.add(
        RiwayatKasbonItem(
          id: now.millisecondsSinceEpoch.toString(),
          judul: 'Bayar (${metode.toLowerCase()})',
          tanggal: SimwarFormatter.tanggalPendek(now),
          nominal: nominal,
          isBayar: true,
        ),
      );
      simpanKeLocalStorage();
      _upsertCloud(p);
    }
  }

  void tambahKasbon(String namaPelanggan, int nominal, String catatan) {
    final now = DateTime.now();
    final tglStr = SimwarFormatter.tanggalPendek(now);
    final idx = _pelanggan.indexWhere(
      (p) => p.nama.trim().toLowerCase() == namaPelanggan.trim().toLowerCase(),
    );
    late PelangganKasbonModel affected;
    if (idx != -1) {
      final p = _pelanggan[idx];
      p.totalUtang += nominal;
      p.riwayat.add(
        RiwayatKasbonItem(
          id: now.millisecondsSinceEpoch.toString(),
          judul: catatan.isNotEmpty ? catatan : 'Belanja kasbon',
          tanggal: tglStr,
          nominal: nominal,
          isBayar: false,
        ),
      );
      affected = p;
    } else {
      affected = PelangganKasbonModel(
        id: now.millisecondsSinceEpoch.toString(),
        nama: namaPelanggan,
        nomorHp: '-',
        sejak: tglStr,
        totalUtang: nominal,
        riwayat: [
          RiwayatKasbonItem(
            id: now.millisecondsSinceEpoch.toString(),
            judul: catatan.isNotEmpty ? catatan : 'Belanja kasbon baru',
            tanggal: tglStr,
            nominal: nominal,
            isBayar: false,
          ),
        ],
      );
      _pelanggan.insert(0, affected);
    }
    simpanKeLocalStorage();
    _upsertCloud(affected);
  }
}
