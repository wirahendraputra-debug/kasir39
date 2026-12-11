<script setup lang="ts">
import { computed, nextTick, onMounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useOnlineStatus } from '@/composables/useOnlineStatus'
import { useToast } from '@/composables/useToast'
import { useSyncStore } from '@/stores/sync'
import type { PendingSaleRecord, PendingSaleStatus } from '@/types/sync'

const syncStore = useSyncStore()
const { isOnline } = useOnlineStatus()
const { showToast } = useToast()

const statusFilter = ref<'all' | PendingSaleStatus | 'perlu_dicek'>('all')
const selectedIndex = ref(0)
const rowRefs = ref<HTMLTableRowElement[]>([])
const detailModalOpen = ref(false)
const detailRecord = ref<PendingSaleRecord | null>(null)
const importFileInput = ref<HTMLInputElement | null>(null)

const filteredRecords = computed(() => {
  const sorted = [...syncStore.records].sort((a, b) =>
    b.occurred_at.localeCompare(a.occurred_at)
  )
  if (statusFilter.value === 'all') return sorted
  if (statusFilter.value === 'perlu_dicek') {
    return sorted.filter((r) => r.status === 'synced' && r.sync_result_status === 'perlu_dicek')
  }
  return sorted.filter((r) => r.status === statusFilter.value)
})

const selectedRecord = computed<PendingSaleRecord | null>(() => {
  if (selectedIndex.value < 0 || selectedIndex.value >= filteredRecords.value.length) return null
  return filteredRecords.value[selectedIndex.value]
})

function setRowRef(el: unknown, index: number) {
  if (el instanceof HTMLTableRowElement) {
    rowRefs.value[index] = el
  }
}

watch(filteredRecords, (rows) => {
  if (rows.length === 0) {
    selectedIndex.value = -1
  } else if (selectedIndex.value < 0 || selectedIndex.value >= rows.length) {
    selectedIndex.value = 0
  }
})

watch(selectedIndex, async (idx) => {
  if (idx < 0 || idx >= filteredRecords.value.length) return
  await nextTick()
  rowRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
})

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(value)
}

function formatDateTime(iso: string): string {
  const dt = new Date(iso)
  if (Number.isNaN(dt.getTime())) return iso
  return dt.toLocaleString('id-ID', {
    dateStyle: 'short',
    timeStyle: 'medium',
  })
}

function formatNextRetry(ts: number | null): string {
  if (!ts) return '-'
  const diffSec = Math.max(0, Math.ceil((ts - Date.now()) / 1000))
  if (diffSec === 0) return 'Segera'
  if (diffSec < 60) return `${diffSec} dtk lagi`
  return `${Math.ceil(diffSec / 60)} mnt lagi`
}

function statusBadgeClass(row: PendingSaleRecord): string {
  if (row.status === 'synced' && row.sync_result_status === 'perlu_dicek') {
    return 'bg-amber-100 text-amber-800'
  }
  if (row.status === 'synced') return 'bg-emerald-100 text-emerald-800'
  if (row.status === 'syncing') return 'bg-teal-100 text-teal-800'
  if (row.status === 'failed') return 'bg-red-100 text-red-800'
  return 'bg-slate-200 text-slate-800'
}

function statusLabel(row: PendingSaleRecord): string {
  if (row.status === 'synced' && row.sync_result_status === 'perlu_dicek') {
    return 'Synced (Perlu Dicek)'
  }
  if (row.status === 'synced') return 'Synced'
  if (row.status === 'syncing') return 'Syncing...'
  if (row.status === 'failed') return 'Failed'
  return 'Pending'
}

async function handleSyncNow() {
  if (!isOnline.value) {
    showToast('Koneksi masih offline. Sync akan berjalan otomatis saat online.', 'error')
    return
  }
  if (syncStore.isSyncing) return
  await syncStore.syncNow({ force: true })
  if (syncStore.unsyncedCount === 0) {
    showToast('Semua transaksi lokal berhasil disinkronkan.', 'success')
  } else if (syncStore.failedCount > 0) {
    showToast(
      `Sync selesai dengan ${syncStore.failedCount} transaksi gagal. Periksa detail error.`,
      'error'
    )
  } else {
    showToast('Sync selesai dijalankan.', 'info')
  }
}

