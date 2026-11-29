/**
 * "Çıkışı düzelt" (095, owner 29.11): fix a printed exit's payment method
 * and its Oto yıkama / Ticari araç services without undoing the exit.
 *
 * Nothing here decides money: the server prices the difference
 * (`bilet_cikis_duzelt_onizle`) and writes the counter-entries. These only
 * set the sheet's starting choice, say why "Düzelt" is not ready yet (so the
 * screen never sends a request the server will refuse), and shape the summary.
 *
 * Pure, `import type` only (Node check: `node tests/duzelt.check.mjs`).
 */
import type { Bilet, OdemeYontemi } from '../../lib/types'

type DuzeltBileti = Pick<
  Bilet,
  | 'ucret_kurus'
  | 'odeme_yontemi'
  | 'yikama_kurus'
  | 'ticari_kurus'
  | 'abonman_id'
  | 'misafir_kurus'
  | 'anlasma_kurus'
  | 'giris_modu'
>

export interface DuzeltSecimi {
  yikama: boolean
  ticari: boolean
  /** Chosen from nothing every time (owner 23.11), like Tahsil Et. */
  yontem: OdemeYontemi | null
  sebep: string
}

/** `bilet_cikis_duzelt_onizle`'s row. */
export interface DuzeltOnizleme {
  ucret_kurus: number
  /** What the exit took before (net − peşin) and what it takes after. */
  cikista_eski: number
  cikista_yeni: number
}

/**
 * Can this ticket carry a Ticari araç fee? Not on an abonman, not on a hand
 * deal, not on a guest's fixed price (097, `biletler_misafir_guard`); yes on
 * Peşin (093 / 094 — the server's `bilet_cikis_duzelt_hesap`).
 */
export function ticariSecilebilir(
  b: Pick<Bilet, 'abonman_id' | 'anlasma_kurus' | 'giris_modu'> & { misafir_kurus?: number | null },
): boolean {
  return (
    !b.abonman_id &&
    b.misafir_kurus == null &&
    (b.anlasma_kurus == null || b.giris_modu === 'PESIN')
  )
}

/** The ticket's services as they are now; the method starts empty. */
export function baslangicDuzeltme(b: DuzeltBileti): DuzeltSecimi {
  return {
    yikama: b.yikama_kurus != null,
    ticari: ticariSecilebilir(b) && b.ticari_kurus != null,
    yontem: null,
    sebep: '',
  }
}

/** Why "Düzelt" can't be sent yet, or null when it can. */
export function duzeltmeEksigi(
  b: DuzeltBileti,
  secim: DuzeltSecimi,
  onizleme: DuzeltOnizleme | null,
): string | null {
  if (!onizleme) return 'Tutar hesaplanıyor.'
  const paraVar = onizleme.cikista_yeni > 0
  if (paraVar && !secim.yontem) return 'Ödeme yöntemi seçin.'
  const bas = baslangicDuzeltme(b)
  const degisti =
    secim.yikama !== bas.yikama ||
    secim.ticari !== bas.ticari ||
    onizleme.cikista_yeni !== onizleme.cikista_eski ||
    (paraVar && secim.yontem !== b.odeme_yontemi)
  if (!degisti) return 'Değişiklik yok.'
  if (!secim.sebep.trim()) return 'Sebep yazın.'
  return null
}

/** Yeni toplam · Önceki · Fark — the ticket's total before and after. */
export function duzeltmeOzeti(
  b: Pick<Bilet, 'ucret_kurus'>,
  onizleme: DuzeltOnizleme,
  tl: (kurus: number) => string,
): { etiket: string; deger: string }[] {
  const fark = onizleme.ucret_kurus - b.ucret_kurus
  return [
    { etiket: 'Yeni toplam', deger: tl(onizleme.ucret_kurus) },
    { etiket: 'Önceki', deger: tl(b.ucret_kurus) },
    { etiket: 'Fark', deger: (fark > 0 ? '+' : '') + tl(fark) },
  ]
}
