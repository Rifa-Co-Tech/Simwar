import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/barang_model.dart';
import '../models/pengguna_model.dart';
import '../services/cloud_sync_service.dart';
import '../utils/formatters.dart';
import '../widgets/produk_image_widget.dart';
import 'barang_masuk_screen.dart';
import 'catat_barang_masuk_screen.dart';
import 'kelola_barang_screen.dart';
import 'tambah_barang_screen.dart';

/// SIMWAR — Modul Stok: Stok Menipis & Kedaluwarsa (Pemilik & Penjaga)
/// Figma node: 2010:611 (Stok Menipis) & 2010:494 (Kedaluwarsa)
class StokScreen extends StatefulWidget {
  final String initialTab; // 'menipis' | 'kedaluwarsa'
  final PenggunaModel? pengguna;
  final bool embeddedInNavbar;
  final VoidCallback? onBackToHome;

  const StokScreen({
    super.key,
    this.initialTab = 'menipis',
    this.pengguna,
    this.embeddedInNavbar = false,
    this.onBackToHome,
  });

  @override
  State<StokScreen> createState() => _StokScreenState();
}

class _StokScreenState extends State<StokScreen> {
  static const Color _bgLayar = Color(0xFFF4EFE0);
  static const Color _hijauTua = Color(0xFF14372D);
  static const Color _hijauAksi = Color(0xFF23794F);
  static const Color _hijauMuda = Color(0xFFE3EFE8);
  static const Color _abuTeks = Color(0xFF6E7468);
  static const Color _borderGaris = Color(0xFFE4DCC3);
  static const Color _borderInput = Color(0xFFCFC7AA);
  static const Color _kuningAksen = Color(0xFFF8B62B);
  static const Color _merahAksen = Color(0xFFC8401E);

  late String _activeMainTab; // 'menipis' | 'kedaluwarsa'
  String _subFilter = 'Semua';

  bool get _isPemilik =>
      (widget.pengguna?.peran.toLowerCase() ?? 'pemilik') == 'pemilik';

  String _normalizeTab(String tab) =>
      tab.toLowerCase() == 'kedaluwarsa' ? 'kedaluwarsa' : 'menipis';

  @override
  void initState() {
    super.initState();
    _activeMainTab = _normalizeTab(widget.initialTab);
    CloudSyncService.instance.dataVersion.addListener(_onCloudSync);
  }

  @override
  void dispose() {
    CloudSyncService.instance.dataVersion.removeListener(_onCloudSync);
    super.dispose();
  }

