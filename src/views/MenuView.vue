<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useDevice, type DisplayModePreference } from '@/composables/useDevice'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useAppUpdate } from '@/composables/useAppUpdate'
import { supabase } from '@/lib/supabase'
import { useAuthStore } from '@/stores/auth'
import { useSyncStore } from '@/stores/sync'
import { fetchAllPages } from '@/utils/supabasePagination'

type MenuGroup =
  | 'Transaction'
  | 'Master Data'
  | 'Logistik'
  | 'Accounting'
  | 'Report'
  | 'Setting'

interface MenuCard {
  to: string
  label: string
  description: string
  shortcutKey: string
  icon: string
  accent: string
  group: MenuGroup
}

const MENU_GROUPS: MenuGroup[] = [
  'Transaction',
  'Master Data',
  'Logistik',
  'Accounting',
  'Report',
  'Setting',
]

const ALL_MENUS: MenuCard[] = [
  // Transaction
  {
    to: '/',
    label: 'Kasir',
    description: 'Transaksi penjualan & cetak struk',
    shortcutKey: '1',
    icon: 'cashier',
    accent: 'bg-emerald-100 text-emerald-700',
    group: 'Transaction',
  },
  {
    to: '/riwayat',
    label: 'Riwayat',
    description: 'Cetak ulang & batalkan transaksi',
    shortcutKey: '9',
    icon: 'receipt',
    accent: 'bg-rose-100 text-rose-700',
    group: 'Transaction',
  },
  {
    to: '/antrean-sync',
    label: 'Antrean Sync',
    description: 'Status kirim transaksi offline ke server',
    shortcutKey: 'S',
    icon: 'refresh',
    accent: 'bg-amber-100 text-amber-700',
    group: 'Transaction',
  },
  // Master Data
  {
    to: '/kategori',
    label: 'Kategori',
    description: 'Kelola kategori produk',
    shortcutKey: '2',
    icon: 'tag',
    accent: 'bg-teal-100 text-teal-700',
    group: 'Master Data',
  },
  {
    to: '/produk',
    label: 'Produk',
    description: 'Master barang, harga & impor',
    shortcutKey: '3',
    icon: 'box',
    accent: 'bg-indigo-100 text-indigo-700',
    group: 'Master Data',
  },
  {
    to: '/satuan',
    label: 'Satuan',
    description: 'Master satuan & konversi',
    shortcutKey: '4',
    icon: 'scale',
    accent: 'bg-cyan-100 text-cyan-700',
    group: 'Master Data',
  },
  {
    to: '/supplier',
    label: 'Supplier',
    description: 'Data pemasok & tempo bayar',
    shortcutKey: '5',
    icon: 'truck',
    accent: 'bg-amber-100 text-amber-700',
    group: 'Master Data',
  },
  // Logistik
  {
    to: '/barang-masuk',
    label: 'Barang Masuk',
    description: 'Catat nota kulakan, diskon & PPN',
    shortcutKey: '6',
    icon: 'inbox',
    accent: 'bg-orange-100 text-orange-700',
    group: 'Logistik',
  },
  {
    to: '/stok',
    label: 'Stok',
    description: 'Stok awal, opname & kartu stok',
    shortcutKey: '7',
    icon: 'layers',
    accent: 'bg-teal-100 text-teal-700',
    group: 'Logistik',
  },
  {
    to: '/nilai-persediaan',
    label: 'Nilai Persediaan',
    description: 'Nilai stok rata-rata bergerak & konsistensi',
    shortcutKey: 'N',
    icon: 'chart',
    accent: 'bg-emerald-100 text-emerald-700',
    group: 'Logistik',
  },
  // Accounting
  {
    to: '/hutang',
    label: 'Hutang',
    description: 'Sisa hutang & jatuh tempo supplier',
    shortcutKey: 'H',
    icon: 'receipt',
    accent: 'bg-amber-100 text-amber-800',
    group: 'Accounting',
  },
  {
    to: '/bayar-hutang',
    label: 'Bayar Hutang',
    description: 'Alokasi & bayar hutang supplier',
    shortcutKey: 'B',
    icon: 'cashier',
    accent: 'bg-teal-100 text-teal-800',
    group: 'Accounting',
  },
  {
    to: '/riwayat-pembayaran',
    label: 'Riwayat Bayar',
    description: 'Bukti bayar & void pembayaran',
    shortcutKey: 'R',
    icon: 'layers',
    accent: 'bg-sky-100 text-sky-800',
    group: 'Accounting',
  },
  {
    to: '/coa',
    label: 'Daftar Akun (COA)',
    description: 'Master bagan akun akuntansi',
    shortcutKey: 'C',
    icon: 'layers',
    accent: 'bg-emerald-100 text-emerald-800',
    group: 'Accounting',
  },
  {
    to: '/pengaturan-akuntansi',
    label: 'Pengaturan Akuntansi',
    description: 'Tanggal mulai, pemetaan akun & periode',
    shortcutKey: 'A',
    icon: 'shield',
    accent: 'bg-teal-100 text-teal-800',
    group: 'Accounting',
  },
  {
    to: '/jurnal-umum',
    label: 'Jurnal Umum',
    description: 'Daftar jurnal & pembalikan jurnal',
    shortcutKey: 'J',
    icon: 'receipt',
    accent: 'bg-indigo-100 text-indigo-800',
    group: 'Accounting',
  },
  {
    to: '/jurnal-manual',
    label: 'Jurnal Manual',
    description: 'Input jurnal penyesuaian manual',
    shortcutKey: 'M',
    icon: 'inbox',
    accent: 'bg-amber-100 text-amber-800',
    group: 'Accounting',
  },
  {
    to: '/buku-besar',
    label: 'Buku Besar',
    description: 'Saldo awal, mutasi & export CSV',
    shortcutKey: 'L',
    icon: 'chart',
    accent: 'bg-emerald-100 text-emerald-800',
    group: 'Accounting',
  },
  {
    to: '/kas-bank',
    label: 'Kas & Bank',
    description: 'Kas masuk/keluar, transfer & buku kas',
    shortcutKey: 'K',
    icon: 'cashier',
    accent: 'bg-teal-100 text-teal-800',
    group: 'Accounting',
  },
  {
    to: '/saldo-awal',
    label: 'Saldo Awal',
    description: 'Saldo kas, persediaan, hutang & neraca awal',
    shortcutKey: 'A',
    icon: 'shield',
    accent: 'bg-emerald-100 text-emerald-800',
    group: 'Accounting',
  },
  {
    to: '/posting-ulang',
    label: 'Posting Ulang',
    description: 'Simulasi & posting ulang transaksi belum terjurnal',
    shortcutKey: 'U',
    icon: 'refresh',
    accent: 'bg-amber-100 text-amber-800',
    group: 'Accounting',
  },
  {
    to: '/pemeriksaan-akuntansi',
    label: 'Pemeriksaan Akuntansi',
    description: 'Audit saldo inventory, hutang, penjualan & jurnal',
    shortcutKey: 'Q',
    icon: 'shield',
    accent: 'bg-teal-100 text-teal-800',
    group: 'Accounting',
  },
  {
    to: '/laporan-keuangan',
    label: 'Laporan Keuangan',
    description: 'Neraca saldo, laba rugi, neraca & arus kas',
    shortcutKey: 'F',
    icon: 'chart',
    accent: 'bg-emerald-100 text-emerald-800',
    group: 'Accounting',
  },
  {
    to: '/tutup-buku',
    label: 'Tutup Buku',
    description: 'Tutup periode bulanan, tutup tahun & unduh paket',
    shortcutKey: 'T',
    icon: 'shield',
    accent: 'bg-slate-200 text-slate-800',
    group: 'Accounting',
  },
  // Report
  {
    to: '/laporan',
    label: 'Laporan',
    description: 'Omzet, laba kotor & backup CSV',
    shortcutKey: '8',
    icon: 'chart',
    accent: 'bg-violet-100 text-violet-700',
    group: 'Report',
  },
  // Setting
  {
    to: '/role-akses',
    label: 'Role & Akses',
    description: 'Atur PIN & hak akses menu',
    shortcutKey: '0',
    icon: 'shield',
    accent: 'bg-slate-200 text-slate-700',
    group: 'Setting',
  },
  {
    to: '/profil-outlet',
    label: 'Profil Outlet',
    description: 'Nama warung, alamat, telp & logo',
    shortcutKey: 'P',
    icon: 'store',
    accent: 'bg-emerald-100 text-emerald-700',
    group: 'Setting',
  },
  {
    to: '/pengaturan',
    label: 'Pengaturan',
    description: 'Tarif PPN default & modal barang',
    shortcutKey: 'G',
    icon: 'shield',
    accent: 'bg-teal-100 text-teal-800',
    group: 'Setting',
  },
  {
    to: '/versi',
    label: 'Versi & Update',
    description: 'Cek versi & muat ulang terbaru',
    shortcutKey: 'V',
    icon: 'refresh',
    accent: 'bg-sky-100 text-sky-700',
    group: 'Setting',
  },
]

