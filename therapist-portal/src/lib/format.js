const TZ = 'Asia/Karachi'

export function toDate(v) {
  if (!v) return null
  if (v instanceof Date) return v
  if (typeof v.toDate === 'function') return v.toDate() // Firestore Timestamp
  const d = new Date(v)
  return Number.isNaN(d.getTime()) ? null : d
}

export function fmtDate(v, opts = {}) {
  const d = toDate(v)
  if (!d) return '—'
  return d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', timeZone: TZ, ...opts })
}

export function fmtDateTime(v) {
  const d = toDate(v)
  if (!d) return '—'
  return d.toLocaleString('en-GB', {
    day: 'numeric',
    month: 'short',
    hour: 'numeric',
    minute: '2-digit',
    hour12: true,
    timeZone: TZ,
  })
}

export function timeAgo(v) {
  const d = toDate(v)
  if (!d) return '—'
  const mins = Math.round((Date.now() - d.getTime()) / 60000)
  if (mins < 60) return `${Math.max(mins, 1)} min`
  const hours = Math.round(mins / 60)
  if (hours < 24) return `${hours} hour${hours > 1 ? 's' : ''}`
  const days = Math.round(hours / 24)
  return `${days} day${days > 1 ? 's' : ''}`
}

export function fmtBytes(n) {
  if (n == null) return ''
  if (n < 1024 * 1024) return `${Math.max(1, Math.round(n / 1024))} KB`
  return `${(n / (1024 * 1024)).toFixed(1)} MB`
}

export const PROFESSION = {
  psychiatrist: { label: 'Psychiatrist', body: 'PMDC', badge: 'License verified with PMDC' },
  clinical_psychologist: { label: 'Clinical psychologist', body: 'HEC', badge: 'Degree verified with HEC' },
}

export const FILE_LABELS = {
  cnic_front: 'CNIC front',
  cnic_back: 'CNIC back',
  selfie: 'Selfie holding your CNIC',
  qualification_certificate: 'Psychiatry qualification certificate',
  attested_degree: 'HEC-attested degree',
  experience_certificate: 'Experience certificate',
  pmdc_renewal: 'Renewed PMDC certificate',
}

export function initials(name = '') {
  const parts = name.replace(/^(dr\.?\s+)/i, '').trim().split(/\s+/).filter(Boolean)
  return ((parts[0]?.[0] || '') + (parts[1]?.[0] || '')).toUpperCase() || '?'
}

const AVATAR_COLORS = ['#f4dccf', '#dce9d9', '#e8e4f1', '#f3e3d8', '#d9e7ef', '#efe6cf']
/** A soft avatar colour that stays the same for a name. */
export function colorFor(s = '') {
  return AVATAR_COLORS[[...s].reduce((a, c) => a + c.charCodeAt(0), 0) % AVATAR_COLORS.length]
}