  void _onCloudSync() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    await BarangStore.instance.sinkronkanDariSupabase();
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant StokScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextTab = _normalizeTab(widget.initialTab);
    if (_normalizeTab(oldWidget.initialTab) != nextTab) {
      setState(() {
        _activeMainTab = nextTab;
        _subFilter = 'Semua';
      });
    }
  }

  List<BarangModel> get _listMenipis {
    final list = BarangStore.instance.stokMenipis;
    if (_subFilter == 'Kritis') {
      return list.where((b) => b.isKritis).toList();
    }
    if (_subFilter == 'Menipis') {
      return list.where((b) => !b.isKritis).toList();
    }
    return list;
  }

  List<BarangModel> get _listKedaluwarsa {
    final semuaExp = BarangStore.instance.semuaBerKedaluwarsa;
    if (_subFilter == 'Lewat') {
      return semuaExp.where((b) => b.isLewatKedaluwarsa).toList();
    }
    if (_subFilter == '7 hari') {
      return semuaExp
          .where((b) => b.sisaHariKedaluwarsa >= 0 && b.sisaHariKedaluwarsa <= 7)
          .toList();
    }
    if (_subFilter == '30 hari') {
      return semuaExp
          .where(
              (b) => b.sisaHariKedaluwarsa >= 0 && b.sisaHariKedaluwarsa <= 30)
          .toList();
    }
    return semuaExp;
  }

  @override
  Widget build(BuildContext context) {
    final isMenipis = _activeMainTab == 'menipis';
    final items = isMenipis ? _listMenipis : _listKedaluwarsa;
    final jumlahUrgentExp = BarangStore.instance.hampirKedaluwarsa.length;

    return Scaffold(
      backgroundColor: _bgLayar,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refresh,
          color: _hijauAksi,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              24,
              16,
              24,
              widget.embeddedInNavbar
                  ? (115 + MediaQuery.paddingOf(context).bottom)
                  : (40 + MediaQuery.paddingOf(context).bottom),
            ),
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Top Bar ──────────────────────────────────────────────
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        GestureDetector(
                          onTap: () {
                            if (widget.onBackToHome != null) {
                              widget.onBackToHome!();
                            } else {
                              Navigator.pop(context);
                            }
                          },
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
                        TextButton(
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => _isPemilik
                                    ? KelolaBarangScreen(
                                        pengguna: widget.pengguna,
                                      )
                                    : BarangMasukScreen(
                                        pengguna: widget.pengguna,
                                      ),
                              ),
                            ).then((_) {
                              if (mounted) setState(() {});
                            });
                          },
                          child: Text(
                            _isPemilik ? 'Kelola semua barang' : 'Barang masuk',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: _hijauAksi,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // ── Header Title & Subtitle ──────────────────────────────
                    Text(
                      isMenipis ? 'Stok menipis' : 'Kedaluwarsa',
                      style: GoogleFonts.inter(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        color: _hijauTua,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isMenipis
                          ? 'Di bawah batas minimum · pantauan stok'
                          : 'Masa simpan per batch barang (prioritas FEFO)',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                        color: _abuTeks,
                      ),
                    ),
                    const SizedBox(height: 18),

                    // ── Segmented Toggle Tab ─────────────────────────────────
                    Container(
                      height: 42,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(21),
                        border: Border.all(color: _borderGaris),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () {
                                setState(() {
                                  _activeMainTab = 'kedaluwarsa';
                                  _subFilter = 'Semua';
                                });
                              },
                              child: Container(
                                decoration: BoxDecoration(
                                  color: !isMenipis
                                      ? _hijauAksi
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Center(
                                  child: Text(
                                    'Kedaluwarsa',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: !isMenipis
                                          ? Colors.white
                                          : _hijauTua,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: GestureDetector(
                              onTap: () {
                                setState(() {
                                  _activeMainTab = 'menipis';
                                  _subFilter = 'Semua';
                                });
                              },
                              child: Container(
                                decoration: BoxDecoration(
                                  color: isMenipis
                                      ? _hijauAksi
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Center(
                                  child: Text(
                                    'Stok menipis',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color:
                                          isMenipis ? Colors.white : _hijauTua,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // ── Sub-Filters ──────────────────────────────────────────
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      child: Row(
                        children: (isMenipis
                                ? ['Semua', 'Kritis', 'Menipis']
                                : ['Semua', 'Lewat', '7 hari', '30 hari'])
                            .map((filter) {
                          final bool isSelected = _subFilter == filter;
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: GestureDetector(
                              onTap: () => setState(() => _subFilter = filter),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected ? _hijauAksi : Colors.white,
                                  borderRadius: BorderRadius.circular(17),
                                  border: Border.all(
                                    color:
                                        isSelected ? _hijauAksi : _borderInput,
                                    width: 1,
                                  ),
                                ),
                                child: Text(
                                  filter,
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color:
                                        isSelected ? Colors.white : _hijauTua,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 18),

                    // ── Hero Banner Ringkasan ────────────────────────────────
                    if (isMenipis) ...[
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: _hijauTua,
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Row(
                          children: [
                            Text(
                              '${BarangStore.instance.stokMenipis.length}',
                              style: GoogleFonts.inter(
                                fontSize: 42,
                                fontWeight: FontWeight.w800,
                                color: _kuningAksen,
                                height: 1.0,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Barang di bawah batas',
                                    style: GoogleFonts.inter(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Segera restock sebelum barang kosong',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w400,
                                      color: const Color(0xFFB9CFC4),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            ElevatedButton(
                              onPressed: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => _isPemilik
                                        ? KelolaBarangScreen(
                                            pengguna: widget.pengguna,
                                          )
                                        : CatatBarangMasukScreen(
                                            pengguna: widget.pengguna,
                                          ),
                                  ),
                                ).then((_) {
                                  if (mounted) setState(() {});
                                });
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _kuningAksen,
                                foregroundColor: _hijauTua,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: Text(
                                'Restock',
                                style: GoogleFonts.inter(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                    ] else if (BarangStore
                        .instance.semuaBerKedaluwarsa.isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: _hijauTua,
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Row(
                          children: [
                            Text(
                              '$jumlahUrgentExp',
                              style: GoogleFonts.inter(
                                fontSize: 38,
                                fontWeight: FontWeight.w800,
                                color: jumlahUrgentExp > 0
                                    ? _kuningAksen
                                    : Colors.greenAccent,
                                height: 1.0,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    jumlahUrgentExp > 0
                                        ? 'Batch perlu perhatian (≤ 30 hari / lewat)'
                                        : 'Semua batch masa simpan aman',
                                    style: GoogleFonts.inter(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Total ${BarangStore.instance.semuaBerKedaluwarsa.length} batch memiliki tanggal kedaluwarsa aktif',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w400,
                                      color: const Color(0xFFB9CFC4),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                    ],

                    // ── List Barang (Menipis / Kedaluwarsa) ───────────────────
                    if (items.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 40,
                          horizontal: 20,
                        ),
                        child: Center(
                          child: Column(
                            children: [
                              Icon(
                                isMenipis
                                    ? Icons.check_circle_outline
                                    : Icons.event_available,
                                size: 48,
                                color: _hijauAksi,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                isMenipis
                                    ? 'Semua stok dalam kondisi aman!'
                                    : (_subFilter == 'Semua'
                                        ? 'Belum ada barang yang memiliki tanggal kedaluwarsa.'
                                        : 'Tidak ada batch pada kategori "$_subFilter".'),
                                style: GoogleFonts.inter(
                                  color: _abuTeks,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      ...items.map((b) => _buildItemCard(b, isMenipis)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildItemCard(BarangModel b, bool isMenipis) {
    if (isMenipis) {
      final double progress =
          b.batasMin > 0 ? (b.stok / b.batasMin).clamp(0.0, 1.0) : 0.0;
      final isKritis = b.isKritis;

      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _borderGaris, width: 1),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF14382E).withValues(alpha: 0.06),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (b.fotoPath != null && b.fotoPath!.trim().isNotEmpty) ...[
              ProdukThumbnail(
                fotoPath: b.fotoPath,
                size: 52,
                borderRadius: 12,
              ),
              const SizedBox(width: 10),
            ],
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: isKritis
                    ? const Color(0xFFF7E1DA)
                    : const Color(0xFFFDF0CF),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(
                child: Text(
                  '${b.stok}',
                  style: GoogleFonts.inter(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: isKritis ? _merahAksen : const Color(0xFF7A5200),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          b.nama,
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF1F2D26),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: isKritis ? _merahAksen : _kuningAksen,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          isKritis ? 'Kritis' : 'Menipis',
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: isKritis ? Colors.white : _hijauTua,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${b.kategori} · Batas min. ${b.batasMin} · sisa ${b.stok} ${b.satuan}',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w400,
                      color: _abuTeks,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 6,
                      backgroundColor: _borderGaris,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        isKritis ? _merahAksen : _kuningAksen,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    } else {
      // Tampilan Card Kedaluwarsa per Batch
      final sisaHari = b.sisaHariKedaluwarsa;
      final isLewat = b.isLewatKedaluwarsa;
      final isHampir = !isLewat && sisaHari <= 30;
      final siblings = BarangStore.instance.cariSemuaBatchSejenis(b);
      final batchIdx = siblings.indexWhere((s) => s.id == b.id);
      final batchLabel = siblings.length > 1 && batchIdx != -1
          ? 'Batch ${batchIdx + 1}/${siblings.length}'
          : null;
      final expDateText = b.tglKedaluwarsa != null
          ? SimwarFormatter.tanggalPendek(b.tglKedaluwarsa!)
          : '-';

      final Color badgeBg = isLewat
          ? const Color(0xFFF7E1DA)
          : (isHampir ? const Color(0xFFFDF0CF) : _hijauMuda);
      final Color badgeFg = isLewat
          ? _merahAksen
          : (isHampir ? const Color(0xFF7A5200) : _hijauAksi);
      final String badgeText = isLewat
          ? 'LEWAT'
          : (sisaHari == 0
              ? 'HARI\nINI'
              : (isHampir ? '$sisaHari hr' : 'AMAN'));

      final String statusDesc = isLewat
          ? 'Sudah lewat ${-sisaHari} hari lalu! Segera tarik dari rak.'
          : (sisaHari == 0
              ? 'Kedaluwarsa hari ini! Segera obral / retur.'
              : (isHampir
                  ? 'Mendekati masa kedaluwarsa ($sisaHari hari lagi)'
                  : 'Masa simpan aman ($sisaHari hari lagi)'));

      return GestureDetector(
        onTap: _isPemilik
            ? () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => TambahBarangScreen(
                      barangEdit: b,
                      pengguna: widget.pengguna,
                    ),
                  ),
                ).then((_) {
                  if (mounted) setState(() {});
                });
              }
            : null,
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isLewat
                  ? _merahAksen.withValues(alpha: 0.45)
                  : _borderGaris,
              width: isLewat ? 1.4 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF14382E).withValues(alpha: 0.06),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              if (b.fotoPath != null && b.fotoPath!.trim().isNotEmpty) ...[
                ProdukThumbnail(
                  fotoPath: b.fotoPath,
                  size: 52,
                  borderRadius: 12,
                ),
                const SizedBox(width: 10),
              ],
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: Text(
                    badgeText,
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: badgeFg,
                      height: 1.15,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            b.nama,
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF1F2D26),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (batchLabel != null)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: _hijauMuda,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              batchLabel,
                              style: GoogleFonts.inter(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: _hijauTua,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Exp: $expDateText · Stok: ${b.stok} ${b.satuan}',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _hijauTua,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      statusDesc,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isLewat
                            ? _merahAksen
                            : (isHampir ? const Color(0xFFB47800) : _hijauAksi),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
  }
}
