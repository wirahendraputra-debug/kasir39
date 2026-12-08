<script setup lang="ts">
import { computed, reactive, ref, watch } from 'vue'
import { readSheet } from 'read-excel-file/browser'
import BaseModal from '@/components/BaseModal.vue'
import { supabase } from '@/lib/supabase'
import { downloadCsvFile, parseCsvText } from '@/utils/csv'

const props = defineProps<{
  modelValue: boolean
}>()

const emit = defineEmits<{
  'update:modelValue': [value: boolean]
  imported: []
}>()

interface ColumnMapping {
  code: number
  name: number
  category: number
  unit: number
  buy_price: number
  sell_price: number
  min_stock: number
}

interface ValidatedRow {
  rowNumber: number
  code: string
  name: string
  categoryName: string
  unit: string
  buyPrice: number
  sellPrice: number
  minStock: number
  error: string
}

interface FailedRow {
  rowNumber: number
  code: string
  name: string
  reason: string
}

const fileName = ref('')
const headers = ref<string[]>([])
const rawRows = ref<string[][]>([])
const parseError = ref('')

const mapping = reactive<ColumnMapping>({
  code: -1,
  name: -1,
  category: -1,
  unit: -1,
  buy_price: -1,
  sell_price: -1,
  min_stock: -1,
})

const importing = ref(false)
const importDone = ref(false)
const importError = ref('')
const importedCount = ref(0)
const createdCategoriesCount = ref(0)
const failedRows = ref<FailedRow[]>([])

const isOpen = computed({
  get: () => props.modelValue,
  set: (val: boolean) => emit('update:modelValue', val),
})

function resetState() {
  fileName.value = ''
  headers.value = []
  rawRows.value = []
  parseError.value = ''
  mapping.code = -1
  mapping.name = -1
  mapping.category = -1
  mapping.unit = -1
  mapping.buy_price = -1
  mapping.sell_price = -1
  mapping.min_stock = -1
  importing.value = false
  importDone.value = false
  importError.value = ''
  importedCount.value = 0
  createdCategoriesCount.value = 0
  failedRows.value = []
}

watch(
  () => props.modelValue,
  (open) => {
    if (open) resetState()
  }
)

function guessMapping(hdrs: string[]) {
  const normalized = hdrs.map((h) => h.trim().toLowerCase())
  const findCol = (candidates: string[]) =>
    normalized.findIndex((h) => candidates.some((c) => h === c || h.includes(c)))

  mapping.code = findCol(['kode', 'code', 'barcode', 'kd_brg', 'kdbrg'])
  mapping.name = findCol(['nama', 'name', 'nm_brg', 'nmbrg', 'barang', 'produk'])
  mapping.category = findCol(['kategori', 'category', 'kelompok', 'grup'])
  mapping.unit = findCol(['satuan', 'unit', 'stn'])
  mapping.buy_price = findCol(['harga_beli', 'harga beli', 'beli', 'buy_price', 'hpp', 'hrg_beli'])
  mapping.sell_price = findCol(['harga_jual', 'harga jual', 'jual', 'sell_price', 'hrg_jual'])
  mapping.min_stock = findCol(['stok_min', 'stok min', 'min_stock', 'minimal'])
}

async function handleFileChange(event: Event) {
  const input = event.target as HTMLInputElement
  const file = input.files?.[0]
  if (!file) return

  parseError.value = ''
  importDone.value = false
  importError.value = ''
  failedRows.value = []

  try {
    let parsedHeaders: string[] = []
    let parsedRows: string[][] = []

    if (file.name.toLowerCase().endsWith('.xlsx')) {
      const sheetRows = await readSheet(file)
      const nonEmptyRows = sheetRows
        .map((row) =>
          row.map((cell) => (cell === null || cell === undefined ? '' : String(cell).trim()))
        )
        .filter((row) => row.some((cell) => cell !== ''))

      if (nonEmptyRows.length > 0) {
        parsedHeaders = nonEmptyRows[0]
        parsedRows = nonEmptyRows.slice(1)
      }
    } else {
      const text = await file.text()
      const parsed = parseCsvText(text)
      parsedHeaders = parsed.headers
      parsedRows = parsed.rows
    }

    if (parsedHeaders.length === 0 || parsedRows.length === 0) {
      parseError.value = 'File kosong atau hanya berisi header.'
      headers.value = []
      rawRows.value = []
      return
    }

    fileName.value = file.name
    headers.value = parsedHeaders
    rawRows.value = parsedRows
    guessMapping(parsedHeaders)
  } catch {
    parseError.value = 'Gagal membaca file. Pastikan format .xlsx atau .csv valid.'
  }
}

