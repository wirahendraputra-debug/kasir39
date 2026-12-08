<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'

const searchInput = ref<HTMLInputElement | null>(null)
const lastShortcutMessage = ref('Tekan F2, F4, atau navigasi menu dengan keyboard.')

const supabaseConfigured = Boolean(
  import.meta.env.VITE_SUPABASE_URL && import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY
)

useKeyboardShortcuts([
  {
    key: 'F2',
    label: 'Tambah',
    handler: () => {
      lastShortcutMessage.value = 'Shortcut F2 (Tambah) aktif.'
    },
  },
  {
    key: 'F4',
    label: 'Cari',
    handler: () => {
      searchInput.value?.focus()
      lastShortcutMessage.value = 'Shortcut F4 (Cari) memfokuskan kotak pencarian.'
    },
  },
  {
    key: 'Delete',
    label: 'Hapus',
    handler: () => {
      lastShortcutMessage.value = 'Shortcut Delete aktif (tidak berjalan saat kursor di input).'
    },
  },
  {
    key: 'Escape',
    label: 'Batal',
    handler: () => {
      if (document.activeElement instanceof HTMLElement) {
        document.activeElement.blur()
      }
      lastShortcutMessage.value = 'Shortcut Esc (Batal / Tutup) aktif.'
    },
  },
])

onMounted(() => {
  searchInput.value?.focus()
})
</script>

<template>
  <section class="space-y-4">
    <div class="rounded-lg border border-slate-200 bg-white p-6 shadow-sm">
      <h2 class="text-xl font-bold text-slate-900">Kasir</h2>
      <p class="mt-1 text-sm text-slate-600">
        Layout dasar, navigasi keyboard, indikator status koneksi, dan PWA siap digunakan.
      </p>

      <div class="mt-4">
        <label for="uji-fokus" class="block text-xs font-medium text-slate-700">
          Kotak Uji Fokus &amp; Shortcut (F4 untuk fokus, Delete tidak memicu hapus di sini)
        </label>
        <input
          id="uji-fokus"
          ref="searchInput"
          type="text"
          placeholder="Ketik sesuatu lalu coba tekan Delete atau Esc..."
          class="mt-1 w-full max-w-md rounded-md border border-slate-300 px-3 py-2 text-sm"
        />
      </div>

      <div class="mt-4 rounded-md bg-slate-100 p-3 text-xs text-slate-700">
        <div>
          Status <code>.env</code> Supabase:
          <span
            class="ml-1 font-semibold"
            :class="supabaseConfigured ? 'text-emerald-700' : 'text-amber-700'"
          >
            {{ supabaseConfigured ? 'Terbaca' : 'Belum diisi' }}
          </span>
        </div>
        <div class="mt-1 text-slate-600">Info shortcut: {{ lastShortcutMessage }}</div>
      </div>
    </div>
  </section>
</template>
