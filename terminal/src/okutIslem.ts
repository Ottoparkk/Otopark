/**
 * "Okut" on the P2 Gişe (owner 09.12): one photo → the plate → that car's open
 * ticket, or a new ticket at once (then its Giriş fişi). Only an exact plate
 * counts as the same car; one character off opens a new ticket (owner).
 * The entry time is the server's (MOBIL bilet_ac never takes a client time).
 * Type-only imports; helpers come in as `araclar` (tests/terminalOkut.check.mjs).
 */
import type { normalizePlaka } from '../../src/lib/plaka'
import type { GirisAraclari, GirisGirdisi, OkumaSonucu } from './girisIslem'
import type { Sunucu } from './sunucu'

export type OkutSonuc =
  | { tur: 'BILET'; biletId: string; plaka: string }
  | { tur: 'YENI'; biletId: string; plaka: string; uyari: string | null }
  /** Nothing opened: the plate is typed (prefilled when it was read). */
  | { tur: 'ELLE'; hata: string; plaka: string | null; okuma: OkumaSonucu | null }

export interface OkutAraclari extends GirisAraclari {
  plakaOku: (s: Sunucu, okumaBase64: string) => Promise<OkumaSonucu>
  acikBiletler: (s: Sunucu, q: string) => Promise<{ id: string; plaka: string }[]>
  girisAc: (s: Sunucu, g: GirisGirdisi, a: GirisAraclari) => Promise<{ biletId: string; uyari: string | null }>
}

export interface OkutGirdisi {
  okumaBase64: string | null
  kanit: Blob | string | null
  /** Kept for the whole Okut screen, so a retry never opens a second ticket. */
  islemId: string
  /** Typed after a failed read: no second read. */
  plakaElle?: string | null
  /** The earlier read (its log_id still records what was kept). */
  okuma?: OkumaSonucu | null
}

const OKUNAMADI = 'Plaka okunamadı. Plakayı yazın.'

/** The open ticket with exactly this plate, else null. */
export function okutKarari(plaka: string, liste: { id: string; plaka: string }[], normalize: typeof normalizePlaka): string | null {
  const n = normalize(plaka)
  for (const b of liste) if (b.plaka === n) return b.id
  return null
}

function mesaj(e: unknown, yedek: string): string {
  return (e instanceof Error && e.message) || yedek
}

export async function okut(s: Sunucu, g: OkutGirdisi, a: OkutAraclari): Promise<OkutSonuc> {
  let okuma: OkumaSonucu | null = g.okuma || null
  let plaka: string
  if (g.plakaElle != null) {
    plaka = a.normalizePlaka(g.plakaElle)
    if (!a.plakaGecerli(plaka)) return { tur: 'ELLE', hata: 'Plakayı kontrol edin.', plaka: null, okuma }
  } else {
    try {
      okuma = await a.plakaOku(s, g.okumaBase64 || '')
    } catch (e) {
      return { tur: 'ELLE', hata: mesaj(e, OKUNAMADI), plaka: null, okuma: null }
    }
    plaka = okuma.plaka ? a.normalizePlaka(okuma.plaka) : ''
    if (!a.plakaGecerli(plaka)) return { tur: 'ELLE', hata: OKUNAMADI, plaka: null, okuma }
  }

  const bul = () => a.acikBiletler(s, plaka).then((l) => okutKarari(plaka, l, a.normalizePlaka))
  let varOlan: string | null
  try {
    varOlan = await bul()
  } catch (e) {
    return { tur: 'ELLE', hata: mesaj(e, 'Bağlantı hatası.'), plaka, okuma }
  }
  if (varOlan) return { tur: 'BILET', biletId: varOlan, plaka }

  try {
    const r = await a.girisAc(s, { plaka, islemId: g.islemId, kanit: g.kanit, okuma, aracBilgi: null }, a)
    return { tur: 'YENI', biletId: r.biletId, plaka, uyari: r.uyari }
  } catch (e) {
    // Opened by someone else in the meantime (one open ticket per plate).
    if (/zaten açık bir bilet/.test(mesaj(e, ''))) {
      const id = await bul().catch(() => null)
      if (id) return { tur: 'BILET', biletId: id, plaka }
    }
    return { tur: 'ELLE', hata: mesaj(e, 'Giriş açılamadı.'), plaka, okuma }
  }
}
