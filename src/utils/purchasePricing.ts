import type { DiscountType, PpnMode } from '@/types/logistics'

export interface PricingItemInput {
  qty: number
  buyPrice: number
  discountType: DiscountType | null
  discountValue: number
}

export interface PricingNoteInput {
  items: PricingItemInput[]
  discountType: DiscountType | null
  discountValue: number
  ppnMode: PpnMode
  ppnRate: number
  ppnAsCost?: boolean
}

export interface ComputedPricingItem {
  gross: number
  discountAmount: number
  lineTotal: number
  effectiveUnitCost: number
}

export interface ComputedPurchasePricing {
  items: ComputedPricingItem[]
  subtotal: number
  discountAmount: number
  afterDiscount: number
  dpp: number
  ppnAmount: number
  total: number
  error: string | null
}

export function roundRupiah(value: number): number {
  return Math.round(value)
}

export function round4(value: number): number {
  return Math.round(value * 10000) / 10000
}

export function round2(value: number): number {
  return Math.round(value * 100) / 100
}

export function calculatePurchasePricing(input: PricingNoteInput): ComputedPurchasePricing {
  const ppnRate = Number(input.ppnRate ?? 0)
  if (Number.isNaN(ppnRate) || ppnRate < 0 || ppnRate > 100) {
    return {
      items: [],
      subtotal: 0,
      discountAmount: 0,
      afterDiscount: 0,
      dpp: 0,
      ppnAmount: 0,
      total: 0,
      error: 'Tarif PPN harus antara 0 sampai 100.',
    }
  }

  let subtotal = 0
  const rawItems: { qty: number; gross: number; discountAmount: number; lineTotal: number }[] = []

  for (const item of input.items) {
    const qty = Number(item.qty || 0)
    const buyPrice = Number(item.buyPrice || 0)
    if (Number.isNaN(qty) || qty <= 0) {
      return {
        items: [],
        subtotal: 0,
        discountAmount: 0,
        afterDiscount: 0,
        dpp: 0,
        ppnAmount: 0,
        total: 0,
        error: 'Jumlah barang harus lebih dari 0.',
      }
    }
    if (Number.isNaN(buyPrice) || buyPrice < 0) {
      return {
        items: [],
        subtotal: 0,
        discountAmount: 0,
        afterDiscount: 0,
        dpp: 0,
        ppnAmount: 0,
        total: 0,
        error: 'Harga beli tidak boleh negatif.',
      }
    }

    const gross = qty * buyPrice
    let itemDiscountAmount = 0
    const discVal = Number(item.discountValue || 0)

    if (item.discountType === 'persen') {
      if (Number.isNaN(discVal) || discVal < 0 || discVal > 100) {
        return {
          items: [],
          subtotal: 0,
          discountAmount: 0,
          afterDiscount: 0,
          dpp: 0,
          ppnAmount: 0,
          total: 0,
          error: 'Diskon persen item harus antara 0 sampai 100.',
        }
      }
      itemDiscountAmount = (gross * discVal) / 100
    } else if (item.discountType === 'nominal') {
      if (Number.isNaN(discVal) || discVal < 0) {
        return {
          items: [],
          subtotal: 0,
          discountAmount: 0,
          afterDiscount: 0,
          dpp: 0,
          ppnAmount: 0,
          total: 0,
          error: 'Diskon nominal item tidak boleh negatif.',
        }
      }
      if (discVal > gross) {
        return {
          items: [],
          subtotal: 0,
          discountAmount: 0,
          afterDiscount: 0,
          dpp: 0,
          ppnAmount: 0,
          total: 0,
          error: 'Diskon item tidak boleh melebihi nilai baris.',
        }
      }
      itemDiscountAmount = discVal
    }

    const lineTotal = gross - itemDiscountAmount
    subtotal += lineTotal
    rawItems.push({
      qty,
      gross,
      discountAmount: itemDiscountAmount,
      lineTotal,
    })
  }

  let notaDiscountAmount = 0
  const notaDiscVal = Number(input.discountValue || 0)

  if (input.discountType === 'persen') {
    if (Number.isNaN(notaDiscVal) || notaDiscVal < 0 || notaDiscVal > 100) {
      return {
        items: [],
        subtotal: round2(subtotal),
        discountAmount: 0,
        afterDiscount: 0,
        dpp: 0,
        ppnAmount: 0,
        total: 0,
        error: 'Diskon persen nota harus antara 0 sampai 100.',
      }
    }
    notaDiscountAmount = (subtotal * notaDiscVal) / 100
  } else if (input.discountType === 'nominal') {
    if (Number.isNaN(notaDiscVal) || notaDiscVal < 0) {
      return {
        items: [],
        subtotal: round2(subtotal),
        discountAmount: 0,
        afterDiscount: 0,
        dpp: 0,
        ppnAmount: 0,
        total: 0,
        error: 'Diskon nominal nota tidak boleh negatif.',
      }
    }
    if (notaDiscVal > subtotal) {
      return {
        items: [],
        subtotal: round2(subtotal),
        discountAmount: 0,
        afterDiscount: 0,
        dpp: 0,
        ppnAmount: 0,
        total: 0,
        error: 'Diskon nota tidak boleh melebihi subtotal.',
      }
    }
    notaDiscountAmount = notaDiscVal
  }

  const afterDiscount = subtotal - notaDiscountAmount
  let dpp = 0
  let ppnAmount = 0
  let total = 0

  if (input.ppnMode === 'tanpa') {
    dpp = roundRupiah(afterDiscount)
    ppnAmount = 0
    total = dpp
  } else if (input.ppnMode === 'exclude') {
    dpp = roundRupiah(afterDiscount)
    ppnAmount = roundRupiah((dpp * ppnRate) / 100)
    total = dpp + ppnAmount
  } else {
    total = roundRupiah(afterDiscount)
    dpp = roundRupiah(total / (1 + ppnRate / 100))
    ppnAmount = total - dpp
  }

  const ppnAsCost = input.ppnAsCost ?? true
  const costBasis = ppnAsCost ? total : dpp

  const computedItems: ComputedPricingItem[] = rawItems.map((it) => {
    const allocatedCost = subtotal > 0 ? (it.lineTotal / subtotal) * costBasis : 0
    return {
      gross: round2(it.gross),
      discountAmount: round2(it.discountAmount),
      lineTotal: round2(it.lineTotal),
      effectiveUnitCost: round4(allocatedCost / it.qty),
    }
  })

  return {
    items: computedItems,
    subtotal: round2(subtotal),
    discountAmount: round2(notaDiscountAmount),
    afterDiscount: round2(afterDiscount),
    dpp,
    ppnAmount,
    total,
    error: null,
  }
}

