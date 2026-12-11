<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import DataTable, { type TableColumn } from '@/components/DataTable.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import type { Unit } from '@/types/unit'

const columns: TableColumn[] = [
  { key: 'name', label: 'Nama Satuan' },
  { key: 'default_conversion', label: 'Konversi Default', width: 'w-44', align: 'right' },
  { key: 'is_active', label: 'Status', width: 'w-32', align: 'center' },
]

const units = ref<Unit[]>([])
const loading = ref(false)
const pageError = ref('')
const { showToast } = useToast()

watch(pageError, (msg) => {
  if (msg) {
    showToast(msg, 'error')
    pageError.value = ''
  }
})
const searchQuery = ref('')
const showInactive = ref(false)
const selectedIndex = ref(0)
const searchInput = ref<HTMLInputElement | null>(null)

// Modal tambah / edit
const formModalOpen = ref(false)
const editingUnit = ref<Unit | null>(null)
const formName = ref('')
const formDefaultConversion = ref(1)
const formError = ref('')
const saving = ref(false)
const conversionInput = ref<HTMLInputElement | null>(null)

// Modal konfirmasi nonaktifkan / aktifkan
const confirmModalOpen = ref(false)
const targetUnit = ref<Unit | null>(null)
const confirmError = ref('')
const updatingStatus = ref(false)

const isAnyModalOpen = computed(() => formModalOpen.value || confirmModalOpen.value)

const filteredUnits = computed(() => {
  const keyword = searchQuery.value.trim().toLowerCase()
  return units.value.filter((item) => {
    if (!showInactive.value && !item.is_active) return false
    if (!keyword) return true
    return item.name.toLowerCase().includes(keyword)
  })
})

const selectedUnit = computed<Unit | null>(() => {
  if (selectedIndex.value < 0 || selectedIndex.value >= filteredUnits.value.length) {
    return null
  }
  return filteredUnits.value[selectedIndex.value]
})

watch(filteredUnits, (list) => {
  if (list.length === 0) {
    selectedIndex.value = -1
  } else if (selectedIndex.value < 0 || selectedIndex.value >= list.length) {
    selectedIndex.value = 0
  }
})

async function fetchUnits() {
  loading.value = true
  pageError.value = ''
  try {
    const { data, error } = await supabase
      .from('units')
      .select('id, name, default_conversion, is_active, created_at')
      .order('name', { ascending: true })

    if (error) {
      pageError.value = 'Gagal memuat data satuan.'
      return
    }
    units.value = (data ?? []).map((u) => ({
      ...u,
      default_conversion: Number(u.default_conversion),
    }))
  } catch {
    pageError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    loading.value = false
  }
}

