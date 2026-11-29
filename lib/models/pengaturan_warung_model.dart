import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/storage_scope.dart';

/// SIMWAR — Model & Store Pengaturan Warung & Profil Usaha (Offline + Supabase Cloud)
class PengaturanWarungModel {
  String namaWarung;
  String alamatWarung;
  String noTeleponWarung;
  bool qrisAktif;
  String nmidQris;
  String pesanHeaderStruk;
  String pesanFooterStruk;
  bool otomatisCetakStruk;
  bool notifStokMenipis;
  bool notifKedaluwarsa;
  bool suaraKasirAktif;
  int hariPeringatanKedaluwarsa;
  int batasStokDefault;

  PengaturanWarungModel({
    this.namaWarung = 'Warung Saya',
    this.alamatWarung = 'Alamat warung belum diatur',
    this.noTeleponWarung = '',
    this.qrisAktif = true,
    this.nmidQris = 'ID1020039485712',
    this.pesanHeaderStruk = 'WARUNG SAYA\nBelanja Hemat, Lengkap & Berkah',
    this.pesanFooterStruk =
        'Terima kasih atas kunjungan Anda!\nBarang yang sudah dibeli dapat ditukar 1x24 jam',
    this.otomatisCetakStruk = true,
    this.notifStokMenipis = true,
    this.notifKedaluwarsa = true,
    this.suaraKasirAktif = true,
    this.hariPeringatanKedaluwarsa = 3,
    this.batasStokDefault = 10,
  });

  Map<String, dynamic> toMap() {
    return {
      'nama_warung': namaWarung,
      'alamat_warung': alamatWarung,
      'no_telepon_warung': noTeleponWarung,
      'qris_aktif': qrisAktif,
      'nmid_qris': nmidQris,
      'pesan_header_struk': pesanHeaderStruk,
      'pesan_footer_struk': pesanFooterStruk,
      'otomatis_cetak_struk': otomatisCetakStruk,
      'notif_stok_menipis': notifStokMenipis,
      'notif_kedaluwarsa': notifKedaluwarsa,
      'suara_kasir_aktif': suaraKasirAktif,
      'hari_peringatan_kedaluwarsa': hariPeringatanKedaluwarsa,
      'batas_stok_default': batasStokDefault,
    };
  }

  void applyMap(Map<String, dynamic> map) {
    if (map['nama_warung'] != null) {
      namaWarung = map['nama_warung'].toString();
    }
    if (map['alamat_warung'] != null) {
      alamatWarung = map['alamat_warung'].toString();
    }
    if (map['no_telepon_warung'] != null) {
      noTeleponWarung = map['no_telepon_warung'].toString();
    }
    if (map['qris_aktif'] != null) qrisAktif = map['qris_aktif'] == true;
    if (map['nmid_qris'] != null) nmidQris = map['nmid_qris'].toString();
    if (map['pesan_header_struk'] != null) {
      pesanHeaderStruk = map['pesan_header_struk'].toString();
    }
    if (map['pesan_footer_struk'] != null) {
      pesanFooterStruk = map['pesan_footer_struk'].toString();
    }
    if (map['otomatis_cetak_struk'] != null) {
      otomatisCetakStruk = map['otomatis_cetak_struk'] == true;
    }
    if (map['notif_stok_menipis'] != null) {
      notifStokMenipis = map['notif_stok_menipis'] == true;
    }
    if (map['notif_kedaluwarsa'] != null) {
      notifKedaluwarsa = map['notif_kedaluwarsa'] == true;
    }
    if (map['suara_kasir_aktif'] != null) {
      suaraKasirAktif = map['suara_kasir_aktif'] == true;
    }
    if (map['hari_peringatan_kedaluwarsa'] != null) {
      hariPeringatanKedaluwarsa =
          (map['hari_peringatan_kedaluwarsa'] as num?)?.toInt() ?? 3;
    }
    if (map['batas_stok_default'] != null) {
      batasStokDefault = (map['batas_stok_default'] as num?)?.toInt() ?? 10;
    }
  }
}

class PengaturanStore {
  static final PengaturanStore instance = PengaturanStore._internal();
  factory PengaturanStore() => instance;
  PengaturanStore._internal();

  static String get _keyLocal => StorageScope.key('simwar_pengaturan_warung_v2');
  final PengaturanWarungModel pengaturan = PengaturanWarungModel();

  void resetInMemory() {
    final fresh = PengaturanWarungModel();
    pengaturan.applyMap(fresh.toMap());
  }

  Future<void> simpanKeLocalStorage({bool pushCloud = true}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyLocal, jsonEncode(pengaturan.toMap()));
    } catch (e) {
      debugPrint('Gagal simpan pengaturan ke SharedPreferences: $e');
    }
    if (pushCloud) {
      _pushToCloud();
    }
  }

  Future<void> muatDariLocalStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyLocal);
      final fresh = PengaturanWarungModel();
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = jsonDecode(jsonStr);
        if (decoded is Map) {
          fresh.applyMap(Map<String, dynamic>.from(decoded));
        }
      }
      pengaturan.applyMap(fresh.toMap());
    } catch (e) {
      debugPrint('Gagal muat pengaturan dari SharedPreferences: $e');
    }
  }

  Future<void> _pushToCloud() async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return;
    try {
      await Supabase.instance.client.from('simwar_pengaturan').upsert({
        'owner_phone': scope,
        'data': pengaturan.toMap(),
        'updated_at': DateTime.now().toIso8601String(),
      });
    } catch (e) {
      debugPrint('Sync pengaturan ke cloud dilewati: $e');
    }
  }

  Future<bool> sinkronkanDariCloud() async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return false;
    try {
      final row = await Supabase.instance.client
          .from('simwar_pengaturan')
          .select()
          .eq('owner_phone', scope)
          .maybeSingle();

      if (row != null && row['data'] is Map) {
        pengaturan.applyMap(Map<String, dynamic>.from(row['data'] as Map));
        await simpanKeLocalStorage(pushCloud: false);
        return true;
      }

      // Belum ada di cloud: unggah pengaturan lokal warung ini
      await _pushToCloud();
      return true;
    } catch (e) {
      debugPrint('Cloud simwar_pengaturan belum aktif/offline: $e');
      return false;
    }
  }
}
