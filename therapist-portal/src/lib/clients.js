import { api } from './api'

/** Shared records (design doc v2, section 3.13). Read-only, and only what the client shares. */
export const clientsApi = {
  list: () => api('/clients'),
  get: (uid) => api(`/clients/${uid}`),
  journal: (uid, jid) => api(`/clients/${uid}/journals/${jid}`),
  /** One photo of a shared entry, as a Blob (only while the entry is shared). */
  journalPhoto: (uid, jid, pid) => api(`/clients/${uid}/journals/${jid}/photos/${pid}`, { raw: true }).then((r) => r.blob()),
  recent: (days = 7) => api(`/clients/shares/recent?days=${days}`),
}

const plural = (n, one, many = `${one}s`) => `${n} ${n === 1 ? one : many}`

/** Chips for the "Shared with you" column. */
export function sharedChips(shared) {
  if (!shared) return [{ label: 'Nothing yet', tone: 'mut' }]
  const out = []
  if (shared.newJournals) out.push({ label: `${plural(shared.newJournals, 'new journal')}`, tone: 'new' })
  const older = (shared.journals || 0) - (shared.newJournals || 0)
  if (older > 0) out.push({ label: shared.newJournals ? `${older} more` : plural(older, 'journal'), tone: '' })
  if (shared.insightCards) out.push({ label: 'Insight Cards', tone: '' })
  if (shared.trends) out.push({ label: 'Trends', tone: '' })
  return out.length ? out : [{ label: 'Nothing yet', tone: 'mut' }]
}

export const SHARE_LABEL = { journal: 'Journal', insightCards: 'Insight Cards', trends: 'Trend data' }

export function shareTitle(s) {
  if (s.itemType === 'journal') return `Journal · ${s.title || 'Untitled entry'}`
  return `${SHARE_LABEL[s.itemType] || s.itemType} · shared with you`
}

function hash(s) {
  let h = 2166136261
  for (const c of String(s)) h = Math.imul(h ^ c.charCodeAt(0), 16777619)
  return h >>> 0
}

export const TREND_SERIES = [
  { key: 'happiness', label: 'Happiness' },
  { key: 'sadness', label: 'Sadness' },
  { key: 'fear', label: 'Fear' },
]

/**
 * DEMO trend data. The companion's emotion analysis (section 3.11) isn't built
 * yet, so the client view shows a clearly labelled demonstration series instead
 * of real estimates. It's deterministic per client so it doesn't jump around.
 */
export function demoTrend(seed, now = new Date()) {
  let h = hash(seed) || 1
  const rand = () => {
    h = (Math.imul(h, 1103515245) + 12345) >>> 0
    return (h % 1000) / 1000
  }
  const daysAgo = [14, 11, 8, 4, 1]
  const points = daysAgo.map((d, i) => {
    const happiness = Math.round(20 + i * 6 + rand() * 6)
    const sadness = Math.round(46 - i * 5 + rand() * 6)
    const fear = Math.round(26 + rand() * 8)
    return { at: new Date(now.getTime() - d * 864e5), happiness, sadness, fear }
  })
  const rating = Math.round((3.2 + rand() * 1.2) * 10) / 10
  return { points, rating, talks: 4 + Math.floor(rand() * 4) }
}
