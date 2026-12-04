import { act, render, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { describe, expect, it, vi } from 'vitest'
import { findTemplate, hasTypedText, sectionHints, templateHtml } from '../../lib/notebooks'
import NoteEditor, { NoteView } from './NoteEditor'

const soap = findTemplate('SOAP')

describe('note editor (TipTap)', () => {
  it('shows the template headings with hints and reports edits as HTML', async () => {
    const onChange = vi.fn()
    let editor
    const { container } = render(
      <NoteEditor content={templateHtml(soap)} hints={sectionHints(soap)} onChange={onChange} onReady={(e) => (editor = e)} />,
    )
    expect(screen.getByRole('heading', { name: 'Subjective' })).toBeInTheDocument()
    expect(screen.getByRole('heading', { name: 'Plan' })).toBeInTheDocument()
    const hints = [...container.querySelectorAll('p[data-placeholder]')].map((p) => p.dataset.placeholder)
    expect(hints).toContain('What the client tells you')
    expect(hasTypedText(editor)).toBe(false)

    act(() => {
      editor.commands.insertContentAt(editor.state.doc.content.size, '<p>Slept six hours.</p>')
    })
    expect(onChange).toHaveBeenCalled()
    expect(onChange.mock.lastCall[0]).toContain('<p>Slept six hours.</p>')
    expect(hasTypedText(editor)).toBe(true)
  })

  it('has a formatting toolbar that applies marks and lists', async () => {
    let editor
    const user = userEvent.setup()
    render(<NoteEditor content="<p>Hello</p>" onReady={(e) => (editor = e)} />)
    act(() => {
      editor.commands.selectAll()
    })
    await user.click(screen.getByRole('button', { name: 'Bold' }))
    expect(editor.getHTML()).toContain('<strong>Hello</strong>')
    await user.click(screen.getByRole('button', { name: 'Checklist' }))
    expect(editor.getHTML()).toContain('data-type="taskList"')
    expect(screen.getByRole('button', { name: 'Undo' })).toBeEnabled()
  })

  it('leaves out links and raw HTML', () => {
    let editor
    render(<NoteEditor content={'<p><a href="https://evil.test">site</a><img src="x" onerror="alert(1)"></p>'} onReady={(e) => (editor = e)} />)
    expect(editor.getHTML()).toBe('<p>site</p>')
  })
})

describe('read-only note view', () => {
  it('renders saved HTML through the editor schema, never as raw HTML', () => {
    const { container } = render(<NoteView html={'<h3>Plan</h3><p>Wind-down<script>alert(1)</script></p>'} />)
    expect(screen.getByRole('heading', { name: 'Plan' })).toBeInTheDocument()
    expect(container.querySelector('script')).toBeNull()
    expect(container.querySelector('[contenteditable="true"]')).toBeNull()
  })

  it('says when nothing was written', () => {
    render(<NoteView html="" />)
    expect(screen.getByText('Nothing written on this page.')).toBeInTheDocument()
  })
})
