<script setup lang="ts">
import { computed, nextTick, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import PaymentReceiptModal from '@/components/PaymentReceiptModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useOnlineStatus } from '@/composables/useOnlineStatus'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import type {
  PaymentMethod,
  PurchaseBalance,
  Supplier,
  SupplierPayment,
} from '@/types/logistics'

interface AllocationRow extends PurchaseBalance {
  payAmount: number
}

interface SelectableSupplier {
  id: string | null
  name: string
  phone: string
  payment_term_days: number
}

const route = useRoute()
const router = useRouter()
const { isOnline } = useOnlineStatus()
const { showToast } = useToast()

// Step wizard: 1 = Pilih Supplier, 2 = Alokasi Nota, 3 = Metode & Konfirmasi
const step = ref<1 | 2 | 3>(1)

// Step 1: Supplier
const suppliers = ref<Supplier[]>([])
const loadingSuppliers = ref(false)
const supplierQuery = ref('')
const selectedSupplierIndex = ref(0)
const selectedSupplier = ref<SelectableSupplier | null>(null)
const supplierSearchInput = ref<HTMLInputElement | null>(null)
const supplierRowRefs = ref<HTMLTableRowElement[]>([])

// Step 2: Unpaid purchases & alokasi
const unpaidRows = ref<AllocationRow[]>([])
const loadingUnpaid = ref(false)
const selectedNotaIndex = ref(0)
const targetPayAmount = ref<number>(0)
const targetAmountInput = ref<HTMLInputElement | null>(null)
const notaAmountRefs = ref<HTMLInputElement[]>([])
const notaRowRefs = ref<HTMLTableRowElement[]>([])

// Step 3: Detail pembayaran
const cashAccounts = ref<{ id: string; name: string; kind: string; code: string }[]>([])
const cashAccountId = ref('')
const paymentMethod = ref<PaymentMethod>('tunai')
const paidAt = ref(getMakassarToday())
const reference = ref('')
const note = ref('')
const clientRequestId = ref(crypto.randomUUID())
const saving = ref(false)
const cashAccountSelectRef = ref<HTMLSelectElement | null>(null)
const methodSelectRef = ref<HTMLSelectElement | null>(null)
const paidAtInputRef = ref<HTMLInputElement | null>(null)
const referenceInputRef = ref<HTMLInputElement | null>(null)
const noteInputRef = ref<HTMLInputElement | null>(null)

// Bukti pembayaran setelah simpan
const receiptModalOpen = ref(false)
const lastPayment = ref<SupplierPayment | null>(null)

function getMakassarToday(): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Makassar',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date())
}

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

function formatShortNota(id: string): string {
  return `#${id.slice(0, 8).toUpperCase()}`
}

const filteredSuppliers = computed<SelectableSupplier[]>(() => {
  const kw = supplierQuery.value.trim().toLowerCase()
  const list: SelectableSupplier[] = suppliers.value
    .filter((s) => {
      if (!s.is_active) return false
      if (!kw) return true
      return s.name.toLowerCase().includes(kw) || s.phone.toLowerCase().includes(kw)
    })
    .map((s) => ({
      id: s.id,
      name: s.name,
      phone: s.phone,
      payment_term_days: s.payment_term_days,
    }))

  const noSupplierMatch = !kw || 'tanpa supplier'.includes(kw)
  if (noSupplierMatch) {
    return [
      { id: null, name: 'Tanpa Supplier', phone: '-', payment_term_days: 0 },
      ...list,
    ]
  }
  return list
})

watch(filteredSuppliers, (list) => {
  if (list.length === 0) selectedSupplierIndex.value = -1
  else if (selectedSupplierIndex.value < 0 || selectedSupplierIndex.value >= list.length) {
    selectedSupplierIndex.value = 0
  }
})

watch(selectedSupplierIndex, async (idx) => {
  if (idx < 0) return
  await nextTick()
  supplierRowRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
})

watch(selectedNotaIndex, async (idx) => {
  if (idx < 0) return
  await nextTick()
  notaRowRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
})

