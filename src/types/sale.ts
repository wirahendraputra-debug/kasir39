export type PaymentMethodKind = 'tunai' | 'bank' | 'digital'

export interface PaymentMethod {
  id: string
  code: string
  name: string
  kind: PaymentMethodKind
  is_active: boolean
  sort_order: number
  account_id: string | null
  created_at: string
  updated_at?: string
}

export interface ReceiptItem {
  name: string
  qty: number
  unit: string
  price: number
  subtotal: number
  discountAmount?: number
  note?: string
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
  paymentMethodCode?: string
  paymentMethodName?: string
  paymentReference?: string
  customerName?: string
  memberCode?: string
  subtotal?: number
  memberDiscountAmount?: number
  pointsRedeemed?: number
  pointsDiscountAmount?: number
  pointsEarned?: number
}

export interface SaleItemRecord {
  id: string
  product_id: string | null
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
  payment_method_code?: string
  payment_reference?: string
  status: 'completed' | 'void'
  void_reason: string
  voided_at: string | null
  created_at: string
  sale_items?: SaleItemRecord[]
}

