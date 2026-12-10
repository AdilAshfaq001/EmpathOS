import { act, render, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { describe, expect, it, vi } from 'vitest'
import { api } from '../../lib/api'
import { httpError, routeApi } from '../../test/fakeApi'
import PageEditor from './PageEditor'

vi.mock('../../lib/api', () => ({ api: vi.fn() }))

const NOW = new Date('2026-12-03T12:30:00Z')
const sessionPage = (over = {}) => ({
  id: 'a1',
  type: 'session',
  title: 'Session 2 · 3 Dec 2026',
  template: 'SOAP',
  tags: [],
  status: 'draft',
  edited: false,
  rev: 0,
  sessionNumber: 2,
  sessionStart: '2026-12-03T12:00:00Z',
  content: '',
  addenda: [],
  ...over,
})
const nb = {
  pages: [
    { id: 's1', type: 'session', sessionNumber: 1 },
    { id: 'a1', type: 'session', sessionNumber: 2 },
  ],
  followUps: [{ id: 'f1', text: 'Ask about the sleep diary', done: false, sourcePageId: 's1' }],
}
const editorOf = (container) => container.querySelector('.ProseMirror').editor

describe('notebook page', () => {
  it('starts an empty session page from SOAP and autosaves typed text with its revision', async () => {
    let page = sessionPage()
    const puts = []
    routeApi(api, [
      ['GET /notebooks/:nid/pages/:pid', () => page],
      [
        'PUT /notebooks/:nid/pages/:pid',
        ({ body }) => {
          puts.push(body)
          page = { ...page, rev: page.rev + 1, content: body.content, edited: true }
          return { rev: page.rev, savedAt: 'now' }
        },
      ],
    ])
    const { container } = render(<PageEditor nid="t1_u1" pid="a1" templates={[]} nb={nb} now={NOW} />)
    expect(await screen.findByRole('heading', { name: 'Subjective' })).toBeInTheDocument()
    expect(screen.getByText('Ask about the sleep diary')).toBeInTheDocument()
    expect(screen.getByText(/from an earlier page/)).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Finalize' })).toBeEnabled()

    const editor = editorOf(container)
    act(() => {
      editor.commands.insertContentAt(editor.state.doc.content.size, '<p>Slept six hours.</p>')
    })
    await waitFor(() => expect(puts).toHaveLength(1), { timeout: 4000 })
    expect(puts[0]).toMatchObject({ rev: 0, template: 'SOAP', tags: [] })
    expect(puts[0].content).toContain('<h3>Subjective</h3>')
    expect(puts[0].content).toContain('Slept six hours.')
    expect(puts[0]).not.toHaveProperty('title') // session titles are set by the server
    expect(await screen.findByText('Encrypted · saved')).toBeInTheDocument()

    act(() => {
      editor.commands.insertContentAt(editor.state.doc.content.size, '<p>Calmer today.</p>')
    })
    await waitFor(() => expect(puts).toHaveLength(2), { timeout: 4000 })
    expect(puts[1].rev).toBe(1) // the next save carries the new revision
  })

  it("can't be finalized before the session starts", async () => {
    routeApi(api, [['GET /notebooks/:nid/pages/:pid', () => sessionPage({ sessionStart: '2026-12-04T12:00:00Z' })]])
    render(<PageEditor nid="t1_u1" pid="a1" templates={[]} nb={nb} now={NOW} />)
    expect(await screen.findByRole('button', { name: 'Finalize' })).toBeDisabled()
  })

  it('switches an untouched page to another template', async () => {
    const puts = []
    routeApi(api, [
      ['GET /notebooks/:nid/pages/:pid', () => sessionPage()],
      ['PUT /notebooks/:nid/pages/:pid', ({ body }) => (puts.push(body), { rev: 1 })],
    ])
    const user = userEvent.setup()
    const custom = [{ id: 'c1', name: 'Intake', sections: [{ heading: 'Presenting concern', hint: 'In their words' }] }]
    render(<PageEditor nid="t1_u1" pid="a1" templates={custom} nb={nb} now={NOW} />)
    await user.selectOptions(await screen.findByLabelText('Template'), 'Intake')
    expect(screen.getByRole('heading', { name: 'Presenting concern' })).toBeInTheDocument()
    expect(screen.queryByRole('heading', { name: 'Subjective' })).not.toBeInTheDocument()
    await waitFor(() => expect(puts).toHaveLength(1), { timeout: 4000 })
    expect(puts[0].template).toBe('Intake')
  })

  it('keeps written text when the template changes, renaming only the headings', async () => {
    const puts = []
    routeApi(api, [
      ['GET /notebooks/:nid/pages/:pid', () => sessionPage({ edited: true, rev: 1, content: '<h3>Subjective</h3><p>Slept badly</p><h3>Objective</h3><p></p><h3>Assessment</h3><p></p><h3>Plan</h3><p></p>' })],
      ['PUT /notebooks/:nid/pages/:pid', ({ body }) => (puts.push(body), { rev: 2 })],
    ])
    const user = userEvent.setup()
    render(<PageEditor nid="t1_u1" pid="a1" templates={[]} nb={nb} now={NOW} />)
    await user.selectOptions(await screen.findByLabelText('Template'), 'DAP')
    expect(screen.getByRole('heading', { name: 'Data' })).toBeInTheDocument()
    expect(screen.queryByRole('heading', { name: 'Subjective' })).not.toBeInTheDocument()
    expect(screen.getAllByRole('heading', { name: 'Plan' })).toHaveLength(1)
    await waitFor(() => expect(puts).toHaveLength(1), { timeout: 4000 })
    expect(puts[0].content).toBe('<h3>Data</h3><p>Slept badly</p><h3>Assessment</h3><p></p><h3>Plan</h3><p></p>')
    expect(puts[0].template).toBe('DAP')
  })

  it("starts a fresh session page from the therapist's default template", async () => {
    routeApi(api, [['GET /notebooks/:nid/pages/:pid', () => sessionPage()]])
    const custom = [{ id: 'c1', name: 'Intake', sections: [{ heading: 'Presenting concern', hint: '' }] }]
    render(<PageEditor nid="t1_u1" pid="a1" templates={custom} defaultId="c1" nb={nb} now={NOW} />)
    expect(await screen.findByRole('heading', { name: 'Presenting concern' })).toBeInTheDocument()
    expect(screen.getByLabelText('Template')).toHaveValue('Intake')
  })

  it('finalizes, locks the page, and takes dated addenda', async () => {
    let page = sessionPage({ edited: true, content: '<h3>Plan</h3><p>Wind-down routine</p>', rev: 3 })
    const calls = []
    routeApi(api, [
      ['GET /notebooks/:nid/pages/:pid', () => page],
      [
        'POST /notebooks/:nid/pages/:pid/finalize',
        () => {
          calls.push('finalize')
          page = { ...page, status: 'finalized', finalizedAt: NOW.toISOString() }
          return { status: 'finalized' }
        },
      ],
      [
        'POST /notebooks/:nid/pages/:pid/addenda',
        ({ body }) => {
          calls.push(body.text)
          page = { ...page, addenda: [{ id: 'ad1', text: body.text, createdAt: NOW.toISOString() }], addendaCount: 1 }
          return { id: 'ad1' }
        },
      ],
    ])
    const onChanged = vi.fn()
    const user = userEvent.setup()
    render(<PageEditor nid="t1_u1" pid="a1" templates={[]} nb={nb} onChanged={onChanged} now={NOW} />)
    await user.click(await screen.findByRole('button', { name: 'Finalize' }))
    await user.click(screen.getByRole('button', { name: 'Finalize page' }))
    expect(await screen.findByText(/Add an addendum to correct it/)).toBeInTheDocument()
    expect(calls).toEqual(['finalize'])
    expect(onChanged).toHaveBeenCalled()
    expect(screen.queryByRole('toolbar')).not.toBeInTheDocument()
    expect(screen.getByText('Wind-down routine')).toBeInTheDocument()

    await user.click(screen.getByRole('button', { name: 'Add addendum' }))
    await user.type(screen.getByLabelText('Addendum'), 'Mother called to confirm attendance.')
    await user.click(screen.getByRole('button', { name: 'Save addendum' }))
    expect(await screen.findByText('Mother called to confirm attendance.')).toBeInTheDocument()
    expect(screen.getByText(/^Addendum ·/)).toBeInTheDocument()
  })

  it('stops and explains when the page changed in another window', async () => {
    let gets = 0
    routeApi(api, [
      ['GET /notebooks/:nid/pages/:pid', () => (gets++, sessionPage({ edited: true, content: '<p>v1</p>', rev: 2 }))],
      [
        'PUT /notebooks/:nid/pages/:pid',
        () => {
          throw httpError(409, 'This page was changed in another window. Reload it to see the latest version.')
        },
      ],
    ])
    const user = userEvent.setup()
    const { container } = render(<PageEditor nid="t1_u1" pid="a1" templates={[]} nb={nb} now={NOW} />)
    await screen.findByText('v1')
    const editor = editorOf(container)
    act(() => {
      editor.commands.insertContentAt(editor.state.doc.content.size, '<p>v2</p>')
    })
    expect(await screen.findByText(/changed in another window/, {}, { timeout: 4000 })).toBeInTheDocument()
    await user.click(screen.getByRole('button', { name: 'Reload the page' }))
    await waitFor(() => expect(gets).toBe(2))
  })

  it('offers to restore text kept in this browser when the save never reached the server', async () => {
    localStorage.setItem(
      'empathos.draft.t1_u1.a1',
      JSON.stringify({ value: '<p>Unsaved thoughts</p>', rev: 4, at: Date.now() }),
    )
    const puts = []
    routeApi(api, [
      ['GET /notebooks/:nid/pages/:pid', () => sessionPage({ edited: true, content: '<p>Saved</p>', rev: 4 })],
      ['PUT /notebooks/:nid/pages/:pid', ({ body }) => (puts.push(body), { rev: 5 })],
    ])
    const user = userEvent.setup()
    render(<PageEditor nid="t1_u1" pid="a1" templates={[]} nb={nb} now={NOW} />)
    await user.click(await screen.findByRole('button', { name: 'Restore them' }))
    expect(screen.getByText('Unsaved thoughts')).toBeInTheDocument()
    await waitFor(() => expect(puts).toHaveLength(1), { timeout: 4000 })
    expect(puts[0]).toMatchObject({ content: '<p>Unsaved thoughts</p>', rev: 4 })
  })

  it('drops a stale draft from an older revision', async () => {
    localStorage.setItem('empathos.draft.t1_u1.a1', JSON.stringify({ value: '<p>Old</p>', rev: 1, at: Date.now() }))
    routeApi(api, [['GET /notebooks/:nid/pages/:pid', () => sessionPage({ edited: true, content: '<p>Newer</p>', rev: 6 })]])
    render(<PageEditor nid="t1_u1" pid="a1" templates={[]} nb={nb} now={NOW} />)
    await screen.findByText('Newer')
    expect(screen.queryByRole('button', { name: 'Restore them' })).not.toBeInTheDocument()
    await waitFor(() => expect(localStorage.getItem('empathos.draft.t1_u1.a1')).toBeNull())
  })

  it('edits free-page titles and shows history', async () => {
    const puts = []
    routeApi(api, [
      ['GET /notebooks/:nid/pages/:pid/versions', () => ({ versions: [{ id: 'v1', title: 'Background', savedAt: NOW.toISOString() }] })],
      ['GET /notebooks/:nid/pages/:pid/versions/:vid', () => ({ id: 'v1', content: '<p>Older background</p>', savedAt: NOW.toISOString() })],
      [
        'GET /notebooks/:nid/pages/:pid',
        () => ({ id: 'bg', type: 'free', title: 'Background', template: 'Blank', tags: ['family'], status: 'draft', edited: true, rev: 2, content: '<p>Lives with mother</p>', addenda: [] }),
      ],
      ['PUT /notebooks/:nid/pages/:pid', ({ body }) => (puts.push(body), { rev: 3 })],
    ])
    const user = userEvent.setup()
    render(<PageEditor nid="t1_u1" pid="bg" templates={[]} nb={{ pages: [{ id: 'bg', type: 'free' }], followUps: [] }} now={NOW} />)
    const title = await screen.findByLabelText('Page title')
    await user.clear(title)
    await user.type(title, 'Family background')
    await waitFor(() => expect(puts.length).toBeGreaterThan(0), { timeout: 4000 })
    expect(puts.at(-1)).toMatchObject({ title: 'Family background', tags: ['family'], rev: 2 })
    expect(screen.queryByRole('button', { name: 'Finalize' })).not.toBeInTheDocument()

    await user.click(screen.getByRole('button', { name: 'History' }))
    await user.click(await screen.findByRole('button', { name: /Background/ }))
    await user.click(await screen.findByRole('button', { name: 'Restore this version' }))
    expect(await screen.findByText('Older background')).toBeInTheDocument()
  })
})
