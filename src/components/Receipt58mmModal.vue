<script setup lang="ts">
import { computed, ref } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import { useOutletStore } from '@/stores/outlet'
import type { ReceiptData } from '@/types/sale'

const props = defineProps<{
  modelValue: boolean
  receipt: ReceiptData | null
  silentPrint?: boolean
  printing?: boolean
  printFailed?: boolean
}>()

const emit = defineEmits<{
  'update:modelValue': [value: boolean]
  reprint: []
}>()

const outletStore = useOutletStore()

const isOpen = computed({
  get: () => props.modelValue,
  set: (val: boolean) => emit('update:modelValue', val),
})

function formatNumber(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    maximumFractionDigits: 0,
  }).format(value)
}

function formatDateTime(iso: string): string {
  return new Date(iso).toLocaleString('id-ID', {
    dateStyle: 'short',
    timeStyle: 'short',
  })
}

const cancelBtn = ref<HTMLButtonElement | null>(null)
const printBtn = ref<HTMLButtonElement | null>(null)

function handleButtonsKeyDown(event: KeyboardEvent) {
  if (event.key === 'ArrowLeft') {
    event.preventDefault()
    cancelBtn.value?.focus()
  } else if (event.key === 'ArrowRight') {
    event.preventDefault()
    printBtn.value?.focus()
  }
}

function paymentMethodLabel(code?: string, name?: string): string {
  if (name) return name
  if (code === 'qris') return 'QRIS'
  if (code === 'transfer') return 'Transfer Bank'
  return 'Tunai'
}

function handlePrint() {
  if (props.silentPrint) {
    if (props.printing) return
    emit('reprint')
    return
  }
  window.print()
  isOpen.value = false
}
</script>

