<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import DataTable, { type TableColumn } from '@/components/DataTable.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { useAuthStore } from '@/stores/auth'

interface AppRoleRow {
  id: string
  name: string
  role_type: 'admin' | 'cashier'
  pin_code: string
  allowed_menus: string[]
  can_void_sale: boolean
  is_active: boolean
  created_at: string
}

const MENU_OPTIONS = [
  { path: '/', label: 'Kasir' },
  { path: '/kategori', label: 'Kategori' },
  { path: '/produk', label: 'Produk' },
  { path: '/satuan', label: 'Satuan' },
  { path: '/supplier', label: 'Supplier' },
  { path: '/barang-masuk', label: 'Barang Masuk' },
  { path: '/hutang', label: 'Hutang Supplier' },
  { path: '/bayar-hutang', label: 'Bayar Hutang' },
  { path: '/riwayat-pembayaran', label: 'Riwayat Pembayaran' },
  { path: '/coa', label: 'Daftar Akun (COA)' },
  { path: '/pengaturan-akuntansi', label: 'Pengaturan Akuntansi' },
  { path: '/jurnal-umum', label: 'Jurnal Umum' },
  { path: '/jurnal-manual', label: 'Jurnal Manual' },
  { path: '/buku-besar', label: 'Buku Besar' },
  { path: '/kas-bank', label: 'Kas & Bank' },
  { path: '/saldo-awal', label: 'Saldo Awal' },
  { path: '/posting-ulang', label: 'Posting Ulang' },
  { path: '/pemeriksaan-akuntansi', label: 'Pemeriksaan Akuntansi' },
  { path: '/laporan-keuangan', label: 'Laporan Keuangan' },
  { path: '/tutup-buku', label: 'Tutup Buku' },
  { path: '/nilai-persediaan', label: 'Nilai Persediaan' },
  { path: '/stok', label: 'Stok' },
  { path: '/laporan', label: 'Laporan' },
  { path: '/riwayat', label: 'Riwayat Transaksi' },
  { path: '/role-akses', label: 'Role & Akses' },
  { path: '/profil-outlet', label: 'Profil Outlet' },
  { path: '/pengaturan', label: 'Pengaturan PPN' },
]

const columns: TableColumn[] = [
  { key: 'name', label: 'Nama Role' },
  { key: 'role_type', label: 'Jenis', width: 'w-28', align: 'center' },
  { key: 'allowed_menus', label: 'Akses Menu' },
  { key: 'is_active', label: 'Status', width: 'w-28', align: 'center' },
]

const authStore = useAuthStore()

const roles = ref<AppRoleRow[]>([])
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

// Modal tambah / edit role
const formModalOpen = ref(false)
const editingRole = ref<AppRoleRow | null>(null)
const formName = ref('')
const formType = ref<'admin' | 'cashier'>('cashier')
const formPin = ref('')
const formMenus = ref<string[]>(['/'])
const formCanVoidSale = ref(false)
const formError = ref('')
const saving = ref(false)

// Modal konfirmasi nonaktifkan / aktifkan
const confirmModalOpen = ref(false)
const targetRole = ref<AppRoleRow | null>(null)
const confirmError = ref('')
const updatingStatus = ref(false)

const isAnyModalOpen = computed(() => formModalOpen.value || confirmModalOpen.value)

const filteredRoles = computed(() => {
  const keyword = searchQuery.value.trim().toLowerCase()
  return roles.value.filter((item) => {
    if (!showInactive.value && !item.is_active) return false
    if (!keyword) return true
    return item.name.toLowerCase().includes(keyword)
  })
})

const selectedRole = computed<AppRoleRow | null>(() => {
  if (selectedIndex.value < 0 || selectedIndex.value >= filteredRoles.value.length) {
    return null
  }
  return filteredRoles.value[selectedIndex.value]
})

watch(filteredRoles, (list) => {
  if (list.length === 0) {
    selectedIndex.value = -1
  } else if (selectedIndex.value < 0 || selectedIndex.value >= list.length) {
    selectedIndex.value = 0
  }
})

function formatMenusLabel(paths: string[], type: 'admin' | 'cashier', canVoid: boolean): string {
  if (type === 'admin') return 'Semua Menu + Hapus Transaksi'
  if (!paths || paths.length === 0) return '-'
  const labels = paths.map((p) => MENU_OPTIONS.find((m) => m.path === p)?.label ?? p)
  if (canVoid) labels.push('Hapus Transaksi')
  return labels.join(', ')
}

async function fetchRoles() {
  loading.value = true
  pageError.value = ''
  try {
    const { data, error } = await supabase
      .from('app_roles')
      .select('id, name, role_type, pin_code, allowed_menus, can_void_sale, is_active, created_at')
      .order('role_type', { ascending: false })
      .order('name', { ascending: true })

    if (error) {
      pageError.value = 'Gagal memuat daftar role.'
      return
    }
    roles.value = (data ?? []) as AppRoleRow[]
  } catch {
    pageError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    loading.value = false
  }
}

