import { createRouter, createWebHistory } from 'vue-router'
import HomeView from '@/views/HomeView.vue'
import CashierView from '@/views/CashierView.vue'
import LoginView from '@/views/LoginView.vue'
import CategoriesView from '@/views/CategoriesView.vue'
import ProductsView from '@/views/ProductsView.vue'
import UnitsView from '@/views/UnitsView.vue'
import SuppliersView from '@/views/SuppliersView.vue'
import PurchasesView from '@/views/PurchasesView.vue'
import StockView from '@/views/StockView.vue'
import SalesHistoryView from '@/views/SalesHistoryView.vue'
import ReportsView from '@/views/ReportsView.vue'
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
      path: '/',
      name: 'kasir',
      component: CashierView,
      meta: { title: 'Kasir' },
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
      meta: { title: 'Produk' },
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
      path: '/barang-masuk',
      name: 'barang-masuk',
      component: PurchasesView,
      meta: { title: 'Barang Masuk' },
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
    return { name: 'kasir' }
  }

  return true
})

export default router
