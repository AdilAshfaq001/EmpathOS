import { MemoryRouter } from 'react-router'
import { render, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { describe, expect, it, vi } from 'vitest'
import { useSession } from '../../auth/session'
import { api } from '../../lib/api'
import { homeFor } from '../../auth/session.jsx'
import Status from './Status'

vi.mock('../../auth/session', async (orig) => ({ ...(await orig()), useSession: vi.fn() }))
vi.mock('../../lib/api', () => ({ api: vi.fn() }))

const show = (therapist) => {
  useSession.mockReturnValue({ therapist: { profession: 'clinical_psychologist', ...therapist } })
  render(
    <MemoryRouter>
      <Status />
    </MemoryRouter>,
  )
}

describe('verification page', () => {
  it("shows the reviewer's request and lets them update the application right there", async () => {
    const calls = []
    api.mockImplementation(async (path, opts) => {
      calls.push([path, opts?.body])
      if (path === '/therapists/me/application')
        return {
          files: ['attested_degree', 'cnic_front', 'cnic_back', 'selfie'].map((kind) => ({ id: kind, kind, name: `${kind}.pdf`, size: 1000 })),
          requiredFiles: ['attested_degree', 'cnic_front', 'cnic_back', 'selfie'],
          optionalFiles: [],
          maxUploadBytes: 10485760,
          case: {
            reason: 'Blurry scan',
            fields: { degree: 'MS Clinical Psychology', university: 'GCU', year: 2018, attestationType: 'HEC e-attestation', hecStampNumber: 'A1' },
          },
        }
      return { status: 'Submitted' }
    })
    show({ verificationStatus: 'Needs more information', decisionReason: 'The degree scan is blurry. Upload a clearer copy.' })
    expect(screen.getByText('The review team needs more information')).toBeInTheDocument()
    expect(screen.getByText('The degree scan is blurry. Upload a clearer copy.')).toBeInTheDocument()
    expect(screen.queryByRole('link', { name: /application/ })).not.toBeInTheDocument()
    expect(await screen.findByLabelText(/University/)).toHaveValue('GCU') // their earlier answers, ready to change
    expect(screen.getByText(/cnic_front\.pdf/)).toBeInTheDocument() // uploads are kept
    await userEvent.type(screen.getByLabelText(/CNIC number/), '3520212345671')
    await userEvent.click(screen.getByRole('button', { name: 'Send for review again' }))
    const sent = calls.find(([p]) => p === '/therapists/me/credentials')
    expect(sent[1]).toMatchObject({ cnic: '35202-1234567-1', hec: { university: 'GCU', year: 2018 } })
  })

  it('opens the Verification tab, not the sign-up page, when more information is needed', () => {
    const base = { user: {}, isStaff: true, emailVerified: true, mfa: true, role: 'therapist' }
    expect(homeFor({ ...base, therapist: { verificationStatus: 'Needs more information' } })).toBe('/onboarding/status')
    expect(homeFor({ ...base, therapist: { verificationStatus: 'Draft' } })).toBe('/onboarding/credentials')
  })

  it('points a draft to the application', () => {
    show({ verificationStatus: 'Draft' })
    expect(screen.getByRole('link', { name: 'Finish my application' })).toHaveAttribute('href', '/onboarding/credentials')
  })

  it('still shows the waiting state', () => {
    show({ verificationStatus: 'Submitted' })
    expect(screen.getByText("We're checking your documents")).toBeInTheDocument()
  })
})
