import { useState } from 'react'
import { Button } from './ui'

export default function BackupCodes({ codes }) {
  const [copied, setCopied] = useState(false)
  const text = `EmpathOS backup codes (each works once)\n\n${codes.join('\n')}\n`

  function download() {
    const url = URL.createObjectURL(new Blob([text], { type: 'text/plain' }))
    const a = Object.assign(document.createElement('a'), { href: url, download: 'empathos-backup-codes.txt' })
    a.click()
    URL.revokeObjectURL(url)
  }

  return (
    <div className="bk">
      <div className="codes">
        {codes.map((c) => (
          <code key={c}>{c}</code>
        ))}
      </div>
      <div className="rowb">
        <Button
          type="button"
          variant="sec"
          size="sm"
          icon="copy"
          onClick={async () => {
            await navigator.clipboard.writeText(text)
            setCopied(true)
          }}
        >
          {copied ? 'Copied' : 'Copy'}
        </Button>
        <Button type="button" variant="sec" size="sm" icon="upload" onClick={download}>
          Download
        </Button>
      </div>
    </div>
  )
}
