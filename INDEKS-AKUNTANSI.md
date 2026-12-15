# Urutan modul akuntansi

Mulai tiap step di percakapan baru di Antigravity. Tes, commit, lalu lanjut.

| Step | File | Model disarankan |
|---|---|---|
| 18 | 18-coa.md | Hydrogen Medium |
| 18B | 18b-metode-pembayaran.md | Hydrogen Medium |
| 16A, 16, 17 | PPN, diskon, hutang (sebelum Step 22) | Hydrogen Medium |
| 19 | 19-pengaturan-akun-periode.md | Hydrogen Medium |
| 20 | 20-mesin-jurnal.md | Neon Medium |
| 21 | 21-kas-bank.md | Hydrogen Medium |
| 21B | 21b-hpp-rata-rata.md | Neon Medium |
| 21C | 21c-saldo-awal.md | Hydrogen High atau Neon Medium |
| 22 | 22-posting-otomatis.md | Neon Medium |
| 23 | 23-laporan-keuangan.md | Hydrogen High |
| 24 | 24-tutup-buku.md | Hydrogen High atau Neon Medium |

Catatan:
- Step 20 sampai 24 diuji di project Supabase staging dulu. Jurnal tidak bisa dihapus.
- Step 21C dikerjakan di project yang dipakai warung, setelah data nyata (kas, bank, stok, hutang) dihitung.
- Setiap prompt menyuruh agen membaca kode yang sudah ada dulu. Kalau struktur kodemu berbeda
  dari yang diasumsikan, agen akan menyesuaikan dan Anda cukup memeriksa rencananya.
