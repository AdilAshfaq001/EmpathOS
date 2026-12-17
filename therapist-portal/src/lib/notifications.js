import { createContext, useEffect, useState } from 'react'
import { collection, doc, limit, onSnapshot, orderBy, query, updateDoc, where, writeBatch } from 'firebase/firestore'
import { db } from '../firebase'
import { brokenText } from './appointments'
import { toDate } from './format'

const SHOWN = 30

/** The signed-in therapist's notifications, provided by AppShell and shown by the bell in PageHeader. */
export const NotificationsContext = createContext(null)

/** The newest notifications of this account, live. The rules let them read their own and set only `readAt`. */
export function useNotifications(uid) {
  const [state, setState] = useState({ uid: null, rows: null, error: false })
  useEffect(() => {
    if (!uid) return undefined
    const q = query(collection(db, 'notifications'), where('recipientId', '==', uid), orderBy('createdAt', 'desc'), limit(SHOWN))
    return onSnapshot(
      q,
      (snap) =>
        setState({
          uid,
          error: false,
          rows: snap.docs.map((d) => {
            const n = d.data()
            return { id: d.id, type: n.type, payload: n.payload || {}, at: toDate(n.createdAt) || new Date(), read: !!n.readAt }
          }),
        }),
      () => setState({ uid, rows: [], error: true }),
    )
  }, [uid])
  return state.uid === uid ? state : { uid, rows: null, error: false }
}

export const markRead = (id) => updateDoc(doc(db, 'notifications', id), { readAt: new Date() }).catch(() => {})

export function markAllRead(rows) {
  const batch = writeBatch(db)
  for (const n of rows) if (!n.read) batch.update(doc(db, 'notifications', n.id), { readAt: new Date() })
  return batch.commit().catch(() => {})
}

const rs = (n) => `Rs ${Number(n || 0).toLocaleString('en-US')}`

/** "in 7 days", "tomorrow", "today". */
export const inDays = (n) => (n <= 0 ? 'today' : n === 1 ? 'tomorrow' : `in ${n} days`)

const APPTS = '/appointments?tab='

