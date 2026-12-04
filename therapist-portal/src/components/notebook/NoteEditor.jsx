import { useEffect, useRef } from 'react'
import { EditorContent, useEditor, useEditorState } from '@tiptap/react'
import StarterKit from '@tiptap/starter-kit'
import { TaskItem, TaskList } from '@tiptap/extension-list'
import { Extension } from '@tiptap/react'
import { Plugin, PluginKey } from '@tiptap/pm/state'
import { Decoration, DecorationSet } from '@tiptap/pm/view'
import Icon from '../Icon'

/**
 * Rich text for notes (section 3.16): headings, bold, italic, lists, checklists.
 * Links, code and images are left out on purpose: notes are plain clinical text.
 */
// Section hints per editor (placeholder text under each template heading).
const HINTS = new WeakMap()

/**
 * Placeholder text for empty paragraphs: the section hint under a template heading,
 * or the editor placeholder when the whole note is empty. Recomputed on every
 * update (notes are short), so new hints show as soon as they are set.
 */
function hintDecorations(editor, state, placeholder) {
  const { doc } = state
  const decos = []
  const mark = (node, pos, text) =>
    text && decos.push(Decoration.node(pos, pos + node.nodeSize, { class: 'is-empty', 'data-placeholder': text }))
  if (doc.childCount === 1 && doc.firstChild.type.name === 'paragraph' && doc.firstChild.content.size === 0) {
    mark(doc.firstChild, 0, placeholder)
    return DecorationSet.create(doc, decos)
  }
  const hints = HINTS.get(editor) || {}
  let prev = null
  doc.forEach((node, pos) => {
    if (node.type.name === 'paragraph' && node.content.size === 0 && prev?.type.name === 'heading') {
      mark(node, pos, hints[prev.textContent.trim()] || 'Type here…')
    }
    prev = node
  })
  return DecorationSet.create(doc, decos)
}

const SectionHints = Extension.create({
  name: 'sectionHints',
  addOptions: () => ({ placeholder: '' }),
  addProseMirrorPlugins() {
    const { editor, options } = this
    return [
      new Plugin({
        key: new PluginKey('sectionHints'),
        props: {
          decorations: (state) => (editor.isEditable ? hintDecorations(editor, state, options.placeholder) : null),
        },
      }),
    ]
  },
})

function extensions(placeholder) {
  return [
    StarterKit.configure({
      heading: { levels: [2, 3] },
      link: false,
      code: false,
      codeBlock: false,
      horizontalRule: false,
    }),
    TaskList,
    TaskItem.configure({ nested: true }),
    SectionHints.configure({ placeholder }),
  ]
}

function Tool({ on, label, onClick, children, disabled }) {
  return (
    <button
      type="button"
      className={on ? 'on' : ''}
      aria-pressed={on}
      aria-label={label}
      title={label}
      disabled={disabled}
      onMouseDown={(e) => e.preventDefault()} // keep the selection in the editor
      onClick={onClick}
    >
      {children}
    </button>
  )
}

function Toolbar({ editor, right }) {
  const st = useEditorState({
    editor,
    selector: ({ editor: e }) =>
      e
        ? {
            bold: e.isActive('bold'),
            italic: e.isActive('italic'),
            h: e.isActive('heading', { level: 3 }),
            ul: e.isActive('bulletList'),
            ol: e.isActive('orderedList'),
            task: e.isActive('taskList'),
            undo: e.can().undo(),
            redo: e.can().redo(),
          }
        : {},
  })
  const run = (fn) => () => fn(editor.chain().focus()).run()
  return (
    <div className="edt" role="toolbar" aria-label="Formatting">
      <Tool on={st.bold} label="Bold" onClick={run((c) => c.toggleBold())}><b>B</b></Tool>
      <Tool on={st.italic} label="Italic" onClick={run((c) => c.toggleItalic())}><i>I</i></Tool>
      <Tool on={st.h} label="Heading" onClick={run((c) => c.toggleHeading({ level: 3 }))}><b>H</b></Tool>
      <span className="sep" />
      <Tool on={st.ul} label="Bulleted list" onClick={run((c) => c.toggleBulletList())}><Icon name="list" size={17} /></Tool>
      <Tool on={st.ol} label="Numbered list" onClick={run((c) => c.toggleOrderedList())}><Icon name="olist" size={17} /></Tool>
      <Tool on={st.task} label="Checklist" onClick={run((c) => c.toggleTaskList())}><Icon name="task" size={17} /></Tool>
      <span className="sep" />
      <Tool label="Undo" disabled={!st.undo} onClick={run((c) => c.undo())}><Icon name="undo" size={17} /></Tool>
      <Tool label="Redo" disabled={!st.redo} onClick={run((c) => c.redo())}><Icon name="redo" size={17} /></Tool>
      {right && <div className="edr">{right}</div>}
    </div>
  )
}

/**
 * Editable note. Uses `content` only when it mounts: give it a `key` per page.
 * `onChange(html)` fires on every edit; `onReady(editor)` hands the editor to the parent.
 */
export default function NoteEditor({ content, hints, onChange, onReady, toolbarRight, placeholder = 'Start typing…', label = 'Notes' }) {
  const changeRef = useRef(onChange)
  useEffect(() => {
    changeRef.current = onChange
  })
  const editor = useEditor(
    {
      extensions: extensions(placeholder),
      content: content || '',
      shouldRerenderOnTransaction: false,
      editorProps: { attributes: { class: 'edb', 'aria-label': label, spellcheck: 'true' } },
      onUpdate: ({ editor: e }) => changeRef.current?.(e.getHTML()),
    },
    [],
  )
  useEffect(() => {
    if (editor) onReady?.(editor)
  }, [editor, onReady])
  const hintKey = JSON.stringify(hints || {})
  useEffect(() => {
    if (!editor || editor.isDestroyed) return
    HINTS.set(editor, JSON.parse(hintKey))
    editor.view.dispatch(editor.state.tr.setMeta('hints', true)) // redraw placeholders
  }, [editor, hintKey])
  if (!editor) return null
  return (
    <div className="ed">
      <Toolbar editor={editor} right={toolbarRight} />
      <EditorContent editor={editor} className="edw" />
    </div>
  )
}

/** Read-only rendering of saved note HTML (parsed through the editor schema, never injected raw). */
export function NoteView({ html, empty = 'Nothing written on this page.' }) {
  const editor = useEditor(
    {
      extensions: extensions(''),
      content: html || '',
      editable: false,
      shouldRerenderOnTransaction: false,
      editorProps: { attributes: { class: 'edb ro' } },
    },
    [html],
  )
  if (!html || html === '<p></p>') return <p className="wp sm">{empty}</p>
  return <EditorContent editor={editor} className="edw" />
}
