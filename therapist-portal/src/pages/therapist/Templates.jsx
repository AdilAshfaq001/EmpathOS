import { useState } from 'react'
import { Link } from 'react-router'
import { useSession } from '../../auth/session'
import { PageHeader } from '../../components/AppShell'
import Icon from '../../components/Icon'
import { Alert, Button, Chip, Field, Loading, Modal, Panel } from '../../components/ui'
import {
  BUILTIN_TEMPLATES,
  DEFAULT_TEMPLATE,
  MAX_SECTIONS,
  cleanTemplate,
  deleteTemplate,
  saveTemplate,
  useTemplates,
} from '../../lib/notebooks'

function describe(t) {
  if (!t.sections.length) return 'No sections, an empty page'
  if (t.builtin) return t.sections.map((s) => s.heading).join(', ')
  return `Your own · ${t.sections.length} section${t.sections.length === 1 ? '' : 's'}`
}

function EditModal({ uid, initial, onClose, onSaved }) {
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
    const r = cleanTemplate({ name, sections })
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
                  <Icon name="down" size={15} className="up" />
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
  const { rows, error } = useTemplates(uid)
  const [sel, setSel] = useState(DEFAULT_TEMPLATE)
  const [editing, setEditing] = useState(null)
  const [confirm, setConfirm] = useState(null)
  const [actionError, setActionError] = useState('')
  if (!rows && !error) return <Loading label="Loading templates…" />

  const all = [...BUILTIN_TEMPLATES, ...(rows || [])]
  const cur = all.find((t) => t.id === sel) || all[0]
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
                  {t.name === DEFAULT_TEMPLATE && <Chip tone="ok">Default</Chip>}
                  {t.builtin && t.name !== DEFAULT_TEMPLATE && <Chip tone="mut">Built in</Chip>}
                </button>
              ))}
            </div>
            <p className="wp sm">New session pages start with SOAP. You can switch the template on any draft page.</p>
          </Panel>
          <Panel title={`Preview: ${cur.name}`}>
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
              {!cur.builtin && (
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
              {!cur.builtin && (
                <Button size="sm" variant="ghost" className="dang" icon="trash" onClick={() => setConfirm(cur)}>
                  Delete
                </Button>
              )}
            </div>
          </Panel>
        </div>
      </div>
      {editing && (
        <EditModal
          uid={uid}
          initial={editing}
          onClose={() => setEditing(null)}
          onSaved={(id) => {
            setEditing(null)
            setSel(id)
          }}
        />
      )}
      {confirm && (
        <Modal title={`Delete ${confirm.name}?`} onClose={() => setConfirm(null)}>
          <p className="wp">Pages that already used it keep their text. New pages can't start from it any more.</p>
          <div className="rowb end">
            <Button variant="ghost" onClick={() => setConfirm(null)}>Back</Button>
            <Button
              variant="danger"
              onClick={async () => {
                setActionError('')
                try {
                  await deleteTemplate(uid, confirm.id)
                  setSel(DEFAULT_TEMPLATE)
                } catch (x) {
                  setActionError(x.message)
                }
                setConfirm(null)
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
