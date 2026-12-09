<script setup lang="ts">
import { computed, nextTick, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import ShortcutBar from '@/components/ShortcutBar.vue'
import { useKeyboardShortcuts, type ShortcutHint } from '@/composables/useKeyboardShortcuts'
import { useOnlineStatus } from '@/composables/useOnlineStatus'
import { useAuthStore } from '@/stores/auth'

interface MenuItem {
  to: string
  label: string
  shortcutKey: string
}

const menuItems: MenuItem[] = [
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
const { isOnline } = useOnlineStatus()

const visibleMenuItems = computed(() =>
  menuItems.filter((item) => authStore.hasAccess(item.to))
)

const menuRefs = ref<HTMLAnchorElement[]>([])
const mainRef = ref<HTMLElement | null>(null)

function setMenuRef(el: unknown, index: number) {
  if (!el) return
  const candidate = (el as { $el?: HTMLAnchorElement }).$el ?? (el as HTMLAnchorElement)
  if (candidate) {
    menuRefs.value[index] = candidate
  }
}

const defaultHints: ShortcutHint[] = [
  { keys: 'Alt+M', label: 'Menu' },
  { keys: '↑ / ↓', label: 'Pilih Menu / Baris' },
  { keys: 'Enter', label: 'Buka / Simpan' },
  { keys: 'F2', label: 'Tambah' },
  { keys: 'F4', label: 'Cari' },
  { keys: 'Del', label: 'Hapus' },
  { keys: 'Esc', label: 'Batal / Tutup' },
]

function focusMenuAt(index: number) {
  const count = menuRefs.value.length
  if (count === 0) return
  const targetIndex = (index + count) % count
  menuRefs.value[targetIndex]?.focus()
}

function focusActiveMenu() {
  const activeIndex = visibleMenuItems.value.findIndex((item) => item.to === route.path)
  focusMenuAt(activeIndex >= 0 ? activeIndex : 0)
}

async function navigateTo(to: string) {
  if (!authStore.hasAccess(to)) return
  await router.push(to)
  await nextTick()
  mainRef.value?.focus()
}

async function handleSwitchRole() {
  authStore.setActiveRole(null)
  await router.replace('/pilih-role')
}

async function handleLogout() {
  await authStore.signOut()
  await router.replace('/login')
}

function handleMenuKeyDown(event: KeyboardEvent, index: number, to: string) {
  if (event.key === 'ArrowDown') {
    event.preventDefault()
    focusMenuAt(index + 1)
  } else if (event.key === 'ArrowUp') {
    event.preventDefault()
    focusMenuAt(index - 1)
  } else if (event.key === 'Enter') {
    event.preventDefault()
    navigateTo(to)
  }
}

const { activeHints } = useKeyboardShortcuts(
  [
    {
      key: 'm',
      alt: true,
      label: 'Fokus Menu',
      handler: () => focusActiveMenu(),
    },
    ...menuItems.map((item) => ({
      key: item.shortcutKey,
      alt: true,
      label: `Buka ${item.label}`,
      handler: () => navigateTo(item.to),
    })),
  ],
  defaultHints
)

const displayHints = computed(() =>
  activeHints.value.length > 0 ? activeHints.value : defaultHints
)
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

    <div class="flex min-h-0 flex-1">
      <aside
        aria-label="Menu utama"
        class="flex w-56 shrink-0 flex-col border-r border-slate-200 bg-slate-800 text-slate-100"
      >
        <div class="flex items-center justify-between border-b border-slate-700 px-4 py-3">
          <div>
            <h1 class="text-base font-bold tracking-tight text-white">Kasir Warung</h1>
            <p class="text-[11px] text-slate-400">Alt+M untuk ke menu</p>
          </div>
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

        <nav class="flex-1 space-y-1 overflow-y-auto p-2">
          <router-link
            v-for="(item, index) in visibleMenuItems"
            :key="item.to"
            :ref="(el) => setMenuRef(el, index)"
            :to="item.to"
            class="flex items-center justify-between rounded-md px-3 py-2 text-sm font-medium transition-colors"
            :class="
              route.path === item.to
                ? 'bg-blue-600 text-white'
                : 'text-slate-200 hover:bg-slate-700'
            "
            @keydown="(e: KeyboardEvent) => handleMenuKeyDown(e, index, item.to)"
          >
            <span>{{ item.label }}</span>
            <kbd class="rounded bg-slate-900/60 px-1.5 py-0.5 font-mono text-[10px] text-slate-300">
              Alt+{{ item.shortcutKey }}
            </kbd>
          </router-link>
        </nav>

        <div class="border-t border-slate-700 p-3">
          <div class="flex items-center justify-between gap-2">
            <p class="truncate text-xs text-slate-300" :title="authStore.user?.email ?? ''">
              {{ authStore.user?.email ?? 'Kasir' }}
            </p>
            <span
              v-if="authStore.activeRole"
              class="shrink-0 rounded bg-blue-900/70 px-1.5 py-0.5 text-[10px] font-semibold text-blue-200"
            >
              {{ authStore.activeRole.name }}
            </span>
          </div>
          <div class="mt-2 flex gap-1.5">
            <button
              type="button"
              class="flex-1 rounded-md border border-slate-600 bg-slate-700 px-2.5 py-1.5 text-center text-xs font-medium text-slate-100 hover:bg-slate-600"
              @click="handleSwitchRole"
            >
              Ganti Role
            </button>
            <button
              type="button"
              :disabled="authStore.loading"
              class="flex-1 rounded-md border border-slate-600 bg-slate-700 px-2.5 py-1.5 text-center text-xs font-medium text-slate-100 hover:bg-slate-600 disabled:opacity-60"
              @click="handleLogout"
            >
              Keluar
            </button>
          </div>
        </div>
      </aside>

      <main
        ref="mainRef"
        tabindex="-1"
        class="min-w-0 flex-1 overflow-y-auto p-6 focus:outline-none"
      >
        <slot />
      </main>
    </div>

    <ShortcutBar :hints="displayHints" />
  </div>
</template>
