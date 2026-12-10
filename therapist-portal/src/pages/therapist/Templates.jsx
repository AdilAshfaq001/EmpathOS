import { useState } from 'react'
import { Link } from 'react-router'
import { useSession } from '../../auth/session'
import { PageHeader } from '../../components/AppShell'
import Icon from '../../components/Icon'
import { Alert, Button, Chip, Field, Loading, Modal, Panel } from '../../components/ui'
import {
  BLANK,
  DEFAULT_TEMPLATE,
  MAX_SECTIONS,
  allTemplates,
  cleanTemplate,
  defaultTemplate,
  deleteTemplate,
  hiddenBuiltins,
  hideTemplate,
  saveTemplate,
  setDefaultTemplate,
  useTemplates,
} from '../../lib/notebooks'

function describe(t) {
  if (!t.sections.length) return 'No sections, an empty page'
  if (t.builtin) return t.sections.map((s) => s.heading).join(', ')
  return `Your own · ${t.sections.length} section${t.sections.length === 1 ? '' : 's'}`
}

/** Blank is the only template that is never edited or deleted. */
const locked = (t) => t.id === BLANK

function EditModal({ uid, initial, others, onClose, onSaved }) {
  const [name, setName] = useState(initial.name || '')
  const [sections, setSections] = useState(initial.sections?.length ? initial.sections : [{ heading: '', hint: '' }])
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const set = (i, patch) => setSections(sections.map((s, j) => (j === i ? { ...s, ...patch } : s)))
  const move = (i, d) => {
    const next = [...sections]
    ;[next[i], next[i + d]] = [next[i + d], next[i]]
    setSections(next)
  }
  async function save(e) {
    e.preventDefault()
    const r = cleanTemplate({ name, sections }, others)
    if (r.error) return setError(r.error)
    setBusy(true)
    setError('')
    try {
      const id = await saveTemplate(uid, initial.id || null, r.value)
      onSaved(id)
    } catch (x) {
      setError(x.code === 'permission-denied' ? "You can't save this template. Check the name and sections." : x.message)
      setBusy(false)
    }
  }
  return (
    <Modal title={initial.id ? `Edit ${initial.name}` : 'New template'} onClose={onClose}>
      <form className="stack" onSubmit={save}>
        {error && <Alert tone="error">{error}</Alert>}
        <Field label="Name" maxLength={60} value={name} onChange={(e) => setName(e.target.value)} autoFocus />
        <div className="secs">
          <span className="mlbl2">Sections</span>
          {sections.map((s, i) => (
            <div key={i} className="sece">
              <div className="f1">
                <input
                  className="inp"
                  aria-label={`Section ${i + 1} heading`}
                  placeholder="Heading, e.g. Presenting concern"
                  maxLength={60}
                  value={s.heading}
                  onChange={(e) => set(i, { heading: e.target.value })}
                />
                <input
                  className="inp sm"
                  aria-label={`Section ${i + 1} hint`}
                  placeholder="Hint shown under the heading (optional)"
                  maxLength={120}
                  value={s.hint}
                  onChange={(e) => set(i, { hint: e.target.value })}
                />
              </div>
              <div className="secb">
                <button type="button" className="ib xs" aria-label="Move up" disabled={i === 0} onClick={() => move(i, -1)}>
                  <Icon name="down" size={15} className="flip" />
                </button>
                <button
                  type="button"
                  className="ib xs"
                  aria-label="Move down"
                  disabled={i === sections.length - 1}
                  onClick={() => move(i, 1)}
                >
                  <Icon name="down" size={15} />
                </button>
                <button
                  type="button"
                  className="ib xs"
                  aria-label={`Remove section ${i + 1}`}
                  onClick={() => setSections(sections.filter((_, j) => j !== i))}
                >
                  <Icon name="trash" size={15} />
                </button>
              </div>
            </div>
          ))}
          {sections.length < MAX_SECTIONS && (
            <button type="button" className="lnk left" onClick={() => setSections([...sections, { heading: '', hint: '' }])}>
              <Icon name="plus" size={14} />
              Add section
            </button>
          )}
        </div>
        <p className="wp sm">Templates hold headings only, never client details.</p>
        <div className="rowb end">
          <Button type="button" variant="ghost" onClick={onClose}>Cancel</Button>
          <Button busy={busy}>Save template</Button>
        </div>
      </form>
    </Modal>
  )
}

