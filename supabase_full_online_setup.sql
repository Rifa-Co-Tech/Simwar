-- ============================================================================
-- SIMWAR — Skema Database FULL ONLINE Multi-HP (Multi-Tenant per Warung)
-- Jalankan SEKALI di Supabase Dashboard -> SQL Editor -> New Query -> Run
-- Aman dijalankan ulang (IF NOT EXISTS), tidak menghapus data lama.
-- ============================================================================

-- 1. Tambahkan kolom relasi warung pada tabel pengguna agar Pemilik & Penjaga
--    otomatis terhubung meski login dari HP yang berbeda.
ALTER TABLE public.pengguna
  ADD COLUMN IF NOT EXISTS owner_phone text,
  ADD COLUMN IF NOT EXISTS nama_warung text;

-- Isi owner_phone otomatis untuk akun Pemilik lama yang belum terisi
UPDATE public.pengguna
SET owner_phone = regexp_replace(coalesce(nomor_hp, ''), '[^0-9a-zA-Z_]', '', 'g')
WHERE lower(coalesce(peran, '')) = 'pemilik'
  AND (owner_phone IS NULL OR owner_phone = '');

-- 2. Pengaturan & Identitas Warung (1 baris per warung / owner_phone)
CREATE TABLE IF NOT EXISTS public.simwar_pengaturan (
  owner_phone text PRIMARY KEY,
  data jsonb NOT NULL DEFAULT '{}'::jsonb,
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 3. Katalog Barang & Stok (terisolasi per owner_phone + mendukung foto cloud)
CREATE TABLE IF NOT EXISTS public.simwar_barang (
  id text PRIMARY KEY,
  owner_phone text NOT NULL,
  nama text NOT NULL,
  barcode text NOT NULL DEFAULT '',
  kategori text NOT NULL DEFAULT 'Sembako',
  harga_beli integer NOT NULL DEFAULT 0,
  harga_jual integer NOT NULL DEFAULT 0,
  stok integer NOT NULL DEFAULT 0,
  batas_min integer NOT NULL DEFAULT 10,
  satuan text NOT NULL DEFAULT 'pcs',
  tgl_kedaluwarsa text,
  is_titipan boolean NOT NULL DEFAULT false,
  nama_pemasok text,
  foto_data text,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_simwar_barang_owner ON public.simwar_barang (owner_phone);

-- 4. Riwayat Transaksi Kasir & Pelunasan
CREATE TABLE IF NOT EXISTS public.simwar_transaksi (
  id text PRIMARY KEY,
  owner_phone text NOT NULL,
  kode text NOT NULL,
  kasir text NOT NULL DEFAULT '',
  metode text NOT NULL DEFAULT 'Tunai',
  status text NOT NULL DEFAULT 'Selesai',
  total integer NOT NULL DEFAULT 0,
  nama_pelanggan text,
  waktu_custom text,
  tanggal_custom text,
  items jsonb NOT NULL DEFAULT '[]'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_simwar_transaksi_owner ON public.simwar_transaksi (owner_phone);

-- 5. Catatan Kasbon Pelanggan
CREATE TABLE IF NOT EXISTS public.simwar_kasbon (
  id text PRIMARY KEY,
  owner_phone text NOT NULL,
  nama text NOT NULL,
  nomor_hp text NOT NULL DEFAULT '-',
  sejak text NOT NULL DEFAULT '',
  total_utang integer NOT NULL DEFAULT 0,
  riwayat jsonb NOT NULL DEFAULT '[]'::jsonb,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_simwar_kasbon_owner ON public.simwar_kasbon (owner_phone);

-- 6. Barang Masuk (Pasokan Distributor & Titipan Warga)
CREATE TABLE IF NOT EXISTS public.simwar_barang_masuk (
  id text PRIMARY KEY,
  owner_phone text NOT NULL,
  tanggal timestamptz NOT NULL DEFAULT now(),
  jenis text NOT NULL DEFAULT 'distributor',
  nama_pemasok text NOT NULL DEFAULT '',
  no_faktur text,
  items jsonb NOT NULL DEFAULT '[]'::jsonb,
  total_nilai integer NOT NULL DEFAULT 0,
  status_bayar text NOT NULL DEFAULT 'lunas',
  jatuh_tempo text,
  catatan text,
  dicatat_oleh text NOT NULL DEFAULT 'Pemilik',
  sisa_retur integer NOT NULL DEFAULT 0,
  sudah_disetor boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_simwar_barang_masuk_owner ON public.simwar_barang_masuk (owner_phone);

-- 7. Rencana Belanja Warung
CREATE TABLE IF NOT EXISTS public.simwar_rencana_belanja (
  id text PRIMARY KEY,
  owner_phone text NOT NULL,
  barang_id text,
  nama text NOT NULL,
  jumlah integer NOT NULL DEFAULT 1,
  satuan text NOT NULL DEFAULT 'pcs',
  estimasi_harga integer NOT NULL DEFAULT 0,
  toko_tujuan text NOT NULL DEFAULT 'Grosir Berkah',
  is_sudah_dibeli boolean NOT NULL DEFAULT false,
  alasan text NOT NULL DEFAULT 'Manual',
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_simwar_rencana_owner ON public.simwar_rencana_belanja (owner_phone);

-- 8. Laporan Penjaga <-> Pemilik (termasuk foto bukti & riwayat balasan real-time)
CREATE TABLE IF NOT EXISTS public.simwar_laporan (
  id text PRIMARY KEY,
  owner_phone text NOT NULL,
  judul text NOT NULL,
  pengirim text NOT NULL,
  peran_pengirim text NOT NULL DEFAULT 'Penjaga',
  waktu text NOT NULL DEFAULT '',
  pesan text NOT NULL DEFAULT '',
  nama_barang text,
  sisa_stok integer,
  status text NOT NULL DEFAULT 'Baru',
  lampiran jsonb NOT NULL DEFAULT '[]'::jsonb,
  balasan jsonb NOT NULL DEFAULT '[]'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_simwar_laporan_owner ON public.simwar_laporan (owner_phone);

-- 9. Notifikasi Warung
CREATE TABLE IF NOT EXISTS public.simwar_notifikasi (
  id text PRIMARY KEY,
  owner_phone text NOT NULL,
  judul text NOT NULL,
  pesan text NOT NULL DEFAULT '',
  kategori text NOT NULL DEFAULT 'stok',
  is_read boolean NOT NULL DEFAULT false,
  route_target text,
  waktu timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_simwar_notifikasi_owner ON public.simwar_notifikasi (owner_phone);

-- 10. Izin akses & RLS agar aplikasi SIMWAR dapat membaca/menulis data per warung
DO $$
DECLARE
  tbl text;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'simwar_pengaturan',
    'simwar_barang',
    'simwar_transaksi',
    'simwar_kasbon',
    'simwar_barang_masuk',
    'simwar_rencana_belanja',
    'simwar_laporan',
    'simwar_notifikasi'
  ]
  LOOP
    EXECUTE format('GRANT ALL ON TABLE public.%I TO anon, authenticated;', tbl);
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', tbl);
    EXECUTE format('DROP POLICY IF EXISTS simwar_open_policy ON public.%I;', tbl);
    EXECUTE format(
      'CREATE POLICY simwar_open_policy ON public.%I FOR ALL TO anon, authenticated USING (true) WITH CHECK (true);',
      tbl
    );
  END LOOP;
END $$;

-- 11. Aktifkan Supabase Realtime agar perubahan antar-HP langsung masuk instan
DO $$
DECLARE
  tbl text;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'simwar_pengaturan',
    'simwar_barang',
    'simwar_transaksi',
    'simwar_kasbon',
    'simwar_barang_masuk',
    'simwar_rencana_belanja',
    'simwar_laporan',
    'simwar_notifikasi'
  ]
  LOOP
    BEGIN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I;', tbl);
    EXCEPTION WHEN duplicate_object THEN
      -- Sudah terdaftar di publikasi realtime
      NULL;
    END;
  END LOOP;
END $$;
