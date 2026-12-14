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
import { PROFESSION, initials, toDate } from '../../lib/format'
import { DAYS, carryInto, dayIssue, fmtRanges, sessionsIn } from '../../lib/hours'
import { useSession } from '../../auth/session'
import { primePhoto, removePhoto, uploadPhoto } from '../../lib/photo'
import PhotoField, { usePhotoShown } from '../../components/PhotoEditor'

const SPECIALTIES = ['Anxiety', 'Stress', 'Exam stress', 'Sleep', 'Low mood', 'Relationships', 'Grief', 'Family', 'Work stress', 'Self-esteem']
const LANGUAGES = ['English', 'Urdu', 'Punjabi', 'Sindhi', 'Pashto']
const GENDERS = [['female', 'Woman'], ['male', 'Man'], ['unspecified', 'Prefer not to say']]
const TZ = 'Asia/Karachi'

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
const NOT_YET = <span className="pfv-none">Not added yet</span>

/** The public profile at a glance; Edit profile opens the editor (the photo included). */
function ProfileCard({ therapist, value, photoDraft, dirty, onEdit }) {
  const info = PROFESSION[therapist.profession] || {}
  const verified = therapist.verificationStatus === 'Verified'
  const gender = GENDERS.find(([v]) => v === value.gender)?.[1]
  const years = String(value.yearsExperience).trim()
  const fee = Number(value.sessionFee) > 0 ? Number(value.sessionFee) : null
  const photo = usePhotoShown(therapist, photoDraft)
  return (
    <Panel
      title="Public profile"
      right={
        <div className="pfv-acts">
          {dirty && <Chip tone="wait">Unsaved changes</Chip>}
          <Button variant="sec" size="sm" icon="edit" onClick={onEdit}>Edit profile</Button>
        </div>
      }
    >
      <div className="pfh">
        <Avatar name={therapist.profile?.fullName} size={104} src={photo} />
        <div>
          <strong>{therapist.profile?.fullName}</strong>
          <span className="pfv-title">{value.title.trim() || info.label}</span>
          {verified ? <Badge>{therapist.badge || info.badge}</Badge> : <Chip tone="mut">Not verified yet</Chip>}
        </div>
      </div>
      {!photo && <small className="hint">No photo yet. Add one in Edit profile: a clear photo of your face helps clients feel at ease.</small>}
      <dl className="pfv">
        <div><dt>Experience</dt><dd>{years ? `${years} year${years === '1' ? '' : 's'}` : NOT_YET}</dd></div>
        <div><dt>Gender</dt><dd>{gender || NOT_YET}</dd></div>
        <div><dt>City</dt><dd>{value.city.trim() || <span className="pfv-none">Not shown</span>}</dd></div>
        <div><dt>Session fee</dt><dd>{fee ? rupees(fee) : NOT_YET}</dd></div>
        <div className="wide"><dt>About</dt><dd className="pfv-about">{value.about.trim() || NOT_YET}</dd></div>
        <div className="wide">
          <dt>Specialties</dt>
          <dd>{value.specialties.length ? <span className="pfv-tags">{value.specialties.map((x) => <span key={x}>{x}</span>)}</span> : NOT_YET}</dd>
        </div>
        <div className="wide">
          <dt>Languages</dt>
          <dd>{value.languages.length ? <span className="pfv-tags">{value.languages.map((x) => <span key={x}>{x}</span>)}</span> : NOT_YET}</dd>
        </div>
      </dl>
    </Panel>
  )
}

/** The profile editor, in a popup. Closing keeps unsaved edits; Discard drops them. */
function ProfileModal({ therapist, value, onChange, photoDraft, onPhotoDraft, onSave, onDiscard, onClose, saving, dirty, msg }) {
  const set = (k) => (e) => onChange({ ...value, [k]: e.target.value })
  const info = PROFESSION[therapist.profession] || {}
  return (
    <Modal title="Edit profile" wide onClose={onClose}>
      <PhotoField therapist={therapist} profile={value} draft={photoDraft} onDraft={onPhotoDraft} />
      <small className="hint">Your name, {therapist.profile?.fullName}, comes from your verified credentials and can't be changed here.</small>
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
        {dirty ? (
          <Button type="button" variant="ghost" onClick={onDiscard}>Discard changes</Button>
        ) : (
          <Button type="button" variant="ghost" onClick={onClose}>Close</Button>
        )}
        <Button busy={saving} disabled={!dirty} onClick={onSave}>Save profile</Button>
      </div>
    </Modal>
  )
}