function parseNonNegativeNumber(raw: string, label: string): { value: number; error: string } {
  const trimmed = raw.trim()
  if (!trimmed) return { value: 0, error: '' }

  // Hapus "Rp", spasi, dan pemisah ribuan jika format angka standar
  const cleaned = trimmed.replace(/^rp\.?\s*/i, '').replace(/\s+/g, '')
  const normalized =
    /^\d{1,3}(\.\d{3})+$/.test(cleaned)
      ? cleaned.replace(/\./g, '')
      : /^\d{1,3}(,\d{3})+$/.test(cleaned)
        ? cleaned.replace(/,/g, '')
        : cleaned.replace(',', '.')

  const num = Number(normalized)
  if (Number.isNaN(num)) {
    return { value: 0, error: `${label} bukan angka valid ("${trimmed}")` }
  }
  if (num < 0) {
    return { value: 0, error: `${label} tidak boleh negatif` }
  }
  return { value: num, error: '' }
}

const validatedRows = computed<ValidatedRow[]>(() => {
  if (rawRows.value.length === 0) return []

  const seenCodes = new Set<string>()
  return rawRows.value.map((row, idx) => {
    const rowNumber = idx + 2 // Baris 1 adalah header
    const code = mapping.code >= 0 ? String(row[mapping.code] ?? '').trim() : ''
    const name = mapping.name >= 0 ? String(row[mapping.name] ?? '').trim() : ''
    const categoryName = mapping.category >= 0 ? String(row[mapping.category] ?? '').trim() : ''
    const unitRaw = mapping.unit >= 0 ? String(row[mapping.unit] ?? '').trim() : ''
    const unit = unitRaw || 'pcs'

    const buyParsed =
      mapping.buy_price >= 0
        ? parseNonNegativeNumber(row[mapping.buy_price] ?? '', 'Harga beli')
        : { value: 0, error: '' }
    const sellParsed =
      mapping.sell_price >= 0
        ? parseNonNegativeNumber(row[mapping.sell_price] ?? '', 'Harga jual')
        : { value: 0, error: '' }
    const minStockParsed =
      mapping.min_stock >= 0
        ? parseNonNegativeNumber(row[mapping.min_stock] ?? '', 'Stok minimal')
        : { value: 0, error: '' }

    const errors: string[] = []
    if (!code) errors.push('Kode wajib diisi')
    if (!name) errors.push('Nama wajib diisi')

    const codeKey = code.toLowerCase()
    if (code) {
      if (seenCodes.has(codeKey)) {
        errors.push('Kode duplikat di dalam file CSV')
      } else {
        seenCodes.add(codeKey)
      }
    }

    if (buyParsed.error) errors.push(buyParsed.error)
    if (sellParsed.error) errors.push(sellParsed.error)
    if (minStockParsed.error) errors.push(minStockParsed.error)

    return {
      rowNumber,
      code,
      name,
      categoryName,
      unit,
      buyPrice: buyParsed.value,
      sellPrice: sellParsed.value,
      minStock: minStockParsed.value,
      error: errors.join('; '),
    }
  })
})

const validRows = computed(() => validatedRows.value.filter((r) => !r.error))
const invalidPreviewRows = computed(() => validatedRows.value.filter((r) => Boolean(r.error)))
const previewRows = computed(() => validatedRows.value.slice(0, 10))
const canStartImport = computed(
  () =>
    !importing.value &&
    mapping.code >= 0 &&
    mapping.name >= 0 &&
    validRows.value.length > 0 &&
    !importDone.value
)

async function ensureCategories(rows: ValidatedRow[]): Promise<Map<string, string>> {
  const { data: existing, error: fetchErr } = await supabase
    .from('categories')
    .select('id, name')

  if (fetchErr) {
    throw new Error('Gagal memuat daftar kategori.')
  }

  const categoryMap = new Map<string, string>()
  for (const cat of existing ?? []) {
    categoryMap.set(cat.name.trim().toLowerCase(), cat.id)
  }

  const newNamesByKey = new Map<string, string>()
  for (const row of rows) {
    const clean = row.categoryName.trim()
    if (!clean) continue
    const key = clean.toLowerCase()
    if (!categoryMap.has(key) && !newNamesByKey.has(key)) {
      newNamesByKey.set(key, clean)
    }
  }

  if (newNamesByKey.size > 0) {
    const toInsert = Array.from(newNamesByKey.values()).map((name) => ({ name }))
    const { data: inserted, error: insertErr } = await supabase
      .from('categories')
      .insert(toInsert)
      .select('id, name')

    if (insertErr) {
      throw new Error('Gagal membuat kategori baru secara otomatis.')
    }

    for (const cat of inserted ?? []) {
      categoryMap.set(cat.name.trim().toLowerCase(), cat.id)
    }
    createdCategoriesCount.value = inserted?.length ?? 0
  }

  return categoryMap
}