const totalOutstanding = computed(() =>
  unpaidRows.value.reduce((sum, r) => sum + Number(r.outstanding || 0), 0)
)

const totalAllocated = computed(() =>
  unpaidRows.value.reduce((sum, r) => sum + Math.max(0, Number(r.payAmount || 0)), 0)
)

const unallocatedAmount = computed(() => {
  if (!targetPayAmount.value || targetPayAmount.value <= 0) return 0
  return Number((targetPayAmount.value - totalAllocated.value).toFixed(2))
})

const activeAllocations = computed(() =>
  unpaidRows.value.filter((r) => Number(r.payAmount || 0) > 0)
)

const allocationValidationError = computed<string>(() => {
  if (activeAllocations.value.length === 0) {
    return 'Masukkan jumlah bayar minimal pada 1 nota.'
  }
  for (const row of unpaidRows.value) {
    const amt = Number(row.payAmount || 0)
    if (Number.isNaN(amt) || amt < 0) {
      return `Jumlah bayar nota ${formatShortNota(row.purchase_id)} tidak boleh negatif.`
    }
    if (amt > row.outstanding) {
      return `Pembayaran nota ${formatShortNota(row.purchase_id)} melebihi sisa hutang (${formatCurrency(row.outstanding)}).`
    }
  }
  if (targetPayAmount.value > 0 && Math.abs(totalAllocated.value - targetPayAmount.value) > 0.01) {
    return `Jumlah teralokasi (${formatCurrency(totalAllocated.value)}) belum sesuai dengan jumlah bayar (${formatCurrency(targetPayAmount.value)}).`
  }
  return ''
})

const canProceedToStep3 = computed(
  () => isOnline.value && unpaidRows.value.length > 0 && allocationValidationError.value === ''
)

function setSupplierRowRef(el: unknown, index: number) {
  if (el instanceof HTMLTableRowElement) supplierRowRefs.value[index] = el
}

function setNotaRowRef(el: unknown, index: number) {
  if (el instanceof HTMLTableRowElement) notaRowRefs.value[index] = el
}

function setNotaAmountRef(el: unknown, index: number) {
  if (el instanceof HTMLInputElement) notaAmountRefs.value[index] = el
}

async function fetchSuppliers() {
  loadingSuppliers.value = true
  try {
    const { data, error } = await supabase
      .from('suppliers')
      .select('id, name, phone, address, payment_term_days, is_active, created_at')
      .eq('is_active', true)
      .order('name', { ascending: true })

    if (error) {
      showToast('Gagal memuat daftar supplier.', 'error')
      return
    }
    suppliers.value = data ?? []
  } catch {
    showToast('Gagal terhubung ke server saat memuat supplier.', 'error')
  } finally {
    loadingSuppliers.value = false
  }
}

async function selectSupplierAndLoad(sup: SelectableSupplier, preselectPurchaseId?: string) {
  selectedSupplier.value = sup
  step.value = 2
  loadingUnpaid.value = true
  targetPayAmount.value = 0
  unpaidRows.value = []
  clientRequestId.value = crypto.randomUUID()

  try {
    let query = supabase
      .from('purchase_balances')
      .select(
        'purchase_id, owner_id, supplier_id, supplier_name, date, due_date, supplier_invoice_no, note, total, paid, outstanding, status, created_at'
      )
      .gt('outstanding', 0)

    if (sup.id === null) {
      query = query.is('supplier_id', null)
    } else {
      query = query.eq('supplier_id', sup.id)
    }

    const { data, error } = await query
      .order('due_date', { ascending: true })
      .order('created_at', { ascending: true })

    if (error) {
      showToast('Gagal memuat daftar hutang supplier.', 'error')
      return
    }

    unpaidRows.value = (data ?? []).map((row) => ({
      ...(row as PurchaseBalance),
      total: Number(row.total),
      paid: Number(row.paid),
      outstanding: Number(row.outstanding),
      payAmount:
        preselectPurchaseId && row.purchase_id === preselectPurchaseId ? Number(row.outstanding) : 0,
    }))

    if (preselectPurchaseId) {
      const idx = unpaidRows.value.findIndex((r) => r.purchase_id === preselectPurchaseId)
      selectedNotaIndex.value = idx >= 0 ? idx : 0
    } else {
      selectedNotaIndex.value = unpaidRows.value.length > 0 ? 0 : -1
    }

    await nextTick()
    targetAmountInput.value?.focus()
  } catch {
    showToast('Gagal terhubung ke server saat memuat hutang.', 'error')
  } finally {
    loadingUnpaid.value = false
  }
}

