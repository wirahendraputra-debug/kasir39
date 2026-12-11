<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import DataTable, { type TableColumn } from '@/components/DataTable.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import type { Supplier } from '@/types/logistics'

const columns: TableColumn[] = [
  { key: 'name', label: 'Nama Supplier' },
  { key: 'phone', label: 'Telepon', width: 'w-40' },
  { key: 'address', label: 'Alamat' },
  { key: 'payment_term_days', label: 'Tempo', width: 'w-28', align: 'right' },
  { key: 'is_active', label: 'Status', width: 'w-28', align: 'center' },
]

const suppliers = ref<Supplier[]>([])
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
const editingSupplier = ref<Supplier | null>(null)
const formName = ref('')
const formPhone = ref('')
const formAddress = ref('')
const formPaymentTermDays = ref(0)
const formError = ref('')
const saving = ref(false)
const phoneInput = ref<HTMLInputElement | null>(null)
const addressInput = ref<HTMLInputElement | null>(null)
const termInput = ref<HTMLInputElement | null>(null)

// Modal konfirmasi nonaktifkan / aktifkan
const confirmModalOpen = ref(false)
const targetSupplier = ref<Supplier | null>(null)
const confirmError = ref('')
const updatingStatus = ref(false)

const isAnyModalOpen = computed(() => formModalOpen.value || confirmModalOpen.value)

const filteredSuppliers = computed(() => {
  const keyword = searchQuery.value.trim().toLowerCase()
  return suppliers.value.filter((item) => {
    if (!showInactive.value && !item.is_active) return false
    if (!keyword) return true
    return (
      item.name.toLowerCase().includes(keyword) ||
      item.phone.toLowerCase().includes(keyword) ||
      item.address.toLowerCase().includes(keyword)
    )
  })
})

const selectedSupplier = computed<Supplier | null>(() => {
  if (selectedIndex.value < 0 || selectedIndex.value >= filteredSuppliers.value.length) {
    return null
  }
  return filteredSuppliers.value[selectedIndex.value]
})

watch(filteredSuppliers, (list) => {
  if (list.length === 0) {
    selectedIndex.value = -1
  } else if (selectedIndex.value < 0 || selectedIndex.value >= list.length) {
    selectedIndex.value = 0
  }
})

async function fetchSuppliers() {
  loading.value = true
  pageError.value = ''
  try {
    const { data, error } = await supabase
      .from('suppliers')
      .select('id, name, phone, address, payment_term_days, is_active, created_at')
      .order('name', { ascending: true })

    if (error) {
      pageError.value = 'Gagal memuat data supplier.'
      return
    }
    suppliers.value = data ?? []
  } catch {
    pageError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    loading.value = false
  }
}

function moveSelection(delta: number) {
  const count = filteredSuppliers.value.length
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
  editingSupplier.value = null
  formName.value = ''
  formPhone.value = ''
  formAddress.value = ''
  formPaymentTermDays.value = 0
  formError.value = ''
  formModalOpen.value = true
}

function openEditModal(supplier: Supplier) {
  editingSupplier.value = supplier
  formName.value = supplier.name
  formPhone.value = supplier.phone
  formAddress.value = supplier.address
  formPaymentTermDays.value = supplier.payment_term_days ?? 0
  formError.value = ''
  formModalOpen.value = true
}

function openConfirmModal(supplier: Supplier) {
  targetSupplier.value = supplier
  confirmError.value = ''
  confirmModalOpen.value = true
}

async function saveSupplier() {
  if (saving.value) return
  const trimmedName = formName.value.trim()
  if (!trimmedName) {
    formError.value = 'Nama supplier wajib diisi.'
    return
  }

  const termDays = Math.trunc(Number(formPaymentTermDays.value) || 0)
  if (termDays < 0) {
    formError.value = 'Tempo pembayaran tidak boleh negatif.'
    return
  }

  saving.value = true
  formError.value = ''

  const payload = {
    name: trimmedName,
    phone: formPhone.value.trim(),
    address: formAddress.value.trim(),
    payment_term_days: termDays,
  }

  try {
    if (editingSupplier.value) {
      const { error } = await supabase
        .from('suppliers')
        .update(payload)
        .eq('id', editingSupplier.value.id)

      if (error) {
        formError.value = 'Gagal menyimpan perubahan supplier.'
        return
      }
    } else {
      const { error } = await supabase.from('suppliers').insert(payload)

      if (error) {
        formError.value = 'Gagal menambah supplier.'
        return
      }
    }

    formModalOpen.value = false
    await fetchSuppliers()
  } catch {
    formError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    saving.value = false
  }
}

