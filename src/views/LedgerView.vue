<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { downloadCsvFile } from '@/utils/csv'
import { fetchAllPages } from '@/utils/supabasePagination'
import type { Account, LedgerResult } from '@/types/accounting'

const route = useRoute()
const router = useRouter()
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
const qAccountId = typeof route.query.account_id === 'string' ? route.query.account_id : ''
const qFrom = typeof route.query.from === 'string' ? route.query.from : ''
const qTo = typeof route.query.to === 'string' ? route.query.to : ''
const selectedAccountId = ref(qAccountId)
const dateFrom = ref(qFrom || `${today.slice(0, 7)}-01`)
const dateTo = ref(qTo || today)
const accounts = ref<Account[]>([])
const ledger = ref<LedgerResult | null>(null)
const loading = ref(false)
const accountSelectRef = ref<HTMLSelectElement | null>(null)

const postableAccounts = computed(() =>
  accounts.value
    .filter((a) => !a.is_header)
    .sort((a, b) => a.code.localeCompare(b.code))
)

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

    if (!selectedAccountId.value && postableAccounts.value.length > 0) {
      selectedAccountId.value = postableAccounts.value[0].id
    }
  } catch {
    showToast('Gagal memuat daftar akun.', 'error')
  }
}

async function fetchLedger() {
  if (!selectedAccountId.value || !dateFrom.value || !dateTo.value) return
  loading.value = true
  try {
    const { data, error } = await supabase.rpc('get_ledger', {
      p_account_id: selectedAccountId.value,
      p_from: dateFrom.value,
      p_to: dateTo.value,
    })

    if (error) {
      showToast(error.message || 'Gagal memuat buku besar.', 'error')
      return
    }

    const res = data as LedgerResult
    ledger.value = {
      ...res,
      opening_balance: Number(res.opening_balance ?? 0),
      closing_balance: Number(res.closing_balance ?? 0),
      rows: (res.rows ?? []).map((r) => ({
        ...r,
        debit: Number(r.debit ?? 0),
        credit: Number(r.credit ?? 0),
        running_balance: Number(r.running_balance ?? 0),
      })),
    }
  } catch {
    showToast('Gagal terhubung ke server saat memuat buku besar.', 'error')
  } finally {
    loading.value = false
  }
}

function handleExportCsv() {
  if (!ledger.value) return
  const acc = ledger.value.account
  const csvRows: Array<Array<string | number>> = [
    ['Akun', `${acc.code} - ${acc.name}`, 'Saldo Normal', acc.normal_balance === 'D' ? 'Debit' : 'Kredit'],
    ['Periode', `${dateFrom.value} s/d ${dateTo.value}`, 'Saldo Awal', ledger.value.opening_balance],
    ['Tanggal', 'No. Jurnal', 'Deskripsi', 'Memo', 'Debit', 'Kredit', 'Saldo Berjalan'],
    ...ledger.value.rows.map((r) => [
      r.journal_date,
      r.journal_number,
      r.description,
      r.memo,
      r.debit,
      r.credit,
      r.running_balance,
    ]),
    ['', '', 'Saldo Akhir', '', '', '', ledger.value.closing_balance],
  ]
  downloadCsvFile(`buku-besar-${acc.code}-${dateFrom.value}-${dateTo.value}.csv`, csvRows)
  showToast('Buku besar berhasil diunduh ke CSV.', 'success')
}

watch([selectedAccountId, dateFrom, dateTo], () => {
  void fetchLedger()
})

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Pilih Akun',
      handler: () => accountSelectRef.value?.focus(),
    },
    {
      key: 'Escape',
      label: 'Menu Utama',
      allowInInput: true,
      handler: () => void router.push('/menu'),
    },
  ],
  [
    { keys: 'F4', label: 'Pilih Akun', action: () => accountSelectRef.value?.focus() },
    { keys: 'Enter', label: 'Muat Buku Besar' },
    { keys: 'Esc', label: 'Menu Utama' },
  ]
)

