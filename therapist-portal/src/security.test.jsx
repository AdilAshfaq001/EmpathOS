// The portal's side of the security tests: one per attack (the backend's are in api/tests/unit/test_security.py).
import { render, waitFor } from '@testing-library/react'
import { readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { expect, test } from 'vitest'
import { contentPolicy, hostingHeaders } from '../security.js'
import { NoteView } from './components/notebook/NoteEditor'
import { parseBody, RichBody } from './lib/richBody'

const EVIL = '<img src=x onerror="window.hacked=1"><script>window.hacked=1</script>'

test('XSS: code in a shared journal entry is shown as words', () => {
  const body = JSON.stringify({ v: 1, b: [{ k: 'p', r: [[EVIL, '', 0]] }] })
  const { container } = render(<RichBody blocks={parseBody(body)} />)
  expect(container.textContent).toContain('<script>')
  expect(container.querySelector('img, script')).toBeNull()
  expect(window.hacked).toBeUndefined()
})

test('XSS: code in a saved note is dropped', async () => {
  const html = `<p>Seen today</p>${EVIL}<a href="javascript:window.hacked=1">link</a><p onclick="window.hacked=1">end</p><iframe src="https://evil.example"></iframe>`
  const { container } = render(<NoteView html={html} />)
  await waitFor(() => expect(container.textContent).toContain('Seen today'))
  expect(container.querySelector('script, iframe, a, [onclick], [onerror]')).toBeNull()
  expect(window.hacked).toBeUndefined()
})

test('XSS: nothing in the portal inserts raw HTML or runs text as code', () => {
  const files = readdirSync('src', { recursive: true }).filter((f) => /\.jsx?$/.test(f) && !f.includes('.test.'))
  expect(files.length).toBeGreaterThan(40)
  for (const f of files) {
    expect(readFileSync(join('src', f), 'utf8'), f).not.toMatch(/dangerouslySetInnerHTML|\.innerHTML\s*=|insertAdjacentHTML|document\.write|\beval\(|new Function\(/)
  }
})

test('XSS: the Content Security Policy only runs our own scripts', () => {
  const p = Object.fromEntries(contentPolicy('https://api.example/x').split('; ').map((d) => [d.split(' ')[0], d.split(' ').slice(1)]))
  expect(p['script-src']).toEqual(["'self'"])
  expect(p['object-src']).toEqual(["'none'"])
  expect(p['connect-src']).toContain('https://api.example')
  expect(Object.values(p).flat()).not.toContain('*')
})

test('Clickjacking: no other site may put the portal in a frame', () => {
  const h = hostingHeaders()
  expect(h['X-Frame-Options']).toBe('DENY')
  expect(h['Content-Security-Policy']).toBe("frame-ancestors 'none'")
  expect(h['X-Content-Type-Options']).toBe('nosniff')
})
