<script setup lang="ts" generic="T extends { id: string }">
import { nextTick, ref, watch } from 'vue'

export interface TableColumn {
  key: string
  label: string
  align?: 'left' | 'right' | 'center'
  width?: string
}

const props = withDefaults(
  defineProps<{
    columns: TableColumn[]
    rows: T[]
    selectedIndex: number
    loading?: boolean
    emptyMessage?: string
  }>(),
  {
    loading: false,
    emptyMessage: 'Belum ada data.',
  }
)

const emit = defineEmits<{
  'update:selectedIndex': [index: number]
  rowActivate: [row: T, index: number]
}>()

const rowRefs = ref<HTMLTableRowElement[]>([])

function setRowRef(el: unknown, index: number) {
  if (el instanceof HTMLTableRowElement) {
    rowRefs.value[index] = el
  }
}

watch(
  () => props.selectedIndex,
  async (index) => {
    if (index < 0 || index >= props.rows.length) return
    await nextTick()
    rowRefs.value[index]?.scrollIntoView({ block: 'nearest' })
  }
)

function alignClass(align?: 'left' | 'right' | 'center'): string {
  if (align === 'right') return 'text-right'
  if (align === 'center') return 'text-center'
  return 'text-left'
}
</script>

<template>
  <div class="overflow-hidden rounded-lg border border-slate-200 bg-white shadow-sm">
    <div class="overflow-x-auto">
      <table class="min-w-full divide-y divide-slate-200 text-sm">
        <thead class="bg-slate-100 text-xs font-semibold uppercase tracking-wide text-slate-700">
          <tr>
            <th
              v-for="col in columns"
              :key="col.key"
              scope="col"
              class="px-4 py-2.5"
              :class="[alignClass(col.align), col.width]"
            >
              {{ col.label }}
            </th>
            <th v-if="$slots.actions" scope="col" class="w-40 px-4 py-2.5 text-right">Aksi</th>
          </tr>
        </thead>

        <tbody class="divide-y divide-slate-200 bg-white">
          <tr v-if="loading">
            <td
              :colspan="columns.length + ($slots.actions ? 1 : 0)"
              class="px-4 py-8 text-center text-sm text-slate-500"
            >
              Memuat data...
            </td>
          </tr>

          <tr v-else-if="rows.length === 0">
            <td
              :colspan="columns.length + ($slots.actions ? 1 : 0)"
              class="px-4 py-8 text-center text-sm text-slate-500"
            >
              {{ emptyMessage }}
            </td>
          </tr>

          <tr
            v-for="(row, index) in rows"
            v-else
            :key="row.id"
            :ref="(el) => setRowRef(el, index)"
            class="cursor-pointer transition-colors"
            :class="
              index === selectedIndex
                ? 'bg-blue-50 ring-1 ring-inset ring-blue-500'
                : 'hover:bg-slate-50'
            "
            @click="emit('update:selectedIndex', index)"
            @dblclick="emit('rowActivate', row, index)"
          >
            <td
              v-for="col in columns"
              :key="col.key"
              class="px-4 py-2.5 text-slate-800"
              :class="alignClass(col.align)"
            >
              <slot :name="`cell-${col.key}`" :row="row" :index="index">
                {{ (row as Record<string, unknown>)[col.key] }}
              </slot>
            </td>

            <td v-if="$slots.actions" class="px-4 py-2.5 text-right">
              <slot name="actions" :row="row" :index="index" />
            </td>
          </tr>
        </tbody>
      </table>
    </div>
  </div>
</template>

