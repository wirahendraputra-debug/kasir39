<script setup lang="ts">
const supabaseConfigured = Boolean(
  import.meta.env.VITE_SUPABASE_URL && import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY
)
</script>

<template>
  <main class="flex min-h-screen items-center justify-center p-6">
    <div class="w-full max-w-md rounded-lg border border-slate-200 bg-white p-6 shadow-sm">
      <h1 class="text-2xl font-bold text-slate-900">Kasir Warung</h1>
      <p class="mt-2 text-sm text-slate-600">
        Project dasar Vue 3, Vite, TypeScript, Vue Router, Pinia, Tailwind CSS v3, dan Supabase
        sudah siap.
      </p>
      <div class="mt-4 rounded-md bg-slate-100 p-3 text-xs text-slate-700">
        Status konfigurasi <code>.env</code> Supabase:
        <span
          class="ml-1 font-semibold"
          :class="supabaseConfigured ? 'text-emerald-700' : 'text-amber-700'"
        >
          {{ supabaseConfigured ? 'Terbaca' : 'Belum diisi' }}
        </span>
      </div>
    </div>
  </main>
</template>

