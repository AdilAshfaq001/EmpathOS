import { useCallback, useEffect, useState } from 'react'
import { PageHeader } from '../../components/AppShell'
import { Alert, Button, Chip, Field, Loading, Modal, Panel } from '../../components/ui'
import { api } from '../../lib/api'
import { fmtDate } from '../../lib/format'

function ReasonModal({ therapist, action, onClose, onDone }) {
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const suspend = action === 'suspend'

  async function go() {
    setBusy(true)
    try {
      await api(`/admin/therapists/${therapist.therapistId}/${action}`, { method: 'POST', body: { reason } })
      onDone()
    } catch (e) {
      setError(e.message)
      setBusy(false)
    }
  }

  return (
    <Modal title={`${suspend ? 'Suspend' : 'Restore'} ${therapist.name}`} onClose={onClose}>
      {suspend && (
        <p className="wp">
          This hides their profile, signs them out everywhere, cancels their future appointments (clients are told) and
          switches off their guidance rules.
        </p>
      )}
      {error && <Alert tone="error">{error}</Alert>}
      <Field label="Reason (written to the audit log)" textarea value={reason} onChange={(e) => setReason(e.target.value)} autoFocus />
      <div className="rowb end">
        <Button variant="ghost" onClick={onClose}>Cancel</Button>
        <Button variant={suspend ? 'danger' : 'pri'} busy={busy} disabled={reason.trim().length < 5} onClick={go}>
          {suspend ? 'Suspend' : 'Restore'}
        </Button>
      </div>
    </Modal>
  )
}

export default function Therapists() {
  const [rows, setRows] = useState(null)
  const [q, setQ] = useState('')
  const [modal, setModal] = useState(null)
  const [error, setError] = useState('')

  const load = useCallback(() => {
    api('/admin/therapists')
      .then((d) => setRows(d.therapists))
      .catch((e) => setError(e.message))
  }, [])
  useEffect(load, [load])

  const shown = (rows || []).filter((r) => r.name.toLowerCase().includes(q.toLowerCase()))
  const verified = (rows || []).filter((r) => r.status === 'Verified').length

  return (
    <>
      <PageHeader
        title="Therapists"
        right={<input className="inp srch" placeholder="Search" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Search therapists" />}
      />
      <div className="wc">
        {error && <Alert tone="error">{error}</Alert>}
        <Panel title={`${verified} verified therapist${verified === 1 ? '' : 's'}`}>
          {!rows ? (
            <Loading />
          ) : shown.length === 0 ? (
            <p className="wp sm">No therapists yet.</p>
          ) : (
            <table className="tbl">
              <thead>
                <tr><th>Therapist</th><th>Verified with</th><th>Since</th><th>Valid until</th><th>Profile</th><th>Status</th><th /></tr>
              </thead>
              <tbody>
                {shown.map((r) => (
                  <tr key={r.therapistId}>
                    <td><strong>{r.name}</strong></td>
                    <td>{r.verifiedWith}</td>
                    <td>{fmtDate(r.verifiedAt, { year: 'numeric', weekday: undefined })}</td>
                    <td>{r.licenseExpiry ? fmtDate(r.licenseExpiry, { year: 'numeric', weekday: undefined }) : 'No expiry'}</td>
                    <td>{r.published ? 'Published' : 'Hidden'}</td>
                    <td><Chip tone={r.status === 'Verified' && !r.licenseExpired ? 'ok' : 'dng'}>{r.status !== 'Verified' ? r.status : r.licenseExpired ? 'PMDC expired' : 'Active'}</Chip></td>
                    <td className="r">
                      {r.status === 'Suspended' ? (
                        <Button variant="sec" size="sm" onClick={() => setModal({ r, action: 'restore' })}>Restore</Button>
                      ) : (
                        <Button variant="ghost" size="sm" className="dang" onClick={() => setModal({ r, action: 'suspend' })}>Suspend</Button>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </Panel>
      </div>
      {modal && (
        <ReasonModal
          therapist={modal.r}
          action={modal.action}
          onClose={() => setModal(null)}
          onDone={() => {
            setModal(null)
            load()
          }}
        />
      )}
    </>
  )
}
