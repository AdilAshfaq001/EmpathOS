import { useEffect, useRef, useState } from 'react'
import AuthLayout from '../../components/AuthLayout'
import Icon from '../../components/Icon'
import { Alert, Button, Field, Loading, Select } from '../../components/ui'
import { api } from '../../lib/api'
import { FILE_LABELS, PROFESSION, fmtBytes } from '../../lib/format'
import { useSession } from '../../auth/session'
import SignOutModal from '../../components/SignOutModal'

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

const YEAR_NOW = new Date().getFullYear()
const digitsOnly = (v, max) => v.replace(/\D/g, '').slice(0, max)

/** The year must be a 4-digit year from 1960 to this year (the API checks the same). */
function yearError(v) {
  if (!v) return ''
  if (v.length < 4) return 'Enter the full year, e.g. 2018.'
  const y = Number(v)
  if (y < 1960 || y > YEAR_NOW) return `Enter a year from 1960 to ${YEAR_NOW}.`
  return ''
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

/**
 * The credentials form. On its own page (`Credentials`) for a first application; inside the
 * portal's Verification tab (`inPortal`) when the review team asked for more information.
 */
export function CredentialsForm({ inPortal = false }) {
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

  const [touched, setTouched] = useState({})
  const [askOut, setAskOut] = useState(false)
  const set = (k) => (e) => setFields({ ...fields, [k]: e.target.value })
  const touch = (k) => () => setTouched((t) => ({ ...t, [k]: true }))
  const yearProblem = fields ? yearError(fields.year) : ''
  const cnicProblem = cnic && !/^\d{5}-\d{7}-\d$/.test(cnic) ? 'Enter all 13 digits of your CNIC.' : ''
  const yearField = fields && (
    <Field
      label="Year"
      inputMode="numeric"
      placeholder="e.g. 2018"
      value={fields.year}
      onChange={(e) => setFields({ ...fields, year: digitsOnly(e.target.value, 4) })}
      onBlur={touch('year')}
      error={touched.year ? yearProblem : ''}
      required
    />
  )
  const required = app?.requiredFiles || []
  const missing = required.filter((k) => !files[k])
  const cnicOk = /^\d{5}-\d{7}-\d$/.test(cnic)
  const fieldsOk = fields && Object.values(fields).every((v) => String(v).trim()) && !yearProblem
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
    <>
      <form className="stack marks" onSubmit={submit}>
        {!inPortal && (
          <>
            <div className="stp">
              <span className="on"><i><Icon name="check" size={14} /></i>Account</span>
              <span className="on"><i>2</i>Credentials</span>
              <span><i>3</i>Review</span>
            </div>
            <h2>Your credentials</h2>
            <p className="wp">
              Track: {info?.label} · verified with {info?.body}
            </p>
          </>
        )}
        <p className="wp sm reqnote" aria-hidden="true">Fields and documents marked <b>*</b> are required.</p>
        {!inPortal && s.therapist?.verificationStatus === 'Needs more information' && (
          <Alert tone="warn" icon="flag">
            <strong>The review team needs more information.</strong>
            <br />
            {app?.case?.reason || s.therapist.decisionReason || 'Check your details and documents, then submit again.'}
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
                {yearField}
              </div>
            ) : (
              <div className="g2">
                <Select label="Clinical degree" options={HEC_DEGREES} value={fields.degree} onChange={set('degree')} required />
                <Field label="University" value={fields.university} onChange={set('university')} required hint="Must be on HEC's recognised list" />
                {yearField}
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
              onBlur={touch('cnic')}
              error={touched.cnic ? cnicProblem : ''}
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
            <Button full={!inPortal} busy={busy} disabled={!canSubmit}>
              {inPortal ? 'Send for review again' : 'Submit for review'}
            </Button>
            {!canSubmit && (
              <small className="hint">
                {missing.length
                  ? `Add ${missing.length} more required document${missing.length > 1 ? 's' : ''} to submit.`
                  : yearProblem || (cnic && !cnicOk)
                    ? 'Check the fields marked in red to submit.'
                    : 'Fill in every field to submit.'}
              </small>
            )}
          </>
        )}
        {!inPortal && (
          <p className="wp sm c">
            <button type="button" className="lnk" onClick={() => setAskOut(true)}>Sign out</button> and finish later. Uploaded documents are kept.
          </p>
        )}
      </form>
      {askOut && (
        <SignOutModal
          onClose={() => setAskOut(false)}
          note="Uploaded documents are kept. Details you typed on this page aren't saved until you submit."
        />
      )}
    </>
  )
}

export default function Credentials() {
  return (
    <AuthLayout wide side="Your documents are only seen by the EmpathOS verification team, and every view is written to an audit log.">
      <CredentialsForm />
    </AuthLayout>
  )
}
