import { MemoryRouter } from 'react-router'
import { render, screen, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { useSession } from '../../auth/session'
import { api } from '../../lib/api'
import Profile from './Profile'

vi.mock('../../lib/api', () => ({ api: vi.fn(async () => ({})) }))
vi.mock('../../auth/session', () => ({ useSession: vi.fn() }))

const therapist = {
  id: 't1',
  profession: 'psychiatrist',
  verificationStatus: 'Verified',
  published: true,
  badge: 'License verified with PMDC',
  profile: {
    fullName: 'Dr. Ayesha Khan',
    title: 'Consultant psychiatrist',
    gender: 'female',
    yearsExperience: 9,
    about: 'I help adults with anxiety and low mood, at their own pace.',
    specialties: ['Anxiety', 'Sleep'],
    languages: ['Urdu', 'English'],
    sessionFee: 3000,
    city: '',
  },
  schedule: { sessionMinutes: 50, bufferMinutes: 10, weekly: { mon: [{ start: '10:00', end: '13:00' }] }, timeOff: [] },
  bookingRules: { version: 99 },
}

const show = () => render(<MemoryRouter><Profile /></MemoryRouter>)
const card = () => within(screen.getByRole('heading', { name: 'Public profile' }).closest('.pnl'))

describe('Profile: the public profile is shown, and edited in a window', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    useSession.mockReturnValue({ therapist, user: { uid: 't1' } })
  })

  it('shows the saved profile as text, not as fields', () => {
    show()
    const c = card()
    expect(c.getByText('Consultant psychiatrist')).toBeInTheDocument()
    expect(c.getByText('9 years')).toBeInTheDocument()
    expect(c.getByText('Woman')).toBeInTheDocument()
    expect(c.getByText('Not shown')).toBeInTheDocument() // no city
    expect(c.getByText('Rs 3,000')).toBeInTheDocument()
    expect(c.getByText('I help adults with anxiety and low mood, at their own pace.')).toBeInTheDocument()
    expect(c.getByText('Anxiety')).toBeInTheDocument()
    expect(c.getByText('Urdu')).toBeInTheDocument()
    expect(c.queryByRole('textbox')).not.toBeInTheDocument()
  })

  it('marks what is still missing', () => {
    useSession.mockReturnValue({ therapist: { ...therapist, profile: { fullName: 'Dr. Ayesha Khan' } }, user: { uid: 't1' } })
    show()
    expect(card().getAllByText('Not added yet').length).toBeGreaterThanOrEqual(4)
  })

  it('Edit profile opens the editor; Save sends the profile and closes it', async () => {
    show()
    await userEvent.click(card().getByRole('button', { name: 'Edit profile' }))
    const dlg = within(screen.getByRole('dialog', { name: 'Edit profile' }))
    expect(dlg.getByRole('button', { name: 'Save profile' })).toBeDisabled() // nothing changed yet
    const fee = dlg.getByLabelText(/^Session fee \(Rs\)/)
    await userEvent.clear(fee)
    await userEvent.type(fee, '3500')
    await userEvent.click(dlg.getByRole('button', { name: 'Save profile' }))
    expect(api).toHaveBeenCalledWith('/therapists/me/profile', {
      method: 'PUT',
      body: expect.objectContaining({ sessionFee: 3500, yearsExperience: 9, title: 'Consultant psychiatrist' }),
    })
    expect(screen.queryByRole('dialog', { name: 'Edit profile' })).not.toBeInTheDocument()
    expect(screen.getByText('Saved. Your public profile is updated.')).toBeInTheDocument()
  })

  it('closing keeps the edits as unsaved; Discard drops them', async () => {
    show()
    await userEvent.click(card().getByRole('button', { name: 'Edit profile' }))
    let dlg = within(screen.getByRole('dialog', { name: 'Edit profile' }))
    await userEvent.clear(dlg.getByLabelText('City (optional)'))
    await userEvent.type(dlg.getByLabelText('City (optional)'), 'Lahore')
    await userEvent.click(dlg.getByRole('button', { name: 'Close' }))
    expect(card().getByText('Unsaved changes')).toBeInTheDocument()
    expect(card().getByText('Lahore')).toBeInTheDocument()

    await userEvent.click(card().getByRole('button', { name: 'Edit profile' }))
    dlg = within(screen.getByRole('dialog', { name: 'Edit profile' }))
    await userEvent.click(dlg.getByRole('button', { name: 'Discard changes' }))
    expect(card().queryByText('Unsaved changes')).not.toBeInTheDocument()
    expect(card().getByText('Not shown')).toBeInTheDocument()
    expect(api).not.toHaveBeenCalled()
  })

  it('the photo is changed in Edit profile, and saved with the rest', async () => {
    useSession.mockReturnValue({ therapist: { ...therapist, photoVersion: 3 }, user: { uid: 't1' } })
    show()
    expect(card().queryByRole('button', { name: /photo/i })).not.toBeInTheDocument() // only shown on the card
    await userEvent.click(card().getByRole('button', { name: 'Edit profile' }))
    const dlg = within(screen.getByRole('dialog', { name: 'Edit profile' }))
    await userEvent.click(dlg.getByRole('button', { name: 'Remove photo' }))
    expect(api).not.toHaveBeenCalled()
    await userEvent.click(dlg.getByRole('button', { name: 'Save profile' }))
    expect(api).toHaveBeenCalledTimes(1) // the text didn't change: only the photo
    expect(api).toHaveBeenCalledWith('/therapists/me/photo', { method: 'DELETE' })
    expect(screen.queryByRole('dialog', { name: 'Edit profile' })).not.toBeInTheDocument()
  })

  it('a save the server refuses stays open with the reason', async () => {
    api.mockRejectedValueOnce(new Error('The fee must be a whole number of rupees.'))
    show()
    await userEvent.click(card().getByRole('button', { name: 'Edit profile' }))
    const dlg = within(screen.getByRole('dialog', { name: 'Edit profile' }))
    await userEvent.type(dlg.getByLabelText('Years of experience'), '0')
    await userEvent.click(dlg.getByRole('button', { name: 'Save profile' }))
    expect(await dlg.findByText('The fee must be a whole number of rupees.')).toBeInTheDocument()
    expect(screen.getByRole('dialog', { name: 'Edit profile' })).toBeInTheDocument()
  })
})
