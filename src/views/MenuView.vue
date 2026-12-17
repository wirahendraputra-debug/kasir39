<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useDevice, type DisplayModePreference } from '@/composables/useDevice'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useAppUpdate } from '@/composables/useAppUpdate'
import { supabase } from '@/lib/supabase'
import { useToast } from '@/composables/useToast'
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
    label: 'Kasir Retail',
    description: 'Transaksi barcode & cetak struk',
    shortcutKey: '1',
    icon: 'cashier',
    accent: 'bg-emerald-100 text-emerald-700',
    group: 'Transaction',
  },
  {
    to: '/kasir-cepat',
    label: 'Kasir Cepat',
    description: 'Transaksi cepat tanpa scanner (sentuh/mouse)',
    shortcutKey: '2',
    icon: 'cashier',
    accent: 'bg-teal-100 text-teal-700',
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
    label: 'Produk Retail (Stok)',
    description: 'Master barang dagang dengan stok',
    shortcutKey: '3',
    icon: 'box',
    accent: 'bg-indigo-100 text-indigo-700',
    group: 'Master Data',
  },
  {
    to: '/produk-service',
    label: 'Produk Service (Jasa)',
    description: 'Master layanan & jasa tanpa stok',
    shortcutKey: 'J',
    icon: 'box',
    accent: 'bg-sky-100 text-sky-700',
    group: 'Master Data',
  },
  {
    to: '/produk-normal',
    label: 'Produk Normal (Tanpa Stok)',
    description: 'Menu / produk tanpa kartu stok',
    shortcutKey: 'N',
    icon: 'box',
    accent: 'bg-emerald-100 text-emerald-700',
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
  {
    to: '/pelanggan',
    label: 'Pelanggan & Member',
    description: 'Data pelanggan, member & poin belanja',
    shortcutKey: '',
    icon: 'shield',
    accent: 'bg-teal-100 text-teal-700',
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
    to: '/metode-pembayaran',
    label: 'Metode Pembayaran',
    description: 'Kelola metode bayar kasir & mapping COA',
    shortcutKey: '',
    icon: 'cashier',
    accent: 'bg-emerald-100 text-emerald-700',
    group: 'Setting',
  },
  {
    to: '/pengaturan-printer',
    label: 'Pengaturan Printer',
    description: 'Printer struk Windows, lebar kertas & test print',
    shortcutKey: 'R',
    icon: 'receipt',
    accent: 'bg-slate-200 text-slate-700',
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
const { showToast } = useToast()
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

interface TopProductItem {
  productId: string
  name: string
  unit: string
  qty: number
  revenue: number
}

interface DuePayableItem {
  purchaseId: string
  supplierName: string
  invoiceNo: string
  dueDate: string
  outstanding: number
  status: string
}

const selectedIndex = ref(0)
const cardRefs = ref<HTMLButtonElement[]>([])
const todaySalesTotal = ref(0)
const todaySalesCount = ref(0)
const weekSalesTotal = ref(0)
const weekSalesCount = ref(0)
const monthSalesTotal = ref(0)
const monthSalesCount = ref(0)
const topProducts = ref<TopProductItem[]>([])
const duePayables = ref<DuePayableItem[]>([])
const loadingDashboard = ref(true)
const loadingPayables = ref(false)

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

function getMondayOfWeek(ymd: string): string {
  const [y, m, d] = ymd.split('-').map(Number)
  const dt = new Date(Date.UTC(y, m - 1, d))
  const day = dt.getUTCDay()
  const diffToMonday = (day + 6) % 7
  return addDaysToYmd(ymd, -diffToMonday)
}

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(value)
}

function formatShortDate(ymd: string): string {
  if (!ymd) return '-'
  const [y, m, d] = ymd.split('-')
  return `${d}/${m}/${y}`
}

async function fetchDashboardData() {
  loadingDashboard.value = true
  const today = getMakassarToday()
  const weekStart = getMondayOfWeek(today)
  const monthStart = `${today.slice(0, 7)}-01`
  const earliestDate = weekStart < monthStart ? weekStart : monthStart

  const todayStartMs = Date.parse(`${today}T00:00:00+08:00`)
  const weekStartMs = Date.parse(`${weekStart}T00:00:00+08:00`)
  const monthStartMs = Date.parse(`${monthStart}T00:00:00+08:00`)

  const startIso = `${earliestDate}T00:00:00+08:00`
  const endIso = `${addDaysToYmd(today, 1)}T00:00:00+08:00`

  try {
    const rows = await fetchAllPages<Record<string, unknown>>((from, to) =>
      supabase
        .from('sales')
        .select('total, created_at, sale_items(product_id, qty, price, products(name, unit))')
        .eq('status', 'completed')
        .gte('created_at', startIso)
        .lt('created_at', endIso)
        .range(from, to)
    )

    let tTotal = 0
    let tCount = 0
    let wTotal = 0
    let wCount = 0
    let mTotal = 0
    let mCount = 0
    const productMap = new Map<string, TopProductItem>()

    for (const r of rows) {
      const total = Number(r.total ?? 0)
      const createdMs = Date.parse(String(r.created_at ?? ''))
      if (Number.isNaN(createdMs)) continue

      if (createdMs >= todayStartMs) {
        tTotal += total
        tCount += 1
      }
      if (createdMs >= weekStartMs) {
        wTotal += total
        wCount += 1
      }
      if (createdMs >= monthStartMs) {
        mTotal += total
        mCount += 1

        const rawItems = Array.isArray(r.sale_items) ? r.sale_items : []
        for (const rawItem of rawItems) {
          const it = rawItem as Record<string, unknown>
          const productId = String(it.product_id ?? '')
          if (!productId) continue
          const qty = Number(it.qty ?? 0)
          const price = Number(it.price ?? 0)
          const prodObj = Array.isArray(it.products)
            ? (it.products[0] as { name?: string; unit?: string } | undefined)
            : (it.products as { name?: string; unit?: string } | null)

          const existing = productMap.get(productId)
          if (existing) {
            existing.qty += qty
            existing.revenue += qty * price
          } else {
            productMap.set(productId, {
              productId,
              name: prodObj?.name ?? 'Produk',
              unit: prodObj?.unit ?? 'pcs',
              qty,
              revenue: qty * price,
            })
          }
        }
      }
    }

    todaySalesTotal.value = tTotal
    todaySalesCount.value = tCount
    weekSalesTotal.value = wTotal
    weekSalesCount.value = wCount
    monthSalesTotal.value = mTotal
    monthSalesCount.value = mCount
    topProducts.value = Array.from(productMap.values())
      .sort((a, b) => b.qty - a.qty)
      .slice(0, 10)
  } catch {
    todaySalesTotal.value = 0
    todaySalesCount.value = 0
    weekSalesTotal.value = 0
    weekSalesCount.value = 0
    monthSalesTotal.value = 0
    monthSalesCount.value = 0
    topProducts.value = []
    if (typeof navigator === 'undefined' || navigator.onLine) {
      showToast('Gagal memuat ringkasan penjualan dashboard.', 'error')
    }
  } finally {
    loadingDashboard.value = false
  }

  if (authStore.hasAccess('/hutang')) {
    loadingPayables.value = true
    try {
      const { data, error } = await supabase
        .from('purchase_balances')
        .select('purchase_id, supplier_name, due_date, supplier_invoice_no, outstanding, status')
        .gt('outstanding', 0)
        .order('due_date', { ascending: true })
        .limit(10)

      if (error) throw error

      duePayables.value = (data ?? []).map((row) => ({
        purchaseId: String(row.purchase_id),
        supplierName: String(row.supplier_name ?? 'Tanpa Supplier'),
        invoiceNo: String(row.supplier_invoice_no ?? ''),
        dueDate: String(row.due_date ?? ''),
        outstanding: Number(row.outstanding ?? 0),
        status: String(row.status ?? 'belum_bayar'),
      }))
    } catch {
      duePayables.value = []
    } finally {
      loadingPayables.value = false
    }
  }
}

type SidebarTab = 'Dashboard' | MenuGroup
const MENU_ACTIVE_GROUP_KEY = 'menu_active_group_v1'

function loadSavedActiveGroup(): SidebarTab {
  try {
    const saved = sessionStorage.getItem(MENU_ACTIVE_GROUP_KEY)
    if (saved === 'Dashboard' || MENU_GROUPS.includes(saved as MenuGroup)) {
      return saved as SidebarTab
    }
  } catch {
    // Abaikan jika sessionStorage tidak tersedia
  }
  return 'Dashboard'
}

const activeGroup = ref<SidebarTab>(loadSavedActiveGroup())
const searchQuery = ref('')
const searchInput = ref<HTMLInputElement | null>(null)

const accessibleMenus = computed(() =>
  ALL_MENUS.filter((item) => {
    if (item.to === '/pengaturan-printer' && !__IS_TAURI__) return false
    return authStore.hasAccess(item.to)
  })
)

const availableGroups = computed(() =>
  MENU_GROUPS.filter((grp) => accessibleMenus.value.some((m) => m.group === grp))
)

const isDashboardView = computed(
  () => activeGroup.value === 'Dashboard' && searchQuery.value.trim() === ''
)

const visibleMenus = computed(() => {
  const kw = searchQuery.value.trim().toLowerCase()
  return accessibleMenus.value.filter((item) => {
    if (activeGroup.value !== 'Dashboard' && item.group !== activeGroup.value) return false
    if (!kw) return true
    return (
      item.label.toLowerCase().includes(kw) ||
      item.description.toLowerCase().includes(kw) ||
      item.group.toLowerCase().includes(kw)
    )
  })
})

const groupedVisibleSections = computed(() => {
  const groups = activeGroup.value === 'Dashboard' ? availableGroups.value : [activeGroup.value]
  return groups
    .map((grp) => ({
      group: grp,
      items: visibleMenus.value
        .map((item, globalIdx) => ({ item, globalIdx }))
        .filter((entry) => entry.item.group === grp),
    }))
    .filter((sec) => sec.items.length > 0)
})

function selectGroup(group: SidebarTab) {
  activeGroup.value = group
  selectedIndex.value = 0
  try {
    sessionStorage.setItem(MENU_ACTIVE_GROUP_KEY, group)
  } catch {
    // Abaikan jika sessionStorage tidak tersedia
  }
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
        if (isDashboardView.value) return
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
    fetchDashboardData()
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
  <section v-else class="mx-auto max-w-6xl space-y-4">
    <!-- Toolbar Atas: Judul, Pencarian & Ringkasan Hari Ini -->
    <div
      class="flex flex-wrap items-center justify-between gap-4 rounded-xl border border-slate-200 bg-white px-5 py-3.5 shadow-sm"
    >
      <div class="min-w-0">
        <h2 class="text-base font-bold tracking-tight text-slate-900">Menu Utama</h2>
        <p class="mt-0.5 text-xs text-slate-500">
          Pilih modul untuk mulai bekerja · Pintasan
          <kbd class="rounded border border-slate-200 bg-slate-50 px-1.5 py-0.5 font-mono text-[10px] text-slate-700">
            F10
          </kbd>
          /
          <kbd class="rounded border border-slate-200 bg-slate-50 px-1.5 py-0.5 font-mono text-[10px] text-slate-700">
            Alt+M
          </kbd>
        </p>
      </div>

      <div class="flex flex-wrap items-center gap-3">
        <!-- Ringkasan Penjualan Hari Ini -->
        <div class="flex items-center gap-3 rounded-lg border border-slate-200 bg-slate-50/80 px-3.5 py-2">
          <div class="flex h-8 w-8 shrink-0 items-center justify-center rounded-md bg-emerald-100 text-emerald-700">
            <svg class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                d="M12 8c-1.657 0-3 .895-3 2s1.343 2 3 2 3 .895 3 2-1.343 2-3 2m0-8c1.11 0 2.08.402 2.599 1M12 8V7m0 1v8m0 0v1m0-1c-1.11 0-2.08-.402-2.599-1M21 12a9 9 0 11-18 0 9 9 0 0118 0z"
              />
            </svg>
          </div>
          <div class="leading-tight">
            <div class="text-[10px] font-medium uppercase tracking-wide text-slate-500">
              Penjualan Hari Ini ({{ getMakassarToday() }})
            </div>
            <div class="mt-0.5 flex items-baseline gap-2">
              <span class="text-sm font-bold text-slate-900">
                {{ loadingDashboard ? 'Memuat...' : formatCurrency(todaySalesTotal) }}
              </span>
              <span v-if="!loadingDashboard" class="text-[11px] text-slate-500">
                · {{ todaySalesCount }} transaksi
              </span>
            </div>
          </div>
        </div>

        <!-- Input Cari Menu -->
        <div class="relative w-full sm:w-64">
          <label for="cari-menu-utama" class="sr-only">Cari Menu</label>
          <svg
            class="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400"
            fill="none"
            viewBox="0 0 24 24"
            stroke="currentColor"
            stroke-width="2"
          >
            <path
              stroke-linecap="round"
              stroke-linejoin="round"
              d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z"
            />
          </svg>
          <input
            id="cari-menu-utama"
            ref="searchInput"
            v-model="searchQuery"
            type="text"
            placeholder="Cari menu... (F4)"
            class="w-full rounded-lg border border-slate-300 bg-white py-2 pl-9 pr-3 text-sm text-slate-900 placeholder:text-slate-400 focus:border-teal-600 focus:outline-none focus:ring-2 focus:ring-teal-500/20"
            @input="selectedIndex = 0"
          />
        </div>
      </div>
    </div>

    <!-- Panel Utama Desktop: Sidebar Kategori + Daftar Modul -->
    <div class="flex flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-sm md:flex-row">
      <!-- Sidebar Kategori Kiri -->
      <aside class="w-full shrink-0 border-b border-slate-200 bg-slate-50/70 p-2.5 md:w-56 md:border-b-0 md:border-r">
        <div class="mb-1.5 px-2.5 pt-1 text-[10px] font-bold uppercase tracking-wider text-slate-400">
          Navigasi
        </div>
        <nav class="flex flex-row gap-1 overflow-x-auto md:flex-col">
          <button
            type="button"
            class="flex shrink-0 items-center justify-between gap-2 rounded-lg px-3 py-2 text-left text-xs font-semibold transition-colors"
            :class="
              activeGroup === 'Dashboard'
                ? 'bg-teal-700 text-white shadow-sm'
                : 'text-slate-700 hover:bg-slate-200/70'
            "
            @click="selectGroup('Dashboard')"
          >
            <span class="flex items-center gap-2">
              <svg class="h-4 w-4 shrink-0" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
                <path
                  stroke-linecap="round"
                  stroke-linejoin="round"
                  d="M4 5a1 1 0 011-1h4a1 1 0 011 1v5a1 1 0 01-1 1H5a1 1 0 01-1-1V5zM14 5a1 1 0 011-1h4a1 1 0 011 1v2a1 1 0 01-1 1h-4a1 1 0 01-1-1V5zM4 15a1 1 0 011-1h4a1 1 0 011 1v4a1 1 0 01-1 1H5a1 1 0 01-1-1v-4zM14 12a1 1 0 011-1h4a1 1 0 011 1v7a1 1 0 01-1 1h-4a1 1 0 01-1-1v-7z"
                />
              </svg>
              <span>Dashboard</span>
            </span>
          </button>

          <div class="hidden px-2.5 pb-0.5 pt-2.5 text-[10px] font-bold uppercase tracking-wider text-slate-400 md:block">
            Kategori Modul
          </div>

          <button
            v-for="grp in availableGroups"
            :key="grp"
            type="button"
            class="flex shrink-0 items-center justify-between gap-2 rounded-lg px-3 py-2 text-left text-xs font-semibold transition-colors"
            :class="
              activeGroup === grp
                ? 'bg-teal-700 text-white shadow-sm'
                : 'text-slate-700 hover:bg-slate-200/70'
            "
            @click="selectGroup(grp)"
          >
            <span>{{ grp }}</span>
            <span
              class="rounded-md px-1.5 py-0.5 text-[10px] font-bold"
              :class="activeGroup === grp ? 'bg-teal-600 text-white' : 'bg-slate-200 text-slate-600'"
            >
              {{ accessibleMenus.filter((m) => m.group === grp).length }}
            </span>
          </button>
        </nav>
      </aside>

      <!-- Area Konten Modul Kanan -->
      <div class="min-w-0 flex-1 p-5">
        <!-- Tampilan Dashboard -->
        <div v-if="isDashboardView" class="space-y-5">
          <!-- Highlight Penjualan: Hari Ini, Minggu Ini, Bulan Ini -->
          <div>
            <div class="mb-2.5 flex items-center justify-between">
              <h3 class="text-[11px] font-bold uppercase tracking-wider text-slate-500">
                Highlight Penjualan
              </h3>
              <button
                type="button"
                class="text-xs font-semibold text-teal-700 hover:text-teal-800 hover:underline"
                @click="fetchDashboardData()"
              >
                Muat Ulang
              </button>
            </div>

            <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
              <div class="rounded-xl border border-slate-200 bg-slate-50/60 p-4">
                <div class="text-[11px] font-semibold uppercase tracking-wide text-slate-500">
                  Hari Ini
                </div>
                <div class="mt-1.5 text-xl font-extrabold text-slate-900">
                  {{ loadingDashboard ? 'Memuat...' : formatCurrency(todaySalesTotal) }}
                </div>
                <div class="mt-1 text-xs text-slate-500">
                  {{ loadingDashboard ? '...' : `${todaySalesCount} transaksi selesai` }}
                </div>
              </div>

              <div class="rounded-xl border border-slate-200 bg-slate-50/60 p-4">
                <div class="text-[11px] font-semibold uppercase tracking-wide text-slate-500">
                  Minggu Ini
                </div>
                <div class="mt-1.5 text-xl font-extrabold text-teal-800">
                  {{ loadingDashboard ? 'Memuat...' : formatCurrency(weekSalesTotal) }}
                </div>
                <div class="mt-1 text-xs text-slate-500">
                  {{ loadingDashboard ? '...' : `${weekSalesCount} transaksi selesai` }}
                </div>
              </div>

              <div class="rounded-xl border border-slate-200 bg-slate-50/60 p-4">
                <div class="text-[11px] font-semibold uppercase tracking-wide text-slate-500">
                  Bulan Ini
                </div>
                <div class="mt-1.5 text-xl font-extrabold text-emerald-700">
                  {{ loadingDashboard ? 'Memuat...' : formatCurrency(monthSalesTotal) }}
                </div>
                <div class="mt-1 text-xs text-slate-500">
                  {{ loadingDashboard ? '...' : `${monthSalesCount} transaksi selesai` }}
                </div>
              </div>
            </div>
          </div>

          <!-- Top 10 Produk Terlaris & List Hutang Jatuh Tempo -->
          <div
            class="grid grid-cols-1 gap-4"
            :class="authStore.hasAccess('/hutang') ? 'lg:grid-cols-2' : ''"
          >
            <!-- Top 10 Produk Terlaris -->
            <div class="flex flex-col rounded-xl border border-slate-200 bg-white">
              <div class="flex items-center justify-between border-b border-slate-100 px-4 py-3">
                <div>
                  <h3 class="text-xs font-bold uppercase tracking-wider text-slate-700">
                    Top 10 Produk Terlaris
                  </h3>
                  <p class="text-[11px] text-slate-400">Berdasarkan qty terjual bulan ini</p>
                </div>
                <button
                  v-if="authStore.hasAccess('/laporan')"
                  type="button"
                  class="text-xs font-semibold text-teal-700 hover:underline"
                  @click="openMenu('/laporan')"
                >
                  Laporan →
                </button>
              </div>

              <div v-if="loadingDashboard" class="p-6 text-center text-xs text-slate-500">
                Memuat data produk terlaris...
              </div>
              <div v-else-if="topProducts.length === 0" class="p-6 text-center text-xs text-slate-500">
                Belum ada penjualan produk bulan ini.
              </div>
              <div v-else class="divide-y divide-slate-100">
                <div
                  v-for="(prod, idx) in topProducts"
                  :key="prod.productId"
                  class="flex items-center justify-between gap-3 px-4 py-2.5 text-xs"
                >
                  <div class="flex min-w-0 items-center gap-2.5">
                    <span
                      class="flex h-5 w-5 shrink-0 items-center justify-center rounded-md text-[10px] font-bold"
                      :class="
                        idx < 3
                          ? 'bg-teal-700 text-white'
                          : 'bg-slate-100 text-slate-600'
                      "
                    >
                      {{ idx + 1 }}
                    </span>
                    <span class="truncate font-semibold text-slate-800">{{ prod.name }}</span>
                  </div>
                  <div class="flex shrink-0 items-center gap-3 text-right">
                    <span class="rounded bg-slate-100 px-1.5 py-0.5 font-semibold text-slate-700">
                      {{ prod.qty }} {{ prod.unit }}
                    </span>
                    <span class="w-24 font-semibold text-slate-900">
                      {{ formatCurrency(prod.revenue) }}
                    </span>
                  </div>
                </div>
              </div>
            </div>

            <!-- List Hutang Jatuh Tempo -->
            <div
              v-if="authStore.hasAccess('/hutang')"
              class="flex flex-col rounded-xl border border-slate-200 bg-white"
            >
              <div class="flex items-center justify-between border-b border-slate-100 px-4 py-3">
                <div>
                  <h3 class="text-xs font-bold uppercase tracking-wider text-slate-700">
                    Hutang Jatuh Tempo
                  </h3>
                  <p class="text-[11px] text-slate-400">Urutan jatuh tempo terdekat</p>
                </div>
                <button
                  type="button"
                  class="text-xs font-semibold text-teal-700 hover:underline"
                  @click="openMenu('/hutang')"
                >
                  Kelola Hutang →
                </button>
              </div>

              <div v-if="loadingPayables" class="p-6 text-center text-xs text-slate-500">
                Memuat daftar hutang...
              </div>
              <div v-else-if="duePayables.length === 0" class="p-6 text-center text-xs text-slate-500">
                Tidak ada hutang supplier yang belum lunas.
              </div>
              <div v-else class="divide-y divide-slate-100">
                <button
                  v-for="debt in duePayables"
                  :key="debt.purchaseId"
                  type="button"
                  class="flex w-full items-center justify-between gap-3 px-4 py-2.5 text-left text-xs transition-colors hover:bg-slate-50"
                  @click="openMenu('/bayar-hutang')"
                >
                  <div class="min-w-0">
                    <div class="flex items-center gap-2">
                      <span class="truncate font-semibold text-slate-800">
                        {{ debt.supplierName }}
                      </span>
                      <span
                        v-if="debt.status === 'lewat_tempo'"
                        class="shrink-0 rounded bg-rose-100 px-1.5 py-0.5 text-[10px] font-bold text-rose-700"
                      >
                        Lewat Tempo
                      </span>
                      <span
                        v-else-if="debt.dueDate === getMakassarToday()"
                        class="shrink-0 rounded bg-amber-100 px-1.5 py-0.5 text-[10px] font-bold text-amber-800"
                      >
                        Hari Ini
                      </span>
                    </div>
                    <div class="mt-0.5 text-[11px] text-slate-500">
                      Jatuh tempo: {{ formatShortDate(debt.dueDate) }}
                      <span v-if="debt.invoiceNo"> · Faktur {{ debt.invoiceNo }}</span>
                    </div>
                  </div>
                  <div class="shrink-0 text-right font-bold text-slate-900">
                    {{ formatCurrency(debt.outstanding) }}
                  </div>
                </button>
              </div>
            </div>
          </div>
        </div>

        <!-- Tampilan Daftar Modul (Saat Kategori Dipilih atau Pencarian Aktif) -->
        <div
          v-else-if="groupedVisibleSections.length === 0"
          class="flex flex-col items-center justify-center py-12 text-center"
        >
          <p class="text-sm font-medium text-slate-600">
            Tidak ada menu yang cocok dengan "{{ searchQuery }}".
          </p>
          <button
            type="button"
            class="mt-3 rounded-lg border border-slate-300 bg-white px-3 py-1.5 text-xs font-semibold text-slate-700 hover:bg-slate-50"
            @click="searchQuery = ''; selectedIndex = 0; searchInput?.focus()"
          >
            Reset Pencarian (Esc)
          </button>
        </div>

        <div v-else class="space-y-6">
          <div
            v-for="section in groupedVisibleSections"
            :key="section.group"
            class="space-y-2.5"
          >
            <div class="flex items-center justify-between border-b border-slate-100 pb-1.5">
              <h3 class="text-[11px] font-bold uppercase tracking-wider text-slate-500">
                {{ section.group }}
              </h3>
              <span class="text-[11px] text-slate-400">
                {{ section.items.length }} menu
              </span>
            </div>

            <div class="grid grid-cols-1 gap-2.5 sm:grid-cols-2 lg:grid-cols-3">
              <button
                v-for="{ item, globalIdx: idx } in section.items"
                :key="item.to"
                :ref="(el) => setCardRef(el, idx)"
                type="button"
                class="group flex items-center gap-3 rounded-lg border p-3 text-left transition-colors focus:outline-none"
                :class="
                  idx === selectedIndex
                    ? 'border-teal-600 bg-teal-50/50 ring-2 ring-teal-500/25'
                    : 'border-slate-200 bg-white hover:border-slate-300 hover:bg-slate-50'
                "
                @focus="selectedIndex = idx"
                @click="openMenu(item.to)"
              >
                <div
                  class="flex h-9 w-9 shrink-0 items-center justify-center rounded-lg transition-colors"
                  :class="
                    idx === selectedIndex
                      ? 'bg-teal-700 text-white'
                      : 'bg-slate-100 text-slate-600 group-hover:bg-teal-50 group-hover:text-teal-700'
                  "
                >
                  <!-- Cashier -->
                  <svg
                    v-if="item.icon === 'cashier'"
                    class="h-5 w-5"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    stroke-width="1.8"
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
                    class="h-5 w-5"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    stroke-width="1.8"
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
                    class="h-5 w-5"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    stroke-width="1.8"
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
                    class="h-5 w-5"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    stroke-width="1.8"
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
                    class="h-5 w-5"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    stroke-width="1.8"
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
                    class="h-5 w-5"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    stroke-width="1.8"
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
                    class="h-5 w-5"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    stroke-width="1.8"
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
                    class="h-5 w-5"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    stroke-width="1.8"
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
                    class="h-5 w-5"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    stroke-width="1.8"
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
                    class="h-5 w-5"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    stroke-width="1.8"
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
                    class="h-5 w-5"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    stroke-width="1.8"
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
                    class="h-5 w-5"
                    fill="none"
                    viewBox="0 0 24 24"
                    stroke="currentColor"
                    stroke-width="1.8"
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
                    <div class="truncate text-[13px] font-semibold text-slate-900">
                      {{ item.label }}
                    </div>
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
                  <div class="mt-0.5 truncate text-[11px] text-slate-500">
                    {{ item.description }}
                  </div>
                </div>
              </button>
            </div>
          </div>
        </div>
      </div>
    </div>
  </section>
</template>

