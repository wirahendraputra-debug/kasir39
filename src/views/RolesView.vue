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
  allowed_menus: string[]
  can_void_sale: boolean
  is_active: boolean
  created_at: string
}

interface AppUserRow {
  id: string
  name: string
  pin_code: string
  role_id: string
  is_active: boolean
  created_at: string
  role_name?: string
  role_type?: 'admin' | 'cashier'
}

interface MenuOptionItem {
  path: string
  label: string
}

interface MenuGroupOption {
  group: string
  items: MenuOptionItem[]
}

const MENU_GROUPS: MenuGroupOption[] = [
  {
    group: 'Transaction',
    items: [
      { path: '/', label: 'Kasir Retail' },
      { path: '/kasir-cepat', label: 'Kasir Cepat' },
      { path: '/riwayat', label: 'Riwayat Transaksi' },
      { path: '/antrean-sync', label: 'Antrean Sync' },
    ],
  },
  {
    group: 'Master Data',
    items: [
      { path: '/kategori', label: 'Kategori' },
      { path: '/produk', label: 'Produk Retail' },
      { path: '/produk-service', label: 'Produk Service' },
      { path: '/produk-normal', label: 'Produk Normal' },
      { path: '/satuan', label: 'Satuan' },
      { path: '/supplier', label: 'Supplier' },
      { path: '/pelanggan', label: 'Pelanggan & Member' },
    ],
  },
  {
    group: 'Logistik',
    items: [
      { path: '/barang-masuk', label: 'Barang Masuk' },
      { path: '/stok', label: 'Stok' },
      { path: '/nilai-persediaan', label: 'Nilai Persediaan' },
    ],
  },
  {
    group: 'Accounting',
    items: [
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
    ],
  },
  {
    group: 'Report',
    items: [{ path: '/laporan', label: 'Laporan' }],
  },
  {
    group: 'Setting',
    items: [
      { path: '/role-akses', label: 'Role & Akses' },
      { path: '/profil-outlet', label: 'Profil Outlet' },
      { path: '/pengaturan', label: 'Pengaturan PPN & Member' },
      { path: '/metode-pembayaran', label: 'Metode Pembayaran' },
      { path: '/pengaturan-printer', label: 'Pengaturan Printer' },
      { path: '/versi', label: 'Versi & Update' },
    ],
  },
]

const MENU_OPTIONS: MenuOptionItem[] = MENU_GROUPS.flatMap((g) => g.items)

const roleColumns: TableColumn[] = [
  { key: 'name', label: 'Nama Role' },
  { key: 'role_type', label: 'Jenis', width: 'w-28', align: 'center' },
  { key: 'allowed_menus', label: 'Akses Menu' },
  { key: 'user_count', label: 'Jumlah User', width: 'w-28', align: 'center' },
  { key: 'is_active', label: 'Status', width: 'w-28', align: 'center' },
]

const userColumns: TableColumn[] = [
  { key: 'name', label: 'Nama User' },
  { key: 'role_name', label: 'Role Akses', width: 'w-44' },
  { key: 'pin_code', label: 'PIN', width: 'w-28', align: 'center' },
  { key: 'is_active', label: 'Status', width: 'w-28', align: 'center' },
]

const authStore = useAuthStore()
const { showToast } = useToast()

const activeTab = ref<'roles' | 'users'>('roles')
const roles = ref<AppRoleRow[]>([])
const users = ref<AppUserRow[]>([])
const loading = ref(false)
const searchQuery = ref('')
const showInactive = ref(false)
const selectedIndex = ref(0)
const searchInput = ref<HTMLInputElement | null>(null)

// Modal Role
const roleModalOpen = ref(false)
const editingRole = ref<AppRoleRow | null>(null)
const roleFormName = ref('')
const roleFormType = ref<'admin' | 'cashier'>('cashier')
const roleFormMenus = ref<string[]>(['/'])
const roleFormCanVoid = ref(false)
const savingRole = ref(false)

