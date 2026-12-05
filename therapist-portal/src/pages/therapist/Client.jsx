import { useEffect, useState } from 'react'
import { Link, useParams, useSearchParams } from 'react-router'
import { PageHeader } from '../../components/AppShell'
import Icon from '../../components/Icon'
import StatusChip from '../../components/StatusChip'
import TrendChart from '../../components/TrendChart'
import { Alert, Avatar, Chip, Loading, Panel, Tabs } from '../../components/ui'
import { MODE_LABEL, fmtSlot } from '../../lib/appointments'
import { TREND_SERIES, clientsApi, demoTrend } from '../../lib/clients'
import { colorFor, fmtDate, fmtDateTime, toDate } from '../../lib/format'
import { RichBody, parseBody } from '../../lib/richBody'

const Est = () => (
  <span className="estl">
    <Icon name="alert" size={14} />
    Estimates from shared items only
  </span>
)

function Header({ c }) {
  const bits = [
    c.clientSince ? `Client since ${fmtDate(c.clientSince, { weekday: undefined, year: 'numeric' })}` : null,
    `${c.sessions} session${c.sessions === 1 ? '' : 's'}`,
    c.nextSession ? `next ${fmtSlot(toDate(c.nextSession))}` : null,
  ].filter(Boolean)
  return (
    <div className="chd">
      <Avatar name={c.displayName} size={56} color={colorFor(c.displayName)} />
      <div>
        <h3>{c.displayName}</h3>
        <small>{bits.join(' · ')}</small>
      </div>
      <div className="chdr">
        {c.notebookId && (
          <Link to={`/notebooks/${c.notebookId}`} className="btn sec">
            <Icon name="book" size={18} />
            Open notebook
          </Link>
        )}
      </div>
    </div>
  )
}

function Trend({ c }) {
  if (!c.shared.trends)
    return (
      <p className="wp sm">
        {c.displayName} hasn't shared trend data with you. Trends appear here only if they choose to share them from the
        app.
      </p>
    )
  const t = demoTrend(c.uid)
  return (
    <>
      <div className="demo">
        <Chip tone="wait">Demo data</Chip>
        <span>The companion's emotion analysis isn't live yet, so this chart shows example values.</span>
      </div>
      <TrendChart points={t.points} series={TREND_SERIES} title={`Emotion mix over the last two weeks for ${c.displayName} (demo data)`} />
      <div className="lr">
        <Icon name="star" size={18} className="mu" />
        <div className="f1">
          <strong>Average felt-better rating: {t.rating} of 5</strong>
          <small>Self-rated by {c.displayName} after {t.talks} companion talks (demo)</small>
        </div>
      </div>
      <p className="wp sm cap">AI-generated estimate, not a diagnosis.</p>
    </>
  )
}

function Overview({ c, open }) {
  const recent = [
    ...c.journals.map((j) => ({ key: j.id, icon: 'book', title: `Journal · ${j.title}`, at: j.sharedAt, jid: j.id })),
    ...c.categories.map((k) => ({
      key: k,
      icon: k === 'trends' ? 'wave' : 'sparkle',
      title: k === 'trends' ? 'Trend data' : 'Insight Cards',
      at: null,
    })),
  ].slice(0, 6)
  return (
    <>
      <div className="g2w">
        <Panel title="Emotion trend" right={c.shared.trends ? <Est /> : null}>
          <Trend c={c} />
        </Panel>
        <div className="stack">
          <Panel title="Recently shared">
            {!recent.length ? (
              <p className="wp sm">{c.displayName} hasn't shared anything with you yet. Nothing is shared by default.</p>
            ) : (
              <div className="att">
                {recent.map((r) =>
                  r.jid ? (
                    <button key={r.key} className="lr go btnrow" onClick={() => open(r.jid)}>
                      <Icon name={r.icon} size={18} className="mu" />
                      <div className="f1">
                        <strong>{r.title}</strong>
                        <small>Shared {fmtDate(r.at)}</small>
                      </div>
                      <Icon name="chev" size={16} className="mu" />
                    </button>
                  ) : (
                    <div key={r.key} className="lr">
                      <Icon name={r.icon} size={18} className="mu" />
                      <div className="f1">
                        <strong>{r.title}</strong>
                        <small>Shared with you, ongoing</small>
                      </div>
                    </div>
                  ),
                )}
              </div>
            )}
          </Panel>
          <Panel title="Session ratings">
            {c.ratings.count ? (
              <div className="lr">
                <Icon name="star" size={18} className="mu" />
                <div className="f1">
                  <strong>
                    {c.ratings.average} of 5 on average
                  </strong>
                  <small>
                    From {c.ratings.count} rated session{c.ratings.count === 1 ? '' : 's'} with you, rated by {c.displayName}
                  </small>
                </div>
              </div>
            ) : (
              <p className="wp sm">No ratings yet. Clients can rate a session after it's completed.</p>
            )}
          </Panel>
        </div>
      </div>
      <Panel title="Pinned summary from your notebook" right={<small className="mu">Written by you</small>}>
        {c.pinnedSummary?.text ? (
          <p className="wp pre-wrap">{c.pinnedSummary.text}</p>
        ) : (
          <p className="wp sm">
            Nothing pinned yet.{' '}
            {c.notebookId && <Link to={`/notebooks/${c.notebookId}`}>Write a summary in the notebook</Link>}
          </p>
        )}
      </Panel>
    </>
  )
}

