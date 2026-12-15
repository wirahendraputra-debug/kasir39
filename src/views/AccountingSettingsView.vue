<script setup lang="ts">
import { computed, nextTick, onMounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import BaseModal from '@/components/BaseModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { fetchAllPages } from '@/utils/supabasePagination'
import type {
  Account,
  AccountMapping,
  AccountingPeriod,
  AccountType,
} from '@/types/accounting'
import type { PaymentMethod } from '@/types/sale'

interface MappingDefinition {
  key: string
  label: string
  requiredType: AccountType
}

const MAPPING_DEFINITIONS: MappingDefinition[] = [
  { key: 'sales', label: 'Penjualan', requiredType: 'pendapatan' },
  { key: 'sales_return', label: 'Retur Penjualan', requiredType: 'pendapatan' },
  { key: 'sales_discount', label: 'Potongan Penjualan', requiredType: 'pendapatan' },
  { key: 'cogs', label: 'HPP Barang Dagang', requiredType: 'beban' },
  { key: 'inventory', label: 'Persediaan Barang Dagang', requiredType: 'aset' },
  { key: 'ap', label: 'Hutang Usaha', requiredType: 'kewajiban' },
  { key: 'ppn_input', label: 'PPN Masukan', requiredType: 'aset' },
  { key: 'ppn_output', label: 'PPN Keluaran', requiredType: 'kewajiban' },
  { key: 'stock_adjustment', label: 'Selisih Persediaan (Stok Opname)', requiredType: 'beban' },
  { key: 'stock_damage', label: 'Barang Rusak dan Kedaluwarsa', requiredType: 'beban' },
  { key: 'cash_over', label: 'Selisih Kas Lebih', requiredType: 'pendapatan' },
  { key: 'cash_short', label: 'Selisih Kas Kurang', requiredType: 'beban' },
  { key: 'bank_fee', label: 'Beban Administrasi Bank dan QRIS', requiredType: 'beban' },
  { key: 'opening_balance_equity', label: 'Ekuitas Saldo Awal', requiredType: 'ekuitas' },
  { key: 'retained_earnings', label: 'Laba Ditahan', requiredType: 'ekuitas' },
]

const ACCOUNT_TYPE_LABELS: Record<AccountType, string> = {
  aset: 'Aset',
  kewajiban: 'Kewajiban',
  ekuitas: 'Ekuitas',
  pendapatan: 'Pendapatan',
  beban: 'Beban',
}

const MONTH_NAMES = [
  'Januari',
  'Februari',
  'Maret',
  'April',
  'Mei',
  'Juni',
  'Juli',
  'Agustus',
  'September',
  'Oktober',
  'November',
  'Desember',
]

const router = useRouter()
const { showToast } = useToast()

const loading = ref(false)
const startDate = ref<string>('')
const costingMethod = ref<string>('moving_average')
const locked = ref(false)
const savingStartDate = ref(false)
const startDateInput = ref<HTMLInputElement | null>(null)

const accounts = ref<Account[]>([])
const mappings = ref<AccountMapping[]>([])
const paymentMethods = ref<PaymentMethod[]>([])
const periods = ref<AccountingPeriod[]>([])

// Navigasi baris pemetaan & metode pembayaran
const activeSection = ref<'mappings' | 'methods'>('mappings')
const selectedMappingIndex = ref(0)
const selectedMethodIndex = ref(0)

// Modal pilih akun
const pickerModalOpen = ref(false)
const pickerTarget = ref<
  | { kind: 'mapping'; def: MappingDefinition }
  | { kind: 'payment_method'; method: PaymentMethod }
  | null
>(null)
const pickerQuery = ref('')
const pickerSelectedIndex = ref(0)
const savingPicker = ref(false)
const pickerSearchInput = ref<HTMLInputElement | null>(null)
const pickerRowRefs = ref<HTMLTableRowElement[]>([])

const accountMap = computed(() => {
  const map = new Map<string, Account>()
  for (const acc of accounts.value) {
    map.set(acc.id, acc)
  }
  return map
})

const mappingByKey = computed(() => {
  const map = new Map<string, AccountMapping>()
  for (const m of mappings.value) {
    map.set(m.key, m)
  }
  return map
})

const cashHeaderId = computed(() => {
  const hdr = accounts.value.find((a) => a.code === '1110')
  return hdr?.id ?? null
})

// Kesiapan Akuntansi
const readiness = computed(() => {
  const hasStartDate = Boolean(startDate.value)
  const filledMappings = MAPPING_DEFINITIONS.filter((d) =>
    Boolean(mappingByKey.value.get(d.key)?.account_id)
  ).length
  const allMappingsReady = filledMappings === MAPPING_DEFINITIONS.length

  const activeMethods = paymentMethods.value.filter((pm) => pm.is_active)
  const missingMethods = activeMethods.filter((pm) => !pm.account_id).length
  const allMethodsReady = activeMethods.length > 0 && missingMethods === 0

  const hasPeriods = periods.value.length > 0

  return {
    hasStartDate,
    filledMappings,
    totalMappings: MAPPING_DEFINITIONS.length,
    allMappingsReady,
    activeMethodCount: activeMethods.length,
    missingMethods,
    allMethodsReady,
    hasPeriods,
    periodCount: periods.value.length,
  }
})

const pickerCandidates = computed(() => {
  if (!pickerTarget.value) return []
  const kw = pickerQuery.value.trim().toLowerCase()

  return accounts.value
    .filter((acc) => {
      if (!acc.is_active || acc.is_header) return false
      if (pickerTarget.value?.kind === 'mapping') {
        if (acc.account_type !== pickerTarget.value.def.requiredType) return false
      } else if (pickerTarget.value?.kind === 'payment_method') {
        if (!cashHeaderId.value || acc.parent_id !== cashHeaderId.value) return false
      }
      if (!kw) return true
      return acc.code.toLowerCase().includes(kw) || acc.name.toLowerCase().includes(kw)
    })
    .sort((a, b) => a.code.localeCompare(b.code))
})

watch(pickerCandidates, (list) => {
  if (list.length === 0) pickerSelectedIndex.value = -1
  else if (pickerSelectedIndex.value < 0 || pickerSelectedIndex.value >= list.length) {
    pickerSelectedIndex.value = 0
  }
})

watch(pickerSelectedIndex, async (idx) => {
  if (idx < 0) return
  await nextTick()
  pickerRowRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
})

function setPickerRowRef(el: unknown, index: number) {
  if (el instanceof HTMLTableRowElement) {
    pickerRowRefs.value[index] = el
  }
}

function formatAccountLabel(accountId: string | null | undefined): string {
  if (!accountId) return 'Belum dipilih'
  const acc = accountMap.value.get(accountId)
  return acc ? `${acc.code} — ${acc.name}` : 'Akun tidak ditemukan'
}

function formatPeriodLabel(p: AccountingPeriod): string {
  const mName = MONTH_NAMES[p.month - 1] ?? String(p.month)
  return `${mName} ${p.year}`
}

async function fetchAllData() {
  loading.value = true
  try {
    await supabase.rpc('ensure_accounting_setup')

    const [settingsRes, lockedRes, mappingsRes, methodsRes, periodsRes, accRows] =
      await Promise.all([
        supabase
          .from('accounting_settings')
          .select('id, start_date, costing_method, updated_at')
          .maybeSingle(),
        supabase.rpc('accounting_locked'),
        supabase.from('account_mappings').select('id, key, account_id, updated_at'),
        supabase
          .from('payment_methods')
          .select('id, code, name, kind, is_active, sort_order, account_id, created_at')
          .order('sort_order', { ascending: true })
          .order('name', { ascending: true }),
        supabase
          .from('accounting_periods')
          .select('id, year, month, start_date, end_date, status, closed_at, closed_by')
          .order('year', { ascending: false })
          .order('month', { ascending: false }),
        fetchAllPages<Account>((from, to) =>
          supabase
            .from('accounts')
            .select(
              'id, owner_id, code, name, parent_id, account_type, report_section, normal_balance, is_header, is_active, is_system, system_key, description, created_at, updated_at'
            )
            .order('code', { ascending: true })
            .range(from, to)
        ),
      ])

    if (settingsRes.data) {
      startDate.value = settingsRes.data.start_date ?? ''
      costingMethod.value = settingsRes.data.costing_method ?? 'moving_average'
    }
    locked.value = Boolean(lockedRes.data)
    mappings.value = (mappingsRes.data ?? []) as AccountMapping[]
    paymentMethods.value = (methodsRes.data ?? []) as PaymentMethod[]
    periods.value = (periodsRes.data ?? []) as AccountingPeriod[]
    accounts.value = accRows
  } catch {
    showToast('Gagal memuat pengaturan akuntansi. Periksa koneksi internet Anda.', 'error')
  } finally {
    loading.value = false
  }
}

async function saveStartDate() {
  if (savingStartDate.value) return
  if (locked.value) {
    showToast('Tanggal mulai pembukuan tidak boleh diubah karena sudah ada jurnal.', 'error')
    return
  }
  if (!startDate.value) {
    showToast('Pilih tanggal mulai pembukuan terlebih dahulu.', 'error')
    startDateInput.value?.focus()
    return
  }
  const dayPart = Number(startDate.value.split('-')[2])
  if (dayPart !== 1) {
    showToast('Tanggal mulai pembukuan harus tanggal 1 suatu bulan.', 'error')
    startDateInput.value?.focus()
    return
  }

  savingStartDate.value = true
  try {
    const { error } = await supabase.rpc('save_accounting_start_date', {
      p_start_date: startDate.value,
    })

    if (error) {
      showToast(error.message || 'Gagal menyimpan tanggal mulai pembukuan.', 'error')
      return
    }

    showToast('Tanggal mulai pembukuan disimpan dan periode berhasil dibuat.', 'success')
    await fetchAllData()
  } catch {
    showToast('Gagal terhubung ke server saat menyimpan tanggal mulai.', 'error')
  } finally {
    savingStartDate.value = false
  }
}

function openMappingPicker(def: MappingDefinition, idx: number) {
  activeSection.value = 'mappings'
  selectedMappingIndex.value = idx
  pickerTarget.value = { kind: 'mapping', def }
  pickerQuery.value = ''
  pickerSelectedIndex.value = 0
  pickerModalOpen.value = true
}

function openMethodPicker(method: PaymentMethod, idx: number) {
  activeSection.value = 'methods'
  selectedMethodIndex.value = idx
  pickerTarget.value = { kind: 'payment_method', method }
  pickerQuery.value = ''
  pickerSelectedIndex.value = 0
  pickerModalOpen.value = true
}

async function chooseAccount(acc: Account) {
  if (!pickerTarget.value || savingPicker.value) return
  savingPicker.value = true
  try {
    if (pickerTarget.value.kind === 'mapping') {
      const def = pickerTarget.value.def
      const { data: userData } = await supabase.auth.getUser()
      const ownerId = userData.user?.id
      if (!ownerId) {
        showToast('Sesi login tidak valid.', 'error')
        return
      }

      const { error } = await supabase.from('account_mappings').upsert(
        {
          owner_id: ownerId,
          key: def.key,
          account_id: acc.id,
        },
        { onConflict: 'owner_id,key' }
      )

      if (error) {
        showToast(error.message || 'Gagal menyimpan pemetaan akun.', 'error')
        return
      }
      showToast(`Akun "${def.label}" diubah ke ${acc.code} — ${acc.name}.`, 'success')
    } else {
      const method = pickerTarget.value.method
      const { error } = await supabase
        .from('payment_methods')
        .update({
          account_id: acc.id,
          updated_at: new Date().toISOString(),
        })
        .eq('id', method.id)

      if (error) {
        showToast(error.message || 'Gagal menyimpan akun metode pembayaran.', 'error')
        return
      }
      showToast(`Akun "${method.name}" diubah ke ${acc.code} — ${acc.name}.`, 'success')
    }

    pickerModalOpen.value = false
    await fetchAllData()
  } catch {
    showToast('Gagal terhubung ke server saat menyimpan akun.', 'error')
  } finally {
    savingPicker.value = false
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Cari Akun',
      handler: () => {
        if (pickerModalOpen.value) {
          pickerSearchInput.value?.focus()
          pickerSearchInput.value?.select()
        }
      },
    },
    {
      key: 'ArrowUp',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (pickerModalOpen.value) {
          if (pickerSelectedIndex.value > 0) pickerSelectedIndex.value--
          return
        }
        if (activeSection.value === 'mappings') {
          if (selectedMappingIndex.value > 0) selectedMappingIndex.value--
        } else if (selectedMethodIndex.value > 0) {
          selectedMethodIndex.value--
        }
      },
    },
    {
      key: 'ArrowDown',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (pickerModalOpen.value) {
          if (pickerSelectedIndex.value < pickerCandidates.value.length - 1) {
            pickerSelectedIndex.value++
          }
          return
        }
        if (activeSection.value === 'mappings') {
          if (selectedMappingIndex.value < MAPPING_DEFINITIONS.length - 1) {
            selectedMappingIndex.value++
          }
        } else if (selectedMethodIndex.value < paymentMethods.value.length - 1) {
          selectedMethodIndex.value++
        }
      },
    },
    {
      key: 'Enter',
      label: 'Ganti / Pilih',
      handler: () => {
        if (pickerModalOpen.value) {
          const acc = pickerCandidates.value[pickerSelectedIndex.value]
          if (acc) void chooseAccount(acc)
          return
        }
        if (activeSection.value === 'mappings') {
          const def = MAPPING_DEFINITIONS[selectedMappingIndex.value]
          if (def) openMappingPicker(def, selectedMappingIndex.value)
        } else {
          const pm = paymentMethods.value[selectedMethodIndex.value]
          if (pm) openMethodPicker(pm, selectedMethodIndex.value)
        }
      },
    },
    {
      key: 'Escape',
      label: 'Tutup / Kembali',
      allowInInput: true,
      handler: () => {
        if (pickerModalOpen.value) {
          pickerModalOpen.value = false
          return
        }
        void router.push('/menu')
      },
    },
  ],
  [
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: 'Enter', label: 'Ganti / Pilih Akun' },
    { keys: 'F4', label: 'Cari di Modal' },
    { keys: 'Esc', label: 'Tutup / Menu' },
  ]
)

