import { useEffect, useMemo, useState } from 'react'
import { collection, limit, onSnapshot, orderBy, query, where } from 'firebase/firestore'
import { db } from '../../firebase'
import { PageHeader } from '../../components/AppShell'
import Icon from '../../components/Icon'
import TagInput from '../../components/TagInput'
import { Alert, Avatar, Badge, Button, Chip, Field, Modal, Panel } from '../../components/ui'
import { api } from '../../lib/api'
import { PROFESSION, toDate } from '../../lib/format'
import { useSession } from '../../auth/session'

const DAYS = [
  ['mon', 'Mon'],
  ['tue', 'Tue'],
  ['wed', 'Wed'],
  ['thu', 'Thu'],
  ['fri', 'Fri'],
  ['sat', 'Sat'],
  ['sun', 'Sun'],
]
const MODES = { online: 'Video', in_person: 'In person', both: 'Video or in person' }
const SPECIALTIES = ['Anxiety', 'Stress', 'Exam stress', 'Sleep', 'Low mood', 'Relationships', 'Grief', 'Family', 'Work stress', 'Self-esteem']
const LANGUAGES = ['English', 'Urdu', 'Punjabi', 'Sindhi', 'Pashto']
const TZ = 'Asia/Karachi'

const toMin = (hm) => Number(hm.slice(0, 2)) * 60 + Number(hm.slice(3))
const toHM = (m) => `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`
const fmtHM = (hm) => {
  const [h, m] = hm.split(':').map(Number)
  return `${((h + 11) % 12) + 1}:${String(m).padStart(2, '0')} ${h < 12 ? 'AM' : 'PM'}`
}
const today = () => new Date().toLocaleDateString('en-CA', { timeZone: TZ })

function initialProfile(t) {
  const p = t.profile || {}
  return {
    title: p.title || PROFESSION[t.profession]?.label || '',
    // numbers kept as strings so the form compares equal to what was saved
    yearsExperience: p.yearsExperience != null ? String(p.yearsExperience) : '',
    about: p.about || '',
    specialties: p.specialties || [],
    languages: p.languages || ['English'],
    sessionFee: p.sessionFee != null ? String(p.sessionFee) : '',
    city: p.city || '',
    clinicAddress: p.clinicAddress || '',
  }
}

function initialSchedule(t) {
  const s = t.schedule || {}
  return {
    sessionMinutes: s.sessionMinutes || 50,
    bufferMinutes: s.bufferMinutes ?? 10,
    weekly: Object.fromEntries(
      DAYS.map(([d]) => [d, (s.weekly?.[d] || []).map((r) => ({ start: r.start, end: r.end, mode: r.mode }))]),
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
      [...s.weekly[d]].map((r) => [r.start, r.end, r.mode]).sort((a, b) => a[0].localeCompare(b[0])),
    ),
    timeOff: s.timeOff.map((x) => [x.from, x.to]),
  })
}

function canonProfile(p) {
  return JSON.stringify([
    p.title.trim(),
    String(p.yearsExperience).trim(),
    p.about.trim(),
    p.specialties,
    p.languages,
    String(p.sessionFee).trim(),
    p.city.trim(),
    p.clinicAddress.trim(),
  ])
}

// Mirrors the backend's publish checklist (api/app/routers/profile.py: missing_for_publish)
function missingForPublish(p, s) {
  const out = []
  if (p.title.trim().length < 3) out.push('A title')
  if (p.about.trim().length < 40) out.push('An About section (40+ characters)')
  if (!p.specialties.length) out.push('At least one specialty')
  if (!p.languages.length) out.push('At least one language')
  const ranges = DAYS.flatMap(([d]) => s.weekly[d])
  if (!ranges.length) out.push('Weekly availability')
  if (ranges.some((r) => r.mode !== 'online') && !(p.city.trim() && p.clinicAddress.trim()))
    out.push('City and clinic address (you offer in-person sessions)')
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
        label="Session fee (Rs, optional)"
        type="number"
        min="0"
        value={value.sessionFee}
        onChange={set('sessionFee')}
        hint="Shown to clients for information. EmpathOS doesn't take payments."
      />
      <div className="g2">
        <Field label="City" value={value.city} onChange={set('city')} maxLength={60} placeholder="Lahore" />
        <Field label="Clinic address" value={value.clinicAddress} onChange={set('clinicAddress')} maxLength={200} hint="Only needed for in-person sessions." />
      </div>
      {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}
      <div className="rowb end">
        <Button busy={saving} disabled={!dirty} onClick={onSave}>Save profile</Button>
      </div>
    </Panel>
  )
}

