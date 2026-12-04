import { useEffect, useMemo, useState } from 'react'
import { Link } from 'react-router'
import { PageHeader } from '../../components/AppShell'
import Icon from '../../components/Icon'
import { Alert, Avatar, Button, Loading } from '../../components/ui'
import {
  filterNotebooks,
  highlight,
  nbApi,
  relDayInline,
  searchNotes,
  searchTerms,
} from '../../lib/notebooks'
import { colorFor } from '../../lib/format'

function Marked({ text, terms }) {
  return highlight(text, terms).map((p, i) => (p.hit ? <mark key={i}>{p.text}</mark> : <span key={i}>{p.text}</span>))
}

function Card({ r, now }) {
  const pages = r.pageCount
  const edited = r.lastEditedAt ? `last edited ${relDayInline(r.lastEditedAt, now)}` : 'not edited yet'
  return (
    <Link to={`/notebooks/${r.id}`} className="nbc">
      <Avatar name={r.clientDisplayName} size={44} color={colorFor(r.clientDisplayName)} />
      <strong>{r.clientDisplayName}</strong>
      <small>
        {pages} page{pages === 1 ? '' : 's'} · {edited}
      </small>
      {r.openFollowUps > 0 ? (
        <span className="nbf">
          <Icon name="check" size={14} />
          {r.openFollowUps} follow-up{r.openFollowUps === 1 ? '' : 's'} open
        </span>
      ) : (
        <span className="nbf mu">No open follow-ups</span>
      )}
      {r.tags?.length > 0 && (
        <span className="nbt">
          {r.tags.slice(0, 3).map((t) => (
            <em key={t}>{t}</em>
          ))}
          {r.tags.length > 3 && <em>+{r.tags.length - 3}</em>}
        </span>
      )}
    </Link>
  )
}

function Results({ q, entries, rows, filters, now }) {
  const terms = searchTerms(q)
  const names = Object.fromEntries(rows.map((r) => [r.id, r]))
  const allowed = new Set(filterNotebooks(rows, { tag: filters.tag, days: filters.days }, now).map((r) => r.id))
  const nameHits = filterNotebooks(rows, { q, tag: filters.tag, days: filters.days }, now)
  const hits = searchNotes(entries, q).filter((e) => allowed.has(e.notebookId))
  if (!hits.length && !nameHits.length)
    return (
      <div className="empty">
        <Icon name="search" size={32} />
        <h3>No notes match “{q}”</h3>
        <p className="wp">Search looks through page titles, text, tags and pinned summaries.</p>
      </div>
    )
  return (
    <div className="stack">
      {nameHits.length > 0 && (
        <div className="nbs">
          {nameHits.map((r) => (
            <Card key={r.id} r={r} now={now} />
          ))}
        </div>
      )}
      {hits.length > 0 && (
        <section className="pnl">
          <div className="pnh">
            <h3>
              {hits.length} matching page{hits.length === 1 ? '' : 's'}
            </h3>
          </div>
          <div className="att">
            {hits.map((e) => (
              <Link
                key={`${e.notebookId}/${e.pageId || 'pin'}`}
                to={`/notebooks/${e.notebookId}${e.pageId ? `?page=${e.pageId}` : ''}`}
                className="lr go sr"
              >
                <Icon name={e.pageId ? 'doc2' : 'pin'} size={18} className="mu" />
                <div className="f1">
                  <strong>
                    {names[e.notebookId]?.clientDisplayName || 'Client'} · <Marked text={e.title || 'Untitled'} terms={terms} />
                  </strong>
                  <small>
                    <Marked text={e.snippet} terms={terms} />
                  </small>
                </div>
                <Icon name="chev" size={16} className="mu" />
              </Link>
            ))}
          </div>
        </section>
      )}
    </div>
  )
}

export default function Notebooks() {
  const [rows, setRows] = useState(null)
  const [error, setError] = useState('')
  const [q, setQ] = useState('')
  const [tag, setTag] = useState('')
  const [days, setDays] = useState(0)
  const [entries, setEntries] = useState(null)
  const [searchError, setSearchError] = useState('')
  const now = useMemo(() => new Date(), [])
  const searching = q.trim().length >= 2

  useEffect(() => {
    let live = true
    nbApi
      .list()
      .then((r) => live && setRows(r.notebooks))
      .catch((e) => live && setError(e.message))
    return () => {
      live = false
    }
  }, [])

  // The decrypted text is fetched once, the first time a search is typed, and kept only in memory.
  const needText = searching && entries === null && !searchError
  useEffect(() => {
    if (!needText) return undefined
    let live = true
    nbApi
      .searchText()
      .then((r) => live && setEntries(r.entries))
      .catch((e) => live && setSearchError(e.message))
    return () => {
      live = false
    }
  }, [needText])

  const tags = [...new Set((rows || []).flatMap((r) => r.tags || []))].sort()
  const shown = filterNotebooks(rows, { tag, days }, now)

  return (
    <>
      <PageHeader
        title="Notebooks"
        right={
          <>
            <label className="srchw">
              <Icon name="search" size={18} />
              <input
                type="search"
                aria-label="Search notes"
                placeholder="Search notes"
                value={q}
                onChange={(e) => setQ(e.target.value)}
              />
            </label>
            <Link to="/notebooks/templates" className="btn sec">
              <Icon name="doc2" size={18} />
              Templates
            </Link>
          </>
        }
      />
      <div className="wc">
        {error && <Alert tone="error">{error}</Alert>}
        <div className="flt">
          <label>
            <span>Tag</span>
            <select className="inp" aria-label="Tag" value={tag} onChange={(e) => setTag(e.target.value)}>
              <option value="">All tags</option>
              {tags.map((t) => (
                <option key={t} value={t}>{t}</option>
              ))}
            </select>
          </label>
          <label>
            <span>Last edited</span>
            <select className="inp" aria-label="Last edited" value={days} onChange={(e) => setDays(Number(e.target.value))}>
              <option value={0}>Any time</option>
              <option value={7}>In the last 7 days</option>
              <option value={30}>In the last 30 days</option>
              <option value={90}>In the last 90 days</option>
            </select>
          </label>
          {(tag || days > 0) && (
            <Button variant="ghost" size="sm" onClick={() => { setTag(''); setDays(0) }}>Clear filters</Button>
          )}
        </div>
        {!rows ? (
          !error && <Loading label="Loading notebooks…" />
        ) : searching ? (
          searchError ? (
            <Alert tone="error">{searchError}</Alert>
          ) : entries === null ? (
            <Loading label="Searching your notes…" />
          ) : (
            <Results q={q} entries={entries} rows={rows} filters={{ tag, days }} now={now} />
          )
        ) : !rows.length ? (
          <div className="empty">
            <Icon name="book" size={36} />
            <h3>No notebooks yet</h3>
            <p className="wp">A notebook is created for each client when you accept their first appointment.</p>
          </div>
        ) : !shown.length ? (
          <p className="wp sm">No notebooks match these filters.</p>
        ) : (
          <div className="nbs">
            {shown.map((r) => (
              <Card key={r.id} r={r} now={now} />
            ))}
          </div>
        )}
        <p className="wp sm lockl">
          <Icon name="lock" size={14} />
          Notes are encrypted with your own key. EmpathOS staff and clients can't read them, and search runs in your
          browser.
        </p>
      </div>
    </>
  )
}