/** What each backend notification means for the therapist: { icon, title, text, to }. */
export function describe({ type, payload: p }) {
  const who = p.client || p.with || 'Your client'
  const when = p.when || ''
  const on = when ? ` on ${when}` : ''
  const said = p.message || p.reason ? ` “${p.message || p.reason}”` : ''
  switch (type) {
    case 'booking_request':
      return { icon: 'cal', title: `${who} asked for a session`, text: `${when}${p.replyBy ? `. Reply by ${p.replyBy}` : ''}`, to: `${APPTS}requests` }
    case 'request_expired':
      return { icon: 'clock', title: `${who}'s request closed`, text: `You didn't answer in time${when ? ` (${when})` : ''}.`, to: `${APPTS}past` }
    case 'request_withdrawn':
      return { icon: 'x', title: `${who} withdrew their request`, text: when, to: `${APPTS}past` }
    case 'booking_paid':
      return { icon: 'check', title: `${who} paid and is booked`, text: `${when}${p.amount ? ` · ${rs(p.amount)}` : ''}`, to: `${APPTS}upcoming` }
    case 'payment_expired':
      return { icon: 'clock', title: `${who} didn't pay in time`, text: `The time${on} is open again.`, to: `${APPTS}past` }
    case 'offer_picked':
      return { icon: 'check', title: `${who} picked one of your times`, text: `${when}. It's booked once they pay.`, to: `${APPTS}requests` }
    case 'offer_declined':
      return p.change
        ? { icon: 'x', title: `None of your new times suit ${who}`, text: `The session stays${on}.`, to: `${APPTS}upcoming` }
        : { icon: 'x', title: `None of your times suit ${who}`, text: 'The request is closed.', to: `${APPTS}past` }
    case 'offer_ended':
      return { icon: 'clock', title: `The times you offered ${who} have passed`, text: p.change ? `The session stays${on}.` : 'The request is closed.', to: `${APPTS}${p.change ? 'upcoming' : 'past'}` }
    case 'move_requested':
      return { icon: 'refresh', title: `${who} wants to reschedule`, text: `From ${when}${p.to ? ` to ${p.to}` : ''}${p.replyBy ? `. Reply by ${p.replyBy}` : ''}`, to: `${APPTS}requests&list=move` }
    case 'move_withdrawn':
      return { icon: 'refresh', title: `${who} withdrew their reschedule request`, text: `The session stays${on}.`, to: `${APPTS}upcoming` }
    case 'move_picked':
      return { icon: 'check', title: `${who} picked a new time`, text: `The session is now${on}.`, to: `${APPTS}upcoming` }
    case 'move_declined':
      return { icon: 'x', title: `${who} declined the new times`, text: `The session is cancelled with a full refund${p.weight ? `. It counts as ${brokenText(p.weight)}` : ''}.`, to: '/reliability' }
    case 'appointment_cancelled':
      return { icon: 'x', title: `${who} cancelled`, text: `${when}${p.amount ? ` · you keep ${rs(p.amount)}` : ''}${said}`, to: `${APPTS}past` }
    case 'appointment_reminder':
      return p.kind === 'soon'
        ? { icon: 'cam', title: `Your session with ${who} starts soon`, text: when, to: p.appointmentId ? `/session/${p.appointmentId}` : `${APPTS}upcoming` }
        : { icon: 'clock', title: `Session with ${who} coming up`, text: when, to: `${APPTS}upcoming` }
    case 'appointment_no_show': {
      const paid = p.amount ? ` You're paid ${rs(p.amount)}.` : ''
      const title =
        p.noShowBy === 'user' ? `${who} didn't join`
          : p.noShowBy === 'therapist' ? 'You missed a session'
            : p.noShowBy === 'both' ? 'Nobody joined a session'
              : 'A session was affected by a problem on our side'
      return { icon: 'alert', title, text: `${when}.${paid}`, to: `${APPTS}past` }
    }
    case 'walked_out':
      return { icon: 'alert', title: `You left ${who}'s session ${p.minutes} min early`, text: `They were refunded for the missed time. You're paid ${rs(p.amount)}.`, to: '/reliability' }
    case 'payout_released':
      return { icon: 'wallet', title: `${rs(p.amount)} released to you`, text: `Session with ${who}${on}`, to: `${APPTS}past` }
    case 'session_room_closed':
      return { icon: 'camoff', title: `The video room with ${who} closed`, text: 'It was empty for 30 minutes.', to: `${APPTS}upcoming` }
    case 'reliability_warning':
      return { icon: 'shield', title: 'Your reliability score dropped', text: `It's ${p.score}% now. See what counted.`, to: '/reliability' }
    case 'reliability_suspended':
      return { icon: 'ban', title: p.permanent ? "You can't take new bookings any more" : `New bookings are paused until ${p.until}`, text: 'Booked sessions still go ahead.', to: '/reliability' }
    case 'verification': {
      const title = { Verified: "You're verified", Rejected: "Your application wasn't approved", 'Needs more information': 'The review team needs more information' }[p.status]
      return { icon: 'shield', title: title || 'Your verification was updated', text: p.status === 'Verified' ? 'Publish your profile to start taking bookings.' : p.reason || '', to: p.status === 'Verified' ? '/profile' : '/onboarding/status' }
    }
    case 'license_expiring':
      return { icon: 'shield', title: `Your PMDC registration expires ${inDays(p.days)}`, text: `Valid until ${p.on}. Send the renewed one to keep taking bookings.`, to: '/settings' }
    case 'license_expired':
      return { icon: 'alert', title: 'Your PMDC registration has expired', text: `Your profile is hidden. ${p.waiting ? 'We are checking your renewal.' : 'Send the renewed one to be shown again.'}`, to: '/settings' }
    case 'license_renewed':
      return { icon: 'check', title: 'Your PMDC renewal was approved', text: `Valid until ${p.on}.${p.live ? ' Your profile is live.' : ''}`, to: '/settings' }
    case 'license_declined':
      return { icon: 'alert', title: "Your PMDC renewal wasn't approved", text: p.reason || '', to: '/settings' }
    default:
      return { icon: 'bell', title: "There's an update on your account", text: when, to: `${APPTS}upcoming` }
  }
}
