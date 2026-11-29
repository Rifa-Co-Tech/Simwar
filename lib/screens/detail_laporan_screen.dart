import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/barang_model.dart';
import '../models/laporan_model.dart';
import '../models/notifikasi_model.dart';
import '../services/cloud_sync_service.dart';
import '../services/peringatan_service.dart';
import '../widgets/produk_image_widget.dart';

class DetailLaporanScreen extends StatefulWidget {
  final String idLaporan;
  final String judul;
  final String pengirim;
  final String waktu;
  final String pesan;
  final String namaBarang;
  final int sisaStok;
  final String statusAwal;
  final bool isPemilik;

  const DetailLaporanScreen({
    super.key,
    this.idLaporan = '',
    this.judul = 'Laporan Warung',
    this.pengirim = 'Penjaga',
    this.waktu = '-',
    this.pesan = '',
    this.namaBarang = '',
    this.sisaStok = 0,
    this.statusAwal = 'Baru',
    this.isPemilik = false,
  });

  @override
  State<DetailLaporanScreen> createState() => _DetailLaporanScreenState();
}

class _DetailLaporanScreenState extends State<DetailLaporanScreen> {
  static const Color _kremBg = Color(0xFFF4EFE0);
  static const Color _hijauTua = Color(0xFF14372D);
  static const Color _hijauUtama = Color(0xFF23794F);
  static const Color _merahBata = Color(0xFFC8401E);
  static const Color _abuTeks = Color(0xFF6E7468);
  static const Color _garisBorder = Color(0xFFE4DCC3);
  static const Color _kuningAksen = Color(0xFFF8B62B);

  final TextEditingController _balasanCtrl = TextEditingController();
  late String _status;
  late String _namaBarang;
  late int _sisaStok;
  bool _isSending = false;
  List<String> _riwayatBalasan = [];
  List<String> _lampiranPaths = [];

  void _refreshFromStore() {
    final live = LaporanStore.instance.cariById(widget.idLaporan);
    if (!mounted) return;
    setState(() {
      _status = live?.status ?? widget.statusAwal;
      _namaBarang = (live?.namaBarang ?? widget.namaBarang).trim();
      _sisaStok = live?.sisaStok ?? widget.sisaStok;
      _riwayatBalasan = List<String>.from(live?.balasan ?? const []);
      _lampiranPaths = List<String>.from(live?.lampiran ?? const []);
    });
  }

  @override
  void initState() {
    super.initState();
    final live = LaporanStore.instance.cariById(widget.idLaporan);
    _status = live?.status ?? widget.statusAwal;
    _namaBarang = (live?.namaBarang ?? widget.namaBarang).trim();
    _sisaStok = live?.sisaStok ?? widget.sisaStok;
    _riwayatBalasan = List<String>.from(live?.balasan ?? const []);
    _lampiranPaths = List<String>.from(live?.lampiran ?? const []);
    CloudSyncService.instance.dataVersion.addListener(_refreshFromStore);
    LaporanStore.instance.sinkronkanDariCloud().then((_) => _refreshFromStore());
  }

  @override
  void dispose() {
    CloudSyncService.instance.dataVersion.removeListener(_refreshFromStore);
    _balasanCtrl.dispose();
    super.dispose();
  }

  Future<void> _kirimBalasan() async {
    if (!widget.isPemilik) return;
    final text = _balasanCtrl.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tulis balasan terlebih dahulu'),
          backgroundColor: _merahBata,
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    setState(() => _isSending = true);

    try {
      await Supabase.instance.client.rpc(
        'balas_laporan',
        params: {
          'p_id': int.tryParse(widget.idLaporan) ?? 1,
          'p_isi': text,
        },
      );
    } catch (_) {}

    LaporanStore.instance.balasLaporan(widget.idLaporan, text);

    // Simpan ke pusat notifikasi & kirim heads-up agar penjaga langsung mengetahui balasan
    final notifId =
        'balasan_${widget.idLaporan}_${DateTime.now().millisecondsSinceEpoch}';
    NotifikasiStore.instance.tambahNotifikasi(
      NotifikasiModel(
        id: notifId,
        judul: 'Balasan Pemilik: ${widget.judul}',
        pesan: text,
        waktu: DateTime.now(),
        kategori: KategoriNotif.laporan,
        routeTarget: 'laporan',
        isRead: false,
      ),
    );
    PeringatanService.instance.tampilkanNotifLaporan(
      keyId: notifId,
      judul: 'Balasan Pemilik: ${widget.judul}',
      pesan: text,
    );

    if (!mounted) return;

    final live = LaporanStore.instance.cariById(widget.idLaporan);
    setState(() {
      _isSending = false;
      _riwayatBalasan = List<String>.from(live?.balasan ?? [..._riwayatBalasan, text]);
      _status = live?.status ?? 'Dibalas';
      _balasanCtrl.clear();
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Balasan berhasil dikirim ke ${widget.pengirim}!'),
            ),
          ],
        ),
        backgroundColor: _hijauUtama,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _tandaiSelesai() async {
    if (!widget.isPemilik) return;
    try {
      await Supabase.instance.client.rpc(
        'tandai_laporan_selesai',
        params: {'p_id': int.tryParse(widget.idLaporan) ?? 1},
      );
    } catch (_) {}

    LaporanStore.instance.tandaiSelesai(widget.idLaporan);

    final notifId = 'selesai_${widget.idLaporan}';
    NotifikasiStore.instance.tambahNotifikasi(
      NotifikasiModel(
        id: notifId,
        judul: 'Laporan Selesai: ${widget.judul}',
        pesan: 'Pemilik telah menindaklanjuti laporan "${widget.judul}".',
        waktu: DateTime.now(),
        kategori: KategoriNotif.laporan,
        routeTarget: 'laporan',
        isRead: false,
      ),
    );

    if (!mounted) return;

    setState(() {
      _status = 'Selesai';
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Row(
          children: [
            Icon(Icons.check_circle, color: Colors.white, size: 20),
            SizedBox(width: 8),
            Text('Laporan telah ditandai selesai.'),
          ],
        ),
        backgroundColor: _hijauTua,
        duration: Duration(seconds: 3),
      ),
    );
  }

