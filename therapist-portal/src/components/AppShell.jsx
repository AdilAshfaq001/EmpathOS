import { Suspense, useEffect, useState } from 'react'
import { Link, NavLink, Outlet, useLocation } from 'react-router'
import Bell from './Bell'
import Icon, { Logo } from './Icon'
import { Alert, Avatar, Loading } from './ui'
import { usePhoto } from '../lib/photo'
import { LOADS } from '../lib/loads'
import { NotificationsContext, useNotifications } from '../lib/notifications'
import { preload, preloadOn } from '../lib/useCached'
import SignOutModal from './SignOutModal'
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
// Pages whose data starts loading when the pointer rests on their link.
const NAV_LOADS = { '/clients': LOADS.clients, '/notebooks': LOADS.notebooks, '/reliability': LOADS.reliability }
// How long after the portal opens the likely next pages start loading, so the first page comes first.
const WARM_UP_MS = 1500

const ADMIN_NAV = [
  ['/admin', 'file', 'Review queue'],
  ['/admin/therapists', 'users', 'Therapists'],
  ['/admin/audit', 'list', 'Audit log'],
  ['/admin/settings', 'lock', 'Account and security'],
]

const SIDE_KEY = 'empathos.sidebar'

/** The sidebar's collapsed state, remembered in this browser. */
function useCollapsed() {
  const [collapsed, set] = useState(() => {
    try {
      return window.localStorage.getItem(SIDE_KEY) === 'collapsed'
    } catch {
      return false
    }
  })
  const toggle = () =>
    set((c) => {
      try {
        window.localStorage.setItem(SIDE_KEY, c ? 'open' : 'collapsed')
      } catch {
        // private mode: the choice lasts for this visit only
      }
      return !c
    })
  return [collapsed, toggle]
}

/** Why clients can't send new requests right now, on the pages about bookings. */
function BookingNotice({ t, now }) {
  const { pathname } = useLocation()
  const paused = suspension(t, now)
  let text = null
  if (!['/dashboard', '/appointments', '/profile'].includes(pathname)) return null
  if (t.licenseExpired)
    text = (
      <>
        <strong>Your PMDC registration has expired, so your profile is hidden.</strong> Sessions already booked still go
        ahead. <Link to="/settings">{t.renewalWaiting ? 'See your renewal' : 'Send the renewed one'}</Link>
      </>
    )
  else if (paused)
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
  return text && <div className="wbn"><Alert tone={paused || t.licenseExpired ? 'error' : 'warn'} icon="alert">{text}</Alert></div>
}

export default function AppShell({ admin }) {
  const s = useSession()
  const verified = s.therapist?.verificationStatus === 'Verified'
  // One live subscription shared by the dashboard and appointments pages.
  const appts = useTherapistAppointments(s.user?.uid, !admin && verified)
  const notes = useNotifications(admin ? null : s.user?.uid)
  const now = useNow(60000)
  const warm = !admin && verified
  useEffect(() => {
    if (!warm) return undefined
    const t = setTimeout(() => Object.values(NAV_LOADS).forEach((l) => preload(...l)), WARM_UP_MS)
    return () => clearTimeout(t)
  }, [warm])
  const requests = toAnswer(appts.rows, now)
  const items = admin ? ADMIN_NAV : THERAPIST_NAV
  const name = admin ? s.user?.displayName || 'Admin' : s.therapist?.profile?.fullName || ''
  const photo = usePhoto(admin ? null : s.therapist?.id, s.therapist?.photoVersion)
  const sub = admin ? 'Verification team' : PROFESSION[s.therapist?.profession]?.label || ''
  const [collapsed, toggle] = useCollapsed()
  const [askOut, setAskOut] = useState(false)

  return (
    <div className={`shell${collapsed ? ' slim' : ''}`}>
      <aside className="ws">
        <div className="wlogo">
          <Logo size={28} />
          <span>EmpathOS</span>
          {admin && <em>Admin</em>}
          <button
            className="ib wtog"
            onClick={toggle}
            aria-expanded={!collapsed}
            aria-label={collapsed ? 'Expand sidebar' : 'Collapse sidebar'}
            title={collapsed ? 'Expand sidebar' : 'Collapse sidebar'}
          >
            <Icon name="panel" size={18} />
          </button>
        </div>
        <nav>
          {items.map(([to, icon, label]) => {
            const locked = !admin && !verified && !['/profile', '/settings'].includes(to)
            return locked ? (
              <span key={to} className="navl locked" title={`${label}: available once you're verified`}>
                <Icon name={icon} size={19} />
                <span>{label}</span>
                <Icon name="lock" size={14} className="mu" />
              </span>
            ) : (
              <NavLink
                key={to}
                to={to}
                end={to === '/admin'}
                title={collapsed ? label : undefined}
                className={({ isActive }) => `navl${isActive ? ' on' : ''}`}
                {...(!admin && NAV_LOADS[to] ? preloadOn(...NAV_LOADS[to]) : {})}
              >
                <Icon name={icon} size={19} />
                <span>{label}</span>
                {to === '/appointments' && requests > 0 && <b className="nb" aria-label={`${requests} to answer`}>{requests}</b>}
              </NavLink>
            )
          })}
          {!admin && !verified && (
            <NavLink to="/onboarding/status" title={collapsed ? 'Verification' : undefined} className={({ isActive }) => `navl${isActive ? ' on' : ''}`}>
              <Icon name="shield" size={19} />
              <span>Verification</span>
            </NavLink>
          )}
        </nav>
        <div className="wsf">
          <Link
            className="wsfme"
            to={admin ? '/admin/settings' : '/profile'}
            title={admin ? 'Account and security' : 'Your profile'}
            aria-label={`${name || 'You'}: open ${admin ? 'account and security' : 'your profile'}`}
          >
            <Avatar name={name} size={34} color={admin ? '#e5ded3' : '#ece9f7'} src={admin ? null : photo} />
            <span>
              <strong>{name}</strong>
              <small>{sub}</small>
            </span>
          </Link>
          <button className="ib" onClick={() => setAskOut(true)} title="Sign out" aria-label="Sign out">
            <Icon name="out" size={18} />
          </button>
        </div>
      </aside>
      <main className="wm">
        {!admin && verified && <BookingNotice t={s.therapist} now={now} />}
        <NotificationsContext.Provider value={admin ? null : notes}>
          <Suspense fallback={<Loading />}>
            <Outlet context={{ appts }} />
          </Suspense>
        </NotificationsContext.Provider>
      </main>
      {askOut && <SignOutModal onClose={() => setAskOut(false)} />}
    </div>
  )
}

/** A small sign that the page shows what was last loaded while the fresh copy comes in. */
export function Updating({ on }) {
  return (
    <span className={`upd${on ? ' on' : ''}`} role="status" aria-live="polite">
      {on && (
        <>
          <span className="spin" aria-hidden="true" />
          Updating…
        </>
      )}
    </span>
  )
}

export function PageHeader({ title, crumb, sub, right, updating }) {
  return (
    <header className="wt">
      <div>
        {crumb && <small>{crumb}</small>}
        <div className="wth">
          <h2>{title}</h2>
          {updating !== undefined && <Updating on={updating} />}
        </div>
        {sub && <p>{sub}</p>}
      </div>
      <div className="wtr">{right}<Bell /></div>
    </header>
  )
}
