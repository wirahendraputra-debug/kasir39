<script setup lang="ts">
import { computed, nextTick, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import BaseModal from '@/components/BaseModal.vue'
import DataTable, { type TableColumn } from '@/components/DataTable.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { fetchAllPages } from '@/utils/supabasePagination'
import type { Account, Journal, JournalSourceType } from '@/types/accounting'

const PAGE_SIZE = 20

const SOURCE_LABELS: Record<JournalSourceType, string> = {
  manual: 'Manual',
  sale: 'Penjualan',
  purchase: 'Pembelian',
  supplier_payment: 'Bayar Hutang',
  stock_adjustment: 'Penyesuaian Stok',
  cash_in: 'Kas Masuk',
  cash_out: 'Kas Keluar',
  cash_transfer: 'Transfer Kas',
  opening_balance: 'Saldo Awal',
  closing: 'Tutup Buku',
  reversal: 'Pembalikan',
}

const columns: TableColumn[] = [
  { key: 'number', label: 'No. Jurnal', width: 'w-36' },
  { key: 'journal_date', label: 'Tanggal', width: 'w-28' },
  { key: 'source_type', label: 'Sumber', width: 'w-32' },
  { key: 'description', label: 'Deskripsi' },
  { key: 'total', label: 'Nominal', width: 'w-32', align: 'right' },
  { key: 'status', label: 'Keterangan', width: 'w-44' },
]

const route = useRoute()
const router = useRouter()
const { showToast } = useToast()

const journals = ref<(Journal & { id: string; totalAmount: number })[]>([])
const accounts = ref<Account[]>([])
const loading = ref(false)
const totalRows = ref(0)
const currentPage = ref(1)
const selectedIndex = ref(0)

// Filter
const dateFrom = ref('')
const dateTo = ref('')
const sourceFilter = ref<'all' | JournalSourceType>('all')
const accountFilter = ref<string>('all')
const onlyLate = ref(route.query.late === '1')
const searchQuery = ref('')
const searchInput = ref<HTMLInputElement | null>(null)
let searchTimer: ReturnType<typeof setTimeout> | null = null

// Modal detail
const detailModalOpen = ref(false)
const selectedJournal = ref<(Journal & { totalAmount: number }) | null>(null)

// Modal balik jurnal
const reverseModalOpen = ref(false)
const reverseReason = ref('')
const reversing = ref(false)
const reverseReasonInput = ref<HTMLInputElement | null>(null)

const totalPages = computed(() => Math.max(1, Math.ceil(totalRows.value / PAGE_SIZE)))

const selectedRow = computed(() => {
  if (selectedIndex.value < 0 || selectedIndex.value >= journals.value.length) return null
  return journals.value[selectedIndex.value]
})

const isAnyModalOpen = computed(() => detailModalOpen.value || reverseModalOpen.value)

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

async function fetchAccounts() {
  try {
    accounts.value = await fetchAllPages<Account>((from, to) =>
      supabase
        .from('accounts')
        .select(
          'id, owner_id, code, name, parent_id, account_type, report_section, normal_balance, is_header, is_active, is_system, system_key, description, created_at, updated_at'
        )
        .eq('is_header', false)
        .order('code', { ascending: true })
        .range(from, to)
    )
  } catch {
    // Abaikan jika gagal
  }
}

async function fetchJournals() {
  loading.value = true
  try {
    let filterIds: string[] | null = null
    if (accountFilter.value !== 'all') {
      const { data: lineRows } = await supabase
        .from('journal_lines')
        .select('journal_id')
        .eq('account_id', accountFilter.value)
      filterIds = Array.from(new Set((lineRows ?? []).map((r) => String(r.journal_id))))
      if (filterIds.length === 0) {
        journals.value = []
        totalRows.value = 0
        selectedIndex.value = -1
        return
      }
    }

    let query = supabase
      .from('journals')
      .select(
        'id, number, journal_date, period_id, description, source_type, source_id, reverses_journal_id, is_late, created_at, journal_lines(id, journal_id, line_no, account_id, debit, credit, memo, accounts(code, name))',
        { count: 'exact' }
      )

    if (dateFrom.value) query = query.gte('journal_date', dateFrom.value)
    if (dateTo.value) query = query.lte('journal_date', dateTo.value)
    if (sourceFilter.value !== 'all') query = query.eq('source_type', sourceFilter.value)
    if (onlyLate.value) query = query.eq('is_late', true)
    if (filterIds) query = query.in('id', filterIds)

    const kw = searchQuery.value.trim()
    if (kw) {
      query = query.or(`number.ilike.%${kw}%,description.ilike.%${kw}%`)
    }

    const from = (currentPage.value - 1) * PAGE_SIZE
    const to = from + PAGE_SIZE - 1

    const { data, count, error } = await query
      .order('journal_date', { ascending: false })
      .order('number', { ascending: false })
      .range(from, to)

    if (error) {
      showToast('Gagal memuat daftar jurnal.', 'error')
      return
    }

    const rawRows = (data ?? []) as unknown as Journal[]
    const ids = rawRows.map((r) => r.id)
    const revIds = rawRows
      .map((r) => r.reverses_journal_id)
      .filter((x): x is string => Boolean(x))

    // Ambil informasi jurnal pembalik dan jurnal asal
    const reversedByMap = new Map<string, { id: string; number: string }>()
    const reversesMap = new Map<string, { id: string; number: string }>()

    if (ids.length > 0) {
      const { data: revRows } = await supabase
        .from('journals')
        .select('id, number, reverses_journal_id')
        .in('reverses_journal_id', ids)

      for (const r of revRows ?? []) {
        if (r.reverses_journal_id) {
          reversedByMap.set(String(r.reverses_journal_id), {
            id: String(r.id),
            number: String(r.number),
          })
        }
      }
    }

    if (revIds.length > 0) {
      const { data: origRows } = await supabase
        .from('journals')
        .select('id, number')
        .in('id', revIds)

      for (const o of origRows ?? []) {
        reversesMap.set(String(o.id), { id: String(o.id), number: String(o.number) })
      }
    }

    journals.value = rawRows.map((row) => {
      const lines = (row.journal_lines ?? [])
        .map((ln) => ({
          ...ln,
          debit: Number(ln.debit),
          credit: Number(ln.credit),
          accounts: Array.isArray(ln.accounts) ? (ln.accounts[0] ?? null) : ln.accounts,
        }))
        .sort((a, b) => a.line_no - b.line_no)

      const totalAmount = lines.reduce((sum, ln) => sum + ln.debit, 0)
      return {
        ...row,
        journal_lines: lines,
        totalAmount,
        reversed_by: reversedByMap.get(row.id) ?? null,
        reverses: row.reverses_journal_id ? (reversesMap.get(row.reverses_journal_id) ?? null) : null,
      }
    })

    totalRows.value = count ?? 0
    selectedIndex.value = journals.value.length > 0 ? 0 : -1
  } catch {
    showToast('Gagal terhubung ke server saat memuat jurnal.', 'error')
  } finally {
    loading.value = false
  }
}

function openDetail(row: Journal & { totalAmount: number }) {
  selectedJournal.value = row
  detailModalOpen.value = true
}

function openReverseModal(row: Journal & { totalAmount: number }) {
  if (row.source_type === 'reversal') {
    showToast('Jurnal pembalik (reversal) tidak boleh dibalik lagi.', 'error')
    return
  }
  if (row.reversed_by) {
    showToast(`Jurnal ${row.number} sudah dibalik oleh ${row.reversed_by.number}.`, 'error')
    return
  }
  selectedJournal.value = row
  reverseReason.value = ''
  reverseModalOpen.value = true
  nextTick(() => reverseReasonInput.value?.focus())
}

async function confirmReverse() {
  if (!selectedJournal.value || reversing.value) return
  const reason = reverseReason.value.trim()
  if (!reason) {
    showToast('Alasan pembalikan jurnal wajib diisi.', 'error')
    reverseReasonInput.value?.focus()
    return
  }

  reversing.value = true
  try {
    const { data, error } = await supabase.rpc('reverse_journal', {
      p_journal_id: selectedJournal.value.id,
      p_reason: reason,
    })

    if (error) {
      showToast(error.message || 'Gagal membalik jurnal.', 'error')
      return
    }

    const res = data as { number?: string } | null
    showToast(
      `Jurnal ${selectedJournal.value.number} berhasil dibalik dengan ${res?.number ?? 'jurnal baru'}.`,
      'success'
    )
    reverseModalOpen.value = false
    detailModalOpen.value = false
    await fetchJournals()
  } catch {
    showToast('Gagal terhubung ke server saat membalik jurnal.', 'error')
  } finally {
    reversing.value = false
  }
}

function resetFilters() {
  dateFrom.value = ''
  dateTo.value = ''
  sourceFilter.value = 'all'
  accountFilter.value = 'all'
  onlyLate.value = false
  searchQuery.value = ''
  currentPage.value = 1
  void fetchJournals()
}

function goToPage(page: number) {
  if (page < 1 || page > totalPages.value || page === currentPage.value) return
  currentPage.value = page
  void fetchJournals()
}

watch([dateFrom, dateTo, sourceFilter, accountFilter, onlyLate], () => {
  currentPage.value = 1
  void fetchJournals()
})

watch(searchQuery, () => {
  if (searchTimer) clearTimeout(searchTimer)
  searchTimer = setTimeout(() => {
    currentPage.value = 1
    void fetchJournals()
  }, 250)
})

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Jurnal Manual',
      handler: () => {
        if (!isAnyModalOpen.value) void router.push('/jurnal-manual')
      },
    },
    {
      key: 'F4',
      label: 'Cari Jurnal',
      handler: () => {
        if (!isAnyModalOpen.value) {
          searchInput.value?.focus()
          searchInput.value?.select()
        }
      },
    },
    {
      key: 'ArrowUp',
      label: 'Pilih Baris',
      handler: () => {
        if (!isAnyModalOpen.value && selectedIndex.value > 0) selectedIndex.value--
      },
    },
    {
      key: 'ArrowDown',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (!isAnyModalOpen.value && selectedIndex.value < journals.value.length - 1) {
          selectedIndex.value++
        }
      },
    },
    {
      key: 'ArrowLeft',
      label: 'Halaman Sebelumnya',
      handler: () => {
        if (!isAnyModalOpen.value) goToPage(currentPage.value - 1)
      },
    },
    {
      key: 'ArrowRight',
      label: 'Halaman Berikutnya',
      handler: () => {
        if (!isAnyModalOpen.value) goToPage(currentPage.value + 1)
      },
    },
    {
      key: 'Enter',
      label: 'Detail Jurnal',
      handler: () => {
        if (!isAnyModalOpen.value && selectedRow.value) {
          openDetail(selectedRow.value)
        }
      },
    },
    {
      key: 'Escape',
      label: 'Tutup',
      allowInInput: true,
      handler: () => {
        if (reverseModalOpen.value) reverseModalOpen.value = false
        else if (detailModalOpen.value) detailModalOpen.value = false
      },
    },
  ],
  [
    { keys: 'F2', label: 'Buat Jurnal Manual', action: () => void router.push('/jurnal-manual') },
    {
      keys: 'F4',
      label: 'Cari',
      action: () => {
        searchInput.value?.focus()
        searchInput.value?.select()
      },
    },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: 'Enter', label: 'Detail Jurnal' },
    { keys: '← / →', label: 'Halaman' },
    { keys: 'Esc', label: 'Tutup' },
  ]
)

