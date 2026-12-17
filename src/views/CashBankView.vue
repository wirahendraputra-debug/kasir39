<script setup lang="ts">
import { computed, nextTick, onMounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import BaseModal from '@/components/BaseModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { downloadCsvFile } from '@/utils/csv'
import { fetchAllPages } from '@/utils/supabasePagination'
import type {
  Account,
  CashAccountKind,
  CashAccountWithBalance,
  CashTransactionRecord,
  CashTransferRecord,
  JournalSourceType,
  LedgerResult,
} from '@/types/accounting'

type ActiveTab = 'accounts' | 'trx' | 'transfer' | 'ledger' | 'history'

const SOURCE_LABELS: Record<JournalSourceType, string> = {
  manual: 'Jurnal Manual',
  sale: 'Penjualan',
  purchase: 'Pembelian',
  supplier_payment: 'Bayar Hutang',
  stock_adjustment: 'Penyesuaian Stok',
  cash_in: 'Kas Masuk',
  cash_out: 'Kas Keluar',
  cash_transfer: 'Transfer Kas',
  opening_balance: 'Saldo Awal',
  closing: 'Tutup Buku',
  reversal: 'Pembalikan',
}

interface DraftCounterLine {
  uid: string
  accountId: string
  accountLabel: string
  amount: number
  memo: string
}

const router = useRouter()
const { showToast } = useToast()

function getMakassarToday(): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Makassar',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date())
}

const today = getMakassarToday()
const activeTab = ref<ActiveTab>('accounts')

// Data Master
const cashAccounts = ref<CashAccountWithBalance[]>([])
const allAccounts = ref<Account[]>([])
const loadingAccounts = ref(false)

// Modal Tambah Akun Kas/Bank
const addAccountModalOpen = ref(false)
const newAccName = ref('')
const newAccKind = ref<CashAccountKind>('bank')
const newAccBank = ref('')
const newAccNumber = ref('')
const savingNewAccount = ref(false)
const newAccNameInput = ref<HTMLInputElement | null>(null)

// Form Kas Masuk / Keluar
const trxType = ref<'masuk' | 'keluar'>('keluar')
const trxCashAccountId = ref('')
const trxDate = ref(today)
const trxReference = ref('')
const trxDescription = ref('')
const trxLines = ref<DraftCounterLine[]>([
  { uid: crypto.randomUUID(), accountId: '', accountLabel: '', amount: 0, memo: '' },
])
const trxRequestId = ref(crypto.randomUUID())
const savingTrx = ref(false)

// Modal Pilih Akun Lawan
const pickerModalOpen = ref(false)
const pickerLineIndex = ref(0)
const pickerQuery = ref('')
const pickerSelectedIndex = ref(0)
const pickerSearchInput = ref<HTMLInputElement | null>(null)
const pickerRowRefs = ref<HTMLTableRowElement[]>([])

// Form Transfer
const tfFromId = ref('')
const tfToId = ref('')
const tfAmount = ref(0)
const tfFee = ref(0)
const tfDate = ref(today)
const tfReference = ref('')
const tfDescription = ref('')
const tfRequestId = ref(crypto.randomUUID())
const savingTransfer = ref(false)

// Buku Kas Per Akun
const ledgerCashAccountId = ref('')
const ledgerFrom = ref(`${today.slice(0, 7)}-01`)
const ledgerTo = ref(today)
const ledgerData = ref<LedgerResult | null>(null)
const loadingLedger = ref(false)

// Riwayat Transaksi & Transfer
const transactions = ref<CashTransactionRecord[]>([])
const transfers = ref<CashTransferRecord[]>([])
const loadingHistory = ref(false)

// Modal Void
const voidModalOpen = ref(false)
const voidTarget = ref<{ kind: 'trx' | 'tf'; id: string; number: string } | null>(null)
const voidReason = ref('')
const voiding = ref(false)
const voidReasonInput = ref<HTMLInputElement | null>(null)

const activeCashAccounts = computed(() => cashAccounts.value.filter((c) => c.is_active))

const selectedTrxCashCoaId = computed(
  () => cashAccounts.value.find((c) => c.id === trxCashAccountId.value)?.account_id ?? ''
)

const trxTotal = computed(() =>
  Number(trxLines.value.reduce((sum, l) => sum + Number(l.amount || 0), 0).toFixed(2))
)

const isTrxValid = computed(() => {
  if (!trxCashAccountId.value || !trxDate.value || !trxDescription.value.trim()) return false
  if (trxLines.value.length === 0 || trxTotal.value <= 0) return false
  return trxLines.value.every((l) => Boolean(l.accountId) && Number(l.amount) > 0)
})

const suggestedAndOtherAccounts = computed(() => {
  const kw = pickerQuery.value.trim().toLowerCase()
  const excludeId = selectedTrxCashCoaId.value
  const list = allAccounts.value.filter((a) => {
    if (!a.is_active || a.is_header || a.system_key === 'current_earnings') return false
    if (a.id === excludeId) return false
    if (!kw) return true
    return a.code.toLowerCase().includes(kw) || a.name.toLowerCase().includes(kw)
  })

  const isRecommended = (a: Account) =>
    a.account_type === 'beban' ||
    a.report_section === 'pendapatan_lain' ||
    a.account_type === 'kewajiban' ||
    a.system_key === 'owner_capital' ||
    a.system_key === 'owner_drawing'

  const recommended = list.filter(isRecommended).map((a) => ({ account: a, recommended: true }))
  const others = list.filter((a) => !isRecommended(a)).map((a) => ({ account: a, recommended: false }))
  return [...recommended, ...others]
})

watch(suggestedAndOtherAccounts, (list) => {
  if (list.length === 0) pickerSelectedIndex.value = -1
  else if (pickerSelectedIndex.value < 0 || pickerSelectedIndex.value >= list.length) {
    pickerSelectedIndex.value = 0
  }
})

watch(pickerSelectedIndex, async (idx) => {
  if (idx < 0) return
  await nextTick()
  pickerRowRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
})

