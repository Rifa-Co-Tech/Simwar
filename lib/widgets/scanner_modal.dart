import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../models/barang_model.dart';
import '../models/item_keranjang.dart';
import '../utils/formatters.dart';
import 'barcode_widget.dart';

/// Helper validasi checksum standar GS1 (EAN-13, EAN-8, UPC-A)
/// agar hasil pindai 1D barcode tidak pernah salah angka.
class BarcodeValidator {
  static bool isValidGs1Digits(String digits) {
    if (!RegExp(r'^\d+$').hasMatch(digits)) return false;
    final len = digits.length;
    if (len != 8 && len != 12 && len != 13) return true;

    int sum = 0;
    final checkDigit = int.parse(digits[len - 1]);
    int weight = 3;
    for (int i = len - 2; i >= 0; i--) {
      sum += int.parse(digits[i]) * weight;
      weight = weight == 3 ? 1 : 3;
    }
    final expected = (10 - (sum % 10)) % 10;
    return checkDigit == expected;
  }

  static bool isValidBarcode(String code, BarcodeFormat format) {
    final clean = code.trim();
    if (clean.isEmpty) return false;
    switch (format) {
      case BarcodeFormat.ean13:
        return clean.length == 13 && isValidGs1Digits(clean);
      case BarcodeFormat.ean8:
        return clean.length == 8 && isValidGs1Digits(clean);
      case BarcodeFormat.upcA:
        return clean.length == 12 && isValidGs1Digits(clean);
      case BarcodeFormat.upcE:
        return (clean.length == 6 || clean.length == 8) &&
            RegExp(r'^\d+$').hasMatch(clean);
      case BarcodeFormat.qrCode:
        return clean.isNotEmpty;
      default:
        return clean.length >= 4;
    }
  }
}

/// SIMWAR — Modal Pemindai Barcode Pro (Kamera HD, Auto-Recovery, Validasi 2-Frame & GS1, Zoom, & Scan Foto)
class PindaiBarcodeModal extends StatefulWidget {
  final List<ItemKeranjang> katalog;
  final Function(ItemKeranjang item) onBarangTerpindai;
  final Function(String barcode)? onBarcodeRawTerdeteksi;
  final Map<String, int> Function()? getQtyDiKeranjang;

  const PindaiBarcodeModal({
    super.key,
    required this.katalog,
    required this.onBarangTerpindai,
    this.onBarcodeRawTerdeteksi,
    this.getQtyDiKeranjang,
  });

  @override
  State<PindaiBarcodeModal> createState() => _PindaiBarcodeModalState();
}

