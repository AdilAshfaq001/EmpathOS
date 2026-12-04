import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { RETRY_DELAY, SAVE_DELAY, clearDraft, createAutosaver, readDraft, saveLabel } from './autosave'

function memStorage() {
  const m = new Map()
  return {
    getItem: (k) => (m.has(k) ? m.get(k) : null),
    setItem: (k, v) => m.set(k, String(v)),
    removeItem: (k) => m.delete(k),
  }
}
function deferred() {
  let resolve
  let reject
  const p = new Promise((res, rej) => {
    resolve = res
    reject = rej
  })
  return { p, resolve, reject }
}
const settle = () => vi.advanceTimersByTimeAsync(0)
const httpError = (status, message = 'error') => Object.assign(new Error(message), { status })

beforeEach(() => vi.useFakeTimers())
afterEach(() => vi.useRealTimers())

describe('autosave (design doc 3.16: within 3 s of typing stopping)', () => {
  it('saves once after typing stops, with the newest text and the current revision', async () => {
    const save = vi.fn(async (value, rev) => ({ rev: rev + 1 }))
    const seen = []
    const s = createAutosaver({ save, key: 'k', rev: 4, storage: memStorage(), onState: (st) => seen.push(st.status) })
    s.change('a')
    await vi.advanceTimersByTimeAsync(500)
    s.change('ab')
    await vi.advanceTimersByTimeAsync(500)
    s.change('abc')
    expect(save).not.toHaveBeenCalled()
    expect(SAVE_DELAY).toBeLessThanOrEqual(3000)
    await vi.advanceTimersByTimeAsync(SAVE_DELAY)
    expect(save).toHaveBeenCalledTimes(1)
    expect(save).toHaveBeenCalledWith('abc', 4)
    expect(s.rev).toBe(5)
    expect(s.state.status).toBe('saved')
    expect(s.state.savedAt).toBeInstanceOf(Date)
    expect(seen).toEqual(['dirty', 'dirty', 'dirty', 'saving', 'saved'])
  })

  it('keeps a browser draft until the server has the text', async () => {
    const storage = memStorage()
    const d = deferred()
    const s = createAutosaver({ save: () => d.p, key: 'draft', rev: 1, storage })
    s.change('<p>hi</p>')
    expect(readDraft('draft', storage)).toMatchObject({ value: '<p>hi</p>', rev: 1 })
    await vi.advanceTimersByTimeAsync(SAVE_DELAY)
    expect(s.pending()).toBe(true)
    expect(readDraft('draft', storage)).not.toBeNull()
    d.resolve({ rev: 2 })
    await settle()
    expect(readDraft('draft', storage)).toBeNull()
    expect(s.pending()).toBe(false)
  })

  it('never runs two saves at once; edits made during a save follow right after it', async () => {
    const pending = []
    let active = 0
    let most = 0
    const save = vi.fn(() => {
      active += 1
      most = Math.max(most, active)
      const d = deferred()
      pending.push(d)
      return d.p.finally(() => {
        active -= 1
      })
    })
    const storage = memStorage()
    const s = createAutosaver({ save, key: 'k', rev: 0, storage })
    s.change('one')
    await vi.advanceTimersByTimeAsync(SAVE_DELAY)
    s.change('two')
    await vi.advanceTimersByTimeAsync(SAVE_DELAY) // fires while 'one' is still saving
    expect(save).toHaveBeenCalledTimes(1)
    pending[0].resolve({ rev: 1 })
    await settle()
    expect(readDraft('k', storage)).toMatchObject({ value: 'two', rev: 1 }) // draft follows the new revision
    expect(save).toHaveBeenCalledTimes(2)
    expect(save.mock.calls[1]).toEqual(['two', 1])
    pending[1].resolve({ rev: 2 })
    await settle()
    expect(most).toBe(1)
    expect(s.state.status).toBe('saved')
    expect(s.rev).toBe(2)
  })

  it('retries after a network error and keeps the draft meanwhile', async () => {
    let fail = true
    const save = vi.fn(async (value, rev) => {
      if (fail) throw httpError(0, "Can't reach the EmpathOS server.")
      return { rev: rev + 1 }
    })
    const storage = memStorage()
    const s = createAutosaver({ save, key: 'k', rev: 0, storage })
    s.change('x')
    await vi.advanceTimersByTimeAsync(SAVE_DELAY)
    expect(s.state.status).toBe('offline')
    expect(readDraft('k', storage).value).toBe('x')
    s.change('xy') // typing while offline keeps the offline status (no flicker)
    expect(s.state.status).toBe('offline')
    fail = false
    await vi.advanceTimersByTimeAsync(RETRY_DELAY)
    expect(save).toHaveBeenLastCalledWith('xy', 0)
    expect(s.state.status).toBe('saved')
    expect(readDraft('k', storage)).toBeNull()
  })

  it('stops for good on a conflict (changed in another window, or finalized)', async () => {
    const save = vi.fn(async () => {
      throw httpError(409, 'This page was changed in another window.')
    })
    const s = createAutosaver({ save, key: 'k', storage: memStorage() })
    s.change('x')
    await vi.advanceTimersByTimeAsync(SAVE_DELAY)
    expect(s.state).toMatchObject({ status: 'conflict', error: 'This page was changed in another window.' })
    s.change('y')
    await vi.advanceTimersByTimeAsync(SAVE_DELAY * 3)
    expect(save).toHaveBeenCalledTimes(1)
    await expect(s.settle()).resolves.toBe(false)
  })

  it('settle() saves what is pending and only says yes when it is stored', async () => {
    const save = vi.fn(async (value, rev) => ({ rev: (rev ?? 0) + 1 }))
    const s = createAutosaver({ save, key: 'k', storage: memStorage() })
    await expect(s.settle()).resolves.toBe(true) // nothing to do
    s.change('final words')
    await expect(s.settle()).resolves.toBe(true)
    expect(save).toHaveBeenCalledWith('final words', null)

    const down = createAutosaver({
      save: async () => {
        throw httpError(0, 'down')
      },
      key: 'k2',
      storage: memStorage(),
    })
    down.change('x')
    await expect(down.settle()).resolves.toBe(false)
    down.dispose()
  })

  it('does not keep retrying after it is disposed', async () => {
    const save = vi.fn(async () => {
      throw httpError(0, 'down')
    })
    const s = createAutosaver({ save, key: 'k', storage: memStorage() })
    s.change('x')
    s.flush()
    s.dispose()
    await vi.advanceTimersByTimeAsync(RETRY_DELAY * 5)
    expect(save).toHaveBeenCalledTimes(1)
  })

  it('works without a storage key (pinned summary style)', async () => {
    const save = vi.fn(async () => ({ savedAt: 'now' }))
    const s = createAutosaver({ save, storage: memStorage() })
    s.change('summary')
    await vi.advanceTimersByTimeAsync(SAVE_DELAY)
    expect(save).toHaveBeenCalledWith('summary', null)
    expect(s.rev).toBeNull()
  })
})

