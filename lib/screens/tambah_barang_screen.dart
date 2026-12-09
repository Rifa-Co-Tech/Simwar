import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import '../models/barang_model.dart';
import '../models/notifikasi_model.dart';
import '../models/pengaturan_warung_model.dart';
import '../models/pengguna_model.dart';
import '../services/peringatan_service.dart';
import '../utils/formatters.dart';
import '../widgets/produk_image_widget.dart';
import '../widgets/scanner_modal.dart';

class _BatchFormEntry {
  String? existingId;
  final TextEditingController stokCtrl;
  DateTime? tglKedaluwarsa;

  _BatchFormEntry({
    this.existingId,
    String initialStok = '',
    this.tglKedaluwarsa,
  }) : stokCtrl = TextEditingController(text: initialStok);

  void dispose() {
    stokCtrl.dispose();
  }
}

/// SIMWAR — Tambah & Ubah Barang (Mendukung 1 atau Multi-Batch Tanggal Kedaluwarsa FEFO)
/// Figma node: 2010:885 (Tambah) & 2010:915 (Ubah)
class TambahBarangScreen extends StatefulWidget {
  final BarangModel? barangEdit;
  final PenggunaModel? pengguna;

  const TambahBarangScreen({
    super.key,
    this.barangEdit,
    this.pengguna,
  });

  @override
  State<TambahBarangScreen> createState() => _TambahBarangScreenState();
}

class _TambahBarangScreenState extends State<TambahBarangScreen> {
  static const Color _bgLayar = Color(0xFFF4EFE0);
  static const Color _hijauTua = Color(0xFF14372D);
  static const Color _hijauAksi = Color(0xFF23794F);
  static const Color _hijauMuda = Color(0xFFE3EFE8);
  static const Color _abuTeks = Color(0xFF6E7468);
  static const Color _borderGaris = Color(0xFFE4DCC3);
  static const Color _borderInput = Color(0xFFCFC7AA);
  static const Color _merahAksen = Color(0xFFC8401E);

  late final TextEditingController _namaCtrl;
  late final TextEditingController _barcodeCtrl;
  late final TextEditingController _hargaBeliCtrl;
  late final TextEditingController _hargaJualCtrl;
  late final TextEditingController _batasMinCtrl;

  final List<_BatchFormEntry> _batches = [];
  final Set<String> _initialBatchIds = {};

  static const List<String> _daftarKategori = [
    'Makanan',
    'Minuman',
    'Sembako',
    'Rokok',
    'Alat mandi',
    'Skincare',
    'Lainnya',
  ];

  String _kategori = 'Makanan';
  bool _isTitipan = false;
  bool _isSaving = false;
  bool _fotoDihapus = false;

  bool get _isEdit => widget.barangEdit != null;

  int get _totalStokSemuaBatch => _batches.fold<int>(
        0,
        (sum, b) => sum + (int.tryParse(b.stokCtrl.text.trim()) ?? 0),
      );

  @override
  void initState() {
    super.initState();
    final b = widget.barangEdit;
    final batasDefault = PengaturanStore.instance.pengaturan.batasStokDefault;
    _namaCtrl = TextEditingController(text: b?.nama ?? '');
    _barcodeCtrl = TextEditingController(text: b?.barcode ?? '');
    _hargaBeliCtrl =
        TextEditingController(text: b != null ? b.hargaBeli.toString() : '');
    _hargaJualCtrl =
        TextEditingController(text: b != null ? b.hargaJual.toString() : '');
    _batasMinCtrl =
        TextEditingController(text: (b?.batasMin ?? batasDefault).toString());

    final katAwal = b?.kategori.trim() ?? 'Makanan';
    if (_daftarKategori.contains(katAwal)) {
      _kategori = katAwal;
    } else if (katAwal.toLowerCase().contains('kosmetik')) {
      _kategori = 'Skincare';
    } else {
      _kategori = 'Lainnya';
    }
    _isTitipan = b?.isTitipan ?? false;
    if (b?.fotoPath != null && b!.fotoPath!.isNotEmpty) {
      _existingFotoPath = b.fotoPath!;
    }

    if (b != null) {
      final siblings = BarangStore.instance.cariSemuaBatchSejenis(b);
      if (siblings.isNotEmpty) {
        for (final s in siblings) {
          _initialBatchIds.add(s.id);
          _batches.add(
            _BatchFormEntry(
              existingId: s.id,
              initialStok: s.stok.toString(),
              tglKedaluwarsa: s.tglKedaluwarsa,
            ),
          );
          if ((_existingFotoPath == null || _existingFotoPath!.isEmpty) &&
              s.fotoPath != null &&
              s.fotoPath!.isNotEmpty) {
            _existingFotoPath = s.fotoPath!;
          }
        }
      } else {
        _initialBatchIds.add(b.id);
        _batches.add(
          _BatchFormEntry(
            existingId: b.id,
            initialStok: b.stok.toString(),
            tglKedaluwarsa: b.tglKedaluwarsa,
          ),
        );
      }
    } else {
      _batches.add(_BatchFormEntry(initialStok: ''));
    }
  }