function moveSelection(delta: number) {
  const count = filteredRoles.value.length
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
  editingRole.value = null
  formName.value = ''
  formType.value = 'cashier'
  formPin.value = ''
  formMenus.value = ['/', '/riwayat']
  formCanVoidSale.value = false
  formError.value = ''
  formModalOpen.value = true
}

function openEditModal(role: AppRoleRow) {
  editingRole.value = role
  formName.value = role.name
  formType.value = role.role_type
  formPin.value = role.pin_code
  formMenus.value = [...(role.allowed_menus ?? [])]
  formCanVoidSale.value = Boolean(role.can_void_sale)
  formError.value = ''
  formModalOpen.value = true
}

function openConfirmModal(role: AppRoleRow) {
  if (role.id === authStore.activeRole?.id && role.is_active) {
    pageError.value = 'Tidak dapat menonaktifkan role yang sedang digunakan.'
    return
  }
  pageError.value = ''
  targetRole.value = role
  confirmError.value = ''
  confirmModalOpen.value = true
}

function toggleMenuPath(path: string) {
  const idx = formMenus.value.indexOf(path)
  if (idx >= 0) {
    formMenus.value.splice(idx, 1)
  } else {
    formMenus.value.push(path)
  }
}

async function saveRole() {
  if (saving.value) return
  const trimmedName = formName.value.trim()
  const trimmedPin = formPin.value.trim()

  if (!trimmedName) {
    formError.value = 'Nama role wajib diisi.'
    return
  }
  if (!trimmedPin || trimmedPin.length < 4) {
    formError.value = 'PIN minimal 4 karakter.'
    return
  }

  const menusToSave =
    formType.value === 'admin'
      ? MENU_OPTIONS.map((m) => m.path)
      : formMenus.value.length > 0
        ? formMenus.value
        : ['/']

  saving.value = true
  formError.value = ''

  const canVoidToSave = formType.value === 'admin' ? true : formCanVoidSale.value

  const payload = {
    name: trimmedName,
    role_type: formType.value,
    pin_code: trimmedPin,
    allowed_menus: menusToSave,
    can_void_sale: canVoidToSave,
  }

  try {
    if (editingRole.value) {
      const { error } = await supabase
        .from('app_roles')
        .update(payload)
        .eq('id', editingRole.value.id)

      if (error) {
        formError.value =
          error.code === '23505' ? 'Nama role sudah ada.' : 'Gagal menyimpan perubahan role.'
        return
      }

      if (editingRole.value.id === authStore.activeRole?.id) {
        authStore.setActiveRole({
          id: editingRole.value.id,
          name: trimmedName,
          role_type: formType.value,
          allowed_menus: menusToSave,
          can_void_sale: canVoidToSave,
        })
      }
    } else {
      const { error } = await supabase.from('app_roles').insert(payload)

      if (error) {
        formError.value = error.code === '23505' ? 'Nama role sudah ada.' : 'Gagal menambah role.'
        return
      }
    }

    formModalOpen.value = false
    await fetchRoles()
  } catch {
    formError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    saving.value = false
  }
}