function moveSelection(delta: number) {
  const count = filteredUnits.value.length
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

function openCreateModal() {
  editingUnit.value = null
  formName.value = ''
  formDefaultConversion.value = 1
  formError.value = ''
  formModalOpen.value = true
}

function openEditModal(unit: Unit) {
  editingUnit.value = unit
  formName.value = unit.name
  formDefaultConversion.value = unit.default_conversion
  formError.value = ''
  formModalOpen.value = true
}

function openConfirmModal(unit: Unit) {
  targetUnit.value = unit
  confirmError.value = ''
  confirmModalOpen.value = true
}

async function saveUnit() {
  if (saving.value) return
  const trimmedName = formName.value.trim()
  const conv = Number(formDefaultConversion.value)

  if (!trimmedName) {
    formError.value = 'Nama satuan wajib diisi.'
    return
  }
  if (Number.isNaN(conv) || conv <= 0) {
    formError.value = 'Konversi default harus lebih dari 0.'
    return
  }

  saving.value = true
  formError.value = ''
  try {
    if (editingUnit.value) {
      const { error } = await supabase
        .from('units')
        .update({ name: trimmedName, default_conversion: conv })
        .eq('id', editingUnit.value.id)

      if (error) {
        formError.value =
          error.code === '23505' ? 'Nama satuan sudah ada.' : 'Gagal menyimpan perubahan satuan.'
        return
      }
    } else {
      const { error } = await supabase
        .from('units')
        .insert({ name: trimmedName, default_conversion: conv })

      if (error) {
        formError.value =
          error.code === '23505' ? 'Nama satuan sudah ada.' : 'Gagal menambah satuan.'
        return
      }
    }

    formModalOpen.value = false
    await fetchUnits()
    const idx = filteredUnits.value.findIndex(
      (u) => u.name.toLowerCase() === trimmedName.toLowerCase()
    )
    if (idx >= 0) selectedIndex.value = idx
  } catch {
    formError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    saving.value = false
  }
}

async function toggleUnitStatus() {
  if (!targetUnit.value || updatingStatus.value) return
  updatingStatus.value = true
  confirmError.value = ''

  const nextActive = !targetUnit.value.is_active
  try {
    const { error } = await supabase
      .from('units')
      .update({ is_active: nextActive })
      .eq('id', targetUnit.value.id)

    if (error) {
      confirmError.value = 'Gagal mengubah status satuan.'
      return
    }

    confirmModalOpen.value = false
    await fetchUnits()
  } catch {
    confirmError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    updatingStatus.value = false
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Tambah',
      handler: () => {
        if (!isAnyModalOpen.value) openCreateModal()
      },
    },
    {
      key: 'F4',
      label: 'Cari',
      handler: () => {
        if (!isAnyModalOpen.value) {
          searchInput.value?.focus()
          searchInput.value?.select()
        }
      },
    },
    {
      key: 'ArrowUp',
      label: 'Baris Sebelumnya',
      allowInInput: true,
      handler: () => {
        if (!isAnyModalOpen.value) moveSelection(-1)
      },
    },
    {
      key: 'ArrowDown',
      label: 'Baris Berikutnya',
      allowInInput: true,
      handler: () => {
        if (!isAnyModalOpen.value) moveSelection(1)
      },
    },
    {
      key: 'Enter',
      label: 'Edit',
      allowInInput: true,
      handler: () => {
        if (!isAnyModalOpen.value && selectedUnit.value) {
          openEditModal(selectedUnit.value)
        }
      },
    },
    {
      key: 'Delete',
      label: 'Nonaktifkan',
      handler: () => {
        if (!isAnyModalOpen.value && selectedUnit.value) {
          openConfirmModal(selectedUnit.value)
        }
      },
    },
    {
      key: 'Escape',
      label: 'Batal',
      handler: () => {
        if (!isAnyModalOpen.value && searchQuery.value) {
          searchQuery.value = ''
          searchInput.value?.focus()
        }
      },
    },
  ],
  [
    { keys: 'Alt+M', label: 'Menu' },
    { keys: 'F2', label: 'Tambah' },
    { keys: 'F4', label: 'Cari' },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: 'Enter', label: 'Edit / Simpan' },
    { keys: 'Del', label: 'Nonaktifkan' },
    { keys: 'Esc', label: 'Batal / Tutup' },
  ]
)

onMounted(async () => {
  searchInput.value?.focus()
  await fetchUnits()
})
</script>

