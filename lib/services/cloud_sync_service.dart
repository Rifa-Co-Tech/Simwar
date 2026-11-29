import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/barang_masuk_model.dart';
import '../models/barang_model.dart';
import '../models/kasbon_model.dart';
import '../models/laporan_model.dart';
import '../models/notifikasi_model.dart';
import '../models/pengaturan_warung_model.dart';
import '../models/pengguna_model.dart';
import '../models/rencana_belanja_model.dart';
import '../models/transaksi_model.dart';
import 'peringatan_service.dart';
import 'storage_scope.dart';

/// Layanan sinkronisasi Full Online Multi-HP berbasis Supabase Cloud + Realtime.
/// Seluruh data warung diisolasi ketat per `owner_phone` (Pemilik & Penjaga dalam 1 warung).
class CloudSyncService {
  static final CloudSyncService instance = CloudSyncService._internal();
  factory CloudSyncService() => instance;
  CloudSyncService._internal();

  /// Di-increment setiap kali data cloud berhasil disinkronkan agar UI otomatis segar.
  final ValueNotifier<int> dataVersion = ValueNotifier<int>(0);

  /// Status koneksi cloud saat ini (true jika tabel cloud aktif & sinkronisasi berhasil).
  final ValueNotifier<bool> isCloudConnected = ValueNotifier<bool>(false);

  /// Waktu sinkronisasi cloud terakhir yang berhasil.
  final ValueNotifier<DateTime?> lastSyncedAt = ValueNotifier<DateTime?>(null);

  RealtimeChannel? _realtimeChannel;
  Timer? _pollingTimer;
  Timer? _debounceRealtimeTimer;
  PenggunaModel? _activeUser;
  String? _subscribedScope;
  bool _isSyncing = false;

  String get _scope => StorageScope.activeScope;
  bool get hasValidScope => _scope.isNotEmpty && _scope != 'default';

  void notifyDataChanged() {
    dataVersion.value = dataVersion.value + 1;
  }

  /// Mulai sinkronisasi Full Online (tarik data awal + subscribe Realtime + polling berkala)
  Future<void> startForUser(PenggunaModel user) async {
    _activeUser = user;
    final scope = StorageScope.activeScope;
    if (scope.isEmpty || scope == 'default') return;

    await PeringatanService.instance.muatStatusTerkirim();
    await syncAll(showAlertsOnDiff: false);

    if (_subscribedScope != scope) {
      _stopRealtimeOnly();
      _subscribedScope = scope;
      _setupRealtime(scope);
    }

    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (_activeUser != null) {
        syncAll(showAlertsOnDiff: true);
      }
    });
  }

  void stop() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
    _debounceRealtimeTimer?.cancel();
    _debounceRealtimeTimer = null;
    _stopRealtimeOnly();
    _activeUser = null;
    _subscribedScope = null;
    isCloudConnected.value = false;
  }

  void _stopRealtimeOnly() {
    if (_realtimeChannel != null) {
      try {
        Supabase.instance.client.removeChannel(_realtimeChannel!);
      } catch (_) {}
      _realtimeChannel = null;
    }
  }

  void _setupRealtime(String scope) {
    try {
      final client = Supabase.instance.client;
      final channel = client.channel('simwar_sync_$scope');

      const tables = [
        'simwar_pengaturan',
        'simwar_barang',
        'simwar_transaksi',
        'simwar_kasbon',
        'simwar_barang_masuk',
        'simwar_rencana_belanja',
        'simwar_laporan',
      ];

      for (final tbl in tables) {
        channel.onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: tbl,
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'owner_phone',
            value: scope,
          ),
          callback: (_) {
            _scheduleDebouncedSync();
          },
        );
      }

      channel.subscribe();
      _realtimeChannel = channel;
    } catch (e) {
      debugPrint('Realtime subscribe dilewati: $e');
    }
  }

  void _scheduleDebouncedSync() {
    _debounceRealtimeTimer?.cancel();
    _debounceRealtimeTimer = Timer(const Duration(milliseconds: 700), () {
      syncAll(showAlertsOnDiff: true);
    });
  }

  /// Sinkronisasi penuh seluruh modul warung dengan Supabase Cloud.
  Future<bool> syncAll({bool showAlertsOnDiff = false}) async {
    if (_isSyncing || !hasValidScope) return isCloudConnected.value;
    _isSyncing = true;

    final bool isPemilik =
        (_activeUser?.peran.toLowerCase() ?? 'pemilik') == 'pemilik';
    // Snapshot laporan sebelum sync untuk mendeteksi laporan baru / balasan baru antar-HP
    final Map<String, int> prevReplyCount = {
      for (final l in LaporanStore.instance.semua) l.id: l.balasan.length,
    };
    final Set<String> prevLaporanIds = {
      for (final l in LaporanStore.instance.semua) l.id,
    };

    try {
      final results = await Future.wait<bool>([
        PengaturanStore.instance.sinkronkanDariCloud(),
        BarangStore.instance.sinkronkanDariSupabase(),
        TransaksiStore.instance.sinkronkanDariCloud(),
        KasbonStore.instance.sinkronkanDariCloud(),
        BarangMasukStore.instance.sinkronkanDariCloud(),
        RencanaBelanjaStore.instance.sinkronkanDariCloud(),
        LaporanStore.instance.sinkronkanDariCloud(),
        NotifikasiStore.instance.sinkronkanDariCloud(),
      ]);

      final anyCloudOk = results.any((ok) => ok);
      isCloudConnected.value = anyCloudOk;
      if (anyCloudOk) {
        lastSyncedAt.value = DateTime.now();
      }

      if (showAlertsOnDiff && anyCloudOk) {
        _cekNotifikasiLaporanAntarHp(
          isPemilik: isPemilik,
          prevLaporanIds: prevLaporanIds,
          prevReplyCount: prevReplyCount,
        );
      }

      PeringatanService.instance.periksaSemuaPeringatan();
      notifyDataChanged();
      return anyCloudOk;
    } catch (e) {
      debugPrint('Gagal syncAll cloud: $e');
      return false;
    } finally {
      _isSyncing = false;
    }
  }

  void _cekNotifikasiLaporanAntarHp({
    required bool isPemilik,
    required Set<String> prevLaporanIds,
    required Map<String, int> prevReplyCount,
  }) {
    for (final lap in LaporanStore.instance.semua) {
      if (isPemilik) {
        // Pemilik menerima laporan baru dari Penjaga di HP lain
        if (!prevLaporanIds.contains(lap.id) && lap.isBaru) {
          PeringatanService.instance.tampilkanNotifLaporan(
            keyId: 'cloud_lap_baru_${lap.id}',
            judul: 'Laporan Baru (${lap.pengirim}): ${lap.judul}',
            pesan: lap.pesan,
          );
        }
      } else {
        // Penjaga menerima balasan baru dari Pemilik di HP lain
        final oldCount = prevReplyCount[lap.id] ?? 0;
        if (lap.balasan.length > oldCount && lap.balasan.isNotEmpty) {
          final latestReply = lap.balasan.last;
          PeringatanService.instance.tampilkanNotifLaporan(
            keyId: 'cloud_lap_balas_${lap.id}_${lap.balasan.length}',
            judul: 'Balasan Pemilik: ${lap.judul}',
            pesan: latestReply,
          );
        }
      }
    }
  }
}
