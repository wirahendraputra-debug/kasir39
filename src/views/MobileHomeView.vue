<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { fetchAllPages } from '@/utils/supabasePagination'

interface PaymentMethodSummary {
  code: string
  name: string
  count: number
  total: number
}

const router = useRouter()
const { showToast } = useToast()

const loading = ref(false)
const salesCount = ref(0)
const salesTotal = ref(0)
const byMethod = ref<PaymentMethodSummary[]>([])
const lowStockCount = ref(0)
const due7Count = ref(0)
const due7Total = ref(0)

// Pull-to-refresh state
const containerRef = ref<HTMLElement | null>(null)
const pullStartY = ref<number | null>(null)
const pullDistance = ref(0)

function getMakassarToday(): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Makassar',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date())
}

function addDays(dateStr: string, days: number): string {
  const [y, m, d] = dateStr.split('-').map(Number)
  const dt = new Date(y, (m || 1) - 1, d || 1)
  dt.setDate(dt.getDate() + days)
  return `${dt.getFullYear()}-${String(dt.getMonth() + 1).padStart(2, '0')}-${String(dt.getDate()).padStart(2, '0')}`
}

function formatRupiah(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

async function fetchDashboard() {
  loading.value = true
  try {
    const today = getMakassarToday()
    const in7Days = addDays(today, 7)

    const [salesRows, pmRes, prodRes, dueRows] = await Promise.all([
      fetchAllPages<{ id: string; total: number; payment_method_code: string | null }>((from, to) =>
        supabase
          .from('sales')
          .select('id, total, payment_method_code')
          .neq('status', 'void')
          .eq('transaction_date', today)
          .range(from, to)
      ),
      supabase.from('payment_methods').select('code, name').order('sort_order', { ascending: true }),
      fetchAllPages<{ id: string; stock: number; min_stock: number }>((from, to) =>
        supabase
          .from('products')
          .select('id, stock, min_stock')
          .eq('is_active', true)
          .range(from, to)
      ),
      fetchAllPages<{ purchase_id: string; outstanding: number; due_date: string }>((from, to) =>
        supabase
          .from('purchase_balances')
          .select('purchase_id, outstanding, due_date')
          .gt('outstanding', 0)
          .lte('due_date', in7Days)
          .range(from, to)
      ),
    ])

    const pmMap = new Map<string, string>()
    for (const pm of pmRes.data ?? []) {
      pmMap.set(String(pm.code), String(pm.name))
    }

    let total = 0
    const methodMap = new Map<string, PaymentMethodSummary>()
    for (const s of salesRows) {
      const amt = Number(s.total || 0)
      total += amt
      const code = String(s.payment_method_code || 'tunai')
      const existing = methodMap.get(code)
      if (existing) {
        existing.count += 1
        existing.total += amt
      } else {
        methodMap.set(code, {
          code,
          name: pmMap.get(code) || code.toUpperCase(),
          count: 1,
          total: amt,
        })
      }
    }

    salesCount.value = salesRows.length
    salesTotal.value = total
    byMethod.value = Array.from(methodMap.values())

    lowStockCount.value = prodRes.filter((p) => Number(p.stock) <= Number(p.min_stock)).length
    due7Count.value = dueRows.length
    due7Total.value = dueRows.reduce((sum, r) => sum + Number(r.outstanding || 0), 0)
  } catch {
    showToast('Gagal memuat ringkasan beranda.', 'error')
  } finally {
    loading.value = false
  }
}

function onTouchStart(e: TouchEvent) {
  if (window.scrollY > 0) return
  pullStartY.value = e.touches[0]?.clientY ?? null
}

function onTouchMove(e: TouchEvent) {
  if (pullStartY.value === null) return
  const currentY = e.touches[0]?.clientY ?? 0
  const delta = currentY - pullStartY.value
  if (delta > 0) {
    pullDistance.value = Math.min(80, delta)
  }
}

function onTouchEnd() {
  if (pullDistance.value >= 55 && !loading.value) {
    void fetchDashboard()
  }
  pullStartY.value = null
  pullDistance.value = 0
}

onMounted(fetchDashboard)
</script>

<template>
  <div
    ref="containerRef"
    class="space-y-4"
    @touchstart.passive="onTouchStart"
    @touchmove.passive="onTouchMove"
    @touchend.passive="onTouchEnd"
  >
    <!-- Pull-to-refresh indicator -->
    <div
      v-if="pullDistance > 10"
      class="rounded-xl bg-teal-100 py-1.5 text-center text-xs font-semibold text-teal-800"
    >
      {{ pullDistance >= 55 ? 'Lepas untuk memuat ulang...' : 'Tarik ke bawah untuk refresh' }}
    </div>

    <div class="flex items-center justify-between">
      <div>
        <h2 class="text-base font-bold text-slate-900">Ringkasan Hari Ini</h2>
        <p class="text-xs text-slate-500">{{ getMakassarToday() }} · Tarik ke bawah untuk refresh</p>
      </div>
      <button
        type="button"
        :disabled="loading"
        class="min-h-[44px] rounded-xl border border-slate-300 bg-white px-3.5 text-xs font-semibold text-slate-700 active:bg-slate-100 disabled:opacity-50"
        @click="fetchDashboard"
      >
        {{ loading ? 'Memuat...' : 'Refresh' }}
      </button>
    </div>

    <!-- Kartu Penjualan Hari Ini -->
    <div class="rounded-2xl border border-emerald-200 bg-white p-4 shadow-sm space-y-3">
      <div class="flex items-center justify-between">
        <span class="text-xs font-semibold uppercase tracking-wide text-emerald-700">
          Penjualan Hari Ini
        </span>
        <span class="rounded-full bg-emerald-100 px-2.5 py-0.5 text-xs font-bold text-emerald-800">
          {{ salesCount }} transaksi
        </span>
      </div>

      <div class="text-2xl font-extrabold text-slate-900 tabular-nums">
        {{ formatRupiah(salesTotal) }}
      </div>

      <div v-if="byMethod.length > 0" class="space-y-1.5 border-t border-slate-100 pt-2.5 text-xs">
        <div
          v-for="m in byMethod"
          :key="m.code"
          class="flex items-center justify-between text-slate-700"
        >
          <span>{{ m.name }} ({{ m.count }})</span>
          <span class="font-semibold tabular-nums text-slate-900">{{ formatRupiah(m.total) }}</span>
        </div>
      </div>
      <p v-else class="border-t border-slate-100 pt-2 text-xs text-slate-400">
        Belum ada penjualan hari ini.
      </p>
    </div>

    <!-- Kartu Stok Menipis -->
    <button
      type="button"
      class="flex min-h-[72px] w-full items-center justify-between rounded-2xl border border-amber-200 bg-white p-4 text-left shadow-sm active:bg-amber-50"
      @click="router.push('/stok')"
    >
      <div>
        <div class="text-xs font-semibold uppercase tracking-wide text-amber-700">Stok Menipis</div>
        <div class="mt-1 text-xl font-extrabold text-slate-900 tabular-nums">
          {{ lowStockCount }} produk
        </div>
        <div class="text-xs text-slate-500">Ketuk untuk lihat daftar stok</div>
      </div>
      <svg class="h-5 w-5 shrink-0 text-amber-600" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
        <path stroke-linecap="round" stroke-linejoin="round" d="M9 5l7 7-7 7" />
      </svg>
    </button>

    <!-- Kartu Hutang Jatuh Tempo 7 Hari -->
    <button
      type="button"
      class="flex min-h-[72px] w-full items-center justify-between rounded-2xl border border-red-200 bg-white p-4 text-left shadow-sm active:bg-red-50"
      @click="router.push('/hutang')"
    >
      <div>
        <div class="text-xs font-semibold uppercase tracking-wide text-red-700">
          Hutang Jatuh Tempo (≤ 7 Hari)
        </div>
        <div class="mt-1 text-xl font-extrabold text-slate-900 tabular-nums">
          {{ formatRupiah(due7Total) }}
        </div>
        <div class="text-xs text-slate-500">{{ due7Count }} nota belum lunas · Ketuk untuk lihat</div>
      </div>
      <svg class="h-5 w-5 shrink-0 text-red-600" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
        <path stroke-linecap="round" stroke-linejoin="round" d="M9 5l7 7-7 7" />
      </svg>
    </button>
  </div>
</template>

