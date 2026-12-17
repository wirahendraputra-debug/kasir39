<script setup lang="ts">
import { computed, nextTick, onMounted, ref } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import type { Supplier } from '@/types/logistics'

interface CashAccountItem {
  id: string
  name: string
  kind: 'kas' | 'bank' | 'digital'
  account_id: string
  account_code: string
  account_name: string
}

interface OpeningPayableItem {
  id: string
  supplier_id: string | null
  supplier_name: string
  supplier_invoice_no: string
  date: string
  due_date: string
  total: number
}

interface OtherAccountItem {
  id: string
  code: string
  name: string
  account_type: 'aset' | 'kewajiban' | 'ekuitas'
  report_section: string
  normal_balance: 'D' | 'K'
}

interface JournalLineItem {
  id: string
  line_no: number
  account_id: string
  account_code: string
  account_name: string
  account_type: string
  debit: number
  credit: number
  memo: string | null
}

interface ActiveJournal {
  id: string
  number: string
  journal_date: string
  period_id: string
  period_status: 'open' | 'closed'
  description: string
  created_at: string
  lines: JournalLineItem[]
}

interface OpeningBalanceState {
  start_date: string | null
  mappings_complete: boolean
  inventory_initialized: boolean
  stock_product_count: number
  uninitialized_count: number
  inventory_total: number
  ap_total: number
  mapped_accounts: {
    inventory: { id: string; code: string; name: string } | null
    ap: { id: string; code: string; name: string } | null
    opening_balance_equity: { id: string; code: string; name: string } | null
  }
  cash_accounts: CashAccountItem[]
  opening_payables: OpeningPayableItem[]
  other_accounts: OtherAccountItem[]
  active_journal: ActiveJournal | null
}

const { showToast } = useToast()

const loading = ref(false)
const saving = ref(false)
const state = ref<OpeningBalanceState | null>(null)
const suppliers = ref<Supplier[]>([])
const isReplacing = ref(false)

// Input nilai kas & bank: map cash_account_id -> number
const cashAmounts = ref<Record<string, number>>({})
// Input akun neraca lain: map account_id -> { debit, credit }
const otherEntries = ref<Record<string, { debit: number; credit: number }>>({})
const otherSearch = ref('')
const otherSearchInput = ref<HTMLInputElement | null>(null)

// Modal Input Hutang Awal
const payableModalOpen = ref(false)
const payableSupplierId = ref('')
const payableInvoiceNo = ref('')
const payableDate = ref('')
const payableDueDate = ref('')
const payableTotal = ref<number>(0)
const savingPayable = ref(false)

// Modal Konfirmasi Inisialisasi Persediaan
const initInvModalOpen = ref(false)
const initInvLoading = ref(false)

// Modal Ganti Saldo Awal (Alasan wajib)
const replaceModalOpen = ref(false)
const replaceReason = ref('')

const cashInputRefs = ref<Record<string, HTMLInputElement | null>>({})

function formatRupiah(value: number): string {
  const rounded = Math.round((Number(value) || 0) * 100) / 100
  const absVal = Math.abs(rounded)
  const formatted = new Intl.NumberFormat('id-ID', {
    minimumFractionDigits: absVal % 1 !== 0 ? 2 : 0,
    maximumFractionDigits: 2,
  }).format(absVal)
  return rounded < 0 ? `-Rp ${formatted}` : `Rp ${formatted}`
}

function getTodayLocal(): string {
  const now = new Date()
  const y = now.getFullYear()
  const m = String(now.getMonth() + 1).padStart(2, '0')
  const d = String(now.getDate()).padStart(2, '0')
  return `${y}-${m}-${d}`
}

function addDays(dateStr: string, days: number): string {
  if (!dateStr) return ''
  const [y, m, d] = dateStr.split('-').map(Number)
  const dt = new Date(y, (m || 1) - 1, d || 1)
  dt.setDate(dt.getDate() + (days || 0))
  const yy = dt.getFullYear()
  const mm = String(dt.getMonth() + 1).padStart(2, '0')
  const dd = String(dt.getDate()).padStart(2, '0')
  return `${yy}-${mm}-${dd}`
}

function accountTypeLabel(t: string): string {
  if (t === 'aset') return 'Aset'
  if (t === 'kewajiban') return 'Kewajiban'
  if (t === 'ekuitas') return 'Ekuitas'
  return t
}

async function fetchState() {
  loading.value = true
  try {
    const [{ data: obData, error: obErr }, { data: supData }] = await Promise.all([
      supabase.rpc('get_opening_balance_state'),
      supabase
        .from('suppliers')
        .select('id, name, phone, address, payment_term_days, is_active, created_at')
        .eq('is_active', true)
        .order('name', { ascending: true }),
    ])

    if (obErr) {
      showToast(obErr.message || 'Gagal memuat data saldo awal.', 'error')
      return
    }

    state.value = obData as OpeningBalanceState
    suppliers.value = (supData ?? []) as Supplier[]

    // Pastikan map cashAmounts & otherEntries terinisialisasi
    const nextCash: Record<string, number> = {}
    for (const ca of state.value.cash_accounts) {
      nextCash[ca.id] = cashAmounts.value[ca.id] ?? 0
    }
    cashAmounts.value = nextCash

    const nextOther: Record<string, { debit: number; credit: number }> = {}
    for (const acc of state.value.other_accounts) {
      nextOther[acc.id] = otherEntries.value[acc.id] ?? { debit: 0, credit: 0 }
    }
    otherEntries.value = nextOther
  } catch (err) {
    showToast(err instanceof Error ? err.message : 'Gagal memuat saldo awal.', 'error')
  } finally {
    loading.value = false
  }
}

