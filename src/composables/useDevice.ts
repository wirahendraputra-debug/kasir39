import { computed, ref } from 'vue'

export type DisplayModePreference = 'auto' | 'mobile' | 'desktop'

const STORAGE_KEY = 'pouchy_display_mode'

function readStoredPreference(): DisplayModePreference {
  try {
    const val = window.localStorage.getItem(STORAGE_KEY)
    if (val === 'mobile' || val === 'desktop' || val === 'auto') {
      return val
    }
  } catch {
    // Abaikan jika localStorage tidak tersedia
  }
  return 'auto'
}

function writeStoredPreference(mode: DisplayModePreference): void {
  try {
    window.localStorage.setItem(STORAGE_KEY, mode)
  } catch {
    // Abaikan jika localStorage tidak tersedia
  }
}

const displayMode = ref<DisplayModePreference>(
  typeof window !== 'undefined' ? readStoredPreference() : 'auto'
)

const isNarrowScreen = ref(false)
const isCoarseTablet = ref(false)
let initialized = false

function initMediaListeners() {
  if (initialized || typeof window === 'undefined' || typeof window.matchMedia !== 'function') {
    return
  }
  initialized = true

  const narrowMql = window.matchMedia('(max-width: 767px)')
  const coarseTabletMql = window.matchMedia('(pointer: coarse) and (max-width: 1023px)')

  const sync = () => {
    isNarrowScreen.value = narrowMql.matches
    isCoarseTablet.value = coarseTabletMql.matches
  }
  sync()

  const onNarrowChange = (e: MediaQueryListEvent) => {
    isNarrowScreen.value = e.matches
  }
  const onCoarseChange = (e: MediaQueryListEvent) => {
    isCoarseTablet.value = e.matches
  }

  if (typeof narrowMql.addEventListener === 'function') {
    narrowMql.addEventListener('change', onNarrowChange)
    coarseTabletMql.addEventListener('change', onCoarseChange)
  } else {
    narrowMql.addListener(onNarrowChange)
    coarseTabletMql.addListener(onCoarseChange)
  }
}

export function useDevice() {
  initMediaListeners()

  const isAutoMobile = computed(() => isNarrowScreen.value || isCoarseTablet.value)

  const isMobile = computed(() => {
    if (displayMode.value === 'mobile') return true
    if (displayMode.value === 'desktop') return false
    return isAutoMobile.value
  })

  function setDisplayMode(mode: DisplayModePreference) {
    displayMode.value = mode
    writeStoredPreference(mode)
  }

  return {
    displayMode,
    isAutoMobile,
    isMobile,
    setDisplayMode,
  }
}

