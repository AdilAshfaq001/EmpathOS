import { useState } from 'react'
import { api } from './api'

/** Accept/reject/cancel/complete/no-show all go through the API; the list updates by itself. */
export function useAppointmentAction() {
  const [busy, setBusy] = useState('')
  const [error, setError] = useState('')
  async function run(a, action, body) {
    setBusy(`${a.id}:${action}`)
    setError('')
    try {
      await api(`/appointments/${a.id}/${action}`, { method: 'POST', body: body || {} })
      return true
    } catch (e) {
      setError(e.message)
      return false
    } finally {
      setBusy('')
    }
  }
  return { busy, error, setError, run, isBusy: (a, action) => busy === `${a.id}:${action}` }
}
