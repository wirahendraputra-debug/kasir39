<script setup lang="ts">
import { computed, nextTick, onMounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { downloadCsvFile } from '@/utils/csv'
import { fetchAllPages } from '@/utils/supabasePagination'
import type { Account, AccountType, NormalBalance, ReportSection } from '@/types/accounting'

interface TreeRow {
  account: Account
  depth: number
  hasChildren: boolean
  isExpanded: boolean
}

const ACCOUNT_TYPE_LABELS: Record<AccountType, string> = {
  aset: 'Aset',
  kewajiban: 'Kewajiban',
  ekuitas: 'Ekuitas',
  pendapatan: 'Pendapatan',
  beban: 'Beban',
}

const REPORT_SECTION_LABELS: Record<ReportSection, string> = {
  aset: 'Aset',
  aset_lancar: 'Aset Lancar',
  aset_tetap: 'Aset Tetap',
  kewajiban: 'Kewajiban',
  kewajiban_pendek: 'Kewajiban Jangka Pendek',
  kewajiban_panjang: 'Kewajiban Jangka Panjang',
  ekuitas: 'Ekuitas',
  pendapatan: 'Pendapatan',
  hpp: 'Harga Pokok Penjualan',
  beban_operasional: 'Beban Operasional',
  pendapatan_lain: 'Pendapatan Lain-lain',
  beban_lain: 'Beban Lain-lain',
}

const { showToast } = useToast()

const accounts = ref<Account[]>([])
const loading = ref(false)
const searchQuery = ref('')
const typeFilter = ref<'all' | AccountType>('all')
const showInactive = ref(false)
const expandedIds = ref<Set<string>>(new Set())
const selectedIndex = ref(0)
const searchInput = ref<HTMLInputElement | null>(null)
const rowRefs = ref<HTMLTableRowElement[]>([])

// Modal Tambah / Edit
const formModalOpen = ref(false)
const editingAccount = ref<Account | null>(null)
const formParentId = ref<string>('')
const formCode = ref('')
const formName = ref('')
const formAccountType = ref<AccountType>('aset')
const formReportSection = ref<ReportSection>('aset_lancar')
const formNormalBalance = ref<NormalBalance>('D')
const formIsHeader = ref(false)
const formDescription = ref('')
const saving = ref(false)
const codeInput = ref<HTMLInputElement | null>(null)
const nameInput = ref<HTMLInputElement | null>(null)
const descInput = ref<HTMLInputElement | null>(null)

// Modal Konfirmasi Nonaktifkan / Aktifkan
const confirmModalOpen = ref(false)
const targetAccount = ref<Account | null>(null)
const togglingStatus = ref(false)

const isAnyModalOpen = computed(() => formModalOpen.value || confirmModalOpen.value)

const accountMap = computed(() => {
  const map = new Map<string, Account>()
  for (const acc of accounts.value) {
    map.set(acc.id, acc)
  }
  return map
})

const childrenMap = computed(() => {
  const map = new Map<string | null, Account[]>()
  const sorted = [...accounts.value].sort((a, b) => a.code.localeCompare(b.code))
  for (const acc of sorted) {
    const key = acc.parent_id ?? null
    const list = map.get(key) ?? []
    list.push(acc)
    map.set(key, list)
  }
  return map
})

const headerOptions = computed(() =>
  [...accounts.value]
    .filter((a) => a.is_header && a.is_active)
    .sort((a, b) => a.code.localeCompare(b.code))
)

const isFiltering = computed(
  () => searchQuery.value.trim() !== '' || typeFilter.value !== 'all'
)

const visibleTreeRows = computed<TreeRow[]>(() => {
  const kw = searchQuery.value.trim().toLowerCase()
  const activeFiltered = accounts.value.filter((acc) => showInactive.value || acc.is_active)
  const visibleIds = new Set(activeFiltered.map((a) => a.id))

  // Jika sedang mencari atau memfilter tipe, tampilkan baris yang cocok + seluruh induknya
  const matchedIds = new Set<string>()
  if (isFiltering.value) {
    for (const acc of activeFiltered) {
      const matchType = typeFilter.value === 'all' || acc.account_type === typeFilter.value
      const matchSearch =
        !kw ||
        acc.code.toLowerCase().includes(kw) ||
        acc.name.toLowerCase().includes(kw)
      if (matchType && matchSearch) {
        matchedIds.add(acc.id)
        let curParentId = acc.parent_id
        while (curParentId) {
          matchedIds.add(curParentId)
          curParentId = accountMap.value.get(curParentId)?.parent_id ?? null
        }
      }
    }
  }

  const result: TreeRow[] = []

  function walk(parentId: string | null, depth: number) {
    const children = childrenMap.value.get(parentId) ?? []
    for (const acc of children) {
      if (!visibleIds.has(acc.id)) continue
      if (isFiltering.value && !matchedIds.has(acc.id)) continue

      const accChildren = (childrenMap.value.get(acc.id) ?? []).filter(
        (c) => visibleIds.has(c.id) && (!isFiltering.value || matchedIds.has(c.id))
      )
      const hasChildren = accChildren.length > 0
      const isExpanded = isFiltering.value ? true : expandedIds.value.has(acc.id)

      result.push({
        account: acc,
        depth,
        hasChildren,
        isExpanded,
      })

      if (hasChildren && isExpanded) {
        walk(acc.id, depth + 1)
      }
    }
  }

  walk(null, 0)
  return result
})

const selectedRow = computed<TreeRow | null>(() => {
  if (selectedIndex.value < 0 || selectedIndex.value >= visibleTreeRows.value.length) return null
  return visibleTreeRows.value[selectedIndex.value]
})

watch(visibleTreeRows, (list) => {
  if (list.length === 0) selectedIndex.value = -1
  else if (selectedIndex.value < 0 || selectedIndex.value >= list.length) {
    selectedIndex.value = 0
  }
})

watch(selectedIndex, async (idx) => {
  if (idx < 0) return
  await nextTick()
  rowRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
})

function setRowRef(el: unknown, index: number) {
  if (el instanceof HTMLTableRowElement) {
    rowRefs.value[index] = el
  }
}

async function fetchAccounts(preserveExpanded = false) {
  loading.value = true
  try {
    // Pastikan COA standar tersedia untuk outlet baru
    await supabase.rpc('ensure_default_coa')

    const rows = await fetchAllPages<Account>((from, to) =>
      supabase
        .from('accounts')
        .select(
          'id, owner_id, code, name, parent_id, account_type, report_section, normal_balance, is_header, is_active, is_system, system_key, description, created_at, updated_at'
        )
        .order('code', { ascending: true })
        .range(from, to)
    )

    accounts.value = rows
    if (!preserveExpanded || expandedIds.value.size === 0) {
      expandedIds.value = new Set(rows.filter((r) => r.is_header).map((r) => r.id))
    }
  } catch {
    showToast('Gagal memuat daftar akun (COA). Periksa koneksi internet Anda.', 'error')
  } finally {
    loading.value = false
  }
}

function toggleExpand(accountId: string) {
  const next = new Set(expandedIds.value)
  if (next.has(accountId)) next.delete(accountId)
  else next.add(accountId)
  expandedIds.value = next
}

function suggestNextChildCode(parent: Account): string {
  const existingCodes = new Set(accounts.value.map((a) => a.code))
  const directChildren = (childrenMap.value.get(parent.id) ?? []).map((c) => c.code)
  const parentNum = Number(parent.code)

  if (!Number.isNaN(parentNum)) {
    // Cari step yang pas (mis. 1000 -> +100, 1100 -> +10, 1110 -> +1)
    let step = 1
    if (parent.code.endsWith('000')) step = 100
    else if (parent.code.endsWith('00')) step = 10
    else if (parent.code.endsWith('0')) step = 1

    const maxChildNum = directChildren.reduce((max, c) => {
      const n = Number(c)
      return !Number.isNaN(n) && n > max ? n : max
    }, parentNum)

    let candidateNum = maxChildNum === parentNum ? parentNum + step : maxChildNum + 1
    for (let i = 0; i < 100; i++) {
      const candidate = String(candidateNum)
      if (!existingCodes.has(candidate) && candidate.length >= 4 && candidate.length <= 6) {
        return candidate
      }
      candidateNum++
    }
  }

  for (let suffix = 1; suffix <= 99; suffix++) {
    const candidate = `${parent.code}${String(suffix).padStart(2, '0')}`.slice(0, 6)
    if (!existingCodes.has(candidate)) return candidate
  }
  return ''
}

function applyParentDefaults(parentId: string) {
  const parent = accountMap.value.get(parentId)
  if (!parent) return
  formAccountType.value = parent.account_type
  formReportSection.value = parent.report_section
  formNormalBalance.value = parent.normal_balance
  if (!editingAccount.value) {
    formCode.value = suggestNextChildCode(parent)
  }
}

function openCreateModal() {
  editingAccount.value = null
  const defaultParent =
    (selectedRow.value?.account.is_header
      ? selectedRow.value.account
      : selectedRow.value?.account.parent_id
        ? accountMap.value.get(selectedRow.value.account.parent_id)
        : null) ?? headerOptions.value[0]

  formParentId.value = defaultParent?.id ?? ''
  formName.value = ''
  formDescription.value = ''
  formIsHeader.value = false
  if (defaultParent) {
    applyParentDefaults(defaultParent.id)
  } else {
    formCode.value = ''
    formAccountType.value = 'aset'
    formReportSection.value = 'aset_lancar'
    formNormalBalance.value = 'D'
  }
  formModalOpen.value = true
}

function openEditModal(acc: Account) {
  editingAccount.value = acc
  formParentId.value = acc.parent_id ?? ''
  formCode.value = acc.code
  formName.value = acc.name
  formAccountType.value = acc.account_type
  formReportSection.value = acc.report_section
  formNormalBalance.value = acc.normal_balance
  formIsHeader.value = acc.is_header
  formDescription.value = acc.description
  formModalOpen.value = true
}

function openToggleActiveModal(acc: Account) {
  if (acc.is_system) {
    showToast('Akun sistem tidak boleh dinonaktifkan.', 'error')
    return
  }
  targetAccount.value = acc
  confirmModalOpen.value = true
}

async function saveAccount() {
  if (saving.value) return
  const code = formCode.value.trim()
  const name = formName.value.trim()

  if (!/^\d{4,6}$/.test(code)) {
    showToast('Kode akun harus berupa 4 sampai 6 digit angka.', 'error')
    codeInput.value?.focus()
    return
  }
  if (!name) {
    showToast('Nama akun wajib diisi.', 'error')
    nameInput.value?.focus()
    return
  }
  if (!formParentId.value && !editingAccount.value) {
    showToast('Pilih akun induk (header) terlebih dahulu.', 'error')
    return
  }

  saving.value = true
  try {
    if (editingAccount.value) {
      const acc = editingAccount.value
      const updatePayload = acc.is_system
        ? {
            name,
            description: formDescription.value.trim(),
          }
        : {
            code,
            name,
            parent_id: formParentId.value || null,
            account_type: formAccountType.value,
            report_section: formReportSection.value,
            normal_balance: formNormalBalance.value,
            is_header: formIsHeader.value,
            description: formDescription.value.trim(),
          }

      const { error } = await supabase
        .from('accounts')
        .update(updatePayload)
        .eq('id', acc.id)

      if (error) {
        showToast(error.message || 'Gagal menyimpan perubahan akun.', 'error')
        return
      }
      showToast(`Akun ${code} berhasil diperbarui.`, 'success')
    } else {
      const { error } = await supabase.from('accounts').insert({
        code,
        name,
        parent_id: formParentId.value || null,
        account_type: formAccountType.value,
        report_section: formReportSection.value,
        normal_balance: formNormalBalance.value,
        is_header: formIsHeader.value,
        description: formDescription.value.trim(),
      })

      if (error) {
        showToast(error.message || 'Gagal menambah akun baru.', 'error')
        return
      }
      if (formParentId.value) {
        const next = new Set(expandedIds.value)
        next.add(formParentId.value)
        expandedIds.value = next
      }
      showToast(`Akun ${code} berhasil ditambahkan.`, 'success')
    }

    formModalOpen.value = false
    await fetchAccounts(true)
  } catch {
    showToast('Gagal terhubung ke server saat menyimpan akun.', 'error')
  } finally {
    saving.value = false
  }
}

async function confirmToggleActive() {
  if (!targetAccount.value || togglingStatus.value) return
  togglingStatus.value = true
  const nextActive = !targetAccount.value.is_active
  try {
    const { error } = await supabase
      .from('accounts')
      .update({ is_active: nextActive })
      .eq('id', targetAccount.value.id)

    if (error) {
      showToast(error.message || 'Gagal mengubah status akun.', 'error')
      return
    }

    showToast(
      nextActive
        ? `Akun ${targetAccount.value.code} diaktifkan kembali.`
        : `Akun ${targetAccount.value.code} dinonaktifkan.`,
      'success'
    )
    confirmModalOpen.value = false
    await fetchAccounts(true)
  } catch {
    showToast('Gagal terhubung ke server saat mengubah status akun.', 'error')
  } finally {
    togglingStatus.value = false
  }
}

function handleExportCsv() {
  const rows: Array<Array<string | number>> = [
    [
      'Kode',
      'Nama Akun',
      'Kode Induk',
      'Tipe',
      'Bagian Laporan',
      'Saldo Normal',
      'Header',
      'Status',
      'Akun Sistem',
      'System Key',
      'Deskripsi',
    ],
    ...accounts.value.map((acc) => {
      const parentCode = acc.parent_id ? (accountMap.value.get(acc.parent_id)?.code ?? '') : ''
      return [
        acc.code,
        acc.name,
        parentCode,
        ACCOUNT_TYPE_LABELS[acc.account_type],
        REPORT_SECTION_LABELS[acc.report_section],
        acc.normal_balance === 'D' ? 'Debit' : 'Kredit',
        acc.is_header ? 'Ya' : 'Tidak',
        acc.is_active ? 'Aktif' : 'Nonaktif',
        acc.is_system ? 'Ya' : 'Tidak',
        acc.system_key ?? '',
        acc.description,
      ]
    }),
  ]
  const dateStamp = new Date().toISOString().slice(0, 10)
  downloadCsvFile(`daftar-akun-coa-${dateStamp}.csv`, rows)
  showToast(`Daftar akun (${accounts.value.length} baris) berhasil diunduh.`, 'success')
}

function moveSelection(delta: number) {
  const count = visibleTreeRows.value.length
  if (count === 0) return
  if (selectedIndex.value < 0) {
    selectedIndex.value = 0
    return
  }
  const next = selectedIndex.value + delta
  if (next >= 0 && next < count) {
    selectedIndex.value = next
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Tambah Akun',
      handler: () => {
        if (!isAnyModalOpen.value) openCreateModal()
      },
    },
    {
      key: 'F4',
      label: 'Cari Akun',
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
        if (!isAnyModalOpen.value) moveSelection(-1)
      },
    },
    {
      key: 'ArrowDown',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (!isAnyModalOpen.value) moveSelection(1)
      },
    },
    {
      key: 'ArrowRight',
      label: 'Buka Cabang',
      handler: () => {
        if (isAnyModalOpen.value || !selectedRow.value) return
        if (selectedRow.value.hasChildren && !selectedRow.value.isExpanded) {
          toggleExpand(selectedRow.value.account.id)
        }
      },
    },
    {
      key: 'ArrowLeft',
      label: 'Tutup Cabang',
      handler: () => {
        if (isAnyModalOpen.value || !selectedRow.value) return
        if (selectedRow.value.hasChildren && selectedRow.value.isExpanded) {
          toggleExpand(selectedRow.value.account.id)
        } else if (selectedRow.value.account.parent_id) {
          const parentIdx = visibleTreeRows.value.findIndex(
            (r) => r.account.id === selectedRow.value?.account.parent_id
          )
          if (parentIdx >= 0) selectedIndex.value = parentIdx
        }
      },
    },
    {
      key: 'Enter',
      label: 'Edit Akun',
      handler: () => {
        if (!isAnyModalOpen.value && selectedRow.value) {
          openEditModal(selectedRow.value.account)
        }
      },
    },
    {
      key: 'Delete',
      label: 'Nonaktifkan Akun',
      handler: () => {
        if (!isAnyModalOpen.value && selectedRow.value) {
          openToggleActiveModal(selectedRow.value.account)
        }
      },
    },
  ],
  [
    { keys: 'F2', label: 'Tambah Akun', action: () => openCreateModal() },
    {
      keys: 'F4',
      label: 'Cari',
      action: () => {
        searchInput.value?.focus()
        searchInput.value?.select()
      },
    },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: '← / →', label: 'Tutup / Buka Cabang' },
    { keys: 'Enter', label: 'Edit' },
    { keys: 'Del', label: 'Nonaktifkan' },
    { keys: 'Esc', label: 'Tutup Modal' },
  ]
)

