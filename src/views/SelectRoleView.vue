<script setup lang="ts">
import { nextTick, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { supabase } from '@/lib/supabase'
import { useAuthStore, type ActiveRole } from '@/stores/auth'

interface RoleOption {
  id: string
  name: string
  role_type: 'admin' | 'cashier'
}

const router = useRouter()
const authStore = useAuthStore()

const roles = ref<RoleOption[]>([])
const selectedRoleId = ref('')
const pin = ref('')
const loadingRoles = ref(true)
const verifying = ref(false)
const errorMessage = ref('')
const pinInput = ref<HTMLInputElement | null>(null)

async function fetchRoles() {
  loadingRoles.value = true
  errorMessage.value = ''
  try {
    await supabase.rpc('ensure_outlet_defaults')

    const { data, error } = await supabase
      .from('app_roles')
      .select('id, name, role_type')
      .eq('is_active', true)
      .order('role_type', { ascending: false })
      .order('name', { ascending: true })

    if (error) {
      errorMessage.value = 'Gagal memuat daftar role. Pastikan migration SQL sudah dijalankan.'
      return
    }

    roles.value = (data ?? []) as RoleOption[]
    if (roles.value.length > 0) {
      // Default pilih Kasir jika ada, atau role pertama
      const kasir = roles.value.find((r) => r.role_type === 'cashier')
      selectedRoleId.value = kasir?.id ?? roles.value[0].id
      await nextTick()
      pinInput.value?.focus()
    }
  } catch {
    errorMessage.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    loadingRoles.value = false
  }
}

async function selectRole(roleId: string) {
  selectedRoleId.value = roleId
  errorMessage.value = ''
  await nextTick()
  pinInput.value?.focus()
  pinInput.value?.select()
}

function moveRoleSelection(delta: number) {
  if (roles.value.length === 0) return
  const currentIdx = roles.value.findIndex((r) => r.id === selectedRoleId.value)
  const baseIdx = currentIdx >= 0 ? currentIdx : 0
  const nextIdx = (baseIdx + delta + roles.value.length) % roles.value.length
  selectRole(roles.value[nextIdx].id)
}

useKeyboardShortcuts([
  {
    key: 'ArrowLeft',
    label: 'Role Sebelumnya',
    allowInInput: true,
    handler: () => moveRoleSelection(-1),
  },
  {
    key: 'ArrowRight',
    label: 'Role Berikutnya',
    allowInInput: true,
    handler: () => moveRoleSelection(1),
  },
  {
    key: 'ArrowUp',
    label: 'Role Sebelumnya',
    allowInInput: true,
    handler: () => moveRoleSelection(-1),
  },
  {
    key: 'ArrowDown',
    label: 'Role Berikutnya',
    allowInInput: true,
    handler: () => moveRoleSelection(1),
  },
])

async function handleVerifyPin() {
  if (verifying.value) return
  if (!selectedRoleId.value) {
    errorMessage.value = 'Pilih role terlebih dahulu.'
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
    const { data, error } = await supabase.rpc('verify_role_pin', {
      p_role_id: selectedRoleId.value,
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
  fetchRoles()
})
</script>

<template>
  <main class="flex min-h-screen items-center justify-center bg-[#f0fdfa] p-4">
    <div class="w-full max-w-md rounded-xl border border-teal-100 bg-white p-6 shadow-sm">
      <div class="flex items-start justify-between gap-2">
        <div class="flex items-center gap-3">
          <img
            src="/pouchy-logo.png"
            alt="Pouchy POS"
            class="h-11 w-11 rounded-xl object-contain shadow-sm"
          />
          <div>
            <h1 class="text-xl font-bold text-[#0a4c42]">Pouchy POS</h1>
            <p class="text-xs text-slate-600">
              Pilih Role · <strong>{{ authStore.user?.email }}</strong>
            </p>
          </div>
        </div>

        <button
          type="button"
          class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
          @click="handleLogout"
        >
          Keluar Akun
        </button>
      </div>

      <div
        v-if="errorMessage"
        role="alert"
        class="mt-4 rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
      >
        {{ errorMessage }}
      </div>

      <div v-if="loadingRoles" class="py-8 text-center text-sm text-slate-500">
        Memuat daftar role...
      </div>

      <form v-else class="mt-4 space-y-4" @submit.prevent="handleVerifyPin">
        <div>
          <span class="block text-sm font-medium text-slate-700">Pilih Akses</span>
          <div class="mt-2 grid grid-cols-2 gap-2">
            <button
              v-for="role in roles"
              :key="role.id"
              type="button"
              class="rounded-md border px-3 py-2.5 text-left transition-colors"
              :class="
                selectedRoleId === role.id
                  ? 'border-[#0f766e] bg-teal-50 text-teal-950 ring-1 ring-[#0f766e]'
                  : 'border-slate-300 bg-white text-slate-800 hover:bg-slate-50'
              "
              @click="selectRole(role.id)"
            >
              <div class="text-sm font-bold">{{ role.name }}</div>
              <div class="text-[11px] text-slate-500">
                {{ role.role_type === 'admin' ? 'Akses Penuh' : 'Kasir' }}
              </div>
            </button>
          </div>
        </div>

        <div>
          <label for="role-pin" class="block text-sm font-medium text-slate-700">
            Masukkan PIN
          </label>
          <input
            id="role-pin"
            ref="pinInput"
            v-model="pin"
            type="password"
            inputmode="numeric"
            autocomplete="off"
            placeholder="Masukkan PIN (default: 123456)"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-center text-lg font-bold tracking-widest text-slate-900"
          />
        </div>

        <button
          type="submit"
          :disabled="verifying || !selectedRoleId"
          class="w-full rounded-md bg-[#0f766e] px-4 py-2.5 text-sm font-semibold text-white hover:bg-[#0d655e] disabled:opacity-50"
        >
          {{ verifying ? 'Memeriksa PIN...' : 'Masuk (Enter)' }}
        </button>

        <p class="text-center text-[11px] text-slate-500">
          ← / → / ↑ / ↓: Pilih Role · Enter: Masuk
        </p>
        <p class="text-center text-[11px] font-medium text-teal-800/70">
          Powered by <strong class="font-semibold text-[#0a4c42]">hiztorytech</strong>
        </p>
      </form>
    </div>
  </main>
</template>

