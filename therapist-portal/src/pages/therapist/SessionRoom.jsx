import { memo, useCallback, useEffect, useRef, useState } from 'react'
import { Link, useOutletContext, useParams } from 'react-router'
import {
  DisconnectReason,
  Room,
  RoomEvent,
  Track,
  VideoPresets,
  createLocalAudioTrack,
  createLocalVideoTrack,
} from 'livekit-client'
import { useSession } from '../../auth/session'
import { PageHeader } from '../../components/AppShell'
import Icon from '../../components/Icon'
import { Alert, Button, Loading, Modal, Tabs } from '../../components/ui'
import PageEditor from '../../components/notebook/PageEditor'
import { FollowUps, PinnedSummary } from '../../components/notebook/parts'
import { api } from '../../lib/api'
import { S, brokenText, fmtSlot, fmtSpan, fmtTime, runningTimes, useNow } from '../../lib/appointments'
import { toDate } from '../../lib/format'
import { notebookId, pageLabel, pastSessionPages, useNotebook, useTemplates } from '../../lib/notebooks'
import {
  closedMessage,
  deviceError,
  fmtCountdown,
  fmtElapsed,
  joinPhase,
  opensAt,
  qualityLabel,
  qualityTone,
  useMicLevel,
} from '../../lib/video'

// ----------------------------------------------------------------------------- media elements
function TrackView({ track, mirror, whole, label }) {
  const ref = useRef(null)
  useEffect(() => {
    const el = ref.current
    if (!track || !el) return undefined
    track.attach(el)
    return () => {
      track.detach(el)
    }
  }, [track])
  return <video ref={ref} className={`tv${mirror ? ' mir' : ''}${whole ? ' whole' : ''}`} autoPlay playsInline muted aria-label={label} />
}

function AudioView({ track }) {
  const ref = useRef(null)
  useEffect(() => {
    const el = ref.current
    if (!track || !el) return undefined
    track.attach(el)
    return () => {
      track.detach(el)
    }
  }, [track])
  return <audio ref={ref} autoPlay />
}

function Elapsed({ fromMs }) {
  const now = useNow(1000)
  if (!fromMs) return null
  return <span className="rt2" aria-label="Time in session">{fmtElapsed(now.getTime() - fromMs)}</span>
}

// ----------------------------------------------------------------------------- pre-call check
function PreCall({ canJoin, opensLabel, name, joining, error, onJoin }) {
  const [cam, setCam] = useState(true)
  const [mic, setMic] = useState(true)
  const [dev, setDev] = useState({ ready: false, video: null, audio: null, camError: '', micError: '' })
  const devRef = useRef(dev)
  const handedOver = useRef(false)

  useEffect(() => {
    let live = true
    Promise.allSettled([
      createLocalVideoTrack({ resolution: VideoPresets.h540.resolution }),
      createLocalAudioTrack({ echoCancellation: true, noiseSuppression: true, autoGainControl: true }),
    ]).then(([v, a]) => {
      const got = {
        ready: true,
        video: v.status === 'fulfilled' ? v.value : null,
        audio: a.status === 'fulfilled' ? a.value : null,
        camError: v.status === 'rejected' ? deviceError(v.reason, 'camera') : '',
        micError: a.status === 'rejected' ? deviceError(a.reason, 'microphone') : '',
      }
      if (!live) {
        got.video?.stop()
        got.audio?.stop()
        return
      }
      devRef.current = got
      setDev(got)
    })
    return () => {
      live = false
      if (!handedOver.current) {
        devRef.current.video?.stop()
        devRef.current.audio?.stop()
      }
    }
  }, [])

  const level = useMicLevel(mic ? dev.audio?.mediaStreamTrack : null)
  const camOn = cam && !!dev.video
  const micOn = mic && !!dev.audio

  async function join() {
    handedOver.current = true
    const ok = await onJoin({ video: dev.video, audio: dev.audio, cam: camOn, mic: micOn })
    if (!ok) handedOver.current = false
  }

  return (
    <div className="pre">
      <div className="rvb">
        {camOn ? (
          <TrackView track={dev.video} mirror label="Your camera preview" />
        ) : (
          <div className="rvph">
            <Icon name="camoff" size={34} />
            <span>{dev.ready ? (dev.video ? 'Camera off' : 'No camera') : 'Starting camera…'}</span>
          </div>
        )}
        <span className="rn">You</span>
      </div>
      <div className="rc">
        <button
          type="button"
          className={`rb${micOn ? '' : ' off'}`}
          aria-pressed={micOn}
          aria-label={micOn ? 'Turn microphone off' : 'Turn microphone on'}
          disabled={!dev.audio}
          onClick={() => setMic(!mic)}
        >
          <Icon name={micOn ? 'mic' : 'micoff'} size={20} />
        </button>
        <button
          type="button"
          className={`rb${camOn ? '' : ' off'}`}
          aria-pressed={camOn}
          aria-label={camOn ? 'Turn camera off' : 'Turn camera on'}
          disabled={!dev.video}
          onClick={() => setCam(!cam)}
        >
          <Icon name={camOn ? 'cam' : 'camoff'} size={20} />
        </button>
        <div className="meter" role="meter" aria-label="Microphone level" aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.round(level * 100)}>
          <Icon name="mic" size={14} />
          <span><i style={{ width: `${Math.round(level * 100)}%` }} /></span>
        </div>
      </div>
      {(dev.camError || dev.micError) && (
        <Alert tone="warn">
          {[dev.camError, dev.micError].filter(Boolean).join(' ')} You can still join; {name} will hear or see you once
          it's fixed.
        </Alert>
      )}
      <div className="card2">
        <Icon name="lock" size={18} />
        <span>
          <strong>This call is not recorded.</strong> Only the join, leave and end times are kept. Media is encrypted in
          transit.
        </span>
      </div>
      {error && <Alert tone="error">{error}</Alert>}
      {canJoin ? (
        <Button full icon="cam" busy={joining} disabled={!dev.ready} onClick={join}>
          {camOn ? 'Join session' : 'Join with camera off'}
        </Button>
      ) : (
        <p className="wp c">You can join from {opensLabel}, 10 minutes before the start.</p>
      )}
    </div>
  )
}

