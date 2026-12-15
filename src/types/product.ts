import type { ProductUnit } from '@/types/unit'

export interface ProductCategoryRef {
  name: string
}

export interface Product {
  id: string
  code: string
  name: string
  category_id: string | null
  unit: string
  buy_price: number
  sell_price: number
  stock: number
  min_stock: number
  inventory_value?: number
  avg_cost?: number
  is_active: boolean
  created_at: string
  categories?: ProductCategoryRef | null
  product_units?: ProductUnit[]
}
