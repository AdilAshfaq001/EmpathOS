import { describe, expect, it } from 'vitest'
import {
  S,
  brokenText,
  dayKey,
  fmtSlot,
  fmtSpan,
  fmtTime,
  fmtWeight,
  heldFor,
  isFollowUp,
  lastMonths,
  monthKey,
  outcome,
  requestLists,
  sessionsByClient,
  toAnswer,
  weekStart,
  withDates,
} from './appointments'
import { colorFor, fmtBytes, initials, timeAgo, toDate } from './format'

const at = (iso) => new Date(iso)

describe('Pakistan-time calendar helpers (M4)', () => {
  it('uses the PKT day, not the UTC day', () => {
    expect(dayKey(at('2026-12-02T19:30:00Z'))).toBe('2026-12-03') // 00:30 PKT
    expect(dayKey(at('2026-12-02T18:30:00Z'))).toBe('2026-12-02')
    expect(monthKey(at('2026-11-30T20:00:00Z'))).toBe('2026-12')
  })

  it('starts weeks on Monday 00:00 PKT', () => {
    // Thursday 3 Dec 2026 -> Monday 30 Nov 2026 00:00 PKT = 29 Nov 19:00 UTC
    expect(weekStart(at('2026-12-03T10:00:00Z')).toISOString()).toBe('2026-11-29T19:00:00.000Z')
    // Sunday late evening PKT still belongs to the week that started the Monday before
    expect(weekStart(at('2026-12-06T18:00:00Z')).toISOString()).toBe('2026-11-29T19:00:00.000Z')
  })

  it('lists the last n months, oldest first', () => {
    expect(lastMonths(at('2026-02-10T10:00:00Z'), 4)).toEqual(['2025-11', '2025-12', '2026-01', '2026-02'])
  })

  it('formats times in PKT', () => {
    expect(fmtTime(at('2026-12-03T12:00:00Z'))).toBe('5:00 pm')
    expect(fmtSlot(at('2026-12-03T12:00:00Z'))).toBe('Thu 3 Dec · 5:00 pm')
  })
})