async function handleRetryOne(row: PendingSaleRecord) {
  if (!isOnline.value) {
    showToast('Koneksi masih offline. Tidak bisa mengirim sekarang.', 'error')
    return
  }
  await syncStore.retryItem(row.client_request_id)
  const latest = syncStore.records.find((r) => r.client_request_id === row.client_request_id)
  if (latest?.status === 'synced') {
    showToast(`Transaksi ${row.local_number} berhasil disinkronkan.`, 'success')
  } else if (latest?.status === 'failed') {
    showToast(`Gagal sync ${row.local_number}: ${latest.last_error}`, 'error')
  }
}

async function handleRetryAllFailed() {
  if (!isOnline.value) {
    showToast('Koneksi masih offline. Tidak bisa mengirim sekarang.', 'error')
    return
  }
  await syncStore.retryAllFailed()
  showToast('Percobaan ulang untuk semua transaksi gagal telah dijalankan.', 'info')
}

function openDetail(row: PendingSaleRecord) {
  detailRecord.value = row
  detailModalOpen.value = true
}

function formatFileTimestamp(date = new Date()): string {
  const pad = (n: number) => String(n).padStart(2, '0')
  return (
    `${date.getFullYear()}${pad(date.getMonth() + 1)}${pad(date.getDate())}-` +
    `${pad(date.getHours())}${pad(date.getMinutes())}${pad(date.getSeconds())}`
  )
}

function downloadTextFile(filename: string, content: string, mimeType: string) {
  const blob = new Blob([content], { type: mimeType })
  const url = URL.createObjectURL(blob)
  const link = document.createElement('a')
  link.href = url
  link.download = filename
  document.body.appendChild(link)
  link.click()
  document.body.removeChild(link)
  setTimeout(() => URL.revokeObjectURL(url), 1000)
}

function csvCell(value: unknown): string {
  const str = String(value ?? '')
  return `"${str.replace(/"/g, '""')}"`
}

function handleExportQueue() {
  const exportable = syncStore.getExportableQueue()
  if (exportable.length === 0) {
    showToast('Tidak ada transaksi pending atau gagal untuk diekspor.', 'info')
    return
  }

  const stamp = formatFileTimestamp()
  const jsonContent = JSON.stringify(exportable, null, 2)
  downloadTextFile(`antrean-sync-${stamp}.json`, jsonContent, 'application/json;charset=utf-8')

  const csvHeader = [
    'client_request_id',
    'local_number',
    'occurred_at',
    'status',
    'jumlah_item',
    'total',
    'paid',
    'change',
    'retry_count',
    'last_error',
  ]
  const csvRows = exportable.map((r) =>
    [
      csvCell(r.client_request_id),
      csvCell(r.local_number),
      csvCell(r.occurred_at),
      csvCell(r.status),
      csvCell(r.items.length),
      csvCell(r.total),
      csvCell(r.paid),
      csvCell(r.change),
      csvCell(r.retry_count),
      csvCell(r.last_error),
    ].join(',')
  )
  const csvContent = '\uFEFF' + [csvHeader.join(','), ...csvRows].join('\r\n')
  setTimeout(() => {
    downloadTextFile(`antrean-sync-${stamp}.csv`, csvContent, 'text/csv;charset=utf-8')
  }, 150)

  showToast(
    `Berhasil mengekspor ${exportable.length} transaksi ke file JSON & CSV.`,
    'success'
  )
}

function triggerImportFile() {
  if (!importFileInput.value) return
  importFileInput.value.value = ''
  importFileInput.value.click()
}

