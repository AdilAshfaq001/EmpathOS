import { useEffect, useState } from 'react'
import { Link, useNavigate, useOutletContext } from 'react-router'
import { useSession } from '../../auth/session'
import { PageHeader } from '../../components/AppShell'
import Icon from '../../components/Icon'
import { Alert, Button, Chip, Loading, Panel } from '../../components/ui'
import {
  S,
  SCHEDULED,
  UPCOMING,
  dayKey,
  fmtSlot,
  fmtSpan,
  fmtTime,
  heldFor,
  lastMonths,
  monthKey,
  requestLists,
  rupees,
  useNow,
  weekStart,
} from '../../lib/appointments'
import StatusChip from '../../components/StatusChip'
import { clientsApi, shareTitle } from '../../lib/clients'
import { timeAgo } from '../../lib/format'

function greeting(now) {
  const h = Number(now.toLocaleString('en-GB', { hour: 'numeric', hour12: false, timeZone: 'Asia/Karachi' }))
  return h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening'
}

function firstName(full = '') {
  const parts = full.trim().split(/\s+/)
  return /^dr\.?$/i.test(parts[0]) ? `${parts[0]} ${parts[parts.length - 1]}` : parts[0]
}

function Kpi({ n, label, sub }) {
  return (
    <div className="kp">
      <strong>{n}</strong>
      <span>{label}</span>
      {sub && <small>{sub}</small>}
    </div>
  )
}

function Today({ rows, now }) {
  const navigate = useNavigate()
  if (!rows.length) return <p className="wp sm">No sessions today.</p>
  const next = rows.find((a) => UPCOMING.includes(a.status) && a.end > now)
  return (
    <div className="sch">
      {rows.map((a) => {
        const finished = a.status === S.COMPLETED || a.status === S.NO_SHOW
        return (
          <div key={a.id} className={`si${finished ? ' done' : ''}${a === next ? ' next' : ''}`}>
            <time>{fmtTime(a.start)}</time>
            <div className="f1">
              <strong>{a.userDisplayName}</strong>
              <small>
                {a.sessionNumber === 1 ? 'First session' : a.sessionNumber ? `Session ${a.sessionNumber}` : 'Video session'}
                {a.change ? (a.change.state === 'asked' ? ' · wants to reschedule' : ' · new times offered') : ''}
              </small>
            </div>
            {a.status === S.READY || a.status === S.IN_PROGRESS ? (
              <Button size="sm" icon="cam" onClick={() => navigate(`/session/${a.id}`)}>Join</Button>
            ) : (
              <StatusChip status={a.status} />
            )}
          </div>
        )
      })}
    </div>
  )
}

const SOON = 3 * 3600e3 // replies due this soon are marked

function Attention({ items }) {
  if (!items.length) return <p className="wp sm">You're all caught up.</p>
  return (
    <div className="att">
      {items.map((it) => (
        <Link key={it.key} to={it.to} className="lr go">
          <Icon name={it.icon} size={18} className="mu" />
          <div className="f1">
            <strong>{it.title}</strong>
            <small>{it.sub}</small>
          </div>
          {it.left < SOON && <Chip tone="wait">{fmtSpan(it.left)} left</Chip>}
          <Icon name="chev" size={16} className="mu" />
        </Link>
      ))}
    </div>
  )
}

/** Shares received in the last 7 days (section 3.13): only active ones are returned. */
function RecentShares() {
  const [state, setState] = useState({ rows: null, error: '' })
  useEffect(() => {
    let live = true
    clientsApi
      .recent(7)
      .then((r) => live && setState({ rows: r.shares, error: '' }))
      .catch((e) => live && setState({ rows: [], error: e.message }))
    return () => {
      live = false
    }
  }, [])
  if (state.error) return <Alert tone="error">{state.error}</Alert>
  if (!state.rows) return <p className="wp sm">Loading…</p>
  if (!state.rows.length) return <p className="wp sm">Nothing new this week. Clients decide what to share with you.</p>
  return (
    <div className="att">
      {state.rows.slice(0, 6).map((r, i) => (
        <Link
          key={`${r.clientUid}-${r.itemType}-${r.journalId || i}`}
          to={r.journalId ? `/clients/${r.clientUid}?tab=journals&j=${r.journalId}` : `/clients/${r.clientUid}`}
          className="lr go"
        >
          <Icon name={r.itemType === 'journal' ? 'book' : r.itemType === 'trends' ? 'wave' : 'sparkle'} size={18} className="mu" />
          <div className="f1">
            <strong>{r.clientName}</strong>
            <small>
              {shareTitle(r)} · {timeAgo(r.sharedAt)} ago
            </small>
          </div>
          <Icon name="chev" size={16} className="mu" />
        </Link>
      ))}
    </div>
  )
}

