import type { ComponentChildren } from 'preact'

// 15.12 Bildirimler cards: the main app's icons for each filter, in their own
// file so they load with the Bildirimler chunk, not the start files
// (tests/terminalDerleme.check.mjs size budget).
function Simge({ boyut = 21, children }: { boyut?: number; children: ComponentChildren }) {
  return (
    <svg
      width={boyut}
      height={boyut}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      stroke-width="1.8"
      stroke-linecap="round"
      stroke-linejoin="round"
      aria-hidden="true"
    >
      {children}
    </svg>
  )
}

type B = { boyut?: number }

export const SimgeGiris = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="M15 3h4a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2h-4" />
    <path d="M10 17l5-5-5-5" />
    <path d="M15 12H3" />
  </Simge>
)

export const SimgeGuvenlikKamerasi = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <g transform="rotate(14 11 8.5)">
      <rect x="3" y="5.5" width="13.5" height="6" rx="1.5" />
      <path d="M16.5 6.5h3v4h-3" />
    </g>
    <path d="M9 12.8 9.4 17H4.5" />
    <path d="M4.5 14.5v5" />
  </Simge>
)

export const SimgeRapor = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="M4 20V9M10 20V4M16 20v-7M22 20H2" />
  </Simge>
)

export const SimgeOnay = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <circle cx="12" cy="12" r="9" />
    <path d="m8.25 12.25 2.5 2.5 5-5.5" />
  </Simge>
)

export const SimgeFis = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="M4 9.5h16v5.5a1 1 0 0 1-1 1h-1.5M6.5 16H5a1 1 0 0 1-1-1" />
    <path d="M7 9.5V3.5h10v6" />
    <path d="M7 13.5h10v7l-1.7-1-1.6 1-1.7-1-1.6 1-1.7-1L7 20.5Z" />
  </Simge>
)

export const SimgeVardiya = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <circle cx="12" cy="12" r="8.5" />
    <path d="M12 7v5.2l3.2 1.9" />
  </Simge>
)

export const SimgeAbonman = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <rect x="2.5" y="5" width="19" height="14" rx="2.4" />
    <path d="M2.5 10h19" />
    <path d="M6.5 14.5h4" />
  </Simge>
)

export const SimgeKisi = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <circle cx="12" cy="8" r="4" />
    <path d="M4.5 20a7.5 7.5 0 0 1 15 0" />
  </Simge>
)
