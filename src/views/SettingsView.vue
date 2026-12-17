<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useDevice, type DisplayModePreference } from '@/composables/useDevice'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import {
  loadDefaultCashierMode,
  saveDefaultCashierMode,
  type DefaultCashierMode,
} from '@/utils/cashierPreferences'

const router = useRouter()
const { displayMode, setDisplayMode } = useDevice()
const { showToast } = useToast()

const defaultCashierMode = ref<DefaultCashierMode>(loadDefaultCashierMode())

function changeDefaultCashierMode(mode: DefaultCashierMode) {
  defaultCashierMode.value = mode
  saveDefaultCashierMode(mode)
  showToast(
    `Tampilan kasir default diatur ke ${mode === 'quick' ? 'Kasir Cepat' : 'Retail'}.`,
    'success'
  )
}

const ppnDefaultRate = ref<number>(11)
const ppnAsCost = ref<boolean>(true)
const memberDiscountPercent = ref<number>(0)
const pointsEarnPerAmount = ref<number>(10000)
const pointsRedeemValue = ref<number>(100)
const loading = ref(false)
const saving = ref(false)
const rateInput = ref<HTMLInputElement | null>(null)

async function fetchSettings() {
  loading.value = true
  try {
    const { data, error } = await supabase
      .from('app_settings')
      .select('id, ppn_default_rate, ppn_as_cost, member_discount_percent, points_earn_per_amount, points_redeem_value')
      .maybeSingle()

    if (error) {
      showToast('Gagal memuat pengaturan.', 'error')
      return
    }
    if (data) {
      ppnDefaultRate.value = Number(data.ppn_default_rate ?? 11)
      ppnAsCost.value = Boolean(data.ppn_as_cost)
      memberDiscountPercent.value = Number(data.member_discount_percent ?? 0)
      pointsEarnPerAmount.value = Number(data.points_earn_per_amount ?? 10000)
      pointsRedeemValue.value = Number(data.points_redeem_value ?? 100)
    }
  } catch {
    showToast('Gagal terhubung ke server saat memuat pengaturan.', 'error')
  } finally {
    loading.value = false
  }
}

async function saveSettings() {
  if (saving.value) return
  const rate = Number(ppnDefaultRate.value)
  if (Number.isNaN(rate) || rate < 0 || rate > 100) {
    showToast('Tarif PPN default harus antara 0 sampai 100.', 'error')
    rateInput.value?.focus()
    return
  }

  saving.value = true
  try {
    const { data: userData } = await supabase.auth.getUser()
    const ownerId = userData.user?.id
    if (!ownerId) {
      showToast('Sesi login tidak valid.', 'error')
      return
    }

    const { error } = await supabase.from('app_settings').upsert(
      {
        owner_id: ownerId,
        ppn_default_rate: rate,
        ppn_as_cost: ppnAsCost.value,
        member_discount_percent: Math.max(0, Math.min(100, Number(memberDiscountPercent.value || 0))),
        points_earn_per_amount: Math.max(0, Number(pointsEarnPerAmount.value || 0)),
        points_redeem_value: Math.max(0, Number(pointsRedeemValue.value || 0)),
        updated_at: new Date().toISOString(),
      },
      { onConflict: 'owner_id' }
    )

    if (error) {
      showToast(error.message || 'Gagal menyimpan pengaturan.', 'error')
      return
    }

    showToast('Pengaturan PPN berhasil disimpan.', 'success')
  } catch {
    showToast('Gagal terhubung ke server saat menyimpan pengaturan.', 'error')
  } finally {
    saving.value = false
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Simpan',
      allowInInput: true,
      handler: () => {
        void saveSettings()
      },
    },
    {
      key: 'Escape',
      label: 'Menu Utama',
      allowInInput: true,
      handler: () => {
        void router.push('/menu')
      },
    },
  ],
  [
    { keys: 'Enter / F2', label: 'Simpan Pengaturan' },
    { keys: 'Esc', label: 'Menu Utama' },
  ]
)

onMounted(async () => {
  await fetchSettings()
  rateInput.value?.focus()
})
</script>

