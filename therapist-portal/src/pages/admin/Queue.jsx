import { useEffect, useState } from 'react'
import { Link, useSearchParams } from 'react-router'
import { PageHeader } from '../../components/AppShell'
import { Alert, Chip, Loading, Panel, Tabs } from '../../components/ui'
import { api } from '../../lib/api'
import { fmtDate, PROFESSION, timeAgo } from '../../lib/format'

const STATUS_TONE = { Submitted: 'new', 'Under review': 'wait', 'Needs more information': 'wait', Verified: 'ok', Rejected: 'dng' }

function Renewals({ rows }) {
  if (!rows.length) return <p className="wp sm">Nothing here.</p>
  return (
    <table className="tbl">
      <thead>
        <tr><th>Psychiatrist</th><th>Sent</th><th>Waiting</th><th>Registration</th><th /></tr>
      </thead>
      <tbody>
        {rows.map((r) => (
          <tr key={r.therapistId}>
            <td><strong>{r.name}</strong></td>
            <td>{fmtDate(r.submittedAt)}</td>
            <td>{timeAgo(r.submittedAt)}</td>
            <td><Chip tone={r.expired ? 'dng' : 'wait'}>{r.expired ? 'Expired' : 'Expires'} {fmtDate(r.expiry, { weekday: undefined, year: 'numeric' })}</Chip></td>
            <td className="r"><Link className="btn sm pri" to={`/admin/renewals/${r.therapistId}`}>Review</Link></td>
          </tr>
        ))}
      </tbody>
    </table>
  )
}

const TITLE = { waiting: 'Oldest first', done: 'Recently decided', needs_info: 'Waiting for the therapist', renewals: 'PMDC renewals, oldest first' }

export default function Queue() {
  const [params, setParams] = useSearchParams()
  const bucket = TITLE[params.get('tab')] ? params.get('tab') : 'waiting'
  const setBucket = (tab) => setParams({ tab }, { replace: true })
  const [data, setData] = useState(null)
  const [error, setError] = useState('')

  useEffect(() => {
    let live = true
    const load =
      bucket === 'renewals' // the cases call also has the counts for the tabs
        ? Promise.all([api('/admin/cases?bucket=waiting'), api('/admin/renewals')]).then(([d, r]) => ({ ...d, cases: [], renewals: r.renewals }))
        : api(`/admin/cases?bucket=${bucket}`)
    load
      .then((d) => live && setData({ ...d, bucket }))
      .catch((e) => live && setError(e.message))
    return () => {
      live = false
    }
  }, [bucket])

  const c = data?.counts || {}
  const current = data?.bucket === bucket ? data : null
  return (
    <>
      <PageHeader
        title="Review queue"
        right={
          <Tabs
            inline
            value={bucket}
            onChange={setBucket}
            tabs={[
              { value: 'waiting', label: 'Waiting', count: c.waiting },
              { value: 'needs_info', label: 'Needs info', count: c.needs_info },
              { value: 'renewals', label: 'Renewals', count: c.renewals },
              { value: 'done', label: 'Done' },
            ]}
          />
        }
      />
      <div className="wc">
        {error && <Alert tone="error">{error}</Alert>}
        <Panel title={TITLE[bucket]}>
          {!current ? (
            <Loading />
          ) : bucket === 'renewals' ? (
            <Renewals rows={current.renewals} />
          ) : current.cases.length === 0 ? (
            <p className="wp sm">Nothing here.</p>
          ) : (
            <table className="tbl">
              <thead>
                <tr>
                  <th>Applicant</th>
                  <th>Track</th>
                  <th>Submitted</th>
                  <th>{bucket === 'done' ? 'Decision' : 'Waiting'}</th>
                  <th>Documents</th>
                  <th />
                </tr>
              </thead>
              <tbody>
                {current.cases.map((r) => {
                  const p = PROFESSION[r.profession] || {}
                  const full = r.documents.have === r.documents.required
                  return (
                    <tr key={r.therapistId}>
                      <td><strong>{r.name}</strong></td>
                      <td>{p.label} · {p.body}</td>
                      <td>{fmtDate(r.submittedAt)}</td>
                      <td>{bucket === 'done' ? <Chip tone={STATUS_TONE[r.status]}>{r.status}</Chip> : timeAgo(r.submittedAt)}</td>
                      <td><Chip tone={full ? 'ok' : 'wait'}>{r.documents.have} of {r.documents.required}</Chip></td>
                      <td className="r">
                        <Link className={`btn sm ${bucket === 'waiting' ? 'pri' : 'sec'}`} to={`/admin/cases/${r.therapistId}`}>
                          {bucket === 'waiting' ? 'Review' : 'Open'}
                        </Link>
                      </td>
                    </tr>
                  )
                })}
              </tbody>
            </table>
          )}
        </Panel>
      </div>
    </>
  )
}