const router = useRouter()
const authStore = useAuthStore()
const syncStore = useSyncStore()
const { isMobile, displayMode, setDisplayMode } = useDevice()
const { needRefresh } = useAppUpdate()

interface BeforeInstallPromptEvent extends Event {
  prompt: () => Promise<void>
  userChoice: Promise<{ outcome: 'accepted' | 'dismissed' }>
}
const deferredInstallPrompt = ref<BeforeInstallPromptEvent | null>(null)

function onBeforeInstallPrompt(e: Event) {
  e.preventDefault()
  deferredInstallPrompt.value = e as BeforeInstallPromptEvent
}

async function triggerAndroidInstall() {
  if (!deferredInstallPrompt.value) return
  await deferredInstallPrompt.value.prompt()
  await deferredInstallPrompt.value.userChoice
  deferredInstallPrompt.value = null
}

async function handleLogout() {
  await authStore.signOut()
  await router.replace('/login')
}

const mobileMenus = computed(() =>
  ALL_MENUS.filter((item) => item.to !== '/' && authStore.hasAccess(item.to))
)

const selectedIndex = ref(0)
const cardRefs = ref<HTMLButtonElement[]>([])
const todaySalesTotal = ref(0)
const todaySalesCount = ref(0)
const loadingTodaySales = ref(true)