// ----------------------------------------------------------------------------- the call
const NO_REMOTE = { present: false, video: null, audio: null, micMuted: false, quality: null }
const IDLE = { phase: 'idle', error: '', conn: '', local: { mic: false, cam: false, video: null, quality: null }, remote: NO_REMOTE, canPlayAudio: true, left: '' }

/** One LiveKit room per join; events are folded into a small snapshot for rendering. */
function useCall(aid) {
  const roomRef = useRef(null)
  const infoRef = useRef(null)
  const reasonRef = useRef('')
  const [st, setSt] = useState({ ...IDLE, everJoined: false })

  const syncRemote = useCallback(() => {
    const room = roomRef.current
    const info = infoRef.current
    if (!room || !info) return
    const p = room.remoteParticipants.get(info.otherIdentity)
    if (!p) {
      setSt((s) => ({ ...s, remote: NO_REMOTE }))
      return
    }
    const v = p.getTrackPublication(Track.Source.Camera)
    const a = p.getTrackPublication(Track.Source.Microphone)
    setSt((s) => ({
      ...s,
      everJoined: true,
      remote: {
        present: true,
        video: v?.isSubscribed && !v.isMuted ? v.track : null,
        audio: a?.isSubscribed ? a.track : null,
        micMuted: a ? a.isMuted : true,
        quality: p.connectionQuality,
      },
    }))
  }, [])

  const syncLocal = useCallback(() => {
    const lp = roomRef.current?.localParticipant
    if (!lp) return
    const v = lp.getTrackPublication(Track.Source.Camera)
    setSt((s) => ({
      ...s,
      local: { mic: lp.isMicrophoneEnabled, cam: lp.isCameraEnabled, video: v && !v.isMuted ? v.track : null, quality: lp.connectionQuality },
    }))
  }, [])

  const join = useCallback(
    async ({ video, audio, cam, mic }) => {
      setSt((s) => ({ ...s, phase: 'joining', error: '' }))
      let info
      try {
        info = await api(`/appointments/${aid}/join`, { method: 'POST' })
      } catch (e) {
        setSt((s) => ({ ...s, phase: 'idle', error: e.message }))
        return false
      }
      infoRef.current = info
      reasonRef.current = ''
      const room = new Room({ adaptiveStream: true, dynacast: true, disconnectOnPageLeave: true })
      roomRef.current = room
      const both = () => {
        syncRemote()
        syncLocal()
      }
      room
        .on(RoomEvent.ParticipantConnected, syncRemote)
        .on(RoomEvent.ParticipantDisconnected, syncRemote)
        .on(RoomEvent.TrackSubscribed, syncRemote)
        .on(RoomEvent.TrackUnsubscribed, syncRemote)
        .on(RoomEvent.TrackMuted, both)
        .on(RoomEvent.TrackUnmuted, both)
        .on(RoomEvent.LocalTrackPublished, syncLocal)
        .on(RoomEvent.LocalTrackUnpublished, syncLocal)
        .on(RoomEvent.ConnectionQualityChanged, both)
        .on(RoomEvent.ConnectionStateChanged, (c) => setSt((s) => ({ ...s, conn: c })))
        .on(RoomEvent.AudioPlaybackStatusChanged, () => setSt((s) => ({ ...s, canPlayAudio: room.canPlaybackAudio })))
        .on(RoomEvent.Disconnected, (reason) => {
          if (roomRef.current !== room) return
          roomRef.current = null
          const why =
            reasonRef.current ||
            (reason === DisconnectReason.DUPLICATE_IDENTITY
              ? 'duplicate'
              : reason === DisconnectReason.ROOM_DELETED || reason === DisconnectReason.ROOM_CLOSED
                ? 'closed'
                : 'dropped')
          setSt((s) => ({ ...IDLE, everJoined: s.everJoined, phase: why === 'ended' ? 'ended' : 'left', left: why }))
        })
      try {
        await room.connect(info.url, info.token)
        if (video && cam) await room.localParticipant.publishTrack(video)
        if (audio && mic) await room.localParticipant.publishTrack(audio)
        if (video && !cam) video.stop()
        if (audio && !mic) audio.stop()
        setSt((s) => ({ ...s, phase: 'call', conn: room.state, canPlayAudio: room.canPlaybackAudio }))
        syncLocal()
        syncRemote()
        return true
      } catch (e) {
        roomRef.current = null
        room.disconnect(false)
        setSt((s) => ({ ...s, phase: 'idle', error: `Couldn't connect the call (${e.message}). Try again.` }))
        return false
      }
    },
    [aid, syncLocal, syncRemote],
  )

  const toggle = useCallback(
    async (kind) => {
      const lp = roomRef.current?.localParticipant
      if (!lp) return
      try {
        if (kind === 'mic') await lp.setMicrophoneEnabled(!lp.isMicrophoneEnabled)
        else await lp.setCameraEnabled(!lp.isCameraEnabled, { resolution: VideoPresets.h540.resolution })
      } catch (e) {
        setSt((s) => ({ ...s, error: deviceError(e, kind === 'mic' ? 'microphone' : 'camera') }))
      }
      syncLocal()
    },
    [syncLocal],
  )

  const leave = useCallback(async (reason = 'left') => {
    reasonRef.current = reason
    const room = roomRef.current
    if (room) await room.disconnect()
    else setSt((s) => ({ ...IDLE, everJoined: s.everJoined, phase: reason === 'ended' ? 'ended' : 'left', left: reason }))
  }, [])

  const reset = useCallback(() => setSt((s) => ({ ...IDLE, everJoined: s.everJoined })), [])
  // Set just before asking the API to end the session, so the room closing is read as "ended".
  const markEnding = useCallback((on) => {
    reasonRef.current = on ? 'ended' : ''
  }, [])
  const startAudio = useCallback(() => roomRef.current?.startAudio(), [])

  useEffect(
    () => () => {
      const r = roomRef.current
      roomRef.current = null
      r?.disconnect()
    },
    [],
  )

  return { ...st, join, toggle, leave, reset, startAudio, markEnding }
}