function Paras({ text }) {
  return text
    .split(/\n{2,}/)
    .filter((p) => p.trim())
    .map((p, i) => (
      <p key={i}>
        {p.split('\n').map((line, j, arr) => (
          <span key={j}>
            {line}
            {j < arr.length - 1 && <br />}
          </span>
        ))}
      </p>
    ))
}

/** A shared entry's photos, loaded with the therapist's sign-in. */
function EntryPhotos({ uid, j }) {
  const [urls, setUrls] = useState({})
  const [big, setBig] = useState(null)
  useEffect(() => {
    let live = true
    const made = []
    for (const p of j.photos) {
      clientsApi
        .journalPhoto(uid, j.id, p.id)
        .then((blob) => {
          const u = URL.createObjectURL(blob)
          made.push(u)
          if (live) setUrls((x) => ({ ...x, [p.id]: u }))
          else URL.revokeObjectURL(u)
        })
        .catch(() => live && setUrls((x) => ({ ...x, [p.id]: 'error' })))
    }
    return () => {
      live = false
      made.forEach((u) => URL.revokeObjectURL(u))
    }
  }, [uid, j])
  return (
    <div className="jph">
      <div className="mlbl2">Photos · {j.photos.length}</div>
      <div className="jphs">
        {j.photos.map((p, i) => {
          const u = urls[p.id]
          if (u === 'error') return <div key={p.id} className="jphx">Photo unavailable</div>
          if (!u) return <div key={p.id} className="jphx" aria-label={`Loading photo ${i + 1}`} />
          return (
            <button key={p.id} type="button" onClick={() => setBig(u)} aria-label={`Open photo ${i + 1}`}>
              <img src={u} alt={`Photo ${i + 1} from this entry`} />
            </button>
          )
        })}
      </div>
      {big && (
        <div className="jbig" role="dialog" aria-modal="true" aria-label="Photo" onClick={() => setBig(null)}>
          <img src={big} alt="Photo from this entry" />
          <button type="button" className="jbigx" onClick={() => setBig(null)}>Close</button>
        </div>
      )}
    </div>
  )
}

