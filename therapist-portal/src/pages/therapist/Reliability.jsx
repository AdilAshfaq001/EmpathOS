import { useSearchParams } from 'react-router'
import { useSession } from '../../auth/session'
import { PageHeader } from '../../components/AppShell'
import { AgreeToRules, RulesList, WhatCounts } from '../../components/BookingRules'
import { Alert, Chip, Loading, Panel, Tabs, Tile } from '../../components/ui'
import { api } from '../../lib/api'
import { useCached } from '../../lib/useCached'
import { agreedToRules, brokenText, fmtWeight } from '../../lib/appointments'
import { fmtDate } from '../../lib/format'

const BADGE = { green: ['ok', 'Green badge'], orange: ['wait', 'Orange badge'], red: ['dng', 'Red badge'], new: ['mut', 'No badge yet'] }
const WHAT = {
  cancelled: 'You cancelled',
  move_declined: 'The client declined your new times',
  moved: 'You rescheduled under 24 hrs before',
  no_show: "You didn't join",
  ended_early: 'You left the session early and the client stayed',
}
const NEXT = { 1: '3 months', 2: '1 year', 3: 'permanent' }
const day = (v) => fmtDate(v, { weekday: undefined, year: 'numeric' })

/** The bands from 85% to 100%, with a marker above the bar at the therapist's score. */
function ScoreBar({ score }) {
  const pos = Math.max(0, Math.min(100, ((score - 85) / 15) * 100))
  const x = (n) => `${Math.max(0, Math.min(100, ((n - 85) / 15) * 100))}%`
  return (
    <div className="sbar" role="img" aria-label={`Your score is ${score}%. Green starts at 98% and orange at 95%. Under 95% is a warning.`}>
      <div className="smark" aria-hidden="true">
        <b style={{ left: `clamp(30px, ${pos}%, calc(100% - 30px))` }}>{score}%</b>
        <i style={{ left: `${pos}%` }} />
      </div>
      <div className="sbands">
        <span className="x">Suspension*</span>
        <span className="r">Warning</span>
        <span className="a">Orange</span>
        <span className="g">Green</span>
      </div>
      <div className="sticks">
        {[85, 90, 95, 98, 100].map((n) => (
          <small key={n} style={{ left: x(n) }}>{n}%</small>
        ))}
      </div>
    </div>
  )
}

function Standing({ r }) {
  if (r.suspension) {
    const { permanent, until, nth, broken } = r.suspension
    return (
      <Alert tone="error">
        <strong>{permanent ? "You can't take new bookings any more." : `You can't take new bookings until ${day(until)}.`}</strong> Your
        score fell under 90% with {brokenText(broken)}. Sessions already booked still go ahead.
        {!permanent && ` This is suspension ${nth}; the next one would be ${NEXT[nth]}. When it ends, the sessions that caused it stop counting.`}
      </Alert>
    )
  }
  if (r.score == null)
    return (
      <Alert>
        Your badge appears after {r.minSessions} sessions. You've had {r.sessions} so far. Until then there's no badge, warning
        or suspension.
      </Alert>
    )
  if (r.band === 'red')
    return (
      <Alert tone="error">
        <strong>Your score is below 95%.</strong> Clients see a red badge. Under 90% with 3 or more broken sessions, you can't
        take new bookings for a while.
      </Alert>
    )
  return null
}

/** 90 days after it happened, or earlier if the suspension it caused ends first. */
function leavesAt(x, { suspension: s }) {
  const first = s?.until && x.at <= s.from && new Date(s.until) < new Date(x.leavesAt)
  return first ? s.until : x.leavesAt
}

function NextBand({ r }) {
  if (r.score == null) return <Tile n={Math.max(0, r.minSessions - r.sessions)} label="Sessions until your badge" />
  if (r.score >= 98) return <Tile n="Green" label="Top band" />
  return <Tile n={`${((r.score >= 95 ? 98 : 95) - r.score).toFixed(1)}%`} label="To the next band" />
}

