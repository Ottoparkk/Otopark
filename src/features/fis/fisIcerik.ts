import type { Bilet, OdemeYontemi, OtoparkAyarlari, UcretsizSebep } from '../../lib/types'

/**
 * What a 58 mm fiş says (088; owner 22.11 / 28.11: "so we don't argue with
 * the customers on money"). Pure: the lines only, as data — FisBaski draws
 * them for print, FisSayfasi for the preview. No runtime imports (Node check:
 * `node tests/fis.check.mjs`); formatters are passed in as `araclar`.
 *
 * Rules the owner set:
 *  - "Mali değeri yoktur" is the last line of every fiş (owner 02.12, 109 —
 *    reverses 28.11); amounts are written "150 TL" (formatTLFis), not ₺;
 *  - no grace or "leave within N minutes" text, ever ("No grace on the fiş");
 *  - the entry fiş carries a QR when the server gave a code (125, owner 10.12 —
 *    reverses 28.11's "no QR"; the fiş's length is no concern): only the
 *    code `OT1:` + 32 hex, under the text, before "Basım". The terminal scans
 *    it to open the ticket; any other app sees plain text. Never on the exit fiş;
 *  - no "Fiş no" — no screen looks a ticket up by it; staff search by plate (owner 29.11);
 *  - a reprint does not say so (owner 29.11): a same-settings reprint is
 *    only warned about on screen;
 *  - the entry fiş follows its mode (094): Belirsiz (wash / ticari only),
 *    Peşin Ödeme (band, total, "NAKİT ÖDENDİ"), Anlaşmalı (deal, total, paid
 *    when prepaid). The Ticari araç line can be hidden; its price stays in;
 *  - only the car park's name on top — no address, no phone (owner 28.11);
 *  - no price list: money appears only where it was set beforehand (an
 *    agreed price, a wash, a prepaid stay) — owner 28.11.
 * Every amount is read from the server (ticket row, `giris_fisi_fiyatlari`
 * for the preview); nothing here computes what anyone owes.
 */

export type FisSatiri =
  | { t: 'baslik'; metin: string }
  | { t: 'alt'; metin: string }
  | { t: 'buyuk'; metin: string }
  | { t: 'satir'; sol: string; sag: string; kalin?: boolean }
  | { t: 'cizgi' }
  | { t: 'not'; metin: string }
  /** 125: the ticket's QR code (`giris_fisi_qr`), drawn by qrCiz. */
  | { t: 'qr'; veri: string }

export interface FisAraclari {
  /** Integer kuruş → "150 TL" (lib/money formatTLFis, 109). */
  tl: (kurus: number) => string
  /** Istanbul "14:05" (lib/dates formatSaat). */
  saat: (iso: string) => string
  /** Istanbul "28.11.2026 14:05" (lib/dates formatTam). */
  tam: (iso: string) => string
  /** lib/ucretsiz ucretsizEtiket. */
  ucretsizEtiket: (s: UcretsizSebep | null | undefined) => string | null
  /** "34ABC123" → "34 ABC 123" (lib/plaka formatPlaka). */
  plaka: (p: string) => string
}

export type FisOtopark = Pick<OtoparkAyarlari, 'ad'>

export type FisBileti = Pick<
  Bilet,
  | 'id'
  | 'plaka'
  | 'giris_at'
  | 'cikis_at'
  | 'ucret_kurus'
  | 'indirim_kurus'
  | 'puan_kullanilan'
  | 'tahsil_kurus'
  | 'odeme_yontemi'
  | 'abonman_id'
  | 'misafir_kurus'
  | 'yikama_kurus'
  | 'yikama_buyuk'
  | 'ticari_kurus'
  | 'anlasma_kurus'
  | 'anlasma_bitis'
  | 'ucretsiz_sebep'
  | 'giris_modu'
  | 'ticari_fiste'
  | 'pesin_kurus'
  | 'pesin_yontem'
  | 'otopark_kapali_at'