onMounted(async () => {
  searchInput.value?.focus()
  await fetchAccounts()
})
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Daftar Akun (COA)</h2>
        <p class="text-xs text-slate-600">
          Master Bagan Akun Akuntansi bertingkat. Akun sistem tidak dapat dihapus atau dinonaktifkan.
        </p>
      </div>

      <div class="flex items-center gap-2">
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-3.5 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-100"
          @click="handleExportCsv"
        >
          Export CSV
        </button>
        <button
          type="button"
          class="rounded-md bg-teal-600 px-4 py-2 text-xs font-semibold text-white hover:bg-teal-700"
          @click="openCreateModal"
        >
          + Tambah Akun (F2)
        </button>
      </div>
    </div>

    <div class="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-slate-200 bg-white p-3.5 shadow-sm">
      <div class="flex flex-wrap items-center gap-2">
        <div class="w-64">
          <label for="cari-coa" class="sr-only">Cari kode atau nama akun</label>
          <input
            id="cari-coa"
            ref="searchInput"
            v-model="searchQuery"
            type="text"
            placeholder="Cari kode atau nama akun... (F4)"
            class="w-full rounded-md border border-slate-300 px-3 py-1.5 text-sm text-slate-900"
          />
        </div>

        <select
          v-model="typeFilter"
          aria-label="Filter tipe akun"
          class="rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
        >
          <option value="all">Semua Tipe</option>
          <option value="aset">Aset</option>
          <option value="kewajiban">Kewajiban</option>
          <option value="ekuitas">Ekuitas</option>
          <option value="pendapatan">Pendapatan</option>
          <option value="beban">Beban</option>
        </select>

        <label class="inline-flex cursor-pointer items-center gap-2 pl-2 text-xs font-medium text-slate-700">
          <input
            v-model="showInactive"
            type="checkbox"
            class="h-4 w-4 rounded border-slate-300 text-teal-600"
          />
          <span>Tampilkan akun nonaktif</span>
        </label>
      </div>

      <span class="text-xs text-slate-500">
        Total tampil: <strong>{{ visibleTreeRows.length }}</strong> akun
      </span>
    </div>

    <div class="overflow-x-auto rounded-lg border border-slate-200 bg-white shadow-sm">
      <table class="min-w-full divide-y divide-slate-200 text-sm">
        <thead class="bg-slate-100 text-xs font-semibold uppercase text-slate-700">
          <tr>
            <th class="w-40 px-4 py-2.5 text-left">Kode</th>
            <th class="px-4 py-2.5 text-left">Nama Akun</th>
            <th class="w-32 px-4 py-2.5 text-left">Tipe</th>
            <th class="w-28 px-4 py-2.5 text-center">Saldo Normal</th>
            <th class="w-28 px-4 py-2.5 text-center">Status</th>
            <th class="w-40 px-4 py-2.5 text-right">Aksi</th>
          </tr>
        </thead>
        <tbody class="divide-y divide-slate-200 bg-white">
          <tr v-if="loading">
            <td colspan="6" class="px-4 py-8 text-center text-xs text-slate-500">
              Memuat daftar akun...
            </td>
          </tr>
          <tr v-else-if="visibleTreeRows.length === 0">
            <td colspan="6" class="px-4 py-8 text-center text-xs text-slate-500">
              Tidak ada akun yang cocok.
            </td>
          </tr>
          <tr
            v-for="(row, idx) in visibleTreeRows"
            v-else
            :key="row.account.id"
            :ref="(el) => setRowRef(el, idx)"
            class="cursor-pointer transition-colors"
            :class="[
              !row.account.is_active ? 'bg-slate-50/80 text-slate-400' : '',
              idx === selectedIndex
                ? 'bg-teal-50 ring-1 ring-inset ring-teal-500'
                : 'hover:bg-slate-50',
            ]"
            @click="selectedIndex = idx"
            @dblclick="openEditModal(row.account)"
          >
            <td class="px-4 py-2 font-mono text-xs">
              <div
                class="flex items-center gap-1.5"
                :style="{ paddingLeft: `${row.depth * 18}px` }"
              >
                <button
                  v-if="row.hasChildren"
                  type="button"
                  tabindex="-1"
                  class="flex h-5 w-5 items-center justify-center rounded text-slate-500 hover:bg-slate-200"
                  :aria-label="row.isExpanded ? 'Tutup cabang' : 'Buka cabang'"
                  @click.stop="toggleExpand(row.account.id)"
                >
                  {{ row.isExpanded ? '▾' : '▸' }}
                </button>
                <span v-else class="inline-block w-5" />
                <span :class="row.account.is_header ? 'font-bold text-slate-900' : 'font-medium'">
                  {{ row.account.code }}
                </span>
              </div>
            </td>

            <td class="px-4 py-2">
              <div class="flex flex-wrap items-center gap-2">
                <span
                  :class="[
                    row.account.is_header ? 'font-bold text-slate-900' : 'text-slate-800',
                    !row.account.is_active ? 'text-slate-400' : '',
                  ]"
                >
                  {{ row.account.name }}
                </span>
                <span
                  v-if="row.account.is_header"
                  class="rounded border border-slate-200 bg-slate-100 px-1.5 py-0.5 text-[10px] font-semibold text-slate-600"
                >
                  Header
                </span>
                <span
                  v-if="row.account.is_system"
                  class="inline-flex items-center gap-1 rounded border border-teal-200 bg-teal-50 px-1.5 py-0.5 text-[10px] font-semibold text-teal-800"
                  title="Akun sistem"
                >
                  <svg class="h-3 w-3" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      d="M12 15v2m-6 4h12a2 2 0 002-2v-6a2 2 0 00-2-2H6a2 2 0 00-2 2v6a2 2 0 002 2zm10-10V7a4 4 0 00-8 0v4h8z"
                    />
                  </svg>
                  Akun sistem
                </span>
              </div>
            </td>

            <td class="px-4 py-2 text-xs">
              {{ ACCOUNT_TYPE_LABELS[row.account.account_type] }}
            </td>

            <td class="px-4 py-2 text-center text-xs font-medium">
              {{ row.account.normal_balance === 'D' ? 'Debit' : 'Kredit' }}
            </td>

            <td class="px-4 py-2 text-center">
              <span
                class="inline-flex rounded-full border px-2 py-0.5 text-[11px] font-medium"
                :class="
                  row.account.is_active
                    ? 'border-emerald-200 bg-emerald-100 text-emerald-800'
                    : 'border-slate-300 bg-slate-200 text-slate-700'
                "
              >
                {{ row.account.is_active ? 'Aktif' : 'Nonaktif' }}
              </span>
            </td>

            <td class="px-4 py-2 text-right">
              <div class="inline-flex items-center gap-1.5">
                <button
                  type="button"
                  class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
                  @click.stop="openEditModal(row.account)"
                >
                  Edit
                </button>
                <button
                  v-if="!row.account.is_system"
                  type="button"
                  class="rounded border px-2.5 py-1 text-xs font-medium"
                  :class="
                    row.account.is_active
                      ? 'border-red-200 bg-red-50 text-red-700 hover:bg-red-100'
                      : 'border-emerald-200 bg-emerald-50 text-emerald-700 hover:bg-emerald-100'
                  "
                  @click.stop="openToggleActiveModal(row.account)"
                >
                  {{ row.account.is_active ? 'Nonaktifkan' : 'Aktifkan' }}
                </button>
              </div>
            </td>
          </tr>
        </tbody>
      </table>
    </div>

    <!-- Modal Tambah / Edit Akun -->
    <BaseModal
      v-model="formModalOpen"
      :title="editingAccount ? `Edit Akun ${editingAccount.code}` : 'Tambah Akun Baru'"
      max-width="max-w-lg"
    >
      <form class="space-y-3.5" @submit.prevent="saveAccount">
        <div
          v-if="editingAccount?.is_system"
          class="rounded-md border border-teal-200 bg-teal-50 px-3 py-2 text-xs text-teal-900"
        >
          Ini adalah <strong>Akun sistem</strong>. Hanya nama dan deskripsi yang dapat diubah.
        </div>

        <div>
          <label for="coa-induk" class="block text-xs font-medium text-slate-700">
            Akun Induk (Header)
          </label>
          <select
            id="coa-induk"
            v-model="formParentId"
            :disabled="Boolean(editingAccount?.is_system) || (Boolean(editingAccount) && !editingAccount?.parent_id)"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 disabled:bg-slate-100"
            @change="applyParentDefaults(formParentId)"
          >
            <option v-if="editingAccount && !editingAccount.parent_id" value="">
              -- Akun Utama (Root) --
            </option>
            <option v-for="hdr in headerOptions" :key="hdr.id" :value="hdr.id">
              {{ hdr.code }} — {{ hdr.name }}
            </option>
          </select>
        </div>

        <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
          <div>
            <label for="coa-kode" class="block text-xs font-medium text-slate-700">
              Kode Akun (4-6 digit angka)
            </label>
            <input
              id="coa-kode"
              ref="codeInput"
              v-model="formCode"
              type="text"
              inputmode="numeric"
              :disabled="Boolean(editingAccount?.is_system)"
              placeholder="Contoh: 1124"
              class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 font-mono text-sm text-slate-900 disabled:bg-slate-100"
              @keydown.enter.prevent="nameInput?.focus()"
            />
          </div>

          <div>
            <label for="coa-normal" class="block text-xs font-medium text-slate-700">
              Saldo Normal
            </label>
            <select
              id="coa-normal"
              v-model="formNormalBalance"
              :disabled="Boolean(editingAccount?.is_system)"
              class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 disabled:bg-slate-100"
            >
              <option value="D">Debit (D)</option>
              <option value="K">Kredit (K)</option>
            </select>
          </div>
        </div>

        <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
          <div>
            <label class="block text-xs font-medium text-slate-700">Tipe Akun</label>
            <input
              :value="ACCOUNT_TYPE_LABELS[formAccountType]"
              type="text"
              disabled
              class="mt-1 w-full rounded-md border border-slate-200 bg-slate-100 px-3 py-2 text-sm text-slate-700"
            />
          </div>

          <div>
            <label class="block text-xs font-medium text-slate-700">Bagian Laporan</label>
            <input
              :value="REPORT_SECTION_LABELS[formReportSection]"
              type="text"
              disabled
              class="mt-1 w-full rounded-md border border-slate-200 bg-slate-100 px-3 py-2 text-sm text-slate-700"
            />
          </div>
        </div>

        <div>
          <label for="coa-nama" class="block text-xs font-medium text-slate-700">
            Nama Akun
          </label>
          <input
            id="coa-nama"
            ref="nameInput"
            v-model="formName"
            data-autofocus
            type="text"
            placeholder="Contoh: Bank BCA"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="descInput?.focus()"
          />
        </div>

        <div>
          <label for="coa-deskripsi" class="block text-xs font-medium text-slate-700">
            Deskripsi (Opsional)
          </label>
          <input
            id="coa-deskripsi"
            ref="descInput"
            v-model="formDescription"
            type="text"
            placeholder="Keterangan penggunaan akun"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <label class="inline-flex cursor-pointer items-center gap-2 text-xs font-medium text-slate-700">
          <input
            v-model="formIsHeader"
            type="checkbox"
            :disabled="Boolean(editingAccount?.is_system)"
            class="h-4 w-4 rounded border-slate-300 text-teal-600 disabled:opacity-50"
          />
          <span>Akun Header (hanya untuk pengelompokan, tidak bisa diposting)</span>
        </label>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="formModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="saving"
            class="rounded-md bg-teal-600 px-4 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-60"
          >
            {{ saving ? 'Menyimpan...' : 'Simpan (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <!-- Modal Konfirmasi Nonaktifkan / Aktifkan -->
    <BaseModal
      v-model="confirmModalOpen"
      :title="targetAccount?.is_active ? 'Nonaktifkan Akun' : 'Aktifkan Akun'"
    >
      <div class="space-y-4">
        <p class="text-sm text-slate-700">
          Apakah Anda yakin ingin
          <strong>{{ targetAccount?.is_active ? 'menonaktifkan' : 'mengaktifkan kembali' }}</strong>
          akun
          <strong class="font-mono">{{ targetAccount?.code }}</strong> —
          <strong>{{ targetAccount?.name }}</strong>?
        </p>

        <div class="flex justify-end gap-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-1.5 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="confirmModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="button"
            :disabled="togglingStatus"
            class="rounded-md px-4 py-1.5 text-sm font-semibold text-white disabled:opacity-50"
            :class="
              targetAccount?.is_active
                ? 'bg-red-600 hover:bg-red-700'
                : 'bg-teal-600 hover:bg-teal-700'
            "
            @click="confirmToggleActive"
          >
            {{
              togglingStatus
                ? 'Memproses...'
                : targetAccount?.is_active
                  ? 'Nonaktifkan'
                  : 'Aktifkan'
            }}
          </button>
        </div>
      </div>
    </BaseModal>
  </div>
</template>

