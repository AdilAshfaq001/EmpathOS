import { useId, useState } from 'react'
import Icon from './Icon'

/** Chips with free typing (Enter or comma adds) and one-click suggestions. */
export default function TagInput({ label, value, onChange, suggestions = [], max = 8, hint, placeholder }) {
  const id = useId()
  const [text, setText] = useState('')
  const has = (t) => value.some((v) => v.toLowerCase() === t.toLowerCase())
  const full = value.length >= max

  function add(raw) {
    const t = raw.replace(/\s+/g, ' ').trim().slice(0, 30)
    if (t && !has(t) && !full) onChange([...value, t])
    setText('')
  }

  return (
    <div className="fld">
      <label htmlFor={id}>{label}</label>
      <div className="tagbox">
        {value.map((t) => (
          <span key={t} className="tag">
            {t}
            <button type="button" aria-label={`Remove ${t}`} onClick={() => onChange(value.filter((v) => v !== t))}>
              <Icon name="x" size={12} />
            </button>
          </span>
        ))}
        {!full && (
          <input
            id={id}
            value={text}
            placeholder={value.length ? '' : placeholder}
            onChange={(e) => (e.target.value.endsWith(',') ? add(e.target.value.slice(0, -1)) : setText(e.target.value))}
            onKeyDown={(e) => {
              if (e.key === 'Enter') {
                e.preventDefault()
                add(text)
              } else if (e.key === 'Backspace' && !text && value.length) onChange(value.slice(0, -1))
            }}
            onBlur={() => text && add(text)}
          />
        )}
      </div>
      {suggestions.some((s) => !has(s)) && !full && (
        <div className="sugg">
          {suggestions
            .filter((s) => !has(s))
            .map((s) => (
              <button type="button" key={s} onClick={() => add(s)}>
                <Icon name="plus" size={12} />
                {s}
              </button>
            ))}
        </div>
      )}
      <small>{hint || `Up to ${max}.`}</small>
    </div>
  )
}
