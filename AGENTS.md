# Aturan Project: Kasir Warung

Sistem kasir untuk warung kecil, pengganti program FoxPro lama. Detail tahapan ada di `RENCANA.md`.

## Bahasa
- Balas dan jelaskan dalam Bahasa Indonesia.
- Teks di aplikasi (UI, pesan error) Bahasa Indonesia.
- Nama variabel, tabel, dan kolom dalam Bahasa Inggris.

## Notifikasi UI
- Setiap notifikasi error maupun sukses harus ditampilkan sebagai pop-up (toast) di pojok kanan atas lewat `useToast`, bukan banner inline yang menggeser tata letak UI.

## Stack
- Vue 3 (`<script setup>`) + Vite + TypeScript
- Vue Router, Pinia
- Tailwind CSS v3 (JANGAN v4)
- Supabase (Auth + Postgres) lewat `@supabase/supabase-js`
- `vite-plugin-pwa`
- Deploy: Vercel

## Target perangkat
- PC kasir Windows 7 dengan Chrome 109. Set `build.target: 'chrome109'`.
- Jangan pakai fitur CSS/JS yang belum ada di Chrome 109.
- PC lama: bundle kecil, hindari library UI besar dan animasi berat.

## Keyboard friendly (wajib di semua halaman)
- Semua aksi bisa dilakukan tanpa mouse.
- Fokus otomatis ke input utama saat halaman atau modal dibuka.
- Enter = simpan / pindah ke input berikutnya. Esc = tutup / batal.
- Panah atas/bawah memilih baris tabel dan hasil pencarian.
- F2 = tambah data, F4 = cari, Delete = hapus baris terpilih (dengan konfirmasi).
- Delete tidak boleh menghapus data saat kursor ada di dalam input.
- Jangan pakai F5, F11, F12, Ctrl+N, Ctrl+T, Ctrl+W.
- Fokus harus terlihat jelas. Fokus terkurung di dalam modal dan kembali ke asal saat ditutup.
- Tampilkan petunjuk tombol di bagian bawah layar.
- Buat satu composable untuk shortcut, jangan pasang listener acak di tiap komponen.

## Database
- Semua perubahan skema lewat file SQL di `supabase/migrations/`.
- RLS aktif di semua tabel, hanya `authenticated`, dengan `grant` eksplisit.
- Pendaftaran publik dimatikan; user dibuat manual di dashboard.
- Proses multi-tabel (barang masuk, penjualan) wajib satu fungsi RPC (atomik).
- Stok hanya berubah lewat `stock_movements`, tidak diedit langsung dari form produk.
- Uang pakai `numeric`, bukan float.
- Data master tidak dihapus permanen; pakai `is_active = false`.

## Keamanan
- Hanya publishable/anon key di frontend. JANGAN pernah `service_role` / secret key.
- `.env` tidak di-commit. Sediakan `.env.example`.

## Cara kerja
- Kerjakan SATU step saja (lihat folder `prompts/`), lalu berhenti dan minta saya tes.
- Tampilkan rencana singkat sebelum menulis kode.
- Jangan menambah fitur di luar tahap yang diminta.
- Jangan menjalankan SQL yang menghapus tabel/data tanpa izin saya.
- Setelah selesai, jalankan `npm run build` dan perbaiki error.
