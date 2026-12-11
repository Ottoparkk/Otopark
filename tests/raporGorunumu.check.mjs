// Rapor ekranında rolün göreceği şey (istemci seçicisi).
//
//   node tests/raporGorunumu.check.mjs
//
// Gerçek dosyaları içe aktarır; gun.ts ve dates.ts yalnızca saf kod içerir.
import { raporGorunumu } from '../src/features/rapor/gorunum.ts'
import { raporGunu, sayimGunu, takvimGunu } from '../src/features/rapor/gun.ts'
import { formatSaat } from '../src/lib/dates.ts'

const araclar = { raporGunu, sayimGunu, takvimGunu, formatSaat }

let gecen = 0
let kalan = 0
function esit(ad, gercek, beklenen) {
  const a = JSON.stringify(gercek)
  const b = JSON.stringify(beklenen)
  if (a === b) gecen += 1
  else {
    kalan += 1
    console.error(`FAIL ${ad}\n  beklenen: ${b}\n  gelen:    ${a}`)
  }
}

const d = (s) => new Date(s)
const Y = 'YONETICI'
const P = 'PERSONEL'

function json(ek = {}) {
  return {
    gun: '2026-12-05',
    bas: '2026-12-04T21:00:00+03:00',
    bit: '2026-12-05T21:00:00+03:00',
    kapandi: false,
    toplam: 12450,
    nakit: { kurus: 7000, adet: 3 },
    kart: { kurus: 4000, adet: 2 },
    havale: { kurus: 1450, adet: 1 },
    onceki_toplam: 11520,
    onay: { adet: 2, tutar: 3000 },
    sayim: null,
    ...ek,
  }
}
const sayimJson = (ek = {}) => ({
  id: 's1',
  sayilan_kurus: 7000,
  durum: 'ONAYLANDI',
  sayan_ad: 'Ayşe',
  sayim_at: '2026-12-05T21:10:00+03:00',
  beklenen_kurus: 7100,
  fark_kurus: -100,
  duzeltme: null,
  ...ek,
})
const gor = (v, rol, now = '2026-12-05T15:00:00+03:00') => raporGorunumu(v, rol, d(now), araclar)

// Satırlar: kuruşa göre sıralı, yüzdeler 100'e tamamlanır.
let g = gor(json(), Y)
esit('sıra', g.satirlar.map((s) => s.yontem), ['NAKIT', 'KREDI_KARTI', 'HAVALE'])
esit('satır kurus/adet', g.satirlar.map((s) => [s.kurus, s.adet]), [[7000, 3], [4000, 2], [1450, 1]])
esit('yüzde toplamı 100', g.satirlar.reduce((t, s) => t + s.yuzde, 0), 100)
esit('yüzdeler', g.satirlar.map((s) => s.yuzde), [56, 32, 12])

g = gor(json({ nakit: { kurus: 1, adet: 1 }, kart: { kurus: 5, adet: 1 }, havale: { kurus: 0, adet: 0 }, toplam: 6 }), Y)
esit('sıra kart önde', g.satirlar.map((s) => s.yontem), ['KREDI_KARTI', 'NAKIT', 'HAVALE'])
esit('yüzde 100e tamamlanır', g.satirlar.reduce((t, s) => t + s.yuzde, 0), 100)

g = gor(json({ nakit: { kurus: 1, adet: 1 }, kart: { kurus: 1, adet: 1 }, havale: { kurus: 1, adet: 1 }, toplam: 3 }), Y)
esit('üçe bölünür', g.satirlar.map((s) => s.yuzde), [34, 33, 33])

// Sıfır ödeme günü: bölme yok.
g = gor(json({ toplam: 0, nakit: { kurus: 0, adet: 0 }, kart: { kurus: 0, adet: 0 }, havale: { kurus: 0, adet: 0 }, onceki_toplam: 0, onay: { adet: 0, tutar: 0 } }), Y)
esit('sıfır gün yüzdeler', g.satirlar.map((s) => s.yuzde), [0, 0, 0])
esit('sıfır gün karşılaştırma', g.karsilastirma, null)
esit('sıfır gün onay', g.onaySatiri, null)