// Modal User Akses
const userModalOpen = ref(false)
const editingUser = ref<AppUserRow | null>(null)
const userFormName = ref('')
const userFormRoleId = ref('')
const userFormPin = ref('')
const savingUser = ref(false)

// Modal Konfirmasi Aktif/Nonaktif
const confirmModalOpen = ref(false)
const confirmKind = ref<'role' | 'user'>('role')
const targetRole = ref<AppRoleRow | null>(null)
const targetUser = ref<AppUserRow | null>(null)
const updatingStatus = ref(false)

const isAnyModalOpen = computed(
  () => roleModalOpen.value || userModalOpen.value || confirmModalOpen.value
)

const activeRoles = computed(() => roles.value.filter((r) => r.is_active))

const userCountByRole = computed(() => {
  const map = new Map<string, number>()
  for (const u of users.value) {
    if (u.is_active) {
      map.set(u.role_id, (map.get(u.role_id) ?? 0) + 1)
    }
  }
  return map
})

const filteredRoles = computed(() => {
  const kw = searchQuery.value.trim().toLowerCase()
  return roles.value.filter((item) => {
    if (!showInactive.value && !item.is_active) return false
    if (!kw) return true
    return item.name.toLowerCase().includes(kw)
  })
})

const filteredUsers = computed(() => {
  const kw = searchQuery.value.trim().toLowerCase()
  return users.value.filter((item) => {
    if (!showInactive.value && !item.is_active) return false
    if (!kw) return true
    return (
      item.name.toLowerCase().includes(kw) ||
      (item.role_name ?? '').toLowerCase().includes(kw)
    )
  })
})

watch([activeTab, filteredRoles, filteredUsers], () => {
  const len = activeTab.value === 'roles' ? filteredRoles.value.length : filteredUsers.value.length
  if (len === 0) selectedIndex.value = -1
  else if (selectedIndex.value < 0 || selectedIndex.value >= len) selectedIndex.value = 0
})

function formatMenusLabel(paths: string[], type: 'admin' | 'cashier', canVoid: boolean): string {
  if (type === 'admin') return 'Semua Menu + Hapus Transaksi'
  if (!paths || paths.length === 0) return '-'
  const labels = paths.map((p) => MENU_OPTIONS.find((m) => m.path === p)?.label ?? p)
  if (canVoid) labels.push('Hapus Transaksi')
  return labels.join(', ')
}

async function fetchAll() {
  loading.value = true
  try {
    await supabase.rpc('ensure_outlet_defaults')

    const [{ data: roleData, error: roleErr }, { data: userData, error: userErr }] =
      await Promise.all([
        supabase
          .from('app_roles')
          .select('id, name, role_type, allowed_menus, can_void_sale, is_active, created_at')
          .order('role_type', { ascending: false })
          .order('name', { ascending: true }),
        supabase
          .from('app_users')
          .select('id, name, pin_code, role_id, is_active, created_at')
          .order('name', { ascending: true }),
      ])

    if (roleErr || userErr) {
      showToast('Gagal memuat data role & user akses.', 'error')
      return
    }

    roles.value = (roleData ?? []) as AppRoleRow[]
    const roleMap = new Map(roles.value.map((r) => [r.id, r]))
    users.value = ((userData ?? []) as AppUserRow[]).map((u) => {
      const r = roleMap.get(u.role_id)
      return {
        ...u,
        role_name: r?.name ?? '-',
        role_type: r?.role_type,
      }
    })
  } catch {
    showToast('Gagal terhubung ke server.', 'error')
  } finally {
    loading.value = false
  }
}

function openCreateModal() {
  if (activeTab.value === 'roles') {
    editingRole.value = null
    roleFormName.value = ''
    roleFormType.value = 'cashier'
    roleFormMenus.value = ['/', '/riwayat']
    roleFormCanVoid.value = false
    roleModalOpen.value = true
  } else {
    editingUser.value = null
    userFormName.value = ''
    userFormRoleId.value = activeRoles.value[0]?.id ?? ''
    userFormPin.value = ''
    userModalOpen.value = true
  }
}

