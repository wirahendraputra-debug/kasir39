<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import BaseModal from '@/components/BaseModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { offlineDb } from '@/lib/offlineDb'
import { supabase } from '@/lib/supabase'
import type { PaymentMethod, PaymentMethodKind } from '@/types/sale'

interface CoaCashAccount {
  id: string
  code: string
  name: string
  parent_id: string | null
  is_header: boolean
  is_active: boolean
}

const router = useRouter()
const { showToast } = useToast()

const paymentMethods = ref<PaymentMethod[]>([])
const cashAccounts = ref<CoaCashAccount[]>([])
const loading = ref(false)

const modalOpen = ref(false)
const editingMethod = ref<PaymentMethod | null>(null)
const pmCode = ref('')
const pmName = ref('')
const pmKind = ref<PaymentMethodKind>('digital')
const pmSortOrder = ref(10)
const pmAccountId = ref<string>('')
const saving = ref(false)

const accountById = computed(() => {
  const map = new Map<string, CoaCashAccount>()
  for (const acc of cashAccounts.value) {
    map.set(acc.id, acc)
  }
  return map
})

function kindLabel(kind: PaymentMethodKind): string {
  if (kind === 'tunai') return 'Tunai'
  if (kind === 'bank') return 'Bank'
  return 'Digital / QRIS'
}