// Karşılaştırma.
esit('arttı', gor(json(), Y).karsilastirma, { yuzde: 8, yon: 'artti' })
esit('azaldı', gor(json({ toplam: 10000, onceki_toplam: 12500 }), Y).karsilastirma, { yuzde: 20, yon: 'azaldi' })
esit('aynı', gor(json({ toplam: 500, onceki_toplam: 500 }), Y).karsilastirma, { yuzde: 0, yon: 'ayni' })
esit('önceki 0', gor(json({ onceki_toplam: 0 }), Y).karsilastirma, null)
// 124: Personel'e bugün−6'dan eski bir günü gösterecek karşılaştırma null gelir.
esit('önceki null', gor(json({ onay: undefined, onceki_toplam: null }), P).karsilastirma, null)
// Personel's Bugün keeps its line (server sends a number only for Bugün).
esit('personel bugün karşılaştırma', gor(json({ onay: undefined }), P).karsilastirma, { yuzde: 8, yon: 'artti' })

// Roller.
g = gor(json(), Y)
esit('yönetici onay', g.onaySatiri, { tutar: 3000, adet: 2 })
esit('yönetici ayrıntı', [g.ayrintilar, g.satirTiklanir], [true, true])
g = gor(json({ onay: undefined }), P)
esit('personel onay yok', g.onaySatiri, null)
esit('personel ayrıntı', [g.ayrintilar, g.satirTiklanir], [false, false])
esit('onay adet 0', gor(json({ onay: { adet: 0, tutar: 0 } }), Y).onaySatiri, null)
// 127: Tahsilat onayı off → no onay line, even if the server still sends a count.
esit('127 onay kapalı', raporGorunumu(json(), Y, d('2026-12-05T15:00:00+03:00'), araclar, undefined, false).onaySatiri, null)
esit('127 onay açık', raporGorunumu(json(), Y, d('2026-12-05T15:00:00+03:00'), araclar, undefined, true).onaySatiri, { tutar: 3000, adet: 2 })

// Kasa: saydir.
esit('yönetici bugün sayım yok', gor(json(), Y).kasa, { tur: 'SAYILMADI', saydir: true })
esit('yönetici başka gün', gor(json({ gun: '2026-12-04' }), Y).kasa, { tur: 'SAYILMADI', saydir: false })
esit('personel 15:00', gor(json(), P).kasa, { tur: 'SAYILMADI', saydir: false })
esit('personel 21:30 aynı gün', gor(json(), P, '2026-12-05T21:30:00+03:00').kasa, { tur: 'SAYILMADI', saydir: true })
esit('personel 21:30 başka gün', gor(json({ gun: '2026-12-04' }), P, '2026-12-05T21:30:00+03:00').kasa, { tur: 'SAYILMADI', saydir: false })
// 21:00–23:59: Bugün artık D+1, ama şimdi yapılan sayım D'nin (takvim günü).
// Dün (D) her zaman düğmeli. Bugün (D+1) de düğmeli (owner 06.12, pano
// Aplus-2105) — ama yalnızca D'nin canlı sayımı yoksa; varsa ikinci kapanış
// D'nin sayımını ezerdi (I4). Bilinmiyorsa (D yükleniyor) düğme yok.
const gorD = (v, rol, now, dSayildi) => raporGorunumu(v, rol, d(now), araclar, dSayildi)
esit('yönetici 21:30 Bugün (D+1), D bilinmiyor', gor(json({ gun: '2026-12-06' }), Y, '2026-12-05T21:30:00+03:00').kasa, { tur: 'SAYILMADI', saydir: false })
esit('yönetici 21:30 Bugün (D+1), D sayılmadı', gorD(json({ gun: '2026-12-06' }), Y, '2026-12-05T21:30:00+03:00', false).kasa, { tur: 'SAYILMADI', saydir: true })
esit('yönetici 21:00 Bugün (D+1), D sayılmadı', gorD(json({ gun: '2026-12-06' }), Y, '2026-12-05T21:00:00+03:00', false).kasa, { tur: 'SAYILMADI', saydir: true })
esit('yönetici 23:59 Bugün (D+1), D sayılmadı', gorD(json({ gun: '2026-12-06' }), Y, '2026-12-05T23:59:00+03:00', false).kasa, { tur: 'SAYILMADI', saydir: true })
esit('yönetici 21:30 Bugün (D+1), D sayıldı', gorD(json({ gun: '2026-12-06' }), Y, '2026-12-05T21:30:00+03:00', true).kasa, { tur: 'SAYILMADI', saydir: false })
esit('yönetici 21:30 Dün (D), bayrak yok sayılır', gorD(json({ gun: '2026-12-05' }), Y, '2026-12-05T21:30:00+03:00', true).kasa, { tur: 'SAYILMADI', saydir: true })
esit('yönetici 21:30 önceki gün, D sayılmadı', gorD(json({ gun: '2026-12-04' }), Y, '2026-12-05T21:30:00+03:00', false).kasa, { tur: 'SAYILMADI', saydir: false })
esit('yönetici 20:45 Bugün, D sayıldı bayrağı etkisiz', gorD(json(), Y, '2026-12-05T20:45:00+03:00', true).kasa, { tur: 'SAYILMADI', saydir: true })
esit('personel 21:30 Bugün (D+1), D sayılmadı', gorD(json({ gun: '2026-12-06' }), P, '2026-12-05T21:30:00+03:00', false).kasa, { tur: 'SAYILMADI', saydir: false })
esit('yönetici 21:30 Dün (D)', gor(json({ gun: '2026-12-05' }), Y, '2026-12-05T21:30:00+03:00').kasa, { tur: 'SAYILMADI', saydir: true })
esit('yönetici 23:59 Dün (D)', gor(json({ gun: '2026-12-05' }), Y, '2026-12-05T23:59:00+03:00').kasa, { tur: 'SAYILMADI', saydir: true })
esit('yönetici 00:30 Bugün', gor(json({ gun: '2026-12-06' }), Y, '2026-12-06T00:30:00+03:00').kasa, { tur: 'SAYILMADI', saydir: true })
esit('yönetici 00:30 Dün', gor(json({ gun: '2026-12-05' }), Y, '2026-12-06T00:30:00+03:00').kasa, { tur: 'SAYILMADI', saydir: false })
esit('yönetici 20:45 Bugün', gor(json(), Y, '2026-12-05T20:45:00+03:00').kasa, { tur: 'SAYILMADI', saydir: true })
esit('personel 21:30 Bugün (D+1)', gor(json({ gun: '2026-12-06' }), P, '2026-12-05T21:30:00+03:00').kasa, { tur: 'SAYILMADI', saydir: false })

