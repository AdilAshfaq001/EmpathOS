import { useEffect, useRef, useState } from 'react'
import { useNavigate } from 'react-router'
import { signInWithCustomToken } from 'firebase/auth'
import { QRCodeSVG } from 'qrcode.react'
import { auth } from '../../firebase'
import AuthLayout from '../../components/AuthLayout'
import BackupCodes from '../../components/BackupCodes'
import CodeInput from '../../components/CodeInput'
import { Alert, Button, Loading } from '../../components/ui'
import { api } from '../../lib/api'
import { useSession } from '../../auth/session'

export default function MfaSetup() {
  const nav = useNavigate()
  const s = useSession()
  const started = useRef(false)
  const [setup, setSetup] = useState(null)
  const [code, setCode] = useState('')
  const [result, setResult] = useState(null) // {backupCodes, customToken}
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [showSecret, setShowSecret] = useState(false)

  useEffect(() => {
    if (started.current) return // StrictMode runs effects twice; one secret only
    started.current = true
    api('/auth/mfa/setup', { method: 'POST', fresh: true })
      .then(setSetup)
      .catch((e) => (e.status === 409 ? nav('/2fa', { replace: true }) : setError(e.message)))
  }, [nav])

  async function enable(v = code) {
    if (v.length !== 6) return
    setBusy(true)
    setError('')
    try {
      setResult(await api('/auth/mfa/enable', { method: 'POST', body: { code: v } }))
    } catch (e) {
      setError(e.message)
      setCode('')
    }
    setBusy(false)
  }

  async function finish() {
    setBusy(true)
    try {
      await signInWithCustomToken(auth, result.customToken)
    } catch {
      setError('Something went wrong. Sign in again with your new authenticator code.')
      setBusy(false)
    }
  }

  if (result) {
    return (
      <AuthLayout wide>
        <div className="stack">
          <h2>Save your backup codes</h2>
          <p className="wp">
            If you lose your phone, each of these codes lets you sign in once. Keep them somewhere safe, such as a
            password manager. You won't see them again.
          </p>
          {error && <Alert tone="error">{error}</Alert>}
          <BackupCodes codes={result.backupCodes} />
          <Button full busy={busy} onClick={finish}>
            I've saved my codes
          </Button>
        </div>
      </AuthLayout>
    )
  }

  return (
    <AuthLayout wide>
      <div className="stack">
        <h2>Turn on two-step sign-in</h2>
        <p className="wp">Every therapist and admin account needs this to protect client records.</p>
        {error && <Alert tone="error">{error}</Alert>}
        {!setup ? (
          !error && <Loading label="Preparing your setup code…" />
        ) : (
          <>
            <div className="enr">
              <div className="qr">
                <QRCodeSVG value={setup.otpauthUri} size={168} />
              </div>
              <ol>
                <li>Install Google Authenticator, Microsoft Authenticator or a similar app.</li>
                <li>Scan this code with the app.</li>
                <li>Type the 6-digit code it shows.</li>
              </ol>
            </div>
            {showSecret ? (
              <div className="card2">
                <span>
                  Setup key: <code className="sel">{setup.secret}</code>
                </span>
              </div>
            ) : (
              <button className="lnk sm left" onClick={() => setShowSecret(true)}>
                Can't scan? Enter a setup key instead
              </button>
            )}
            <div className="fld">
              <span>6-digit code</span>
              <CodeInput value={code} onChange={setCode} onComplete={enable} />
            </div>
            <Button full busy={busy} disabled={code.length !== 6} onClick={() => enable()}>
              Turn on two-step sign-in
            </Button>
          </>
        )}
        <p className="wp sm c">
          Signed in as {s.user?.email} · <button className="lnk" onClick={() => s.signOut()}>Not you?</button>
        </p>
      </div>
    </AuthLayout>
  )
}
