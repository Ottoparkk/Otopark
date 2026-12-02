// Misafirler (097, owner 29.11): plates that pay one fixed price per visit.
// The list A–Z by plate, the search, the price line, the form check and the
// error sentence.
//
// Two kinds (owner 02.12), read from the price — no column of their own:
//   0 ₺  = Misafir        (no price is written; pays nothing; yellow)
//   > 0  = Sabit ücretli  (pays its fixed price per visit; red)
// The same rule reads a ticket's `misafir_kurus` (null = neither). The form
// keeps it true: a Misafir always saves 0, a Sabit ücretli never does.
//
// Pure and type-only (tests/misafirListe.check.mjs runs it in Node): the
// plate / money / phone helpers are passed in.
import type { Misafir } from '../../lib/types'

/** What the form sends; `misafirler` columns the Yönetici writes. */
export interface MisafirGirdi {
  plaka: string
  musteri_ad: string
  musteri_tel: string | null
  ucret_kurus: number
  notlar: string | null
}

export interface MisafirFormu {
  plaka: string
  ad: string
  tel: string
  ucret: string
  notlar: string
}

export interface MisafirYardimcilari {
  normalizePlaka: (raw: string) => string
  plakaGecerli: (plaka: string) => boolean
  parseTLToKurus: (input: string) => number | null
  normalizeTel: (raw: string) => string
  telGonderilebilir: (tel: string) => boolean
}

export type MisafirTuru = 'MISAFIR' | 'SABIT'

/** The kind from a price (`misafirler.ucret_kurus` or `biletler.misafir_kurus`). */
export function misafirTuru(kurus: number | null | undefined): MisafirTuru | null {
  if (kurus == null) return null
  return kurus === 0 ? 'MISAFIR' : 'SABIT'
}

/** The badge: yellow Misafir, red Sabit ücretli; null for any other ticket. */
export function misafirEtiketi(
  kurus: number | null | undefined,
): { ad: 'Misafir' | 'Sabit ücretli'; ton: 'sari' | 'danger' } | null {
  const tur = misafirTuru(kurus)
  if (tur === null) return null
  return tur === 'MISAFIR' ? { ad: 'Misafir', ton: 'sari' } : { ad: 'Sabit ücretli', ton: 'danger' }
}

/** One tab of the page: the rows of that kind, order kept. */
export function misafirSekmesi(liste: readonly Misafir[], tur: MisafirTuru): Misafir[] {
  return liste.filter((m) => misafirTuru(m.ucret_kurus) === tur)
}

/** A–Z by plate (plates are stored as ASCII capitals and digits). A copy. */
export function misafirSirala(liste: readonly Misafir[]): Misafir[] {
  return [...liste].sort((x, y) => (x.plaka < y.plaka ? -1 : x.plaka > y.plaka ? 1 : 0))
}

/**
 * Plate or name, the same rule as the Abonmanlar search: the plate side
 * ignores spaces and case; the name side is Turkish lower-case.
 */
export function misafirAra(liste: readonly Misafir[], q: string): Misafir[] {
  const ham = q.trim()
  if (!ham) return [...liste]
  const plaka = ham.replace(/\s+/g, '').toLocaleUpperCase('tr').replace(/İ/g, 'I')
  const isim = ham.toLocaleLowerCase('tr')
  return liste.filter(
    (m) => m.plaka.includes(plaka) || (m.musteri_ad ?? '').toLocaleLowerCase('tr').includes(isim),
  )
}

/** "50 ₺" for a Sabit ücretli, "Ücret alınmaz" for a Misafir. */
export function misafirUcretMetni(kurus: number, formatTL: (kurus: number) => string): string {
  return kurus === 0 ? 'Ücret alınmaz' : formatTL(kurus)
}

/**
 * The form's values checked and shaped, or the first reason it can't be sent.
 * A Misafir has no price field: it always sends 0. A Sabit ücretli needs a
 * price above 0 (0 would make it a Misafir).
 */
export function misafirGirdisi(
  f: MisafirFormu,
  y: MisafirYardimcilari,
  tur: MisafirTuru,
): { girdi: MisafirGirdi; hata?: undefined } | { hata: string; girdi?: undefined } {
  const plaka = y.normalizePlaka(f.plaka)
  if (!y.plakaGecerli(plaka)) return { hata: 'Geçerli bir plaka girin.' }
  let kurus = 0
  if (tur === 'SABIT') {
    if (!f.ucret.trim()) return { hata: 'Sabit ücreti girin.' }
    const k = y.parseTLToKurus(f.ucret)
    if (k === null || k < 0) return { hata: 'Geçerli bir sabit ücret girin.' }
    if (k === 0) return { hata: 'Sabit ücret 0 olamaz.' }
    kurus = k
  }
  // normalizeTel, not a bare digit strip: an operator types the trunk zero.
  const tel = y.normalizeTel(f.tel)
  if (!y.telGonderilebilir(tel)) return { hata: 'Telefon 10 haneli olmalı (5XXXXXXXXX).' }
  return {
    girdi: {
      plaka,
      musteri_ad: f.ad.trim(),
      musteri_tel: tel || null,
      ucret_kurus: kurus,
      notlar: f.notlar.trim() || null,
    },
  }
}

/**
 * The sentence for a refused save. The table is written directly (RLS is the
 * boundary), so a second row for a plate comes back as Postgres's English
 * unique-violation — said in Turkish here. Anything else: the server's own
 * sentence through `rpcErrorText` (passed in).
 */
export function misafirHataMetni(
  err: unknown,
  rpcErrorText: (err: unknown, fallback: string) => string,
): string {
  // One plate, one row — it may sit in the other tab.
  if ((err as { code?: unknown } | null)?.code === '23505') return 'Bu plaka zaten listede.'
  return rpcErrorText(err, 'Misafir kaydedilemedi.')
}
