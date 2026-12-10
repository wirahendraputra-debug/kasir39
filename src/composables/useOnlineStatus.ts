import { onMounted, onUnmounted, ref } from 'vue'

const PING_INTERVAL_MS = 10_000
const PING_TIMEOUT_MS = 4_000
const CLOCK_SKEW_THRESHOLD_MS = 5 * 60 * 1000

const isOnline = ref(typeof navigator !== 'undefined' ? navigator.onLine : true)
const clockSkewMinutes = ref<number | null>(null)
let subscriberCount = 0
let pingTimer: ReturnType<typeof setInterval> | null = null
let pinging = false

async function pingSupabase(): Promise<boolean> {
  if (typeof navigator !== 'undefined' && !navigator.onLine) {
    isOnline.value = false
    return false
  }

  const supabaseUrl = import.meta.env.VITE_SUPABASE_URL as string | undefined
  const supabaseKey = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY as string | undefined
  if (!supabaseUrl) {
    isOnline.value = typeof navigator !== 'undefined' ? navigator.onLine : true
    return isOnline.value
  }

  if (pinging) return isOnline.value
  pinging = true

  const controller = new AbortController()
  const timeoutId = setTimeout(() => controller.abort(), PING_TIMEOUT_MS)

  try {
    const base = supabaseUrl.replace(/\/+$/, '')
    const res = await fetch(`${base}/rest/v1/`, {
      method: 'HEAD',
      cache: 'no-store',
      headers: supabaseKey ? { apikey: supabaseKey } : undefined,
      signal: controller.signal,
    })
    // Selama ada respons HTTP dari server Supabase, koneksi ke server aktif
    isOnline.value = res.status > 0

    const serverDateHeader = res.headers.get('date')
    if (serverDateHeader) {
      const serverMs = Date.parse(serverDateHeader)
      if (!Number.isNaN(serverMs)) {
        const diffMs = Math.abs(Date.now() - serverMs)
        clockSkewMinutes.value =
          diffMs > CLOCK_SKEW_THRESHOLD_MS ? Math.round(diffMs / 60_000) : null
      }
    }

    return isOnline.value
  } catch {
    isOnline.value = false
    return false
  } finally {
    clearTimeout(timeoutId)
    pinging = false
  }
}

function handleOnline() {
  void pingSupabase()
}

function handleOffline() {
  isOnline.value = false
}

function startMonitoring() {
  if (typeof window === 'undefined') return
  window.addEventListener('online', handleOnline)
  window.addEventListener('offline', handleOffline)
  void pingSupabase()
  if (!pingTimer) {
    pingTimer = setInterval(() => {
      void pingSupabase()
    }, PING_INTERVAL_MS)
  }
}

function stopMonitoring() {
  if (typeof window === 'undefined') return
  window.removeEventListener('online', handleOnline)
  window.removeEventListener('offline', handleOffline)
  if (pingTimer) {
    clearInterval(pingTimer)
    pingTimer = null
  }
}

export function useOnlineStatus() {
  onMounted(() => {
    subscriberCount += 1
    if (subscriberCount === 1) {
      startMonitoring()
    }
  })

  onUnmounted(() => {
    subscriberCount = Math.max(0, subscriberCount - 1)
    if (subscriberCount === 0) {
      stopMonitoring()
    }
  })

  return {
    isOnline,
    clockSkewMinutes,
    checkConnectionNow: pingSupabase,
  }
}
