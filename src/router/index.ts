import { createRouter, createWebHistory } from 'vue-router'
import HomeView from '@/views/HomeView.vue'
import CashierView from '@/views/CashierView.vue'
import QuickCashierView from '@/views/QuickCashierView.vue'
import MenuView from '@/views/MenuView.vue'
import MobileHomeView from '@/views/MobileHomeView.vue'
import LoginView from '@/views/LoginView.vue'
import SelectRoleView from '@/views/SelectRoleView.vue'
import CategoriesView from '@/views/CategoriesView.vue'
import ProductsView from '@/views/ProductsView.vue'
import UnitsView from '@/views/UnitsView.vue'
import SuppliersView from '@/views/SuppliersView.vue'
import CustomersView from '@/views/CustomersView.vue'
import PurchasesView from '@/views/PurchasesView.vue'
import PayablesView from '@/views/PayablesView.vue'
import PaySupplierView from '@/views/PaySupplierView.vue'
import SupplierPaymentsHistoryView from '@/views/SupplierPaymentsHistoryView.vue'
import CoaView from '@/views/CoaView.vue'
import AccountingSettingsView from '@/views/AccountingSettingsView.vue'
import JournalsView from '@/views/JournalsView.vue'
import ManualJournalView from '@/views/ManualJournalView.vue'
import LedgerView from '@/views/LedgerView.vue'
import CashBankView from '@/views/CashBankView.vue'
import OpeningBalanceView from '@/views/OpeningBalanceView.vue'
import RepostJournalsView from '@/views/RepostJournalsView.vue'
import AccountingAuditView from '@/views/AccountingAuditView.vue'
import FinancialReportsView from '@/views/FinancialReportsView.vue'
import ClosingView from '@/views/ClosingView.vue'
import InventoryValuationView from '@/views/InventoryValuationView.vue'
import StockView from '@/views/StockView.vue'
import SalesHistoryView from '@/views/SalesHistoryView.vue'
import ReportsView from '@/views/ReportsView.vue'
import RolesView from '@/views/RolesView.vue'
import AppVersionView from '@/views/AppVersionView.vue'
import OutletProfileView from '@/views/OutletProfileView.vue'
import SettingsView from '@/views/SettingsView.vue'
import PaymentMethodsView from '@/views/PaymentMethodsView.vue'
import PrinterSettingsView from '@/views/PrinterSettingsView.vue'
import SyncQueueView from '@/views/SyncQueueView.vue'
import PlaceholderView from '@/views/PlaceholderView.vue'
import { useAuthStore } from '@/stores/auth'

