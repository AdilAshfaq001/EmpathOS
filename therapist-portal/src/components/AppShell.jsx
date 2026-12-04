import { Suspense } from 'react'
import { NavLink, Outlet } from 'react-router'
import Icon, { Logo } from './Icon'
import { Avatar, Loading } from './ui'
import { useSession } from '../auth/session'
import { PROFESSION } from '../lib/format'
import { S, useNow, useTherapistAppointments } from '../lib/appointments'

const THERAPIST_NAV = [
  ['/dashboard', 'grid', 'Dashboard'],
  ['/appointments', 'cal', 'Appointments'],
  ['/clients', 'users', 'Clients'],
  ['/notebooks', 'book', 'Notebooks'],
  ['/profile', 'user', 'Profile and availability'],
  ['/settings', 'lock', 'Account and security'],
]
const ADMIN_NAV = [
  ['/admin', 'file', 'Review queue'],
  ['/admin/therapists', 'users', 'Therapists'],
  ['/admin/audit', 'list', 'Audit log'],
  ['/admin/settings', 'lock', 'Account and security'],
]

export default function AppShell({ admin }) {
  const s = useSession()
  const verified = s.therapist?.verificationStatus === 'Verified'
  // One live subscription shared by the dashboard and appointments pages.
  const appts = useTherapistAppointments(s.user?.uid, !admin && verified)
  const now = useNow(60000)
  const requests = (appts.rows || []).filter((a) => a.status === S.PENDING && a.start > now).length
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
                {to === '/appointments' && requests > 0 && <b className="nb" aria-label={`${requests} booking requests`}>{requests}</b>}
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
        <Suspense fallback={<Loading />}>
          <Outlet context={{ appts }} />
        </Suspense>
      </main>
    </div>
  )
}

export function PageHeader({ title, crumb, right }) {
  return (
    <header className="wt">
      <div>
        {crumb && <small>{crumb}</small>}
        <h2>{title}</h2>
      </div>
      <div className="wtr">{right}</div>
    </header>
  )
}
