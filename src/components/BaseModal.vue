<script setup lang="ts">
import { nextTick, ref, watch } from 'vue'
import { useDevice } from '@/composables/useDevice'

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

const { isMobile } = useDevice()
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
      class="fixed inset-0 z-50 flex bg-slate-900/50"
      :class="isMobile ? 'items-end justify-center p-0' : 'items-center justify-center p-4'"
      @mousedown.self="closeModal"
    >
      <div
        ref="modalRef"
        role="dialog"
        aria-modal="true"
        :aria-label="title"
        tabindex="-1"
        class="w-full border border-slate-200 bg-white shadow-lg focus:outline-none"
        :class="
          isMobile
            ? 'mobile-shell safe-area-bottom max-h-[90dvh] overflow-y-auto rounded-t-2xl'
            : ['max-h-[90vh] overflow-y-auto rounded-lg', maxWidth]
        "
        @keydown="handleKeyDown"
      >
        <div class="sticky top-0 z-10 flex items-center justify-between border-b border-slate-200 bg-white px-5 py-3">
          <h3 class="text-base font-bold text-slate-900">{{ title }}</h3>
          <button
            type="button"
            aria-label="Tutup modal"
            class="rounded font-medium text-slate-500 hover:bg-slate-100 hover:text-slate-800"
            :class="isMobile ? 'min-h-[44px] min-w-[44px] px-3 text-sm' : 'px-2 py-1 text-xs'"
            @click="closeModal"
          >
            {{ isMobile ? 'Tutup' : 'Esc' }}
          </button>
        </div>

        <div :class="isMobile ? 'p-4' : 'p-5'">
          <slot />
        </div>
      </div>
    </div>
  </Teleport>
</template>

