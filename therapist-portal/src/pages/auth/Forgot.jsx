import { useState } from 'react'
import { Link } from 'react-router'
import { sendPasswordResetEmail } from 'firebase/auth'
import { auth } from '../../firebase'
import AuthLayout from '../../components/AuthLayout'
import { Alert, Button, Field } from '../../components/ui'

export default function Forgot() {
  const [email, setEmail] = useState('')
  const [sent, setSent] = useState(false)
  const [busy, setBusy] = useState(false)

  async function submit(e) {
    e.preventDefault()
    setBusy(true)
    try {
      await sendPasswordResetEmail(auth, email)
    } catch {
      // FR1.4: same reply whether or not the email exists
    }
    setSent(true)
    setBusy(false)
  }

  return (
    <AuthLayout>
      <form onSubmit={submit} className="stack">
        <h2>Reset your password</h2>
        {sent ? (
          <Alert tone="ok">If an account exists for {email}, we've sent a link to reset the password. Check your inbox and spam folder.</Alert>
        ) : (
          <>
            <p className="wp">Enter your account email and we'll send you a reset link.</p>
            <Field label="Email" type="email" value={email} onChange={(e) => setEmail(e.target.value)} required autoComplete="email" />
            <Button full busy={busy}>Send reset link</Button>
          </>
        )}
        <p className="wp sm c">
          <Link to="/signin">Back to sign in</Link>
        </p>
      </form>
    </AuthLayout>
  )
}
