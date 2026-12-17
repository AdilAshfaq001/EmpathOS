import { useEffect, useState } from 'react'
import { collection, onSnapshot, query, where } from 'firebase/firestore'
import { db } from '../firebase'
import { toDate } from './format'

/** Statuses: requested, accepted, then booked once the client pays (booking policy V2, section 1). */
export const S = {
  PENDING: 'Pending',
  OFFERED: 'Offered',
  ACCEPTED: 'Accepted',
  CONFIRMED: 'Confirmed',
  REJECTED: 'Rejected',
  READY: 'Ready',
  IN_PROGRESS: 'In progress',
  COMPLETED: 'Completed',
  NO_SHOW: 'No-show',
  CANCELLED: 'Cancelled',
}
export const UPCOMING = [S.CONFIRMED, S.READY, S.IN_PROGRESS]
/** Sessions that were (or are) going to happen: paid for, not called off. */
export const SCHEDULED = [S.CONFIRMED, S.READY, S.IN_PROGRESS, S.COMPLETED, S.NO_SHOW]

export const STATUS_TONE = {
  [S.PENDING]: 'wait',
  [S.OFFERED]: 'new',
  [S.ACCEPTED]: 'wait',
  [S.CONFIRMED]: 'ok',
  [S.READY]: 'ok',
  [S.IN_PROGRESS]: 'new',
  [S.COMPLETED]: 'mut',
  [S.NO_SHOW]: 'dng',
  [S.CANCELLED]: 'mut',
  [S.REJECTED]: 'mut',
}
export const STATUS_LABEL = {
  [S.PENDING]: 'New request',
  [S.OFFERED]: 'Times offered',
  [S.ACCEPTED]: 'Waiting for payment',
  [S.CONFIRMED]: 'Booked',
  [S.READY]: 'Ready to join',
  [S.COMPLETED]: 'Done',
  [S.REJECTED]: 'Declined',
}

/**
 * When the session really runs, in ms (api/app/booking_rules.py running()): if both were in
 * the call before the booked time, it started then and its full length ends that much sooner.
 */
export function runningTimes(startMs, endMs, togetherMs) {
  const from = togetherMs && togetherMs < startMs ? togetherMs : startMs
  return { runStartMs: from, runEndMs: from + (endMs - startMs) }
}

/** Firestore timestamps become dates, also inside offers and reschedule requests. */
export function withDates(v) {
  if (typeof v?.toDate === 'function') return v.toDate()
  if (Array.isArray(v)) return v.map(withDates)
  if (v && Object.getPrototypeOf(v) === Object.prototype)
    return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, withDates(x)]))
  return v
}

/**
 * Live list of this therapist's appointments, oldest first. Rules allow the
 * read because of the therapistId filter; no composite index is needed.
 */
export function useTherapistAppointments(uid, enabled) {
  const [state, setState] = useState({ uid: null, rows: null, error: '' })
  useEffect(() => {
    if (!enabled || !uid) return undefined
    const q = query(collection(db, 'appointments'), where('therapistId', '==', uid))
    return onSnapshot(
      q,
      (snap) => {
        const rows = snap.docs.map((d) => {
          const a = { id: d.id, ...withDates(d.data()) }
          a.start = toDate(a.start)
          a.end = toDate(a.end)
          return a
        })
        rows.sort((x, y) => x.start - y.start)
        setState({ uid, rows, error: '' })
      },
      (e) => setState({ uid, rows: [], error: e.message }),
    )
  }, [uid, enabled])
  return state.uid === uid ? state : { rows: null, error: '' }
}

/** Re-render every `ms` so time-based buttons and deadlines stay right. */
export function useNow(ms = 30000) {
  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    const t = setInterval(() => setNow(new Date()), ms)
    return () => clearInterval(t)
  }, [ms])
  return now
}

/** Completed sessions per client, for "New client" / "4 sessions" labels. */
export function sessionsByClient(rows) {
  const m = {}
  for (const a of rows || []) if (a.status === S.COMPLETED) m[a.userId] = (m[a.userId] || 0) + 1
  return m
}

/** Has this client had (or booked) any session before `a`? */
export function isFollowUp(a, rows) {
  return (rows || []).some((b) => b.id !== a.id && b.userId === a.userId && SCHEDULED.includes(b.status) && b.start < a.start)
}

// ---- requests and open reschedules (the API enforces every deadline; this only sorts what to show)
/** Times that were offered and haven't passed. */
export const openTimes = (offer, now) => (offer?.slots || []).filter((x) => x.start > now)

