import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/storage_scope.dart';

/// SIMWAR — Model & Store Notifikasi Warung
enum KategoriNotif { stok, transaksi, laporan, pasokan }

class NotifikasiModel {
  final String id;
  final String judul;
  final String pesan;
  final DateTime waktu;
  final KategoriNotif kategori;
  bool isRead;
  final String? routeTarget; // 'stok', 'transaksi', 'laporan', 'barang_masuk'

  NotifikasiModel({
    required this.id,
    required this.judul,
    required this.pesan,
    required this.waktu,
    required this.kategori,
    this.isRead = false,
    this.routeTarget,
  });

  String get waktuRelatif {
    final diff = DateTime.now().difference(waktu);
    if (diff.inMinutes < 1) return 'Baru saja';
    if (diff.inMinutes < 60) return '${diff.inMinutes} menit lalu';
    if (diff.inHours < 24) return '${diff.inHours} jam lalu';
    if (diff.inDays == 1) return 'Kemarin';
    return '${diff.inDays} hari lalu';
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'judul': judul,
      'pesan': pesan,
      'waktu': waktu.toIso8601String(),
      'kategori': kategori.name,
      'is_read': isRead,
      'route_target': routeTarget,
    };
  }

  factory NotifikasiModel.fromMap(Map<String, dynamic> map) {
    final katStr = (map['kategori'] ?? 'stok').toString();
    KategoriNotif kat = KategoriNotif.stok;
    if (katStr == 'transaksi') kat = KategoriNotif.transaksi;
    if (katStr == 'laporan') kat = KategoriNotif.laporan;
    if (katStr == 'pasokan') kat = KategoriNotif.pasokan;

    return NotifikasiModel(
      id: (map['id'] ?? '').toString(),
      judul: (map['judul'] ?? '').toString(),
      pesan: (map['pesan'] ?? '').toString(),
      waktu: DateTime.tryParse(map['waktu']?.toString() ?? '') ?? DateTime.now(),
      kategori: kat,
      isRead: map['is_read'] == true,
      routeTarget: map['route_target']?.toString(),
    );
  }
}

class NotifikasiStore {
  static final NotifikasiStore instance = NotifikasiStore._internal();
  factory NotifikasiStore() => instance;
  NotifikasiStore._internal();

  static String get _keyLocal => StorageScope.key('simwar_notifikasi_v2');

  final List<NotifikasiModel> _list = [
    _welcomeItem(),
  ];

  static NotifikasiModel _welcomeItem() => NotifikasiModel(
        id: 'welcome',
        judul: 'Selamat Datang di SIMWAR',
        pesan:
            'Aplikasi manajemen warung siap digunakan. Mulai dengan mencatat barang dan transaksi Anda.',
        waktu: DateTime.now(),
        kategori: KategoriNotif.transaksi,
        isRead: false,
      );

  void resetInMemory() {
    _list
      ..clear()
      ..add(_welcomeItem());
  }

  List<NotifikasiModel> get semua => List.unmodifiable(_list);

  int get unreadCount => _list.where((n) => !n.isRead).length;

