<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'

interface ComparisonMetric {
  ledger: number
  source: number
  diff: number
}

interface AccountingAuditResult {
  start_date: string | null
  inventory: ComparisonMetric
  ap: ComparisonMetric
  sales: ComparisonMetric
  unbalanced_journals: number
  unposted_transactions: number
  late_journals: number
  unresolved_posting_errors: number
}

const router = useRouter()
const { showToast } = useToast()

const loading = ref(false)
const audit = ref<AccountingAuditResult | null>(null)

function formatRupiah(value: number): string {
  const rounded = Math.round((Number(value) || 0) * 100) / 100
  const absVal = Math.abs(rounded)
  const formatted = new Intl.NumberFormat('id-ID', {
    minimumFractionDigits: absVal % 1 !== 0 ? 2 : 0,
    maximumFractionDigits: 2,
  }).format(absVal)
  return rounded < 0 ? `-Rp ${formatted}` : `Rp ${formatted}`
}

function diffLabel(diff: number): string {
  if (Math.abs(diff) < 0.01) return 'Sama'
  return `Selisih ${formatRupiah(Math.abs(diff))}`
}

async function fetchAudit() {
  loading.value = true
  try {
    const { data, error } = await supabase.rpc('get_accounting_audit')
    if (error) {
      showToast(error.message || 'Gagal memuat pemeriksaan akuntansi.', 'error')
      return
    }
    audit.value = data as AccountingAuditResult
  } finally {
    loading.value = false
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Muat Ulang Pemeriksaan',
      handler: () => {
        if (!loading.value) void fetchAudit()
      },
    },
  ],
  [{ keys: 'F4', label: 'Muat Ulang Pemeriksaan' }]
)

