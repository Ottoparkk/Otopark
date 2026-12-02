/**
 * Çıkış from a Çözülmemiş card, at the CARD's time (100, owner 30.11).
 *
 * The card's Çıkış looks up the typed plate at once (istisna_cikis_onizle).
 * Exactly one open ticket → the sheet opens with a warning card saying the
 * exit is recorded at the card's time (with its day, 104), the giriş → çıkış hours and the fee
 * up to then. Anything else → a warning on the card, nothing closes.
 *
 * No runtime imports (tests/istisnaCikis.check.mjs runs this under Node):
 * the formatters come in as arguments; the main app and the terminal pass
 * their own.
 */

export interface KartCikisOnizleme {
  bilet_id: string
  plaka: string
  giris_at: string
  /** The card's time: the exit is recorded here. */
  cikis_at: string
  /** The fee up to the card's time (bilet_ucreti), kuruş. */
  ucret_kurus: number
  /** 082: a decision on the first-tier cap is waiting at the card's time. */
  asim: boolean
}

export const KART_CIKIS_YOK = 'Bu plakayla içeride bilet bulunamadı. Doğru yazdığınızdan emin olun.'

/** 105: the card asks for the entry time when the plate has no ticket. */
export const KART_CIKIS_GIRIS_YAZ = "Bilet yok. Giriş saatini yazıp Çıkış'a basın."

/**
 * 105 (owner 02.12, 34KPC491): what the card's Çıkış does after the lookup.
 * `uyari` null = the sheet opened. On a tek kapı "Çıkan aracın açık bileti
 * yok" card (`girissizOlur`) a missing ticket with a typed entry time opens
 * the ticket from that time, then the exit runs at the card's time.
 */
export function kartCikisBiletYok(
  uyari: string | null,
  girissizOlur: boolean,
  saatYazili: boolean,
): { tur: 'BITTI' } | { tur: 'GIRISSIZ' } | { tur: 'UYARI'; metin: string } {
  if (uyari === null) return { tur: 'BITTI' }
  if (uyari !== KART_CIKIS_YOK || !girissizOlur) return { tur: 'UYARI', metin: uyari }
  return saatYazili ? { tur: 'GIRISSIZ' } : { tur: 'UYARI', metin: KART_CIKIS_GIRIS_YAZ }
}

export type KartCikisSonucu =
  | { tur: 'SAYFA'; onizleme: KartCikisOnizleme }
  | { tur: 'UYARI'; metin: string }

/** The server returns one row or none; anything but exactly one is not sure. */
export function kartCikisSonucu(satirlar: KartCikisOnizleme[] | null | undefined): KartCikisSonucu {
  const ilk = satirlar?.[0]
  if (satirlar?.length === 1 && ilk) return { tur: 'SAYFA', onizleme: ilk }
  return { tur: 'UYARI', metin: KART_CIKIS_YOK }
}

export interface KartCikisAraclari {
  /** "14:35" Istanbul. */
  saat: (iso: string) => string
  /** Date + time Istanbul, for an entry on another day. */
  tam: (iso: string) => string
  /** "01.12 08:10" Istanbul: the exit always names its day (104). */
  gunSaat: (iso: string) => string
  /** Istanbul day 'YYYY-MM-DD'. */
  gun: (iso: string) => string
  tl: (kurus: number) => string
  /** The stay, "2 sa 35 dk". */
  sure: (giris: string, cikis: string) => string
}

export interface KartCikisUyarisi {
  baslik: string
  aralik: string
  sure: string
  ucret: string
}

export function kartCikisUyarisi(o: KartCikisOnizleme, a: KartCikisAraclari): KartCikisUyarisi {
  const ayniGun = a.gun(o.giris_at) === a.gun(o.cikis_at)
  return {
    baslik: `Çıkış ${a.gunSaat(o.cikis_at)} olarak yapılacak`,
    aralik: `Giriş ${ayniGun ? a.saat(o.giris_at) : a.tam(o.giris_at)} → Çıkış ${a.gunSaat(o.cikis_at)}`,
    sure: a.sure(o.giris_at, o.cikis_at),
    ucret: a.tl(o.ucret_kurus),
  }
}

/**
 * 104 (owner 01.12): on a "Giren aracın eski bileti açık" card the Çıkış also
 * opens the new visit's ticket from the card's time (istisna_cikis returns
 * yeni_bilet_id). The result screen says so; null = no new ticket.
 */
export function yeniBiletNotu(
  yeniBiletId: string | null | undefined,
  plakaMetni: string,
  cikisAt: string,
  gunSaat: (iso: string) => string,
): string | null {
  return yeniBiletId ? `Yeni bilet açıldı: ${plakaMetni} (${gunSaat(cikisAt)})` : null
}

/** What the card hands the sheet (Tahsilat's `kart`). */
export interface KartCikisi {
  istisnaId: string
  /** The plate typed on the card, as sent to the server. */
  plaka: string
  /** The row that opened the sheet; re-checked while it is open. */
  onizleme: KartCikisOnizleme
}
