<script setup lang="ts">
import { computed, nextTick, onMounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import ShortcutBar from '@/components/ShortcutBar.vue'
import { useKeyboardShortcuts, type ShortcutHint } from '@/composables/useKeyboardShortcuts'
import { useOnlineStatus } from '@/composables/useOnlineStatus'
import { useAuthStore } from '@/stores/auth'
import { useOutletStore } from '@/stores/outlet'

interface MenuShortcut {
  to: string
  label: string
  shortcutKey: string
}

const menuShortcuts: MenuShortcut[] = [
  { to: '/', label: 'Kasir', shortcutKey: '1' },
  { to: '/kategori', label: 'Kategori', shortcutKey: '2' },
  { to: '/produk', label: 'Produk', shortcutKey: '3' },
  { to: '/satuan', label: 'Satuan', shortcutKey: '4' },
  { to: '/supplier', label: 'Supplier', shortcutKey: '5' },
  { to: '/barang-masuk', label: 'Barang Masuk', shortcutKey: '6' },
  { to: '/stok', label: 'Stok', shortcutKey: '7' },
  { to: '/laporan', label: 'Laporan', shortcutKey: '8' },
  { to: '/riwayat', label: 'Riwayat', shortcutKey: '9' },
  { to: '/role-akses', label: 'Role & Akses', shortcutKey: '0' },
]

const route = useRoute()
const router = useRouter()
const authStore = useAuthStore()
const outletStore = useOutletStore()
const { isOnline } = useOnlineStatus()

const mainRef = ref<HTMLElement | null>(null)
const isOnMenuPage = computed(() => route.path === '/menu')

const defaultHints: ShortcutHint[] = [
  { keys: 'F10 / Alt+M', label: 'Menu Utama', action: () => goToMenu() },
  { keys: '↑ / ↓', label: 'Pilih Baris' },
  { keys: 'Enter', label: 'Buka / Simpan' },
  { keys: 'F2', label: 'Tambah' },
  { keys: 'F4', label: 'Cari' },
  { keys: 'Del', label: 'Hapus' },
  { keys: 'Esc', label: 'Batal / Tutup' },
]

async function navigateTo(to: string) {
  if (to !== '/menu' && !authStore.hasAccess(to)) return
  await router.push(to)
  await nextTick()
  mainRef.value?.focus()
}

function goToMenu() {
  navigateTo('/menu')
}

async function handleSwitchRole() {
  authStore.setActiveRole(null)
  await router.replace('/pilih-role')
}

const { activeHints } = useKeyboardShortcuts(
  [
    {
      key: 'F10',
      label: 'Menu Utama',
      handler: () => goToMenu(),
    },
    {
      key: 'm',
      alt: true,
      label: 'Menu Utama',
      handler: () => goToMenu(),
    },
    ...menuShortcuts.map((item) => ({
      key: item.shortcutKey,
      alt: true,
      label: `Buka ${item.label}`,
      handler: () => navigateTo(item.to),
    })),
  ],
  defaultHints
)

const displayHints = computed<ShortcutHint[]>(() => {
  const base = activeHints.value.length > 0 ? activeHints.value : defaultHints
  if (isOnMenuPage.value) return base
  const filtered = base.filter((h) => h.keys !== 'Alt+M' && h.keys !== 'F10 / Alt+M')
  return [{ keys: 'F10 / Alt+M', label: 'Menu Utama', action: () => goToMenu() }, ...filtered]
})

onMounted(() => {
  if (!outletStore.loaded) {
    outletStore.fetchProfile()
  }
})
</script>

<template>
  <div class="flex h-screen flex-col bg-slate-50 text-slate-900">
    <div
      v-if="!isOnline"
      role="alert"
      class="border-b border-red-700 bg-red-600 px-4 py-1.5 text-center text-xs font-semibold text-white"
    >
      Koneksi internet terputus (Offline) — Transaksi membutuhkan koneksi internet.
    </div>

    <header class="flex flex-wrap items-center justify-between gap-3 border-b border-slate-700 bg-slate-800 px-4 py-2.5 text-slate-100">
      <div class="flex items-center gap-3">
        <button
          v-if="!isOnMenuPage"
          type="button"
          class="inline-flex items-center gap-1.5 rounded-md border border-slate-600 bg-slate-700 px-3 py-1.5 text-xs font-semibold text-white hover:bg-slate-600"
          @click="goToMenu"
        >
          <span>← Menu Utama</span>
          <kbd class="rounded bg-slate-900/70 px-1 py-0.5 font-mono text-[10px] text-slate-300">
            F10
          </kbd>
        </button>

        <div class="flex items-center gap-2">
          <img
            v-if="outletStore.profile.logo_url"
            :src="outletStore.profile.logo_url"
            alt="Logo"
            class="h-7 w-7 rounded bg-white object-contain p-0.5"
          />
          <h1 class="text-base font-bold tracking-tight text-white">
            {{ outletStore.profile.name }}
          </h1>
          <span
            class="inline-flex items-center gap-1.5 rounded-full px-2 py-0.5 text-[11px] font-medium"
            :class="
              isOnline
                ? 'bg-emerald-900/60 text-emerald-300'
                : 'bg-red-900/80 text-red-200'
            "
          >
            <span
              class="h-2 w-2 rounded-full"
              :class="isOnline ? 'bg-emerald-400' : 'bg-red-400'"
            />
            {{ isOnline ? 'Online' : 'Offline' }}
          </span>
        </div>
      </div>

      <div class="flex items-center gap-2">
        <span
          v-if="authStore.activeRole"
          class="rounded bg-blue-900/80 px-2 py-1 text-xs font-semibold text-blue-200"
        >
          {{ authStore.activeRole.name }}
        </span>
        <span class="hidden text-xs text-slate-300 sm:inline">
          {{ authStore.user?.email }}
        </span>
        <button
          type="button"
          class="inline-flex items-center gap-1.5 rounded-md border border-slate-600 bg-slate-700 px-2.5 py-1.5 text-xs font-medium text-slate-100 hover:bg-slate-600"
          @click="handleSwitchRole"
        >
          <span>Ganti Role</span>
          <kbd
            v-if="isOnMenuPage"
            class="rounded bg-slate-900/70 px-1 py-0.5 font-mono text-[10px] text-slate-300"
          >
            Esc
          </kbd>
        </button>
      </div>
    </header>

    <main
      ref="mainRef"
      tabindex="-1"
      class="relative min-w-0 flex-1 overflow-y-auto p-6 focus:outline-none"
    >
      <div
        v-if="outletStore.profile.logo_url"
        aria-hidden="true"
        class="pointer-events-none fixed bottom-12 right-6 z-0 select-none overflow-hidden"
      >
        <img
          :src="outletStore.profile.logo_url"
          alt=""
          class="max-h-56 max-w-56 object-contain opacity-20 mix-blend-multiply"
        />
      </div>
      <div class="relative z-10 h-full">
        <slot />
      </div>
    </main>

    <ShortcutBar :hints="displayHints" />
  </div>
</template>
