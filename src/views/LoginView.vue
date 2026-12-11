<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useAuthStore } from '@/stores/auth'
import { useOnlineStatus } from '@/composables/useOnlineStatus'

const router = useRouter()
const route = useRoute()
const authStore = useAuthStore()
const { isOnline } = useOnlineStatus()

const email = ref('')
const password = ref('')
const emailInput = ref<HTMLInputElement | null>(null)
const passwordInput = ref<HTMLInputElement | null>(null)

function handleEmailEnter() {
  passwordInput.value?.focus()
}

async function handleSubmit() {
  if (authStore.loading) return

  const ok = await authStore.signIn(email.value, password.value)
  if (ok) {
    const redirect = typeof route.query.redirect === 'string' ? route.query.redirect : '/'
    await router.replace(redirect)
  } else {
    passwordInput.value?.focus()
    passwordInput.value?.select()
  }
}

onMounted(() => {
  authStore.errorMessage = ''
  emailInput.value?.focus()
})
</script>

<template>
  <main class="flex min-h-screen items-center justify-center bg-[#f0fdfa] p-4">
    <div class="w-full max-w-sm rounded-xl border border-teal-100 bg-white p-6 shadow-sm">
      <div class="mb-5 flex flex-col items-center text-center">
        <img
          src="/pouchy-logo.png"
          alt="Pouchy POS"
          class="mb-3 h-16 w-16 rounded-2xl object-contain shadow-sm"
        />
        <h1 class="text-xl font-bold text-[#0a4c42]">Pouchy POS</h1>
        <p class="mt-1 text-sm text-slate-600">Masuk untuk mulai menggunakan aplikasi.</p>
      </div>

      <div
        v-if="!isOnline"
        role="alert"
        class="mb-4 rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
      >
        Koneksi internet terputus. Login membutuhkan koneksi internet.
      </div>

      <div
        v-if="authStore.errorMessage"
        role="alert"
        class="mb-4 rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
      >
        {{ authStore.errorMessage }}
      </div>

      <form class="space-y-4" @submit.prevent="handleSubmit">
        <div>
          <label for="login-email" class="block text-sm font-medium text-slate-700">Email</label>
          <input
            id="login-email"
            ref="emailInput"
            v-model="email"
            type="email"
            autocomplete="username"
            required
            placeholder="kasir@warung.local"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="handleEmailEnter"
          />
        </div>

        <div>
          <label for="login-password" class="block text-sm font-medium text-slate-700">
            Password
          </label>
          <input
            id="login-password"
            ref="passwordInput"
            v-model="password"
            type="password"
            autocomplete="current-password"
            required
            placeholder="Masukkan password"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <button
          type="submit"
          :disabled="authStore.loading"
          class="w-full rounded-md bg-[#0f766e] px-4 py-2 text-sm font-semibold text-white hover:bg-[#0d655e] disabled:cursor-not-allowed disabled:opacity-60"
        >
          {{ authStore.loading ? 'Memproses...' : 'Masuk' }}
        </button>
      </form>

      <p class="mt-4 text-center text-xs text-slate-500">
        Tekan <kbd class="rounded border border-slate-300 bg-slate-100 px-1 py-0.5 font-mono">Enter</kbd> untuk pindah ke password lalu masuk.
      </p>
      <p class="mt-3 text-center text-[11px] font-medium text-teal-800/70">
        Powered by <strong class="font-semibold text-[#0a4c42]">hiztorytech</strong>
      </p>
    </div>
  </main>
</template>

