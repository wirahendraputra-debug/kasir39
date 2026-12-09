<script setup lang="ts">
import { RouterView, useRoute } from 'vue-router'
import ToastContainer from '@/components/ToastContainer.vue'
import AppLayout from '@/layouts/AppLayout.vue'

const route = useRoute()
</script>

<template>
  <RouterView v-if="route.meta.hideLayout" />
  <AppLayout v-else>
    <RouterView />
  </AppLayout>
  <ToastContainer />
</template>
