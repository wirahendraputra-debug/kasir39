import { ref } from 'vue'
import { registerSW } from 'virtual:pwa-register'

const needRefresh = ref(false)
const checking = ref(false)
let initialized = false
let updateSWFn: ((reloadPage?: boolean) => Promise<void>) | null = null
let swRegistration: ServiceWorkerRegistration | undefined

export function useAppUpdate() {
  if (!__IS_TAURI__ && !initialized && typeof window !== 'undefined') {
    initialized = true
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

  async function checkForUpdate(): Promise<boolean> {
    if (__IS_TAURI__) return false
    if (checking.value) return needRefresh.value
    checking.value = true
    try {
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
    if (updateSWFn && needRefresh.value) {
      await updateSWFn(true)
      return
    }
    if ('caches' in window) {
      const keys = await caches.keys()
      await Promise.all(keys.map((k) => caches.delete(k)))
    }
    window.location.reload()
  }

  return {
    needRefresh,
    checking,
    checkForUpdate,
    applyUpdate,
  }
}