// api/app/booking_rules.py and appointments.DEFAULT_CONFIG
const EARLY_END = 5 * 60e3 // ending this close to the planned end is normal
const AUTO_END = 15 * 60e3 // AUTO_END_AFTER: nobody pressed End
const GRACE = 15 * 60e3 // graceMin: the no-show period, when nobody can end the session
const CLIENT_GONE = 5 * 60e3 // the client counts as gone after this long out of the call
const ASK_AGAIN = 2 * 60e3 // after a no, or no answer, asking again waits this long

/** Once the planned time is up: when the session will close by itself (after the booked end). */
function AutoEndNotice({ endMs, now }) {
  const at = endMs + AUTO_END
  const left = at - now.getTime()
  return (
    <Alert tone="warn" icon="clock">
      <strong>Session time reached.</strong>{' '}
      {left > 60e3
        ? `The session will end automatically in ${fmtSpan(left)}, at ${fmtTime(new Date(at))}.`
        : 'The session will end automatically in less than a minute.'}{' '}
      You can end it yourself before then.
    </Alert>
  )
}

const secs = (ms) => `${Math.max(0, Math.ceil(ms / 1000))} s`

/**
 * Ending the session. In its last 5 minutes it just ends. Earlier, a client in the call is
 * asked first (they must say yes); a client who has been gone 5 minutes isn't. The API
 * decides; this only explains (api/app/booking.py end_check).
 */
