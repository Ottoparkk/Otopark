import { useId, type ReactNode } from 'react'

/**
 * The two fields the count and the correction share (boards Personel-sayim /
 * Personel-duzelt): the amount as a big number in a well with a ₺ beside it,
 * and a two-row note. Parsing stays the caller's (parseTLToKurus, same as
 * /vardiya/kasa).
 */
export function TutarAlani({
  label,
  value,
  onChange,
  hint,
  autoFocus,
}: {
  label: string
  value: string
  onChange: (v: string) => void
  hint?: string
  autoFocus?: boolean
}) {
  const id = useId()
  return (
    <div>
      <label htmlFor={id} className="block text-body font-semibold text-ink">
        {label}
      </label>
      <div className="mt-2 flex items-baseline gap-1.5 rounded-field border border-border bg-field px-3.5 py-2.5 focus-within:border-accent">
        <input
          id={id}
          value={value}
          onChange={(e) => onChange(e.target.value)}
          inputMode="decimal"
          autoFocus={autoFocus}
          autoComplete="off"
          className="min-w-0 flex-1 bg-transparent text-hero font-bold text-ink outline-none tnum"
        />
        <span className="text-title font-semibold text-soft">₺</span>
      </div>
      {hint && <p className="mt-2 text-label text-faint">{hint}</p>}
    </div>
  )
}

/** The colour of a kasa fark: short red, surplus warn, equal green (Rapor's rule). */
export function farkRengi(f: number): string {
  return f < 0 ? 'text-danger' : f > 0 ? 'text-warn' : 'text-success'
}

export function NotAlani({
  label,
  soluk,
  value,
  onChange,
  // 123: kasa_sayimlari.notlar / kasa_sayim_duzeltmeleri.sebep are at most 200.
  maxLength = 200,
}: {
  label: string
  /** The lighter "(isteğe bağlı)" after the label. */
  soluk?: string
  value: string
  onChange: (v: string) => void
  maxLength?: number
}) {
  const id = useId()
  return (
    <div>
      <label htmlFor={id} className="block text-body font-semibold text-ink">
        {label}
        {soluk && <span className="font-normal text-faint"> ({soluk})</span>}
      </label>
      <textarea
        id={id}
        rows={2}
        value={value}
        maxLength={maxLength}
        onChange={(e) => onChange(e.target.value)}
        className="mt-2 w-full resize-none rounded-field border border-border bg-field px-3.5 py-2.5 text-body text-ink outline-none focus:border-accent"
      />
    </div>
  )
}

/** The white box both forms sit in. */
export function SayimKutusu({ children }: { children: ReactNode }) {
  return (
    <div className="flex flex-col gap-4 rounded-card border border-border bg-surface p-5 shadow-card">
      {children}
    </div>
  )
}
