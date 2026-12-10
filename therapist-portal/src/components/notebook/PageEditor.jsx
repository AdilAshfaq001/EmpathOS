import { useCallback, useEffect, useRef, useState } from 'react'
import Icon from '../Icon'
import TagInput from '../TagInput'
import { Alert, Button, Chip, Loading, Modal } from '../ui'
import NoteEditor, { NoteView } from './NoteEditor'
import { FollowUps, SaveState } from './parts'
import { clearDraft, readDraft, useAutosave } from '../../lib/autosave'
import { fmtDateTime, toDate } from '../../lib/format'
import {
  allTemplates,
  DEFAULT_TEMPLATE,
  defaultTemplate,
  findTemplate,
  followupsForPage,
  hasTypedText,
  nbApi,
  sectionHints,
  switchTemplate,
  templateHtml,
} from '../../lib/notebooks'

const TAG_SUGGESTIONS = ['anxiety', 'follow-up needed', 'progress', 'sleep', 'family']

function VersionsModal({ nid, pid, onRestore, onClose }) {
  const [rows, setRows] = useState(null)
  const [open, setOpen] = useState(null)
  const [error, setError] = useState('')
  useEffect(() => {
    let live = true
    nbApi
      .versions(nid, pid)
      .then((r) => live && setRows(r.versions))
      .catch((e) => live && setError(e.message))
    return () => {
      live = false
    }
  }, [nid, pid])
  async function show(v) {
    setError('')
    try {
      setOpen(await nbApi.version(nid, pid, v.id))
    } catch (e) {
      setError(e.message)
    }
  }
  return (
    <Modal title="Page history" onClose={onClose}>
      {error && <Alert tone="error">{error}</Alert>}
      {!rows && !error && <p className="wp sm">Loading…</p>}
      {rows && !rows.length && (
        <p className="wp sm">No earlier versions yet. While you edit, a version is kept at most every 10 minutes.</p>
      )}
      {open ? (
        <div className="stack">
          <div className="rowb between">
            <strong>Version from {fmtDateTime(open.savedAt)}</strong>
            <button className="lnk" onClick={() => setOpen(null)}>
              <Icon name="back" size={14} />
              All versions
            </button>
          </div>
          <div className="verbox">
            <NoteView html={open.content} />
          </div>
          <div className="rowb end">
            <Button onClick={() => onRestore(open.content)}>Restore this version</Button>
          </div>
        </div>
      ) : (
        <div className="att">
          {(rows || []).map((v) => (
            <button key={v.id} className="lr go btnrow" onClick={() => show(v)}>
              <Icon name="history" size={18} className="mu" />
              <div className="f1">
                <strong>{fmtDateTime(v.savedAt)}</strong>
                <small>{v.title}</small>
              </div>
              <Icon name="chev" size={16} className="mu" />
            </button>
          ))}
        </div>
      )}
    </Modal>
  )
}

function Addenda({ items }) {
  if (!items.length) return null
  return items.map((a) => (
    <div key={a.id} className="add">
      <strong>Addendum · {fmtDateTime(a.createdAt)}</strong>
      <p className="wp sm">{a.text}</p>
    </div>
  ))
}

function AddendumForm({ nid, pid, onAdded }) {
  const [open, setOpen] = useState(false)
  const [text, setText] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  if (!open)
    return (
      <Button size="sm" variant="sec" icon="plus" onClick={() => setOpen(true)}>
        Add addendum
      </Button>
    )
  async function go(e) {
    e.preventDefault()
    setBusy(true)
    setError('')
    try {
      await nbApi.addendum(nid, pid, text.trim())
      setText('')
      setOpen(false)
      onAdded()
    } catch (x) {
      setError(x.message)
    } finally {
      setBusy(false)
    }
  }
  return (
    <form className="adf" onSubmit={go}>
      {error && <Alert tone="error">{error}</Alert>}
      <textarea
        className="inp ta"
        aria-label="Addendum"
        placeholder="The correction or later information. It's saved with today's date."
        maxLength={4000}
        value={text}
        onChange={(e) => setText(e.target.value)}
        autoFocus
      />
      <div className="rowb end">
        <Button type="button" size="sm" variant="ghost" onClick={() => setOpen(false)}>Cancel</Button>
        <Button size="sm" busy={busy} disabled={!text.trim()}>Save addendum</Button>
      </div>
    </form>
  )
}