onMounted(async () => {
  await fetchAllData()
  startDateInput.value?.focus()
})
</script>

<template>
  <div class="space-y-5">
    <div>
      <h2 class="text-xl font-bold text-slate-900">Pengaturan Akuntansi</h2>
      <p class="text-xs text-slate-600">
        Atur tanggal mulai pembukuan, pemetaan akun default, akun kas/bank metode pembayaran, dan pantau periode akuntansi.
      </p>
    </div>

    <div v-if="loading" class="rounded-lg border border-slate-200 bg-white p-8 text-center text-xs text-slate-500 shadow-sm">
      Memuat pengaturan akuntansi...
    </div>

    <template v-else>
      <!-- Panel Kesiapan Akuntansi -->
      <div class="rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
        <h3 class="mb-3 text-sm font-bold text-slate-900">Kesiapan Akuntansi</h3>
        <div class="grid grid-cols-1 gap-2.5 sm:grid-cols-2 lg:grid-cols-4">
          <div
            class="flex items-center gap-2.5 rounded-md border px-3 py-2 text-xs"
            :class="
              readiness.hasStartDate
                ? 'border-emerald-200 bg-emerald-50 text-emerald-900'
                : 'border-red-200 bg-red-50 text-red-900'
            "
          >
            <span class="text-base font-bold">{{ readiness.hasStartDate ? '✓' : '✕' }}</span>
            <div>
              <div class="font-semibold">Tanggal Mulai</div>
              <div>{{ readiness.hasStartDate ? startDate : 'Belum diisi' }}</div>
            </div>
          </div>

          <div
            class="flex items-center gap-2.5 rounded-md border px-3 py-2 text-xs"
            :class="
              readiness.allMappingsReady
                ? 'border-emerald-200 bg-emerald-50 text-emerald-900'
                : 'border-red-200 bg-red-50 text-red-900'
            "
          >
            <span class="text-base font-bold">{{ readiness.allMappingsReady ? '✓' : '✕' }}</span>
            <div>
              <div class="font-semibold">Pemetaan Akun</div>
              <div>
                {{ readiness.filledMappings }}/{{ readiness.totalMappings }} terisi
              </div>
            </div>
          </div>

          <div
            class="flex items-center gap-2.5 rounded-md border px-3 py-2 text-xs"
            :class="
              readiness.allMethodsReady
                ? 'border-emerald-200 bg-emerald-50 text-emerald-900'
                : 'border-red-200 bg-red-50 text-red-900'
            "
          >
            <span class="text-base font-bold">{{ readiness.allMethodsReady ? '✓' : '✕' }}</span>
            <div>
              <div class="font-semibold">Metode Pembayaran</div>
              <div>
                {{
                  readiness.allMethodsReady
                    ? `${readiness.activeMethodCount} metode siap`
                    : `${readiness.missingMethods} metode belum punya akun`
                }}
              </div>
            </div>
          </div>

          <div
            class="flex items-center gap-2.5 rounded-md border px-3 py-2 text-xs"
            :class="
              readiness.hasPeriods
                ? 'border-emerald-200 bg-emerald-50 text-emerald-900'
                : 'border-red-200 bg-red-50 text-red-900'
            "
          >
            <span class="text-base font-bold">{{ readiness.hasPeriods ? '✓' : '✕' }}</span>
            <div>
              <div class="font-semibold">Periode Pembukuan</div>
              <div>
                {{
                  readiness.hasPeriods
                    ? `${readiness.periodCount} periode tersedia`
                    : 'Belum ada periode'
                }}
              </div>
            </div>
          </div>
        </div>
      </div>

      <!-- Bagian Tanggal Mulai Pembukuan & Metode HPP -->
      <form
        class="rounded-lg border border-slate-200 bg-white p-4 shadow-sm"
        @submit.prevent="saveStartDate"
      >
        <h3 class="text-sm font-bold text-slate-900">Tanggal Mulai Pembukuan</h3>
        <p class="mt-0.5 text-xs text-slate-600">
          Harus tanggal 1 suatu bulan. Transaksi sebelum tanggal ini tidak akan dijurnal.
        </p>

        <div class="mt-3 flex flex-wrap items-end gap-4">
          <div>
            <label for="acc-start-date" class="block text-xs font-medium text-slate-700">
              Tanggal Mulai
            </label>
            <input
              id="acc-start-date"
              ref="startDateInput"
              v-model="startDate"
              type="date"
              :disabled="locked"
              class="mt-1 rounded-md border border-slate-300 px-3 py-1.5 text-sm text-slate-900 disabled:bg-slate-100"
            />
          </div>

          <div>
            <label class="block text-xs font-medium text-slate-700">Metode Biaya (HPP)</label>
            <input
              :value="costingMethod === 'moving_average' ? 'Moving Average (Rata-rata Bergerak)' : costingMethod"
              type="text"
              disabled
              class="mt-1 w-64 rounded-md border border-slate-200 bg-slate-100 px-3 py-1.5 text-sm text-slate-700"
            />
          </div>

          <button
            type="submit"
            :disabled="savingStartDate || locked"
            class="rounded-md bg-teal-600 px-4 py-2 text-xs font-semibold text-white hover:bg-teal-700 disabled:cursor-not-allowed disabled:opacity-50"
          >
            {{
              locked
                ? 'Terkunci (Sudah Ada Jurnal)'
                : savingStartDate
                  ? 'Menyimpan...'
                  : 'Simpan Tanggal Mulai'
            }}
          </button>
        </div>
      </form>

      <!-- Bagian Pemetaan Akun Default -->
      <div class="space-y-2 rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
        <div>
          <h3 class="text-sm font-bold text-slate-900">Pemetaan Akun Default</h3>
          <p class="text-xs text-slate-600">
            Menentukan akun tujuan untuk jurnal otomatis transaksi kasir, persediaan, dan hutang.
          </p>
        </div>

        <div class="overflow-x-auto rounded-md border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-100 font-semibold uppercase text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left">Pengaturan Akun</th>
                <th class="w-28 px-3 py-2 text-left">Syarat Tipe</th>
                <th class="px-3 py-2 text-left">Akun Terpilih</th>
                <th class="w-24 px-3 py-2 text-right">Aksi</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200 bg-white">
              <tr
                v-for="(def, idx) in MAPPING_DEFINITIONS"
                :key="def.key"
                class="cursor-pointer"
                :class="
                  activeSection === 'mappings' && idx === selectedMappingIndex
                    ? 'bg-teal-50 ring-1 ring-inset ring-teal-500'
                    : 'hover:bg-slate-50'
                "
                @click="activeSection = 'mappings'; selectedMappingIndex = idx"
                @dblclick="openMappingPicker(def, idx)"
              >
                <td class="px-3 py-2 font-medium text-slate-900">{{ def.label }}</td>
                <td class="px-3 py-2 text-slate-600">
                  {{ ACCOUNT_TYPE_LABELS[def.requiredType] }}
                </td>
                <td
                  class="px-3 py-2 font-mono"
                  :class="
                    mappingByKey.get(def.key)?.account_id
                      ? 'font-semibold text-slate-900'
                      : 'text-red-600'
                  "
                >
                  {{ formatAccountLabel(mappingByKey.get(def.key)?.account_id) }}
                </td>
                <td class="px-3 py-2 text-right">
                  <button
                    type="button"
                    class="rounded border border-slate-300 bg-white px-2.5 py-1 text-[11px] font-medium text-slate-700 hover:bg-slate-100"
                    @click.stop="openMappingPicker(def, idx)"
                  >
                    Ganti
                  </button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <!-- Bagian Metode Pembayaran & Akun Kas/Bank -->
      <div class="space-y-2 rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
        <div>
          <h3 class="text-sm font-bold text-slate-900">Akun Metode Pembayaran</h3>
          <p class="text-xs text-slate-600">
            Setiap metode pembayaran dihubungkan ke akun anak dari "Kas dan Setara Kas" (1110).
          </p>
        </div>

        <div class="overflow-x-auto rounded-md border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-100 font-semibold uppercase text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left">Metode</th>
                <th class="w-24 px-3 py-2 text-center">Status</th>
                <th class="px-3 py-2 text-left">Akun Kas / Bank Tujuan</th>
                <th class="w-24 px-3 py-2 text-right">Aksi</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200 bg-white">
              <tr
                v-for="(pm, idx) in paymentMethods"
                :key="pm.id"
                class="cursor-pointer"
                :class="
                  activeSection === 'methods' && idx === selectedMethodIndex
                    ? 'bg-teal-50 ring-1 ring-inset ring-teal-500'
                    : 'hover:bg-slate-50'
                "
                @click="activeSection = 'methods'; selectedMethodIndex = idx"
                @dblclick="openMethodPicker(pm, idx)"
              >
                <td class="px-3 py-2 font-medium text-slate-900">
                  {{ pm.name }}
                  <span class="ml-1 font-mono text-[11px] text-slate-500">({{ pm.code }})</span>
                </td>
                <td class="px-3 py-2 text-center">
                  <span
                    class="inline-flex rounded-full border px-2 py-0.5 text-[10px] font-medium"
                    :class="
                      pm.is_active
                        ? 'border-emerald-200 bg-emerald-100 text-emerald-800'
                        : 'border-slate-300 bg-slate-200 text-slate-700'
                    "
                  >
                    {{ pm.is_active ? 'Aktif' : 'Nonaktif' }}
                  </span>
                </td>
                <td
                  class="px-3 py-2 font-mono"
                  :class="pm.account_id ? 'font-semibold text-slate-900' : 'text-red-600'"
                >
                  {{ formatAccountLabel(pm.account_id) }}
                </td>
                <td class="px-3 py-2 text-right">
                  <button
                    type="button"
                    class="rounded border border-slate-300 bg-white px-2.5 py-1 text-[11px] font-medium text-slate-700 hover:bg-slate-100"
                    @click.stop="openMethodPicker(pm, idx)"
                  >
                    Ganti
                  </button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <!-- Bagian Periode Pembukuan (Hanya Baca) -->
      <div class="space-y-2 rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
        <div>
          <h3 class="text-sm font-bold text-slate-900">Periode Pembukuan</h3>
          <p class="text-xs text-slate-600">
            Daftar periode bulanan yang tersedia (hanya baca). Periode baru dibuat otomatis saat menyimpan tanggal mulai atau ada transaksi.
          </p>
        </div>

        <div class="overflow-x-auto rounded-md border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-100 font-semibold uppercase text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left">Periode</th>
                <th class="px-3 py-2 text-left">Tanggal Mulai</th>
                <th class="px-3 py-2 text-left">Tanggal Akhir</th>
                <th class="w-28 px-3 py-2 text-center">Status</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200 bg-white">
              <tr v-if="periods.length === 0">
                <td colspan="4" class="px-3 py-5 text-center text-slate-500">
                  Belum ada periode. Isi dan simpan Tanggal Mulai Pembukuan di atas.
                </td>
              </tr>
              <tr v-for="p in periods" v-else :key="p.id">
                <td class="px-3 py-2 font-semibold text-slate-900">{{ formatPeriodLabel(p) }}</td>
                <td class="px-3 py-2 font-mono text-slate-700">{{ p.start_date }}</td>
                <td class="px-3 py-2 font-mono text-slate-700">{{ p.end_date }}</td>
                <td class="px-3 py-2 text-center">
                  <span
                    class="inline-flex rounded-full border px-2 py-0.5 text-[10px] font-medium"
                    :class="
                      p.status === 'open'
                        ? 'border-emerald-200 bg-emerald-100 text-emerald-800'
                        : 'border-slate-300 bg-slate-200 text-slate-700'
                    "
                  >
                    {{ p.status === 'open' ? 'Terbuka' : 'Tutup' }}
                  </span>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </template>

    <!-- Modal Pilih Akun -->
    <BaseModal
      v-model="pickerModalOpen"
      :title="
        pickerTarget?.kind === 'mapping'
          ? `Pilih Akun: ${pickerTarget.def.label}`
          : pickerTarget?.kind === 'payment_method'
            ? `Pilih Akun Kas/Bank: ${pickerTarget.method.name}`
            : 'Pilih Akun'
      "
      max-width="max-w-lg"
    >
      <div class="space-y-3">
        <div>
          <label for="cari-akun-picker" class="sr-only">Cari kode atau nama akun</label>
          <input
            id="cari-akun-picker"
            ref="pickerSearchInput"
            v-model="pickerQuery"
            data-autofocus
            type="text"
            placeholder="Ketik kode atau nama akun... (F4)"
            class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="
              pickerCandidates[pickerSelectedIndex] &&
                chooseAccount(pickerCandidates[pickerSelectedIndex])
            "
          />
        </div>

        <div class="max-h-72 overflow-auto rounded-md border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-100 font-semibold text-slate-700">
              <tr>
                <th class="w-24 px-3 py-2 text-left">Kode</th>
                <th class="px-3 py-2 text-left">Nama Akun</th>
                <th class="w-20 px-3 py-2 text-right">Pilih</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200 bg-white">
              <tr v-if="pickerCandidates.length === 0">
                <td colspan="3" class="px-3 py-6 text-center text-slate-500">
                  Tidak ada akun aktif non-header yang memenuhi syarat.
                </td>
              </tr>
              <tr
                v-for="(acc, idx) in pickerCandidates"
                v-else
                :key="acc.id"
                :ref="(el) => setPickerRowRef(el, idx)"
                class="cursor-pointer"
                :class="
                  idx === pickerSelectedIndex
                    ? 'bg-teal-50 ring-1 ring-inset ring-teal-500'
                    : 'hover:bg-slate-50'
                "
                @click="pickerSelectedIndex = idx"
                @dblclick="chooseAccount(acc)"
              >
                <td class="px-3 py-2 font-mono font-semibold text-slate-900">{{ acc.code }}</td>
                <td class="px-3 py-2 text-slate-800">{{ acc.name }}</td>
                <td class="px-3 py-2 text-right">
                  <button
                    type="button"
                    :disabled="savingPicker"
                    class="rounded bg-teal-600 px-2.5 py-1 text-[11px] font-semibold text-white hover:bg-teal-700"
                    @click.stop="chooseAccount(acc)"
                  >
                    Pilih
                  </button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div class="flex justify-end">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click="pickerModalOpen = false"
          >
            Batal (Esc)
          </button>
        </div>
      </div>
    </BaseModal>
  </div>
</template>