async function handleImportFileChange(event: Event) {
  const input = event.target as HTMLInputElement
  const file = input.files?.[0]
  if (!file) return

  try {
    const text = await file.text()
    const parsed = JSON.parse(text) as unknown
    const { imported, skipped } = await syncStore.importQueueRecords(parsed)
    if (imported > 0) {
      showToast(
        `Berhasil mengimpor ${imported} transaksi (${skipped} dilewati karena duplikat/tidak valid).`,
        'success'
      )
    } else {
      showToast(
        `Tidak ada transaksi baru yang diimpor (${skipped} sudah ada di antrean).`,
        'info'
      )
    }
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'File JSON tidak valid.'
    showToast(`Gagal impor antrean: ${msg}`, 'error')
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'ArrowUp',
      label: 'Baris Sebelumnya',
      handler: () => {
        if (detailModalOpen.value || filteredRecords.value.length === 0) return
        selectedIndex.value = Math.max(selectedIndex.value - 1, 0)
      },
    },
    {
      key: 'ArrowDown',
      label: 'Baris Berikutnya',
      handler: () => {
        if (detailModalOpen.value || filteredRecords.value.length === 0) return
        selectedIndex.value = Math.min(selectedIndex.value + 1, filteredRecords.value.length - 1)
      },
    },
    {
      key: 'Enter',
      label: 'Lihat Detail',
      handler: () => {
        if (!detailModalOpen.value && selectedRecord.value) {
          openDetail(selectedRecord.value)
        }
      },
    },
    {
      key: 'F2',
      label: 'Sync Sekarang',
      handler: () => {
        if (!detailModalOpen.value) {
          void handleSyncNow()
        }
      },
    },
    {
      key: 'F4',
      label: 'Coba Lagi Baris Terpilih',
      handler: () => {
        if (
          !detailModalOpen.value &&
          selectedRecord.value &&
          (selectedRecord.value.status === 'failed' || selectedRecord.value.status === 'pending')
        ) {
          void handleRetryOne(selectedRecord.value)
        }
      },
    },
  ],
  [
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    {
      keys: 'Enter',
      label: 'Detail Error',
      action: () => {
        if (selectedRecord.value) openDetail(selectedRecord.value)
      },
    },
    { keys: 'F2', label: 'Sync Sekarang', action: () => void handleSyncNow() },
    {
      keys: 'F4',
      label: 'Coba Lagi',
      action: () => {
        if (
          selectedRecord.value &&
          (selectedRecord.value.status === 'failed' || selectedRecord.value.status === 'pending')
        ) {
          void handleRetryOne(selectedRecord.value)
        }
      },
    },
    { keys: 'Esc', label: 'Tutup' },
  ]
)

onMounted(async () => {
  await syncStore.refreshRecords()
  if (filteredRecords.value.length > 0) {
    selectedIndex.value = 0
  }
})
</script>

