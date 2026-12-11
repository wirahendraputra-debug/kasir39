import test from 'node:test'
import assert from 'node:assert/strict'
import { calculatePurchasePricing } from '../src/utils/purchasePricing.ts'

test('mode tanpa PPN + diskon item persen & nominal + diskon nota nominal', () => {
  const res = calculatePurchasePricing({
    items: [
      { qty: 10, buyPrice: 10000, discountType: 'persen', discountValue: 10 }, // 90.000
      { qty: 5, buyPrice: 20000, discountType: 'nominal', discountValue: 5000 }, // 95.000
    ],
    discountType: 'nominal',
    discountValue: 10000,
    ppnMode: 'tanpa',
    ppnRate: 11,
    ppnAsCost: true,
  })

  assert.equal(res.error, null)
  assert.equal(res.subtotal, 185000)
  assert.equal(res.discountAmount, 10000)
  assert.equal(res.afterDiscount, 175000)
  assert.equal(res.dpp, 175000)
  assert.equal(res.ppnAmount, 0)
  assert.equal(res.total, 175000)
  assert.equal(res.items[0].lineTotal, 90000)
  assert.equal(res.items[1].lineTotal, 95000)
})

test('mode exclude 11% dengan ppnAsCost true vs false', () => {
  const baseInput = {
    items: [
      { qty: 10, buyPrice: 10000, discountType: 'persen' as const, discountValue: 10 },
      { qty: 5, buyPrice: 20000, discountType: 'nominal' as const, discountValue: 5000 },
    ],
    discountType: 'nominal' as const,
    discountValue: 10000,
    ppnMode: 'exclude' as const,
    ppnRate: 11,
  }

  const withCost = calculatePurchasePricing({ ...baseInput, ppnAsCost: true })
  assert.equal(withCost.error, null)
  assert.equal(withCost.dpp, 175000)
  assert.equal(withCost.ppnAmount, 19250)
  assert.equal(withCost.total, 194250)
  assert.equal(withCost.items[0].effectiveUnitCost, 9450)

  const withoutCost = calculatePurchasePricing({ ...baseInput, ppnAsCost: false })
  assert.equal(withoutCost.error, null)
  assert.equal(withoutCost.total, 194250)
  assert.equal(withoutCost.items[0].effectiveUnitCost, 8513.5135)
})

test('mode include 11% membulatkan dpp ke rupiah dan ppn = total - dpp', () => {
  const res = calculatePurchasePricing({
    items: [{ qty: 10, buyPrice: 11100, discountType: null, discountValue: 0 }],
    discountType: null,
    discountValue: 0,
    ppnMode: 'include',
    ppnRate: 11,
    ppnAsCost: false,
  })

  assert.equal(res.error, null)
  assert.equal(res.total, 111000)
  assert.equal(res.dpp, 100000)
  assert.equal(res.ppnAmount, 11000)
  assert.equal(res.items[0].effectiveUnitCost, 10000)
})

test('menolak diskon melebihi nilai baris dan tarif di luar 0..100', () => {
  const overItemDisc = calculatePurchasePricing({
    items: [{ qty: 2, buyPrice: 5000, discountType: 'nominal', discountValue: 15000 }],
    discountType: null,
    discountValue: 0,
    ppnMode: 'tanpa',
    ppnRate: 11,
  })
  assert.ok(overItemDisc.error)

  const badRate = calculatePurchasePricing({
    items: [{ qty: 1, buyPrice: 5000, discountType: null, discountValue: 0 }],
    discountType: null,
    discountValue: 0,
    ppnMode: 'exclude',
    ppnRate: 120,
  })
  assert.ok(badRate.error)
})