>

export interface GirisFisiGirdisi {
  otopark: FisOtopark
  /** After printing: the server's row. Before: the preview (girisModu onizlemeBileti). */
  bilet: FisBileti
  basimAt: string
  /** 125: the code from `giris_fisi_qr` for this print; none → no QR. */
  qr?: string | null
}

export interface CikisFisiGirdisi {
  otopark: FisOtopark
  bilet: FisBileti
  basimAt: string
}

const ODEME: Record<OdemeYontemi, string> = {
  NAKIT: 'Nakit',
  KREDI_KARTI: 'Kredi kartı',
  HAVALE: 'Havale',
}

const ODENDI: Record<OdemeYontemi, string> = {
  NAKIT: 'NAKİT ÖDENDİ',
  KREDI_KARTI: 'KREDİ KARTI ÖDENDİ',
  HAVALE: 'HAVALE ÖDENDİ',
}

/** 094: the Ticari araç fee is charged without an anlaşma, or inside Peşin Ödeme. */
function ticariUcrette(b: FisBileti): number {
  if (b.abonman_id || b.misafir_kurus != null || !b.ticari_kurus) return 0
  return b.anlasma_kurus == null || b.giris_modu === 'PESIN' ? b.ticari_kurus : 0
}

/** 127 → "2 sa 7 dk", 1625 → "1 gün 3 sa 5 dk", 0 → "0 dk". */
export function sureMetni(dakika: number): string {
  const d = Math.max(0, Math.floor(dakika))
  const gun = Math.floor(d / 1440)
  const sa = Math.floor((d % 1440) / 60)
  const dk = d % 60
  const parca: string[] = []
  if (gun) parca.push(`${gun} gün`)
  if (sa) parca.push(`${sa} sa`)
  if (dk || parca.length === 0) parca.push(`${dk} dk`)
  return parca.join(' ')
}

function bas(o: FisOtopark, tur: string): FisSatiri[] {
  return [{ t: 'baslik', metin: o.ad }, { t: 'cizgi' }, { t: 'baslik', metin: tur }]
}

/** An end time: the time alone on the entry day, else the date too. */
function bitisMetni(bitis: string, giris: string, a: FisAraclari): string {
  return a.tam(bitis).slice(0, 10) === a.tam(giris).slice(0, 10) ? a.saat(bitis) : a.tam(bitis)
}

function son(basimAt: string, a: FisAraclari, qr?: string | null): FisSatiri[] {
  return [
    { t: 'cizgi' },
    ...(qr ? [{ t: 'qr', veri: qr } as FisSatiri] : []),
    { t: 'alt', metin: `Basım ${a.tam(basimAt)}` },
    { t: 'alt', metin: 'Mali değeri yoktur' },
  ]
}

