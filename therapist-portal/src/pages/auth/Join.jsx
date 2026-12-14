import { useState } from 'react'
import { Link } from 'react-router'
import { sendEmailVerification, signInWithEmailAndPassword } from 'firebase/auth'
import { auth } from '../../firebase'
import AuthLayout from '../../components/AuthLayout'
import Icon from '../../components/Icon'
import { Alert, Button, Field, PasswordField } from '../../components/ui'
import { api } from '../../lib/api'

const TRACKS = [
  { value: 'clinical_psychologist', icon: 'file', title: 'Clinical psychologist', sub: 'Degree verified with HEC' },
  { value: 'psychiatrist', icon: 'shield', title: 'Psychiatrist', sub: 'License verified with PMDC' },
]

// Same rule as the API (api/app/routers/therapists.py PHONE_RE): digits and spaces, an optional leading +.
const PHONE_RE = /^\+?[\d ]{10,16}$/

/** Keep only what a phone number can hold while typing: a leading +, digits and spaces. */
const phoneChars = (v) => v.replace(/[^\d +]/g, '').replace(/(?!^)\+/g, '').slice(0, 16)

function phoneError(v) {
  const t = v.trim()
  if (!t) return ''
  const digits = t.replace(/\D/g, '').length
  if (digits < 10) return 'Enter the full number, at least 10 digits.'
  if (!PHONE_RE.test(t)) return 'Use digits and spaces only, with an optional + at the start.'
  return ''
}

export default function Join() {
  const [f, setF] = useState({ fullName: '', email: '', phone: '', password: '', profession: 'clinical_psychologist' })
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [phoneTouched, setPhoneTouched] = useState(false)
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value })
  const phoneProblem = phoneError(f.phone)

  async function submit(e) {
    e.preventDefault()
    setError('')
    if (phoneProblem) {
      setPhoneTouched(true)
      return setError('Check your phone number.')
    }
    if (f.password.length < 12) return setError('Use a password of at least 12 characters.')
    setBusy(true)
    try {
      await api('/therapists/register', { method: 'POST', body: f, auth: false })
      const cred = await signInWithEmailAndPassword(auth, f.email, f.password)
      await sendEmailVerification(cred.user)
      // The route guard moves to /verify-email once the session updates.
    } catch (err) {
      setError(err.message)
      setBusy(false)
    }
  }

  return (
    <AuthLayout>
      <form onSubmit={submit} className="stack marks">
        <h2>Join as a therapist</h2>
        <p className="wp">Create your account. You'll verify your credentials next.</p>
        <p className="wp sm reqnote" aria-hidden="true">Fields marked <b>*</b> are required.</p>
        {error && <Alert tone="error">{error}</Alert>}
        <Field label="Full name" value={f.fullName} onChange={set('fullName')} required minLength={3} autoComplete="name" placeholder="Dr. Ayesha Khan" />
        <Field label="Work email" type="email" value={f.email} onChange={set('email')} required autoComplete="email" />
        <Field
          label="Phone"
          type="tel"
          inputMode="tel"
          value={f.phone}
          onChange={(e) => setF({ ...f, phone: phoneChars(e.target.value) })}
          onBlur={() => setPhoneTouched(true)}
          required
          autoComplete="tel"
          placeholder="+92 300 1234567"
          error={phoneTouched ? phoneProblem : ''}
          hint="Only the verification team sees this."
        />
        <PasswordField label="Password" value={f.password} onChange={set('password')} required minLength={12} autoComplete="new-password" hint="At least 12 characters" />
        <div className="fld">
          <span>I am a</span>
          <div className="trk" role="radiogroup">
            {TRACKS.map((t) => (
              <button
                type="button"
                key={t.value}
                role="radio"
                aria-checked={f.profession === t.value}
                className={f.profession === t.value ? 'on' : ''}
                onClick={() => setF({ ...f, profession: t.value })}
              >
                <Icon name={t.icon} size={22} />
                <strong>{t.title}</strong>
                <small>{t.sub}</small>
              </button>
            ))}
          </div>
          <small>Only PMDC-registered psychiatrists and HEC-attested clinical psychologists can join.</small>
        </div>
        <Button full busy={busy}>Create account</Button>
        <p className="wp sm c">
          Already registered? <Link to="/signin">Sign in</Link>
        </p>
      </form>
    </AuthLayout>
  )
}