/* ------------------------------------------------------------------ weekly availability */
function localIssues(s) {
  const bad = DAYS.find(([d]) => dayIssue(s.weekly[d], s.sessionMinutes, carryInto(s.weekly, d)))
  if (bad) return `Check the hours on ${bad[1]}.`
  for (const t of s.timeOff) if (!t.from || !t.to || t.to < t.from) return 'Time off: the end date must be on or after the start date.'
  return ''
}

/** The weekly hours at a glance; Edit availability opens the editor. */
function ScheduleCard({ value, dirty, onOpen }) {
  const days = DAYS.filter(([d]) => value.weekly[d]?.length)
  const perWeek = days.reduce((n, [d]) => n + sessionsIn(value.weekly[d], value.sessionMinutes, value.bufferMinutes), 0)
  return (
    <section className="pnl wkc" aria-label="Weekly availability">
      <div className="wkch">
        <span className="wkci"><Icon name="clock" size={20} /></span>
        <div className="f1">
          <strong>Weekly availability</strong>
          <small>
            {value.sessionMinutes}‑minute sessions · {value.bufferMinutes ? `${value.bufferMinutes}‑minute breaks` : 'no breaks'}
            {perWeek > 0 && ` · ${perWeek} session${perWeek === 1 ? '' : 's'} a week`}
          </small>
        </div>
        <div className="pfv-acts">
          {dirty && <Chip tone="wait">Unsaved changes</Chip>}
          <Button variant="sec" size="sm" icon="edit" onClick={onOpen}>Edit availability</Button>
        </div>
      </div>
      {days.length ? (
        <dl className="wkcd">
          {days.map(([d, name]) => (
            <div key={d}>
              <dt>{name.slice(0, 3)}</dt>
              <dd>{fmtRanges(value.weekly[d])}</dd>
            </div>
          ))}
        </dl>
      ) : (
        <small className="wkcn">No weekly hours yet. Add them so clients can book you.</small>
      )}
      {value.timeOff.length > 0 && (
        <small className="wkcn">{value.timeOff.length} time off period{value.timeOff.length === 1 ? '' : 's'} planned</small>
      )}
    </section>
  )
}

