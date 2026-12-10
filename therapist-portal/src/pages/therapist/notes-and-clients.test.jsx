import { fireEvent, render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { addDoc, deleteDoc, onSnapshot, setDoc } from 'firebase/firestore'
import { MemoryRouter, Route, Routes } from 'react-router'
import { describe, expect, it, vi } from 'vitest'
import TrendChart from '../../components/TrendChart'
import { api } from '../../lib/api'
import { TREND_SERIES, demoTrend } from '../../lib/clients'
import { routeApi } from '../../test/fakeApi'
import Client from './Client'
import Clients from './Clients'
import Notebooks from './Notebooks'
import Templates from './Templates'

vi.mock('../../lib/api', () => ({ api: vi.fn() }))
vi.mock('../../auth/session', () => ({ useSession: () => ({ user: { uid: 't1' } }) }))

const recent = new Date(Date.now() - 2 * 864e5).toISOString()
const old = new Date(Date.now() - 80 * 864e5).toISOString()

function at(path, element, pattern) {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <Routes>
        <Route path={pattern || path.split('?')[0]} element={element} />
      </Routes>
    </MemoryRouter>,
  )
}

describe('My notebooks (M19)', () => {
  const notebooks = [
    { id: 't1_u1', clientDisplayName: 'Sara M.', pageCount: 6, openFollowUps: 2, tags: ['anxiety', 'sleep'], lastEditedAt: recent },
    { id: 't1_u2', clientDisplayName: 'Bilal R.', pageCount: 4, openFollowUps: 0, tags: ['progress'], lastEditedAt: old },
  ]
  const entries = [
    { notebookId: 't1_u1', pageId: 'p1', title: 'Session 3 · 1 Dec 2026', text: 'Trouble sleeping before exams.', tags: ['sleep'] },
    { notebookId: 't1_u2', pageId: 'p9', title: 'Background', text: 'Works night shifts.', tags: [] },
  ]

  it('lists notebooks, filters by tag and date, and searches the decrypted text in the browser', async () => {
    const calls = routeApi(api, [
      ['GET /notebooks', () => ({ notebooks })],
      ['GET /notebooks/search-text', () => ({ entries })],
    ])
    const user = userEvent.setup()
    at('/notebooks', <Notebooks />)
    expect(await screen.findByText('Sara M.')).toBeInTheDocument()
    expect(screen.getByText('2 follow-ups open')).toBeInTheDocument()
    expect(screen.getByText('No open follow-ups')).toBeInTheDocument()

    await user.selectOptions(screen.getByRole('combobox', { name: 'Tag' }), 'progress')
    expect(screen.queryByText('Sara M.')).not.toBeInTheDocument()
    expect(screen.getByText('Bilal R.')).toBeInTheDocument()
    await user.click(screen.getByRole('button', { name: 'Clear filters' }))
    await user.selectOptions(screen.getByRole('combobox', { name: 'Last edited' }), '30')
    expect(screen.queryByText('Bilal R.')).not.toBeInTheDocument()
    await user.click(screen.getByRole('button', { name: 'Clear filters' }))

    expect(calls.some((c) => c.path === '/notebooks/search-text')).toBe(false) // only fetched when searching
    await user.type(screen.getByRole('searchbox', { name: 'Search notes' }), 'sleeping')
    const hit = await screen.findByRole('link', { name: /Session 3/ })
    expect(hit).toHaveAttribute('href', '/notebooks/t1_u1?page=p1')
    expect(within(hit).getByText('sleeping', { selector: 'mark' })).toBeInTheDocument()
    expect(calls.filter((c) => c.path === '/notebooks/search-text')).toHaveLength(1)

    await user.clear(screen.getByRole('searchbox', { name: 'Search notes' }))
    await user.type(screen.getByRole('searchbox', { name: 'Search notes' }), 'zebra')
    expect(await screen.findByText(/No notes match/)).toBeInTheDocument()
    expect(calls.filter((c) => c.path === '/notebooks/search-text')).toHaveLength(1) // kept in memory
  })

  it('explains an empty list', async () => {
    routeApi(api, [['GET /notebooks', () => ({ notebooks: [] })]])
    at('/notebooks', <Notebooks />)
    expect(await screen.findByText('No notebooks yet')).toBeInTheDocument()
  })
})

