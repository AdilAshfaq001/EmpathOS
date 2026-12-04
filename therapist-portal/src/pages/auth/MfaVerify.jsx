import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router'
import { signInWithCustomToken } from 'firebase/auth'
import { auth } from '../../firebase'
import AuthLayout from '../../components/AuthLayout'
import CodeInput from '../../components/CodeInput'
import Icon from '../../components/Icon'
import { Alert, Button, Field, Loading } from '../../components/ui'
import { api } from '../../lib/api'
import { useSession } from '../../auth/session'

export default function MfaVerify() {
  const nav = useNavigate()
  const s = useSession()
  const [ready, setReady] = useState(false)
  const [backup, setBackup] = useState(false)
  const [code, setCode] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [statusError, setStatusError] = useState('')
  const [attempt, setAttempt] = useState(0)

  // Only show the code form once we KNOW two-step sign-in is set up.
  // If the check fails, show the error and a retry, never the form.
  useEffect(() => {
    let live = true
    api('/auth/mfa/status', { fresh: true })
      .then((r) => {
        if (!live) return
        if (r.enrolled) setReady(true)
        else nav('/2fa/setup', { replace: true })
      })
      .catch((e) => live && setStatusError(e.message))
    return () => {
      live = false
    }
  }, [nav, attempt])

  async function verify(v = code) {
    if (!v) return
    setBusy(true)
    setError('')
    try {
      const r = await api('/auth/mfa/verify', { method: 'POST', body: { code: v } })
      if (r.usedBackupCode) sessionStorage.setItem('backupCodesLeft', String(r.backupCodesLeft))
      await signInWithCustomToken(auth, r.customToken)
      // Route guard moves on once the new token (with mfa) arrives.
    } catch (e) {
      setError(e.message)
      setCode('')
      setBusy(false)
    }
  }

  return (
    <AuthLayout>
      <div className="stack">
        <h2>Enter your code</h2>
        {statusError ? (
          <>
            <Alert tone="error">{statusError}</Alert>
            <Button
              full
              variant="sec"
              onClick={() => {
                setStatusError('')
                setAttempt((n) => n + 1)
              }}
            >
              Try again
            </Button>
          </>
        ) : !ready ? (
          <Loading />
        ) : (
          <>
            <p className="wp">
              {backup
                ? 'Type one of the backup codes you saved when you set up two-step sign-in. Each code works once.'
                : 'Open your authenticator app and type the 6-digit code for EmpathOS.'}
            </p>
            {error && <Alert tone="error">{error}</Alert>}
            {backup ? (
              <Field label="Backup code" value={code} onChange={(e) => setCode(e.target.value)} placeholder="abcd-efgh" autoFocus autoComplete="off" />
            ) : (
              <CodeInput value={code} onChange={setCode} onComplete={verify} />
            )}
            <Button full busy={busy} disabled={backup ? code.length < 8 : code.length !== 6} onClick={() => verify()}>
              Verify and sign in
            </Button>
            <div className="card2">
              <Icon name="key" size={18} />
              <span>
                {backup ? 'Have your phone? ' : 'Lost your phone? '}
                <button
                  className="lnk"
                  onClick={() => {
                    setBackup(!backup)
                    setCode('')
                    setError('')
                  }}
                >
                  {backup ? 'Use your authenticator app' : 'Use a backup code'}
                </button>
              </span>
            </div>
          </>
        )}
        <p className="wp sm">
          Signed in as {s.user?.email} · <button className="lnk" onClick={() => s.signOut()}>Not you?</button>
        </p>
      </div>
    </AuthLayout>
  )
}