onMounted(fetchAudit)
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-start justify-between gap-3">
      <div>
        <h1 class="text-xl font-bold text-slate-900">Pemeriksaan Akuntansi</h1>
        <p class="text-sm text-slate-500">
          Audit kesesuaian saldo buku besar dengan data operasional sejak
          <span class="font-semibold text-slate-700">{{ audit?.start_date || 'Belum diatur' }}</span>
          (dihitung penuh di server).
        </p>
      </div>
      <button
        type="button"
        :disabled="loading"
        class="rounded-md border border-slate-300 bg-white px-3 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50 disabled:opacity-50"
        @click="fetchAudit"
      >
        {{ loading ? 'Memeriksa...' : 'Muat Ulang (F4)' }}
      </button>
    </div>

    <div v-if="loading && !audit" class="rounded-lg border border-slate-200 bg-white p-6 text-center text-sm text-slate-500">
      Menjalankan pemeriksaan akuntansi di server...
    </div>

    <template v-else-if="audit">
      <!-- Perbandingan Saldo Utama -->
      <div class="grid grid-cols-1 gap-4 lg:grid-cols-3">
        <div class="rounded-lg border border-slate-200 bg-white p-4 space-y-2">
          <div class="flex items-center justify-between">
            <h2 class="text-sm font-bold text-slate-900">Persediaan Barang</h2>
            <span
              class="rounded-full px-2.5 py-0.5 text-xs font-semibold"
              :class="
                Math.abs(audit.inventory.diff) < 0.01
                  ? 'bg-emerald-100 text-emerald-800'
                  : 'bg-red-100 text-red-700'
              "
            >
              {{ diffLabel(audit.inventory.diff) }}
            </span>
          </div>
          <div class="space-y-1 text-xs text-slate-600">
            <div class="flex justify-between">
              <span>Saldo Akun Inventory:</span>
              <strong class="font-mono text-slate-900">{{ formatRupiah(audit.inventory.ledger) }}</strong>
            </div>
            <div class="flex justify-between">
              <span>Total Nilai Produk:</span>
              <strong class="font-mono text-slate-900">{{ formatRupiah(audit.inventory.source) }}</strong>
            </div>
          </div>
        </div>

        <div class="rounded-lg border border-slate-200 bg-white p-4 space-y-2">
          <div class="flex items-center justify-between">
            <h2 class="text-sm font-bold text-slate-900">Hutang Usaha</h2>
            <span
              class="rounded-full px-2.5 py-0.5 text-xs font-semibold"
              :class="
                Math.abs(audit.ap.diff) < 0.01
                  ? 'bg-emerald-100 text-emerald-800'
                  : 'bg-red-100 text-red-700'
              "
            >
              {{ diffLabel(audit.ap.diff) }}
            </span>
          </div>
          <div class="space-y-1 text-xs text-slate-600">
            <div class="flex justify-between">
              <span>Saldo Akun Hutang Usaha:</span>
              <strong class="font-mono text-slate-900">{{ formatRupiah(audit.ap.ledger) }}</strong>
            </div>
            <div class="flex justify-between">
              <span>Total Sisa Nota Hutang:</span>
              <strong class="font-mono text-slate-900">{{ formatRupiah(audit.ap.source) }}</strong>
            </div>
          </div>
        </div>

        <div class="rounded-lg border border-slate-200 bg-white p-4 space-y-2">
          <div class="flex items-center justify-between">
            <h2 class="text-sm font-bold text-slate-900">Mutasi Penjualan</h2>
            <span
              class="rounded-full px-2.5 py-0.5 text-xs font-semibold"
              :class="
                Math.abs(audit.sales.diff) < 0.01
                  ? 'bg-emerald-100 text-emerald-800'
                  : 'bg-red-100 text-red-700'
              "
            >
              {{ diffLabel(audit.sales.diff) }}
            </span>
          </div>
          <div class="space-y-1 text-xs text-slate-600">
            <div class="flex justify-between">
              <span>Mutasi Akun Penjualan:</span>
              <strong class="font-mono text-slate-900">{{ formatRupiah(audit.sales.ledger) }}</strong>
            </div>
            <div class="flex justify-between">
              <span>Penjualan Aktif Sejak Mulai:</span>
              <strong class="font-mono text-slate-900">{{ formatRupiah(audit.sales.source) }}</strong>
            </div>
          </div>
        </div>
      </div>

      <!-- Indikator Integritas Jurnal -->
      <div class="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
        <div class="rounded-lg border border-slate-200 bg-white p-4">
          <div class="text-xs text-slate-500">Jurnal Tidak Seimbang</div>
          <div
            class="mt-1 text-2xl font-bold tabular-nums"
            :class="audit.unbalanced_journals === 0 ? 'text-emerald-700' : 'text-red-600'"
          >
            {{ audit.unbalanced_journals }}
          </div>
          <div class="mt-1 text-[11px] text-slate-500">Harus selalu 0</div>
        </div>

        <div class="rounded-lg border border-slate-200 bg-white p-4">
          <div class="text-xs text-slate-500">Transaksi Belum Terjurnal</div>
          <div
            class="mt-1 text-2xl font-bold tabular-nums"
            :class="audit.unposted_transactions === 0 ? 'text-emerald-700' : 'text-amber-700'"
          >
            {{ audit.unposted_transactions }}
          </div>
          <button
            v-if="audit.unposted_transactions > 0"
            type="button"
            class="mt-1 text-xs font-semibold text-teal-700 hover:underline"
            @click="router.push('/posting-ulang')"
          >
            Buka Posting Ulang →
          </button>
        </div>

        <div class="rounded-lg border border-slate-200 bg-white p-4">
          <div class="text-xs text-slate-500">Jurnal Terlambat (is_late)</div>
          <div
            class="mt-1 text-2xl font-bold tabular-nums"
            :class="audit.late_journals === 0 ? 'text-emerald-700' : 'text-amber-700'"
          >
            {{ audit.late_journals }}
          </div>
          <button
            type="button"
            class="mt-1 text-xs font-semibold text-teal-700 hover:underline"
            @click="router.push({ path: '/jurnal-umum', query: { late: '1' } })"
          >
            Lihat Daftar Jurnal Terlambat →
          </button>
        </div>

        <div class="rounded-lg border border-slate-200 bg-white p-4">
          <div class="text-xs text-slate-500">Kegagalan Posting Belum Selesai</div>
          <div
            class="mt-1 text-2xl font-bold tabular-nums"
            :class="audit.unresolved_posting_errors === 0 ? 'text-emerald-700' : 'text-red-600'"
          >
            {{ audit.unresolved_posting_errors }}
          </div>
          <button
            v-if="audit.unresolved_posting_errors > 0"
            type="button"
            class="mt-1 text-xs font-semibold text-teal-700 hover:underline"
            @click="router.push('/posting-ulang')"
          >
            Selesaikan via Posting Ulang →
          </button>
        </div>
      </div>
    </template>
  </div>
</template>

