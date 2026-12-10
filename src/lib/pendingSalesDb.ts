import { offlineDb } from '@/lib/offlineDb'
import type { PendingSaleRecord } from '@/types/sync'

const THIRTY_DAYS_MS = 30 * 24 * 60 * 60 * 1000

export async function getAllPendingSales(): Promise<PendingSaleRecord[]> {
  try {
    const rows = await offlineDb.pending_sales.orderBy('occurred_at').toArray()
    return rows
  } catch {
    return []
  }
}

export async function getPendingSale(clientRequestId: string): Promise<PendingSaleRecord | null> {
  try {
    const row = await offlineDb.pending_sales.get(clientRequestId)
    return row ?? null
  } catch {
    return null
  }
}

export async function putPendingSale(record: PendingSaleRecord): Promise<void> {
  await offlineDb.pending_sales.put(record)
}

export async function updatePendingSale(
  clientRequestId: string,
  patch: Partial<PendingSaleRecord>
): Promise<PendingSaleRecord | null> {
  const existing = await getPendingSale(clientRequestId)
  if (!existing) return null
  const updated: PendingSaleRecord = { ...existing, ...patch }
  await putPendingSale(updated)
  return updated
}

export async function deletePendingSale(clientRequestId: string): Promise<void> {
  await offlineDb.pending_sales.delete(clientRequestId)
}

/**
 * Menghapus transaksi berstatus 'synced' yang sudah lebih dari 30 hari.
 * Transaksi 'pending', 'syncing', dan 'failed' TIDAK pernah dihapus otomatis.
 */
export async function cleanupOldSyncedSales(nowMs = Date.now()): Promise<number> {
  const all = await getAllPendingSales()
  const cutoff = nowMs - THIRTY_DAYS_MS
  let deleted = 0

  for (const row of all) {
    if (row.status !== 'synced') continue
    const refTime = Date.parse(row.synced_at || row.occurred_at)
    if (!Number.isNaN(refTime) && refTime < cutoff) {
      await deletePendingSale(row.client_request_id)
      deleted += 1
    }
  }

  return deleted
}
