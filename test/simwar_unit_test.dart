import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:simwar_warung_azzam/models/analisis_laba_model.dart';
import 'package:simwar_warung_azzam/models/barang_model.dart';
import 'package:simwar_warung_azzam/models/item_keranjang.dart';
import 'package:simwar_warung_azzam/models/kasbon_model.dart';
import 'package:simwar_warung_azzam/models/laporan_model.dart';
import 'package:simwar_warung_azzam/models/notifikasi_model.dart';
import 'package:simwar_warung_azzam/models/transaksi_model.dart';
import 'package:simwar_warung_azzam/services/auth_service.dart';
import 'package:simwar_warung_azzam/services/storage_scope.dart';
import 'package:simwar_warung_azzam/utils/formatters.dart';
import 'package:simwar_warung_azzam/widgets/scanner_modal.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StorageScope.setScope('081234567890');
    BarangStore.instance.resetInMemory();
    TransaksiStore.instance.resetInMemory();
    KasbonStore.instance.resetInMemory();
    LaporanStore.instance.resetInMemory();
    NotifikasiStore.instance.resetInMemory();
  });

  group('1. SimwarFormatter (Format Rupiah & Tanggal)', () {
    test('format Rupiah untuk angka positif, nol, dan negatif', () {
      expect(SimwarFormatter.rupiah(0), 'Rp 0');
      expect(SimwarFormatter.rupiah(5000), 'Rp 5.000');
      expect(SimwarFormatter.rupiah(1850000), 'Rp 1.850.000');
      expect(SimwarFormatter.rupiah(-15000), '-Rp 15.000');
    });

    test('format tanggal pendek & jam:menit sesuai format Indonesia', () {
      final dt = DateTime(2026, 12, 4, 9, 5);
      expect(SimwarFormatter.tanggalPendek(dt), '4 Desember 2026');
      expect(SimwarFormatter.jamMenit(dt), '09:05');
    });
  });

  group('2. StorageScope (Isolasi Data Multi-Tenant per Warung)', () {
    test('menormalisasi nomor HP dengan spasi dan tanda hubung', () {
      StorageScope.setScope('0812-3456 7890');
      expect(StorageScope.activeScope, '081234567890');
      expect(StorageScope.key('simwar_barang'), 'simwar_barang_081234567890');
    });

    test('menghasilkan key penyimpanan berbeda untuk dua warung berbeda', () {
      StorageScope.setScope('081111111111');
      final keyWarungA = StorageScope.key('simwar_barang');

      StorageScope.setScope('082222222222');
      final keyWarungB = StorageScope.key('simwar_barang');

      expect(keyWarungA, isNot(equals(keyWarungB)));
    });
  });

  group('3. BarangStore & FEFO Multi-Batch Barcode', () {
    test('status stok menipis, kritis, dan hampir kedaluwarsa terdeteksi akurat', () {
      final besok = DateTime.now().add(const Duration(days: 2));
      final barang = BarangModel(
        id: 'b-1',
        nama: 'Aqua 600ml',
        barcode: '8996001600269',
        kategori: 'Minuman',
        hargaBeli: 2500,
        hargaJual: 4000,
        stok: 2,
        batasMin: 10,
        tglKedaluwarsa: besok,
      );

      expect(barang.isStokMenipis, isTrue);
      expect(barang.isKritis, isTrue);
      expect(barang.isHampirKedaluwarsa, isTrue);
    });

    test('produk barcode sama dengan tanggal kedaluwarsa berbeda tersimpan terpisah', () {
      final batchLama = BarangModel(
        id: 'b-exp-1',
        nama: 'Le Minerale',
        barcode: '8996001600269',
        kategori: 'Minuman',
        hargaBeli: 2500,
        hargaJual: 4000,
        stok: 5,
        tglKedaluwarsa: DateTime(2026, 12, 10),
      );
      final batchBaru = BarangModel(
        id: 'b-exp-2',
        nama: 'Le Minerale',
        barcode: '8996001600269',
        kategori: 'Minuman',
        hargaBeli: 2500,
        hargaJual: 4000,
        stok: 30,
        tglKedaluwarsa: DateTime(2027, 3, 20),
      );

      BarangStore.instance.tambahBarang(batchLama);
      BarangStore.instance.tambahBarang(batchBaru);

      expect(BarangStore.instance.semua.length, 2);
    });

    test('FEFO: scan barcode sama memprioritaskan kedaluwarsa paling dekat duluan', () {
      final batchPanjang = BarangModel(
        id: 'b-panjang',
        nama: 'Susu UHT',
        barcode: '899000111222',
        kategori: 'Minuman',
        hargaBeli: 4500,
        hargaJual: 6000,
        stok: 20,
        tglKedaluwarsa: DateTime(2027, 6, 1),
      );
      final batchDekat = BarangModel(
        id: 'b-dekat',
        nama: 'Susu UHT',
        barcode: '899000111222',
        kategori: 'Minuman',
        hargaBeli: 4500,
        hargaJual: 6000,
        stok: 8,
        tglKedaluwarsa: DateTime(2026, 12, 8),
      );

      // Tambah batch panjang dulu lalu batch dekat (atau sebaliknya)
      BarangStore.instance.tambahBarang(batchDekat);
      BarangStore.instance.tambahBarang(batchPanjang);

      final terpilih = BarangStore.instance.pilihBatchPrioritas(
        barcodeAtauNama: '899000111222',
      );
      expect(terpilih?.id, 'b-dekat');
    });

    test('prioritas stok paling sedikit duluan dan otomatis lanjut ke batch berikutnya saat penuh', () {
      final batchBanyak = BarangModel(
        id: 'b-banyak',
        nama: 'Indomie Goreng (Dus Baru)',
        barcode: '899888777666',
        kategori: 'Makanan',
        hargaBeli: 2700,
        hargaJual: 3500,
        stok: 40,
      );
      final batchSedikit = BarangModel(
        id: 'b-sedikit',
        nama: 'Indomie Goreng (Rak Depan)',
        barcode: '899888777666',
        kategori: 'Makanan',
        hargaBeli: 2700,
        hargaJual: 3500,
        stok: 2,
      );

      BarangStore.instance.tambahBarang(batchSedikit);
      BarangStore.instance.tambahBarang(batchBanyak);

      // Scan pertama: harus ambil batch stok sedikit (2 pcs)
      final scan1 = BarangStore.instance.pilihBatchPrioritas(
        barcodeAtauNama: '899888777666',
      );
      expect(scan1?.id, 'b-sedikit');

      // Saat batch sedikit sudah terambil penuh (2/2) di keranjang, otomatis lanjut ke batch banyak
      final scan3 = BarangStore.instance.pilihBatchPrioritas(
        barcodeAtauNama: '899888777666',
        qtyDiKeranjangById: {'b-sedikit': 2},
      );
      expect(scan3?.id, 'b-banyak');
    });

    test('kurangiStok memotong batch tepat sesuai ID dan tidak pernah negatif', () {
      BarangStore.instance.tambahBarang(BarangModel(
        id: 'b-a',
        nama: 'Teh Botol',
        barcode: '111222',
        kategori: 'Minuman',
        hargaBeli: 3000,
        hargaJual: 5000,
        stok: 5,
        tglKedaluwarsa: DateTime(2026, 12, 12),
      ));
      BarangStore.instance.tambahBarang(BarangModel(
        id: 'b-b',
        nama: 'Teh Botol',
        barcode: '111222',
        kategori: 'Minuman',
        hargaBeli: 3000,
        hargaJual: 5000,
        stok: 20,
        tglKedaluwarsa: DateTime(2027, 5, 1),
      ));

      BarangStore.instance.kurangiStok('b-a', 'Teh Botol', 3);
      expect(BarangStore.instance.cariById('b-a')?.stok, 2);
      expect(BarangStore.instance.cariById('b-b')?.stok, 20);

      // Tidak boleh minus saat pengurangan melebihi sisa stok
      BarangStore.instance.kurangiStok('b-a', 'Teh Botol', 10);
      expect(BarangStore.instance.cariById('b-a')?.stok, 0);
    });
  });

  group('4. TransaksiStore & Perhitungan Laba', () {
    test('menghitung laba bersih berdasarkan selisih harga jual dan harga beli', () {
      BarangStore.instance.tambahBarang(BarangModel(
        id: 'b-kopi',
        nama: 'Kopi Sachet',
        barcode: '12345',
        kategori: 'Minuman',
        hargaBeli: 1500,
        hargaJual: 2500,
        stok: 30,
      ));

      final trx = TransaksiModel(
        id: 'trx-1',
        kode: 'TRX-0001',
        kasir: 'Radika',
        metode: 'Tunai',
        status: 'Selesai',
        total: 10000,
        items: [
          ItemKeranjang(
            id: 'b-kopi',
            nama: 'Kopi Sachet',
            harga: 2500,
            jumlah: 4,
            satuan: 'pcs',
          ),
        ],
      );

      expect(trx.hitungLaba(), 4000); // (2500 - 1500) * 4
    });

    test('transaksi Pelunasan kasbon tidak dihitung ganda sebagai laba penjualan baru', () {
      final trxPelunasan = TransaksiModel(
        id: 'trx-lns',
        kode: 'LNS-0001',
        kasir: 'Pemilik',
        metode: 'Tunai',
        status: 'Pelunasan',
        namaPelanggan: 'Pak Budi',
        total: 50000,
      );

      expect(trxPelunasan.hitungLaba(), 0);
    });

    test('transaksi yang dibatalkan mengembalikan laba menjadi 0', () {
      final trx = TransaksiModel(
        id: 'trx-cancel',
        kode: 'TRX-0002',
        kasir: 'Radika',
        metode: 'Tunai',
        status: 'Selesai',
        total: 15000,
        items: [
          ItemKeranjang(
            id: 'x',
            nama: 'Gula 1kg',
            harga: 15000,
            jumlah: 1,
            satuan: 'kg',
          ),
        ],
      );
      TransaksiStore.instance.tambahTransaksi(trx);
      TransaksiStore.instance.batalkanTransaksi('trx-cancel');

      expect(TransaksiStore.instance.semua.first.status, 'Dibatalkan');
      expect(TransaksiStore.instance.semua.first.hitungLaba(), 0);
    });
  });

  group('5. KasbonStore (Utang & Pelunasan Pelanggan)', () {
    test('mencatat kasbon baru dan mengakumulasi utang pelanggan yang sama', () {
      KasbonStore.instance.tambahKasbon('Bu Ani', 25000, 'Belanja sembako');
      KasbonStore.instance.tambahKasbon('Bu Ani', 15000, 'Tambah minyak goreng');

      expect(KasbonStore.instance.semua.length, 1);
      expect(KasbonStore.instance.semua.first.totalUtang, 40000);
      expect(KasbonStore.instance.totalSemuaUtang, 40000);
    });

    test('pembayaran kasbon memotong utang secara akurat hingga lunas', () {
      KasbonStore.instance.tambahKasbon('Pak Joko', 50000, 'Beras 5kg');
      final id = KasbonStore.instance.semua.first.id;

      KasbonStore.instance.bayarKasbon(id, 20000, 'Tunai');
      expect(KasbonStore.instance.semua.first.totalUtang, 30000);

      KasbonStore.instance.bayarKasbon(id, 30000, 'QRIS');
      expect(KasbonStore.instance.semua.first.totalUtang, 0);
      expect(KasbonStore.instance.totalSemuaUtang, 0);
    });
  });

  group('6. LaporanStore (Komunikasi Penjaga <-> Pemilik)', () {
    test('laporan baru masuk ke daftar baru beserta lampiran foto', () {
      LaporanStore.instance.tambahLaporan(LaporanModel(
        id: 'lap-1',
        judul: 'Stok habis',
        pengirim: 'Radika',
        waktu: '04 Des 2026, 10:00 WIB',
        pesan: 'Galon Aqua kosong',
        status: 'Baru',
        lampiran: ['data:image/jpeg;base64,/9j/4AAQ'],
      ));

      expect(LaporanStore.instance.semua.length, 1);
      expect(LaporanStore.instance.jumlahBaru, 1);
      expect(LaporanStore.instance.cariById('lap-1')?.lampiran.length, 1);
    });

    test('balasan pemilik tersimpan dan status berubah menjadi Dibalas', () {
      LaporanStore.instance.tambahLaporan(LaporanModel(
        id: 'lap-2',
        judul: 'Barang rusak',
        pengirim: 'Radika',
        waktu: '04 Des 2026, 10:15 WIB',
        pesan: 'Kemasan mie sobek 2 pcs',
        status: 'Baru',
      ));

      LaporanStore.instance.balasLaporan('lap-2', 'Oke sisihkan untuk retur ya');
      final lap = LaporanStore.instance.cariById('lap-2');

      expect(lap?.isDibalas, isTrue);
      expect(lap?.balasan, contains('Oke sisihkan untuk retur ya'));
    });
  });

  group('7. NotifikasiStore (Anti-Duplikat & Hapus Otomatis Saat Stok Aman)', () {
    test('tidak menduplikasi notifikasi stok jika jumlah stok masih sama', () {
      final notif1 = NotifikasiModel(
        id: 'stok_item_b1',
        judul: 'Stok Menipis: Aqua',
        pesan: 'Sisa stok Aqua tinggal 3 pcs',
        waktu: DateTime.now(),
        kategori: KategoriNotif.stok,
        routeTarget: 'stok',
      );

      final firstInsert = NotifikasiStore.instance.sinkronNotifikasiStokBarang(
        barangId: 'b1',
        namaBarang: 'Aqua',
        notifBaru: notif1,
      );
      final secondSame = NotifikasiStore.instance.sinkronNotifikasiStokBarang(
        barangId: 'b1',
        namaBarang: 'Aqua',
        notifBaru: notif1,
      );

      expect(firstInsert, isTrue);
      expect(secondSame, isFalse);
      expect(
        NotifikasiStore.instance.semua.where((n) => n.id == 'stok_item_b1').length,
        1,
      );
    });

    test('mengganti notifikasi lama saat stok berubah dan menghapus saat stok aman', () {
      final notifStok3 = NotifikasiModel(
        id: 'stok_item_b2',
        judul: 'Stok Menipis: Kopi',
        pesan: 'Sisa stok Kopi tinggal 3 pcs',
        waktu: DateTime.now(),
        kategori: KategoriNotif.stok,
        routeTarget: 'stok',
      );
      final notifStok1 = NotifikasiModel(
        id: 'stok_item_b2',
        judul: 'Stok Menipis: Kopi',
        pesan: 'Sisa stok Kopi tinggal 1 pcs',
        waktu: DateTime.now(),
        kategori: KategoriNotif.stok,
        routeTarget: 'stok',
      );

      NotifikasiStore.instance.sinkronNotifikasiStokBarang(
        barangId: 'b2',
        namaBarang: 'Kopi',
        notifBaru: notifStok3,
      );
      final updated = NotifikasiStore.instance.sinkronNotifikasiStokBarang(
        barangId: 'b2',
        namaBarang: 'Kopi',
        notifBaru: notifStok1,
      );

      expect(updated, isTrue);
      final stokNotifs =
          NotifikasiStore.instance.semua.where((n) => n.id == 'stok_item_b2').toList();
      expect(stokNotifs.length, 1);
      expect(stokNotifs.first.pesan, contains('1 pcs'));

      // Saat stok sudah di-restock (aman), notifikasi stok lama otomatis dihapus
      NotifikasiStore.instance.sinkronNotifikasiStokBarang(
        barangId: 'b2',
        namaBarang: 'Kopi',
        notifBaru: null,
      );
      expect(
        NotifikasiStore.instance.semua.where((n) => n.id == 'stok_item_b2'),
        isEmpty,
      );
    });
  });

  group('8. AuthService (Normalisasi Variasi Nomor HP Multi-HP)', () {
    test('phoneVariants menghasilkan format 08, 628, dan +628 yang setara', () {
      final variants = AuthService.phoneVariants('0812-9950-7150');
      expect(variants, contains('081299507150'));
      expect(variants, contains('6281299507150'));
      expect(variants, contains('+6281299507150'));
    });

    test('isSamePhone mencocokkan awalan 08, +628, 628, dan spasi/strip secara akurat', () {
      expect(AuthService.isSamePhone('081299507150', '+62 812-9950-7150'), isTrue);
      expect(AuthService.isSamePhone('6283150614410', '083150614410'), isTrue);
      expect(AuthService.isSamePhone('081299507150', '083150614410'), isFalse);
    });
  });

  group('9. BarcodeValidator (Checksum GS1 EAN-13 / EAN-8 / Anti-Salah Baca)', () {
    test('menerima barcode EAN-13 valid dan menolak digit checksum salah', () {
      // Indomie Goreng EAN-13 valid: 8998866200578 (cek ulang: 8990000000000 -> gunakan 8992761136017 / 8996001600269)
      expect(BarcodeValidator.isValidBarcode('8996001600269', BarcodeFormat.ean13), isTrue);
      expect(BarcodeValidator.isValidBarcode('8996001600260', BarcodeFormat.ean13), isFalse);
      expect(BarcodeValidator.isValidBarcode('12345', BarcodeFormat.ean13), isFalse);
    });

    test('menerima EAN-8 dan UPC-A valid serta menolak kode korup', () {
      expect(BarcodeValidator.isValidBarcode('96385074', BarcodeFormat.ean8), isTrue);
      expect(BarcodeValidator.isValidBarcode('96385075', BarcodeFormat.ean8), isFalse);
      expect(BarcodeValidator.isValidBarcode('036000291452', BarcodeFormat.upcA), isTrue);
      expect(BarcodeValidator.isValidBarcode('036000291459', BarcodeFormat.upcA), isFalse);
    });
  });

  group('10. Cloud Roundtrip tgl_kedaluwarsa & Multi-Batch Kedaluwarsa', () {
    test('toCloudRow -> BarangModel.fromMap mempertahankan tgl_kedaluwarsa dan batas_min secara utuh', () {
      final original = BarangModel(
        id: 'tp-1',
        nama: 'Teh Pucuk Harum Original',
        barcode: '8996001600146',
        kategori: 'Minuman',
        hargaBeli: 3500,
        hargaJual: 4000,
        stok: 14,
        batasMin: 8,
        tglKedaluwarsa: DateTime(2026, 10, 2),
      );

      final cloudRow = original.toCloudRow('081299507150');
      final parsed = BarangModel.fromMap(cloudRow);

      expect(parsed.tglKedaluwarsa, isNotNull);
      expect(parsed.tglKedaluwarsa!.year, 2026);
      expect(parsed.tglKedaluwarsa!.month, 10);
      expect(parsed.tglKedaluwarsa!.day, 2);
      expect(parsed.batasMin, 8);
      expect(parsed.isLewatKedaluwarsa, isTrue);
    });

    test('dua batch produk sama dengan dua tanggal kedaluwarsa tersimpan utuh & agregasi stok menipis akurat', () {
      final batch1 = BarangModel(
        id: 'tp-b1',
        nama: 'Teh Pucuk Harum Original',
        barcode: '8996001600146',
        kategori: 'Minuman',
        hargaBeli: 3500,
        hargaJual: 4000,
        stok: 6,
        batasMin: 10,
        tglKedaluwarsa: DateTime.now().add(const Duration(days: 5)),
      );
      final batch2 = BarangModel(
        id: 'tp-b2',
        nama: 'Teh Pucuk Harum Original',
        barcode: '8996001600146',
        kategori: 'Minuman',
        hargaBeli: 3500,
        hargaJual: 4000,
        stok: 14,
        batasMin: 10,
        tglKedaluwarsa: DateTime.now().add(const Duration(days: 120)),
      );

      BarangStore.instance.tambahBarang(batch2);
      BarangStore.instance.tambahBarang(batch1);

      final siblings = BarangStore.instance.cariSemuaBatchSejenis(batch1);
      expect(siblings.length, 2);
      expect(siblings.first.id, 'tp-b1'); // FEFO terdekat duluan
      expect(BarangStore.instance.semuaBerKedaluwarsa.length, 2);
      expect(BarangStore.instance.hampirKedaluwarsa.length, 1);
      // Total stok 6 + 14 = 20 > batasMin 10 -> TIDAK boleh dianggap stok menipis
      expect(BarangStore.instance.stokMenipis, isEmpty);
    });

    test('batch aman tidak menghapus notifikasi kedaluwarsa milik batch lain dari produk yang sama', () {
      final notifBatchDekat = NotifikasiModel(
        id: 'exp_item_tp-b1',
        judul: 'Peringatan Kedaluwarsa: Teh Pucuk Harum Original',
        pesan: 'Batch Exp 12 Des 2026 tersisa 2 hari!',
        waktu: DateTime.now(),
        kategori: KategoriNotif.stok,
        routeTarget: 'kedaluwarsa',
      );

      NotifikasiStore.instance.sinkronNotifikasiKedaluwarsaBarang(
        barangId: 'tp-b1',
        namaBarang: 'Teh Pucuk Harum Original',
        notifBaru: notifBatchDekat,
      );
      // Batch 2 masih aman (notifBaru: null) -> notif batch 1 tidak boleh terhapus
      NotifikasiStore.instance.sinkronNotifikasiKedaluwarsaBarang(
        barangId: 'tp-b2',
        namaBarang: 'Teh Pucuk Harum Original',
        notifBaru: null,
      );

      expect(
        NotifikasiStore.instance.semua.where((n) => n.id == 'exp_item_tp-b1').length,
        1,
      );
    });

    test('analisis laba menggabungkan sisa stok multi-batch tanpa menggandakan jumlah terjual', () {
      BarangStore.instance.tambahBarang(BarangModel(
        id: 'tp-1',
        nama: 'Teh Pucuk',
        barcode: '8996001600146',
        kategori: 'Minuman',
        hargaBeli: 3500,
        hargaJual: 4000,
        stok: 4,
        tglKedaluwarsa: DateTime(2026, 12, 20),
      ));
      BarangStore.instance.tambahBarang(BarangModel(
        id: 'tp-2',
        nama: 'Teh Pucuk',
        barcode: '8996001600146',
        kategori: 'Minuman',
        hargaBeli: 3500,
        hargaJual: 4000,
        stok: 10,
        tglKedaluwarsa: DateTime(2027, 4, 15),
      ));
      TransaksiStore.instance.tambahTransaksi(TransaksiModel(
        id: 'trx-tp',
        kode: 'TRX-0099',
        kasir: 'Radika',
        metode: 'Tunai',
        status: 'Selesai',
        total: 12000,
        items: [
          ItemKeranjang(id: 'tp-1', nama: 'Teh Pucuk', harga: 4000, jumlah: 3),
        ],
      ));

      final analisis = LaporanService.instance.getProdukAnalisisByPeriode('Semua');
      expect(analisis.length, 1);
      expect(analisis.first.terjual, 3);
      expect(analisis.first.sisaStok, 14);
    });

    test('daftarProdukTergabung menggabungkan multi-batch jadi 1 produk & otomatis memilih batch FEFO terdekat', () {
      // Simulasi kasus Radika: Masako tanpa barcode dengan 2 tanggal kedaluwarsa
      final batchDekat = BarangModel(
        id: 'masako-dekat',
        nama: 'Masako',
        barcode: '',
        kategori: 'Sembako',
        hargaBeli: 4000,
        hargaJual: 5000,
        stok: 20,
        tglKedaluwarsa: DateTime(2026, 12, 10),
      );
      final batchJauh = BarangModel(
        id: 'masako-jauh',
        nama: 'Masako',
        barcode: '',
        kategori: 'Sembako',
        hargaBeli: 4000,
        hargaJual: 5000,
        stok: 12,
        tglKedaluwarsa: DateTime(2027, 6, 7),
      );

      // Batch jauh dimasukkan belakangan (berada di indeks 0 _list)
      BarangStore.instance.tambahBarang(batchDekat);
      BarangStore.instance.tambahBarang(batchJauh);

      final grupList = BarangStore.instance.daftarProdukTergabung();
      expect(grupList.length, 1); // Tampil 1 produk Masako saja!
      expect(grupList.first.totalStok, 32);
      expect(grupList.first.jumlahBatch, 2);
      expect(grupList.first.batchPrioritas.id, 'masako-dekat'); // Otomatis pilih 10 Des 2026 dulu!

      // Ketika 20 pcs batch dekat sudah habis diambil di keranjang, otomatis rollover ke batch 7 Jun 2027
      final setelahBatch1Penuh = BarangStore.instance.daftarProdukTergabung(
        qtyDiKeranjangById: {'masako-dekat': 20},
      );
      expect(setelahBatch1Penuh.first.totalSisaTersedia, 12);
      expect(setelahBatch1Penuh.first.batchPrioritas.id, 'masako-jauh');
    });
  });
}
