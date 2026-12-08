import { useCallback, useEffect, useMemo, useState } from 'react'
import { collection, limit, onSnapshot, orderBy, query, where } from 'firebase/firestore'
import { db } from '../firebase'
import Icon from './Icon'
import { Alert, Button, Field, Loading, Modal } from './ui'
import { api } from '../lib/api'
import { S, brokenText, dayKey, fmtDay, fmtSlot, fmtSpan, fmtTime, fmtWeight, fmtWhen, useNow } from '../lib/appointments'
import { toDate } from '../lib/format'

const NOTE_MAX = 200 // these two: api/app/booking_rules.py
const MAX_OFFERED = 3
const DAYS = 6 // day columns at a time

/** This therapist's times from now on, live. `taken` ones are held or booked. */
function useSlots(uid) {
  const [state, setState] = useState({ slots: null, error: '' })
  useEffect(() => {
    const q = query(collection(db, 'therapists', uid, 'availability'), where('start', '>', new Date()), orderBy('start'), limit(800))
    return onSnapshot(
      q,
      (snap) =>
        setState({
          slots: snap.docs.map((d) => ({ id: d.id, start: toDate(d.data().start), taken: !!d.data().booked })),
          error: '',
        }),
      (e) => setState({ slots: [], error: e.message }),
    )
  }, [uid])
  return state
}

/** Day columns with their times underneath, 6 days at a time. Taken times are struck through. */
function SlotPicker({ free, picked, onChange }) {
  const { slots, error } = free
  const now = useNow()
  const [from, setFrom] = useState(0)
  const days = useMemo(() => {
    const m = new Map()
    for (const s of slots || []) {
      const k = dayKey(s.start)
      if (!m.has(k)) m.set(k, [])
      m.get(k).push(s)
    }
    return [...m.values()]
  }, [slots])
  if (error) return <Alert tone="error">Couldn't load your open times: {error}</Alert>
  if (!slots) return <Loading label="Loading your open times…" />
  if (!slots.some((s) => !s.taken)) return <p className="wp">You have no open times. Add hours under Profile and availability first.</p>
  const full = picked.length >= MAX_OFFERED
  const toggle = (id) => onChange(picked.includes(id) ? picked.filter((x) => x !== id) : [...picked, id])
  const shown = days.slice(from, from + DAYS)
  return (
    <div>
      {days.length > DAYS && (
        <div className="wslh">
          <span>Your times</span>
          <button type="button" className="ib" aria-label="Earlier days" disabled={!from} onClick={() => setFrom(from - DAYS)}>
            <Icon name="back" />
          </button>
          <button type="button" className="ib" aria-label="Later days" disabled={from + DAYS >= days.length} onClick={() => setFrom(from + DAYS)}>
            <Icon name="chev" />
          </button>
        </div>
      )}
      <div className="wsl" role="group" aria-label="Your times">
        {shown.map((items) => (
          <div key={dayKey(items[0].start)}>
            <small>{dayKey(items[0].start) === dayKey(now) ? 'Today' : fmtDay(items[0].start)}</small>
            {items.map((s) => {
              const on = picked.includes(s.id)
              return (
                <button
                  key={s.id}
                  type="button"
                  className={on ? 'on' : s.taken ? 'tkn' : ''}
                  aria-pressed={on}
                  aria-label={`${fmtSlot(s.start)}${s.taken ? ', taken' : ''}`}
                  disabled={s.taken || (full && !on)}
                  onClick={() => toggle(s.id)}
                >
                  {fmtTime(s.start)}
                </button>
              )
            })}
          </div>
        ))}
      </div>
    </div>
  )
}

/** A short message to the client. The example sits in the empty box. */
function Note({ label, value, onChange, example }) {
  return (
    <textarea
      className="inp ta msg"
      aria-label={label}
      maxLength={NOTE_MAX}
      value={value}
      onChange={(e) => onChange(e.target.value)}
      placeholder={`${label}, for example: ${example}`}
    />
  )
}

/** The picked times that are still free (someone may have booked one meanwhile). */
const stillFree = (picked, free) => picked.filter((id) => free.slots?.some((s) => s.id === id && !s.taken))
const sendLabel = (n) => (n === 1 ? 'Send 1 time' : n ? `Send ${n} times` : 'Send times')

