import { useCallback, useEffect, useRef, useState } from 'react'

export const SAVE_DELAY = 1500 // design doc: autosave within 3 seconds of typing stopping
export const RETRY_DELAY = 5000

function safeStorage() {
  try {
    return typeof window !== 'undefined' ? window.localStorage : null
  } catch {
    return null
  }
}

export function readDraft(key, storage = safeStorage()) {
  try {
    const raw = storage?.getItem(key)
    return raw ? JSON.parse(raw) : null
  } catch {
    return null
  }
}

export function clearDraft(key, storage = safeStorage()) {
  try {
    storage?.removeItem(key)
  } catch {
    /* storage blocked */
  }
}

/**
 * Debounced saving with a browser draft (section 3.16).
 * - change(value): remember the newest text, keep a local draft, save after `delay` ms of quiet.
 * - Saves never overlap; changes made during a save are saved right after it.
 * - Network errors keep the draft and retry; a 409/404 stops autosave (status 'conflict').
 * `save(value, rev)` must resolve to `{ rev }` (or anything when there's no revision).
 */
export function createAutosaver({ save, key, rev = null, delay = SAVE_DELAY, retry = RETRY_DELAY, storage = safeStorage(), onState }) {
  let timer = null
  let latest = null
  let inflight = null
  let again = false
  let dead = false
  let disposed = false
  let state = { status: 'saved', savedAt: null, error: '' }

  const set = (patch) => {
    state = { ...state, ...patch }
    onState?.(state)
  }
  const writeDraft = (value) => {
    if (!key) return
    try {
      storage?.setItem(key, JSON.stringify({ value, rev, at: Date.now() }))
    } catch {
      /* quota or blocked: the server save still runs */
    }
  }

  async function run() {
    const value = latest
    set({ status: 'saving' })
    try {
      const res = await save(value, rev)
      if (res && res.rev != null) rev = res.rev
      if (latest === value) {
        latest = null
        if (key) clearDraft(key, storage)
        set({ status: 'saved', savedAt: new Date(), error: '' })
      } else {
        writeDraft(latest) // newer text is waiting; keep its draft under the new revision
      }
    } catch (e) {
      if (e?.status === 409 || e?.status === 404 || e?.status === 403) {
        dead = true
        set({ status: 'conflict', error: e.message })
      } else {
        set({ status: 'offline', error: e?.message || 'Not saved' })
        clearTimeout(timer)
        if (!disposed) timer = setTimeout(flush, retry) // the draft stays on this device either way
      }
    }
  }

  /** Save now. Saves never overlap: a call during a save queues one more save after it. */
  function flush() {
    clearTimeout(timer) // also forget a timer that already fired, or the queued save below would never run
    timer = null
    if (dead || latest === null) return inflight || Promise.resolve()
    if (inflight) {
      again = true
      return inflight
    }
    inflight = run().finally(() => {
      inflight = null
      if (again && !dead) {
        again = false
        if (latest !== null && !timer) flush()
      }
    })
    return inflight
  }

  /** Save everything and wait for it. Resolves true only when nothing is left unsaved. */
  async function settle() {
    for (let i = 0; i < 10; i++) {
      if (dead) return false
      if (inflight) {
        await inflight
        continue
      }
      if (latest === null) return true
      if (i > 0 && state.status === 'offline') return false
      await flush()
    }
    return !dead && latest === null && !inflight
  }

  return {
    change(value) {
      if (dead) return
      latest = value
      writeDraft(value)
      if (state.status !== 'offline') set({ status: 'dirty' })
      clearTimeout(timer)
      timer = setTimeout(flush, delay)
    },
    flush,
    settle,
    pending: () => latest !== null || !!inflight,
    get rev() {
      return rev
    },
    get state() {
      return state
    },
    dispose() {
      disposed = true
      clearTimeout(timer)
      timer = null
    },
  }
}

/**
 * React wrapper. `key` identifies the document (a new key starts a new saver);
 * `save` may change between renders. Unsaved text is flushed on unmount and the
 * browser warns before closing the tab while a save is pending.
 */
export function useAutosave({ key, rev, save, delay = SAVE_DELAY, enabled = true }) {
  const [state, setState] = useState({ status: 'saved', savedAt: null, error: '' })
  const saveRef = useRef(save)
  const saverRef = useRef(null)
  useEffect(() => {
    saveRef.current = save
  })

  useEffect(() => {
    if (!enabled || !key) return undefined
    const saver = createAutosaver({
      key,
      rev,
      delay,
      save: (value, r) => saveRef.current(value, r),
      onState: setState,
    })
    saverRef.current = saver
    setState(saver.state)
    const warn = (e) => {
      if (saver.pending()) {
        e.preventDefault()
        e.returnValue = ''
      }
    }
    window.addEventListener('beforeunload', warn)
    return () => {
      window.removeEventListener('beforeunload', warn)
      saver.flush()
      saver.dispose()
      if (saverRef.current === saver) saverRef.current = null
    }
    // `rev` is only the starting revision; the saver tracks it after that.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key, enabled, delay])

  const change = useCallback((value) => saverRef.current?.change(value), [])
  const flush = useCallback(() => saverRef.current?.flush(), [])
  const settle = useCallback(() => saverRef.current?.settle() ?? Promise.resolve(true), [])
  return { ...state, change, flush, settle }
}

/** Short status text for the "Saved" indicator. */
export function saveLabel({ status, savedAt }) {
  if (status === 'saving') return 'Saving…'
  if (status === 'dirty') return 'Editing…'
  if (status === 'offline') return 'Offline · kept on this device'
  if (status === 'conflict') return 'Not saved'
  if (savedAt) return 'Encrypted · saved'
  return 'Encrypted'
}