export default function Templates() {
  const s = useSession()
  const uid = s.user?.uid
  const { rows, defaultId, error } = useTemplates(uid)
  const [sel, setSel] = useState(DEFAULT_TEMPLATE)
  const [editing, setEditing] = useState(null)
  const [confirm, setConfirm] = useState(null)
  const [actionError, setActionError] = useState('')
  if (!rows && !error) return <Loading label="Loading templates…" />

  const all = allTemplates(rows || [])
  const hidden = hiddenBuiltins(rows || [])
  const cur = all.find((t) => t.id === sel) || all[0]
  const def = defaultTemplate(rows || [], defaultId)
  // What new session pages would start with if `t` were deleted.
  const fallback = (t) => all.find((x) => x.id !== t.id && x.builtinId === DEFAULT_TEMPLATE) || all.find((x) => x.id === BLANK)
  async function act(fn) {
    setActionError('')
    try {
      await fn()
    } catch (x) {
      setActionError(x.code === 'permission-denied' ? "That change wasn't allowed. Try again later." : x.message)
    }
  }
  const copyName = (n) => {
    let i = 1
    let name = `${n} (copy)`
    while (all.some((t) => t.name.toLowerCase() === name.toLowerCase())) name = `${n} (copy ${++i})`
    return name.slice(0, 60)
  }

  return (
    <>
      <PageHeader
        title="Templates"
        crumb={<Link to="/notebooks">Notebooks</Link>}
        right={<Button icon="plus" onClick={() => setEditing({ name: '', sections: [] })}>New template</Button>}
      />
      <div className="wc">
        {(error || actionError) && <Alert tone="error">{error || actionError}</Alert>}
        <div className="g2w">
          <Panel title="Your templates">
            <div className="tps" role="listbox" aria-label="Templates">
              {all.map((t) => (
                <button
                  key={t.id}
                  role="option"
                  aria-selected={t.id === cur.id}
                  className={t.id === cur.id ? 'on' : ''}
                  onClick={() => setSel(t.id)}
                >
                  <Icon name="doc2" size={20} />
                  <div className="f1">
                    <strong>{t.name}</strong>
                    <small>{describe(t)}</small>
                  </div>
                  {t.id === def.id && <Chip tone="ok">Default</Chip>}
                  {t.builtin && t.id !== def.id && t.id !== BLANK && <Chip tone="mut">{t.edited ? 'Edited' : 'Built in'}</Chip>}
                </button>
              ))}
            </div>
            <p className="wp sm">
              {def.id === BLANK ? 'New session pages start blank.' : `New session pages start with ${def.name}.`} You can switch the
              template on any draft page.
            </p>
            {hidden.length > 0 && (
              <button type="button" className="lnk left" onClick={() => act(() => Promise.all(hidden.map((t) => deleteTemplate(uid, t.id))))}>
                <Icon name="undo" size={14} />
                Bring back {hidden.map((t) => t.name).join(' and ')}
              </button>
            )}
          </Panel>
          <Panel
            title={`Preview: ${cur.name}`}
            right={
              cur.id === def.id ? (
                <Chip tone="ok">Default</Chip>
              ) : (
                <Button size="sm" variant="sec" icon="check" onClick={() => act(() => setDefaultTemplate(uid, cur.id))}>
                  Set as default
                </Button>
              )
            }
          >
            {cur.sections.length ? (
              <div className="tpv">
                {cur.sections.map((x, i) => (
                  <div key={i}>
                    <strong>{x.heading}</strong>
                    {x.hint && <small>{x.hint}</small>}
                  </div>
                ))}
              </div>
            ) : (
              <p className="wp sm">A blank page with no headings.</p>
            )}
            <div className="rowb">
              {!locked(cur) && (
                <Button size="sm" variant="sec" icon="edit" onClick={() => setEditing(cur)}>Edit sections</Button>
              )}
              <Button
                size="sm"
                variant="ghost"
                icon="copy"
                onClick={() => setEditing({ name: copyName(cur.name), sections: cur.sections.map((x) => ({ ...x })) })}
              >
                Duplicate
              </Button>
              {cur.edited && (
                <Button size="sm" variant="ghost" icon="undo" onClick={() => act(() => deleteTemplate(uid, cur.id))}>
                  Reset to original
                </Button>
              )}
              {!locked(cur) && (
                <Button size="sm" variant="ghost" className="dang" icon="trash" onClick={() => setConfirm(cur)}>
                  Delete
                </Button>
              )}
            </div>
            {locked(cur) && <p className="wp sm">Blank is always available, so it can't be edited or deleted.</p>}
          </Panel>
        </div>
      </div>
      {editing && (
        <EditModal
          uid={uid}
          initial={editing}
          others={all.filter((t) => !editing.id || t.id !== editing.id)}
          onClose={() => setEditing(null)}
          onSaved={(id) => {
            setEditing(null)
            setSel(id)
          }}
        />
      )}
      {confirm && (
        <Modal title={`Delete ${confirm.name}?`} onClose={() => setConfirm(null)}>
          <p className="wp">
            Pages that already used it keep their text. New pages can't start from it any more.
            {confirm.builtin && ' You can bring a built-in template back later.'}
            {confirm.id === def.id &&
              ` It's your default, so new session pages will start ${fallback(confirm).id === BLANK ? 'blank' : `with ${fallback(confirm).name}`}.`}
          </p>
          <div className="rowb end">
            <Button variant="ghost" onClick={() => setConfirm(null)}>Back</Button>
            <Button
              variant="danger"
              onClick={async () => {
                const t = confirm
                setConfirm(null)
                await act(() => (t.builtin ? hideTemplate(uid, t) : deleteTemplate(uid, t.id)))
                setSel(DEFAULT_TEMPLATE)
              }}
            >
              Delete template
            </Button>
          </div>
        </Modal>
      )}
    </>
  )
}
