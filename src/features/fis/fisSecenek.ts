/**
 * The entry fiş's "Müşteri ne kadar kalacak?" choices (owner 28.11: the same
 * as the tariff's bands — 0–2, 2–4, 4–8, 8–24 saat).
 *
 * Each choice's minutes are its band's UPPER bound, so the server
 * (`fis_tahmini`, 088) prices it at exactly that band's price. A tariff
 * without bands (SÜRELİ / SABİT) keeps the old fixed hour list.
 *
 * Pure, with only `import type`: Node cannot resolve the app's extensionless
 * imports, so the helpers come in as arguments (tests/fisSecenek.check.mjs
 * passes the real ones).
 */
import type { Tarife } from '../../lib/types'

export interface FisTahminSecenegi {
  dakika: number
  etiket: string
}

export interface FisSecenekYardimcilari {
  /** `kademeAraliklari` from finans/kademe.ts. */
  araliklar: (liste: { dakika: number; kurus: number }[]) => { etiket: string }[]
  /** `sureMetni` from fisIcerik.ts. */
  sure: (dakika: number) => string
}

/** Used when the ticket's tariff has no bands. */
const SABIT_SECENEKLER = [60, 120, 180, 240, 360]

export function fisTahminSecenekleri(
  tarife: Pick<Tarife, 'tur' | 'kademeler'> | null | undefined,
  y: FisSecenekYardimcilari,
): FisTahminSecenegi[] {
  if (!tarife) return []
  const k = tarife.kademeler
  if (tarife.tur === 'KADEMELI' && k && k.length > 0) {
    const etiketler = y.araliklar(k)
    return k.map((x, i) => ({ dakika: x.dakika, etiket: etiketler[i]?.etiket ?? y.sure(x.dakika) }))
  }
  return SABIT_SECENEKLER.map((dakika) => ({ dakika, etiket: y.sure(dakika) }))
}

/** `fis_tahmini` takes at most 6 minutes per call; a tariff may have 12 bands. */
export function parcala<T>(liste: readonly T[], boyut: number): T[][] {
  const parcalar: T[][] = []
  for (let i = 0; i < liste.length; i += boyut) parcalar.push(liste.slice(i, i + boyut))
  return parcalar
}

/**
 * "Tahsilat al" (122): Giriş fişi's ranges priced as the final fee by the
 * server (`on_tahsil_fiyatlari`: tariff + oto yıkama + Büyük araç, the same
 * total `bilet_on_tahsil` charges). A range whose price has not come back,
 * that costs nothing, or that is not above what was already paid (Peşin +
 * points, `onceden`) is left out.
 */
export function onTahsilSecenekleri(
  secenekler: readonly FisTahminSecenegi[],
  fiyatlar: readonly { dakika: number; kurus: number }[] | undefined,
  onceden: number,
): { dakika: number; etiket: string; kurus: number }[] {
  if (!fiyatlar) return []
  const liste: { dakika: number; etiket: string; kurus: number }[] = []
  for (const s of secenekler) {
    const f = fiyatlar.find((x) => x.dakika === s.dakika)
    if (f && f.kurus > 0 && f.kurus > onceden) liste.push({ dakika: s.dakika, etiket: s.etiket, kurus: f.kurus })
  }
  return liste
}
