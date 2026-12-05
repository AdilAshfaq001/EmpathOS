/**
 * A journal entry's formatted text (the app's `body`): blocks (paragraph,
 * bullet, dash, numbered) of styled runs. Stored as
 * {"v":1,"b":[{"k":"p|b|d|n","r":[["text","flags",colour],...]}]}, flags from
 * "biusp" (bold, italic, underline, strike, writing prompt) and colour an index
 * into the app's 11 font colours. Entries without formatting have no body and
 * are shown from their plain text.
 */

export const FONT_COLOURS = [
  '#1f2a33', '#e5484d', '#f2873a', '#e8b520', '#3aa65b', '#2aa3a3',
  '#3a7bd5', '#5b5bd6', '#a855c7', '#d94f8a', '#9a7b5a',
]

/** The blocks of a body, or null when it can't be read. */
export function parseBody(raw) {
  if (typeof raw !== 'string' || !raw) return null
  let d
  try {
    d = JSON.parse(raw)
  } catch {
    return null
  }
  if (!d || !Array.isArray(d.b)) return null
  return d.b
    .filter((b) => b && typeof b === 'object')
    .map((b) => ({
      kind: { b: 'bullet', d: 'dash', n: 'numbered' }[b.k] || 'paragraph',
      runs: (Array.isArray(b.r) ? b.r : [])
        .filter((r) => Array.isArray(r) && typeof r[0] === 'string')
        .map(([text, flags = '', colour = 0]) => ({
          text,
          flags: typeof flags === 'string' ? flags : '',
          colour: Number.isInteger(colour) && colour >= 0 && colour < FONT_COLOURS.length ? colour : 0,
        })),
    }))
}

function Run({ r }) {
  const f = r.flags
  const deco = [f.includes('u') && 'underline', f.includes('s') && 'line-through'].filter(Boolean).join(' ')
  const style = {
    fontWeight: f.includes('b') ? 700 : undefined,
    fontStyle: f.includes('i') ? 'italic' : undefined,
    textDecoration: deco || undefined,
    color: !f.includes('p') && r.colour ? FONT_COLOURS[r.colour] : undefined,
  }
  return (
    <span className={f.includes('p') ? 'jprompt' : undefined} style={style}>
      {r.text}
    </span>
  )
}

const line = (b) => b.runs.map((r, i) => <Run key={i} r={r} />)

/** The formatted entry: paragraphs, and lists grouped as <ul>/<ol>. */
export function RichBody({ blocks }) {
  const out = []
  for (let i = 0; i < blocks.length; ) {
    const kind = blocks[i].kind
    if (kind === 'paragraph') {
      const b = blocks[i++]
      const isPrompt = b.runs.length > 0 && b.runs.every((r) => r.flags.includes('p'))
      out.push(
        <p key={i} className={isPrompt ? 'jpline' : undefined}>
          {b.runs.length ? line(b) : <br />}
        </p>,
      )
      continue
    }
    const items = []
    while (i < blocks.length && blocks[i].kind === kind) items.push(blocks[i++])
    const lis = items.map((b, j) => <li key={j}>{line(b)}</li>)
    out.push(
      kind === 'numbered' ? (
        <ol key={i}>{lis}</ol>
      ) : (
        <ul key={i} className={kind === 'dash' ? 'jdash' : undefined}>
          {lis}
        </ul>
      ),
    )
  }
  return <div className="jrich">{out}</div>
}
