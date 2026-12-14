// What each page loads: [cache key, loader, the part worth keeping]. Pages and the
// preloads (hover, after signing in) use the same entries, so a preload is exactly
// what the page would have asked for.
import { api } from './api'
import { clientsApi } from './clients'
import { nbApi } from './notebooks'
import { prime } from './useCached'

/** Client list without what clients share (that always comes fresh). */
export const withoutShared = (r) => ({ clients: r.clients.map((c) => ({ ...c, shared: null })) })
/** Client page without the notes and what the client shares: those always come fresh. */
export const ownPart = (c) => ({ ...c, journals: null, entries: null, categories: null, shared: null, pinnedSummary: null })
// Shared entries are only shown from memory for two minutes (and checked again on open).
const nothing = () => null

const entry = (uid, jid) => [`entry ${uid} ${jid}`, () => clientsApi.journal(uid, jid), nothing]

// The client page comes with the newest shared entries in full, so they open at once.
const client = (uid) => [
  `client ${uid}`,
  () =>
    clientsApi.get(uid).then((c) => {
      for (const e of c.entries || []) prime(entry(uid, e.id)[0], e, nothing)
      return c
    }),
  ownPart,
]

export const LOADS = {
  clients: ['clients', () => clientsApi.list(), withoutShared],
  notebooks: ['notebooks', () => nbApi.list()],
  reliability: ['reliability', () => api('/therapists/me/reliability')],
  recentShares: ['recent shares', () => clientsApi.recent(7), nothing],
  client,
  entry,
}
