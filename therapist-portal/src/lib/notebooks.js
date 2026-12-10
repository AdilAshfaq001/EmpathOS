import { useCallback, useEffect, useState } from 'react'
import { addDoc, collection, deleteDoc, doc, onSnapshot, serverTimestamp, setDoc } from 'firebase/firestore'
import { db } from '../firebase'
import { api } from './api'
import { toDate } from './format'

/** Notebook API (design doc v2, section 3.16). Every call decrypts or encrypts on the backend. */
export const nbApi = {
  list: () => api('/notebooks'),
  searchText: () => api('/notebooks/search-text'),
  get: (nid) => api(`/notebooks/${nid}`),
  page: (nid, pid) => api(`/notebooks/${nid}/pages/${pid}`),
  savePage: (nid, pid, body) => api(`/notebooks/${nid}/pages/${pid}`, { method: 'PUT', body }),
  newPage: (nid, body) => api(`/notebooks/${nid}/pages`, { method: 'POST', body }),
  finalize: (nid, pid) => api(`/notebooks/${nid}/pages/${pid}/finalize`, { method: 'POST' }),
  addendum: (nid, pid, text) => api(`/notebooks/${nid}/pages/${pid}/addenda`, { method: 'POST', body: { text } }),
  versions: (nid, pid) => api(`/notebooks/${nid}/pages/${pid}/versions`),
  version: (nid, pid, vid) => api(`/notebooks/${nid}/pages/${pid}/versions/${vid}`),
  saveSummary: (nid, text) => api(`/notebooks/${nid}/summary`, { method: 'PUT', body: { text } }),
  summaryVersions: (nid) => api(`/notebooks/${nid}/summary/versions`),
  addFollowUp: (nid, text, pageId) => api(`/notebooks/${nid}/followups`, { method: 'POST', body: { text, pageId } }),
  updateFollowUp: (nid, fid, body) => api(`/notebooks/${nid}/followups/${fid}`, { method: 'PATCH', body }),
  deleteFollowUp: (nid, fid) => api(`/notebooks/${nid}/followups/${fid}`, { method: 'DELETE' }),
}

export const notebookId = (tid, uid) => `${tid}_${uid}`

// ----------------------------------------------------------------------------- templates
export const BUILTIN_TEMPLATES = [
  {
    id: 'SOAP',
    name: 'SOAP',
    builtin: true,
    sections: [
      { heading: 'Subjective', hint: 'What the client tells you' },
      { heading: 'Objective', hint: 'What you observe' },
      { heading: 'Assessment', hint: 'Your clinical view' },
      { heading: 'Plan', hint: 'Next steps and follow-ups' },
    ],
  },
  {
    id: 'DAP',
    name: 'DAP',
    builtin: true,
    sections: [
      { heading: 'Data', hint: 'What the client said and what you observed' },
      { heading: 'Assessment', hint: 'Your clinical view' },
      { heading: 'Plan', hint: 'Next steps and follow-ups' },
    ],
  },
  { id: 'Blank', name: 'Blank', builtin: true, sections: [] },
]
export const DEFAULT_TEMPLATE = 'SOAP'
export const BLANK = 'Blank' // the one template that can't be edited or deleted
const BUILTIN_IDS = new Set(BUILTIN_TEMPLATES.map((t) => t.id))
export const MAX_SECTIONS = 12
export const FREE_PAGE_SUGGESTIONS = ['Background', 'Treatment plan', 'Things to follow up']

