<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import ShortcutBar from '@/components/ShortcutBar.vue'
import { useKeyboardShortcuts, type ShortcutHint } from '@/composables/useKeyboardShortcuts'
import { useAppUpdate } from '@/composables/useAppUpdate'
import { useOnlineStatus } from '@/composables/useOnlineStatus'
import { ensureOfflineStorageReady, requestPersistentStorage } from '@/lib/offlineDb'
import { useAuthStore } from '@/stores/auth'
import { useMasterSyncStore } from '@/stores/masterSync'
import { useOutletStore } from '@/stores/outlet'
import { useSyncStore } from '@/stores/sync'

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
const masterSyncStore = useMasterSyncStore()
const syncStore = useSyncStore()
const { isOnline, clockSkewMinutes } = useOnlineStatus()
const { needRefresh, applyUpdate } = useAppUpdate()
const storageError = ref('')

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

const syncBadgeText = computed(() => {
  if (syncStore.unsyncedCount > 0) {
    return `${syncStore.unsyncedCount} transaksi belum tersinkron`
  }
  if (!isOnline.value) {
    return 'Offline'
  }
  return 'Online, semua tersinkron'
})

const syncBadgeClass = computed(() => {
  if (syncStore.failedCount > 0) {
    return 'bg-red-900/80 text-red-200 hover:bg-red-900'
  }
  if (syncStore.unsyncedCount > 0) {
    return 'bg-amber-900/80 text-amber-200 hover:bg-amber-900'
  }
  if (!isOnline.value) {
    return 'bg-red-900/80 text-red-200 hover:bg-red-900'
  }
  return 'bg-emerald-900/60 text-emerald-300 hover:bg-emerald-900/80'
})

const syncDotClass = computed(() => {
  if (syncStore.failedCount > 0 || !isOnline.value) return 'bg-red-400'
  if (syncStore.unsyncedCount > 0) return 'bg-amber-400'
  return 'bg-emerald-400'
})

function handleBeforeUnload(event: BeforeUnloadEvent) {
  if (syncStore.unsyncedCount > 0) {
    event.preventDefault()
    event.returnValue = ''
  }
}

onMounted(async () => {
  window.addEventListener('beforeunload', handleBeforeUnload)
  void requestPersistentStorage()
  const storageCheck = await ensureOfflineStorageReady()
  if (!storageCheck.ok) {
    storageError.value = storageCheck.error
  }

  if (!outletStore.loaded) {
    outletStore.fetchProfile()
  }
  masterSyncStore.startMasterSync()
  void syncStore.startWorker()
})

onUnmounted(() => {
  window.removeEventListener('beforeunload', handleBeforeUnload)
  masterSyncStore.stopMasterSync()
  syncStore.stopWorker()
})
</script>