const BAND = { green: 'green badge', orange: 'orange badge', red: 'red badge', suspend: 'new bookings suspended' }

/** "Your score now ... after this ...", from the API's exact preview. */
function Effect({ options: o, moving, name }) {
  const after = o.cancel
  return (
    <Alert tone={after.band === 'red' || after.band === 'suspend' ? 'error' : 'warn'} icon="alert">
      {moving
        ? o.moved.weight
          ? `Counts as ${brokenText(o.moved.weight)} if ${name} accepts a new time, and ${fmtWeight(after.weight)} if they decline.`
          : `No effect if ${name} accepts a new time. Counts as ${brokenText(after.weight)} if they decline.`
        : `This counts as ${brokenText(after.weight)}.`}{' '}
      Your score now: <b>{o.score == null ? 'no badge yet' : `${o.score}%`}</b>.
      {after.score != null && (
        <>
          {' '}
          {moving ? 'Worst case after this' : 'After this'}: <b>{after.score}%</b>
          {after.band !== o.band ? ` (${BAND[after.band]})` : ''}.
        </>
      )}
    </Alert>
  )
}

/** Send one action. A refusal is shown, and `onRefused` can reload what has changed. */
function useSend(a, onClose, onRefused) {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  async function send(action, body = {}) {
    setBusy(true)
    setError('')
    try {
      await api(`/appointments/${a.id}/${action}`, { method: 'POST', body })
      onClose()
    } catch (e) {
      setError(e.message)
      setBusy(false)
      if (e.status === 409) onRefused?.()
    }
  }
  return { busy, error, send }
}

const firstName = (a) => (a.userDisplayName || 'The client').split(' ')[0]

/** Offer up to 3 other times, as the answer to a request or a client's reschedule request. */
export function OfferModal({ a, onClose }) {
  const now = useNow()
  const [picked, setPicked] = useState([])
  const [note, setNote] = useState('')
  const free = useSlots(a.therapistId)
  const { busy, error, send } = useSend(a, onClose)
  const ids = stillFree(picked, free)
  return (
    <Modal title={`Offer other times to ${a.userDisplayName}`} onClose={onClose} wide>
      <p className="wp">
        {a.change
          ? `They asked to reschedule ${fmtWhen(a.start, now)} to ${fmtWhen(a.change.slots[0].start, now)}.`
          : `They asked for ${fmtWhen(a.start, now)}.`}{' '}
        Pick up to 3 open times. They're held for {firstName(a)} until they choose or you withdraw.
      </p>
      {error && <Alert tone="error">{error}</Alert>}
      <SlotPicker free={free} picked={ids} onChange={setPicked} />
      <Note label="Short note" value={note} onChange={setNote} example="Could we do an evening instead?" />
      <div className="rowb end">
        <small className="hint grow">{ids.length} of 3 selected</small>
        <Button variant="ghost" onClick={onClose}>Cancel</Button>
        <Button busy={busy} disabled={!ids.length} onClick={() => send('offer', { slotIds: ids, note: note.trim() })}>
          {sendLabel(ids.length)}
        </Button>
      </div>
    </Modal>
  )
}

export function DeclineModal({ a, onClose, onOffer }) {
  const moving = !!a.change
  const [text, setText] = useState('')
  const { busy, error, send } = useSend(a, onClose)
  const name = firstName(a)
  return (
    <Modal title={`Decline ${a.userDisplayName}'s ${moving ? 'reschedule request' : 'request'}?`} onClose={onClose}>
      <p className="wp">
        {moving
          ? `The session stays at ${fmtSlot(a.start)}. ${name} can still cancel for ${a.change.percent}% back for the next 2 hrs, the rate from when they asked.`
          : `Nothing is charged and ${name} can pick another time. Offering other times is often kinder than a plain no.`}{' '}
        This doesn't affect your score.
      </p>
      {error && <Alert tone="error">{error}</Alert>}
      <Field label="Message to the client (optional)" textarea rows={2} maxLength={NOTE_MAX} value={text} onChange={(e) => setText(e.target.value)} />
      <div className="rowb end">
        <Button variant="sec" onClick={onOffer}>Offer other times instead</Button>
        <Button variant="ghost" onClick={onClose}>Keep it</Button>
        <Button variant="danger" busy={busy} onClick={() => send('reject', { message: text.trim() })}>Decline</Button>
      </div>
    </Modal>
  )
}

