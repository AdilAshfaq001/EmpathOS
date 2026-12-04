import { Link } from 'react-router'
import { PageHeader } from '../../components/AppShell'
import Icon from '../../components/Icon'
import { Alert, Badge, Panel, Timeline } from '../../components/ui'
import { fmtDateTime, PROFESSION } from '../../lib/format'
import { useSession } from '../../auth/session'

export default function Status() {
  const s = useSession()
  const t = s.therapist || {}
  const status = t.verificationStatus
  const info = PROFESSION[t.profession] || {}

  const steps = [
    { title: 'Submitted', sub: fmtDateTime(t.submittedAt), state: 'done' },
    {
      title: 'Under review',
      sub: status === 'Under review' ? 'A reviewer is checking the official register' : 'Waiting for a reviewer',
      state: status === 'Under review' ? 'now' : status === 'Submitted' ? 'now' : 'done',
    },
    {
      title: 'Verified',
      sub: status === 'Verified' ? fmtDateTime(t.verifiedAt) : "You'll be able to publish your profile and take bookings",
      state: status === 'Verified' ? 'done' : '',
    },
  ]

  return (
    <>
      <PageHeader title="Verification" crumb={`${info.label || ''} · verified with ${info.body || ''}`} />
      <div className="wc narrow">
        {(status === 'Submitted' || status === 'Under review') && (
          <Panel>
            <h3 className="h3">We're checking your documents</h3>
            <p className="wp">
              This usually takes 2 to 3 working days. A reviewer checks your details on the {info.body} register by hand.
            </p>
            <Timeline steps={steps} />
            <div className="card2">
              <Icon name="eye" size={18} />
              <span>While you wait, you can fill in your public profile and availability. They go live once you're verified.</span>
            </div>
            <div>
              <Link className="btn sec" to="/profile">Edit my profile</Link>
            </div>
          </Panel>
        )}
        {status === 'Verified' && (
          <Panel>
            <Badge>{t.badge || info.badge}</Badge>
            <p className="wp">You're verified. Publish your profile to start taking bookings.</p>
          </Panel>
        )}
        {status === 'Rejected' && (
          <Alert tone="error">
            <strong>Your application wasn't approved.</strong> The review team couldn't confirm your credentials on the{' '}
            {info.body} register.
            {t.decisionReason && <><br />Reason: {t.decisionReason}</>}
            <br />
            To appeal, email the EmpathOS verification team with any documents that may help.
          </Alert>
        )}
        {status === 'Suspended' && (
          <Alert tone="error">
            <strong>Your account is suspended.</strong> Your profile is hidden and you can't take bookings. Contact the
            EmpathOS verification team for details.
          </Alert>
        )}
        {status === 'Expired' && (
          <Alert tone="warn">
            <strong>Your PMDC registration has expired.</strong> Your profile is hidden until you submit a renewed
            registration.
          </Alert>
        )}
      </div>
    </>
  )
}