function openEditRole(role: AppRoleRow) {
  editingRole.value = role
  roleFormName.value = role.name
  roleFormType.value = role.role_type
  roleFormMenus.value = [...(role.allowed_menus ?? [])]
  roleFormCanVoid.value = Boolean(role.can_void_sale)
  roleModalOpen.value = true
}

function openEditUser(user: AppUserRow) {
  editingUser.value = user
  userFormName.value = user.name
  userFormRoleId.value = user.role_id
  userFormPin.value = user.pin_code
  userModalOpen.value = true
}

function toggleMenuPath(path: string) {
  const idx = roleFormMenus.value.indexOf(path)
  if (idx >= 0) roleFormMenus.value.splice(idx, 1)
  else roleFormMenus.value.push(path)
}

function isGroupAllSelected(group: MenuGroupOption): boolean {
  return group.items.every((item) => roleFormMenus.value.includes(item.path))
}

function toggleMenuGroup(group: MenuGroupOption) {
  const allSelected = isGroupAllSelected(group)
  if (allSelected) {
    const groupPaths = new Set(group.items.map((i) => i.path))
    roleFormMenus.value = roleFormMenus.value.filter((p) => !groupPaths.has(p))
  } else {
    for (const item of group.items) {
      if (!roleFormMenus.value.includes(item.path)) {
        roleFormMenus.value.push(item.path)
      }
    }
  }
}

async function saveRole() {
  if (savingRole.value) return
  const trimmedName = roleFormName.value.trim()
  if (!trimmedName) {
    showToast('Nama role wajib diisi.', 'error')
    return
  }

  const menusToSave =
    roleFormType.value === 'admin'
      ? MENU_OPTIONS.map((m) => m.path)
      : roleFormMenus.value.length > 0
        ? roleFormMenus.value
        : ['/']
  const canVoidToSave = roleFormType.value === 'admin' ? true : roleFormCanVoid.value

  savingRole.value = true
  try {
    const payload = {
      name: trimmedName,
      role_type: roleFormType.value,
      allowed_menus: menusToSave,
      can_void_sale: canVoidToSave,
    }

    if (editingRole.value) {
      const { error } = await supabase
        .from('app_roles')
        .update(payload)
        .eq('id', editingRole.value.id)

      if (error) {
        showToast(
          error.code === '23505' ? 'Nama role sudah ada.' : 'Gagal menyimpan perubahan role.',
          'error'
        )
        return
      }

      if (editingRole.value.id === authStore.activeRole?.id) {
        authStore.setActiveRole({
          ...authStore.activeRole,
          id: editingRole.value.id,
          name: trimmedName,
          role_type: roleFormType.value,
          allowed_menus: menusToSave,
          can_void_sale: canVoidToSave,
        })
      }
      showToast('Role berhasil diperbarui.', 'success')
    } else {
      const { error } = await supabase.from('app_roles').insert({
        ...payload,
        pin_code: '123456',
      })
      if (error) {
        showToast(error.code === '23505' ? 'Nama role sudah ada.' : 'Gagal menambah role.', 'error')
        return
      }
      showToast('Role baru berhasil dibuat.', 'success')
    }

    roleModalOpen.value = false
    await fetchAll()
  } finally {
    savingRole.value = false
  }
}

