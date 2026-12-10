import { describe, expect, it } from 'vitest'
import {
  BUILTIN_TEMPLATES,
  allTemplates,
  cleanTemplate,
  defaultTemplate,
  hiddenBuiltins,
  filterNotebooks,
  findTemplate,
  followupsForPage,
  highlight,
  notebookId,
  pageLabel,
  pastSessionPages,
  relDay,
  relDayInline,
  searchNotes,
  searchTerms,
  sectionHints,
  snippet,
  switchTemplate,
  templateHtml,
} from './notebooks'

// 3 Dec 2026, 15:00 in Pakistan (UTC+5)
const NOW = new Date('2026-12-03T10:00:00Z')

describe('templates', () => {
  it('turns sections into headings, each with an empty paragraph', () => {
    expect(templateHtml(findTemplate('SOAP'))).toBe(
      '<h3>Subjective</h3><p></p><h3>Objective</h3><p></p><h3>Assessment</h3><p></p><h3>Plan</h3><p></p>',
    )
    expect(templateHtml(findTemplate('DAP'))).toMatch(/^<h3>Data<\/h3>/)
    expect(templateHtml(findTemplate('Blank'))).toBe('')
    expect(templateHtml(null)).toBe('')
  })

  it('escapes headings from custom templates', () => {
    expect(templateHtml({ sections: [{ heading: '<b>x</b> & "y"' }] })).toBe('<h3>&lt;b&gt;x&lt;/b&gt; &amp; &quot;y&quot;</h3><p></p>')
  })

  it('finds built-in and custom templates by name and maps headings to hints', () => {
    const custom = [{ id: 'c1', name: 'Intake', sections: [{ heading: 'Concern', hint: 'In their words' }] }]
    expect(findTemplate('Intake', custom).id).toBe('c1')
    expect(findTemplate('SOAP', custom).builtin).toBe(true)
    expect(findTemplate('Missing', custom)).toBeNull()
    expect(sectionHints(findTemplate('Intake', custom))).toEqual({ Concern: 'In their words' })
    expect(sectionHints(findTemplate('SOAP')).Plan).toBe('Next steps and follow-ups')
    expect(BUILTIN_TEMPLATES.map((t) => t.name)).toEqual(['SOAP', 'DAP', 'Blank'])
  })

  it('lets the therapist edit or delete SOAP and DAP, but Blank always stays as it is', () => {
    const mine = [
      { id: 'SOAP', name: 'SOAP notes', sections: [{ heading: 'Story', hint: '' }] },
      { id: 'DAP', name: 'DAP', sections: [], hidden: true },
      { id: 'c1', name: 'Intake', sections: [{ heading: 'Concern', hint: '' }] },
    ]
    expect(allTemplates(mine).map((t) => t.name)).toEqual(['SOAP notes', 'Blank', 'Intake'])
    expect(allTemplates([]).map((t) => t.name)).toEqual(['SOAP', 'DAP', 'Blank'])
    // pages store the name they were made with: an edited SOAP is still found as "SOAP"
    expect(templateHtml(findTemplate('SOAP', mine))).toBe('<h3>Story</h3><p></p>')
    expect(findTemplate('DAP', mine)).toBeNull()
    expect(findTemplate('Blank', mine).sections).toEqual([])
    expect(hiddenBuiltins(mine).map((t) => t.id)).toEqual(['DAP'])
    expect(cleanTemplate({ name: 'blank', sections: [] }, []).error).toMatch(/built-in/)
    expect(cleanTemplate({ name: 'intake', sections: [] }, allTemplates(mine)).error).toMatch(/already have/)
    expect(cleanTemplate({ name: 'DAP', sections: [] }, allTemplates(mine)).value.name).toBe('DAP')
  })

  it('starts session pages from the chosen default, else SOAP, else Blank', () => {
    const mine = [{ id: 'c1', name: 'Intake', sections: [] }]
    expect(defaultTemplate(mine, 'c1').name).toBe('Intake')
    expect(defaultTemplate(mine, null).name).toBe('SOAP')
    expect(defaultTemplate(mine, 'gone').name).toBe('SOAP') // a deleted default falls back
    expect(defaultTemplate([{ id: 'SOAP', name: 'SOAP', sections: [], hidden: true }], 'SOAP').name).toBe('Blank')
    expect(defaultTemplate([], 'Blank').name).toBe('Blank')
  })

  describe('switching a written page to another template', () => {
    const SOAP = BUILTIN_TEMPLATES[0]
    const DAP = BUILTIN_TEMPLATES[1]
    const BLANK = BUILTIN_TEMPLATES[2]
    const h = (text) => ({ type: 'heading', attrs: { level: 3 }, content: [{ type: 'text', text }] })
    const p = (text) => (text ? { type: 'paragraph', content: [{ type: 'text', text }] } : { type: 'paragraph' })
    const shape = (d) => d.content.map((n) => (n.type === 'heading' ? `# ${n.content[0].text}` : n.content?.[0]?.text || ''))

    it('renames the headings in order and keeps the text under each', () => {
      const page = { type: 'doc', content: [h('Subjective'), p('Slept badly'), h('Objective'), p(''), h('Assessment'), p('Anxious'), h('Plan'), p('')] }
      expect(shape(switchTemplate(page, SOAP, DAP, [SOAP, DAP]))).toEqual(['# Data', 'Slept badly', '# Assessment', '', '# Plan', 'Anxious'])
    })

    it('adds new headings empty, and keeps extra sections only when they hold text', () => {
      const page = { type: 'doc', content: [h('Data'), p('Said a lot'), h('Assessment'), p(''), h('Plan'), p('Diary')] }
      const custom = { name: 'Short', sections: [{ heading: 'Notes' }] }
      expect(shape(switchTemplate(page, DAP, custom, [DAP]))).toEqual(['# Notes', 'Said a lot', '# Plan', 'Diary'])
      const two = { type: 'doc', content: [h('Notes'), p('x')] }
      expect(shape(switchTemplate(two, custom, DAP, [DAP, custom]))).toEqual(['# Data', 'x', '# Assessment', '', '# Plan', ''])
    })

    it('keeps text typed on a blank page under the first heading, and leaves other headings alone', () => {
      expect(shape(switchTemplate({ type: 'doc', content: [p('First thoughts')] }, BLANK, DAP, [DAP]))).toEqual([
        '# Data', 'First thoughts', '# Assessment', '', '# Plan', '',
      ])
      const own = { type: 'doc', content: [p('Intro'), h('My own heading'), p('kept'), h('Data'), p('d')] }
      expect(shape(switchTemplate(own, DAP, SOAP, [SOAP, DAP]))).toEqual(['Intro', '# My own heading', 'kept', '# Subjective', 'd', '# Objective', '', '# Assessment', '', '# Plan', ''])
    })

    it('switching to Blank removes empty headings only', () => {
      const page = { type: 'doc', content: [h('Data'), p('Said a lot'), h('Assessment'), p('')] }
      expect(shape(switchTemplate(page, DAP, BLANK, [DAP]))).toEqual(['# Data', 'Said a lot'])
    })
  })

  it('validates custom templates within the same limits as the Firestore rules', () => {
    expect(cleanTemplate({ name: '   ', sections: [] }).error).toMatch(/name/)
    expect(cleanTemplate({ name: 'soap', sections: [] }).error).toMatch(/built-in/)
    expect(cleanTemplate({ name: 'x'.repeat(61), sections: [] }).error).toMatch(/60/)
    const many = Array.from({ length: 13 }, (_, i) => ({ heading: `Part ${i}` }))
    expect(cleanTemplate({ name: 'Long', sections: many }).error).toMatch(/12/)
    expect(
      cleanTemplate({
        name: '  First   session ',
        sections: [
          { heading: ' Presenting  concern ', hint: ' why now ' },
          { heading: '', hint: 'dropped because it has no heading' },
        ],
      }).value,
    ).toEqual({ name: 'First session', sections: [{ heading: 'Presenting concern', hint: 'why now' }] })
  })
})

