// Icon set from the EmpathOS mockups (files/base.js)
const IC = {
  home: 'M3 10.5 12 3l9 7.5V21h-6v-6H9v6H3z',
  mic: 'M12 3a3 3 0 0 0-3 3v6a3 3 0 0 0 6 0V6a3 3 0 0 0-3-3zM5 11a7 7 0 0 0 14 0M12 18v3',
  micoff: 'M12 3a3 3 0 0 0-3 3v6a3 3 0 0 0 6 0V6a3 3 0 0 0-3-3zM5 11a7 7 0 0 0 14 0M12 18v3M3 3l18 18',
  cam: 'M3 7h12v10H3zM15 10l6-3v10l-6-3',
  camoff: 'M3 7h12v10H3zM15 10l6-3v10l-6-3M2 3l19 18',
  book: 'M4 4h11a3 3 0 0 1 3 3v13H7a3 3 0 0 1-3-3zM4 17a3 3 0 0 1 3-3h11',
  cal: 'M4 6h16v14H4zM4 10h16M8 3v5M16 3v5',
  user: 'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0',
  users: 'M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM2 21a7 7 0 0 1 14 0M16 3.5a4 4 0 0 1 0 7.5M18 14a6 6 0 0 1 4 7',
  shield: 'M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z',
  phone: 'M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2',
  search: 'M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM21 21l-5-5',
  star: 'M12 3l2.8 5.7 6.2.9-4.5 4.4 1 6.2L12 17.3 6.5 20.2l1-6.2L3 9.6l6.2-.9z',
  check: 'M5 12l5 5 9-10',
  x: 'M6 6l12 12M18 6 6 18',
  chev: 'M9 6l6 6-6 6',
  back: 'M15 6l-6 6 6 6',
  panel: 'M4 4h16v16H4zM9 4v16',
  grad: 'M2 9l10-5 10 5-10 5zM6 11v5c3 2.5 9 2.5 12 0v-5M22 9v5',
  bag: 'M4 8h16v12H4zM9 8V5h6v3M4 13h16',
  down: 'M6 9l6 6 6-6',
  plus: 'M12 5v14M5 12h14',
  minus: 'M5 12h14',
  camera: 'M4 8h3l2-3h6l2 3h3v11H4zM12 17a4 4 0 1 0 0-8 4 4 0 0 0 0 8z',
  rotate: 'M20 12a8 8 0 1 1-2.3-5.6M20 4v5h-5',
  lock: 'M6 11h12v10H6zM8 11V7a4 4 0 0 1 8 0v4',
  bell: 'M6 16v-5a6 6 0 0 1 12 0v5l2 2H4zM10 21h4',
  clock: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2',
  file: 'M6 3h9l4 4v14H6zM14 3v5h5M9 13h6M9 17h6',
  flag: 'M5 21V4M5 4h12l-2 4 2 4H5',
  out: 'M15 4h4v16h-4M10 8l-4 4 4 4M6 12h10',
  edit: 'M4 20h4L19 9l-4-4L4 16zM14 6l4 4',
  eye: 'M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z',
  eyeOff: 'M3 3l18 18M10.6 5.1A10 10 0 0 1 12 5c6 0 10 7 10 7a17 17 0 0 1-3.2 4M6.6 6.6C3.8 8.5 2 12 2 12s4 7 10 7a9.6 9.6 0 0 0 5.4-1.6M9.9 9.9a3 3 0 0 0 4.2 4.2',
  upload: 'M12 16V4M7 9l5-5 5 5M4 20h16',
  share: 'M12 15V3M7 8l5-5 5 5M5 13v8h14v-8',
  mail: 'M3 6h18v12H3zM3 6l9 7 9-7',
  grid: 'M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z',
  wave: 'M3 12h1M7 8v8M11 5v14M15 8v8M19 11v2',
  key: 'M14 10a4 4 0 1 0-3 3.9L4 21h3v-2h2v-2h2l1.4-1.4',
  alert: 'M12 3l10 18H2zM12 10v5M12 18h.01',
  filter: 'M3 5h18l-7 8v6l-4 2v-8z',
  sparkle: 'M12 3v4M12 17v4M3 12h4M17 12h4M6 6l2.5 2.5M15.5 15.5 18 18M6 18l2.5-2.5M15.5 8.5 18 6',
  list: 'M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01',
  trash: 'M4 7h16M9 7V4h6v3M6 7l1 14h10l1-14',
  ban: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM5.6 5.6l12.8 12.8',
  doc2: 'M5 3h14v18H5zM9 8h6M9 12h6M9 16h4',
  link: 'M10 14a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-1 1M14 10a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l1-1',
  copy: 'M8 8h12v12H8zM4 16V4h12',
  undo: 'M9 14 4 9l5-5M4 9h10.5a5.5 5.5 0 0 1 0 11H11',
  redo: 'M15 14l5-5-5-5M20 9H9.5a5.5 5.5 0 0 0 0 11H13',
  olist: 'M10 6h11M10 12h11M10 18h11M4 4h1v5M3.5 9h3M3.5 14.5c.4-.6 1-.9 1.6-.8.7.1 1.1.6 1 1.2-.1.9-2.6 2.6-2.6 2.6h2.8',
  task: 'M3.5 6l1.5 1.5L8 4.5M3.5 12l1.5 1.5L8 10.5M3.5 18l1.5 1.5L8 16.5M11 6h10M11 12h10M11 18h10',
  history: 'M3 12a9 9 0 1 0 2.6-6.4L3 8M3 3v5h5M12 7v5l3 2',
  pin: 'M9 4h6l-1 6 3 3H7l3-3zM12 13v8',
  wallet: 'M3 7h16v12H3zM3 7l12-4v4M16 13h.01',
  heart: 'M12 20s-7-4.5-7-10a4 4 0 0 1 7-2.5A4 4 0 0 1 19 10c0 5.5-7 10-7 10z',
  refresh: 'M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7',
  sound: 'M4 9h4l5-4v14l-5-4H4zM17 9a4 4 0 0 1 0 6M19.5 6.5a8 8 0 0 1 0 11',
}

export default function Icon({ name, size = 20, className = '' }) {
  return (
    <svg
      className={`ic ${className}`}
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.75"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      <path d={IC[name]} />
    </svg>
  )
}

/** The EmpathOS mark: two people whose shoulders make one heart, on a lavender tile (files/logo/). */
export function Logo({ size = 32 }) {
  return (
    <svg width={size} height={size} viewBox="0 0 256 256" aria-hidden="true">
      <path fill="#6b5ca5" d="M68 8H188A60 60 0 0 1 248 68V188A60 60 0 0 1 188 248H68A60 60 0 0 1 8 188V68A60 60 0 0 1 68 8Z" />
      <g transform="translate(128 132) scale(.66) translate(-128 -132)">
        <path fill="#fff" d="M122 234L59.7 191.22A50 50 0 0 1 122 113.34Z" />
        <path fill="#f2a65a" d="M134 234L196.3 191.22A50 50 0 0 0 134 113.34Z" />
        <path fill="#fff" d="M63 60A29 29 0 1 0 121 60A29 29 0 1 0 63 60Z" />
        <path fill="#f2a65a" d="M135 60A29 29 0 1 0 193 60A29 29 0 1 0 135 60Z" />
      </g>
    </svg>
  )
}
