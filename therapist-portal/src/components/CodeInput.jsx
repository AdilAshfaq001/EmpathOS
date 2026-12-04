import { useRef } from 'react'

/** Six single-digit boxes for authenticator codes; supports paste. */
export default function CodeInput({ value, onChange, onComplete, autoFocus = true }) {
  const refs = useRef([])
  const digits = Array.from({ length: 6 }, (_, i) => value[i] || '')

  function setAt(i, ch) {
    const next = digits.slice()
    next[i] = ch
    const v = next.join('').slice(0, 6)
    onChange(v)
    if (v.length === 6 && onComplete) onComplete(v)
  }

  function onKey(i, e) {
    if (e.key === 'Backspace' && !digits[i] && i > 0) {
      refs.current[i - 1]?.focus()
      setAt(i - 1, '')
      e.preventDefault()
    }
  }

  function onInput(i, e) {
    const raw = e.target.value.replace(/\D/g, '')
    if (raw.length > 1) {
      // paste
      const v = raw.slice(0, 6)
      onChange(v)
      refs.current[Math.min(v.length, 5)]?.focus()
      if (v.length === 6 && onComplete) onComplete(v)
      return
    }
    setAt(i, raw)
    if (raw && i < 5) refs.current[i + 1]?.focus()
  }

  return (
    <div className="otp" role="group" aria-label="6-digit code">
      {digits.map((d, i) => (
        <input
          key={i}
          ref={(el) => (refs.current[i] = el)}
          value={d}
          inputMode="numeric"
          autoComplete={i === 0 ? 'one-time-code' : 'off'}
          maxLength={6}
          autoFocus={autoFocus && i === 0}
          aria-label={`Digit ${i + 1}`}
          onChange={(e) => onInput(i, e)}
          onKeyDown={(e) => onKey(i, e)}
        />
      ))}
    </div>
  )
}
