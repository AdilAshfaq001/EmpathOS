import { MemoryRouter, Route, Routes } from 'react-router'
import { act, render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { onSnapshot, updateDoc } from 'firebase/firestore'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { useSession } from '../auth/session'
import { api } from '../lib/api'
import { licenseDaysLeft } from '../lib/license'
import { NotificationsContext, describe as explain } from '../lib/notifications'
import Renewal from '../pages/admin/Renewal'
import AppShell, { PageHeader } from './AppShell'
import Bell from './Bell'
import LicenseCard from './LicenseCard'

vi.mock('../auth/session', async (orig) => ({ ...(await orig()), useSession: vi.fn() }))
vi.mock('../lib/api', () => ({ api: vi.fn() }))

const note = (id, type, payload = {}, read = false) => ({ id, type, payload, at: new Date(Date.now() - 5 * 60e3), read })
const show = (rows, extra = {}) =>
  render(
    <MemoryRouter initialEntries={['/dashboard']}>
      <NotificationsContext.Provider value={{ rows, error: false, ...extra }}>
        <Bell />
        <Routes>
          <Route path="/dashboard" element={<p>Home</p>} />
          <Route path="/appointments" element={<p>Appointments page</p>} />
        </Routes>
      </NotificationsContext.Provider>
    </MemoryRouter>,
  )

describe('the bell', () => {
  it('counts the unread ones; opening one marks it read and goes to the right page', async () => {
    show([
      note('n1', 'booking_request', { client: 'Sara M.', when: 'Thu 3 Dec · 5:00 PM', replyBy: 'Wed 2 Dec · 5:00 PM' }),
      note('n2', 'booking_paid', { client: 'Ali R.', when: 'Fri 4 Dec · 6:00 PM', amount: 3000 }, true),
    ])
    await userEvent.click(screen.getByRole('button', { name: 'Notifications, 1 unread' }))
    const list = within(screen.getByRole('dialog', { name: 'Notifications' }))
    expect(list.getByText('Fri 4 Dec · 6:00 PM · Rs 3,000')).toBeInTheDocument()
    await userEvent.click(list.getByText('Sara M. asked for a session'))
    expect(updateDoc).toHaveBeenCalledTimes(1)
    expect(screen.getByText('Appointments page')).toBeInTheDocument()
    expect(screen.queryByRole('dialog')).not.toBeInTheDocument()
  })

  it('closes with Escape, says when there is nothing, and is not there for admins', async () => {
    const { unmount } = show([])
    await userEvent.click(screen.getByRole('button', { name: 'Notifications' }))
    expect(screen.getByText(/Nothing yet/)).toBeInTheDocument()
    await userEvent.keyboard('{Escape}')
    expect(screen.queryByRole('dialog')).not.toBeInTheDocument()
    unmount()
    render(<MemoryRouter><PageHeader title="Queue" /></MemoryRouter>)
    expect(screen.queryByRole('button', { name: /Notifications/ })).not.toBeInTheDocument()
  })

  it('has words and a page for everything the backend sends a therapist', () => {
    const types = ['booking_request', 'request_expired', 'request_withdrawn', 'booking_paid', 'payment_expired', 'offer_picked', 'offer_declined', 'offer_ended', 'move_requested', 'move_withdrawn', 'move_picked', 'move_declined', 'appointment_cancelled', 'appointment_reminder', 'appointment_no_show', 'walked_out', 'payout_released', 'session_room_closed', 'reliability_warning', 'reliability_suspended', 'verification', 'license_expiring', 'license_expired', 'license_renewed', 'license_declined']
    for (const type of types) {
      const d = explain({ type, payload: { client: 'Sara M.', with: 'Sara M.', when: 'Thu 3 Dec · 5:00 PM', status: 'Verified', weight: 1, minutes: 10, score: 92, until: 'Mon 4 Jan', on: '4 Jan 2027', days: 7 } })
      expect(d.title, type).not.toBe("There's an update on your account")
      expect(d.to, type).toMatch(/^\//)
      expect(`${d.title} ${d.text}`, type).not.toMatch(/undefined|NaN|null/)
    }
  })
})

describe('the sidebar', () => {
  it('opens the profile from the photo and name', () => {
    useSession.mockReturnValue({ user: { uid: 't1' }, therapist: { id: 't1', verificationStatus: 'Verified', profession: 'psychiatrist', profile: { fullName: 'Dr. Omar Siddiqui' } } })
    render(<MemoryRouter initialEntries={['/dashboard']}><AppShell /></MemoryRouter>)
    expect(screen.getByRole('link', { name: 'Dr. Omar Siddiqui: open your profile' })).toHaveAttribute('href', '/profile')
  })
})

describe('PMDC registration', () => {
  const day = (n) => new Date(Date.UTC(...new Date(Date.now() + n * 864e5).toLocaleDateString('en-CA', { timeZone: 'Asia/Karachi' }).split('-').map((x, i) => (i === 1 ? x - 1 : +x))))
  const card = (t, renewal) => {
    onSnapshot.mockImplementationOnce((ref, next) => {
      next({ exists: () => !!renewal, data: () => renewal })
      return () => {}
    })
    return render(<LicenseCard t={{ id: 't1', ...t }} />)
  }
  beforeEach(() => api.mockReset())

  it('counts the last valid day as valid', () => {
    expect([licenseDaysLeft(day(0)), licenseDaysLeft(day(-1)), licenseDaysLeft(day(30)), licenseDaysLeft(null)]).toEqual([0, -1, 30, null])
  })

  it('shows the date; the renewal button comes when it is close', () => {
    card({ licenseExpiry: day(300) })
    expect(screen.getByText(/PMDC registration valid until/)).toBeInTheDocument()
    expect(screen.queryByRole('button')).not.toBeInTheDocument()
  })

  it('sends a renewed certificate once it has expired', async () => {
    api.mockResolvedValue({ status: 'Waiting' })
    card({ licenseExpiry: day(-1), licenseExpired: true })
    expect(screen.getByText(/PMDC registration expired on/)).toBeInTheDocument()
    await userEvent.upload(screen.getByLabelText('Renewed PMDC certificate'), new File(['x'], 'pmdc.pdf', { type: 'application/pdf' }))
    await waitFor(() => expect(api).toHaveBeenCalledWith('/therapists/me/renewal', expect.objectContaining({ method: 'POST' })))
  })

  it('says when it is being checked, and why it was not approved', () => {
    card({ licenseExpiry: day(3), renewalWaiting: true }, { status: 'Waiting', submittedAt: new Date() })
    expect(screen.getByText(/We're checking your renewal/)).toBeInTheDocument()
    expect(screen.queryByRole('button')).not.toBeInTheDocument()
    card({ licenseExpiry: day(3) }, { status: 'Declined', reason: "It's last year's." })
    expect(screen.getByText(/It's last year's\. You can send another one/)).toBeInTheDocument()
  })

  it('an admin approves a renewal only after checking the register and entering the date', async () => {
    api.mockImplementation(async (path, o) =>
      o?.method === 'POST' ? { status: 'Approved' } : o?.raw ? { blob: async () => new Blob(['x']) }
        : { therapistId: 't1', name: 'Dr. Omar Siddiqui', status: 'Waiting', expiry: day(-1), expired: true, submittedAt: new Date(), fields: { pmdcNumber: '12345-P', nameOnPmdc: 'Omar Siddiqui' }, file: { id: 'f1', kind: 'pmdc_renewal', name: 'pmdc.pdf', mime: 'application/pdf' } })
    URL.createObjectURL ||= () => 'blob:x'
    URL.revokeObjectURL ||= () => {}
    render(
      <MemoryRouter initialEntries={['/admin/renewals/t1']}>
        <Routes><Route path="/admin/renewals/:tid" element={<Renewal />} /><Route path="/admin" element={<p>Queue</p>} /></Routes>
      </MemoryRouter>,
    )
    const approve = await screen.findByRole('button', { name: 'Approve' })
    await userEvent.type(screen.getByLabelText(/Reason/), 'On the register')
    expect(approve).toBeDisabled()
    await userEvent.click(screen.getByRole('checkbox'))
    await act(async () => { await userEvent.type(screen.getByLabelText(/valid until/), '2028-12-31') })
    await userEvent.click(approve)
    expect(await screen.findByText('Queue')).toBeInTheDocument()
    expect(api).toHaveBeenCalledWith('/admin/renewals/t1/decision', expect.objectContaining({ body: { approve: true, reason: 'On the register', registerChecked: true, licenseExpiry: '2028-12-31' } }))
  })
})
