export type AccountType = 'aset' | 'kewajiban' | 'ekuitas' | 'pendapatan' | 'beban'

export type ReportSection =
  | 'aset'
  | 'aset_lancar'
  | 'aset_tetap'
  | 'kewajiban'
  | 'kewajiban_pendek'
  | 'kewajiban_panjang'
  | 'ekuitas'
  | 'pendapatan'
  | 'hpp'
  | 'beban_operasional'
  | 'pendapatan_lain'
  | 'beban_lain'

export type NormalBalance = 'D' | 'K'

export interface Account {
  id: string
  owner_id: string
  code: string
  name: string
  parent_id: string | null
  account_type: AccountType
  report_section: ReportSection
  normal_balance: NormalBalance
  is_header: boolean
  is_active: boolean
  is_system: boolean
  system_key: string | null
  description: string
  created_at: string
  updated_at: string
}

export interface AccountingSettings {
  id?: string
  start_date: string | null
  costing_method: string
  updated_at?: string
}

export interface AccountMapping {
  id: string
  key: string
  account_id: string | null
  updated_at?: string
}

export interface AccountingPeriod {
  id: string
  year: number
  month: number
  start_date: string
  end_date: string
  status: 'open' | 'closed'
  closed_at: string | null
  closed_by: string | null
}

export type JournalSourceType =
  | 'manual'
  | 'sale'
  | 'purchase'
  | 'supplier_payment'
  | 'stock_adjustment'
  | 'cash_in'
  | 'cash_out'
  | 'cash_transfer'
  | 'opening_balance'
  | 'closing'
  | 'reversal'

export interface JournalLine {
  id: string
  journal_id: string
  line_no: number
  account_id: string
  debit: number
  credit: number
  memo: string
  accounts?: { code: string; name: string } | null
}

export interface Journal {
  id: string
  number: string
  journal_date: string
  period_id: string
  description: string
  source_type: JournalSourceType
  source_id: string
  reverses_journal_id: string | null
  is_late: boolean
  created_at: string
  journal_lines?: JournalLine[]
  reversed_by?: { id: string; number: string } | null
  reverses?: { id: string; number: string } | null
}

export interface LedgerRow {
  line_id: string
  journal_id: string
  journal_number: string
  journal_date: string
  description: string
  source_type: JournalSourceType
  line_no: number
  memo: string
  debit: number
  credit: number
  running_balance: number
}

export interface LedgerResult {
  account: {
    id: string
    code: string
    name: string
    account_type: AccountType
    normal_balance: NormalBalance
  }
  opening_balance: number
  closing_balance: number
  rows: LedgerRow[]
}

export type CashAccountKind = 'kas' | 'bank' | 'digital'

export interface CashAccountWithBalance {
  id: string
  name: string
  kind: CashAccountKind
  account_id: string
  account_code: string
  account_name: string
  bank_name: string
  account_number: string
  is_active: boolean
  balance: number
  created_at: string
}

export interface CashTransactionLineRecord {
  id: string
  account_id: string
  amount: number
  memo: string
  accounts?: { code: string; name: string } | null
}

export interface CashTransactionRecord {
  id: string
  number: string
  type: 'masuk' | 'keluar'
  cash_account_id: string
  trx_date: string
  reference: string
  description: string
  total: number
  status: 'active' | 'void'
  void_reason: string
  voided_at: string | null
  journal_id: string | null
  created_at: string
  cash_accounts?: { name: string } | null
  cash_transaction_lines?: CashTransactionLineRecord[]
}

export interface CashTransferRecord {
  id: string
  number: string
  from_cash_account_id: string
  to_cash_account_id: string
  amount: number
  fee: number
  trx_date: string
  reference: string
  description: string
  status: 'active' | 'void'
  void_reason: string
  voided_at: string | null
  journal_id: string | null
  created_at: string
  from_account?: { name: string } | null
  to_account?: { name: string } | null
}

