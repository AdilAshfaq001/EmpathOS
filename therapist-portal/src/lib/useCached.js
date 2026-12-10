import { useEffect, useRef, useState } from 'react'

// The last answer to each request, in memory only, so a page that was open before
// shows at once while it is fetched again. Emptied when the account changes.
let store = new Map()

export function clearCached() {
  store = new Map() // an answer still on its way goes to the old map
}

// The server says this person may not see it (any more).
const GONE = [401, 403, 404]

/**
 * `load()`'s answer, first the last known one and then the fresh one.
 * `keep(answer)` is the part worth keeping: leave out notes and anything a client
 * shared, because they may have stopped sharing it since.
 * `updating` is true while the last known answer shows and the fresh one is on its way.
 */
export function useCached(key, load, keep = (x) => x) {
  const fns = useRef({ load, keep })
  useEffect(() => {
    fns.current = { load, keep }
  })
  const [state, setState] = useState({ key: null, data: null, error: '', status: 0, updating: false })
  useEffect(() => {
    let live = true
    const mine = store
    fns.current.load().then(
      (data) => {
        mine.set(key, fns.current.keep(data))
        if (live) setState({ key, data, error: '', status: 0, updating: false })
      },
      (e) => {
        if (GONE.includes(e.status)) mine.delete(key)
        if (live) setState({ key, data: mine.get(key) ?? null, error: e.message, status: e.status || 0, updating: false })
      },
    )
    return () => {
      live = false
    }
  }, [key])
  if (state.key === key) return state
  const data = store.get(key) ?? null
  return { key, data, error: '', status: 0, updating: data !== null }
}