export function WithdrawModal({ a, onClose }) {
  const { busy, error, send } = useSend(a, onClose)
  const unpaid = a.status === S.ACCEPTED
  return (
    <Modal title={unpaid ? 'Withdraw before payment?' : 'Withdraw the times you offered?'} onClose={onClose}>
      <p className="wp">
        {a.change
          ? `The session stays at ${fmtSlot(a.start)}, and the times you offered become free again.`
          : unpaid
            ? `${firstName(a)} hasn't paid yet. The booking closes, nothing is charged and the time becomes free again.`
            : 'The request closes, nothing is charged and the times become free again.'}{' '}
        This doesn't affect your score.
      </p>
      {error && <Alert tone="error">{error}</Alert>}
      <div className="rowb end">
        <Button variant="ghost" onClick={onClose}>Back</Button>
        <Button busy={busy} onClick={() => send('withdraw')}>Withdraw</Button>
      </div>
    </Modal>
  )
}

/**
 * Cancel or reschedule a booked session. The exact effect on the score comes from the API
 * and goes back with the action, so nothing happens if it changed in the meantime.
 */
export function ChangeModal({ a, kind, onClose, onKind }) {
  const moving = kind === 'move'
  const now = useNow(30000)
  const [options, setOptions] = useState(null)
  const [loadError, setLoadError] = useState('')
  const [picked, setPicked] = useState([])
  const [text, setText] = useState('')
  const free = useSlots(a.therapistId)
  const load = useCallback(
    () => api(`/appointments/${a.id}/options`).then(setOptions, (e) => setLoadError(e.message)),
    [a.id],
  )
  useEffect(() => {
    load()
  }, [load])
  const { busy, error, send } = useSend(a, onClose, load)

  const name = firstName(a)
  const ids = stillFree(picked, free)

  let body
  if (!options) {
    body = loadError ? <Alert tone="error">{loadError}</Alert> : <Loading label="Checking the effect on your score…" />
  } else if (!options.canCancel) {
    body = <Alert>This session can't be changed any more.</Alert>
  } else if (moving && !options.canReschedule) {
    body = (
      <>
        <p className="wp">{options.rescheduleBlocked}</p>
        <div className="rowb end">
          <Button variant="sec" className="dang" onClick={() => onKind('cancel')}>Cancel session instead</Button>
          <Button onClick={onClose}>Keep the session</Button>
        </div>
      </>
    )
  } else {
    body = (
      <>
        <p className="wp">
          The session is {fmtSpan(a.start - now)} away.{' '}
          {moving ? `Pick up to 3 new times. ${name} chooses one, or gets a full refund.` : `${name} gets a full refund and is told straight away.`}
        </p>
        {error && <Alert tone="error">{error}</Alert>}
        {moving && <SlotPicker free={free} picked={ids} onChange={setPicked} />}
        <Note
          label={moving ? `Message to ${name}` : `Reason, shared with ${name}`}
          value={text}
          onChange={setText}
          example="I'm sorry, a hospital duty came up."
        />
        <Effect options={options} moving={moving} name={name} />
        {!moving && options.canReschedule && (
          <button type="button" className="lnk left sm" onClick={() => onKind('move')}>
            <Icon name="undo" size={16} />
            Offer new times instead
          </button>
        )}
        <div className="rowb end">
          {moving && <small className="hint grow">{ids.length} of 3 selected</small>}
          <Button variant="ghost" onClick={onClose}>Keep the session</Button>
          {moving ? (
            <Button
              busy={busy}
              disabled={!ids.length}
              onClick={() => send('propose', { slotIds: ids, note: text.trim(), expect: options.cancel.weight })}
            >
              {sendLabel(ids.length)}
            </Button>
          ) : (
            <Button
              variant="danger"
              busy={busy}
              disabled={text.trim().length < 3}
              onClick={() => send('cancel', { reason: text.trim(), expect: options.cancel.weight })}
            >
              Cancel session
            </Button>
          )}
        </div>
      </>
    )
  }
  return (
    <Modal title={`${moving ? 'Reschedule' : 'Cancel'} ${a.userDisplayName || 'the client'}'s session · ${fmtWhen(a.start, now)}`} onClose={onClose} wide={moving}>
      {body}
    </Modal>
  )
}
