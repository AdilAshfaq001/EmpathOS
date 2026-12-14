// Booking policy V2 in the portal: requests, reschedules, cancelling, reliability and publishing.
import { render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { onSnapshot } from 'firebase/firestore'
import { MemoryRouter, Outlet, Route, Routes } from 'react-router'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { useSession } from '../../auth/session'
import { api } from '../../lib/api'
import { fmtSlot, fmtWhen, fmtWhenCap } from '../../lib/appointments'
import { httpError, routeApi } from '../../test/fakeApi'
import Appointments from './Appointments'
import Dashboard from './Dashboard'
import Profile from './Profile'
import Reliability from './Reliability'

vi.mock('../../lib/api', () => ({ api: vi.fn() }))
vi.mock('../../auth/session', () => ({ useSession: vi.fn() }))

const H = 3600e3
const when = (d) => fmtWhen(d, new Date())
const inH = (h) => new Date(Date.now() + h * H)
const slot = (h) => ({ slotId: `s${h}`, start: inH(h), end: inH(h + 1) })
const base = { therapistId: 't1', userId: 'u1', userDisplayName: 'Sara M.', fee: 3000, note: '' }
const appt = (over) => ({ ...base, id: 'a1', status: 'Confirmed', start: inH(80), end: inH(81), sessionNumber: 2, money: { paid: 3000, held: 3000 }, ...over })
const pending = (over) => ({ ...base, id: 'p1', status: 'Pending', start: inH(48), end: inH(49), replyBy: inH(20), ...over })

const therapist = (over) => ({
  id: 't1', profession: 'psychologist', verificationStatus: 'Verified', published: false,
  profile: { fullName: 'Dr. Ayesha Khan', title: 'Clinical psychologist', gender: 'female', about: 'x'.repeat(60), specialties: ['Anxiety'], languages: ['English'], sessionFee: 3000 },
  schedule: { sessionMinutes: 50, bufferMinutes: 10, weekly: { mon: [{ start: '09:00', end: '12:00' }] }, timeOff: [] },
  ...over,
})

function show(page, rows, url = '/') {
  render(
    <MemoryRouter initialEntries={[url]}>
      <Routes>
        <Route element={<Outlet context={{ appts: { rows, error: '' } }} />}>
          <Route path="*" element={page} />
        </Route>
      </Routes>
    </MemoryRouter>,
  )
}

/** The therapist's slots: three open ones and a booked one. */
function openTimes(...hours) {
  const docs = hours.map((h) => ({ id: `s${h}`, data: () => ({ start: inH(h), booked: false }) }))
  docs.push({ id: 'taken', data: () => ({ start: inH(30), booked: true }) })
  onSnapshot.mockImplementation((ref, next) => {
    next({ docs })
    return () => {}
  })
}

const options = (over) => ({
  status: 'Confirmed', canCancel: true, canReschedule: true, rescheduleBlocked: null, fee: 3000, score: 98.4, band: 'green',
  cancel: { weight: 0.25, score: 97.9, band: 'orange' }, moved: { weight: 0, score: 98.4, band: 'green' }, ...over,
})

beforeEach(() => {
  vi.clearAllMocks()
  useSession.mockReturnValue({ therapist: therapist() })
  onSnapshot.mockImplementation((ref, next) => {
    next({ docs: [] })
    return () => {}
  })
})

describe('answering requests', () => {
  it('shows the reply deadline, the fee and the note, and accepts in one click', async () => {
    const calls = routeApi(api, [['POST /appointments/:aid/accept', () => ({ status: 'Accepted' })]])
    show(<Appointments />, [pending({ note: 'Evenings are hard', replyBy: inH(2) })])
    expect(screen.getByText('“Evenings are hard”')).toBeInTheDocument()
    expect(screen.getByText('Rs 3,000')).toBeInTheDocument()
    expect(screen.getByText('2 hrs left')).toHaveClass('hot')
    await userEvent.click(screen.getByRole('button', { name: 'Accept' }))
    expect(calls).toEqual([{ method: 'POST', path: '/appointments/p1/accept', body: {} }])
  })

  it('offers at most 3 open times with a note', async () => {
    openTimes(50, 51, 74, 75)
    const calls = routeApi(api, [['POST /appointments/:aid/offer', () => ({ status: 'Offered' })]])
    show(<Appointments />, [pending()])
    await userEvent.click(screen.getByRole('button', { name: 'Offer times' }))
    const box = within(screen.getByRole('dialog'))
    expect(box.getByRole('button', { name: 'Send times' })).toBeDisabled()
    expect(box.getByRole('button', { name: `${fmtSlot(inH(30))}, taken` })).toBeDisabled()
    for (const h of [50, 74, 75]) await userEvent.click(box.getByRole('button', { name: fmtSlot(inH(h)) }))
    expect(box.getByRole('button', { name: fmtSlot(inH(51)) })).toBeDisabled()
    await userEvent.type(box.getByLabelText(/Short note/), 'Evening instead?')
    await userEvent.click(box.getByRole('button', { name: 'Send 3 times' }))
    expect(calls[0].body).toEqual({ slotIds: ['s50', 's74', 's75'], note: 'Evening instead?' })
    await waitFor(() => expect(screen.queryByRole('dialog')).not.toBeInTheDocument())
  })

  it('shows 6 days of times at once and keeps a pick from another page', async () => {
    openTimes(...[50, 74, 98, 122, 146, 170, 194])
    show(<Appointments />, [pending()])
    await userEvent.click(screen.getByRole('button', { name: 'Offer times' }))
    const box = within(screen.getByRole('dialog'))
    await userEvent.click(box.getByRole('button', { name: fmtSlot(inH(50)) }))
    expect(box.queryByRole('button', { name: fmtSlot(inH(194)) })).not.toBeInTheDocument()
    await userEvent.click(box.getByRole('button', { name: 'Later days' }))
    await userEvent.click(box.getByRole('button', { name: fmtSlot(inH(194)) }))
    expect(box.getByText('2 of 3 selected')).toBeInTheDocument()
    expect(box.getByRole('button', { name: 'Later days' })).toBeDisabled()
  })

  it('tells the therapist what declining a reschedule means', async () => {
    const calls = routeApi(api, [['POST /appointments/:aid/reject', () => ({ status: 'Confirmed' })]])
    const change = { by: 'user', state: 'asked', replyBy: inH(9), percent: 50, slots: [slot(100)] }
    show(<Appointments />, [appt({ start: inH(20), change })])
    expect(screen.getByRole('tab', { name: /Reschedule requests/ })).toHaveAttribute('aria-selected', 'true')
    expect(screen.getByText(`To ${when(change.slots[0].start)}`)).toBeInTheDocument()
    await userEvent.click(screen.getByRole('button', { name: 'Decline' }))
    const box = within(screen.getByRole('dialog'))
    expect(box.getByText(/cancel for 50% back for the next 2 hrs/)).toBeInTheDocument()
    await userEvent.click(box.getByRole('button', { name: 'Decline' }))
    expect(calls[0]).toMatchObject({ path: '/appointments/a1/reject', body: { message: '' } })
  })

  it('lists unpaid sessions and open offers, which can be withdrawn', async () => {
    const calls = routeApi(api, [['POST /appointments/:aid/withdraw', () => ({ status: 'Cancelled' })]])
    show(<Appointments />, [
      { ...base, id: 'w1', status: 'Accepted', start: inH(40), end: inH(41), payBy: inH(11) },
      { ...base, id: 'o1', status: 'Offered', start: inH(30), end: inH(31), offer: { slots: [slot(-2), slot(60)] } },
    ], '/?tab=requests')
    expect(screen.getByRole('tab', { name: /Waiting for payment.*1/ })).toBeInTheDocument()
    await userEvent.click(screen.getByRole('tab', { name: /Your offers.*1/ }))
    expect(screen.getByText(fmtWhenCap(inH(60), new Date()))).toBeInTheDocument()
    expect(screen.queryByText(fmtWhenCap(inH(-2), new Date()))).not.toBeInTheDocument()
    await userEvent.click(screen.getByRole('button', { name: 'Withdraw' }))
    await userEvent.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Withdraw' }))
    expect(calls[0].path).toBe('/appointments/o1/withdraw')
  })
})

describe('changing a booked session', () => {
  it('shows the exact effect before cancelling and sends it along', async () => {
    const calls = routeApi(api, [
      ['GET /appointments/:aid/options', () => options()],
      ['POST /appointments/:aid/cancel', () => ({ status: 'Cancelled' })],
    ])
    show(<Appointments />, [appt()], '/?tab=upcoming')
    expect(screen.getByText('Payments held').previousSibling).toHaveTextContent('Rs 3,000')
    expect(screen.getByText('Next 7 days').previousSibling).toHaveTextContent('1')
    expect(screen.getByText('Booked · paid')).toBeInTheDocument()
    await userEvent.click(screen.getByRole('button', { name: 'Cancel' }))
    const box = within(screen.getByRole('dialog'))
    expect(await box.findByText(/counts as ¼ broken session\./)).toHaveTextContent('Your score now: 98.4%. After this: 97.9% (orange badge).')
    expect(box.getByText(/gets a full refund/)).toBeInTheDocument()
    expect(box.getByRole('button', { name: 'Cancel session' })).toBeDisabled() // the client is told why
    await userEvent.type(box.getByLabelText(/Reason/), 'Hospital duty')
    await userEvent.click(box.getByRole('button', { name: 'Cancel session' }))
    expect(calls.at(-1)).toMatchObject({ path: '/appointments/a1/cancel', body: { reason: 'Hospital duty', expect: 0.25 } })
  })

  it('does nothing and shows the new effect if it changed meanwhile', async () => {
    let weight = 0.25
    routeApi(api, [
      ['GET /appointments/:aid/options', () => options({ cancel: { weight, score: 97, band: 'orange' } })],
      ['POST /appointments/:aid/cancel', () => {
        weight = 0.5
        throw httpError(409, 'The effect on your score has changed.')
      }],
    ])
    show(<Appointments />, [appt()], '/?tab=upcoming')
    await userEvent.click(screen.getByRole('button', { name: 'Cancel' }))
    await userEvent.type(await screen.findByLabelText(/Reason/), 'Ill today')
    await userEvent.click(screen.getByRole('button', { name: 'Cancel session' }))
    expect(await screen.findByText('The effect on your score has changed.')).toBeInTheDocument()
    expect(await screen.findByText(/counts as ½ broken session/)).toBeInTheDocument()
    expect(screen.getByLabelText(/Reason/)).toHaveValue('Ill today')
  })

  it('reschedules by offering new times, with both possible effects', async () => {
    openTimes(100)
    const calls = routeApi(api, [
      ['GET /appointments/:aid/options', () => options({ cancel: { weight: 1, score: 94, band: 'red' }, moved: { weight: 0.5, score: 96, band: 'orange' } })],
      ['POST /appointments/:aid/propose', () => ({ status: 'Confirmed' })],
    ])
    show(<Appointments />, [appt({ start: inH(10) })], '/?tab=upcoming')
    await userEvent.click(screen.getByRole('button', { name: 'Reschedule' }))
    expect(await screen.findByText(/Counts as ½ broken session if Sara accepts a new time, and 1 if they decline/)).toHaveTextContent('Worst case after this: 94% (red badge).')
    await userEvent.click(screen.getByRole('button', { name: fmtSlot(inH(100)) }))
    await userEvent.click(screen.getByRole('button', { name: 'Send 1 time' }))
    expect(calls.at(-1)).toMatchObject({ path: '/appointments/a1/propose', body: { slotIds: ['s100'], expect: 1 } })
  })

  it('a second reschedule can only be a cancellation', async () => {
    routeApi(api, [['GET /appointments/:aid/options', () => options({ canReschedule: false, rescheduleBlocked: "You've already rescheduled this session once." })]])
    show(<Appointments />, [appt({ therapistRescheduled: true })], '/?tab=upcoming')
    await userEvent.click(screen.getByRole('button', { name: 'Reschedule' }))
    expect(await screen.findByText(/already rescheduled this session once/)).toBeInTheDocument()
    await userEvent.click(screen.getByRole('button', { name: 'Cancel session instead' }))
    expect(await screen.findByRole('button', { name: 'Cancel session' })).toBeInTheDocument()
  })

  it('cannot change a session that has started, and keeps an overrunning one in view', () => {
    show(<Appointments />, [appt({ status: 'In progress', start: inH(-2), end: inH(-1) })], '/?tab=upcoming')
    expect(screen.getByRole('button', { name: 'Join' })).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Cancel' })).not.toBeInTheDocument()
  })
})

describe('dashboard', () => {
  it('puts requests and reschedules together, the most urgent first', () => {
    routeApi(api, [['GET /clients/shares/recent', () => ({ shares: [] })]])
    show(<Dashboard />, [
      pending({ userDisplayName: 'Bilal R.' }),
      appt({ change: { by: 'user', state: 'asked', replyBy: inH(1), slots: [slot(100)] } }),
    ])
    const links = screen.getAllByRole('link').filter((l) => l.getAttribute('href').includes('list='))
    expect(links[0]).toHaveTextContent(/Sara M\. wants to move.*1 hr left/)
    expect(links[1]).toHaveTextContent(/Bilal R\. requested/)
    expect(screen.getByText('requests to answer').previousSibling).toHaveTextContent('2')
    expect(screen.getByText(/holding Rs 3,000/)).toBeInTheDocument()
  })
})

describe('reliability and the rules', () => {
  const overview = (over) => ({ sessions: 50, broken: 2, score: 96, band: 'orange', minSessions: 10, days: 90, items: [], suspension: null, pastSuspensions: [], ...over })

  it('shows the score, what counted and when it leaves', async () => {
    routeApi(api, [['GET /therapists/me/reliability', () => overview({
      items: [{ what: 'no_show', weight: 2, at: '2026-12-01T10:00:00Z', start: '2026-12-01T09:00:00Z', appointmentId: 'x', client: 'Sara M.', leavesAt: '2027-03-01T10:00:00Z' }],
    })]])
    show(<Reliability />, [])
    expect(await screen.findByRole('img', { name: /Your score is 96%/ })).toBeInTheDocument()
    expect(screen.getAllByText('96%')).toHaveLength(2) // the big number and the marker on the bar
    expect(screen.getByText('Orange badge')).toBeInTheDocument()
    expect(screen.getByText('48 of 50 sessions kept · 2 broken sessions')).toBeInTheDocument()
    expect(screen.getByText('To the next band').previousSibling).toHaveTextContent('2.0%')
    const row = screen.getByText('Sara M.').closest('tr')
    expect(row).toHaveTextContent("You didn't join")
    expect(row).toHaveTextContent('1 Mar 2027')
  })

  it('explains a suspension, and that its sessions stop counting when it ends', async () => {
    routeApi(api, [['GET /therapists/me/reliability', () => overview({
      score: 88.8, band: 'red', broken: 5,
      suspension: { nth: 1, from: '2026-12-02T00:00:00Z', until: '2027-01-01T00:00:00Z', permanent: false, score: 88.8, broken: 5 },
      items: [{ what: 'cancelled', weight: 1, at: '2026-12-01T10:00:00Z', start: '2026-12-01T19:00:00Z', appointmentId: 'x', client: 'Ali H.', leavesAt: '2027-03-01T10:00:00Z' }],
    })]])
    show(<Reliability />, [])
    expect(await screen.findByText(/You can't take new bookings until 1 Jan 2027/)).toBeInTheDocument()
    expect(screen.getByText(/the next one would be 3 months/)).toBeInTheDocument()
    expect(screen.getByText('Ali H.').closest('tr')).toHaveTextContent('1 Jan 2027')
  })

  it('has no badge before 10 sessions', async () => {
    routeApi(api, [['GET /therapists/me/reliability', () => overview({ sessions: 6, broken: 0, score: null, band: 'new' })]])
    show(<Reliability />, [])
    expect(await screen.findByText(/Your badge appears after 10 sessions. You've had 6 so far/)).toBeInTheDocument()
  })

  it('publishing asks for the rules first, then goes live', async () => {
    const calls = routeApi(api, [
      ['POST /therapists/me/booking-rules', () => ({ version: 2 })],
      ['POST /therapists/me/publish', () => ({ published: true })],
    ])
    show(<Profile />, [])
    await userEvent.click(screen.getByRole('button', { name: 'Publish profile' }))
    expect(calls).toEqual([])
    expect(screen.getByRole('button', { name: 'Agree and publish' })).toBeDisabled()
    await userEvent.click(screen.getByRole('checkbox'))
    await userEvent.click(screen.getByRole('button', { name: 'Agree and publish' }))
    await waitFor(() => expect(calls.map((c) => c.path)).toEqual(['/therapists/me/booking-rules', '/therapists/me/publish']))
    expect(screen.queryByRole('dialog')).not.toBeInTheDocument()
  })

  it('asks for gender before publishing and saves the answer', async () => {
    const t = therapist()
    useSession.mockReturnValue({ therapist: { ...t, profile: { ...t.profile, gender: undefined } } })
    const calls = routeApi(api, [['PUT /therapists/me/profile', () => ({ ok: true })]])
    show(<Profile />, [])
    expect(screen.getByText('To publish, add: An answer for gender')).toBeInTheDocument()
    await userEvent.click(screen.getByRole('button', { name: 'Edit profile' }))
    const box = within(screen.getByRole('dialog', { name: 'Edit profile' }))
    await userEvent.selectOptions(box.getByLabelText(/Gender/), 'Man')
    await userEvent.click(box.getByRole('button', { name: 'Save profile' }))
    expect(calls[0].body.gender).toBe('male')
  })

  it('shows the weekly hours on a card that opens the editor in a popup', async () => {
    useSession.mockReturnValue({ therapist: therapist() })
    show(<Profile />, [])
    const card = screen.getByRole('region', { name: 'Weekly availability' })
    expect(card).toHaveTextContent('Mon9:00 AM to 12:00 PM')
    expect(card).toHaveTextContent('50‑minute sessions · 10‑minute breaks · 3 sessions a week')
    expect(screen.getByText('Next 7 days')).toBeInTheDocument()
    await userEvent.click(within(card).getByRole('button', { name: 'Edit availability' }))
    const box = within(screen.getByRole('dialog', { name: 'Weekly availability' }))
    await userEvent.click(box.getByRole('switch', { name: /Tuesday/ }))
    // closing keeps the edit; Discard drops it
    await userEvent.click(box.getByRole('button', { name: 'Close' }))
    expect(screen.queryByRole('dialog')).not.toBeInTheDocument()
    expect(card).toHaveTextContent('Unsaved changes')
    expect(card).toHaveTextContent('Tue')
    await userEvent.click(within(card).getByRole('button', { name: 'Edit availability' }))
    await userEvent.click(screen.getByRole('button', { name: 'Discard changes' }))
    expect(card).not.toHaveTextContent('Tue')
  })

  it('needs a session fee to publish', () => {
    const t = therapist()
    useSession.mockReturnValue({ therapist: { ...t, profile: { ...t.profile, sessionFee: null } } })
    show(<Profile />, [])
    expect(screen.getByText('To publish, add: A session fee')).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Publish profile' })).toBeDisabled()
  })

  it('previews the public profile with the score and nameless reviews', async () => {
    useSession.mockReturnValue({ therapist: therapist({ reliability: { score: 98.2, band: 'green' }, reviews: { count: 2, average: 4.5 } }) })
    onSnapshot.mockImplementation((ref, next) => {
      next({ docs: ref.path?.includes('reviews') ? [{ id: 'r', data: () => ({ stars: 5, text: 'Listened well', month: '2026-11' }) }] : [] })
      return () => {}
    })
    show(<Profile />, [])
    await userEvent.click(screen.getByRole('button', { name: 'Preview public profile' }))
    const box = within(screen.getByRole('dialog'))
    // like the app: whole percent, rounded down
    expect(box.getByText('Keeps 98% of sessions')).toBeInTheDocument()
    expect(box.getByText('4.5')).toBeInTheDocument()
    expect(box.getByText('2 reviews from clients')).toBeInTheDocument()
    expect(box.queryByText('Listened well')).not.toBeInTheDocument()
    await userEvent.click(box.getByRole('button', { name: /2 reviews from clients/ }))
    expect(box.getByText('Listened well')).toBeInTheDocument()
    expect(box.getByText(/name hidden · Nov 2026/)).toBeInTheDocument()
  })
})