function getMakassarToday(): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Makassar',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date())
}

function addDaysToYmd(ymd: string, days: number): string {
  const [y, m, d] = ymd.split('-').map(Number)
  const dt = new Date(Date.UTC(y, m - 1, d + days))
  return dt.toISOString().slice(0, 10)
}

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(value)
}

async function fetchTodaySales() {
  loadingTodaySales.value = true
  const today = getMakassarToday()
  const startIso = `${today}T00:00:00+08:00`
  const endIso = `${addDaysToYmd(today, 1)}T00:00:00+08:00`

  try {
    const rows = await fetchAllPages<{ total: number }>((from, to) =>
      supabase
        .from('sales')
        .select('total')
        .eq('status', 'completed')
        .gte('created_at', startIso)
        .lt('created_at', endIso)
        .range(from, to)
    )
    todaySalesCount.value = rows.length
    todaySalesTotal.value = rows.reduce((sum, r) => sum + Number(r.total), 0)
  } catch {
    todaySalesTotal.value = 0
    todaySalesCount.value = 0
  } finally {
    loadingTodaySales.value = false
  }
}

const activeGroup = ref<'Semua' | MenuGroup>('Semua')
const searchQuery = ref('')
const searchInput = ref<HTMLInputElement | null>(null)

const accessibleMenus = computed(() =>
  ALL_MENUS.filter((item) => authStore.hasAccess(item.to))
)