function Score({ cur }) {
  const { data: r, error } = cur
  if (error) return <Alert tone="error">{error}</Alert>
  if (!r) return <Loading label="Loading your score…" />
  const [tone, label] = BADGE[r.band]
  return (
    <>
      <Standing r={r} />
      <section className={`pnl relhero ${r.band}`}>
        <div className="relt">
          <div className="scr">
            <strong>{r.score == null ? '–' : `${r.score}%`}</strong>
            <div>
              <Chip tone={tone}>{label}</Chip>
              <small>
                {fmtWeight(r.sessions - r.broken)} of {r.sessions} session{r.sessions === 1 ? '' : 's'} kept · {brokenText(r.broken)}
              </small>
            </div>
          </div>
          <div className="relst">
            <Tile n={fmtWeight(r.broken)} label="Broken sessions" sub={`Last ${r.days} days`} />
            <Tile n={r.sessions} label="Booked sessions" sub={`Last ${r.days} days`} />
            <NextBand r={r} />
          </div>
        </div>
        {r.score != null && (
          <div className="relb">
            <ScoreBar score={r.score} />
            <p className="wp sm">*Only with 3 or more broken sessions.</p>
          </div>
        )}
      </section>
      <Panel title="What counted" right={<small className="mu">Each item leaves the score {r.days} days after it happened</small>}>
        {r.items.length ? (
          <table className="tbl stack">
            <thead>
              <tr><th>Date</th><th>Client</th><th>What happened</th><th>Counts as</th><th>Leaves the score</th></tr>
            </thead>
            <tbody>
              {r.items.map((x) => (
                <tr key={`${x.appointmentId}-${x.at}`}>
                  <td data-l="Date" className="nw">{fmtDate(x.at)}</td>
                  <td data-l="Client">{x.client}</td>
                  <td data-l="What happened">
                    {WHAT[x.what]}
                    <small>Session on {fmtDate(x.start)}</small>
                  </td>
                  <td data-l="Counts as"><strong>{fmtWeight(x.weight)}</strong></td>
                  <td data-l="Leaves the score" className="nw">{day(leavesAt(x, r))}</td>
                </tr>
              ))}
            </tbody>
          </table>
        ) : (
          <p className="wp sm">Nothing has counted against you in the last {r.days} days.</p>
        )}
      </Panel>
      <Panel title="What counts">
        <WhatCounts />
        <p className="wp sm">Slow replies and declined requests don't count. Neither does a session nobody joined.</p>
      </Panel>
    </>
  )
}

function Rules({ agreed }) {
  return (
    <>
      <RulesList />
      <Panel title="Clients always know the cost">
        <p className="wp">
          Before a client cancels or reschedules a session, the app shows them the exact amount they get back. When you cancel or
          reschedule one, they always get a full refund or a new time they choose.
        </p>
      </Panel>
      {!agreed && (
        <>
          <Panel title="What counts as a broken session">
            <WhatCounts />
          </Panel>
          <Panel>
            <AgreeToRules />
          </Panel>
        </>
      )}
    </>
  )
}

export default function Reliability() {
  const t = useSession().therapist
  const agreed = agreedToRules(t)
  const [params, setParams] = useSearchParams()
  const tab = params.get('tab') === 'rules' ? 'rules' : 'score'
  const cur = useCached('reliability', () => api('/therapists/me/reliability'))
  return (
    <>
      <PageHeader
        title={tab === 'rules' ? 'Booking rules' : 'Reliability'}
        updating={tab === 'rules' ? undefined : cur.updating}
        sub={
          tab === 'score'
            ? "Clients see this on your profile before they book. It's the share of your booked sessions in the last 90 days that went ahead as booked."
            : agreed
              ? `You agreed to these rules${t.bookingRules.agreedAt ? ` on ${day(t.bookingRules.agreedAt)}` : ''}.`
              : 'Agree to these rules to take bookings.'
        }
        right={
          <>
            {tab === 'rules' && agreed && <Chip tone="ok">Agreed</Chip>}
            <Tabs
              inline
              value={tab}
              onChange={(v) => setParams(v === 'rules' ? { tab: v } : {}, { replace: true })}
              tabs={[
                { value: 'score', label: 'Your score' },
                { value: 'rules', label: 'Booking rules' },
              ]}
            />
          </>
        }
      />
      <div className="wc">{tab === 'rules' ? <Rules agreed={agreed} /> : <Score cur={cur} />}</div>
    </>
  )
}