export const askedToMove = (a, now) =>
  UPCOMING.includes(a.status) && a.change?.by === 'user' && a.change.state === 'asked' && a.change.replyBy > now

const movedTimesOpen = (a, now) =>
  UPCOMING.includes(a.status) && a.start > now && a.change?.state === 'offered' && openTimes(a.change, now).length > 0

const soonest = (get) => (x, y) => get(x) - get(y)

export function requestLists(rows, now) {
  const all = rows || []
  return {
    new: all.filter((a) => a.status === S.PENDING && a.replyBy > now).sort(soonest((a) => a.replyBy)),
    move: all.filter((a) => askedToMove(a, now)).sort(soonest((a) => a.change.replyBy)),
    pay: all.filter((a) => a.status === S.ACCEPTED && a.payBy > now).sort(soonest((a) => a.payBy)),
    offers: all.filter((a) => (a.status === S.OFFERED && openTimes(a.offer, now).length > 0) || movedTimesOpen(a, now)),
  }
}

/** How many requests wait for the therapist's answer. */
export function toAnswer(rows, now) {
  const l = requestLists(rows, now)
  return l.new.length + l.move.length
}

/** What EmpathOS is holding: the fees of sessions to come. */
export const heldFor = (rows) =>
  (rows || []).filter((a) => UPCOMING.includes(a.status)).reduce((sum, a) => sum + (a.money?.held || 0), 0)

// ---- can this therapist take new requests?
const RULES_VERSION = 2 // api/app/booking_rules.py: VERSION
export const agreedToRules = (t) => t?.bookingRules?.version === RULES_VERSION

/** A running reliability suspension: when it ends, and whether it's for good. */
export function suspension(t, now) {
  const until = toDate(t?.bookingsPausedUntil)
  return until && until > now ? { until, permanent: until.getUTCFullYear() > 9000 } : null
}

// ---- words for money, broken sessions and time
export const rupees = (n) => `Rs ${Number(n || 0).toLocaleString('en-PK')}`

const PARTS = { 0.25: '¼', 0.5: '½', 0.75: '¾' }
/** 0.5 -> "½", 1.25 -> "1¼". */
export function fmtWeight(w) {
  const whole = Math.floor(w)
  const part = PARTS[w - whole] || ''
  return whole || !part ? `${whole}${part}` : part
}
export const brokenText = (w) => `${fmtWeight(w)} broken session${w > 1 || w === 0 ? 's' : ''}`

/** "2 days 3 hrs", "5 hrs 10 min", "8 min". */
export function fmtSpan(ms) {
  const mins = Math.max(1, Math.round(ms / 60000))
  const d = Math.floor(mins / 1440)
  const h = Math.floor((mins % 1440) / 60)
  const m = mins % 60
  const unit = (n, one, many) => (n ? `${n} ${n === 1 ? one : many}` : '')
  return (d ? [unit(d, 'day', 'days'), unit(h, 'hr', 'hrs')] : [unit(h, 'hr', 'hrs'), unit(m, 'min', 'min')])
    .filter(Boolean)
    .join(' ')
}

const REFUNDED = 'client refunded in full'
const NO_EFFECT = 'no effect on your score'
const CLOSED = {
  no_answer: "You didn't answer in time · nothing was charged",
  unpaid: "The client didn't pay in time",
  offer_ended: 'The times you offered have passed',
  withdrawn: 'The client withdrew the request',
  offer_withdrawn: 'You withdrew the times you offered',
  acceptance_withdrawn: 'You withdrew before the client paid',
  none_fit: 'None of your times suited the client',
  not_taking_bookings: 'Closed because you stopped taking bookings',
}