<template>
  <div class="mx-auto max-w-xl space-y-4">
    <div>
      <h2 class="text-xl font-bold text-slate-900">Pengaturan</h2>
      <p class="text-xs text-slate-600">
        Atur tarif PPN default, perlakuan PPN masukan terhadap modal harga beli barang, dan mode tampilan.
      </p>
    </div>

    <div class="rounded-lg border border-slate-200 bg-white p-5 shadow-sm space-y-2">
      <h3 class="text-sm font-bold text-slate-900">Mode Tampilan</h3>
      <p class="text-xs text-slate-600">
        Pilih Otomatis agar sistem menyesuaikan ukuran layar, atau paksa Tampilan HP / Desktop.
      </p>
      <div class="flex flex-wrap gap-2 pt-1">
        <button
          v-for="opt in [
            { value: 'auto', label: 'Otomatis' },
            { value: 'mobile', label: 'Tampilan HP' },
            { value: 'desktop', label: 'Tampilan Desktop' },
          ]"
          :key="opt.value"
          type="button"
          class="rounded-md border px-3 py-1.5 text-xs font-semibold"
          :class="
            displayMode === opt.value
              ? 'border-teal-700 bg-teal-700 text-white'
              : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-50'
          "
          @click="setDisplayMode(opt.value as DisplayModePreference)"
        >
          {{ opt.label }}
        </button>
      </div>
    </div>

    <div class="space-y-2 rounded-lg border border-slate-200 bg-white p-5 shadow-sm">
      <div class="text-sm font-semibold text-slate-900">Tampilan Kasir Default</div>
      <p class="text-xs text-slate-600">
        Pilih tampilan kasir utama di perangkat ini: <strong>Retail</strong> (scan barcode) atau
        <strong>Kasir Cepat</strong> (tombol produk sentuh/mouse tanpa scanner).
      </p>
      <div class="flex flex-wrap gap-2 pt-1">
        <button
          v-for="opt in [
            { value: 'retail', label: 'Kasir Retail' },
            { value: 'quick', label: 'Kasir Cepat' },
          ]"
          :key="opt.value"
          type="button"
          class="rounded-md border px-3 py-1.5 text-xs font-semibold"
          :class="
            defaultCashierMode === opt.value
              ? 'border-teal-700 bg-teal-700 text-white'
              : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-50'
          "
          @click="changeDefaultCashierMode(opt.value as DefaultCashierMode)"
        >
          {{ opt.label }}
        </button>
      </div>
    </div>

    <form
      class="space-y-4 rounded-lg border border-slate-200 bg-white p-5 shadow-sm"
      @submit.prevent="saveSettings"
    >
      <div v-if="loading" class="py-4 text-center text-xs text-slate-500">
        Memuat pengaturan...
      </div>

      <template v-else>
        <div>
          <label for="setting-ppn-rate" class="block text-sm font-medium text-slate-700">
            Tarif PPN Default (%)
          </label>
          <input
            id="setting-ppn-rate"
            ref="rateInput"
            v-model.number="ppnDefaultRate"
            type="number"
            min="0"
            max="100"
            step="0.01"
            class="mt-1 w-40 rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
          <p class="mt-1 text-xs text-slate-500">
            Dipakai sebagai tarif PPN bawaan saat membuat nota barang masuk baru (0 - 100%).
          </p>
        </div>

        <div class="rounded-md border border-slate-200 bg-slate-50 p-3">
          <label class="flex cursor-pointer items-start gap-2.5 text-sm text-slate-800">
            <input
              v-model="ppnAsCost"
              type="checkbox"
              class="mt-0.5 h-4 w-4 rounded border-slate-300 text-teal-600"
            />
            <span>
              <strong class="block">PPN masukan ikut menjadi modal barang</strong>
              <span class="text-xs text-slate-600">
                Jika dicentang, harga beli produk dihitung termasuk PPN. Jika tidak dicentang, modal barang dihitung dari DPP saja.
              </span>
            </span>
          </label>
        </div>

        <div class="space-y-3 rounded-md border border-emerald-200 bg-emerald-50/50 p-3.5">
          <div class="text-sm font-bold text-emerald-950">Pengaturan Membership &amp; Poin</div>
          <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
            <div>
              <label class="block text-xs font-medium text-slate-700">Diskon Member (%)</label>
              <input
                v-model.number="memberDiscountPercent"
                type="number"
                min="0"
                max="100"
                step="0.1"
                class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
              />
            </div>
            <div>
              <label class="block text-xs font-medium text-slate-700">Belanja per 1 Poin (Rp)</label>
              <input
                v-model.number="pointsEarnPerAmount"
                type="number"
                min="0"
                step="500"
                class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
              />
            </div>
            <div>
              <label class="block text-xs font-medium text-slate-700">Nilai Tukar 1 Poin (Rp)</label>
              <input
                v-model.number="pointsRedeemValue"
                type="number"
                min="0"
                step="10"
                class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
              />
            </div>
          </div>
          <p class="text-[11px] text-slate-600">
            Contoh: Diskon 5%, belanja Rp 10.000 dapat 1 poin, 1 poin bernilai potongan Rp 100. Isi 0 jika ingin menonaktifkan salah satunya.
          </p>
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="submit"
            :disabled="saving"
            class="rounded-md bg-teal-600 px-5 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-50"
          >
            {{ saving ? 'Menyimpan...' : 'Simpan Pengaturan (F2)' }}
          </button>
        </div>
      </template>
    </form>
  </div>
</template>

