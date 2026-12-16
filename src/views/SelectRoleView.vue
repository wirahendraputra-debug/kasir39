<script setup lang="ts">
import { computed, nextTick, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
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

const users = ref<UserAccessOption[]>([])
const userQuery = ref('')
const selectedUserId = ref('')
const pin = ref('')
const showPin = ref(false)
const loadingUsers = ref(true)
const verifying = ref(false)
const errorMessage = ref('')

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
    await supabase.rpc('ensure_outlet_defaults')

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
      userSearchInput.value?.focus()
      userSearchInput.value?.select()
    },
  },
  {
    key: 'ArrowUp',
    label: 'User Sebelumnya',
    allowInInput: true,
    handler: () => moveSelection(-1),
  },
  {
    key: 'ArrowDown',
    label: 'User Berikutnya',
    allowInInput: true,
    handler: () => moveSelection(1),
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

        <button
          type="button"
          class="rounded-lg border border-slate-300 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
          @click="handleLogout"
        >
          Keluar Akun
        </button>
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
              class="py-8 text-center text-xs text-slate-400"
            >
              User tidak ditemukan.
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
  </main>
</template>
