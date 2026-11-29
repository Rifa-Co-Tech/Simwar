import '../models/barang_masuk_model.dart';
import '../models/barang_model.dart';
import '../models/kasbon_model.dart';
import '../models/laporan_model.dart';
import '../models/notifikasi_model.dart';
import '../models/pengaturan_warung_model.dart';
import '../models/pengguna_model.dart';
import '../models/rencana_belanja_model.dart';
import '../models/transaksi_model.dart';
import 'auth_service.dart';
import 'cloud_sync_service.dart';
import 'peringatan_service.dart';

/// Mengelola reset & pemuatan ulang seluruh store lokal sesuai akun warung aktif.
class SessionDataService {
  static String? _loadedScope;
  static Future<void>? _activeLoadFuture;

  static void resetAllStoresInMemory() {
    _loadedScope = null;
    _activeLoadFuture = null;
    PengaturanStore.instance.resetInMemory();
    BarangStore.instance.resetInMemory();
    TransaksiStore.instance.resetInMemory();
    KasbonStore.instance.resetInMemory();
    BarangMasukStore.instance.resetInMemory();
    RencanaBelanjaStore.instance.resetInMemory();
    LaporanStore.instance.resetInMemory();
    NotifikasiStore.instance.resetInMemory();
    PeringatanService.instance.resetSession();
  }

  static Future<void> loadAllForUser(PenggunaModel user) {
    final targetScope = AuthService.computeScopeKey(user);
    if (_activeLoadFuture != null && _loadedScope == targetScope) {
      return _activeLoadFuture!;
    }

    final future = _performLoad(user, targetScope);
    _activeLoadFuture = future;
    return future.whenComplete(() {
      if (_activeLoadFuture == future) {
        _activeLoadFuture = null;
      }
    });
  }

  static Future<void> _performLoad(
    PenggunaModel user,
    String targetScope,
  ) async {
    final bool scopeChanged = _loadedScope != targetScope;
    AuthService.setActiveScopeForUser(user);
    if (scopeChanged) {
      PengaturanStore.instance.resetInMemory();
      BarangStore.instance.resetInMemory();
      TransaksiStore.instance.resetInMemory();
      KasbonStore.instance.resetInMemory();
      BarangMasukStore.instance.resetInMemory();
      RencanaBelanjaStore.instance.resetInMemory();
      LaporanStore.instance.resetInMemory();
      NotifikasiStore.instance.resetInMemory();
      PeringatanService.instance.resetSession();
    }
    _loadedScope = targetScope;

    await Future.wait([
      PengaturanStore.instance.muatDariLocalStorage(),
      BarangStore.instance.muatDariLocalStorage(),
      TransaksiStore.instance.muatDariLocalStorage(),
      KasbonStore.instance.muatDariLocalStorage(),
      BarangMasukStore.instance.muatDariLocalStorage(),
      RencanaBelanjaStore.instance.muatDariLocalStorage(),
      LaporanStore.instance.muatDariLocalStorage(),
      NotifikasiStore.instance.muatDariLocalStorage(),
    ]);
  }

  static Future<void> clearForLogout() async {
    CloudSyncService.instance.stop();
    resetAllStoresInMemory();
    await AuthService().clearActiveSession();
  }
}
