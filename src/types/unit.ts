export interface Unit {
  id: string
  name: string
  default_conversion: number
  is_active: boolean
  created_at: string
}

export interface ProductUnit {
  id?: string
  product_id?: string
  unit_id: string
  conversion_qty: number
  sell_price: number | null
  units?: { name: string } | null
}

