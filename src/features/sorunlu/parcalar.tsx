import type { ReactNode } from 'react'

/** Day headings (Bugün / Dün / dd.mm.yyyy), then that day's cards. */
export function GunluListe<T>({
  gunler,
  anahtar,
  satir,
}: {
  gunler: { gun: string; baslik: string; liste: T[] }[]
  anahtar: (x: T) => string
  satir: (x: T) => ReactNode
}) {
  return (
    <div className="space-y-5">
      {gunler.map((g) => (
        <section key={g.gun || 'tarihsiz'} aria-label={g.baslik}>
          <h2 className="mb-2 text-label font-semibold tracking-wide text-faint uppercase">{g.baslik}</h2>
          <ul className="space-y-3">
            {g.liste.map((x) => (
              <li key={anahtar(x)}>{satir(x)}</li>
            ))}
          </ul>
        </section>
      ))}
    </div>
  )
}

export function Satir({ k, v }: { k: string; v: string }) {
  return (
    <div className="flex items-baseline justify-between gap-3">
      <span className="text-label text-faint">{k}</span>
      <span className="text-right text-body font-medium text-ink tnum">{v}</span>
    </div>
  )
}
