import { lazy } from 'react'
import { Navigate, Outlet, Route, Routes, useOutletContext } from 'react-router'
import { homeFor, useSession } from './auth/session'
import AppShell from './components/AppShell'
import AuthLayout from './components/AuthLayout'
import { Alert, Button, Loading } from './components/ui'
import Forgot from './pages/auth/Forgot'
import Join from './pages/auth/Join'
import MfaSetup from './pages/auth/MfaSetup'
import MfaVerify from './pages/auth/MfaVerify'
import SignIn from './pages/auth/SignIn'
import VerifyEmail from './pages/auth/VerifyEmail'
import Credentials from './pages/onboarding/Credentials'
import Status from './pages/onboarding/Status'
import Settings from './pages/Settings'
import Appointments from './pages/therapist/Appointments'
import Dashboard from './pages/therapist/Dashboard'
import Profile from './pages/therapist/Profile'
import Reliability from './pages/therapist/Reliability'
// Heavier screens (video, rich-text editor) load on first use.
const SessionRoom = lazy(() => import('./pages/therapist/SessionRoom'))
const Notebooks = lazy(() => import('./pages/therapist/Notebooks'))
const Notebook = lazy(() => import('./pages/therapist/Notebook'))
const Templates = lazy(() => import('./pages/therapist/Templates'))
const Clients = lazy(() => import('./pages/therapist/Clients'))
const Client = lazy(() => import('./pages/therapist/Client'))
import Audit from './pages/admin/Audit'
import Case from './pages/admin/Case'
import Queue from './pages/admin/Queue'
import Renewal from './pages/admin/Renewal'
import Therapists from './pages/admin/Therapists'

function AccountProblem() {
  const s = useSession()
  return (
    <AuthLayout>
      <div className="stack">
        <h2>We couldn't load your account</h2>
        <Alert tone="error">Your therapist record is missing or couldn't be read. Contact the EmpathOS team.</Alert>
        <Button full variant="sec" onClick={() => s.signOut()}>Sign out</Button>
      </div>
    </AuthLayout>
  )
}

/**
 * Render child routes only when `allow(session)` holds; otherwise send the person where they belong.
 * Passes the parent outlet's context through (AppShell shares the appointments with its pages).
 */
function Guard({ allow }) {
  const s = useSession()
  const context = useOutletContext()
  if (s.loading) return <Loading label="Loading EmpathOS…" />
  return allow(s) ? <Outlet context={context} /> : <Navigate to={homeFor(s)} replace />
}

const signedOut = (s) => !s.user || !s.isStaff
const needsEmail = (s) => s.user && s.isStaff && !s.emailVerified
const needsMfa = (s) => s.user && s.isStaff && s.emailVerified && !s.mfa
const therapist = (s) => s.role === 'therapist' && s.emailVerified && s.mfa && !!s.therapist
const editingCredentials = (s) =>
  therapist(s) && s.therapist.verificationStatus === 'Draft'
const verified = (s) => therapist(s) && s.therapist.verificationStatus === 'Verified'
const admin = (s) => s.role === 'admin' && s.emailVerified && s.mfa

export default function App() {
  return (
    <Routes>
      <Route element={<Guard allow={signedOut} />}>
        <Route path="/signin" element={<SignIn />} />
        <Route path="/join" element={<Join />} />
        <Route path="/forgot" element={<Forgot />} />
      </Route>

      <Route element={<Guard allow={needsEmail} />}>
        <Route path="/verify-email" element={<VerifyEmail />} />
      </Route>

      <Route element={<Guard allow={needsMfa} />}>
        <Route path="/2fa" element={<MfaVerify />} />
        <Route path="/2fa/setup" element={<MfaSetup />} />
      </Route>

      <Route element={<Guard allow={editingCredentials} />}>
        <Route path="/onboarding/credentials" element={<Credentials />} />
      </Route>

      {/* Therapist workspace. Profile and settings are open before verification (section 3.14). */}
      <Route element={<Guard allow={therapist} />}>
        <Route element={<AppShell />}>
          <Route path="/onboarding/status" element={<Status />} />
          <Route path="/settings" element={<Settings />} />
          <Route path="/profile" element={<Profile />} />
          <Route element={<Guard allow={verified} />}>
            <Route path="/dashboard" element={<Dashboard />} />
            <Route path="/appointments" element={<Appointments />} />
            <Route path="/reliability" element={<Reliability />} />
            <Route path="/session/:aid" element={<SessionRoom />} />
            <Route path="/clients" element={<Clients />} />
            <Route path="/clients/:uid" element={<Client />} />
            <Route path="/notebooks" element={<Notebooks />} />
            <Route path="/notebooks/templates" element={<Templates />} />
            <Route path="/notebooks/:nid" element={<Notebook />} />
          </Route>
        </Route>
      </Route>

      <Route element={<Guard allow={admin} />}>
        <Route element={<AppShell admin />}>
          <Route path="/admin" element={<Queue />} />
          <Route path="/admin/cases/:tid" element={<Case />} />
          <Route path="/admin/renewals/:tid" element={<Renewal />} />
          <Route path="/admin/therapists" element={<Therapists />} />
          <Route path="/admin/audit" element={<Audit />} />
          <Route path="/admin/settings" element={<Settings />} />
        </Route>
      </Route>

      <Route element={<Guard allow={(s) => s.role === 'therapist' && s.mfa && !s.therapist} />}>
        <Route path="/account-problem" element={<AccountProblem />} />
      </Route>

      <Route path="*" element={<Guard allow={() => false} />} />
    </Routes>
  )
}