  Future<void> simpanKeLocalStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_list.map((n) => n.toMap()).toList());
      await prefs.setString(_keyLocal, encoded);
    } catch (e) {
      debugPrint('Gagal simpan notifikasi ke SharedPreferences: $e');
    }
  }

  Future<void> muatDariLocalStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_keyLocal);
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = jsonDecode(jsonStr);
        if (decoded is List) {
          final List<NotifikasiModel> loaded = [];
          final Set<String> seenIds = {};
          final Set<String> seenStockTitles = {};
          for (var item in decoded) {
            if (item is Map) {
              final model =
                  NotifikasiModel.fromMap(Map<String, dynamic>.from(item));
              if (model.id.isNotEmpty && seenIds.contains(model.id)) continue;
              // Bersihkan duplikat notifikasi stok lama untuk barang yang sama
              if (model.kategori == KategoriNotif.stok &&
                  (model.judul.startsWith('Stok Menipis:') ||
                      model.judul.startsWith('Stok Habis:'))) {
                final namaBrg = model.judul.split(':').skip(1).join(':').trim().toLowerCase();
                if (namaBrg.isNotEmpty && seenStockTitles.contains(namaBrg)) {
                  continue;
                }
                if (namaBrg.isNotEmpty) seenStockTitles.add(namaBrg);
              }
              if (model.id.isNotEmpty) seenIds.add(model.id);
              loaded.add(model);
            }
          }
          _list
            ..clear()
            ..addAll(loaded.isEmpty ? [_welcomeItem()] : loaded);
          return;
        }
      }
      resetInMemory();
    } catch (e) {
      debugPrint('Gagal muat notifikasi dari SharedPreferences: $e');
    }
  }

  void tandaiSemuaDibaca() {
    for (var n in _list) {
      if (!n.isRead) {
        n.isRead = true;
        if (n.id != 'welcome') _upsertCloud(n);
      }
    }
    simpanKeLocalStorage();
  }

  void tandaiDibaca(String id) {
    final idx = _list.indexWhere((n) => n.id == id);
    if (idx != -1) {
      _list[idx].isRead = true;
      simpanKeLocalStorage();
      if (_list[idx].id != 'welcome') _upsertCloud(_list[idx]);
    }
  }

  void tambahNotifikasi(NotifikasiModel notif) {
    final ada = _list.any((n) =>
        n.id == notif.id ||
        (n.judul == notif.judul &&
            n.pesan == notif.pesan &&
            DateTime.now().difference(n.waktu).inHours < 12));
    if (!ada) {
      _list.insert(0, notif);
      simpanKeLocalStorage();
      _upsertCloud(notif);
    }
  }

  /// Sinkronisasi notifikasi stok per barang:
  /// - Jika stok aman (`notifBaru == null`), hapus notifikasi stok lama barang tsb.
  /// - Jika stok menipis/habis tapi angka/pesannya masih sama persis, jangan duplikasi & jangan bunyikan ulang.
  /// - Jika angka stok berubah, hapus notifikasi stok lama barang tsb dan ganti dengan 1 notifikasi terbaru.
  /// Mengembalikan `true` hanya jika ada perubahan stok yang perlu memicu Heads-Up OS baru.
  bool sinkronNotifikasiStokBarang({
    required String barangId,
    required String namaBarang,
    required NotifikasiModel? notifBaru,
  }) {
    final namaLower = namaBarang.trim().toLowerCase();
    bool isMatch(NotifikasiModel n) {
      if (n.kategori != KategoriNotif.stok) return false;
      if (n.id == 'stok_item_$barangId' || n.id.startsWith('stok_${barangId}_')) {
        return true;
      }
      if (!n.id.startsWith('stok_item_') && !n.id.startsWith('stok_')) {
        final j = n.judul.trim().toLowerCase();
        return j == 'stok menipis: $namaLower' || j == 'stok habis: $namaLower';
      }
      return false;
    }

    if (notifBaru == null) {
      final removedIds = _list.where(isMatch).map((n) => n.id).toList();
      if (removedIds.isNotEmpty) {
        _list.removeWhere(isMatch);
        simpanKeLocalStorage();
        for (final id in removedIds) {
          _deleteCloud(id);
        }
      }
      return false;
    }

    final existing = _list.where(isMatch).toList();
    if (existing.isNotEmpty &&
        existing.first.judul == notifBaru.judul &&
        existing.first.pesan == notifBaru.pesan) {
      if (existing.length > 1) {
        final keep = existing.first;
        final duplicateIds =
            existing.skip(1).map((n) => n.id).where((id) => id != keep.id).toList();
        _list.removeWhere(isMatch);
        _list.insert(0, keep);
        simpanKeLocalStorage();
        for (final id in duplicateIds) {
          _deleteCloud(id);
        }
      }
      return false;
    }

    // Hapus semua notif stok lama untuk barang ini agar tidak menumpuk, ganti dengan notif terbaru
    final oldIds = existing
        .map((n) => n.id)
        .where((id) => id != notifBaru.id)
        .toList();
    _list.removeWhere(isMatch);
    _list.insert(0, notifBaru);
    simpanKeLocalStorage();
    for (final id in oldIds) {
      _deleteCloud(id);
    }
    _upsertCloud(notifBaru);
    return true;
  }

  /// Sinkronisasi notifikasi kedaluwarsa per barang agar tidak menumpuk.
  bool sinkronNotifikasiKedaluwarsaBarang({
    required String barangId,
    required String namaBarang,
    required NotifikasiModel? notifBaru,
  }) {
    final namaLower = namaBarang.trim().toLowerCase();
    bool isMatch(NotifikasiModel n) {
      if (n.kategori != KategoriNotif.stok) return false;
      if (n.id == 'exp_item_$barangId' || n.id.startsWith('exp_${barangId}_')) {
        return true;
      }
      // Hanya fallback cocokkan judul pada notifikasi legacy tanpa ID batch
      if (!n.id.startsWith('exp_item_') && !n.id.startsWith('exp_')) {
        return n.judul.trim().toLowerCase() == 'peringatan kedaluwarsa: $namaLower';
      }
      return false;
    }

    if (notifBaru == null) {
      final removedIds = _list.where(isMatch).map((n) => n.id).toList();
      if (removedIds.isNotEmpty) {
        _list.removeWhere(isMatch);
        simpanKeLocalStorage();
        for (final id in removedIds) {
          _deleteCloud(id);
        }
      }
      return false;
    }

    final existing = _list.where(isMatch).toList();
    if (existing.isNotEmpty && existing.first.pesan == notifBaru.pesan) {
      if (existing.length > 1) {
        final keep = existing.first;
        final duplicateIds =
            existing.skip(1).map((n) => n.id).where((id) => id != keep.id).toList();
        _list.removeWhere(isMatch);
        _list.insert(0, keep);
        simpanKeLocalStorage();
        for (final id in duplicateIds) {
          _deleteCloud(id);
        }
      }
      return false;
    }

    final oldIds = existing
        .map((n) => n.id)
        .where((id) => id != notifBaru.id)
        .toList();
    _list.removeWhere(isMatch);
    _list.insert(0, notifBaru);
    simpanKeLocalStorage();
    for (final id in oldIds) {
      _deleteCloud(id);
    }
    _upsertCloud(notifBaru);
    return true;
  }

  void hapusNotifikasi(String id) {
    _list.removeWhere((n) => n.id == id);
    simpanKeLocalStorage();
    _deleteCloud(id);
  }

  Map<String, dynamic> _toCloudRow(NotifikasiModel n, String scope) {
    return {
      ...n.toMap(),
      'owner_phone': scope,
      'updated_at': DateTime.now().toIso8601String(),
    };
  }

  Future<void> _upsertCloud(NotifikasiModel n) async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return;
    try {
      await Supabase.instance.client
          .from('simwar_notifikasi')
          .upsert(_toCloudRow(n, scope));
    } catch (_) {}
  }

  Future<void> _deleteCloud(String id) async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return;
    try {
      await Supabase.instance.client
          .from('simwar_notifikasi')
          .delete()
          .eq('id', id)
          .eq('owner_phone', scope);
    } catch (_) {}
  }

  Future<bool> sinkronkanDariCloud() async {
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return false;
    try {
      final rows = await Supabase.instance.client
          .from('simwar_notifikasi')
          .select()
          .eq('owner_phone', scope)
          .order('waktu', ascending: false);

      if (rows.isNotEmpty) {
        final List<NotifikasiModel> cloudList = [];
        final Set<String> seen = {};
        final Set<String> seenStockTitles = {};
        for (final row in rows) {
          final m = NotifikasiModel.fromMap(Map<String, dynamic>.from(row));
          if (m.id.isNotEmpty && seen.contains(m.id)) continue;
          if (m.kategori == KategoriNotif.stok &&
              (m.judul.startsWith('Stok Menipis:') ||
                  m.judul.startsWith('Stok Habis:'))) {
            final namaBrg =
                m.judul.split(':').skip(1).join(':').trim().toLowerCase();
            if (namaBrg.isNotEmpty && seenStockTitles.contains(namaBrg)) {
              continue;
            }
            if (namaBrg.isNotEmpty) seenStockTitles.add(namaBrg);
          }
          if (m.id.isNotEmpty) seen.add(m.id);
          cloudList.add(m);
        }
        // Pertahankan notif stok/exp lokal yang mungkin baru dibuat & sedang upload ke cloud
        for (final local in _list) {
          if ((local.id.startsWith('stok_item_') ||
                  local.id.startsWith('exp_item_')) &&
              !seen.contains(local.id)) {
            cloudList.add(local);
            seen.add(local.id);
          }
        }
        _list
          ..clear()
          ..addAll(cloudList);
        await simpanKeLocalStorage();
        return true;
      }

      final nonWelcome = _list.where((n) => n.id != 'welcome').toList();
      if (nonWelcome.isNotEmpty) {
        final payload = nonWelcome.map((n) => _toCloudRow(n, scope)).toList();
        await Supabase.instance.client.from('simwar_notifikasi').upsert(payload);
      }
      return true;
    } catch (e) {
      debugPrint('Cloud simwar_notifikasi belum aktif/offline: $e');
      return false;
    }
  }
}
