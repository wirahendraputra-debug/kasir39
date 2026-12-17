import Dexie, { type EntityTable } from 'dexie'
import type { Category } from '@/types/category'
import type { Customer } from '@/types/customer'
import type { Product } from '@/types/product'
import type { PaymentMethod } from '@/types/sale'
import type { PendingSaleRecord } from '@/types/sync'

export interface OfflineCategory extends Category {
  updated_at?: string
}

export interface OfflineProduct extends Product {
  updated_at?: string
}

export interface OfflineMeta {
  key: string
  value: unknown
}

class KasirOfflineDatabase extends Dexie {
  products!: EntityTable<OfflineProduct, 'id'>
  categories!: EntityTable<OfflineCategory, 'id'>
  customers!: EntityTable<Customer, 'id'>
  payment_methods!: EntityTable<PaymentMethod, 'id'>
  pending_sales!: EntityTable<PendingSaleRecord, 'client_request_id'>
  meta!: EntityTable<OfflineMeta, 'key'>

  constructor() {
    super('kasir_warung_dexie')
    this.version(1).stores({
      products: 'id, code, name, category_id, is_active, updated_at',
      categories: 'id, name, is_active, updated_at',
      pending_sales: 'client_request_id, status, occurred_at',
      meta: 'key',
    })
    this.version(2)
      .stores({
        products: 'id, code, name, category_id, is_active, updated_at',
        categories: 'id, name, is_active, updated_at',
        payment_methods: 'id, code, sort_order, is_active',
        pending_sales: 'client_request_id, status, occurred_at',
        meta: 'key',
      })
      .upgrade((tx) =>
        tx
          .table('pending_sales')
          .toCollection()
          .modify((row: PendingSaleRecord) => {
            if (!row.payment_method_code) {
              row.payment_method_code = 'tunai'
            }
            if (row.payment_reference === undefined) {
              row.payment_reference = ''
            }
          })
      )
    this.version(3).stores({
      products: 'id, code, name, category_id, is_active, updated_at',
      categories: 'id, name, is_active, updated_at',
      customers: 'id, member_code, name, phone, is_member, is_active',
      payment_methods: 'id, code, sort_order, is_active',
      pending_sales: 'client_request_id, status, occurred_at',
      meta: 'key',
    })
  }
}

export const offlineDb = new KasirOfflineDatabase()

export async function requestPersistentStorage(): Promise<boolean> {
  try {
    if (typeof navigator !== 'undefined' && navigator.storage?.persist) {
      return await navigator.storage.persist()
    }
  } catch {
    // Abaikan jika browser tidak mendukung storage.persist()
  }
  return false
}

export async function ensureOfflineStorageReady(): Promise<{ ok: boolean; error: string }> {
  if (typeof indexedDB === 'undefined') {
    return {
      ok: false,
      error: 'Browser tidak mendukung penyimpanan lokal (IndexedDB). Transaksi tidak dapat disimpan.',
    }
  }
  try {
    await offlineDb.open()
    return { ok: true, error: '' }
  } catch (err) {
    const msg = err instanceof Error ? err.message : ''
    return {
      ok: false,
      error:
        'Penyimpanan lokal (IndexedDB) gagal dibuka — kemungkinan disk penuh atau diblokir oleh mode privat browser. ' +
        (msg ? `Detail: ${msg}` : ''),
    }
  }
}

export async function getMetaValue<T>(key: string, fallback: T): Promise<T> {
  const row = await offlineDb.meta.get(key)
  if (!row || row.value === undefined) return fallback
  return row.value as T
}

export async function setMetaValue<T>(key: string, value: T): Promise<void> {
  const plainValue =
    value !== null && typeof value === 'object'
      ? (JSON.parse(JSON.stringify(value)) as T)
      : value
  await offlineDb.meta.put({ key, value: plainValue })
}

export function formatMakassarYmd(date = new Date()): string {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Makassar',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(date)
  return parts.replace(/-/g, '')
}

/**
 * Menghasilkan nomor struk lokal unik per hari dengan format PC1-YYYYMMDD-0001.
 * Counter harian disimpan secara atomik di tabel Dexie `meta`.
 */
export async function nextLocalReceiptNumber(date = new Date()): Promise<string> {
  const ymd = formatMakassarYmd(date)
  const metaKey = `receipt_counter_${ymd}`

  const nextSeq = await offlineDb.transaction('rw', offlineDb.meta, async () => {
    const existing = await offlineDb.meta.get(metaKey)
    const current = typeof existing?.value === 'number' ? existing.value : 0
    const next = current + 1
    await offlineDb.meta.put({ key: metaKey, value: next })
    return next
  })

  return `PC1-${ymd}-${String(nextSeq).padStart(4, '0')}`
}

const LAST_OWNER_ID_META_KEY = 'last_outlet_owner_id'

/**
 * Memastikan cache lokal (produk, kategori, satuan, metode bayar, pelanggan)
 * terisolasi per akun/outlet Supabase. Jika user berganti akun di perangkat yang sama,
 * cache master milik akun sebelumnya dibersihkan agar tidak tercampur.
 */
export async function ensureOutletCacheIsolation(ownerId: string | null | undefined): Promise<boolean> {
  if (!ownerId) return false
  try {
    await offlineDb.open()
    const row = await offlineDb.meta.get(LAST_OWNER_ID_META_KEY)
    const prevOwnerId = typeof row?.value === 'string' ? row.value : null
    if (prevOwnerId === ownerId) {
      return false
    }

    await offlineDb.transaction(
      'rw',
      [
        offlineDb.categories,
        offlineDb.products,
        offlineDb.payment_methods,
        offlineDb.customers,
        offlineDb.meta,
      ],
      async () => {
        await Promise.all([
          offlineDb.categories.clear(),
          offlineDb.products.clear(),
          offlineDb.payment_methods.clear(),
          offlineDb.customers.clear(),
          offlineDb.meta.clear(),
        ])
        await offlineDb.meta.put({ key: LAST_OWNER_ID_META_KEY, value: ownerId })
      }
    )
    return true
  } catch {
    return false
  }
}
