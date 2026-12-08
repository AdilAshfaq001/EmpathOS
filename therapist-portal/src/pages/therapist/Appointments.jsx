import { useState } from 'react'
import { Link, useNavigate, useOutletContext, useSearchParams } from 'react-router'
import { PageHeader } from '../../components/AppShell'
import { ChangeModal, DeclineModal, OfferModal, WithdrawModal } from '../../components/BookingModals'
import Icon from '../../components/Icon'
import { Alert, Button, Chip, Loading, Panel, Tabs, Tile } from '../../components/ui'
import StatusChip from '../../components/StatusChip'
import { useAppointmentAction } from '../../lib/useAppointmentAction'
import {
  S,
  UPCOMING,
  dayKey,
  fmtDayHeading,
  fmtSlot,
  fmtSpan,
  fmtTime,
  fmtWhen,
  fmtWhenCap,
  heldFor,
  isFollowUp,
  openTimes,
  outcome,
  requestLists,
  rupees,
  sessionsByClient,
  useNow,
} from '../../lib/appointments'

const SOON = 3 * 3600e3
const ENDED = [S.COMPLETED, S.NO_SHOW, S.CANCELLED, S.REJECTED]

const LISTS = {
  new: {
    label: 'New bookings',
    hint: "Answer within 24 hrs, or before the session if it's sooner. Unanswered requests close on their own.",
    empty: 'No new requests. They show here as soon as a client asks for a time.',
  },
  move: {
    label: 'Reschedule requests',
    hint: "If you decline or don't answer, the session stays as booked.",
    empty: 'No reschedule requests right now.',
  },
  pay: {
    label: 'Waiting for payment',
    hint: 'You accepted these. The time is held until the deadline, and the session is booked once the client pays.',
    empty: 'Nobody is waiting to pay.',
  },
  offers: {
    label: 'Your offers',
    hint: 'The times you offered stay held until the client picks one or you withdraw.',
    empty: 'You have no open offers.',
  },
}

/** A deadline, and how long is left. */
function Due({ at, now }) {
  const left = at - now
  return (
    <div className="dueb">
      <strong className="nw">{fmtWhenCap(at, now)}</strong>
      <span className={`due${left < SOON ? ' hot' : ''}`}>
        <Icon name="clock" size={14} />
        {fmtSpan(left)} left
      </span>
    </div>
  )
}

function clientTag(a, rows, done) {
  const n = done[a.userId] || 0
  return n ? `${n} session${n === 1 ? '' : 's'}` : isFollowUp(a, rows) ? 'Booked before' : 'New client'
}

function ClientCell({ a, rows, done }) {
  return (
    <td data-l="Client">
      <strong>{a.userDisplayName || 'Client'}</strong>
      <small>{clientTag(a, rows, done)}</small>
      {a.status === S.PENDING && a.note && <small className="qn">“{a.note}”</small>}
    </td>
  )
}

function Answer({ a, act, ask }) {
  return (
    <div className="rowb end nowrap">
      <Button size="sm" busy={act.isBusy(a, 'accept')} onClick={() => act.run(a, 'accept')}>Accept</Button>
      <Button size="sm" variant="sec" onClick={() => ask(a, 'offer')}>Offer times</Button>
      <Button size="sm" variant="ghost" className="dang" onClick={() => ask(a, 'decline')}>Decline</Button>
    </div>
  )
}

function Asked({ label, a, now }) {
  return (
    <td data-l={label}>
      <span className="nw">{fmtWhenCap(a.start, now)}</span>
      <small>{rupees(a.fee)}</small>
    </td>
  )
}

function OfferedFor({ a, now }) {
  return (
    <td data-l="For">
      {!a.change ? 'New booking' : a.change.by === 'therapist' ? 'You asked to reschedule' : 'Their reschedule request'}
      <small>{a.change ? 'Booked for' : 'Asked for'} {fmtWhen(a.start, now)}</small>
    </td>
  )
}