function payFullRow(row: AllocationRow) {
  row.payAmount = row.outstanding
}

function allocateAutoFromOldest() {
  const totalToAllocate = Number(targetPayAmount.value || 0)
  if (totalToAllocate <= 0) {
    showToast('Masukkan jumlah bayar lebih dari 0 terlebih dahulu.', 'error')
    targetAmountInput.value?.focus()
    return
  }

  let remaining = totalToAllocate
  for (const row of unpaidRows.value) {
    if (remaining <= 0) {
      row.payAmount = 0
      continue
    }
    const alloc = Math.min(remaining, row.outstanding)
    row.payAmount = Number(alloc.toFixed(2))
    remaining = Number((remaining - alloc).toFixed(2))
  }

  if (remaining > 0) {
    showToast(
      `Jumlah bayar melebihi total sisa hutang. Sisa ${formatCurrency(remaining)} tidak teralokasi.`,
      'error'
    )
  } else {
    showToast('Pembayaran berhasil dialokasikan dari nota jatuh tempo terlama.', 'success')
  }
}

function goToStep3() {
  if (!isOnline.value) {
    showToast('Koneksi internet terputus. Pembayaran hutang hanya bisa dilakukan saat online.', 'error')
    return
  }
  if (allocationValidationError.value) {
    showToast(allocationValidationError.value, 'error')
    return
  }
  step.value = 3
  nextTick(() => {
    methodSelectRef.value?.focus()
  })
}

