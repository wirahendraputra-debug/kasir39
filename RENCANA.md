# Rencana Sistem Kasir Warung

## Urutan
| Tahap | Isi |
|---|---|
| 0 | Setup project + PWA |
| 1 | Login |
| 2 | Master data: kategori, produk |
| 3 | Logistik: supplier, barang masuk, penyesuaian stok, kartu stok |
| 4 | Transaksi: kasir, pembayaran, struk 58mm |
| 5 | Laporan, backup, uji paralel |

## Rancangan database
| Tabel | Kolom utama | Tahap |
|---|---|---|
| `categories` | name (unik), is_active | 2 |
| `products` | code/barcode (unik), name, category_id, unit, buy_price, sell_price, stock, min_stock, is_active | 2 |
| `suppliers` | name, phone, address, is_active | 3 |
| `purchases` | supplier_id, date, total, note | 3 |
| `purchase_items` | purchase_id, product_id, qty, buy_price | 3 |
| `stock_movements` | product_id, type (purchase/sale/adjustment), qty (+/-), ref_id, note, created_by | 3 |
| `sales` | number, total, paid, change, status, created_by | 4 |
| `sale_items` | sale_id, product_id, qty, price, buy_price | 4 |

Semua tabel punya `id` dan `created_at`.
Skema ini menggantikan SQL awal (3 tabel dan trigger `reduce_stock`).
Paling aman mulai dari project Supabase baru.

## Catatan PWA
PWA di versi ini = bisa di-install dan tampilan terbuka cepat.
Transaksi **tetap butuh internet**. Mode offline belum termasuk.

---

## Prompt
Ada di folder `prompts/`, jalankan sesuai nomor. Satu step = satu tahap kerja.

---

## Sebelum dipakai di warung
- [ ] Tes di PC kasir asli (Chrome 109)
- [ ] Tes scanner dan printer
- [ ] Impor produk dari data FoxPro, isi stok awal dari hitung fisik
- [ ] Jalankan paralel 1-2 minggu dengan sistem lama
- [ ] Biasakan backup mingguan

## Perlu dicari tahu
- [ ] Satu barang punya banyak satuan? (dus / pak / pcs)
- [ ] Ada harga grosir?
- [ ] Ada pelanggan yang berhutang?
- [ ] Berapa orang yang jadi kasir?
