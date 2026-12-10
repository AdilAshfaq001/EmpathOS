// Weekly hours, as the backend stores them: 24-hour "HH:MM" strings per day.
// An end earlier than the start runs past midnight: Friday 22:30 to 02:00 is
// Friday 10:30 PM until 2:00 AM on Saturday (the same rule as api/app/slots.py).
// They must end before noon, so a slip of AM and PM isn't taken as a 15-hour night.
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

/** A range in minutes from the start of its day; past midnight the end is above 1440. */
export const span = (r) => {
  const s = toMin(r.start)
  const e = toMin(r.end)
  return [s, e < s ? e + 1440 : e]
}
/** Whether a range ends after midnight, on the next day. */
export const nextDay = (r) => toMin(r.end) < toMin(r.start) && r.end !== '00:00'

export const fmtRange = (r) => `${fmtHM(r.start)} to ${fmtHM(r.end)}${nextDay(r) ? ' the next day' : ''}`
export const fmtRanges = (ranges) => ranges.map(fmtRange).join(', ') || 'Not available'

/** How many sessions fit in these hours (the same steps as api/app/slots.py). */
export const sessionsIn = (ranges, session, buffer) =>
  ranges.reduce((n, r) => {
    const [s, e] = span(r)
    return n + Math.max(0, Math.floor((e - s + buffer) / (session + buffer)))
  }, 0)

/** How far the day before's hours run into this day, in minutes after midnight (0 if they don't). */
export function carryInto(weekly, day) {
  const i = DAYS.findIndex(([d]) => d === day)
  const [prev, name] = DAYS[(i + 6) % 7]
  const end = (weekly[prev] || []).reduce((m, r) => Math.max(m, span(r)[1] - 1440), 0)
  return end > 0 ? { end, name } : null
}

/** The next free stretch of a day, or null if there's no room for a session. */
export function nextRange(ranges, session) {
  const last = ranges.reduce((m, r) => Math.max(m, span(r)[1]), 0)
  const start = last ? last + 60 : 9 * 60
  const end = Math.min(start + 3 * 60, 23 * 60 + 55)
  return end - start < session ? null : { start: toHM(start), end: toHM(end) }
}

/** The first thing wrong with a day's hours, or "". `carry` is what the day before runs into it (carryInto). */
export function dayIssue(ranges, session, carry = null) {
  const rs = [...ranges].sort((a, b) => a.start.localeCompare(b.start))
  for (const r of rs) {
    const [s, e] = span(r)
    if (s === e) return `${fmtHM(r.start)} to ${fmtHM(r.end)}: the start and end are the same.`
    if (e >= 1440 + 12 * 60) return `${fmtRange(r)}: hours that run past midnight must end before noon. Check AM and PM.`
    if (e - s < session) return `${fmtRange(r)} is too short for a ${session}-minute session.`
  }
  for (let i = 1; i < rs.length; i++) if (span(rs[i])[0] < span(rs[i - 1])[1]) return 'These hours overlap.'
  if (carry && rs.length && toMin(rs[0].start) < carry.end)
    return `${carry.name}'s hours run until ${fmtHM(toHM(carry.end))}, so these can't start before then.`
  return ''
}