describe('templates manager (W10)', () => {
  it('lists the built-in templates and saves a custom one with only the allowed fields', async () => {
    const user = userEvent.setup()
    at('/notebooks/templates', <Templates />)
    expect(screen.getByRole('option', { name: /SOAP/ })).toHaveAttribute('aria-selected', 'true')
    expect(screen.getAllByText('Default')).toHaveLength(2) // on the list and on the preview
    expect(screen.getByText('Preview: SOAP')).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Delete' })).toBeInTheDocument() // built-ins can go too
    await user.click(screen.getByRole('option', { name: /Blank/ }))
    expect(screen.queryByRole('button', { name: 'Delete' })).not.toBeInTheDocument() // except Blank
    expect(screen.queryByRole('button', { name: 'Edit sections' })).not.toBeInTheDocument()

    await user.click(screen.getByRole('button', { name: 'New template' }))
    const dialog = screen.getByRole('dialog', { name: 'New template' })
    await user.click(within(dialog).getByRole('button', { name: 'Save template' }))
    expect(within(dialog).getByRole('alert')).toHaveTextContent('Give the template a name.')
    await user.type(within(dialog).getByLabelText('Name'), 'Intake')
    await user.type(within(dialog).getByLabelText('Section 1 heading'), 'Presenting concern')
    await user.type(within(dialog).getByLabelText('Section 1 hint'), 'In their own words')
    await user.click(within(dialog).getByRole('button', { name: 'Add section' }))
    await user.type(within(dialog).getByLabelText('Section 2 heading'), 'Goals')
    await user.click(within(dialog).getByRole('button', { name: 'Save template' }))
    await waitFor(() => expect(addDoc).toHaveBeenCalledTimes(1))
    expect(addDoc.mock.calls[0][0]).toEqual({ path: [expect.anything(), 'therapists', 't1', 'templates'] })
    expect(addDoc.mock.calls[0][1]).toEqual({
      name: 'Intake',
      sections: [
        { heading: 'Presenting concern', hint: 'In their own words' },
        { heading: 'Goals', hint: '' },
      ],
      updatedAt: 'SERVER_TIMESTAMP',
    })
  })

  it('deletes a built-in as a hidden marker and can bring it back', async () => {
    const user = userEvent.setup()
    at('/notebooks/templates', <Templates />)
    await user.click(screen.getByRole('option', { name: /DAP/ }))
    await user.click(screen.getByRole('button', { name: 'Delete' }))
    await user.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Delete template' }))
    await waitFor(() => expect(setDoc).toHaveBeenCalledTimes(1))
    expect(setDoc.mock.calls[0][0]).toEqual({ path: [expect.anything(), 'therapists', 't1', 'templates', 'DAP'] })
    expect(setDoc.mock.calls[0][1]).toEqual({ name: 'DAP', sections: [], hidden: true, updatedAt: 'SERVER_TIMESTAMP' })
  })

  it('lists an edited SOAP in place of the original, with a way back', async () => {
    onSnapshot.mockImplementationOnce((ref, next) => {
      next({
        docs: [
          { id: 'SOAP', data: () => ({ name: 'SOAP', sections: [{ heading: 'Story', hint: '' }] }) },
          { id: 'DAP', data: () => ({ name: 'DAP', sections: [], hidden: true }) },
        ],
      })
      return () => {}
    })
    const user = userEvent.setup()
    at('/notebooks/templates', <Templates />)
    expect(screen.queryByRole('option', { name: /DAP/ })).not.toBeInTheDocument()
    expect(screen.getByText('Preview: SOAP')).toBeInTheDocument()
    expect(screen.getAllByText('Story').length).toBeGreaterThan(0)
    await user.click(screen.getByRole('button', { name: 'Reset to original' }))
    await waitFor(() => expect(deleteDoc).toHaveBeenCalledTimes(1))
    await user.click(screen.getByRole('button', { name: 'Bring back DAP' }))
    await waitFor(() => expect(deleteDoc).toHaveBeenCalledTimes(2))
  })

  it('sets any template as the default for new session pages', async () => {
    const user = userEvent.setup()
    at('/notebooks/templates', <Templates />)
    expect(within(screen.getByRole('option', { name: /SOAP/ })).getByText('Default')).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Set as default' })).not.toBeInTheDocument() // SOAP is selected
    await user.click(screen.getByRole('option', { name: /DAP/ }))
    await user.click(screen.getByRole('button', { name: 'Set as default' }))
    await waitFor(() => expect(setDoc).toHaveBeenCalledTimes(1))
    expect(setDoc.mock.calls[0][0]).toEqual({ path: [expect.anything(), 'therapists', 't1', 'settings', 'notebook'] })
    expect(setDoc.mock.calls[0][1]).toEqual({ defaultTemplate: 'DAP', updatedAt: 'SERVER_TIMESTAMP' })
  })

  it('shows the chosen default', () => {
    const fake = (ref, next) => {
      next(ref.path?.includes('settings') ? { exists: () => true, data: () => ({ defaultTemplate: 'Blank' }) } : { docs: [] })
      return () => {}
    }
    onSnapshot.mockImplementationOnce(fake).mockImplementationOnce(fake)
    at('/notebooks/templates', <Templates />)
    expect(within(screen.getByRole('option', { name: /Blank/ })).getByText('Default')).toBeInTheDocument()
    expect(screen.getByText(/New session pages start blank/)).toBeInTheDocument()
  })

  it('shows custom templates from Firestore', async () => {
    onSnapshot.mockImplementationOnce((ref, next) => {
      next({ docs: [{ id: 'c1', data: () => ({ name: 'Couples', sections: [{ heading: 'Each partner', hint: '' }] }) }] })
      return () => {}
    })
    const user = userEvent.setup()
    at('/notebooks/templates', <Templates />)
    await user.click(screen.getByRole('option', { name: /Couples/ }))
    expect(screen.getByText('Each partner')).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Edit sections' })).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Delete' })).toBeInTheDocument()
  })
})

