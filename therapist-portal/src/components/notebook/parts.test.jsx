import { render, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { describe, expect, it, vi } from 'vitest'
import { api } from '../../lib/api'
import { routeApi } from '../../test/fakeApi'
import { FollowUps, PinnedSummary, SaveState } from './parts'

vi.mock('../../lib/api', () => ({ api: vi.fn() }))

const items = [
  { id: 'a', text: 'Ask how the breathing exercise went', done: false },
  { id: 'b', text: 'Share the sleep diary sheet', done: true },
]

describe('follow-up checklist', () => {
  it('ticks items on this page, adds and deletes them, then refreshes', async () => {
    const calls = routeApi(api, [
      ['PATCH /notebooks/:nid/followups/:fid', () => ({ ok: true })],
      ['POST /notebooks/:nid/followups', () => ({ id: 'c' })],
      ['DELETE /notebooks/:nid/followups/:fid', () => ({ ok: true })],
    ])
    const onChanged = vi.fn(async () => {})
    const user = userEvent.setup()
    render(<FollowUps nid="t1_u1" pageId="p3" items={items} carriedIds={new Set(['a'])} onChanged={onChanged} />)

    expect(screen.getByText(/from an earlier page/)).toBeInTheDocument()
    expect(screen.getByRole('checkbox', { name: /Share the sleep diary/ })).toBeChecked()

    await user.click(screen.getByRole('checkbox', { name: /breathing exercise/ }))
    await waitFor(() => expect(onChanged).toHaveBeenCalledTimes(1))
    expect(calls[0]).toEqual({ method: 'PATCH', path: '/notebooks/t1_u1/followups/a', body: { done: true, pageId: 'p3' } })

    await user.type(screen.getByLabelText('New follow-up'), 'Book a review after exams')
    await user.click(screen.getByRole('button', { name: 'Add' }))
    await waitFor(() => expect(onChanged).toHaveBeenCalledTimes(2))
    expect(calls[1]).toEqual({
      method: 'POST',
      path: '/notebooks/t1_u1/followups',
      body: { text: 'Book a review after exams', pageId: 'p3' },
    })
    expect(screen.getByLabelText('New follow-up')).toHaveValue('')

    await user.click(screen.getByRole('button', { name: /Delete follow-up: Share the sleep diary/ }))
    await waitFor(() => expect(calls[2]).toMatchObject({ method: 'DELETE', path: '/notebooks/t1_u1/followups/b' }))
  })

  it('is read-only on past pages', () => {
    render(<FollowUps nid="n" pageId="p" items={items} readOnly />)
    expect(screen.getByRole('checkbox', { name: /breathing/ })).toBeDisabled()
    expect(screen.queryByLabelText('New follow-up')).not.toBeInTheDocument()
    expect(screen.queryByRole('button', { name: /Delete/ })).not.toBeInTheDocument()
  })

  it('shows API errors', async () => {
    routeApi(api, [])
    const user = userEvent.setup()
    render(<FollowUps nid="n" pageId="p" items={items} onChanged={vi.fn()} />)
    await user.click(screen.getByRole('checkbox', { name: /breathing/ }))
    expect(await screen.findByRole('alert')).toHaveTextContent('No fake route')
  })
})

describe('pinned summary', () => {
  it('autosaves the therapist-written summary and shows the count', async () => {
    const calls = routeApi(api, [['PUT /notebooks/:nid/summary', () => ({ savedAt: 'now' })]])
    const user = userEvent.setup()
    render(<PinnedSummary nid="t1_u1" text="Exam stress." />)
    const box = screen.getByLabelText('Pinned summary')
    expect(box).toHaveValue('Exam stress.')
    await user.type(box, ' Sleeps 5 hours.')
    expect(screen.getByText(/Written by you · 28\/2000/)).toBeInTheDocument()
    await waitFor(() => expect(calls).toHaveLength(1), { timeout: 4000 })
    expect(calls[0]).toEqual({ method: 'PUT', path: '/notebooks/t1_u1/summary', body: { text: 'Exam stress. Sleeps 5 hours.' } })
    expect(await screen.findByText('Encrypted · saved')).toBeInTheDocument()
  })

  it('offers to restore an unsaved draft kept in this browser', async () => {
    localStorage.setItem('empathos.draft.n1.summary', JSON.stringify({ value: 'Draft text', rev: null, at: Date.now() }))
    const user = userEvent.setup()
    routeApi(api, [['PUT /notebooks/:nid/summary', () => ({})]])
    render(<PinnedSummary nid="n1" text="Saved text" />)
    await user.click(screen.getByRole('button', { name: 'Restore them' }))
    expect(screen.getByLabelText('Pinned summary')).toHaveValue('Draft text')
  })

  it('labels save states', () => {
    const { rerender } = render(<SaveState state={{ status: 'offline' }} />)
    expect(screen.getByRole('status')).toHaveTextContent('Offline · kept on this device')
    rerender(<SaveState state={{ status: 'conflict' }} />)
    expect(screen.getByRole('status')).toHaveTextContent('Not saved')
  })
})
