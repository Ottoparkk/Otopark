import type { RaporToplam } from './types'

/**
 * The "Bugünkü tahsilat" card on top of Kasayı say (owner 16.12, design A):
 * Personel's count (main app and terminal) and the Yönetici's Kasa screen.
 * Pure, so the terminal imports it too and tests/tahsilatKarti.check.mjs
 * runs it under Node.
 */
export interface TahsilatKartiGirdisi {
  kapandi: boolean
  toplam: number
  nakit: RaporToplam
  kart: RaporToplam
  havale: RaporToplam
  /** rapor_gunu sends it to a Yönetici only (130). */
  gider?: RaporToplam
}

export interface TahsilatKarti {
  toplam: number
  alt: string
  nakit: number
  kart: number
  havale: number
  /** Only for a Yönetici, and only when the day had an expense. */
  gider: { kurus: number; net: number } | null
}

export function tahsilatKarti(v: TahsilatKartiGirdisi): TahsilatKarti {
  const adet = v.nakit.adet + v.kart.adet + v.havale.adet
  const alt =
    adet === 0
      ? v.kapandi
        ? 'Ödeme yok'
        : 'Henüz ödeme yok'
      : `${adet} ödeme, ${v.kapandi ? 'dün 21:00 – bugün 21:00' : "dün 21:00'den beri"}`
  const gider = v.gider && v.gider.kurus > 0 ? { kurus: v.gider.kurus, net: v.toplam - v.gider.kurus } : null
  return { toplam: v.toplam, alt, nakit: v.nakit.kurus, kart: v.kart.kurus, havale: v.havale.kurus, gider }
}

/** The Yönetici's live line under "Sayılan nakit": counted − expected. */
export function farkCumlesi(fark: number, tl: (kurus: number) => string): string {
  if (fark === 0) return 'Kasa tuttu'
  return `${tl(Math.abs(fark))} ${fark < 0 ? 'eksik' : 'fazla'}`
}
