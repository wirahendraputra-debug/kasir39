<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import DataTable, { type TableColumn } from '@/components/DataTable.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import type { Customer, CustomerPointMovement } from '@/types/customer'
import { fetchAllPages } from '@/utils/supabasePagination'

const columns: TableColumn[] = [
  { key: 'member_code', label: 'Kode Member', width: 'w-32' },
  { key: 'name', label: 'Nama Pelanggan' },
  { key: 'phone', label: 'No. HP', width: 'w-36' },
  { key: 'is_member', label: 'Status Member', width: 'w-32', align: 'center' },
  { key: 'points_balance', label: 'Saldo Poin', width: 'w-28', align: 'right' },
  { key: 'is_active', label: 'Status', width: 'w-24', align: 'center' },
]

const { showToast } = useToast()

const customers = ref<Customer[]>([])
const loading = ref(false)
const searchQuery = ref('')
const memberFilter = ref<'all' | 'member' | 'regular'>('all')
const showInactive = ref(false)
const selectedIndex = ref(0)
const searchInput = ref<HTMLInputElement | null>(null)

// Modal Tambah / Edit
const formModalOpen = ref(false)
const editingCustomer = ref<Customer | null>(null)
const formName = ref('')
const formPhone = ref('')
const formAddress = ref('')
const formIsMember = ref(true)
const formMemberCode = ref('')
const saving = ref(false)

// Modal Riwayat Poin & Belanja
const detailModalOpen = ref(false)
const detailCustomer = ref<Customer | null>(null)
const pointMovements = ref<CustomerPointMovement[]>([])
const loadingDetail = ref(false)

// Modal Konfirmasi Status
const confirmModalOpen = ref(false)
const targetCustomer = ref<Customer | null>(null)
const updatingStatus = ref(false)

const isAnyModalOpen = computed(
  () => formModalOpen.value || detailModalOpen.value || confirmModalOpen.value
)

const filteredCustomers = computed(() => {
  const kw = searchQuery.value.trim().toLowerCase()
  return customers.value.filter((c) => {
    if (!showInactive.value && !c.is_active) return false
    if (memberFilter.value === 'member' && !c.is_member) return false
    if (memberFilter.value === 'regular' && c.is_member) return false
    if (!kw) return true
    return (
      c.name.toLowerCase().includes(kw) ||
      c.phone.toLowerCase().includes(kw) ||
      c.member_code.toLowerCase().includes(kw)
    )
  })
})

watch(filteredCustomers, (list) => {
  if (list.length === 0) selectedIndex.value = -1
  else if (selectedIndex.value < 0 || selectedIndex.value >= list.length) selectedIndex.value = 0
})

function formatPoints(val: number): string {
  return new Intl.NumberFormat('id-ID', { maximumFractionDigits: 2 }).format(Number(val || 0))
}

async function fetchCustomers() {
  loading.value = true
  try {
    const rows = await fetchAllPages<Customer>((from, to) =>
      supabase
        .from('customers')
        .select('id, member_code, name, phone, address, is_member, points_balance, is_active, created_at, updated_at')
        .order('name', { ascending: true })
        .range(from, to)
    )
    customers.value = rows.map((r) => ({
      ...r,
      points_balance: Number(r.points_balance ?? 0),
    }))
  } catch {
    showToast('Gagal memuat daftar pelanggan.', 'error')
  } finally {
    loading.value = false
  }
}

function openCreateModal() {
  editingCustomer.value = null
  formName.value = ''
  formPhone.value = ''
  formAddress.value = ''
  formIsMember.value = true
  formMemberCode.value = ''
  formModalOpen.value = true
}

function openEditModal(customer: Customer) {
  editingCustomer.value = customer
  formName.value = customer.name
  formPhone.value = customer.phone
  formAddress.value = customer.address
  formIsMember.value = customer.is_member
  formMemberCode.value = customer.member_code
  formModalOpen.value = true
}

