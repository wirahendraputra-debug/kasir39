<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { useOutletStore } from '@/stores/outlet'

const outletStore = useOutletStore()
const { showToast } = useToast()

const formName = ref('')
const formAddress = ref('')
const formPhone = ref('')
const formLogo = ref('')

const nameInput = ref<HTMLInputElement | null>(null)
const addressInput = ref<HTMLInputElement | null>(null)
const phoneInput = ref<HTMLInputElement | null>(null)

function resizeLogoToDataUrl(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onload = () => {
      const img = new Image()
      img.onload = () => {
        const maxSide = 160
        const scale = Math.min(maxSide / img.width, maxSide / img.height, 1)
        const width = Math.max(1, Math.round(img.width * scale))
        const height = Math.max(1, Math.round(img.height * scale))
        const canvas = document.createElement('canvas')
        canvas.width = width
        canvas.height = height
        const ctx = canvas.getContext('2d')
        if (!ctx) {
          reject(new Error('Canvas tidak tersedia.'))
          return
        }
        ctx.drawImage(img, 0, 0, width, height)
        resolve(canvas.toDataURL('image/png'))
      }
      img.onerror = () => reject(new Error('File gambar tidak valid.'))
      img.src = String(reader.result)
    }
    reader.onerror = () => reject(new Error('Gagal membaca file gambar.'))
    reader.readAsDataURL(file)
  })
}

async function handleLogoChange(event: Event) {
  const input = event.target as HTMLInputElement
  const file = input.files?.[0]
  if (!file) return

  if (!file.type.startsWith('image/')) {
    showToast('File harus berupa gambar (PNG/JPG/WebP).', 'error')
    return
  }

  try {
    formLogo.value = await resizeLogoToDataUrl(file)
    showToast('Logo siap disimpan.', 'info')
  } catch (err) {
    showToast(err instanceof Error ? err.message : 'Gagal memproses logo.', 'error')
  }
}

function removeLogo() {
  formLogo.value = ''
}

async function handleSave() {
  if (outletStore.saving) return
  if (!formName.value.trim()) {
    showToast('Nama warung / outlet wajib diisi.', 'error')
    nameInput.value?.focus()
    return
  }

  try {
    await outletStore.saveProfile({
      name: formName.value,
      address: formAddress.value,
      phone: formPhone.value,
      logo_url: formLogo.value,
    })
    showToast('Profil outlet berhasil disimpan.', 'success')
  } catch {
    showToast('Gagal menyimpan profil outlet. Periksa koneksi internet Anda.', 'error')
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Simpan',
      handler: () => handleSave(),
    },
  ],
  [
    { keys: 'Enter', label: 'Pindah / Simpan' },
    { keys: 'F2', label: 'Simpan Profil', action: () => handleSave() },
  ]
)

onMounted(async () => {
  await outletStore.fetchProfile()
  formName.value = outletStore.profile.name
  formAddress.value = outletStore.profile.address
  formPhone.value = outletStore.profile.phone
  formLogo.value = outletStore.profile.logo_url
  nameInput.value?.focus()
})
</script>

<template>
  <section class="mx-auto max-w-2xl space-y-4">
    <div>
      <h2 class="text-xl font-bold text-slate-900">Pengaturan Profil Outlet</h2>
      <p class="text-xs text-slate-600">
        Nama warung, alamat, no. telepon, dan logo akan tampil di header aplikasi dan struk 58mm.
      </p>
    </div>

    <form
      class="space-y-4 rounded-lg border border-slate-200 bg-white p-6 shadow-sm"
      @submit.prevent="handleSave"
    >
      <div>
        <label for="outlet-nama" class="block text-sm font-medium text-slate-700">
          Nama Warung / Outlet <span class="text-red-600">*</span>
        </label>
        <input
          id="outlet-nama"
          ref="nameInput"
          v-model="formName"
          type="text"
          placeholder="Contoh: Warung Berkah"
          class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          @keydown.enter.prevent="addressInput?.focus()"
        />
      </div>

      <div>
        <label for="outlet-alamat" class="block text-sm font-medium text-slate-700">
          Alamat
        </label>
        <input
          id="outlet-alamat"
          ref="addressInput"
          v-model="formAddress"
          type="text"
          placeholder="Contoh: Jl. Merdeka No. 10, Denpasar"
          class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          @keydown.enter.prevent="phoneInput?.focus()"
        />
      </div>

      <div>
        <label for="outlet-telp" class="block text-sm font-medium text-slate-700">
          No. Telepon / WhatsApp
        </label>
        <input
          id="outlet-telp"
          ref="phoneInput"
          v-model="formPhone"
          type="text"
          placeholder="Contoh: 0812-3456-7890"
          class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
        />
      </div>

      <div>
        <label for="outlet-logo" class="block text-sm font-medium text-slate-700">
          Logo Outlet (Opsional)
        </label>
        <div class="mt-2 flex flex-wrap items-center gap-4">
          <div
            class="flex h-20 w-20 items-center justify-center overflow-hidden rounded-lg border border-slate-200 bg-slate-50"
          >
            <img
              v-if="formLogo"
              :src="formLogo"
              alt="Logo outlet"
              class="h-full w-full object-contain"
            />
            <span v-else class="text-xs text-slate-400">Tanpa Logo</span>
          </div>

          <div class="space-y-2">
            <input
              id="outlet-logo"
              type="file"
              accept="image/*"
              class="block text-xs text-slate-700 file:mr-3 file:rounded-md file:border file:border-slate-300 file:bg-white file:px-3 file:py-1.5 file:text-xs file:font-semibold file:text-slate-700 hover:file:bg-slate-100"
              @change="handleLogoChange"
            />
            <button
              v-if="formLogo"
              type="button"
              class="rounded border border-red-200 bg-red-50 px-2.5 py-1 text-xs font-medium text-red-700 hover:bg-red-100"
              @click="removeLogo"
            >
              Hapus Logo
            </button>
          </div>
        </div>
      </div>

      <div class="flex justify-end border-t border-slate-200 pt-4">
        <button
          type="submit"
          :disabled="outletStore.saving"
          class="rounded-md bg-teal-600 px-5 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-60"
        >
          {{ outletStore.saving ? 'Menyimpan...' : 'Simpan Profil (F2 / Enter)' }}
        </button>
      </div>
    </form>
  </section>
</template>

