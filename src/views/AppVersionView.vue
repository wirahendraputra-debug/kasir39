<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useAppUpdate } from '@/composables/useAppUpdate'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'

const appVersion = __APP_VERSION__
const buildTimeFormatted = new Date(__BUILD_TIME__).toLocaleString('id-ID', {
  timeZone: 'Asia/Makassar',
  dateStyle: 'medium',
  timeStyle: 'short',
})

const { needRefresh, checking, checkForUpdate, applyUpdate } = useAppUpdate()
const { showToast } = useToast()
const checkBtn = ref<HTMLButtonElement | null>(null)
const lastCheckedAt = ref('')

async function handleCheckUpdate() {
  try {
    const hasUpdate = await checkForUpdate()
    lastCheckedAt.value = new Date().toLocaleTimeString('id-ID', {
      timeZone: 'Asia/Makassar',
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
    })
    if (hasUpdate) {
      showToast('Versi baru tersedia! Klik Muat Ulang untuk memperbarui.', 'info', 5000)
    } else {
      showToast('Aplikasi sudah menggunakan versi terbaru.', 'success')
    }
  } catch {
    showToast('Gagal memeriksa pembaruan. Periksa koneksi internet Anda.', 'error')
  }
}

async function handleApplyUpdate() {
  await applyUpdate()
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Cek Update',
      handler: () => handleCheckUpdate(),
    },
  ],
  [
    { keys: 'F2', label: 'Cek Update', action: () => handleCheckUpdate() },
    { keys: 'Enter', label: 'Muat Ulang / Update', action: () => handleApplyUpdate() },
  ]
)

onMounted(() => {
  checkBtn.value?.focus()
})
</script>

<template>
  <section class="mx-auto max-w-xl space-y-4">
    <div>
      <h2 class="text-xl font-bold text-slate-900">Versi &amp; Pembaruan Aplikasi</h2>
      <p class="text-xs text-slate-600">
        Periksa versi aplikasi saat ini dan muat ulang untuk mengambil versi terbaru.
      </p>
    </div>

    <div class="space-y-4 rounded-lg border border-slate-200 bg-white p-6 shadow-sm">
      <div class="grid grid-cols-1 gap-3 rounded-md bg-slate-50 p-4 text-sm sm:grid-cols-2">
        <div>
          <div class="text-xs text-slate-500">Versi Aplikasi</div>
          <div class="mt-0.5 font-mono text-base font-bold text-slate-900">v{{ appVersion }}</div>
        </div>
        <div>
          <div class="text-xs text-slate-500">Waktu Build (WITA)</div>
          <div class="mt-0.5 text-sm font-semibold text-slate-800">{{ buildTimeFormatted }}</div>
        </div>
      </div>

      <div
        class="rounded-md border px-4 py-3 text-sm"
        :class="
          needRefresh
            ? 'border-amber-300 bg-amber-50 text-amber-900'
            : 'border-emerald-200 bg-emerald-50 text-emerald-900'
        "
      >
        <div class="font-semibold">
          {{
            needRefresh
              ? 'Pembaruan tersedia! Silakan klik Muat Ulang / Update.'
              : 'Aplikasi siap digunakan (versi terbaru).'
          }}
        </div>
        <div v-if="lastCheckedAt" class="mt-0.5 text-xs opacity-80">
          Terakhir diperiksa pukul {{ lastCheckedAt }}
        </div>
      </div>

      <div class="flex flex-wrap items-center gap-3 pt-1">
        <button
          ref="checkBtn"
          type="button"
          :disabled="checking"
          class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-semibold text-slate-700 hover:bg-slate-100 disabled:opacity-50"
          @click="handleCheckUpdate"
        >
          {{ checking ? 'Memeriksa...' : 'Cek Update (F2)' }}
        </button>

        <button
          type="button"
          class="rounded-md px-5 py-2 text-sm font-semibold text-white"
          :class="
            needRefresh
              ? 'bg-emerald-600 hover:bg-emerald-700'
              : 'bg-blue-600 hover:bg-blue-700'
          "
          @click="handleApplyUpdate"
        >
          {{ needRefresh ? 'Update & Muat Ulang Sekarang' : 'Muat Ulang Aplikasi' }}
        </button>
      </div>
    </div>
  </section>
</template>

