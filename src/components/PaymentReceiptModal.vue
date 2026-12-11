<script setup lang="ts">
import { computed, onMounted, onUnmounted } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import { useOutletStore } from '@/stores/outlet'
import type { SupplierPayment } from '@/types/logistics'

const props = defineProps<{
  modelValue: boolean
  payment: SupplierPayment | null
}>()

const emit = defineEmits<{
  'update:modelValue': [value: boolean]
}>()

const outletStore = useOutletStore()

const open = computed({
  get: () => props.modelValue,
  set: (val: boolean) => emit('update:modelValue', val),
})

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

function methodLabel(method: string): string {
  if (method === 'tunai') return 'Tunai'
  if (method === 'transfer') return 'Transfer'
  return 'Lainnya'
}

function handlePrint() {
  window.print()
}

function handleKeyDown(event: KeyboardEvent) {
  if (!open.value || !props.payment) return
  if (event.key === 'Enter') {
    event.preventDefault()
    handlePrint()
  }
}

onMounted(() => {
  window.addEventListener('keydown', handleKeyDown)
})

onUnmounted(() => {
  window.removeEventListener('keydown', handleKeyDown)
})
</script>

<template>
  <BaseModal v-model="open" title="Bukti Pembayaran Hutang">
    <div v-if="payment" class="space-y-4">
      <div
        id="receipt-print-area"
        class="mx-auto w-[58mm] rounded border border-slate-200 bg-white p-3 font-mono text-[11px] leading-snug text-black"
      >
        <div class="text-center">
          <div class="text-xs font-bold uppercase">{{ outletStore.profile.name }}</div>
          <div v-if="outletStore.profile.address" class="text-[10px]">
            {{ outletStore.profile.address }}
          </div>
          <div v-if="outletStore.profile.phone" class="text-[10px]">
            Telp: {{ outletStore.profile.phone }}
          </div>
          <div class="mt-1 font-bold">BUKTI BAYAR HUTANG</div>
          <div v-if="payment.status === 'void'" class="mt-0.5 font-bold uppercase">
            *** DIBATALKAN (VOID) ***
          </div>
        </div>

        <div class="my-2 border-t border-dashed border-black" />

        <div class="space-y-0.5 text-[10px]">
          <div class="flex justify-between">
            <span>No. Bukti:</span>
            <span class="font-bold">{{ payment.number }}</span>
          </div>
          <div class="flex justify-between">
            <span>Tanggal:</span>
            <span>{{ payment.paid_at }}</span>
          </div>
          <div class="flex justify-between">
            <span>Supplier:</span>
            <span class="font-bold">{{ payment.suppliers?.name || 'Tanpa Supplier' }}</span>
          </div>
          <div class="flex justify-between">
            <span>Metode:</span>
            <span>{{ methodLabel(payment.method) }}</span>
          </div>
          <div v-if="payment.reference" class="flex justify-between">
            <span>Referensi:</span>
            <span>{{ payment.reference }}</span>
          </div>
        </div>

        <div class="my-2 border-t border-dashed border-black" />

        <div class="text-[10px] font-bold">Rincian Nota Dibayar:</div>
        <div class="mt-1 space-y-1 text-[10px]">
          <div
            v-for="alloc in payment.supplier_payment_allocations ?? []"
            :key="alloc.id"
            class="flex justify-between gap-2"
          >
            <span class="truncate">
              #{{ alloc.purchase_id.slice(0, 8).toUpperCase() }}
              <template v-if="alloc.purchases?.supplier_invoice_no">
                ({{ alloc.purchases.supplier_invoice_no }})
              </template>
            </span>
            <span class="shrink-0 font-bold">{{ formatCurrency(alloc.amount) }}</span>
          </div>
        </div>

        <div class="my-2 border-t border-dashed border-black" />

        <div class="flex justify-between text-xs font-bold">
          <span>TOTAL BAYAR</span>
          <span>{{ formatCurrency(payment.total_amount) }}</span>
        </div>

        <div v-if="payment.note" class="mt-2 text-[10px]">
          Catatan: {{ payment.note }}
        </div>
        <div v-if="payment.status === 'void' && payment.void_reason" class="mt-1 text-[10px]">
          Alasan Batal: {{ payment.void_reason }}
        </div>

        <div class="mt-3 text-center text-[10px]">
          Terima kasih
        </div>
      </div>

      <div class="flex justify-end gap-2">
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-4 py-1.5 text-sm font-medium text-slate-700 hover:bg-slate-100"
          @click="open = false"
        >
          Tutup (Esc)
        </button>
        <button
          type="button"
          class="rounded-md bg-teal-600 px-4 py-1.5 text-sm font-semibold text-white hover:bg-teal-700"
          @click="handlePrint"
        >
          Cetak Bukti (Enter)
        </button>
      </div>
    </div>
  </BaseModal>
</template>