function setPickerRowRef(el: unknown, idx: number) {
  if (el instanceof HTMLTableRowElement) pickerRowRefs.value[idx] = el
}

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

function kindLabel(kind: CashAccountKind): string {
  if (kind === 'kas') return 'Kas'
  if (kind === 'bank') return 'Bank'
  return 'Digital / QRIS'
}

async function fetchAccountsAndBalances() {
  loadingAccounts.value = true
  try {
    await supabase.rpc('ensure_cash_accounts_setup')
    const [cashRes, coaRows] = await Promise.all([
      supabase.rpc('get_cash_accounts_with_balance'),
      fetchAllPages<Account>((from, to) =>
        supabase
          .from('accounts')
          .select(
            'id, owner_id, code, name, parent_id, account_type, report_section, normal_balance, is_header, is_active, is_system, system_key, description, created_at, updated_at'
          )
          .order('code', { ascending: true })
          .range(from, to)
      ),
    ])

    if (cashRes.error) {
      showToast('Gagal memuat daftar akun kas/bank.', 'error')
      return
    }

    cashAccounts.value = (cashRes.data ?? []).map((r: CashAccountWithBalance) => ({
      ...r,
      balance: Number(r.balance ?? 0),
    }))
    allAccounts.value = coaRows

    const firstActive = cashAccounts.value.find((c) => c.is_active)
    if (!trxCashAccountId.value && firstActive) trxCashAccountId.value = firstActive.id
    if (!tfFromId.value && firstActive) tfFromId.value = firstActive.id
    if (!tfToId.value) {
      const secondActive = cashAccounts.value.find((c) => c.is_active && c.id !== tfFromId.value)
      if (secondActive) tfToId.value = secondActive.id
    }
    if (!ledgerCashAccountId.value && firstActive) ledgerCashAccountId.value = firstActive.id
  } catch {
    showToast('Gagal terhubung ke server saat memuat kas & bank.', 'error')
  } finally {
    loadingAccounts.value = false
  }
}

async function submitNewCashAccount() {
  if (savingNewAccount.value) return
  if (!newAccName.value.trim()) {
    showToast('Nama akun kas/bank wajib diisi.', 'error')
    newAccNameInput.value?.focus()
    return
  }

  savingNewAccount.value = true
  try {
    const { data, error } = await supabase.rpc('create_cash_account', {
      p_name: newAccName.value.trim(),
      p_kind: newAccKind.value,
      p_bank_name: newAccBank.value.trim(),
      p_account_number: newAccNumber.value.trim(),
    })

    if (error) {
      showToast(error.message || 'Gagal menambah akun kas/bank.', 'error')
      return
    }

    const res = data as { code?: string; name?: string } | null
    showToast(`Akun "${res?.name}" (COA ${res?.code}) berhasil dibuat.`, 'success')
    addAccountModalOpen.value = false
    newAccName.value = ''
    newAccBank.value = ''
    newAccNumber.value = ''
    await fetchAccountsAndBalances()
  } catch {
    showToast('Gagal terhubung ke server.', 'error')
  } finally {
    savingNewAccount.value = false
  }
}

async function toggleCashAccountActive(acc: CashAccountWithBalance) {
  try {
    const { error } = await supabase
      .from('cash_accounts')
      .update({ is_active: !acc.is_active })
      .eq('id', acc.id)

    if (error) {
      showToast(error.message || 'Gagal mengubah status akun.', 'error')
      return
    }
    showToast(
      !acc.is_active ? `Akun "${acc.name}" diaktifkan.` : `Akun "${acc.name}" dinonaktifkan.`,
      'success'
    )
    await fetchAccountsAndBalances()
  } catch {
    showToast('Gagal terhubung ke server.', 'error')
  }
}

function addTrxLine() {
  trxLines.value.push({
    uid: crypto.randomUUID(),
    accountId: '',
    accountLabel: '',
    amount: 0,
    memo: '',
  })
}

function removeTrxLine(idx: number) {
  if (trxLines.value.length <= 1) return
  trxLines.value.splice(idx, 1)
}

function openCounterPicker(idx: number) {
  pickerLineIndex.value = idx
  pickerQuery.value = ''
  pickerSelectedIndex.value = 0
  pickerModalOpen.value = true
}

function chooseCounterAccount(acc: Account) {
  const line = trxLines.value[pickerLineIndex.value]
  if (line) {
    line.accountId = acc.id
    line.accountLabel = `${acc.code} — ${acc.name}`
  }
  pickerModalOpen.value = false
}

async function submitCashTransaction() {
  if (savingTrx.value || !isTrxValid.value) return
  savingTrx.value = true
  try {
    const { data, error } = await supabase.rpc('create_cash_transaction', {
      p_client_request_id: trxRequestId.value,
      p_type: trxType.value,
      p_cash_account_id: trxCashAccountId.value,
      p_trx_date: trxDate.value,
      p_reference: trxReference.value.trim(),
      p_description: trxDescription.value.trim(),
      p_lines: trxLines.value.map((l) => ({
        account_id: l.accountId,
        amount: Number(l.amount),
        memo: l.memo.trim(),
      })),
    })

    if (error) {
      showToast(error.message || 'Gagal menyimpan transaksi kas.', 'error')
      return
    }

    const res = data as { number?: string } | null
    showToast(`Transaksi ${res?.number ?? ''} berhasil disimpan.`, 'success')
    trxRequestId.value = crypto.randomUUID()
    trxReference.value = ''
    trxDescription.value = ''
    trxLines.value = [
      { uid: crypto.randomUUID(), accountId: '', accountLabel: '', amount: 0, memo: '' },
    ]
    await Promise.all([fetchAccountsAndBalances(), fetchHistory()])
  } catch {
    showToast('Gagal terhubung ke server saat menyimpan transaksi kas.', 'error')
  } finally {
    savingTrx.value = false
  }
}