describe('appointment rules shown in the UI', () => {
  const now = at('2026-12-03T12:00:00Z')
  const inH = (h) => new Date(now.getTime() + h * 3600e3)
  const slot = (h) => ({ slotId: `s${h}`, start: inH(h), end: inH(h + 1) })

  it('sorts requests by what they wait for, most urgent first, and drops what has run out', () => {
    const rows = [
      { id: 'p1', status: S.PENDING, start: inH(50), replyBy: inH(20) },
      { id: 'p2', status: S.PENDING, start: inH(3), replyBy: inH(3) },
      { id: 'late', status: S.PENDING, start: inH(50), replyBy: inH(-1) },
      { id: 'acc', status: S.ACCEPTED, start: inH(50), payBy: inH(5) },
      { id: 'off', status: S.OFFERED, start: inH(-1), offer: { slots: [slot(-2), slot(4)] } },
      { id: 'gone', status: S.OFFERED, start: inH(9), offer: { slots: [slot(-2)] } },
      { id: 'mv', status: S.CONFIRMED, start: inH(30), change: { by: 'user', state: 'asked', replyBy: inH(9), slots: [slot(60)] } },
      { id: 'mvoff', status: S.CONFIRMED, start: inH(30), change: { by: 'user', state: 'offered', slots: [slot(60)] } },
      { id: 'mine', status: S.READY, start: inH(1), change: { by: 'therapist', state: 'offered', slots: [slot(60)] } },
      { id: 'plain', status: S.CONFIRMED, start: inH(30) },
    ]
    const l = requestLists(rows, now)
    const ids = (k) => l[k].map((a) => a.id)
    expect([ids('new'), ids('move'), ids('pay'), ids('offers')]).toEqual([['p2', 'p1'], ['mv'], ['acc'], ['off', 'mvoff', 'mine']])
    expect(toAnswer(rows, now)).toBe(3)
  })

  it('adds up the advances held for sessions still to come', () => {
    const rows = [
      { status: S.CONFIRMED, money: { held: 3000 } },
      { status: S.READY, money: { held: 2500 } },
      { status: S.COMPLETED, money: { held: 0, payout: 3000 } },
      { status: S.PENDING },
    ]
    expect(heldFor(rows)).toBe(5500)
  })

  it('writes broken sessions and waiting times the way the policy does', () => {
    expect([0.25, 0.5, 1, 1.25, 2, 0].map(fmtWeight)).toEqual(['¼', '½', '1', '1¼', '2', '0'])
    expect([brokenText(0.5), brokenText(1), brokenText(2)]).toEqual(['½ broken session', '1 broken session', '2 broken sessions'])
    expect([50 * 3600e3, 24 * 3600e3, 5.5 * 3600e3, 8 * 60e3, 10e3].map(fmtSpan)).toEqual(['2 days 2 hrs', '1 day', '5 hrs 30 min', '8 min', '1 min'])
  })

  it('says how each booking ended: the money, the score and who was absent', () => {
    const none = { status: S.NO_SHOW, money: { paid: 3000, refund: 3000, payout: 0 } }
    expect(outcome({ status: S.COMPLETED, sessionNumber: 4, money: { payout: 3000 } })).toBe('Session 4 · Rs 3,000 paid to you')
    const early = { status: S.COMPLETED, money: { payout: 3000 }, earlyEnd: { state: 'agreed', minutes: 20 } }
    expect(outcome(early)).toBe('Ended 20 min early, as the client agreed · Rs 3,000 paid to you')
    expect(outcome({ ...early, earlyEnd: { state: 'client_left', minutes: 10 } })).toBe('Ended 10 min early, after the client left · Rs 3,000 paid to you')
    expect(heldFor([{ status: S.COMPLETED, money: { held: 3000 } }])).toBe(0) // only upcoming sessions are held
    expect(
      outcome({ ...early, earlyEnd: { state: 'walked_out', minutes: 20 }, money: { refund: 1200, payout: 1800 }, broken: [{ what: 'ended_early', weight: 0.5 }] }),
    ).toBe('You left 20 min early and the client stayed · Rs 1,200 refunded, Rs 1,800 paid to you · counts as ½ broken session')
    expect(outcome({ status: S.NO_SHOW, noShowBy: 'user', money: { payout: 3000 } })).toBe("The client didn't join · you receive Rs 3,000")
    expect(outcome({ ...none, noShowBy: 'therapist', broken: [{ what: 'no_show', weight: 2 }] })).toBe(
      "You didn't join · client refunded in full · counts as 2 broken sessions",
    )
    expect(outcome({ ...none, noShowBy: 'both' })).toBe('Nobody joined · client refunded in full · no effect on your score')
    expect(outcome({ status: S.CANCELLED, closedReason: 'cancelled', cancelledBy: 'user', money: { payout: 1500 } })).toBe(
      'The client cancelled · you receive Rs 1,500',
    )
    expect(
      outcome({
        status: S.CANCELLED, closedReason: 'cancelled', cancelledBy: 'therapist', cancelReason: 'Ill',
        broken: [{ what: 'moved', weight: 0.5 }, { what: 'cancelled', weight: 1 }],
      }),
    ).toBe('You cancelled: Ill · client refunded in full · counts as 1 broken session')
    expect(outcome({ status: S.CANCELLED, closedReason: 'unpaid', cancelledBy: 'system' })).toMatch(/didn't pay in time/)
  })

  it('turns timestamps inside offers into dates', () => {
    const ts = { toDate: () => now }
    expect(withDates({ offer: { slots: [{ slotId: 'x', start: ts }] }, note: null, fee: 5 })).toEqual({
      offer: { slots: [{ slotId: 'x', start: now }] }, note: null, fee: 5,
    })
  })

  it('counts completed sessions per client and spots follow-ups', () => {
    const rows = [
      { id: 'a', userId: 'u1', status: S.COMPLETED, start: at('2026-11-01T10:00:00Z') },
      { id: 'b', userId: 'u1', status: S.COMPLETED, start: at('2026-11-08T10:00:00Z') },
      { id: 'c', userId: 'u2', status: S.CANCELLED, start: at('2026-11-02T10:00:00Z') },
      { id: 'd', userId: 'u2', status: S.PENDING, start: at('2026-12-10T10:00:00Z') },
      { id: 'e', userId: 'u1', status: S.PENDING, start: at('2026-12-10T10:00:00Z') },
    ]
    expect(sessionsByClient(rows)).toEqual({ u1: 2 })
    expect(isFollowUp(rows[4], rows)).toBe(true)
    expect(isFollowUp(rows[3], rows)).toBe(false) // a cancelled session doesn't count
  })
})

describe('formatting helpers', () => {
  it('turns Firestore timestamps, strings and dates into dates', () => {
    const d = at('2026-12-03T12:00:00Z')
    expect(toDate(d)).toBe(d)
    expect(toDate({ toDate: () => d })).toBe(d)
    expect(toDate('2026-12-03T12:00:00Z').getTime()).toBe(d.getTime())
    expect(toDate('not a date')).toBeNull()
    expect(toDate(null)).toBeNull()
  })

  it('makes initials without the Dr. title', () => {
    expect(initials('Dr. Ayesha Khan')).toBe('AK')
    expect(initials('sara')).toBe('S')
    expect(initials('')).toBe('?')
  })

  it('formats sizes and ages', () => {
    expect(fmtBytes(500)).toBe('1 KB')
    expect(fmtBytes(2.5 * 1024 * 1024)).toBe('2.5 MB')
    expect(timeAgo(new Date(Date.now() - 3 * 3600e3))).toBe('3 hours')
    expect(timeAgo(new Date(Date.now() - 30e3))).toBe('1 min')
  })

  it('gives each name a stable avatar colour', () => {
    expect(colorFor('Sara M.')).toBe(colorFor('Sara M.'))
    expect(colorFor('Sara M.')).toMatch(/^#[0-9a-f]{6}$/)
  })
})
