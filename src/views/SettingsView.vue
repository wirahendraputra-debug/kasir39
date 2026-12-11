<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'

const router = useRouter()
const { showToast } = useToast()

const ppnDefaultRate = ref<number>(11)
const ppnAsCost = ref<boolean>(true)
const loading = ref(false)
const saving = ref(false)
const rateInput = ref<HTMLInputElement | null>(null)

async function fetchSettings() {
  loading.value = true
  try {
    const { data, error } = await supabase
      .from('app_settings')
      .select('id, ppn_default_rate, ppn_as_cost')
      .maybeSingle()

    if (error) {
      showToast('Gagal memuat pengaturan.', 'error')
      return
    }
    if (data) {
      ppnDefaultRate.value = Number(data.ppn_default_rate ?? 11)
      ppnAsCost.value = Boolean(data.ppn_as_cost)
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
        Atur tarif PPN default dan perlakuan PPN masukan terhadap modal harga beli barang.
      </p>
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

