import { useState } from 'react'
import { useSession } from '../auth/session'
import { Button, Modal } from './ui'

/** Asks before signing out, so a stray click doesn't end the session. */
export default function SignOutModal({ onClose, note }) {
  const s = useSession()
  const [busy, setBusy] = useState(false)
  return (
    <Modal title="Sign out of EmpathOS?" onClose={onClose}>
      <p className="wp">{note || "You'll need your password and two-step code to sign in again."}</p>
      <div className="rowb end">
        <Button type="button" variant="ghost" onClick={onClose} autoFocus>Stay signed in</Button>
        <Button
          type="button"
          busy={busy}
          icon="out"
          onClick={async () => {
            setBusy(true)
            await s.signOut()
          }}
        >
          Sign out
        </Button>
      </div>
    </Modal>
  )
}
