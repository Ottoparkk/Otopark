import type { ComponentChildren } from 'preact'

// The main app's icons (src/components/ui/icons.tsx), same paths. Plain
// inline SVG: Chrome 56 draws it.
function Simge({ boyut = 21, kalin, children }: { boyut?: number; kalin?: boolean; children: ComponentChildren }) {
  return (
    <svg
      width={boyut}
      height={boyut}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      stroke-width={kalin ? '3' : '1.8'}
      stroke-linecap="round"
      stroke-linejoin="round"
      aria-hidden="true"
    >
      {children}
    </svg>
  )
}

type B = { boyut?: number }

export const SimgeAraba = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="M5 17h14M6.5 17v1.5a1 1 0 0 1-1 1h-1a1 1 0 0 1-1-1V17M20.5 17v1.5a1 1 0 0 1-1 1h-1a1 1 0 0 1-1-1V17" />
    <path d="M3 17v-3.6a2 2 0 0 1 .3-1L5.6 8A2 2 0 0 1 7.3 7h9.4a2 2 0 0 1 1.7 1l2.3 4.4a2 2 0 0 1 .3 1V17" />
    <circle cx="7.5" cy="14" r="1" />
    <circle cx="16.5" cy="14" r="1" />
  </Simge>
)

export const SimgeCikis = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4" />
    <path d="M16 17l5-5-5-5" />
    <path d="M21 12H9" />
  </Simge>
)

export const SimgeKasa = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <rect x="3" y="4.5" width="18" height="15" rx="2.5" />
    <circle cx="10" cy="12" r="2.6" />
    <path d="M16 10v4" />
    <path d="M6.5 19.5V21" />
    <path d="M17.5 19.5V21" />
  </Simge>
)

export const SimgeEtiket = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="M20.5 12.7 12.8 20.4a2 2 0 0 1-2.8 0l-6.4-6.4a2 2 0 0 1-.6-1.4V4.9a2 2 0 0 1 2-2h7.7a2 2 0 0 1 1.4.6l6.4 6.4a2 2 0 0 1 0 2.8Z" />
    <circle cx="8.2" cy="8.2" r="1.4" />
  </Simge>
)

export const SimgeYikama = ({ boyut = 13 }: B) => (
  <Simge boyut={boyut}>
    <path d="M12 3.5s-6 6.6-6 10.5a6 6 0 0 0 12 0c0-3.9-6-10.5-6-10.5Z" />
    <path d="M9.3 14.2a2.8 2.8 0 0 0 2.7 2.8" />
  </Simge>
)

/** Büyük araç (main app's IconKamyon). */
export const SimgeKamyon = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="M3 6.5h10.5v9.5H3z" />
    <path d="M13.5 9.5h4l3 3.5v3h-7" />
    <circle cx="7" cy="17.5" r="1.8" />
    <circle cx="17" cy="17.5" r="1.8" />
  </Simge>
)

export const SimgeTakvim = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <rect x="3.5" y="5" width="17" height="15" rx="2.5" />
    <path d="M3.5 9.5h17M8 3.5v3M16 3.5v3" />
  </Simge>
)

export const SimgeAra = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <circle cx="11" cy="11" r="7" />
    <path d="m20 20-3.2-3.2" />
  </Simge>
)

export const SimgeZil = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="M18 8.5a6 6 0 1 0-12 0c0 6-2.5 7.5-2.5 7.5h17S18 14.5 18 8.5" />
    <path d="M13.7 19.5a2 2 0 0 1-3.4 0" />
  </Simge>
)

export const SimgeGeri = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="m14.5 5-7 7 7 7" />
  </Simge>
)

/* Owner 18.12: the bottom tabs' icons (main app IconVardiya, IconAbonman,
   IconKisi) and Çözülmemiş kayıtlar's photo camera (IconKamera). */
export const SimgeSaat = ({ boyut }: B) => (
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

export const SimgeFotoKamera = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="M3 8.5A2 2 0 0 1 5 6.5h1.6a1 1 0 0 0 .8-.4l1-1.3a1 1 0 0 1 .8-.4h4.6a1 1 0 0 1 .8.4l1 1.3a1 1 0 0 0 .8.4H19a2 2 0 0 1 2 2V17a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Z" />
    <circle cx="12" cy="12.5" r="3.2" />
  </Simge>
)

export const SimgeIleri = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="m9.5 5 7 7-7 7" />
  </Simge>
)

export const SimgeUyari = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="M10.3 3.9 2.4 17.2A2 2 0 0 0 4.1 20h15.8a2 2 0 0 0 1.7-2.8L13.7 3.9a2 2 0 0 0-3.4 0Z" />
    <path d="M12 9v4.5" />
    <circle cx="12" cy="16.8" r="0.9" fill="currentColor" stroke="none" />
  </Simge>
)

/** The camera, where the main app names who did it (OlusturanEtiketi). */
export const SimgeKamera = ({ boyut = 16 }: B) => (
  <Simge boyut={boyut}>
    <g transform="rotate(14 11 8.5)">
      <rect x="3" y="5.5" width="13.5" height="6" rx="1.5" />
      <path d="M16.5 6.5h3v4h-3" />
    </g>
    <path d="M9 12.8 9.4 17H4.5" />
    <path d="M4.5 14.5v5" />
  </Simge>
)

/** A bare tick: "done" (the main app's IconTik). */
export const SimgeTik = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="m4.5 12.5 5 5 10-11" />
  </Simge>
)

export const SimgeKalem = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="M15.2 4.8a2.1 2.1 0 0 1 3 3L8.5 17.5 4.5 18.5l1-4 9.7-9.7Z" />
    <path d="M13.5 6.5l3 3" />
  </Simge>
)

/** 125: Fiş okut — a QR's three corner marks and a few modules (terminal only). */
export const SimgeQr = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <rect x="3.5" y="3.5" width="6" height="6" rx="1" />
    <rect x="14.5" y="3.5" width="6" height="6" rx="1" />
    <rect x="3.5" y="14.5" width="6" height="6" rx="1" />
    <path d="M14.5 14.5h2.5v2.5M20.5 14.5v0M14.5 20.5h0M17.5 20.5h3v-3" />
  </Simge>
)

/** The fiş coming out of a printer (main app's IconFis). */
export const SimgeFis = ({ boyut }: B) => (
  <Simge boyut={boyut}>
    <path d="M4 9.5h16v5.5a1 1 0 0 1-1 1h-1.5M6.5 16H5a1 1 0 0 1-1-1" />
    <path d="M7 9.5V3.5h10v6" />
    <path d="M7 13.5h10v7l-1.7-1-1.6 1-1.7-1-1.6 1-1.7-1L7 20.5Z" />
  </Simge>
)

/** A thick arrow, for Gişe's top card. */
export const SimgeOk = ({ d, boyut = 14 }: { d: string; boyut?: number }) => (
  <Simge boyut={boyut} kalin>
    <path d={d} />
  </Simge>
)