const availableGroups = computed(() =>
  MENU_GROUPS.filter((grp) => accessibleMenus.value.some((m) => m.group === grp))
)

const visibleMenus = computed(() => {
  const kw = searchQuery.value.trim().toLowerCase()
  return accessibleMenus.value.filter((item) => {
    if (activeGroup.value !== 'Semua' && item.group !== activeGroup.value) return false
    if (!kw) return true
    return (
      item.label.toLowerCase().includes(kw) ||
      item.description.toLowerCase().includes(kw) ||
      item.group.toLowerCase().includes(kw)
    )
  })
})

const groupedVisibleSections = computed(() => {
  const groups = activeGroup.value === 'Semua' ? availableGroups.value : [activeGroup.value]
  return groups
    .map((grp) => ({
      group: grp,
      items: visibleMenus.value
        .map((item, globalIdx) => ({ item, globalIdx }))
        .filter((entry) => entry.item.group === grp),
    }))
    .filter((sec) => sec.items.length > 0)
})

function selectGroup(group: 'Semua' | MenuGroup) {
  activeGroup.value = group
  selectedIndex.value = 0
}

function setCardRef(el: unknown, index: number) {
  if (el instanceof HTMLButtonElement) {
    cardRefs.value[index] = el
  }
}

function focusCard(index: number) {
  const count = visibleMenus.value.length
  if (count === 0) return
  const target = (index + count) % count
  selectedIndex.value = target
  cardRefs.value[target]?.focus()
}

function openMenu(to: string) {
  router.push(to)
}

async function handleSwitchRole() {
  authStore.setActiveRole(null)
  await router.replace('/pilih-role')
}

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Cari Menu',
      handler: () => {
        searchInput.value?.focus()
        searchInput.value?.select()
      },
    },
    {
      key: 'ArrowRight',
      label: 'Menu Berikutnya',
      handler: () => focusCard(selectedIndex.value + 1),
    },
    {
      key: 'ArrowLeft',
      label: 'Menu Sebelumnya',
      handler: () => focusCard(selectedIndex.value - 1),
    },
    {
      key: 'ArrowDown',
      label: 'Baris Bawah',
      allowInInput: true,
      handler: () => focusCard(selectedIndex.value + 1),
    },
    {
      key: 'ArrowUp',
      label: 'Baris Atas',
      allowInInput: true,
      handler: () => focusCard(selectedIndex.value - 1),
    },
    {
      key: 'Enter',
      label: 'Buka Menu',
      allowInInput: true,
      handler: () => {
        const chosen = visibleMenus.value[selectedIndex.value]
        if (chosen) openMenu(chosen.to)
      },
    },
    {
      key: 'Escape',
      label: 'Ganti Role',
      allowInInput: true,
      handler: () => {
        if (searchQuery.value.trim()) {
          searchQuery.value = ''
          selectedIndex.value = 0
          return
        }
        void handleSwitchRole()
      },
    },
  ],
  [
    {
      keys: 'F4',
      label: 'Cari Menu',
      action: () => {
        searchInput.value?.focus()
        searchInput.value?.select()
      },
    },
    { keys: '↑ ↓ ← →', label: 'Pilih Menu' },
    { keys: 'Enter', label: 'Buka Menu' },
    { keys: 'Esc', label: 'Reset / Ganti Role', action: () => handleSwitchRole() },
  ]
)

onMounted(() => {
  window.addEventListener('beforeinstallprompt', onBeforeInstallPrompt)
  if (!isMobile.value) {
    searchInput.value?.focus()
    fetchTodaySales()
  }
})