/** The middle columns of each list: [heading, cell]. */
const COLUMNS = {
  new: [
    ['Asked for', (a, now) => <Asked label="Asked for" a={a} now={now} />],
    ['Reply by', (a, now) => <td data-l="Reply by"><Due at={a.replyBy} now={now} /></td>],
  ],
  move: [
    [
      'Reschedule',
      (a, now) => (
        <td data-l="Reschedule">
          <small>From {fmtWhen(a.start, now)}</small>
          <strong className="nw">To {fmtWhen(a.change.slots[0].start, now)}</strong>
        </td>
      ),
    ],
    ['Reply by', (a, now) => <td data-l="Reply by"><Due at={a.change.replyBy} now={now} /></td>],
  ],
  pay: [
    ['Session', (a, now) => <Asked label="Session" a={a} now={now} />],
    ['Pays by', (a, now) => <td data-l="Pays by"><Due at={a.payBy} now={now} /></td>],
  ],
  offers: [
    ['For', (a, now) => <OfferedFor a={a} now={now} />],
    [
      'Times offered',
      (a, now) => (
        <td data-l="Times offered">
          {openTimes(a.change || a.offer, now).map((x) => <div key={x.slotId} className="nw">{fmtWhenCap(x.start, now)}</div>)}
        </td>
      ),
    ],
  ],
}

