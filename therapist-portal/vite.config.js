import react from '@vitejs/plugin-react'
import { defineConfig, loadEnv } from 'vite'
import { contentPolicy, hostingHeaders } from './security.js'

/** Adds the Content Security Policy to the built page (`npm run dev` needs inline scripts, so not there). */
function csp(apiUrl) {
  return {
    name: 'content-security-policy',
    apply: 'build',
    transformIndexHtml: () => [
      { tag: 'meta', attrs: { 'http-equiv': 'Content-Security-Policy', content: contentPolicy(apiUrl) }, injectTo: 'head-prepend' },
    ],
  }
}

// https://vite.dev/config/
export default defineConfig(({ mode }) => {
  // The same default as src/lib/api.js
  const apiUrl = loadEnv(mode, import.meta.dirname).VITE_API_URL || 'http://127.0.0.1:8000'
  return {
    plugins: [react(), csp(apiUrl)],
    preview: { headers: hostingHeaders() },
    test: {
      environment: 'jsdom',
      setupFiles: ['./src/test/setup.js'],
      include: ['src/**/*.test.{js,jsx}'],
      css: false,
      clearMocks: true,
    },
  }
})