const ESC = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }
export const escapeHtml = (s) => String(s).replace(/[&<>"]/g, (c) => ESC[c])

/** Editor HTML for a template: one heading per section with an empty paragraph under it. */
export function templateHtml(t) {
  if (!t?.sections?.length) return ''
  return t.sections.map((s) => `<h3>${escapeHtml(s.heading)}</h3><p></p>`).join('')
}

/**
 * Every template the therapist can use, in order: the built-ins, Blank, then their own.
 * A built-in they edited is their copy (a doc with the built-in's id); one they deleted
 * is a doc with `hidden: true` and isn't listed. Blank is always there, unchanged.
 */
export function allTemplates(custom = []) {
  const own = new Map(custom.map((t) => [t.id, t]))
  const out = []
  for (const b of BUILTIN_TEMPLATES) {
    if (b.id === BLANK) continue
    const mine = own.get(b.id)
    if (!mine) out.push({ ...b, builtinId: b.id })
    else if (!mine.hidden) out.push({ ...mine, builtin: true, builtinId: b.id, edited: true })
  }
  out.push(BUILTIN_TEMPLATES.find((b) => b.id === BLANK))
  return [...out, ...custom.filter((t) => !BUILTIN_IDS.has(t.id))]
}

/** Built-ins the therapist deleted (so they can bring them back). */
export const hiddenBuiltins = (custom = []) => custom.filter((t) => BUILTIN_IDS.has(t.id) && t.hidden)

/** A template by the name a page stored. An edited built-in is still found by its original name. */
export function findTemplate(name, custom = []) {
  const all = allTemplates(custom)
  return all.find((t) => t.name === name) || all.find((t) => t.builtinId === name) || null
}

/** heading text -> hint, used as the placeholder under each heading. */
export function sectionHints(t) {
  const m = {}
  for (const s of t?.sections || []) m[s.heading] = s.hint || ''
  return m
}

/**
 * Trim and validate a template before it's written to Firestore (rules check the same limits).
 * `others`: the other templates, whose names it may not take.
 */
export function cleanTemplate({ name, sections }, others = BUILTIN_TEMPLATES) {
  const n = (name || '').replace(/\s+/g, ' ').trim()
  const secs = (sections || [])
    .map((s) => ({ heading: (s.heading || '').replace(/\s+/g, ' ').trim().slice(0, 60), hint: (s.hint || '').trim().slice(0, 120) }))
    .filter((s) => s.heading)
  if (!n) return { error: 'Give the template a name.' }
  if (n.length > 60) return { error: 'Keep the name under 60 characters.' }
  if (n.toLowerCase() === BLANK.toLowerCase()) return { error: `"${n}" is a built-in template. Choose another name.` }
  const clash = others.find((t) => t.name.toLowerCase() === n.toLowerCase())
  if (clash)
    return {
      error: clash.builtin
        ? `"${n}" is a built-in template. Choose another name.`
        : `You already have a template called "${n}". Choose another name.`,
    }
  if (secs.length > MAX_SECTIONS) return { error: `Use at most ${MAX_SECTIONS} sections.` }
  return { value: { name: n, sections: secs } }
}

/**
 * The therapist's own templates (W10), live from therapists/{uid}/templates, and the id of the
 * template they chose as default (therapists/{uid}/settings/notebook). `rows` stays null until both have loaded.
 */
export function useTemplates(uid) {
  const [state, setState] = useState({ uid: null, rows: null, defaultId: undefined, error: '' })
  useEffect(() => {
    if (!uid) return undefined
    const base = (s) => (s.uid === uid ? s : { uid, rows: null, defaultId: undefined, error: '' })
    const offRows = onSnapshot(
      collection(db, 'therapists', uid, 'templates'),
      (snap) => {
        const rows = snap.docs.map((d) => ({ id: d.id, ...d.data() }))
        rows.sort((a, b) => a.name.localeCompare(b.name))
        setState((s) => ({ ...base(s), rows, error: '' }))
      },
      (e) => setState((s) => ({ ...base(s), rows: [], error: e.message })),
    )
    const offDefault = onSnapshot(
      doc(db, 'therapists', uid, 'settings', 'notebook'),
      (snap) => setState((s) => ({ ...base(s), defaultId: (snap.exists?.() && snap.data().defaultTemplate) || null })),
      () => setState((s) => ({ ...base(s), defaultId: null })),
    )
    return () => {
      offRows()
      offDefault()
    }
  }, [uid])
  if (state.uid !== uid) return { rows: null, defaultId: null, error: '' }
  return { rows: state.defaultId === undefined ? null : state.rows, defaultId: state.defaultId ?? null, error: state.error }
}

/** The template new session pages start from: the therapist's choice, else SOAP, else Blank. */
export function defaultTemplate(custom = [], defaultId = null) {
  const all = allTemplates(custom)
  return (
    all.find((t) => t.id === defaultId) ||
    all.find((t) => t.builtinId === DEFAULT_TEMPLATE) ||
    all.find((t) => t.id === BLANK)
  )
}

export const setDefaultTemplate = (uid, id) =>
  setDoc(doc(db, 'therapists', uid, 'settings', 'notebook'), { defaultTemplate: id, updatedAt: serverTimestamp() })

export async function saveTemplate(uid, id, value) {
  const data = { ...value, updatedAt: serverTimestamp() }
  if (id) await setDoc(doc(db, 'therapists', uid, 'templates', id), data)
  else return (await addDoc(collection(db, 'therapists', uid, 'templates'), data)).id
  return id
}

export const deleteTemplate = (uid, id) => deleteDoc(doc(db, 'therapists', uid, 'templates', id))

/** Delete a built-in for this therapist: it's kept as a hidden marker, so it can come back. */
export const hideTemplate = (uid, t) =>
  setDoc(doc(db, 'therapists', uid, 'templates', t.builtinId), { name: t.name, sections: [], hidden: true, updatedAt: serverTimestamp() })

/** Any text outside headings? (Used to decide whether a template may replace the page.) */
export function hasTypedText(editor) {
  if (!editor) return false
  let typed = false
  editor.state.doc.descendants((node) => {
    if (typed || node.type.name === 'heading') return false
    if (node.isText && node.text.trim()) typed = true
    return !typed
  })
  return typed
}

const nodeText = (n) => (n.text || '') + (n.content || []).map(nodeText).join('')
const isSectionHeading = (n, names) => n.type === 'heading' && n.attrs?.level === 3 && names.has(nodeText(n).trim())
const hasText = (nodes) => nodes.some((n) => nodeText(n).trim() || (n.type !== 'paragraph' && n.type !== 'heading'))

/**
 * Switch a page (editor JSON) from one template to another without touching what was written.
 * The template's headings are renamed in order and the text under each one stays where it is.
 * New sections are added empty at the end. If the new template has fewer sections, the extra
 * ones are kept with their old heading when they hold text, and dropped when empty.
 * A page with no template headings yet keeps its text under the first new heading.
 */
export function switchTemplate(docJson, from, to, all = []) {
  const blocks = docJson?.content || []
  let names = new Set((from?.sections || []).map((s) => s.heading))
  if (!blocks.some((n) => isSectionHeading(n, names))) names = new Set(all.flatMap((t) => t.sections.map((s) => s.heading)))
  const pre = []
  const secs = []
  for (const n of blocks) {
    if (isSectionHeading(n, names)) secs.push({ heading: n, body: [] })
    else if (secs.length) secs[secs.length - 1].body.push(n)
    else pre.push(n)
  }
  const head = (text) => ({ type: 'heading', attrs: { level: 3 }, content: [{ type: 'text', text }] })
  const empty = [{ type: 'paragraph' }]
  const next = to?.sections || []
  let lead = pre
  if (!secs.length && next.length && hasText(pre)) {
    secs.push({ heading: null, body: pre })
    lead = []
  }
  const out = [...lead]
  for (let i = 0; i < Math.max(next.length, secs.length); i++) {
    const old = secs[i]
    if (i < next.length) out.push(head(next[i].heading), ...(old && old.body.length ? old.body : empty))
    else if (hasText(old.body)) out.push(...(old.heading ? [old.heading] : []), ...old.body)
  }
  return { type: 'doc', content: out.length ? out : empty }
}

// ----------------------------------------------------------------------------- notebook data
/** One notebook (pages meta, pinned summary, follow-ups) with a reload function. */
export function useNotebook(nid) {
  const [state, setState] = useState({ nid: null, nb: null, error: '', status: 0 })
  const load = useCallback(async () => {
    try {
      const nb = await nbApi.get(nid)
      setState({ nid, nb, error: '', status: 0 })
    } catch (e) {
      setState((s) => ({ nid, nb: s.nid === nid ? s.nb : null, error: e.message, status: e.status || 0 }))
    }
  }, [nid])
  useEffect(() => {
    if (!nid) return undefined
    let live = true
    nbApi
      .get(nid)
      .then((nb) => live && setState({ nid, nb, error: '', status: 0 }))
      .catch((e) => live && setState({ nid, nb: null, error: e.message, status: e.status || 0 }))
    return () => {
      live = false
    }
  }, [nid])
  const mine = state.nid === nid ? state : { nb: null, error: '', status: 0 }
  return { ...mine, reload: load }
}

/**
 * Which follow-ups show on a page (mirrors api/app/notebooks.py followups_for_page):
 * added on this page; still open and added on an earlier session page or a free
 * page (carried over); or ticked on this page.
 */
export function followupsForPage(pages, followUps, pid) {
  const byId = Object.fromEntries((pages || []).map((p) => [p.id, p]))
  const page = byId[pid] || {}
  const n = page.sessionNumber || 0
  const added = []
  const carried = []
  for (const f of followUps || []) {
    if (f.sourcePageId === pid) {
      added.push(f)
      continue
    }
    const src = byId[f.sourcePageId] || {}
    const earlier = src.type === 'free' || (src.type === 'session' && (src.sessionNumber || 0) < n)
    if (page.type === 'session' && earlier && (!f.done || f.donePageId === pid)) carried.push(f)
  }
  return { added, carried }
}

const DAY = 864e5
const shortDate = (d) => d.toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'Asia/Karachi' })