<template>
  <section class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Antrean Sync</h2>
        <p class="text-xs text-slate-600">
          Daftar transaksi lokal yang menunggu atau sudah dikirim ke server. Data tersinkron
          dibersihkan otomatis setelah 30 hari; transaksi pending/gagal tidak dihapus otomatis.
        </p>
      </div>

      <div class="flex flex-wrap items-center gap-2">
        <input
          ref="importFileInput"
          type="file"
          accept=".json,application/json"
          class="hidden"
          @change="handleImportFileChange"
        />

        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-3 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-100"
          @click="handleExportQueue"
        >
          Export antrean
        </button>

        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-3 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-100"
          @click="triggerImportFile"
        >
          Import antrean
        </button>

        <button
          v-if="syncStore.failedCount > 0"
          type="button"
          :disabled="syncStore.isSyncing || !isOnline"
          class="rounded-md border border-red-300 bg-red-50 px-3 py-2 text-xs font-semibold text-red-700 hover:bg-red-100 disabled:opacity-50"
          @click="handleRetryAllFailed"
        >
          Coba Lagi Semua Gagal ({{ syncStore.failedCount }})
        </button>

        <button
          type="button"
          :disabled="syncStore.isSyncing || !isOnline"
          class="rounded-md bg-teal-600 px-4 py-2 text-xs font-semibold text-white shadow-sm hover:bg-teal-700 disabled:cursor-not-allowed disabled:opacity-50"
          @click="handleSyncNow"
        >
          {{ syncStore.isSyncing ? 'Menyinkronkan...' : 'Sync Sekarang (F2)' }}
        </button>
      </div>
    </div>

    <div class="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-xs shadow-sm">
      <div class="flex flex-wrap items-center gap-1.5">
        <button
          v-for="tab in [
            { key: 'all', label: `Semua (${syncStore.records.length})` },
            { key: 'pending', label: `Pending (${syncStore.pendingCount})` },
            { key: 'failed', label: `Gagal (${syncStore.failedCount})` },
            { key: 'perlu_dicek', label: `Perlu Dicek (${syncStore.needsCheckCount})` },
            {
              key: 'synced',
              label: `Synced (${syncStore.records.filter((r) => r.status === 'synced').length})`,
            },
          ]"
          :key="tab.key"
          type="button"
          class="rounded-md px-2.5 py-1 font-semibold transition-colors"
          :class="
            statusFilter === tab.key
              ? 'bg-slate-800 text-white'
              : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
          "
          @click="statusFilter = tab.key as typeof statusFilter"
        >
          {{ tab.label }}
        </button>
      </div>

      <div class="text-slate-500">
        Status jaringan:
        <strong :class="isOnline ? 'text-emerald-700' : 'text-red-600'">
          {{ isOnline ? 'Online' : 'Offline' }}
        </strong>
        <span v-if="syncStore.lastSyncAt"> · Terakhir cek: {{ formatDateTime(syncStore.lastSyncAt) }}</span>
      </div>
    </div>

    <div class="overflow-hidden rounded-lg border border-slate-200 bg-white shadow-sm">
      <div class="max-h-[60vh] overflow-auto">
        <table class="min-w-full divide-y divide-slate-200 text-xs">
          <thead class="bg-slate-100 font-semibold uppercase text-slate-700">
            <tr>
              <th class="px-4 py-2.5 text-left">No. Struk Lokal</th>
              <th class="px-3 py-2.5 text-left">Waktu Transaksi</th>
              <th class="px-3 py-2.5 text-right">Item</th>
              <th class="px-3 py-2.5 text-right">Total</th>
              <th class="px-3 py-2.5 text-center">Status</th>
              <th class="px-3 py-2.5 text-left">Keterangan / Error</th>
              <th class="px-4 py-2.5 text-right">Aksi</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-if="filteredRecords.length === 0">
              <td colspan="7" class="px-4 py-10 text-center text-sm text-slate-500">
                Tidak ada transaksi lokal pada filter ini.
              </td>
            </tr>
            <tr
              v-for="(row, idx) in filteredRecords"
              v-else
              :key="row.client_request_id"
              :ref="(el) => setRowRef(el, idx)"
              class="cursor-pointer"
              :class="
                idx === selectedIndex
                  ? 'bg-teal-50 ring-1 ring-inset ring-teal-500'
                  : 'hover:bg-slate-50'
              "
              @click="selectedIndex = idx"
              @dblclick="openDetail(row)"
            >
              <td class="px-4 py-2.5 font-mono font-semibold text-slate-900">
                <div>{{ row.local_number }}</div>
                <div
                  v-if="row.server_number && row.server_number !== row.local_number"
                  class="text-[11px] font-normal text-slate-500"
                >
                  Server: {{ row.server_number }}
                </div>
              </td>
              <td class="px-3 py-2.5 text-slate-700">{{ formatDateTime(row.occurred_at) }}</td>
              <td class="px-3 py-2.5 text-right text-slate-700">{{ row.items.length }}</td>
              <td class="px-3 py-2.5 text-right font-semibold text-slate-900">
                {{ formatCurrency(row.total) }}
              </td>
              <td class="px-3 py-2.5 text-center">
                <span
                  class="inline-flex rounded-full px-2 py-0.5 text-[11px] font-semibold"
                  :class="statusBadgeClass(row)"
                >
                  {{ statusLabel(row) }}
                </span>
              </td>
              <td class="max-w-xs truncate px-3 py-2.5 text-slate-600">
                <span v-if="row.last_error" class="font-medium text-red-700">
                  {{ row.last_error }}
                </span>
                <span v-else-if="row.sync_result_reason" class="font-medium text-amber-700">
                  {{ row.sync_result_reason }}
                </span>
                <span v-else-if="row.status === 'pending' && row.retry_count > 0">
                  Percobaan ke-{{ row.retry_count }} · Retry: {{ formatNextRetry(row.next_retry_at) }}
                </span>
                <span v-else class="text-slate-400">-</span>
              </td>
              <td class="px-4 py-2.5 text-right">
                <div class="inline-flex items-center gap-1.5">
                  <button
                    type="button"
                    class="rounded border border-slate-300 bg-white px-2 py-1 text-[11px] font-medium text-slate-700 hover:bg-slate-100"
                    @click.stop="openDetail(row)"
                  >
                    Detail
                  </button>
                  <button
                    v-if="row.status === 'failed' || row.status === 'pending'"
                    type="button"
                    :disabled="syncStore.isSyncing || !isOnline"
                    class="rounded border border-teal-300 bg-teal-50 px-2 py-1 text-[11px] font-semibold text-teal-700 hover:bg-teal-100 disabled:opacity-40"
                    @click.stop="handleRetryOne(row)"
                  >
                    Coba Lagi
                  </button>
                </div>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <BaseModal
      v-model="detailModalOpen"
      :title="`Detail Sync: ${detailRecord?.local_number ?? ''}`"
      max-width="max-w-2xl"
    >
      <div v-if="detailRecord" class="space-y-3 text-xs">
        <div class="grid grid-cols-2 gap-2 rounded-md bg-slate-100 p-3 text-slate-700">
          <div>
            Client ID:
            <strong class="font-mono text-slate-900">{{ detailRecord.client_request_id }}</strong>
          </div>
          <div>
            Status:
            <span
              class="ml-1 inline-flex rounded-full px-2 py-0.5 text-[11px] font-semibold"
              :class="statusBadgeClass(detailRecord)"
            >
              {{ statusLabel(detailRecord) }}
            </span>
          </div>
          <div>Waktu Lokal: <strong>{{ formatDateTime(detailRecord.occurred_at) }}</strong></div>
          <div>
            Percobaan Jaringan: <strong>{{ detailRecord.retry_count }}x</strong>
          </div>
          <div>
            Total: <strong class="text-slate-900">{{ formatCurrency(detailRecord.total) }}</strong>
          </div>
          <div>
            Bayar / Kembali:
            <strong>{{ formatCurrency(detailRecord.paid) }}</strong> /
            <strong>{{ formatCurrency(detailRecord.change) }}</strong>
          </div>
        </div>

        <div
          v-if="detailRecord.last_error"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 p-3 text-red-800"
        >
          <div class="font-bold">Detail Error:</div>
          <div class="mt-1 whitespace-pre-wrap break-words">{{ detailRecord.last_error }}</div>
        </div>

        <div
          v-if="detailRecord.sync_result_reason"
          class="rounded-md border border-amber-200 bg-amber-50 p-3 text-amber-900"
        >
          <div class="font-bold">Catatan Server (Perlu Dicek):</div>
          <div class="mt-1 whitespace-pre-wrap break-words">
            {{ detailRecord.sync_result_reason }}
          </div>
        </div>

        <div class="max-h-56 overflow-auto rounded-md border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200">
            <thead class="bg-slate-100 font-semibold text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left">Produk</th>
                <th class="px-3 py-2 text-right">Qty</th>
                <th class="px-3 py-2 text-right">Harga Jual</th>
                <th class="px-3 py-2 text-right">Subtotal</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200 bg-white">
              <tr v-for="(it, i) in detailRecord.items" :key="`${it.product_id}-${i}`">
                <td class="px-3 py-2">
                  <div class="font-medium text-slate-900">
                    {{ it.product_name || 'Produk' }}
                  </div>
                  <div class="font-mono text-[10px] text-slate-500">{{ it.product_id }}</div>
                </td>
                <td class="px-3 py-2 text-right">
                  {{ it.qty }} {{ it.unit_label || '' }}
                </td>
                <td class="px-3 py-2 text-right">{{ formatCurrency(it.price) }}</td>
                <td class="px-3 py-2 text-right font-semibold">
                  {{ formatCurrency(it.qty * it.price) }}
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div class="flex justify-end gap-2 pt-1">
          <button
            v-if="detailRecord.status === 'failed' || detailRecord.status === 'pending'"
            type="button"
            :disabled="syncStore.isSyncing || !isOnline"
            class="rounded-md bg-teal-600 px-3 py-1.5 text-xs font-semibold text-white hover:bg-teal-700 disabled:opacity-50"
            @click="handleRetryOne(detailRecord); detailModalOpen = false"
          >
            Coba Lagi Sekarang
          </button>
          <button
            type="button"
            data-autofocus
            class="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click="detailModalOpen = false"
          >
            Tutup (Esc)
          </button>
        </div>
      </div>
    </BaseModal>
  </section>
</template>
