import { useState } from 'react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router'
import { useSession } from '../../auth/session'
import { PageHeader } from '../../components/AppShell'
import Icon from '../../components/Icon'
import { Alert, Button, Field, Loading, Modal, Panel } from '../../components/ui'
import PageEditor from '../../components/notebook/PageEditor'
import { FollowUps, PinnedSummary } from '../../components/notebook/parts'
import { toDate } from '../../lib/format'
import {
  allTemplates,
  FREE_PAGE_SUGGESTIONS,
  findTemplate,
  nbApi,
  pageLabel,
  templateHtml,
  useNotebook,
  useTemplates,
} from '../../lib/notebooks'

function NewPageModal({ nid, pages, custom, onClose, onCreated }) {
  const taken = new Set(pages.map((p) => (p.title || '').toLowerCase()))
  const suggestions = FREE_PAGE_SUGGESTIONS.filter((s) => !taken.has(s.toLowerCase()))
  const [title, setTitle] = useState(suggestions[0] || '')
  const [template, setTemplate] = useState('Blank')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  async function create(e) {
    e.preventDefault()
    setBusy(true)
    setError('')
    try {
      const t = findTemplate(template, custom)
      const { id } = await nbApi.newPage(nid, { title: title.trim(), template, content: templateHtml(t) })
      onCreated(id)
    } catch (x) {
      setError(x.message)
      setBusy(false)
    }
  }
  return (
    <Modal title="New page" onClose={onClose}>
      <form className="stack" onSubmit={create}>
        {error && <Alert tone="error">{error}</Alert>}
        <Field label="Title" maxLength={80} value={title} onChange={(e) => setTitle(e.target.value)} autoFocus required />
        {suggestions.length > 0 && (
          <div className="sugg">
            {suggestions.map((s) => (
              <button type="button" key={s} onClick={() => setTitle(s)}>
                <Icon name="plus" size={12} />
                {s}
              </button>
            ))}
          </div>
        )}
        <label className="fld">
          <span>Start from</span>
          <select className="inp" value={template} onChange={(e) => setTemplate(e.target.value)}>
            {allTemplates(custom).map((t) => (
              <option key={t.name} value={t.name}>
                {t.name === 'Blank' ? 'A blank page' : `${t.name} template`}
              </option>
            ))}
          </select>
        </label>
        <p className="wp sm">Pages other than session pages stay editable, and earlier versions are kept.</p>
        <div className="rowb end">
          <Button type="button" variant="ghost" onClick={onClose}>Cancel</Button>
          <Button busy={busy} disabled={!title.trim()}>Create page</Button>
        </div>
      </form>
    </Modal>
  )
}

function PageBtn({ p, on, now, onOpen }) {
  const l = pageLabel(p, now)
  return (
    <button className={on ? 'on' : ''} aria-current={on ? 'page' : undefined} onClick={() => onOpen(p.id)}>
      <strong>{l.title}</strong>
      <small>{l.sub}</small>
    </button>
  )
}

/** Default page: the latest session that has started, else the first page. */
function defaultPage(pages, now) {
  const sessions = pages.filter((p) => p.type === 'session')
  const started = sessions.find((p) => !p.sessionStart || toDate(p.sessionStart) <= now)
  return (started || sessions[sessions.length - 1] || pages[0])?.id || null
}

export default function Notebook() {
  const { nid } = useParams()
  const [params, setParams] = useSearchParams()
  const navigate = useNavigate()
  const s = useSession()
  const { nb, error, status, reload } = useNotebook(nid)
  const tpls = useTemplates(s.user?.uid)
  const [creating, setCreating] = useState(false)
  const [now] = useState(() => new Date())

  if (error && !nb)
    return (
      <>
        <PageHeader title="Notebook" crumb={<Link to="/notebooks">Notebooks</Link>} />
        <div className="wc">
          <Alert tone="error">{status === 404 ? "This notebook doesn't exist or isn't yours." : error}</Alert>
        </div>
      </>
    )
  if (!nb) return <Loading label="Opening notebook…" />

  const pages = nb.pages
  const pid = params.get('page') && pages.some((p) => p.id === params.get('page')) ? params.get('page') : defaultPage(pages, now)
  const open = (id) => setParams({ page: id }, { replace: true })
  const openFus = nb.followUps.filter((f) => !f.done)
  const doneFus = nb.followUps.filter((f) => f.done)
  const sessions = pages.filter((p) => p.type === 'session')
  const free = pages.filter((p) => p.type !== 'session')

  return (
    <>
      <PageHeader
        title={nb.clientDisplayName}
        crumb={<Link to="/notebooks">Notebooks</Link>}
        right={
          <>
            {nb.clientId && (
              <Link to={`/clients/${nb.clientId}`} className="btn ghost">
                <Icon name="user" size={18} />
                Client record
              </Link>
            )}
            <Button icon="plus" onClick={() => setCreating(true)}>New page</Button>
          </>
        }
      />
      <div className="wc">
        {error && <Alert tone="error">{error}</Alert>}
        <div className="nbv">
          <nav className="pgl" aria-label="Pages">
            {sessions.length > 0 && <span className="pgll">Sessions</span>}
            {sessions.map((p) => (
              <PageBtn key={p.id} p={p} on={p.id === pid} now={now} onOpen={open} />
            ))}
            <span className="pgll">Pages</span>
            {free.map((p) => (
              <PageBtn key={p.id} p={p} on={p.id === pid} now={now} onOpen={open} />
            ))}
            <button className="pgadd" onClick={() => setCreating(true)}>
              <Icon name="plus" size={14} />
              New page
            </button>
          </nav>
          <div>
            {pid ? (
              <PageEditor
                key={pid}
                nid={nid}
                pid={pid}
                templates={tpls.rows} defaultId={tpls.defaultId}
                nb={nb}
                onChanged={reload}
                now={now}
              />
            ) : (
              <div className="empty">
                <Icon name="doc2" size={32} />
                <h3>No pages yet</h3>
                <p className="wp">Session pages appear when you accept appointments. You can also add your own pages.</p>
              </div>
            )}
          </div>
          <aside className="pgr">
            <Panel title="Pinned summary">
              <PinnedSummary key={nid} nid={nid} text={nb.pinnedSummary} />
            </Panel>
            <Panel title="Follow-ups" right={openFus.length ? <small className="mu">{openFus.length} open</small> : null}>
              <FollowUps
                nid={nid}
                pageId={null}
                items={[...openFus, ...doneFus.slice(0, 5)]}
                onChanged={reload}
                canAdd={false}
                empty="No follow-ups yet. Add them on a page; open ones carry over to the next session."
              />
            </Panel>
          </aside>
        </div>
      </div>
      {creating && (
        <NewPageModal
          nid={nid}
          pages={pages}
          custom={tpls.rows || []}
          onClose={() => setCreating(false)}
          onCreated={async (id) => {
            setCreating(false)
            await reload()
            navigate(`/notebooks/${nid}?page=${id}`, { replace: true })
          }}
        />
      )}
    </>
  )
}
