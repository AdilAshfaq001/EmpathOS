import { useEffect, useState } from 'react'
import { sendPasswordResetEmail } from 'firebase/auth'
import { auth } from '../firebase'
import { PageHeader } from '../components/AppShell'
import BackupCodes from '../components/BackupCodes'
import CodeInput from '../components/CodeInput'
import Icon from '../components/Icon'
import LicenseCard from '../components/LicenseCard'
import { Alert, Badge, Button, Modal, Panel } from '../components/ui'
import { api } from '../lib/api'
import { fmtDate, PROFESSION } from '../lib/format'
import { useSession } from '../auth/session'

function NewCodes({ onClose }) {
  const [code, setCode] = useState('')
  const [codes, setCodes] = useState(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  async function go(v = code) {
    setBusy(true)
    setError('')
    try {
      setCodes((await api('/auth/mfa/backup-codes', { method: 'POST', body: { code: v } })).backupCodes)
    } catch (e) {
      setError(e.message)
      setCode('')
    }
    setBusy(false)
  }

  return (
    <Modal title="New backup codes" onClose={onClose}>
      {codes ? (
        <>
          <p className="wp">Your old codes no longer work. Save these somewhere safe.</p>
          <BackupCodes codes={codes} />
          <div className="rowb end">
            <Button onClick={onClose}>Done</Button>
          </div>
        </>
      ) : (
        <>
          <p className="wp">Type a code from your authenticator app. This replaces all your old backup codes.</p>
          {error && <Alert tone="error">{error}</Alert>}
          <CodeInput value={code} onChange={setCode} onComplete={go} />
          <div className="rowb end">
            <Button variant="ghost" onClick={onClose}>Cancel</Button>
            <Button busy={busy} disabled={code.length !== 6} onClick={() => go()}>Create new codes</Button>
          </div>
        </>
      )}
    </Modal>
  )
}

export default function Settings() {
  const s = useSession()
  const [mfa, setMfa] = useState(null)
  const [modal, setModal] = useState(false)
  const [msg, setMsg] = useState('')
  const t = s.therapist

  useEffect(() => {
    api('/auth/mfa/status').then(setMfa).catch(() => {})
  }, [modal])

  async function resetPassword() {
    await sendPasswordResetEmail(auth, s.user.email).catch(() => {})
    setMsg(`We sent a password reset link to ${s.user.email}.`)
  }

  async function everywhere() {
    if (!confirm('Sign out on every device, including this one?')) return
    await api('/auth/mfa/signout-everywhere', { method: 'POST' })
    s.signOut('You were signed out on every device.')
  }

  return (
    <>
      <PageHeader title="Account and security" />
      <div className="wc">
        {msg && <Alert tone="ok">{msg}</Alert>}
        <div className="g2w">
          <Panel title="Sign-in">
            <div className="att">
              <div className="lr">
                <Icon name="mail" size={18} className="mu" />
                <div className="f1"><strong>Email</strong><small>{s.user?.email}</small></div>
              </div>
              <div className="lr">
                <Icon name="lock" size={18} className="mu" />
                <div className="f1"><strong>Password</strong><small>We'll email you a link to set a new one</small></div>
                <button className="lnk" onClick={resetPassword}>Change</button>
              </div>
              <div className="lr">
                <Icon name="key" size={18} className="mu" />
                <div className="f1"><strong>Two-step sign-in</strong><small>On · authenticator app</small></div>
              </div>
              <div className="lr">
                <Icon name="shield" size={18} className="mu" />
                <div className="f1">
                  <strong>Backup codes</strong>
                  <small>{mfa ? `${mfa.backupCodesLeft} of 10 left` : '…'}</small>
                </div>
                <button className="lnk" onClick={() => setModal(true)}>Make new codes</button>
              </div>
            </div>
          </Panel>
          <Panel title="Sessions">
            <p className="wp sm">You're signed out automatically after 15 minutes without activity.</p>
            <div>
              <Button variant="sec" size="sm" icon="out" onClick={everywhere}>Sign out everywhere</Button>
            </div>
          </Panel>
        </div>
        {t && (
          <Panel title="Verification">
            {t.verificationStatus === 'Verified' ? (
              <div className="att">
                <div className="lr">
                  <Icon name="check" size={18} className="okt" />
                  <div className="f1">
                    <Badge>{t.badge || PROFESSION[t.profession]?.badge}</Badge>
                    <small>Verified {fmtDate(t.verifiedAt, { year: 'numeric' })} · shown on your public profile</small>
                  </div>
                </div>
                {t.licenseExpiry ? (
                  <LicenseCard t={t} />
                ) : (
                  t.profession === 'clinical_psychologist' && (
                    <div className="lr">
                      <Icon name="cal" size={18} className="mu" />
                      <div className="f1"><strong>No expiry date</strong><small>Your degree doesn't need renewing</small></div>
                    </div>
                  )
                )}
              </div>
            ) : (
              <p className="wp">Status: {t.verificationStatus}</p>
            )}
          </Panel>
        )}
      </div>
      {modal && <NewCodes onClose={() => setModal(false)} />}
    </>
  )
}
