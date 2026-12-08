import { render, screen } from '@testing-library/react'
import { MemoryRouter, Route, Routes } from 'react-router'
import { describe, expect, it, vi } from 'vitest'
import Client from '../pages/therapist/Client'
import { clientsApi } from './clients'
import { clearCached, useCached } from './useCached'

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
  open()
  expect(screen.getAllByText('Sara M.').length).toBeGreaterThan(0)
  expect(screen.queryByText('My own note')).toBeNull()
  expect(screen.queryByText(/After the exam/)).toBeNull()
})
