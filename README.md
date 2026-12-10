# Kasir Warung

## Persiapan
1. Pastikan Node.js dan Git sudah terpasang.
2. Buka folder ini di Antigravity.
3. Jalankan `git init`.
4. Buat project Supabase, salin `.env.example` jadi `.env`, isi URL dan publishable key.

## Cara pakai
Salin isi kotak Prompt dari file di `prompts/` satu per satu, sesuai urutan. Tes dulu, baru lanjut.

Kalau ada error, tempel pesannya lalu tulis: `perbaiki ini saja, jangan ubah yang lain`.

## Progres
- [ ] [Step 01: Setup project](prompts/01-setup-project.md)
- [ ] [Step 02: Layout, keyboard, PWA](prompts/02-layout-keyboard-pwa.md)
- [ ] [Step 03: Login](prompts/03-login.md)
- [ ] [Step 04: Master data: kategori](prompts/04-kategori.md)
- [ ] [Step 05: Master data: produk](prompts/05-produk.md)
- [ ] [Step 06: Impor produk dari CSV](prompts/06-impor-produk.md)
- [ ] [Step 07: Logistik: supplier dan barang masuk](prompts/07-supplier-barang-masuk.md)
- [ ] [Step 08: Logistik: stok](prompts/08-stok.md)
- [ ] [Step 09: Transaksi: layar kasir](prompts/09-kasir.md)
- [ ] [Step 10: Transaksi: struk dan pembatalan](prompts/10-struk-batal.md)
- [ ] [Step 11: Laporan dan backup](prompts/11-laporan-backup.md)
- [ ] [Step 12: Deploy](prompts/12-deploy.md)

## Mode Offline & Sinkronisasi

### Cara Kerja Mode Offline
1. **Cache Aplikasi (PWA)**: Seluruh aset aplikasi (HTML, JS, CSS, ikon) disimpan lokal oleh service worker sehingga aplikasi tetap bisa dibuka dan di-refresh saat internet mati.
2. **Database Lokal (IndexedDB / Dexie)**:
   - Data produk dan kategori ditarik otomatis ke database lokal (`kasir_warung_dexie`) saat aplikasi dibuka dan setiap 5 menit ketika online.
   - Layar Kasir membaca produk dari penyimpanan lokal (baik saat online maupun offline) sehingga scan barcode dan pencarian nama (`F3`) tetap cepat.
3. **Transaksi Saat Offline**:
   - Jika koneksi terputus, transaksi kasir tetap berjalan normal dan disimpan ke antrean lokal (`pending_sales`) dengan nomor struk lokal `PC1-YYYYMMDD-0001`.
   - Struk tetap bisa langsung dicetak, serta transaksi hari ini tetap bisa dilihat dan dicetak ulang lewat tombol **Riwayat (F7)**.
4. **Kirim Otomatis ke Server**:
   - Saat internet kembali tersambung (atau setiap 30 detik jika ada antrean), worker akan mengirim transaksi secara berurutan dari yang paling lama ke server melalui RPC `sync_sale`.
   - Status sinkronisasi dapat dipantau langsung dari badge di header (`Online, semua tersinkron` atau `N transaksi belum tersinkron`) dan halaman **Antrean Sync**.

### Apa yang Tidak Bisa Dilakukan Saat Offline
- **Login akun baru / Ganti akun** (butuh koneksi ke Supabase Auth; akun yang sudah login tetap dipertahankan dan tidak di-logout paksa saat offline).
- **Mengelola data master & logistik** (tambah/edit/hapus Kategori, Produk, Satuan, Supplier, Barang Masuk, Penyesuaian Stok, Role & Akses, dan Profil Outlet).
- **Membatalkan (void) transaksi** atau melihat laporan lengkap lintas tanggal dari server.
- **Menarik pembaruan harga/produk terbaru** dari server sebelum koneksi kembali online.

### Langkah Jika Antrean Sync Gagal (`Failed` atau Pending > 24 Jam)
1. **Jangan hapus cache/data browser** dan jangan tutup paksa jika ada peringatan *beforeunload*.
2. Buka halaman **Antrean Sync** (klik badge status di header atau pilih dari Menu Utama).
3. Klik **Export antrean** untuk mengamankan cadangan semua transaksi `pending` dan `failed` ke file `.json` (dan `.csv` ringkas).
4. Pilih baris yang berstatus `Failed` lalu tekan `Enter` (atau klik **Detail**) untuk membaca pesan error dari server:
   - Jika masalah koneksi sementara, pastikan internet stabil lalu klik **Coba Lagi** (`F4`) atau **Sync Sekarang** (`F2`).
   - Jika error validasi/izin/database (misal session login kedaluwarsa saat lama offline), login ulang jika diminta atau perbaiki data terkait, lalu klik **Coba Lagi**.
   - Jika perlu memindahkan/memulihkan data ke perangkat atau browser lain, gunakan tombol **Import antrean** dengan file `.json` hasil export (sistem otomatis mencegah duplikasi berdasarkan `client_request_id`).
