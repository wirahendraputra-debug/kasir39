export type DefaultCashierMode = 'retail' | 'quick'

const STORAGE_KEY = 'kasir_default_mode_v1'

export function loadDefaultCashierMode(): DefaultCashierMode {
  if (typeof window === 'undefined') return 'retail'
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY)
    return raw === 'quick' ? 'quick' : 'retail'
  } catch {
    return 'retail'
  }
}

export function saveDefaultCashierMode(mode: DefaultCashierMode): void {
  if (typeof window === 'undefined') return
  try {
    window.localStorage.setItem(STORAGE_KEY, mode)
  } catch {
    // Abaikan jika localStorage tidak tersedia
  }
}

export function getDefaultCashierRoute(): string {
  return loadDefaultCashierMode() === 'quick' ? '/kasir-cepat' : '/'
}