const shared = { journals: 2, newJournals: 1, insightCards: false, trends: true }
const detail = {
  uid: 'u1',
  displayName: 'Sara M.',
  sessions: 6,
  lastSession: recent,
  nextSession: null,
  clientSince: old,
  shared,
  ratings: { count: 2, average: 4.5 },
  notebookId: 't1_u1',
  pinnedSummary: { text: 'Second-year student, exam stress.', updatedAt: recent },
  journals: [
    { id: 'j1', title: 'After the mock exam', excerpt: 'I thought it would go worse…', createdAt: recent, sharedAt: recent },
    { id: 'j2', title: 'Missing home', excerpt: 'Ammi called…', createdAt: old, sharedAt: old },
  ],
  categories: ['trends'],
  sessionsList: [{ id: 'a9', start: recent, status: 'Completed', sessionNumber: 6, rating: 5 }],
}

describe('shared records (M14)', () => {
  it('lists clients with what they share', async () => {
    routeApi(api, [['GET /clients', () => ({ clients: [{ ...detail, shared }] })]])
    at('/clients', <Clients />)
    expect(await screen.findByText('Sara M.')).toBeInTheDocument()
    expect(screen.getByText('1 new journal')).toBeInTheDocument()
    expect(screen.getByText('Trends')).toBeInTheDocument()
    expect(screen.getByText(/only see what each client has chosen to share/)).toBeInTheDocument()
  })

  it('shows the overview with a clearly labelled demo trend and the pinned summary', async () => {
    routeApi(api, [['GET /clients/:uid', () => detail]])
    at('/clients/u1', <Client />, '/clients/:uid')
    expect(await screen.findByRole('heading', { name: 'Sara M.', level: 3 })).toBeInTheDocument()
    expect(screen.getByText('Demo data')).toBeInTheDocument()
    expect(screen.getByText('AI-generated estimate, not a diagnosis.')).toBeInTheDocument()
    expect(screen.getByText('Estimates from shared items only')).toBeInTheDocument()
    expect(screen.getByText('Second-year student, exam stress.')).toBeInTheDocument()
    expect(screen.getByText('4.5 of 5 on average')).toBeInTheDocument()
    expect(screen.getByRole('link', { name: 'Open notebook' })).toHaveAttribute('href', '/notebooks/t1_u1')
  })

  it("doesn't show any trend unless trends are shared", async () => {
    routeApi(api, [['GET /clients/:uid', () => ({ ...detail, shared: { ...shared, trends: false }, categories: [] })]])
    at('/clients/u1', <Client />, '/clients/:uid')
    expect(await screen.findByText(/hasn't shared trend data with you/)).toBeInTheDocument()
    expect(screen.queryByText('Demo data')).not.toBeInTheDocument()
  })

  it('opens a shared journal read-only, with its topics', async () => {
    const calls = routeApi(api, [
      ['GET /clients/:uid', () => detail],
      [
        'GET /clients/:uid/journals/:jid',
        ({ params }) => ({
          id: params[1],
          title: params[1] === 'j1' ? 'After the mock exam' : 'Missing home',
          text: 'First paragraph.\n\nSecond paragraph.',
          createdAt: recent,
          sharedAt: recent,
          insights: { stressors: ['Exams', 'Sleep'], events: ['Mock exam'] },
        }),
      ],
    ])
    const user = userEvent.setup()
    at('/clients/u1?tab=journals', <Client />, '/clients/:uid')
    expect(await screen.findByText('Second paragraph.')).toBeInTheDocument()
    expect(screen.getByText('Read-only')).toBeInTheDocument()
    expect(screen.getByText('Mock exam')).toBeInTheDocument()
    expect(screen.queryByText('Stressors')).not.toBeInTheDocument() // journals never give stressors
    expect(screen.queryByText('Exams')).not.toBeInTheDocument()
    await user.click(screen.getByRole('button', { name: /Missing home/ }))
    await waitFor(() => expect(calls.some((c) => c.path === '/clients/u1/journals/j2')).toBe(true))
    expect(screen.queryByRole('textbox')).not.toBeInTheDocument() // nothing to edit
  })

  it('shows a shared entry with its formatting and photos', async () => {
    const body = JSON.stringify({
      v: 1,
      b: [
        { k: 'p', r: [['Plain then '], ['bold', 'b', 0], [' and '], ['red', '', 1]] },
        { k: 'b', r: [['Walked to the park']] },
        { k: 'b', r: [['Called Ammi']] },
        { k: 'p', r: [['What helped most today?', 'p', 0]] },
      ],
    })
    URL.createObjectURL = vi.fn(() => 'blob:photo-1')
    URL.revokeObjectURL = vi.fn()
    const calls = routeApi(api, [
      ['GET /clients/:uid', () => detail],
      [
        'GET /clients/:uid/journals/:jid/photos/:pid',
        () => ({ blob: async () => new Blob(['jpeg'], { type: 'image/jpeg' }) }),
      ],
      [
        'GET /clients/:uid/journals/:jid',
        ({ params }) => ({
          id: params[1],
          title: 'After the mock exam',
          text: 'Plain then bold and red',
          body,
          photos: [{ id: 'p1', w: 400, h: 300 }],
          createdAt: recent,
          sharedAt: recent,
          insights: { stressors: [], events: [] },
        }),
      ],
    ])
    at('/clients/u1?tab=journals', <Client />, '/clients/:uid')
    const bold = await screen.findByText('bold')
    expect(bold).toHaveStyle({ fontWeight: '700' })
    expect(screen.getByText('red')).toHaveStyle({ color: '#e5484d' })
    expect(screen.getByText('Walked to the park').closest('ul')).toBeInTheDocument()
    expect(screen.getByText('What helped most today?')).toHaveClass('jprompt')
    expect(await screen.findByRole('img', { name: 'Photo 1 from this entry' })).toHaveAttribute('src', 'blob:photo-1')
    expect(calls.some((c) => c.path === '/clients/u1/journals/j1/photos/p1')).toBe(true)
  })

  it('says when a client record is not one of yours', async () => {
    routeApi(api, [])
    at('/clients/zz', <Client />, '/clients/:uid')
    expect(await screen.findByText("This client isn't one of yours.")).toBeInTheDocument()
  })
})

describe('trend chart', () => {
  it('has a legend, direct labels, a hover tooltip and a table view', () => {
    const t = demoTrend('u1', new Date('2026-12-03T10:00:00Z'))
    const { container } = render(<TrendChart points={t.points} series={TREND_SERIES} title="Emotion mix" />)
    expect(screen.getByRole('img', { name: 'Emotion mix' })).toBeInTheDocument()
    for (const s of ['Happiness', 'Sadness', 'Fear']) expect(screen.getAllByText(s).length).toBeGreaterThanOrEqual(2)
    expect(container.querySelectorAll('polyline')).toHaveLength(3)
    const first = container.querySelector('rect.hit')
    fireEvent.mouseEnter(first)
    expect(screen.getByRole('tooltip')).toHaveTextContent(`Happiness ${t.points[0].happiness}%`)
    fireEvent.mouseLeave(first)
    expect(screen.queryByRole('tooltip')).not.toBeInTheDocument()
    const rows = container.querySelectorAll('details tbody tr')
    expect(rows).toHaveLength(5)
    expect(rows[4]).toHaveTextContent(`${t.points[4].fear}%`)
  })
})