function EndModal({ name, startMs, endMs, clientHere, clientLeftMs, askState, askUntilMs, askAnsweredMs, anytime, onEnd, onClose }) {
  const now = useNow(1000).getTime()
  const first = name.split(' ')[0]
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const early = !anytime && endMs - now > EARLY_END
  const waiting = askState === 'asked' && now <= askUntilMs
  const said = askState === 'declined' ? 'no' : askState === 'asked' && now > askUntilMs ? 'none' : ''
  const againAt = said ? (said === 'no' ? askAnsweredMs : askUntilMs) + ASK_AGAIN : 0
  const goneAt = clientHere ? null : clientLeftMs || now
  const canEndGone = goneAt != null && now - goneAt >= CLIENT_GONE
  async function go() {
    setBusy(true)
    setError('')
    try {
      await onEnd()
    } catch (e) {
      setError(e.message)
    }
    setBusy(false)
  }

  let body
  let action = null
  if (!early) {
    body = (
      <p className="wp">
        The call closes for both of you and {name} can't rejoin. The session is marked completed. Your notebook stays
        open so you can finish your notes.
      </p>
    )
    action = <Button variant="danger" busy={busy} onClick={go}>End session</Button>
  } else if (now < startMs + GRACE) {
    body = (
      <Alert tone="info" icon="clock">
        Sessions can't be ended in the first 15 minutes. You can end this one from {fmtTime(new Date(startMs + GRACE))}.
      </Alert>
    )
  } else if (clientHere) {
    if (waiting) {
      body = (
        <div className="askw" role="status">
          <span className="spin" aria-hidden="true" />
          <div>
            <strong>Waiting for {first}'s answer…</strong>
            <small>
              {first} is asked in the call if it's okay to end now. {secs(askUntilMs - now)} left to answer.
            </small>
          </div>
        </div>
      )
    } else if (said && now < againAt) {
      body = (
        <Alert tone="warn">
          <strong>{said === 'no' ? `${first} would like to continue.` : `${first} didn't answer, so the session goes on.`}</strong>{' '}
          You can ask again at {fmtTime(new Date(againAt))}, or let the session run to its planned end.
        </Alert>
      )
      action = <Button disabled>Ask {first}</Button>
    } else {
      body = (
        <>
          <p className="wp">
            There are still <b>{fmtSpan(endMs - now)}</b> left. {first} will be asked in the call if it's okay to end now.
          </p>
          <ul className="wp sm askl">
            <li>If they say yes, the session ends and you're paid in full.</li>
            <li>If they say no, or don't answer within a minute, the session goes on.</li>
          </ul>
        </>
      )
      action = <Button busy={busy} onClick={go}>{said ? `Ask ${first} again` : `Ask ${first}`}</Button>
    }
  } else if (canEndGone) {
    body = (
      <p className="wp">
        {first} left the call {fmtSpan(now - goneAt)} ago. You can end the session now, and you're paid in full.
      </p>
    )
    action = <Button variant="danger" busy={busy} onClick={go}>End session</Button>
  } else {
    body = (
      <Alert tone="info" icon="clock">
        {first} isn't in the call. If they don't come back, you can end the session from{' '}
        {fmtTime(new Date(goneAt + CLIENT_GONE))}.
      </Alert>
    )
  }
  return (
    <Modal title="End the session?" onClose={onClose}>
      {body}
      {error && <Alert tone="error">{error}</Alert>}
      <div className="rowb end">
        <Button variant="ghost" onClick={onClose}>{action ? 'Back' : 'Close'}</Button>
        {action}
      </div>
    </Modal>
  )
}

