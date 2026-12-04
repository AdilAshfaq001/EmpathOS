import { render, screen } from '@testing-library/react'
import { MemoryRouter } from 'react-router'
import { describe, expect, it, vi } from 'vitest'
import App from './App'
import { api } from './lib/api'
import { routeApi } from './test/fakeApi'

vi.mock('./lib/api', () => ({ api: vi.fn() }))
const session = vi.hoisted(() => ({ current: null }))
vi.mock('./auth/session', async (importOriginal) => ({
  ...(await importOriginal()),
  useSession: () => session.current,
}))

const verified = {
  loading: false,
  user: { uid: 't1', email: 'dr@example.com' },
  isStaff: true,
  role: 'therapist',
  emailVerified: true,
  mfa: true,
  therapist: { verificationStatus: 'Verified', profession: 'clinical_psychologist', profile: { fullName: 'Dr. Ayesha Khan' } },
  signOut: vi.fn(),
}

function at(path, s = verified) {
  session.current = s
  routeApi(api, [
    ['GET /clients/shares/recent', () => ({ shares: [] })],
    ['GET /clients', () => ({ clients: [] })],
    ['GET /notebooks', () => ({ notebooks: [] })],
  ])
  return render(
    <MemoryRouter initialEntries={[path]}>
      <App />
    </MemoryRouter>,
  )
}

// The pages behind the "verified" guard read the appointments that AppShell
// shares through the outlet context; the guard in between must pass it on.
describe('routes inside the workspace shell', () => {
  it('opens the dashboard with the shared appointments', async () => {
    at('/dashboard')
    expect(await screen.findByText('Shared with you this week')).toBeInTheDocument()
    expect(screen.getByRole('link', { name: /^Appointments/ })).toBeInTheDocument()
  })

  it('opens appointments', async () => {
    at('/appointments')
    expect(await screen.findByRole('tab', { name: /^Requests/ })).toBeInTheDocument()
  })

  it('sends an unverified therapist to their application status', async () => {
    at('/dashboard', { ...verified, therapist: { ...verified.therapist, verificationStatus: 'Under review' } })
    expect(await screen.findByRole('link', { name: /^Profile and availability/ })).toBeInTheDocument()
    expect(screen.queryByText('Shared with you this week')).not.toBeInTheDocument()
  })

  it('asks a signed-in therapist without 2FA for their code', async () => {
    at('/dashboard', { ...verified, mfa: false })
    expect(await screen.findByRole('heading', { name: /Enter your code|Set up two-step sign-in/ })).toBeInTheDocument()
  })
})