function prefillFromActiveJournal() {
  if (!state.value || !state.value.active_journal) return
  const lines = state.value.active_journal.lines
  const lineByAccount = new Map<string, JournalLineItem>()
  for (const l of lines) {
    lineByAccount.set(l.account_id, l)
  }

  const nextCash: Record<string, number> = {}
  for (const ca of state.value.cash_accounts) {
    const line = lineByAccount.get(ca.account_id)
    nextCash[ca.id] = line ? Number(line.debit) - Number(line.credit) : 0
  }
  cashAmounts.value = nextCash

  const nextOther: Record<string, { debit: number; credit: number }> = {}
  for (const acc of state.value.other_accounts) {
    const line = lineByAccount.get(acc.id)
    nextOther[acc.id] = {
      debit: line ? Number(line.debit) : 0,
      credit: line ? Number(line.credit) : 0,
    }
  }
  otherEntries.value = nextOther
}

function startReplaceMode() {
  if (!state.value?.active_journal) return
  if (state.value.active_journal.period_status !== 'open') {
    showToast('Periode saldo awal sudah ditutup. Saldo awal tidak dapat diganti.', 'error')
    return
  }
  prefillFromActiveJournal()
  isReplacing.value = true
}

function cancelReplaceMode() {
  isReplacing.value = false
}

const showForm = computed(() => !state.value?.active_journal || isReplacing.value)

const filteredOtherAccounts = computed(() => {
  const list = state.value?.other_accounts ?? []
  const q = otherSearch.value.trim().toLowerCase()
  if (!q) return list
  return list.filter(
    (a) => a.code.toLowerCase().includes(q) || a.name.toLowerCase().includes(q)
  )
})

function onOtherDebitInput(accountId: string, val: number) {
  const clean = Math.max(0, Number(val) || 0)
  const curr = otherEntries.value[accountId] ?? { debit: 0, credit: 0 }
  otherEntries.value[accountId] = {
    debit: clean,
    credit: clean > 0 ? 0 : curr.credit,
  }
}

function onOtherCreditInput(accountId: string, val: number) {
  const clean = Math.max(0, Number(val) || 0)
  const curr = otherEntries.value[accountId] ?? { debit: 0, credit: 0 }
  otherEntries.value[accountId] = {
    debit: clean > 0 ? 0 : curr.debit,
    credit: clean,
  }
}

// Perhitungan ringkasan real-time
const summary = computed(() => {
  const s = state.value
  if (!s) {
    return {
      totalCash: 0,
      inventoryTotal: 0,
      apTotal: 0,
      otherAssetNet: 0,
      otherLiabilityNet: 0,
      otherEquityManualNet: 0,
      totalAssets: 0,
      totalLiabilities: 0,
      openingEquityBalancing: 0,
      totalEquity: 0,
      totalDebit: 0,
      totalCredit: 0,
      hasAnyValue: false,
    }
  }

  let totalCash = 0
  for (const ca of s.cash_accounts) {
    totalCash += Math.max(0, Number(cashAmounts.value[ca.id] || 0))
  }

  const inventoryTotal = Number(s.inventory_total || 0)
  const apTotal = Number(s.ap_total || 0)

  let otherAssetNet = 0
  let otherLiabilityNet = 0
  let otherEquityManualNet = 0
  let otherDebitSum = 0
  let otherCreditSum = 0

  for (const acc of s.other_accounts) {
    const entry = otherEntries.value[acc.id]
    const d = Math.max(0, Number(entry?.debit || 0))
    const c = Math.max(0, Number(entry?.credit || 0))
    otherDebitSum += d
    otherCreditSum += c

    if (acc.account_type === 'aset') {
      otherAssetNet += d - c
    } else if (acc.account_type === 'kewajiban') {
      otherLiabilityNet += c - d
    } else if (acc.account_type === 'ekuitas') {
      otherEquityManualNet += c - d
    }
  }

  const totalAssets = Math.round((totalCash + inventoryTotal + otherAssetNet) * 100) / 100
  const totalLiabilities = Math.round((apTotal + otherLiabilityNet) * 100) / 100

  let rawDebit = totalCash + (inventoryTotal > 0 ? inventoryTotal : 0) + otherDebitSum
  let rawCredit = (inventoryTotal < 0 ? Math.abs(inventoryTotal) : 0) + apTotal + otherCreditSum

  const diff = Math.round((rawDebit - rawCredit) * 100) / 100
  // Jika diff > 0 (Debit > Kredit), masuk ke Kredit Ekuitas Saldo Awal.
  // Jika diff < 0 (Kredit > Debit), masuk ke Debit Ekuitas Saldo Awal.
  const openingEquityBalancing = diff
  if (diff > 0) {
    rawCredit += diff
  } else if (diff < 0) {
    rawDebit += Math.abs(diff)
  }

  const totalEquity = Math.round((totalAssets - totalLiabilities) * 100) / 100
  const hasAnyValue =
    totalCash > 0 ||
    inventoryTotal !== 0 ||
    apTotal > 0 ||
    otherDebitSum > 0 ||
    otherCreditSum > 0

  return {
    totalCash,
    inventoryTotal,
    apTotal,
    otherAssetNet,
    otherLiabilityNet,
    otherEquityManualNet,
    totalAssets,
    totalLiabilities,
    openingEquityBalancing,
    totalEquity,
    totalDebit: Math.round(rawDebit * 100) / 100,
    totalCredit: Math.round(rawCredit * 100) / 100,
    hasAnyValue,
  }
})

