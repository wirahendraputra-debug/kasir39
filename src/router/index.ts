import { createRouter, createWebHistory } from 'vue-router'
import HomeView from '@/views/HomeView.vue'
import LoginView from '@/views/LoginView.vue'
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
      component: HomeView,
      meta: { title: 'Kasir' },
    },
    {
      path: '/kategori',
      name: 'kategori',
      component: PlaceholderView,
      meta: { title: 'Kategori' },
    },
    {
      path: '/produk',
      name: 'produk',
      component: PlaceholderView,
      meta: { title: 'Produk' },
    },
    {
      path: '/supplier',
      name: 'supplier',
      component: PlaceholderView,
      meta: { title: 'Supplier' },
    },
    {
      path: '/barang-masuk',
      name: 'barang-masuk',
      component: PlaceholderView,
      meta: { title: 'Barang Masuk' },
    },
    {
      path: '/stok',
      name: 'stok',
      component: PlaceholderView,
      meta: { title: 'Stok' },
    },
    {
      path: '/laporan',
      name: 'laporan',
      component: PlaceholderView,
      meta: { title: 'Laporan' },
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
