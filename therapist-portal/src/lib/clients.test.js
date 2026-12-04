import { describe, expect, it } from 'vitest'
import { TREND_SERIES, demoTrend, shareTitle, sharedChips } from './clients'

describe('"Shared with you" chips (M14)', () => {
  it('says nothing is shared when nothing is', () => {
    expect(sharedChips(null)).toEqual([{ label: 'Nothing yet', tone: 'mut' }])
    expect(sharedChips({ journals: 0, newJournals: 0, insightCards: false, trends: false })).toEqual([
      { label: 'Nothing yet', tone: 'mut' },
    ])
  })

  it('highlights new journals and lists the categories', () => {
    expect(sharedChips({ journals: 1, newJournals: 1 }).map((c) => c.label)).toEqual(['1 new journal'])
    expect(sharedChips({ journals: 3, newJournals: 1, trends: true }).map((c) => [c.label, c.tone])).toEqual([
      ['1 new journal', 'new'],
      ['2 more', ''],
      ['Trends', ''],
    ])
    expect(sharedChips({ journals: 3, newJournals: 0, insightCards: true }).map((c) => c.label)).toEqual([
      '3 journals',
      'Insight Cards',
    ])
  })

  it('titles shares for the dashboard', () => {
    expect(shareTitle({ itemType: 'journal', title: 'After the mock exam' })).toBe('Journal · After the mock exam')
    expect(shareTitle({ itemType: 'trends' })).toBe('Trend data · shared with you')
  })
})

describe('demo trend data', () => {
  const now = new Date('2026-12-03T10:00:00Z')
  it('is stable for a client and different between clients', () => {
    expect(demoTrend('u1', now)).toEqual(demoTrend('u1', now))
    expect(demoTrend('u1', now)).not.toEqual(demoTrend('u2', now))
  })

  it('gives five dated points within sensible ranges', () => {
    const t = demoTrend('client-xyz', now)
    expect(t.points).toHaveLength(5)
    for (const p of t.points) {
      for (const s of TREND_SERIES) {
        expect(p[s.key]).toBeGreaterThanOrEqual(0)
        expect(p[s.key]).toBeLessThanOrEqual(100)
      }
      expect(p.at.getTime()).toBeLessThan(now.getTime())
    }
    expect(t.points.map((p) => p.at.getTime())).toEqual([...t.points.map((p) => p.at.getTime())].sort())
    expect(t.rating).toBeGreaterThanOrEqual(3.2)
    expect(t.rating).toBeLessThanOrEqual(4.4)
  })
})
