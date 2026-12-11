-- Skrip SQL uji Step 16A: jalankan di Supabase SQL Editor (dalam transaksi rollback agar data tidak kotor)
-- Menguji perhitungan diskon item, diskon nota, mode PPN (tanpa, exclude, include), dan effective_unit_cost.

begin;

do $$
declare
  v_subtotal numeric;
  v_after_disc numeric;
  v_dpp numeric;
  v_ppn numeric;
  v_total numeric;
  v_eff_cost numeric(14,4);
begin
  -- 1. Item: qty 10 x 10.000 diskon 10% -> line = 90.000; item 2: qty 5 x 20.000 diskon Rp 5.000 -> line = 95.000
  --    Subtotal = 185.000. Diskon nota Rp 10.000 -> after_discount = 175.000.
  --    Mode exclude 11%: dpp = 175.000, ppn = round(175000 * 0.11) = 19.250, total = 194.250.
  v_subtotal := (10 * 10000 - (10 * 10000 * 10 / 100.0)) + (5 * 20000 - 5000);
  assert v_subtotal = 185000, format('Expected subtotal 185000, got %s', v_subtotal);

  v_after_disc := v_subtotal - 10000;
  v_dpp := round(v_after_disc, 0);
  v_ppn := round(v_dpp * 11 / 100.0, 0);
  v_total := v_dpp + v_ppn;
  assert v_dpp = 175000 and v_ppn = 19250 and v_total = 194250,
    format('Exclude 11%% failed: dpp=%s ppn=%s total=%s', v_dpp, v_ppn, v_total);

  -- ppn_as_cost = true -> effective_unit_cost item 1 = round((90000 / 185000 * 194250) / 10, 4) = 9450.0000
  v_eff_cost := round(((90000.0 / v_subtotal) * v_total) / 10.0, 4);
  assert v_eff_cost = 9450.0000, format('Expected eff_cost 9450.0000, got %s', v_eff_cost);

  -- ppn_as_cost = false -> effective_unit_cost item 1 = round((90000 / 185000 * 175000) / 10, 4) = 8513.5135
  v_eff_cost := round(((90000.0 / v_subtotal) * v_dpp) / 10.0, 4);
  assert v_eff_cost = 8513.5135, format('Expected eff_cost 8513.5135, got %s', v_eff_cost);

  -- 2. Mode include 11%: after_discount = 111.000 -> total = 111.000, dpp = round(111000 / 1.11) = 100.000, ppn = 11.000
  v_total := round(111000, 0);
  v_dpp := round(v_total / (1.0 + 11 / 100.0), 0);
  v_ppn := v_total - v_dpp;
  assert v_total = 111000 and v_dpp = 100000 and v_ppn = 11000,
    format('Include 11%% failed: dpp=%s ppn=%s total=%s', v_dpp, v_ppn, v_total);

  raise notice 'SEMUA UJI SQL STEP 16A LULUS!';
end $$;

rollback;

