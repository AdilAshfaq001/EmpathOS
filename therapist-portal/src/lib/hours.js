// Weekly hours, as the backend stores them: 24-hour "HH:MM" strings per day.
export const DAYS = [
  ['mon', 'Monday'],
  ['tue', 'Tuesday'],
  ['wed', 'Wednesday'],
  ['thu', 'Thursday'],
  ['fri', 'Friday'],
  ['sat', 'Saturday'],
  ['sun', 'Sunday'],
]

export const toMin = (hm) => Number(hm.slice(0, 2)) * 60 + Number(hm.slice(3))
export const toHM = (m) => `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`

/** "16:30" -> { hour: 4, minute: 30, pm: true } */
export const splitHM = (hm) => {
  const h = Number(hm.slice(0, 2))
  return { hour: ((h + 11) % 12) + 1, minute: Number(hm.slice(3)), pm: h >= 12 }
}
export const joinHM = ({ hour, minute, pm }) => toHM(((hour % 12) + (pm ? 12 : 0)) * 60 + minute)

export const fmtHM = (hm) => {
  const { hour, minute, pm } = splitHM(hm)
  return `${hour}:${String(minute).padStart(2, '0')} ${pm ? 'PM' : 'AM'}`
}

export const fmtRanges = (ranges) => ranges.map((r) => `${fmtHM(r.start)} to ${fmtHM(r.end)}`).join(', ') || 'Not available'

/** How many sessions fit in these hours (the same steps as api/app/slots.py). */
export const sessionsIn = (ranges, session, buffer) =>
  ranges.reduce((n, r) => n + Math.max(0, Math.floor((toMin(r.end) - toMin(r.start) + buffer) / (session + buffer))), 0)

/** The next free stretch of a day, or null if there's no room for a session. */
export function nextRange(ranges, session) {
  const last = ranges.reduce((m, r) => Math.max(m, toMin(r.end)), 0)
  const start = last ? last + 60 : 9 * 60
  const end = Math.min(start + 3 * 60, 23 * 60 + 55)
  return end - start < session ? null : { start: toHM(start), end: toHM(end) }
}

/** The first thing wrong with a day's hours, or "". */
export function dayIssue(ranges, session) {
  const rs = [...ranges].sort((a, b) => a.start.localeCompare(b.start))
  for (const r of rs) {
    if (r.end <= r.start) return `${fmtHM(r.start)} to ${fmtHM(r.end)}: the end must be after the start. Check AM and PM.`
    if (toMin(r.end) - toMin(r.start) < session) return `${fmtHM(r.start)} to ${fmtHM(r.end)} is too short for a ${session}-minute session.`
  }
  for (let i = 1; i < rs.length; i++) if (rs[i].start < rs[i - 1].end) return 'These hours overlap.'
  return ''
}