onUnmounted(() => {
  window.removeEventListener('beforeinstallprompt', onBeforeInstallPrompt)
})
</script>

<template>
  <!-- Tampilan Menu Mobile -->
  <section v-if="isMobile" class="space-y-4">
    <!-- Daftar Sisa Menu -->
    <div class="rounded-2xl border border-slate-200 bg-white p-3 shadow-sm">
      <h2 class="mb-2 px-1 text-xs font-bold uppercase tracking-wide text-slate-500">
        Daftar Menu
      </h2>
      <div class="divide-y divide-slate-100">
        <button
          v-for="item in mobileMenus"
          :key="item.to"
          type="button"
          class="flex min-h-[48px] w-full items-center justify-between gap-3 px-2 py-2.5 text-left active:bg-slate-50"
          @click="openMenu(item.to)"
        >
          <div class="min-w-0">
            <div class="text-sm font-semibold text-slate-900">{{ item.label }}</div>
            <div class="truncate text-xs text-slate-500">{{ item.description }}</div>
          </div>
          <svg class="h-4 w-4 shrink-0 text-slate-400" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
            <path stroke-linecap="round" stroke-linejoin="round" d="M9 5l7 7-7 7" />
          </svg>
        </button>
      </div>
    </div>

    <!-- Pengaturan Tampilan -->
    <div class="rounded-2xl border border-slate-200 bg-white p-4 shadow-sm space-y-2.5">
      <h3 class="text-xs font-bold uppercase tracking-wide text-slate-500">Mode Tampilan</h3>
      <div class="grid grid-cols-3 gap-2">
        <button
          v-for="opt in [
            { value: 'auto', label: 'Otomatis' },
            { value: 'mobile', label: 'Tampilan HP' },
            { value: 'desktop', label: 'Desktop' },
          ]"
          :key="opt.value"
          type="button"
          class="min-h-[44px] rounded-xl border px-2 text-xs font-semibold"
          :class="
            displayMode === opt.value
              ? 'border-teal-700 bg-teal-700 text-white'
              : 'border-slate-300 bg-white text-slate-700'
          "
          @click="setDisplayMode(opt.value as DisplayModePreference)"
        >
          {{ opt.label }}
        </button>
      </div>
    </div>

    <!-- Pasang Aplikasi PWA -->
    <div class="rounded-2xl border border-teal-200 bg-teal-50 p-4 space-y-2">
      <h3 class="text-xs font-bold uppercase tracking-wide text-teal-900">
        Pasang Aplikasi di HP
      </h3>
      <button
        v-if="deferredInstallPrompt"
        type="button"
        class="min-h-[44px] w-full rounded-xl bg-teal-700 px-4 py-2 text-sm font-semibold text-white active:bg-teal-800"
        @click="triggerAndroidInstall"
      >
        Pasang Pouchy POS (Android)
      </button>
      <p class="text-xs text-teal-900 leading-relaxed">
        <strong>Untuk iPhone (Safari):</strong> Ketuk ikon <strong>Bagikan (Share)</strong> di bagian bawah layar Safari, lalu pilih <strong>"Tambahkan ke Layar Utama"</strong> (Add to Home Screen).
      </p>
    </div>

    <!-- Ganti Role & Logout -->
    <div class="grid grid-cols-2 gap-2.5">
      <button
        type="button"
        class="min-h-[44px] rounded-xl border border-slate-300 bg-white px-4 py-2.5 text-sm font-semibold text-slate-700 active:bg-slate-100"
        @click="handleSwitchRole"
      >
        Ganti Role
      </button>
      <button
        type="button"
        class="min-h-[44px] rounded-xl bg-red-600 px-4 py-2.5 text-sm font-semibold text-white active:bg-red-700"
        @click="handleLogout"
      >
        Keluar
      </button>
    </div>
  </section>

  <!-- Tampilan Menu Desktop -->
  <section v-else class="mx-auto max-w-5xl space-y-5">
    <div class="flex flex-wrap items-center justify-between gap-4">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Menu Utama</h2>
        <p class="text-xs text-slate-600">
          Pilih menu di bawah untuk mulai bekerja. Tekan
          <kbd class="rounded border border-slate-300 bg-white px-1.5 py-0.5 font-mono text-[11px]">
            F10
          </kbd>
          atau
          <kbd class="rounded border border-slate-300 bg-white px-1.5 py-0.5 font-mono text-[11px]">
            Alt+M
          </kbd>
          dari halaman mana saja untuk kembali ke sini.
        </p>
      </div>

      <div class="rounded-lg border border-emerald-200 bg-emerald-50 px-4 py-2.5 text-right shadow-sm">
        <div class="text-[11px] font-medium text-emerald-800">
          Penjualan Hari Ini ({{ getMakassarToday() }})
        </div>
        <div class="text-lg font-extrabold text-emerald-700">
          {{ loadingTodaySales ? 'Memuat...' : formatCurrency(todaySalesTotal) }}
        </div>
        <div v-if="!loadingTodaySales" class="text-[11px] text-emerald-700">
          {{ todaySalesCount }} transaksi selesai
        </div>
      </div>
    </div>

    <!-- Search & Filter Kelompok Menu -->
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="flex flex-wrap items-center gap-1.5">
        <button
          type="button"
          class="rounded-full border px-3 py-1 text-xs font-semibold transition-colors"
          :class="
            activeGroup === 'Semua'
              ? 'border-teal-700 bg-teal-700 text-white'
              : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-100'
          "
          @click="selectGroup('Semua')"
        >
          Semua
        </button>
        <button
          v-for="grp in availableGroups"
          :key="grp"
          type="button"
          class="rounded-full border px-3 py-1 text-xs font-semibold transition-colors"
          :class="
            activeGroup === grp
              ? 'border-teal-700 bg-teal-700 text-white'
              : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-100'
          "
          @click="selectGroup(grp)"
        >
          {{ grp }}
        </button>
      </div>

      <div class="w-full sm:w-64">
        <label for="cari-menu-utama" class="sr-only">Cari Menu</label>
        <input
          id="cari-menu-utama"
          ref="searchInput"
          v-model="searchQuery"
          type="text"
          placeholder="Cari menu... (F4)"
          class="w-full rounded-lg border border-slate-300 bg-white px-3 py-1.5 text-sm text-slate-900 shadow-sm"
          @input="selectedIndex = 0"
        />
      </div>
    </div>

    <div
      v-if="groupedVisibleSections.length === 0"
      class="rounded-lg border border-slate-200 bg-white p-8 text-center text-sm text-slate-500 shadow-sm"
    >
      Tidak ada menu yang cocok dengan "{{ searchQuery }}".
    </div>

    <!-- Daftar Menu Per Kelompok -->
    <div class="space-y-5">
      <div
        v-for="section in groupedVisibleSections"
        :key="section.group"
        class="space-y-2.5"
      >
        <div class="flex items-center gap-2 border-b border-slate-200 pb-1">
          <h3 class="text-xs font-bold uppercase tracking-wider text-teal-800">
            {{ section.group }}
          </h3>
          <span class="rounded-full bg-slate-200 px-2 py-0.5 text-[10px] font-semibold text-slate-700">
            {{ section.items.length }}
          </span>
        </div>

        <div class="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <button
            v-for="{ item, globalIdx: idx } in section.items"
            :key="item.to"
            :ref="(el) => setCardRef(el, idx)"
            type="button"
            class="group flex items-center gap-3 rounded-xl border bg-white p-3.5 text-left shadow-sm transition-colors hover:border-teal-400 hover:bg-teal-50/40"
            :class="
              idx === selectedIndex
                ? 'border-teal-600 ring-2 ring-teal-500/30'
                : 'border-slate-200'
            "
            @focus="selectedIndex = idx"
            @click="openMenu(item.to)"
          >
            <div
              class="flex h-10 w-10 shrink-0 items-center justify-center rounded-lg"
              :class="item.accent"
            >
            <!-- Cashier -->
            <svg
              v-if="item.icon === 'cashier'"
              class="h-6 w-6"
              fill="none"
              viewBox="0 0 24 24"
              stroke="currentColor"
              stroke-width="2"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M3 3h2l.4 2M7 13h10l4-8H5.4M7 13L5.4 5M7 13l-2.293 2.293c-.63.63-.184 1.707.707 1.707H17m0 0a2 2 0 100 4 2 2 0 000-4zm-8 2a2 2 0 11-4 0 2 2 0 014 0z"
              />
            </svg>
            <!-- Tag / Kategori -->
            <svg
              v-else-if="item.icon === 'tag'"
              class="h-6 w-6"
              fill="none"
              viewBox="0 0 24 24"
              stroke="currentColor"
              stroke-width="2"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M7 7h.01M7 3h5c.512 0 1.024.195 1.414.586l7 7a2 2 0 010 2.828l-7 7a2 2 0 01-2.828 0l-7-7A1.994 1.994 0 013 12V7a4 4 0 014-4z"
              />
            </svg>
            <!-- Box / Produk -->
            <svg
              v-else-if="item.icon === 'box'"
              class="h-6 w-6"
              fill="none"
              viewBox="0 0 24 24"
              stroke="currentColor"
              stroke-width="2"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M20 7l-8-4-8 4m16 0l-8 4m8-4v10l-8 4m0-10L4 7m8 4v10M4 7v10l8 4"
              />
            </svg>
            <!-- Scale / Satuan -->
            <svg
              v-else-if="item.icon === 'scale'"
              class="h-6 w-6"
              fill="none"
              viewBox="0 0 24 24"
              stroke="currentColor"
              stroke-width="2"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M3 6l3 1m0 0l-3 9a5.002 5.002 0 006.001 0M6 7l3 9M6 7l6-2m6 2l3-1m-3 1l-3 9a5.002 5.002 0 006.001 0M18 7l3 9m-3-9l-6-2m0-2v2m0 16V5m0 16H9m3 0h3"
              />
            </svg>
            <!-- Truck / Supplier -->
            <svg
              v-else-if="item.icon === 'truck'"
              class="h-6 w-6"
              fill="none"
              viewBox="0 0 24 24"
              stroke="currentColor"
              stroke-width="2"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M9 17a2 2 0 11-4 0 2 2 0 014 0zM19 17a2 2 0 11-4 0 2 2 0 014 0z"
              />
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M13 16V6a1 1 0 00-1-1H4a1 1 0 00-1 1v10a1 1 0 001 1h1m8-1a1 1 0 01-1 1H9m4-1V8a1 1 0 011-1h2.586a1 1 0 01.707.293l3.414 3.414a1 1 0 01.293.707V16a1 1 0 01-1 1h-1m-6-1a1 1 0 001 1h1M5 17a2 2 0 104 0m-4 0a2 2 0 114 0m6 0a2 2 0 104 0m-4 0a2 2 0 114 0"
              />
            </svg>
            <!-- Inbox / Barang Masuk -->
            <svg
              v-else-if="item.icon === 'inbox'"
              class="h-6 w-6"
              fill="none"
              viewBox="0 0 24 24"
              stroke="currentColor"
              stroke-width="2"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M20 13V6a2 2 0 00-2-2H6a2 2 0 00-2 2v7m16 0v5a2 2 0 01-2 2H6a2 2 0 01-2-2v-5m16 0h-2.586a1 1 0 00-.707.293l-2.414 2.414a1 1 0 01-.707.293h-3.172a1 1 0 01-.707-.293l-2.414-2.414A1 1 0 006.586 13H4"
              />
            </svg>
            <!-- Layers / Stok -->
            <svg
              v-else-if="item.icon === 'layers'"
              class="h-6 w-6"
              fill="none"
              viewBox="0 0 24 24"
              stroke="currentColor"
              stroke-width="2"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M19 11H5m14 0a2 2 0 012 2v6a2 2 0 01-2 2H5a2 2 0 01-2-2v-6a2 2 0 012-2m14 0V9a2 2 0 00-2-2M5 11V9a2 2 0 012-2m0 0V5a2 2 0 012-2h6a2 2 0 012 2v2M7 7h10"
              />
            </svg>
            <!-- Chart / Laporan -->
            <svg
              v-else-if="item.icon === 'chart'"
              class="h-6 w-6"
              fill="none"
              viewBox="0 0 24 24"
              stroke="currentColor"
              stroke-width="2"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M9 19v-6a2 2 0 00-2-2H5a2 2 0 00-2 2v6a2 2 0 002 2h2a2 2 0 002-2zm0 0V9a2 2 0 012-2h2a2 2 0 012 2v10m-6 0a2 2 0 002 2h2a2 2 0 002-2m0 0V5a2 2 0 012-2h2a2 2 0 012 2v14a2 2 0 01-2 2h-2a2 2 0 01-2-2z"
              />
            </svg>
            <!-- Receipt / Riwayat -->
            <svg
              v-else-if="item.icon === 'receipt'"
              class="h-6 w-6"
              fill="none"
              viewBox="0 0 24 24"
              stroke="currentColor"
              stroke-width="2"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2m-3 7h3m-3 4h3m-6-4h.01M9 16h.01"
              />
            </svg>
            <!-- Shield / Role & Akses -->
            <svg
              v-else-if="item.icon === 'shield'"
              class="h-6 w-6"
              fill="none"
              viewBox="0 0 24 24"
              stroke="currentColor"
              stroke-width="2"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M9 12l2 2 4-4m5.618-4.016A11.955 11.955 0 0112 2.944a11.955 11.955 0 01-8.618 3.04A12.02 12.02 0 003 9c0 5.591 3.824 10.29 9 11.622 5.176-1.332 9-6.03 9-11.622 0-1.042-.133-2.052-.382-3.016z"
              />
            </svg>
            <!-- Store / Profil Outlet -->
            <svg
              v-else-if="item.icon === 'store'"
              class="h-6 w-6"
              fill="none"
              viewBox="0 0 24 24"
              stroke="currentColor"
              stroke-width="2"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M3 9l1-5h16l1 5M4 9h16v11a1 1 0 01-1 1H5a1 1 0 01-1-1V9zm5 11v-6h6v6"
              />
            </svg>
            <!-- Refresh / Versi & Update -->
            <svg
              v-else
              class="h-6 w-6"
              fill="none"
              viewBox="0 0 24 24"
              stroke="currentColor"
              stroke-width="2"
            >
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15"
              />
            </svg>
          </div>

          <div class="min-w-0 flex-1">
            <div class="flex items-center justify-between gap-1.5">
              <div class="truncate text-sm font-bold text-slate-900">{{ item.label }}</div>
              <div class="flex shrink-0 items-center gap-1">
                <span
                  v-if="item.to === '/versi' && needRefresh"
                  class="rounded-full bg-amber-500 px-1.5 py-0.5 text-[9px] font-bold text-white"
                >
                  Update
                </span>
                <span
                  v-if="item.to === '/antrean-sync' && syncStore.unsyncedCount > 0"
                  class="rounded-full bg-amber-500 px-1.5 py-0.5 text-[9px] font-bold text-white"
                >
                  {{ syncStore.unsyncedCount }}
                </span>
              </div>
            </div>
            <div class="mt-0.5 truncate text-[11px] text-slate-500">{{ item.description }}</div>
          </div>
          </button>
        </div>
      </div>
    </div>
  </section>
</template>