  @override
  void dispose() {
    _namaCtrl.dispose();
    _barcodeCtrl.dispose();
    _hargaBeliCtrl.dispose();
    _hargaJualCtrl.dispose();
    _batasMinCtrl.dispose();
    for (final b in _batches) {
      b.dispose();
    }
    super.dispose();
  }

  String? _existingFotoPath;
  XFile? _fotoBarang;
  final ImagePicker _picker = ImagePicker();

  bool get _adaFoto =>
      _fotoBarang != null ||
      (_existingFotoPath != null && _existingFotoPath!.isNotEmpty);

  Widget _buildFotoPreview() {
    if (_fotoBarang != null) {
      return kIsWeb
          ? Image.network(
              _fotoBarang!.path,
              width: double.infinity,
              height: 120,
              fit: BoxFit.cover,
            )
          : Image.file(
              File(_fotoBarang!.path),
              width: double.infinity,
              height: 120,
              fit: BoxFit.cover,
            );
    }
    final path = _existingFotoPath ?? '';
    if (ProdukImageHelper.isDataUri(path)) {
      final bytes = ProdukImageHelper.decodeDataUri(path);
      if (bytes != null) {
        return Image.memory(
          bytes,
          width: double.infinity,
          height: 120,
          fit: BoxFit.cover,
        );
      }
    }
    if (kIsWeb || path.startsWith('http://') || path.startsWith('https://')) {
      return Image.network(
        path,
        width: double.infinity,
        height: 120,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => const Center(
          child: Icon(Icons.broken_image_outlined, color: _abuTeks),
        ),
      );
    }
    return Image.file(
      File(path),
      width: double.infinity,
      height: 120,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => const Center(
        child: Icon(Icons.broken_image_outlined, color: _abuTeks),
      ),
    );
  }

