import { useContext, useEffect, useRef, useState } from 'react'
import { useNavigate } from 'react-router'
import { timeAgo } from '../lib/format'
import { NotificationsContext, describe, markAllRead, markRead } from '../lib/notifications'
import Icon from './Icon'

/** The bell on every page of the therapist's workspace: how many are unread, and the newest ones. */
export default function Bell() {
  const state = useContext(NotificationsContext)
  const [open, setOpen] = useState(false)
  const box = useRef(null)
  const nav = useNavigate()

  useEffect(() => {
    if (!open) return undefined
    const away = (e) => !box.current?.contains(e.target) && setOpen(false)
    const esc = (e) => e.key === 'Escape' && setOpen(false)
    document.addEventListener('mousedown', away)
    document.addEventListener('keydown', esc)
    return () => {
      document.removeEventListener('mousedown', away)
      document.removeEventListener('keydown', esc)
    }
  }, [open])

  if (!state) return null // the admin console has no notifications
  const rows = state.rows || []
  const unread = rows.filter((n) => !n.read).length
  const go = (n, to) => {
    if (!n.read) markRead(n.id)
    setOpen(false)
    nav(to)
  }
  return (
    <div className="bell" ref={box}>
      <button
        type="button"
        className="ib"
        aria-label={unread ? `Notifications, ${unread} unread` : 'Notifications'}
        title="Notifications"
        aria-expanded={open}
        aria-haspopup="dialog"
        onClick={() => setOpen((o) => !o)}
      >
        <Icon name="bell" size={20} />
        {unread > 0 && <b aria-hidden="true">{unread > 9 ? '9+' : unread}</b>}
      </button>
      {open && (
        <div className="bellp" role="dialog" aria-label="Notifications">
          <div className="bellh">
            <strong>Notifications</strong>
            {unread > 0 && <button type="button" className="lnk" onClick={() => markAllRead(rows)}>Mark all as read</button>}
          </div>
          {state.error ? (
            <p className="wp sm">Couldn't load your notifications. Refresh the page to try again.</p>
          ) : !state.rows ? (
            <p className="wp sm">Loading…</p>
          ) : rows.length === 0 ? (
            <p className="wp sm">Nothing yet. Requests, payments and changes to your sessions show up here.</p>
          ) : (
            <ul>
              {rows.map((n) => {
                const d = describe(n)
                return (
                  <li key={n.id}>
                    <button type="button" className={n.read ? '' : 'new'} onClick={() => go(n, d.to)}>
                      <Icon name={d.icon} size={17} />
                      <span>
                        <strong>{d.title}</strong>
                        {d.text && <small>{d.text}</small>}
                        <em>{timeAgo(n.at)} ago{n.read ? '' : ' · unread'}</em>
                      </span>
                    </button>
                  </li>
                )
              })}
            </ul>
          )}
        </div>
      )}
    </div>
  )
}
