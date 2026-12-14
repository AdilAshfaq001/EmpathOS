import { useEffect, useRef, useState } from 'react'

// The last answer to each request, in memory only, so a page that was open before
// shows at once while it is fetched again. Emptied when the account changes.
// Each entry: { kept, full, at, preloaded }. `full` is the whole answer, shown for FULL_MS
// after it arrived (so a page opened right after it was preloaded shows
// everything at once); after that only `kept`, the part worth keeping, shows.
let store = new Map()
// Requests on their way, so a hover and the click after it share one request.
let pending = new Map()

/** How long a whole answer, shared items included, may be shown from memory. */
export const FULL_MS = 2 * 60 * 1000
/** A preload is skipped when the answer in memory is newer than this. */
const PRELOAD_FRESH_MS = 20 * 1000

export function clearCached() {
  store = new Map() // an answer still on its way goes to the old map
  pending = new Map()
}

// The server says this person may not see it (any more).
const GONE = [401, 403, 404]

function shown(entry) {
  if (!entry) return null
  return Date.now() - entry.at < FULL_MS ? entry.full : entry.kept ?? null
}

// One request per key at a time: a preload and the page that opens share it.
function fetchInto(key, load, keep, preloaded = false) {
  const mine = store
  const waiting = pending
  if (waiting.has(key)) return waiting.get(key)
  const p = load().then(
    (data) => {
      mine.set(key, { kept: keep(data), full: data, at: Date.now(), preloaded })
      waiting.delete(key)
      return data
    },
    (e) => {
      if (GONE.includes(e.status)) mine.delete(key)
      waiting.delete(key)
      throw e
    },
  )
  waiting.set(key, p)
  return p
}

/**
 * Starts loading what is likely to be opened next (a link the pointer rests on,
 * the next pages after signing in), so it is there by the click. Skipped when a
 * fresh answer is already in memory. Never shows an error.
 */
export function preload(key, load, keep = (x) => x) {
  const e = store.get(key)
  if (e && Date.now() - e.at < PRELOAD_FRESH_MS) return
  fetchInto(key, load, keep, true).catch(() => {})
}

/** Puts an answer that came with another one (a client's newest entries) into memory. */
export function prime(key, data, keep = (x) => x) {
  store.set(key, { kept: keep(data), full: data, at: Date.now(), preloaded: false })
}

/** Props for a link or row: preload on hover, on keyboard focus and on touch. */
export function preloadOn(key, load, keep) {
  const go = () => preload(key, load, keep)
  return { onMouseEnter: go, onFocus: go, onTouchStart: go }
}

/**
 * `load()`'s answer, first the last known one and then the fresh one.
 * `keep(answer)` is the part worth keeping: leave out notes and anything a client
 * shared, because they may have stopped sharing it since. The whole answer is
 * still shown for two minutes after it arrived (it is checked again anyway).
 * A `key` of null loads nothing.
 * `updating` is true while the last known answer shows and the fresh one is on its way.
 */
export function useCached(key, load, keep = (x) => x) {
  const fns = useRef({ load, keep })
  useEffect(() => {
    fns.current = { load, keep }
  })
  const [state, setState] = useState({ key: null, data: null, error: '', status: 0, updating: false })
  useEffect(() => {
    if (key == null) return undefined
    let live = true
    const mine = store
    // A preload still on its way is shared (fetchInto); one that arrived a moment ago is used
    // once rather than asked for twice. Anything else is asked for again.
    const e = mine.get(key)
    const recent = e?.preloaded && Date.now() - e.at < 3000
    if (recent) e.preloaded = false
    const p = recent ? Promise.resolve(e.full) : fetchInto(key, () => fns.current.load(), (x) => fns.current.keep(x))
    p.then(
      (data) => {
        if (live) setState({ key, data, error: '', status: 0, updating: false })
      },
      (err) => {
        if (live) setState({ key, data: shown(mine.get(key)), error: err.message, status: err.status || 0, updating: false })
      },
    )
    return () => {
      live = false
    }
  }, [key])
  if (state.key === key) return state
  const data = key == null ? null : shown(store.get(key))
  return { key, data, error: '', status: 0, updating: data !== null }
}