/** One loaded page. Remounted (via key) whenever a fresh copy is loaded. */
function LoadedPage({ nid, page, templates, defaultId, nb, onChanged, onReload, readOnly, compact, now }) {
  const custom = templates || []
  const finalized = page.status === 'finalized'
  const editable = !finalized && !readOnly
  const isSession = page.type === 'session'
  // A session page nobody has typed in yet starts from the therapist's default template.
  const fresh = isSession && !page.edited && !page.content ? defaultTemplate(custom, defaultId) : null
  const [meta, setMeta] = useState({
    title: page.title || '',
    tags: page.tags || [],
    template: fresh?.name || page.template || (isSession ? DEFAULT_TEMPLATE : 'Blank'),
  })
  const metaRef = useRef(meta)
  useEffect(() => {
    metaRef.current = meta
  })
  const [editor, setEditor] = useState(null)
  const [busy, setBusy] = useState('')
  const [error, setError] = useState('')
  const [confirm, setConfirm] = useState(false)
  const [history, setHistory] = useState(false)
  const draftKey = `empathos.draft.${nid}.${page.id}`
  const [draft, setDraft] = useState(() => {
    const d = readDraft(draftKey)
    return editable && d && d.rev === page.rev && d.value !== page.content ? d : null
  })
  useEffect(() => {
    const d = readDraft(draftKey)
    if (d && (d.rev !== page.rev || !editable)) clearDraft(draftKey) // older than what the server has
  }, [draftKey, page.rev, editable])

  const save = useCallback(
    (html, rev) => {
      const m = metaRef.current
      return nbApi.savePage(nid, page.id, {
        content: html,
        rev,
        tags: m.tags,
        template: m.template,
        ...(page.type === 'free' ? { title: m.title.trim() || 'Untitled page' } : {}),
      })
    },
    [nid, page.id, page.type],
  )
  const auto = useAutosave({ key: draftKey, rev: page.rev, save, enabled: editable })
  const onReady = useCallback((e) => setEditor(e), [])

  const tpl = findTemplate(meta.template, custom)
  const initial = page.content || (page.edited ? '' : templateHtml(fresh || findTemplate(page.template || DEFAULT_TEMPLATE, custom)))
  const touch = (patch) => {
    const m = { ...metaRef.current, ...patch }
    metaRef.current = m
    setMeta(m)
    if (editor) auto.change(editor.getHTML())
  }

  // Changing the template renames the headings; whatever was written under them stays.
  function applyTemplate(name) {
    const from = findTemplate(metaRef.current.template, custom)
    const t = findTemplate(name, custom)
    metaRef.current = { ...metaRef.current, template: name }
    setMeta(metaRef.current)
    if (!editor || !t) return
    if (!hasTypedText(editor)) editor.commands.setContent(templateHtml(t))
    else editor.commands.setContent(switchTemplate(editor.getJSON(), from, t, allTemplates(custom)))
    auto.change(editor.getHTML())
  }

  async function finalize() {
    setBusy('finalize')
    setError('')
    try {
      if (!(await auto.settle())) throw new Error("Your latest changes aren't saved yet. Check your connection and try again.")
      await nbApi.finalize(nid, page.id)
      setConfirm(false)
      onReload()
      onChanged?.()
    } catch (e) {
      setError(e.message)
      setConfirm(false)
    } finally {
      setBusy('')
    }
  }

  const start = toDate(page.sessionStart)
  const started = !start || start <= (now || new Date())
  const fus = nb ? followupsForPage(nb.pages, nb.followUps, page.id) : { added: [], carried: [] }
  const carriedIds = new Set(fus.carried.map((f) => f.id))
  const templateNames = allTemplates(custom).map((t) => t.name)
  if (!templateNames.includes(meta.template)) templateNames.push(meta.template)

  return (
    <div className={`pgm${compact ? ' cmp' : ''}`}>
      <div className="pgh">
        {page.type === 'free' && editable ? (
          <input
            className="pti"
            aria-label="Page title"
            maxLength={80}
            value={meta.title}
            onChange={(e) => touch({ title: e.target.value })}
          />
        ) : (
          <strong>{page.title || 'Untitled page'}</strong>
        )}
        {isSession && <Chip tone={finalized ? 'mut' : 'ok'}>{finalized ? 'Finalized' : 'Draft'}</Chip>}
        <div className="pgha">
          {editable && <SaveState state={auto} />}
          {page.type === 'free' && !readOnly && (
            <Button size="sm" variant="ghost" icon="history" onClick={() => setHistory(true)}>History</Button>
          )}
          {editable && isSession && (
            <Button
              size="sm"
              variant="sec"
              icon="lock"
              disabled={!started}
              title={started ? undefined : 'Available once the session has started'}
              onClick={() => setConfirm(true)}
            >
              Finalize
            </Button>
          )}
        </div>
      </div>
      {finalized && (
        <small className="mu lockl">
          <Icon name="lock" size={13} />
          Locked {page.finalizedAt ? `on ${fmtDateTime(page.finalizedAt)}` : ''}. Add an addendum to correct it.
        </small>
      )}
      {error && <Alert tone="error">{error}</Alert>}
      {auto.status === 'conflict' && (
        <Alert tone="error">
          {auto.error}{' '}
          <button className="lnk" onClick={onReload}>Reload the page</button>
        </Alert>
      )}
      {auto.status === 'offline' && (
        <Alert tone="warn">
          Can't reach EmpathOS right now. Your text is kept on this device and saves as soon as the connection is back.
        </Alert>
      )}
      {draft && (
        <Alert tone="warn">
          Unsaved changes from {fmtDateTime(draft.at)} were kept on this device.{' '}
          <button
            className="lnk"
            onClick={() => {
              editor?.commands.setContent(draft.value)
              setDraft(null)
            }}
          >
            Restore them
          </button>{' '}
          ·{' '}
          <button
            className="lnk"
            onClick={() => {
              clearDraft(draftKey)
              setDraft(null)
            }}
          >
            Discard
          </button>
        </Alert>
      )}

      {editable ? (
        <NoteEditor
          content={initial}
          hints={sectionHints(tpl)}
          onReady={onReady}
          onChange={auto.change}
          label={page.title || 'Page'}
          placeholder={isSession ? 'Notes for this session…' : 'Start typing…'}
          toolbarRight={
            <label className="tpl">
              <span>Template</span>
              <select aria-label="Template" value={meta.template} onChange={(e) => applyTemplate(e.target.value)}>
                {templateNames.map((n) => (
                  <option key={n} value={n}>{n}</option>
                ))}
              </select>
            </label>
          }
        />
      ) : (
        <div className="ro-wrap">
          <NoteView html={page.content} />
        </div>
      )}

      <Addenda items={page.addenda || []} />
      {finalized && !readOnly && <AddendumForm nid={nid} pid={page.id} onAdded={onReload} />}

      {editable ? (
        <TagInput
          label="Tags"
          value={meta.tags}
          onChange={(tags) => touch({ tags: tags.map((t) => t.toLowerCase()) })}
          suggestions={TAG_SUGGESTIONS}
          max={12}
          placeholder="anxiety, progress…"
          hint="Tags help you filter your notebooks. They're stored unencrypted so filters work; keep names general."
        />
      ) : (
        meta.tags.length > 0 && (
          <div className="chips">
            {meta.tags.map((t) => (
              <Chip key={t}>{t}</Chip>
            ))}
          </div>
        )
      )}

      {nb && (
        <section className="pgf">
          <h4>Follow-ups</h4>
          <FollowUps
            nid={nid}
            pageId={page.id}
            items={[...fus.carried, ...fus.added]}
            carriedIds={carriedIds}
            onChanged={onChanged}
            readOnly={readOnly}
            empty={isSession ? 'Nothing to follow up from earlier sessions.' : 'No follow-ups on this page.'}
          />
        </section>
      )}

      {confirm && (
        <Modal title="Finalize this page?" onClose={() => setConfirm(false)}>
          <p className="wp">
            The page is locked and can't be edited afterwards. Later corrections are added as dated addenda below it.
          </p>
          <div className="rowb end">
            <Button variant="ghost" onClick={() => setConfirm(false)}>Back</Button>
            <Button busy={busy === 'finalize'} icon="lock" onClick={finalize}>Finalize page</Button>
          </div>
        </Modal>
      )}
      {history && (
        <VersionsModal
          nid={nid}
          pid={page.id}
          onClose={() => setHistory(false)}
          onRestore={(html) => {
            editor?.commands.setContent(html)
            setHistory(false)
          }}
        />
      )}
    </div>
  )
}