describe('follow-ups carried to the next session (same rule as the backend)', () => {
  const pages = [
    { id: 's1', type: 'session', sessionNumber: 1 },
    { id: 's2', type: 'session', sessionNumber: 2 },
    { id: 's3', type: 'session', sessionNumber: 3 },
    { id: 'bg', type: 'free' },
  ]
  const fus = [
    { id: 'a', sourcePageId: 's2', done: false },
    { id: 'b', sourcePageId: 's2', done: true, donePageId: 's3' },
    { id: 'c', sourcePageId: 's1', done: true, donePageId: 's2' },
    { id: 'd', sourcePageId: 'bg', done: false },
    { id: 'e', sourcePageId: 's3', done: false },
  ]
  const ids = (xs) => xs.map((f) => f.id)

  it('shows open items from earlier pages, and items ticked on this page', () => {
    const r = followupsForPage(pages, fus, 's3')
    expect(ids(r.added)).toEqual(['e'])
    expect(ids(r.carried)).toEqual(['a', 'b', 'd'])
  })

  it('stops carrying an item once it is ticked on a page', () => {
    expect(ids(followupsForPage(pages, fus, 's2').carried)).toEqual(['c', 'd'])
    expect(ids(followupsForPage(pages, fus, 's3').carried)).not.toContain('c')
  })

  it('never carries onto free pages or backwards in time', () => {
    expect(followupsForPage(pages, fus, 'bg')).toEqual({ added: [fus[3]], carried: [] })
    const first = followupsForPage(pages, fus, 's1')
    expect(ids(first.added)).toEqual(['c'])
    expect(ids(first.carried)).toEqual(['d'])
  })

  it('copes with unknown pages', () => {
    expect(followupsForPage(pages, fus, 'nope')).toEqual({ added: [], carried: [] })
    expect(followupsForPage(undefined, undefined, 's1')).toEqual({ added: [], carried: [] })
  })
})