  void _lihatFoto(int index, String path) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Lampiran Foto ${index + 1}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: _hijauTua,
                      fontSize: 16,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: _buildLampiranImage(path, width: double.infinity, height: 260),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLampiranImage(
    String path, {
    required double width,
    required double height,
  }) {
    if (ProdukImageHelper.isDataUri(path)) {
      final bytes = ProdukImageHelper.decodeDataUri(path);
      if (bytes != null) {
        return Image.memory(
          bytes,
          width: width,
          height: height,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => _buildMissingPhotoPlaceholder(height),
        );
      }
    }
    if (kIsWeb ||
        path.startsWith('http://') ||
        path.startsWith('https://') ||
        path.startsWith('blob:')) {
      return Image.network(
        path,
        width: width,
        height: height,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _buildMissingPhotoPlaceholder(height),
      );
    }
    final file = File(path);
    if (file.existsSync()) {
      return Image.file(
        file,
        width: width,
        height: height,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _buildMissingPhotoPlaceholder(height),
      );
    }
    return _buildMissingPhotoPlaceholder(height);
  }

  Widget _buildMissingPhotoPlaceholder(double height) {
    return Container(
      height: height,
      width: double.infinity,
      color: const Color(0xFFE3EFE8),
      alignment: Alignment.center,
      child: const Icon(Icons.image_not_supported_outlined, color: _hijauUtama, size: 36),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isBaru = _status == 'Baru' || _status == 'Terkirim';
    final bool isSelesai = _status == 'Selesai';
    final BarangModel? barangRef =
        _namaBarang.isNotEmpty ? BarangStore.instance.cari(_namaBarang) : null;

    String badgeLabel = _status;
    if (!widget.isPemilik && _status == 'Baru') {
      badgeLabel = 'Terkirim';
    }

    return Scaffold(
      backgroundColor: _kremBg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 30),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Baris Atas: Tombol Back Bulat & Judul ─────────────────
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      GestureDetector(
                        onTap: () => Navigator.pop(context),
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(color: _garisBorder),
                            boxShadow: [
                              BoxShadow(
                                color: _hijauTua.withValues(alpha: 0.06),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.arrow_back_ios_new_rounded,
                            size: 16,
                            color: _hijauTua,
                          ),
                        ),
                      ),
                      const Text(
                        'Detail Laporan',
                        style: TextStyle(
                          color: _hijauTua,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 38),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // ── Judul Halaman & Badge Status ──────────────────────────
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.judul,
                              style: const TextStyle(
                                color: _hijauTua,
                                fontSize: 26,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Dari ${widget.pengirim} · ${widget.waktu}',
                              style: const TextStyle(
                                color: _abuTeks,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 5),
                        decoration: BoxDecoration(
                          color: isSelesai
                              ? _hijauUtama
                              : (isBaru
                                  ? (widget.isPemilik ? _merahBata : _kuningAksen)
                                  : const Color(0xFFE3EFE8)),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          badgeLabel,
                          style: TextStyle(
                            color: isSelesai
                                ? Colors.white
                                : (isBaru
                                    ? (widget.isPemilik ? Colors.white : _hijauTua)
                                    : _hijauUtama),
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // ── Kartu 1: Pesan Laporan ────────────────────────────────
                  _buildCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Pesan laporan',
                          style: TextStyle(
                            color: _abuTeks,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          widget.pesan,
                          style: const TextStyle(
                            color: _hijauTua,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // ── Kartu 2: Lampiran Foto Asli (Hanya jika ada lampiran) ─
                  if (_lampiranPaths.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    _buildCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Lampiran (${_lampiranPaths.length})',
                            style: const TextStyle(
                              color: _abuTeks,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: List.generate(
                              _lampiranPaths.length,
                              (i) => _buildPhotoThumb(i, _lampiranPaths[i]),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // ── Kartu 3: Barang Tertaut (Hanya jika ditautkan) ────────
                  if (_namaBarang.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    _buildCard(
                      child: Row(
                        children: [
                          ProdukThumbnail(
                            fotoPath: barangRef?.fotoPath,
                            size: 44,
                            borderRadius: 12,
                            backgroundColor: const Color(0xFFE3EFE8),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Barang tertaut',
                                  style: TextStyle(
                                    color: _abuTeks,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '$_namaBarang · sisa ${barangRef?.stok ?? _sisaStok} ${barangRef?.satuan ?? "pcs"}',
                                  style: const TextStyle(
                                    color: _hijauTua,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),

                  // ── Daftar Balasan dari Pemilik (Tampil di Pemilik & Penjaga) ─
                  if (_riwayatBalasan.isNotEmpty) ...[
                    Text(
                      widget.isPemilik
                          ? 'Balasan Anda ke ${widget.pengirim}'
                          : 'Balasan Pemilik Warung',
                      style: const TextStyle(
                        color: _hijauTua,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ..._riwayatBalasan.map(
                      (b) => Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE7F3EC),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: _hijauUtama.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(6),
                              decoration: const BoxDecoration(
                                color: _hijauUtama,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.reply_rounded,
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Pemilik Warung',
                                    style: TextStyle(
                                      color: _hijauUtama,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    b,
                                    style: const TextStyle(
                                      color: _hijauTua,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // ── KONTROL KHUSUS PEMILIK vs INFO KHUSUS PENJAGA ─────────
                  if (widget.isPemilik) ...[
                    Text(
                      'Balas ke ${widget.pengirim}',
                      style: const TextStyle(
                        color: _hijauTua,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: _hijauUtama, width: 1.5),
                        boxShadow: [
                          BoxShadow(
                            color: _hijauTua.withValues(alpha: 0.04),
                            blurRadius: 10,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: TextField(
                        controller: _balasanCtrl,
                        minLines: 2,
                        maxLines: 4,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: _hijauTua,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'Tulis instruksi atau tanggapan ke penjaga…',
                          hintStyle: TextStyle(
                            color: _abuTeks,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w400,
                          ),
                          contentPadding: EdgeInsets.all(14),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: _isSending ? null : _kirimBalasan,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _hijauUtama,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(25),
                          ),
                        ),
                        child: _isSending
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor:
                                      AlwaysStoppedAnimation(Colors.white),
                                ),
                              )
                            : const Text(
                                'Kirim balasan',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: OutlinedButton(
                        onPressed: isSelesai ? null : _tandaiSelesai,
                        style: OutlinedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: _hijauTua,
                          side: const BorderSide(
                            color: Color(0xFFCFC7AA),
                            width: 1.5,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(25),
                          ),
                        ),
                        child: Text(
                          isSelesai
                              ? 'Laporan Sudah Selesai'
                              : 'Tandai selesai',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: isSelesai ? _abuTeks : _hijauTua,
                          ),
                        ),
                      ),
                    ),
                  ] else ...[
                    // POV Penjaga: Read-Only (tidak bisa membalas laporan sendiri)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isSelesai
                            ? const Color(0xFFE7F3EC)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isSelesai
                              ? _hijauUtama.withValues(alpha: 0.35)
                              : _garisBorder,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            isSelesai
                                ? Icons.check_circle_outline_rounded
                                : (_riwayatBalasan.isNotEmpty
                                    ? Icons.mark_chat_read_outlined
                                    : Icons.schedule_rounded),
                            color: isSelesai || _riwayatBalasan.isNotEmpty
                                ? _hijauUtama
                                : _abuTeks,
                            size: 22,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              isSelesai
                                  ? 'Laporan ini telah ditindaklanjuti dan diselesaikan oleh pemilik warung.'
                                  : (_riwayatBalasan.isNotEmpty
                                      ? 'Pemilik warung telah memberikan balasan di atas.'
                                      : 'Menunggu tanggapan atau instruksi dari pemilik warung.'),
                              style: TextStyle(
                                color: isSelesai ? _hijauTua : _abuTeks,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCard({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _garisBorder),
        boxShadow: [
          BoxShadow(
            color: _hijauTua.withValues(alpha: 0.08),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _buildPhotoThumb(int index, String path) {
    return GestureDetector(
      onTap: () => _lihatFoto(index, path),
      child: Container(
        width: 68,
        height: 68,
        decoration: BoxDecoration(
          color: const Color(0xFFE3EFE8),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _hijauUtama.withValues(alpha: 0.25)),
        ),
        child: Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: _buildLampiranImage(path, width: 68, height: 68),
            ),
            Positioned(
              bottom: 4,
              right: 4,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.zoom_in, size: 12, color: _hijauTua),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
