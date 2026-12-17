import { act, render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { MemoryRouter, Outlet, Route, Routes } from 'react-router'
import { describe, expect, it, vi } from 'vitest'
import { api } from '../../lib/api'
import { httpError, routeApi } from '../../test/fakeApi'
import SessionRoom from './SessionRoom'

vi.mock('../../lib/api', () => ({ api: vi.fn() }))
vi.mock('../../auth/session', () => ({ useSession: () => ({ user: { uid: 't1' } }) }))

// A stand-in for livekit-client: no WebRTC in jsdom, so the room is driven by hand.
const lk = vi.hoisted(() => ({ rooms: [], camError: null }))
vi.mock('livekit-client', () => {
  class FakeTrack {
    constructor(kind) {
      this.kind = kind
      this.stopped = false
      this.mediaStreamTrack = { kind }
    }
    attach(el) {
      return el
    }
    detach() {}
    stop() {
      this.stopped = true
    }
  }
  class FakeRoom {
    constructor(opts) {
      this.opts = opts
      this.handlers = {}
      this.remoteParticipants = new Map()
      this.state = 'disconnected'
      this.canPlaybackAudio = true
      const pubs = {}
      this.localParticipant = {
        pubs,
        connectionQuality: 'excellent',
        isMicrophoneEnabled: false,
        isCameraEnabled: false,
        publishTrack: vi.fn(async (t) => {
          pubs[t.kind === 'video' ? 'camera' : 'microphone'] = { track: t, isMuted: false }
          if (t.kind === 'video') this.localParticipant.isCameraEnabled = true
          else this.localParticipant.isMicrophoneEnabled = true
        }),
        getTrackPublication: (source) => pubs[source],
        setMicrophoneEnabled: vi.fn(async (on) => {
          this.localParticipant.isMicrophoneEnabled = on
        }),
        setCameraEnabled: vi.fn(async (on) => {
          this.localParticipant.isCameraEnabled = on
          if (!on) delete pubs.camera
        }),
      }
      lk.rooms.push(this)
    }
    on(ev, fn) {
      ;(this.handlers[ev] ||= []).push(fn)
      return this
    }
    emit(ev, ...args) {
      for (const fn of this.handlers[ev] || []) fn(...args)
    }
    async connect(url, token) {
      this.url = url
      this.token = token
      this.state = 'connected'
    }
    async disconnect() {
      this.state = 'disconnected'
      this.emit('disconnected', 1)
    }
    startAudio() {}
  }
  return {
    Room: FakeRoom,
    RoomEvent: {
      ParticipantConnected: 'participantConnected',
      ParticipantDisconnected: 'participantDisconnected',
      TrackSubscribed: 'trackSubscribed',
      TrackUnsubscribed: 'trackUnsubscribed',
      TrackMuted: 'trackMuted',
      TrackUnmuted: 'trackUnmuted',
      LocalTrackPublished: 'localTrackPublished',
      LocalTrackUnpublished: 'localTrackUnpublished',
      ConnectionQualityChanged: 'connectionQualityChanged',
      ConnectionStateChanged: 'connectionStateChanged',
      AudioPlaybackStatusChanged: 'audioPlaybackChanged',
      Disconnected: 'disconnected',
    },
    Track: { Source: { Camera: 'camera', Microphone: 'microphone' } },
    DisconnectReason: { CLIENT_INITIATED: 1, DUPLICATE_IDENTITY: 2, ROOM_DELETED: 5, ROOM_CLOSED: 10 },
    VideoPresets: { h540: { resolution: { width: 960, height: 540 } } },
    createLocalVideoTrack: vi.fn(async () => {
      if (lk.camError) throw lk.camError
      return new FakeTrack('video')
    }),
    createLocalAudioTrack: vi.fn(async () => new FakeTrack('audio')),
  }
})

const min = 60000
function appt(over = {}) {
  const now = Date.now()
  return {
    id: 'a1',
    therapistId: 't1',
    userId: 'u1',
    userDisplayName: 'Sara M.',
    status: 'Ready',
    sessionNumber: 2,
    start: new Date(now - min),
    end: new Date(now + 49 * min),
    ...over,
  }
}

function serve({ join, end } = {}) {
  return routeApi(api, [
    [
      'POST /appointments/:aid/join',
      join ||
        (() => ({ url: 'wss://lk.test', token: 'tok-1', room: 'appt-a1', identity: 'therapist-t1', side: 'therapist', otherIdentity: 'user-u1', otherName: 'Sara M.', status: 'Ready' })),
    ],
    ['POST /appointments/:aid/presence', () => ({ status: 'In progress' })],
    ['POST /appointments/:aid/end', end || (() => ({ status: 'Completed', roomClosed: true, early: 49 }))],
    [
      'GET /notebooks/:nid',
      () => ({
        id: 't1_u1',
        clientDisplayName: 'Sara M.',
        pinnedSummary: 'Exam stress, poor sleep.',
        pages: [
          { id: 'a1', type: 'session', sessionNumber: 2, title: 'Session 2', status: 'draft' },
          { id: 's1', type: 'session', sessionNumber: 1, title: 'Session 1', status: 'finalized' },
        ],
        followUps: [{ id: 'f1', text: 'Ask about the sleep diary', done: false, sourcePageId: 's1' }],
      }),
    ],
    [
      'GET /notebooks/:nid/pages/:pid',
      ({ params }) =>
        params[1] === 's1'
          ? { id: 's1', type: 'session', title: 'Session 1', status: 'finalized', content: '<p>First meeting notes</p>', addenda: [], rev: 1, tags: [] }
          : { id: 'a1', type: 'session', title: 'Session 2', template: 'SOAP', status: 'draft', edited: false, content: '', addenda: [], rev: 0, tags: [], sessionNumber: 2 },
    ],
  ])
}

const tree = (a) => (
  <MemoryRouter initialEntries={['/session/a1']}>
    <Routes>
      <Route element={<Outlet context={{ appts: { rows: [a], error: '' } }} />}>
        <Route path="/session/:aid" element={<SessionRoom />} />
      </Route>
    </Routes>
  </MemoryRouter>
)
function renderRoom(a) {
  const r = render(tree(a))
  return { ...r, update: (b) => r.rerender(tree(b)) } // the appointment changed in Firestore
}

/** Join, with the client already in the call. */
async function inCall(user, a) {
  const view = renderRoom(a)
  await user.click(await screen.findByRole('button', { name: 'Join session' }))
  const room = lk.rooms.at(-1)
  act(() => {
    room.remoteParticipants.set('user-u1', { identity: 'user-u1', connectionQuality: 'good', getTrackPublication: () => undefined })
    room.emit('participantConnected')
  })
  return { ...view, room }
}
const running = (over = {}) => {
  const now = Date.now()
  return appt({ status: 'In progress', start: new Date(now - 20 * min), end: new Date(now + 30 * min), startedAt: new Date(now - 20 * min), presence: { user: true, therapist: true }, ...over })
}

describe('session room (M18)', () => {
  it('runs the pre-call check, joins, follows the client, and ends the session', async () => {
    lk.rooms.length = 0
    lk.camError = null
    const calls = serve()
    const user = userEvent.setup()
    renderRoom(appt())

    expect(screen.getByText('This call is not recorded.')).toBeInTheDocument()
    expect(screen.getByRole('meter', { name: 'Microphone level' })).toBeInTheDocument()
    await user.click(await screen.findByRole('button', { name: 'Join session' }))

    expect(await screen.findByText(/Waiting for Sara M\./)).toBeInTheDocument()
    expect(calls.find((c) => c.path === '/appointments/a1/join')).toMatchObject({ method: 'POST' })
    const room = lk.rooms[0]
    expect(room.url).toBe('wss://lk.test')
    expect(room.token).toBe('tok-1')
    expect(room.opts).toMatchObject({ adaptiveStream: true, dynacast: true })
    expect(room.localParticipant.publishTrack).toHaveBeenCalledTimes(2)

    // The client arrives (camera off), then leaves.
    act(() => {
      room.remoteParticipants.set('user-u1', { identity: 'user-u1', connectionQuality: 'good', getTrackPublication: () => undefined })
      room.emit('participantConnected')
    })
    expect(screen.queryByText(/Waiting for/)).not.toBeInTheDocument()
    expect(screen.getByText("Sara M.'s camera is off")).toBeInTheDocument()
    expect(screen.getByText(/Connection: you/)).toHaveTextContent('Connection: you good · Sara good')

    act(() => {
      room.remoteParticipants.get('user-u1').connectionQuality = 'lost'
      room.emit('connectionQualityChanged')
    })
    expect(screen.getByText('Sara M. is reconnecting…')).toBeInTheDocument()

    act(() => {
      room.remoteParticipants.delete('user-u1')
      room.emit('participantDisconnected')
    })
    expect(screen.getByText('Sara M. left the call')).toBeInTheDocument()

    // Our own connection drops for a moment.
    act(() => room.emit('connectionStateChanged', 'reconnecting'))
    expect(screen.getByText('Reconnecting…')).toBeInTheDocument()
    act(() => room.emit('connectionStateChanged', 'connected'))
    expect(screen.queryByText('Reconnecting…')).not.toBeInTheDocument()

    await user.click(screen.getByRole('button', { name: 'Mute microphone' }))
    expect(room.localParticipant.setMicrophoneEnabled).toHaveBeenCalledWith(false)
    expect(screen.getByRole('button', { name: 'Unmute microphone' })).toBeInTheDocument()

    // Nobody can end it in the first 15 minutes (the no-show period).
    expect(screen.getByRole('button', { name: 'End session' })).toBeDisabled()
    expect(screen.getByText(/You can end the session from .*Sessions can't be ended in the first 15 minutes/)).toBeInTheDocument()
    expect(calls.some((c) => c.path === '/appointments/a1/end')).toBe(false)
  })

  it('asks the client before ending early, and leaves when they say yes', async () => {
    lk.rooms.length = 0
    lk.camError = null
    const until = new Date(Date.now() + 60000)
    const calls = serve({ end: () => ({ status: 'asked', until: until.toISOString() }) })
    const user = userEvent.setup()
    const { update, room } = await inCall(user, running())
    await user.click(screen.getByRole('button', { name: 'End session' }))
    const dialog = screen.getByRole('dialog', { name: 'End the session?' })
    expect(within(dialog).getByText(/will be asked in the call if it's okay to end now/)).toBeInTheDocument()
    expect(within(dialog).getByText(/If they say yes, the session ends and you're paid in full/)).toBeInTheDocument()
    await user.click(within(dialog).getByRole('button', { name: 'Ask Sara' }))
    expect(calls.filter((c) => c.path === '/appointments/a1/end')).toHaveLength(1)
    expect(room.state).toBe('connected') // still in the call while Sara decides
    update(running({ endRequest: { state: 'asked', at: new Date(), until } }))
    expect(await screen.findByText("Waiting for Sara's answer…")).toBeInTheDocument()
    update(running({ status: 'Completed', presence: { user: false, therapist: false }, earlyEnd: { minutes: 30, state: 'agreed' } }))
    expect(await screen.findByText('Session ended')).toBeInTheDocument()
    expect(screen.getByText("Sara M. agreed to end 30 min early, so you're paid in full.")).toBeInTheDocument()
    expect(room.state).toBe('disconnected')
  })

  it('says when the client would like to continue, and when to ask again', async () => {
    lk.rooms.length = 0
    serve()
    const user = userEvent.setup()
    await inCall(user, running({ endRequest: { state: 'declined', at: new Date(), until: new Date(Date.now() + 60000), answeredAt: new Date() } }))
    await user.click(screen.getByRole('button', { name: 'End session' }))
    const dialog = screen.getByRole('dialog', { name: 'End the session?' })
    expect(within(dialog).getByText('Sara would like to continue.')).toBeInTheDocument()
    expect(within(dialog).getByText(/You can ask again at/)).toBeInTheDocument()
    expect(within(dialog).getByRole('button', { name: 'Ask Sara' })).toBeDisabled()
  })

  it('ends without asking once the client has been gone 5 minutes', async () => {
    lk.rooms.length = 0
    const calls = serve({ end: () => ({ status: 'Completed', roomClosed: true, early: 30 }) })
    const user = userEvent.setup()
    renderRoom(running({ presence: { user: false, therapist: false }, userLeftAt: new Date(Date.now() - 6 * min) }))
    await user.click(await screen.findByRole('button', { name: 'Join session' }))
    await user.click(screen.getByRole('button', { name: 'End session' }))
    const dialog = screen.getByRole('dialog', { name: 'End the session?' })
    expect(within(dialog).getByText(/Sara left the call 6 min ago. You can end the session now/)).toBeInTheDocument()
    await user.click(within(dialog).getByRole('button', { name: 'End session' }))
    expect(await screen.findByText('Session ended')).toBeInTheDocument()
    expect(calls.some((c) => c.path === '/appointments/a1/end')).toBe(true)
  })

  it('warns before leaving early while the client is in the call', async () => {
    lk.rooms.length = 0
    serve()
    const user = userEvent.setup()
    const { room } = await inCall(user, running())
    await user.click(screen.getByRole('button', { name: 'Leave' }))
    const dialog = screen.getByRole('dialog', { name: 'Leave the call?' })
    expect(within(dialog).getByText(/it counts as walking out/)).toHaveTextContent('counts as 1 broken session')
    await user.click(within(dialog).getByRole('button', { name: 'Stay in the call' }))
    expect(room.state).toBe('connected')
    await user.click(screen.getByRole('button', { name: 'Leave' }))
    await user.click(screen.getByRole('button', { name: 'Leave anyway' }))
    expect(room.state).toBe('disconnected')
    expect(await screen.findByText(/Rejoin before/)).toBeInTheDocument()
  })

  it('keeps the notebook beside the video: this session, summary and past sessions', async () => {
    lk.camError = null
    serve()
    const user = userEvent.setup()
    renderRoom(appt())
    expect(await screen.findByRole('heading', { name: 'Subjective' })).toBeInTheDocument()
    await user.click(screen.getByRole('tab', { name: /Summary/ }))
    expect(screen.getByLabelText('Pinned summary')).toHaveValue('Exam stress, poor sleep.')
    expect(screen.getAllByText('Ask about the sleep diary').length).toBeGreaterThan(0)
    await user.click(screen.getByRole('tab', { name: 'Past sessions' }))
    await user.click(screen.getByRole('button', { name: /Session 1/ }))
    expect(await screen.findByText('First meeting notes')).toBeInTheDocument()
  })

  it('shows the API refusal and stays on the pre-call screen', async () => {
    lk.rooms.length = 0
    lk.camError = null
    serve({
      join: () => {
        throw httpError(409, 'You can join from 4:50 pm, 10 minutes before the start.')
      },
    })
    const user = userEvent.setup()
    renderRoom(appt())
    await user.click(await screen.findByRole('button', { name: 'Join session' }))
    expect(await screen.findByText('You can join from 4:50 pm, 10 minutes before the start.')).toBeInTheDocument()
    expect(screen.getByRole('button', { name: 'Join session' })).toBeInTheDocument()
    expect(lk.rooms).toHaveLength(0)
  })

  it('still lets the therapist join when the camera is blocked', async () => {
    lk.camError = Object.assign(new Error('denied'), { name: 'NotAllowedError' })
    serve()
    renderRoom(appt())
    expect(await screen.findByRole('button', { name: 'Join with camera off' })).toBeEnabled()
    expect(screen.getByText(/Your browser blocked the camera/)).toBeInTheDocument()
    lk.camError = null
  })

  it('waits for the join window, with the time it opens', async () => {
    serve()
    const start = new Date(Date.now() + 60 * min)
    renderRoom(appt({ status: 'Confirmed', start, end: new Date(start.getTime() + 50 * min) }))
    expect(await screen.findByText(/You can join from/)).toBeInTheDocument()
    expect(screen.getByText(/The room opens in 50 min/)).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Join session' })).not.toBeInTheDocument()
  })

  it('says when the time is up and when the session will end by itself', async () => {
    lk.camError = null
    serve()
    const user = userEvent.setup()
    const now = Date.now()
    renderRoom(appt({ status: 'In progress', start: new Date(now - 60 * min), end: new Date(now - 10 * min), startedAt: new Date(now - 58 * min) }))
    await user.click(await screen.findByRole('button', { name: 'Join session' }))
    expect(await screen.findByText('Session time reached.')).toBeInTheDocument()
    expect(screen.getByText(/The session will end automatically in 5 min/)).toBeInTheDocument()
    expect(screen.getByLabelText('Time in session')).toHaveTextContent(/^58:0\d$/)
    expect(screen.getByRole('button', { name: 'End session' })).toBeInTheDocument()
  })

  it('counts from when both joined if that was before the booked time', async () => {
    lk.camError = null
    serve()
    const user = userEvent.setup()
    const now = Date.now()
    // Booked 5 minutes ago for 50 minutes, but both were there 10 minutes before that.
    const start = new Date(now - 6 * min)
    renderRoom(appt({ status: 'In progress', start, end: new Date(now + 44 * min), startedAt: new Date(now - 16 * min), togetherAt: new Date(now - 16 * min) }))
    await user.click(await screen.findByRole('button', { name: 'Join session' }))
    expect(await screen.findByRole('button', { name: 'End session' })).toBeEnabled()
  })

  it('reaches its full length sooner after an early start, and still closes by the booked end', async () => {
    lk.camError = null
    serve()
    const user = userEvent.setup()
    const now = Date.now()
    renderRoom(appt({ status: 'In progress', start: new Date(now - 45 * min), end: new Date(now + 5 * min), togetherAt: new Date(now - 55 * min) }))
    await user.click(await screen.findByRole('button', { name: 'Join session' }))
    expect(await screen.findByText('Session time reached.')).toBeInTheDocument()
    expect(screen.getByText(/The session will end automatically in (19|20) min/)).toBeInTheDocument()
  })

  it('says when a session ended by itself at the time limit', () => {
    serve()
    renderRoom(appt({ status: 'Completed', endedBy: 'system' }))
    expect(screen.getByText('This session has ended.')).toBeInTheDocument()
    expect(screen.getByText(/ended automatically 15 minutes after the booked end/)).toBeInTheDocument()
  })

  it('shows ended sessions as closed, with the notes still open', async () => {
    serve()
    renderRoom(appt({ status: 'Completed' }))
    expect(screen.getByText('This session has ended.')).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: /Join/ })).not.toBeInTheDocument()
    await waitFor(() => expect(screen.getByRole('tab', { name: 'This session' })).toBeInTheDocument())
  })

  it('cannot be joined before the client has paid', () => {
    serve()
    renderRoom(appt({ status: 'Accepted' }))
    expect(screen.getByText(/hasn't paid yet/)).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: /Join/ })).not.toBeInTheDocument()
  })
})
