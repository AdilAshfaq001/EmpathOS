import { useEffect, useMemo, useState } from 'react'
import { collection, limit, onSnapshot, orderBy, query, where } from 'firebase/firestore'
import { db } from '../../firebase'
import { PageHeader } from '../../components/AppShell'
import { RulesModal } from '../../components/BookingRules'
import Icon from '../../components/Icon'
import TagInput from '../../components/TagInput'
import WeekHours from '../../components/WeekHours'
import { Alert, Avatar, Badge, Button, Chip, Field, Modal, Panel } from '../../components/ui'
import { api } from '../../lib/api'
import { agreedToRules, rupees } from '../../lib/appointments'
import { PROFESSION, toDate } from '../../lib/format'
import { DAYS, dayIssue } from '../../lib/hours'
import { useSession } from '../../auth/session'

const SPECIALTIES = ['Anxiety', 'Stress', 'Exam stress', 'Sleep', 'Low mood', 'Relationships', 'Grief', 'Family', 'Work stress', 'Self-esteem']
const LANGUAGES = ['English', 'Urdu', 'Punjabi', 'Sindhi', 'Pashto']
const GENDERS = [['female', 'Woman'], ['male', 'Man'], ['unspecified', 'Prefer not to say']]
const TZ = 'Asia/Karachi'
const BAND_TONE = { green: 'ok', orange: 'wait', red: 'dng' }

const today = () => new Date().toLocaleDateString('en-CA', { timeZone: TZ })

function initialProfile(t) {
  const p = t.profile || {}
  return {
    title: p.title || PROFESSION[t.profession]?.label || '',
    gender: p.gender || '',
    // numbers kept as strings so the form compares equal to what was saved
    yearsExperience: p.yearsExperience != null ? String(p.yearsExperience) : '',
    about: p.about || '',
    specialties: p.specialties || [],
    languages: p.languages || ['English'],
    sessionFee: p.sessionFee != null ? String(p.sessionFee) : '',
    city: p.city || '',
  }
}

function initialSchedule(t) {
  const s = t.schedule || {}
  return {
    sessionMinutes: s.sessionMinutes || 50,
    bufferMinutes: s.bufferMinutes ?? 10,
    weekly: Object.fromEntries(
      DAYS.map(([d]) => [d, (s.weekly?.[d] || []).map((r) => ({ start: r.start, end: r.end }))]),
    ),
    timeOff: (s.timeOff || []).map((x) => ({ from: x.from, to: x.to })),
  }
}

// "Unsaved changes" compares canonical forms: Firestore returns map keys in
// alphabetical order and the backend trims text, so raw JSON never matches.
function canonSchedule(s) {
  return JSON.stringify({
    sessionMinutes: Number(s.sessionMinutes),
    bufferMinutes: Number(s.bufferMinutes),
    weekly: DAYS.map(([d]) =>
      [...s.weekly[d]].map((r) => [r.start, r.end]).sort((a, b) => a[0].localeCompare(b[0])),
    ),
    timeOff: s.timeOff.map((x) => [x.from, x.to]),
  })
}

function canonProfile(p) {
  return JSON.stringify([
    p.title.trim(),
    p.gender,
    String(p.yearsExperience).trim(),
    p.about.trim(),
    p.specialties,
    p.languages,
    String(p.sessionFee).trim(),
    p.city.trim(),
  ])
}

// Mirrors the backend's publish checklist (api/app/routers/profile.py: missing_for_publish)
function missingForPublish(p, s) {
  const out = []
  if (p.title.trim().length < 3) out.push('A title')
  if (!p.gender) out.push('An answer for gender')
  if (p.about.trim().length < 40) out.push('An About section (40+ characters)')
  if (!p.specialties.length) out.push('At least one specialty')
  if (!p.languages.length) out.push('At least one language')
  if (!Number(p.sessionFee)) out.push('A session fee')
  if (!DAYS.some(([d]) => s.weekly[d].length)) out.push('Weekly availability')
  return out
}