function Requests({ list, lists, setList, rows, done, now, act, ask }) {
  const items = lists[list]
  const [[h1, c1], [h2, c2]] = COLUMNS[list]
  return (
    <>
      <Tabs
        value={list}
        onChange={setList}
        tabs={Object.entries(LISTS).map(([value, l]) => ({ value, label: l.label, count: lists[value].length || null }))}
      />
      <Panel>
        <p className="wp">{items.length ? LISTS[list].hint : LISTS[list].empty}</p>
        {items.length > 0 && (
          <table className="tbl stack">
            <thead>
              <tr><th>Client</th><th>{h1}</th><th>{h2}</th><th /></tr>
            </thead>
            <tbody>
              {items.map((a) => (
                <tr key={a.id}>
                  <ClientCell a={a} rows={rows} done={done} />
                  {c1(a, now)}
                  {c2(a, now)}
                  <td className="r">
                    {list === 'new' || list === 'move' ? (
                      <Answer a={a} act={act} ask={ask} />
                    ) : (
                      <Button size="sm" variant="sec" onClick={() => ask(a, 'withdraw')}>Withdraw</Button>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </Panel>
    </>
  )
}

function UpcomingStatus({ a }) {
  if (a.change?.state === 'asked') return <Chip tone="new">Client asked to reschedule</Chip>
  if (a.change) return <Chip tone="wait">{a.change.by === 'therapist' ? 'You offered new times' : 'You suggested times'}</Chip>
  if (a.status === S.CONFIRMED) return <Chip tone="ok">Booked · paid</Chip>
  return <StatusChip status={a.status} />
}

function ChangeButtons({ a, ask }) {
  return (
    <>
      {a.change?.state === 'asked' ? (
        <Link to="/appointments?tab=requests&list=move" className="btn sec sm">Answer</Link>
      ) : a.change ? (
        <Button size="sm" variant="sec" onClick={() => ask(a, 'withdraw')}>Withdraw</Button>
      ) : (
        <Button size="sm" variant="sec" onClick={() => ask(a, 'move')}>Reschedule</Button>
      )}
      <Button size="sm" variant="sec" className="dang" onClick={() => ask(a, 'cancel')}>Cancel</Button>
    </>
  )
}

/** The booked sessions, under a heading for each day. */
function Upcoming({ items, rows, done, now, ask }) {
  const navigate = useNavigate()
  if (!items.length) return <p className="wp">No booked sessions. A session shows here once you've accepted it and the client has paid.</p>
  const days = [...new Set(items.map((a) => dayKey(a.start)))]
  return days.map((k) => {
    const list = items.filter((a) => dayKey(a.start) === k)
    return (
      <section key={k} className="day">
        <h4>{fmtDayHeading(list[0].start, now)}</h4>
        {list.map((a) => (
          <div key={a.id} className="srow">
            <time dateTime={a.start.toISOString()}>{fmtTime(a.start)}</time>
            <div className="f1">
              <strong>{a.userDisplayName || 'Client'}</strong>
              <small>{clientTag(a, rows, done)} · Video</small>
              {a.previousStart && <small>Moved from {fmtWhen(a.previousStart, now)}</small>}
            </div>
            <UpcomingStatus a={a} />
            <div className="rowb">
              {a.status === S.READY || a.status === S.IN_PROGRESS ? (
                <Button size="sm" icon="cam" onClick={() => navigate(`/session/${a.id}`)}>Join</Button>
              ) : (
                <Button size="sm" variant="ghost" title="Check your camera and read your notes" onClick={() => navigate(`/session/${a.id}`)}>
                  Open
                </Button>
              )}
              {a.start > now && a.status !== S.IN_PROGRESS && <ChangeButtons a={a} ask={ask} />}
            </div>
          </div>
        ))}
      </section>
    )
  })
}

function Past({ rows }) {
  const [limit, setLimit] = useState(30)
  if (!rows.length) return <p className="wp sm">Nothing here yet.</p>
  return (
    <>
      <table className="tbl stack">
        <thead>
          <tr><th>Time</th><th>Client</th><th>Status</th><th>What happened</th><th /></tr>
        </thead>
        <tbody>
          {rows.slice(0, limit).map((a) => (
            <tr key={a.id}>
              <td data-l="Time" className="nw">{fmtSlot(a.start)}</td>
              <td data-l="Client">{a.userDisplayName}</td>
              <td data-l="Status"><StatusChip status={a.status} /></td>
              <td data-l="What happened" className="note out">{outcome(a)}</td>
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

  const lists = requestLists(rows, now)
  const waiting = lists.new.length + lists.move.length
  // A running session stays here past its planned end, until it's ended.
  const upcoming = rows.filter((a) => UPCOMING.includes(a.status) && (a.end > now || a.status === S.IN_PROGRESS))
  const past = rows.filter((a) => ENDED.includes(a.status)).sort((x, y) => y.start - x.start)
  const done = sessionsByClient(rows)

  const tab = params.get('tab') || (waiting ? 'requests' : 'upcoming')
  const list = LISTS[params.get('list')] ? params.get('list') : Object.keys(LISTS).find((k) => lists[k].length) || 'new'
  const ask = (a, kind) => {
    act.setError('')
    setModal({ id: a.id, kind })
  }
  const close = () => setModal(null)
  const target = modal && rows.find((a) => a.id === modal.id)

  return (
    <>
      <PageHeader
        title="Appointments"
        right={
          <Tabs
            inline
            value={tab}
            onChange={(t) => setParams({ tab: t }, { replace: true })}
            tabs={[
              { value: 'requests', label: 'Requests', count: waiting || null },
              { value: 'upcoming', label: 'Upcoming' },
              { value: 'past', label: 'Past' },
            ]}
          />
        }
      />
      <div className="wc">
        {appts.error && <Alert tone="error">Couldn't load appointments: {appts.error}</Alert>}
        {act.error && <Alert tone="error">{act.error}</Alert>}
        {tab === 'requests' && (
          <Requests
            list={list}
            lists={lists}
            setList={(l) => setParams({ tab: 'requests', list: l }, { replace: true })}
            rows={rows}
            done={done}
            now={now}
            act={act}
            ask={ask}
          />
        )}
        {tab === 'upcoming' && (
          <>
            <div className="tiles">
              <Tile n={upcoming.filter((a) => dayKey(a.start) === dayKey(now)).length} label="Sessions today" />
              <Tile n={upcoming.filter((a) => a.start - now < 7 * 864e5).length} label="Next 7 days" />
              <Tile n={rupees(heldFor(rows))} label="Payments held" sub="Released after each session" />
              <Tile n={waiting} label="Open requests" />
            </div>
            <Panel
              title="Upcoming sessions"
              right={<small className="mu">You can reschedule each booking once. Changes affect your reliability score.</small>}
            >
              <Upcoming items={upcoming} rows={rows} done={done} now={now} ask={ask} />
              {upcoming.length > 0 && <p className="wp sm">The room opens 10 minutes before the start time.</p>}
            </Panel>
          </>
        )}
        {tab === 'past' && (
          <Panel title="Past appointments">
            <Past rows={past} />
          </Panel>
        )}
      </div>
      {target && modal.kind === 'offer' && <OfferModal a={target} onClose={close} />}
      {target && modal.kind === 'decline' && <DeclineModal a={target} onClose={close} onOffer={() => ask(target, 'offer')} />}
      {target && modal.kind === 'withdraw' && <WithdrawModal a={target} onClose={close} />}
      {target && (modal.kind === 'cancel' || modal.kind === 'move') && (
        <ChangeModal key={modal.kind} a={target} kind={modal.kind} onClose={close} onKind={(k) => ask(target, k)} />
      )}
    </>
  )
}