const checks = computed(() => {
  const s = state.value
  const hasStartDate = Boolean(s?.start_date)
  const mappingsComplete = Boolean(s?.mappings_complete)
  const inventoryInitialized = Boolean(s?.inventory_initialized)
  const balanced =
    summary.value.hasAnyValue &&
    Math.abs(summary.value.totalDebit - summary.value.totalCredit) < 0.01

  return {
    hasStartDate,
    mappingsComplete,
    inventoryInitialized,
    balanced,
    allPassed: hasStartDate && mappingsComplete && inventoryInitialized && balanced,
  }
})

function openPayableModal() {
  if (state.value?.active_journal && !isReplacing.value) {
    showToast('Saldo awal sudah diposting. Klik "Ganti Saldo Awal" terlebih dahulu.', 'error')
    return
  }
  const defaultSupplier = suppliers.value[0]
  payableSupplierId.value = defaultSupplier?.id ?? ''
  payableInvoiceNo.value = ''
  const defaultDate = state.value?.start_date || getTodayLocal()
  payableDate.value = defaultDate
  payableDueDate.value = addDays(defaultDate, defaultSupplier?.payment_term_days ?? 0)
  payableTotal.value = 0
  payableModalOpen.value = true
}

function onPayableSupplierOrDateChange() {
  const sup = suppliers.value.find((s) => s.id === payableSupplierId.value)
  if (payableDate.value) {
    payableDueDate.value = addDays(payableDate.value, sup?.payment_term_days ?? 0)
  }
}

async function submitOpeningPayable() {
  if (!payableSupplierId.value) {
    showToast('Pilih supplier terlebih dahulu.', 'error')
    return
  }
  if (!payableDate.value || !payableDueDate.value) {
    showToast('Tanggal faktur dan tanggal jatuh tempo wajib diisi.', 'error')
    return
  }
  if ((payableTotal.value || 0) <= 0) {
    showToast('Total hutang awal harus lebih dari 0.', 'error')
    return
  }

  savingPayable.value = true
  try {
    const { error } = await supabase.rpc('create_opening_payable', {
      p_supplier_id: payableSupplierId.value,
      p_invoice_no: payableInvoiceNo.value.trim(),
      p_date: payableDate.value,
      p_due_date: payableDueDate.value,
      p_total: Number(payableTotal.value),
    })

    if (error) {
      showToast(error.message || 'Gagal menambah hutang awal.', 'error')
      return
    }

    payableModalOpen.value = false
    showToast('Hutang awal berhasil ditambahkan.', 'success')
    await fetchState()
  } finally {
    savingPayable.value = false
  }
}

async function removeOpeningPayable(item: OpeningPayableItem) {
  if (state.value?.active_journal) {
    showToast('Saldo awal sudah diposting. Tidak bisa menghapus langsung.', 'error')
    return
  }
  const { error } = await supabase.rpc('delete_opening_payable', {
    p_purchase_id: item.id,
  })
  if (error) {
    showToast(error.message || 'Gagal menghapus hutang awal.', 'error')
    return
  }
  showToast('Hutang awal dihapus.', 'success')
  await fetchState()
}

async function confirmInitInventoryValues() {
  initInvLoading.value = true
  try {
    const { data, error } = await supabase.rpc('init_inventory_values')
    if (error) {
      showToast(error.message || 'Gagal menginisialisasi nilai persediaan.', 'error')
      return
    }
    initInvModalOpen.value = false
    const count = Number(data ?? 0)
    showToast(
      count > 0
        ? `Inisialisasi selesai untuk ${count} produk.`
        : 'Semua produk yang memiliki stok sudah terinisialisasi.',
      'success'
    )
    await fetchState()
  } finally {
    initInvLoading.value = false
  }
}

function buildPayloads() {
  const s = state.value
  if (!s) return { cash_entries: [], other_entries: [] }

  const cash_entries = s.cash_accounts
    .map((ca) => ({
      cash_account_id: ca.id,
      amount: Math.max(0, Number(cashAmounts.value[ca.id] || 0)),
    }))
    .filter((e) => e.amount > 0)

  const other_entries = s.other_accounts
    .map((acc) => {
      const e = otherEntries.value[acc.id]
      return {
        account_id: acc.id,
        debit: Math.max(0, Number(e?.debit || 0)),
        credit: Math.max(0, Number(e?.credit || 0)),
      }
    })
    .filter((e) => e.debit > 0 || e.credit > 0)

  return { cash_entries, other_entries }
}

