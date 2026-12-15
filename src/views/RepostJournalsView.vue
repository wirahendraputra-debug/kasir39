<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'

interface RepostPreview {
  start_date: string | null
  sale: number
  purchase: number
  supplier_payment: number
  stock_adjustment: number
  unresolved_errors: number
  total: number
}

interface RepostResultItem {
  source_type: string
  source_id: string
  label: string
  tx_date: string
  status: 'ok' | 'error'
  journal_id: string | null
  error: string | null
}

interface RepostExecutionResult {
  processed: number
  success_count: number
  error_count: number
  items: RepostResultItem[]
}

const SOURCE_LABELS: Record<string, string> = {
  sale: 'Penjualan',
  purchase: 'Barang Masuk',
  supplier_payment: 'Pembayaran Hutang',
  stock_adjustment: 'Penyesuaian Stok',
}

const { showToast } = useToast()

const loading = ref(false)
const processing = ref(false)
const preview = ref<RepostPreview | null>(null)
const result = ref<RepostExecutionResult | null>(null)

async function fetchPreview() {
  loading.value = true
  try {
    const { data, error } = await supabase.rpc('preview_repost_transactions')
    if (error) {
      showToast(error.message || 'Gagal memeriksa transaksi belum terjurnal.', 'error')
      return
    }
    preview.value = data as RepostPreview
  } finally {
    loading.value = false
  }
}

async function runRepost() {
  if (processing.value) return
  if (!preview.value?.start_date) {
    showToast('Tanggal mulai pembukuan belum diisi di Pengaturan Akuntansi.', 'error')
    return
  }

  processing.value = true
  try {
    const { data, error } = await supabase.rpc('execute_repost_transactions')
    if (error) {
      showToast(error.message || 'Gagal memproses posting ulang.', 'error')
      return
    }
    result.value = data as RepostExecutionResult
    if (result.value.error_count > 0) {
      showToast(
        `Selesai: ${result.value.success_count} berhasil, ${result.value.error_count} gagal.`,
        'error'
      )
    } else if (result.value.success_count > 0) {
      showToast(`${result.value.success_count} transaksi berhasil diposting ulang.`, 'success')
    } else {
      showToast('Tidak ada transaksi yang perlu diposting ulang.', 'success')
    }
    await fetchPreview()
  } finally {
    processing.value = false
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Proses Posting Ulang',
      handler: () => {
        if (!processing.value && preview.value && preview.value.total > 0) {
          void runRepost()
        }
      },
    },
    {
      key: 'F4',
      label: 'Muat Ulang Simulasi',
      handler: () => {
        if (!loading.value) void fetchPreview()
      },
    },
  ],
  [
    { keys: 'F2', label: 'Proses Posting Ulang' },
    { keys: 'F4', label: 'Muat Ulang Simulasi' },
  ]
)