async function submitPayment() {
  if (saving.value) return
  if (!isOnline.value) {
    showToast('Koneksi internet terputus. Pembayaran hutang hanya bisa dilakukan saat online.', 'error')
    return
  }
  if (!selectedSupplier.value) {
    showToast('Supplier belum dipilih.', 'error')
    return
  }
  if (allocationValidationError.value) {
    showToast(allocationValidationError.value, 'error')
    return
  }

  saving.value = true
  try {
    const allocationsPayload = activeAllocations.value.map((r) => ({
      purchase_id: r.purchase_id,
      amount: Number(r.payAmount),
    }))

    const { data, error } = await supabase.rpc('pay_supplier', {
      p_client_request_id: clientRequestId.value,
      p_supplier_id: selectedSupplier.value.id,
      p_paid_at: paidAt.value || getMakassarToday(),
      p_method: paymentMethod.value,
      p_reference: reference.value.trim(),
      p_note: note.value.trim(),
      p_allocations: allocationsPayload,
      p_cash_account_id: cashAccountId.value || null,
    })

    if (error) {
      showToast(error.message || 'Gagal menyimpan pembayaran hutang.', 'error')
      return
    }

    const res = data as {
      payment_id: string
      number: string
      total_amount: number
      paid_at: string
      method: PaymentMethod
      status: 'active' | 'void'
      duplicate?: boolean
    }

    showToast(
      res.duplicate
        ? `Pembayaran ${res.number} sudah tercatat sebelumnya.`
        : `Pembayaran ${res.number} berhasil disimpan.`,
      'success'
    )

    lastPayment.value = {
      id: res.payment_id,
      number: res.number,
      supplier_id: selectedSupplier.value.id,
      paid_at: res.paid_at,
      method: res.method,
      total_amount: Number(res.total_amount),
      reference: reference.value.trim(),
      note: note.value.trim(),
      status: res.status,
      void_reason: '',
      voided_at: null,
      client_request_id: clientRequestId.value,
      created_at: new Date().toISOString(),
      suppliers: { name: selectedSupplier.value.name },
      supplier_payment_allocations: activeAllocations.value.map((r) => ({
        id: r.purchase_id,
        payment_id: res.payment_id,
        purchase_id: r.purchase_id,
        amount: Number(r.payAmount),
        purchases: {
          id: r.purchase_id,
          date: r.date,
          due_date: r.due_date,
          supplier_invoice_no: r.supplier_invoice_no,
          total: r.total,
        },
      })),
    }

    // Reset state untuk transaksi berikutnya setelah sukses
    reference.value = ''
    note.value = ''
    targetPayAmount.value = 0
    clientRequestId.value = crypto.randomUUID()
    receiptModalOpen.value = true
    await selectSupplierAndLoad(selectedSupplier.value)
  } catch {
    // Jika gagal, isian & clientRequestId tetap dipertahankan agar aman diulang
    showToast('Gagal terhubung ke server. Isian tetap tersimpan, silakan coba lagi.', 'error')
  } finally {
    saving.value = false
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Cari',
      handler: () => {
        if (receiptModalOpen.value) return
        if (step.value === 1) {
          supplierSearchInput.value?.focus()
          supplierSearchInput.value?.select()
        } else if (step.value === 2) {
          targetAmountInput.value?.focus()
          targetAmountInput.value?.select()
        }
      },
    },
    {
      key: 'F2',
      label: 'Lanjut / Simpan',
      allowInInput: true,
      handler: () => {
        if (receiptModalOpen.value) return
        if (step.value === 2 && canProceedToStep3.value) goToStep3()
        else if (step.value === 3) void submitPayment()
      },
    },
    {
      key: 'ArrowUp',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (receiptModalOpen.value) return
        if (step.value === 1 && selectedSupplierIndex.value > 0) {
          selectedSupplierIndex.value--
        } else if (step.value === 2 && selectedNotaIndex.value > 0) {
          selectedNotaIndex.value--
        }
      },
    },
    {
      key: 'ArrowDown',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (receiptModalOpen.value) return
        if (step.value === 1 && selectedSupplierIndex.value < filteredSuppliers.value.length - 1) {
          selectedSupplierIndex.value++
        } else if (step.value === 2 && selectedNotaIndex.value < unpaidRows.value.length - 1) {
          selectedNotaIndex.value++
        }
      },
    },
    {
      key: 'Enter',
      label: 'Pilih / Konfirmasi',
      handler: () => {
        if (receiptModalOpen.value) return
        if (step.value === 1) {
          const sup = filteredSuppliers.value[selectedSupplierIndex.value]
          if (sup) void selectSupplierAndLoad(sup)
        } else if (step.value === 3) {
          void submitPayment()
        }
      },
    },
    {
      key: 'Escape',
      label: 'Kembali',
      allowInInput: true,
      handler: () => {
        if (receiptModalOpen.value) {
          receiptModalOpen.value = false
          return
        }
        if (step.value === 3) {
          step.value = 2
          nextTick(() => targetAmountInput.value?.focus())
        } else if (step.value === 2) {
          step.value = 1
          nextTick(() => supplierSearchInput.value?.focus())
        } else {
          void router.push('/hutang')
        }
      },
    },
  ],
  [
    { keys: 'F4', label: 'Cari / Jumlah Bayar' },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: 'Enter', label: 'Pilih / Simpan' },
    { keys: 'F2', label: 'Lanjut / Simpan' },
    { keys: 'Esc', label: 'Kembali' },
  ]
)

async function fetchCashAccounts() {
  const { data } = await supabase
    .from('cash_accounts')
    .select('id, name, kind, accounts(code)')
    .eq('is_active', true)
    .order('name', { ascending: true })

  const mapped = (data ?? []).map((row) => {
    const acc = Array.isArray(row.accounts) ? row.accounts[0] : row.accounts
    return {
      id: String(row.id),
      name: String(row.name),
      kind: String(row.kind),
      code: String(acc?.code ?? ''),
    }
  })
  cashAccounts.value = mapped
  const defaultCash =
    mapped.find((c) => c.code === '1111') ??
    mapped.find((c) => c.kind === 'kas') ??
    mapped[0]
  if (defaultCash && !cashAccountId.value) {
    cashAccountId.value = defaultCash.id
  }
}

