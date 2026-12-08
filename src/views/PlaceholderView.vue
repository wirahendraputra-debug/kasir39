<script setup lang="ts">
import { useRoute } from 'vue-router'

const route = useRoute()
</script>

<template>
  <section class="rounded-lg border border-slate-200 bg-white p-6 shadow-sm">
    <h2 class="text-xl font-bold text-slate-900">{{ route.meta.title ?? 'Halaman' }}</h2>
    <p class="mt-2 text-sm text-slate-600">
      Halaman ini akan dilengkapi pada tahap berikutnya. Gunakan tombol
      <kbd class="rounded border border-slate-300 bg-slate-100 px-1.5 py-0.5 font-mono text-xs">
        Alt+M
      </kbd>
      atau
      <kbd class="rounded border border-slate-300 bg-slate-100 px-1.5 py-0.5 font-mono text-xs">
        Alt+1..7
      </kbd>
      untuk berpindah menu tanpa mouse.
    </p>
  </section>
</template>

