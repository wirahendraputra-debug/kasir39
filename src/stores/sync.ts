import { computed, ref } from 'vue'
import { defineStore } from 'pinia'
import {
  cleanupOldSyncedSales,
  getAllPendingSales,
  getPendingSale,
  putPendingSale,
  updatePendingSale,
} from '@/lib/pendingSalesDb'
import { supabase } from '@/lib/supabase'
import type { PendingSaleItem, PendingSaleRecord } from '@/types/sync'

const RETRY_DELAYS_MS = [5_000, 30_000, 120_000, 300_000]
const SYNC_INTERVAL_MS = 30_000
const TWENTY_FOUR_HOURS_MS = 24 * 60 * 60 * 1000

interface SyncSaleRpcResult {
  sale_id?: string
  number?: string
  local_number?: string | null
  duplicate?: boolean
  status?: 'ok' | 'perlu_dicek'
  needs_check?: boolean
  reason?: string | null
}

function isNetworkError(error: unknown): boolean {
  if (typeof navigator !== 'undefined' && !navigator.onLine) return true
  if (!error || typeof error !== 'object') return false

  const errObj = error as { code?: string; message?: string; status?: number }
  // Jika ada kode SQL / PostgREST yang jelas dari server, ini bukan error jaringan
  if (errObj.code && typeof errObj.code === 'string' && errObj.code.length > 0) {
    return false
  }
  if (typeof errObj.status === 'number' && errObj.status >= 400 && errObj.status < 500) {
    return false
  }

  const msg = String(errObj.message ?? '').toLowerCase()
  return (
    msg.includes('failed to fetch') ||
    msg.includes('networkerror') ||
    msg.includes('network request failed') ||
    msg.includes('load failed') ||
    msg.includes('err_internet_disconnected') ||
    msg.includes('err_network') ||
    msg.includes('fetch') ||
    msg.includes('timeout') ||
    msg.includes('aborted')
  )
}

function isBrowserOnline(): boolean {
  return typeof navigator === 'undefined' ? true : navigator.onLine
}

