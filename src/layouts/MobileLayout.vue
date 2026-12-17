<script setup lang="ts">
import { computed, onMounted, onUnmounted } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useOnlineStatus } from '@/composables/useOnlineStatus'
import { useOutletStore } from '@/stores/outlet'

const route = useRoute()
const router = useRouter()
const outletStore = useOutletStore()
const { isOnline } = useOnlineStatus()

const BOTTOM_TABS = [
  { to: '/beranda', label: 'Beranda' },
  { to: '/produk', label: 'Produk' },
  { to: '/hutang', label: 'Hutang' },
  { to: '/laporan', label: 'Laporan' },
  { to: '/menu', label: 'Menu' },
]

const isRootTab = computed(() => BOTTOM_TABS.some((t) => t.to === route.path))
const pageTitle = computed(() => {
  if (route.path === '/') return 'Kasir'
  return typeof route.meta.title === 'string' ? route.meta.title : outletStore.profile.name
})

const isCashierBlockedOnMobile = computed(() => route.path === '/')
const isQuickCashier = computed(() => route.path === '/kasir-cepat')

function goBack() {
  if (window.history.length > 1) {
    router.back()
  } else {
    void router.push('/beranda')
  }
}

function handleFocusIn(event: FocusEvent) {
  const target = event.target
  if (
    target instanceof HTMLInputElement ||
    target instanceof HTMLTextAreaElement ||
    target instanceof HTMLSelectElement
  ) {
    window.setTimeout(() => {
      target.scrollIntoView({ block: 'center', behavior: 'smooth' })
    }, 250)
  }
}

onMounted(() => {
  if (!outletStore.loaded) {
    void outletStore.fetchProfile()
  }
  document.addEventListener('focusin', handleFocusIn)
})

onUnmounted(() => {
  document.removeEventListener('focusin', handleFocusIn)
})
</script>

<template>
  <div
    class="mobile-shell flex flex-col bg-[#f0fdfa] text-slate-900"
    :class="isQuickCashier ? 'h-screen h-[100dvh] overflow-hidden' : 'mobile-viewport-height'"
  >
    <!-- Top Bar -->
    <header class="safe-area-top sticky top-0 z-30 border-b border-teal-900 bg-[#0a4c42] text-white shadow-sm">
      <div class="flex h-14 items-center justify-between gap-2 px-3">
        <div class="flex min-w-0 items-center gap-2">
          <button
            v-if="!isRootTab"
            type="button"
            aria-label="Kembali"
            class="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-lg text-white active:bg-teal-900/60"
            @click="goBack"
          >
            <svg class="h-5 w-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2">
              <path stroke-linecap="round" stroke-linejoin="round" d="M15 19l-7-7 7-7" />
            </svg>
          </button>
          <img
            v-else
            :src="outletStore.profile.logo_url || '/pouchy-logo.png'"
            alt="Logo"
            class="h-8 w-8 shrink-0 rounded-lg bg-white/10 object-cover"
          />
          <div class="min-w-0">
            <h1 class="truncate text-base font-bold leading-tight">{{ pageTitle }}</h1>
            <p class="truncate text-[11px] text-teal-200">{{ outletStore.profile.name }}</p>
          </div>
        </div>

        <span
          class="inline-flex shrink-0 items-center gap-1.5 rounded-full px-2.5 py-1 text-[11px] font-semibold"
          :class="isOnline ? 'bg-emerald-900/70 text-emerald-200' : 'bg-red-900/80 text-red-200'"
        >
          <span class="h-2 w-2 rounded-full" :class="isOnline ? 'bg-emerald-400' : 'bg-red-400'" />
          {{ isOnline ? 'Online' : 'Offline' }}
        </span>
      </div>
    </header>

    <!-- Main Content -->
    <main
      :class="
        isQuickCashier
          ? 'safe-area-bottom flex min-h-0 flex-1 flex-col overflow-hidden p-2.5'
          : 'flex-1 overflow-y-auto px-3 py-4 pb-24'
      "
    >
      <div
        v-if="isCashierBlockedOnMobile"
        class="mx-auto mt-8 max-w-sm rounded-2xl border border-amber-200 bg-white p-6 text-center shadow-sm"
      >
        <div class="mx-auto mb-3 flex h-12 w-12 items-center justify-center rounded-full bg-amber-100 text-amber-700">
          <svg class="h-6 w-6" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M9.75 17L9 20l-1 1h8l-1-1-.75-3M3 13h18M5 17h14a2 2 0 002-2V5a2 2 0 00-2-2H5a2 2 0 00-2 2v10a2 2 0 002 2z" />
          </svg>
        </div>
        <h2 class="text-base font-bold text-slate-900">Kasir hanya dipakai di PC kasir</h2>
        <p class="mt-2 text-xs text-slate-600">
          Mode HP digunakan untuk memantau penjualan, stok produk, hutang supplier, dan laporan tanpa antrean offline kasir.
        </p>
        <button
          type="button"
          class="mt-5 min-h-[44px] w-full rounded-xl bg-teal-700 px-4 py-2.5 text-sm font-semibold text-white active:bg-teal-800"
          @click="router.push('/beranda')"
        >
          Ke Beranda
        </button>
      </div>
      <slot v-else />
    </main>

    <!-- Bottom Navigation (5 items, disembunyikan saat Kasir Cepat) -->
    <nav
      v-if="!isQuickCashier"
      class="safe-area-bottom fixed inset-x-0 bottom-0 z-30 border-t border-slate-200 bg-white shadow-lg"
    >
      <div class="grid grid-cols-5">
        <RouterLink
          v-for="tab in BOTTOM_TABS"
          :key="tab.to"
          :to="tab.to"
          class="flex min-h-[52px] flex-col items-center justify-center gap-0.5 px-1 py-1.5 text-[11px] font-medium transition"
          :class="
            route.path === tab.to
              ? 'text-teal-700 font-bold'
              : 'text-slate-500 active:bg-slate-50'
          "
        >
          <svg v-if="tab.to === '/beranda'" class="h-5 w-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M3 12l9-9 9 9M5 10v10h14V10" />
          </svg>
          <svg v-else-if="tab.to === '/produk'" class="h-5 w-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M20 7l-8-4-8 4m16 0l-8 4m8-4v10l-8 4m0-10L4 7m8 4v10" />
          </svg>
          <svg v-else-if="tab.to === '/hutang'" class="h-5 w-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2" />
          </svg>
          <svg v-else-if="tab.to === '/laporan'" class="h-5 w-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M4 19h16M7 16V9m5 7V5m5 11v-4" />
          </svg>
          <svg v-else class="h-5 w-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M4 6h16M4 12h16M4 18h16" />
          </svg>
          <span>{{ tab.label }}</span>
        </RouterLink>
      </div>
    </nav>
  </div>
</template>