const router = createRouter({
  history: createWebHistory(import.meta.env.BASE_URL),
  routes: [
    {
      path: '/login',
      name: 'login',
      component: LoginView,
      meta: { title: 'Masuk', public: true, hideLayout: true },
    },
    {
      path: '/pilih-role',
      name: 'pilih-role',
      component: SelectRoleView,
      meta: { title: 'Pilih Role', hideLayout: true },
    },
    {
      path: '/menu',
      name: 'menu',
      component: MenuView,
      meta: { title: 'Menu Utama' },
    },
    {
      path: '/beranda',
      name: 'beranda',
      component: MobileHomeView,
      meta: { title: 'Beranda' },
    },
    {
      path: '/',
      name: 'kasir',
      component: CashierView,
      meta: { title: 'Kasir' },
    },
    {
      path: '/kasir-cepat',
      name: 'kasir-cepat',
      component: QuickCashierView,
      meta: { title: 'Kasir Cepat' },
    },
    {
      path: '/kategori',
      name: 'kategori',
      component: CategoriesView,
      meta: { title: 'Kategori' },
    },
    {
      path: '/produk',
      name: 'produk',
      component: ProductsView,
      meta: { title: 'Produk Retail (Stok)', productType: 'retail' },
    },
    {
      path: '/produk-service',
      name: 'produk-service',
      component: ProductsView,
      meta: { title: 'Produk Service (Jasa)', productType: 'service' },
    },
    {
      path: '/produk-normal',
      name: 'produk-normal',
      component: ProductsView,
      meta: { title: 'Produk Normal (Tanpa Stok)', productType: 'normal' },
    },
    {
      path: '/satuan',
      name: 'satuan',
      component: UnitsView,
      meta: { title: 'Satuan' },
    },
    {
      path: '/supplier',
      name: 'supplier',
      component: SuppliersView,
      meta: { title: 'Supplier' },
    },
    {
      path: '/pelanggan',
      name: 'pelanggan',
      component: CustomersView,
      meta: { title: 'Pelanggan & Member' },
    },
    {
      path: '/barang-masuk',
      name: 'barang-masuk',
      component: PurchasesView,
      meta: { title: 'Barang Masuk' },
    },
    {
      path: '/hutang',
      name: 'hutang',
      component: PayablesView,
      meta: { title: 'Hutang Supplier' },
    },
    {
      path: '/bayar-hutang',
      name: 'bayar-hutang',
      component: PaySupplierView,
      meta: { title: 'Bayar Hutang' },
    },
    {
      path: '/riwayat-pembayaran',
      name: 'riwayat-pembayaran',
      component: SupplierPaymentsHistoryView,
      meta: { title: 'Riwayat Pembayaran' },
    },
    {
      path: '/coa',
      name: 'coa',
      component: CoaView,
      meta: { title: 'Daftar Akun (COA)' },
    },
    {
      path: '/pengaturan-akuntansi',
      name: 'pengaturan-akuntansi',
      component: AccountingSettingsView,
      meta: { title: 'Pengaturan Akuntansi' },
    },
    {
      path: '/jurnal-umum',
      name: 'jurnal-umum',
      component: JournalsView,
      meta: { title: 'Jurnal Umum' },
    },
    {
      path: '/jurnal-manual',
      name: 'jurnal-manual',
      component: ManualJournalView,
      meta: { title: 'Jurnal Manual' },
    },
    {
      path: '/buku-besar',
      name: 'buku-besar',
      component: LedgerView,
      meta: { title: 'Buku Besar' },
    },
    {
      path: '/kas-bank',
      name: 'kas-bank',
      component: CashBankView,
      meta: { title: 'Kas & Bank' },
    },
    {
      path: '/saldo-awal',
      name: 'saldo-awal',
      component: OpeningBalanceView,
      meta: { title: 'Saldo Awal' },
    },
    {
      path: '/posting-ulang',
      name: 'posting-ulang',
      component: RepostJournalsView,
      meta: { title: 'Posting Ulang Jurnal' },
    },
    {
      path: '/pemeriksaan-akuntansi',
      name: 'pemeriksaan-akuntansi',
      component: AccountingAuditView,
      meta: { title: 'Pemeriksaan Akuntansi' },
    },
    {
      path: '/laporan-keuangan',
      name: 'laporan-keuangan',
      component: FinancialReportsView,
      meta: { title: 'Laporan Keuangan' },
    },
    {
      path: '/tutup-buku',
      name: 'tutup-buku',
      component: ClosingView,
      meta: { title: 'Tutup Buku' },
    },
    {
      path: '/nilai-persediaan',
      name: 'nilai-persediaan',
      component: InventoryValuationView,
      meta: { title: 'Nilai Persediaan' },
    },
    {
      path: '/stok',
      name: 'stok',
      component: StockView,
      meta: { title: 'Stok' },
    },
    {
      path: '/laporan',
      name: 'laporan',
      component: ReportsView,
      meta: { title: 'Laporan' },
    },
    {
      path: '/riwayat',
      name: 'riwayat',
      component: SalesHistoryView,
      meta: { title: 'Riwayat Transaksi' },
    },
    {
      path: '/role-akses',
      name: 'role-akses',
      component: RolesView,
      meta: { title: 'Role & Akses' },
    },
    {
      path: '/versi',
      name: 'versi',
      component: AppVersionView,
      meta: { title: 'Versi & Update' },
    },
    {
      path: '/profil-outlet',
      name: 'profil-outlet',
      component: OutletProfileView,
      meta: { title: 'Profil Outlet' },
    },
    {
      path: '/pengaturan',
      name: 'pengaturan',
      component: SettingsView,
      meta: { title: 'Pengaturan PPN' },
    },
    {
      path: '/metode-pembayaran',
      name: 'metode-pembayaran',
      component: PaymentMethodsView,
      meta: { title: 'Metode Pembayaran' },
    },
    {
      path: '/pengaturan-printer',
      name: 'pengaturan-printer',
      component: PrinterSettingsView,
      meta: { title: 'Pengaturan Printer' },
    },
    {
      path: '/antrean-sync',
      name: 'antrean-sync',
      component: SyncQueueView,
      meta: { title: 'Antrean Sync' },
    },
  ],
})

router.beforeEach(async (to) => {
  const authStore = useAuthStore()
  await authStore.init()

  const isPublic = Boolean(to.meta.public)
  if (!isPublic && !authStore.isAuthenticated) {
    return {
      name: 'login',
      query: to.fullPath !== '/' ? { redirect: to.fullPath } : undefined,
    }
  }

  if (to.name === 'login' && authStore.isAuthenticated) {
    return authStore.hasRole ? authStore.getDefaultRoute() : { name: 'pilih-role' }
  }

  if (!isPublic && authStore.isAuthenticated && to.name !== 'pilih-role' && !authStore.hasRole) {
    return { name: 'pilih-role' }
  }

  if (
    !isPublic &&
    authStore.hasRole &&
    to.name !== 'pilih-role' &&
    !authStore.hasAccess(to.path)
  ) {
    return authStore.getDefaultRoute()
  }

  return true
})

export default router
