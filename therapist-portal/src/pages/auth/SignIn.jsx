import { useEffect, useState } from 'react'
import { Link } from 'react-router'
import { signInWithEmailAndPassword, signOut } from 'firebase/auth'
import { auth } from '../../firebase'
import AuthLayout from '../../components/AuthLayout'
import { Alert, Button, Field, PasswordField } from '../../components/ui'
import { useSession } from '../../auth/session'

// After 5 wrong passwords for an email, this browser waits 5 minutes before trying again.
// Firebase also slows down repeated wrong passwords on its side (auth/too-many-requests).
const MAX_TRIES = 5
const LOCK_MS = 5 * 60e3
const WRONG = new Set(['auth/invalid-credential', 'auth/wrong-password', 'auth/user-not-found', 'auth/invalid-email'])
const lockKey = (email) => `empathos.signin.${email.trim().toLowerCase()}`
function readLock(email) {
  try {
    return JSON.parse(localStorage.getItem(lockKey(email))) || { fails: 0, until: 0 }
  } catch {
    return { fails: 0, until: 0 }
  }
}
const writeLock = (email, v) => localStorage.setItem(lockKey(email), JSON.stringify(v))
const minutes = (ms) => {
  const m = Math.max(1, Math.ceil(ms / 60e3))
  return `${m} minute${m === 1 ? '' : 's'}`
}

export default function SignIn() {
  const s = useSession()
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [now, setNow] = useState(() => Date.now())
  const lock = email ? readLock(email) : { fails: 0, until: 0 }
  const lockedFor = lock.until - now
  useEffect(() => {
    if (lockedFor <= 0) return undefined
    const t = setTimeout(() => setNow(Date.now()), Math.min(lockedFor, 15e3))
    return () => clearTimeout(t)
  }, [lockedFor, now])

  async function submit(e) {
    e.preventDefault()
    setError('')
    const l = readLock(email)
    if (l.until > Date.now()) return setNow(Date.now())
    s.clearNotice()
    setBusy(true)
    try {
      const cred = await signInWithEmailAndPassword(auth, email, password)
      localStorage.removeItem(lockKey(email))
      const { claims } = await cred.user.getIdTokenResult()
      if (!['therapist', 'admin'].includes(claims.role)) {
        await signOut(auth)
        setError('This portal is for therapists and the admin team. Please use the EmpathOS app.')
        setBusy(false)
        return
      }
      // The PublicOnly route guard moves on once the session updates.
    } catch (err) {
      // FR1.2: never say which credential was wrong
      let text =
        err.code === 'auth/too-many-requests'
          ? 'Too many attempts. Wait a few minutes and try again.'
          : err.code === 'auth/network-request-failed'
            ? "Can't connect. Check your internet and try again."
            : 'Email or password is incorrect.'
      if (WRONG.has(err.code)) {
        const fails = l.fails + 1
        if (fails >= MAX_TRIES) {
          writeLock(email, { fails: 0, until: Date.now() + LOCK_MS })
          text = ''
        } else {
          writeLock(email, { fails, until: 0 })
          const left = MAX_TRIES - fails
          if (left <= 3) text += ` ${left} ${left === 1 ? 'try' : 'tries'} left before sign-in is paused for 5 minutes.`
        }
      }
      setError(text)
      setNow(Date.now())
      setBusy(false)
    }
  }

  return (
    <AuthLayout>
      <form onSubmit={submit} className="stack">
        <h2>Sign in</h2>
        <p className="wp">Welcome back. You'll confirm with your authenticator app next.</p>
        {s.notice && <Alert>{s.notice}</Alert>}
        {lockedFor > 0 ? (
          <Alert tone="error">
            Too many wrong passwords. Sign-in for this email is paused for {minutes(lockedFor)}. If you've forgotten your
            password, you can reset it now.
          </Alert>
        ) : (
          error && <Alert tone="error">{error}</Alert>
        )}
        <Field label="Email" type="email" value={email} onChange={(e) => setEmail(e.target.value)} required autoComplete="email" />
        <PasswordField label="Password" value={password} onChange={(e) => setPassword(e.target.value)} required autoComplete="current-password" />
        <Button full busy={busy} disabled={lockedFor > 0}>Continue</Button>
        <div className="rowb between">
          <Link to="/forgot" className="sm">Forgot password?</Link>
          <Link to="/join" className="sm">Join as a therapist</Link>
        </div>
      </form>
    </AuthLayout>
  )
}
