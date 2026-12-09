import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/barang_model.dart';
import '../models/notifikasi_model.dart';
import '../models/pengaturan_warung_model.dart';
import '../utils/formatters.dart';
import 'storage_scope.dart';

/// Model payload untuk peringatan stok/kedaluwarsa
class PeringatanAlert {
  final String id;
  final String judul;
  final String pesan;
  final String namaBarang;
  final bool isKedaluwarsa;
  final int sisa;
  final DateTime waktu;

  const PeringatanAlert({
    required this.id,
    required this.judul,
    required this.pesan,
    required this.namaBarang,
    required this.isKedaluwarsa,
    required this.sisa,
    required this.waktu,
  });
}

/// Service otomatis pemantau stok minimum & kedaluwarsa dengan Android Heads-Up System Notification
class PeringatanService {
  static final PeringatanService instance = PeringatanService._internal();
  factory PeringatanService() => instance;
  PeringatanService._internal();

  static const String _channelId = 'simwar_peringatan_tinggi';
  static const String _channelName = 'Peringatan Stok & Kedaluwarsa';
  static const String _channelDesc =
      'Notifikasi heads-up saat barang hampir kedaluwarsa atau stok menipis';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _isInitialized = false;
  bool _statesLoaded = false;
  String _loadedScope = '';

  /// Peta fingerprint notifikasi OS yang sudah pernah ditampilkan (persisten per akun/warung)
  /// agar notifikasi untuk kondisi stok/kedaluwarsa/laporan yang sama TIDAK PERNAH muncul berulang.
  final Map<String, String> _alertedStates = {};

  static String get _prefKey => StorageScope.key('simwar_alerted_os_v1');

  /// Notifier fallback khusus preview Web (di Android langsung tampil sebagai Heads-Up OS)
  final ValueNotifier<PeringatanAlert?> alertBannerAktif = ValueNotifier(null);

  /// Target rute tertunda ketika pengguna menekan notifikasi sistem Android
  /// ('stok' | 'kedaluwarsa' | 'laporan').
  final ValueNotifier<String?> pendingRoutePayload = ValueNotifier(null);

  String? consumePendingRoutePayload() {
    final val = pendingRoutePayload.value;
    pendingRoutePayload.value = null;
    return val;
  }

  void resetSession() {
    _alertedStates.clear();
    _statesLoaded = false;
    _loadedScope = '';
    alertBannerAktif.value = null;
    pendingRoutePayload.value = null;
  }

