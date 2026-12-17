import { useEffect, useState } from 'react'
import { S } from './appointments'

export const JOIN_WINDOW_MIN = 10 // config/app joinWindowMin; the API enforces the real value

/** What the session room can offer for appointment `a` at `now`. */
export function joinPhase(a, now) {
  if (!a) return 'missing'
  if ([S.PENDING, S.OFFERED, S.ACCEPTED].includes(a.status)) return 'pending'
  if ([S.COMPLETED, S.NO_SHOW, S.CANCELLED, S.REJECTED].includes(a.status)) return 'closed'
  if (a.status === S.IN_PROGRESS || a.status === S.READY || a.joinAnytime) return 'open'
  return now.getTime() >= opensAt(a).getTime() ? 'open' : 'early'
}

export const opensAt = (a) => new Date(a.start.getTime() - JOIN_WINDOW_MIN * 60000)

export function closedMessage(a) {
  switch (a.status) {
    case S.COMPLETED:
      return 'This session has ended.'
    case S.NO_SHOW:
      return {
        user: "Your client didn't join this session.",
        therapist: "You didn't join this session.",
        both: 'Nobody joined this session.',
      }[a.noShowBy] || 'This session was recorded as a no-show.'
    case S.CANCELLED:
      return 'This appointment was cancelled.'
    case S.REJECTED:
      return 'This request was declined.'
    case S.PENDING:
      return "This request isn't accepted yet. Answer it from Appointments first."
    case S.OFFERED:
      return "Your client hasn't picked one of your times yet."
    case S.ACCEPTED:
      return "Your client hasn't paid yet. The session is booked once they do."
    default:
      return "This session can't be joined."
  }
}

const QUALITY = { excellent: 'good', good: 'good', poor: 'weak', lost: 'lost' }
export const qualityLabel = (q) => QUALITY[q] || 'checking'
export const qualityTone = (q) => (q === 'poor' ? 'warn' : q === 'lost' ? 'bad' : QUALITY[q] ? 'ok' : '')

export function fmtElapsed(ms) {
  const s = Math.max(0, Math.floor(ms / 1000))
  const h = Math.floor(s / 3600)
  const m = Math.floor((s % 3600) / 60)
  const sec = String(s % 60).padStart(2, '0')
  return h ? `${h}:${String(m).padStart(2, '0')}:${sec}` : `${String(m).padStart(2, '0')}:${sec}`
}

/** "in 2 h 5 min", "in 12 min", "in under a minute". */
export function fmtCountdown(ms) {
  if (ms < 60000) return 'in under a minute'
  const mins = Math.ceil(ms / 60000)
  const h = Math.floor(mins / 60)
  const m = mins % 60
  if (!h) return `in ${m} min`
  return m ? `in ${h} h ${m} min` : `in ${h} h`
}

/** Plain words for getUserMedia failures. */
export function deviceError(e, kind) {
  const n = e?.name || ''
  if (n === 'NotAllowedError' || n === 'SecurityError' || n === 'PermissionDeniedError')
    return `Your browser blocked the ${kind}. Allow it from the address bar, then reload this page.`
  if (n === 'NotFoundError' || n === 'OverconstrainedError' || n === 'DevicesNotFoundError') return `No ${kind} was found.`
  if (n === 'NotReadableError' || n === 'TrackStartError') return `The ${kind} is being used by another app.`
  return `Couldn't start the ${kind}.`
}

/** Microphone level 0..1 for the pre-call meter. */
export function useMicLevel(mediaStreamTrack) {
  const [level, setLevel] = useState(0)
  useEffect(() => {
    const Ctx = typeof window !== 'undefined' && (window.AudioContext || window.webkitAudioContext)
    if (!mediaStreamTrack || !Ctx) return undefined
    const ctx = new Ctx()
    const src = ctx.createMediaStreamSource(new MediaStream([mediaStreamTrack]))
    const an = ctx.createAnalyser()
    an.fftSize = 512
    src.connect(an)
    const buf = new Uint8Array(an.fftSize)
    let raf = 0
    let last = 0
    const tick = (t) => {
      raf = requestAnimationFrame(tick)
      if (t - last < 70) return
      last = t
      an.getByteTimeDomainData(buf)
      let sum = 0
      for (const v of buf) {
        const x = (v - 128) / 128
        sum += x * x
      }
      setLevel(Math.min(1, Math.sqrt(sum / buf.length) * 5))
    }
    raf = requestAnimationFrame(tick)
    return () => {
      cancelAnimationFrame(raf)
      src.disconnect()
      ctx.close()
    }
  }, [mediaStreamTrack])
  return mediaStreamTrack ? level : 0
}
