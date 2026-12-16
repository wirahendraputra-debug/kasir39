import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import { VitePWA } from 'vite-plugin-pwa'
import pkg from './package.json'

const nodeEnv = (globalThis as { process?: { env?: Record<string, string | undefined> } }).process?.env
const isTauri = Boolean(nodeEnv?.TAURI_ENV_PLATFORM)

export default defineConfig({
  define: {
    __APP_VERSION__: JSON.stringify(pkg.version ?? '0.1.0'),
    __BUILD_TIME__: JSON.stringify(new Date().toISOString()),
    __IS_TAURI__: JSON.stringify(isTauri),
  },
  plugins: [
    vue(),
    VitePWA({
      disable: isTauri,
      registerType: 'prompt',
      includeAssets: ['pouchy-logo.png', 'pwa-192x192.png', 'pwa-512x512.png'],
      manifest: {
        name: 'Pouchy POS',
        short_name: 'Pouchy POS',
        description: 'Pouchy POS — Sistem Kasir & Inventori Warung powered by hiztorytech',
        lang: 'id',
        theme_color: '#0a4c42',
        background_color: '#f0fdfa',
        display: 'standalone',
        start_url: '/',
        icons: [
          {
            src: 'pwa-192x192.png',
            sizes: '192x192',
            type: 'image/png',
            purpose: 'any',
          },
          {
            src: 'pwa-512x512.png',
            sizes: '512x512',
            type: 'image/png',
            purpose: 'any',
          },
          {
            src: 'pwa-512x512.png',
            sizes: '512x512',
            type: 'image/png',
            purpose: 'maskable',
          },
        ],
      },
      workbox: {
        globPatterns: ['**/*.{js,css,html,ico,png,svg}'],
        runtimeCaching: [
          {
            urlPattern: /^https:\/\/.*\.supabase\.co\/.*/i,
            handler: 'NetworkOnly',
          },
        ],
      },
    }),
  ],
  resolve: {
    alias: {
      '@': '/src',
    },
  },
  build: {
    target: 'chrome109',
  },
})
