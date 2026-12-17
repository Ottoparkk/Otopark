/**
 * Personel's 21:00 till count on the terminal (Task 8; main app: src/features/
 * rapor/{gun,sayimForm,api}.ts). The day rule is the main app's, copied
 * (tests/terminalSayim.check.mjs compares both minute by minute); the amount
 * parser is the terminal's own (owner ruling). Type-only imports.
 */
import type { Sunucu } from './sunucu'
import type { TahsilatKartiGirdisi } from '../../src/features/rapor/tahsilatKarti'

const SAAT = 3600000
const TR = 3 * SAAT

/** Minutes since 00:00 in Istanbul (fixed UTC+3; the device zone is never used). */
function dakika(now: Date): number {
  const t = new Date(now.getTime() + TR)
  return t.getUTCHours() * 60 + t.getUTCMinutes()
}

/** 20:30 <= time < 24:00 → the Istanbul date of the count, else null. */
export function sayimGunu(now: Date): string | null {
  return dakika(now) >= 20 * 60 + 30 ? new Date(now.getTime() + TR).toISOString().slice(0, 10) : null
}

/** Gişe card: 20:45 <= time < 24:00 and no count for that date yet. */
export function giseKartiGorunur(now: Date, sayimVar: boolean): boolean {
  return dakika(now) >= 20 * 60 + 45 && !sayimVar
}

const SUNUCU_UST = 2147483647

/**
 * "7.350" → 735000, "7350,50" → 735050, "7350" → 735000, "7,5" → 750.
 * A dot is only a thousands separator (exactly three digits after it, groups
 * from the left: "1.234.567"); the comma is the decimal mark with one or two
 * digits. "7.35", "7350.50", "-5", "abc", "7," are refused: a dot that could
 * be read as a decimal is never guessed. Above the server's integer is null.
 * (The main app's parseTLToKurus reads "7.35" as 7,35 and refuses "7.350".)
 */
export function tutarKurus(metin: string): number | null {
  const t = metin.replace(/[₺\s]/g, '')
  const m = /^([1-9]\d{0,2}(?:\.\d{3})+|\d+)(?:,(\d{1,2}))?$/.exec(t)
  if (!m) return null
  const tam = Number((m[1] || '').replace(/\./g, ''))
  const kurus = tam * 100 + (m[2] ? Number(m[2].length === 1 ? m[2] + '0' : m[2]) : 0)
  return kurus > SUNUCU_UST ? null : kurus
}

/** The count form's check (the main app's sayimGirdisi, same words). */
export function sayimGirdisi(metin: string): { kurus: number } | { hata: string } {
  if (metin.trim() === '') return { hata: 'Sayılan nakdi girin.' }
  const kurus = tutarKurus(metin)
  if (kurus === null) return { hata: 'Geçerli bir tutar girin.' }
  return { kurus }
}

/** The correction form's check (the main app's duzeltmeGirdisi, same words). */
export function duzeltmeGirdisi(
  metin: string,
  sebep: string,
  onceki: number,
): { kurus: number; sebep: string } | { hata: string } {
  if (metin.trim() === '') return { hata: 'Doğru tutarı girin.' }
  const kurus = tutarKurus(metin)
  if (kurus === null) return { hata: 'Geçerli bir tutar girin.' }
  const s = sebep.trim()
  if (s === '') return { hata: 'Sebebi yazın.' }
  if (kurus === onceki) return { hata: 'Tutar kaydedilenle aynı.' }
  return { kurus, sebep: s }
}

/** What rapor_gunu says about the day's count (Personel: no beklenen / fark). */
export interface SayimOzeti {
  sayilan_kurus: number
  durum: string
  sayim_at: string
}

/** rapor_gunu's answer: the day's takings (the Kasayı say card) and its count. */
export interface RaporGunuOzeti extends TahsilatKartiGirdisi {
  gun: string
  sayim: SayimOzeti | null
}

/** A rejected count is not live (rapor_gunu already leaves it out). */
export function canliSayim(sayim: SayimOzeti | null): { kurus: number; saat: string; bekliyor: boolean } | null {
  if (!sayim || sayim.durum === 'REDDEDILDI') return null
  return { kurus: sayim.sayilan_kurus, saat: sayim.sayim_at, bekliyor: sayim.durum === 'BEKLIYOR' }
}

export async function raporGunuAl(s: Pick<Sunucu, 'rpc'>, gun: string): Promise<RaporGunuOzeti> {
  return s.rpc<RaporGunuOzeti>('rapor_gunu', { p_gun: gun })
}

export async function kasaSay(
  s: Pick<Sunucu, 'rpc'>,
  kurus: number,
  not: string,
): Promise<{ id: string; gun: string; durum: string }> {
  const r = await s.rpc<{ id: string; gun: string; durum: string }[] | null>('kasa_say', {
    p_sayilan_kurus: kurus,
    p_not: not.trim() || null,
  })
  const satir = r && r[0]
  if (!satir) throw new Error('Sayım kaydedilemedi.')
  return satir
}

/** Personel's correction waits (BEKLIYOR) for the Yönetici; the server decides. */
export async function kasaSayimDuzelt(
  s: Pick<Sunucu, 'rpc'>,
  sayimId: string,
  kurus: number,
  sebep: string,
): Promise<{ id: string; durum: string }> {
  const r = await s.rpc<{ id: string; durum: string }[] | null>('kasa_sayim_duzelt', {
    p_sayim_id: sayimId,
    p_yeni_kurus: kurus,
    p_sebep: sebep.trim(),
  })
  const satir = r && r[0]
  if (!satir) throw new Error('Düzeltme kaydedilemedi.')
  return satir
}