// Kasa: sayıldı.
g = gor(json({ sayim: sayimJson() }), Y)
esit('sayıldı yönetici', g.kasa, {
  tur: 'SAYILDI', sayilan: 7000, fark: -100, beklenen: 7100,
  onayBekliyor: false, duzeltme: null, kalem: true, kim: 'Ayşe', saat: '21:10',
})
g = gor(json({ sayim: sayimJson({ beklenen_kurus: undefined, fark_kurus: undefined }) }), P)
esit('sayıldı personel', [g.kasa.fark, g.kasa.beklenen, g.kasa.sayilan, g.kasa.kalem], [null, null, 7000, true])
g = gor(json({ sayim: sayimJson({ durum: 'BEKLIYOR' }) }), P)
esit('onay bekliyor', g.kasa.onayBekliyor, true)
g = gor(json({ sayim: sayimJson({ duzeltme: { id: 'd1', yeni_kurus: 7500, durum: 'BEKLIYOR' } }) }), Y)
esit('düzeltme bekliyor', [g.kasa.sayilan, g.kasa.duzeltme], [7000, { yeni: 7500 }])
g = gor(json({ sayim: sayimJson({ duzeltme: { id: 'd1', yeni_kurus: 7500, durum: 'ONAYLANDI' } }) }), Y)
esit('düzeltme onaylı', g.kasa.duzeltme, null)
esit('sayıldıysa saydir yok', 'saydir' in g.kasa, false)

// Negatif net (iade satırları): yüzdeler 0'a kırpılır, 100'e tamamlanır.
const negatif = gor(json({ toplam: 500, nakit: { kurus: 1000, adet: 2 }, kart: { kurus: -500, adet: 1 }, havale: { kurus: 0, adet: 0 } }), Y)
esit('negatif yüzdeler', negatif.satirlar.map((s) => s.yuzde), [100, 0, 0])
esit('negatif satır gerçek kurus', negatif.satirlar.map((s) => s.kurus), [1000, 0, -500])
esit('hepsi negatif', gor(json({ toplam: -500, nakit: { kurus: -300, adet: 1 }, kart: { kurus: -200, adet: 1 }, havale: { kurus: 0, adet: 0 } }), Y).satirlar.map((s) => s.yuzde), [0, 0, 0])
// %0,1 artış: ok yok.
esit('0.1 artış', gor(json({ toplam: 11531, onceki_toplam: 11520 }), Y).karsilastirma, { yuzde: 0, yon: 'ayni' })
// Sayan silinmiş profil.
esit('sayan yok', gor(json({ sayim: sayimJson({ sayan_ad: null }) }), Y).kasa.kim, '—')

console.log(`${gecen} geçti, ${kalan} kaldı`)
process.exit(kalan === 0 ? 0 : 1)
