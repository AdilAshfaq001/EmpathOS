import { useRef, useState } from 'react'
import Icon from './Icon'
import { Button, Modal } from './ui'
import { DAYS, dayIssue, fmtRanges, joinHM, nextRange, sessionsIn, splitHM } from '../lib/hours'

const HOURS = [12, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
const MINUTES = Array.from({ length: 12 }, (_, i) => i * 5) // the backend takes 5-minute steps
const NAME = Object.fromEntries(DAYS)
const GROUPS = [
  ['Weekdays', ['mon', 'tue', 'wed', 'thu', 'fri']],
  ['Weekend', ['sat', 'sun']],
  ['Every day', DAYS.map(([d]) => d)],
]

/** Hour, minute, and a small AM/PM switch. */
function TimePick({ value, onChange, label }) {
  const t = splitHM(value)
  const set = (k, v) => onChange(joinHM({ ...t, [k]: v }))
  return (
    <div className="tpk" role="group" aria-label={label}>
      <select aria-label={`${label}, hour`} value={t.hour} onChange={(e) => set('hour', Number(e.target.value))}>
        {HOURS.map((h) => <option key={h} value={h}>{h}</option>)}
      </select>
      <i>:</i>
      <select aria-label={`${label}, minutes`} value={t.minute} onChange={(e) => set('minute', Number(e.target.value))}>
        {MINUTES.map((m) => <option key={m} value={m}>{String(m).padStart(2, '0')}</option>)}
      </select>
      <span className="ampm">
        {[false, true].map((pm) => (
          <button key={String(pm)} type="button" className={t.pm === pm ? 'on' : ''} aria-pressed={t.pm === pm} onClick={() => set('pm', pm)}>
            {pm ? 'PM' : 'AM'}
          </button>
        ))}
      </span>
    </div>
  )
}

function Day({ day, ranges, onChange, onCopy, session, buffer }) {
  const name = NAME[day]
  const before = useRef(null) // what a day had before it was switched off
  const open = ranges.length > 0
  const next = nextRange(ranges, session)
  const issue = dayIssue(ranges, session)
  const n = sessionsIn(ranges, session, buffer)
  function toggle() {
    if (open) before.current = ranges
    onChange(open ? [] : before.current || [next])
  }
  const upd = (i, k, v) => onChange(ranges.map((r, j) => (j === i ? { ...r, [k]: v } : r)))
  return (
    <div className={`wday${open ? '' : ' off'}`} role="group" aria-label={name}>
      <div className="wdayh">
        <label className="sw">
          <input type="checkbox" role="switch" checked={open} onChange={toggle} aria-label={`Available on ${name}`} />
          <strong>{name}</strong>
        </label>
        <small>{open ? (issue ? '' : `${n} session${n === 1 ? '' : 's'}`) : 'Not available'}</small>
        {open && (
          <>
            <button type="button" className="lnk sm" aria-label={`Copy ${name}'s hours`} onClick={onCopy}>
              <Icon name="copy" size={15} />
              Copy
            </button>
            <button type="button" className="lnk sm" aria-label={`Add hours on ${name}`} disabled={!next || ranges.length >= 6} onClick={() => onChange([...ranges, next])}>
              <Icon name="plus" size={15} />
              Add
            </button>
          </>
        )}
      </div>
      {ranges.map((r, i) => (
        <div className="wrng" key={i}>
          <TimePick label={`${name} start`} value={r.start} onChange={(v) => upd(i, 'start', v)} />
          <span className="mu">to</span>
          <TimePick label={`${name} end`} value={r.end} onChange={(v) => upd(i, 'end', v)} />
          <button type="button" className="ib" aria-label="Remove these hours" onClick={() => onChange(ranges.filter((_, j) => j !== i))}>
            <Icon name="x" size={16} />
          </button>
        </div>
      ))}
      {issue && <small className="late" role="status">{issue}</small>}
    </div>
  )
}

/** Copy one day's hours to any other days. */
function CopyModal({ start, weekly, onCopy, onClose }) {
  const [from, setFrom] = useState(start)
  const [picked, setPicked] = useState([])
  const to = picked.filter((d) => d !== from)
  const others = DAYS.filter(([d]) => d !== from)
  return (
    <Modal title="Copy hours" onClose={onClose}>
      <label className="fld">
        <span>Copy from</span>
        <select className="inp" value={from} onChange={(e) => setFrom(e.target.value)}>
          {DAYS.map(([d, name]) => <option key={d} value={d}>{name}</option>)}
        </select>
        <small>{fmtRanges(weekly[from])}</small>
      </label>
      <div className="fld">
        <span id="copy-to">To</span>
        <div className="dpk" role="group" aria-labelledby="copy-to">
          {others.map(([d, name]) => (
            <button key={d} type="button" className={to.includes(d) ? 'on' : ''} aria-pressed={to.includes(d)}
              onClick={() => setPicked(to.includes(d) ? to.filter((x) => x !== d) : [...to, d])}>
              {name}
            </button>
          ))}
        </div>
        <div className="rowb">
          {GROUPS.map(([label, days]) => (
            <button key={label} type="button" className="lnk sm" onClick={() => setPicked(days)}>{label}</button>
          ))}
          {to.length > 0 && <button type="button" className="lnk sm" onClick={() => setPicked([])}>Clear</button>}
        </div>
      </div>
      <p className="wp sm">This replaces the hours already on those days. Nothing is live until you save.</p>
      <div className="rowb end">
        <Button variant="ghost" onClick={onClose}>Cancel</Button>
        <Button disabled={!to.length} onClick={() => onCopy(from, to)}>
          {to.length ? `Copy to ${to.length === 1 ? NAME[to[0]] : `${to.length} days`}` : 'Copy'}
        </Button>
      </div>
    </Modal>
  )
}

export default function WeekHours({ weekly, onChange, session, buffer }) {
  const [copying, setCopying] = useState('')
  return (
    <>
      <div className="week">
        {DAYS.map(([d]) => (
          <Day key={d} day={d} ranges={weekly[d]} session={session} buffer={buffer}
            onChange={(ranges) => onChange({ ...weekly, [d]: ranges })} onCopy={() => setCopying(d)} />
        ))}
      </div>
      {copying && (
        <CopyModal
          start={copying}
          weekly={weekly}
          onClose={() => setCopying('')}
          onCopy={(from, to) => {
            onChange({ ...weekly, ...Object.fromEntries(to.map((d) => [d, weekly[from].map((r) => ({ ...r }))])) })
            setCopying('')
          }}
        />
      )}
    </>
  )
}