/* ------------------------------------------------------------------ public profile */
function ProfileForm({ therapist, value, onChange, onSave, saving, dirty, msg }) {
  const set = (k) => (e) => onChange({ ...value, [k]: e.target.value })
  const info = PROFESSION[therapist.profession] || {}
  const verified = therapist.verificationStatus === 'Verified'
  return (
    <Panel title="Public profile" right={dirty ? <Chip tone="wait">Unsaved changes</Chip> : null}>
      <div className="pfh">
        <Avatar name={therapist.profile?.fullName} size={64} />
        <div>
          <strong>{therapist.profile?.fullName}</strong>
          {verified ? <Badge>{therapist.badge || info.badge}</Badge> : <Chip tone="mut">Not verified yet</Chip>}
        </div>
      </div>
      <small className="hint">Your name comes from your verified credentials and can't be changed here.</small>
      <div className="g2">
        <Field label="Title" value={value.title} onChange={set('title')} maxLength={60} placeholder={info.label} />
        <Field label="Years of experience" type="number" min="0" max="60" value={value.yearsExperience} onChange={set('yearsExperience')} />
        <label className="fld">
          <span>Gender</span>
          <select className="inp" value={value.gender} onChange={set('gender')}>
            {!value.gender && <option value="">Choose…</option>}
            {GENDERS.map(([v, label]) => <option key={v} value={v}>{label}</option>)}
          </select>
          <small>Clients can choose to see only women or men.</small>
        </label>
        <Field label="City (optional)" value={value.city} onChange={set('city')} maxLength={60} placeholder="Lahore" />
      </div>
      <Field
        label="About"
        textarea
        rows={5}
        maxLength={800}
        value={value.about}
        onChange={set('about')}
        placeholder="Who you help and how your sessions feel. Plain words, no clinical terms."
        hint={`${value.about.length} / 800`}
      />
      <TagInput label="Specialties" value={value.specialties} onChange={(v) => onChange({ ...value, specialties: v })} suggestions={SPECIALTIES} max={8} placeholder="Type and press Enter" />
      <TagInput label="Languages" value={value.languages} onChange={(v) => onChange({ ...value, languages: v })} suggestions={LANGUAGES} max={6} />
      <Field
        label="Session fee (Rs)"
        type="number"
        min="1"
        value={value.sessionFee}
        onChange={set('sessionFee')}
        hint="Clients pay this in the app to book. A new fee only applies to new requests."
      />
      {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}
      <div className="rowb end">
        <Button busy={saving} disabled={!dirty} onClick={onSave}>Save profile</Button>
      </div>
    </Panel>
  )
}

/* ------------------------------------------------------------------ weekly availability */
function localIssues(s) {
  const bad = DAYS.find(([d]) => dayIssue(s.weekly[d], s.sessionMinutes))
  if (bad) return `Check the hours on ${bad[1]}.`
  for (const t of s.timeOff) if (!t.from || !t.to || t.to < t.from) return 'Time off: the end date must be on or after the start date.'
  return ''
}