describe('dates in Pakistan time', () => {
  it('says Today / Yesterday across the PKT day boundary', () => {
    expect(relDay('2026-12-02T20:00:00Z', NOW)).toBe('Today') // 01:00 on 3 Dec in PKT
    expect(relDay('2026-12-02T18:00:00Z', NOW)).toBe('Yesterday') // 23:00 on 2 Dec in PKT
    expect(relDay('2026-11-26T09:00:00Z', NOW)).toBe('26 Nov')
    expect(relDay(null, NOW)).toBe('')
    expect(relDayInline('2026-12-03T05:00:00Z', NOW)).toBe('today')
    expect(relDayInline('2026-11-26T09:00:00Z', NOW)).toBe('26 Nov')
  })
})

describe('page list labels (W9)', () => {
  it('labels session pages with date, state and addenda', () => {
    const base = { type: 'session', sessionNumber: 3, sessionStart: '2026-12-03T09:00:00Z' }
    expect(pageLabel({ ...base, edited: false, status: 'draft' }, NOW)).toEqual({ title: 'Session 3', sub: 'Today · not started' })
    expect(pageLabel({ ...base, edited: true, status: 'draft' }, NOW).sub).toBe('Today · draft')
    expect(pageLabel({ ...base, status: 'finalized', addendaCount: 1 }, NOW).sub).toBe('Today · final + 1 addendum')
    expect(pageLabel({ ...base, status: 'finalized', addendaCount: 2 }, NOW).sub).toBe('Today · final + 2 addenda')
  })

  it('labels free pages with their title and last edit', () => {
    expect(pageLabel({ type: 'free', title: 'Background', updatedAt: '2026-12-02T12:00:00Z' }, NOW)).toEqual({
      title: 'Background',
      sub: 'Edited yesterday',
    })
    expect(pageLabel({ type: 'free', title: '', updatedAt: '2026-11-20T12:00:00Z' }, NOW)).toEqual({
      title: 'Untitled page',
      sub: 'Edited 20 Nov',
    })
  })

  it('lists only earlier session pages as past sessions', () => {
    const pages = [
      { id: 's3', type: 'session', sessionNumber: 3 },
      { id: 's2', type: 'session', sessionNumber: 2 },
      { id: 's1', type: 'session', sessionNumber: 1 },
      { id: 'bg', type: 'free' },
    ]
    expect(pastSessionPages(pages, 's2').map((p) => p.id)).toEqual(['s1'])
    expect(pastSessionPages(pages, 's3').map((p) => p.id)).toEqual(['s2', 's1'])
  })

  it('builds notebook ids as therapist_client', () => {
    expect(notebookId('t1', 'u9')).toBe('t1_u9')
  })
})

