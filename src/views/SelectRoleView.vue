<script setup lang="ts">
import { computed, nextTick, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import BaseModal from '@/components/BaseModal.vue'
import { useAppUpdate } from '@/composables/useAppUpdate'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { useAuthStore, type ActiveRole } from '@/stores/auth'
import { fetchAllPages } from '@/utils/supabasePagination'

interface UserAccessOption {
  id: string
  name: string
  role_id: string
  role_name: string
  role_type: 'admin' | 'cashier'
}

const router = useRouter()
const authStore = useAuthStore()
const { showToast } = useToast()
const { checking, updating, availableVersion, checkForUpdate, applyUpdate } = useAppUpdate()
const appVersion = __APP_VERSION__
const versionModalOpen = ref(false)
const versionHasUpdate = ref(false)

const users = ref<UserAccessOption[]>([])
const userQuery = ref('')
const selectedUserId = ref('')
const pin = ref('')
const showPin = ref(false)
const loadingUsers = ref(true)
const verifying = ref(false)
const errorMessage = ref('')

// Popup sambutan & buat akun Admin pertama kali (ketika outlet/email baru belum punya user)
const welcomeModalOpen = ref(false)
const firstAdminModalOpen = ref(false)
const firstAdminName = ref('Admin')
const firstAdminPin = ref('')
const firstAdminError = ref('')
const creatingFirstAdmin = ref(false)

function proceedToFirstAdminSetup() {
  welcomeModalOpen.value = false
  firstAdminName.value = 'Admin'
  firstAdminPin.value = ''
  firstAdminError.value = ''
  firstAdminModalOpen.value = true
}

const userSearchInput = ref<HTMLInputElement | null>(null)
const pinInput = ref<HTMLInputElement | null>(null)
const userItemRefs = ref<Record<string, HTMLButtonElement | null>>({})

const filteredUsers = computed(() => {
  const kw = userQuery.value.trim().toLowerCase()
  if (!kw) return users.value
  return users.value.filter((u) => u.name.toLowerCase().includes(kw))
})

const selectedUser = computed(
  () => users.value.find((u) => u.id === selectedUserId.value) ?? null
)

async function fetchUsers() {
  loadingUsers.value = true
  errorMessage.value = ''
  try {
    try {
      await supabase.rpc('ensure_outlet_defaults')
    } catch {
      // Tetap lanjutkan memuat daftar user walau ensure_outlet_defaults gagal
    }

    const rows = await fetchAllPages<{
      id: string
      name: string
      role_id: string
      app_roles:
        | { id: string; name: string; role_type: string; is_active: boolean }
        | Array<{ id: string; name: string; role_type: string; is_active: boolean }>
        | null
    }>((from, to) =>
      supabase
        .from('app_users')
        .select('id, name, role_id, app_roles!inner(id, name, role_type, is_active)')
        .eq('is_active', true)
        .eq('app_roles.is_active', true)
        .order('name', { ascending: true })
        .range(from, to)
    )

    const mapped: UserAccessOption[] = rows.map((row) => {
      const roleObj = Array.isArray(row.app_roles) ? row.app_roles[0] : row.app_roles
      return {
        id: String(row.id),
        name: String(row.name),
        role_id: String(row.role_id),
        role_name: String(roleObj?.name ?? '-'),
        role_type: (roleObj?.role_type === 'admin' ? 'admin' : 'cashier') as 'admin' | 'cashier',
      }
    })

    users.value = mapped
    if (users.value.length > 0) {
      const kasir = users.value.find((u) => u.role_type === 'cashier')
      selectedUserId.value = kasir?.id ?? users.value[0].id
      await nextTick()
      pinInput.value?.focus()
    } else {
      welcomeModalOpen.value = true
    }
  } catch {
    errorMessage.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    loadingUsers.value = false
  }
}

async function selectUser(userId: string, focusPin = true) {
  selectedUserId.value = userId
  errorMessage.value = ''
  if (focusPin) {
    await nextTick()
    pinInput.value?.focus()
  }
}

function moveSelection(delta: number) {
  const list = filteredUsers.value
  if (list.length === 0) return
  const currentIdx = list.findIndex((u) => u.id === selectedUserId.value)
  const baseIdx = currentIdx >= 0 ? currentIdx : 0
  const nextIdx = (baseIdx + delta + list.length) % list.length
  const nextId = list[nextIdx].id
  selectedUserId.value = nextId
  errorMessage.value = ''
  void nextTick(() => {
    userItemRefs.value[nextId]?.scrollIntoView({ block: 'nearest' })
  })
}

function handleUserQueryInput() {
  const list = filteredUsers.value
  if (list.length > 0 && !list.some((u) => u.id === selectedUserId.value)) {
    selectedUserId.value = list[0].id
  }
}

function onUserSearchEnter() {
  const list = filteredUsers.value
  if (list.length > 0) {
    const target = list.find((u) => u.id === selectedUserId.value) ?? list[0]
    void selectUser(target.id, true)
  }
}

function appendDigit(digit: string) {
  if (verifying.value) return
  errorMessage.value = ''
  if (pin.value.length < 12) {
    pin.value += digit
  }
  pinInput.value?.focus()
}

function backspacePin() {
  if (verifying.value) return
  errorMessage.value = ''
  pin.value = pin.value.slice(0, -1)
  pinInput.value?.focus()
}

function clearPin() {
  if (verifying.value) return
  errorMessage.value = ''
  pin.value = ''
  pinInput.value?.focus()
}

useKeyboardShortcuts([
  {
    key: 'F4',
    label: 'Cari User',
    allowInInput: true,
    handler: () => {
      if (welcomeModalOpen.value || firstAdminModalOpen.value || versionModalOpen.value) return
      userSearchInput.value?.focus()
      userSearchInput.value?.select()
    },
  },
  {
    key: 'ArrowUp',
    label: 'User Sebelumnya',
    allowInInput: true,
    handler: () => {
      if (!welcomeModalOpen.value && !firstAdminModalOpen.value && !versionModalOpen.value) moveSelection(-1)
    },
  },
  {
    key: 'ArrowDown',
    label: 'User Berikutnya',
    allowInInput: true,
    handler: () => {
      if (!welcomeModalOpen.value && !firstAdminModalOpen.value && !versionModalOpen.value) moveSelection(1)
    },
  },
])

async function handleVerifyPin() {
  if (verifying.value) return
  if (!selectedUserId.value) {
    errorMessage.value = 'Pilih user terlebih dahulu.'
    userSearchInput.value?.focus()
    return
  }
  if (!pin.value.trim()) {
    errorMessage.value = 'PIN wajib diisi.'
    pinInput.value?.focus()
    return
  }

  verifying.value = true
  errorMessage.value = ''
  try {
    const { data, error } = await supabase.rpc('verify_user_pin', {
      p_user_id: selectedUserId.value,
      p_pin: pin.value.trim(),
    })

    if (error || !data) {
      errorMessage.value = error?.message || 'PIN salah.'
      pin.value = ''
      await nextTick()
      pinInput.value?.focus()
      return
    }

    const role = data as ActiveRole
    authStore.setActiveRole(role)
    await router.replace(authStore.getDefaultRoute())
  } catch {
    errorMessage.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    verifying.value = false
  }
}

async function createFirstAdminAccount() {
  if (creatingFirstAdmin.value) return
  const cleanName = firstAdminName.value.trim()
  const cleanPin = firstAdminPin.value.trim()

  if (!cleanName) {
    firstAdminError.value = 'Nama admin wajib diisi.'
    return
  }
  if (!/^\d{4,12}$/.test(cleanPin)) {
    firstAdminError.value = 'PIN harus berupa 4 sampai 12 digit angka.'
    return
  }

  creatingFirstAdmin.value = true
  firstAdminError.value = ''
  try {
    let adminRoleId: string | null = null
    const { data: existingRole } = await supabase
      .from('app_roles')
      .select('id')
      .eq('role_type', 'admin')
      .eq('is_active', true)
      .limit(1)
      .maybeSingle()

    if (existingRole?.id) {
      adminRoleId = String(existingRole.id)
    } else {
      const allMenus = [
        '/',
        '/kasir-cepat',
        '/riwayat',
        '/antrean-sync',
        '/kategori',
        '/produk',
        '/produk-service',
        '/produk-normal',
        '/satuan',
        '/supplier',
        '/pelanggan',
        '/barang-masuk',
        '/stok',
        '/nilai-persediaan',
        '/hutang',
        '/bayar-hutang',
        '/riwayat-pembayaran',
        '/coa',
        '/pengaturan-akuntansi',
        '/jurnal-umum',
        '/jurnal-manual',
        '/buku-besar',
        '/kas-bank',
        '/saldo-awal',
        '/posting-ulang',
        '/pemeriksaan-akuntansi',
        '/laporan-keuangan',
        '/tutup-buku',
        '/laporan',
        '/role-akses',
        '/profil-outlet',
        '/pengaturan',
        '/metode-pembayaran',
        '/pengaturan-printer',
        '/versi',
      ]
      const { data: createdRole, error: roleErr } = await supabase
        .from('app_roles')
        .insert({
          name: 'Admin',
          role_type: 'admin',
          allowed_menus: allMenus,
          can_void_sale: true,
          is_active: true,
        })
        .select('id')
        .single()

      if (roleErr || !createdRole) {
        firstAdminError.value = roleErr?.message || 'Gagal membuat role Admin.'
        return
      }
      adminRoleId = String(createdRole.id)
    }

    const { data: newUser, error: userErr } = await supabase
      .from('app_users')
      .insert({
        name: cleanName,
        pin_code: cleanPin,
        role_id: adminRoleId,
        is_active: true,
      })
      .select('id')
      .single()

    if (userErr || !newUser) {
      firstAdminError.value = userErr?.message || 'Gagal membuat akun Admin pertama.'
      return
    }

    const { data: verifiedRole, error: verifyErr } = await supabase.rpc('verify_user_pin', {
      p_user_id: newUser.id,
      p_pin: cleanPin,
    })

    if (verifyErr || !verifiedRole) {
      firstAdminModalOpen.value = false
      await fetchUsers()
      return
    }

    authStore.setActiveRole(verifiedRole as ActiveRole)
    firstAdminModalOpen.value = false
    await router.replace(authStore.getDefaultRoute())
  } catch {
    firstAdminError.value = 'Gagal terhubung ke server saat membuat akun Admin.'
  } finally {
    creatingFirstAdmin.value = false
  }
}

async function handleCheckVersion() {
  try {
    const hasUpdate = await checkForUpdate()
    versionHasUpdate.value = hasUpdate
    versionModalOpen.value = true
  } catch {
    showToast('Gagal memeriksa pembaruan. Periksa koneksi internet Anda.', 'error')
  }
}

async function handleApplyVersionUpdate() {
  try {
    await applyUpdate()
  } catch {
    showToast('Gagal mengunduh/memasang pembaruan.', 'error')
  }
}

async function handleLogout() {
  await authStore.signOut()
  await router.replace('/login')
}

onMounted(() => {
  void fetchUsers()
})
</script>

<template>
  <main class="flex min-h-screen items-center justify-center bg-[#f0fdfa] p-4">
    <div class="w-full max-w-2xl rounded-2xl border border-teal-100 bg-white p-5 shadow-md sm:p-6">
      <!-- Header -->
      <div class="flex items-center justify-between gap-2 border-b border-slate-100 pb-4">
        <div class="flex items-center gap-3">
          <img
            src="/pouchy-logo.png"
            alt="Pouchy POS"
            class="h-11 w-11 rounded-xl object-contain shadow-sm"
          />
          <div>
            <h1 class="text-xl font-bold text-[#0a4c42]">Pouchy POS</h1>
            <p class="text-xs text-slate-600">
              Masuk User · <strong>{{ authStore.user?.email }}</strong>
            </p>
          </div>
        </div>

        <div class="flex items-center gap-2">
          <button
            type="button"
            :disabled="checking"
            class="rounded-lg border border-teal-200 bg-teal-50 px-3 py-1.5 text-xs font-semibold text-teal-800 hover:bg-teal-100 disabled:opacity-60"
            @click="handleCheckVersion"
          >
            {{ checking ? 'Memeriksa...' : `Cek Versi (v${appVersion})` }}
          </button>
          <button
            type="button"
            class="rounded-lg border border-slate-300 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click="handleLogout"
          >
            Keluar Akun
          </button>
        </div>
      </div>

      <div
        v-if="errorMessage"
        role="alert"
        class="mt-4 rounded-lg border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
      >
        {{ errorMessage }}
      </div>

      <div v-if="loadingUsers" class="py-10 text-center text-sm text-slate-500">
        Memuat daftar user akses...
      </div>

      <div v-else class="mt-4 grid grid-cols-1 gap-5 md:grid-cols-2">
        <!-- Kolom Kiri: Ketik & Pilih User -->
        <div class="flex flex-col gap-2.5">
          <div class="flex shrink-0 items-center justify-between">
            <label for="user-search" class="block text-xs font-bold uppercase tracking-wide text-slate-600">
              1. Cari / Pilih User (F4)
            </label>
            <span class="text-[11px] text-slate-500">
              {{ filteredUsers.length }} / {{ users.length }} user
            </span>
          </div>
          <input
            id="user-search"
            ref="userSearchInput"
            v-model="userQuery"
            type="text"
            autocomplete="off"
            placeholder="Ketik nama user..."
            class="w-full shrink-0 rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 focus:border-[#0f766e] focus:outline-none"
            @input="handleUserQueryInput"
            @keydown.enter.prevent="onUserSearchEnter"
          />

          <div class="h-60 shrink-0 space-y-1.5 overflow-y-auto rounded-lg border border-slate-200 bg-slate-50/50 p-1.5">
            <button
              v-for="u in filteredUsers"
              :key="u.id"
              :ref="(el) => { userItemRefs[u.id] = el as HTMLButtonElement | null }"
              type="button"
              class="flex w-full items-center justify-between rounded-lg border px-3 py-2.5 text-left transition-colors"
              :class="
                selectedUserId === u.id
                  ? 'border-[#0f766e] bg-teal-50 text-teal-950 ring-1 ring-[#0f766e]'
                  : 'border-slate-200 bg-white text-slate-800 hover:bg-slate-50'
              "
              @click="selectUser(u.id, true)"
            >
              <span class="truncate text-sm font-bold">{{ u.name }}</span>
            </button>

            <div
              v-if="filteredUsers.length === 0"
              class="flex h-full flex-col items-center justify-center gap-2 py-8 text-center text-xs text-slate-500"
            >
              <span>{{ users.length === 0 ? 'Belum ada user akses di outlet ini.' : 'User tidak ditemukan.' }}</span>
              <button
                v-if="users.length === 0 && !loadingUsers"
                type="button"
                class="rounded-lg bg-[#0f766e] px-3 py-1.5 text-xs font-semibold text-white hover:bg-[#0d655e]"
                @click="firstAdminModalOpen = true"
              >
                + Buat Akun Admin Pertama
              </button>
            </div>
          </div>
        </div>

        <!-- Kolom Kanan: Input PIN + Papan Number -->
        <form class="flex flex-col space-y-3" @submit.prevent="handleVerifyPin">
          <div class="flex items-center justify-between gap-2">
            <label for="role-pin" class="block text-xs font-bold uppercase tracking-wide text-slate-600">
              2. PIN User
            </label>
            <div class="flex items-center gap-2">
              <span v-if="selectedUser" class="text-xs font-semibold text-[#0f766e]">
                {{ selectedUser.name }}
              </span>
              <button
                type="button"
                tabindex="-1"
                class="rounded border border-slate-200 bg-slate-50 px-2 py-0.5 text-[11px] font-semibold text-slate-600 hover:bg-slate-100"
                @click="showPin = !showPin"
              >
                {{ showPin ? 'Tutup' : 'Lihat' }}
              </button>
            </div>
          </div>

          <input
            id="role-pin"
            ref="pinInput"
            v-model="pin"
            :type="showPin ? 'text' : 'password'"
            inputmode="numeric"
            autocomplete="new-password"
            placeholder="••••••"
            class="w-full rounded-lg border border-slate-300 px-3 py-2.5 text-center text-xl font-bold tracking-[0.35em] text-slate-900 focus:border-[#0f766e] focus:outline-none"
          />

          <!-- Papan Number (On-Screen Numpad) -->
          <div class="grid grid-cols-3 gap-2">
            <button
              v-for="n in ['1', '2', '3', '4', '5', '6', '7', '8', '9']"
              :key="n"
              type="button"
              tabindex="-1"
              class="min-h-[48px] rounded-xl border border-slate-200 bg-slate-50 text-lg font-bold text-slate-800 shadow-sm transition hover:bg-teal-50 hover:border-teal-300 active:scale-95 active:bg-teal-100"
              @click="appendDigit(n)"
            >
              {{ n }}
            </button>
            <button
              type="button"
              tabindex="-1"
              class="min-h-[48px] rounded-xl border border-amber-200 bg-amber-50 text-xs font-bold text-amber-800 shadow-sm transition hover:bg-amber-100 active:scale-95"
              @click="clearPin"
            >
              Hapus
            </button>
            <button
              type="button"
              tabindex="-1"
              class="min-h-[48px] rounded-xl border border-slate-200 bg-slate-50 text-lg font-bold text-slate-800 shadow-sm transition hover:bg-teal-50 hover:border-teal-300 active:scale-95 active:bg-teal-100"
              @click="appendDigit('0')"
            >
              0
            </button>
            <button
              type="button"
              tabindex="-1"
              class="min-h-[48px] rounded-xl border border-slate-200 bg-slate-100 text-base font-bold text-slate-700 shadow-sm transition hover:bg-slate-200 active:scale-95"
              @click="backspacePin"
            >
              ⌫
            </button>
          </div>

          <button
            type="submit"
            :disabled="verifying || !selectedUserId"
            class="min-h-[46px] w-full rounded-xl bg-[#0f766e] px-4 py-2.5 text-sm font-bold text-white shadow-sm transition hover:bg-[#0d655e] disabled:opacity-50"
          >
            {{ verifying ? 'Memeriksa PIN...' : 'Masuk (Enter)' }}
          </button>
        </form>
      </div>

      <div class="mt-4 flex flex-wrap items-center justify-between gap-2 border-t border-slate-100 pt-3 text-[11px] text-slate-500">
        <span>F4: Cari User · ↑ / ↓: Pilih User · Ketik PIN / Papan Angka · Enter: Masuk</span>
        <span class="font-medium text-teal-800/70">
          Powered by <strong class="font-semibold text-[#0a4c42]">hiztorytech</strong>
        </span>
      </div>
    </div>

    <BaseModal v-model="welcomeModalOpen" title="Selamat Datang di Pouchy POS" max-width="max-w-md">
      <div class="space-y-4">
        <div class="flex items-center gap-3 rounded-xl border border-teal-100 bg-teal-50/60 p-3.5">
          <img
            src="/pouchy-logo.png"
            alt="Pouchy POS"
            class="h-12 w-12 shrink-0 rounded-xl object-contain shadow-sm"
          />
          <div>
            <div class="text-sm font-bold text-[#0a4c42]">Halo, Selamat Datang di Pouchy POS!</div>
            <div class="text-xs text-teal-800">
              Outlet: <strong>{{ authStore.user?.email }}</strong>
            </div>
          </div>
        </div>

        <p class="text-xs leading-relaxed text-slate-600">
          Untuk login pertama kali pada akun/outlet ini, Anda perlu melakukan <strong>setup akun Admin</strong>
          terlebih dahulu. Akun Admin ini nantinya dapat digunakan untuk mengelola produk, transaksi kasir, laporan, serta menambahkan user kasir lainnya.
        </p>

        <div class="flex justify-end gap-2 pt-1">
          <button
            type="button"
            data-autofocus
            class="w-full rounded-lg bg-[#0f766e] px-4 py-2.5 text-sm font-bold text-white shadow-sm hover:bg-[#0d655e]"
            @click="proceedToFirstAdminSetup"
          >
            Lanjut Setup Akun Admin →
          </button>
        </div>
      </div>
    </BaseModal>

    <BaseModal v-model="firstAdminModalOpen" title="Buat Akun Admin Pertama" max-width="max-w-sm">
      <form class="space-y-3.5" @submit.prevent="createFirstAdminAccount">
        <p class="text-xs text-slate-600">
          Email/outlet ini belum memiliki user akses. Buat akun <strong>Admin</strong> pertama kali untuk mulai menggunakan aplikasi.
        </p>

        <div
          v-if="firstAdminError"
          role="alert"
          class="rounded-lg border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ firstAdminError }}
        </div>

        <div>
          <label for="first-admin-name" class="block text-xs font-semibold text-slate-700">
            Nama Admin <span class="text-red-600">*</span>
          </label>
          <input
            id="first-admin-name"
            v-model="firstAdminName"
            data-autofocus
            type="text"
            placeholder="Contoh: Admin / Owner"
            class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div>
          <label for="first-admin-pin" class="block text-xs font-semibold text-slate-700">
            PIN Masuk (4-12 angka) <span class="text-red-600">*</span>
          </label>
          <input
            id="first-admin-pin"
            v-model="firstAdminPin"
            type="password"
            inputmode="numeric"
            autocomplete="new-password"
            placeholder="Contoh: 123456"
            class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2 text-center text-lg font-bold tracking-widest text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="submit"
            :disabled="creatingFirstAdmin"
            class="w-full rounded-lg bg-[#0f766e] px-4 py-2.5 text-sm font-bold text-white hover:bg-[#0d655e] disabled:opacity-60"
          >
            {{ creatingFirstAdmin ? 'Membuat Akun Admin...' : 'Buat Akun Admin & Masuk (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <BaseModal v-model="versionModalOpen" title="Info Versi Aplikasi" max-width="max-w-sm">
      <div class="space-y-4">
        <div
          class="rounded-lg border p-3.5 text-sm"
          :class="
            versionHasUpdate
              ? 'border-amber-200 bg-amber-50 text-amber-900'
              : 'border-emerald-200 bg-emerald-50 text-emerald-900'
          "
        >
          <div class="font-bold">
            {{
              versionHasUpdate
                ? `Versi Terbaru Tersedia${availableVersion ? ` (v${availableVersion})` : ''}!`
                : 'Aplikasi Sudah Versi Terupdate'
            }}
          </div>
          <p class="mt-1 text-xs">
            {{
              versionHasUpdate
                ? `Versi saat ini v${appVersion}. Klik tombol di bawah untuk mengunduh dan memperbarui aplikasi.`
                : `Anda sudah menggunakan versi terbaru (v${appVersion}).`
            }}
          </p>
        </div>

        <div class="flex justify-end gap-2">
          <button
            type="button"
            class="rounded-lg border border-slate-300 bg-white px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-100"
            @click="versionModalOpen = false"
          >
            Tutup (Esc)
          </button>
          <button
            v-if="versionHasUpdate"
            type="button"
            :disabled="updating"
            class="rounded-lg bg-[#0f766e] px-4 py-2 text-xs font-bold text-white hover:bg-[#0d655e] disabled:opacity-60"
            @click="handleApplyVersionUpdate"
          >
            {{ updating ? 'Memperbarui...' : 'Update Sekarang' }}
          </button>
        </div>
      </div>
    </BaseModal>
  </main>
</template>
