import { describe, expect, it } from 'vitest'
import {
  S,
  canNoShow,
  dayKey,
  fmtSlot,
  fmtTime,
  isFollowUp,
  lastMonths,
  monthKey,
  needsClosing,
  sessionsByClient,
  weekStart,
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
  const now = at('2026-12-03T12:20:00Z')
  const inPerson = (start, status = S.CONFIRMED) => ({ id: 'x', mode: 'in_person', status, start: at(start) })

  it('asks to close in-person sessions once they start, and allows no-show after the grace period', () => {
    expect(needsClosing(inPerson('2026-12-03T12:10:00Z'), now)).toBe(true)
    expect(needsClosing(inPerson('2026-12-03T12:30:00Z'), now)).toBe(false)
    expect(needsClosing({ ...inPerson('2026-12-03T12:10:00Z'), mode: 'online' }, now)).toBe(false)
    expect(canNoShow(inPerson('2026-12-03T12:10:00Z'), now)).toBe(false) // 10 min in
    expect(canNoShow(inPerson('2026-12-03T12:05:00Z'), now)).toBe(true) // 15 min in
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