  void _bukaKameraScanBarcode() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => PindaiBarcodeModal(
        katalog: const [],
        onBarangTerpindai: (_) {},
        onBarcodeRawTerdeteksi: (barcode) {
          setState(() {
            _barcodeCtrl.text = barcode;
          });
        },
      ),
    );
  }

  Future<void> _pilihTanggalBatch(int index) async {
    final current = _batches[index].tglKedaluwarsa;
    final firstDate = DateTime(2020, 1, 1);
    final lastDate = DateTime.now().add(const Duration(days: 365 * 10));
    DateTime initial = current ?? DateTime.now().add(const Duration(days: 180));
    if (initial.isBefore(firstDate)) initial = firstDate;
    if (initial.isAfter(lastDate)) initial = lastDate;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstDate,
      lastDate: lastDate,
      builder: (context, child) {
        return Theme(
          data: ThemeData.light().copyWith(
            colorScheme: const ColorScheme.light(primary: _hijauAksi),
          ),
          child: child!,
        );
      },
    );
    if (picked != null && mounted) {
      setState(() {
        _batches[index].tglKedaluwarsa =
            DateTime(picked.year, picked.month, picked.day);
      });
    }
  }

  void _tambahBatchBaru() {
    setState(() {
      _batches.add(
        _BatchFormEntry(
          initialStok: '1',
          tglKedaluwarsa: null,
        ),
      );
    });
  }

  void _hapusBatchRow(int index) {
    if (_batches.length <= 1) return;
    setState(() {
      final removed = _batches.removeAt(index);
      removed.dispose();
    });
  }

  void _pilihFotoBarangDialog() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Foto Produk Barang',
              style: GoogleFonts.inter(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: _hijauTua,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Ambil foto kemasan barang atau pilih dari galeri HP',
              style: GoogleFonts.inter(fontSize: 13, color: _abuTeks),
            ),
            const SizedBox(height: 20),
            ListTile(
              leading: const CircleAvatar(
                backgroundColor: Color(0xFFE3EFE8),
                child: Icon(Icons.camera_alt, color: _hijauAksi),
              ),
              title: Text(
                'Buka Kamera HP',
                style: GoogleFonts.inter(fontWeight: FontWeight.w600),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                final img = await _picker.pickImage(
                  source: ImageSource.camera,
                  maxWidth: 640,
                  maxHeight: 640,
                  imageQuality: 70,
                );
                if (img != null) {
                  setState(() {
                    _fotoBarang = img;
                    _fotoDihapus = false;
                  });
                }
              },
            ),
            ListTile(
              leading: const CircleAvatar(
                backgroundColor: Color(0xFFE3EFE8),
                child: Icon(Icons.photo_library, color: _hijauAksi),
              ),
              title: Text(
                'Pilih dari Galeri HP',
                style: GoogleFonts.inter(fontWeight: FontWeight.w600),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                final img = await _picker.pickImage(
                  source: ImageSource.gallery,
                  maxWidth: 640,
                  maxHeight: 640,
                  imageQuality: 70,
                );
                if (img != null) {
                  setState(() {
                    _fotoBarang = img;
                    _fotoDihapus = false;
                  });
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _simpanBarang() async {
    if (_isSaving) return;
    final nama = _namaCtrl.text.trim();
    if (nama.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Nama barang tidak boleh kosong'),
          backgroundColor: _merahAksen,
        ),
      );
      return;
    }

    final beli = int.tryParse(_hargaBeliCtrl.text.trim()) ?? 0;
    final jual = int.tryParse(_hargaJualCtrl.text.trim()) ?? 0;
    if (jual <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Harga jual harus diisi lebih dari Rp 0'),
          backgroundColor: _merahAksen,
        ),
      );
      return;
    }

    // Jika mode multi-batch (>1 baris), pastikan tanggal kedaluwarsa antar batch berbeda atau diisi jelas
    if (_batches.length > 1) {
      final emptyDateCount =
          _batches.where((b) => b.tglKedaluwarsa == null).length;
      if (emptyDateCount > 1) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Pilih tanggal kedaluwarsa untuk setiap batch tambahan agar tidak tergabung.',
            ),
            backgroundColor: _merahAksen,
          ),
        );
        return;
      }
    }

    final batasDefault = PengaturanStore.instance.pengaturan.batasStokDefault;
    final batas = int.tryParse(_batasMinCtrl.text.trim()) ?? batasDefault;
    final barcodeClean = _barcodeCtrl.text.trim();

    setState(() => _isSaving = true);
    try {
      String? savedFotoPath = _fotoDihapus ? null : _existingFotoPath;
      if (_fotoBarang != null) {
        savedFotoPath = await ProdukImageHelper.simpanFotoPermanen(
          _fotoBarang!,
          prefix: 'produk',
        );
      }

      // Gabungkan batch yang memiliki tanggal kedaluwarsa sama persis agar stoknya dijumlahkan aman
      final Map<String, ({String? existingId, int stok, DateTime? exp})>
          mergedByExp = {};
      for (final b in _batches) {
        final key = BarangStore.expKey(b.tglKedaluwarsa);
        final stokVal = int.tryParse(b.stokCtrl.text.trim()) ?? 0;
        if (mergedByExp.containsKey(key)) {
          final prev = mergedByExp[key]!;
          mergedByExp[key] = (
            existingId: prev.existingId ?? b.existingId,
            stok: prev.stok + stokVal,
            exp: prev.exp ?? b.tglKedaluwarsa,
          );
        } else {
          mergedByExp[key] = (
            existingId: b.existingId,
            stok: stokVal,
            exp: b.tglKedaluwarsa,
          );
        }
      }

      final Set<String> retainedIds = {};
      final baseTs = DateTime.now().millisecondsSinceEpoch;
      int seq = 0;

      for (final entry in mergedByExp.values) {
        seq++;
        if (entry.existingId != null && entry.existingId!.isNotEmpty) {
          retainedIds.add(entry.existingId!);
          final existingModel =
              BarangStore.instance.cariById(entry.existingId!);
          final targetModel = existingModel ??
              BarangModel(
                id: entry.existingId!,
                nama: nama,
                barcode: barcodeClean,
                kategori: _kategori,
                hargaBeli: beli,
                hargaJual: jual,
                stok: entry.stok,
                batasMin: batas,
              );
          targetModel.nama = nama;
          targetModel.barcode = barcodeClean;
          targetModel.kategori = _kategori;
          targetModel.hargaBeli = beli;
          targetModel.hargaJual = jual;
          targetModel.batasMin = batas;
          targetModel.stok = entry.stok;
          targetModel.isTitipan = _isTitipan;
          targetModel.tglKedaluwarsa = entry.exp;
          targetModel.fotoPath = savedFotoPath;
          await BarangStore.instance.ubahBarangAsync(targetModel);
        } else {
          final newBarang = BarangModel(
            id: seq == 1 ? baseTs.toString() : '${baseTs}_b$seq',
            nama: nama,
            barcode: barcodeClean,
            kategori: _kategori,
            hargaBeli: beli,
            hargaJual: jual,
            stok: entry.stok,
            batasMin: batas,
            isTitipan: _isTitipan,
            tglKedaluwarsa: entry.exp,
            fotoPath: savedFotoPath,
          );
          await BarangStore.instance.tambahBarangAsync(newBarang);
        }
      }

      // Hapus batch lama yang dihapus pengguna dari daftar multi-batch saat Ubah Barang
      for (final oldId in _initialBatchIds) {
        if (!retainedIds.contains(oldId)) {
          await BarangStore.instance.hapusBarangAsync(oldId);
          NotifikasiStore.instance.sinkronNotifikasiStokBarang(
            barangId: oldId,
            namaBarang: nama,
            notifBaru: null,
          );
          NotifikasiStore.instance.sinkronNotifikasiKedaluwarsaBarang(
            barangId: oldId,
            namaBarang: nama,
            notifBaru: null,
          );
        }
      }

      PeringatanService.instance.periksaSemuaPeringatan();

      if (!mounted) return;
      final jmlBatch = mergedByExp.length;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            jmlBatch > 1
                ? 'Barang berhasil disimpan ($jmlBatch batch kedaluwarsa aktif)!'
                : (_isEdit
                    ? 'Data barang berhasil diperbarui!'
                    : 'Barang baru berhasil ditambahkan!'),
          ),
          backgroundColor: _hijauAksi,
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _hapusBarang() async {
    final target = widget.barangEdit;
    if (target == null || _isSaving) return;

    final idsToDelete =
        _initialBatchIds.isNotEmpty ? _initialBatchIds.toList() : [target.id];
    final isMulti = idsToDelete.length > 1;

    final konfirmasi = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Hapus Barang?',
          style:
              GoogleFonts.inter(fontWeight: FontWeight.w700, color: _hijauTua),
        ),
        content: Text(
          isMulti
              ? 'Seluruh ${idsToDelete.length} batch kedaluwarsa untuk "${target.nama}" akan dihapus permanen dari katalog warung.'
              : 'Barang "${target.nama}" akan dihapus permanen dari katalog warung.',
          style: GoogleFonts.inter(fontSize: 13, color: _abuTeks),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Batal', style: GoogleFonts.inter(color: _abuTeks)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: _merahAksen,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (konfirmasi != true || !mounted) return;
    setState(() => _isSaving = true);
    try {
      for (final id in idsToDelete) {
        await BarangStore.instance.hapusBarangAsync(id);
        NotifikasiStore.instance.sinkronNotifikasiStokBarang(
          barangId: id,
          namaBarang: target.nama,
          notifBaru: null,
        );
        NotifikasiStore.instance.sinkronNotifikasiKedaluwarsaBarang(
          barangId: id,
          namaBarang: target.nama,
          notifBaru: null,
        );
      }
      PeringatanService.instance.periksaSemuaPeringatan();
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Barang berhasil dihapus dari katalog.'),
          backgroundColor: _merahAksen,
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Widget _buildSingleExpirySection() {
    final batch = _batches.first;
    final tgl = batch.tglKedaluwarsa;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          onTap: () => _pilihTanggalBatch(0),
          child: Container(
            height: 50,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: tgl != null ? _hijauAksi : _borderInput,
                width: tgl != null ? 1.5 : 1.0,
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      const Icon(
                        Icons.calendar_today_outlined,
                        size: 18,
                        color: _hijauAksi,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          tgl != null
                              ? SimwarFormatter.tanggalPendek(tgl)
                              : 'Pilih tanggal kedaluwarsa produk...',
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight:
                                tgl != null ? FontWeight.w600 : FontWeight.w400,
                            color: tgl != null ? _hijauTua : _abuTeks,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                if (tgl != null)
                  GestureDetector(
                    onTap: () => setState(() => batch.tglKedaluwarsa = null),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade200,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.close,
                        size: 14,
                        color: Colors.black54,
                      ),
                    ),
                  )
                else
                  const Icon(Icons.arrow_drop_down, color: _abuTeks),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: InkWell(
            onTap: _tambahBatchBaru,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _hijauMuda,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _hijauAksi.withValues(alpha: 0.35)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.add_circle_outline,
                    size: 16,
                    color: _hijauAksi,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Tambah tanggal kedaluwarsa lain (Multi-Batch)',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _hijauAksi,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMultiBatchExpirySection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...List.generate(_batches.length, (idx) {
          final entry = _batches[idx];
          final tgl = entry.tglKedaluwarsa;
          int? sisaHari;
          if (tgl != null) {
            final now = DateTime.now();
            final today = DateTime(now.year, now.month, now.day);
            sisaHari =
                DateTime(tgl.year, tgl.month, tgl.day).difference(today).inDays;
          }

          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: tgl != null ? _hijauAksi : _borderInput,
                width: tgl != null ? 1.4 : 1.0,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: _hijauMuda,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Batch ${idx + 1}',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: _hijauTua,
                            ),
                          ),
                        ),
                        if (sisaHari != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: sisaHari < 0
                                  ? const Color(0xFFF7E1DA)
                                  : (sisaHari <= 30
                                      ? const Color(0xFFFDF0CF)
                                      : _hijauMuda),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              sisaHari < 0
                                  ? 'Lewat ${-sisaHari} hr'
                                  : (sisaHari == 0
                                      ? 'Hari ini!'
                                      : '$sisaHari hr lagi'),
                              style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: sisaHari < 0
                                    ? _merahAksen
                                    : (sisaHari <= 30
                                        ? const Color(0xFF7A5200)
                                        : _hijauAksi),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    GestureDetector(
                      onTap: () => _hapusBatchRow(idx),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.delete_outline,
                            size: 16,
                            color: _merahAksen,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            'Hapus batch',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: _merahAksen,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    SizedBox(
                      width: 112,
                      child: Container(
                        height: 46,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFBF8EE),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _borderInput),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.centerLeft,
                        child: TextField(
                          controller: entry.stokCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: _hijauTua,
                          ),
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            hintText: 'Stok',
                            suffixText: 'pcs',
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _pilihTanggalBatch(idx),
                        child: Container(
                          height: 46,
                          decoration: BoxDecoration(
                            color: const Color(0xFFFBF8EE),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: tgl != null ? _hijauAksi : _borderInput,
                            ),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.calendar_today_outlined,
                                size: 16,
                                color: _hijauAksi,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  tgl != null
                                      ? SimwarFormatter.tanggalPendek(tgl)
                                      : 'Pilih tgl kedaluwarsa...',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: tgl != null
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                    color: tgl != null ? _hijauTua : _abuTeks,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (tgl != null)
                                GestureDetector(
                                  onTap: () => setState(
                                    () => entry.tglKedaluwarsa = null,
                                  ),
                                  child: const Icon(
                                    Icons.close,
                                    size: 15,
                                    color: Colors.black54,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        }),
        Align(
          alignment: Alignment.centerLeft,
          child: InkWell(
            onTap: _tambahBatchBaru,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _hijauMuda,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _hijauAksi.withValues(alpha: 0.35)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.add_circle_outline,
                    size: 16,
                    color: _hijauAksi,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Tambah batch kedaluwarsa lagi',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _hijauAksi,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMultiBatch = _batches.length > 1;

    return Scaffold(
      backgroundColor: _bgLayar,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 30),
          physics: const BouncingScrollPhysics(),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ── Top Bar ──────────────────────────────────────────────
                  Row(
                    children: [
                      GestureDetector(
                        onTap: () => Navigator.pop(context),
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: _borderGaris),
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.arrow_back_ios_new,
                              size: 18,
                              color: _hijauTua,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Text(
                        _isEdit ? 'Ubah barang' : 'Tambah barang',
                        style: GoogleFonts.inter(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: _hijauTua,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  // ── Foto Produk (Kamera HP / Galeri) ─────────────────────
                  GestureDetector(
                    onTap: _pilihFotoBarangDialog,
                    child: Container(
                      height: 120,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _adaFoto ? _hijauAksi : _borderInput,
                          width: _adaFoto ? 2 : 1,
                        ),
                      ),
                      child: _adaFoto
                          ? Stack(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(15),
                                  child: _buildFotoPreview(),
                                ),
                                Positioned(
                                  top: 8,
                                  right: 8,
                                  child: GestureDetector(
                                    onTap: () => setState(() {
                                      _fotoBarang = null;
                                      _existingFotoPath = null;
                                      _fotoDihapus = true;
                                    }),
                                    child: Container(
                                      padding: const EdgeInsets.all(4),
                                      decoration: const BoxDecoration(
                                        color: Colors.black54,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.close,
                                        color: Colors.white,
                                        size: 16,
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  bottom: 8,
                                  right: 8,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _hijauTua.withValues(alpha: 0.85),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.edit,
                                          color: Colors.white,
                                          size: 12,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          'Ganti Foto',
                                          style: GoogleFonts.inter(
                                            fontSize: 10,
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFE3EFE8),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.camera_alt,
                                    color: _hijauAksi,
                                    size: 24,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Foto Produk (Kamera HP / Galeri)',
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: _hijauTua,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Sentuh untuk mengambil foto produk fisik',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    color: _abuTeks,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // ── 1. Nama Barang ───────────────────────────────────────
                  Text(
                    'Nama barang',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: _abuTeks,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    height: 50,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _borderInput),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.centerLeft,
                    child: TextField(
                      controller: _namaCtrl,
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: _hijauTua,
                      ),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        hintText: 'Contoh: Indomie Goreng Spesial',
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // ── 1b. Kategori Barang ──────────────────────────────────
                  Text(
                    'Kategori barang',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: _abuTeks,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _daftarKategori.map((kat) {
                      final bool isSelected = _kategori == kat;
                      return GestureDetector(
                        onTap: () => setState(() => _kategori = kat),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: isSelected ? _hijauAksi : Colors.white,
                            borderRadius: BorderRadius.circular(17),
                            border: Border.all(
                              color: isSelected ? _hijauAksi : _borderInput,
                              width: isSelected ? 1.5 : 1.0,
                            ),
                          ),
                          child: Text(
                            kat,
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: isSelected ? Colors.white : _hijauTua,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 18),

                  // ── 2. Kode Batang & Tombol Scan ──────────────────────────
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Kode batang (Barcode)',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: _abuTeks,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: _hijauMuda,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'Opsional',
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: _hijauAksi,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    height: 50,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _borderGaris),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _barcodeCtrl,
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: _hijauTua,
                            ),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              hintText:
                                  'Pindai atau kosongkan jika tidak ada barcode',
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: _bukaKameraScanBarcode,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: _hijauAksi, width: 1.5),
                            ),
                            child: Text(
                              'Scan',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _hijauAksi,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  // ── 3. Harga Beli & Harga Jual ───────────────────────────
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Harga beli',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: _abuTeks,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              height: 50,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: _borderInput),
                              ),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              alignment: Alignment.centerLeft,
                              child: TextField(
                                controller: _hargaBeliCtrl,
                                keyboardType: TextInputType.number,
                                style: GoogleFonts.inter(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: _hijauTua,
                                ),
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  prefixText: 'Rp ',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Harga jual',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: _abuTeks,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              height: 50,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: _borderInput),
                              ),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              alignment: Alignment.centerLeft,
                              child: TextField(
                                controller: _hargaJualCtrl,
                                keyboardType: TextInputType.number,
                                style: GoogleFonts.inter(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: _hijauTua,
                                ),
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  prefixText: 'Rp ',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // ── 4. Batas Stok Minimum & Stok Saat Ini ─────────────────
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Batas stok minimum',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: _abuTeks,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              height: 50,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: _borderInput),
                              ),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              alignment: Alignment.centerLeft,
                              child: TextField(
                                controller: _batasMinCtrl,
                                keyboardType: TextInputType.number,
                                style: GoogleFonts.inter(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: _hijauTua,
                                ),
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  suffixText: 'pcs',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isMultiBatch
                                  ? 'Total stok (${_batches.length} batch)'
                                  : 'Stok saat ini',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: _abuTeks,
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (isMultiBatch)
                              Container(
                                height: 50,
                                decoration: BoxDecoration(
                                  color: _hijauMuda,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: _hijauAksi),
                                ),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  '$_totalStokSemuaBatch pcs',
                                  style: GoogleFonts.inter(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: _hijauTua,
                                  ),
                                ),
                              )
                            else
                              Container(
                                height: 50,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: _borderInput),
                                ),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                alignment: Alignment.centerLeft,
                                child: TextField(
                                  controller: _batches.first.stokCtrl,
                                  keyboardType: TextInputType.number,
                                  style: GoogleFonts.inter(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    color: _hijauTua,
                                  ),
                                  decoration: const InputDecoration(
                                    border: InputBorder.none,
                                    suffixText: 'pcs',
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // ── 5. Tanggal Kedaluwarsa (1 atau Multi-Batch FEFO) ──────
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        isMultiBatch
                            ? 'Daftar batch kedaluwarsa (FEFO)'
                            : 'Tanggal kedaluwarsa (Expired)',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: _abuTeks,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: _hijauMuda,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          isMultiBatch
                              ? '${_batches.length} Batch Aktif'
                              : 'Opsional',
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: _hijauAksi,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (isMultiBatch)
                    _buildMultiBatchExpirySection()
                  else
                    _buildSingleExpirySection(),
                  const SizedBox(height: 22),

                  // ── 6. Barang Titipan Warga (Card Switch) ────────────────
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: _borderGaris),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Barang titipan warga',
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: _hijauTua,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Dicatat terpisah dari pasokan distributor',
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  color: _abuTeks,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: _isTitipan,
                          activeColor: _hijauAksi,
                          onChanged: (val) => setState(() => _isTitipan = val),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 36),

                  // ── Tombol Simpan Barang ─────────────────────────────────
                  SizedBox(
                    height: 54,
                    child: ElevatedButton(
                      onPressed: _isSaving ? null : _simpanBarang,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _hijauAksi,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(27),
                        ),
                      ),
                      child: _isSaving
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              'Simpan barang',
                              style: GoogleFonts.inter(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                  if (_isEdit) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        onPressed: _isSaving ? null : _hapusBarang,
                        icon: const Icon(
                          Icons.delete_outline,
                          color: _merahAksen,
                        ),
                        label: Text(
                          'Hapus barang',
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: _merahAksen,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: _merahAksen),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