describe('search in the browser', () => {
  const entries = [
    { notebookId: 'n1', pageId: 'p1', title: 'Session 1', text: 'Exam stress and poor sleep since October.', tags: ['anxiety'] },
    { notebookId: 'n1', pageId: 'p2', title: 'Background', text: 'Lives with her mother in Lahore.', tags: [] },
    { notebookId: 'n2', pageId: null, title: 'Pinned summary', text: 'Responds well to small plans.', tags: [] },
  ]

  it('needs every word to match somewhere in the title, text or tags', () => {
    expect(searchNotes(entries, 'exam sleep').map((e) => e.pageId)).toEqual(['p1'])
    expect(searchNotes(entries, 'ANXIETY').map((e) => e.pageId)).toEqual(['p1'])
    expect(searchNotes(entries, 'background lahore').map((e) => e.pageId)).toEqual(['p2'])
    expect(searchNotes(entries, 'exam lahore')).toEqual([])
    expect(searchNotes(entries, '   ')).toEqual([])
    expect(searchTerms('  Exam   Sleep ')).toEqual(['exam', 'sleep'])
  })

  it('cuts a snippet around the first match', () => {
    const long = `${'word '.repeat(60)}the breathing exercise helped ${'more '.repeat(60)}`
    const s = snippet(long, ['breathing'])
    expect(s.startsWith('…')).toBe(true)
    expect(s.endsWith('…')).toBe(true)
    expect(s).toContain('breathing exercise')
    expect(snippet('short text', ['zzz'])).toBe('short text')
  })

  it('splits text into highlighted parts, safely', () => {
    expect(highlight('Exam stress', ['exam'])).toEqual([
      { text: 'Exam', hit: true },
      { text: ' stress', hit: false },
    ])
    expect(highlight('c++ and (x)', ['c++', '(x)']).filter((p) => p.hit).map((p) => p.text)).toEqual(['c++', '(x)'])
    expect(highlight('', ['a'])).toEqual([{ text: '', hit: false }])
  })
})

describe('notebook filters (M19)', () => {
  const rows = [
    { id: 'n1', clientDisplayName: 'Sara M.', tags: ['anxiety', 'sleep'], lastEditedAt: '2026-12-02T10:00:00Z' },
    { id: 'n2', clientDisplayName: 'Bilal R.', tags: ['progress'], lastEditedAt: '2026-10-01T10:00:00Z' },
    { id: 'n3', clientDisplayName: 'Hina T.', tags: [], lastEditedAt: null },
  ]
  const ids = (xs) => xs.map((r) => r.id)
  it('filters by tag, last-edited window and client name', () => {
    expect(ids(filterNotebooks(rows, {}, NOW))).toEqual(['n1', 'n2', 'n3'])
    expect(ids(filterNotebooks(rows, { tag: 'sleep' }, NOW))).toEqual(['n1'])
    expect(ids(filterNotebooks(rows, { days: 7 }, NOW))).toEqual(['n1'])
    expect(ids(filterNotebooks(rows, { days: 90 }, NOW))).toEqual(['n1', 'n2'])
    expect(ids(filterNotebooks(rows, { q: 'bil' }, NOW))).toEqual(['n2'])
    expect(filterNotebooks(null)).toEqual([])
  })
})