/** Leaving the call early while the client is there: it would count as walking out. */
function LeaveModal({ name, startMs, endMs, onLeave, onClose }) {
  const now = useNow(5000).getTime()
  const first = name.split(' ')[0]
  const missed = endMs - now
  return (
    <Modal title="Leave the call?" onClose={onClose}>
      <p className="wp">
        The session is still running and {first} is in the call. You can rejoin, but if you don't come back before{' '}
        {fmtTime(new Date(endMs))} and {first} stays, it counts as walking out: {first} gets back the fee for the{' '}
        {fmtSpan(missed)} missed, and it counts as {brokenText(missed * 2 > endMs - startMs ? 1 : 0.5)} on your score.
      </p>
      <p className="wp sm">To finish early without that, use End session: {first} is asked if it's okay.</p>
      <div className="rowb end">
        <Button variant="ghost" onClick={onClose}>Stay in the call</Button>
        <Button variant="danger" onClick={onLeave}>Leave anyway</Button>
      </div>
    </Modal>
  )
}

const LEFT_TEXT = {
  left: 'You left the call. The session is still open, so you can rejoin until you end it.',
  dropped: 'The connection dropped and the call could not reconnect.',
  duplicate: 'You joined this session from another window or device, so this window left the call.',
  closed: 'The video room was closed.',
}

/**
 * Video side of the room. Gets only plain values so typing in the notebook,
 * or unrelated appointment updates, never redraw the video.
 */
