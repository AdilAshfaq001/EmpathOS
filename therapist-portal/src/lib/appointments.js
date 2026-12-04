import { useEffect, useState } from 'react'
import { collection, onSnapshot, query, where } from 'firebase/firestore'
import { db } from '../firebase'
import { toDate } from './format'

/** Statuses (design doc v2, section 3.12). */
export const S = {
  PENDING: 'Pending',
  CONFIRMED: 'Confirmed',
  REJECTED: 'Rejected',
  READY: 'Ready',
  IN_PROGRESS: 'In progress',
  COMPLETED: 'Completed',
  NO_SHOW: 'No-show',
  CANCELLED: 'Cancelled',
}
export const UPCOMING = [S.CONFIRMED, S.READY, S.IN_PROGRESS]
/** Sessions that were (or are) going to happen: accepted, not called off. */
export const SCHEDULED = [S.CONFIRMED, S.READY, S.IN_PROGRESS, S.COMPLETED, S.NO_SHOW]
export const GRACE_MIN = 15 // config/app graceMin default; the API enforces the real value

export const STATUS_TONE = {
  [S.PENDING]: 'wait',
  [S.CONFIRMED]: 'ok',
  [S.READY]: 'ok',
  [S.IN_PROGRESS]: 'new',
  [S.COMPLETED]: 'mut',
  [S.NO_SHOW]: 'dng',
  [S.CANCELLED]: 'mut',
  [S.REJECTED]: 'mut',
}
export const STATUS_LABEL = { [S.COMPLETED]: 'Done', [S.READY]: 'Ready to join' }
export const MODE_LABEL = { online: 'Video', in_person: 'In person' }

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
          const a = { id: d.id, ...d.data() }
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

/** Re-render every `ms` so time-based buttons (Join, Mark completed) appear on time. */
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

/** Has this client had (or been accepted for) any session before `a`? */
export function isFollowUp(a, rows) {
  return (rows || []).some((b) => b.id !== a.id && b.userId === a.userId && SCHEDULED.includes(b.status) && b.start < a.start)
}

export const needsClosing = (a, now) =>
  a.mode === 'in_person' && a.status === S.CONFIRMED && a.start <= now

export const canNoShow = (a, now) => needsClosing(a, now) && a.start.getTime() + GRACE_MIN * 60000 <= now.getTime()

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

export function fmtSlot(d) {
  const day = d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', timeZone: 'Asia/Karachi' })
  return `${day} · ${fmtTime(d)}`
}
