import { useState } from 'react'

/*
 * Line chart for the client trend (dataviz method): categorical slots 1-3 of the
 * reference palette (blue, orange, aqua; validated: CVD dE 12.6, normal 28.1),
 * one y-axis, 2px lines, 8px markers, legend + direct end labels in text ink,
 * hover crosshair with a tooltip, and a table view (orange and aqua sit below
 * 3:1 on white, so values are always readable without colour).
 */
const COLORS = ['#257de0', '#f47230', '#00b894']
const W = 560
const H = 230
const PAD = { l: 40, r: 92, t: 14, b: 30 }

const fmtDay = (d) => d.toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'Asia/Karachi' })

export default function TrendChart({ points, series, unit = '%', title }) {
  const [hover, setHover] = useState(null)
  const max = Math.max(20, ...points.flatMap((p) => series.map((s) => p[s.key])))
  const step = max > 60 ? 25 : 20
  const top = Math.ceil(max / step) * step
  const ticks = Array.from({ length: top / step + 1 }, (_, i) => i * step)
  const iw = W - PAD.l - PAD.r
  const ih = H - PAD.t - PAD.b
  const x = (i) => PAD.l + (points.length === 1 ? iw / 2 : (i * iw) / (points.length - 1))
  const y = (v) => PAD.t + ih - (v / top) * ih

  // Direct labels at the line ends, nudged apart when they'd overlap.
  const last = points.length - 1
  const ends = series
    .map((s, i) => ({ s, i, y: y(points[last][s.key]) }))
    .sort((a, b) => a.y - b.y)
  for (let k = 1; k < ends.length; k++) if (ends[k].y - ends[k - 1].y < 15) ends[k].y = ends[k - 1].y + 15

  const colW = points.length > 1 ? iw / (points.length - 1) : iw
  const hp = hover != null ? points[hover] : null

  return (
    <figure className="trd">
      <div className="mlg" aria-hidden="true">
        {series.map((s, i) => (
          <span key={s.key}>
            <i className="sw" style={{ background: COLORS[i] }} />
            {s.label}
          </span>
        ))}
      </div>
      <div className="trw">
        <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label={title}>
          <g className="grid">
            {ticks.map((t) => (
              <g key={t}>
                <line x1={PAD.l} x2={W - PAD.r} y1={y(t)} y2={y(t)} className={t === 0 ? 'base' : ''} />
                <text x={PAD.l - 8} y={y(t) + 4} textAnchor="end">
                  {t}
                  {unit}
                </text>
              </g>
            ))}
          </g>
          {points.map((p, i) => (
            <text key={i} x={x(i)} y={H - 8} textAnchor="middle" className="xl">
              {fmtDay(p.at)}
            </text>
          ))}
          {hp && <line className="xh" x1={x(hover)} x2={x(hover)} y1={PAD.t} y2={PAD.t + ih} />}
          {series.map((s, i) => (
            <g key={s.key}>
              <polyline
                points={points.map((p, j) => `${x(j)},${y(p[s.key])}`).join(' ')}
                fill="none"
                stroke={COLORS[i]}
                strokeWidth="2"
                strokeLinejoin="round"
                strokeLinecap="round"
              />
              {points.map((p, j) => (
                <circle key={j} cx={x(j)} cy={y(p[s.key])} r={hover === j ? 5 : 4} fill={COLORS[i]} stroke="#fff" strokeWidth="2" />
              ))}
            </g>
          ))}
          {ends.map((e) => (
            <g key={e.s.key} className="el">
              <circle cx={W - PAD.r + 12} cy={e.y} r="4" fill={COLORS[e.i]} />
              <text x={W - PAD.r + 20} y={e.y + 4}>
                {e.s.label}
              </text>
            </g>
          ))}
          {points.map((p, i) => (
            <rect
              key={i}
              className="hit"
              x={Math.max(PAD.l - 10, x(i) - colW / 2)}
              y={PAD.t}
              width={colW}
              height={ih}
              tabIndex={0}
              aria-label={`${fmtDay(p.at)}: ${series.map((s) => `${s.label} ${p[s.key]}${unit}`).join(', ')}`}
              onMouseEnter={() => setHover(i)}
              onMouseLeave={() => setHover(null)}
              onFocus={() => setHover(i)}
              onBlur={() => setHover(null)}
            />
          ))}
        </svg>
        {hp && (
          <div className="mtip trt" style={{ left: `${(x(hover) / W) * 100}%` }} role="tooltip">
            <strong>{fmtDay(hp.at)}</strong>
            {series.map((s, i) => (
              <span key={s.key}>
                <i className="sw" style={{ background: COLORS[i] }} />
                {s.label} <b>{hp[s.key]}{unit}</b>
              </span>
            ))}
          </div>
        )}
      </div>
      <details className="tview">
        <summary>Show as a table</summary>
        <table className="tbl">
          <thead>
            <tr>
              <th>Date</th>
              {series.map((s) => (
                <th key={s.key}>{s.label}</th>
              ))}
            </tr>
          </thead>
          <tbody>
            {points.map((p, i) => (
              <tr key={i}>
                <td>{fmtDay(p.at)}</td>
                {series.map((s) => (
                  <td key={s.key}>
                    {p[s.key]}
                    {unit}
                  </td>
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </details>
    </figure>
  )
}
