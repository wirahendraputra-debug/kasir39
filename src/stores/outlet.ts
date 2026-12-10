import { ref } from 'vue'
import { defineStore } from 'pinia'
import { supabase } from '@/lib/supabase'

export interface OutletProfile {
  name: string
  address: string
  phone: string
  logo_url: string
}

const DEFAULT_PROFILE: OutletProfile = {
  name: 'Kasir Warung',
  address: '',
  phone: '',
  logo_url: '',
}

export const useOutletStore = defineStore('outlet', () => {
  const profile = ref<OutletProfile>({ ...DEFAULT_PROFILE })
  const loaded = ref(false)
  const saving = ref(false)

  function resetProfile() {
    profile.value = { ...DEFAULT_PROFILE }
    loaded.value = false
  }

  async function fetchProfile(): Promise<void> {
    try {
      const { data, error } = await supabase
        .from('outlet_profile')
        .select('name, address, phone, logo_url')
        .limit(1)
        .maybeSingle()

      if (!error && data) {
        profile.value = {
          name: data.name || 'Kasir Warung',
          address: data.address || '',
          phone: data.phone || '',
          logo_url: data.logo_url || '',
        }
      } else {
        profile.value = { ...DEFAULT_PROFILE }
      }
    } finally {
      loaded.value = true
    }
  }

  async function saveProfile(next: OutletProfile): Promise<void> {
    saving.value = true
    try {
      const { data: userData } = await supabase.auth.getUser()
      const ownerId = userData.user?.id
      if (!ownerId) {
        throw new Error('Anda harus login terlebih dahulu.')
      }

      const payload = {
        owner_id: ownerId,
        name: next.name.trim() || 'Kasir Warung',
        address: next.address.trim(),
        phone: next.phone.trim(),
        logo_url: next.logo_url,
        updated_at: new Date().toISOString(),
      }

      const { error } = await supabase
        .from('outlet_profile')
        .upsert(payload, { onConflict: 'owner_id' })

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
    resetProfile,
  }
})