async function submitCashTransfer() {
  if (savingTransfer.value) return
  if (!tfFromId.value || !tfToId.value) {
    showToast('Pilih akun asal dan akun tujuan.', 'error')
    return
  }
  if (tfFromId.value === tfToId.value) {
    showToast('Akun asal dan akun tujuan harus berbeda.', 'error')
    return
  }
  if (Number(tfAmount.value) <= 0) {
    showToast('Jumlah transfer harus lebih dari 0.', 'error')
    return
  }

  savingTransfer.value = true
  try {
    const { data, error } = await supabase.rpc('create_cash_transfer', {
      p_client_request_id: tfRequestId.value,
      p_from_cash_account_id: tfFromId.value,
      p_to_cash_account_id: tfToId.value,
      p_amount: Number(tfAmount.value),
      p_fee: Number(tfFee.value || 0),
      p_trx_date: tfDate.value,
      p_reference: tfReference.value.trim(),
      p_description: tfDescription.value.trim(),
    })

    if (error) {
      showToast(error.message || 'Gagal menyimpan transfer kas/bank.', 'error')
      return
    }

    const res = data as { number?: string } | null
    showToast(`Transfer ${res?.number ?? ''} berhasil disimpan.`, 'success')
    tfRequestId.value = crypto.randomUUID()
    tfAmount.value = 0
    tfFee.value = 0
    tfReference.value = ''
    tfDescription.value = ''
    await Promise.all([fetchAccountsAndBalances(), fetchHistory()])
  } catch {
    showToast('Gagal terhubung ke server saat menyimpan transfer.', 'error')
  } finally {
    savingTransfer.value = false
  }
}

async function fetchCashLedger() {
  const cashAcc = cashAccounts.value.find((c) => c.id === ledgerCashAccountId.value)
  if (!cashAcc || !ledgerFrom.value || !ledgerTo.value) return
  loadingLedger.value = true
  try {
    const { data, error } = await supabase.rpc('get_ledger', {
      p_account_id: cashAcc.account_id,
      p_from: ledgerFrom.value,
      p_to: ledgerTo.value,
    })

    if (error) {
      showToast(error.message || 'Gagal memuat buku kas.', 'error')
      return
    }

    const res = data as LedgerResult
    ledgerData.value = {
      ...res,
      opening_balance: Number(res.opening_balance ?? 0),
      closing_balance: Number(res.closing_balance ?? 0),
      rows: (res.rows ?? []).map((r) => ({
        ...r,
        debit: Number(r.debit ?? 0),
        credit: Number(r.credit ?? 0),
        running_balance: Number(r.running_balance ?? 0),
      })),
    }
  } catch {
    showToast('Gagal terhubung ke server saat memuat buku kas.', 'error')
  } finally {
    loadingLedger.value = false
  }
}

function openLedgerForAccount(acc: CashAccountWithBalance) {
  ledgerCashAccountId.value = acc.id
  activeTab.value = 'ledger'
  void fetchCashLedger()
}

function exportCashLedgerCsv() {
  if (!ledgerData.value) return
  const acc = ledgerData.value.account
  const rows: Array<Array<string | number>> = [
    ['Buku Kas', `${acc.code} - ${acc.name}`, 'Periode', `${ledgerFrom.value} s/d ${ledgerTo.value}`],
    ['Saldo Awal', ledgerData.value.opening_balance],
    ['Tanggal', 'No. Jurnal', 'Sumber', 'Deskripsi', 'Memo', 'Masuk (Debit)', 'Keluar (Kredit)', 'Saldo'],
    ...ledgerData.value.rows.map((r) => [
      r.journal_date,
      r.journal_number,
      SOURCE_LABELS[r.source_type] ?? r.source_type,
      r.description,
      r.memo,
      r.debit,
      r.credit,
      r.running_balance,
    ]),
    ['', '', '', 'Saldo Akhir', '', '', '', ledgerData.value.closing_balance],
  ]
  downloadCsvFile(`buku-kas-${acc.code}-${ledgerFrom.value}-${ledgerTo.value}.csv`, rows)
  showToast('Buku kas berhasil diunduh ke CSV.', 'success')
}