/** The entry fiş: who, when, and only the money agreed beforehand (094 modes). */
export function girisFisi(g: GirisFisiGirdisi, a: FisAraclari): FisSatiri[] {
  const b = g.bilet
  const s = bas(g.otopark, 'GİRİŞ FİŞİ')
  s.push({ t: 'buyuk', metin: a.plaka(b.plaka) })
  s.push({ t: 'satir', sol: 'Giriş', sag: a.tam(b.giris_at) })

  if (b.abonman_id) {
    s.push({ t: 'satir', sol: 'Abonman', sag: 'Ücret alınmaz' })
    return [...s, ...son(g.basimAt, a, g.qr)]
  }

  const yikama = b.yikama_kurus ?? 0

  // 097: a guest pays one fixed price per visit (0 = nothing), wash on top.
  // 02.12: a paid one is a "Sabit ücretli", so its line is "Sabit ücret".
  if (b.misafir_kurus != null) {
    if (b.misafir_kurus > 0) s.push({ t: 'satir', sol: 'Sabit ücret', sag: a.tl(b.misafir_kurus) })
    else s.push({ t: 'satir', sol: 'Misafir', sag: 'Ücret alınmaz' })
    if (yikama) {
      s.push({ t: 'satir', sol: 'Oto yıkama', sag: a.tl(yikama) })
      s.push({ t: 'cizgi' })
      s.push({ t: 'satir', sol: 'TOPLAM', sag: a.tl(b.misafir_kurus + yikama), kalin: true })
    }
    return [...s, ...son(g.basimAt, a, g.qr)]
  }
  const ticariGoster = b.ticari_fiste !== false

  if (b.giris_modu === 'PESIN') {
    // Peşin Ödeme: the band's price (with a hidden ticari folded in), then
    // ticari, wash, the end of the paid time, the total and how it was paid.
    const ticari = b.ticari_kurus ?? 0
    if (b.anlasma_kurus != null) {
      const dk = b.anlasma_bitis
        ? Math.round((new Date(b.anlasma_bitis).getTime() - new Date(b.giris_at).getTime()) / 60_000)
        : null
      const ad = dk !== null ? `Park ücreti (${sureMetni(dk)})` : 'Park ücreti'
      s.push({ t: 'satir', sol: ad, sag: a.tl(b.anlasma_kurus + (ticariGoster ? 0 : ticari)) })
    }
    if (ticari && ticariGoster) s.push({ t: 'satir', sol: 'Büyük araç', sag: a.tl(ticari) })
    if (yikama) s.push({ t: 'satir', sol: 'Oto yıkama', sag: a.tl(yikama) })
    if (b.anlasma_bitis) s.push({ t: 'satir', sol: 'Süre bitişi', sag: bitisMetni(b.anlasma_bitis, b.giris_at, a) })
    if (b.anlasma_kurus != null) {
      s.push({ t: 'cizgi' })
      s.push({ t: 'satir', sol: 'TOPLAM', sag: a.tl(b.anlasma_kurus + ticari + yikama), kalin: true })
      if (b.pesin_yontem) s.push({ t: 'baslik', metin: ODENDI[b.pesin_yontem] })
    }
    return [...s, ...son(g.basimAt, a, g.qr)]
  }

  if (b.anlasma_kurus != null) {
    // Anlaşmalı (or 080's deal from Tahsilat): the deal is the parking price;
    // no ticari on top (093).
    s.push({ t: 'satir', sol: 'Anlaşmalı fiyat', sag: a.tl(b.anlasma_kurus) })
    if (b.anlasma_bitis) s.push({ t: 'satir', sol: 'Anlaşma bitişi', sag: bitisMetni(b.anlasma_bitis, b.giris_at, a) })
    if (yikama) s.push({ t: 'satir', sol: 'Oto yıkama', sag: a.tl(yikama) })
    if (yikama || b.pesin_yontem) {
      s.push({ t: 'cizgi' })
      s.push({ t: 'satir', sol: 'TOPLAM', sag: a.tl(b.anlasma_kurus + yikama), kalin: true })
    }
    if (b.pesin_yontem) s.push({ t: 'baslik', metin: ODENDI[b.pesin_yontem] })
    return [...s, ...son(g.basimAt, a, g.qr)]
  }

  // Belirsiz: no time, no parking price — only what was switched on.
  if (yikama) s.push({ t: 'satir', sol: 'Oto yıkama', sag: a.tl(yikama) })
  if (b.ticari_kurus && ticariGoster) s.push({ t: 'satir', sol: 'Büyük araç', sag: a.tl(b.ticari_kurus) })
  return [...s, ...son(g.basimAt, a, g.qr)]
}

/**
 * The exit fiş: the stay, what it cost, how it was paid. Only for a ticket
 * that has left and owes nothing — `fis_basildi` refuses the rest (and asks
 * for the 082 over-time decision first); this refuses them too.
 */