  Future<void> muatStatusTerkirim() async {
    final scope = StorageScope.activeScope;
    if (_statesLoaded && _loadedScope == scope) return;
    _statesLoaded = true;
    _loadedScope = scope;
    _alertedStates.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            _alertedStates[k.toString()] = v.toString();
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _simpanStatusTerkirim() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, jsonEncode(_alertedStates));
    } catch (_) {}
  }

  Future<void> init() async {
    if (_isInitialized) return;
    _isInitialized = true;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _plugin.initialize(
        const InitializationSettings(android: androidInit),
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          final payload = response.payload?.trim();
          if (payload != null && payload.isNotEmpty) {
            // Reset singkat lalu set ulang agar listener tetap terpanggil meski payload sama
            pendingRoutePayload.value = null;
            pendingRoutePayload.value = payload;
          }
        },
      );

      // Tangani kasus aplikasi dibuka dari kondisi tertutup lewat klik notifikasi sistem
      final launchDetails = await _plugin.getNotificationAppLaunchDetails();
      if (launchDetails?.didNotificationLaunchApp == true) {
        final launchPayload = launchDetails?.notificationResponse?.payload?.trim();
        if (launchPayload != null && launchPayload.isNotEmpty) {
          pendingRoutePayload.value = launchPayload;
        }
      }

      final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlugin != null) {
        await androidPlugin.createNotificationChannel(
          const AndroidNotificationChannel(
            _channelId,
            _channelName,
            description: _channelDesc,
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
          ),
        );
        await androidPlugin.requestNotificationsPermission();
      }
    } catch (e) {
      debugPrint('Gagal inisialisasi notifikasi sistem Android: $e');
    }
  }

  Future<void> _tampilkanHeadsUpSistem({
    required int notificationId,
    required String judul,
    required String pesan,
    String? payload,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    await init();
    try {
      final androidDetails = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        importance: Importance.max,
        priority: Priority.max,
        playSound: true,
        enableVibration: true,
        onlyAlertOnce: false,
        ticker: judul,
        visibility: NotificationVisibility.public,
        category: AndroidNotificationCategory.reminder,
        styleInformation: BigTextStyleInformation(pesan),
      );
      await _plugin.show(
        notificationId,
        judul,
        pesan,
        NotificationDetails(android: androidDetails),
        payload: payload,
      );
    } catch (e) {
      debugPrint('Gagal menampilkan notifikasi heads-up Android: $e');
    }
  }

  Future<void> _batalkanNotifSistem(int notificationId) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _plugin.cancel(notificationId);
    } catch (_) {}
  }

  /// Kirim notifikasi sistem instan (misal saat ada balasan laporan / laporan baru)
  Future<void> tampilkanNotifLaporan({
    required String keyId,
    required String judul,
    required String pesan,
  }) async {
    await muatStatusTerkirim();
    if (_alertedStates[keyId] == 'sent') return;
    _alertedStates[keyId] = 'sent';
    _simpanStatusTerkirim();
    await _tampilkanHeadsUpSistem(
      notificationId: keyId.hashCode & 0x7FFFFFFF,
      judul: judul,
      pesan: pesan,
      payload: 'laporan',
    );
  }

  /// Menjalankan pemindaian seluruh barang di toko tanpa menumpuk atau mengulang notifikasi yang sama
  void periksaSemuaPeringatan() {
    final cfg = PengaturanStore.instance.pengaturan;
    final barangList = BarangStore.instance.semua;
    final batasHariExp =
        cfg.hariPeringatanKedaluwarsa > 0 ? cfg.hariPeringatanKedaluwarsa : 3;
    PeringatanAlert? alertTerpenting;
    bool stateChanged = false;

    // Peta total stok gabungan per produk agar multi-batch dievaluasi akurat
    final Map<String, List<BarangModel>> groups = {};
    for (final b in barangList) {
      groups.putIfAbsent(BarangStore.productGroupKey(b), () => []).add(b);
    }

    for (final b in barangList) {
      final String expStateKey = 'exp_item_${b.id}';
      final int expOsId = expStateKey.hashCode & 0x7FFFFFFF;

      // ── 1. Cek Kedaluwarsa per Batch: <= batasHariExp ─────────────────────
      if (cfg.notifKedaluwarsa && b.tglKedaluwarsa != null) {
        final sisaHari = b.sisaHariKedaluwarsa;
        if (sisaHari <= batasHariExp) {
          final tglLabel = SimwarFormatter.tanggalPendek(b.tglKedaluwarsa!);
          String statusPesan;
          if (sisaHari < 0) {
            statusPesan =
                'Batch Exp $tglLabel (${b.stok} ${b.satuan}) sudah kedaluwarsa sejak ${-sisaHari} hari lalu! Segera tarik dari rak.';
          } else if (sisaHari == 0) {
            statusPesan =
                'Batch Exp $tglLabel (${b.stok} ${b.satuan}) kedaluwarsa HARI INI! Segera lakukan retur / diskon obral.';
          } else {
            statusPesan =
                'Batch Exp $tglLabel (${b.stok} ${b.satuan}) tersisa $sisaHari hari sebelum kedaluwarsa. Periksa rak display!';
          }

          final judulExp = 'Peringatan Kedaluwarsa: ${b.nama}';
          final notif = NotifikasiModel(
            id: expStateKey,
            judul: judulExp,
            pesan: statusPesan,
            waktu: DateTime.now(),
            kategori: KategoriNotif.stok,
            routeTarget: 'kedaluwarsa',
            isRead: false,
          );
          final isUpdated =
              NotifikasiStore.instance.sinkronNotifikasiKedaluwarsaBarang(
            barangId: b.id,
            namaBarang: b.nama,
            notifBaru: notif,
          );
          final String expFingerprint = '$sisaHari|$tglLabel|$judulExp';
          final bool belumPernahBunyi =
              _alertedStates[expStateKey] != expFingerprint;
          if (isUpdated && belumPernahBunyi) {
            _alertedStates[expStateKey] = expFingerprint;
            stateChanged = true;
            _tampilkanHeadsUpSistem(
              notificationId: expOsId,
              judul: judulExp,
              pesan: statusPesan,
              payload: 'kedaluwarsa',
            );
            alertTerpenting ??= PeringatanAlert(
              id: notif.id,
              judul: 'Peringatan Kedaluwarsa',
              pesan: '${b.nama} — $statusPesan',
              namaBarang: b.nama,
              isKedaluwarsa: true,
              sisa: sisaHari,
              waktu: DateTime.now(),
            );
          } else if (belumPernahBunyi) {
            _alertedStates[expStateKey] = expFingerprint;
            stateChanged = true;
          }
        } else {
          NotifikasiStore.instance.sinkronNotifikasiKedaluwarsaBarang(
            barangId: b.id,
            namaBarang: b.nama,
            notifBaru: null,
          );
          if (_alertedStates.remove(expStateKey) != null) {
            stateChanged = true;
          }
          _batalkanNotifSistem(expOsId);
        }
      } else {
        // Tanggal kedaluwarsa dihapus / dimatikan -> bersihkan notif lama batch ini
        NotifikasiStore.instance.sinkronNotifikasiKedaluwarsaBarang(
          barangId: b.id,
          namaBarang: b.nama,
          notifBaru: null,
        );
        if (_alertedStates.remove(expStateKey) != null) {
          stateChanged = true;
        }
        _batalkanNotifSistem(expOsId);
      }
    }

    // ── 2. Cek Stok Menipis per Grup Produk: totalStok <= batasMin ──────────
    for (final batchList in groups.values) {
      final primary = batchList.first;
      final totalStok =
          batchList.fold<int>(0, (sum, item) => sum + item.stok);
      // Bersihkan notif stok pada batch sekunder agar hanya terpusat di primary ID
      for (final extra in batchList.skip(1)) {
        final extraKey = 'stok_item_${extra.id}';
        NotifikasiStore.instance.sinkronNotifikasiStokBarang(
          barangId: extra.id,
          namaBarang: extra.nama,
          notifBaru: null,
        );
        if (_alertedStates.remove(extraKey) != null) {
          stateChanged = true;
        }
        _batalkanNotifSistem(extraKey.hashCode & 0x7FFFFFFF);
      }

      final String stokStateKey = 'stok_item_${primary.id}';
      final int stokOsId = stokStateKey.hashCode & 0x7FFFFFFF;
      final batasStok =
          primary.batasMin > 0 ? primary.batasMin : cfg.batasStokDefault;

      if (cfg.notifStokMenipis && totalStok <= batasStok) {
        final String statusPesan = totalStok == 0
            ? 'Stok ${primary.nama} kosong (0 ${primary.satuan})! Segera restok.'
            : 'Sisa stok ${primary.nama} tinggal $totalStok ${primary.satuan} (batas min. $batasStok). Segera tambah ke Rencana Belanja.';

        final judulStok = totalStok == 0
            ? 'Stok Habis: ${primary.nama}'
            : 'Stok Menipis: ${primary.nama}';
        final notif = NotifikasiModel(
          id: stokStateKey,
          judul: judulStok,
          pesan: statusPesan,
          waktu: DateTime.now(),
          kategori: KategoriNotif.stok,
          routeTarget: 'stok',
          isRead: false,
        );
        final isUpdated = NotifikasiStore.instance.sinkronNotifikasiStokBarang(
          barangId: primary.id,
          namaBarang: primary.nama,
          notifBaru: notif,
        );
        final String stokFingerprint = '$totalStok|$batasStok';
        final bool belumPernahBunyi =
            _alertedStates[stokStateKey] != stokFingerprint;
        if (isUpdated && belumPernahBunyi) {
          _alertedStates[stokStateKey] = stokFingerprint;
          stateChanged = true;
          _tampilkanHeadsUpSistem(
            notificationId: stokOsId,
            judul: judulStok,
            pesan: statusPesan,
            payload: 'stok',
          );
          alertTerpenting ??= PeringatanAlert(
            id: notif.id,
            judul: totalStok == 0 ? 'Stok Habis!' : 'Stok Menipis (≤ $batasStok)',
            pesan: statusPesan,
            namaBarang: primary.nama,
            isKedaluwarsa: false,
            sisa: totalStok,
            waktu: DateTime.now(),
          );
        } else if (belumPernahBunyi) {
          _alertedStates[stokStateKey] = stokFingerprint;
          stateChanged = true;
        }
      } else {
        NotifikasiStore.instance.sinkronNotifikasiStokBarang(
          barangId: primary.id,
          namaBarang: primary.nama,
          notifBaru: null,
        );
        if (_alertedStates.remove(stokStateKey) != null) {
          stateChanged = true;
        }
        _batalkanNotifSistem(stokOsId);
      }
    }

    if (stateChanged) {
      _simpanStatusTerkirim();
    }

    if (kIsWeb && alertTerpenting != null) {
      alertBannerAktif.value = alertTerpenting;
    }
  }

  void dismissAlert() {
    alertBannerAktif.value = null;
  }
}
