import { toDate } from './format'

export const RENEW_FROM_DAYS = 60 // api/app/licenses.py

const day = (d) => Date.parse(new Date(d).toLocaleDateString('en-CA', { timeZone: 'Asia/Karachi' }))

/** Days until a registration runs out: 0 on its last valid day, below 0 once it has. Null without a date. */
export function licenseDaysLeft(expiry, now = new Date()) {
  const d = toDate(expiry)
  return d ? Math.round((day(d) - day(now)) / 864e5) : null
}
