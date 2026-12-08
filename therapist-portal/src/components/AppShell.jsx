import { Suspense } from 'react'
import { Link, NavLink, Outlet, useLocation } from 'react-router'
import Icon, { Logo } from './Icon'
import { Alert, Avatar, Loading } from './ui'
import { useSession } from '../auth/session'
import { PROFESSION, fmtDate } from '../lib/format'
import { agreedToRules, suspension, toAnswer, useNow, useTherapistAppointments } from '../lib/appointments'

const THERAPIST_NAV = [
  ['/dashboard', 'grid', 'Dashboard'],
  ['/appointments', 'cal', 'Appointments'],
  ['/clients', 'users', 'Clients'],
  ['/notebooks', 'book', 'Notebooks'],
  ['/reliability', 'shield', 'Reliability'],
  ['/profile', 'user', 'Profile and availability'],
  ['/settings', 'lock', 'Account and security'],
]
const ADMIN_NAV = [
  ['/admin', 'file', 'Review queue'],
  ['/admin/therapists', 'users', 'Therapists'],
  ['/admin/audit', 'list', 'Audit log'],
  ['/admin/settings', 'lock', 'Account and security'],
]

/** Why clients can't send new requests right now, on the pages about bookings. */
function BookingNotice({ t, now }) {
  const { pathname } = useLocation()
  const paused = suspension(t, now)
  let text = null
  if (!['/dashboard', '/appointments', '/profile'].includes(pathname)) return null
  if (paused)
    text = (
      <>
        <strong>{paused.permanent ? "You can't take new bookings any more." : `You can't take new bookings until ${fmtDate(paused.until)}.`}</strong>{' '}
        Sessions already booked still go ahead. <Link to="/reliability">See why</Link>
      </>
    )
  else if (t.published && !agreedToRules(t))
    text = (
      <>
        <strong>You aren't getting new requests yet.</strong> Booking has new rules.{' '}
        <Link to="/reliability?tab=rules">Read and agree to them</Link> to take bookings again.
      </>
    )
  else if (t.published && !t.profile?.sessionFee)
    text = (
      <>
        <strong>You aren't getting new requests yet.</strong> Clients now pay in the app, so{' '}
        <Link to="/profile">add your session fee</Link> first.
      </>
    )
  return text && <div className="wbn"><Alert tone={paused ? 'error' : 'warn'} icon="alert">{text}</Alert></div>
}

export default function AppShell({ admin }) {
  const s = useSession()
  const verified = s.therapist?.verificationStatus === 'Verified'
  // One live subscription shared by the dashboard and appointments pages.
  const appts = useTherapistAppointments(s.user?.uid, !admin && verified)
  const now = useNow(60000)
  const requests = toAnswer(appts.rows, now)
  const items = admin ? ADMIN_NAV : THERAPIST_NAV
  const name = admin ? s.user?.displayName || 'Admin' : s.therapist?.profile?.fullName || ''
  const sub = admin ? 'Verification team' : PROFESSION[s.therapist?.profession]?.label || ''

  return (
    <div className="shell">
      <aside className="ws">
        <div className="wlogo">
          <Logo size={28} />
          <span>EmpathOS</span>
          {admin && <em>Admin</em>}
        </div>
        <nav>
          {items.map(([to, icon, label]) => {
            const locked = !admin && !verified && !['/profile', '/settings'].includes(to)
            return locked ? (
              <span key={to} className="navl locked" title="Available once you're verified">
                <Icon name={icon} size={19} />
                <span>{label}</span>
                <Icon name="lock" size={14} className="mu" />
              </span>
            ) : (
              <NavLink key={to} to={to} end={to === '/admin'} className={({ isActive }) => `navl${isActive ? ' on' : ''}`}>
                <Icon name={icon} size={19} />
                <span>{label}</span>
                {to === '/appointments' && requests > 0 && <b className="nb" aria-label={`${requests} to answer`}>{requests}</b>}
              </NavLink>
            )
          })}
          {!admin && !verified && (
            <NavLink to="/onboarding/status" className={({ isActive }) => `navl${isActive ? ' on' : ''}`}>
              <Icon name="shield" size={19} />
              <span>Verification</span>
            </NavLink>
          )}
        </nav>
        <div className="wsf">
          <Avatar name={name} size={34} color={admin ? '#e5ded3' : '#e2def0'} />
          <div>
            <strong>{name}</strong>
            <small>{sub}</small>
          </div>
          <button className="ib" onClick={() => s.signOut()} title="Sign out" aria-label="Sign out">
            <Icon name="out" size={18} />
          </button>
        </div>
      </aside>
      <main className="wm">
        {!admin && verified && <BookingNotice t={s.therapist} now={now} />}
        <Suspense fallback={<Loading />}>
          <Outlet context={{ appts }} />
        </Suspense>
      </main>
    </div>
  )
}

export function PageHeader({ title, crumb, sub, right }) {
  return (
    <header className="wt">
      <div>
        {crumb && <small>{crumb}</small>}
        <h2>{title}</h2>
        {sub && <p>{sub}</p>}
      </div>
      <div className="wtr">{right}</div>
    </header>
  )
}
