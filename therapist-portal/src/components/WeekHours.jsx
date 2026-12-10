import { useEffect, useRef, useState } from 'react'
import Icon from './Icon'
import { Button, Modal } from './ui'
import { DAYS, carryInto, dayIssue, fmtHM, fmtRanges, joinHM, nextDay, nextRange, sessionsIn, splitHM, toHM, toMin } from '../lib/hours'

const HOURS = [12, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
const MINUTES = Array.from({ length: 12 }, (_, i) => i * 5) // the backend takes 5-minute steps
const NAME = Object.fromEntries(DAYS)
const GROUPS = [
  ['Weekdays', ['mon', 'tue', 'wed', 'thu', 'fri']],
  ['Weekend', ['sat', 'sun']],
  ['Every day', DAYS.map(([d]) => d)],
]

const pad = (m) => String(m).padStart(2, '0')

/**
 * A time: the hour and minutes open a small panel of buttons (no long dropdown lists),
 * and AM/PM is a switch beside it. Arrow up/down on the time moves it by 5 minutes.
 */
function TimePick({ value, onChange, label }) {
  const t = splitHM(value)
  const set = (patch) => onChange(joinHM({ ...t, ...patch }))
  const [open, setOpen] = useState(false)
  const wrap = useRef(null)
  const field = useRef(null)
  useEffect(() => {
    if (!open) return undefined
    const away = (e) => !wrap.current?.contains(e.target) && setOpen(false)
    const esc = (e) => {
      if (e.key !== 'Escape') return
      setOpen(false)
      field.current?.focus()
    }
    document.addEventListener('mousedown', away)
    document.addEventListener('keydown', esc)
    return () => {
      document.removeEventListener('mousedown', away)
      document.removeEventListener('keydown', esc)
    }
  }, [open])
  const step = (d) => onChange(toHM((toMin(value) + d + 1440) % 1440))
  const close = () => {
    setOpen(false)
    field.current?.focus()
  }
  return (
    <div className="tpk" role="group" aria-label={label} ref={wrap}>
      <button
        ref={field}
        type="button"
        className="tpt"
        aria-haspopup="dialog"
        aria-expanded={open}
        aria-label={`${label}: ${t.hour}:${pad(t.minute)}. Change the time`}
        onClick={() => setOpen(!open)}
        onKeyDown={(e) => {
          if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
            e.preventDefault()
            step(e.key === 'ArrowUp' ? 5 : -5)
          }
        }}
      >
        <Icon name="clock" size={15} />
        {t.hour}:{pad(t.minute)}
      </button>
      <span className="ampm">
        {[false, true].map((pm) => (
          <button key={String(pm)} type="button" className={t.pm === pm ? 'on' : ''} aria-pressed={t.pm === pm} onClick={() => set({ pm })}>
            {pm ? 'PM' : 'AM'}
          </button>
        ))}
      </span>
      {open && (
        <div className="tpop" role="dialog" aria-label={`${label} time`}>
          <span className="tpl" id={`${label}-h`}>Hour</span>
          <div className="tpg" role="group" aria-labelledby={`${label}-h`}>
            {HOURS.map((h) => (
              <button key={h} type="button" className={t.hour === h ? 'on' : ''} aria-pressed={t.hour === h} onClick={() => set({ hour: h })}>
                {h}
              </button>
            ))}
          </div>
          <span className="tpl" id={`${label}-m`}>Minutes</span>
          <div className="tpg" role="group" aria-labelledby={`${label}-m`}>
            {MINUTES.map((m) => (
              <button
                key={m}
                type="button"
                className={t.minute === m ? 'on' : ''}
                aria-pressed={t.minute === m}
                onClick={() => {
                  set({ minute: m })
                  close()
                }}
              >
                :{pad(m)}
              </button>
            ))}
          </div>
          <div className="tpf">
            <small>{fmtHM(value)}</small>
            <Button type="button" size="sm" variant="sec" onClick={close}>Done</Button>
          </div>
        </div>
      )}
    </div>
  )
}

function Day({ day, ranges, carry, onChange, onCopy, session, buffer }) {
  const name = NAME[day]
  const before = useRef(null) // what a day had before it was switched off
  const open = ranges.length > 0
  const next = nextRange(ranges, session)
  const issue = dayIssue(ranges, session, carry)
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
          {nextDay(r) && <span className="mu sm nxd">next day</span>}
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
          <Day key={d} day={d} ranges={weekly[d]} carry={carryInto(weekly, d)} session={session} buffer={buffer}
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
