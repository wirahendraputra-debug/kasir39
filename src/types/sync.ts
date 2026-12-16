export type PendingSaleStatus = 'pending' | 'syncing' | 'synced' | 'failed'

export interface PendingSaleItem {
  product_id: string | null
  product_name?: string
  item_name?: string
  unit_label?: string
  qty: number
  price: number
  buy_price: number
  discount_amount?: number
  note?: string
  is_manual?: boolean
  is_service?: boolean
}

export interface PendingSaleRecord {
  client_request_id: string
  local_number: string
  occurred_at: string
  items: PendingSaleItem[]
  total: number
  paid: number
  change: number
  payment_method_code?: string
  payment_reference?: string
  customer_id?: string | null
  customer_name?: string
  subtotal?: number
  member_discount_amount?: number
  points_redeemed?: number
  points_discount_amount?: number
  status: PendingSaleStatus
  retry_count: number
  next_retry_at: number | null
  last_error: string
  server_sale_id?: string
  server_number?: string
  sync_result_status?: 'ok' | 'perlu_dicek'
  sync_result_reason?: string
  synced_at?: string
  created_at: string
}
