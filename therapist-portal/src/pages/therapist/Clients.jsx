import { useState } from 'react'
import { useNavigate } from 'react-router'
import { PageHeader } from '../../components/AppShell'
import Icon from '../../components/Icon'
import { Alert, Avatar, Chip, Loading, Panel } from '../../components/ui'
import { fmtSlot } from '../../lib/appointments'
import { clientsApi, sharedChips } from '../../lib/clients'
import { colorFor, fmtDate, toDate } from '../../lib/format'
import { useCached } from '../../lib/useCached'

/** What is shared now is only known once the server has answered. */
const withoutShared = (r) => ({ clients: r.clients.map((c) => ({ ...c, shared: null })) })

export default function Clients() {
  const navigate = useNavigate()
  const { data, error, updating } = useCached('clients', clientsApi.list, withoutShared)
  const rows = data?.clients
  const [q, setQ] = useState('')

  const shown = (rows || []).filter((c) => (c.displayName || '').toLowerCase().includes(q.trim().toLowerCase()))
  return (
    <>
      <PageHeader
        title="Clients"
        updating={updating}
        right={
          <label className="srchw">
            <Icon name="search" size={18} />
            <input type="search" aria-label="Search clients" placeholder="Search clients" value={q} onChange={(e) => setQ(e.target.value)} />
          </label>
        }
      />
      <div className="wc">
        {error && <Alert tone="error">{error}</Alert>}
        {!rows ? (
          !error && <Loading label="Loading clients…" />
        ) : !rows.length ? (
          <div className="empty">
            <Icon name="users" size={36} />
            <h3>No clients yet</h3>
            <p className="wp">Clients appear here once you accept their first booking, or when they share something with you.</p>
          </div>
        ) : (
          <Panel title={`${rows.length} client${rows.length === 1 ? '' : 's'}`}>
            <table className="tbl stack clt">
              <thead>
                <tr><th>Client</th><th>Sessions</th><th>Last session</th><th>Next</th><th>Shared with you</th></tr>
              </thead>
              <tbody>
                {shown.map((c) => (
                  <tr
                    key={c.uid}
                    tabIndex={0}
                    className="go"
                    onClick={() => navigate(`/clients/${c.uid}`)}
                    onKeyDown={(e) => e.key === 'Enter' && navigate(`/clients/${c.uid}`)}
                  >
                    <td data-l="Client">
                      <span className="cn">
                        <Avatar name={c.displayName} size={32} color={colorFor(c.displayName)} />
                        <strong>{c.displayName}</strong>
                      </span>
                    </td>
                    <td data-l="Sessions">{c.sessions}</td>
                    <td data-l="Last session">{c.lastSession ? fmtDate(c.lastSession) : <span className="mu">None yet</span>}</td>
                    <td data-l="Next">{c.nextSession ? fmtSlot(toDate(c.nextSession)) : <span className="mu">—</span>}</td>
                    <td data-l="Shared with you">
                      <div className="chips">
                        {(c.shared ? sharedChips(c.shared) : []).map((x) => (
                          <Chip key={x.label} tone={x.tone}>{x.label}</Chip>
                        ))}
                      </div>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
            {!shown.length && <p className="wp sm">No clients match “{q}”.</p>}
            <p className="wp sm">
              You only see what each client has chosen to share, and only while they keep sharing it. Emotion figures are
              model estimates.
            </p>
          </Panel>
        )}
      </div>
    </>
  )
}