export function cikisFisi(g: CikisFisiGirdisi, a: FisAraclari): FisSatiri[] {
  const b = g.bilet
  if (!b.cikis_at) throw new Error('Çıkış fişi araç çıkış yaptıktan sonra basılır.')
  const net = b.ucret_kurus - b.indirim_kurus
  // 094: a prepaid ticket can still owe its extra time.
  if (b.tahsil_kurus < net) throw new Error('Önce ödeme toplayın.')

  const s = bas(g.otopark, 'ÇIKIŞ FİŞİ')
  s.push({ t: 'buyuk', metin: a.plaka(b.plaka) })
  s.push({ t: 'satir', sol: 'Giriş', sag: a.tam(b.giris_at) })
  s.push({ t: 'satir', sol: 'Çıkış', sag: a.tam(b.cikis_at) })
  const dk = (new Date(b.cikis_at).getTime() - new Date(b.giris_at).getTime()) / 60_000
  s.push({ t: 'satir', sol: 'Süre', sag: sureMetni(dk) })
  s.push({ t: 'cizgi' })

  if (b.abonman_id) {
    s.push({ t: 'satir', sol: 'Abonman', sag: 'Ücret alınmaz' })
  } else if (b.misafir_kurus === 0 && !b.yikama_kurus && !b.ucretsiz_sebep) {
    s.push({ t: 'satir', sol: 'Misafir', sag: 'Ücret alınmaz' })
  } else if (b.ucretsiz_sebep) {
    s.push({ t: 'satir', sol: 'Ücretsiz çıkış', sag: a.ucretsizEtiket(b.ucretsiz_sebep) ?? '' })
  } else if (b.ucret_kurus > 0) {
    const yikama = b.yikama_kurus && b.yikama_kurus <= b.ucret_kurus ? b.yikama_kurus : 0
    // 093/094: Ticari araç only without an anlaşma or inside Peşin Ödeme; a
    // hidden line folds into the parking fee (the price is the same).
    const t = ticariUcrette(b)
    const ticari = t && t <= b.ucret_kurus - yikama ? t : 0
    const goster = ticari && b.ticari_fiste !== false ? ticari : 0
    // 097: a Sabit ücretli's price is named as such (0 TL Misafir + wash: no line).
    const otopark = b.ucret_kurus - yikama - goster
    // 108: a dropped parking fee prints no line — only the wash was paid.
    if (b.misafir_kurus == null) {
      if (!b.otopark_kapali_at) s.push({ t: 'satir', sol: 'Park ücreti', sag: a.tl(otopark) })
    }
    else if (otopark > 0) s.push({ t: 'satir', sol: 'Sabit ücret', sag: a.tl(otopark) })
    if (goster) s.push({ t: 'satir', sol: 'Büyük araç', sag: a.tl(goster) })
    if (yikama) s.push({ t: 'satir', sol: 'Oto yıkama', sag: a.tl(yikama) })
    if (b.indirim_kurus > 0) s.push({ t: 'satir', sol: 'Puan indirimi', sag: a.tl(-b.indirim_kurus) })
  }
  s.push({ t: 'satir', sol: 'TOPLAM', sag: a.tl(Math.max(net, 0)), kalin: true })
  if (b.tahsil_kurus > 0) {
    if (b.pesin_kurus && b.pesin_yontem) {
      // 094: what was paid inside, then what was paid at the exit.
      s.push({ t: 'satir', sol: `Peşin (${ODEME[b.pesin_yontem]})`, sag: a.tl(b.pesin_kurus) })
      const kalan = b.tahsil_kurus - b.pesin_kurus
      if (kalan > 0) {
        const y = b.odeme_yontemi ? ` (${ODEME[b.odeme_yontemi]})` : ''
        s.push({ t: 'satir', sol: `Çıkışta${y}`, sag: a.tl(kalan) })
      }
    } else if (b.odeme_yontemi) {
      s.push({ t: 'satir', sol: 'Ödeme', sag: ODEME[b.odeme_yontemi] })
    }
    s.push({ t: 'baslik', metin: 'ÖDENDİ' })
  }
  return [...s, ...son(g.basimAt, a)]
}
