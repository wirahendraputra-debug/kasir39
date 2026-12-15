<script setup lang="ts">
import { computed, nextTick, onMounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import BaseModal from '@/components/BaseModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { fetchAllPages } from '@/utils/supabasePagination'
import type { Account } from '@/types/accounting'

interface DraftLine {
  uid: string
  accountId: string
  accountLabel: string
  debit: number
  credit: number
  memo: string
}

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

function createEmptyLine(): DraftLine {
  return {
    uid: crypto.randomUUID(),
    accountId: '',
    accountLabel: '',
    debit: 0,
    credit: 0,
    memo: '',
  }
}

const journalDate = ref(getMakassarToday())
const description = ref('')
const lines = ref<DraftLine[]>([createEmptyLine(), createEmptyLine()])
const selectedLineIndex = ref(0)
const saving = ref(false)

const accounts = ref<Account[]>([])
const dateInput = ref<HTMLInputElement | null>(null)
const descInput = ref<HTMLInputElement | null>(null)
const accountBtnRefs = ref<HTMLButtonElement[]>([])
const debitRefs = ref<HTMLInputElement[]>([])
const creditRefs = ref<HTMLInputElement[]>([])
const memoRefs = ref<HTMLInputElement[]>([])

// Modal pilih akun
const pickerModalOpen = ref(false)
const pickerLineIndex = ref(0)
const pickerQuery = ref('')
const pickerSelectedIndex = ref(0)
const pickerSearchInput = ref<HTMLInputElement | null>(null)
const pickerRowRefs = ref<HTMLTableRowElement[]>([])

const postableAccounts = computed(() =>
  accounts.value
    .filter((a) => a.is_active && !a.is_header && a.system_key !== 'current_earnings')
    .sort((a, b) => a.code.localeCompare(b.code))
)

const filteredPickerAccounts = computed(() => {
  const kw = pickerQuery.value.trim().toLowerCase()
  if (!kw) return postableAccounts.value
  return postableAccounts.value.filter(
    (a) => a.code.toLowerCase().includes(kw) || a.name.toLowerCase().includes(kw)
  )
})

watch(filteredPickerAccounts, (list) => {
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

const totalDebit = computed(() =>
  Number(lines.value.reduce((sum, l) => sum + Number(l.debit || 0), 0).toFixed(2))
)

const totalCredit = computed(() =>
  Number(lines.value.reduce((sum, l) => sum + Number(l.credit || 0), 0).toFixed(2))
)

const difference = computed(() => Number((totalDebit.value - totalCredit.value).toFixed(2)))

const isBalanced = computed(() => {
  if (lines.value.length < 2) return false
  if (totalDebit.value <= 0 || difference.value !== 0) return false
  for (const l of lines.value) {
    if (!l.accountId) return false
    const d = Number(l.debit || 0)
    const c = Number(l.credit || 0)
    if (d < 0 || c < 0) return false
    if (!((d === 0 || c === 0) && d + c > 0)) return false
  }
  return true
})

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

function setAccountBtnRef(el: unknown, idx: number) {
  if (el instanceof HTMLButtonElement) accountBtnRefs.value[idx] = el
}
function setDebitRef(el: unknown, idx: number) {
  if (el instanceof HTMLInputElement) debitRefs.value[idx] = el
}
function setCreditRef(el: unknown, idx: number) {
  if (el instanceof HTMLInputElement) creditRefs.value[idx] = el
}
function setMemoRef(el: unknown, idx: number) {
  if (el instanceof HTMLInputElement) memoRefs.value[idx] = el
}
function setPickerRowRef(el: unknown, idx: number) {
  if (el instanceof HTMLTableRowElement) pickerRowRefs.value[idx] = el
}

function handleDebitInput(line: DraftLine) {
  if (Number(line.debit) > 0) line.credit = 0
}

function handleCreditInput(line: DraftLine) {
  if (Number(line.credit) > 0) line.debit = 0
}

function addLine() {
  lines.value.push(createEmptyLine())
  const newIdx = lines.value.length - 1
  selectedLineIndex.value = newIdx
  nextTick(() => accountBtnRefs.value[newIdx]?.focus())
}

function removeLine(idx: number) {
  if (lines.value.length <= 2) {
    showToast('Jurnal harus memiliki minimal 2 baris.', 'error')
    return
  }
  lines.value.splice(idx, 1)
  if (selectedLineIndex.value >= lines.value.length) {
    selectedLineIndex.value = lines.value.length - 1
  }
}

function openAccountPicker(idx: number) {
  selectedLineIndex.value = idx
  pickerLineIndex.value = idx
  pickerQuery.value = ''
  pickerSelectedIndex.value = 0
  pickerModalOpen.value = true
}

function selectAccountForLine(acc: Account) {
  const target = lines.value[pickerLineIndex.value]
  if (target) {
    target.accountId = acc.id
    target.accountLabel = `${acc.code} — ${acc.name}`
  }
  pickerModalOpen.value = false
  nextTick(() => {
    debitRefs.value[pickerLineIndex.value]?.focus()
    debitRefs.value[pickerLineIndex.value]?.select()
  })
}

function handleMemoEnter(idx: number) {
  if (idx < lines.value.length - 1) {
    accountBtnRefs.value[idx + 1]?.focus()
  } else {
    addLine()
  }
}

async function fetchAccounts() {
  try {
    accounts.value = await fetchAllPages<Account>((from, to) =>
      supabase
        .from('accounts')
        .select(
          'id, owner_id, code, name, parent_id, account_type, report_section, normal_balance, is_header, is_active, is_system, system_key, description, created_at, updated_at'
        )
        .order('code', { ascending: true })
        .range(from, to)
    )
  } catch {
    showToast('Gagal memuat daftar akun.', 'error')
  }
}

async function saveJournal() {
  if (saving.value) return
  if (!journalDate.value) {
    showToast('Tanggal jurnal wajib diisi.', 'error')
    dateInput.value?.focus()
    return
  }
  if (!description.value.trim()) {
    showToast('Deskripsi jurnal wajib diisi.', 'error')
    descInput.value?.focus()
    return
  }
  if (!isBalanced.value) {
    showToast('Pastikan minimal 2 baris terisi lengkap dan Debit = Kredit.', 'error')
    return
  }

  saving.value = true
  try {
    const payloadLines = lines.value.map((l) => ({
      account_id: l.accountId,
      debit: Number(l.debit || 0),
      credit: Number(l.credit || 0),
      memo: l.memo.trim(),
    }))

    const { data, error } = await supabase.rpc('create_manual_journal', {
      p_date: journalDate.value,
      p_description: description.value.trim(),
      p_lines: payloadLines,
    })

    if (error) {
      showToast(error.message || 'Gagal menyimpan jurnal manual.', 'error')
      return
    }

    const res = data as { number?: string } | null
    showToast(`Jurnal ${res?.number ?? ''} berhasil disimpan.`, 'success')
    void router.push('/jurnal-umum')
  } catch {
    showToast('Gagal terhubung ke server saat menyimpan jurnal.', 'error')
  } finally {
    saving.value = false
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Tambah Baris',
      allowInInput: true,
      handler: () => {
        if (!pickerModalOpen.value) addLine()
      },
    },
    {
      key: 'F9',
      label: 'Simpan Jurnal',
      allowInInput: true,
      handler: () => {
        if (!pickerModalOpen.value && isBalanced.value) void saveJournal()
      },
    },
    {
      key: 'Delete',
      label: 'Hapus Baris',
      handler: () => {
        if (!pickerModalOpen.value) removeLine(selectedLineIndex.value)
      },
    },
    {
      key: 'ArrowUp',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (pickerModalOpen.value && pickerSelectedIndex.value > 0) {
          pickerSelectedIndex.value--
        }
      },
    },
    {
      key: 'ArrowDown',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (
          pickerModalOpen.value &&
          pickerSelectedIndex.value < filteredPickerAccounts.value.length - 1
        ) {
          pickerSelectedIndex.value++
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
        void router.push('/jurnal-umum')
      },
    },
  ],
  [
    { keys: 'Tab / Enter', label: 'Pindah Sel' },
    { keys: 'F2', label: 'Tambah Baris', action: () => addLine() },
    { keys: 'Del', label: 'Hapus Baris' },
    { keys: 'F9', label: 'Simpan Jurnal' },
    { keys: 'Esc', label: 'Kembali / Tutup' },
  ]
)

onMounted(async () => {
  dateInput.value?.focus()
  await fetchAccounts()
})
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Jurnal Manual</h2>
        <p class="text-xs text-slate-600">
          Catat jurnal penyesuaian atau transaksi akuntansi manual (minimal 2 baris, Debit = Kredit).
        </p>
      </div>

      <button
        type="button"
        class="rounded-md border border-slate-300 bg-white px-3.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
        @click="router.push('/jurnal-umum')"
      >
        ← Kembali ke Jurnal Umum
      </button>
    </div>

    <div class="space-y-4 rounded-lg border border-slate-200 bg-white p-5 shadow-sm">
      <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
        <div>
          <label for="jm-tanggal" class="block text-xs font-medium text-slate-700">
            Tanggal Jurnal
          </label>
          <input
            id="jm-tanggal"
            ref="dateInput"
            v-model="journalDate"
            type="date"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="descInput?.focus()"
          />
        </div>

        <div class="sm:col-span-2">
          <label for="jm-deskripsi" class="block text-xs font-medium text-slate-700">
            Deskripsi / Keterangan
          </label>
          <input
            id="jm-deskripsi"
            ref="descInput"
            v-model="description"
            type="text"
            placeholder="Contoh: Biaya listrik bulan Desember"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="accountBtnRefs[0]?.focus()"
          />
        </div>
      </div>

      <div class="overflow-x-auto rounded-md border border-slate-200">
        <table class="min-w-full divide-y divide-slate-200 text-sm">
          <thead class="bg-slate-100 text-xs font-semibold uppercase text-slate-700">
            <tr>
              <th class="w-12 px-3 py-2 text-center">#</th>
              <th class="px-3 py-2 text-left">Akun</th>
              <th class="w-36 px-3 py-2 text-right">Debit</th>
              <th class="w-36 px-3 py-2 text-right">Kredit</th>
              <th class="w-48 px-3 py-2 text-left">Memo</th>
              <th class="w-20 px-3 py-2 text-right">Aksi</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr
              v-for="(line, idx) in lines"
              :key="line.uid"
              :class="idx === selectedLineIndex ? 'bg-teal-50/40' : ''"
              @click="selectedLineIndex = idx"
            >
              <td class="px-3 py-2 text-center text-xs font-semibold text-slate-500">
                {{ idx + 1 }}
              </td>
              <td class="px-3 py-2">
                <button
                  :ref="(el) => setAccountBtnRef(el, idx)"
                  type="button"
                  class="w-full rounded border border-slate-300 bg-white px-2.5 py-1.5 text-left text-xs hover:bg-slate-50"
                  :class="line.accountId ? 'font-medium text-slate-900' : 'text-slate-400'"
                  @focus="selectedLineIndex = idx"
                  @click="openAccountPicker(idx)"
                >
                  {{ line.accountLabel || 'Pilih akun (Enter / Klik)...' }}
                </button>
              </td>
              <td class="px-3 py-2">
                <input
                  :ref="(el) => setDebitRef(el, idx)"
                  v-model.number="line.debit"
                  type="number"
                  min="0"
                  step="1"
                  class="w-full rounded border border-slate-300 px-2 py-1 text-right text-sm tabular-nums"
                  @focus="selectedLineIndex = idx"
                  @input="handleDebitInput(line)"
                  @keydown.enter.prevent="creditRefs[idx]?.focus(); creditRefs[idx]?.select()"
                />
              </td>
              <td class="px-3 py-2">
                <input
                  :ref="(el) => setCreditRef(el, idx)"
                  v-model.number="line.credit"
                  type="number"
                  min="0"
                  step="1"
                  class="w-full rounded border border-slate-300 px-2 py-1 text-right text-sm tabular-nums"
                  @focus="selectedLineIndex = idx"
                  @input="handleCreditInput(line)"
                  @keydown.enter.prevent="memoRefs[idx]?.focus()"
                />
              </td>
              <td class="px-3 py-2">
                <input
                  :ref="(el) => setMemoRef(el, idx)"
                  v-model="line.memo"
                  type="text"
                  placeholder="Opsional"
                  class="w-full rounded border border-slate-300 px-2 py-1 text-xs"
                  @focus="selectedLineIndex = idx"
                  @keydown.enter.prevent="handleMemoEnter(idx)"
                />
              </td>
              <td class="px-3 py-2 text-right">
                <button
                  type="button"
                  class="rounded border border-red-200 bg-red-50 px-2 py-1 text-xs font-medium text-red-700 hover:bg-red-100"
                  @click="removeLine(idx)"
                >
                  Hapus
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <div class="flex flex-wrap items-center justify-between gap-4 rounded-md border border-slate-200 bg-slate-50 p-3.5">
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-xs font-semibold text-slate-700 hover:bg-slate-100"
          @click="addLine"
        >
          + Tambah Baris (F2)
        </button>

        <div class="flex flex-wrap items-center gap-6 text-xs">
          <div>
            <span class="text-slate-500">Total Debit:</span>
            <p class="text-sm font-bold tabular-nums text-slate-900">
              {{ formatCurrency(totalDebit) }}
            </p>
          </div>
          <div>
            <span class="text-slate-500">Total Kredit:</span>
            <p class="text-sm font-bold tabular-nums text-slate-900">
              {{ formatCurrency(totalCredit) }}
            </p>
          </div>
          <div>
            <span class="text-slate-500">Selisih:</span>
            <p
              class="text-sm font-bold tabular-nums"
              :class="difference === 0 && totalDebit > 0 ? 'text-emerald-700' : 'text-red-700'"
            >
              {{ formatCurrency(Math.abs(difference)) }}
              <span v-if="difference === 0 && totalDebit > 0">(Seimbang)</span>
            </p>
          </div>
        </div>

        <button
          type="button"
          :disabled="saving || !isBalanced"
          class="rounded-md bg-teal-600 px-5 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:cursor-not-allowed disabled:opacity-50"
          @click="saveJournal"
        >
          {{ saving ? 'Menyimpan...' : 'Simpan Jurnal (F9)' }}
        </button>
      </div>
    </div>

    <!-- Modal Pilih Akun -->
    <BaseModal v-model="pickerModalOpen" title="Pilih Akun" max-width="max-w-lg">
      <div class="space-y-3">
        <input
          ref="pickerSearchInput"
          v-model="pickerQuery"
          data-autofocus
          type="text"
          placeholder="Cari kode atau nama akun..."
          class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          @keydown.enter.prevent="
            filteredPickerAccounts[pickerSelectedIndex] &&
              selectAccountForLine(filteredPickerAccounts[pickerSelectedIndex])
          "
        />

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
              <tr v-if="filteredPickerAccounts.length === 0">
                <td colspan="3" class="px-3 py-6 text-center text-slate-500">
                  Tidak ada akun yang cocok.
                </td>
              </tr>
              <tr
                v-for="(acc, idx) in filteredPickerAccounts"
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
                @dblclick="selectAccountForLine(acc)"
              >
                <td class="px-3 py-2 font-mono font-semibold text-slate-900">{{ acc.code }}</td>
                <td class="px-3 py-2 text-slate-800">{{ acc.name }}</td>
                <td class="px-3 py-2 text-right">
                  <button
                    type="button"
                    class="rounded bg-teal-600 px-2.5 py-1 text-[11px] font-semibold text-white hover:bg-teal-700"
                    @click.stop="selectAccountForLine(acc)"
                  >
                    Pilih
                  </button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </BaseModal>
  </div>
</template>