async function fetchHistory() {
  loadingHistory.value = true
  try {
    const [trxRes, tfRes] = await Promise.all([
      supabase
        .from('cash_transactions')
        .select(
          'id, number, type, cash_account_id, trx_date, reference, description, total, status, void_reason, voided_at, journal_id, created_at, cash_accounts(name)'
        )
        .order('trx_date', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(50),
      supabase
        .from('cash_transfers')
        .select(
          'id, number, from_cash_account_id, to_cash_account_id, amount, fee, trx_date, reference, description, status, void_reason, voided_at, journal_id, created_at'
        )
        .order('trx_date', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(50),
    ])

    transactions.value = (trxRes.data ?? []).map((r) => ({
      ...r,
      total: Number(r.total),
      cash_accounts: Array.isArray(r.cash_accounts)
        ? (r.cash_accounts[0] ?? null)
        : r.cash_accounts,
    })) as CashTransactionRecord[]

    const nameMap = new Map(cashAccounts.value.map((c) => [c.id, c.name]))
    transfers.value = (tfRes.data ?? []).map((r) => ({
      ...r,
      amount: Number(r.amount),
      fee: Number(r.fee),
      from_account: { name: nameMap.get(r.from_cash_account_id) ?? '-' },
      to_account: { name: nameMap.get(r.to_cash_account_id) ?? '-' },
    })) as CashTransferRecord[]
  } catch {
    showToast('Gagal memuat riwayat kas & transfer.', 'error')
  } finally {
    loadingHistory.value = false
  }
}

function openVoidModal(kind: 'trx' | 'tf', id: string, number: string) {
  voidTarget.value = { kind, id, number }
  voidReason.value = ''
  voidModalOpen.value = true
  nextTick(() => voidReasonInput.value?.focus())
}

async function confirmVoid() {
  if (!voidTarget.value || voiding.value) return
  const reason = voidReason.value.trim()
  if (!reason) {
    showToast('Alasan pembatalan wajib diisi.', 'error')
    voidReasonInput.value?.focus()
    return
  }

  voiding.value = true
  try {
    const { error } =
      voidTarget.value.kind === 'trx'
        ? await supabase.rpc('void_cash_transaction', {
            p_transaction_id: voidTarget.value.id,
            p_reason: reason,
          })
        : await supabase.rpc('void_cash_transfer', {
            p_transfer_id: voidTarget.value.id,
            p_reason: reason,
          })

    if (error) {
      showToast(error.message || 'Gagal membatalkan transaksi.', 'error')
      return
    }

    showToast(`${voidTarget.value.number} berhasil dibatalkan.`, 'success')
    voidModalOpen.value = false
    await Promise.all([fetchAccountsAndBalances(), fetchHistory()])
  } catch {
    showToast('Gagal terhubung ke server.', 'error')
  } finally {
    voiding.value = false
  }
}

watch([ledgerCashAccountId, ledgerFrom, ledgerTo], () => {
  if (activeTab.value === 'ledger') {
    void fetchCashLedger()
  }
})

watch(activeTab, (tab) => {
  if (tab === 'ledger') void fetchCashLedger()
  if (tab === 'history') void fetchHistory()
})

const isAnyModalOpen = computed(
  () => addAccountModalOpen.value || pickerModalOpen.value || voidModalOpen.value
)

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Tambah Akun',
      handler: () => {
        if (!isAnyModalOpen.value && activeTab.value === 'accounts') {
          addAccountModalOpen.value = true
        }
      },
    },
    {
      key: 'ArrowUp',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (pickerModalOpen.value && pickerSelectedIndex.value > 0) {
          pickerSelectedIndex.value--
        }
      },
    },
    {
      key: 'ArrowDown',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (
          pickerModalOpen.value &&
          pickerSelectedIndex.value < suggestedAndOtherAccounts.value.length - 1
        ) {
          pickerSelectedIndex.value++
        }
      },
    },
    {
      key: 'Escape',
      label: 'Tutup / Kembali',
      allowInInput: true,
      handler: () => {
        if (voidModalOpen.value) voidModalOpen.value = false
        else if (pickerModalOpen.value) pickerModalOpen.value = false
        else if (addAccountModalOpen.value) addAccountModalOpen.value = false
        else void router.push('/menu')
      },
    },
  ],
  [
    { keys: 'F2', label: 'Tambah Akun Kas/Bank' },
    { keys: 'Tab / Enter', label: 'Pindah / Simpan' },
    { keys: 'Esc', label: 'Tutup / Menu' },
  ]
)

