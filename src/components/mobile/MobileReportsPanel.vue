<script setup lang="ts">
import { onMounted, ref, watch } from 'vue'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { fetchAllPages } from '@/utils/supabasePagination'

interface TopProductRow {
  productId: string
  name: string
  qty: number
  omzet: number
}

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
const mode = ref<'harian' | 'bulanan'>('harian')
const selectedDate = ref(today)
const selectedMonth = ref(today.slice(0, 7))
const loading = ref(false)
const txCount = ref(0)
const totalOmzet = ref(0)
const topProducts = ref<TopProductRow[]>([])

function formatRupiah(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

async function fetchReport() {
  loading.value = true
  try {
    let fromDate = selectedDate.value
    let toDate = selectedDate.value

    if (mode.value === 'bulanan') {
      const [y, m] = selectedMonth.value.split('-').map(Number)
      const lastDay = new Date(y, m || 1, 0).getDate()
      fromDate = `${selectedMonth.value}-01`
      toDate = `${selectedMonth.value}-${String(lastDay).padStart(2, '0')}`
    }

    const rows = await fetchAllPages<{
      id: string
      total: number
      sale_items: Array<{
        product_id: string
        qty: number
        price: number
        products?: { name: string } | Array<{ name: string }> | null
      }>
    }>((from, to) =>
      supabase
        .from('sales')
        .select('id, total, sale_items(product_id, qty, price, products(name))')
        .neq('status', 'void')
        .gte('transaction_date', fromDate)
        .lte('transaction_date', toDate)
        .range(from, to)
    )

    txCount.value = rows.length
    totalOmzet.value = rows.reduce((sum, r) => sum + Number(r.total || 0), 0)

    const map = new Map<string, TopProductRow>()
    for (const sale of rows) {
      for (const item of sale.sale_items ?? []) {
        const prod = Array.isArray(item.products) ? item.products[0] : item.products
        const pid = String(item.product_id || 'unknown')
        const qty = Number(item.qty || 0)
        const omzet = qty * Number(item.price || 0)
        const existing = map.get(pid)
        if (existing) {
          existing.qty += qty
          existing.omzet += omzet
        } else {
          map.set(pid, {
            productId: pid,
            name: prod?.name || 'Produk',
            qty,
            omzet,
          })
        }
      }
    }

    topProducts.value = Array.from(map.values())
      .sort((a, b) => b.omzet - a.omzet)
      .slice(0, 15)
  } catch {
    showToast('Gagal memuat laporan penjualan.', 'error')
  } finally {
    loading.value = false
  }
}

watch([mode, selectedDate, selectedMonth], () => {
  void fetchReport()
})

onMounted(fetchReport)
</script>

<template>
  <div class="space-y-4">
    <!-- Pilihan Harian / Bulanan -->
    <div class="grid grid-cols-2 gap-2 rounded-xl border border-slate-200 bg-white p-1.5">
      <button
        type="button"
        class="min-h-[44px] rounded-lg text-sm font-semibold"
        :class="mode === 'harian' ? 'bg-teal-700 text-white' : 'text-slate-700'"
        @click="mode = 'harian'"
      >
        Harian
      </button>
      <button
        type="button"
        class="min-h-[44px] rounded-lg text-sm font-semibold"
        :class="mode === 'bulanan' ? 'bg-teal-700 text-white' : 'text-slate-700'"
        @click="mode = 'bulanan'"
      >
        Bulanan
      </button>
    </div>

    <!-- Pemilih Tanggal Bawaan HP -->
    <div class="rounded-xl border border-slate-200 bg-white p-3">
      <label class="mb-1 block text-xs font-semibold text-slate-600">
        {{ mode === 'harian' ? 'Pilih Tanggal' : 'Pilih Bulan' }}
      </label>
      <input
        v-if="mode === 'harian'"
        v-model="selectedDate"
        type="date"
        class="min-h-[44px] w-full rounded-lg border border-slate-300 px-3 text-base text-slate-900"
      />
      <input
        v-else
        v-model="selectedMonth"
        type="month"
        class="min-h-[44px] w-full rounded-lg border border-slate-300 px-3 text-base text-slate-900"
      />
    </div>

    <!-- Ringkasan Omzet -->
    <div class="rounded-2xl border border-emerald-200 bg-white p-4 shadow-sm">
      <div class="text-xs font-semibold uppercase tracking-wide text-emerald-700">
        Total Penjualan ({{ mode === 'harian' ? selectedDate : selectedMonth }})
      </div>
      <div class="mt-1 text-2xl font-extrabold text-slate-900 tabular-nums">
        {{ loading ? 'Memuat...' : formatRupiah(totalOmzet) }}
      </div>
      <div class="mt-1 text-xs text-slate-500">{{ txCount }} transaksi selesai</div>
    </div>

    <!-- Produk Terlaris -->
    <div class="rounded-2xl border border-slate-200 bg-white p-4 shadow-sm space-y-2.5">
      <h3 class="text-sm font-bold text-slate-900">Produk Terlaris</h3>
      <div v-if="loading" class="text-xs text-slate-500">Memuat data...</div>
      <div v-else-if="topProducts.length === 0" class="text-xs text-slate-400">
        Belum ada penjualan pada periode ini.
      </div>
      <div v-else class="divide-y divide-slate-100">
        <div
          v-for="(p, idx) in topProducts"
          :key="p.productId"
          class="flex items-center justify-between py-2 text-xs"
        >
          <div class="min-w-0 pr-2">
            <div class="truncate font-semibold text-slate-900">
              {{ idx + 1 }}. {{ p.name }}
            </div>
            <div class="text-[11px] text-slate-500">Terjual: {{ p.qty }}</div>
          </div>
          <div class="shrink-0 font-bold tabular-nums text-slate-900">
            {{ formatRupiah(p.omzet) }}
          </div>
        </div>
      </div>
    </div>
  </div>
</template>

