import { useState } from 'react'
import { Link } from 'react-router'
import { signInWithEmailAndPassword, signOut } from 'firebase/auth'
import { auth } from '../../firebase'
import AuthLayout from '../../components/AuthLayout'
import { Alert, Button, Field } from '../../components/ui'
import { useSession } from '../../auth/session'

export default function SignIn() {
  const s = useSession()
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  async function submit(e) {
    e.preventDefault()
    setError('')
    s.clearNotice()
    setBusy(true)
    try {
      const cred = await signInWithEmailAndPassword(auth, email, password)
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
      setError(
        err.code === 'auth/too-many-requests'
          ? 'Too many attempts. Wait a few minutes and try again.'
          : err.code === 'auth/network-request-failed'
            ? "Can't connect. Check your internet and try again."
            : 'Email or password is incorrect.',
      )
      setBusy(false)
    }
  }

  return (
    <AuthLayout>
      <form onSubmit={submit} className="stack">
        <h2>Sign in</h2>
        <p className="wp">Welcome back. You'll confirm with your authenticator app next.</p>
        {s.notice && <Alert>{s.notice}</Alert>}
        {error && <Alert tone="error">{error}</Alert>}
        <Field label="Email" type="email" value={email} onChange={(e) => setEmail(e.target.value)} required autoComplete="email" />
        <Field label="Password" type="password" value={password} onChange={(e) => setPassword(e.target.value)} required autoComplete="current-password" />
        <Button full busy={busy}>Continue</Button>
        <div className="rowb between">
          <Link to="/forgot" className="sm">Forgot password?</Link>
          <Link to="/join" className="sm">Join as a therapist</Link>
        </div>
      </form>
    </AuthLayout>
  )
}