async function runImport() {
  if (!canStartImport.value) return

  importing.value = true
  importError.value = ''
  importedCount.value = 0
  createdCategoriesCount.value = 0

  const failures: FailedRow[] = invalidPreviewRows.value.map((r) => ({
    rowNumber: r.rowNumber,
    code: r.code,
    name: r.name,
    reason: r.error,
  }))

  try {
    const categoryMap = await ensureCategories(validRows.value)
    const BATCH_SIZE = 50
    const rowsToInsert = validRows.value

    for (let i = 0; i < rowsToInsert.length; i += BATCH_SIZE) {
      const batch = rowsToInsert.slice(i, i + BATCH_SIZE)
      const payload = batch.map((r) => ({
        code: r.code,
        name: r.name,
        category_id: r.categoryName ? categoryMap.get(r.categoryName.toLowerCase()) ?? null : null,
        unit: r.unit,
        buy_price: r.buyPrice,
        sell_price: r.sellPrice,
        min_stock: r.minStock,
      }))

      const { error } = await supabase.from('products').insert(payload)
      if (!error) {
        importedCount.value += batch.length
        continue
      }

      // Jika batch gagal (misal ada 1 kode duplikat di database), coba per baris agar baris valid tetap masuk
      for (let j = 0; j < batch.length; j++) {
        const row = batch[j]
        const { error: singleErr } = await supabase.from('products').insert(payload[j])
        if (!singleErr) {
          importedCount.value += 1
        } else {
          failures.push({
            rowNumber: row.rowNumber,
            code: row.code,
            name: row.name,
            reason:
              singleErr.code === '23505'
                ? 'Kode / barcode sudah ada di database'
                : 'Gagal disimpan ke database',
          })
        }
      }
    }

    failures.sort((a, b) => a.rowNumber - b.rowNumber)
    failedRows.value = failures
    importDone.value = true
    if (importedCount.value > 0 || createdCategoriesCount.value > 0) {
      emit('imported')
    }
  } catch (err) {
    importError.value =
      err instanceof Error ? err.message : 'Terjadi kesalahan saat mengimpor data.'
  } finally {
    importing.value = false
  }
}

function downloadTemplateXlsx() {
  const link = document.createElement('a')
  link.href = '/template-impor-produk.xlsx'
  link.download = 'template-impor-produk.xlsx'
  link.click()
}

function downloadFailedCsv() {
  if (failedRows.value.length === 0) return
  downloadCsvFile('laporan-gagal-impor-produk.csv', [
    ['Baris CSV', 'Kode', 'Nama', 'Alasan Gagal'],
    ...failedRows.value.map((f) => [f.rowNumber, f.code, f.name, f.reason]),
  ])
}
</script>