/** One line on how a finished booking ended, including the money and the score. */
export function outcome(a) {
  const got = a.money?.payout || 0
  const weight = (what) => (a.broken || []).filter((b) => b.what === what).at(-1)?.weight
  const counted = (what) => (weight(what) ? `counts as ${brokenText(weight(what))}` : NO_EFFECT)
  const early = a.earlyEnd
  if (a.status === S.COMPLETED && early?.state === 'walked_out')
    return `You left ${early.minutes} min early and the client stayed · ${rupees(a.money?.refund)} refunded, ${rupees(got)} paid to you · ${counted('ended_early')}`
  if (a.status === S.COMPLETED && early?.state === 'not_agreed') // before the client was asked in the call
    return `Ended ${early.minutes} min early, and the client didn't agree · ${rupees(a.money?.refund)} refunded, ${rupees(got)} paid to you · ${counted('ended_early')}`
  if (a.status === S.COMPLETED && (early?.state === 'agreed' || early?.state === 'client_left'))
    return `Ended ${early.minutes} min early, ${early.state === 'agreed' ? 'as the client agreed' : 'after the client left'} · ${rupees(got)} paid to you`
  if (a.status === S.COMPLETED)
    return [a.sessionNumber ? `Session ${a.sessionNumber}` : 'Session held', got ? `${rupees(got)} paid to you` : ''].filter(Boolean).join(' · ')
  if (a.status === S.NO_SHOW) {
    if (a.noShowBy === 'user') return `The client didn't join · you receive ${rupees(got)}`
    if (a.noShowBy === 'therapist') return `You didn't join · ${REFUNDED} · ${counted('no_show')}`
    if (a.noShowBy === 'both') return `Nobody joined · ${REFUNDED} · ${NO_EFFECT}`
    return `We couldn't tell who joined · ${REFUNDED} · ${NO_EFFECT}`
  }
  if (a.status === S.REJECTED) return a.rejectMessage ? `You replied: ${a.rejectMessage}` : 'You declined the request'
  if (a.status !== S.CANCELLED) return ''
  if (a.closedReason === 'move_declined') return `The client declined your new times · ${REFUNDED} · ${counted('move_declined')}`
  if (a.closedReason === 'therapist_unavailable') return `Cancelled by EmpathOS${a.money?.paid ? ` · ${REFUNDED}` : ''}`
  if (CLOSED[a.closedReason]) return CLOSED[a.closedReason]
  if (a.cancelledBy === 'therapist')
    return `You cancelled${a.cancelReason ? `: ${a.cancelReason}` : ''} · ${REFUNDED} · ${counted('cancelled')}`
  if (a.cancelledBy === 'user') return `The client cancelled · ${got ? `you receive ${rupees(got)}` : REFUNDED}`
  return 'Cancelled'
}

// ---- Pakistan-time calendar helpers (PKT is UTC+5 all year, no DST)
const PKT = 5 * 3600 * 1000
const pk = (d) => new Date(d.getTime() + PKT)

export function dayKey(d) {
  return pk(d).toISOString().slice(0, 10)
}

/** Monday 00:00 PKT of the week containing `d`, as a real instant. */
export function weekStart(d) {
  const p = pk(d)
  const back = (p.getUTCDay() + 6) % 7
  return new Date(Date.UTC(p.getUTCFullYear(), p.getUTCMonth(), p.getUTCDate() - back) - PKT)
}

export function monthKey(d) {
  return pk(d).toISOString().slice(0, 7)
}

/** The last `n` month keys ending with the current month, oldest first. */
export function lastMonths(now, n) {
  const p = pk(now)
  const out = []
  for (let i = n - 1; i >= 0; i--) {
    const m = new Date(Date.UTC(p.getUTCFullYear(), p.getUTCMonth() - i, 1))
    out.push(m.toISOString().slice(0, 7))
  }
  return out
}

export function fmtTime(d) {
  return d.toLocaleTimeString('en-GB', { hour: 'numeric', minute: '2-digit', hour12: true, timeZone: 'Asia/Karachi' })
}

/** "Wed 9 Dec" */
export const fmtDay = (d) =>
  d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', timeZone: 'Asia/Karachi' }).replace(',', '')

const nearDay = (d, now) => {
  const k = dayKey(d)
  return k === dayKey(now) ? 'today' : k === dayKey(new Date(now.getTime() + 864e5)) ? 'tomorrow' : ''
}
const capital = (s) => s.charAt(0).toUpperCase() + s.slice(1)

/** In a sentence: "today, 5:00 PM" or "Wed 9 Dec, 5:00 PM". */
export const fmtWhen = (d, now) => `${nearDay(d, now) || fmtDay(d)}, ${fmtTime(d)}`
/** On its own: "Today, 5:00 PM". */
export const fmtWhenCap = (d, now) => capital(fmtWhen(d, now))
/** "Today · Mon 7 Dec" or "Thu 10 Dec". */
export const fmtDayHeading = (d, now) => [capital(nearDay(d, now)), fmtDay(d)].filter(Boolean).join(' · ')

export function fmtSlot(d) {
  const day = d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', timeZone: 'Asia/Karachi' })
  return `${day} · ${fmtTime(d)}`
}