async function fetchData() {
  loading.value = true
  try {
    await supabase.rpc('ensure_default_payment_methods')
    const [pmRes, accRes] = await Promise.all([
      supabase
        .from('payment_methods')
        .select('id, code, name, kind, is_active, sort_order, account_id, created_at, updated_at')
        .order('sort_order', { ascending: true })
        .order('name', { ascending: true }),
      supabase
        .from('accounts')
        .select('id, code, name, parent_id, is_header, is_active')
        .eq('is_active', true)
        .order('code', { ascending: true }),
    ])

    if (pmRes.error) {
      showToast('Gagal memuat daftar metode pembayaran.', 'error')
      return
    }

    const mappedPm: PaymentMethod[] = (pmRes.data ?? []).map((row) => ({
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
    paymentMethods.value = mappedPm
    await offlineDb.payment_methods.clear().catch(() => {})
    if (mappedPm.length > 0) {
      await offlineDb.payment_methods.bulkPut(mappedPm).catch(() => {})
    }

    if (!accRes.error && accRes.data) {
      const allAccs = accRes.data as CoaCashAccount[]
      const header1110 = allAccs.find((a) => a.code === '1110')
      cashAccounts.value = allAccs.filter(
        (a) =>
          !a.is_header &&
          ((header1110 && a.parent_id === header1110.id) || a.code.startsWith('111') || a.code.startsWith('112'))
      )
    }
  } catch {
    showToast('Gagal terhubung ke server saat memuat metode pembayaran.', 'error')
  } finally {
    loading.value = false
  }
}

function openCreateModal() {
  editingMethod.value = null
  pmCode.value = ''
  pmName.value = ''
  pmKind.value = 'digital'
  pmSortOrder.value = paymentMethods.value.length + 1
  pmAccountId.value = ''
  modalOpen.value = true
}

function openEditModal(method: PaymentMethod) {
  editingMethod.value = method
  pmCode.value = method.code
  pmName.value = method.name
  pmKind.value = method.kind
  pmSortOrder.value = method.sort_order
  pmAccountId.value = method.account_id ?? ''
  modalOpen.value = true
}

async function savePaymentMethod() {
  if (saving.value) return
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

  saving.value = true
  try {
    const accountIdVal = pmAccountId.value.trim() || null
    if (editingMethod.value) {
      const { error } = await supabase
        .from('payment_methods')
        .update({
          name: cleanName,
          kind: pmKind.value,
          sort_order: Number(pmSortOrder.value) || 0,
          account_id: accountIdVal,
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
        account_id: accountIdVal,
        is_active: true,
      })

      if (error) {
        showToast(error.message || 'Gagal menambah metode pembayaran.', 'error')
        return
      }
      showToast(`Metode "${cleanName}" ditambahkan.`, 'success')
    }

    modalOpen.value = false
    await fetchData()
  } catch {
    showToast('Gagal terhubung ke server saat menyimpan metode pembayaran.', 'error')
  } finally {
    saving.value = false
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
    await fetchData()
  } catch {
    showToast('Gagal terhubung ke server.', 'error')
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Tambah Metode',
      handler: () => {
        if (!modalOpen.value) openCreateModal()
      },
    },
    {
      key: 'Escape',
      label: 'Menu Utama',
      allowInInput: true,
      handler: () => {
        if (modalOpen.value) {
          modalOpen.value = false
          return
        }
        void router.push('/menu')
      },
    },
  ],
  [
    { keys: 'F2', label: 'Tambah Metode', action: () => openCreateModal() },
    { keys: 'Esc', label: 'Menu Utama', action: () => void router.push('/menu') },
  ]
)

onMounted(() => {
  void fetchData()
})
</script>

<template>
  <div class="mx-auto max-w-4xl space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-2">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Metode Pembayaran &amp; Mapping COA</h2>
        <p class="text-xs text-slate-600">
          Kelola metode pembayaran di layar kasir dan hubungkan langsung ke akun Kas / Bank (COA 1110).
        </p>
      </div>
      <button
        type="button"
        class="rounded-md bg-teal-600 px-4 py-2 text-xs font-semibold text-white hover:bg-teal-700"
        @click="openCreateModal"
      >
        + Tambah Metode (F2)
      </button>
    </div>

    <div class="overflow-x-auto rounded-lg border border-slate-200 bg-white shadow-sm">
      <table class="min-w-full divide-y divide-slate-200 text-xs">
        <thead class="bg-slate-100 font-semibold uppercase text-slate-700">
          <tr>
            <th class="px-3 py-2.5 text-left">Kode</th>
            <th class="px-3 py-2.5 text-left">Nama</th>
            <th class="px-3 py-2.5 text-left">Jenis</th>
            <th class="px-3 py-2.5 text-center">Urutan</th>
            <th class="px-3 py-2.5 text-left">Akun COA (Kas / Bank)</th>
            <th class="px-3 py-2.5 text-center">Status</th>
            <th class="px-3 py-2.5 text-right">Aksi</th>
          </tr>
        </thead>
        <tbody class="divide-y divide-slate-200 bg-white">
          <tr v-if="loading">
            <td colspan="7" class="px-3 py-6 text-center text-slate-500">
              Memuat metode pembayaran...
            </td>
          </tr>
          <tr v-else-if="paymentMethods.length === 0">
            <td colspan="7" class="px-3 py-6 text-center text-slate-500">
              Belum ada metode pembayaran.
            </td>
          </tr>
          <tr v-for="pm in paymentMethods" v-else :key="pm.id" class="hover:bg-slate-50">
            <td class="px-3 py-2.5 font-mono font-semibold text-slate-900">{{ pm.code }}</td>
            <td class="px-3 py-2.5 font-medium text-slate-900">{{ pm.name }}</td>
            <td class="px-3 py-2.5 text-slate-700">{{ kindLabel(pm.kind) }}</td>
            <td class="px-3 py-2.5 text-center tabular-nums text-slate-700">{{ pm.sort_order }}</td>
            <td class="px-3 py-2.5">
              <span
                v-if="pm.account_id && accountById.get(pm.account_id)"
                class="inline-flex items-center rounded bg-slate-100 px-2 py-0.5 font-medium text-slate-800"
              >
                {{ accountById.get(pm.account_id)?.code }} — {{ accountById.get(pm.account_id)?.name }}
              </span>
              <span
                v-else
                class="inline-flex items-center rounded border border-amber-200 bg-amber-50 px-2 py-0.5 text-[11px] font-medium text-amber-800"
              >
                Belum dipetakan
              </span>
            </td>
            <td class="px-3 py-2.5 text-center">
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
            <td class="px-3 py-2.5 text-right">
              <div class="inline-flex items-center gap-1.5">
                <button
                  type="button"
                  class="rounded border border-slate-300 bg-white px-2 py-1 text-[11px] font-medium text-slate-700 hover:bg-slate-100"
                  @click="openEditModal(pm)"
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

    <BaseModal
      v-model="modalOpen"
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

        <div>
          <label for="pm-coa" class="block text-xs font-medium text-slate-700">
            Akun COA Tujuan (Kas &amp; Setara Kas)
          </label>
          <select
            id="pm-coa"
            v-model="pmAccountId"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-2 text-sm text-slate-900"
          >
            <option value="">-- Belum dipetakan --</option>
            <option v-for="acc in cashAccounts" :key="acc.id" :value="acc.id">
              {{ acc.code }} — {{ acc.name }}
            </option>
          </select>
          <p class="mt-1 text-[11px] text-slate-500">
            Dipakai untuk posting jurnal penjualan otomatis ke akun kas/bank terkait.
          </p>
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-1.5 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="modalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="saving"
            class="rounded-md bg-teal-600 px-4 py-1.5 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-50"
          >
            {{ saving ? 'Menyimpan...' : 'Simpan (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>
  </div>
</template>