onMounted(async () => {
  await Promise.all([fetchSuppliers(), fetchCashAccounts()])
  const qSupplierId = typeof route.query.supplier_id === 'string' ? route.query.supplier_id : ''
  const qPurchaseId = typeof route.query.purchase_id === 'string' ? route.query.purchase_id : ''
  if (qSupplierId === 'none') {
    await selectSupplierAndLoad(
      { id: null, name: 'Tanpa Supplier', phone: '-', payment_term_days: 0 },
      qPurchaseId || undefined
    )
    return
  }
  if (qSupplierId) {
    const found = suppliers.value.find((s) => s.id === qSupplierId)
    if (found) {
      await selectSupplierAndLoad(found, qPurchaseId || undefined)
      return
    }
  }
  await nextTick()
  supplierSearchInput.value?.focus()
})
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Bayar Hutang Supplier</h2>
        <p class="text-xs text-slate-600">
          Pembayaran hutang supplier hanya tersedia saat online dan tercatat atomik ke nota terkait.
        </p>
      </div>

      <div class="flex items-center gap-2 text-xs font-semibold">
        <span
          class="rounded-full px-3 py-1"
          :class="step === 1 ? 'bg-teal-600 text-white' : 'bg-slate-200 text-slate-700'"
        >
          1. Supplier
        </span>
        <span
          class="rounded-full px-3 py-1"
          :class="step === 2 ? 'bg-teal-600 text-white' : 'bg-slate-200 text-slate-700'"
        >
          2. Alokasi Nota
        </span>
        <span
          class="rounded-full px-3 py-1"
          :class="step === 3 ? 'bg-teal-600 text-white' : 'bg-slate-200 text-slate-700'"
        >
          3. Konfirmasi
        </span>
      </div>
    </div>

    <div
      v-if="!isOnline"
      role="alert"
      class="rounded-lg border border-red-300 bg-red-50 px-4 py-3 text-sm font-medium text-red-800"
    >
      Koneksi internet sedang terputus (Offline). Pembayaran hutang supplier hanya dapat dilakukan saat online dan tidak dimasukkan ke antrean offline.
    </div>

    <!-- LANGKAH 1: PILIH SUPPLIER -->
    <div v-if="step === 1" class="space-y-3 rounded-lg border border-slate-200 bg-white p-5 shadow-sm">
      <div>
        <label for="bayar-cari-supplier" class="block text-sm font-medium text-slate-700">
          Langkah 1 — Pilih Supplier (F4 untuk cari, ↑/↓ pilih, Enter lanjut)
        </label>
        <input
          id="bayar-cari-supplier"
          ref="supplierSearchInput"
          v-model="supplierQuery"
          type="text"
          placeholder="Ketik nama atau nomor telepon supplier..."
          class="mt-1.5 w-full max-w-md rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          @keydown.enter.prevent="
            filteredSuppliers[selectedSupplierIndex] &&
              selectSupplierAndLoad(filteredSuppliers[selectedSupplierIndex])
          "
        />
      </div>

      <div class="max-h-96 overflow-auto rounded-md border border-slate-200">
        <table class="min-w-full divide-y divide-slate-200 text-sm">
          <thead class="bg-slate-100 text-xs font-semibold uppercase text-slate-700">
            <tr>
              <th class="px-4 py-2.5 text-left">Nama Supplier</th>
              <th class="px-4 py-2.5 text-left">Telepon</th>
              <th class="px-4 py-2.5 text-right">Tempo</th>
              <th class="w-32 px-4 py-2.5 text-right">Aksi</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-if="loadingSuppliers">
              <td colspan="4" class="px-4 py-8 text-center text-xs text-slate-500">
                Memuat daftar supplier...
              </td>
            </tr>
            <tr v-else-if="filteredSuppliers.length === 0">
              <td colspan="4" class="px-4 py-8 text-center text-xs text-slate-500">
                Tidak ada supplier yang cocok.
              </td>
            </tr>
            <tr
              v-for="(sup, idx) in filteredSuppliers"
              v-else
              :key="sup.id ?? 'none'"
              :ref="(el) => setSupplierRowRef(el, idx)"
              class="cursor-pointer transition-colors"
              :class="
                idx === selectedSupplierIndex
                  ? 'bg-teal-50 ring-1 ring-inset ring-teal-500'
                  : 'hover:bg-slate-50'
              "
              @click="selectedSupplierIndex = idx"
              @dblclick="selectSupplierAndLoad(sup)"
            >
              <td class="px-4 py-2.5 font-medium text-slate-900">{{ sup.name }}</td>
              <td class="px-4 py-2.5 font-mono text-xs text-slate-600">{{ sup.phone || '-' }}</td>
              <td class="px-4 py-2.5 text-right text-xs text-slate-600">
                {{ sup.payment_term_days > 0 ? `${sup.payment_term_days} hari` : 'Tunai' }}
              </td>
              <td class="px-4 py-2.5 text-right">
                <button
                  type="button"
                  class="rounded bg-teal-600 px-3 py-1 text-xs font-semibold text-white hover:bg-teal-700"
                  @click.stop="selectSupplierAndLoad(sup)"
                >
                  Pilih
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <!-- LANGKAH 2: ALOKASI NOTA -->
    <div
      v-else-if="step === 2 && selectedSupplier"
      class="space-y-4 rounded-lg border border-slate-200 bg-white p-5 shadow-sm"
    >
      <div class="flex flex-wrap items-center justify-between gap-3 border-b border-slate-200 pb-3">
        <div>
          <p class="text-xs text-slate-500">Supplier Dipilih</p>
          <h3 class="text-lg font-bold text-slate-900">{{ selectedSupplier.name }}</h3>
          <p class="text-xs text-slate-600">
            Total Sisa Hutang: <strong>{{ formatCurrency(totalOutstanding) }}</strong>
          </p>
        </div>

        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
          @click="step = 1"
        >
          ← Ganti Supplier (Esc)
        </button>
      </div>

      <!-- Alokasi otomatis -->
      <div class="flex flex-wrap items-end gap-3 rounded-md bg-slate-50 p-3">
        <div class="w-56">
          <label for="jumlah-bayar-target" class="block text-xs font-medium text-slate-700">
            Jumlah Bayar (Opsional, untuk alokasi otomatis)
          </label>
          <input
            id="jumlah-bayar-target"
            ref="targetAmountInput"
            v-model.number="targetPayAmount"
            type="number"
            min="0"
            step="1"
            placeholder="0"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-1.5 text-right text-sm font-bold text-slate-900"
            @keydown.enter.prevent="allocateAutoFromOldest"
          />
          <div class="mt-1 text-right text-[11px] font-semibold text-teal-700">
            {{ formatCurrency(Number(targetPayAmount) || 0) }}
          </div>
        </div>

        <button
          type="button"
          class="rounded-md bg-teal-600 px-3.5 py-2 text-xs font-semibold text-white hover:bg-teal-700"
          @click="allocateAutoFromOldest"
        >
          Alokasikan otomatis dari terlama
        </button>

        <div class="ml-auto flex flex-wrap gap-4 text-xs">
          <div>
            <span class="text-slate-500">Total Teralokasi:</span>
            <p class="text-sm font-bold text-slate-900">{{ formatCurrency(totalAllocated) }}</p>
          </div>
          <div v-if="targetPayAmount > 0">
            <span class="text-slate-500">Sisa Belum Teralokasi:</span>
            <p
              class="text-sm font-bold"
              :class="Math.abs(unallocatedAmount) < 0.01 ? 'text-emerald-700' : 'text-red-700'"
            >
              {{ formatCurrency(unallocatedAmount) }}
            </p>
          </div>
        </div>
      </div>

      <div class="overflow-x-auto rounded-md border border-slate-200">
        <table class="min-w-full divide-y divide-slate-200 text-sm">
          <thead class="bg-slate-100 text-xs font-semibold uppercase text-slate-700">
            <tr>
              <th class="px-3 py-2 text-left">Tgl Terima</th>
              <th class="px-3 py-2 text-left">Jatuh Tempo</th>
              <th class="px-3 py-2 text-left">No. Nota / Faktur</th>
              <th class="px-3 py-2 text-right">Total</th>
              <th class="px-3 py-2 text-right">Sisa Hutang</th>
              <th class="w-44 px-3 py-2 text-right">Jumlah Bayar</th>
              <th class="w-32 px-3 py-2 text-right">Aksi</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-if="loadingUnpaid">
              <td colspan="7" class="px-4 py-8 text-center text-xs text-slate-500">
                Memuat nota yang belum lunas...
              </td>
            </tr>
            <tr v-else-if="unpaidRows.length === 0">
              <td colspan="7" class="px-4 py-8 text-center text-xs text-slate-500">
                Supplier ini tidak memiliki nota hutang yang belum lunas.
              </td>
            </tr>
            <tr
              v-for="(row, idx) in unpaidRows"
              v-else
              :key="row.purchase_id"
              :ref="(el) => setNotaRowRef(el, idx)"
              :class="
                idx === selectedNotaIndex
                  ? 'bg-teal-50/70 ring-1 ring-inset ring-teal-500'
                  : 'hover:bg-slate-50'
              "
              @click="selectedNotaIndex = idx"
            >
              <td class="px-3 py-2 text-xs text-slate-700">{{ row.date }}</td>
              <td
                class="px-3 py-2 text-xs font-medium"
                :class="row.status === 'lewat_tempo' ? 'font-bold text-red-700' : 'text-slate-700'"
              >
                {{ row.due_date }}
              </td>
              <td class="px-3 py-2">
                <div class="font-mono text-xs font-semibold text-slate-900">
                  {{ formatShortNota(row.purchase_id) }}
                </div>
                <div v-if="row.supplier_invoice_no" class="font-mono text-[11px] text-slate-500">
                  Faktur: {{ row.supplier_invoice_no }}
                </div>
              </td>
              <td class="px-3 py-2 text-right text-xs tabular-nums text-slate-600">
                {{ formatCurrency(row.total) }}
              </td>
              <td class="px-3 py-2 text-right font-semibold tabular-nums text-slate-900">
                {{ formatCurrency(row.outstanding) }}
              </td>
              <td class="px-3 py-2">
                <input
                  :ref="(el) => setNotaAmountRef(el, idx)"
                  v-model.number="row.payAmount"
                  type="number"
                  min="0"
                  :max="row.outstanding"
                  step="1"
                  class="w-full rounded border border-slate-300 px-2.5 py-1 text-right text-sm font-semibold text-slate-900"
                  @focus="selectedNotaIndex = idx"
                />
              </td>
              <td class="px-3 py-2 text-right">
                <button
                  type="button"
                  class="rounded border border-teal-200 bg-teal-50 px-2.5 py-1 text-xs font-medium text-teal-800 hover:bg-teal-100"
                  @click.stop="payFullRow(row)"
                >
                  Lunasi baris ini
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <div class="flex flex-wrap items-center justify-between gap-3 pt-1">
        <p v-if="allocationValidationError" class="text-xs font-medium text-amber-700">
          {{ allocationValidationError }}
        </p>
        <p v-else class="text-xs font-medium text-emerald-700">
          Siap dibayar: {{ activeAllocations.length }} nota · Total {{ formatCurrency(totalAllocated) }}
        </p>

        <button
          type="button"
          :disabled="!canProceedToStep3"
          class="rounded-md bg-teal-600 px-5 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:cursor-not-allowed disabled:opacity-50"
          @click="goToStep3"
        >
          Lanjut Konfirmasi (F2)
        </button>
      </div>
    </div>

    <!-- LANGKAH 3: METODE & KONFIRMASI -->
    <div
      v-else-if="step === 3 && selectedSupplier"
      class="space-y-4 rounded-lg border border-slate-200 bg-white p-5 shadow-sm"
    >
      <div class="flex items-center justify-between border-b border-slate-200 pb-3">
        <div>
          <h3 class="text-lg font-bold text-slate-900">Konfirmasi Pembayaran</h3>
          <p class="text-xs text-slate-600">
            Supplier: <strong>{{ selectedSupplier.name }}</strong>
          </p>
        </div>
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
          @click="step = 2"
        >
          ← Ubah Alokasi (Esc)
        </button>
      </div>

      <div class="grid grid-cols-1 gap-3 sm:grid-cols-5">
        <div>
          <label for="bayar-kas-akun" class="block text-xs font-medium text-slate-700">
            Dibayar Dari <span class="text-red-600">*</span>
          </label>
          <select
            id="bayar-kas-akun"
            ref="cashAccountSelectRef"
            v-model="cashAccountId"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="methodSelectRef?.focus()"
          >
            <option v-for="ca in cashAccounts" :key="ca.id" :value="ca.id">
              {{ ca.code ? `${ca.code} - ` : '' }}{{ ca.name }}
            </option>
          </select>
        </div>

        <div>
          <label for="bayar-metode" class="block text-xs font-medium text-slate-700">
            Metode Pembayaran
          </label>
          <select
            id="bayar-metode"
            ref="methodSelectRef"
            v-model="paymentMethod"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="paidAtInputRef?.focus()"
          >
            <option value="tunai">Tunai</option>
            <option value="transfer">Transfer</option>
            <option value="lainnya">Lainnya</option>
          </select>
        </div>

        <div>
          <label for="bayar-tanggal" class="block text-xs font-medium text-slate-700">
            Tanggal Bayar
          </label>
          <input
            id="bayar-tanggal"
            ref="paidAtInputRef"
            v-model="paidAt"
            type="date"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="referenceInputRef?.focus()"
          />
        </div>

        <div>
          <label for="bayar-referensi" class="block text-xs font-medium text-slate-700">
            No. Referensi / Transfer
          </label>
          <input
            id="bayar-referensi"
            ref="referenceInputRef"
            v-model="reference"
            type="text"
            placeholder="Opsional"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="noteInputRef?.focus()"
          />
        </div>

        <div>
          <label for="bayar-catatan" class="block text-xs font-medium text-slate-700">
            Catatan
          </label>
          <input
            id="bayar-catatan"
            ref="noteInputRef"
            v-model="note"
            type="text"
            placeholder="Opsional"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="submitPayment"
          />
        </div>
      </div>

      <div class="rounded-md border border-slate-200 bg-slate-50 p-4">
        <div class="mb-2 flex items-center justify-between">
          <span class="text-xs font-semibold uppercase text-slate-600">
            Ringkasan Nota Terpengaruh ({{ activeAllocations.length }} nota)
          </span>
          <span class="text-base font-bold text-teal-800">
            Total Bayar: {{ formatCurrency(totalAllocated) }}
          </span>
        </div>

        <ul class="divide-y divide-slate-200 text-xs">
          <li
            v-for="row in activeAllocations"
            :key="row.purchase_id"
            class="flex items-center justify-between py-1.5"
          >
            <span>
              <strong class="font-mono">{{ formatShortNota(row.purchase_id) }}</strong>
              <span v-if="row.supplier_invoice_no" class="ml-1 text-slate-500">
                ({{ row.supplier_invoice_no }})
              </span>
              · Jatuh tempo {{ row.due_date }}
            </span>
            <span class="tabular-nums">
              Dibayar <strong>{{ formatCurrency(row.payAmount) }}</strong> · Sisa sesudah:
              <strong>{{ formatCurrency(row.outstanding - row.payAmount) }}</strong>
            </span>
          </li>
        </ul>
      </div>

      <div class="flex justify-end gap-2">
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
          @click="step = 2"
        >
          Kembali (Esc)
        </button>
        <button
          type="button"
          :disabled="saving || !isOnline || allocationValidationError !== ''"
          class="rounded-md bg-teal-600 px-5 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:cursor-not-allowed disabled:opacity-50"
          @click="submitPayment"
        >
          {{ saving ? 'Menyimpan...' : 'Simpan Pembayaran (Enter / F2)' }}
        </button>
      </div>
    </div>

    <PaymentReceiptModal v-model="receiptModalOpen" :payment="lastPayment" />
  </div>
</template>

