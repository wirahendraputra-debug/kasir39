import { computed, ref } from 'vue'
import { defineStore } from 'pinia'
import type { Session } from '@supabase/supabase-js'
import { supabase } from '@/lib/supabase'
import { useOutletStore } from '@/stores/outlet'
import { useDevice } from '@/composables/useDevice'
import { ensureOutletCacheIsolation } from '@/lib/offlineDb'

export interface ActiveRole {
  user_id?: string
  user_name?: string
  id: string
  name: string
  role_type: 'admin' | 'cashier'
  allowed_menus: string[]
  can_void_sale?: boolean
}

interface StoredRolePayload {
  userId: string
  role: ActiveRole
}

const ROLE_STORAGE_KEY = 'kasir_active_role'

function loadStoredRole(expectedUserId?: string): ActiveRole | null {
  try {
    const raw = localStorage.getItem(ROLE_STORAGE_KEY)
    if (!raw) return null
    const parsed = JSON.parse(raw) as StoredRolePayload
    if (!parsed?.userId || !parsed?.role?.id || !Array.isArray(parsed.role.allowed_menus)) {
      return null
    }
    if (expectedUserId && parsed.userId !== expectedUserId) {
      return null
    }
    return parsed.role
  } catch {
    return null
  }
}

function translateAuthError(message: string): string {
  const lower = message.toLowerCase()
  if (lower.includes('invalid login credentials')) {
    return 'Email atau password salah.'
  }
  if (lower.includes('email not confirmed')) {
    return 'Email belum dikonfirmasi.'
  }
  if (lower.includes('too many requests') || lower.includes('rate limit')) {
    return 'Terlalu banyak percobaan login. Tunggu beberapa saat lalu coba lagi.'
  }
  if (lower.includes('failed to fetch') || lower.includes('network')) {
    return 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  }
  return 'Gagal masuk. Periksa kembali email dan password Anda.'
}

export const useAuthStore = defineStore('auth', () => {
  const session = ref<Session | null>(null)
  const activeRole = ref<ActiveRole | null>(loadStoredRole())
  const initialized = ref(false)
  const loading = ref(false)
  const errorMessage = ref('')

  let initPromise: Promise<void> | null = null

  const user = computed(() => session.value?.user ?? null)
  const isAuthenticated = computed(() => Boolean(session.value))
  const hasRole = computed(() => Boolean(activeRole.value))
  const canVoidSale = computed(
    () =>
      activeRole.value?.role_type === 'admin' ||
      Boolean(activeRole.value?.can_void_sale)
  )

  function setActiveRole(role: ActiveRole | null) {
    activeRole.value = role
    try {
      const uid = session.value?.user?.id
      if (role && uid) {
        const payload: StoredRolePayload = { userId: uid, role }
        localStorage.setItem(ROLE_STORAGE_KEY, JSON.stringify(payload))
      } else {
        localStorage.removeItem(ROLE_STORAGE_KEY)
      }
    } catch {
      // Abaikan jika storage tidak tersedia
    }
  }

  function hasAccess(path: string): boolean {
    if (!activeRole.value) return false
    if (path === '/menu' || path === '/beranda' || path === '/versi' || path === '/antrean-sync' || path === '/pengaturan-printer') return true
    if (activeRole.value.role_type === 'admin') return true
    if (path === '/kasir-cepat') return activeRole.value.allowed_menus.includes('/')
    if (path === '/produk-service' || path === '/produk-normal') {
      return activeRole.value.allowed_menus.includes('/produk')
    }
    return activeRole.value.allowed_menus.includes(path)
  }

  function getDefaultRoute(): string {
    if (!activeRole.value) return '/pilih-role'
    const { isMobile } = useDevice()
    return isMobile.value ? '/beranda' : '/menu'
  }

  async function init(): Promise<void> {
    if (initialized.value) return
    if (initPromise) return initPromise

    initPromise = (async () => {
      try {
        const { data } = await supabase.auth.getSession()
        if (data.session) {
          session.value = data.session
          activeRole.value = loadStoredRole(data.session.user.id)
          await ensureOutletCacheIsolation(data.session.user.id)
        } else if (typeof navigator === 'undefined' || navigator.onLine) {
          session.value = null
          setActiveRole(null)
        }
      } catch {
        // Jangan paksa logout saat getSession gagal karena offline
      } finally {
        initialized.value = true
      }

      supabase.auth.onAuthStateChange((event, nextSession) => {
        const prevUserId = session.value?.user?.id
        if (nextSession) {
          session.value = nextSession
          if (prevUserId && prevUserId !== nextSession.user.id) {
            setActiveRole(null)
            useOutletStore().resetProfile()
          }
          return
        }
        // Jangan paksa logout saat token gagal di-refresh karena offline
        if (event === 'SIGNED_OUT') {
          session.value = null
          setActiveRole(null)
          useOutletStore().resetProfile()
        }
      })
    })()

    return initPromise
  }

  async function signIn(email: string, password: string): Promise<boolean> {
    errorMessage.value = ''
    const trimmedEmail = email.trim()

    if (!trimmedEmail || !password) {
      errorMessage.value = 'Email dan password wajib diisi.'
      return false
    }

    loading.value = true
    try {
      const { data, error } = await supabase.auth.signInWithPassword({
        email: trimmedEmail,
        password,
      })

      if (error) {
        errorMessage.value = translateAuthError(error.message)
        return false
      }

      session.value = data.session
      setActiveRole(null)
      useOutletStore().resetProfile()
      await ensureOutletCacheIsolation(data.session?.user?.id)
      return true
    } catch {
      errorMessage.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
      return false
    } finally {
      loading.value = false
    }
  }

  async function signOut(): Promise<void> {
    loading.value = true
    try {
      await supabase.auth.signOut()
      session.value = null
      setActiveRole(null)
      useOutletStore().resetProfile()
    } finally {
      loading.value = false
    }
  }

  return {
    session,
    user,
    activeRole,
    isAuthenticated,
    hasRole,
    canVoidSale,
    initialized,
    loading,
    errorMessage,
    init,
    signIn,
    signOut,
    setActiveRole,
    hasAccess,
    getDefaultRoute,
  }
})
