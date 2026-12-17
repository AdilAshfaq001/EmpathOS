import { useEffect, useRef, useState } from 'react'
import { doc, onSnapshot } from 'firebase/firestore'
import { db } from '../firebase'
import { api } from '../lib/api'
import { fmtDate } from '../lib/format'
import { RENEW_FROM_DAYS, licenseDaysLeft } from '../lib/license'
import { inDays } from '../lib/notifications'
import Icon from './Icon'
import { Alert, Button } from './ui'

/** In Account and security: until when the PMDC registration is valid, and sending a renewed one. */
export default function LicenseCard({ t }) {
  const [renewal, setRenewal] = useState(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const input = useRef(null)

  useEffect(
    () => onSnapshot(doc(db, 'therapists', t.id, 'private', 'renewal'), (s) => setRenewal(s.exists() ? s.data() : null), () => {}),
    [t.id],
  )

  const left = licenseDaysLeft(t.licenseExpiry)
  if (left == null) return null
  const over = left < 0
  const soon = left <= 30
  const on = fmtDate(t.licenseExpiry, { weekday: undefined, month: 'long', year: 'numeric' })
  const waiting = !!t.renewalWaiting
  const declined = !waiting && renewal?.status === 'Declined'

  async function send(e) {
    const file = e.target.files?.[0]
    e.target.value = ''
    if (!file) return
    setBusy(true)
    setError('')
    try {
      const form = new FormData()
      form.append('file', file)
      await api('/therapists/me/renewal', { method: 'POST', form })
    } catch (err) {
      setError(err.message)
    }
    setBusy(false)
  }

  return (
    <>
      <div className="lr">
        <Icon name="cal" size={18} className={over ? 'dngt' : soon ? 'wrnt' : 'mu'} />
        <div className="f1">
          <strong>{over ? `PMDC registration expired on ${on}` : `PMDC registration valid until ${on}`}</strong>
          <small>
            {over ? 'Your profile is hidden and new bookings are stopped. Sessions already booked still go ahead.'
              : soon ? `It expires ${inDays(left)}. Send the renewed one so your profile stays up.`
                : "We'll remind you 30, 7 and 1 days before."}
          </small>
        </div>
        {!waiting && left <= RENEW_FROM_DAYS && (
          <>
            <input ref={input} type="file" hidden aria-label="Renewed PMDC certificate" accept=".pdf,.jpg,.jpeg,.png,application/pdf,image/jpeg,image/png" onChange={send} />
            <Button variant={soon ? 'pri' : 'sec'} size="sm" icon="upload" busy={busy} onClick={() => input.current.click()}>Upload renewed certificate</Button>
          </>
        )}
      </div>
      {waiting && (
        <Alert tone="info" icon="clock">
          We're checking your renewal{renewal?.submittedAt ? `, sent ${fmtDate(renewal.submittedAt)}` : ''}. This usually takes 2 to 3 working days.
        </Alert>
      )}
      {declined && (
        <Alert tone="warn" icon="alert">
          <strong>Your renewal wasn't approved.</strong> {renewal.reason} You can send another one.
        </Alert>
      )}
      {error && <Alert tone="error">{error}</Alert>}
    </>
  )
}