async function handlePostClick() {
  if (!checks.value.allPassed) {
    showToast('Lengkapi semua syarat pra-posting saldo awal terlebih dahulu.', 'error')
    return
  }

  if (isReplacing.value) {
    replaceReason.value = ''
    replaceModalOpen.value = true
    return
  }

  saving.value = true
  try {
    const { cash_entries, other_entries } = buildPayloads()
    const { error } = await supabase.rpc('post_opening_balance', {
      p_cash_entries: cash_entries,
      p_other_entries: other_entries,
    })
    if (error) {
      showToast(error.message || 'Gagal memposting saldo awal.', 'error')
      return
    }
    showToast('Saldo awal berhasil diposting ke jurnal.', 'success')
    await fetchState()
  } finally {
    saving.value = false
  }
}

async function confirmReplaceOpeningBalance() {
  if (!replaceReason.value.trim()) {
    showToast('Alasan penggantian saldo awal wajib diisi.', 'error')
    return
  }
  saving.value = true
  try {
    const { cash_entries, other_entries } = buildPayloads()
    const { error } = await supabase.rpc('replace_opening_balance', {
      p_reason: replaceReason.value.trim(),
      p_cash_entries: cash_entries,
      p_other_entries: other_entries,
    })
    if (error) {
      showToast(error.message || 'Gagal mengganti saldo awal.', 'error')
      return
    }
    replaceModalOpen.value = false
    isReplacing.value = false
    showToast('Saldo awal berhasil diperbarui (jurnal lama dibalik dan jurnal baru diposting).', 'success')
    await fetchState()
  } finally {
    saving.value = false
  }
}

function focusCashInput(idx: number) {
  const list = state.value?.cash_accounts ?? []
  const next = list[idx + 1]
  if (next) {
    nextTick(() => cashInputRefs.value[next.id]?.focus())
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Ganti Saldo Awal',
      handler: () => {
        if (state.value?.active_journal && !isReplacing.value) {
          startReplaceMode()
        }
      },
    },
    {
      key: 'F3',
      label: 'Hutang Awal',
      handler: () => {
        if (!state.value?.active_journal) {
          openPayableModal()
        }
      },
    },
    {
      key: 'F4',
      label: 'Cari Akun',
      handler: () => {
        otherSearchInput.value?.focus()
      },
    },
    {
      key: 'F9',
      label: 'Posting Saldo',
      handler: () => {
        if (showForm.value && !saving.value) {
          handlePostClick()
        }
      },
    },
  ],
  [
    { keys: 'F2', label: 'Ganti Saldo Awal' },
    { keys: 'F3', label: 'Tambah Hutang Awal' },
    { keys: 'F4', label: 'Cari Akun Neraca' },
    { keys: 'F9', label: 'Posting Saldo Awal' },
    { keys: 'Esc', label: 'Tutup Modal' },
  ]
)

onMounted(fetchState)
</script>