export const useSyncStore = defineStore('sync', () => {
  const records = ref<PendingSaleRecord[]>([])
  const isSyncing = ref(false)
  const initialized = ref(false)
  const lastSyncAt = ref<string | null>(null)

  let workerStarted = false
  let intervalId: ReturnType<typeof setInterval> | null = null
  let retryTimerId: ReturnType<typeof setTimeout> | null = null
  let syncPromise: Promise<void> | null = null

  const unsyncedCount = computed(
    () => records.value.filter((r) => r.status !== 'synced').length
  )
  const pendingCount = computed(
    () => records.value.filter((r) => r.status === 'pending' || r.status === 'syncing').length
  )
  const failedCount = computed(
    () => records.value.filter((r) => r.status === 'failed').length
  )
  const needsCheckCount = computed(
    () =>
      records.value.filter((r) => r.status === 'synced' && r.sync_result_status === 'perlu_dicek')
        .length
  )
  const stalePendingCount = computed(() => {
    const cutoff = Date.now() - TWENTY_FOUR_HOURS_MS
    return records.value.filter((r) => {
      if (r.status !== 'pending' && r.status !== 'syncing') return false
      const ts = Date.parse(r.occurred_at)
      return !Number.isNaN(ts) && ts < cutoff
    }).length
  })

  async function refreshRecords() {
    records.value = await getAllPendingSales()
  }

  function scheduleNextRetryTimer() {
    if (retryTimerId) {
      clearTimeout(retryTimerId)
      retryTimerId = null
    }
    if (!isBrowserOnline()) return

    const now = Date.now()
    const nextTimes = records.value
      .filter((r) => r.status === 'pending' && typeof r.next_retry_at === 'number')
      .map((r) => r.next_retry_at as number)

    if (nextTimes.length === 0) return

    const earliest = Math.min(...nextTimes)
    const waitMs = Math.max(earliest - now, 500)
    retryTimerId = setTimeout(() => {
      syncNow({ force: false })
    }, waitMs)
  }

  async function patchLocalRecord(clientRequestId: string, patch: Partial<PendingSaleRecord>) {
    const updated = await updatePendingSale(clientRequestId, patch)
    if (updated) {
      const idx = records.value.findIndex((r) => r.client_request_id === clientRequestId)
      if (idx >= 0) {
        records.value[idx] = updated
      } else {
        await refreshRecords()
      }
    }
  }

  async function sendSingleSale(item: PendingSaleRecord): Promise<'ok' | 'network_error' | 'server_error'> {
    if (!isBrowserOnline()) {
      return 'network_error'
    }

    await patchLocalRecord(item.client_request_id, {
      status: 'syncing',
      last_error: '',
    })

    try {
      const payloadItems = item.items.map((it) => ({
        product_id: it.product_id,
        item_name: it.item_name ?? it.product_name ?? '',
        qty: Number(it.qty),
        price: Number(it.price),
        buy_price: Number(it.buy_price),
        discount_amount: Number(it.discount_amount ?? 0),
        note: it.note ?? '',
        is_manual: Boolean(it.is_manual),
        is_service: Boolean(it.is_service),
      }))

      const { data, error } = await supabase.rpc('sync_sale', {
        p_client_request_id: item.client_request_id,
        p_local_number: item.local_number,
        p_occurred_at: item.occurred_at,
        p_items: payloadItems,
        p_total: Number(item.total),
        p_paid: Number(item.paid),
        p_change: Number(item.change),
        p_payment_method_code: item.payment_method_code || 'tunai',
        p_payment_reference: item.payment_reference || '',
        p_customer_id: item.customer_id || null,
        p_points_redeemed: Number(item.points_redeemed ?? 0),
        p_member_discount_amount: Number(item.member_discount_amount ?? 0),
        p_points_discount_amount: Number(item.points_discount_amount ?? 0),
        p_subtotal: item.subtotal !== undefined ? Number(item.subtotal) : Number(item.total),
      })

      if (error) {
        if (isNetworkError(error)) {
          const nextRetryCount = item.retry_count + 1
          const delayMs =
            RETRY_DELAYS_MS[Math.min(nextRetryCount - 1, RETRY_DELAYS_MS.length - 1)]
          await patchLocalRecord(item.client_request_id, {
            status: 'pending',
            retry_count: nextRetryCount,
            next_retry_at: Date.now() + delayMs,
            last_error: 'Koneksi terputus / gagal menghubungi server.',
          })
          return 'network_error'
        }

        await patchLocalRecord(item.client_request_id, {
          status: 'failed',
          next_retry_at: null,
          last_error: error.message || 'Server menolak sinkronisasi transaksi.',
        })
        return 'server_error'
      }

      const res = (data ?? {}) as SyncSaleRpcResult
      await patchLocalRecord(item.client_request_id, {
        status: 'synced',
        next_retry_at: null,
        last_error: '',
        server_sale_id: res.sale_id,
        server_number: res.number ?? item.local_number,
        sync_result_status: res.status ?? (res.needs_check ? 'perlu_dicek' : 'ok'),
        sync_result_reason: res.reason ?? '',
        synced_at: new Date().toISOString(),
      })
      return 'ok'
    } catch (err) {
      if (isNetworkError(err)) {
        const nextRetryCount = item.retry_count + 1
        const delayMs =
          RETRY_DELAYS_MS[Math.min(nextRetryCount - 1, RETRY_DELAYS_MS.length - 1)]
        await patchLocalRecord(item.client_request_id, {
          status: 'pending',
          retry_count: nextRetryCount,
          next_retry_at: Date.now() + delayMs,
          last_error: 'Koneksi terputus / gagal menghubungi server.',
        })
        return 'network_error'
      }

      const msg = err instanceof Error ? err.message : 'Terjadi kesalahan saat sinkronisasi.'
      await patchLocalRecord(item.client_request_id, {
        status: 'failed',
        next_retry_at: null,
        last_error: msg,
      })
      return 'server_error'
    }
  }

  async function runSyncLoop(force: boolean): Promise<void> {
    if (!isBrowserOnline()) return

    await refreshRecords()
    await cleanupOldSyncedSales()
    await refreshRecords()

    const now = Date.now()
    const queue = records.value
      .filter((r) => {
        if (r.status !== 'pending') return false
        if (force) return true
        return r.next_retry_at === null || r.next_retry_at <= now
      })
      .sort((a, b) => a.occurred_at.localeCompare(b.occurred_at))

    if (queue.length === 0) {
      scheduleNextRetryTimer()
      return
    }

    isSyncing.value = true
    try {
      for (const item of queue) {
        if (!isBrowserOnline()) break

        const outcome = await sendSingleSale(item)
        if (outcome === 'network_error') {
          // Berhenti jika koneksi putus di tengah jalan
          break
        }
      }
      lastSyncAt.value = new Date().toISOString()
    } finally {
      isSyncing.value = false
      scheduleNextRetryTimer()
    }
  }

  function syncNow(options: { force?: boolean } = {}): Promise<void> {
    if (syncPromise) return syncPromise
    syncPromise = runSyncLoop(Boolean(options.force)).finally(() => {
      syncPromise = null
    })
    return syncPromise
  }

  async function retryItem(clientRequestId: string): Promise<void> {
    await patchLocalRecord(clientRequestId, {
      status: 'pending',
      next_retry_at: null,
      last_error: '',
    })
    await syncNow({ force: true })
  }

  async function retryAllFailed(): Promise<void> {
    await refreshRecords()
    for (const item of records.value) {
      if (item.status === 'failed') {
        await patchLocalRecord(item.client_request_id, {
          status: 'pending',
          next_retry_at: null,
          last_error: '',
        })
      }
    }
    await syncNow({ force: true })
  }

  async function enqueuePendingSale(input: {
    client_request_id: string
    local_number: string
    occurred_at?: string
    items: PendingSaleItem[]
    total: number
    paid: number
    change: number
    payment_method_code?: string
    payment_reference?: string
  }): Promise<PendingSaleRecord> {
    const nowIso = new Date().toISOString()
    const record: PendingSaleRecord = {
      client_request_id: input.client_request_id,
      local_number: input.local_number,
      occurred_at: input.occurred_at ?? nowIso,
      items: input.items,
      total: input.total,
      paid: input.paid,
      change: input.change,
      payment_method_code: input.payment_method_code || 'tunai',
      payment_reference: input.payment_reference || '',
      status: 'pending',
      retry_count: 0,
      next_retry_at: null,
      last_error: '',
      created_at: nowIso,
    }
    await putPendingSale(record)
    await refreshRecords()
    // Jalankan sync di latar belakang tanpa memblokir pemanggil (non-blocking)
    if (isBrowserOnline()) {
      void syncNow({ force: true })
    }
    return record
  }

  function handleWindowOnline() {
    void syncNow({ force: true })
  }

  async function startWorker() {
    if (workerStarted) return
    workerStarted = true

    await cleanupOldSyncedSales()
    await refreshRecords()

    // Pulihkan item yang tertinggal status 'syncing' akibat tab ditutup tiba-tiba
    for (const row of records.value) {
      if (row.status === 'syncing') {
        await patchLocalRecord(row.client_request_id, {
          status: 'pending',
          next_retry_at: null,
        })
      }
    }

    initialized.value = true

    if (typeof window !== 'undefined') {
      window.addEventListener('online', handleWindowOnline)
      intervalId = setInterval(() => {
        if (isBrowserOnline() && pendingCount.value > 0) {
          void syncNow({ force: false })
        }
      }, SYNC_INTERVAL_MS)
    }

    if (isBrowserOnline() && pendingCount.value > 0) {
      void syncNow({ force: false })
    } else {
      scheduleNextRetryTimer()
    }
  }

  function stopWorker() {
    if (!workerStarted) return
    workerStarted = false
    if (typeof window !== 'undefined') {
      window.removeEventListener('online', handleWindowOnline)
    }
    if (intervalId) {
      clearInterval(intervalId)
      intervalId = null
    }
    if (retryTimerId) {
      clearTimeout(retryTimerId)
      retryTimerId = null
    }
  }

  function getExportableQueue(): PendingSaleRecord[] {
    return records.value.filter((r) => r.status === 'pending' || r.status === 'failed')
  }

  async function importQueueRecords(
    rawList: unknown
  ): Promise<{ imported: number; skipped: number }> {
    if (!Array.isArray(rawList)) {
      throw new Error('Format file JSON tidak valid (harus berupa daftar transaksi).')
    }

    let imported = 0
    let skipped = 0

    for (const raw of rawList) {
      if (!raw || typeof raw !== 'object') {
        skipped += 1
        continue
      }
      const item = raw as Partial<PendingSaleRecord>
      if (
        typeof item.client_request_id !== 'string' ||
        !item.client_request_id.trim() ||
        !Array.isArray(item.items) ||
        item.items.length === 0
      ) {
        skipped += 1
        continue
      }

      const existing = await getPendingSale(item.client_request_id)
      if (existing) {
        skipped += 1
        continue
      }

      const nowIso = new Date().toISOString()
      const cleanRecord: PendingSaleRecord = {
        client_request_id: item.client_request_id,
        local_number: String(item.local_number || `IMP-${Date.now()}`),
        occurred_at: String(item.occurred_at || nowIso),
        items: item.items.map((it) => ({
          product_id: String(it.product_id),
          product_name: it.product_name ? String(it.product_name) : undefined,
          unit_label: it.unit_label ? String(it.unit_label) : undefined,
          qty: Number(it.qty) || 0,
          price: Number(it.price) || 0,
          buy_price: Number(it.buy_price) || 0,
        })),
        total: Number(item.total) || 0,
        paid: Number(item.paid) || 0,
        change: Number(item.change) || 0,
        status: item.status === 'failed' ? 'failed' : 'pending',
        retry_count: Number(item.retry_count) || 0,
        next_retry_at: null,
        last_error: String(item.last_error || ''),
        created_at: String(item.created_at || nowIso),
      }

      await putPendingSale(cleanRecord)
      imported += 1
    }

    await refreshRecords()
    return { imported, skipped }
  }

  return {
    records,
    isSyncing,
    initialized,
    lastSyncAt,
    unsyncedCount,
    pendingCount,
    failedCount,
    needsCheckCount,
    stalePendingCount,
    refreshRecords,
    syncNow,
    retryItem,
    retryAllFailed,
    enqueuePendingSale,
    getExportableQueue,
    importQueueRecords,
    startWorker,
    stopWorker,
  }
})
