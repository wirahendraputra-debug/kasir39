## Akuntansi (tambahkan ke AGENTS.md sebelum Step 19)
- Jurnal hanya dibuat lewat fungsi database post_journal dan reverse_journal.
  Jangan INSERT langsung ke journals atau journal_lines, jangan UPDATE atau DELETE jurnal.
- Posting jurnal dilakukan di server, di dalam fungsi (RPC) yang sama dengan transaksinya, bukan dari layar.
- Akun dipilih lewat pemetaan akun (get_mapped_account), jangan menulis kode akun langsung di kode program.
- Uang memakai numeric. Total debit harus sama dengan total kredit.
- Nilai persediaan hanya berubah lewat apply_stock_movement.
- Transaksi sebelum tanggal mulai pembukuan tidak dijurnal.
- Kegagalan posting pada penjualan tidak boleh menggagalkan penjualan; catat ke accounting_posting_errors.
- Setelah periode ditutup, jangan menulis transaksi bertanggal di periode itu.
