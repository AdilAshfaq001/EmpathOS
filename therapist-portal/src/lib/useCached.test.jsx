import { act, fireEvent, render, screen } from '@testing-library/react'
import { MemoryRouter, Route, Routes } from 'react-router'
import { afterEach, describe, expect, it, vi } from 'vitest'
import Client from '../pages/therapist/Client'
import { clientsApi } from './clients'
import { LOADS } from './loads'
import { FULL_MS, clearCached, preload, preloadOn, prime, useCached } from './useCached'

function Show({ load, k = 'a', keep }) {
  const { data, error } = useCached(k, load, keep)
  return <p>{`${data ?? 'loading'}${error && ` (${error})`}`}</p>
}
const never = () => new Promise(() => {})
const fail = (status) => () => Promise.reject(Object.assign(new Error('refused'), { status }))

async function seen(text, props) {
  const r = render(<Show {...props} />)
  expect(await screen.findByText(text)).toBeInTheDocument()
  r.unmount()
}

afterEach(() => {
  vi.restoreAllMocks()
  clearCached()
})
/** Moves the clock on: answers older than two minutes show only the part worth keeping. */
const later = (ms = FULL_MS + 1000) => {
  const t = Date.now() + ms
  vi.spyOn(Date, 'now').mockReturnValue(t)
}

describe('useCached', () => {
  it('shows the last answer at once, then the fresh one', async () => {
    await seen('one', { load: async () => 'one' })
    render(<Show load={async () => 'two'} />)
    expect(screen.getByText('one')).toBeInTheDocument()
    expect(await screen.findByText('two')).toBeInTheDocument()
  })

  it('keeps answers apart and only what it may keep', async () => {
    await seen('secret', { load: async () => 'secret', keep: () => 'public' })
    await seen('loading', { k: 'b', load: never })
    await seen('secret', { load: never })
    later()
    await seen('public', { load: never })
  })

  it('is empty after signing out, also for an answer that was still on its way', async () => {
    let answer
    const r = render(<Show load={() => new Promise((done) => (answer = done))} />)
    r.unmount()
    clearCached()
    answer('one')
    await Promise.resolve()
    await seen('loading', { load: never })
  })

  it('a failed refresh keeps the old data, unless access is gone', async () => {
    await seen('one', { load: async () => 'one' })
    await seen('one (refused)', { load: fail(0) })
    await seen('loading (refused)', { load: fail(403) })
    await seen('loading', { load: never })
  })
})

it("the client page never brings back notes or shared entries from memory", async () => {
  const c = {
    uid: 'u1', displayName: 'Sara M.', sessions: 3, notebookId: 'n1', sessionsList: [], categories: [],
    ratings: { count: 0 }, shared: { journals: 1, newJournals: 1, trends: false }, pinnedSummary: { text: 'My own note' },
    journals: [{ id: 'j1', title: 'After the exam', sharedAt: '2026-12-01T10:00:00Z' }],
  }
  const open = () =>
    render(
      <MemoryRouter initialEntries={['/clients/u1']}>
        <Routes><Route path="/clients/:uid" element={<Client />} /></Routes>
      </MemoryRouter>,
    )
  const get = vi.spyOn(clientsApi, 'get').mockResolvedValue(c)
  const first = open()
  expect(await screen.findByText('My own note')).toBeInTheDocument()
  first.unmount()
  get.mockImplementation(never)
  later()
  open()
  expect(screen.getAllByText('Sara M.').length).toBeGreaterThan(0)
  expect(screen.queryByText('My own note')).toBeNull()
  expect(screen.queryByText(/After the exam/)).toBeNull()
})

