<script setup lang="ts">
import { useToast } from '@/composables/useToast'

const { toasts, removeToast } = useToast()
</script>

<template>
  <Teleport to="body">
    <div
      aria-live="polite"
      class="pointer-events-none fixed right-4 top-14 z-50 flex w-full max-w-sm flex-col gap-2"
    >
      <div
        v-for="toast in toasts"
        :key="toast.id"
        role="alert"
        class="pointer-events-auto flex items-start justify-between gap-3 rounded-lg border px-4 py-3 text-sm shadow-lg"
        :class="
          toast.type === 'error'
            ? 'border-red-300 bg-red-600 text-white'
            : toast.type === 'success'
              ? 'border-emerald-300 bg-emerald-600 text-white'
              : 'border-slate-300 bg-slate-800 text-white'
        "
      >
        <span class="font-medium">{{ toast.message }}</span>
        <button
          type="button"
          aria-label="Tutup notifikasi"
          class="shrink-0 rounded px-1.5 py-0.5 text-xs font-bold opacity-80 hover:bg-black/15 hover:opacity-100"
          @click="removeToast(toast.id)"
        >
          ×
        </button>
      </div>
    </div>
  </Teleport>
</template>

