/**
 * Rapor's day heading, the "Gün seç" calendar and the day-track labels.
 * Pure date arithmetic on bare 'YYYY-MM-DD' / 'YYYY-MM' strings — no zone,
 * no Intl (Node runs it: tests/raporTakvim.check.mjs). Which day is "today"
 * comes from gun.ts (raporGunu, 21:00 Istanbul) and is passed in.
 */

const AYLAR = [
  'Ocak',
  'Şubat',
  'Mart',
  'Nisan',
  'Mayıs',
  'Haziran',
  'Temmuz',
  'Ağustos',
  'Eylül',
  'Ekim',
  'Kasım',
  'Aralık',
]
const GUNLER = ['Pazar', 'Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi']
const GUNLER_KUCUK = ['pazar', 'pazartesi', 'salı', 'çarşamba', 'perşembe', 'cuma', 'cumartesi']

const GUN_MS = 86_400_000

function parca(gun: string): { y: number; m: number; d: number } {
  const [y = 1970, m = 1, d = 1] = gun.split('-').map(Number)
  return { y, m, d }
}

function ms(gun: string): number {
  const { y, m, d } = parca(gun)
  return Date.UTC(y, m - 1, d)
}

function iso(t: number): string {
  return new Date(t).toISOString().slice(0, 10)
}

function haftaGunu(gun: string): number {
  return new Date(ms(gun)).getUTCDay()
}

/** 'YYYY-MM-DD' n days later (negative = earlier). */
export function gunKaydir(gun: string, n: number): string {
  return iso(ms(gun) + n * GUN_MS)
}

/** "4 Aralık" */
export function gunAdi(gun: string): string {
  const { m, d } = parca(gun)
  return `${d} ${AYLAR[m - 1]}`
}

/**
 * The pager's two lines. "Bugün" / "Dün" over "5 Aralık Cumartesi";
 * an older day is "26 Kasım" over its weekday (and the year, if not this one).
 * `bugun` is the Rapor's today (raporGunu, so after 21:00 it is tomorrow's date).
 */
export function gunBasligi(gun: string, bugun: string): { baslik: string; alt: string } {
  const fark = Math.round((ms(bugun) - ms(gun)) / GUN_MS)
  const haftaninGunu = GUNLER[haftaGunu(gun)] ?? ''
  if (fark === 0) return { baslik: 'Bugün', alt: `${gunAdi(gun)} ${haftaninGunu}` }
  if (fark === 1) return { baslik: 'Dün', alt: `${gunAdi(gun)} ${haftaninGunu}` }
  const yil = parca(gun).y
  return {
    baslik: gunAdi(gun),
    alt: yil === parca(bugun).y ? haftaninGunu : `${haftaninGunu} ${yil}`,
  }
}

/** "Geçen cumartesi bu saatte" while the day is open; "Geçen cuma" once closed. */
export function gecenMetni(gun: string, kapandi: boolean): string {
  const g = GUNLER_KUCUK[haftaGunu(gun)] ?? ''
  return kapandi ? `Geçen ${g}` : `Geçen ${g} bu saatte`
}

/** 'YYYY-MM' n months later. */
export function ayKaydir(ay: string, n: number): string {
  const [y = 1970, m = 1] = ay.split('-').map(Number)
  return new Date(Date.UTC(y, m - 1 + n, 15)).toISOString().slice(0, 7)
}

/** "Kasım 2026" */
export function ayBasligi(ay: string): string {
  const [y = 1970, m = 1] = ay.split('-').map(Number)
  return `${AYLAR[m - 1]} ${y}`
}

/** The month's cells, Monday first: leading nulls, then every day. */
export function ayHucreleri(ay: string): (string | null)[] {
  const [y = 1970, m = 1] = ay.split('-').map(Number)
  const ilk = new Date(Date.UTC(y, m - 1, 1)).getUTCDay()
  const bosluk = (ilk + 6) % 7
  const son = new Date(Date.UTC(y, m, 0)).getUTCDate()
  const hucreler: (string | null)[] = Array.from({ length: bosluk }, () => null)
  for (let d = 1; d <= son; d++) hucreler.push(`${ay}-${String(d).padStart(2, '0')}`)
  return hucreler
}

/**
 * Whether a day can be picked: never after today; for Personel never before
 * `enEski` (personelEnEskiGun — the server refuses it anyway). null = no floor.
 */
export function gunSecilir(gun: string, sinir: { bugun: string; enEski: string | null }): boolean {
  if (gun > sinir.bugun) return false
  return sinir.enEski === null || gun >= sinir.enEski
}

/**
 * Where "now" sits on today's 21:00 → 21:00 track (`p` from gunIlerlemesi).
 * Near either end the fixed end label would collide with the time, so it is
 * hidden and the time label hugs that end instead.
 */
export function izKonumu(p: number): {
  yuzde: number
  bas: boolean
  bit: boolean
  hiza: 'sol' | 'orta' | 'sag'
} {
  const k = Math.min(1, Math.max(0, p))
  const yuzde = Math.round(k * 100)
  if (k < 0.12) return { yuzde, bas: false, bit: true, hiza: 'sol' }
  if (k > 0.88) return { yuzde, bas: true, bit: false, hiza: 'sag' }
  return { yuzde, bas: true, bit: true, hiza: 'orta' }
}
