export interface Customer {
  id: string
  member_code: string
  name: string
  phone: string
  address: string
  is_member: boolean
  points_balance: number
  is_active: boolean
  created_at: string
  updated_at?: string
}

export interface CustomerPointMovement {
  id: string
  customer_id: string
  sale_id: string | null
  type: 'earn' | 'redeem' | 'adjust' | 'void_sale'
  points: number
  note: string
  created_at: string
}

export interface MembershipSettings {
  member_discount_percent: number
  points_earn_per_amount: number
  points_redeem_value: number
}