function Journals({ c, jid, open }) {
  const [state, setState] = useState({ jid: null, j: null, error: '' })
  const sel = jid && c.journals.some((x) => x.id === jid) ? jid : c.journals[0]?.id
  useEffect(() => {
    if (!sel) return undefined
    let live = true
    clientsApi
      .journal(c.uid, sel)
      .then((j) => live && setState({ jid: sel, j, error: '' }))
      .catch((e) => live && setState({ jid: sel, j: null, error: e.message }))
    return () => {
      live = false
    }
  }, [c.uid, sel])
  if (!c.journals.length)
    return (
      <div className="empty">
        <Icon name="book" size={32} />
        <h3>No shared journal entries</h3>
        <p className="wp">{c.displayName} chooses which entries to share. Revoked entries disappear from here straight away.</p>
      </div>
    )
  const cur = state.jid === sel ? state : { j: null, error: '' }
  const j = cur.j
  return (
    <div className="sj">
      <Panel title={`${c.journals.length} shared entr${c.journals.length === 1 ? 'y' : 'ies'}`}>
        <div className="sl">
          {c.journals.map((x) => (
            <button key={x.id} className={x.id === sel ? 'on' : ''} aria-current={x.id === sel} onClick={() => open(x.id)}>
              <span className="shi book">
                <Icon name="book" size={16} />
              </span>
              <div className="f1">
                <small>{fmtDate(x.createdAt)}</small>
                <strong>{x.title}</strong>
                <p>{x.excerpt}</p>
              </div>
            </button>
          ))}
        </div>
      </Panel>
      <Panel>
        {cur.error && <Alert tone="error">{cur.error}</Alert>}
        {!j && !cur.error && <Loading label="Opening entry…" />}
        {j && (
          <>
            <div className="jh">
              <Icon name="book" size={20} />
              <div>
                <small>
                  Journal entry · {fmtDateTime(j.createdAt)} · shared {fmtDate(j.sharedAt)}
                  {j.editedAt ? ' · edited' : ''}
                </small>
                <h3>{j.title}</h3>
              </div>
              <Chip tone="mut">Read-only</Chip>
            </div>
            <div className="jtx">
              {parseBody(j.body) ? <RichBody blocks={parseBody(j.body)} /> : <Paras text={j.text} />}
            </div>
            {j.photos?.length > 0 && <EntryPhotos uid={c.uid} j={j} />}
          </>
        )}
      </Panel>
      <div className="sjr">
        <Panel title="Topics in this entry">
          {j ? (
            <>
              <div className="mlbl2">Stressors</div>
              <div className="chips">
                {j.insights.stressors.length ? j.insights.stressors.map((s) => <Chip key={s}>{s}</Chip>) : <span className="mu sm">None found</span>}
              </div>
              <div className="mlbl2">Life events</div>
              <div className="chips">
                {j.insights.events.length ? j.insights.events.map((s) => <Chip key={s}>{s}</Chip>) : <span className="mu sm">None found</span>}
              </div>
              <p className="wp sm">From the journal analysis: estimates, not a diagnosis.</p>
            </>
          ) : (
            <p className="wp sm">…</p>
          )}
        </Panel>
      </div>
    </div>
  )
}

function Sessions({ c }) {
  if (!c.sessionsList.length) return <p className="wp sm">No sessions yet.</p>
  return (
    <Panel title="Sessions">
      <table className="tbl stack">
        <thead>
          <tr><th>Time</th><th>Session</th><th>Type</th><th>Status</th><th>Rating</th><th /></tr>
        </thead>
        <tbody>
          {c.sessionsList.map((s) => (
            <tr key={s.id}>
              <td data-l="Time">{fmtSlot(toDate(s.start))}</td>
              <td data-l="Session">{s.sessionNumber || '—'}</td>
              <td data-l="Type">{MODE_LABEL[s.mode] || s.mode}</td>
              <td data-l="Status"><StatusChip status={s.status} /></td>
              <td data-l="Rating">{s.rating ? `${s.rating} of 5` : <span className="mu">—</span>}</td>
              <td className="r">
                {c.notebookId && s.sessionNumber ? (
                  <Link to={`/notebooks/${c.notebookId}?page=${s.id}`} className="sm">Notes</Link>
                ) : null}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </Panel>
  )
}

export default function Client() {
  const { uid } = useParams()
  const [params, setParams] = useSearchParams()
  const [state, setState] = useState({ uid: null, c: null, error: '', status: 0 })
  useEffect(() => {
    let live = true
    clientsApi
      .get(uid)
      .then((c) => live && setState({ uid, c, error: '', status: 0 }))
      .catch((e) => live && setState({ uid, c: null, error: e.message, status: e.status }))
    return () => {
      live = false
    }
  }, [uid])
  const cur = state.uid === uid ? state : { c: null, error: '' }
  const tab = params.get('tab') || 'overview'
  const openJournal = (jid) => setParams({ tab: 'journals', j: jid }, { replace: true })

  if (cur.error)
    return (
      <>
        <PageHeader title="Client" crumb={<Link to="/clients">Clients</Link>} />
        <div className="wc">
          <Alert tone="error">{cur.status === 404 ? "This client isn't one of yours." : cur.error}</Alert>
        </div>
      </>
    )
  const c = cur.c
  if (!c) return <Loading label="Opening client record…" />
  return (
    <>
      <PageHeader title={c.displayName} crumb={<Link to="/clients">Clients</Link>} />
      <div className="wc">
        <Header c={c} />
        <Tabs
          value={tab}
          onChange={(t) => setParams({ tab: t }, { replace: true })}
          tabs={[
            { value: 'overview', label: 'Overview' },
            { value: 'journals', label: 'Shared journals', count: c.shared.newJournals || null },
            { value: 'sessions', label: 'Sessions' },
          ]}
        />
        {tab === 'overview' && <Overview c={c} open={openJournal} />}
        {tab === 'journals' && <Journals c={c} jid={params.get('j')} open={openJournal} />}
        {tab === 'sessions' && <Sessions c={c} />}
      </div>
    </>
  )
}
