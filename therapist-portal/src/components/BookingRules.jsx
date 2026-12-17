import { useState } from 'react'
import Icon from './Icon'
import { Alert, Button, Modal } from './ui'
import { api } from '../lib/api'

const RULES = [
  ['clock', 'Reply within 24 hrs', "Accept, offer up to 3 other times, or decline. If the session is sooner, answer before it starts. Unanswered requests close. For a reschedule request you have 12 hrs, or until 2 hrs before the session."],
  ['wallet', 'Clients pay after you accept', 'They pay the full session fee to book. EmpathOS holds it and pays you after the session. You never handle refunds.'],
  ['heart', "You're protected from late cancels", "A client who cancels 24 to 2 hrs before gets half back and you keep half. Under 2 hrs, or if they don't show up, you keep all of it. After a last-minute booking they first have a short full-refund window."],
  ['refresh', 'One reschedule each', 'You and the client can each reschedule a booking once. When you ask, you offer up to 3 new times. The client picks one, or gets a full refund. A client who reschedules under 24 hrs before and then cancels the new time gets half back at most.'],
  ['out', 'Ending early', "Not in the first 15 min, counted from when you're both in the call if that's before the booked time. After that, a client in the call is asked and must say yes; a client who has been gone 5 min doesn't need to. Either way you're paid in full. If you leave the call early instead and the client stays, they get the missed time back."],
  ['star', 'Your reliability score', 'Sessions you cancel, miss, move late or walk out of early lower the share of sessions you keep. Clients see it on your profile as a green, orange or red badge.'],
  ['alert', 'Warnings and suspensions', 'Under 95% is a warning. Under 90% with 3 or more broken sessions stops new bookings: 1 month, then 3 months, 1 year, and the fourth time for good. It follows your CNIC. Nothing applies before 10 sessions.'],
]

export function RulesList() {
  return (
    <div className="rules">
      {RULES.map(([icon, title, text]) => (
        <div key={title}>
          <strong>
            <Icon name={icon} size={18} />
            {title}
          </strong>
          <small>{text}</small>
        </div>
      ))}
    </div>
  )
}

const WHEN = ['More than 3 days before', '24 hrs to 3 days', 'Under 24 hrs']

/** Policy sections 6 and 7, and ending early: what a change by the therapist costs their score. */
export function WhatCounts() {
  return (
    <table className="tbl stack thd">
      <thead>
        <tr><th>What you do</th>{WHEN.map((w) => <th key={w}>{w}</th>)}</tr>
      </thead>
      <tbody>
        {[
          ['Cancel', '¼', '½', '1'],
          ['Reschedule, and the client accepts', '0', '0', '½'],
          ['Reschedule, and the client declines', '¼', '½', '1'],
        ].map(([what, ...counts]) => (
          <tr key={what}>
            <td>{what}</td>
            {counts.map((c, i) => <td key={WHEN[i]} data-l={WHEN[i]}>{c}</td>)}
          </tr>
        ))}
        <tr>
          <td>Don't show up</td>
          <td colSpan={3} data-l="Always">2</td>
        </tr>
        <tr>
          <td>Leave more than 5 min early without ending, while the client stays</td>
          <td colSpan={3} data-l="Always">½, or 1 if over half the session was missed. The client gets the missed time refunded.</td>
        </tr>
      </tbody>
    </table>
  )
}

/** The tick and button that record the agreement. `onAgreed` runs once it's saved. */
export function AgreeToRules({ label = 'Agree to the rules', onAgreed }) {
  const [ok, setOk] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  async function go() {
    setBusy(true)
    setError('')
    try {
      await api('/therapists/me/booking-rules', { method: 'POST' })
      await onAgreed?.()
    } catch (e) {
      setError(e.message)
    }
    setBusy(false)
  }
  return (
    <>
      {error && <Alert tone="error">{error}</Alert>}
      <div className="rowb between">
        <div className="ck">
          <label>
            <input type="checkbox" checked={ok} onChange={(e) => setOk(e.target.checked)} />
            <span>I've read these rules and agree to them</span>
          </label>
        </div>
        <Button disabled={!ok} busy={busy} onClick={go}>{label}</Button>
      </div>
    </>
  )
}

export function RulesModal({ onClose, onAgreed }) {
  return (
    <Modal title="How booking works" onClose={onClose} wide>
      <p className="wp">Please read this before your profile goes live.</p>
      <RulesList />
      <div className="mlbl2">What counts as a broken session</div>
      <WhatCounts />
      <AgreeToRules label="Agree and publish" onAgreed={onAgreed} />
    </Modal>
  )
}
