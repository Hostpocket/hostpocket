import { resolve } from 'node:path'
import { defineConfig } from 'vite'

// https://vite.dev/config/
export default defineConfig({
  build: {
    rollupOptions: {
      input: {
        main: resolve(__dirname, 'index.html'),
        agents: resolve(__dirname, 'agents.html'),
        features: resolve(__dirname, 'features.html'),
        how: resolve(__dirname, 'how-it-works.html'),
        compare: resolve(__dirname, 'compare.html'),
        changelog: resolve(__dirname, 'changelog.html'),
      },
    },
  },
})