<template>
  <section class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Satuan</h2>
        <p class="text-xs text-slate-600">
          Kelola master satuan dan nilai konversi default (misal: 1 lusin = 12, 1 dus = 24).
        </p>
      </div>

      <button
        type="button"
        class="rounded-md bg-teal-600 px-4 py-2 text-sm font-semibold text-white hover:bg-teal-700"
        @click="openCreateModal"
      >
        + Tambah Satuan (F2)
      </button>
    </div>

    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="w-full max-w-sm">
        <label for="cari-satuan" class="sr-only">Cari satuan</label>
        <input
          id="cari-satuan"
          ref="searchInput"
          v-model="searchQuery"
          type="text"
          placeholder="Cari satuan... (F4)"
          class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
        />
      </div>

      <label class="inline-flex cursor-pointer items-center gap-2 text-sm text-slate-700">
        <input
          v-model="showInactive"
          type="checkbox"
          class="h-4 w-4 rounded border-slate-300 text-teal-600"
        />
        Tampilkan satuan nonaktif
      </label>
    </div>

    <DataTable
      v-model:selected-index="selectedIndex"
      :columns="columns"
      :rows="filteredUnits"
      :loading="loading"
      empty-message="Tidak ada satuan yang cocok."
      @row-activate="(row) => openEditModal(row)"
    >
      <template #cell-default_conversion="{ row }">
        <span class="font-mono text-slate-800">{{ row.default_conversion }}</span>
      </template>

      <template #cell-is_active="{ row }">
        <span
          class="inline-flex rounded-full px-2 py-0.5 text-xs font-medium"
          :class="
            row.is_active ? 'bg-emerald-100 text-emerald-800' : 'bg-slate-200 text-slate-700'
          "
        >
          {{ row.is_active ? 'Aktif' : 'Nonaktif' }}
        </span>
      </template>

      <template #actions="{ row }">
        <div class="inline-flex items-center gap-2">
          <button
            type="button"
            class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click.stop="openEditModal(row)"
          >
            Edit
          </button>
          <button
            type="button"
            class="rounded border px-2.5 py-1 text-xs font-medium"
            :class="
              row.is_active
                ? 'border-red-200 bg-red-50 text-red-700 hover:bg-red-100'
                : 'border-emerald-200 bg-emerald-50 text-emerald-700 hover:bg-emerald-100'
            "
            @click.stop="openConfirmModal(row)"
          >
            {{ row.is_active ? 'Nonaktifkan' : 'Aktifkan' }}
          </button>
        </div>
      </template>
    </DataTable>

    <BaseModal v-model="formModalOpen" :title="editingUnit ? 'Edit Satuan' : 'Tambah Satuan'">
      <form class="space-y-4" @submit.prevent="saveUnit">
        <div
          v-if="formError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ formError }}
        </div>

        <div>
          <label for="satuan-nama" class="block text-sm font-medium text-slate-700">
            Nama Satuan
          </label>
          <input
            id="satuan-nama"
            v-model="formName"
            data-autofocus
            type="text"
            placeholder="Contoh: lusin, dus, pak"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="conversionInput?.focus()"
          />
        </div>

        <div>
          <label for="satuan-konversi" class="block text-sm font-medium text-slate-700">
            Konversi Default (jumlah satuan dasar)
          </label>
          <input
            id="satuan-konversi"
            ref="conversionInput"
            v-model.number="formDefaultConversion"
            type="number"
            min="0.01"
            step="any"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
          <p class="mt-1 text-xs text-slate-500">
            Contoh: isi 12 untuk lusin, 24 atau 48 untuk dus (bisa disesuaikan lagi per produk).
          </p>
        </div>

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

    <BaseModal
      v-model="confirmModalOpen"
      :title="targetUnit?.is_active ? 'Nonaktifkan Satuan' : 'Aktifkan Satuan'"
    >
      <div class="space-y-4">
        <div
          v-if="confirmError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ confirmError }}
        </div>

        <p class="text-sm text-slate-700">
          Apakah Anda yakin ingin
          {{ targetUnit?.is_active ? 'menonaktifkan' : 'mengaktifkan kembali' }} satuan
          <strong class="font-semibold text-slate-900">{{ targetUnit?.name }}</strong
          >?
        </p>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="confirmModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="button"
            data-autofocus
            :disabled="updatingStatus"
            class="rounded-md px-4 py-2 text-sm font-semibold text-white disabled:opacity-60"
            :class="
              targetUnit?.is_active
                ? 'bg-red-600 hover:bg-red-700'
                : 'bg-emerald-600 hover:bg-emerald-700'
            "
            @click="toggleUnitStatus"
          >
            {{
              updatingStatus
                ? 'Memproses...'
                : targetUnit?.is_active
                  ? 'Ya, Nonaktifkan'
                  : 'Ya, Aktifkan'
            }}
          </button>
        </div>
      </div>
    </BaseModal>
  </section>
</template>

