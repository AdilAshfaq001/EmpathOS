import { useEffect, useRef, useState } from 'react'
import AuthLayout from '../../components/AuthLayout'
import Icon from '../../components/Icon'
import { Alert, Button, Field, Loading, Select } from '../../components/ui'
import { api } from '../../lib/api'
import { FILE_LABELS, PROFESSION, fmtBytes } from '../../lib/format'
import { useSession } from '../../auth/session'

const PMDC_QUALS = ['FCPS Psychiatry', 'MCPS Psychiatry', 'MD Psychiatry']
const HEC_DEGREES = [
  'MS Clinical Psychology',
  'MPhil Clinical Psychology',
  'PhD Clinical Psychology',
  'BS Psychology + ADCP',
  'BS Psychology + PGD Clinical Psychology',
]
const ATTESTATION = ['Paper attestation (stamp)', 'HEC e-attestation']

const EMPTY = {
  pmdc: { pmdcNumber: '', nameOnPmdc: '', qualification: '', institution: '', year: '' },
  hec: { degree: '', university: '', year: '', attestationType: '', hecStampNumber: '' },
}

function formatCnic(v) {
  const d = v.replace(/\D/g, '').slice(0, 13)
  return [d.slice(0, 5), d.slice(5, 12), d.slice(12)].filter(Boolean).join('-')
}