class _PindaiBarcodeModalState extends State<PindaiBarcodeModal>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const Color _hijauTua = Color(0xFF14372D);
  static const Color _hijauAksi = Color(0xFF23794F);
  static const Color _hijauMuda = Color(0xFFE3EFE8);
  static const Color _abuTeks = Color(0xFF6E7468);
  static const Color _borderGaris = Color(0xFFE4DCC3);
  static const Color _kuningAksen = Color(0xFFF8B62B);
  static const Color _merahAksen = Color(0xFFC8401E);

  static const MethodChannel _nativeChannel = MethodChannel(
    'dev.steenbakker.mobile_scanner/scanner/method',
  );

  static const List<BarcodeFormat> _retailFormats = [
    BarcodeFormat.ean13,
    BarcodeFormat.ean8,
    BarcodeFormat.upcA,
    BarcodeFormat.upcE,
    BarcodeFormat.code128,
    BarcodeFormat.code39,
    BarcodeFormat.qrCode,
  ];

  late AnimationController _animCtrl;
  late Animation<double> _laserAnim;
  final TextEditingController _barcodeInputCtrl = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final ImagePicker _picker = ImagePicker();

  late MobileScannerController _scannerCtrl;
  int _scannerWidgetKey = 0;

  bool _isTorchOn = false;
  bool _isRestartingCamera = false;
  bool _isLockedFlash = false;
  bool _hasPoppedRaw = false;
  bool _usedFallbackResolution = false;
  double _zoomScale = 0.0;
  String? _pesanError;
  String? _terakhirDipindai;

  // Anti-salah baca: verifikasi 2 frame identik beruntun (~0.06 detik di 30fps)
  String? _candidateCode;
  int _candidateHits = 0;
  DateTime _candidateAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Cooldown cerdas: cepat untuk barang berbeda, tahan 950ms untuk kode sama
  String? _lastCommittedCode;
  DateTime _lastCommittedAt = DateTime.fromMillisecondsSinceEpoch(0);

  MobileScannerController _createController({required bool useHd}) {
    return MobileScannerController(
      autoStart: false,
      facing: CameraFacing.back,
      detectionSpeed: DetectionSpeed.unrestricted,
      cameraResolution: useHd ? const Size(1280, 720) : null,
      useNewCameraSelector: useHd,
      formats: _retailFormats,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scannerCtrl = _createController(useHd: true);

    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);

    _laserAnim = Tween<double>(begin: 0.08, end: 0.92).animate(
      CurvedAnimation(parent: _animCtrl, curve: Curves.easeInOut),
    );

    // Tunda sejenak agar transisi modal selesai, lalu force-reset & nyalakan kamera bersih
    Future.delayed(const Duration(milliseconds: 220), () {
      if (mounted) {
        _startCameraSafely();
      }
    });
  }

  /// Paksa lepas sesi kamera & textureId native yang mungkin masih menggantung dari buka sebelumnya
  Future<void> _forceResetNativeCamera() async {
    try {
      await MobileScannerPlatform.instance.stop();
    } catch (_) {}
    try {
      await _nativeChannel.invokeMethod<void>('stop', {'force': true});
    } catch (_) {}
  }

  Future<void> _startCameraSafely() async {
    if (!mounted || _isRestartingCamera) return;
    _isRestartingCamera = true;
    try {
      // 1. Pastikan tidak ada zombie textureId dari sesi scanner sebelumnya
      await _forceResetNativeCamera();
      if (!mounted) return;

      // 2. Mulai kamera HD
      await _scannerCtrl.start();
      if (!mounted) return;

      // 3. Jika gagal (karena start() menyimpan error di value.error, tidak melempar),
      //    otomatis fallback ke mode resolusi universal CameraX tanpa perlu klik ulang!
      final err = _scannerCtrl.value.error;
      if (err != null &&
          err.errorCode != MobileScannerErrorCode.permissionDenied &&
          err.errorCode != MobileScannerErrorCode.unsupported &&
          !_usedFallbackResolution) {
        _usedFallbackResolution = true;
        await _forceResetNativeCamera();
        await Future.delayed(const Duration(milliseconds: 220));
        if (!mounted) return;
        final oldCtrl = _scannerCtrl;
        _scannerCtrl = _createController(useHd: false);
        _scannerWidgetKey++;
        unawaited(oldCtrl.dispose());
        if (mounted) setState(() {});
        await Future.delayed(const Duration(milliseconds: 120));
        if (mounted) {
          await _scannerCtrl.start();
        }
      }
    } catch (_) {
      // Ditangani oleh errorBuilder MobileScanner
    } finally {
      _isRestartingCamera = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _restartCamera() async {
    if (!mounted || _isRestartingCamera) return;
    setState(() => _isRestartingCamera = true);
    try {
      await _forceResetNativeCamera();
      await Future.delayed(const Duration(milliseconds: 280));
      if (!mounted) return;

      final oldCtrl = _scannerCtrl;
      _usedFallbackResolution = true;
      _scannerCtrl = _createController(useHd: false);
      _scannerWidgetKey++;
      unawaited(oldCtrl.dispose());
      setState(() {});

      await Future.delayed(const Duration(milliseconds: 150));
      if (!mounted) return;
      await _scannerCtrl.start();
      if (_zoomScale > 0 && _scannerCtrl.value.isRunning) {
        await _scannerCtrl.setZoomScale(_zoomScale);
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _isRestartingCamera = false);
      }
    }
  }

  /// Fallback super-canggih: ambil foto barcode resolusi penuh lewat kamera bawaan HP lalu baca langsung
  Future<void> _scanDariFotoKamera() async {
    try {
      await _forceResetNativeCamera();
      final img = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 92,
      );
      if (img == null || !mounted) {
        unawaited(_startCameraSafely());
        return;
      }

      final capture = await _scannerCtrl.analyzeImage(img.path);
      if (!mounted) return;
      if (capture != null && capture.barcodes.isNotEmpty) {
        for (final b in capture.barcodes) {
          final raw = b.rawValue?.trim() ?? '';
          if (raw.isNotEmpty) {
            _prosesKodeBarcode(raw, fromCamera: true);
            return;
          }
        }
      }
      setState(() {
        _pesanError =
            'Barcode tidak terbaca di foto. Pastikan barcode fokus & terang lalu coba lagi.';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _pesanError = 'Gagal membaca barcode dari foto: $e';
        });
      }
    } finally {
      if (mounted && !_hasPoppedRaw) {
        unawaited(_startCameraSafely());
      }
    }
  }

  Future<void> _setZoom(double scale) async {
    setState(() => _zoomScale = scale);
    try {
      if (_scannerCtrl.value.isRunning) {
        await _scannerCtrl.setZoomScale(scale);
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(_startCameraSafely());
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      unawaited(_forceResetNativeCamera());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_forceResetNativeCamera());
    _scannerCtrl.dispose();
    _animCtrl.dispose();
    _barcodeInputCtrl.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onCameraDetect(BarcodeCapture capture) {
    if (!mounted || _hasPoppedRaw) return;
    final now = DateTime.now();

    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue?.trim() ?? '';
      if (raw.isEmpty) continue;

      if (!BarcodeValidator.isValidBarcode(raw, barcode.format)) {
        continue;
      }

      final withinWindow = now.difference(_candidateAt).inMilliseconds <= 750;
      if (_candidateCode == raw && withinWindow) {
        _candidateHits++;
      } else {
        _candidateCode = raw;
        _candidateHits = 1;
      }
      _candidateAt = now;

      final requiredHits = barcode.format == BarcodeFormat.qrCode ? 1 : 2;
      if (_candidateHits >= requiredHits) {
        _candidateHits = 0;
        _candidateCode = null;
        _prosesKodeBarcode(raw, fromCamera: true);
        break;
      }
    }
  }

  void _prosesKodeBarcode(String code, {bool fromCamera = false}) {
    final cleanCode = code.trim();
    if (cleanCode.isEmpty || _hasPoppedRaw) return;

    final now = DateTime.now();
    if (_lastCommittedCode == cleanCode &&
        now.difference(_lastCommittedAt).inMilliseconds < 950) {
      return;
    }
    _lastCommittedCode = cleanCode;
    _lastCommittedAt = now;

    if (fromCamera) {
      HapticFeedback.mediumImpact();
      setState(() => _isLockedFlash = true);
      Future.delayed(const Duration(milliseconds: 280), () {
        if (mounted) setState(() => _isLockedFlash = false);
      });
    }

    if (widget.onBarcodeRawTerdeteksi != null) {
      _hasPoppedRaw = true;
      widget.onBarcodeRawTerdeteksi!(cleanCode);
      setState(() {
        _pesanError = null;
        _terakhirDipindai = 'Barcode terkunci: $cleanCode';
      });
      Future.delayed(const Duration(milliseconds: 160), () {
        if (mounted) Navigator.pop(context);
      });
      return;
    }

    ItemKeranjang? ditemukan;
    String infoBatch = '';

    final qtyMap = widget.getQtyDiKeranjang?.call() ?? const <String, int>{};
    final barangKatalog = BarangStore.instance.pilihBatchPrioritas(
      barcodeAtauNama: cleanCode,
      qtyDiKeranjangById: qtyMap,
    );

    if (barangKatalog != null) {
      ditemukan = ItemKeranjang(
        id: barangKatalog.id,
        nama: barangKatalog.nama,
        harga: barangKatalog.hargaJual,
        jumlah: 1,
        satuan: barangKatalog.satuan,
      );
      if (barangKatalog.tglKedaluwarsa != null) {
        infoBatch =
            ' (Exp ${SimwarFormatter.tanggalPendek(barangKatalog.tglKedaluwarsa!)})';
      }
    } else {
      final idx = widget.katalog.indexWhere(
        (k) => k.nama.toLowerCase().contains(cleanCode.toLowerCase()),
      );
      if (idx != -1) {
        ditemukan = widget.katalog[idx];
      }
    }

    if (ditemukan != null) {
      widget.onBarangTerpindai(ditemukan);
      setState(() {
        _pesanError = null;
        _terakhirDipindai =
            '${ditemukan!.nama}$infoBatch dimasukkan ke keranjang!';
        _barcodeInputCtrl.clear();
      });
      _inputFocus.requestFocus();
    } else {
      setState(() {
        _pesanError = 'Kode batang "$cleanCode" tidak ditemukan di katalog.';
        _terakhirDipindai = null;
      });
    }
  }

  String _describeCameraError(MobileScannerException error) {
    final detail =
        error.errorDetails?.code ?? error.errorDetails?.message ?? '';
    final tag = detail.isNotEmpty
        ? '[${error.errorCode.name}: $detail]'
        : '[${error.errorCode.name}]';
    switch (error.errorCode) {
      case MobileScannerErrorCode.permissionDenied:
        return 'Izin kamera belum aktif. Aktifkan di Pengaturan lalu tekan Muat Ulang.\n$tag';
      case MobileScannerErrorCode.unsupported:
        return 'Kamera live tidak didukung perangkat ini. Gunakan Scan Foto atau input manual.\n$tag';
      case MobileScannerErrorCode.controllerAlreadyInitialized:
      case MobileScannerErrorCode.controllerDisposed:
      case MobileScannerErrorCode.controllerUninitialized:
      case MobileScannerErrorCode.genericError:
        return 'Kamera perlu dimuat ulang.\n$tag';
    }
  }

  Widget _buildZoomChip(String label, double scale) {
    final active = (_zoomScale - scale).abs() < 0.05;
    return GestureDetector(
      onTap: () => _setZoom(scale),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: active
              ? _hijauAksi
              : Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? Colors.greenAccent : Colors.white24,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            color: Colors.white,
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final daftarSampel = BarangStore.instance.semua.take(4).toList();

    return Container(
      height: MediaQuery.of(context).size.height * 0.90,
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          // Header Bar
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: _hijauMuda,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.qr_code_scanner,
                  color: _hijauAksi,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pemindai Barcode Pro',
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: _hijauTua,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'Validasi 2-Frame & GS1 · Scan Foto Tersedia',
                      style: GoogleFonts.inter(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w500,
                        color: _abuTeks,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  _isTorchOn ? Icons.flash_on : Icons.flash_off,
                  color: _isTorchOn ? _kuningAksen : _abuTeks,
                  size: 21,
                ),
                tooltip: 'Senter Kamera',
                onPressed: () {
                  if (_scannerCtrl.value.isRunning) {
                    _scannerCtrl.toggleTorch();
                    setState(() => _isTorchOn = !_isTorchOn);
                  }
                },
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.flip_camera_android,
                  color: _hijauTua,
                  size: 21,
                ),
                tooltip: 'Ganti Kamera',
                onPressed: () {
                  if (_scannerCtrl.value.isRunning) {
                    _scannerCtrl.switchCamera();
                  }
                },
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, color: _abuTeks, size: 22),
                tooltip: 'Tutup',
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // 1. Live Camera Viewfinder HD dengan ScanWindow fokus & kontrol Zoom
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Container(
              width: double.infinity,
              height: 255,
              color: Colors.black,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final boxWidth = constraints.maxWidth;
                  final boxHeight = constraints.maxHeight;
                  final reticleWidth = (boxWidth * 0.78).clamp(200.0, 290.0);
                  const reticleHeight = 136.0;
                  final scanRect = Rect.fromCenter(
                    center: Offset(boxWidth / 2, boxHeight / 2 - 8),
                    width: reticleWidth,
                    height: reticleHeight,
                  );

                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      MobileScanner(
                        key: ValueKey(_scannerWidgetKey),
                        controller: _scannerCtrl,
                        scanWindow: scanRect,
                        onDetect: _onCameraDetect,
                        placeholderBuilder: (context, child) {
                          return Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const SizedBox(
                                  width: 26,
                                  height: 26,
                                  child: CircularProgressIndicator(
                                    color: Colors.greenAccent,
                                    strokeWidth: 2.5,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  'Mengaktifkan kamera...',
                                  style: GoogleFonts.inter(
                                    color: Colors.white70,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                        errorBuilder: (context, error, child) {
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(
                                    Icons.videocam_off_outlined,
                                    color: Colors.white70,
                                    size: 28,
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _describeCameraError(error),
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.inter(
                                      color: Colors.white70,
                                      fontSize: 10.5,
                                      height: 1.3,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    alignment: WrapAlignment.center,
                                    children: [
                                      ElevatedButton.icon(
                                        onPressed: _isRestartingCamera
                                            ? null
                                            : _restartCamera,
                                        icon: const Icon(Icons.refresh, size: 15),
                                        label: Text(
                                          _isRestartingCamera
                                              ? 'Memuat...'
                                              : 'Muat Ulang',
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: _hijauAksi,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 7,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                        ),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: _scanDariFotoKamera,
                                        icon: const Icon(
                                          Icons.camera_alt_outlined,
                                          size: 15,
                                          color: Colors.white,
                                        ),
                                        label: Text(
                                          'Scan via Foto',
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                          ),
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          side: const BorderSide(
                                            color: Colors.white54,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 7,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),

                      // Overlay Kotak Pembidik Presisi (hanya tampil saat kamera berjalan)
                      ValueListenableBuilder<MobileScannerState>(
                        valueListenable: _scannerCtrl,
                        builder: (context, state, _) {
                          if (state.error != null) {
                            return const SizedBox.shrink();
                          }
                          return Stack(
                            children: [
                              Positioned.fromRect(
                                rect: scanRect,
                                child: IgnorePointer(
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: _isLockedFlash
                                            ? Colors.greenAccent
                                            : _hijauAksi,
                                        width: _isLockedFlash ? 3.5 : 2.5,
                                      ),
                                      color: _isLockedFlash
                                          ? Colors.greenAccent
                                              .withValues(alpha: 0.16)
                                          : Colors.transparent,
                                    ),
                                  ),
                                ),
                              ),
                              Positioned.fromRect(
                                rect: scanRect,
                                child: IgnorePointer(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    child: AnimatedBuilder(
                                      animation: _laserAnim,
                                      builder: (context, child) {
                                        return Align(
                                          alignment: Alignment(
                                            0,
                                            -1.0 + (2.0 * _laserAnim.value),
                                          ),
                                          child: Container(
                                            width: double.infinity,
                                            height: 2.2,
                                            decoration: BoxDecoration(
                                              color: _isLockedFlash
                                                  ? Colors.greenAccent
                                                  : _merahAksen,
                                              boxShadow: [
                                                BoxShadow(
                                                  color: (_isLockedFlash
                                                          ? Colors.greenAccent
                                                          : _merahAksen)
                                                      .withValues(alpha: 0.9),
                                                  blurRadius: 10,
                                                  spreadRadius: 1.5,
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),

                      // Bar Kontrol Zoom & Info di Bawah Kamera
                      Positioned(
                        left: 10,
                        right: 10,
                        bottom: 8,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            GestureDetector(
                              onTap: _scanDariFotoKamera,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: Colors.white24),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.camera_alt_outlined,
                                      color: Colors.greenAccent,
                                      size: 13,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      'Scan Foto',
                                      style: GoogleFonts.inter(
                                        color: Colors.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _buildZoomChip('1x', 0.0),
                                const SizedBox(width: 4),
                                _buildZoomChip('1.5x', 0.35),
                                const SizedBox(width: 4),
                                _buildZoomChip('2x', 0.65),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Pesan Feedback Berhasil
          if (_terakhirDipindai != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: _hijauMuda,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _hijauAksi.withValues(alpha: 0.4)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle, color: _hijauAksi, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _terakhirDipindai!,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _hijauTua,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          if (_pesanError != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFDE8E8),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, color: _merahAksen, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _pesanError!,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: _merahAksen,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // 2. Input Scanner Gun USB / Bluetooth / Manual
          TextField(
            controller: _barcodeInputCtrl,
            focusNode: _inputFocus,
            style: GoogleFonts.inter(
              color: _hijauTua,
              fontWeight: FontWeight.w600,
            ),
            onSubmitted: _prosesKodeBarcode,
            decoration: InputDecoration(
              hintText: 'Atau ketik angka barcode / gunakan scanner gun...',
              hintStyle: GoogleFonts.inter(
                fontSize: 12,
                color: _abuTeks.withValues(alpha: 0.7),
              ),
              prefixIcon: const Icon(Icons.barcode_reader, color: _hijauAksi),
              suffixIcon: IconButton(
                icon: const Icon(Icons.arrow_circle_right, color: _hijauAksi),
                onPressed: () => _prosesKodeBarcode(_barcodeInputCtrl.text),
              ),
              filled: true,
              fillColor: const Color(0xFFFBF8EE),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: _borderGaris),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: _hijauAksi, width: 2),
              ),
            ),
          ),
          const SizedBox(height: 10),

          // 3. Sampel Barcode Cepat
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Klik Cepat Barcode Barang Warung:',
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: _hijauTua,
              ),
            ),
          ),
          const SizedBox(height: 6),

          Expanded(
            child: GridView.builder(
              itemCount: daftarSampel.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                childAspectRatio: 1.6,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
              ),
              itemBuilder: (context, idx) {
                final item = daftarSampel[idx];
                return InkWell(
                  onTap: () => _prosesKodeBarcode(
                    item.barcode.isNotEmpty ? item.barcode : item.nama,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _borderGaris),
                      boxShadow: [
                        BoxShadow(
                          color: _hijauTua.withValues(alpha: 0.04),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          item.nama,
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: _hijauTua,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        if (item.barcode.isNotEmpty)
                          SimwarBarcodeWidget(
                            barcodeValue: item.barcode,
                            width: 120,
                            height: 34,
                            showText: true,
                          )
                        else
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF4EFE0),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Tanpa barcode',
                              style: GoogleFonts.inter(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: _abuTeks,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
