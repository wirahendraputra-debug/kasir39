<script setup lang="ts">
import { nextTick, ref, watch } from 'vue'

const props = withDefaults(
  defineProps<{
    modelValue: boolean
    title: string
    maxWidth?: string
  }>(),
  {
    maxWidth: 'max-w-md',
  }
)

const emit = defineEmits<{
  'update:modelValue': [value: boolean]
  close: []
}>()

const modalRef = ref<HTMLElement | null>(null)
let previousFocused: HTMLElement | null = null

const FOCUSABLE_SELECTOR =
  'button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])'

function getFocusableElements(): HTMLElement[] {
  if (!modalRef.value) return []
  return Array.from(modalRef.value.querySelectorAll<HTMLElement>(FOCUSABLE_SELECTOR))
}

function closeModal() {
  emit('update:modelValue', false)
  emit('close')
}

function handleKeyDown(event: KeyboardEvent) {
  if (event.key === 'Escape') {
    event.preventDefault()
    event.stopPropagation()
    closeModal()
    return
  }

  if (event.key === 'Tab') {
    const focusables = getFocusableElements()
    if (focusables.length === 0) {
      event.preventDefault()
      return
    }
    const first = focusables[0]
    const last = focusables[focusables.length - 1]
    const current = document.activeElement

    if (event.shiftKey) {
      if (current === first || !modalRef.value?.contains(current)) {
        event.preventDefault()
        last.focus()
      }
    } else if (current === last || !modalRef.value?.contains(current)) {
      event.preventDefault()
      first.focus()
    }
  }
}

watch(
  () => props.modelValue,
  async (open) => {
    if (open) {
      previousFocused =
        document.activeElement instanceof HTMLElement ? document.activeElement : null
      await nextTick()
      const autoTarget = modalRef.value?.querySelector<HTMLElement>('[data-autofocus]')
      if (autoTarget) {
        autoTarget.focus()
      } else {
        const focusables = getFocusableElements()
        if (focusables.length > 0) {
          focusables[0].focus()
        } else {
          modalRef.value?.focus()
        }
      }
    } else {
      await nextTick()
      previousFocused?.focus()
      previousFocused = null
    }
  }
)
</script>

<template>
  <Teleport to="body">
    <div
      v-if="modelValue"
      class="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4"
      @mousedown.self="closeModal"
    >
      <div
        ref="modalRef"
        role="dialog"
        aria-modal="true"
        :aria-label="title"
        tabindex="-1"
        class="w-full rounded-lg border border-slate-200 bg-white shadow-lg focus:outline-none"
        :class="maxWidth"
        @keydown="handleKeyDown"
      >
        <div class="flex items-center justify-between border-b border-slate-200 px-5 py-3">
          <h3 class="text-base font-bold text-slate-900">{{ title }}</h3>
          <button
            type="button"
            aria-label="Tutup modal"
            class="rounded px-2 py-1 text-xs font-medium text-slate-500 hover:bg-slate-100 hover:text-slate-800"
            @click="closeModal"
          >
            Esc
          </button>
        </div>

        <div class="p-5">
          <slot />
        </div>
      </div>
    </div>
  </Teleport>
</template>