const VideoStage = memo(function VideoStage({
  aid,
  status,
  startMs,
  endMs,
  startedAtMs,
  togetherMs,
  name,
  noShowBy,
  endedBy,
  earlyState,
  earlyMin,
  clientHere,
  clientLeftMs,
  askState,
  askUntilMs,
  askAnsweredMs,
  anytime, // a demo booking (joinAnytime): joined and ended whenever they like
}) {
  const now = useNow(15000)
  const call = useCall(aid)
  const [ending, setEnding] = useState(false)
  const [leaving, setLeaving] = useState(false)
  const a = { id: aid, status, start: new Date(startMs), end: new Date(endMs), noShowBy, joinAnytime: anytime }
  const phase = joinPhase(a, now)
  // Ending follows when the session really started; joining and the automatic end keep the booked time.
  const { runStartMs, runEndMs } = runningTimes(startMs, endMs, togetherMs)
  const inCall = call.phase === 'call'

  // Attendance comes from LiveKit via the API (never from this page). Polling keeps the
  // status right even without webhooks; it runs every 15 s and soon after someone arrives or leaves.
  useEffect(() => {
    if (!inCall) return undefined
    const poll = () => api(`/appointments/${aid}/presence`, { method: 'POST' }).catch(() => {})
    const t = setInterval(poll, 15000)
    const first = setTimeout(poll, 2500)
    return () => {
      clearInterval(t)
      clearTimeout(first)
    }
  }, [inCall, aid, call.remote.present])

  async function endSession() {
    call.markEnding(true)
    let r
    try {
      r = await api(`/appointments/${aid}/end`, { method: 'POST' })
    } catch (e) {
      call.markEnding(false)
      throw e
    }
    if (r.status === 'asked') return call.markEnding(false) // the client answers in the app
    setEnding(false)
    await call.leave('ended')
  }

  // The client said yes: the session is completed and the room closed. Leave with it.
  const { leave, markEnding } = call
  useEffect(() => {
    if (status !== S.COMPLETED || !inCall) return
    markEnding(true)
    leave('ended') // the ended screen replaces the call, and any open dialog with it
  }, [status, inCall, leave, markEnding])

  const endProps = { name, startMs: runStartMs, endMs: runEndMs, clientLeftMs, askState, askUntilMs, askAnsweredMs, anytime, onEnd: endSession, onClose: () => setEnding(false) }
  const earlyNote =
    earlyState === 'agreed'
      ? `${name} agreed to end ${earlyMin} min early, so you're paid in full.`
      : earlyState === 'client_left'
        ? `It ended ${earlyMin} min early, after ${name} had left the call. You're paid in full.`
        : ''

  if (call.phase === 'ended' || (status === S.COMPLETED && call.left === 'ended')) {
    return (
      <div className="rv">
        <div className="rdone">
          <Icon name="check" size={36} />
          <h3>Session ended</h3>
          <p className="wp">
            The call is closed and the session is marked completed. Your notes stay open on the right: finalize this
            session's page once they're complete.
          </p>
          {earlyNote && <p className="wp sm">{earlyNote}</p>}
          <Link to="/appointments?tab=upcoming" className="btn sec">Back to appointments</Link>
        </div>
      </div>
    )
  }
  if (!inCall && call.phase !== 'joining' && (phase === 'closed' || phase === 'pending')) {
    return (
      <div className="rv">
        <div className="rdone">
          <Icon name={status === S.COMPLETED ? 'check' : 'cal'} size={36} />
          <h3>{closedMessage(a)}</h3>
          {status === S.COMPLETED && endedBy === 'system' && earlyState === 'walked_out' && (
            <p className="wp">
              You left {earlyMin} min early and {name} stayed, so they got the missed time refunded.
            </p>
          )}
          {status === S.COMPLETED && endedBy === 'system' && earlyState !== 'walked_out' && (
            <p className="wp">Nobody ended it, so it ended automatically 15 minutes after the booked end.</p>
          )}
          {status === S.COMPLETED && earlyNote && <p className="wp">{earlyNote}</p>}
          <p className="wp">Your notes for this session stay available on the right.</p>
          <Link to="/appointments" className="btn sec">Back to appointments</Link>
        </div>
      </div>
    )
  }

  if (!inCall) {
    const left = call.phase === 'left'
    return (
      <div className="rv">
        {left && (
          <Alert tone={call.left === 'dropped' ? 'warn' : 'info'}>
            {LEFT_TEXT[call.left] || LEFT_TEXT.left}{' '}
            {status === S.IN_PROGRESS && (
              <button className="lnk" onClick={() => setEnding(true)}>End the session</button>
            )}
          </Alert>
        )}
        {left && !anytime && status === S.IN_PROGRESS && clientHere && runEndMs - now.getTime() > EARLY_END && (
          <Alert tone="warn">
            {name} is still in the call. Rejoin before {fmtTime(new Date(runEndMs))}: if you don't and they stay, it counts as
            walking out and they get the missed time refunded.
          </Alert>
        )}
        {status === S.IN_PROGRESS && !anytime && now.getTime() >= runEndMs && <AutoEndNotice endMs={endMs} now={now} />}
        {phase === 'early' && (
          <Alert tone="info">
            The room opens {fmtCountdown(opensAt(a).getTime() - now.getTime())}. Check your camera and microphone in the
            meantime.
          </Alert>
        )}
        <PreCall
          key={left ? `again-${call.left}` : 'first'}
          canJoin={phase === 'open'}
          opensLabel={fmtTime(opensAt(a))}
          name={name}
          joining={call.phase === 'joining'}
          error={call.error}
          onJoin={call.join}
        />
        {ending && <EndModal {...endProps} clientHere={clientHere} />}
      </div>
    )
  }

  const r = call.remote
  const reconnecting = call.conn === 'reconnecting' || call.conn === 'signalReconnecting'
  const timeUp = !anytime && now.getTime() >= runEndMs
  const opensEnd = runStartMs + GRACE
  const tooSoon = !anytime && now.getTime() < opensEnd && runEndMs - now.getTime() > EARLY_END
  const leaveEarly = !anytime && status === S.IN_PROGRESS && r.present && runEndMs - now.getTime() > EARLY_END
  return (
    <div className="rv">
      <div className="rvb">
        {r.video ? (
          <TrackView track={r.video} whole label={`${name}'s video`} />
        ) : (
          <div className="rvph">
            <Icon name={r.present ? 'camoff' : 'user'} size={40} />
            {r.present ? <span>{name}'s camera is off</span> : null}
          </div>
        )}
        {r.audio && <AudioView track={r.audio} />}
        {!r.present && (
          <div className="rov" role="status">
            {call.everJoined ? (
              <>
                <strong>{name} left the call</strong>
                <span>They can rejoin until you end the session.</span>
              </>
            ) : (
              <>
                <span className="spin" aria-hidden="true" />
                <strong>Waiting for {name}…</strong>
                <span>They'll appear here as soon as they join.</span>
              </>
            )}
          </div>
        )}
        {r.present && r.quality === 'lost' && (
          <div className="rov" role="status">
            <span className="spin" aria-hidden="true" />
            <strong>{name} is reconnecting…</strong>
          </div>
        )}
        {reconnecting && (
          <div className="rov dark" role="status">
            <span className="spin" aria-hidden="true" />
            <strong>Reconnecting…</strong>
            <span>Your connection dropped. Hold on, the call reconnects by itself.</span>
          </div>
        )}
        <span className="rn">
          {name}
          {r.present && r.micMuted && <Icon name="micoff" size={14} />}
        </span>
        <Elapsed fromMs={startedAtMs} />
        <span className="cq" role="status">
          <Icon name="wave" size={14} />
          Connection: you <b className={qualityTone(call.local.quality)}>{qualityLabel(call.local.quality)}</b>
          {r.present && (
            <>
              {' '}
              · {name.split(' ')[0]} <b className={qualityTone(r.quality)}>{qualityLabel(r.quality)}</b>
            </>
          )}
        </span>
        <div className="rpip">
          {call.local.video ? <TrackView track={call.local.video} mirror label="Your video" /> : <Icon name="user" size={28} />}
        </div>
      </div>
      <div className="rc">
        <button
          type="button"
          className={`rb dk${call.local.mic ? '' : ' off'}`}
          aria-pressed={call.local.mic}
          aria-label={call.local.mic ? 'Mute microphone' : 'Unmute microphone'}
          title={call.local.mic ? 'Mute' : 'Unmute'}
          onClick={() => call.toggle('mic')}
        >
          <Icon name={call.local.mic ? 'mic' : 'micoff'} size={20} />
        </button>
        <button
          type="button"
          className={`rb dk${call.local.cam ? '' : ' off'}`}
          aria-pressed={call.local.cam}
          aria-label={call.local.cam ? 'Turn camera off' : 'Turn camera on'}
          title={call.local.cam ? 'Camera off' : 'Camera on'}
          onClick={() => call.toggle('cam')}
        >
          <Icon name={call.local.cam ? 'cam' : 'camoff'} size={20} />
        </button>
        <Button variant="ghost" onClick={() => (leaveEarly ? setLeaving(true) : call.leave('left'))}>Leave</Button>
        <button type="button" className="endall" disabled={tooSoon} onClick={() => setEnding(true)}>
          <Icon name="x" size={18} />
          End session
        </button>
      </div>
      <small className="rhelp">
        {tooSoon
          ? `You can end the session from ${fmtTime(new Date(opensEnd))}. Sessions can't be ended in the first 15 minutes.`
          : `Only you can end the session. ${name} can leave and rejoin.`}
      </small>
      {!call.canPlayAudio && (
        <Alert tone="warn">
          Your browser paused the sound.{' '}
          <button className="lnk" onClick={call.startAudio}>
            <Icon name="sound" size={14} />
            Turn on sound
          </button>
        </Alert>
      )}
      {call.local.quality === 'poor' && call.local.cam && (
        <Alert tone="warn">
          Your connection is weak. Turning your camera off keeps the audio smooth.{' '}
          <button className="lnk" onClick={() => call.toggle('cam')}>Switch to audio only</button>
        </Alert>
      )}
      {call.error && <Alert tone="error">{call.error}</Alert>}
      {timeUp && status === S.IN_PROGRESS && <AutoEndNotice endMs={endMs} now={now} />}
      {ending && <EndModal {...endProps} clientHere={r.present} />}
      {leaving && (
        <LeaveModal
          name={name}
          startMs={runStartMs}
          endMs={runEndMs}
          onClose={() => setLeaving(false)}
          onLeave={() => {
            setLeaving(false)
            call.leave('left')
          }}
        />
      )}
    </div>
  )
})

// ----------------------------------------------------------------------------- notebook side
function PastSessions({ nid, pages }) {
  const [open, setOpen] = useState(null)
  if (!pages.length) return <p className="wp sm">No earlier sessions with this client.</p>
  return (
    <div className="past">
      {pages.map((p) => {
        const l = pageLabel(p)
        const isOpen = open === p.id
        return (
          <div key={p.id} className={`pst${isOpen ? ' on' : ''}`}>
            <button className="psth" aria-expanded={isOpen} onClick={() => setOpen(isOpen ? null : p.id)}>
              <div className="f1">
                <strong>{p.title || l.title}</strong>
                <small>{l.sub}</small>
              </div>
              <Icon name="down" size={16} />
            </button>
            {isOpen && <PageEditor nid={nid} pid={p.id} templates={[]} readOnly compact />}
          </div>
        )
      })}
    </div>
  )
}

const RoomNotebook = memo(function RoomNotebook({ nid, aid }) {
  const s = useSession()
  const tpls = useTemplates(s.user?.uid)
  const { nb, error, reload } = useNotebook(nid)
  const [tab, setTab] = useState('session')
  const now = useNow(60000)
  if (!nb) return <div className="rn2">{error ? <Alert tone="error">{error}</Alert> : <Loading label="Opening notes…" />}</div>
  const hasPage = nb.pages.some((p) => p.id === aid)
  const open = nb.followUps.filter((f) => !f.done)
  const past = pastSessionPages(nb.pages, aid)
  return (
    <div className="rn2">
      <div className="rn2h">
        <Tabs
          value={tab}
          onChange={setTab}
          tabs={[
            { value: 'session', label: 'This session' },
            { value: 'summary', label: 'Summary', count: open.length || null },
            { value: 'past', label: 'Past sessions' },
          ]}
        />
        <Link to={`/notebooks/${nid}${hasPage ? `?page=${aid}` : ''}`} className="lnk sm" title="Open the full notebook">
          <Icon name="book" size={15} />
          Notebook
        </Link>
      </div>
      <div className="rn2b" hidden={tab !== 'session'}>
        {hasPage ? (
          <PageEditor nid={nid} pid={aid} templates={tpls.rows} defaultId={tpls.defaultId} nb={nb} onChanged={reload} compact now={now} />
        ) : (
          <Alert tone="info">There's no notebook page for this session.</Alert>
        )}
      </div>
      <div className="rn2b" hidden={tab !== 'summary'}>
        <h4 className="sech">Pinned summary</h4>
        <PinnedSummary key={nid} nid={nid} text={nb.pinnedSummary} compact />
        <h4 className="sech">Open follow-ups</h4>
        <FollowUps
          nid={nid}
          pageId={hasPage ? aid : null}
          items={open}
          onChanged={reload}
          canAdd={false}
          empty="No open follow-ups."
        />
      </div>
      <div className="rn2b" hidden={tab !== 'past'}>
        <PastSessions nid={nid} pages={past} />
      </div>
    </div>
  )
})

// ----------------------------------------------------------------------------- page
export default function SessionRoom() {
  const { aid } = useParams()
  const { appts } = useOutletContext()
  if (!appts.rows) return <Loading label="Opening the session room…" />
  const a = appts.rows.find((x) => x.id === aid)
  if (!a)
    return (
      <>
        <PageHeader title="Session room" crumb={<Link to="/appointments">Appointments</Link>} />
        <div className="wc">
          <Alert tone="error">This appointment doesn't exist, or it isn't one of yours.</Alert>
        </div>
      </>
    )
  const started = toDate(a.startedAt)
  const crumb = `${a.sessionNumber ? `Session ${a.sessionNumber} · ` : ''}${
    started ? `started ${fmtTime(started)}` : fmtSlot(a.start)
  }`
  return (
    <>
      <PageHeader
        title={`Session with ${a.userDisplayName}`}
        crumb={crumb}
      />
      <div className="wc roomw">
        <div className="room">
          <VideoStage
            aid={a.id}
            status={a.status}
            startMs={a.start.getTime()}
            endMs={a.end.getTime()}
            startedAtMs={started ? started.getTime() : null}
            togetherMs={toDate(a.togetherAt)?.getTime() ?? null}
            name={a.userDisplayName || 'Your client'}
            noShowBy={a.noShowBy}
            endedBy={a.endedBy}
            earlyState={a.earlyEnd?.state}
            earlyMin={a.earlyEnd?.minutes}
            clientHere={!!a.presence?.user}
            clientLeftMs={toDate(a.userLeftAt)?.getTime() ?? null}
            askState={a.endRequest?.state}
            askUntilMs={toDate(a.endRequest?.until)?.getTime() ?? null}
            askAnsweredMs={toDate(a.endRequest?.answeredAt)?.getTime() ?? null}
            anytime={!!a.joinAnytime}
          />
          <RoomNotebook nid={notebookId(a.therapistId, a.userId)} aid={a.id} />
        </div>
      </div>
    </>
  )
}