<template>
  <BaseModal v-model="isOpen" title="Impor Produk dari Excel / CSV" max-width="max-w-4xl">
    <div class="space-y-4">
      <div class="rounded-md border border-slate-200 bg-slate-50 p-3 text-xs text-slate-700">
        <div class="flex flex-wrap items-center justify-between gap-2">
          <p class="font-semibold text-slate-900">Catatan impor:</p>
          <button
            type="button"
            class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-semibold text-slate-700 hover:bg-slate-100"
            @click="downloadTemplateXlsx"
          >
            Unduh Template (.xlsx)
          </button>
        </div>
        <ul class="mt-1 list-disc space-y-0.5 pl-4">
          <li>Mendukung file Excel (<code>.xlsx</code>) maupun CSV (<code>.csv</code>).</li>
          <li>Kode barang disimpan sebagai teks (angka nol di depan seperti <code>00123</code> tidak hilang).</li>
          <li>Kolom stok diabaikan (stok awal diatur lewat barang masuk / penyesuaian stok).</li>
          <li>Kategori yang belum ada akan dibuat otomatis.</li>
        </ul>
      </div>

      <div>
        <label for="csv-file" class="block text-sm font-medium text-slate-700">
          Pilih File Excel (.xlsx) atau CSV (.csv)
        </label>
        <input
          id="csv-file"
          data-autofocus
          type="file"
          accept=".xlsx,.csv,text/csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
          class="mt-1 block w-full text-sm text-slate-700 file:mr-3 file:rounded-md file:border file:border-slate-300 file:bg-white file:px-3 file:py-1.5 file:text-xs file:font-semibold file:text-slate-700 hover:file:bg-slate-100"
          @change="handleFileChange"
        />
        <p v-if="fileName" class="mt-1 text-xs text-slate-600">
          File: <strong>{{ fileName }}</strong> ({{ rawRows.length }} baris data)
        </p>
      </div>

      <div
        v-if="parseError"
        role="alert"
        class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
      >
        {{ parseError }}
      </div>

      <div
        v-if="importError"
        role="alert"
        class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
      >
        {{ importError }}
      </div>

      <template v-if="headers.length > 0 && !importDone">
        <div>
          <h4 class="mb-2 text-sm font-semibold text-slate-900">Pemetaan Kolom</h4>
          <div class="grid grid-cols-2 gap-3 sm:grid-cols-4">
            <div>
              <label class="block text-xs font-medium text-slate-700">
                Kode / Barcode <span class="text-red-600">*</span>
              </label>
              <select
                v-model.number="mapping.code"
                class="mt-1 w-full rounded border border-slate-300 bg-white px-2 py-1.5 text-xs"
              >
                <option :value="-1">-- Pilih Kolom --</option>
                <option v-for="(h, idx) in headers" :key="idx" :value="idx">{{ h }}</option>
              </select>
            </div>

            <div>
              <label class="block text-xs font-medium text-slate-700">
                Nama Produk <span class="text-red-600">*</span>
              </label>
              <select
                v-model.number="mapping.name"
                class="mt-1 w-full rounded border border-slate-300 bg-white px-2 py-1.5 text-xs"
              >
                <option :value="-1">-- Pilih Kolom --</option>
                <option v-for="(h, idx) in headers" :key="idx" :value="idx">{{ h }}</option>
              </select>
            </div>

            <div>
              <label class="block text-xs font-medium text-slate-700">Kategori</label>
              <select
                v-model.number="mapping.category"
                class="mt-1 w-full rounded border border-slate-300 bg-white px-2 py-1.5 text-xs"
              >
                <option :value="-1">-- Abaikan --</option>
                <option v-for="(h, idx) in headers" :key="idx" :value="idx">{{ h }}</option>
              </select>
            </div>

            <div>
              <label class="block text-xs font-medium text-slate-700">Satuan (default: pcs)</label>
              <select
                v-model.number="mapping.unit"
                class="mt-1 w-full rounded border border-slate-300 bg-white px-2 py-1.5 text-xs"
              >
                <option :value="-1">-- Default pcs --</option>
                <option v-for="(h, idx) in headers" :key="idx" :value="idx">{{ h }}</option>
              </select>
            </div>

            <div>
              <label class="block text-xs font-medium text-slate-700">Harga Beli</label>
              <select
                v-model.number="mapping.buy_price"
                class="mt-1 w-full rounded border border-slate-300 bg-white px-2 py-1.5 text-xs"
              >
                <option :value="-1">-- Default 0 --</option>
                <option v-for="(h, idx) in headers" :key="idx" :value="idx">{{ h }}</option>
              </select>
            </div>

            <div>
              <label class="block text-xs font-medium text-slate-700">Harga Jual</label>
              <select
                v-model.number="mapping.sell_price"
                class="mt-1 w-full rounded border border-slate-300 bg-white px-2 py-1.5 text-xs"
              >
                <option :value="-1">-- Default 0 --</option>
                <option v-for="(h, idx) in headers" :key="idx" :value="idx">{{ h }}</option>
              </select>
            </div>

            <div>
              <label class="block text-xs font-medium text-slate-700">Stok Minimal</label>
              <select
                v-model.number="mapping.min_stock"
                class="mt-1 w-full rounded border border-slate-300 bg-white px-2 py-1.5 text-xs"
              >
                <option :value="-1">-- Default 0 --</option>
                <option v-for="(h, idx) in headers" :key="idx" :value="idx">{{ h }}</option>
              </select>
            </div>
          </div>
        </div>

        <div>
          <div class="mb-2 flex flex-wrap items-center justify-between gap-2 text-xs">
            <span class="font-semibold text-slate-900">
              Pratinjau (10 baris pertama dari {{ validatedRows.length }} baris)
            </span>
            <div class="flex items-center gap-3">
              <span class="font-medium text-emerald-700">Valid: {{ validRows.length }}</span>
              <span class="font-medium text-red-700">
                Tidak valid: {{ invalidPreviewRows.length }}
              </span>
            </div>
          </div>

          <div class="max-h-56 overflow-auto rounded border border-slate-200">
            <table class="min-w-full divide-y divide-slate-200 text-xs">
              <thead class="bg-slate-100 text-left font-semibold text-slate-700">
                <tr>
                  <th class="px-2.5 py-1.5">Baris</th>
                  <th class="px-2.5 py-1.5">Kode</th>
                  <th class="px-2.5 py-1.5">Nama</th>
                  <th class="px-2.5 py-1.5">Kategori</th>
                  <th class="px-2.5 py-1.5">Satuan</th>
                  <th class="px-2.5 py-1.5 text-right">Beli</th>
                  <th class="px-2.5 py-1.5 text-right">Jual</th>
                  <th class="px-2.5 py-1.5">Status</th>
                </tr>
              </thead>
              <tbody class="divide-y divide-slate-200 bg-white">
                <tr
                  v-for="row in previewRows"
                  :key="row.rowNumber"
                  :class="row.error ? 'bg-red-50' : ''"
                >
                  <td class="px-2.5 py-1.5 text-slate-500">{{ row.rowNumber }}</td>
                  <td class="px-2.5 py-1.5 font-mono">{{ row.code || '-' }}</td>
                  <td class="px-2.5 py-1.5">{{ row.name || '-' }}</td>
                  <td class="px-2.5 py-1.5">{{ row.categoryName || '-' }}</td>
                  <td class="px-2.5 py-1.5">{{ row.unit }}</td>
                  <td class="px-2.5 py-1.5 text-right">{{ row.buyPrice }}</td>
                  <td class="px-2.5 py-1.5 text-right">{{ row.sellPrice }}</td>
                  <td class="px-2.5 py-1.5">
                    <span v-if="row.error" class="font-medium text-red-700">{{ row.error }}</span>
                    <span v-else class="font-medium text-emerald-700">Siap</span>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </template>

      <div v-if="importDone" class="space-y-3">
        <div class="rounded-md border border-emerald-200 bg-emerald-50 p-3 text-sm text-emerald-900">
          Impor selesai: <strong>{{ importedCount }}</strong> produk berhasil diimpor,
          <strong>{{ createdCategoriesCount }}</strong> kategori baru dibuat,
          <strong>{{ failedRows.length }}</strong> baris gagal.
        </div>

        <div v-if="failedRows.length > 0" class="space-y-2">
          <div class="flex items-center justify-between">
            <h4 class="text-sm font-semibold text-red-700">Laporan Baris Gagal</h4>
            <button
              type="button"
              class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
              @click="downloadFailedCsv"
            >
              Unduh Laporan Gagal (.csv)
            </button>
          </div>

          <div class="max-h-48 overflow-auto rounded border border-red-200">
            <table class="min-w-full divide-y divide-red-200 text-xs">
              <thead class="bg-red-50 text-left font-semibold text-red-800">
                <tr>
                  <th class="px-2.5 py-1.5">Baris CSV</th>
                  <th class="px-2.5 py-1.5">Kode</th>
                  <th class="px-2.5 py-1.5">Nama</th>
                  <th class="px-2.5 py-1.5">Alasan Gagal</th>
                </tr>
              </thead>
              <tbody class="divide-y divide-red-100 bg-white">
                <tr v-for="fail in failedRows" :key="fail.rowNumber">
                  <td class="px-2.5 py-1.5 text-slate-600">{{ fail.rowNumber }}</td>
                  <td class="px-2.5 py-1.5 font-mono">{{ fail.code || '-' }}</td>
                  <td class="px-2.5 py-1.5">{{ fail.name || '-' }}</td>
                  <td class="px-2.5 py-1.5 text-red-700">{{ fail.reason }}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </div>

      <div class="flex justify-end gap-2 border-t border-slate-200 pt-3">
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
          @click="isOpen = false"
        >
          Tutup (Esc)
        </button>
        <button
          v-if="headers.length > 0 && !importDone"
          type="button"
          :disabled="!canStartImport"
          class="rounded-md bg-blue-600 px-4 py-2 text-sm font-semibold text-white hover:bg-blue-700 disabled:cursor-not-allowed disabled:opacity-50"
          @click="runImport"
        >
          {{ importing ? 'Mengimpor...' : `Impor ${validRows.length} Produk Valid` }}
        </button>
      </div>
    </div>
  </BaseModal>
</template>

