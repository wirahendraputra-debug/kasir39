export interface ReceiptItem {
  name: string
  qty: number
  unit: string
  price: number
  subtotal: number
}

export interface ReceiptData {
  number: string
  createdAt: string
  status: 'completed' | 'void'
  voidReason?: string
  items: ReceiptItem[]
  total: number
  paid: number
  change: number
}

export interface SaleItemRecord {
  id: string
  product_id: string
  qty: number
  price: number
  buy_price: number
  products?: { code: string; name: string; unit: string } | null
}

export interface CashierSession {
  id: string
  user_id: string
  transaction_date: string
  opening_cash: number
  closing_cash: number | null
  status: 'open' | 'closed'
  opened_at: string
  closed_at: string | null
}

export interface SaleRecord {
  id: string
  number: string
  total: number
  paid: number
  change: number
  status: 'completed' | 'void'
  void_reason: string
  voided_at: string | null
  created_at: string
  sale_items?: SaleItemRecord[]
}