const monthName = (key, style = 'short') =>
  new Date(`${key}-15T00:00:00Z`).toLocaleDateString('en-GB', { month: style, year: style === 'long' ? 'numeric' : undefined, timeZone: 'UTC' })

/** Grouped columns: scheduled vs completed sessions, last 6 months. */
function MonthlyChart({ data }) {
  const [hover, setHover] = useState(null)
  const max = Math.max(4, ...data.map((d) => d.scheduled))
  const step = Math.ceil(max / 4)
  const top = step * 4
  const ticks = [0, 1, 2, 3, 4].map((i) => i * step)
  return (
    <figure className="mch">
      <div className="mlg" aria-hidden="true">
        <span><i className="s1" />Scheduled</span>
        <span><i className="s2" />Completed</span>
      </div>
      <div className="mplot" role="img" aria-label={data.map((d) => `${monthName(d.key, 'long')}: ${d.scheduled} scheduled, ${d.completed} completed`).join('. ')}>
        <div className="max" aria-hidden="true">
          {ticks.map((t) => (
            <span key={t} style={{ bottom: `${(t / top) * 100}%` }}>{t}</span>
          ))}
        </div>
        <div className="mgrid" aria-hidden="true">
          {ticks.map((t) => (
            <i key={t} style={{ bottom: `${(t / top) * 100}%` }} />
          ))}
        </div>
        <div className="mcols">
          {data.map((d) => (
            <div
              key={d.key}
              className={`mcol${hover === d.key ? ' on' : ''}`}
              onMouseEnter={() => setHover(d.key)}
              onMouseLeave={() => setHover(null)}
              onFocus={() => setHover(d.key)}
              onBlur={() => setHover(null)}
              tabIndex={0}
            >
              <div className="mbars">
                <b className="s1" style={{ height: `${(d.scheduled / top) * 100}%` }} />
                <b className="s2" style={{ height: `${(d.completed / top) * 100}%` }} />
              </div>
              <span className="mlab">{monthName(d.key)}</span>
              {hover === d.key && (
                <div className="mtip" role="tooltip">
                  <strong>{monthName(d.key, 'long')}</strong>
                  <span><i className="s1" /><b>{d.scheduled}</b>scheduled</span>
                  <span><i className="s2" /><b>{d.completed}</b>completed</span>
                </div>
              )}
            </div>
          ))}
        </div>
      </div>
      <details className="tview">
        <summary>Show as a table</summary>
        <table className="tbl">
          <thead>
            <tr>
              <th>Month</th>
              <th className="r">Scheduled</th>
              <th className="r">Completed</th>
            </tr>
          </thead>
          <tbody>
            {data.map((d) => (
              <tr key={d.key}>
                <td>{monthName(d.key, 'long')}</td>
                <td className="r">{d.scheduled}</td>
                <td className="r">{d.completed}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </details>
    </figure>
  )
}

export default function Dashboard() {
  const { appts } = useOutletContext()
  const s = useSession()
  const now = useNow()
  const rows = appts.rows
  if (!rows) return <Loading label="Loading your dashboard…" />

  const today = dayKey(now)
  const live = rows.filter((a) => SCHEDULED.includes(a.status))
  const todays = live.filter((a) => dayKey(a.start) === today)
  const nextToday = todays.find((a) => UPCOMING.includes(a.status) && a.start > now)

  const wk = weekStart(now)
  const lastWk = new Date(wk.getTime() - 7 * 864e5)
  const nextWk = new Date(wk.getTime() + 7 * 864e5)
  const thisWeek = live.filter((a) => a.start >= wk && a.start < nextWk).length
  const prevWeek = live.filter((a) => a.start >= lastWk && a.start < wk).length
  const diff = thisWeek - prevWeek
  const weekSub = diff === 0 ? 'same as last week' : `${Math.abs(diff)} ${diff > 0 ? 'more' : 'fewer'} than last week`

  const lists = requestLists(rows, now)
  const held = heldFor(rows)
  const waiting = lists.new.length + lists.move.length
  const month = monthKey(now)
  const completedMonth = rows.filter((a) => a.status === S.COMPLETED && monthKey(a.start) === month).length

  const months = lastMonths(now, 6).map((key) => ({
    key,
    scheduled: live.filter((a) => monthKey(a.start) === key).length,
    completed: live.filter((a) => a.status === S.COMPLETED && monthKey(a.start) === key).length,
  }))

  const attention = [
    ...[
      ...lists.new.map((a) => ({
        key: a.id,
        by: a.replyBy,
        title: `${a.userDisplayName} requested ${fmtSlot(a.start)}`,
        to: '/appointments?tab=requests&list=new',
      })),
      ...lists.move.map((a) => ({
        key: `${a.id}-move`,
        by: a.change.replyBy,
        title: `${a.userDisplayName} wants to move ${fmtSlot(a.start)}`,
        to: '/appointments?tab=requests&list=move',
      })),
    ]
      .sort((x, y) => x.by - y.by)
      .map(({ by, ...it }) => ({ ...it, icon: 'cal', sub: `Reply by ${fmtSlot(by)}`, left: by - now })),
    ...rows
      .filter((a) => a.status === S.IN_PROGRESS && a.roomClosedAt)
      .map((a) => ({
        key: `${a.id}-closed`,
        icon: 'cam',
        title: `End the session with ${a.userDisplayName}`,
        sub: `${fmtSlot(a.start)} · everyone left and the video room closed`,
        to: `/session/${a.id}`,
      })),
  ]

  const name = firstName(s.therapist?.profile?.fullName)
  const dateLine = now.toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'Asia/Karachi' })

  return (
    <>
      <PageHeader title={`${greeting(now)}${name ? `, ${name}` : ''}`} crumb={dateLine} />
      <div className="wc">
        {appts.error && <Alert tone="error">Couldn't load appointments: {appts.error}</Alert>}
        {!s.therapist?.published && (
          <Alert tone="info">
            Your profile is hidden, so clients can't book you yet. <Link to="/profile">Finish and publish your profile</Link>.
          </Alert>
        )}
        <div className="kps">
          <Kpi n={todays.length} label={`session${todays.length === 1 ? '' : 's'} today`} sub={nextToday ? `next at ${fmtTime(nextToday.start)}` : todays.length ? 'none left today' : ''} />
          <Kpi n={thisWeek} label="this week" sub={weekSub} />
          <Kpi n={waiting} label={`request${waiting === 1 ? '' : 's'} to answer`} sub={lists.pay.length ? `${lists.pay.length} waiting for payment` : waiting ? 'waiting for you' : 'all answered'} />
          <Kpi n={completedMonth} label="completed this month" sub={monthName(month, 'long')} />
        </div>
        <div className="dgrid">
          <div className="dcol">
            <Panel className="dtoday" title="Today" right={<Link to="/appointments?tab=upcoming" className="sm">All appointments</Link>}>
              <Today rows={todays} now={now} />
              {held > 0 && <p className="wp sm">EmpathOS is holding {rupees(held)} for your booked sessions. It's paid to you after each one.</p>}
            </Panel>
            <Panel className="dchart" title="Sessions per month">
              <MonthlyChart data={months} />
              <p className="wp sm">Scheduled counts booked sessions, including no-shows. Cancelled sessions and declined requests are left out.</p>
            </Panel>
          </div>
          <div className="dcol">
            <Panel className="datt" title="Needs your attention" right={attention.length ? <Chip tone="new">{attention.length}</Chip> : null}>
              <Attention items={attention} />
            </Panel>
            <Panel className="dshare" title="Shared with you this week" right={<Link to="/clients" className="sm">All clients</Link>}>
              <RecentShares />
            </Panel>
          </div>
        </div>
      </div>
    </>
  )
}
