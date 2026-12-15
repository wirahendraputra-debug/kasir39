<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import DataList from '@/components/DataList.vue'
import FilterSheet from '@/components/FilterSheet.vue'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import type { PayableStatus, PurchaseBalance, Supplier } from '@/types/logistics'

type PayableCardRow = PurchaseBalance & { id: string }

const PAGE_SIZE = 20

const { showToast } = useToast()

const rows = ref<PayableCardRow[]>([])
const suppliers = ref<Supplier[]>([])
const loading = ref(false)
const loadingMore = ref(false)
const hasMore = ref(false)
const page = ref(1)

const statusFilter = ref<'all' | 'unpaid' | PayableStatus>('unpaid')
const supplierFilter = ref<string>('all')
const totalOutstanding = ref(0)
const overdueOutstanding = ref(0)

const detailOpen = ref(false)
const selectedNota = ref<PayableCardRow | null>(null)

const activeFilterCount = computed(() => {
  let c = 0
  if (statusFilter.value !== 'unpaid') c += 1
  if (supplierFilter.value !== 'all') c += 1
  return c
})

function formatRupiah(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

function statusBadge(status: PayableStatus): { label: string; cls: string } {
  if (status === 'lunas') return { label: 'Lunas', cls: 'bg-emerald-100 text-emerald-800' }
  if (status === 'lewat_tempo') return { label: 'Lewat Tempo', cls: 'bg-red-100 text-red-700' }
  if (status === 'sebagian') return { label: 'Sebagian', cls: 'bg-amber-100 text-amber-800' }
  return { label: 'Belum Bayar', cls: 'bg-slate-200 text-slate-800' }
}

async function fetchSummaryAndSuppliers() {
  const [{ data: sumData }, { data: supData }] = await Promise.all([
    supabase.rpc('get_payable_summary'),
    supabase
      .from('suppliers')
      .select('id, name, phone, address, payment_term_days, is_active, created_at')
      .order('name', { ascending: true }),
  ])
  if (sumData) {
    totalOutstanding.value = Number((sumData as { total_outstanding?: number }).total_outstanding ?? 0)
    overdueOutstanding.value = Number((sumData as { overdue_outstanding?: number }).overdue_outstanding ?? 0)
  }
  suppliers.value = (supData ?? []) as Supplier[]
}

async function fetchPayables(append = false) {
  if (append) loadingMore.value = true
  else loading.value = true

  try {
    const from = (page.value - 1) * PAGE_SIZE
    const to = from + PAGE_SIZE - 1

    let query = supabase
      .from('purchase_balances')
      .select('*', { count: 'exact' })
      .order('due_date', { ascending: true })
      .range(from, to)

    if (statusFilter.value === 'unpaid') {
      query = query.in('status', ['belum_bayar', 'sebagian', 'lewat_tempo'])
    } else if (statusFilter.value !== 'all') {
      query = query.eq('status', statusFilter.value)
    }

    if (supplierFilter.value !== 'all') {
      query = query.eq('supplier_id', supplierFilter.value)
    }

    const { data, count, error } = await query
    if (error) {
      showToast('Gagal memuat daftar hutang.', 'error')
      return
    }

    const mapped: PayableCardRow[] = (data ?? []).map((r) => ({
      ...(r as PurchaseBalance),
      id: String(r.purchase_id),
      total: Number(r.total),
      paid: Number(r.paid),
      outstanding: Number(r.outstanding),
    }))

    rows.value = append ? [...rows.value, ...mapped] : mapped
    hasMore.value = rows.value.length < Number(count ?? 0)
  } finally {
    loading.value = false
    loadingMore.value = false
  }
}

function loadMore() {
  if (loadingMore.value || !hasMore.value) return
  page.value += 1
  void fetchPayables(true)
}

function openDetail(row: PayableCardRow) {
  selectedNota.value = row
  detailOpen.value = true
}

watch([statusFilter, supplierFilter], () => {
  page.value = 1
  void fetchPayables(false)
})

onMounted(async () => {
  await Promise.all([fetchSummaryAndSuppliers(), fetchPayables(false)])
})
</script>

<template>
  <div class="space-y-3">
    <!-- Ringkasan -->
    <div class="grid grid-cols-2 gap-2.5">
      <div class="rounded-xl border border-slate-200 bg-white p-3">
        <div class="text-[11px] text-slate-500">Total Sisa Hutang</div>
        <div class="mt-0.5 text-base font-bold text-slate-900 tabular-nums">
          {{ formatRupiah(totalOutstanding) }}
        </div>
      </div>
      <div class="rounded-xl border border-red-200 bg-red-50 p-3">
        <div class="text-[11px] text-red-700">Lewat Jatuh Tempo</div>
        <div class="mt-0.5 text-base font-bold text-red-800 tabular-nums">
          {{ formatRupiah(overdueOutstanding) }}
        </div>
      </div>
    </div>

    <!-- Filter -->
    <div class="flex items-center justify-between">
      <span class="text-xs font-medium text-slate-600">Urut jatuh tempo terdekat</span>
      <FilterSheet title="Filter Hutang" :active-count="activeFilterCount">
        <div class="space-y-3">
          <div>
            <label class="mb-1 block text-xs font-semibold text-slate-700">Status Hutang</label>
            <select
              v-model="statusFilter"
              class="min-h-[44px] w-full rounded-xl border border-slate-300 bg-white px-3 text-base"
            >
              <option value="unpaid">Belum Lunas</option>
              <option value="all">Semua Status</option>
              <option value="belum_bayar">Belum Bayar</option>
              <option value="sebagian">Sebagian</option>
              <option value="lewat_tempo">Lewat Tempo</option>
              <option value="lunas">Lunas</option>
            </select>
          </div>
          <div>
            <label class="mb-1 block text-xs font-semibold text-slate-700">Supplier</label>
            <select
              v-model="supplierFilter"
              class="min-h-[44px] w-full rounded-xl border border-slate-300 bg-white px-3 text-base"
            >
              <option value="all">Semua Supplier</option>
              <option v-for="s in suppliers" :key="s.id" :value="s.id">{{ s.name }}</option>
            </select>
          </div>
        </div>
      </FilterSheet>
    </div>

    <DataList
      :rows="rows"
      :loading="loading"
      :loading-more="loadingMore"
      :has-more="hasMore"
      empty-message="Tidak ada nota hutang."
      @row-click="openDetail"
      @load-more="loadMore"
    >
      <template #title="{ row }">
        <div class="text-sm font-bold text-slate-900">{{ row.supplier_name || 'Tanpa Supplier' }}</div>
        <div class="font-mono text-[11px] text-slate-500">
          {{ row.supplier_invoice_no || `#${row.purchase_id.slice(0, 8).toUpperCase()}` }}
        </div>
      </template>

      <template #status="{ row }">
        <span
          class="inline-flex rounded-full px-2.5 py-0.5 text-[11px] font-semibold"
          :class="statusBadge(row.status).cls"
        >
          {{ statusBadge(row.status).label }}
        </span>
      </template>

      <template #info="{ row }">
        <div class="flex items-center justify-between">
          <span>Jatuh tempo: {{ row.due_date }}</span>
          <span class="font-bold text-slate-900">Sisa: {{ formatRupiah(row.outstanding) }}</span>
        </div>
      </template>
    </DataList>

    <BaseModal v-model="detailOpen" title="Detail Nota Hutang">
      <div v-if="selectedNota" class="space-y-3 text-xs">
        <div class="grid grid-cols-2 gap-3 rounded-xl bg-slate-50 p-3">
          <div>
            <div class="text-slate-500">Supplier</div>
            <div class="font-bold text-slate-900">{{ selectedNota.supplier_name || 'Tanpa Supplier' }}</div>
          </div>
          <div>
            <div class="text-slate-500">No. Faktur</div>
            <div class="font-mono font-semibold text-slate-900">
              {{ selectedNota.supplier_invoice_no || '-' }}
            </div>
          </div>
          <div>
            <div class="text-slate-500">Tanggal Terima</div>
            <div class="font-semibold text-slate-900">{{ selectedNota.date }}</div>
          </div>
          <div>
            <div class="text-slate-500">Jatuh Tempo</div>
            <div class="font-semibold text-slate-900">{{ selectedNota.due_date }}</div>
          </div>
          <div>
            <div class="text-slate-500">Total Nota</div>
            <div class="font-semibold text-slate-900">{{ formatRupiah(selectedNota.total) }}</div>
          </div>
          <div>
            <div class="text-slate-500">Terbayar</div>
            <div class="font-semibold text-emerald-700">{{ formatRupiah(selectedNota.paid) }}</div>
          </div>
          <div class="col-span-2 border-t border-slate-200 pt-2">
            <div class="text-slate-500">Sisa Hutang</div>
            <div class="text-lg font-extrabold text-slate-900">
              {{ formatRupiah(selectedNota.outstanding) }}
            </div>
          </div>
        </div>
        <p class="text-[11px] text-slate-500">
          Pembayaran hutang dilakukan melalui PC kasir / desktop.
        </p>
      </div>
    </BaseModal>
  </div>
</template>

