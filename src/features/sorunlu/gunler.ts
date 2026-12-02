/**
 * Sorunlu olaylar (owner 02.12): requests grouped by day, newest day first
 * and newest first inside a day.
 *
 * The day is the Istanbul day (fixed UTC+3, no DST since 2016), whatever the
 * device's zone. A row whose date cannot be read is not dropped: it goes to a
 * last "Tarihsiz" group.
 *
 * No runtime imports (tests/sorunlu.check.mjs imports this file directly).
 */
const ISTANBUL_MS = 3 * 3_600_000

export interface Gun<T> {
  /** yyyy-mm-dd (Istanbul), or '' for the Tarihsiz group. */
  gun: string
  baslik: string
  liste: T[]
}

function gunAnahtari(ms: number): string {
  return new Date(ms + ISTANBUL_MS).toISOString().slice(0, 10)
}

export function gunlereBol<T>(
  liste: readonly T[],
  tarih: (x: T) => string | null | undefined,
  simdi: Date = new Date(),
): Gun<T>[] {
  const bugun = gunAnahtari(simdi.getTime())
  const dun = gunAnahtari(simdi.getTime() - 86_400_000)
  const zaman = (x: T) => {
    const t = tarih(x)
    const ms = t ? Date.parse(t) : NaN
    return Number.isNaN(ms) ? null : ms
  }
  const gunler = new Map<string, T[]>()
  for (const x of [...liste].sort((a, b) => (zaman(b) ?? -Infinity) - (zaman(a) ?? -Infinity))) {
    const ms = zaman(x)
    const k = ms === null ? '' : gunAnahtari(ms)
    const g = gunler.get(k)
    if (g) g.push(x)
    else gunler.set(k, [x])
  }
  const baslik = (k: string) => {
    if (k === '') return 'Tarihsiz'
    if (k === bugun) return 'Bugün'
    if (k === dun) return 'Dün'
    return `${k.slice(8, 10)}.${k.slice(5, 7)}.${k.slice(0, 4)}`
  }
  return [...gunler.keys()]
    .sort((a, b) => (a === '' ? 1 : b === '' ? -1 : a < b ? 1 : a > b ? -1 : 0))
    .map((k) => ({ gun: k, baslik: baslik(k), liste: gunler.get(k) as T[] }))
}
