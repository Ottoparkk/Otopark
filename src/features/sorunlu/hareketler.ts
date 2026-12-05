/**
 * Sorunlu olaylar › Hareketler (owner 05.12, 119): a Personel's Otopark
 * ücreti, Anlaşmalı fiyat, Ücret değişikliği and Çıkışı düzelt apply at once;
 * the Yönetici reviews them here and can undo one ("İptal et").
 *
 * Pure helpers, checked by tests/hareketler.check.mjs — only type imports.
 */

export type HareketTur = 'OTOPARK' | 'ANLASMA' | 'UCRET' | 'CIKIS'

/** One row of `hareketler_listesi` (119). */
export interface Hareket {
  hareket_id: number
  tur: HareketTur
  bilet_id: string
  plaka: string
  bilet_durum: string | null
  yapan_id: string | null
  yapan: string
  degisim_at: string
  detay: Record<string, unknown>
  /** Why it cannot be undone; null = it can. */
  engel: string | null
  geri_alindi: boolean
  geri_alan: string | null
  geri_at: string | null
  geri_sebep: string | null
  fis_var: boolean
  tahsilat_var: boolean
  giris_foto: string | null
  cikis_foto: string | null
  giris_yakin: string | null
  cikis_yakin: string | null
}

export type GeriAlUyarisi = 'FIS' | 'TAHSILAT' | 'EMIN'

/**
 * The warnings İptal et asks, in order (owner): "Bunun için fiş çıkarılmış",
 * "Tahsilat alınmış", then always "Emin misiniz?".
 */
export function geriAlUyarilari(h: { fis_var: boolean; tahsilat_var: boolean }): GeriAlUyarisi[] {
  const u: GeriAlUyarisi[] = []
  if (h.fis_var) u.push('FIS')
  if (h.tahsilat_var) u.push('TAHSILAT')
  u.push('EMIN')
  return u
}

export interface Bicim {
  tl: (kurus: number) => string
  saat: (iso: string) => string
  odeme: (yontem: string) => string
}

type Satir = { k: string; v: string }

const sayi = (x: unknown): number | null => (typeof x === 'number' ? x : null)
const metin = (x: unknown): string | null => (typeof x === 'string' && x.trim() ? x : null)
const nesne = (x: unknown): Record<string, unknown> | null =>
  x && typeof x === 'object' ? (x as Record<string, unknown>) : null

function yikamaMetni(kurus: number | null, buyuk: unknown): string {
  return kurus == null ? 'Yok' : buyuk === true ? 'Büyük' : 'Var'
}

/** The change as "old → new" rows; unchanged parts are left out. */
export function hareketSatirlari(tur: string, d: Record<string, unknown>, f: Bicim): Satir[] {
  const s: Satir[] = []
  if (tur === 'OTOPARK') {
    s.push({ k: 'Otopark ücreti', v: 'Alınır → Kaldırıldı' })
    if (sayi(d.ticari_kurus) != null) s.push({ k: 'Büyük araç', v: 'Var → Yok' })
    const y = sayi(d.yikama_kurus)
    if (y != null) s.push({ k: 'Oto yıkama', v: f.tl(y) })
  } else if (tur === 'ANLASMA') {
    const k = sayi(d.kurus)
    if (k == null) return s
    const o = sayi(d.onceki_kurus)
    s.push({ k: 'Anlaşma', v: `${o == null ? 'Yok' : f.tl(o)} → ${f.tl(k)}` })
    const b = metin(d.bitis)
    if (b) s.push({ k: 'Bitiş', v: f.saat(b) })
  } else if (tur === 'UCRET') {
    const k = sayi(d.kurus)
    if (k == null) return s
    const o = sayi(d.onceki_kurus)
    const h = sayi(d.hesaplanan)
    const once = o != null ? f.tl(o) : h != null ? `Tarife ${f.tl(h)}` : '—'
    s.push({ k: 'Ücret', v: `${once} → ${f.tl(k)}` })
  } else if (tur === 'CIKIS') {
    const e = nesne(d.eski)
    const y = nesne(d.yeni)
    if (!e || !y) return s
    const ec = metin(e.cikis)
    const yc = metin(y.cikis)
    if (yc && yc !== ec) s.push({ k: 'Çıkış', v: `${ec ? f.saat(ec) : '—'} → ${f.saat(yc)}` })
    const eu = sayi(e.ucret)
    const yu = sayi(y.ucret)
    if (eu != null && yu != null && eu !== yu) {
      s.push({ k: y.elle === true ? 'Ücret (elle)' : 'Ücret', v: `${f.tl(eu)} → ${f.tl(yu)}` })
    }
    const ey = yikamaMetni(sayi(e.yikama), e.buyuk)
    const yy = yikamaMetni(sayi(y.yikama), y.buyuk)
    if (ey !== yy) s.push({ k: 'Oto yıkama', v: `${ey} → ${yy}` })
    const et = sayi(e.ticari) != null
    const yt = sayi(y.ticari) != null
    if (et !== yt) s.push({ k: 'Büyük araç', v: `${et ? 'Var' : 'Yok'} → ${yt ? 'Var' : 'Yok'}` })
    const eo = metin(e.yontem)
    const yo = metin(y.yontem) ?? eo
    if (eo !== yo) s.push({ k: 'Ödeme', v: `${eo ? f.odeme(eo) : '—'} → ${yo ? f.odeme(yo) : '—'}` })
  }
  return s
}

/** The reason the person wrote (112, 114); null when none. */
export function hareketSebebi(d: Record<string, unknown>): string | null {
  return metin(d.sebep)
}
