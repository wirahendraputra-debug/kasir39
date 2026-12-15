<script setup lang="ts">
import { RouterView, useRoute } from 'vue-router'
import ToastContainer from '@/components/ToastContainer.vue'
import { useDevice } from '@/composables/useDevice'
import AppLayout from '@/layouts/AppLayout.vue'
import MobileLayout from '@/layouts/MobileLayout.vue'

const route = useRoute()
const { isMobile } = useDevice()
</script>

<template>
  <RouterView v-if="route.meta.hideLayout" />
  <MobileLayout v-else-if="isMobile">
    <RouterView />
  </MobileLayout>
  <AppLayout v-else>
    <RouterView />
  </AppLayout>
  <ToastContainer />
</template>