function ScheduleForm({ value, onChange, onSave, saving, dirty, msg }) {
  const issue = localIssues(value)
  return (
    <Panel title="Weekly availability" right={dirty ? <Chip tone="wait">Unsaved changes</Chip> : null}>
      <div className="g2">
        <label className="fld">
          <span>Session length</span>
          <select className="inp" value={value.sessionMinutes} onChange={(e) => onChange({ ...value, sessionMinutes: Number(e.target.value) })}>
            {[30, 45, 50, 60, 90].map((m) => <option key={m} value={m}>{m} minutes</option>)}
          </select>
        </label>
        <label className="fld">
          <span>Break between sessions</span>
          <select className="inp" value={value.bufferMinutes} onChange={(e) => onChange({ ...value, bufferMinutes: Number(e.target.value) })}>
            {[0, 5, 10, 15, 30].map((m) => <option key={m} value={m}>{m ? `${m} minutes` : 'No break'}</option>)}
          </select>
        </label>
      </div>
      <WeekHours weekly={value.weekly} onChange={(weekly) => onChange({ ...value, weekly })} session={value.sessionMinutes} buffer={value.bufferMinutes} />

      <div className="fld">
        <span>Time off</span>
        {value.timeOff.length === 0 && <small>No time off planned. Clients can't book days you add here.</small>}
        {value.timeOff.map((t, i) => (
          <div className="rng" key={i}>
            <input type="date" className="inp" min={today()} value={t.from} aria-label="Time off from"
              onChange={(e) => onChange({ ...value, timeOff: value.timeOff.map((x, j) => (j === i ? { ...x, from: e.target.value, to: x.to < e.target.value ? e.target.value : x.to } : x)) })} />
            <span className="mu">to</span>
            <input type="date" className="inp" min={t.from || today()} value={t.to} aria-label="Time off to"
              onChange={(e) => onChange({ ...value, timeOff: value.timeOff.map((x, j) => (j === i ? { ...x, to: e.target.value } : x)) })} />
            <button type="button" className="ib" aria-label="Remove time off" onClick={() => onChange({ ...value, timeOff: value.timeOff.filter((_, j) => j !== i) })}>
              <Icon name="x" size={16} />
            </button>
          </div>
        ))}
        <div>
          <Button type="button" variant="sec" size="sm" icon="plus" onClick={() => onChange({ ...value, timeOff: [...value.timeOff, { from: today(), to: today() }] })}>
            Add time off
          </Button>
        </div>
      </div>
      {issue && dirty && <Alert tone="warn">{issue}</Alert>}
      {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}
      <div className="rowb end">
        <Button busy={saving} disabled={!dirty || !!issue} onClick={onSave}>Save availability</Button>
      </div>
    </Panel>
  )
}

/* ------------------------------------------------------------------ upcoming slots */
export function UpcomingSlots({ uid }) {
  const [slots, setSlots] = useState(null)
  useEffect(() => {
    const q = query(collection(db, 'therapists', uid, 'availability'), where('start', '>=', new Date()), orderBy('start'), limit(200))
    return onSnapshot(q, (snap) => setSlots(snap.docs.map((d) => ({ id: d.id, ...d.data() }))), () => setSlots([]))
  }, [uid])

  const days = useMemo(() => {
    const m = new Map()
    for (const s of slots || []) {
      const d = toDate(s.start)
      const key = d.toLocaleDateString('en-CA', { timeZone: TZ })
      if (!m.has(key)) m.set(key, { label: d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', timeZone: TZ }), items: [] })
      m.get(key).items.push({ ...s, time: d.toLocaleTimeString('en-GB', { hour: 'numeric', minute: '2-digit', hour12: true, timeZone: TZ }) })
    }
    return [...m.values()].slice(0, 7)
  }, [slots])

  // Slots are public, so a booked one only says `booked`, never by whom.
  const isBooked = (s) => s.booked === true
  const free = (slots || []).filter((s) => !isBooked(s)).length
  return (
    <Panel title="Next 7 days" right={slots && <small className="mu">{free} open slot{free === 1 ? '' : 's'} in the next 4 weeks</small>}>
      {!slots ? null : days.length === 0 ? (
        <p className="wp sm">No slots yet. Add weekly hours and save to create bookable times.</p>
      ) : (
        <div className="slotdays">
          {days.map((d) => (
            <div key={d.label}>
              <strong>{d.label}</strong>
              <div className="chips">
                {d.items.map((s) => (
                  <span key={s.id} className={`slot${isBooked(s) ? ' booked' : ''}`} title={isBooked(s) ? 'Booked or held for a client' : 'Open'}>
                    {s.time}
                  </span>
                ))}
              </div>
            </div>
          ))}
        </div>
      )}
      <small className="hint">Clients see the open times in the app. Crossed-out ones are booked or held for a client.</small>
    </Panel>
  )
}

/* ------------------------------------------------------------------ preview */
function Stars({ n }) {
  return <span className="stars" role="img" aria-label={`${n} of 5 stars`}>{'★'.repeat(n)}<i>{'★'.repeat(5 - n)}</i></span>
}

function Reviews({ therapist }) {
  const [rows, setRows] = useState([])
  const r = therapist.reviews
  useEffect(() => {
    const q = query(collection(db, 'therapists', therapist.id, 'reviews'), orderBy('month', 'desc'), limit(20))
    return onSnapshot(q, (snap) => setRows(snap.docs.map((d) => ({ id: d.id, ...d.data() }))), () => {})
  }, [therapist.id])
  const written = rows.filter((x) => x.text).slice(0, 3)
  return (
    <div className="pca">
      <strong>Reviews</strong>
      <p>{r?.count ? `${r.average} of 5 from ${r.count} review${r.count === 1 ? '' : 's'}` : 'No reviews yet'}</p>
      {written.map((x) => (
        <div key={x.id} className="rvw">
          <Stars n={x.stars} />
          <p>{x.text}</p>
          <small>
            Verified client, name hidden ·{' '}
            {new Date(`${x.month}-15T00:00:00Z`).toLocaleDateString('en-GB', { month: 'short', year: 'numeric', timeZone: 'UTC' })}
          </small>
        </div>
      ))}
    </div>
  )
}

function Preview({ therapist, profile, schedule, onClose }) {
  const info = PROFESSION[therapist.profession] || {}
  const rel = therapist.reliability
  return (
    <Modal title="How clients see your profile" onClose={onClose}>
      <div className="phone">
        <div className="pc">
          <Avatar name={therapist.profile?.fullName} size={88} />
          <h3>{therapist.profile?.fullName}</h3>
          <small>{profile.title}{profile.yearsExperience !== '' ? ` · ${profile.yearsExperience} years` : ''}</small>
          <Badge>{therapist.badge || info.badge}</Badge>
          <div className="pcm">
            <span>{schedule.sessionMinutes} min video session</span>
            {Number(profile.sessionFee) > 0 && <span>{rupees(profile.sessionFee)} per session</span>}
          </div>
          {rel?.score != null && <Chip tone={BAND_TONE[rel.band]}>Keeps {rel.score}% of sessions</Chip>}
          <div className="pca">
            <strong>About</strong>
            <p>{profile.about || <em className="mu">Not written yet</em>}</p>
          </div>
          <div className="chips">
            {[...profile.specialties, ...profile.languages].map((c) => <Chip key={c}>{c}</Chip>)}
          </div>
          <Reviews therapist={therapist} />
          <Button full icon="cal" disabled>See available times</Button>
        </div>
      </div>
      <p className="wp sm c">Preview of your saved and unsaved changes.</p>
    </Modal>
  )
}

/* ------------------------------------------------------------------ page */
export default function Profile() {
  const s = useSession()
  const t = s.therapist
  const [profile, setProfile] = useState(() => initialProfile(t))
  const [schedule, setSchedule] = useState(() => initialSchedule(t))
  const [busy, setBusy] = useState('')
  const [pMsg, setPMsg] = useState(null)
  const [sMsg, setSMsg] = useState(null)
  const [pubMsg, setPubMsg] = useState(null)
  const [preview, setPreview] = useState(false)
  const [rules, setRules] = useState(false)

  const savedProfile = useMemo(() => canonProfile(initialProfile(t)), [t])
  const savedSchedule = useMemo(() => canonSchedule(initialSchedule(t)), [t])
  const pDirty = canonProfile(profile) !== savedProfile
  const sDirty = canonSchedule(schedule) !== savedSchedule
  const verified = t.verificationStatus === 'Verified'
  const missing = missingForPublish(profile, schedule)

  async function saveProfile() {
    setBusy('profile')
    setPMsg(null)
    try {
      await api('/therapists/me/profile', {
        method: 'PUT',
        body: {
          ...profile,
          yearsExperience: profile.yearsExperience === '' ? null : Number(profile.yearsExperience),
          sessionFee: profile.sessionFee === '' ? null : Number(profile.sessionFee),
        },
      })
      setPMsg({ tone: 'ok', text: t.published ? 'Saved. Your public profile is updated.' : 'Saved.' })
    } catch (e) {
      setPMsg({ tone: 'error', text: e.message })
    }
    setBusy('')
  }

  async function saveSchedule() {
    setBusy('schedule')
    setSMsg(null)
    try {
      const r = await api('/therapists/me/schedule', { method: 'PUT', body: schedule })
      let text = `Saved. ${r.freeSlots} open slot${r.freeSlots === 1 ? '' : 's'} over the next 4 weeks.`
      if (r.bookedOutsideSchedule.length)
        text += ` ${r.bookedOutsideSchedule.length} booked session${r.bookedOutsideSchedule.length > 1 ? 's are' : ' is'} outside your new hours and ${r.bookedOutsideSchedule.length > 1 ? 'were' : 'was'} kept. Reschedule with the client if needed.`
      setSMsg({ tone: r.bookedOutsideSchedule.length ? 'warn' : 'ok', text })
      setSchedule(initialSchedule({ schedule: r.schedule }))
    } catch (e) {
      setSMsg({ tone: 'error', text: e.message })
    }
    setBusy('')
  }

  async function setPublished(published) {
    setBusy('publish')
    setPubMsg(null)
    try {
      await api('/therapists/me/publish', { method: 'POST', body: { published } })
      setPubMsg({ tone: 'ok', text: published ? 'Your profile is live. Clients can now find and book you.' : 'Your profile is hidden. Existing appointments are not affected.' })
    } catch (e) {
      setPubMsg({ tone: 'error', text: e.message })
    }
    setBusy('')
  }

  return (
    <>
      <PageHeader
        title="Profile and availability"
        right={<Button variant="sec" icon="eye" onClick={() => setPreview(true)}>Preview public profile</Button>}
      />
      <div className="wc">
        {!verified ? (
          <Alert icon="clock">
            You can fill in your profile and hours now. You'll be able to publish once your credentials are verified.
          </Alert>
        ) : (
          <Panel className="pub">
            <div className="pubrow">
              <span className={`dot${t.published ? ' on' : ''}`} />
              <div className="f1">
                <strong>{t.published ? 'Your profile is live' : 'Your profile is hidden'}</strong>
                <small>
                  {t.published
                    ? t.profile?.gender
                      ? 'Clients can find you and book your open times. Changes you save go live straight away.'
                      : 'Please answer the new gender question below, so clients who filter by it can find you.'
                    : missing.length
                      ? `To publish, add: ${missing.join(' · ')}`
                      : pDirty || sDirty
                        ? 'Save your changes, then publish.'
                        : agreedToRules(t)
                          ? 'Ready to publish.'
                          : 'Ready to publish. You read and agree to the booking rules first.'}
                </small>
              </div>
              {t.published ? (
                <Button variant="sec" busy={busy === 'publish'} onClick={() => setPublished(false)}>Hide profile</Button>
              ) : (
                <Button busy={busy === 'publish'} disabled={missing.length > 0 || pDirty || sDirty} onClick={() => (agreedToRules(t) ? setPublished(true) : setRules(true))}>
                  Publish profile
                </Button>
              )}
            </div>
            {pubMsg && <Alert tone={pubMsg.tone}>{pubMsg.text}</Alert>}
          </Panel>
        )}
        <div className="g2w">
          <ProfileForm therapist={t} value={profile} onChange={setProfile} onSave={saveProfile} saving={busy === 'profile'} dirty={pDirty} msg={pMsg} />
          <div className="stack">
            <ScheduleForm value={schedule} onChange={setSchedule} onSave={saveSchedule} saving={busy === 'schedule'} dirty={sDirty} msg={sMsg} />
            <UpcomingSlots uid={t.id} />
          </div>
        </div>
      </div>
      {rules && (
        <RulesModal
          onClose={() => setRules(false)}
          onAgreed={async () => {
            await setPublished(true)
            setRules(false)
          }}
        />
      )}
      {preview && <Preview therapist={t} profile={profile} schedule={schedule} onClose={() => setPreview(false)} />}
    </>
  )
}