async function toggleSupplierStatus() {
  if (!targetSupplier.value || updatingStatus.value) return
  updatingStatus.value = true
  confirmError.value = ''

  const nextActive = !targetSupplier.value.is_active
  try {
    const { error } = await supabase
      .from('suppliers')
      .update({ is_active: nextActive })
      .eq('id', targetSupplier.value.id)

    if (error) {
      confirmError.value = 'Gagal mengubah status supplier.'
      return
    }

    confirmModalOpen.value = false
    await fetchSuppliers()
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
        if (!isAnyModalOpen.value && selectedSupplier.value) {
          openEditModal(selectedSupplier.value)
        }
      },
    },
    {
      key: 'Delete',
      label: 'Nonaktifkan',
      handler: () => {
        if (!isAnyModalOpen.value && selectedSupplier.value) {
          openConfirmModal(selectedSupplier.value)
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
  await fetchSuppliers()
})
</script>

<template>
  <section class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Supplier</h2>
        <p class="text-xs text-slate-600">Kelola data pemasok barang untuk warung.</p>
      </div>

      <button
        type="button"
        class="rounded-md bg-teal-600 px-4 py-2 text-sm font-semibold text-white hover:bg-teal-700"
        @click="openCreateModal"
      >
        + Tambah Supplier (F2)
      </button>
    </div>

    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="w-full max-w-sm">
        <label for="cari-supplier" class="sr-only">Cari supplier</label>
        <input
          id="cari-supplier"
          ref="searchInput"
          v-model="searchQuery"
          type="text"
          placeholder="Cari nama, telepon, atau alamat... (F4)"
          class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
        />
      </div>

      <label class="inline-flex cursor-pointer items-center gap-2 text-sm text-slate-700">
        <input
          v-model="showInactive"
          type="checkbox"
          class="h-4 w-4 rounded border-slate-300 text-teal-600"
        />
        Tampilkan supplier nonaktif
      </label>
    </div>

    <DataTable
      v-model:selected-index="selectedIndex"
      :columns="columns"
      :rows="filteredSuppliers"
      :loading="loading"
      empty-message="Tidak ada supplier yang cocok."
      @row-activate="(row) => openEditModal(row)"
    >
      <template #cell-phone="{ row }">
        <span class="font-mono text-xs text-slate-700">{{ row.phone || '-' }}</span>
      </template>

      <template #cell-address="{ row }">
        <span class="text-slate-600">{{ row.address || '-' }}</span>
      </template>

      <template #cell-payment_term_days="{ row }">
        <span class="text-xs font-medium text-slate-700">
          {{ row.payment_term_days > 0 ? `${row.payment_term_days} hari` : 'Tunai (0 hr)' }}
        </span>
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

    <BaseModal
      v-model="formModalOpen"
      :title="editingSupplier ? 'Edit Supplier' : 'Tambah Supplier'"
    >
      <form class="space-y-4" @submit.prevent="saveSupplier">
        <div
          v-if="formError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ formError }}
        </div>

        <div>
          <label for="supplier-nama" class="block text-sm font-medium text-slate-700">
            Nama Supplier
          </label>
          <input
            id="supplier-nama"
            v-model="formName"
            data-autofocus
            type="text"
            placeholder="Contoh: Agen Sembako Jaya"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="phoneInput?.focus()"
          />
        </div>

        <div>
          <label for="supplier-telepon" class="block text-sm font-medium text-slate-700">
            Telepon
          </label>
          <input
            id="supplier-telepon"
            ref="phoneInput"
            v-model="formPhone"
            type="text"
            placeholder="Contoh: 08123456789"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="addressInput?.focus()"
          />
        </div>

        <div>
          <label for="supplier-alamat" class="block text-sm font-medium text-slate-700">
            Alamat
          </label>
          <input
            id="supplier-alamat"
            ref="addressInput"
            v-model="formAddress"
            type="text"
            placeholder="Contoh: Jl. Pasar Baru No. 12"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="termInput?.focus()"
          />
        </div>

        <div>
          <label for="supplier-tempo" class="block text-sm font-medium text-slate-700">
            Tempo Pembayaran (hari)
          </label>
          <input
            id="supplier-tempo"
            ref="termInput"
            v-model.number="formPaymentTermDays"
            type="number"
            min="0"
            step="1"
            placeholder="0"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
          <p class="mt-1 text-[11px] text-slate-500">
            Isi 0 jika tunai, atau jumlah hari jatuh tempo (mis. 7, 14, 30).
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
      :title="targetSupplier?.is_active ? 'Nonaktifkan Supplier' : 'Aktifkan Supplier'"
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
          {{ targetSupplier?.is_active ? 'menonaktifkan' : 'mengaktifkan kembali' }} supplier
          <strong class="font-semibold text-slate-900">{{ targetSupplier?.name }}</strong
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
              targetSupplier?.is_active
                ? 'bg-red-600 hover:bg-red-700'
                : 'bg-emerald-600 hover:bg-emerald-700'
            "
            @click="toggleSupplierStatus"
          >
            {{
              updatingStatus
                ? 'Memproses...'
                : targetSupplier?.is_active
                  ? 'Ya, Nonaktifkan'
                  : 'Ya, Aktifkan'
            }}
          </button>
        </div>
      </div>
    </BaseModal>
  </section>
</template>

