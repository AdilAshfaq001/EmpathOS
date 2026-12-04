import { useState } from 'react'
import { Link, useNavigate, useOutletContext, useSearchParams } from 'react-router'
import { PageHeader } from '../../components/AppShell'
import { Alert, Button, Chip, Field, Loading, Modal, Panel, Tabs } from '../../components/ui'
import StatusChip from '../../components/StatusChip'
import { useAppointmentAction } from '../../lib/useAppointmentAction'
import {
  MODE_LABEL,
  S,
  UPCOMING,
  canNoShow,
  fmtSlot,
  isFollowUp,
  needsClosing,
  sessionsByClient,
  useNow,
} from '../../lib/appointments'

function MessageModal({ a, kind, error, onClose, onSubmit }) {
  const [text, setText] = useState('')
  const [busy, setBusy] = useState(false)
  const reject = kind === 'reject'
  async function go() {
    setBusy(true)
    const ok = await onSubmit(text.trim())
    if (ok) onClose()
    else setBusy(false)
  }
  return (
    <Modal title={reject ? `Reject ${a.userDisplayName}'s request` : `Cancel session with ${a.userDisplayName}`} onClose={onClose}>
      <p className="wp">
        {fmtSlot(a.start)} · {MODE_LABEL[a.mode]}.{' '}
        {reject
          ? 'The time becomes free for other clients again.'
          : 'The client is told straight away and the time becomes free for others.'}
      </p>
      {error && <Alert tone="error">{error}</Alert>}
      <Field
        label={reject ? 'Message to the client (optional)' : 'Reason (shared with the client)'}
        hint={reject ? 'For example, suggest another day that suits you.' : undefined}
        textarea
        maxLength={300}
        value={text}
        onChange={(e) => setText(e.target.value)}
        autoFocus
      />
      <div className="rowb end">
        <Button variant="ghost" onClick={onClose}>Back</Button>
        <Button variant="danger" busy={busy} disabled={!reject && text.trim().length < 3} onClick={go}>
          {reject ? 'Reject request' : 'Cancel session'}
        </Button>
      </div>
    </Modal>
  )
}

function ClientCell({ a, done }) {
  const n = done[a.userId] || 0
  return (
    <>
      <strong>{a.userDisplayName || 'Client'}</strong>
      <small>{n === 0 ? 'New client' : `${n} session${n === 1 ? '' : 's'} with you`}</small>
    </>
  )
}

function Requests({ rows, all, done, act, ask }) {
  if (!rows.length)
    return <p className="wp sm">No booking requests right now. New requests appear here as soon as a client books.</p>
  return (
    <table className="tbl stack">
      <thead>
        <tr><th>Client</th><th>Requested time</th><th>Type</th><th>Note</th><th /></tr>
      </thead>
      <tbody>
        {rows.map((a) => (
          <tr key={a.id}>
            <td data-l="Client"><ClientCell a={a} done={done} /></td>
            <td data-l="Requested time">
              <strong>{fmtSlot(a.start)}</strong>
              <small>{MODE_LABEL[a.mode]}{a.rescheduledFrom ? ' · moved by the client' : ''}</small>
            </td>
            <td data-l="Type">{isFollowUp(a, all) ? 'Follow-up' : 'First session'}</td>
            <td data-l="Note" className="note">{a.note ? `“${a.note}”` : <span className="mu">—</span>}</td>
            <td className="r">
              <div className="rowb end nowrap">
                <Button size="sm" busy={act.isBusy(a, 'accept')} onClick={() => act.run(a, 'accept')}>Accept</Button>
                <Button size="sm" variant="ghost" className="dang" onClick={() => ask(a, 'reject')}>Reject</Button>
              </div>
            </td>
          </tr>
        ))}
      </tbody>
    </table>
  )
}

function Upcoming({ rows, now, act, ask }) {
  const navigate = useNavigate()
  if (!rows.length) return <p className="wp sm">No upcoming sessions. Accepted requests show up here.</p>
  return (
    <table className="tbl stack">
      <thead>
        <tr><th>Time</th><th>Client</th><th>Session</th><th>Type</th><th>Status</th><th /></tr>
      </thead>
      <tbody>
        {rows.map((a) => {
          const closing = needsClosing(a, now)
          return (
            <tr key={a.id}>
              <td data-l="Time"><strong>{fmtSlot(a.start)}</strong></td>
              <td data-l="Client">{a.userDisplayName}</td>
              <td data-l="Session">{a.sessionNumber ?? '—'}</td>
              <td data-l="Type">{MODE_LABEL[a.mode]}</td>
              <td data-l="Status">
                {closing ? <Chip tone="wait">Needs marking</Chip> : <StatusChip status={a.status} />}
              </td>
              <td className="r">
                <div className="rowb end nowrap">
                  {(a.status === S.READY || a.status === S.IN_PROGRESS) && a.mode === 'online' ? (
                    <Button size="sm" icon="cam" onClick={() => navigate(`/session/${a.id}`)}>Join</Button>
                  ) : (
                    <Button
                      size="sm"
                      variant="ghost"
                      icon="book"
                      title={a.mode === 'online' ? 'Check your camera and read your notes' : 'Notes for this session'}
                      onClick={() => navigate(`/session/${a.id}`)}
                    >
                      Open
                    </Button>
                  )}
                  {closing && (
                    <>
                      <Button size="sm" busy={act.isBusy(a, 'complete')} onClick={() => act.run(a, 'complete')}>
                        Mark completed
                      </Button>
                      <Button
                        size="sm"
                        variant="sec"
                        busy={act.isBusy(a, 'no-show')}
                        disabled={!canNoShow(a, now)}
                        title={canNoShow(a, now) ? undefined : 'Available 15 minutes after the start time'}
                        onClick={() => act.run(a, 'no-show')}
                      >
                        No-show
                      </Button>
                    </>
                  )}
                  {a.start > now && a.status !== S.IN_PROGRESS && (
                    <Button size="sm" variant="ghost" className="dang" onClick={() => ask(a, 'cancel')}>Cancel</Button>
                  )}
                </div>
              </td>
            </tr>
          )
        })}
      </tbody>
    </table>
  )
}