onMounted(async () => {
  await fetchAccountsAndBalances()
  await fetchHistory()
})
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Kas & Bank</h2>
        <p class="text-xs text-slate-600">
          Kelola akun kas/bank, kas masuk, kas keluar, transfer antar kas/bank, dan buku kas.
        </p>
      </div>

      <div class="flex flex-wrap gap-1 rounded-lg border border-slate-200 bg-white p-1 shadow-sm">
        <button
          v-for="tab in [
            { id: 'accounts', label: 'Daftar Kas & Bank' },
            { id: 'trx', label: 'Kas Masuk / Keluar' },
            { id: 'transfer', label: 'Transfer' },
            { id: 'ledger', label: 'Buku Kas' },
            { id: 'history', label: 'Riwayat & Void' },
          ]"
          :key="tab.id"
          type="button"
          class="rounded-md px-3 py-1.5 text-xs font-semibold transition-colors"
          :class="
            activeTab === tab.id
              ? 'bg-teal-600 text-white'
              : 'text-slate-700 hover:bg-slate-100'
          "
          @click="activeTab = tab.id as ActiveTab"
        >
          {{ tab.label }}
        </button>
      </div>
    </div>

    <!-- TAB 1: DAFTAR KAS & BANK -->
    <div v-if="activeTab === 'accounts'" class="space-y-3">
      <div class="flex justify-end">
        <button
          type="button"
          class="rounded-md bg-teal-600 px-4 py-2 text-xs font-semibold text-white hover:bg-teal-700"
          @click="addAccountModalOpen = true"
        >
          + Tambah Akun Kas/Bank (F2)
        </button>
      </div>

      <div class="overflow-x-auto rounded-lg border border-slate-200 bg-white shadow-sm">
        <table class="min-w-full divide-y divide-slate-200 text-xs">
          <thead class="bg-slate-100 font-semibold uppercase text-slate-700">
            <tr>
              <th class="w-24 px-4 py-2.5 text-left">Kode COA</th>
              <th class="px-4 py-2.5 text-left">Nama Akun</th>
              <th class="w-28 px-4 py-2.5 text-left">Jenis</th>
              <th class="px-4 py-2.5 text-left">Bank / No. Rek</th>
              <th class="w-36 px-4 py-2.5 text-right">Saldo Saat Ini</th>
              <th class="w-24 px-4 py-2.5 text-center">Status</th>
              <th class="w-44 px-4 py-2.5 text-right">Aksi</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-if="loadingAccounts">
              <td colspan="7" class="px-4 py-8 text-center text-slate-500">
                Memuat akun kas & bank...
              </td>
            </tr>
            <tr v-for="acc in cashAccounts" v-else :key="acc.id" class="hover:bg-slate-50">
              <td class="px-4 py-2.5 font-mono font-semibold text-slate-900">
                {{ acc.account_code }}
              </td>
              <td class="px-4 py-2.5 font-medium text-slate-900">{{ acc.name }}</td>
              <td class="px-4 py-2.5 text-slate-700">{{ kindLabel(acc.kind) }}</td>
              <td class="px-4 py-2.5 text-slate-600">
                {{ acc.bank_name ? `${acc.bank_name} ${acc.account_number}` : '-' }}
              </td>
              <td class="px-4 py-2.5 text-right font-bold tabular-nums text-slate-900">
                {{ formatCurrency(acc.balance) }}
              </td>
              <td class="px-4 py-2.5 text-center">
                <span
                  class="inline-flex rounded-full border px-2 py-0.5 text-[10px] font-medium"
                  :class="
                    acc.is_active
                      ? 'border-emerald-200 bg-emerald-100 text-emerald-800'
                      : 'border-slate-300 bg-slate-200 text-slate-700'
                  "
                >
                  {{ acc.is_active ? 'Aktif' : 'Nonaktif' }}
                </span>
              </td>
              <td class="px-4 py-2.5 text-right">
                <div class="inline-flex items-center gap-1.5">
                  <button
                    type="button"
                    class="rounded border border-teal-200 bg-teal-50 px-2.5 py-1 text-[11px] font-medium text-teal-800 hover:bg-teal-100"
                    @click="openLedgerForAccount(acc)"
                  >
                    Buku Kas
                  </button>
                  <button
                    type="button"
                    class="rounded border px-2.5 py-1 text-[11px] font-medium"
                    :class="
                      acc.is_active
                        ? 'border-red-200 bg-red-50 text-red-700 hover:bg-red-100'
                        : 'border-emerald-200 bg-emerald-50 text-emerald-700 hover:bg-emerald-100'
                    "
                    @click="toggleCashAccountActive(acc)"
                  >
                    {{ acc.is_active ? 'Nonaktifkan' : 'Aktifkan' }}
                  </button>
                </div>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <!-- TAB 2: KAS MASUK / KAS KELUAR -->
    <form
      v-else-if="activeTab === 'trx'"
      class="space-y-4 rounded-lg border border-slate-200 bg-white p-5 shadow-sm"
      @submit.prevent="submitCashTransaction"
    >
      <div class="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-5">
        <div>
          <label for="kas-jenis" class="block text-xs font-medium text-slate-700">Jenis</label>
          <select
            id="kas-jenis"
            v-model="trxType"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-2 text-sm text-slate-900"
          >
            <option value="keluar">Kas Keluar</option>
            <option value="masuk">Kas Masuk</option>
          </select>
        </div>

        <div>
          <label for="kas-akun" class="block text-xs font-medium text-slate-700">Akun Kas / Bank</label>
          <select
            id="kas-akun"
            v-model="trxCashAccountId"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-2 text-sm text-slate-900"
          >
            <option v-for="acc in activeCashAccounts" :key="acc.id" :value="acc.id">
              {{ acc.account_code }} — {{ acc.name }}
            </option>
          </select>
        </div>

        <div>
          <label for="kas-tanggal" class="block text-xs font-medium text-slate-700">Tanggal</label>
          <input
            id="kas-tanggal"
            v-model="trxDate"
            type="date"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div>
          <label for="kas-ref" class="block text-xs font-medium text-slate-700">Referensi</label>
          <input
            id="kas-ref"
            v-model="trxReference"
            type="text"
            placeholder="Opsional"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div>
          <label for="kas-desk" class="block text-xs font-medium text-slate-700">Deskripsi</label>
          <input
            id="kas-desk"
            v-model="trxDescription"
            type="text"
            placeholder="Contoh: Bayar listrik toko"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>
      </div>

      <div class="overflow-x-auto rounded-md border border-slate-200">
        <table class="min-w-full divide-y divide-slate-200 text-xs">
          <thead class="bg-slate-100 font-semibold uppercase text-slate-700">
            <tr>
              <th class="px-3 py-2 text-left">Akun Lawan</th>
              <th class="w-40 px-3 py-2 text-right">Jumlah (Rp)</th>
              <th class="w-56 px-3 py-2 text-left">Memo</th>
              <th class="w-20 px-3 py-2 text-right">Aksi</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-for="(line, idx) in trxLines" :key="line.uid">
              <td class="px-3 py-2">
                <button
                  type="button"
                  class="w-full rounded border border-slate-300 bg-white px-2.5 py-1.5 text-left hover:bg-slate-50"
                  :class="line.accountId ? 'font-medium text-slate-900' : 'text-slate-400'"
                  @click="openCounterPicker(idx)"
                >
                  {{ line.accountLabel || 'Pilih akun lawan...' }}
                </button>
              </td>
              <td class="px-3 py-2">
                <input
                  v-model.number="line.amount"
                  type="number"
                  min="1"
                  step="1"
                  class="w-full rounded border border-slate-300 px-2 py-1 text-right text-sm tabular-nums"
                />
                <div class="mt-0.5 text-right text-[10px] font-semibold text-teal-700">
                  {{ formatCurrency(Number(line.amount) || 0) }}
                </div>
              </td>
              <td class="px-3 py-2">
                <input
                  v-model="line.memo"
                  type="text"
                  placeholder="Opsional"
                  class="w-full rounded border border-slate-300 px-2 py-1 text-xs"
                />
              </td>
              <td class="px-3 py-2 text-right">
                <button
                  type="button"
                  class="rounded border border-red-200 bg-red-50 px-2 py-1 text-xs text-red-700 hover:bg-red-100"
                  @click="removeTrxLine(idx)"
                >
                  Hapus
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <div class="flex flex-wrap items-center justify-between gap-3">
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-xs font-semibold text-slate-700 hover:bg-slate-100"
          @click="addTrxLine"
        >
          + Tambah Baris
        </button>

        <div class="flex items-center gap-4">
          <div class="text-sm text-slate-700">
            Total: <strong class="text-base text-slate-900">{{ formatCurrency(trxTotal) }}</strong>
          </div>
          <button
            type="submit"
            :disabled="savingTrx || !isTrxValid"
            class="rounded-md bg-teal-600 px-5 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-50"
          >
            {{ savingTrx ? 'Menyimpan...' : 'Simpan Transaksi (Enter)' }}
          </button>
        </div>
      </div>
    </form>

    <!-- TAB 3: TRANSFER KAS/BANK -->
    <form
      v-else-if="activeTab === 'transfer'"
      class="mx-auto max-w-2xl space-y-4 rounded-lg border border-slate-200 bg-white p-5 shadow-sm"
      @submit.prevent="submitCashTransfer"
    >
      <h3 class="text-base font-bold text-slate-900">Transfer Antar Kas / Bank</h3>
      <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <div>
          <label for="tf-from" class="block text-xs font-medium text-slate-700">Dari Akun</label>
          <select
            id="tf-from"
            v-model="tfFromId"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
          >
            <option v-for="acc in activeCashAccounts" :key="acc.id" :value="acc.id">
              {{ acc.account_code }} — {{ acc.name }} ({{ formatCurrency(acc.balance) }})
            </option>
          </select>
        </div>

        <div>
          <label for="tf-to" class="block text-xs font-medium text-slate-700">Ke Akun</label>
          <select
            id="tf-to"
            v-model="tfToId"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
          >
            <option
              v-for="acc in activeCashAccounts.filter((c) => c.id !== tfFromId)"
              :key="acc.id"
              :value="acc.id"
            >
              {{ acc.account_code }} — {{ acc.name }}
            </option>
          </select>
        </div>

        <div>
          <label for="tf-amount" class="block text-xs font-medium text-slate-700">Jumlah Transfer (Rp)</label>
          <input
            id="tf-amount"
            v-model.number="tfAmount"
            type="number"
            min="1"
            step="1"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-right text-sm font-bold text-slate-900"
          />
          <div class="mt-1 text-right text-[11px] font-semibold text-teal-700">
            {{ formatCurrency(Number(tfAmount) || 0) }}
          </div>
        </div>

        <div>
          <label for="tf-fee" class="block text-xs font-medium text-slate-700">Biaya Admin Bank (Rp)</label>
          <input
            id="tf-fee"
            v-model.number="tfFee"
            type="number"
            min="0"
            step="1"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-right text-sm text-slate-900"
          />
          <div v-if="Number(tfFee) > 0" class="mt-1 text-right text-[11px] font-semibold text-teal-700">
            {{ formatCurrency(Number(tfFee) || 0) }}
          </div>
        </div>

        <div>
          <label for="tf-date" class="block text-xs font-medium text-slate-700">Tanggal</label>
          <input
            id="tf-date"
            v-model="tfDate"
            type="date"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div>
          <label for="tf-ref" class="block text-xs font-medium text-slate-700">Referensi</label>
          <input
            id="tf-ref"
            v-model="tfReference"
            type="text"
            placeholder="Opsional"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div class="sm:col-span-2">
          <label for="tf-desc" class="block text-xs font-medium text-slate-700">Catatan / Deskripsi</label>
          <input
            id="tf-desc"
            v-model="tfDescription"
            type="text"
            placeholder="Contoh: Setoran kas kasir ke Bank Utama"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>
      </div>

      <div class="flex justify-end">
        <button
          type="submit"
          :disabled="savingTransfer"
          class="rounded-md bg-teal-600 px-5 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-50"
        >
          {{ savingTransfer ? 'Menyimpan...' : 'Simpan Transfer (Enter)' }}
        </button>
      </div>
    </form>

    <!-- TAB 4: BUKU KAS PER AKUN -->
    <div v-else-if="activeTab === 'ledger'" class="space-y-4">
      <div class="grid grid-cols-1 gap-3 rounded-lg border border-slate-200 bg-white p-4 shadow-sm sm:grid-cols-4">
        <div>
          <label for="bk-akun" class="block text-xs font-medium text-slate-700">Akun Kas / Bank</label>
          <select
            id="bk-akun"
            v-model="ledgerCashAccountId"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
          >
            <option v-for="acc in cashAccounts" :key="acc.id" :value="acc.id">
              {{ acc.account_code }} — {{ acc.name }}
            </option>
          </select>
        </div>
        <div>
          <label for="bk-dari" class="block text-xs font-medium text-slate-700">Dari Tanggal</label>
          <input
            id="bk-dari"
            v-model="ledgerFrom"
            type="date"
            class="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
          />
        </div>
        <div>
          <label for="bk-sampai" class="block text-xs font-medium text-slate-700">Sampai Tanggal</label>
          <input
            id="bk-sampai"
            v-model="ledgerTo"
            type="date"
            class="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
          />
        </div>
        <div class="flex items-end">
          <button
            type="button"
            :disabled="!ledgerData"
            class="w-full rounded-md border border-slate-300 bg-white px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-100 disabled:opacity-50"
            @click="exportCashLedgerCsv"
          >
            Export CSV
          </button>
        </div>
      </div>

      <div v-if="ledgerData" class="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <div class="rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
          <p class="text-xs text-slate-500">Saldo Awal (Sebelum {{ ledgerFrom }})</p>
          <p class="mt-1 text-lg font-bold tabular-nums text-slate-900">
            {{ formatCurrency(ledgerData.opening_balance) }}
          </p>
        </div>
        <div class="rounded-lg border border-teal-200 bg-teal-50/70 p-4 shadow-sm">
          <p class="text-xs text-teal-800">Saldo Akhir (Per {{ ledgerTo }})</p>
          <p class="mt-1 text-lg font-bold tabular-nums text-teal-900">
            {{ formatCurrency(ledgerData.closing_balance) }}
          </p>
        </div>
      </div>

      <div class="overflow-x-auto rounded-lg border border-slate-200 bg-white shadow-sm">
        <table class="min-w-full divide-y divide-slate-200 text-xs">
          <thead class="bg-slate-100 font-semibold uppercase text-slate-700">
            <tr>
              <th class="w-28 px-4 py-2.5 text-left">Tanggal</th>
              <th class="w-36 px-4 py-2.5 text-left">No. Jurnal</th>
              <th class="w-32 px-4 py-2.5 text-left">Sumber</th>
              <th class="px-4 py-2.5 text-left">Deskripsi</th>
              <th class="w-32 px-4 py-2.5 text-right">Masuk</th>
              <th class="w-32 px-4 py-2.5 text-right">Keluar</th>
              <th class="w-36 px-4 py-2.5 text-right">Saldo</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-if="loadingLedger">
              <td colspan="7" class="px-4 py-8 text-center text-slate-500">Memuat buku kas...</td>
            </tr>
            <tr v-else-if="!ledgerData || ledgerData.rows.length === 0">
              <td colspan="7" class="px-4 py-8 text-center text-slate-500">
                Tidak ada mutasi kas pada rentang tanggal ini.
              </td>
            </tr>
            <tr v-for="r in ledgerData?.rows ?? []" v-else :key="r.line_id" class="hover:bg-slate-50">
              <td class="px-4 py-2 font-mono text-slate-700">{{ r.journal_date }}</td>
              <td class="px-4 py-2 font-mono font-semibold text-slate-900">{{ r.journal_number }}</td>
              <td class="px-4 py-2">
                <span class="rounded bg-slate-100 px-2 py-0.5 text-[11px] font-medium text-slate-700">
                  {{ SOURCE_LABELS[r.source_type] ?? r.source_type }}
                </span>
              </td>
              <td class="px-4 py-2 text-slate-800">{{ r.description }}</td>
              <td class="px-4 py-2 text-right tabular-nums text-emerald-700">
                {{ r.debit > 0 ? formatCurrency(r.debit) : '-' }}
              </td>
              <td class="px-4 py-2 text-right tabular-nums text-red-700">
                {{ r.credit > 0 ? formatCurrency(r.credit) : '-' }}
              </td>
              <td class="px-4 py-2 text-right font-semibold tabular-nums text-slate-900">
                {{ formatCurrency(r.running_balance) }}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <!-- TAB 5: RIWAYAT TRANSAKSI & TRANSFER -->
    <div v-else class="space-y-5">
      <div class="space-y-2">
        <h3 class="text-sm font-bold text-slate-900">Riwayat Kas Masuk & Kas Keluar</h3>
        <div class="overflow-x-auto rounded-lg border border-slate-200 bg-white shadow-sm">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-100 font-semibold uppercase text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left">No. Bukti</th>
                <th class="px-3 py-2 text-left">Tanggal</th>
                <th class="px-3 py-2 text-left">Jenis</th>
                <th class="px-3 py-2 text-left">Akun Kas/Bank</th>
                <th class="px-3 py-2 text-left">Deskripsi</th>
                <th class="px-3 py-2 text-right">Total</th>
                <th class="px-3 py-2 text-center">Status</th>
                <th class="px-3 py-2 text-right">Aksi</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200 bg-white">
              <tr v-if="loadingHistory">
                <td colspan="8" class="px-3 py-6 text-center text-slate-500">Memuat riwayat...</td>
              </tr>
              <tr v-else-if="transactions.length === 0">
                <td colspan="8" class="px-3 py-6 text-center text-slate-500">
                  Belum ada transaksi kas masuk/keluar.
                </td>
              </tr>
              <tr v-for="t in transactions" v-else :key="t.id" class="hover:bg-slate-50">
                <td class="px-3 py-2 font-mono font-semibold text-slate-900">{{ t.number }}</td>
                <td class="px-3 py-2 text-slate-700">{{ t.trx_date }}</td>
                <td class="px-3 py-2">{{ t.type === 'masuk' ? 'Kas Masuk' : 'Kas Keluar' }}</td>
                <td class="px-3 py-2">{{ t.cash_accounts?.name ?? '-' }}</td>
                <td class="px-3 py-2 text-slate-800">{{ t.description }}</td>
                <td class="px-3 py-2 text-right font-semibold tabular-nums">
                  {{ formatCurrency(t.total) }}
                </td>
                <td class="px-3 py-2 text-center">
                  <span
                    class="inline-flex rounded-full border px-2 py-0.5 text-[10px] font-medium"
                    :class="
                      t.status === 'active'
                        ? 'border-emerald-200 bg-emerald-100 text-emerald-800'
                        : 'border-red-200 bg-red-100 text-red-800'
                    "
                  >
                    {{ t.status === 'active' ? 'Aktif' : 'Batal' }}
                  </span>
                </td>
                <td class="px-3 py-2 text-right">
                  <button
                    v-if="t.status === 'active'"
                    type="button"
                    class="rounded border border-red-200 bg-red-50 px-2.5 py-1 text-[11px] font-medium text-red-700 hover:bg-red-100"
                    @click="openVoidModal('trx', t.id, t.number)"
                  >
                    Batalkan
                  </button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <div class="space-y-2">
        <h3 class="text-sm font-bold text-slate-900">Riwayat Transfer Kas / Bank</h3>
        <div class="overflow-x-auto rounded-lg border border-slate-200 bg-white shadow-sm">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-100 font-semibold uppercase text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left">No. Bukti</th>
                <th class="px-3 py-2 text-left">Tanggal</th>
                <th class="px-3 py-2 text-left">Dari → Ke</th>
                <th class="px-3 py-2 text-right">Jumlah</th>
                <th class="px-3 py-2 text-right">Biaya Admin</th>
                <th class="px-3 py-2 text-center">Status</th>
                <th class="px-3 py-2 text-right">Aksi</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200 bg-white">
              <tr v-if="transfers.length === 0">
                <td colspan="7" class="px-3 py-6 text-center text-slate-500">
                  Belum ada riwayat transfer.
                </td>
              </tr>
              <tr v-for="tf in transfers" v-else :key="tf.id" class="hover:bg-slate-50">
                <td class="px-3 py-2 font-mono font-semibold text-slate-900">{{ tf.number }}</td>
                <td class="px-3 py-2 text-slate-700">{{ tf.trx_date }}</td>
                <td class="px-3 py-2 text-slate-800">
                  {{ tf.from_account?.name ?? '-' }} → {{ tf.to_account?.name ?? '-' }}
                </td>
                <td class="px-3 py-2 text-right font-semibold tabular-nums">
                  {{ formatCurrency(tf.amount) }}
                </td>
                <td class="px-3 py-2 text-right tabular-nums text-slate-600">
                  {{ formatCurrency(tf.fee) }}
                </td>
                <td class="px-3 py-2 text-center">
                  <span
                    class="inline-flex rounded-full border px-2 py-0.5 text-[10px] font-medium"
                    :class="
                      tf.status === 'active'
                        ? 'border-emerald-200 bg-emerald-100 text-emerald-800'
                        : 'border-red-200 bg-red-100 text-red-800'
                    "
                  >
                    {{ tf.status === 'active' ? 'Aktif' : 'Batal' }}
                  </span>
                </td>
                <td class="px-3 py-2 text-right">
                  <button
                    v-if="tf.status === 'active'"
                    type="button"
                    class="rounded border border-red-200 bg-red-50 px-2.5 py-1 text-[11px] font-medium text-red-700 hover:bg-red-100"
                    @click="openVoidModal('tf', tf.id, tf.number)"
                  >
                    Batalkan
                  </button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </div>

    <!-- Modal Tambah Akun Kas/Bank -->
    <BaseModal v-model="addAccountModalOpen" title="Tambah Akun Kas / Bank">
      <form class="space-y-3.5" @submit.prevent="submitNewCashAccount">
        <p class="text-xs text-slate-600">
          Otomatis membuat akun COA baru di bawah <strong>1110 Kas dan Setara Kas</strong>.
        </p>

        <div>
          <label for="new-cash-name" class="block text-xs font-medium text-slate-700">
            Nama Akun
          </label>
          <input
            id="new-cash-name"
            ref="newAccNameInput"
            v-model="newAccName"
            data-autofocus
            type="text"
            placeholder="Contoh: Bank BCA Operasional"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div>
          <label for="new-cash-kind" class="block text-xs font-medium text-slate-700">Jenis</label>
          <select
            id="new-cash-kind"
            v-model="newAccKind"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
          >
            <option value="kas">Kas</option>
            <option value="bank">Bank</option>
            <option value="digital">Digital / QRIS</option>
          </select>
        </div>

        <div class="grid grid-cols-2 gap-3">
          <div>
            <label for="new-cash-bank" class="block text-xs font-medium text-slate-700">
              Nama Bank (Opsional)
            </label>
            <input
              id="new-cash-bank"
              v-model="newAccBank"
              type="text"
              placeholder="BCA / BRI"
              class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            />
          </div>
          <div>
            <label for="new-cash-rek" class="block text-xs font-medium text-slate-700">
              No. Rekening (Opsional)
            </label>
            <input
              id="new-cash-rek"
              v-model="newAccNumber"
              type="text"
              placeholder="1234567890"
              class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            />
          </div>
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-1.5 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="addAccountModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="savingNewAccount"
            class="rounded-md bg-teal-600 px-4 py-1.5 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-50"
          >
            {{ savingNewAccount ? 'Menyimpan...' : 'Simpan (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <!-- Modal Pilih Akun Lawan -->
    <BaseModal v-model="pickerModalOpen" title="Pilih Akun Lawan" max-width="max-w-lg">
      <div class="space-y-3">
        <input
          ref="pickerSearchInput"
          v-model="pickerQuery"
          data-autofocus
          type="text"
          placeholder="Cari kode atau nama akun..."
          class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          @keydown.enter.prevent="
            suggestedAndOtherAccounts[pickerSelectedIndex] &&
              chooseCounterAccount(suggestedAndOtherAccounts[pickerSelectedIndex].account)
          "
        />

        <div class="max-h-72 overflow-auto rounded-md border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-100 font-semibold text-slate-700">
              <tr>
                <th class="w-20 px-3 py-2 text-left">Kode</th>
                <th class="px-3 py-2 text-left">Nama Akun</th>
                <th class="w-24 px-3 py-2 text-right">Pilih</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200 bg-white">
              <tr
                v-for="(entry, idx) in suggestedAndOtherAccounts"
                :key="entry.account.id"
                :ref="(el) => setPickerRowRef(el, idx)"
                class="cursor-pointer"
                :class="
                  idx === pickerSelectedIndex
                    ? 'bg-teal-50 ring-1 ring-inset ring-teal-500'
                    : 'hover:bg-slate-50'
                "
                @click="pickerSelectedIndex = idx"
                @dblclick="chooseCounterAccount(entry.account)"
              >
                <td class="px-3 py-2 font-mono font-semibold text-slate-900">
                  {{ entry.account.code }}
                </td>
                <td class="px-3 py-2 text-slate-800">
                  {{ entry.account.name }}
                  <span
                    v-if="entry.recommended"
                    class="ml-1.5 rounded bg-teal-50 px-1.5 py-0.5 text-[10px] font-semibold text-teal-700"
                  >
                    Disarankan
                  </span>
                </td>
                <td class="px-3 py-2 text-right">
                  <button
                    type="button"
                    class="rounded bg-teal-600 px-2.5 py-1 text-[11px] font-semibold text-white hover:bg-teal-700"
                    @click.stop="chooseCounterAccount(entry.account)"
                  >
                    Pilih
                  </button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </BaseModal>

    <!-- Modal Void -->
    <BaseModal v-model="voidModalOpen" title="Batalkan Transaksi Kas / Transfer">
      <form class="space-y-4" @submit.prevent="confirmVoid">
        <p class="text-sm text-slate-700">
          Transaksi <strong>{{ voidTarget?.number }}</strong> akan dibatalkan dan jurnal pembaliknya otomatis dibuat.
        </p>

        <div>
          <label for="kas-void-reason" class="block text-xs font-medium text-slate-700">
            Alasan Pembatalan (Wajib)
          </label>
          <input
            id="kas-void-reason"
            ref="voidReasonInput"
            v-model="voidReason"
            data-autofocus
            type="text"
            placeholder="Contoh: Salah input nominal"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-1.5 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="voidModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="voiding"
            class="rounded-md bg-red-600 px-4 py-1.5 text-sm font-semibold text-white hover:bg-red-700 disabled:opacity-50"
          >
            {{ voiding ? 'Membatalkan...' : 'Konfirmasi Batalkan (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>
  </div>
</template>

