export interface Supplier {
  id: string
  name: string
  phone: string
  address: string
  payment_term_days: number
  is_active: boolean
  created_at: string
}

export type DiscountType = 'persen' | 'nominal'
export type PpnMode = 'tanpa' | 'exclude' | 'include'

export interface AppSettings {
  id?: string
  ppn_default_rate: number
  ppn_as_cost: boolean
}

export interface PurchaseItemSummary {
  id: string
  product_id: string
  qty: number
  buy_price: number
  discount_type?: DiscountType | null
  discount_value?: number
  discount_amount?: number
  line_total?: number
  effective_unit_cost?: number
  products?: { code: string; name: string; unit: string } | null
}

export interface Purchase {
  id: string
  supplier_id: string | null
  date: string
  due_date: string
  supplier_invoice_no: string
  supplier_tax_invoice_no?: string
  subtotal?: number
  discount_type?: DiscountType | null
  discount_value?: number
  discount_amount?: number
  ppn_mode?: PpnMode
  ppn_rate?: number
  dpp?: number
  ppn_amount?: number
  total: number
  note: string
  kind?: 'barang' | 'saldo_awal'
  request_id: string
  created_at: string
  suppliers?: { name: string } | null
  purchase_items?: PurchaseItemSummary[]
}

export type PayableStatus = 'belum_bayar' | 'sebagian' | 'lunas' | 'lewat_tempo'

export interface PurchaseBalance {
  purchase_id: string
  owner_id: string
  supplier_id: string | null
  supplier_name: string
  date: string
  due_date: string
  supplier_invoice_no: string
  note: string
  total: number
  paid: number
  outstanding: number
  status: PayableStatus
  created_at: string
}

export interface PayableSummary {
  total_outstanding: number
  overdue_outstanding: number
  due_next_7_days: number
}

export interface SupplierPayableSummary {
  supplier_id: string | null
  supplier_name: string
  unpaid_count: number
  total_outstanding: number
  overdue_outstanding: number
  nearest_due_date: string | null
}

export type PaymentMethod = 'tunai' | 'transfer' | 'lainnya'
export type PaymentStatus = 'active' | 'void'

export interface SupplierPaymentAllocation {
  id: string
  payment_id: string
  purchase_id: string
  amount: number
  purchases?: {
    id: string
    date: string
    due_date: string
    supplier_invoice_no: string
    total: number
  } | null
}

export interface SupplierPayment {
  id: string
  number: string
  supplier_id: string | null
  paid_at: string
  method: PaymentMethod
  total_amount: number
  reference: string
  note: string
  status: PaymentStatus
  void_reason: string
  voided_at: string | null
  client_request_id: string
  created_at: string
  suppliers?: { name: string } | null
  supplier_payment_allocations?: SupplierPaymentAllocation[]
}

export interface PurchasePaymentHistoryItem {
  allocation_id: string
  amount: number
  payment: {
    id: string
    number: string
    paid_at: string
    method: PaymentMethod
    total_amount: number
    reference: string
    note: string
    status: PaymentStatus
    void_reason: string
  }
}

export interface StockMovement {
  id: string
  product_id: string
  type: 'purchase' | 'sale' | 'adjustment' | 'init' | 'void_sale'
  qty: number
  ref_id: string | null
  note: string
  unit_cost?: number
  total_cost?: number
  created_at: string
}

