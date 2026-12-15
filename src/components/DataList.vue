<script setup lang="ts" generic="T extends { id: string }">
withDefaults(
  defineProps<{
    rows: T[]
    loading?: boolean
    loadingMore?: boolean
    hasMore?: boolean
    emptyMessage?: string
  }>(),
  {
    loading: false,
    loadingMore: false,
    hasMore: false,
    emptyMessage: 'Belum ada data.',
  }
)

const emit = defineEmits<{
  'row-click': [row: T]
  'load-more': []
}>()
</script>

<template>
  <div class="space-y-3">
    <div
      v-if="loading && rows.length === 0"
      class="rounded-xl border border-slate-200 bg-white p-6 text-center text-sm text-slate-500"
    >
      Memuat data...
    </div>

    <div
      v-else-if="rows.length === 0"
      class="rounded-xl border border-slate-200 bg-white p-6 text-center text-sm text-slate-500"
    >
      {{ emptyMessage }}
    </div>

    <template v-else>
      <div
        v-for="row in rows"
        :key="row.id"
        class="rounded-xl border border-slate-200 bg-white p-3.5 shadow-sm active:bg-slate-50"
        @click="emit('row-click', row)"
      >
        <div class="flex items-start justify-between gap-2">
          <div class="min-w-0 flex-1">
            <slot name="title" :row="row" />
          </div>
          <div class="shrink-0">
            <slot name="status" :row="row" />
          </div>
        </div>

        <div class="mt-2 text-xs text-slate-600">
          <slot name="info" :row="row" />
        </div>

        <div v-if="$slots.actions" class="mt-2.5 flex justify-end gap-2 border-t border-slate-100 pt-2">
          <slot name="actions" :row="row" />
        </div>
      </div>

      <button
        v-if="hasMore"
        type="button"
        :disabled="loadingMore"
        class="min-h-[44px] w-full rounded-xl border border-slate-300 bg-white px-4 py-2.5 text-sm font-semibold text-slate-700 active:bg-slate-100 disabled:opacity-50"
        @click="emit('load-more')"
      >
        {{ loadingMore ? 'Memuat...' : 'Muat lagi' }}
      </button>
    </template>
  </div>
</template>