async function saveCustomer() {
  if (saving.value) return
  const name = formName.value.trim()
  if (!name) {
    showToast('Nama pelanggan wajib diisi.', 'error')
    return
  }

  saving.value = true
  try {
    const payload = {
      name,
      phone: formPhone.value.trim(),
      address: formAddress.value.trim(),
      is_member: formIsMember.value,
      member_code: formIsMember.value ? formMemberCode.value.trim() : '',
    }

    if (editingCustomer.value) {
      const { error } = await supabase
        .from('customers')
        .update(payload)
        .eq('id', editingCustomer.value.id)

      if (error) {
        showToast(
          error.code === '23505' ? 'Kode member sudah digunakan.' : error.message || 'Gagal memperbarui pelanggan.',
          'error'
        )
        return
      }
      showToast('Data pelanggan diperbarui.', 'success')
    } else {
      const { error } = await supabase.from('customers').insert(payload)
      if (error) {
        showToast(
          error.code === '23505' ? 'Kode member sudah digunakan.' : error.message || 'Gagal menambah pelanggan.',
          'error'
        )
        return
      }
      showToast('Pelanggan baru ditambahkan.', 'success')
    }

    formModalOpen.value = false
    await fetchCustomers()
  } finally {
    saving.value = false
  }
}

async function openDetailModal(customer: Customer) {
  detailCustomer.value = customer
  pointMovements.value = []
  detailModalOpen.value = true
  loadingDetail.value = true
  try {
    const { data, error } = await supabase
      .from('customer_point_movements')
      .select('id, customer_id, sale_id, type, points, note, created_at')
      .eq('customer_id', customer.id)
      .order('created_at', { ascending: false })
      .limit(30)

    if (error) {
      showToast('Gagal memuat riwayat poin.', 'error')
      return
    }
    pointMovements.value = (data ?? []).map((r) => ({
      ...r,
      points: Number(r.points),
    })) as CustomerPointMovement[]
  } finally {
    loadingDetail.value = false
  }
}

function openConfirmStatus(customer: Customer) {
  targetCustomer.value = customer
  confirmModalOpen.value = true
}

async function toggleStatus() {
  if (!targetCustomer.value || updatingStatus.value) return
  updatingStatus.value = true
  try {
    const { error } = await supabase
      .from('customers')
      .update({ is_active: !targetCustomer.value.is_active })
      .eq('id', targetCustomer.value.id)

    if (error) {
      showToast('Gagal mengubah status pelanggan.', 'error')
      return
    }
    confirmModalOpen.value = false
    showToast('Status pelanggan diperbarui.', 'success')
    await fetchCustomers()
  } finally {
    updatingStatus.value = false
  }
}

function moveSelection(delta: number) {
  const count = filteredCustomers.value.length
  if (count === 0) return
  const next = selectedIndex.value + delta
  if (next >= 0 && next < count) selectedIndex.value = next
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Tambah Pelanggan',
      handler: () => {
        if (!isAnyModalOpen.value) openCreateModal()
      },
    },
    {
      key: 'F4',
      label: 'Cari Pelanggan',
      handler: () => {
        if (!isAnyModalOpen.value) {
          searchInput.value?.focus()
          searchInput.value?.select()
        }
      },
    },
    {
      key: 'ArrowUp',
      label: 'Baris Sebelumnya',
      handler: () => {
        if (!isAnyModalOpen.value) moveSelection(-1)
      },
    },
    {
      key: 'ArrowDown',
      label: 'Baris Berikutnya',
      handler: () => {
        if (!isAnyModalOpen.value) moveSelection(1)
      },
    },
    {
      key: 'Enter',
      label: 'Edit Pelanggan',
      handler: () => {
        if (!isAnyModalOpen.value && selectedIndex.value >= 0) {
          const row = filteredCustomers.value[selectedIndex.value]
          if (row) openEditModal(row)
        }
      },
    },
  ],
  [
    { keys: 'F2', label: 'Tambah Pelanggan' },
    { keys: 'F4', label: 'Cari' },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: 'Enter', label: 'Edit Terpilih' },
    { keys: 'Esc', label: 'Tutup Modal' },
  ]
)

onMounted(fetchCustomers)
</script>

