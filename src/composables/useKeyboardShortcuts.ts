import { onMounted, onUnmounted, ref } from 'vue'
import { useDevice } from '@/composables/useDevice'

export interface ShortcutItem {
  key: string
  label: string
  alt?: boolean
  ctrl?: boolean
  shift?: boolean
  allowInInput?: boolean
  handler: (event: KeyboardEvent) => void
}

export interface ShortcutHint {
  keys: string
  label: string
  action?: () => void
}

const FORBIDDEN_KEYS = new Set(['F5', 'F11', 'F12'])
const FORBIDDEN_CTRL_KEYS = new Set(['n', 't', 'w'])

const activeHints = ref<ShortcutHint[]>([])

function isEditableElement(target: EventTarget | null): boolean {
  if (!(target instanceof HTMLElement)) return false
  const tag = target.tagName
  if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return true
  return target.isContentEditable
}

function isForbiddenShortcut(event: KeyboardEvent): boolean {
  if (FORBIDDEN_KEYS.has(event.key)) return true
  if (event.ctrlKey && !event.altKey && FORBIDDEN_CTRL_KEYS.has(event.key.toLowerCase())) {
    return true
  }
  return false
}

function normalizeKey(key: string): string {
  return key.length === 1 ? key.toLowerCase() : key
}

export function useKeyboardShortcuts(
  shortcuts: ShortcutItem[] = [],
  hints: ShortcutHint[] = []
) {
  function handleKeyDown(event: KeyboardEvent) {
    const { isMobile } = useDevice()
    if (isMobile.value) return
    if (isForbiddenShortcut(event)) return

    const inInput = isEditableElement(event.target)
    const eventKey = normalizeKey(event.key)

    for (const item of shortcuts) {
      const matchKey = normalizeKey(item.key) === eventKey
      const matchAlt = Boolean(item.alt) === event.altKey
      const matchCtrl = Boolean(item.ctrl) === event.ctrlKey
      const matchShift = Boolean(item.shift) === event.shiftKey

      if (!matchKey || !matchAlt || !matchCtrl || !matchShift) continue

      // Aturan AGENTS.md: Delete tidak boleh menghapus data saat kursor ada di dalam input.
      if (eventKey === 'Delete' && inInput) continue

      // Biarkan tombol, link, dan checkbox menangani Enter secara native.
      if (
        eventKey === 'Enter' &&
        (event.target instanceof HTMLButtonElement ||
          event.target instanceof HTMLAnchorElement ||
          (event.target instanceof HTMLInputElement && event.target.type === 'checkbox'))
      ) {
        continue
      }

      // Shortcut non-modifier (selain Esc / F-keys) tidak dijalankan saat mengetik di input kecuali diizinkan.
      if (inInput && !item.allowInInput && !item.alt && !item.ctrl && !eventKey.startsWith('F') && eventKey !== 'Escape') {
        continue
      }

      event.preventDefault()
      item.handler(event)
      return
    }
  }

  onMounted(() => {
    if (hints.length > 0) {
      activeHints.value = hints
    }
    if (shortcuts.length > 0) {
      window.addEventListener('keydown', handleKeyDown)
    }
  })

  onUnmounted(() => {
    if (shortcuts.length > 0) {
      window.removeEventListener('keydown', handleKeyDown)
    }
  })

  return {
    activeHints,
  }
}

