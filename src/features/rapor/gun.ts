// Rapor günü: 21:00 -> 21:00 (İstanbul, sabit UTC+3, yaz saati yok).
// Aygıtın saat dilimi kullanılmaz: UTC ms + 3 saat üzerinden hesap.

const SAAT = 3_600_000
const GUN = 24 * SAAT
const TR = 3 * SAAT

/** İstanbul duvar saatiyle kaydırılmış an (UTC alanları İstanbul saatini verir). */
function ist(now: Date): Date {
  return new Date(now.getTime() + TR)
}

function tarih(ms: number): string {
  return new Date(ms).toISOString().slice(0, 10)
}

/** İstanbul'da gün başlangıcından (00:00) geçen dakika. */
function dakika(now: Date): number {
  const t = ist(now)
  return t.getUTCHours() * 60 + t.getUTCMinutes()
}

/** Rapor günü D: 21:00'dan sonra ertesi takvim günü. */
export function raporGunu(now: Date): string {
  return tarih(now.getTime() + TR + 3 * SAAT)
}

/** D günü: D-1 21:00 -> D 21:00 (+03:00). */
export function gunAraligi(gun: string): { bas: string; bit: string } {
  const bit = Date.parse(`${gun}T21:00:00+03:00`)
  return {
    bas: `${tarih(bit - GUN + TR)}T21:00:00+03:00`,
    bit: `${gun}T21:00:00+03:00`,
  }
}

/** 20:30 <= saat < 24:00 ise İstanbul tarihi, yoksa null. */
export function sayimGunu(now: Date): string | null {
  const dk = dakika(now)
  return dk >= 20 * 60 + 30 ? tarih(ist(now).getTime()) : null
}

/**
 * İstanbul takvim günü (gece yarısı döner, 21:00'de değil). Şimdi yapılan
 * kasa sayımı bu güne yazılır (Yönetici'nin kapanışı 20:30–23:59'da).
 */
export function takvimGunu(now: Date): string {
  return tarih(ist(now).getTime())
}

/**
 * Yönetici'nin kapanışından sonra Rapor'un açacağı yer: 21:00–23:59 arası
 * sayım "Dün"e (takvim günü) düşer, Bugün ise yeni gündür; o zaman o günün
 * sayfası. Başka saatte Bugün (parametresiz).
 */
export function kapanisRaporu(now: Date): string {
  const g = sayimGunu(now)
  return g && g !== raporGunu(now) ? `/vardiya?gun=${g}` : '/vardiya'
}

/**
 * Bir vardiyanın raporundan geri dönülecek Rapor günü: kapanışın 21:00 günü
 * (tam 21:00'de kapanan biten güne aittir, gun_raporu'nun penceresi gibi);
 * açık vardiya bugüne.
 */
export function vardiyaRaporGunu(kapanisAt: string | null, now: Date): string {
  return kapanisAt ? raporGunu(new Date(Date.parse(kapanisAt) - 1)) : raporGunu(now)
}

/** Gişe kartı: 20:45 <= saat < 24:00 ve sayım yok. */
export function giseKartiGorunur(now: Date, sayimVar: boolean): boolean {
  return dakika(now) >= 20 * 60 + 45 && !sayimVar
}

/** Personelin görebildiği en eski gün: bugünün raporu - 6 gün. */
export function personelEnEskiGun(now: Date): string {
  return tarih(Date.parse(`${raporGunu(now)}T00:00:00Z`) - 6 * GUN)
}

/**
 * Gişe kartındaki gün çizgisinin uçları, o anki takvime göre: 21:00'den sonra
 * başlayan gün bugün başladı, yarın biter.
 */
export function gunUclari(now: Date): { bas: string; bit: string } {
  return raporGunu(now) === takvimGunu(now)
    ? { bas: 'Dün 21:00', bit: 'Bugün 21:00' }
    : { bas: 'Bugün 21:00', bit: 'Yarın 21:00' }
}

/** Bugünkü pencerede 0..1 konum. */
export function gunIlerlemesi(now: Date): number {
  const bas = Date.parse(gunAraligi(raporGunu(now)).bas)
  return Math.min(1, Math.max(0, (now.getTime() - bas) / GUN))
}
