/**
 * "Çıkışı düzelt" (095, owner 29.11): fix a printed exit's payment method
 * and its Oto yıkama / Ticari araç services without undoing the exit.
 * 114 (owner 03.12): also the fee (typed by hand) and the exit time; a
 * Personel's correction waits for the Yönetici (Sorunlu olaylar).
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
> & { yikama_buyuk?: boolean }

export interface DuzeltSecimi {
  yikama: boolean
  /** 113: the wash is Büyük oto yıkama (counts only while `yikama` is on). */
  buyukYikama: boolean
  ticari: boolean
  /** Chosen from nothing every time (owner 23.11), like Tahsil Et. */
  yontem: OdemeYontemi | null
  sebep: string
  /** 114: the fee as typed; '' = the server computes it. */
  ucret: string
  /** 114: exit time, Istanbul "YYYY-MM-DDTHH:mm"; null = untouched (shows the exit). */
  cikis: string | null
}

/** Passed in so this file stays `import type` only (degistir.ts / money.ts). */
export interface DuzeltAraclari {
  istanbulYerel: (iso: string) => string
  yereldenISO: (yerel: string) => string | null
  parseTLToKurus: (s: string) => number | null
}

/** 114: what the typed fee and exit time send — or why they can't be sent. */
export type DuzeltGirdisi = { hata: string } | { hata: null; ucretKurus: number | null; cikisISO: string | null }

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
    buyukYikama: b.yikama_kurus != null && Boolean(b.yikama_buyuk),
    ticari: ticariSecilebilir(b) && b.ticari_kurus != null,
    yontem: null,
    sebep: '',
    ucret: '',
    cikis: null,
  }
}

/**
 * 114: the typed fee ('' = computed) and exit time (its own minute = the
 * same exit, since the stored exit has seconds). Same limits as the server's
 * bilet_cikis_duzelt_hesap: after the entry, not in the future.
 */
export function duzeltmeGirdisi(
  b: Pick<Bilet, 'giris_at' | 'cikis_at'>,
  secim: Pick<DuzeltSecimi, 'ucret' | 'cikis'>,
  a: DuzeltAraclari,
  now: Date,
): DuzeltGirdisi {
  let ucretKurus: number | null = null
  if (secim.ucret.trim() !== '') {
    ucretKurus = a.parseTLToKurus(secim.ucret.trim())
    if (ucretKurus === null || ucretKurus < 0) return { hata: 'Geçerli bir ücret yazın.' }
  }
  let cikisISO: string | null = null
  if (secim.cikis !== null && !(b.cikis_at && secim.cikis === a.istanbulYerel(b.cikis_at))) {
    cikisISO = a.yereldenISO(secim.cikis)
    if (cikisISO === null) return { hata: 'Geçerli bir çıkış saati girin.' }
    if (new Date(cikisISO).getTime() <= new Date(b.giris_at).getTime()) return { hata: 'Çıkış girişten önce olamaz.' }
    if (new Date(cikisISO).getTime() > now.getTime()) return { hata: 'Çıkış saati ileride olamaz.' }
  }
  return { hata: null, ucretKurus, cikisISO }
}

/** Why "Düzelt" can't be sent yet, or null when it can. */
export function duzeltmeEksigi(
  b: DuzeltBileti,
  secim: DuzeltSecimi,
  onizleme: DuzeltOnizleme | null,
  girdi: DuzeltGirdisi = { hata: null, ucretKurus: null, cikisISO: null },
): string | null {
  if (girdi.hata !== null) return girdi.hata
  if (!onizleme) return 'Tutar hesaplanıyor.'
  const paraVar = onizleme.cikista_yeni > 0
  if (paraVar && !secim.yontem) return 'Ödeme yöntemi seçin.'
  const bas = baslangicDuzeltme(b)
  const degisti =
    secim.yikama !== bas.yikama ||
    (secim.yikama && secim.buyukYikama !== bas.buyukYikama) ||
    secim.ticari !== bas.ticari ||
    girdi.ucretKurus !== null ||
    girdi.cikisISO !== null ||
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
