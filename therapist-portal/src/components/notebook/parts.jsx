import { useEffect, useState } from 'react'
import Icon from '../Icon'
import { Alert, Button, Modal } from '../ui'
import { clearDraft, readDraft, saveLabel, useAutosave } from '../../lib/autosave'
import { fmtDateTime } from '../../lib/format'
import { nbApi } from '../../lib/notebooks'

/** "Encrypted · saved" indicator (section 3.16). */
export function SaveState({ state }) {
  const tone = state.status === 'conflict' ? 'bad' : state.status === 'offline' ? 'warn' : ''
  return (
    <span className={`sv ${tone}`} role="status" aria-live="polite">
      <Icon name={state.status === 'offline' || state.status === 'conflict' ? 'alert' : 'lock'} size={13} />
      {saveLabel(state)}
    </span>
  )
}

/**
 * Follow-up checklist. Items are written by the therapist; ticking one on a
 * page records that page (so it shows there as done and stops carrying over).
 */
export function FollowUps({ nid, pageId, items, carriedIds, onChanged, canAdd = true, readOnly, empty = 'No follow-ups yet.' }) {
  const [text, setText] = useState('')
  const [busy, setBusy] = useState('')
  const [error, setError] = useState('')

  async function go(id, fn) {
    setBusy(id)
    setError('')
    try {
      await fn()
      await onChanged?.()
      return true
    } catch (e) {
      setError(e.message)
      return false
    } finally {
      setBusy('')
    }
  }
  async function add(e) {
    e.preventDefault()
    const t = text.trim()
    if (t && (await go('add', () => nbApi.addFollowUp(nid, t, pageId || null)))) setText('')
  }

  return (
    <div className="fu">
      {error && <Alert tone="error">{error}</Alert>}
      {!items.length && <p className="wp sm">{empty}</p>}
      {items.map((f) => (
        <div key={f.id} className={`fui${f.done ? ' d' : ''}`}>
          <label>
            <input
              type="checkbox"
              checked={!!f.done}
              disabled={readOnly || busy === f.id}
              onChange={() => go(f.id, () => nbApi.updateFollowUp(nid, f.id, { done: !f.done, pageId: pageId || null }))}
            />
            <span>
              {f.text}
              {carriedIds?.has(f.id) && <small> · from an earlier page</small>}
            </span>
          </label>
          {!readOnly && (
            <button
              type="button"
              className="ib xs"
              aria-label={`Delete follow-up: ${f.text}`}
              title="Delete"
              disabled={busy === f.id}
              onClick={() => go(f.id, () => nbApi.deleteFollowUp(nid, f.id))}
            >
              <Icon name="trash" size={15} />
            </button>
          )}
        </div>
      ))}
      {canAdd && !readOnly && (
        <form className="fua" onSubmit={add}>
          <input
            className="inp"
            aria-label="New follow-up"
            placeholder="Add a follow-up, e.g. ask how the breathing exercise went"
            maxLength={200}
            value={text}
            onChange={(e) => setText(e.target.value)}
          />
          <Button size="sm" variant="sec" busy={busy === 'add'} disabled={!text.trim()}>
            Add
          </Button>
        </form>
      )}
    </div>
  )
}

function SummaryHistory({ nid, onUse, onClose }) {
  const [rows, setRows] = useState(null)
  const [error, setError] = useState('')
  useEffect(() => {
    let live = true
    nbApi
      .summaryVersions(nid)
      .then((r) => live && setRows(r.versions))
      .catch((e) => live && setError(e.message))
    return () => {
      live = false
    }
  }, [nid])
  return (
    <Modal title="Earlier versions of the summary" onClose={onClose}>
      {error && <Alert tone="error">{error}</Alert>}
      {!rows && !error && <p className="wp sm">Loading…</p>}
      {rows && !rows.length && <p className="wp sm">No earlier versions yet. A version is kept at most every 10 minutes while you edit.</p>}
      <div className="vers">
        {(rows || []).map((v) => (
          <div key={v.id} className="ver">
            <small>{fmtDateTime(v.savedAt)}</small>
            <p className="wp">{v.text || <span className="mu">Empty</span>}</p>
            <Button size="sm" variant="sec" onClick={() => onUse(v.text)}>Use this version</Button>
          </div>
        ))}
      </div>
    </Modal>
  )
}

/**
 * Pinned summary: a short note the therapist keeps up to date (never generated).
 * Autosaves like pages; earlier versions are kept on the server.
 */
export function PinnedSummary({ nid, text, compact }) {
  const [value, setValue] = useState(text || '')
  const key = `empathos.draft.${nid}.summary`
  const [draft, setDraft] = useState(() => {
    const d = readDraft(key)
    return d && d.value !== (text || '') ? d : null
  })
  const [history, setHistory] = useState(false)
  const auto = useAutosave({ key, save: (v) => nbApi.saveSummary(nid, v) })

  function set(v) {
    setValue(v)
    auto.change(v)
  }

  return (
    <div className="pin">
      {draft && (
        <Alert tone="warn">
          You have unsaved changes to this summary from {fmtDateTime(draft.at)} on this device.{' '}
          <button className="lnk" onClick={() => { set(draft.value); setDraft(null) }}>Restore them</button> ·{' '}
          <button className="lnk" onClick={() => { clearDraft(key); setDraft(null) }}>Discard</button>
        </Alert>
      )}
      <textarea
        className={`inp ta${compact ? '' : ' tall'}`}
        aria-label="Pinned summary"
        placeholder="Key concerns, goals and important facts. Shown beside the video in every session with this client."
        maxLength={2000}
        value={value}
        onChange={(e) => set(e.target.value)}
      />
      <div className="rowb between">
        <small className="mu">Written by you · {value.length}/2000</small>
        <div className="rowb">
          <button type="button" className="lnk sm" onClick={() => setHistory(true)}>
            <Icon name="history" size={14} />
            History
          </button>
          <SaveState state={auto} />
        </div>
      </div>
      {auto.status === 'conflict' && <Alert tone="error">{auto.error}</Alert>}
      {history && (
        <SummaryHistory
          nid={nid}
          onClose={() => setHistory(false)}
          onUse={(t) => {
            set(t)
            setHistory(false)
          }}
        />
      )}
    </div>
  )
}
