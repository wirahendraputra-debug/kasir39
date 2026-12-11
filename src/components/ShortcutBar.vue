<script setup lang="ts">
import type { ShortcutHint } from '@/composables/useKeyboardShortcuts'

defineProps<{
  hints: ShortcutHint[]
}>()
</script>

<template>
  <footer
    aria-label="Petunjuk tombol keyboard"
    class="flex flex-wrap items-center justify-between gap-x-3 gap-y-1 border-t border-[#0f5e52] bg-[#073a32] px-4 py-2 text-xs text-teal-100"
  >
    <div class="flex flex-wrap items-center gap-x-3 gap-y-1">
      <button
        v-for="hint in hints"
        :key="hint.keys"
        type="button"
        tabindex="-1"
        class="flex items-center gap-1.5 rounded px-1.5 py-0.5 transition-colors"
        :class="hint.action ? 'cursor-pointer hover:bg-[#0a4c42]' : 'cursor-default'"
        @click="hint.action?.()"
      >
        <kbd
          class="rounded border border-[#147d6d] bg-[#0a4c42] px-1.5 py-0.5 font-mono text-[11px] font-semibold text-white"
        >
          {{ hint.keys }}
        </kbd>
        <span class="text-teal-100">{{ hint.label }}</span>
      </button>
    </div>
    <span class="ml-auto text-[11px] font-medium tracking-wide text-teal-200/80">
      Powered by <strong class="font-semibold text-white">hiztorytech</strong>
    </span>
  </footer>
</template>
