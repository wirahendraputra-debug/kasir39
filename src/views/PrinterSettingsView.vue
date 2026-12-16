<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { useOutletStore } from '@/stores/outlet'
import {
  defaultCharsForWidth,
  loadPrinterSettings,
  savePrinterSettings,
  type PaperWidthMm,
  type PrinterSettings,
  type PrinterType,
} from '@/utils/printerSettings'
import { formatReceiptText, type ReceiptPayload } from '@/utils/receiptFormatter'
import { buildRawReceiptBytes } from '@/utils/receiptFormatter'
import { isTauriRuntime, listWindowsPrinters, printRawBytes } from '@/utils/tauriPrinter'

const router = useRouter()
const outletStore = useOutletStore()
const { showToast } = useToast()

const initial = loadPrinterSettings()
const printerName = ref(initial.printerName)
const printerType = ref<PrinterType>(initial.printerType)
const paperWidth = ref<PaperWidthMm>(initial.paperWidth)
const charsPerLine = ref(initial.charsPerLine)
const marginChars = ref(initial.marginChars)
const trailingBlankLines = ref(initial.trailingBlankLines)
const autoCut = ref(initial.autoCut)

const printers = ref<string[]>([])
const loadingPrinters = ref(false)
const testingPrint = ref(false)
const printerSelectRef = ref<HTMLSelectElement | null>(null)
const isTauri = isTauriRuntime()

const currentSettings = computed<PrinterSettings>(() => ({
  printerName: printerName.value.trim(),
  printerType: printerType.value,
  paperWidth: paperWidth.value,
  charsPerLine: Math.max(16, Math.min(120, Math.round(Number(charsPerLine.value) || 32))),
  marginChars: Math.max(0, Math.min(6, Math.round(Number(marginChars.value) || 0))),
  trailingBlankLines: Math.max(0, Math.min(20, Math.round(Number(trailingBlankLines.value) || 0))),
  autoCut: autoCut.value,
}))

const sampleReceipt = computed<ReceiptPayload>(() => ({
  storeName: outletStore.profile.name || 'Kasir Warung',
  storeAddress: outletStore.profile.address || 'Jl. Contoh Warung No. 1',
  storePhone: outletStore.profile.phone || '081234567890',
  number: 'TRX-TEST-0001',
  createdAt: new Date(),
  paymentMethodName: 'Tunai',
  items: [
    {
      name: 'Indomie Goreng Spesial Jumbo Pedas',
      qty: 2,
      unit: 'pcs',
      price: 3500,
      subtotal: 7000,
    },
    {
      name: 'Teh Botol Sosro 450ml',
      qty: 1,
      unit: 'btl',
      price: 5000,
      subtotal: 5000,
    },
  ],
  total: 12000,
  paid: 20000,
  change: 8000,
}))

const previewText = computed(() =>
  formatReceiptText(
    sampleReceipt.value,
    currentSettings.value.charsPerLine,
    currentSettings.value.marginChars
  )
)

function handlePaperWidthChange(width: PaperWidthMm) {
  paperWidth.value = width
  charsPerLine.value = defaultCharsForWidth(width)
}

async function fetchPrinters() {
  if (!isTauri) return
  loadingPrinters.value = true
  try {
    printers.value = await listWindowsPrinters()
    if (!printerName.value && printers.value.length > 0) {
      printerName.value = printers.value[0]
    }
  } catch (err) {
    showToast(err instanceof Error ? err.message : 'Gagal mengambil daftar printer Windows.', 'error')
  } finally {
    loadingPrinters.value = false
  }
}

function handleSave() {
  savePrinterSettings(currentSettings.value)
  showToast('Pengaturan printer berhasil disimpan di PC ini.', 'success')
}

