import { ref } from 'vue'
import { registerSW } from 'virtual:pwa-register'
import type { Update } from '@tauri-apps/plugin-updater'

const needRefresh = ref(false)
const checking = ref(false)
const updating = ref(false)
const availableVersion = ref<string | null>(null)
let initialized = false
let updateSWFn: ((reloadPage?: boolean) => Promise<void>) | null = null
let swRegistration: ServiceWorkerRegistration | undefined
let pendingTauriUpdate: Update | null = null

export function useAppUpdate() {
  if (!initialized && typeof window !== 'undefined') {
    initialized = true
    if (__IS_TAURI__) {
      // Cek pembaruan aplikasi desktop secara diam-diam saat startup (aman jika offline)
      void checkForUpdate().catch(() => undefined)
    } else {
      try {
        updateSWFn = registerSW({
          immediate: true,
          onNeedRefresh() {
            needRefresh.value = true
          },
          onRegisteredSW(_swUrl, registration) {
            swRegistration = registration
          },
        })
      } catch {
        // Abaikan jika SW tidak didukung di mode dev tertentu
      }
    }
  }

  async function checkForUpdate(): Promise<boolean> {
    if (checking.value) return needRefresh.value
    checking.value = true
    try {
      if (__IS_TAURI__) {
        const { check } = await import('@tauri-apps/plugin-updater')
        const update = await check()
        pendingTauriUpdate = update
        needRefresh.value = Boolean(update)
        availableVersion.value = update?.version ?? null
        return needRefresh.value
      }

      if ('serviceWorker' in navigator) {
        const reg = swRegistration ?? (await navigator.serviceWorker.getRegistration())
        if (reg) {
          swRegistration = reg
          await reg.update()
          if (reg.waiting || reg.installing) {
            needRefresh.value = true
          }
        }
      }
      return needRefresh.value
    } finally {
      checking.value = false
    }
  }

  async function applyUpdate() {
    if (updating.value) return
    updating.value = true
    try {
      if (__IS_TAURI__) {
        if (!pendingTauriUpdate) {
          const { check } = await import('@tauri-apps/plugin-updater')
          pendingTauriUpdate = await check()
        }
        if (pendingTauriUpdate) {
          await pendingTauriUpdate.downloadAndInstall()
          const { relaunch } = await import('@tauri-apps/plugin-process')
          await relaunch()
        }
        return
      }

      if (updateSWFn && needRefresh.value) {
        await updateSWFn(true)
        return
      }
      if ('caches' in window) {
        const keys = await caches.keys()
        await Promise.all(keys.map((k) => caches.delete(k)))
      }
      window.location.reload()
    } finally {
      updating.value = false
    }
  }

  return {
    needRefresh,
    checking,
    updating,
    availableVersion,
    checkForUpdate,
    applyUpdate,
  }
}
