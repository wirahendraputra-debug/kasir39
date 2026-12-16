<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import BaseModal from '@/components/BaseModal.vue'
import { useDevice, type DisplayModePreference } from '@/composables/useDevice'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { offlineDb } from '@/lib/offlineDb'
import { supabase } from '@/lib/supabase'
import type { PaymentMethod, PaymentMethodKind } from '@/types/sale'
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

// Metode Pembayaran
const paymentMethods = ref<PaymentMethod[]>([])
const loadingMethods = ref(false)
const pmModalOpen = ref(false)
const editingMethod = ref<PaymentMethod | null>(null)
const pmCode = ref('')
const pmName = ref('')
const pmKind = ref<PaymentMethodKind>('digital')
const pmSortOrder = ref(10)
const savingMethod = ref(false)

function kindLabel(kind: PaymentMethodKind): string {
  if (kind === 'tunai') return 'Tunai'
  if (kind === 'bank') return 'Bank'
  return 'Digital / QRIS'
}

async function fetchPaymentMethods() {
  loadingMethods.value = true
  try {
    await supabase.rpc('ensure_default_payment_methods')
    const { data, error } = await supabase
      .from('payment_methods')
      .select('id, code, name, kind, is_active, sort_order, account_id, created_at, updated_at')
      .order('sort_order', { ascending: true })
      .order('name', { ascending: true })

    if (error) {
      showToast('Gagal memuat daftar metode pembayaran.', 'error')
      return
    }

    const mapped: PaymentMethod[] = (data ?? []).map((row) => ({
      id: String(row.id),
      code: String(row.code),
      name: String(row.name),
      kind: (row.kind as PaymentMethodKind) || 'tunai',
      is_active: Boolean(row.is_active),
      sort_order: Number(row.sort_order ?? 0),
      account_id: row.account_id ? String(row.account_id) : null,
      created_at: String(row.created_at),
      updated_at: row.updated_at ? String(row.updated_at) : String(row.created_at),
    }))
    paymentMethods.value = mapped
    if (mapped.length > 0) {
      await offlineDb.payment_methods.bulkPut(mapped)
    }
  } catch {
    showToast('Gagal terhubung ke server saat memuat metode pembayaran.', 'error')
  } finally {
    loadingMethods.value = false
  }
}

function openCreateMethodModal() {
  editingMethod.value = null
  pmCode.value = ''
  pmName.value = ''
  pmKind.value = 'digital'
  pmSortOrder.value = paymentMethods.value.length + 1
  pmModalOpen.value = true
}

function openEditMethodModal(method: PaymentMethod) {
  editingMethod.value = method
  pmCode.value = method.code
  pmName.value = method.name
  pmKind.value = method.kind
  pmSortOrder.value = method.sort_order
  pmModalOpen.value = true
}

async function savePaymentMethod() {
  if (savingMethod.value) return
  const cleanCode = pmCode.value.trim().toLowerCase().replace(/\s+/g, '_')
  const cleanName = pmName.value.trim()

  if (!cleanCode) {
    showToast('Kode metode pembayaran wajib diisi.', 'error')
    return
  }
  if (!cleanName) {
    showToast('Nama metode pembayaran wajib diisi.', 'error')
    return
  }

  savingMethod.value = true
  try {
    if (editingMethod.value) {
      const { error } = await supabase
        .from('payment_methods')
        .update({
          name: cleanName,
          kind: pmKind.value,
          sort_order: Number(pmSortOrder.value) || 0,
          updated_at: new Date().toISOString(),
        })
        .eq('id', editingMethod.value.id)

      if (error) {
        showToast(error.message || 'Gagal memperbarui metode pembayaran.', 'error')
        return
      }
      showToast(`Metode "${cleanName}" diperbarui.`, 'success')
    } else {
      const { error } = await supabase.from('payment_methods').insert({
        code: cleanCode,
        name: cleanName,
        kind: pmKind.value,
        sort_order: Number(pmSortOrder.value) || 0,
        is_active: true,
      })

      if (error) {
        showToast(error.message || 'Gagal menambah metode pembayaran.', 'error')
        return
      }
      showToast(`Metode "${cleanName}" ditambahkan.`, 'success')
    }

    pmModalOpen.value = false
    await fetchPaymentMethods()
  } catch {
    showToast('Gagal terhubung ke server saat menyimpan metode pembayaran.', 'error')
  } finally {
    savingMethod.value = false
  }
}

