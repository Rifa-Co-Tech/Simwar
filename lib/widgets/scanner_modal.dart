import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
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
    // Dari kanan ke kiri (tanpa digit terakhir), bobot bergantian 3 dan 1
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
        // Code128 / Code39 dll: minimal 4 karakter non-whitespace
        return clean.length >= 4;
    }
  }
}

/// SIMWAR — Modal Pemindai Barcode Pro (Kamera HD 720p, Validasi 2-Frame & GS1 Checksum, Zoom, Senter & Scanner USB)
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

  late AnimationController _animCtrl;
  late Animation<double> _laserAnim;
  final TextEditingController _barcodeInputCtrl = TextEditingController();
  final FocusNode _inputFocus = FocusNode();

  // Konfigurasi Pro: HD 720p + Unrestricted FPS + Format Retail Indonesia (kurangi noise misread)
  final MobileScannerController _scannerCtrl = MobileScannerController(
    autoStart: false,
    facing: CameraFacing.back,
    detectionSpeed: DetectionSpeed.unrestricted,
    cameraResolution: const Size(1280, 720),
    formats: const [
      BarcodeFormat.ean13,
      BarcodeFormat.ean8,
      BarcodeFormat.upcA,
      BarcodeFormat.upcE,
      BarcodeFormat.code128,
      BarcodeFormat.code39,
      BarcodeFormat.qrCode,
    ],
  );

  bool _isTorchOn = false;
  bool _isRestartingCamera = false;
  bool _isLockedFlash = false;
  bool _hasPoppedRaw = false;
  double _zoomScale = 0.0; // 0.0 (1x), 0.35 (1.5x), 0.65 (2x)
  String? _pesanError;
  String? _terakhirDipindai;

  // Anti-salah baca: verifikasi 2 frame identik beruntun (~0.06 detik di 30fps)
  String? _candidateCode;
  int _candidateHits = 0;
  DateTime _candidateAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Cooldown cerdas: cepat untuk barang berbeda, tahan 950ms untuk kode sama
  String? _lastCommittedCode;
  DateTime _lastCommittedAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);

    _laserAnim = Tween<double>(begin: 0.08, end: 0.92).animate(
      CurvedAnimation(parent: _animCtrl, curve: Curves.easeInOut),
    );

    // Tunda sejenak agar transisi modal / pelepasan kamera sebelumnya selesai bersih
    Future.delayed(const Duration(milliseconds: 220), () {
      if (mounted) {
        _startCameraSafely();
      }
    });
  }

  Future<void> _startCameraSafely() async {
    if (!mounted || _isRestartingCamera) return;
    _isRestartingCamera = true;
    try {
      await _scannerCtrl.start();
    } on MobileScannerException catch (e) {
      if (e.errorCode == MobileScannerErrorCode.controllerAlreadyInitialized) {
        try {
          await _scannerCtrl.stop();
          await Future.delayed(const Duration(milliseconds: 200));
          if (mounted) await _scannerCtrl.start();
        } catch (_) {}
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
      await _scannerCtrl.stop();
      await Future.delayed(const Duration(milliseconds: 250));
      if (mounted) {
        await _scannerCtrl.start();
        if (_zoomScale > 0) {
          await _scannerCtrl.setZoomScale(_zoomScale);
        }
      }
    } catch (_) {} finally {
      if (mounted) {
        setState(() => _isRestartingCamera = false);
      }
    }
  }

  Future<void> _setZoom(double scale) async {
    setState(() => _zoomScale = scale);
    try {
      await _scannerCtrl.setZoomScale(scale);
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(_startCameraSafely());
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      unawaited(_scannerCtrl.stop());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_scannerCtrl.stop());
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

      // 1. Validasi format & checksum GS1 (tolak angka rusak/terpotong)
      if (!BarcodeValidator.isValidBarcode(raw, barcode.format)) {
        continue;
      }

      // 2. Konsensus 2 frame identik dalam 750ms (hilangkan salah baca 1-frame)
      final withinWindow = now.difference(_candidateAt).inMilliseconds <= 750;
      if (_candidateCode == raw && withinWindow) {
        _candidateHits++;
      } else {
        _candidateCode = raw;
        _candidateHits = 1;
      }
      _candidateAt = now;

      // QR Code sudah punya error-correction internal (Reed-Solomon),
      // sedangkan barcode garis 1D (EAN/UPC/Code128) wajib 2 frame identik.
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

    // Cooldown cerdas: tahan 950ms jika kode sama persis, tapi langsung proses jika kode berbeda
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

    // Mode input barcode (Tambah / Ubah Barang)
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

    // Mode Kasir: cari di katalog barang berdasarkan prioritas FEFO (kedaluwarsa terdekat) & stok terkecil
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
    switch (error.errorCode) {
      case MobileScannerErrorCode.permissionDenied:
        return 'Izin kamera belum aktif. Pilih "Izinkan" di pengaturan aplikasi lalu tekan Muat Ulang.';
      case MobileScannerErrorCode.unsupported:
        return 'Perangkat atau browser ini tidak mendukung kamera langsung.';
      case MobileScannerErrorCode.controllerAlreadyInitialized:
      case MobileScannerErrorCode.controllerDisposed:
      case MobileScannerErrorCode.controllerUninitialized:
      case MobileScannerErrorCode.genericError:
        return 'Kamera sedang menyiapkan atau dipakai aplikasi lain. Tekan Muat Ulang Kamera.';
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
          // Header Bar (Expanded title agar tombol tutup tidak pernah terpotong)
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
                      'HD 720p · Validasi 2-Frame & GS1',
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
                  _scannerCtrl.toggleTorch();
                  setState(() => _isTorchOn = !_isTorchOn);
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
                onPressed: () => _scannerCtrl.switchCamera(),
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
                      // Feed Kamera HP Asli (HD 720p + ScanWindow presisi)
                      MobileScanner(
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
                                  'Mengaktifkan kamera HD...',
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
                                horizontal: 20,
                                vertical: 14,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(
                                    Icons.videocam_off_outlined,
                                    color: Colors.white70,
                                    size: 32,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _describeCameraError(error),
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.inter(
                                      color: Colors.white70,
                                      fontSize: 11,
                                      height: 1.35,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  ElevatedButton.icon(
                                    onPressed: _isRestartingCamera
                                        ? null
                                        : _restartCamera,
                                    icon: const Icon(Icons.refresh, size: 16),
                                    label: Text(
                                      _isRestartingCamera
                                          ? 'Memuat...'
                                          : 'Muat Ulang Kamera',
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _hijauAksi,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 8,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),

                      // Overlay Kotak Pembidik Presisi (Positioned langsung di bawah Stack)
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
                                  ? Colors.greenAccent.withValues(alpha: 0.16)
                                  : Colors.transparent,
                            ),
                          ),
                        ),
                      ),

                      // Garis Laser Pemindai Animasi di dalam Kotak Pembidik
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

                      // Bar Kontrol Zoom & Info di Bawah Kamera
                      Positioned(
                        left: 10,
                        right: 10,
                        bottom: 8,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.62),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.center_focus_strong,
                                    color: Colors.greenAccent,
                                    size: 13,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    'Posisikan barcode di kotak',
                                    style: GoogleFonts.inter(
                                      color: Colors.white,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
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