onMounted(async () => {
  await fetchAccounts()
  accountSelectRef.value?.focus()
  if (selectedAccountId.value) {
    await fetchLedger()
  }
})
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Buku Besar</h2>
        <p class="text-xs text-slate-600">
          Lihat saldo awal, mutasi debit/kredit, dan saldo berjalan per akun.
        </p>
      </div>

      <button
        type="button"
        :disabled="!ledger"
        class="rounded-md border border-slate-300 bg-white px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-100 disabled:opacity-50"
        @click="handleExportCsv"
      >
        Export CSV
      </button>
    </div>

    <div class="grid grid-cols-1 gap-3 rounded-lg border border-slate-200 bg-white p-4 shadow-sm sm:grid-cols-4">
      <div class="sm:col-span-2">
        <label for="bb-akun" class="block text-xs font-medium text-slate-700">
          Akun (F4)
        </label>
        <select
          id="bb-akun"
          ref="accountSelectRef"
          v-model="selectedAccountId"
          class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-1.5 text-sm text-slate-900"
        >
          <option v-for="acc in postableAccounts" :key="acc.id" :value="acc.id">
            {{ acc.code }} — {{ acc.name }}
          </option>
        </select>
      </div>

      <div>
        <label for="bb-dari" class="block text-xs font-medium text-slate-700">Dari Tanggal</label>
        <input
          id="bb-dari"
          v-model="dateFrom"
          type="date"
          class="mt-1 w-full rounded-md border border-slate-300 px-3 py-1.5 text-sm text-slate-900"
        />
      </div>

      <div>
        <label for="bb-sampai" class="block text-xs font-medium text-slate-700">Sampai Tanggal</label>
        <input
          id="bb-sampai"
          v-model="dateTo"
          type="date"
          class="mt-1 w-full rounded-md border border-slate-300 px-3 py-1.5 text-sm text-slate-900"
        />
      </div>
    </div>

    <div v-if="ledger" class="grid grid-cols-1 gap-3 sm:grid-cols-3">
      <div class="rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
        <p class="text-xs text-slate-500">Saldo Normal Akun</p>
        <p class="mt-1 text-base font-bold text-slate-900">
          {{ ledger.account.code }} — {{ ledger.account.name }}
          <span class="ml-1 text-xs font-medium text-teal-700">
            ({{ ledger.account.normal_balance === 'D' ? 'Debit' : 'Kredit' }})
          </span>
        </p>
      </div>

      <div class="rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
        <p class="text-xs text-slate-500">Saldo Awal (Sebelum {{ dateFrom }})</p>
        <p class="mt-1 text-lg font-bold tabular-nums text-slate-900">
          {{ formatCurrency(ledger.opening_balance) }}
        </p>
      </div>

      <div class="rounded-lg border border-teal-200 bg-teal-50/70 p-4 shadow-sm">
        <p class="text-xs text-teal-800">Saldo Akhir (Per {{ dateTo }})</p>
        <p class="mt-1 text-lg font-bold tabular-nums text-teal-900">
          {{ formatCurrency(ledger.closing_balance) }}
        </p>
      </div>
    </div>

    <div class="overflow-x-auto rounded-lg border border-slate-200 bg-white shadow-sm">
      <table class="min-w-full divide-y divide-slate-200 text-xs">
        <thead class="bg-slate-100 font-semibold uppercase text-slate-700">
          <tr>
            <th class="w-28 px-4 py-2.5 text-left">Tanggal</th>
            <th class="w-36 px-4 py-2.5 text-left">No. Jurnal</th>
            <th class="px-4 py-2.5 text-left">Deskripsi</th>
            <th class="px-4 py-2.5 text-left">Memo</th>
            <th class="w-32 px-4 py-2.5 text-right">Debit</th>
            <th class="w-32 px-4 py-2.5 text-right">Kredit</th>
            <th class="w-36 px-4 py-2.5 text-right">Saldo Berjalan</th>
          </tr>
        </thead>
        <tbody class="divide-y divide-slate-200 bg-white">
          <tr v-if="loading">
            <td colspan="7" class="px-4 py-8 text-center text-slate-500">
              Memuat buku besar...
            </td>
          </tr>
          <tr v-else-if="!ledger || ledger.rows.length === 0">
            <td colspan="7" class="px-4 py-8 text-center text-slate-500">
              Tidak ada mutasi pada rentang tanggal ini.
            </td>
          </tr>
          <tr v-for="row in ledger?.rows ?? []" v-else :key="row.line_id" class="hover:bg-slate-50">
            <td class="px-4 py-2 font-mono text-slate-700">{{ row.journal_date }}</td>
            <td class="px-4 py-2 font-mono font-semibold text-slate-900">
              {{ row.journal_number }}
            </td>
            <td class="px-4 py-2 text-slate-800">{{ row.description }}</td>
            <td class="px-4 py-2 text-slate-600">{{ row.memo || '-' }}</td>
            <td class="px-4 py-2 text-right tabular-nums text-slate-800">
              {{ row.debit > 0 ? formatCurrency(row.debit) : '-' }}
            </td>
            <td class="px-4 py-2 text-right tabular-nums text-slate-800">
              {{ row.credit > 0 ? formatCurrency(row.credit) : '-' }}
            </td>
            <td class="px-4 py-2 text-right font-semibold tabular-nums text-slate-900">
              {{ formatCurrency(row.running_balance) }}
            </td>
          </tr>
        </tbody>
      </table>
    </div>
  </div>
</template>