async function toggleRoleStatus() {
  if (!targetRole.value || updatingStatus.value) return
  updatingStatus.value = true
  confirmError.value = ''

  const nextActive = !targetRole.value.is_active
  try {
    const { error } = await supabase
      .from('app_roles')
      .update({ is_active: nextActive })
      .eq('id', targetRole.value.id)

    if (error) {
      confirmError.value = 'Gagal mengubah status role.'
      return
    }

    confirmModalOpen.value = false
    await fetchRoles()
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
        if (!isAnyModalOpen.value && selectedRole.value) {
          openEditModal(selectedRole.value)
        }
      },
    },
    {
      key: 'Delete',
      label: 'Nonaktifkan',
      handler: () => {
        if (!isAnyModalOpen.value && selectedRole.value) {
          openConfirmModal(selectedRole.value)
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
    { keys: 'Esc', label: 'Tutup' },
  ]
)

onMounted(async () => {
  searchInput.value?.focus()
  await fetchRoles()
})
</script>

<template>
  <section class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Setup Role &amp; Akses</h2>
        <p class="text-xs text-slate-600">
          Atur PIN dan hak akses menu untuk masing-masing role (Admin / Kasir).
        </p>
      </div>

      <button
        type="button"
        class="rounded-md bg-teal-600 px-4 py-2 text-sm font-semibold text-white hover:bg-teal-700"
        @click="openCreateModal"
      >
        + Tambah Role (F2)
      </button>
    </div>

    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="w-full max-w-sm">
        <label for="cari-role" class="sr-only">Cari role</label>
        <input
          id="cari-role"
          ref="searchInput"
          v-model="searchQuery"
          type="text"
          placeholder="Cari nama role... (F4)"
          class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
        />
      </div>

      <label class="inline-flex cursor-pointer items-center gap-2 text-sm text-slate-700">
        <input
          v-model="showInactive"
          type="checkbox"
          class="h-4 w-4 rounded border-slate-300 text-teal-600"
        />
        Tampilkan role nonaktif
      </label>
    </div>

    <DataTable
      v-model:selected-index="selectedIndex"
      :columns="columns"
      :rows="filteredRoles"
      :loading="loading"
      empty-message="Belum ada data role."
      @row-activate="(row) => openEditModal(row)"
    >
      <template #cell-role_type="{ row }">
        <span
          class="inline-flex rounded-full px-2 py-0.5 text-xs font-medium"
          :class="
            row.role_type === 'admin'
              ? 'bg-purple-100 text-purple-800'
              : 'bg-teal-100 text-teal-800'
          "
        >
          {{ row.role_type === 'admin' ? 'Admin' : 'Kasir' }}
        </span>
      </template>

      <template #cell-allowed_menus="{ row }">
        <span class="text-xs text-slate-600">
          {{ formatMenusLabel(row.allowed_menus, row.role_type, row.can_void_sale) }}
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
      :title="editingRole ? 'Edit Role & Akses' : 'Tambah Role & Akses'"
      max-width="max-w-lg"
    >
      <form class="space-y-4" @submit.prevent="saveRole">
        <div
          v-if="formError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ formError }}
        </div>

        <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
          <div>
            <label for="role-nama" class="block text-sm font-medium text-slate-700">
              Nama Role
            </label>
            <input
              id="role-nama"
              v-model="formName"
              data-autofocus
              type="text"
              placeholder="Contoh: Kasir Pagi"
              class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            />
          </div>

          <div>
            <label for="role-jenis" class="block text-sm font-medium text-slate-700">
              Jenis Role
            </label>
            <select
              id="role-jenis"
              v-model="formType"
              class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
            >
              <option value="cashier">Kasir (Terbatas sesuai menu)</option>
              <option value="admin">Admin (Akses penuh)</option>
            </select>
          </div>
        </div>

        <div>
          <label for="role-pin-edit" class="block text-sm font-medium text-slate-700">
            PIN Masuk (minimal 4 karakter)
          </label>
          <input
            id="role-pin-edit"
            v-model="formPin"
            type="text"
            inputmode="numeric"
            placeholder="Contoh: 123456"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 font-mono text-sm text-slate-900"
          />
        </div>

        <div v-if="formType === 'cashier'" class="space-y-3">
          <div>
            <span class="block text-sm font-medium text-slate-700">Hak Akses Menu</span>
            <div class="mt-2 grid grid-cols-2 gap-2 rounded-md border border-slate-200 bg-slate-50 p-3">
              <label
                v-for="m in MENU_OPTIONS"
                :key="m.path"
                class="inline-flex cursor-pointer items-center gap-2 text-xs text-slate-800"
              >
                <input
                  type="checkbox"
                  :checked="formMenus.includes(m.path)"
                  class="h-4 w-4 rounded border-slate-300 text-teal-600"
                  @change="toggleMenuPath(m.path)"
                />
                {{ m.label }}
              </label>
            </div>
          </div>

          <label class="flex cursor-pointer items-center gap-2 rounded-md border border-amber-200 bg-amber-50 px-3 py-2 text-xs font-medium text-amber-900">
            <input
              v-model="formCanVoidSale"
              type="checkbox"
              class="h-4 w-4 rounded border-amber-400 text-amber-600"
            />
            Boleh Hapus / Batalkan Transaksi tanpa PIN Admin
          </label>
        </div>

        <div v-else class="rounded-md bg-purple-50 px-3 py-2 text-xs text-purple-800">
          Role <strong>Admin</strong> otomatis memiliki akses ke seluruh menu termasuk Setup Role &amp; Akses.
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
      :title="targetRole?.is_active ? 'Nonaktifkan Role' : 'Aktifkan Role'"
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
          {{ targetRole?.is_active ? 'menonaktifkan' : 'mengaktifkan kembali' }} role
          <strong class="font-semibold text-slate-900">{{ targetRole?.name }}</strong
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
              targetRole?.is_active
                ? 'bg-red-600 hover:bg-red-700'
                : 'bg-emerald-600 hover:bg-emerald-700'
            "
            @click="toggleRoleStatus"
          >
            {{
              updatingStatus
                ? 'Memproses...'
                : targetRole?.is_active
                  ? 'Ya, Nonaktifkan'
                  : 'Ya, Aktifkan'
            }}
          </button>
        </div>
      </div>
    </BaseModal>
  </section>
</template>