<template>
  <section class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Pelanggan &amp; Membership</h2>
        <p class="text-xs text-slate-600">
          Kelola data pelanggan, status member (diskon otomatis), dan saldo poin belanja.
        </p>
      </div>
      <button
        type="button"
        class="rounded-md bg-[#0f766e] px-4 py-2 text-sm font-semibold text-white hover:bg-[#0d655e]"
        @click="openCreateModal"
      >
        + Tambah Pelanggan (F2)
      </button>
    </div>

    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="flex flex-wrap items-center gap-2">
        <input
          ref="searchInput"
          v-model="searchQuery"
          type="text"
          placeholder="Cari nama, no. HP, atau kode member... (F4)"
          class="w-72 rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
        />
        <select
          v-model="memberFilter"
          class="rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
        >
          <option value="all">Semua Pelanggan</option>
          <option value="member">Member Saja</option>
          <option value="regular">Non-Member</option>
        </select>
      </div>

      <label class="inline-flex cursor-pointer items-center gap-2 text-xs text-slate-700">
        <input v-model="showInactive" type="checkbox" class="rounded border-slate-300" />
        <span>Tampilkan nonaktif</span>
      </label>
    </div>

    <DataTable
      v-model:selected-index="selectedIndex"
      :columns="columns"
      :rows="filteredCustomers"
      :loading="loading"
      empty-message="Belum ada data pelanggan."
      @row-activate="openEditModal"
    >
      <template #cell-member_code="{ row }">
        <span class="font-mono text-xs font-semibold text-slate-700">
          {{ row.member_code || '-' }}
        </span>
      </template>
      <template #cell-name="{ row }">
        <div class="font-semibold text-slate-900">{{ row.name }}</div>
        <div v-if="row.address" class="text-[11px] text-slate-500">{{ row.address }}</div>
      </template>
      <template #cell-is_member="{ row }">
        <span
          class="rounded-full px-2.5 py-0.5 text-[11px] font-semibold"
          :class="
            row.is_member
              ? 'bg-emerald-100 text-emerald-800'
              : 'bg-slate-100 text-slate-600'
          "
        >
          {{ row.is_member ? 'Member' : 'Umum' }}
        </span>
      </template>
      <template #cell-points_balance="{ row }">
        <span class="font-mono font-bold text-teal-800">
          {{ row.is_member ? formatPoints(row.points_balance) : '-' }}
        </span>
      </template>
      <template #cell-is_active="{ row }">
        <span
          class="rounded-full px-2.5 py-0.5 text-[11px] font-semibold"
          :class="row.is_active ? 'bg-emerald-100 text-emerald-800' : 'bg-slate-200 text-slate-600'"
        >
          {{ row.is_active ? 'Aktif' : 'Nonaktif' }}
        </span>
      </template>
      <template #actions="{ row }">
        <div class="inline-flex items-center gap-1.5">
          <button
            v-if="row.is_member"
            type="button"
            class="rounded border border-teal-200 bg-teal-50 px-2.5 py-1 text-xs font-medium text-teal-800 hover:bg-teal-100"
            @click.stop="openDetailModal(row)"
          >
            Poin
          </button>
          <button
            type="button"
            class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click.stop="openEditModal(row)"
          >
            Edit
          </button>
          <button
            type="button"
            class="rounded border px-2.5 py-1 text-xs font-medium"
            :class="
              row.is_active
                ? 'border-red-200 bg-red-50 text-red-700 hover:bg-red-100'
                : 'border-emerald-200 bg-emerald-50 text-emerald-700 hover:bg-emerald-100'
            "
            @click.stop="openConfirmStatus(row)"
          >
            {{ row.is_active ? 'Nonaktifkan' : 'Aktifkan' }}
          </button>
        </div>
      </template>
    </DataTable>

    <!-- Modal Tambah / Edit -->
    <BaseModal
      v-model="formModalOpen"
      :title="editingCustomer ? 'Edit Pelanggan' : 'Tambah Pelanggan'"
    >
      <form class="space-y-3" @submit.prevent="saveCustomer">
        <div>
          <label class="block text-xs font-semibold text-slate-700">Nama Pelanggan *</label>
          <input
            v-model="formName"
            data-autofocus
            type="text"
            placeholder="Contoh: Ibu Ani"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>
        <div>
          <label class="block text-xs font-semibold text-slate-700">No. HP / WhatsApp</label>
          <input
            v-model="formPhone"
            type="text"
            inputmode="tel"
            placeholder="0812..."
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>
        <div>
          <label class="block text-xs font-semibold text-slate-700">Alamat</label>
          <input
            v-model="formAddress"
            type="text"
            placeholder="Opsional"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <label class="flex cursor-pointer items-center gap-2 rounded-md border border-emerald-200 bg-emerald-50 p-3 text-xs font-semibold text-emerald-900">
          <input v-model="formIsMember" type="checkbox" class="h-4 w-4 rounded border-slate-300" />
          <span>Daftarkan sebagai Member (dapat diskon &amp; kumpul poin)</span>
        </label>

        <div v-if="formIsMember">
          <label class="block text-xs font-semibold text-slate-700">
            Kode Member (kosongkan untuk otomatis MBR-0001)
          </label>
          <input
            v-model="formMemberCode"
            type="text"
            placeholder="Otomatis jika dikosongkan"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 font-mono text-sm text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50"
            @click="formModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="saving"
            class="rounded-md bg-[#0f766e] px-4 py-2 text-xs font-semibold text-white hover:bg-[#0d655e] disabled:opacity-50"
          >
            {{ saving ? 'Menyimpan...' : 'Simpan (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <!-- Modal Riwayat Poin -->
    <BaseModal
      v-model="detailModalOpen"
      :title="`Riwayat Poin · ${detailCustomer?.name || ''}`"
      max-width="max-w-lg"
    >
      <div v-if="detailCustomer" class="space-y-3 text-xs">
        <div class="flex items-center justify-between rounded-md bg-emerald-50 p-3 text-emerald-900">
          <div>
            <div class="font-semibold">{{ detailCustomer.member_code || '-' }}</div>
            <div class="text-[11px]">{{ detailCustomer.phone || '-' }}</div>
          </div>
          <div class="text-right">
            <div class="text-[11px]">Saldo Poin Saat Ini</div>
            <div class="text-lg font-extrabold">{{ formatPoints(detailCustomer.points_balance) }}</div>
          </div>
        </div>

        <div v-if="loadingDetail" class="py-4 text-center text-slate-500">Memuat riwayat...</div>
        <div v-else-if="pointMovements.length === 0" class="py-4 text-center text-slate-400">
          Belum ada mutasi poin.
        </div>
        <div v-else class="max-h-64 overflow-y-auto rounded border border-slate-200 divide-y divide-slate-100">
          <div
            v-for="m in pointMovements"
            :key="m.id"
            class="flex items-center justify-between px-3 py-2"
          >
            <div>
              <div class="font-semibold text-slate-800">{{ m.note || m.type }}</div>
              <div class="text-[11px] text-slate-500">{{ m.created_at.slice(0, 16).replace('T', ' ') }}</div>
            </div>
            <span
              class="font-mono font-bold"
              :class="m.points >= 0 ? 'text-emerald-700' : 'text-red-700'"
            >
              {{ m.points > 0 ? `+${formatPoints(m.points)}` : formatPoints(m.points) }}
            </span>
          </div>
        </div>
      </div>
    </BaseModal>

    <!-- Modal Konfirmasi Status -->
    <BaseModal v-model="confirmModalOpen" title="Konfirmasi Status Pelanggan">
      <div class="space-y-4 text-sm text-slate-700">
        <p v-if="targetCustomer">
          Yakin ingin
          <strong>{{ targetCustomer.is_active ? 'menonaktifkan' : 'mengaktifkan' }}</strong>
          pelanggan <strong>{{ targetCustomer.name }}</strong>?
        </p>
        <div class="flex justify-end gap-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-xs font-semibold text-slate-700"
            @click="confirmModalOpen = false"
          >
            Batal
          </button>
          <button
            type="button"
            :disabled="updatingStatus"
            class="rounded-md bg-red-600 px-4 py-2 text-xs font-semibold text-white disabled:opacity-50"
            @click="toggleStatus"
          >
            {{ updatingStatus ? 'Memproses...' : 'Ya, Lanjutkan' }}
          </button>
        </div>
      </div>
    </BaseModal>
  </section>
</template>