async function saveUser() {
  if (savingUser.value) return
  const trimmedName = userFormName.value.trim()
  const trimmedPin = userFormPin.value.trim()

  if (!trimmedName) {
    showToast('Nama user wajib diisi.', 'error')
    return
  }
  if (!userFormRoleId.value) {
    showToast('Pilih satu role untuk user ini.', 'error')
    return
  }
  if (!trimmedPin || trimmedPin.length < 4) {
    showToast('PIN minimal 4 karakter.', 'error')
    return
  }

  savingUser.value = true
  try {
    const payload = {
      name: trimmedName,
      role_id: userFormRoleId.value,
      pin_code: trimmedPin,
    }

    if (editingUser.value) {
      const { error } = await supabase
        .from('app_users')
        .update(payload)
        .eq('id', editingUser.value.id)

      if (error) {
        showToast(
          error.code === '23505' ? 'Nama user sudah terdaftar.' : 'Gagal memperbarui user akses.',
          'error'
        )
        return
      }
      showToast('User akses berhasil diperbarui.', 'success')
    } else {
      const { error } = await supabase.from('app_users').insert(payload)
      if (error) {
        showToast(
          error.code === '23505' ? 'Nama user sudah terdaftar.' : 'Gagal menambah user akses.',
          'error'
        )
        return
      }
      showToast('User akses baru berhasil dibuat.', 'success')
    }

    userModalOpen.value = false
    await fetchAll()
  } finally {
    savingUser.value = false
  }
}

function openConfirmRole(role: AppRoleRow) {
  if (role.id === authStore.activeRole?.id && role.is_active) {
    showToast('Tidak dapat menonaktifkan role yang sedang digunakan.', 'error')
    return
  }
  confirmKind.value = 'role'
  targetRole.value = role
  targetUser.value = null
  confirmModalOpen.value = true
}

function openConfirmUser(user: AppUserRow) {
  if (user.id === authStore.activeRole?.user_id && user.is_active) {
    showToast('Tidak dapat menonaktifkan user yang sedang login.', 'error')
    return
  }
  confirmKind.value = 'user'
  targetUser.value = user
  targetRole.value = null
  confirmModalOpen.value = true
}

async function confirmToggleStatus() {
  if (updatingStatus.value) return
  updatingStatus.value = true
  try {
    if (confirmKind.value === 'role' && targetRole.value) {
      const { error } = await supabase
        .from('app_roles')
        .update({ is_active: !targetRole.value.is_active })
        .eq('id', targetRole.value.id)
      if (error) {
        showToast('Gagal mengubah status role.', 'error')
        return
      }
    } else if (confirmKind.value === 'user' && targetUser.value) {
      const { error } = await supabase
        .from('app_users')
        .update({ is_active: !targetUser.value.is_active })
        .eq('id', targetUser.value.id)
      if (error) {
        showToast('Gagal mengubah status user.', 'error')
        return
      }
    }

    confirmModalOpen.value = false
    showToast('Status berhasil diperbarui.', 'success')
    await fetchAll()
  } finally {
    updatingStatus.value = false
  }
}

function moveSelection(delta: number) {
  const count = activeTab.value === 'roles' ? filteredRoles.value.length : filteredUsers.value.length
  if (count === 0) return
  const next = selectedIndex.value + delta
  if (next >= 0 && next < count) selectedIndex.value = next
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
      handler: () => {
        if (!isAnyModalOpen.value) moveSelection(-1)
      },
    },
    {
      key: 'ArrowDown',
      label: 'Baris Berikutnya',
      handler: () => {
        if (!isAnyModalOpen.value) moveSelection(1)
      },
    },
    {
      key: 'Enter',
      label: 'Edit',
      handler: () => {
        if (isAnyModalOpen.value || selectedIndex.value < 0) return
        if (activeTab.value === 'roles') {
          const r = filteredRoles.value[selectedIndex.value]
          if (r) openEditRole(r)
        } else {
          const u = filteredUsers.value[selectedIndex.value]
          if (u) openEditUser(u)
        }
      },
    },
  ],
  [
    { keys: 'F2', label: 'Tambah Role / User' },
    { keys: 'F4', label: 'Cari' },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: 'Enter', label: 'Edit Terpilih' },
    { keys: 'Esc', label: 'Tutup Modal' },
  ]
)

onMounted(() => {
  void fetchAll()
})
</script>

