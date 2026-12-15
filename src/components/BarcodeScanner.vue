<script setup lang="ts">
import { onUnmounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'

interface BarcodeDetectorLike {
  detect: (source: ImageBitmapSource) => Promise<Array<{ rawValue?: string }>>
}

const props = withDefaults(
  defineProps<{
    modelValue: boolean
    title?: string
    closeOnDetect?: boolean
  }>(),
  {
    title: 'Pindai Barcode',
    closeOnDetect: true,
  }
)

const emit = defineEmits<{
  'update:modelValue': [value: boolean]
  detected: [code: string]
}>()

const videoRef = ref<HTMLVideoElement | null>(null)
const starting = ref(false)
const cameraError = ref('')
const torchSupported = ref(false)
const torchOn = ref(false)
const manualCode = ref('')
const engineLabel = ref('')

let activeStream: MediaStream | null = null
let activeTrack: MediaStreamTrack | null = null
let rafId: number | null = null
let zxingStop: (() => void) | null = null
let lastCode = ''
let lastDetectedAt = 0

function handleDetectedCode(raw: string) {
  const code = raw.trim()
  if (!code) return

  const now = Date.now()
  if (code === lastCode && now - lastDetectedAt < 1500) {
    return
  }
  lastCode = code
  lastDetectedAt = now

  if (typeof navigator !== 'undefined' && typeof navigator.vibrate === 'function') {
    try {
      navigator.vibrate(80)
    } catch {
      // Abaikan jika browser membatasi vibrate
    }
  }

  emit('detected', code)
  if (props.closeOnDetect) {
    closeScanner()
  }
}

function stopCamera() {
  if (rafId !== null) {
    cancelAnimationFrame(rafId)
    rafId = null
  }
  if (zxingStop) {
    try {
      zxingStop()
    } catch {
      // Abaikan
    }
    zxingStop = null
  }
  if (activeStream) {
    for (const track of activeStream.getTracks()) {
      track.stop()
    }
    activeStream = null
  }
  activeTrack = null
  torchSupported.value = false
  torchOn.value = false
  if (videoRef.value) {
    videoRef.value.srcObject = null
  }
}

function closeScanner() {
  stopCamera()
  emit('update:modelValue', false)
}

async function toggleTorch() {
  if (!activeTrack || !torchSupported.value) return
  const next = !torchOn.value
  try {
    await activeTrack.applyConstraints({
      advanced: [{ torch: next } as MediaTrackConstraintSet],
    })
    torchOn.value = next
  } catch {
    // Abaikan jika perangkat gagal menyalakan senter
  }
}

async function startCamera() {
  stopCamera()
  cameraError.value = ''
  starting.value = true
  engineLabel.value = ''

  if (
    typeof navigator === 'undefined' ||
    !navigator.mediaDevices ||
    typeof navigator.mediaDevices.getUserMedia !== 'function'
  ) {
    starting.value = false
    cameraError.value =
      'Kamera tidak tersedia pada browser ini. Gunakan input kode manual di bawah.'
    return
  }

  try {
    const stream = await navigator.mediaDevices.getUserMedia({
      video: { facingMode: { ideal: 'environment' } },
      audio: false,
    })

    if (!props.modelValue) {
      for (const t of stream.getTracks()) t.stop()
      return
    }

    activeStream = stream
    const tracks = stream.getVideoTracks()
    activeTrack = tracks[0] ?? null

    if (activeTrack && typeof activeTrack.getCapabilities === 'function') {
      const caps = activeTrack.getCapabilities() as MediaTrackCapabilities & { torch?: boolean }
      torchSupported.value = Boolean(caps.torch)
    }

    if (videoRef.value) {
      videoRef.value.srcObject = stream
      await videoRef.value.play()
    }

    const DetectorCtor = (
      window as unknown as {
        BarcodeDetector?: new (opts: { formats: string[] }) => BarcodeDetectorLike
      }
    ).BarcodeDetector

    if (DetectorCtor) {
      engineLabel.value = 'Native BarcodeDetector'
      const detector = new DetectorCtor({
        formats: ['ean_13', 'ean_8', 'code_128', 'code_39', 'upc_a', 'upc_e', 'qr_code'],
      })

      const scanLoop = async () => {
        if (!props.modelValue || !videoRef.value || !activeStream) return
        if (videoRef.value.readyState >= 2) {
          try {
            const found = await detector.detect(videoRef.value)
            if (found.length > 0 && found[0]?.rawValue) {
              handleDetectedCode(found[0].rawValue)
            }
          } catch {
            // Lanjutkan frame berikutnya
          }
        }
        rafId = requestAnimationFrame(() => {
          void scanLoop()
        })
      }
      rafId = requestAnimationFrame(() => {
        void scanLoop()
      })
    } else {
      // Fallback lazy-load untuk iPhone / browser tanpa BarcodeDetector
      engineLabel.value = 'ZXing Fallback'
      const { BrowserMultiFormatReader } = await import('@zxing/browser')
      const reader = new BrowserMultiFormatReader()
      if (!props.modelValue || !videoRef.value) return

      const controls = await reader.decodeFromVideoElement(
        videoRef.value,
        (result) => {
          if (result) {
            handleDetectedCode(result.getText())
          }
        }
      )
      zxingStop = () => controls.stop()
    }
  } catch (err) {
    const name = err instanceof DOMException ? err.name : ''
    if (name === 'NotAllowedError' || name === 'PermissionDeniedError') {
      cameraError.value =
        'Izin kamera ditolak. Izinkan akses kamera di pengaturan browser, atau masukkan kode secara manual.'
    } else if (name === 'NotFoundError' || name === 'DevicesNotFoundError') {
      cameraError.value =
        'Kamera belakang tidak ditemukan pada perangkat ini. Gunakan input kode manual di bawah.'
    } else {
      cameraError.value =
        'Gagal membuka kamera. Pastikan kamera tidak sedang dipakai aplikasi lain atau gunakan input manual.'
    }
    stopCamera()
  } finally {
    starting.value = false
  }
}

function submitManualCode() {
  const code = manualCode.value.trim()
  if (!code) return
  manualCode.value = ''
  handleDetectedCode(code)
}

watch(
  () => props.modelValue,
  (open) => {
    if (open) {
      lastCode = ''
      lastDetectedAt = 0
      void startCamera()
    } else {
      stopCamera()
    }
  }
)

onUnmounted(() => {
  stopCamera()
})
</script>

<template>
  <BaseModal :model-value="modelValue" :title="title" @update:model-value="closeScanner">
    <div class="space-y-3">
      <p class="text-xs text-slate-600">
        Arahkan kamera belakang ke barcode kemasan barang. Aplikasi membutuhkan izin kamera hanya untuk membaca kode barcode.
      </p>

      <div class="relative overflow-hidden rounded-xl bg-slate-950 aspect-[4/3]">
        <video
          ref="videoRef"
          playsinline
          muted
          class="h-full w-full object-cover"
        />

        <!-- Bingkai panduan pindai -->
        <div
          v-if="!cameraError"
          class="pointer-events-none absolute inset-0 flex items-center justify-center"
        >
          <div class="h-32 w-64 rounded-xl border-2 border-emerald-400/90 shadow-[0_0_0_9999px_rgba(0,0,0,0.35)]" />
        </div>

        <div
          v-if="starting"
          class="absolute inset-0 flex items-center justify-center bg-slate-950/75 px-4 text-center text-xs font-medium text-white"
        >
          Membuka kamera belakang...
        </div>

        <div
          v-if="cameraError"
          class="absolute inset-0 flex flex-col items-center justify-center bg-slate-900/95 px-5 text-center text-xs text-red-200 space-y-3"
        >
          <p>{{ cameraError }}</p>
          <button
            type="button"
            class="min-h-[44px] rounded-xl bg-white/15 px-4 py-2 text-xs font-semibold text-white active:bg-white/25"
            @click="startCamera"
          >
            Coba Buka Kamera Lagi
          </button>
        </div>
      </div>

      <div class="flex items-center justify-between gap-2">
        <button
          v-if="torchSupported"
          type="button"
          class="min-h-[44px] flex-1 rounded-xl border px-3 text-xs font-semibold"
          :class="
            torchOn
              ? 'border-amber-500 bg-amber-100 text-amber-900'
              : 'border-slate-300 bg-white text-slate-700'
          "
          @click="toggleTorch"
        >
          {{ torchOn ? 'Matikan Senter' : 'Nyalakan Senter' }}
        </button>
        <span v-else class="text-[11px] text-slate-400">
          {{ engineLabel || 'Siap memindai' }}
        </span>

        <button
          type="button"
          class="min-h-[44px] rounded-xl border border-slate-300 bg-white px-4 text-xs font-semibold text-slate-700 active:bg-slate-100"
          @click="closeScanner"
        >
          Tutup Kamera
        </button>
      </div>

      <!-- Cadangan Input Manual -->
      <form class="border-t border-slate-200 pt-3" @submit.prevent="submitManualCode">
        <label class="mb-1 block text-xs font-semibold text-slate-700">
          Atau Ketik Kode Barcode Manual
        </label>
        <div class="flex gap-2">
          <input
            v-model="manualCode"
            type="text"
            autocomplete="off"
            inputmode="text"
            placeholder="Ketik kode / barcode..."
            class="min-h-[44px] flex-1 rounded-xl border border-slate-300 px-3 text-base text-slate-900"
          />
          <button
            type="submit"
            class="min-h-[44px] rounded-xl bg-teal-700 px-4 text-sm font-semibold text-white active:bg-teal-800"
          >
            Pakai
          </button>
        </div>
      </form>
    </div>
  </BaseModal>
</template>

