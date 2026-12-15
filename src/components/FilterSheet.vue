<script setup lang="ts">
import { ref } from 'vue'
import BaseModal from '@/components/BaseModal.vue'

withDefaults(
  defineProps<{
    title?: string
    activeCount?: number
  }>(),
  {
    title: 'Filter',
    activeCount: 0,
  }
)

const open = ref(false)
</script>

<template>
  <div>
    <button
      type="button"
      class="inline-flex min-h-[44px] items-center gap-2 rounded-xl border border-slate-300 bg-white px-3.5 py-2 text-sm font-semibold text-slate-700 active:bg-slate-100"
      @click="open = true"
    >
      <svg class="h-4 w-4 text-slate-600" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
        <path stroke-linecap="round" stroke-linejoin="round" d="M3 4h18l-7 8v6l-4 2v-8L3 4z" />
      </svg>
      <span>{{ title }}</span>
      <span
        v-if="activeCount > 0"
        class="inline-flex h-5 min-w-[20px] items-center justify-center rounded-full bg-teal-600 px-1.5 text-[11px] font-bold text-white"
      >
        {{ activeCount }}
      </span>
    </button>

    <BaseModal v-model="open" :title="title">
      <div class="space-y-4">
        <slot :close="() => (open = false)" />
        <button
          type="button"
          class="min-h-[44px] w-full rounded-xl bg-teal-700 px-4 py-2.5 text-sm font-semibold text-white active:bg-teal-800"
          @click="open = false"
        >
          Terapkan
        </button>
      </div>
    </BaseModal>
  </div>
</template>

