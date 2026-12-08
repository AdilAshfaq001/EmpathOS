import { describe, expect, it } from 'vitest'
import { closedMessage, deviceError, fmtCountdown, fmtElapsed, joinPhase, opensAt, qualityLabel, qualityTone } from './video'

const at = (iso) => new Date(iso)
const appt = (over = {}) => ({
  status: 'Confirmed',
  start: at('2026-12-03T12:00:00Z'),
  end: at('2026-12-03T12:50:00Z'),
  ...over,
})

describe('when the room can be joined (section 3.15)', () => {
  it('opens 10 minutes before the start, not earlier', () => {
    expect(joinPhase(appt(), at('2026-12-03T11:49:59Z'))).toBe('early')
    expect(joinPhase(appt(), at('2026-12-03T11:50:00Z'))).toBe('open')
    expect(opensAt(appt()).toISOString()).toBe('2026-12-03T11:50:00.000Z')
  })

  it('stays open while Ready or In progress, even past the scheduled end', () => {
    expect(joinPhase(appt({ status: 'Ready' }), at('2026-12-03T11:30:00Z'))).toBe('open')
    expect(joinPhase(appt({ status: 'In progress' }), at('2026-12-03T15:00:00Z'))).toBe('open')
  })

  it('is closed for finished, cancelled and unanswered appointments', () => {
    for (const status of ['Completed', 'No-show', 'Cancelled', 'Rejected'])
      expect(joinPhase(appt({ status }), at('2026-12-03T12:00:00Z'))).toBe('closed')
    for (const status of ['Pending', 'Offered', 'Accepted'])
      expect(joinPhase(appt({ status }), at('2026-12-03T12:00:00Z'))).toBe('pending')
    expect(joinPhase(null, at('2026-12-03T12:00:00Z'))).toBe('missing')
  })

  it('explains why a session is closed', () => {
    expect(closedMessage(appt({ status: 'Completed' }))).toBe('This session has ended.')
    expect(closedMessage(appt({ status: 'No-show', noShowBy: 'user' }))).toMatch(/client didn't join/)
    expect(closedMessage(appt({ status: 'No-show', noShowBy: 'both' }))).toBe('Nobody joined this session.')
    expect(closedMessage(appt({ status: 'No-show', noShowBy: 'therapist' }))).toBe("You didn't join this session.")
    expect(closedMessage(appt({ status: 'Cancelled' }))).toMatch(/cancelled/)
    expect(closedMessage(appt({ status: 'Pending' }))).toMatch(/Answer it/)
    expect(closedMessage(appt({ status: 'Accepted' }))).toMatch(/hasn't paid/)
  })
})

describe('call display helpers', () => {
  it('formats elapsed time like a call timer', () => {
    expect(fmtElapsed(0)).toBe('00:00')
    expect(fmtElapsed(65_000)).toBe('01:05')
    expect(fmtElapsed(3_725_000)).toBe('1:02:05')
    expect(fmtElapsed(-5000)).toBe('00:00')
  })

  it('formats the countdown to the join window', () => {
    expect(fmtCountdown(30_000)).toBe('in under a minute')
    expect(fmtCountdown(60_000)).toBe('in 1 min')
    expect(fmtCountdown(61_000)).toBe('in 2 min')
    expect(fmtCountdown(120 * 60_000)).toBe('in 2 h')
    expect(fmtCountdown(125 * 60_000)).toBe('in 2 h 5 min')
  })

  it('maps LiveKit connection quality to words and tones', () => {
    expect(qualityLabel('excellent')).toBe('good')
    expect(qualityLabel('good')).toBe('good')
    expect(qualityLabel('poor')).toBe('weak')
    expect(qualityLabel('lost')).toBe('lost')
    expect(qualityLabel(undefined)).toBe('checking')
    expect([qualityTone('good'), qualityTone('poor'), qualityTone('lost'), qualityTone('unknown')]).toEqual(['ok', 'warn', 'bad', ''])
  })

  it('explains camera and microphone failures in plain words', () => {
    expect(deviceError({ name: 'NotAllowedError' }, 'camera')).toMatch(/blocked the camera/)
    expect(deviceError({ name: 'NotFoundError' }, 'microphone')).toBe('No microphone was found.')
    expect(deviceError({ name: 'NotReadableError' }, 'camera')).toMatch(/another app/)
    expect(deviceError(new Error('weird'), 'camera')).toBe("Couldn't start the camera.")
  })
})
