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
export const MAX_SECTIONS = 12
export const FREE_PAGE_SUGGESTIONS = ['Background', 'Treatment plan', 'Things to follow up']

const ESC = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }
export const escapeHtml = (s) => String(s).replace(/[&<>"]/g, (c) => ESC[c])

/** Editor HTML for a template: one heading per section with an empty paragraph under it. */
export function templateHtml(t) {
  if (!t?.sections?.length) return ''
  return t.sections.map((s) => `<h3>${escapeHtml(s.heading)}</h3><p></p>`).join('')
}

export function findTemplate(name, custom = []) {
  return [...BUILTIN_TEMPLATES, ...custom].find((t) => t.name === name) || null
}

/** heading text -> hint, used as the placeholder under each heading. */
export function sectionHints(t) {
  const m = {}
  for (const s of t?.sections || []) m[s.heading] = s.hint || ''
  return m
}

/** Trim and validate a template before it's written to Firestore (rules check the same limits). */
export function cleanTemplate({ name, sections }) {
  const n = (name || '').replace(/\s+/g, ' ').trim()
  const secs = (sections || [])
    .map((s) => ({ heading: (s.heading || '').replace(/\s+/g, ' ').trim().slice(0, 60), hint: (s.hint || '').trim().slice(0, 120) }))
    .filter((s) => s.heading)
  if (!n) return { error: 'Give the template a name.' }
  if (n.length > 60) return { error: 'Keep the name under 60 characters.' }
  if (BUILTIN_TEMPLATES.some((b) => b.name.toLowerCase() === n.toLowerCase()))
    return { error: `"${n}" is a built-in template. Choose another name.` }
  if (secs.length > MAX_SECTIONS) return { error: `Use at most ${MAX_SECTIONS} sections.` }
  return { value: { name: n, sections: secs } }
}

/** The therapist's own templates (W10), live from therapists/{uid}/templates. */
export function useTemplates(uid) {
  const [state, setState] = useState({ uid: null, rows: null, error: '' })
  useEffect(() => {
    if (!uid) return undefined
    return onSnapshot(
      collection(db, 'therapists', uid, 'templates'),
      (snap) => {
        const rows = snap.docs.map((d) => ({ id: d.id, ...d.data() }))
        rows.sort((a, b) => a.name.localeCompare(b.name))
        setState({ uid, rows, error: '' })
      },
      (e) => setState({ uid, rows: [], error: e.message }),
    )
  }, [uid])
  return state.uid === uid ? state : { rows: null, error: '' }
}

export async function saveTemplate(uid, id, value) {
  const data = { ...value, updatedAt: serverTimestamp() }
  if (id) await setDoc(doc(db, 'therapists', uid, 'templates', id), data)
  else return (await addDoc(collection(db, 'therapists', uid, 'templates'), data)).id
  return id
}

export const deleteTemplate = (uid, id) => deleteDoc(doc(db, 'therapists', uid, 'templates', id))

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