/* ------------------------------------------------------------------ weekly availability */
function DayRow({ label, ranges, onChange, sessionMinutes }) {
  function add() {
    const last = ranges[ranges.length - 1]
    const start = last ? Math.min(toMin(last.end), 22 * 60) : 9 * 60
    const end = Math.min(start + 3 * 60, 23 * 60 + 55)
    if (end - start < sessionMinutes) return
    onChange([...ranges, { start: toHM(start), end: toHM(end), mode: last?.mode || 'online' }])
  }
  const upd = (i, k, v) => onChange(ranges.map((r, j) => (j === i ? { ...r, [k]: v } : r)))
  return (
    <div className="avr">
      <strong>{label}</strong>
      <div className="f1">
        {ranges.length === 0 && <small className="mu">Not available</small>}
        {ranges.map((r, i) => (
          <div className="rng" key={i}>
            <input type="time" step="300" className="inp" value={r.start} aria-label={`${label} start`} onChange={(e) => upd(i, 'start', e.target.value)} />
            <span className="mu">to</span>
            <input type="time" step="300" className="inp" value={r.end} aria-label={`${label} end`} onChange={(e) => upd(i, 'end', e.target.value)} />
            <select className="inp" value={r.mode} aria-label={`${label} session type`} onChange={(e) => upd(i, 'mode', e.target.value)}>
              {Object.entries(MODES).map(([k, v]) => (
                <option key={k} value={k}>{v}</option>
              ))}
            </select>
            <button type="button" className="ib" aria-label="Remove" onClick={() => onChange(ranges.filter((_, j) => j !== i))}>
              <Icon name="x" size={16} />
            </button>
          </div>
        ))}
      </div>
      <button type="button" className="ib" title={`Add hours on ${label}`} aria-label={`Add hours on ${label}`} onClick={add}>
        <Icon name="plus" size={18} />
      </button>
    </div>
  )
}

function localIssues(s) {
  for (const [d, label] of DAYS) {
    const rs = [...s.weekly[d]].sort((a, b) => a.start.localeCompare(b.start))
    for (const r of rs) {
      if (!r.start || !r.end) return `${label}: fill in both times.`
      if (toMin(r.end) - toMin(r.start) < s.sessionMinutes) return `${label} ${fmtHM(r.start)}: too short for a ${s.sessionMinutes}-minute session.`
    }
    for (let i = 1; i < rs.length; i++) if (rs[i].start < rs[i - 1].end) return `${label}: time ranges overlap.`
  }
  for (const t of s.timeOff) if (!t.from || !t.to || t.to < t.from) return 'Time off: the end date must be on or after the start date.'
  return ''
}

function ScheduleForm({ value, onChange, onSave, saving, dirty, msg }) {
  const issue = localIssues(value)
  const setDay = (d) => (ranges) => onChange({ ...value, weekly: { ...value.weekly, [d]: ranges } })
  const copyMonday = () =>
    onChange({ ...value, weekly: { ...value.weekly, ...Object.fromEntries(['tue', 'wed', 'thu', 'fri'].map((d) => [d, value.weekly.mon.map((r) => ({ ...r }))])) } })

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
      <div className="av">
        {DAYS.map(([d, label]) => (
          <DayRow key={d} label={label} ranges={value.weekly[d]} onChange={setDay(d)} sessionMinutes={value.sessionMinutes} />
        ))}
      </div>
      {value.weekly.mon.length > 0 && (
        <button type="button" className="lnk left sm" onClick={copyMonday}>Copy Monday's hours to Tuesday–Friday</button>
      )}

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

  // Slots are public, so a booked one only says `booked` (old slots: `bookedBy`).
  const isBooked = (s) => s.booked === true || s.bookedBy != null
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
                  <span key={s.id} className={`slot${isBooked(s) ? ' booked' : ''}`} title={isBooked(s) ? 'Booked' : MODES[s.mode]}>
                    {s.time}
                    {s.mode !== 'online' && <Icon name="home" size={12} />}
                  </span>
                ))}
              </div>
            </div>
          ))}
        </div>
      )}
      <small className="hint">Clients see these times in the app. A house icon means in person is possible.</small>
    </Panel>
  )
}

/* ------------------------------------------------------------------ preview */
function Preview({ therapist, profile, schedule, onClose }) {
  const info = PROFESSION[therapist.profession] || {}
  const modes = new Set(DAYS.flatMap(([d]) => schedule.weekly[d].map((r) => r.mode)))
  const modeText = modes.has('both') || (modes.has('online') && modes.has('in_person')) ? 'video or in person' : modes.has('in_person') ? 'in person' : 'video'
  return (
    <Modal title="How clients see your profile" onClose={onClose}>
      <div className="phone">
        <div className="pc">
          <Avatar name={therapist.profile?.fullName} size={88} />
          <h3>{therapist.profile?.fullName}</h3>
          <small>{profile.title}{profile.yearsExperience !== '' ? ` · ${profile.yearsExperience} years` : ''}</small>
          <Badge>{therapist.badge || info.badge}</Badge>
          <div className="pcm">
            <span>{schedule.sessionMinutes} min {modeText} session</span>
            {profile.sessionFee !== '' && <span>Rs {Number(profile.sessionFee).toLocaleString('en-PK')} per session</span>}
            {modes.has('in_person') || modes.has('both') ? <span>{profile.city}</span> : null}
          </div>
          <div className="pca">
            <strong>About</strong>
            <p>{profile.about || <em className="mu">Not written yet</em>}</p>
          </div>
          <div className="chips">
            {[...profile.specialties, ...profile.languages].map((c) => <Chip key={c}>{c}</Chip>)}
          </div>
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
                    ? 'Clients can find you and book your open times. Changes you save go live straight away.'
                    : missing.length
                      ? `To publish, add: ${missing.join(' · ')}`
                      : pDirty || sDirty
                        ? 'Save your changes, then publish.'
                        : 'Ready to publish.'}
                </small>
              </div>
              {t.published ? (
                <Button variant="sec" busy={busy === 'publish'} onClick={() => setPublished(false)}>Hide profile</Button>
              ) : (
                <Button busy={busy === 'publish'} disabled={missing.length > 0 || pDirty || sDirty} onClick={() => setPublished(true)}>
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
      {preview && <Preview therapist={t} profile={profile} schedule={schedule} onClose={() => setPreview(false)} />}
    </>
  )
}
