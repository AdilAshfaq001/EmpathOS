import { useEffect, useRef, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router'
import { PageHeader } from '../../components/AppShell'
import Icon from '../../components/Icon'
import { Alert, Button, Chip, Field, Loading, Panel } from '../../components/ui'
import { api } from '../../lib/api'
import { FILE_LABELS, fmtDateTime, PROFESSION } from '../../lib/format'

const CHECKS = {
  PMDC: [
    ['nameMatches', 'Name matches CNIC and the PMDC record'],
    ['registrationCurrent', 'PMDC registration exists and is current'],
    ['psychiatryListed', 'PMDC record lists a psychiatry qualification'],
    ['selfieMatches', 'Selfie matches the CNIC photo'],
  ],
  HEC: [
    ['nameMatches', 'Name matches CNIC'],
    ['degreeMatches', 'Degree, university and year match the HEC result'],
    ['hecChecked', 'Attestation checked on the HEC portal'],
    ['selfieMatches', 'Selfie matches the CNIC photo'],
  ],
}
const REGISTER_LINKS = {
  PMDC: ['PMDC online register', 'https://www.pmdc.pk/'],
  HEC: ['HEC e-services', 'https://eservices.hec.gov.pk/'],
}
const FIELD_LABELS = {
  pmdcNumber: 'PMDC registration number',
  nameOnPmdc: 'Name on PMDC',
  qualification: 'Qualification',
  institution: 'Institution',
  degree: 'Degree',
  university: 'University',
  year: 'Year',
  attestationType: 'Attestation type',
  hecStampNumber: 'HEC stamp / attestation number',
}

async function blobUrl(path) {
  const res = await api(path, { raw: true })
  return URL.createObjectURL(await res.blob())
}

// Short labels and a fixed reading order: identity first, then qualifications.
const DOC_ORDER = ['cnic_front', 'cnic_back', 'selfie', 'qualification_certificate', 'attested_degree', 'experience_certificate']
const DOC_SHORT = {
  cnic_front: 'CNIC front',
  cnic_back: 'CNIC back',
  selfie: 'Selfie with CNIC',
  qualification_certificate: 'Psychiatry certificate',
  attested_degree: 'Attested degree',
  experience_certificate: 'Experience letter',
  pmdc_renewal: 'Renewed PMDC certificate',
}

export function DocViewer({ tid, files: unsorted }) {
  const files = [...unsorted].sort((a, b) => DOC_ORDER.indexOf(a.kind) - DOC_ORDER.indexOf(b.kind))
  const [active, setActive] = useState(files[0]?.id)
  const [urls, setUrls] = useState({})
  const [error, setError] = useState('')
  const urlsRef = useRef({})

  useEffect(() => {
    if (!active || urlsRef.current[active]) return
    // Each view is audit-logged by the backend.
    blobUrl(`/admin/therapists/${tid}/files/${active}`)
      .then((u) => {
        urlsRef.current[active] = u
        setUrls({ ...urlsRef.current })
      })
      .catch((e) => setError(e.message))
  }, [tid, active])

  useEffect(() => () => Object.values(urlsRef.current).forEach(URL.revokeObjectURL), [])

  const f = files.find((x) => x.id === active)
  return (
    <div className="cdoc">
      <div className="doctabs" role="tablist" aria-label="Submitted documents">
        {files.map((x) => (
          <button
            key={x.id}
            role="tab"
            aria-selected={x.id === active}
            className={x.id === active ? 'on' : ''}
            title={FILE_LABELS[x.kind]}
            onClick={() => setActive(x.id)}
          >
            <Icon name={x.mime === 'application/pdf' ? 'doc2' : 'eye'} size={14} />
            {DOC_SHORT[x.kind] || FILE_LABELS[x.kind] || x.kind}
          </button>
        ))}
      </div>
      {f && (
        <div className="docbar">
          <span title={f.name}>{f.name}</span>
          {urls[active] && (
            <a className="lnk" href={urls[active]} target="_blank" rel="noreferrer">
              <Icon name="link" size={14} /> Open in new tab
            </a>
          )}
        </div>
      )}
      <div className="docv">
        {error ? (
          <Alert tone="error">{error}</Alert>
        ) : !urls[active] ? (
          <Loading label="Decrypting document…" />
        ) : f.mime === 'application/pdf' ? (
          <iframe title={f.name} src={urls[active]} />
        ) : (
          <img alt={FILE_LABELS[f.kind]} src={urls[active]} />
        )}
      </div>
    </div>
  )
}

export default function Case() {
  const { tid } = useParams()
  const nav = useNavigate()
  const [data, setData] = useState(null)
  const [error, setError] = useState('')
  const [checks, setChecks] = useState({})
  const [reason, setReason] = useState('')
  const [expiry, setExpiry] = useState('')
  const [busy, setBusy] = useState('')
  const [uploading, setUploading] = useState(false)
  const evidenceInput = useRef(null)
  const loaded = useRef(false)

  useEffect(() => {
    if (loaded.current) return // opening a case is audit-logged; avoid StrictMode double call
    loaded.current = true
    api(`/admin/cases/${tid}`)
      .then((d) => {
        setData(d)
        setChecks(d.case.checks || {})
      })
      .catch((e) => setError(e.message))
  }, [tid])

  if (error && !data) return <div className="wc"><Alert tone="error">{error}</Alert></div>
  if (!data) return <div className="wc"><Loading /></div>

  const track = data.case.track
  const open = ['Submitted', 'Under review'].includes(data.status)
  const allChecked = CHECKS[track].every(([k]) => checks[k])
  const needsExpiry = track === 'PMDC'
  const canApprove = allChecked && data.evidence.length > 0 && reason.trim().length >= 5 && (!needsExpiry || expiry)

  async function addEvidence(e) {
    const file = e.target.files?.[0]
    e.target.value = ''
    if (!file) return
    setUploading(true)
    setError('')
    try {
      const form = new FormData()
      form.append('file', file)
      const ev = await api(`/admin/cases/${tid}/evidence`, { method: 'POST', form })
      setData({ ...data, evidence: [...data.evidence, ev] })
    } catch (err) {
      setError(err.message)
    }
    setUploading(false)
  }

  async function viewEvidence(id) {
    window.open(await blobUrl(`/admin/cases/${tid}/evidence/${id}`), '_blank', 'noopener')
  }

  async function decide(decision) {
    setBusy(decision)
    setError('')
    try {
      await api(`/admin/cases/${tid}/decision`, {
        method: 'POST',
        body: { decision, reason, checks, licenseExpiry: needsExpiry && expiry ? expiry : null },
      })
      nav('/admin', { replace: true })
    } catch (e) {
      setError(e.message)
      setBusy('')
    }
  }

  const [linkLabel, linkUrl] = REGISTER_LINKS[track]
  return (
    <>
      <PageHeader
        title={data.name}
        crumb={<Link to="/admin">Review queue</Link>}
        right={<Chip tone={open ? 'wait' : data.status === 'Verified' ? 'ok' : 'mut'}>{data.status}</Chip>}
      />
      <div className="wc">
        {error && <Alert tone="error">{error}</Alert>}
        <div className="case">
          <DocViewer tid={tid} files={data.files} />
          <div className="cchk">
            <Panel title="Application" right={<small className="mu">{PROFESSION[data.profession]?.label} · {track}</small>}>
              <dl className="kv">
                {Object.entries(data.case.fields).map(([k, v]) => (
                  <div key={k}><dt>{FIELD_LABELS[k] || k}</dt><dd>{String(v)}</dd></div>
                ))}
                <div><dt>CNIC</dt><dd className="sel">{data.case.cnic}</dd></div>
                <div><dt>Email</dt><dd>{data.email}</dd></div>
                <div><dt>Phone</dt><dd>{data.phone}</dd></div>
                <div><dt>Submitted</dt><dd>{fmtDateTime(data.case.submittedAt)}</dd></div>
              </dl>
              <a className="lnk ext" href={linkUrl} target="_blank" rel="noreferrer">
                <Icon name="link" size={14} /> Open the {linkLabel}
              </a>
            </Panel>

            <Panel title="Check against the official register">
              <div className="ck">
                {CHECKS[track].map(([k, label]) => (
                  <label key={k}>
                    <input type="checkbox" disabled={!open} checked={!!checks[k]} onChange={(e) => setChecks({ ...checks, [k]: e.target.checked })} />
                    <span>{label}</span>
                  </label>
                ))}
              </div>
              <div className="fld">
                <span>Evidence (screenshot of the register result)</span>
                {data.evidence.map((ev) => (
                  <button key={ev.id} className="lnk left" onClick={() => viewEvidence(ev.id)}>
                    <Icon name="file" size={14} /> {ev.name}
                  </button>
                ))}
                {open && (
                  <>
                    <input ref={evidenceInput} type="file" hidden accept=".png,.jpg,.jpeg,.pdf" onChange={addEvidence} />
                    <div>
                      <Button variant="sec" size="sm" icon="upload" busy={uploading} onClick={() => evidenceInput.current.click()}>
                        Attach screenshot
                      </Button>
                    </div>
                  </>
                )}
              </div>
              {open && needsExpiry && (
                <Field label="PMDC registration valid until" type="date" value={expiry} onChange={(e) => setExpiry(e.target.value)} />
              )}
              {open ? (
                <>
                  <Field
                    label="Reason (written to the audit log)"
                    textarea
                    value={reason}
                    onChange={(e) => setReason(e.target.value)}
                    hint="Required for every decision. For 'more info', this is shown to the therapist."
                  />
                  <div className="rowb">
                    <Button icon="check" busy={busy === 'Verified'} disabled={!canApprove || !!busy} onClick={() => decide('Verified')}>
                      Approve
                    </Button>
                    <Button variant="sec" busy={busy === 'Needs more information'} disabled={reason.trim().length < 5 || !!busy} onClick={() => decide('Needs more information')}>
                      Ask for more info
                    </Button>
                    <Button variant="ghost" className="dang" busy={busy === 'Rejected'} disabled={reason.trim().length < 5 || !!busy} onClick={() => decide('Rejected')}>
                      Reject
                    </Button>
                  </div>
                  {!canApprove && (
                    <small className="hint">
                      To approve: tick every check, attach evidence{needsExpiry ? ', enter the validity date' : ''} and write a reason.
                    </small>
                  )}
                </>
              ) : (
                <p className="wp sm">Decided: {data.status}{data.case.reason ? ` · ${data.case.reason}` : ''}</p>
              )}
            </Panel>
          </div>
        </div>
      </div>
    </>
  )
}