<template>
  <BaseModal
    v-model="isOpen"
    :title="printFailed ? 'Cetak Struk Gagal' : 'Cetak Struk 58mm?'"
    max-width="max-w-xs"
  >
    <div v-if="receipt" class="space-y-3">
      <div class="rounded-md bg-emerald-50 px-3 py-2 text-center text-xs text-emerald-900">
        <div>Kembalian:</div>
        <div class="text-lg font-extrabold text-emerald-700">
          Rp {{ formatNumber(receipt.change) }}
        </div>
      </div>

      <div class="mx-auto w-[58mm] rounded border border-slate-300 bg-white p-2 font-mono text-[11px] leading-tight text-black">
        <div class="text-center">
          <img
            v-if="outletStore.profile.logo_url"
            :src="outletStore.profile.logo_url"
            alt="Logo"
            class="mx-auto mb-1 max-h-12 max-w-[65%] object-contain"
          />
          <div class="text-xs font-bold uppercase">{{ outletStore.profile.name }}</div>
          <div v-if="outletStore.profile.address" class="text-[10px]">
            {{ outletStore.profile.address }}
          </div>
          <div v-if="outletStore.profile.phone" class="text-[10px]">
            Telp: {{ outletStore.profile.phone }}
          </div>
          <div class="mt-0.5 text-[10px]">{{ receipt.number }}</div>
          <div class="text-[10px]">{{ formatDateTime(receipt.createdAt) }}</div>
          <div
            v-if="receipt.status === 'void'"
            class="mt-1 border border-black py-0.5 text-[10px] font-bold"
          >
            *** TRANSAKSI BATAL ***
          </div>
        </div>

        <div class="my-1.5 border-t border-dashed border-black" />

        <div class="space-y-1">
          <div v-for="(item, idx) in receipt.items" :key="idx">
            <div class="font-semibold">{{ item.name }}</div>
            <div class="flex justify-between">
              <span>{{ item.qty }} {{ item.unit }} x {{ formatNumber(item.price) }}</span>
              <span>{{ formatNumber(item.subtotal) }}</span>
            </div>
          </div>
        </div>

        <div class="my-1.5 border-t border-dashed border-black" />

        <div class="space-y-0.5">
          <div v-if="receipt.customerName" class="flex justify-between">
            <span>PELANGGAN</span>
            <span>{{ receipt.customerName }}{{ receipt.memberCode ? ` (${receipt.memberCode})` : '' }}</span>
          </div>
          <div v-if="receipt.memberDiscountAmount && receipt.memberDiscountAmount > 0" class="flex justify-between">
            <span>DISK. MEMBER</span>
            <span>-{{ formatNumber(receipt.memberDiscountAmount) }}</span>
          </div>
          <div v-if="receipt.pointsDiscountAmount && receipt.pointsDiscountAmount > 0" class="flex justify-between">
            <span>TUKAR POIN ({{ receipt.pointsRedeemed }})</span>
            <span>-{{ formatNumber(receipt.pointsDiscountAmount) }}</span>
          </div>
          <div class="my-0.5 flex justify-between text-sm font-extrabold">
            <span>TOTAL</span>
            <span>{{ formatNumber(receipt.total) }}</span>
          </div>
          <div class="flex justify-between">
            <span>BAYAR ({{ paymentMethodLabel(receipt.paymentMethodCode, receipt.paymentMethodName) }})</span>
            <span>{{ formatNumber(receipt.paid) }}</span>
          </div>
          <div class="flex justify-between">
            <span>KEMBALI</span>
            <span>{{ formatNumber(receipt.change) }}</span>
          </div>
          <div class="flex justify-between">
            <span>METODE</span>
            <span>{{ paymentMethodLabel(receipt.paymentMethodCode, receipt.paymentMethodName) }}</span>
          </div>
          <div v-if="receipt.paymentReference" class="flex justify-between">
            <span>REF</span>
            <span>{{ receipt.paymentReference }}</span>
          </div>
          <div v-if="receipt.pointsEarned && receipt.pointsEarned > 0" class="flex justify-between">
            <span>POIN DIDAPAT</span>
            <span>+{{ formatNumber(receipt.pointsEarned) }}</span>
          </div>
        </div>

        <div class="my-1.5 border-t border-dashed border-black" />
        <div class="text-center text-[10px]">Terima kasih sudah berbelanja</div>
      </div>

      <div class="flex justify-end gap-2" @keydown="handleButtonsKeyDown">
        <button
          ref="cancelBtn"
          type="button"
          class="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-sm font-medium text-slate-700 hover:bg-slate-100"
          @click="isOpen = false"
        >
          Tidak (Esc)
        </button>
        <button
          ref="printBtn"
          type="button"
          data-autofocus
          :disabled="printing"
          class="rounded-md bg-teal-600 px-4 py-1.5 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-60"
          @click="handlePrint"
        >
          {{
            printing
              ? 'Mencetak...'
              : printFailed
                ? 'Cetak Ulang (Enter)'
                : 'Ya, Cetak (Enter)'
          }}
        </button>
      </div>
    </div>

    <Teleport to="body">
      <div v-if="isOpen && receipt" id="receipt-print-area">
        <div style="text-align: center">
          <img
            v-if="outletStore.profile.logo_url"
            :src="outletStore.profile.logo_url"
            alt="Logo"
            style="display: block; margin: 0 auto 4px; max-height: 40px; max-width: 40px; object-fit: contain"
          />
          <div style="font-weight: bold; font-size: 13px; text-transform: uppercase">
            {{ outletStore.profile.name }}
          </div>
          <div v-if="outletStore.profile.address" style="font-size: 10px">
            {{ outletStore.profile.address }}
          </div>
          <div v-if="outletStore.profile.phone" style="font-size: 10px">
            Telp: {{ outletStore.profile.phone }}
          </div>
          <div>{{ receipt.number }}</div>
          <div>{{ formatDateTime(receipt.createdAt) }}</div>
          <div
            v-if="receipt.status === 'void'"
            style="margin-top: 4px; border: 1px solid #000; padding: 2px; font-weight: bold"
          >
            *** TRANSAKSI BATAL ***
          </div>
        </div>

        <div style="border-top: 1px dashed #000; margin: 6px 0" />

        <div>
          <div v-for="(item, idx) in receipt.items" :key="idx" style="margin-bottom: 4px">
            <div style="font-weight: bold">{{ item.name }}</div>
            <div style="display: flex; justify-content: space-between">
              <span>{{ item.qty }} {{ item.unit }} x {{ formatNumber(item.price) }}</span>
              <span>{{ formatNumber(item.subtotal) }}</span>
            </div>
          </div>
        </div>

        <div style="border-top: 1px dashed #000; margin: 6px 0" />

        <div>
          <div v-if="receipt.customerName" style="display: flex; justify-content: space-between">
            <span>PELANGGAN</span>
            <span>{{ receipt.customerName }}{{ receipt.memberCode ? ` (${receipt.memberCode})` : '' }}</span>
          </div>
          <div v-if="receipt.memberDiscountAmount && receipt.memberDiscountAmount > 0" style="display: flex; justify-content: space-between">
            <span>DISK. MEMBER</span>
            <span>-{{ formatNumber(receipt.memberDiscountAmount) }}</span>
          </div>
          <div v-if="receipt.pointsDiscountAmount && receipt.pointsDiscountAmount > 0" style="display: flex; justify-content: space-between">
            <span>TUKAR POIN ({{ receipt.pointsRedeemed }})</span>
            <span>-{{ formatNumber(receipt.pointsDiscountAmount) }}</span>
          </div>
          <div style="display: flex; justify-content: space-between; font-size: 14px; font-weight: 800; margin: 2px 0">
            <span>TOTAL</span>
            <span>{{ formatNumber(receipt.total) }}</span>
          </div>
          <div style="display: flex; justify-content: space-between">
            <span>BAYAR ({{ paymentMethodLabel(receipt.paymentMethodCode, receipt.paymentMethodName) }})</span>
            <span>{{ formatNumber(receipt.paid) }}</span>
          </div>
          <div style="display: flex; justify-content: space-between">
            <span>KEMBALI</span>
            <span>{{ formatNumber(receipt.change) }}</span>
          </div>
          <div style="display: flex; justify-content: space-between">
            <span>METODE</span>
            <span>{{ paymentMethodLabel(receipt.paymentMethodCode, receipt.paymentMethodName) }}</span>
          </div>
          <div v-if="receipt.paymentReference" style="display: flex; justify-content: space-between">
            <span>REF</span>
            <span>{{ receipt.paymentReference }}</span>
          </div>
          <div v-if="receipt.pointsEarned && receipt.pointsEarned > 0" style="display: flex; justify-content: space-between">
            <span>POIN DIDAPAT</span>
            <span>+{{ formatNumber(receipt.pointsEarned) }}</span>
          </div>
        </div>

        <div style="border-top: 1px dashed #000; margin: 6px 0" />
        <div style="text-align: center">Terima kasih sudah berbelanja</div>
      </div>
    </Teleport>
  </BaseModal>
</template>

