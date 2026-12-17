import { useEffect, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router'
import { PageHeader } from '../../components/AppShell'
import Icon from '../../components/Icon'
import { Alert, Button, Chip, Field, Loading, Panel } from '../../components/ui'
import { api } from '../../lib/api'
import { fmtDate, fmtDateTime } from '../../lib/format'
import { DocViewer } from './Case'

/** A psychiatrist's renewed PMDC certificate: check it, then approve it with the new date. */
export default function Renewal() {
  const { tid } = useParams()
  const nav = useNavigate()
  const [r, setR] = useState(null)
  const [checked, setChecked] = useState(false)
  const [expiry, setExpiry] = useState('')
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState('')
  const [error, setError] = useState('')

  useEffect(() => {
    api(`/admin/renewals/${tid}`).then(setR, (e) => setError(e.message))
  }, [tid])

  async function decide(approve) {
    setBusy(approve ? 'yes' : 'no')
    setError('')
    try {
      await api(`/admin/renewals/${tid}/decision`, {
        method: 'POST',
        body: { approve, reason, registerChecked: checked, licenseExpiry: approve ? expiry : null },
      })
      nav('/admin?tab=renewals', { replace: true })
    } catch (e) {
      setError(e.message)
      setBusy('')
    }
  }

  if (!r) return <div className="wc">{error ? <Alert tone="error">{error}</Alert> : <Loading />}</div>
  const open = r.status === 'Waiting'
  const why = reason.trim().length >= 5
  return (
    <>
      <PageHeader
        title={r.name}
        crumb={<Link to="/admin?tab=renewals">PMDC renewals</Link>}
        right={<Chip tone={r.expired ? 'dng' : 'wait'}>{r.expired ? 'Expired' : 'Expires'} {fmtDate(r.expiry, { weekday: undefined, year: 'numeric' })}</Chip>}
      />
      <div className="wc">
        {error && <Alert tone="error">{error}</Alert>}
        <div className="case">
          <DocViewer tid={tid} files={[r.file]} />
          <div className="cchk">
            <Panel title="Registration">
              <dl className="kv">
                <div><dt>PMDC number</dt><dd className="sel">{r.fields.pmdcNumber}</dd></div>
                <div><dt>Name on PMDC</dt><dd>{r.fields.nameOnPmdc}</dd></div>
                <div><dt>Sent</dt><dd>{fmtDateTime(r.submittedAt)}</dd></div>
              </dl>
              <a className="lnk ext" href="https://www.pmdc.pk/" target="_blank" rel="noreferrer">
                <Icon name="link" size={14} /> Open the PMDC online register
              </a>
            </Panel>
            <Panel title="Decision">
              {open ? (
                <>
                  <div className="ck">
                    <label>
                      <input type="checkbox" checked={checked} onChange={(e) => setChecked(e.target.checked)} />
                      <span>The register shows this registration as current, with the date below</span>
                    </label>
                  </div>
                  <Field label="PMDC registration valid until" type="date" value={expiry} onChange={(e) => setExpiry(e.target.value)} />
                  <Field
                    label="Reason (written to the audit log)"
                    textarea
                    value={reason}
                    onChange={(e) => setReason(e.target.value)}
                    hint="If you don't approve it, this is shown to the therapist."
                  />
                  <div className="rowb">
                    <Button icon="check" busy={busy === 'yes'} disabled={!checked || !expiry || !why || !!busy} onClick={() => decide(true)}>Approve</Button>
                    <Button variant="ghost" className="dang" busy={busy === 'no'} disabled={!why || !!busy} onClick={() => decide(false)}>Don't approve</Button>
                  </div>
                </>
              ) : (
                <p className="wp sm">Decided: {r.status}{r.reason ? ` · ${r.reason}` : ''}</p>
              )}
            </Panel>
          </div>
        </div>
      </div>
    </>
  )
}