describe('drafts and labels', () => {
  it('reads and clears drafts, tolerating broken storage', () => {
    const storage = memStorage()
    storage.setItem('ok', JSON.stringify({ value: 'v', rev: 3 }))
    storage.setItem('bad', '{not json')
    expect(readDraft('ok', storage)).toEqual({ value: 'v', rev: 3 })
    expect(readDraft('bad', storage)).toBeNull()
    expect(readDraft('missing', storage)).toBeNull()
    clearDraft('ok', storage)
    expect(readDraft('ok', storage)).toBeNull()
    const throwing = {
      getItem: () => {
        throw new Error('blocked')
      },
      removeItem: () => {
        throw new Error('blocked')
      },
    }
    expect(readDraft('x', throwing)).toBeNull()
    expect(() => clearDraft('x', throwing)).not.toThrow()
  })

  it('describes the save state in plain words', () => {
    expect(saveLabel({ status: 'saving' })).toBe('Saving…')
    expect(saveLabel({ status: 'dirty' })).toBe('Editing…')
    expect(saveLabel({ status: 'offline' })).toBe('Offline · kept on this device')
    expect(saveLabel({ status: 'conflict' })).toBe('Not saved')
    expect(saveLabel({ status: 'saved', savedAt: new Date() })).toBe('Encrypted · saved')
    expect(saveLabel({ status: 'saved', savedAt: null })).toBe('Encrypted')
  })
})