/**
 * A notebook page: loads it, then edits (draft) or shows it read-only
 * (finalized, or `readOnly` for past sessions in the room).
 */
export default function PageEditor({ nid, pid, templates, defaultId, nb, onChanged, readOnly, compact, now }) {
  const [n, setN] = useState(0)
  const [state, setState] = useState({ key: '', page: null, error: '' })
  const key = `${nid}/${pid}/${n}`
  useEffect(() => {
    let live = true
    const k = `${nid}/${pid}/${n}`
    nbApi
      .page(nid, pid)
      .then((page) => live && setState({ key: k, page, error: '' }))
      .catch((e) => live && setState({ key: k, page: null, error: e.message }))
    return () => {
      live = false
    }
  }, [nid, pid, n])
  const cur = state.key === key ? state : { page: null, error: '' }
  const reload = useCallback(() => setN((x) => x + 1), [])

  if (cur.error) return <Alert tone="error">{cur.error}</Alert>
  const p = cur.page
  // A page not typed in yet starts from its template, which may be the therapist's own edited copy: wait for it.
  if (!p || (templates == null && !p.edited && !p.content)) return <Loading label="Opening page…" />
  return (
    <LoadedPage
      key={key}
      nid={nid}
      page={p}
      templates={templates}
      defaultId={defaultId}
      nb={nb}
      onChanged={onChanged}
      onReload={reload}
      readOnly={readOnly}
      compact={compact}
      now={now}
    />
  )
}
