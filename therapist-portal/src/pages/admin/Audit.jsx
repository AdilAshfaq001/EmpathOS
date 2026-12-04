import { useEffect, useState } from 'react'
import { PageHeader } from '../../components/AppShell'
import { Alert, Button, Loading, Panel } from '../../components/ui'
import { api } from '../../lib/api'
import { fmtDateTime } from '../../lib/format'

export default function Audit() {
  const [rows, setRows] = useState(null)
  const [next, setNext] = useState(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const fetchPage = (before) => api(`/admin/audit?limit=50${before ? `&before=${encodeURIComponent(before)}` : ''}`)

  async function loadOlder() {
    setBusy(true)
    try {
      const d = await fetchPage(next)
      setRows((prev) => [...(prev || []), ...d.entries])
      setNext(d.next)
    } catch (e) {
      setError(e.message)
    }
    setBusy(false)
  }

  useEffect(() => {
    fetchPage()
      .then((d) => {
        setRows(d.entries)
        setNext(d.next)
      })
      .catch((e) => setError(e.message))
  }, [])

  return (
    <>
      <PageHeader title="Audit log" />
      <div className="wc">
        {error && <Alert tone="error">{error}</Alert>}
        <Panel title="Most recent">
          {!rows ? (
            <Loading />
          ) : (
            <table className="tbl">
              <thead>
                <tr><th>Time</th><th>Who</th><th>Action</th><th>Target</th><th>Reason</th></tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.id}>
                    <td className="nw">{fmtDateTime(r.at)}</td>
                    <td>{r.actorRole === 'admin' ? `Admin · ${r.actorName}` : r.actorName}</td>
                    <td>{r.action}</td>
                    <td>{r.targetLabel || r.targetId}</td>
                    <td><small>{r.reason}</small></td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
          {next && (
            <div>
              <Button variant="sec" size="sm" busy={busy} onClick={loadOlder}>Load older</Button>
            </div>
          )}
          <p className="wp sm">Entries can't be edited or deleted. Client names are replaced by IDs.</p>
        </Panel>
      </div>
    </>
  )
}
