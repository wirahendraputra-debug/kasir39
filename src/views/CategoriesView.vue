<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import DataTable, { type TableColumn } from '@/components/DataTable.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import type { Category } from '@/types/category'

const columns: TableColumn[] = [
  { key: 'name', label: 'Nama Kategori' },
  { key: 'is_active', label: 'Status', width: 'w-32', align: 'center' },
]

const categories = ref<Category[]>([])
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
const editingCategory = ref<Category | null>(null)
const formName = ref('')
const formError = ref('')
const saving = ref(false)

// Modal konfirmasi nonaktifkan / aktifkan
const confirmModalOpen = ref(false)
const targetCategory = ref<Category | null>(null)
const confirmError = ref('')
const updatingStatus = ref(false)

const isAnyModalOpen = computed(() => formModalOpen.value || confirmModalOpen.value)

const filteredCategories = computed(() => {
  const keyword = searchQuery.value.trim().toLowerCase()
  return categories.value.filter((item) => {
    if (!showInactive.value && !item.is_active) return false
    if (!keyword) return true
    return item.name.toLowerCase().includes(keyword)
  })
})

const selectedCategory = computed<Category | null>(() => {
  if (selectedIndex.value < 0 || selectedIndex.value >= filteredCategories.value.length) {
    return null
  }
  return filteredCategories.value[selectedIndex.value]
})

watch(filteredCategories, (list) => {
  if (list.length === 0) {
    selectedIndex.value = -1
  } else if (selectedIndex.value < 0 || selectedIndex.value >= list.length) {
    selectedIndex.value = 0
  }
})

async function fetchCategories() {
  loading.value = true
  pageError.value = ''
  try {
    const { data, error } = await supabase
      .from('categories')
      .select('id, name, is_active, created_at')
      .order('name', { ascending: true })

    if (error) {
      pageError.value = 'Gagal memuat data kategori.'
      return
    }
    categories.value = data ?? []
  } catch {
    pageError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    loading.value = false
  }
}

function moveSelection(delta: number) {
  const count = filteredCategories.value.length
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
  editingCategory.value = null
  formName.value = ''
  formError.value = ''
  formModalOpen.value = true
}

function openEditModal(category: Category) {
  editingCategory.value = category
  formName.value = category.name
  formError.value = ''
  formModalOpen.value = true
}

function openConfirmModal(category: Category) {
  targetCategory.value = category
  confirmError.value = ''
  confirmModalOpen.value = true
}

async function saveCategory() {
  if (saving.value) return
  const trimmedName = formName.value.trim()
  if (!trimmedName) {
    formError.value = 'Nama kategori wajib diisi.'
    return
  }

  saving.value = true
  formError.value = ''
  try {
    if (editingCategory.value) {
      const { error } = await supabase
        .from('categories')
        .update({ name: trimmedName })
        .eq('id', editingCategory.value.id)

      if (error) {
        formError.value =
          error.code === '23505' ? 'Nama kategori sudah ada.' : 'Gagal menyimpan perubahan kategori.'
        return
      }
    } else {
      const { error } = await supabase.from('categories').insert({ name: trimmedName })

      if (error) {
        formError.value =
          error.code === '23505' ? 'Nama kategori sudah ada.' : 'Gagal menambah kategori.'
        return
      }
    }

    formModalOpen.value = false
    await fetchCategories()
    const idx = filteredCategories.value.findIndex(
      (c) => c.name.toLowerCase() === trimmedName.toLowerCase()
    )
    if (idx >= 0) selectedIndex.value = idx
  } catch {
    formError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    saving.value = false
  }
}

async function toggleCategoryStatus() {
  if (!targetCategory.value || updatingStatus.value) return
  updatingStatus.value = true
  confirmError.value = ''

  const nextActive = !targetCategory.value.is_active
  try {
    const { error } = await supabase
      .from('categories')
      .update({ is_active: nextActive })
      .eq('id', targetCategory.value.id)

    if (error) {
      confirmError.value = 'Gagal mengubah status kategori.'
      return
    }

    confirmModalOpen.value = false
    await fetchCategories()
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
        if (!isAnyModalOpen.value && selectedCategory.value) {
          openEditModal(selectedCategory.value)
        }
      },
    },
    {
      key: 'Delete',
      label: 'Nonaktifkan',
      handler: () => {
        if (!isAnyModalOpen.value && selectedCategory.value) {
          openConfirmModal(selectedCategory.value)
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
  await fetchCategories()
})
</script>

<template>
  <section class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Kategori</h2>
        <p class="text-xs text-slate-600">Kelola kategori produk warung.</p>
      </div>

      <button
        type="button"
        class="rounded-md bg-blue-600 px-4 py-2 text-sm font-semibold text-white hover:bg-blue-700"
        @click="openCreateModal"
      >
        + Tambah Kategori (F2)
      </button>
    </div>

    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="w-full max-w-sm">
        <label for="cari-kategori" class="sr-only">Cari kategori</label>
        <input
          id="cari-kategori"
          ref="searchInput"
          v-model="searchQuery"
          type="text"
          placeholder="Cari kategori... (F4)"
          class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
        />
      </div>

      <label class="inline-flex cursor-pointer items-center gap-2 text-sm text-slate-700">
        <input
          v-model="showInactive"
          type="checkbox"
          class="h-4 w-4 rounded border-slate-300 text-blue-600"
        />
        Tampilkan kategori nonaktif
      </label>
    </div>

    <DataTable
      v-model:selected-index="selectedIndex"
      :columns="columns"
      :rows="filteredCategories"
      :loading="loading"
      empty-message="Tidak ada kategori yang cocok."
      @row-activate="(row) => openEditModal(row)"
    >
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

    <BaseModal
      v-model="formModalOpen"
      :title="editingCategory ? 'Edit Kategori' : 'Tambah Kategori'"
    >
      <form class="space-y-4" @submit.prevent="saveCategory">
        <div
          v-if="formError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ formError }}
        </div>

        <div>
          <label for="kategori-nama" class="block text-sm font-medium text-slate-700">
            Nama Kategori
          </label>
          <input
            id="kategori-nama"
            v-model="formName"
            data-autofocus
            type="text"
            placeholder="Contoh: Minuman"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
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
            class="rounded-md bg-blue-600 px-4 py-2 text-sm font-semibold text-white hover:bg-blue-700 disabled:opacity-60"
          >
            {{ saving ? 'Menyimpan...' : 'Simpan (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <BaseModal
      v-model="confirmModalOpen"
      :title="targetCategory?.is_active ? 'Nonaktifkan Kategori' : 'Aktifkan Kategori'"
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
          {{ targetCategory?.is_active ? 'menonaktifkan' : 'mengaktifkan kembali' }} kategori
          <strong class="font-semibold text-slate-900">{{ targetCategory?.name }}</strong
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
              targetCategory?.is_active
                ? 'bg-red-600 hover:bg-red-700'
                : 'bg-emerald-600 hover:bg-emerald-700'
            "
            @click="toggleCategoryStatus"
          >
            {{
              updatingStatus
                ? 'Memproses...'
                : targetCategory?.is_active
                  ? 'Ya, Nonaktifkan'
                  : 'Ya, Aktifkan'
            }}
          </button>
        </div>
      </div>
    </BaseModal>
  </section>
</template>