async function toggleMethodActive(method: PaymentMethod) {
  if (method.code === 'tunai') {
    showToast('Metode Tunai adalah metode utama kasir dan tidak bisa dinonaktifkan.', 'error')
    return
  }
  try {
    const { error } = await supabase
      .from('payment_methods')
      .update({
        is_active: !method.is_active,
        updated_at: new Date().toISOString(),
      })
      .eq('id', method.id)

    if (error) {
      showToast(error.message || 'Gagal mengubah status metode pembayaran.', 'error')
      return
    }
    showToast(
      !method.is_active
        ? `Metode "${method.name}" diaktifkan.`
        : `Metode "${method.name}" dinonaktifkan.`,
      'success'
    )
    await fetchPaymentMethods()
  } catch {
    showToast('Gagal terhubung ke server.', 'error')
  }
}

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
  await Promise.all([fetchSettings(), fetchPaymentMethods()])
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

    <!-- Pengaturan Metode Pembayaran -->
    <div class="space-y-3 rounded-lg border border-slate-200 bg-white p-5 shadow-sm">
      <div class="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h3 class="text-base font-bold text-slate-900">Metode Pembayaran Kasir</h3>
          <p class="text-xs text-slate-600">
            Kelola metode pembayaran yang muncul di layar bayar kasir (Tunai, QRIS, Transfer Bank, dll.).
          </p>
        </div>
        <button
          type="button"
          class="rounded-md bg-teal-600 px-3.5 py-1.5 text-xs font-semibold text-white hover:bg-teal-700"
          @click="openCreateMethodModal"
        >
          + Tambah Metode
        </button>
      </div>

      <div class="overflow-x-auto rounded-md border border-slate-200">
        <table class="min-w-full divide-y divide-slate-200 text-xs">
          <thead class="bg-slate-100 font-semibold uppercase text-slate-700">
            <tr>
              <th class="px-3 py-2 text-left">Kode</th>
              <th class="px-3 py-2 text-left">Nama</th>
              <th class="px-3 py-2 text-left">Jenis</th>
              <th class="px-3 py-2 text-center">Urutan</th>
              <th class="px-3 py-2 text-center">Status</th>
              <th class="px-3 py-2 text-right">Aksi</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-if="loadingMethods">
              <td colspan="6" class="px-3 py-5 text-center text-slate-500">
                Memuat metode pembayaran...
              </td>
            </tr>
            <tr v-else-if="paymentMethods.length === 0">
              <td colspan="6" class="px-3 py-5 text-center text-slate-500">
                Belum ada metode pembayaran.
              </td>
            </tr>
            <tr v-for="pm in paymentMethods" v-else :key="pm.id" class="hover:bg-slate-50">
              <td class="px-3 py-2 font-mono font-semibold text-slate-900">{{ pm.code }}</td>
              <td class="px-3 py-2 font-medium text-slate-900">{{ pm.name }}</td>
              <td class="px-3 py-2 text-slate-700">{{ kindLabel(pm.kind) }}</td>
              <td class="px-3 py-2 text-center tabular-nums text-slate-700">{{ pm.sort_order }}</td>
              <td class="px-3 py-2 text-center">
                <span
                  class="inline-flex rounded-full border px-2 py-0.5 text-[11px] font-medium"
                  :class="
                    pm.is_active
                      ? 'border-emerald-200 bg-emerald-100 text-emerald-800'
                      : 'border-slate-300 bg-slate-200 text-slate-700'
                  "
                >
                  {{ pm.is_active ? 'Aktif' : 'Nonaktif' }}
                </span>
              </td>
              <td class="px-3 py-2 text-right">
                <div class="inline-flex items-center gap-1.5">
                  <button
                    type="button"
                    class="rounded border border-slate-300 bg-white px-2 py-1 text-[11px] font-medium text-slate-700 hover:bg-slate-100"
                    @click="openEditMethodModal(pm)"
                  >
                    Edit
                  </button>
                  <button
                    v-if="pm.code !== 'tunai'"
                    type="button"
                    class="rounded border px-2 py-1 text-[11px] font-medium"
                    :class="
                      pm.is_active
                        ? 'border-red-200 bg-red-50 text-red-700 hover:bg-red-100'
                        : 'border-emerald-200 bg-emerald-50 text-emerald-700 hover:bg-emerald-100'
                    "
                    @click="toggleMethodActive(pm)"
                  >
                    {{ pm.is_active ? 'Nonaktifkan' : 'Aktifkan' }}
                  </button>
                </div>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <BaseModal
      v-model="pmModalOpen"
      :title="editingMethod ? `Edit Metode ${editingMethod.name}` : 'Tambah Metode Pembayaran'"
    >
      <form class="space-y-3.5" @submit.prevent="savePaymentMethod">
        <div>
          <label for="pm-code" class="block text-xs font-medium text-slate-700">Kode</label>
          <input
            id="pm-code"
            v-model="pmCode"
            type="text"
            :disabled="Boolean(editingMethod)"
            placeholder="Contoh: edc_bca"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 font-mono text-sm text-slate-900 disabled:bg-slate-100"
          />
        </div>

        <div>
          <label for="pm-name" class="block text-xs font-medium text-slate-700">Nama Tampilan</label>
          <input
            id="pm-name"
            v-model="pmName"
            data-autofocus
            type="text"
            placeholder="Contoh: EDC BCA"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div class="grid grid-cols-2 gap-3">
          <div>
            <label for="pm-kind" class="block text-xs font-medium text-slate-700">Jenis</label>
            <select
              id="pm-kind"
              v-model="pmKind"
              :disabled="editingMethod?.code === 'tunai'"
              class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-2 text-sm text-slate-900 disabled:bg-slate-100"
            >
              <option value="tunai">Tunai</option>
              <option value="digital">Digital / QRIS</option>
              <option value="bank">Bank / Transfer</option>
            </select>
          </div>

          <div>
            <label for="pm-order" class="block text-xs font-medium text-slate-700">Urutan</label>
            <input
              id="pm-order"
              v-model.number="pmSortOrder"
              type="number"
              min="0"
              step="1"
              class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-right text-sm text-slate-900"
            />
          </div>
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
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-1.5 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="pmModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="savingMethod"
            class="rounded-md bg-teal-600 px-4 py-1.5 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-50"
          >
            {{ savingMethod ? 'Menyimpan...' : 'Simpan (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>
  </div>
</template>