/** The weekly hours editor, in a popup. Closing keeps unsaved edits; Discard drops them. */
function ScheduleModal({ value, onChange, onSave, onDiscard, onClose, saving, dirty, msg }) {
  const issue = localIssues(value)
  return (
    <Modal title="Weekly availability" wide onClose={onClose}>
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
        {dirty ? (
          <Button type="button" variant="ghost" onClick={onDiscard}>Discard changes</Button>
        ) : (
          <Button type="button" variant="ghost" onClick={onClose}>Close</Button>
        )}
        <Button busy={saving} disabled={!dirty || !!issue} onClick={onSave}>Save availability</Button>
      </div>
    </Modal>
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
// The profile as the EmpathOS app draws it (user-app/lib/features/therapists/therapist_profile_screen.dart).
const APP_BAND = { green: '#3A7F5B', orange: '#B86E1C', red: '#B5473A', suspend: '#B5473A', new: '#8A959E' }
const APP_NAV = [['home', 'Home'], ['mic', 'Talk'], ['book', 'Journal'], ['users', 'Therapists'], ['user', 'Me']]

function AppStars({ value }) {
  return (
    <span className="apx-stars" aria-hidden="true">
      {[0, 1, 2, 3, 4].map((i) => (
        <i key={i} style={{ '--f': `${Math.max(0, Math.min(1, value - i)) * 100}%` }}>★</i>
      ))}
    </span>
  )
}

/** The calendar page with the share of sessions kept (KeptBadge in the app). */
function KeptBadge({ percent, band }) {
  const c = APP_BAND[percent == null ? 'new' : band] || APP_BAND.new
  return (
    <svg width="40" height="42" viewBox="0 0 40 42" aria-hidden="true">
      <rect x="3" y="6" width="34" height="34" rx="7" fill="#fff" stroke={c} strokeWidth="2.5" />
      <path d="M3 13a7 7 0 0 1 7-7h20a7 7 0 0 1 7 7v3H3z" fill={c} />
      {[11, 25].map((x) => (
        <rect key={x} x={x} y="2" width="4" height="9" rx="2" fill={c} stroke="#fff" strokeWidth="1.2" />
      ))}
      <text x="20" y="34" textAnchor="middle" fill={c} fontWeight="900" fontSize={percent == null ? 11 : percent === 100 ? 14 : 16}>
        {percent == null ? 'New' : percent}
      </text>
    </svg>
  )
}

/** "today at 11:00 AM", "tomorrow at 4:00 PM", "Fri 11 Dec at 4:00 PM" */
function earliestLabel(d) {
  const day = (x) => x.toLocaleDateString('en-CA', { timeZone: TZ })
  const time = d.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit', timeZone: TZ })
  const now = new Date()
  if (day(d) === day(now)) return `today at ${time}`
  if (day(d) === day(new Date(now.getTime() + 864e5))) return `tomorrow at ${time}`
  const date = d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', timeZone: TZ })
  return `${date} at ${time}`
}

function useEarliest(uid) {
  const [state, setState] = useState({ at: null, done: false })
  useEffect(() => {
    const q = query(collection(db, 'therapists', uid, 'availability'), where('start', '>=', new Date()), orderBy('start'), limit(200))
    return onSnapshot(
      q,
      (snap) => {
        const free = snap.docs.map((d) => d.data()).find((x) => !x.booked)
        setState({ at: free ? toDate(free.start) : null, done: true })
      },
      () => setState({ at: null, done: true }),
    )
  }, [uid])
  return state
}

/** The written reviews, as the app's "See all" sheet lists them. */
function ReviewsSheet({ therapist, onClose }) {
  const [rows, setRows] = useState(null)
  useEffect(() => {
    const q = query(collection(db, 'therapists', therapist.id, 'reviews'), orderBy('month', 'desc'), limit(20))
    return onSnapshot(q, (snap) => setRows(snap.docs.map((d) => ({ id: d.id, ...d.data() }))), () => setRows([]))
  }, [therapist.id])
  const written = (rows || []).filter((x) => x.text)
  return (
    <div className="apx-sheet" role="dialog" aria-label="Reviews">
      <div className="apx-sheet-in">
        <div className="apx-grab" />
        <div className="apx-sheet-h">
          <h5>Reviews</h5>
          <button type="button" className="ib" onClick={onClose} aria-label="Close reviews">
            <Icon name="x" size={18} />
          </button>
        </div>
        {!rows ? (
          <p className="apx-mu">Loading…</p>
        ) : written.length ? (
          written.map((x) => (
            <div key={x.id} className="apx-rvw">
              <AppStars value={x.stars} />
              <p>{x.text}</p>
              <small>
                Verified client, name hidden ·{' '}
                {new Date(`${x.month}-15T00:00:00Z`).toLocaleDateString('en-GB', { month: 'short', year: 'numeric', timeZone: 'UTC' })}
              </small>
            </div>
          ))
        ) : (
          <p className="apx-mu">No written reviews yet.</p>
        )}
      </div>
    </div>
  )
}

function Preview({ therapist, profile, schedule, photoDraft, onClose }) {
  const [sheet, setSheet] = useState(false)
  const earliest = useEarliest(therapist.id)
  const photo = usePhotoShown(therapist, photoDraft)
  const name = therapist.profile?.fullName || ''
  const job = PROFESSION[therapist.profession]?.label || 'Therapist'
  const title = profile.title.trim()
  const years = profile.yearsExperience === '' ? null : Number(profile.yearsExperience)
  const rel = therapist.reliability || {}
  const percent = rel.score == null ? null : Math.floor(rel.score)
  const fee = Number(profile.sessionFee) > 0 ? Number(profile.sessionFee) : null
  const reviews = therapist.reviews || {}
  const badge = therapist.badge || (therapist.profession === 'psychiatrist' ? 'License verified with PMDC' : 'Degree verified with HEC')
  return (
    <Modal title="How clients see your profile" onClose={onClose}>
      <div className="apx" role="region" aria-label="Your profile in the EmpathOS app">
        <div className="apx-bar" aria-hidden="true">
          <span>10:00</span>
          <span className="apx-sig"><i /><i /><i /><b /></span>
        </div>
        <div className="apx-body">
          <div className="apx-top" aria-hidden="true">
            <Icon name="back" size={22} />
          </div>
          <div className="apx-head">
            {photo ? (
              <img className="apx-av" src={photo} alt="" />
            ) : (
              <span className="apx-av" aria-hidden="true">{initials(name)}</span>
            )}
            <div>
              <h4>{name}</h4>
              <p className="apx-mu">{title || job}</p>
              {title && title.toLowerCase() !== job.toLowerCase() && (
                <p className="apx-ln"><Icon name="grad" size={15} />{job}</p>
              )}
              {(profile.gender === 'female' || profile.gender === 'male') && (
                <p className="apx-ln"><Icon name="user" size={15} />{profile.gender === 'female' ? 'Woman' : 'Man'}</p>
              )}
              {years != null && (
                <p className="apx-ln"><Icon name="bag" size={15} />{years} {years === 1 ? 'year' : 'years'} of practice</p>
              )}
            </div>
          </div>
          <div className="apx-card apx-kept">
            <KeptBadge percent={percent} band={rel.band} />
            <div>
              <b>{percent == null ? 'New on EmpathOS' : `Keeps ${percent}% of sessions`}</b>
              <small>{percent == null ? 'Shows after 10 sessions' : 'Booked sessions that went ahead, last 90 days'}</small>
            </div>
            <Icon name="chev" size={18} />
          </div>
          {profile.about.trim() && (
            <section>
              <h5>About</h5>
              <p className="apx-p">{profile.about.trim()}</p>
            </section>
          )}
          <section>
            <h5>Session details</h5>
            <div className="apx-card apx-det">
              <div><Icon name="clock" size={22} /><b>Length</b><small>{schedule.sessionMinutes} minutes</small></div>
              {fee != null && <div><Icon name="wallet" size={22} /><b>Fee</b><small>{rupees(fee)}</small></div>}
              <div><Icon name="cam" size={22} /><b>Type</b><small>Video call</small></div>
            </div>
          </section>
          {profile.specialties.length > 0 && (
            <section>
              <h5>Can help you with</h5>
              <div className="apx-chips">{profile.specialties.map((c) => <span key={c}>{c}</span>)}</div>
            </section>
          )}
          {profile.languages.length > 0 ? (
            <section>
              <h5>Languages</h5>
              <p className="apx-p">{profile.languages.join(', ')}</p>
              <p className="apx-ok"><Icon name="check" size={16} />{badge}</p>
            </section>
          ) : (
            <p className="apx-ok"><Icon name="check" size={16} />{badge}</p>
          )}
          <section>
            <h5>Reviews</h5>
            {reviews.count > 0 && reviews.average != null ? (
              <button type="button" className="apx-card apx-rv" onClick={() => setSheet(true)}>
                <strong>{Number(reviews.average).toFixed(1)}</strong>
                <div>
                  <AppStars value={Number(reviews.average)} />
                  <small>{reviews.count} {reviews.count === 1 ? 'review' : 'reviews'} from clients</small>
                </div>
                <span className="apx-link">See all</span>
                <Icon name="chev" size={16} />
              </button>
            ) : (
              <p className="apx-p">No reviews yet.</p>
            )}
          </section>
        </div>
        <div className="apx-foot" aria-hidden="true">
          <span className="apx-btn"><Icon name="cal" size={18} />See available times</span>
          <small>
            {!earliest.done ? 'Checking times…' : earliest.at ? `Earliest available: ${earliestLabel(earliest.at)}` : 'No open times soon'}
          </small>
        </div>
        <nav className="apx-nav" aria-hidden="true">
          {APP_NAV.map(([icon, label]) => (
            <span key={label} className={label === 'Therapists' ? 'on' : ''}>
              <i><Icon name={icon} size={20} /></i>
              {label}
            </span>
          ))}
        </nav>
        {sheet && <ReviewsSheet therapist={therapist} onClose={() => setSheet(false)} />}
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
  const [hours, setHours] = useState(false)
  const [editing, setEditing] = useState(false)
  const [photoDraft, setPhotoDraft] = useState(null) // null: no change; { blob, url }; 'remove'

  const savedProfile = useMemo(() => canonProfile(initialProfile(t)), [t])
  const savedSchedule = useMemo(() => canonSchedule(initialSchedule(t)), [t])
  const textDirty = canonProfile(profile) !== savedProfile
  const pDirty = textDirty || photoDraft != null
  const sDirty = canonSchedule(schedule) !== savedSchedule
  const verified = t.verificationStatus === 'Verified'
  const missing = missingForPublish(profile, schedule)

  async function saveProfile() {
    setBusy('profile')
    setPMsg(null)
    try {
      // The text first: it is what the server checks. Then the photo.
      if (textDirty) {
        await api('/therapists/me/profile', {
          method: 'PUT',
          body: {
            ...profile,
            yearsExperience: profile.yearsExperience === '' ? null : Number(profile.yearsExperience),
            sessionFee: profile.sessionFee === '' ? null : Number(profile.sessionFee),
          },
        })
      }
      if (photoDraft === 'remove') await removePhoto()
      else if (photoDraft) {
        const r = await uploadPhoto(photoDraft.blob)
        primePhoto(t.id, r.photoVersion, photoDraft.blob) // shown at once, not downloaded again
      }
      setPhotoDraft(null)
      setPMsg({ tone: 'ok', text: t.published ? 'Saved. Your public profile is updated.' : 'Saved.' })
      setEditing(false)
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
      setHours(false)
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
                      : 'Please answer the new gender question (Edit profile), so clients who filter by it can find you.'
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
          <div className="stack">
            <ProfileCard
              therapist={t}
              value={profile}
              photoDraft={photoDraft}
              dirty={pDirty}
              onEdit={() => {
                setPMsg(null)
                setEditing(true)
              }}
            />
            {pMsg && !editing && pMsg.tone !== 'error' && <Alert tone={pMsg.tone}>{pMsg.text}</Alert>}
          </div>
          <div className="stack">
            <ScheduleCard
              value={schedule}
              dirty={sDirty}
              onOpen={() => {
                if (sMsg?.tone === 'error') setSMsg(null)
                setHours(true)
              }}
            />
            {sMsg && !hours && sMsg.tone !== 'error' && <Alert tone={sMsg.tone}>{sMsg.text}</Alert>}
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
      {hours && (
        <ScheduleModal
          value={schedule}
          onChange={setSchedule}
          onSave={saveSchedule}
          onDiscard={() => {
            setSchedule(initialSchedule(t))
            setSMsg(null)
            setHours(false)
          }}
          onClose={() => setHours(false)}
          saving={busy === 'schedule'}
          dirty={sDirty}
          msg={sMsg?.tone === 'error' ? sMsg : null}
        />
      )}
      {editing && (
        <ProfileModal
          therapist={t}
          value={profile}
          onChange={setProfile}
          photoDraft={photoDraft}
          onPhotoDraft={setPhotoDraft}
          onSave={saveProfile}
          onDiscard={() => {
            setProfile(initialProfile(t))
            setPhotoDraft(null)
            setPMsg(null)
            setEditing(false)
          }}
          onClose={() => setEditing(false)}
          saving={busy === 'profile'}
          dirty={pDirty}
          msg={pMsg?.tone === 'error' ? pMsg : null}
        />
      )}
      {preview && <Preview therapist={t} profile={profile} schedule={schedule} photoDraft={photoDraft} onClose={() => setPreview(false)} />}
    </>
  )
}