<template>
  <section class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Setup Role &amp; User Akses</h2>
        <p class="text-xs text-slate-600">
          Buat Role hak akses menu terlebih dahulu, lalu buat User Akses dengan PIN (1 Role bisa untuk banyak User, 1 User hanya punya 1 Role).
        </p>
      </div>
      <button
        type="button"
        class="rounded-md bg-[#0f766e] px-4 py-2 text-sm font-semibold text-white hover:bg-[#0d655e]"
        @click="openCreateModal"
      >
        {{ activeTab === 'roles' ? '+ Tambah Role (F2)' : '+ Tambah User Akses (F2)' }}
      </button>
    </div>

    <!-- Tab Role vs User Akses -->
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="inline-flex rounded-lg border border-slate-200 bg-white p-1 shadow-sm">
        <button
          type="button"
          class="rounded-md px-4 py-1.5 text-xs font-semibold transition-colors"
          :class="
            activeTab === 'roles'
              ? 'bg-[#0f766e] text-white'
              : 'text-slate-700 hover:bg-slate-100'
          "
          @click="activeTab = 'roles'"
        >
          1. Role Akses ({{ roles.length }})
        </button>
        <button
          type="button"
          class="rounded-md px-4 py-1.5 text-xs font-semibold transition-colors"
          :class="
            activeTab === 'users'
              ? 'bg-[#0f766e] text-white'
              : 'text-slate-700 hover:bg-slate-100'
          "
          @click="activeTab = 'users'"
        >
          2. User Akses / PIN ({{ users.length }})
        </button>
      </div>
    </div>

    <!-- Search & Filter -->
    <div class="flex flex-wrap items-center justify-between gap-3">
      <input
        ref="searchInput"
        v-model="searchQuery"
        type="text"
        :placeholder="activeTab === 'roles' ? 'Cari nama role... (F4)' : 'Cari nama user atau role... (F4)'"
        class="w-full max-w-sm rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
      />
      <label class="inline-flex cursor-pointer items-center gap-2 text-xs text-slate-700">
        <input v-model="showInactive" type="checkbox" class="rounded border-slate-300" />
        <span>Tampilkan yang nonaktif</span>
      </label>
    </div>

    <!-- Tabel Role -->
    <DataTable
      v-if="activeTab === 'roles'"
      v-model:selected-index="selectedIndex"
      :columns="roleColumns"
      :rows="filteredRoles"
      :loading="loading"
      empty-message="Belum ada role."
      @row-activate="openEditRole"
    >
      <template #cell-name="{ row }">
        <span class="font-semibold text-slate-900">{{ row.name }}</span>
      </template>
      <template #cell-role_type="{ row }">
        <span
          class="rounded-full px-2.5 py-0.5 text-[11px] font-semibold"
          :class="
            row.role_type === 'admin'
              ? 'bg-purple-100 text-purple-800'
              : 'bg-teal-100 text-teal-800'
          "
        >
          {{ row.role_type === 'admin' ? 'Admin' : 'Custom' }}
        </span>
      </template>
      <template #cell-allowed_menus="{ row }">
        <span class="text-xs text-slate-600">
          {{ formatMenusLabel(row.allowed_menus, row.role_type, row.can_void_sale) }}
        </span>
      </template>
      <template #cell-user_count="{ row }">
        <span class="rounded bg-slate-100 px-2 py-0.5 text-xs font-semibold text-slate-700">
          {{ userCountByRole.get(row.id) ?? 0 }} user
        </span>
      </template>
      <template #cell-is_active="{ row }">
        <span
          class="rounded-full px-2.5 py-0.5 text-[11px] font-semibold"
          :class="row.is_active ? 'bg-emerald-100 text-emerald-800' : 'bg-slate-200 text-slate-600'"
        >
          {{ row.is_active ? 'Aktif' : 'Nonaktif' }}
        </span>
      </template>
      <template #actions="{ row }">
        <div class="inline-flex items-center gap-1.5">
          <button
            type="button"
            class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click.stop="openEditRole(row)"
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
            @click.stop="openConfirmRole(row)"
          >
            {{ row.is_active ? 'Nonaktifkan' : 'Aktifkan' }}
          </button>
        </div>
      </template>
    </DataTable>

    <!-- Tabel User Akses -->
    <DataTable
      v-else
      v-model:selected-index="selectedIndex"
      :columns="userColumns"
      :rows="filteredUsers"
      :loading="loading"
      empty-message="Belum ada user akses. Klik Tambah User Akses (F2)."
      @row-activate="openEditUser"
    >
      <template #cell-name="{ row }">
        <span class="font-semibold text-slate-900">{{ row.name }}</span>
      </template>
      <template #cell-role_name="{ row }">
        <span
          class="rounded-full px-2.5 py-0.5 text-[11px] font-semibold"
          :class="
            row.role_type === 'admin'
              ? 'bg-purple-100 text-purple-800'
              : 'bg-teal-100 text-teal-800'
          "
        >
          {{ row.role_name }}
        </span>
      </template>
      <template #cell-pin_code>
        <span class="font-mono text-xs text-slate-500">••••••</span>
      </template>
      <template #cell-is_active="{ row }">
        <span
          class="rounded-full px-2.5 py-0.5 text-[11px] font-semibold"
          :class="row.is_active ? 'bg-emerald-100 text-emerald-800' : 'bg-slate-200 text-slate-600'"
        >
          {{ row.is_active ? 'Aktif' : 'Nonaktif' }}
        </span>
      </template>
      <template #actions="{ row }">
        <div class="inline-flex items-center gap-1.5">
          <button
            type="button"
            class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click.stop="openEditUser(row)"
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
            @click.stop="openConfirmUser(row)"
          >
            {{ row.is_active ? 'Nonaktifkan' : 'Aktifkan' }}
          </button>
        </div>
      </template>
    </DataTable>

    <!-- Modal Tambah / Edit Role -->
    <BaseModal
      v-model="roleModalOpen"
      :title="editingRole ? 'Edit Role Akses' : 'Tambah Role Akses'"
      max-width="max-w-lg"
    >
      <form class="space-y-4" @submit.prevent="saveRole">
        <div>
          <label class="block text-xs font-semibold text-slate-700">Nama Role</label>
          <input
            v-model="roleFormName"
            data-autofocus
            type="text"
            placeholder="Contoh: Kasir Pagi, Kepala Gudang"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div>
          <label class="block text-xs font-semibold text-slate-700">Jenis Role</label>
          <select
            v-model="roleFormType"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
          >
            <option value="cashier">Custom (Pilih Menu)</option>
            <option value="admin">Admin (Semua Menu)</option>
          </select>
        </div>

        <div v-if="roleFormType !== 'admin'" class="space-y-2">
          <div class="flex items-center justify-between">
            <span class="block text-xs font-semibold text-slate-700">Hak Akses Menu per Modul</span>
            <span class="text-[11px] text-slate-500">{{ roleFormMenus.length }} menu dipilih</span>
          </div>
          <div class="max-h-72 space-y-2.5 overflow-y-auto rounded-md border border-slate-200 bg-slate-50/50 p-2.5">
            <div
              v-for="grp in MENU_GROUPS"
              :key="grp.group"
              class="rounded border border-slate-200 bg-white p-2.5"
            >
              <div class="mb-2 flex items-center justify-between border-b border-slate-100 pb-1.5">
                <span class="text-[11px] font-bold uppercase tracking-wider text-teal-800">
                  {{ grp.group }}
                </span>
                <button
                  type="button"
                  class="text-[11px] font-semibold text-teal-700 hover:text-teal-900 hover:underline"
                  @click="toggleMenuGroup(grp)"
                >
                  {{ isGroupAllSelected(grp) ? 'Kosongkan' : 'Pilih Semua' }}
                </button>
              </div>
              <div class="grid grid-cols-2 gap-x-3 gap-y-1.5">
                <label
                  v-for="m in grp.items"
                  :key="m.path"
                  class="flex cursor-pointer items-center gap-2 text-xs text-slate-700"
                >
                  <input
                    type="checkbox"
                    :checked="roleFormMenus.includes(m.path)"
                    class="rounded border-slate-300 text-teal-600 focus:ring-teal-500"
                    @change="toggleMenuPath(m.path)"
                  />
                  <span>{{ m.label }}</span>
                </label>
              </div>
            </div>
          </div>

          <label class="flex cursor-pointer items-center gap-2 pt-1 text-xs font-medium text-slate-800">
            <input v-model="roleFormCanVoid" type="checkbox" class="rounded border-slate-300" />
            <span>Izinkan hapus / batalkan transaksi</span>
          </label>
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50"
            @click="roleModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="savingRole"
            class="rounded-md bg-[#0f766e] px-4 py-2 text-xs font-semibold text-white hover:bg-[#0d655e] disabled:opacity-50"
          >
            {{ savingRole ? 'Menyimpan...' : 'Simpan Role' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <!-- Modal Tambah / Edit User Akses -->
    <BaseModal
      v-model="userModalOpen"
      :title="editingUser ? 'Edit User Akses' : 'Tambah User Akses'"
    >
      <form class="space-y-4" @submit.prevent="saveUser">
        <div>
          <label class="block text-xs font-semibold text-slate-700">Nama User</label>
          <input
            v-model="userFormName"
            data-autofocus
            type="text"
            placeholder="Contoh: Budi, Siti, Owner"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div>
          <label class="block text-xs font-semibold text-slate-700">
            Role Akses (1 User hanya 1 Role)
          </label>
          <select
            v-model="userFormRoleId"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
          >
            <option value="">-- Pilih Role --</option>
            <option v-for="r in activeRoles" :key="r.id" :value="r.id">
              {{ r.name }} ({{ r.role_type === 'admin' ? 'Admin' : 'Custom' }})
            </option>
          </select>
        </div>

        <div>
          <label class="block text-xs font-semibold text-slate-700">PIN Login (min. 4 digit)</label>
          <input
            v-model="userFormPin"
            type="password"
            inputmode="numeric"
            autocomplete="off"
            placeholder="Masukkan PIN..."
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm tracking-widest text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50"
            @click="userModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="savingUser"
            class="rounded-md bg-[#0f766e] px-4 py-2 text-xs font-semibold text-white hover:bg-[#0d655e] disabled:opacity-50"
          >
            {{ savingUser ? 'Menyimpan...' : 'Simpan User' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <!-- Modal Konfirmasi Status -->
    <BaseModal v-model="confirmModalOpen" title="Konfirmasi Status">
      <div class="space-y-4 text-sm text-slate-700">
        <p v-if="confirmKind === 'role' && targetRole">
          Apakah Anda yakin ingin
          <strong>{{ targetRole.is_active ? 'menonaktifkan' : 'mengaktifkan' }}</strong>
          role <strong>{{ targetRole.name }}</strong>?
        </p>
        <p v-else-if="confirmKind === 'user' && targetUser">
          Apakah Anda yakin ingin
          <strong>{{ targetUser.is_active ? 'menonaktifkan' : 'mengaktifkan' }}</strong>
          user <strong>{{ targetUser.name }}</strong>?
        </p>

        <div class="flex justify-end gap-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50"
            @click="confirmModalOpen = false"
          >
            Batal
          </button>
          <button
            type="button"
            :disabled="updatingStatus"
            class="rounded-md bg-red-600 px-4 py-2 text-xs font-semibold text-white hover:bg-red-700 disabled:opacity-50"
            @click="confirmToggleStatus"
          >
            {{ updatingStatus ? 'Memproses...' : 'Ya, Lanjutkan' }}
          </button>
        </div>
      </div>
    </BaseModal>
  </section>
</template>
