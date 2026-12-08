# Step 09: Transaksi: layar kasir

## Prompt
```
Baca AGENTS.md. Kerjakan Step 09 saja: Transaksi: layar kasir.
Buat migration sales dan sale_items serta layar kasir. Fokus selalu kembali
ke input scan. Scan/cari, ubah qty, hapus item, F9 bayar, hitung kembalian.
Simpan lewat satu RPC atomik yang juga mencatat stock_movements; harga
diambil di server. Cegah transaksi dobel dengan request id unik.
Kalau gagal, keranjang jangan hilang.
Setelah selesai, beri tahu cara mengetesnya lalu berhenti.
```

## Cek
- [ ] Satu transaksi penuh tanpa mouse
- [ ] Putus internet saat bayar, keranjang tetap ada
- [ ] Stok berkurang sesuai penjualan
- [ ] Commit: `git add .` lalu `git commit -m "step 09"`
