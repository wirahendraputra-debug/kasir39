export interface Supplier {
  id: string
  name: string
  phone: string
  address: string
  is_active: boolean
  created_at: string
}

export interface PurchaseItemSummary {
  id: string
  product_id: string
  qty: number
  buy_price: number
  products?: { code: string; name: string; unit: string } | null
}

export interface Purchase {
  id: string
  supplier_id: string | null
  date: string
  total: number
  note: string
  request_id: string
  created_at: string
  suppliers?: { name: string } | null
  purchase_items?: PurchaseItemSummary[]
}

export interface StockMovement {
  id: string
  product_id: string
  type: 'purchase' | 'sale' | 'adjustment'
  qty: number
  ref_id: string | null
  note: string
  created_at: string
}