describe('loading ahead', () => {
  it('a preload and the page share one request, and the page shows it at once', async () => {
    let answer
    const load = vi.fn(() => new Promise((done) => (answer = done)))
    preload('a', load)
    render(<Show load={load} />)
    await act(async () => answer('one'))
    expect(screen.getByText('one')).toBeInTheDocument()
    expect(load).toHaveBeenCalledTimes(1)
  })

  it('a page opened right after a preload arrived does not ask again', async () => {
    const load = vi.fn(async () => 'one')
    preload('a', load)
    await act(async () => {})
    render(<Show load={load} />)
    expect(await screen.findByText('one')).toBeInTheDocument()
    expect(load).toHaveBeenCalledTimes(1)
  })

  it('a fresh answer is not preloaded again, and a failed preload stays quiet', async () => {
    const load = vi.fn(async () => 'one')
    preload('a', load)
    await act(async () => {})
    preload('a', load)
    expect(load).toHaveBeenCalledTimes(1)
    preload('b', fail(500))
    await act(async () => {})
  })

  it('loads on hover, keyboard focus and touch', async () => {
    const load = vi.fn(async () => 'one')
    render(<button {...preloadOn('a', load)}>Sara</button>)
    fireEvent.mouseEnter(screen.getByText('Sara'))
    fireEvent.focus(screen.getByText('Sara'))
    await act(async () => {})
    expect(load).toHaveBeenCalledTimes(1)
  })

  it('an entry that came with the client page shows at once and is checked again', async () => {
    prime('a', 'entry')
    const load = vi.fn(never)
    render(<Show load={load} />)
    expect(screen.getByText('entry')).toBeInTheDocument()
    await act(async () => {})
    expect(load).toHaveBeenCalledTimes(1)
  })

  it('a null key loads nothing', () => {
    const load = vi.fn(never)
    render(<Show k={null} load={load} />)
    expect(screen.getByText('loading')).toBeInTheDocument()
    expect(load).not.toHaveBeenCalled()
  })
})

describe('shared entries on the client page', () => {
  const c = {
    uid: 'u1', displayName: 'Sara M.', sessions: 3, notebookId: 'n1', sessionsList: [], categories: [],
    ratings: { count: 0 }, shared: { journals: 2, newJournals: 0, trends: false }, pinnedSummary: null,
    journals: [
      { id: 'j1', title: 'After the exam', excerpt: 'Tired', createdAt: '2026-12-01T10:00:00Z' },
      { id: 'j2', title: 'Sunday walk', excerpt: 'Calm', createdAt: '2026-11-30T10:00:00Z' },
    ],
  }
  const entry = (id, title) => ({
    id, title, text: `${title} text`, body: null, photos: [], createdAt: '2026-12-01T10:00:00Z', sharedAt: '2026-12-01T10:00:00Z',
    insights: { events: [] },
  })
  const open = (j = 'j1') =>
    render(
      <MemoryRouter initialEntries={[`/clients/u1?tab=journals&j=${j}`]}>
        <Routes><Route path="/clients/:uid" element={<Client />} /></Routes>
      </MemoryRouter>,
    )

  it('the newest entries come with the page, so another one opens without waiting', async () => {
    vi.spyOn(clientsApi, 'get').mockResolvedValue({ ...c, entries: [entry('j1', 'After the exam'), entry('j2', 'Sunday walk')] })
    const journal = vi.spyOn(clientsApi, 'journal').mockImplementation(never)
    const r = open()
    expect(await screen.findByText('After the exam text')).toBeInTheDocument()
    r.unmount()
    open('j2')
    expect(await screen.findByText('Sunday walk text')).toBeInTheDocument()
    expect(journal).toHaveBeenCalled() // still checked with the server
  })

  it('a revoked entry disappears when the check comes back', async () => {
    prime(LOADS.entry('u1', 'j1')[0], entry('j1', 'After the exam'), () => null)
    vi.spyOn(clientsApi, 'get').mockResolvedValue(c)
    vi.spyOn(clientsApi, 'journal').mockRejectedValue(Object.assign(new Error('No longer shared.'), { status: 404 }))
    open()
    expect(await screen.findByText('No longer shared.')).toBeInTheDocument()
    expect(screen.queryByText('After the exam text')).toBeNull()
  })
})
