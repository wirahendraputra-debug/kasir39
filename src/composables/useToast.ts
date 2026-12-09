import { ref } from 'vue'

export interface ToastItem {
  id: number
  type: 'success' | 'error' | 'info'
  message: string
}

const toasts = ref<ToastItem[]>([])
let nextId = 1

export function useToast() {
  function removeToast(id: number) {
    toasts.value = toasts.value.filter((t) => t.id !== id)
  }

  function showToast(
    message: string,
    type: ToastItem['type'] = 'info',
    durationMs = 4000
  ) {
    const id = nextId++
    toasts.value.push({ id, type, message })

    if (durationMs > 0) {
      setTimeout(() => {
        removeToast(id)
      }, durationMs)
    }
  }

  return {
    toasts,
    showToast,
    removeToast,
  }
}