/** "Today", "Yesterday" or "26 Nov". */
export function relDay(v, now = new Date()) {
  const d = toDate(v)
  if (!d) return ''
  const key = (x) => new Date(x.getTime() + 5 * 3600e3).toISOString().slice(0, 10)
  if (key(d) === key(now)) return 'Today'
  if (key(d) === key(new Date(now.getTime() - DAY))) return 'Yesterday'
  return shortDate(d)
}

/** Same as relDay but for the middle of a sentence: "today", "yesterday", "26 Nov". */
export function relDayInline(v, now = new Date()) {
  const r = relDay(v, now)
  return r === 'Today' || r === 'Yesterday' ? r.toLowerCase() : r
}

/** Page-list label: { title, sub } (W9). */
export function pageLabel(p, now = new Date()) {
  if (p.type === 'session') {
    const when = relDay(p.sessionStart, now)
    const state = p.status === 'finalized' ? 'final' : p.edited ? 'draft' : 'not started'
    const add = p.addendaCount ? ` + ${p.addendaCount} addend${p.addendaCount === 1 ? 'um' : 'a'}` : ''
    return { title: `Session ${p.sessionNumber || '?'}`, sub: `${when} · ${state}${add}` }
  }
  const rd = relDayInline(p.updatedAt, now)
  return { title: p.title || 'Untitled page', sub: rd ? `Edited ${rd}` : 'Page' }
}

