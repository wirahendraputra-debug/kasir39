<script setup lang="ts">
import type { ShortcutHint } from '@/composables/useKeyboardShortcuts'

defineProps<{
  hints: ShortcutHint[]
}>()
</script>

<template>
  <footer
    aria-label="Petunjuk tombol keyboard"
    class="flex flex-wrap items-center gap-x-3 gap-y-1 border-t border-slate-200 bg-slate-900 px-4 py-2 text-xs text-slate-200"
  >
    <button
      v-for="hint in hints"
      :key="hint.keys"
      type="button"
      tabindex="-1"
      class="flex items-center gap-1.5 rounded px-1.5 py-0.5 transition-colors"
      :class="hint.action ? 'cursor-pointer hover:bg-slate-800' : 'cursor-default'"
      @click="hint.action?.()"
    >
      <kbd
        class="rounded border border-slate-600 bg-slate-800 px-1.5 py-0.5 font-mono text-[11px] font-semibold text-white"
      >
        {{ hint.keys }}
      </kbd>
      <span class="text-slate-300">{{ hint.label }}</span>
    </button>
  </footer>
</template>
