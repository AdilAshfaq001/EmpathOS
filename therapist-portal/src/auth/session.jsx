import { createContext, useCallback, useContext, useEffect, useState } from 'react'
import { onIdTokenChanged, signOut as fbSignOut } from 'firebase/auth'
import { doc, onSnapshot } from 'firebase/firestore'
import { auth, db } from '../firebase'
import { clearCached } from '../lib/useCached'

const SessionContext = createContext(null)
const IDLE_MS = 15 * 60 * 1000 // design doc 3.1: portal sessions time out after 15 minutes idle
const STAFF = ['therapist', 'admin']

export function SessionProvider({ children }) {
  const [state, setState] = useState({ loading: true, user: null, role: '', mfa: false, emailVerified: false })
  const [therapist, setTherapist] = useState({ uid: null, data: null }) // snapshot keyed by uid
  const [notice, setNotice] = useState('')

  useEffect(() => {
    let last = null
    return onIdTokenChanged(auth, async (user) => {
      if ((user?.uid || null) !== last) clearCached() // signed out, or someone else
      last = user?.uid || null
      if (!user) {
        setState({ loading: false, user: null, role: '', mfa: false, emailVerified: false })
        return
      }
      const { claims } = await user.getIdTokenResult()
      setState({
        loading: false,
        user,
        role: claims.role || '',
        mfa: claims.mfa === true,
        emailVerified: claims.email_verified === true || user.emailVerified,
      })
    })
  }, [])

  // The therapist document drives onboarding status. Rules need the mfa claim to read it.
  const uid = state.user?.uid
  const canReadTherapist = state.role === 'therapist' && state.mfa
  useEffect(() => {
    if (!canReadTherapist) return undefined
    return onSnapshot(
      doc(db, 'therapists', uid),
      (snap) => setTherapist({ uid, data: snap.exists() ? { id: snap.id, ...snap.data() } : null }),
      () => setTherapist({ uid, data: null }),
    )
  }, [uid, canReadTherapist])
  const therapistData = canReadTherapist && therapist.uid === uid ? therapist.data : null
  const therapistLoading = canReadTherapist && therapist.uid !== uid

  const signOut = useCallback(async (message = '') => {
    setNotice(message)
    await fbSignOut(auth)
  }, [])

  // Idle timeout
  useEffect(() => {
    if (!uid) return undefined
    let timer
    const reset = () => {
      clearTimeout(timer)
      timer = setTimeout(() => signOut('You were signed out after 15 minutes without activity.'), IDLE_MS)
    }
    const events = ['mousemove', 'keydown', 'click', 'scroll', 'touchstart']
    events.forEach((e) => window.addEventListener(e, reset, { passive: true }))
    reset()
    return () => {
      clearTimeout(timer)
      events.forEach((e) => window.removeEventListener(e, reset))
    }
  }, [uid, signOut])

  /** Re-read the account (e.g. after the email link was clicked). Returns whether the email is verified now. */
  const refresh = useCallback(async () => {
    const user = auth.currentUser
    if (!user) return false
    await user.reload()
    await user.getIdToken(true) // triggers onIdTokenChanged with fresh claims
    return auth.currentUser?.emailVerified === true
  }, [])

  const value = {
    ...state,
    loading: state.loading || therapistLoading,
    therapist: therapistData,
    isStaff: STAFF.includes(state.role),
    notice,
    clearNotice: () => setNotice(''),
    signOut,
    refresh,
  }
  return <SessionContext.Provider value={value}>{children}</SessionContext.Provider>
}

// eslint-disable-next-line react-refresh/only-export-components
export function useSession() {
  return useContext(SessionContext)
}

/** Where a signed-in person should be right now (onboarding gate). */
// eslint-disable-next-line react-refresh/only-export-components
export function homeFor(s) {
  if (!s.user) return '/signin'
  if (!s.isStaff) return '/signin'
  if (!s.emailVerified) return '/verify-email'
  if (!s.mfa) return '/2fa'
  if (s.role === 'admin') return '/admin'
  if (!s.therapist) return '/account-problem'
  const status = s.therapist?.verificationStatus
  if (status === 'Verified') return '/dashboard'
  if (status === 'Draft') return '/onboarding/credentials'
  // Needs more information: they update it in the portal's Verification tab
  return '/onboarding/status'
}