function Upload({ kind, file, optional, maxBytes, onUploaded }) {
  const input = useRef(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  async function pick(e) {
    const f = e.target.files?.[0]
    e.target.value = ''
    if (!f) return
    if (f.size > maxBytes) return setError(`Must be ${fmtBytes(maxBytes)} or smaller.`)
    setError('')
    setBusy(true)
    try {
      const form = new FormData()
      form.append('kind', kind)
      form.append('file', f)
      onUploaded(await api('/therapists/me/credentials/files', { method: 'POST', form }))
    } catch (err) {
      setError(err.message)
    }
    setBusy(false)
  }

  return (
    <div className={`up${file ? ' done' : ''}${error ? ' bad' : ''}`}>
      <Icon name={file ? 'check' : 'upload'} size={22} />
      <div>
        <strong>
          {FILE_LABELS[kind]}
          {optional && <em> (optional)</em>}
        </strong>
        <small>{error || (file ? `${file.name} · ${fmtBytes(file.size)}` : `PDF, JPG or PNG up to ${fmtBytes(maxBytes)}`)}</small>
      </div>
      <input ref={input} type="file" accept=".pdf,.jpg,.jpeg,.png,application/pdf,image/jpeg,image/png" hidden onChange={pick} />
      <Button type="button" variant="sec" size="sm" busy={busy} onClick={() => input.current.click()}>
        {file ? 'Replace' : 'Upload'}
      </Button>
    </div>
  )
}

export default function Credentials() {
  const s = useSession()
  const [app, setApp] = useState(null)
  const [fields, setFields] = useState(null)
  const [cnic, setCnic] = useState('')
  const [files, setFiles] = useState({})
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const profession = s.therapist?.profession
  const track = profession === 'psychiatrist' ? 'pmdc' : 'hec'

  useEffect(() => {
    api('/therapists/me/application')
      .then((a) => {
        setApp(a)
        setFiles(Object.fromEntries(a.files.map((f) => [f.kind, f])))
        const prev = a.case?.fields
        setFields(prev ? { ...EMPTY[track], ...prev, year: String(prev.year ?? '') } : EMPTY[track])
      })
      .catch((e) => setError(e.message))
  }, [track])

  const set = (k) => (e) => setFields({ ...fields, [k]: e.target.value })
  const required = app?.requiredFiles || []
  const missing = required.filter((k) => !files[k])
  const cnicOk = /^\d{5}-\d{7}-\d$/.test(cnic)
  const fieldsOk = fields && Object.values(fields).every((v) => String(v).trim())
  const canSubmit = cnicOk && fieldsOk && missing.length === 0

  async function submit(e) {
    e.preventDefault()
    setBusy(true)
    setError('')
    try {
      await api('/therapists/me/credentials', {
        method: 'POST',
        body: { cnic, [track]: { ...fields, year: Number(fields.year) } },
      })
      // The therapist document's status changes; the route guard moves to the status page.
    } catch (err) {
      setError(err.message)
      setBusy(false)
    }
  }

  const info = PROFESSION[profession]
  return (
    <AuthLayout wide side="Your documents are only seen by the EmpathOS verification team, and every view is written to an audit log.">
      <form className="stack" onSubmit={submit}>
        <div className="stp">
          <span className="on"><i><Icon name="check" size={14} /></i>Account</span>
          <span className="on"><i>2</i>Credentials</span>
          <span><i>3</i>Review</span>
        </div>
        <h2>Your credentials</h2>
        <p className="wp">
          Track: {info?.label} · verified with {info?.body}
        </p>
        {s.therapist?.verificationStatus === 'Needs more information' && app?.case?.reason && (
          <Alert tone="warn" icon="flag">
            <strong>The review team needs more information.</strong>
            <br />
            {app.case.reason}
          </Alert>
        )}
        {error && <Alert tone="error">{error}</Alert>}
        {!app || !fields ? (
          !error && <Loading />
        ) : (
          <>
            {track === 'pmdc' ? (
              <div className="g2">
                <Field label="PMDC registration number" value={fields.pmdcNumber} onChange={set('pmdcNumber')} required />
                <Field label="Full name exactly as on PMDC" value={fields.nameOnPmdc} onChange={set('nameOnPmdc')} required />
                <Select label="Psychiatry qualification" options={PMDC_QUALS} value={fields.qualification} onChange={set('qualification')} required />
                <Field label="Institution" value={fields.institution} onChange={set('institution')} required />
                <Field label="Year" type="number" min="1960" max={new Date().getFullYear()} value={fields.year} onChange={set('year')} required />
              </div>
            ) : (
              <div className="g2">
                <Select label="Clinical degree" options={HEC_DEGREES} value={fields.degree} onChange={set('degree')} required />
                <Field label="University" value={fields.university} onChange={set('university')} required hint="Must be on HEC's recognised list" />
                <Field label="Year" type="number" min="1960" max={new Date().getFullYear()} value={fields.year} onChange={set('year')} required />
                <Select label="Attestation type" options={ATTESTATION} value={fields.attestationType} onChange={set('attestationType')} required />
                <Field label="HEC stamp or attestation number" value={fields.hecStampNumber} onChange={set('hecStampNumber')} required />
              </div>
            )}
            <Field
              label="CNIC number"
              value={cnic}
              onChange={(e) => setCnic(formatCnic(e.target.value))}
              placeholder="12345-1234567-1"
              inputMode="numeric"
              required
              hint={app.case ? 'Enter it again; we only keep it encrypted.' : 'Stored encrypted. Only the verification team sees it in full.'}
            />
            <div className="ups">
              {[...required, ...(app.optionalFiles || [])].map((k) => (
                <Upload
                  key={k}
                  kind={k}
                  file={files[k]}
                  optional={!required.includes(k)}
                  maxBytes={app.maxUploadBytes}
                  onUploaded={(f) => setFiles((prev) => ({ ...prev, [k]: f }))}
                />
              ))}
            </div>
            <Button full busy={busy} disabled={!canSubmit}>
              Submit for review
            </Button>
            {!canSubmit && (
              <small className="hint">
                {missing.length
                  ? `Add ${missing.length} more required document${missing.length > 1 ? 's' : ''} to submit.`
                  : 'Fill in every field to submit.'}
              </small>
            )}
          </>
        )}
        <p className="wp sm c">
          <button type="button" className="lnk" onClick={() => s.signOut()}>Sign out</button> and finish later. Uploaded documents are kept.
        </p>
      </form>
    </AuthLayout>
  )
}