<template>
  <div class="flex h-screen flex-col bg-slate-50 text-slate-900">
    <div
      v-if="storageError"
      role="alert"
      class="border-b border-red-800 bg-red-700 px-4 py-2 text-center text-xs font-bold text-white"
    >
      {{ storageError }}
    </div>

    <div
      v-if="isOnline && clockSkewMinutes !== null"
      role="alert"
      class="border-b border-amber-700 bg-amber-500 px-4 py-1.5 text-center text-xs font-bold text-slate-950"
    >
      Jam PC tidak tepat (selisih ~{{ clockSkewMinutes }} menit dengan server). Periksa jam Windows agar waktu transaksi offline akurat!
    </div>

    <div
      v-if="syncStore.failedCount > 0 || syncStore.stalePendingCount > 0"
      role="alert"
      class="flex flex-wrap items-center justify-center gap-3 border-b border-red-800 bg-red-600 px-4 py-1.5 text-xs font-semibold text-white"
    >
      <span>
        <template v-if="syncStore.failedCount > 0">
          Ada {{ syncStore.failedCount }} transaksi gagal sinkron.
        </template>
        <template v-if="syncStore.stalePendingCount > 0">
          Ada {{ syncStore.stalePendingCount }} transaksi pending lebih dari 24 jam.
        </template>
      </span>
      <button
        type="button"
        class="rounded bg-white px-2.5 py-0.5 text-[11px] font-bold text-red-700 hover:bg-red-50"
        @click="navigateTo('/antrean-sync')"
      >
        Buka Antrean Sync
      </button>
    </div>

    <div
      v-if="!isOnline"
      role="alert"
      class="border-b border-amber-700 bg-amber-600 px-4 py-1.5 text-center text-xs font-semibold text-white"
    >
      Koneksi internet terputus (Offline) — Mode kasir tetap aktif, transaksi disimpan lokal.
    </div>

    <header class="flex flex-wrap items-center justify-between gap-3 border-b border-[#0f5e52] bg-[#0a4c42] px-4 py-2.5 text-teal-50">
      <div class="flex items-center gap-3">
        <button
          v-if="!isOnMenuPage"
          type="button"
          class="inline-flex items-center gap-1.5 rounded-md border border-[#1a7a6b] bg-[#0f5e52] px-3 py-1.5 text-xs font-semibold text-white hover:bg-[#147d6d]"
          @click="goToMenu"
        >
          <span>← Menu Utama</span>
          <kbd class="rounded bg-[#073a32] px-1 py-0.5 font-mono text-[10px] text-teal-200">
            F10
          </kbd>
        </button>

        <div class="flex items-center gap-2.5">
          <img
            :src="outletStore.profile.logo_url || '/pouchy-logo.png'"
            alt="Pouchy POS"
            class="h-8 w-8 rounded-lg object-contain"
            :class="outletStore.profile.logo_url ? 'bg-white p-0.5 shadow-sm' : ''"
          />
          <div class="leading-tight">
            <h1 class="text-base font-bold tracking-tight text-white">
              {{ outletStore.profile.name || 'Pouchy POS' }}
            </h1>
            <p
              v-if="outletStore.profile.name && outletStore.profile.name !== 'Pouchy POS'"
              class="text-[10px] font-medium text-teal-200"
            >
              Pouchy POS
            </p>
          </div>
          <button
            type="button"
            title="Buka halaman Antrean Sync"
            class="inline-flex items-center gap-1.5 rounded-full px-2.5 py-0.5 text-[11px] font-medium transition-colors"
            :class="syncBadgeClass"
            @click="navigateTo('/antrean-sync')"
          >
            <span class="h-2 w-2 rounded-full" :class="syncDotClass" />
            <span>{{ syncBadgeText }}</span>
          </button>

          <button
            v-if="needRefresh"
            type="button"
            class="rounded-full bg-amber-400 px-2.5 py-0.5 text-[11px] font-bold text-slate-950 hover:bg-amber-300"
            @click="applyUpdate"
          >
            Versi baru tersedia
          </button>
        </div>
      </div>

      <div class="flex items-center gap-2">
        <span
          v-if="authStore.activeRole"
          class="rounded bg-[#147d6d] px-2 py-1 text-xs font-semibold text-teal-50"
        >
          {{
            authStore.activeRole.user_name
              ? `${authStore.activeRole.user_name} (${authStore.activeRole.name})`
              : authStore.activeRole.name
          }}
        </span>
        <span class="hidden text-xs text-teal-100 sm:inline">
          {{ authStore.user?.email }}
        </span>
        <button
          type="button"
          class="inline-flex items-center gap-1.5 rounded-md border border-[#1a7a6b] bg-[#0f5e52] px-2.5 py-1.5 text-xs font-medium text-white hover:bg-[#147d6d]"
          @click="handleSwitchRole"
        >
          <span>Ganti Role</span>
          <kbd
            v-if="isOnMenuPage"
            class="rounded bg-[#073a32] px-1 py-0.5 font-mono text-[10px] text-teal-200"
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