function pastNote(a) {
  if (a.status === S.CANCELLED)
    return a.cancelledBy === 'system'
      ? 'Request expired'
      : `Cancelled by ${a.cancelledBy === 'therapist' ? 'you' : 'the client'}${a.cancelReason ? `: ${a.cancelReason}` : ''}`
  if (a.status === S.REJECTED) return a.rejectMessage ? `You replied: ${a.rejectMessage}` : 'Request rejected'
  if (a.status === S.NO_SHOW) return 'The client did not attend'
  return a.sessionNumber ? `Session ${a.sessionNumber}` : ''
}

function Past({ rows }) {
  const [limit, setLimit] = useState(30)
  if (!rows.length) return <p className="wp sm">Nothing here yet.</p>
  return (
    <>
      <table className="tbl stack">
        <thead>
          <tr><th>Time</th><th>Client</th><th>Type</th><th>Status</th><th>Details</th><th /></tr>
        </thead>
        <tbody>
          {rows.slice(0, limit).map((a) => (
            <tr key={a.id}>
              <td data-l="Time">{fmtSlot(a.start)}</td>
              <td data-l="Client">{a.userDisplayName}</td>
              <td data-l="Type">{MODE_LABEL[a.mode]}</td>
              <td data-l="Status"><StatusChip status={a.status} /></td>
              <td data-l="Details" className="note">{pastNote(a)}</td>
              <td className="r">
                {(a.status === S.COMPLETED || a.status === S.NO_SHOW) && (
                  <Link to={`/notebooks/${a.therapistId}_${a.userId}?page=${a.id}`} className="sm">Notes</Link>
                )}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
      {rows.length > limit && (
        <div className="rowb">
          <Button variant="sec" size="sm" onClick={() => setLimit(limit + 30)}>Show older</Button>
        </div>
      )}
    </>
  )
}

export default function Appointments() {
  const { appts } = useOutletContext()
  const [params, setParams] = useSearchParams()
  const now = useNow()
  const act = useAppointmentAction()
  const [modal, setModal] = useState(null)
  const rows = appts.rows

  if (!rows) return <Loading label="Loading appointments…" />

  const requests = rows.filter((a) => a.status === S.PENDING && a.start > now)
  const upcoming = rows.filter((a) => UPCOMING.includes(a.status) && (a.end > now || needsClosing(a, now)))
  const upcomingIds = new Set(upcoming.map((a) => a.id))
  const past = rows
    .filter((a) => !upcomingIds.has(a.id) && a.status !== S.PENDING)
    .concat(rows.filter((a) => a.status === S.PENDING && a.start <= now)) // about to be expired by the server
    .sort((x, y) => y.start - x.start)
  const done = sessionsByClient(rows)

  const tab = params.get('tab') || (requests.length ? 'requests' : 'upcoming')
  const setTab = (t) => setParams({ tab: t }, { replace: true })

  return (
    <>
      <PageHeader
        title="Appointments"
        right={
          <Tabs
            inline
            value={tab}
            onChange={setTab}
            tabs={[
              { value: 'requests', label: 'Requests', count: requests.length || null },
              { value: 'upcoming', label: 'Upcoming' },
              { value: 'past', label: 'Past' },
            ]}
          />
        }
      />
      <div className="wc">
        {appts.error && <Alert tone="error">Couldn't load appointments: {appts.error}</Alert>}
        {act.error && !modal && <Alert tone="error">{act.error}</Alert>}
        {tab === 'requests' && (
          <Panel title="Booking requests">
            <Requests rows={requests} all={rows} done={done} act={act} ask={(a, kind) => setModal({ a, kind })} />
            {requests.length > 0 && (
              <p className="wp sm">Requests you don't answer before their start time are cancelled automatically.</p>
            )}
          </Panel>
        )}
        {tab === 'upcoming' && (
          <Panel title="Upcoming sessions">
            <Upcoming rows={upcoming} now={now} act={act} ask={(a, kind) => setModal({ a, kind })} />
            <p className="wp sm">
              Video sessions open 10 minutes before the start time. Mark in-person sessions completed, or as a no-show,
              once they have started.
            </p>
          </Panel>
        )}
        {tab === 'past' && (
          <Panel title="Past appointments">
            <Past rows={past} />
          </Panel>
        )}
      </div>
      {modal && (
        <MessageModal
          a={modal.a}
          kind={modal.kind}
          error={act.error}
          onClose={() => {
            setModal(null)
            act.setError('')
          }}
          onSubmit={(text) =>
            act.run(modal.a, modal.kind, modal.kind === 'reject' ? { message: text } : { reason: text })
          }
        />
      )}
    </>
  )
}
