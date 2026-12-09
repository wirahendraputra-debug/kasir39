import { ref } from 'vue'
import { defineStore } from 'pinia'
import { supabase } from '@/lib/supabase'

export interface OutletProfile {
  name: string
  address: string
  phone: string
  logo_url: string
}

export const useOutletStore = defineStore('outlet', () => {
  const profile = ref<OutletProfile>({
    name: 'Kasir Warung',
    address: '',
    phone: '',
    logo_url: '',
  })
  const loaded = ref(false)
  const saving = ref(false)

  async function fetchProfile(): Promise<void> {
    try {
      const { data, error } = await supabase
        .from('outlet_profile')
        .select('name, address, phone, logo_url')
        .eq('id', 1)
        .maybeSingle()

      if (!error && data) {
        profile.value = {
          name: data.name || 'Kasir Warung',
          address: data.address || '',
          phone: data.phone || '',
          logo_url: data.logo_url || '',
        }
      }
    } finally {
      loaded.value = true
    }
  }

  async function saveProfile(next: OutletProfile): Promise<void> {
    saving.value = true
    try {
      const payload = {
        id: 1,
        name: next.name.trim() || 'Kasir Warung',
        address: next.address.trim(),
        phone: next.phone.trim(),
        logo_url: next.logo_url,
        updated_at: new Date().toISOString(),
      }

      const { error } = await supabase
        .from('outlet_profile')
        .upsert(payload, { onConflict: 'id' })

      if (error) {
        throw new Error(error.message)
      }

      profile.value = {
        name: payload.name,
        address: payload.address,
        phone: payload.phone,
        logo_url: payload.logo_url,
      }
    } finally {
      saving.value = false
    }
  }

  return {
    profile,
    loaded,
    saving,
    fetchProfile,
    saveProfile,
  }
})

