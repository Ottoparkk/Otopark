/**
 * Rapor — what each role sees, from the server's rapor_gunu JSON. Pure, so
 * `node tests/raporGorunumu.check.mjs` runs the real thing.
 *
 * Only `import type` on purpose (Node cannot resolve the app's extensionless
 * paths): the day / time helpers come in as `araclar`, like degistir.ts.
 * The server stays the boundary — Personel's JSON has no onay / beklenen /
 * fark; this only decides what to draw.
 */
import type { OdemeYontemi } from '../../lib/types'
import type { RaporGorunumu, RaporGunu, RaporSatir } from './types'

export interface RaporAraclari {
  raporGunu: (now: Date) => string
  sayimGunu: (now: Date) => string | null
  takvimGunu: (now: Date) => string
  formatSaat: (iso: string) => string
}

/** Integer percentages of `kurus` in `toplam`, largest remainder, summing to 100. */
function yuzdeler(kurus: number[]): number[] {
  // A method that netted negative (reversals) counts as 0 here; its row still shows the real kuruş.
  kurus = kurus.map((k) => Math.max(0, k))
  const toplam = kurus.reduce((t, k) => t + k, 0)
  if (toplam <= 0) return kurus.map(() => 0)
  const taban = kurus.map((k) => Math.floor((k * 100) / toplam))
  let eksik = 100 - taban.reduce((t, y) => t + y, 0)
  const sira = kurus
    .map((k, i) => ({ i, kalan: (k * 100) % toplam }))
    .sort((a, b) => b.kalan - a.kalan || a.i - b.i)
  for (const { i } of sira) {
    if (eksik <= 0) break
    taban[i] = (taban[i] ?? 0) + 1
    eksik -= 1
  }
  return taban
}

export function raporGorunumu(
  v: RaporGunu,
  rol: 'YONETICI' | 'PERSONEL',
  now: Date,
  araclar: RaporAraclari,
  /**
   * Whether the day a count made now lands on (`sayimGunu(now)`) already has
   * a live count — the caller reads it from that day's rapor_gunu. Only used
   * for the Yönetici's Bugün from 21:00 to 23:59; undefined = not known yet.
   */
  sayimGunuSayildi?: boolean,
  /** 127: Tahsilat onayı (Otopark ayarları); off → no "onay bekliyor" line. */
  onayAcik = true,
): RaporGorunumu {
  const yonetici = rol === 'YONETICI'

  const ham: { yontem: OdemeYontemi; kurus: number; adet: number }[] = [
    { yontem: 'NAKIT', ...v.nakit },
    { yontem: 'KREDI_KARTI', ...v.kart },
    { yontem: 'HAVALE', ...v.havale },
  ]
  // Stable sort: equal amounts keep the Nakit, Kart, Havale order.
  const sirali = ham.slice().sort((a, b) => b.kurus - a.kurus)
  const yz = yuzdeler(sirali.map((s) => s.kurus))
  const satirlar: RaporSatir[] = sirali.map((s, i) => ({ ...s, yuzde: yz[i] ?? 0 }))

  let karsilastirma: RaporGorunumu['karsilastirma'] = null
  // null: no comparison (124 sends Personel none older than their 7 days).
  if (v.onceki_toplam !== null && v.onceki_toplam > 0) {
    const fark = v.toplam - v.onceki_toplam
    const mutlak = Math.abs(fark)
    // Round half up in integers; a change that rounds to 0 % shows no arrow.
    const yuzde = Math.floor((mutlak * 200 + v.onceki_toplam) / (2 * v.onceki_toplam))
    karsilastirma = { yuzde, yon: yuzde === 0 ? 'ayni' : fark > 0 ? 'artti' : 'azaldi' }
  }

  const onaySatiri =
    yonetici && onayAcik && v.onay && v.onay.adet > 0 ? { tutar: v.onay.tutar, adet: v.onay.adet } : null

  const s = v.sayim
  let kasa: RaporGorunumu['kasa']
  if (!s) {
    // "Kasayı say" on the day a count made now lands on: the Istanbul
    // calendar date (Yönetici's close, any hour; Personel only from the set start to 23:59).
    // 21:00–23:59 that is Dün. The Yönetici also keeps it on Bugün then
    // (owner 06.12, board Aplus-2105), but only while Dün has no live count:
    // a second close would overwrite that count (review I4).
    const sg = araclar.sayimGunu(now)
    const bugunDunIcin =
      v.gun === araclar.raporGunu(now) && sg !== null && sg !== v.gun && sayimGunuSayildi === false
    const saydir = yonetici ? v.gun === araclar.takvimGunu(now) || bugunDunIcin : sg === v.gun
    kasa = { tur: 'SAYILMADI', saydir }
  } else {
    kasa = {
      tur: 'SAYILDI',
      sayilan: s.sayilan_kurus,
      fark: yonetici ? (s.fark_kurus ?? null) : null,
      beklenen: yonetici ? (s.beklenen_kurus ?? null) : null,
      onayBekliyor: s.durum === 'BEKLIYOR',
      duzeltme: s.duzeltme && s.duzeltme.durum === 'BEKLIYOR' ? { yeni: s.duzeltme.yeni_kurus } : null,
      kalem: true,
      kim: s.sayan_ad ?? '—',
      saat: araclar.formatSaat(s.sayim_at),
    }
  }

  return { satirlar, karsilastirma, onaySatiri, ayrintilar: yonetici, kasa, satirTiklanir: yonetici }
}
