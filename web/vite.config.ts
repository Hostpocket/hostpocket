import { resolve } from 'node:path'
import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// https://vite.dev/config/
export default defineConfig({
  plugins: [react()],
  build: {
    rollupOptions: {
      input: {
        main: resolve(__dirname, 'index.html'),
        // Hidden explainer at /learn (served by Vercel cleanUrls).
        learn: resolve(__dirname, 'learn.html'),
        compare: resolve(__dirname, 'compare.html'),
        changelog: resolve(__dirname, 'changelog.html'),
      },
    },
  },
})