onMounted(async () => {
  searchInput.value?.focus()
  await Promise.all([fetchAccounts(), fetchJournals()])
})
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Jurnal Umum</h2>
        <p class="text-xs text-slate-600">
          Daftar seluruh jurnal akuntansi. Jurnal bersifat tetap dan hanya dapat dikoreksi melalui Balik Jurnal.
        </p>
      </div>

      <button
        type="button"
        class="rounded-md bg-teal-600 px-4 py-2 text-xs font-semibold text-white hover:bg-teal-700"
        @click="router.push('/jurnal-manual')"
      >
        + Buat Jurnal Manual (F2)
      </button>
    </div>

    <!-- Filter -->
    <div class="grid grid-cols-1 gap-3 rounded-lg border border-slate-200 bg-white p-4 shadow-sm sm:grid-cols-2 lg:grid-cols-6">
      <div class="lg:col-span-2">
        <label for="cari-jurnal" class="block text-xs font-medium text-slate-700">
          Cari No. Jurnal / Deskripsi (F4)
        </label>
        <input
          id="cari-jurnal"
          ref="searchInput"
          v-model="searchQuery"
          type="text"
          placeholder="Contoh: JU-202612-0001"
          class="mt-1 w-full rounded-md border border-slate-300 px-3 py-1.5 text-sm text-slate-900"
        />
      </div>

      <div>
        <label for="filter-sumber-jurnal" class="block text-xs font-medium text-slate-700">
          Sumber
        </label>
        <select
          id="filter-sumber-jurnal"
          v-model="sourceFilter"
          class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
        >
          <option value="all">Semua Sumber</option>
          <option v-for="(label, key) in SOURCE_LABELS" :key="key" :value="key">
            {{ label }}
          </option>
        </select>
      </div>

      <div>
        <label for="filter-akun-jurnal" class="block text-xs font-medium text-slate-700">
          Akun
        </label>
        <select
          id="filter-akun-jurnal"
          v-model="accountFilter"
          class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
        >
          <option value="all">Semua Akun</option>
          <option v-for="acc in accounts" :key="acc.id" :value="acc.id">
            {{ acc.code }} — {{ acc.name }}
          </option>
        </select>
      </div>

      <div>
        <label for="filter-jurnal-dari" class="block text-xs font-medium text-slate-700">
          Dari Tanggal
        </label>
        <input
          id="filter-jurnal-dari"
          v-model="dateFrom"
          type="date"
          class="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
        />
      </div>

      <div>
        <label for="filter-jurnal-sampai" class="block text-xs font-medium text-slate-700">
          Sampai Tanggal
        </label>
        <div class="mt-1 flex items-center gap-1.5">
          <input
            id="filter-jurnal-sampai"
            v-model="dateTo"
            type="date"
            class="w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
          />
          <button
            type="button"
            class="shrink-0 rounded-md border px-2.5 py-1.5 text-xs font-medium"
            :class="
              onlyLate
                ? 'border-amber-500 bg-amber-50 text-amber-800'
                : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-100'
            "
            @click="onlyLate = !onlyLate"
          >
            {{ onlyLate ? 'Terlambat ✓' : 'Terlambat' }}
          </button>
          <button
            type="button"
            class="shrink-0 rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click="resetFilters"
          >
            Reset
          </button>
        </div>
      </div>
    </div>

    <DataTable
      v-model:selected-index="selectedIndex"
      :columns="columns"
      :rows="journals"
      :loading="loading"
      empty-message="Belum ada jurnal yang cocok."
      @row-activate="(row) => openDetail(row)"
    >
      <template #cell-number="{ row }">
        <span class="font-mono text-xs font-semibold text-slate-900">{{ row.number }}</span>
      </template>

      <template #cell-source_type="{ row }">
        <span class="rounded bg-slate-100 px-2 py-0.5 text-[11px] font-medium text-slate-700">
          {{ SOURCE_LABELS[row.source_type] ?? row.source_type }}
        </span>
      </template>

      <template #cell-description="{ row }">
        <div class="text-slate-900">{{ row.description }}</div>
      </template>

      <template #cell-total="{ row }">
        <span class="font-semibold tabular-nums text-slate-900">
          {{ formatCurrency(row.totalAmount) }}
        </span>
      </template>

      <template #cell-status="{ row }">
        <span
          v-if="row.reversed_by"
          class="inline-flex rounded-full border border-red-200 bg-red-50 px-2 py-0.5 text-[11px] font-medium text-red-700"
        >
          Sudah dibalik oleh {{ row.reversed_by.number }}
        </span>
        <span
          v-else-if="row.reverses"
          class="inline-flex rounded-full border border-amber-200 bg-amber-50 px-2 py-0.5 text-[11px] font-medium text-amber-800"
        >
          Membalik {{ row.reverses.number }}
        </span>
        <span
          v-else
          class="inline-flex rounded-full border border-emerald-200 bg-emerald-50 px-2 py-0.5 text-[11px] font-medium text-emerald-800"
        >
          Aktif
        </span>
      </template>

      <template #actions="{ row }">
        <div class="inline-flex items-center gap-1.5">
          <button
            type="button"
            class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click.stop="openDetail(row)"
          >
            Detail
          </button>
          <button
            v-if="row.source_type !== 'reversal' && !row.reversed_by"
            type="button"
            class="rounded border border-red-200 bg-red-50 px-2.5 py-1 text-xs font-medium text-red-700 hover:bg-red-100"
            @click.stop="openReverseModal(row)"
          >
            Balik Jurnal
          </button>
        </div>
      </template>
    </DataTable>

    <div
      class="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-xs text-slate-600 shadow-sm"
    >
      <span>
        Menampilkan {{ journals.length }} dari {{ totalRows }} jurnal · Halaman
        <strong>{{ currentPage }}</strong> / {{ totalPages }}
      </span>
      <div class="flex items-center gap-2">
        <button
          type="button"
          :disabled="currentPage <= 1"
          class="rounded border border-slate-300 bg-white px-3 py-1 font-medium text-slate-700 hover:bg-slate-100 disabled:opacity-50"
          @click="goToPage(currentPage - 1)"
        >
          ← Sebelumnya
        </button>
        <button
          type="button"
          :disabled="currentPage >= totalPages"
          class="rounded border border-slate-300 bg-white px-3 py-1 font-medium text-slate-700 hover:bg-slate-100 disabled:opacity-50"
          @click="goToPage(currentPage + 1)"
        >
          Berikutnya →
        </button>
      </div>
    </div>

    <!-- Modal Detail Jurnal -->
    <BaseModal
      v-model="detailModalOpen"
      :title="`Detail Jurnal ${selectedJournal?.number || ''}`"
      max-width="max-w-2xl"
    >
      <div v-if="selectedJournal" class="space-y-4 text-sm">
        <div class="grid grid-cols-2 gap-3 rounded-md bg-slate-50 p-3 text-xs">
          <div>
            <span class="text-slate-500">Tanggal Jurnal:</span>
            <p class="font-semibold text-slate-900">{{ selectedJournal.journal_date }}</p>
          </div>
          <div>
            <span class="text-slate-500">Sumber:</span>
            <p class="font-semibold text-slate-900">
              {{ SOURCE_LABELS[selectedJournal.source_type] ?? selectedJournal.source_type }}
            </p>
          </div>
          <div class="col-span-2">
            <span class="text-slate-500">Deskripsi:</span>
            <p class="font-medium text-slate-900">{{ selectedJournal.description }}</p>
          </div>
          <div v-if="selectedJournal.reversed_by" class="col-span-2 text-red-700">
            <strong>Status:</strong> Sudah dibalik oleh {{ selectedJournal.reversed_by.number }}
          </div>
          <div v-else-if="selectedJournal.reverses" class="col-span-2 text-amber-800">
            <strong>Status:</strong> Membalik {{ selectedJournal.reverses.number }}
          </div>
        </div>

        <div class="overflow-hidden rounded-md border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-100 font-semibold text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left">Akun</th>
                <th class="px-3 py-2 text-left">Memo</th>
                <th class="px-3 py-2 text-right">Debit</th>
                <th class="px-3 py-2 text-right">Kredit</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-100 bg-white">
              <tr v-for="ln in selectedJournal.journal_lines ?? []" :key="ln.id">
                <td class="px-3 py-2">
                  <span class="font-mono font-semibold text-slate-900">
                    {{ ln.accounts?.code || '' }}
                  </span>
                  <span class="ml-1 text-slate-800">{{ ln.accounts?.name || '-' }}</span>
                </td>
                <td class="px-3 py-2 text-slate-600">{{ ln.memo || '-' }}</td>
                <td class="px-3 py-2 text-right tabular-nums">
                  {{ ln.debit > 0 ? formatCurrency(ln.debit) : '-' }}
                </td>
                <td class="px-3 py-2 text-right tabular-nums">
                  {{ ln.credit > 0 ? formatCurrency(ln.credit) : '-' }}
                </td>
              </tr>
            </tbody>
            <tfoot class="bg-slate-50 font-bold text-slate-900">
              <tr>
                <td colspan="2" class="px-3 py-2 text-right">TOTAL</td>
                <td class="px-3 py-2 text-right tabular-nums">
                  {{ formatCurrency(selectedJournal.totalAmount) }}
                </td>
                <td class="px-3 py-2 text-right tabular-nums">
                  {{ formatCurrency(selectedJournal.totalAmount) }}
                </td>
              </tr>
            </tfoot>
          </table>
        </div>

        <div class="flex justify-end gap-2">
          <button
            v-if="selectedJournal.source_type !== 'reversal' && !selectedJournal.reversed_by"
            type="button"
            class="rounded-md border border-red-200 bg-red-50 px-3.5 py-1.5 text-xs font-semibold text-red-700 hover:bg-red-100"
            @click="openReverseModal(selectedJournal)"
          >
            Balik Jurnal
          </button>
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-3.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click="detailModalOpen = false"
          >
            Tutup (Esc)
          </button>
        </div>
      </div>
    </BaseModal>

    <!-- Modal Balik Jurnal -->
    <BaseModal v-model="reverseModalOpen" title="Balik Jurnal (Reversal)">
      <form class="space-y-4" @submit.prevent="confirmReverse">
        <p class="text-sm text-slate-700">
          Jurnal <strong>{{ selectedJournal?.number }}</strong> akan dibuatkan jurnal pembalik dengan debit dan kredit terbalik. Jurnal asli tetap tersimpan.
        </p>

        <div>
          <label for="alasan-balik-jurnal" class="block text-xs font-medium text-slate-700">
            Alasan Pembalikan (Wajib)
          </label>
          <input
            id="alasan-balik-jurnal"
            ref="reverseReasonInput"
            v-model="reverseReason"
            data-autofocus
            type="text"
            placeholder="Contoh: Salah pilih akun beban"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-1.5 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="reverseModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="reversing"
            class="rounded-md bg-red-600 px-4 py-1.5 text-sm font-semibold text-white hover:bg-red-700 disabled:opacity-50"
          >
            {{ reversing ? 'Memproses...' : 'Konfirmasi Balik Jurnal (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>
  </div>
</template>