onMounted(fetchPreview)
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-start justify-between gap-3">
      <div>
        <h1 class="text-xl font-bold text-slate-900">Posting Ulang Jurnal</h1>
        <p class="text-sm text-slate-500">
          Simulasi dan proses ulang transaksi sejak tanggal mulai pembukuan
          <span class="font-semibold text-slate-700">{{ preview?.start_date || 'Belum diatur' }}</span>
          yang belum memiliki jurnal atau tercatat gagal posting.
        </p>
      </div>
      <div class="flex items-center gap-2">
        <button
          type="button"
          :disabled="loading || processing"
          class="rounded-md border border-slate-300 bg-white px-3 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50 disabled:opacity-50"
          @click="fetchPreview"
        >
          Simulasi Ulang (F4)
        </button>
        <button
          type="button"
          :disabled="processing || !preview?.start_date || (preview?.total ?? 0) === 0"
          class="rounded-md bg-emerald-600 px-4 py-2 text-xs font-semibold text-white hover:bg-emerald-700 disabled:cursor-not-allowed disabled:bg-slate-300"
          @click="runRepost"
        >
          {{ processing ? 'Memproses...' : 'Proses Posting Ulang (F2)' }}
        </button>
      </div>
    </div>

    <div v-if="loading && !preview" class="rounded-lg border border-slate-200 bg-white p-6 text-center text-sm text-slate-500">
      Menghitung simulasi transaksi...
    </div>

    <template v-else-if="preview">
      <div
        v-if="!preview.start_date"
        class="rounded-lg border border-amber-300 bg-amber-50 p-4 text-sm text-amber-900"
      >
        Tanggal mulai pembukuan belum diisi. Silakan atur di menu <strong>Pengaturan Akuntansi</strong> terlebih dahulu.
      </div>

      <div class="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-5">
        <div class="rounded-lg border border-slate-200 bg-white p-4">
          <div class="text-xs text-slate-500">Penjualan Belum Terjurnal</div>
          <div class="mt-1 text-2xl font-bold tabular-nums text-slate-900">{{ preview.sale }}</div>
        </div>
        <div class="rounded-lg border border-slate-200 bg-white p-4">
          <div class="text-xs text-slate-500">Barang Masuk Belum Terjurnal</div>
          <div class="mt-1 text-2xl font-bold tabular-nums text-slate-900">{{ preview.purchase }}</div>
        </div>
        <div class="rounded-lg border border-slate-200 bg-white p-4">
          <div class="text-xs text-slate-500">Bayar Hutang Belum Terjurnal</div>
          <div class="mt-1 text-2xl font-bold tabular-nums text-slate-900">{{ preview.supplier_payment }}</div>
        </div>
        <div class="rounded-lg border border-slate-200 bg-white p-4">
          <div class="text-xs text-slate-500">Penyesuaian Stok Belum Terjurnal</div>
          <div class="mt-1 text-2xl font-bold tabular-nums text-slate-900">{{ preview.stock_adjustment }}</div>
        </div>
        <div class="rounded-lg border border-slate-200 bg-white p-4">
          <div class="text-xs text-slate-500">Error Posting Belum Selesai</div>
          <div
            class="mt-1 text-2xl font-bold tabular-nums"
            :class="preview.unresolved_errors > 0 ? 'text-red-600' : 'text-emerald-700'"
          >
            {{ preview.unresolved_errors }}
          </div>
        </div>
      </div>

      <!-- Hasil Eksekusi -->
      <div v-if="result" class="rounded-lg border border-slate-200 bg-white p-4 space-y-3">
        <div class="flex flex-wrap items-center justify-between gap-2">
          <h2 class="text-sm font-bold text-slate-900">Hasil Proses Posting Ulang</h2>
          <div class="text-xs space-x-3">
            <span>Diproses: <strong>{{ result.processed }}</strong></span>
            <span class="text-emerald-700">Berhasil: <strong>{{ result.success_count }}</strong></span>
            <span :class="result.error_count > 0 ? 'text-red-600' : 'text-slate-600'">
              Gagal: <strong>{{ result.error_count }}</strong>
            </span>
          </div>
        </div>

        <div class="overflow-x-auto rounded border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-50 text-slate-600">
              <tr>
                <th class="px-3 py-2 text-left font-semibold">Tanggal</th>
                <th class="px-3 py-2 text-left font-semibold">Jenis</th>
                <th class="px-3 py-2 text-left font-semibold">Transaksi</th>
                <th class="px-3 py-2 text-left font-semibold">Status</th>
                <th class="px-3 py-2 text-left font-semibold">Keterangan / Error</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-100 bg-white">
              <tr v-for="item in result.items" :key="`${item.source_type}-${item.source_id}`">
                <td class="px-3 py-2 font-mono text-slate-700">{{ item.tx_date }}</td>
                <td class="px-3 py-2 text-slate-700">{{ SOURCE_LABELS[item.source_type] || item.source_type }}</td>
                <td class="px-3 py-2 font-medium text-slate-900">{{ item.label }}</td>
                <td class="px-3 py-2">
                  <span
                    class="inline-flex rounded-full px-2 py-0.5 text-[11px] font-semibold"
                    :class="
                      item.status === 'ok'
                        ? 'bg-emerald-100 text-emerald-800'
                        : 'bg-red-100 text-red-700'
                    "
                  >
                    {{ item.status === 'ok' ? 'Berhasil' : 'Gagal' }}
                  </span>
                </td>
                <td class="px-3 py-2 text-slate-600">
                  {{ item.status === 'ok' ? 'Berhasil dijurnal' : item.error }}
                </td>
              </tr>
              <tr v-if="result.items.length === 0">
                <td colspan="5" class="px-3 py-4 text-center text-slate-400">
                  Tidak ada transaksi yang diproses.
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </template>
  </div>
</template>