async function handleTestPrint() {
  if (!isTauri) {
    showToast('Test print silent hanya tersedia di aplikasi desktop Tauri.', 'info')
    return
  }
  const settings = currentSettings.value
  if (!settings.printerName) {
    showToast('Pilih nama printer terlebih dahulu.', 'error')
    printerSelectRef.value?.focus()
    return
  }

  savePrinterSettings(settings)
  testingPrint.value = true
  try {
    const bytes = buildRawReceiptBytes(sampleReceipt.value, settings)
    await printRawBytes(settings.printerName, bytes)
    showToast(`Test print berhasil dikirim ke "${settings.printerName}".`, 'success')
  } catch (err) {
    showToast(err instanceof Error ? err.message : 'Gagal mengirim test print ke printer.', 'error')
  } finally {
    testingPrint.value = false
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'Escape',
      label: 'Kembali',
      allowInInput: true,
      handler: () => router.push('/menu'),
    },
  ],
  [
    { keys: 'Enter', label: 'Simpan Pengaturan' },
    { keys: 'Esc', label: 'Kembali ke Menu', action: () => router.push('/menu') },
  ]
)

onMounted(() => {
  printerSelectRef.value?.focus()
  void fetchPrinters()
})
</script>

<template>
  <section class="mx-auto max-w-5xl space-y-5">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Pengaturan Printer</h2>
        <p class="text-xs text-slate-600">
          Pengaturan disimpan lokal di PC ini dan tetap berfungsi saat offline.
        </p>
      </div>
      <button
        type="button"
        class="rounded-lg border border-slate-300 bg-white px-3 py-1.5 text-xs font-semibold text-slate-700 hover:bg-slate-50"
        @click="router.push('/menu')"
      >
        Kembali (Esc)
      </button>
    </div>

    <div class="grid grid-cols-1 gap-5 lg:grid-cols-12">
      <!-- Form Pengaturan Printer -->
      <form
        class="space-y-4 rounded-xl border border-slate-200 bg-white p-5 shadow-sm lg:col-span-7"
        @submit.prevent="handleSave"
      >
        <div>
          <div class="mb-1 flex items-center justify-between">
            <label for="printer-name" class="text-xs font-semibold text-slate-700">
              Nama Printer Windows
            </label>
            <button
              type="button"
              :disabled="loadingPrinters || !isTauri"
              class="text-xs font-semibold text-teal-700 hover:underline disabled:opacity-50"
              @click="fetchPrinters"
            >
              {{ loadingPrinters ? 'Memuat...' : 'Muat Ulang Daftar Printer' }}
            </button>
          </div>
          <select
            id="printer-name"
            ref="printerSelectRef"
            v-model="printerName"
            class="w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
          >
            <option value="">-- Pilih Printer --</option>
            <option v-for="p in printers" :key="p" :value="p">
              {{ p }}
            </option>
            <option
              v-if="printerName && !printers.includes(printerName)"
              :value="printerName"
            >
              {{ printerName }} (tersimpan)
            </option>
          </select>
          <p v-if="!isTauri" class="mt-1 text-[11px] text-amber-700">
            Anda sedang membuka mode browser web. Daftar printer Windows hanya muncul di aplikasi desktop Tauri.
          </p>
        </div>

        <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
          <div>
            <label for="printer-type" class="mb-1 block text-xs font-semibold text-slate-700">
              Jenis Printer
            </label>
            <select
              id="printer-type"
              v-model="printerType"
              class="w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
            >
              <option value="escpos">ESC/POS (Thermal)</option>
              <option value="escp">ESC/P (Dot Matrix)</option>
            </select>
          </div>

          <div>
            <span class="mb-1 block text-xs font-semibold text-slate-700">
              Lebar Kertas
            </span>
            <div class="grid grid-cols-3 gap-2">
              <button
                v-for="w in ([58, 76, 80] as PaperWidthMm[])"
                :key="w"
                type="button"
                class="rounded-lg border px-2 py-2 text-xs font-semibold transition-colors"
                :class="
                  paperWidth === w
                    ? 'border-teal-700 bg-teal-700 text-white'
                    : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-50'
                "
                @click="handlePaperWidthChange(w)"
              >
                {{ w }} mm
              </button>
            </div>
          </div>
        </div>

        <div class="grid grid-cols-1 gap-4 sm:grid-cols-3">
          <div>
            <label for="chars-per-line" class="mb-1 block text-xs font-semibold text-slate-700">
              Karakter per Baris
            </label>
            <input
              id="chars-per-line"
              v-model.number="charsPerLine"
              type="number"
              min="16"
              max="120"
              class="w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
            />
            <p class="mt-1 text-[11px] text-slate-500">
              Default: 32 / 40 / 48.
            </p>
          </div>

          <div>
            <label for="margin-chars" class="mb-1 block text-xs font-semibold text-slate-700">
              Margin Kiri/Kanan
            </label>
            <input
              id="margin-chars"
              v-model.number="marginChars"
              type="number"
              min="0"
              max="6"
              class="w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
            />
            <p class="mt-1 text-[11px] text-slate-500">
              Spasi kiri & kanan (0–6).
            </p>
          </div>

          <div>
            <label for="trailing-blank" class="mb-1 block text-xs font-semibold text-slate-700">
              Baris Kosong Akhir
            </label>
            <input
              id="trailing-blank"
              v-model.number="trailingBlankLines"
              type="number"
              min="0"
              max="20"
              class="w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
            />
            <p class="mt-1 text-[11px] text-slate-500">
              Gulung sebelum potong (0–20).
            </p>
          </div>
        </div>

        <div>
          <span class="mb-1 block text-xs font-semibold text-slate-700">
            Potong Kertas Otomatis
          </span>
          <div class="flex gap-3">
            <label class="flex cursor-pointer items-center gap-2 rounded-lg border border-slate-200 px-3 py-2 text-xs font-semibold text-slate-700">
              <input v-model="autoCut" type="radio" :value="true" class="text-teal-700" />
              <span>Ya</span>
            </label>
            <label class="flex cursor-pointer items-center gap-2 rounded-lg border border-slate-200 px-3 py-2 text-xs font-semibold text-slate-700">
              <input v-model="autoCut" type="radio" :value="false" class="text-teal-700" />
              <span>Tidak</span>
            </label>
          </div>
        </div>

        <div class="flex flex-wrap items-center justify-end gap-2.5 border-t border-slate-100 pt-4">
          <button
            type="button"
            :disabled="testingPrint || !isTauri"
            class="rounded-lg border border-teal-700 bg-white px-4 py-2 text-xs font-semibold text-teal-800 hover:bg-teal-50 disabled:cursor-not-allowed disabled:opacity-50"
            @click="handleTestPrint"
          >
            {{ testingPrint ? 'Mencetak...' : 'Test Print' }}
          </button>
          <button
            type="submit"
            class="rounded-lg bg-teal-700 px-5 py-2 text-xs font-semibold text-white hover:bg-teal-800"
          >
            Simpan Pengaturan (Enter)
          </button>
        </div>
      </form>

      <!-- Pratinjau Struk Teks -->
      <div class="rounded-xl border border-slate-200 bg-white p-5 shadow-sm lg:col-span-5">
        <div class="mb-3 flex items-center justify-between">
          <h3 class="text-xs font-bold uppercase tracking-wider text-slate-500">
            Pratinjau Format Struk
          </h3>
          <span class="rounded bg-slate-100 px-2 py-0.5 font-mono text-[11px] text-slate-600">
            {{ currentSettings.charsPerLine }} kol · {{ printerType.toUpperCase() }}
          </span>
        </div>
        <div class="overflow-x-auto rounded-lg border border-slate-200 bg-slate-100/70 p-4">
          <pre class="mx-auto w-fit rounded border border-slate-200 bg-white px-6 py-4 font-mono text-[11px] leading-snug text-slate-900 shadow-sm">{{ previewText }}</pre>
        </div>
      </div>
    </div>
  </section>
</template>

