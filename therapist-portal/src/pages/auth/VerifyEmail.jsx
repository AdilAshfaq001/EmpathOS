import { useEffect, useState } from 'react'
import { sendEmailVerification } from 'firebase/auth'
import { auth } from '../../firebase'
import AuthLayout from '../../components/AuthLayout'
import Icon from '../../components/Icon'
import { Alert, Button } from '../../components/ui'
import { useSession } from '../../auth/session'

export default function VerifyEmail() {
  const s = useSession()
  const [msg, setMsg] = useState('')
  const [cooldown, setCooldown] = useState(0)

  // Check every 5 seconds whether the link has been clicked
  useEffect(() => {
    const t = setInterval(async () => {
      const u = auth.currentUser
      if (!u) return
      await u.reload()
      if (u.emailVerified) s.refresh()
    }, 5000)
    return () => clearInterval(t)
  }, [s])

  useEffect(() => {
    if (cooldown <= 0) return undefined
    const t = setTimeout(() => setCooldown(cooldown - 1), 1000)
    return () => clearTimeout(t)
  }, [cooldown])

  async function resend() {
    try {
      await sendEmailVerification(auth.currentUser)
      setMsg('We sent a new link.')
    } catch {
      setMsg('Please wait a minute before asking for another link.')
    }
    setCooldown(60)
  }

  return (
    <AuthLayout>
      <div className="stack">
        <span className="bigic"><Icon name="mail" size={28} /></span>
        <h2>Check your email</h2>
        <p className="wp">
          We sent a verification link to <strong>{s.user?.email}</strong>. Open it to continue. This page moves on by
          itself once you've clicked it.
        </p>
        {msg && <Alert>{msg}</Alert>}
        <Button full onClick={() => s.refresh()}>I've verified my email</Button>
        <Button full variant="sec" disabled={cooldown > 0} onClick={resend}>
          {cooldown > 0 ? `Resend link in ${cooldown}s` : 'Resend link'}
        </Button>
        <p className="wp sm c">
          Wrong account? <button className="lnk" onClick={() => s.signOut()}>Sign out</button>
        </p>
      </div>
    </AuthLayout>
  )
}
