import { useId, useState } from 'react'
import Icon from './Icon'
import { initials } from '../lib/format'

export function Button({ variant = 'pri', size, full, icon, busy, children, className = '', ...rest }) {
  const cls = ['btn', variant, size, full && 'full', className].filter(Boolean).join(' ')
  return (
    <button className={cls} disabled={busy || rest.disabled} {...rest}>
      {busy ? <span className="spin" aria-hidden="true" /> : icon && <Icon name={icon} size={18} />}
      {children}
    </button>
  )
}

export function Field({ label, hint, error, textarea, children, className = '', ...input }) {
  const id = useId()
  const Tag = textarea ? 'textarea' : 'input'
  return (
    <label className={`fld ${className}`} htmlFor={id}>
      <span>{label}</span>
      {children || <Tag id={id} className={`inp${textarea ? ' ta' : ''}`} aria-invalid={!!error} {...input} />}
      {error ? <small className="err">{error}</small> : hint && <small>{hint}</small>}
    </label>
  )
}

/** A password field with an eye button to show or hide what was typed. */
export function PasswordField({ label, hint, error, className = '', ...input }) {
  const id = useId()
  const [show, setShow] = useState(false)
  return (
    <label className={`fld ${className}`} htmlFor={id}>
      <span>{label}</span>
      <span className="pwd">
        <input id={id} className="inp" aria-invalid={!!error} {...input} type={show ? 'text' : 'password'} />
        <button
          type="button"
          className="pwd-eye"
          onClick={() => setShow((s) => !s)}
          aria-label={show ? 'Hide password' : 'Show password'}
          aria-pressed={show}
          title={show ? 'Hide password' : 'Show password'}
        >
          <Icon name={show ? 'eyeOff' : 'eye'} size={18} />
        </button>
      </span>
      {error ? <small className="err">{error}</small> : hint && <small>{hint}</small>}
    </label>
  )
}

export function Select({ label, options, hint, ...rest }) {
  const id = useId()
  return (
    <label className="fld" htmlFor={id}>
      <span>{label}</span>
      <select id={id} className="inp" {...rest}>
        <option value="">Choose…</option>
        {options.map((o) => (
          <option key={o} value={o}>
            {o}
          </option>
        ))}
      </select>
      {hint && <small>{hint}</small>}
    </label>
  )
}

export function Panel({ title, right, children, className = '' }) {
  return (
    <section className={`pnl ${className}`}>
      {(title || right) && (
        <div className="pnh">
          {title && <h3>{title}</h3>}
          {right}
        </div>
      )}
      {children}
    </section>
  )
}

export function Chip({ tone = '', children }) {
  return <span className={`chip ${tone}`}>{children}</span>
}

/** One number in a row of cards (`.tiles`). */
export function Tile({ n, label, sub }) {
  return (
    <div>
      <strong>{n}</strong>
      <span>{label}</span>
      {sub && <small>{sub}</small>}
    </div>
  )
}

export function Badge({ children }) {
  return (
    <span className="vb">
      <Icon name="check" size={14} />
      {children}
    </span>
  )
}

export function Avatar({ name, size = 40, color = '#e2def0', src }) {
  if (src) return <img className="avi" src={src} alt="" width={size} height={size} style={{ width: size, height: size, objectFit: 'cover' }} />
  return (
    <span className="avi" style={{ width: size, height: size, background: color, fontSize: Math.round(size / 2.7) }}>
      {initials(name)}
    </span>
  )
}

export function Alert({ tone = 'info', icon, children }) {
  return (
    <div className={`alert ${tone}`} role={tone === 'error' ? 'alert' : 'status'}>
      <Icon name={icon || (tone === 'error' ? 'alert' : tone === 'ok' ? 'check' : 'eye')} size={18} />
      <div>{children}</div>
    </div>
  )
}

export function Loading({ label = 'Loading…' }) {
  return (
    <div className="loading">
      <span className="spin" aria-hidden="true" />
      {label}
    </div>
  )
}

export function Tabs({ tabs, value, onChange, inline }) {
  return (
    <div className={`wtabs${inline ? ' inl' : ''}`} role="tablist">
      {tabs.map((t) => (
        <button
          key={t.value}
          role="tab"
          aria-selected={t.value === value}
          className={t.value === value ? 'on' : ''}
          onClick={() => onChange(t.value)}
        >
          {t.label}
          {t.count != null && <b>{t.count}</b>}
        </button>
      ))}
    </div>
  )
}

export function Timeline({ steps, horizontal }) {
  return (
    <div className={`vt${horizontal ? ' h' : ''}`}>
      {steps.map((s) => (
        <div key={s.title} className={s.state}>
          <i>{s.state === 'done' && <Icon name="check" size={14} />}</i>
          <div>
            <strong>{s.title}</strong>
            {s.sub && <small>{s.sub}</small>}
          </div>
        </div>
      ))}
    </div>
  )
}

export function Modal({ title, onClose, wide, children }) {
  return (
    <div className="mdl" role="dialog" aria-modal="true" aria-label={title} onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className={`mbox${wide ? ' wide' : ''}`}>
        <div className="pnh">
          <h3>{title}</h3>
          <button className="ib" onClick={onClose} aria-label="Close">
            <Icon name="x" />
          </button>
        </div>
        {children}
      </div>
    </div>
  )
}
