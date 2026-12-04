import Icon, { Logo } from './Icon'

export default function AuthLayout({ children, side, wide }) {
  return (
    <div className="auth">
      <aside className="aside">
        <Logo size={40} light />
        <h3>EmpathOS for therapists</h3>
        <p>{side || 'See shared records, run video sessions and keep encrypted notes in one calm workspace.'}</p>
        <ul>
          <li>
            <Icon name="lock" size={18} />
            Notes encrypted with your own key
          </li>
          <li>
            <Icon name="shield" size={18} />
            Two-step sign-in on every account
          </li>
          <li>
            <Icon name="check" size={18} />
            Verified with PMDC or HEC before you see clients
          </li>
        </ul>
      </aside>
      <main className="amain">
        <div className={`af${wide ? ' wide' : ''}`}>{children}</div>
      </main>
    </div>
  )
}
