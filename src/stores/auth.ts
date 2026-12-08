import { computed, ref } from 'vue'
import { defineStore } from 'pinia'
import type { Session } from '@supabase/supabase-js'
import { supabase } from '@/lib/supabase'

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
  const initialized = ref(false)
  const loading = ref(false)
  const errorMessage = ref('')

  let initPromise: Promise<void> | null = null

  const user = computed(() => session.value?.user ?? null)
  const isAuthenticated = computed(() => Boolean(session.value))

  async function init(): Promise<void> {
    if (initialized.value) return
    if (initPromise) return initPromise

    initPromise = (async () => {
      try {
        const { data } = await supabase.auth.getSession()
        session.value = data.session
      } finally {
        initialized.value = true
      }

      supabase.auth.onAuthStateChange((_event, nextSession) => {
        session.value = nextSession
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
    } finally {
      loading.value = false
    }
  }

  return {
    session,
    user,
    isAuthenticated,
    initialized,
    loading,
    errorMessage,
    init,
    signIn,
    signOut,
  }
})