<template>
  <div class="space-y-4">
    <!-- Header -->
    <div class="flex flex-wrap items-start justify-between gap-3">
      <div>
        <h1 class="text-xl font-bold text-slate-900">Saldo Awal</h1>
        <p class="text-sm text-slate-500">
          Catat saldo awal kas/bank, persediaan, hutang usaha, dan akun neraca per tanggal mulai pembukuan
          <span class="font-semibold text-slate-700">{{ state?.start_date || 'Belum diatur' }}</span>.
        </p>
      </div>
      <div class="flex items-center gap-2">
        <span
          v-if="state?.active_journal"
          class="inline-flex items-center rounded-full bg-emerald-100 px-3 py-1 text-xs font-semibold text-emerald-800"
        >
          Sudah Diposting ({{ state.active_journal.number }})
        </span>
        <span
          v-else
          class="inline-flex items-center rounded-full bg-amber-100 px-3 py-1 text-xs font-semibold text-amber-800"
        >
          Belum Diposting
        </span>
      </div>
    </div>

    <div v-if="loading && !state" class="rounded-lg border border-slate-200 bg-white p-6 text-center text-sm text-slate-500">
      Memuat data saldo awal...
    </div>

    <template v-else-if="state">
      <!-- Panel Pemeriksaan Pra-Posting -->
      <div class="rounded-lg border border-slate-200 bg-white p-4">
        <h2 class="mb-2 text-sm font-semibold text-slate-800">Pemeriksaan Kesiapan Saldo Awal</h2>
        <div class="grid grid-cols-1 gap-2 sm:grid-cols-2 lg:grid-cols-4">
          <div class="flex items-center justify-between rounded border border-slate-200 px-3 py-2 text-xs">
            <span class="text-slate-700">Tanggal mulai pembukuan</span>
            <span
              class="font-semibold"
              :class="checks.hasStartDate ? 'text-emerald-700' : 'text-red-600'"
            >
              {{ checks.hasStartDate ? state.start_date : 'Belum diisi' }}
            </span>
          </div>
          <div class="flex items-center justify-between rounded border border-slate-200 px-3 py-2 text-xs">
            <span class="text-slate-700">Pemetaan akun akuntansi</span>
            <span
              class="font-semibold"
              :class="checks.mappingsComplete ? 'text-emerald-700' : 'text-red-600'"
            >
              {{ checks.mappingsComplete ? 'Lengkap' : 'Belum lengkap' }}
            </span>
          </div>
          <div class="flex items-center justify-between rounded border border-slate-200 px-3 py-2 text-xs">
            <span class="text-slate-700">Nilai persediaan awal</span>
            <span
              class="font-semibold"
              :class="checks.inventoryInitialized ? 'text-emerald-700' : 'text-red-600'"
            >
              {{
                checks.inventoryInitialized
                  ? 'Siap'
                  : `Belum (${state.uninitialized_count} produk)`
              }}
            </span>
          </div>
          <div class="flex items-center justify-between rounded border border-slate-200 px-3 py-2 text-xs">
            <span class="text-slate-700">Keseimbangan Debit &amp; Kredit</span>
            <span
              class="font-semibold"
              :class="
                state.active_journal && !isReplacing
                  ? 'text-emerald-700'
                  : checks.balanced
                    ? 'text-emerald-700'
                    : 'text-amber-700'
              "
            >
              {{
                state.active_journal && !isReplacing
                  ? 'Seimbang'
                  : checks.balanced
                    ? 'Seimbang'
                    : 'Isi saldo dulu'
              }}
            </span>
          </div>
        </div>
      </div>

      <!-- Tampilan Jurnal Saldo Awal yang Sudah Diposting -->
      <div
        v-if="state.active_journal && !isReplacing"
        class="rounded-lg border border-emerald-200 bg-white p-4 space-y-3"
      >
        <div class="flex flex-wrap items-center justify-between gap-3">
          <div>
            <h2 class="text-base font-bold text-slate-900">
              Jurnal Saldo Awal Aktif: {{ state.active_journal.number }}
            </h2>
            <p class="text-xs text-slate-600">
              Tanggal Jurnal: <span class="font-semibold">{{ state.active_journal.journal_date }}</span>
              &middot;
              Status Periode:
              <span
                class="font-semibold"
                :class="state.active_journal.period_status === 'open' ? 'text-emerald-700' : 'text-red-600'"
              >
                {{ state.active_journal.period_status === 'open' ? 'Terbuka' : 'Ditutup' }}
              </span>
            </p>
          </div>
          <button
            type="button"
            class="rounded-md bg-amber-600 px-3 py-2 text-xs font-semibold text-white hover:bg-amber-700 disabled:cursor-not-allowed disabled:bg-slate-300"
            :disabled="state.active_journal.period_status !== 'open'"
            @click="startReplaceMode"
          >
            Ganti Saldo Awal (F2)
          </button>
        </div>

        <div class="overflow-x-auto rounded border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-50 text-slate-600">
              <tr>
                <th class="px-3 py-2 text-left font-semibold">Kode</th>
                <th class="px-3 py-2 text-left font-semibold">Nama Akun</th>
                <th class="px-3 py-2 text-left font-semibold">Memo</th>
                <th class="px-3 py-2 text-right font-semibold">Debit</th>
                <th class="px-3 py-2 text-right font-semibold">Kredit</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-100 bg-white">
              <tr v-for="line in state.active_journal.lines" :key="line.id">
                <td class="px-3 py-2 font-mono text-slate-700">{{ line.account_code }}</td>
                <td class="px-3 py-2 font-medium text-slate-800">{{ line.account_name }}</td>
                <td class="px-3 py-2 text-slate-500">{{ line.memo || '-' }}</td>
                <td class="px-3 py-2 text-right font-mono text-slate-800">
                  {{ Number(line.debit) > 0 ? formatRupiah(line.debit) : '-' }}
                </td>
                <td class="px-3 py-2 text-right font-mono text-slate-800">
                  {{ Number(line.credit) > 0 ? formatRupiah(line.credit) : '-' }}
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <!-- Form Input / Ganti Saldo Awal -->
      <div v-if="showForm" class="space-y-4">
        <div
          v-if="isReplacing"
          class="flex items-center justify-between rounded-lg border border-amber-300 bg-amber-50 px-4 py-3 text-xs text-amber-900"
        >
          <span>
            <strong>Mode Ganti Saldo Awal:</strong> Jurnal lama ({{ state.active_journal?.number }}) akan dibalik dan jurnal baru akan diposting setelah konfirmasi alasan.
          </span>
          <button
            type="button"
            class="rounded border border-amber-400 bg-white px-2.5 py-1 font-semibold text-amber-800 hover:bg-amber-100"
            @click="cancelReplaceMode"
          >
            Batal Ubah
          </button>
        </div>

        <div class="grid grid-cols-1 gap-4 lg:grid-cols-2">
          <!-- 1. Kas dan Bank -->
          <div class="rounded-lg border border-slate-200 bg-white p-4 space-y-3">
            <div class="flex items-center justify-between">
              <h2 class="text-sm font-bold text-slate-900">1. Kas dan Bank</h2>
              <span class="text-xs font-semibold text-slate-600">
                Total: {{ formatRupiah(summary.totalCash) }}
              </span>
            </div>
            <div class="space-y-2">
              <div
                v-for="(ca, idx) in state.cash_accounts"
                :key="ca.id"
                class="flex items-center justify-between gap-3 rounded border border-slate-100 bg-slate-50 px-3 py-2"
              >
                <div class="min-w-0">
                  <div class="text-xs font-semibold text-slate-800">
                    {{ ca.account_code }} - {{ ca.name }}
                  </div>
                  <div class="text-[11px] text-slate-500 uppercase">{{ ca.kind }}</div>
                </div>
                <input
                  :ref="(el) => { cashInputRefs[ca.id] = el as HTMLInputElement | null }"
                  v-model.number="cashAmounts[ca.id]"
                  type="number"
                  min="0"
                  step="100"
                  class="w-40 rounded border border-slate-300 bg-white px-2.5 py-1.5 text-right text-xs font-mono focus:border-emerald-500 focus:outline-none"
                  @keydown.enter.prevent="focusCashInput(idx)"
                />
              </div>
              <div v-if="state.cash_accounts.length === 0" class="text-xs text-slate-500">
                Belum ada akun kas/bank aktif.
              </div>
            </div>
          </div>

          <!-- 2. Persediaan Barang Dagang -->
          <div class="rounded-lg border border-slate-200 bg-white p-4 space-y-3">
            <div class="flex items-center justify-between">
              <h2 class="text-sm font-bold text-slate-900">2. Persediaan Barang Dagang</h2>
              <span class="text-xs font-mono font-bold text-emerald-700">
                {{ formatRupiah(state.inventory_total) }}
              </span>
            </div>
            <p class="text-xs text-slate-600">
              Diisi otomatis dari total nilai persediaan produk (<code class="text-[11px]">products.inventory_value</code>), hanya baca.
              Pastikan stok fisik awal sudah dihitung dan dimasukkan melalui menu Stok sebelum inisialisasi.
            </p>
            <div class="flex flex-wrap items-center justify-between gap-2 rounded border border-slate-200 bg-slate-50 p-3">
              <div class="text-xs">
                <div>Produk berstok: <strong>{{ state.stock_product_count }}</strong></div>
                <div v-if="!state.inventory_initialized" class="text-red-600 font-semibold">
                  {{ state.uninitialized_count }} produk belum memiliki nilai awal.
                </div>
                <div v-else class="text-emerald-700 font-semibold">
                  Nilai persediaan sudah diinisialisasi.
                </div>
              </div>
              <button
                type="button"
                class="rounded-md bg-slate-800 px-3 py-1.5 text-xs font-semibold text-white hover:bg-slate-900"
                @click="initInvModalOpen = true"
              >
                Inisialisasi Nilai Persediaan
              </button>
            </div>
          </div>
        </div>

        <!-- 3. Hutang Awal (Hutang Usaha) -->
        <div class="rounded-lg border border-slate-200 bg-white p-4 space-y-3">
          <div class="flex flex-wrap items-center justify-between gap-2">
            <div>
              <h2 class="text-sm font-bold text-slate-900">
                3. Hutang Usaha Awal ({{ formatRupiah(state.ap_total) }})
              </h2>
              <p class="text-xs text-slate-500">
                Otomatis dari daftar hutang awal di bawah. Nota hutang awal tampil di menu Hutang dan bisa dibayar seperti nota biasa.
              </p>
            </div>
            <button
              v-if="!state.active_journal"
              type="button"
              class="rounded-md bg-emerald-600 px-3 py-1.5 text-xs font-semibold text-white hover:bg-emerald-700"
              @click="openPayableModal"
            >
              + Input Hutang Awal (F3)
            </button>
          </div>

          <div class="overflow-x-auto rounded border border-slate-200">
            <table class="min-w-full divide-y divide-slate-200 text-xs">
              <thead class="bg-slate-50 text-slate-600">
                <tr>
                  <th class="px-3 py-2 text-left font-semibold">Supplier</th>
                  <th class="px-3 py-2 text-left font-semibold">No. Faktur</th>
                  <th class="px-3 py-2 text-left font-semibold">Tanggal</th>
                  <th class="px-3 py-2 text-left font-semibold">Jatuh Tempo</th>
                  <th class="px-3 py-2 text-right font-semibold">Total</th>
                  <th v-if="!state.active_journal" class="px-3 py-2 text-center font-semibold">Aksi</th>
                </tr>
              </thead>
              <tbody class="divide-y divide-slate-100 bg-white">
                <tr v-for="p in state.opening_payables" :key="p.id">
                  <td class="px-3 py-2 font-medium text-slate-800">{{ p.supplier_name }}</td>
                  <td class="px-3 py-2 text-slate-600">{{ p.supplier_invoice_no || '-' }}</td>
                  <td class="px-3 py-2 text-slate-600">{{ p.date }}</td>
                  <td class="px-3 py-2 text-slate-600">{{ p.due_date }}</td>
                  <td class="px-3 py-2 text-right font-mono font-semibold text-slate-800">
                    {{ formatRupiah(p.total) }}
                  </td>
                  <td v-if="!state.active_journal" class="px-3 py-2 text-center">
                    <button
                      type="button"
                      class="rounded border border-red-200 bg-red-50 px-2 py-1 text-[11px] font-semibold text-red-700 hover:bg-red-100"
                      @click="removeOpeningPayable(p)"
                    >
                      Hapus
                    </button>
                  </td>
                </tr>
                <tr v-if="state.opening_payables.length === 0">
                  <td :colspan="state.active_journal ? 5 : 6" class="px-3 py-4 text-center text-slate-400">
                    Belum ada data hutang awal.
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>

        <!-- 4. Akun Neraca Lain -->
        <div class="rounded-lg border border-slate-200 bg-white p-4 space-y-3">
          <div class="flex flex-wrap items-center justify-between gap-2">
            <div>
              <h2 class="text-sm font-bold text-slate-900">4. Akun Neraca Lain (Opsional)</h2>
              <p class="text-xs text-slate-500">
                Piutang, perlengkapan, aset tetap, akumulasi penyusutan, hutang bank, modal pemilik, dll. Kosongkan jika 0.
              </p>
            </div>
            <input
              ref="otherSearchInput"
              v-model="otherSearch"
              type="text"
              placeholder="Cari kode atau nama akun... (F4)"
              class="w-64 rounded-md border border-slate-300 px-3 py-1.5 text-xs focus:border-emerald-500 focus:outline-none"
            />
          </div>

          <div class="max-h-80 overflow-y-auto rounded border border-slate-200">
            <table class="min-w-full divide-y divide-slate-200 text-xs">
              <thead class="sticky top-0 bg-slate-50 text-slate-600">
                <tr>
                  <th class="px-3 py-2 text-left font-semibold">Kode</th>
                  <th class="px-3 py-2 text-left font-semibold">Nama Akun</th>
                  <th class="px-3 py-2 text-left font-semibold">Tipe</th>
                  <th class="px-3 py-2 text-center font-semibold">Normal</th>
                  <th class="px-3 py-2 text-right font-semibold">Debit</th>
                  <th class="px-3 py-2 text-right font-semibold">Kredit</th>
                </tr>
              </thead>
              <tbody class="divide-y divide-slate-100 bg-white">
                <tr v-for="acc in filteredOtherAccounts" :key="acc.id">
                  <td class="px-3 py-1.5 font-mono text-slate-700">{{ acc.code }}</td>
                  <td class="px-3 py-1.5 font-medium text-slate-800">{{ acc.name }}</td>
                  <td class="px-3 py-1.5 text-slate-600">{{ accountTypeLabel(acc.account_type) }}</td>
                  <td class="px-3 py-1.5 text-center font-semibold text-slate-600">
                    {{ acc.normal_balance === 'D' ? 'Debit' : 'Kredit' }}
                  </td>
                  <td class="px-3 py-1.5 text-right">
                    <input
                      :value="otherEntries[acc.id]?.debit || 0"
                      type="number"
                      min="0"
                      step="100"
                      class="w-32 rounded border border-slate-300 px-2 py-1 text-right font-mono text-xs focus:border-emerald-500 focus:outline-none"
                      :class="acc.normal_balance === 'D' ? 'bg-white' : 'bg-slate-50'"
                      @input="onOtherDebitInput(acc.id, Number(($event.target as HTMLInputElement).value))"
                    />
                  </td>
                  <td class="px-3 py-1.5 text-right">
                    <input
                      :value="otherEntries[acc.id]?.credit || 0"
                      type="number"
                      min="0"
                      step="100"
                      class="w-32 rounded border border-slate-300 px-2 py-1 text-right font-mono text-xs focus:border-emerald-500 focus:outline-none"
                      :class="acc.normal_balance === 'K' ? 'bg-white' : 'bg-slate-50'"
                      @input="onOtherCreditInput(acc.id, Number(($event.target as HTMLInputElement).value))"
                    />
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>

        <!-- 5. Ringkasan Sebelum Posting -->
        <div class="rounded-lg border border-slate-200 bg-white p-4 space-y-4">
          <h2 class="text-sm font-bold text-slate-900">Ringkasan Sebelum Posting</h2>
          <div class="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <div class="rounded border border-slate-200 bg-slate-50 p-3">
              <div class="text-xs text-slate-500">Total Aset</div>
              <div class="mt-1 text-base font-bold font-mono text-slate-900">
                {{ formatRupiah(summary.totalAssets) }}
              </div>
            </div>
            <div class="rounded border border-slate-200 bg-slate-50 p-3">
              <div class="text-xs text-slate-500">Total Kewajiban</div>
              <div class="mt-1 text-base font-bold font-mono text-slate-900">
                {{ formatRupiah(summary.totalLiabilities) }}
              </div>
            </div>
            <div class="rounded border border-emerald-200 bg-emerald-50 p-3">
              <div class="text-xs text-emerald-700">
                Ekuitas Saldo Awal ({{ state.mapped_accounts.opening_balance_equity?.code || '3900' }})
              </div>
              <div class="mt-1 text-base font-bold font-mono text-emerald-800">
                {{ formatRupiah(summary.openingEquityBalancing) }}
              </div>
              <div class="mt-0.5 text-[11px] text-emerald-700">
                Selisih otomatis penyeimbang
              </div>
            </div>
            <div class="rounded border border-slate-200 bg-slate-50 p-3">
              <div class="text-xs text-slate-500">Total Ekuitas (Aset - Kewajiban)</div>
              <div class="mt-1 text-base font-bold font-mono text-slate-900">
                {{ formatRupiah(summary.totalEquity) }}
              </div>
            </div>
          </div>

          <div class="flex flex-wrap items-center justify-between gap-3 border-t border-slate-200 pt-3">
            <div class="text-xs text-slate-600 space-x-4">
              <span>Total Debit: <strong class="font-mono text-slate-900">{{ formatRupiah(summary.totalDebit) }}</strong></span>
              <span>Total Kredit: <strong class="font-mono text-slate-900">{{ formatRupiah(summary.totalCredit) }}</strong></span>
            </div>
            <button
              type="button"
              class="rounded-md bg-emerald-600 px-5 py-2.5 text-sm font-semibold text-white hover:bg-emerald-700 disabled:cursor-not-allowed disabled:bg-slate-300"
              :disabled="!checks.allPassed || saving"
              @click="handlePostClick"
            >
              {{
                saving
                  ? 'Memposting...'
                  : isReplacing
                    ? 'Simpan Penggantian Saldo Awal (F9)'
                    : 'Posting Saldo Awal (F9)'
              }}
            </button>
          </div>
        </div>
      </div>
    </template>

    <!-- Modal Input Hutang Awal -->
    <BaseModal v-model="payableModalOpen" title="Input Hutang Awal" size="md">
      <form class="space-y-3" @submit.prevent="submitOpeningPayable">
        <div>
          <label class="mb-1 block text-xs font-semibold text-slate-700">Supplier</label>
          <select
            v-model="payableSupplierId"
            data-autofocus
            class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
            @change="onPayableSupplierOrDateChange"
          >
            <option value="">-- Pilih Supplier --</option>
            <option v-for="s in suppliers" :key="s.id" :value="s.id">
              {{ s.name }} (Tempo {{ s.payment_term_days }} hari)
            </option>
          </select>
        </div>
        <div>
          <label class="mb-1 block text-xs font-semibold text-slate-700">No. Faktur Supplier</label>
          <input
            v-model="payableInvoiceNo"
            type="text"
            placeholder="Contoh: INV-AWAL-001"
            class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
          />
        </div>
        <div class="grid grid-cols-2 gap-3">
          <div>
            <label class="mb-1 block text-xs font-semibold text-slate-700">Tanggal Faktur</label>
            <input
              v-model="payableDate"
              type="date"
              class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
              @change="onPayableSupplierOrDateChange"
            />
          </div>
          <div>
            <label class="mb-1 block text-xs font-semibold text-slate-700">Jatuh Tempo</label>
            <input
              v-model="payableDueDate"
              type="date"
              class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
            />
          </div>
        </div>
        <div>
          <label class="mb-1 block text-xs font-semibold text-slate-700">Total Hutang (Rp)</label>
          <input
            v-model.number="payableTotal"
            type="number"
            min="1"
            step="100"
            class="w-full rounded-md border border-slate-300 px-3 py-2 text-right font-mono text-sm focus:border-emerald-500 focus:outline-none"
          />
          <div class="mt-1 text-right text-[11px] font-semibold text-teal-700">
            {{ formatRupiah(Number(payableTotal) || 0) }}
          </div>
        </div>
        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50"
            @click="payableModalOpen = false"
          >
            Batal
          </button>
          <button
            type="submit"
            class="rounded-md bg-emerald-600 px-4 py-2 text-xs font-semibold text-white hover:bg-emerald-700 disabled:bg-slate-300"
            :disabled="savingPayable"
          >
            {{ savingPayable ? 'Menyimpan...' : 'Simpan Hutang Awal' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <!-- Modal Konfirmasi Inisialisasi Nilai Persediaan -->
    <BaseModal v-model="initInvModalOpen" title="Inisialisasi Nilai Persediaan" size="md">
      <div class="space-y-3 text-sm text-slate-700">
        <p>
          Proses ini akan mengisi nilai persediaan awal (<code class="text-xs">stok × harga beli</code>) untuk seluruh produk yang memiliki stok tetapi belum memiliki riwayat pergerakan stok.
        </p>
        <div class="rounded border border-amber-300 bg-amber-50 p-3 text-xs text-amber-900">
          <strong>Perhatian:</strong> Pastikan stok fisik awal semua barang sudah dihitung dan dimasukkan ke sistem sebelum menjalankan proses ini.
        </div>
        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50"
            @click="initInvModalOpen = false"
          >
            Batal
          </button>
          <button
            type="button"
            class="rounded-md bg-emerald-600 px-4 py-2 text-xs font-semibold text-white hover:bg-emerald-700 disabled:bg-slate-300"
            :disabled="initInvLoading"
            @click="confirmInitInventoryValues"
          >
            {{ initInvLoading ? 'Memproses...' : 'Ya, Inisialisasi Sekarang' }}
          </button>
        </div>
      </div>
    </BaseModal>

    <!-- Modal Ganti Saldo Awal (Alasan Wajib) -->
    <BaseModal v-model="replaceModalOpen" title="Konfirmasi Ganti Saldo Awal" size="md">
      <form class="space-y-3" @submit.prevent="confirmReplaceOpeningBalance">
        <p class="text-xs text-slate-600">
          Jurnal saldo awal sebelumnya akan dibalik dan digantikan dengan nilai saldo awal yang baru.
        </p>
        <div>
          <label class="mb-1 block text-xs font-semibold text-slate-700">Alasan Penggantian (Wajib)</label>
          <input
            v-model="replaceReason"
            data-autofocus
            type="text"
            placeholder="Contoh: Koreksi saldo kas dan hutang awal"
            class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
          />
        </div>
        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50"
            @click="replaceModalOpen = false"
          >
            Batal
          </button>
          <button
            type="submit"
            class="rounded-md bg-amber-600 px-4 py-2 text-xs font-semibold text-white hover:bg-amber-700 disabled:bg-slate-300"
            :disabled="saving || !replaceReason.trim()"
          >
            {{ saving ? 'Memproses...' : 'Balik & Posting Ulang' }}
          </button>
        </div>
      </form>
    </BaseModal>
  </div>
</template>
