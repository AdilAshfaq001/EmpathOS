import { MemoryRouter } from 'react-router'
import { fireEvent, render, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { useSession } from '../../auth/session'
import { api } from '../../lib/api'
import SignOutModal from '../../components/SignOutModal'
import Join from './Join'
import SignIn from './SignIn'
import VerifyEmail from './VerifyEmail'
import { signInWithEmailAndPassword } from 'firebase/auth'

vi.mock('../../auth/session', () => ({ useSession: vi.fn() }))
vi.mock('firebase/auth', () => ({
  getAuth: vi.fn(() => ({ currentUser: null })),
  onIdTokenChanged: vi.fn(() => () => {}),
  signOut: vi.fn(async () => {}),
  signInWithEmailAndPassword: vi.fn(),
  sendEmailVerification: vi.fn(),
}))
vi.mock('../../lib/api', () => ({ api: vi.fn() }))

const show = (ui) => render(<MemoryRouter>{ui}</MemoryRouter>)

describe('check your email', () => {
  let refresh
  beforeEach(() => {
    refresh = vi.fn()
    useSession.mockReturnValue({ user: { email: 'a@example.com' }, refresh, signOut: vi.fn() })
  })

  it('says so when the email is not verified yet', async () => {
    let answer
    refresh.mockReturnValue(new Promise((r) => (answer = r)))
    show(<VerifyEmail />)
    await userEvent.click(screen.getByRole('button', { name: "I've verified my email" }))
    expect(screen.getByRole('button', { name: /Checking/ })).toBeDisabled()
    answer(false)
    expect(await screen.findByText(/Your email isn't verified yet/)).toBeInTheDocument()
    expect(screen.getByRole('button', { name: "I've verified my email" })).toBeEnabled()
  })

  it('shows nothing extra when it is verified (the route moves on)', async () => {
    refresh.mockResolvedValue(true)
    show(<VerifyEmail />)
    await userEvent.click(screen.getByRole('button', { name: "I've verified my email" }))
    expect(screen.queryByRole('alert')).not.toBeInTheDocument()
    expect(screen.queryByText(/isn't verified yet/)).not.toBeInTheDocument()
  })

  it('tells a failed check apart from a not-yet', async () => {
    refresh.mockRejectedValue(new Error('offline'))
    show(<VerifyEmail />)
    await userEvent.click(screen.getByRole('button', { name: "I've verified my email" }))
    expect(await screen.findByText(/We couldn't check right now/)).toBeInTheDocument()
  })
})

describe('join: phone number', () => {
  it('keeps only digits, spaces and a leading +', async () => {
    show(<Join />)
    const phone = screen.getByLabelText(/Phone/)
    await userEvent.type(phone, '+92a 300-12+34')
    expect(phone).toHaveValue('+92 3001234')
  })

  it('flags a short number when leaving the field and blocks sending', async () => {
    show(<Join />)
    const phone = screen.getByLabelText(/Phone/)
    await userEvent.type(phone, '0300 12')
    expect(screen.queryByText(/at least 10 digits/)).not.toBeInTheDocument()
    await userEvent.tab()
    expect(screen.getByText('Enter the full number, at least 10 digits.')).toBeInTheDocument()
    fireEvent.submit(phone.closest('form'))
    expect(screen.getByText('Check your phone number.')).toBeInTheDocument()
    expect(api).not.toHaveBeenCalled()
  })
})

describe('sign out', () => {
  it('asks first, and only signs out on Sign out', async () => {
    const signOut = vi.fn(async () => {})
    const onClose = vi.fn()
    useSession.mockReturnValue({ signOut })
    render(<SignOutModal onClose={onClose} />)
    await userEvent.click(screen.getByRole('button', { name: 'Stay signed in' }))
    expect(onClose).toHaveBeenCalled()
    expect(signOut).not.toHaveBeenCalled()
    await userEvent.click(screen.getByRole('button', { name: /Sign out/ }))
    expect(signOut).toHaveBeenCalled()
  })
})

describe('sign in: wrong passwords', () => {
  it('warns as tries run out, then pauses sign-in for that email', async () => {
    useSession.mockReturnValue({ notice: '', clearNotice: vi.fn() })
    signInWithEmailAndPassword.mockRejectedValue(Object.assign(new Error('x'), { code: 'auth/invalid-credential' }))
    show(<SignIn />)
    await userEvent.type(screen.getByLabelText('Email'), 'a@example.com')
    await userEvent.type(screen.getByLabelText('Password'), 'wrong')
    const go = screen.getByRole('button', { name: 'Continue' })
    await userEvent.click(go)
    expect(await screen.findByText('Email or password is incorrect.')).toBeInTheDocument()
    await userEvent.click(go)
    expect(await screen.findByText(/3 tries left before sign-in is paused/)).toBeInTheDocument()
    await userEvent.click(go)
    await userEvent.click(go)
    expect(await screen.findByText(/1 try left/)).toBeInTheDocument()
    await userEvent.click(go)
    expect(await screen.findByText(/Sign-in for this email is paused for 5 minutes/)).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Continue' })).toBeDisabled()
    expect(signInWithEmailAndPassword).toHaveBeenCalledTimes(5)
    // another email isn't affected
    await userEvent.clear(screen.getByLabelText('Email'))
    await userEvent.type(screen.getByLabelText('Email'), 'b@example.com')
    expect(screen.getByRole('button', { name: 'Continue' })).toBeEnabled()
  })
})

describe('sign in: the password can be shown', () => {
  it('the eye button shows the password, and hides it again', async () => {
    useSession.mockReturnValue({ notice: '', clearNotice: vi.fn() })
    show(<SignIn />)
    const field = screen.getByLabelText('Password')
    await userEvent.type(field, 'secret-words')
    expect(field).toHaveAttribute('type', 'password')
    await userEvent.click(screen.getByRole('button', { name: 'Show password' }))
    expect(field).toHaveAttribute('type', 'text')
    expect(field).toHaveValue('secret-words')
    await userEvent.click(screen.getByRole('button', { name: 'Hide password' }))
    expect(field).toHaveAttribute('type', 'password')
  })
})
