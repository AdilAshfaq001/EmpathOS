import { readFileSync } from 'node:fs'
import { join } from 'node:path'

/**
 * The portal's Content Security Policy: where scripts, styles and data may come
 * from. Even if someone got a script into a page, the browser wouldn't run it.
 * Built into index.html (see vite.config.js), because the API's address is only
 * known when the portal is built.
 */
export function contentPolicy(apiUrl) {
  return Object.entries({
    'default-src': ["'self'"],
    'script-src': ["'self'"], // no inline scripts and no other sites
    'style-src': ["'self'", "'unsafe-inline'", 'https://fonts.googleapis.com'], // the note editor and photo cropper add styles
    'font-src': ["'self'", 'https://fonts.gstatic.com'],
    'img-src': ["'self'", 'data:', 'blob:'],
    'media-src': ["'self'", 'blob:'],
    'worker-src': ["'self'", 'blob:'],
    'frame-src': ['blob:'], // an applicant's PDF, shown to the admin
    'object-src': ["'none'"],
    'base-uri': ["'none'"],
    'form-action': ["'self'"],
    'connect-src': ["'self'", new URL(apiUrl).origin, 'https://*.googleapis.com', 'https://*.livekit.cloud', 'wss://*.livekit.cloud'],
  })
    .map(([k, v]) => `${k} ${v.join(' ')}`)
    .join('; ')
}

/** The response headers Firebase Hosting sends (firebase.json), so `npm run serve` sends the same. */
export function hostingHeaders() {
  const { hosting } = JSON.parse(readFileSync(join(import.meta.dirname, '..', 'firebase.json'), 'utf8'))
  const { headers } = hosting.find((h) => h.target === 'portal').headers.find((h) => h.source === '**')
  return Object.fromEntries(headers.map((h) => [h.key, h.value]))
}
