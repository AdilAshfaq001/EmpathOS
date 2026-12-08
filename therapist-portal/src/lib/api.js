import { auth } from '../firebase'

// 127.0.0.1, not localhost: Windows tries IPv6 first, which adds 200 ms to each new connection.
const BASE = import.meta.env.VITE_API_URL || 'http://127.0.0.1:8000'

export class ApiError extends Error {
  constructor(message, status) {
    super(message)
    this.status = status
  }
}

function messageFrom(detail, status) {
  if (typeof detail === 'string') return detail
  if (Array.isArray(detail) && detail.length) {
    // FastAPI validation errors: [{loc, msg}]
    return detail
      .map((d) => String(d.msg || '').replace(/^Value error, /, ''))
      .filter(Boolean)
      .join(' ')
  }
  if (status === 0) return "Can't reach the EmpathOS server. Check your connection and try again."
  return 'Something went wrong. Please try again.'
}

/**
 * Call the FastAPI backend with the signed-in user's Firebase ID token.
 * Options: method, body (JSON), form (FormData), auth (default true), raw (return Response),
 * fresh (force a new ID token, e.g. right after email verification).
 */
export async function api(path, { method = 'GET', body, form, auth: withAuth = true, raw = false, fresh = false } = {}) {
  const headers = {}
  if (withAuth) {
    const user = auth.currentUser
    if (!user) throw new ApiError('Please sign in again.', 401)
    headers.Authorization = `Bearer ${await user.getIdToken(fresh)}`
  }
  let payload
  if (form) payload = form
  else if (body !== undefined) {
    headers['Content-Type'] = 'application/json'
    payload = JSON.stringify(body)
  }

  let res
  try {
    res = await fetch(BASE + path, { method, headers, body: payload })
  } catch {
    throw new ApiError(messageFrom(null, 0), 0)
  }
  if (!res.ok) {
    let detail = null
    try {
      detail = (await res.json()).detail
    } catch {
      /* not JSON */
    }
    throw new ApiError(messageFrom(detail, res.status), res.status)
  }
  if (raw) return res
  if (res.status === 204) return null
  return res.json()
}