/** Session pages that come before `pid` (for "Past sessions" in the room). */
export function pastSessionPages(pages, pid) {
  const cur = (pages || []).find((p) => p.id === pid)
  const n = cur?.sessionNumber || Infinity
  return (pages || []).filter((p) => p.type === 'session' && p.id !== pid && (p.sessionNumber || 0) < n)
}

// ----------------------------------------------------------------------------- search (in the browser)
const norm = (s) => (s || '').toLowerCase()

export function searchTerms(q) {
  return norm(q).split(/\s+/).filter((t) => t.length > 0)
}

/** Every term must appear in the title, text or tags. */
export function searchNotes(entries, q) {
  const terms = searchTerms(q)
  if (!terms.length) return []
  return (entries || [])
    .filter((e) => {
      const hay = `${norm(e.title)}\n${norm(e.text)}\n${(e.tags || []).map(norm).join(' ')}`
      return terms.every((t) => hay.includes(t))
    })
    .map((e) => ({ ...e, snippet: snippet(e.text || '', terms) }))
}

/** A short piece of text around the first match. */
export function snippet(text, terms, radius = 70) {
  const flat = (text || '').replace(/\s+/g, ' ').trim()
  const low = flat.toLowerCase()
  let i = -1
  let len = 0
  for (const t of terms) {
    const j = low.indexOf(t)
    if (j >= 0 && (i < 0 || j < i)) {
      i = j
      len = t.length
    }
  }
  if (i < 0) return flat.length > radius * 2 ? `${flat.slice(0, radius * 2).trimEnd()}…` : flat
  const a = Math.max(0, i - radius)
  const b = Math.min(flat.length, i + len + radius)
  return `${a > 0 ? '…' : ''}${flat.slice(a, b).trim()}${b < flat.length ? '…' : ''}`
}

/** Split text into [{text, hit}] parts for <mark> highlighting. */
export function highlight(text, terms) {
  const ts = [...new Set(terms.filter(Boolean))].sort((a, b) => b.length - a.length)
  if (!ts.length || !text) return [{ text: text || '', hit: false }]
  const re = new RegExp(`(${ts.map((t) => t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|')})`, 'gi')
  return text
    .split(re)
    .filter((p) => p !== '')
    .map((p) => ({ text: p, hit: ts.includes(p.toLowerCase()) }))
}

/** Filters for "My notebooks": tag and last-edited window (days, 0 = any). */
export function filterNotebooks(rows, { q = '', tag = '', days = 0 } = {}, now = new Date()) {
  const n = norm(q).trim()
  return (rows || []).filter((r) => {
    if (n && !norm(r.clientDisplayName).includes(n)) return false
    if (tag && !(r.tags || []).includes(tag)) return false
    if (days) {
      const d = toDate(r.lastEditedAt)
      if (!d || now.getTime() - d.getTime() > days * DAY) return false
    }
    return true
  })
}
