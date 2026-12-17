import { useState } from 'react'
import { act, render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { getDoc } from 'firebase/firestore'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import PhotoField, { PhotoDialog, PhotoPreviews } from '../components/PhotoEditor'
import { Avatar } from '../components/ui'
import { api } from './api'
import { fileProblem, turnedSize, usePhoto } from './photo'

vi.mock('./api', async (orig) => ({ ...(await orig()), api: vi.fn(async () => ({})) }))

const therapist = (photoVersion) => ({
  id: 't1',
  photoVersion,
  profile: { fullName: 'Dr. Ayesha Khan', specialties: ['Anxiety', 'Sleep', 'Grief'], sessionFee: 3000 },
  reviews: { average: 4.5 },
})

beforeEach(() => {
  URL.createObjectURL = vi.fn(() => 'blob:photo')
  URL.revokeObjectURL = vi.fn()
})
afterEach(() => vi.clearAllMocks())

describe('photo helpers', () => {
  it('turns a picture by a quarter: width and height swap', () => {
    expect(turnedSize(1600, 1200, 90)).toEqual({ width: 1200, height: 1600 })
    expect(turnedSize(1600, 1200, 180)).toEqual({ width: 1600, height: 1200 })
  })

  it('takes JPG, PNG and WebP pictures up to 20 MB', () => {
    expect(fileProblem(new File(['x'], 'a.jpg', { type: 'image/jpeg' }))).toBeNull()
    expect(fileProblem(new File(['x'], 'a.png', { type: 'image/png' }))).toBeNull()
    expect(fileProblem(new File(['x'], 'cv.pdf', { type: 'application/pdf' }))).toBe('Choose a JPG or PNG picture.')
    const big = new File(['x'], 'big.jpg', { type: 'image/jpeg' })
    Object.defineProperty(big, 'size', { value: 21 * 1024 * 1024 })
    expect(fileProblem(big)).toMatch(/over 20 MB/)
  })
})

describe('the photo on screen', () => {
  function Who({ tid, version }) {
    return <Avatar name="Ayesha Khan" size={40} src={usePhoto(tid, version)} />
  }

  it('shows initials without a photo, and the photo once it loads, downloaded once', async () => {
    const { container, rerender } = render(<Who tid="t9" version={undefined} />)
    expect(screen.getByText('AK')).toBeInTheDocument()
    expect(getDoc).not.toHaveBeenCalled()
    getDoc.mockResolvedValueOnce({ data: () => ({ data: { toUint8Array: () => new Uint8Array([1, 2]) }, mime: 'image/jpeg' }) })
    rerender(<Who tid="t9" version={1} />)
    await waitFor(() => expect(container.querySelector('img')).toHaveAttribute('src', 'blob:photo'))
    rerender(<Who tid="t9" version={1} />)
    expect(getDoc).toHaveBeenCalledTimes(1)
  })

  it("keeps the initials when the photo can't be read", async () => {
    getDoc.mockRejectedValueOnce(new Error('permission-denied'))
    render(<Who tid="t8" version={3} />)
    await act(async () => {})
    expect(screen.getByText('AK')).toBeInTheDocument()
  })
})

describe('the photo in the Edit profile window', () => {
  function Field({ t, start = null }) {
    const [draft, setDraft] = useState(start)
    return (
      <>
        <PhotoField therapist={t} draft={draft} onDraft={setDraft} />
        <output data-testid="draft">{draft === 'remove' ? 'remove' : draft ? 'new' : 'none'}</output>
      </>
    )
  }
  const draft = () => screen.getByTestId('draft').textContent

  it('without a photo: Add photo opens the editor with tips', async () => {
    render(<Field t={therapist(undefined)} />)
    expect(screen.queryByRole('button', { name: 'Remove photo' })).not.toBeInTheDocument()
    await userEvent.click(screen.getByRole('button', { name: 'Add photo' }))
    const dlg = within(screen.getByRole('dialog', { name: 'Profile photo' }))
    expect(dlg.getByText('Drag a photo here')).toBeInTheDocument()
    expect(dlg.getByText('Just you: no group photos, logos or text')).toBeInTheDocument()
  })

  it('Remove waits for Save profile, and can be undone; nothing is sent from here', async () => {
    render(<Field t={therapist(2)} />)
    await userEvent.click(screen.getByRole('button', { name: 'Remove photo' }))
    expect(draft()).toBe('remove')
    expect(screen.getByText(/will be removed when you save/)).toBeInTheDocument()
    await userEvent.click(screen.getByRole('button', { name: 'Keep my photo' }))
    expect(draft()).toBe('none')
    expect(api).not.toHaveBeenCalled()
  })

  it('a new photo waits for Save profile; Undo drops it', async () => {
    render(<Field t={therapist(2)} start={{ blob: new Blob(['x']), url: 'blob:new' }} />)
    expect(screen.getByText(/saved with the rest when you press Save profile/)).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Change your photo' }).querySelector('img')).toHaveAttribute('src', 'blob:new')
    await userEvent.click(screen.getByRole('button', { name: 'Undo' }))
    expect(draft()).toBe('none')
  })

  it('refuses a file that is not a picture, and says why', async () => {
    render(<PhotoDialog therapist={therapist(undefined)} onClose={() => {}} onPicked={() => {}} />)
    const file = new File(['%PDF'], 'cv.pdf', { type: 'application/pdf' })
    await userEvent.upload(screen.getByLabelText('Choose a photo'), file, { applyAccept: false })
    expect(await screen.findByText('Choose a JPG or PNG picture.')).toBeInTheDocument()
  })
})

describe('how clients will see it', () => {
  it("copies the app's Find a therapist card: photo tile, rating, name, two specialties and the fee", () => {
    const { container } = render(<PhotoPreviews therapist={therapist(1)} profile={{ specialties: ['Anxiety', 'Sleep', 'Grief'], sessionFee: '3000' }} url="data:image/jpeg;base64,x" />)
    expect(screen.getByText('Find a therapist')).toBeInTheDocument()
    expect(screen.getByText('4.5')).toBeInTheDocument()
    expect(screen.getByText('Dr. Ayesha Khan')).toBeInTheDocument()
    expect(screen.getByText('Anxiety · Sleep')).toBeInTheDocument()
    expect(screen.getByText('Rs 3,000')).toBeInTheDocument()
    expect(container.querySelectorAll('img')).toHaveLength(2) // the tile, the profile, a session
  })

  it('a new therapist shows "New"; before a picture is framed, the initials', () => {
    render(<PhotoPreviews therapist={{ ...therapist(undefined), reviews: {} }} profile={{ specialties: [] }} url={null} />)
    expect(screen.getByText('New')).toBeInTheDocument()
    expect(screen.getAllByText('AK')).toHaveLength(2)
  })
})
