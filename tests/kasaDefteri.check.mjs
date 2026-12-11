// Kasa ledger (owner 10.12): collections + kasa entries as ONE list, newest
// first; Finans shows its last 5, Kasa the whole of it.
//
//   node tests/kasaDefteri.check.mjs
import { defter, sonIslemler, gunGruplari, gunBasligi } from '../src/features/finans/kasaDefteri.ts'
import { adCoz, kaydedenSatiri, tahsilatKisileri } from '../src/lib/kimYapti.ts'
import { istanbulGun } from '../src/lib/dates.ts'

let gecen = 0
let kalan = 0
function esit(ad, gercek, beklenen) {
  if (JSON.stringify(gercek) === JSON.stringify(beklenen)) gecen += 1
  else {
    kalan += 1
    console.log(`FAIL ${ad}:\n  ${JSON.stringify(gercek)}\n≠ ${JSON.stringify(beklenen)}`)
  }
}

const araclar = { adCoz, kaydedenSatiri, tahsilatKisileri, istanbulGun }
const adlar = new Map([['u1', 'Ayşe'], ['y1', 'Yönetici']])

const kasa = (o) => ({
  id: o.id, tekrar_kural_id: o.kural ?? null, tur: o.tur ?? 'GIDER', tutar_kurus: o.tutar ?? 1000,
  kategori: o.kategori ?? null, aciklama: o.aciklama ?? 'Elektrik', yontem: 'NAKIT',
  tarih: o.tarih, created_by: 'y1', created_at: o.created_at,
})
const tah = (o) => ({
  id: o.id, tur: o.tur ?? 'BILET', bilet_id: 'b', abonman_id: null, tutar_kurus: o.tutar ?? 20000,
  yontem: o.yontem ?? 'NAKIT', vardiya_id: null, iptal_of: o.iptal_of ?? null, aciklama: o.aciklama ?? null,
  bilet: o.plaka ? { plaka: o.plaka } : null, created_by: 'u1',
  created_at: o.created_at, durum: 'ONAYLANDI', onay_notu: null, onaylayan: null, onay_at: null,
})

// Same Istanbul day (2026-12-10): 09:00 and 18:00 collections, a 12:00 kasa row.
const satirlar = defter(
  [kasa({ id: 'k1', tarih: '2026-12-10', created_at: '2026-12-10T09:00:00Z', kategori: 'Fatura' }),
   kasa({ id: 'k0', tarih: '2026-12-08', created_at: '2026-12-08T10:00:00Z', tur: 'GELIR', tutar: 5000 })],
  [tah({ id: 't1', created_at: '2026-12-10T06:00:00Z', plaka: '35ABC123', yontem: 'KREDI_KARTI' }),
   tah({ id: 't2', created_at: '2026-12-10T15:00:00Z', tur: 'ABONMAN', tutar: 90000, aciklama: '34AB1234' })],
  adlar,
  araclar,
)

esit('sıra: gün, sonra saat (yeni önce)', satirlar.map((s) => s.id), ['t2', 'k1', 't1', 'k0'])
esit('gider eksi, gelir artı', satirlar.map((s) => s.tutar), [90000, -1000, 20000, 5000])
// Owner 10.12 (A2): the plate is the title, the person the grey line, the
// method sits under the amount.
esit('abonman: plaka başlık', [satirlar[0].baslik, satirlar[0].tur, satirlar[0].ikinci], ['34AB1234', 'ABONMAN', 'Ayşe'])
esit('bilet: plaka başlık, yöntem', [satirlar[2].baslik, satirlar[2].tur, satirlar[2].yontem, satirlar[2].ikinci], ['35ABC123', 'BILET', 'KREDI_KARTI', 'Ayşe'])
esit('kasa: kategori alt satır, yöntem', [satirlar[1].baslik, satirlar[1].tur, satirlar[1].ikinci, satirlar[1].yontem], ['Elektrik', 'GIDER', 'Fatura', 'NAKIT'])
esit('gelir türü', satirlar[3].tur, 'GELIR')
const plakasiz = defter([], [tah({ id: 'p', created_at: '2026-12-10T06:00:00Z' })], adlar, araclar)[0]
esit('plakası yoksa eski başlık', plakasiz.baslik, 'Bilet tahsilatı')
const iade = defter([], [tah({ id: 'i', created_at: '2026-12-10T06:00:00Z', plaka: '06XY777', tutar: -20000, iptal_of: 't9' })], adlar, araclar)[0]
esit('iade alt satırı', [iade.baslik, iade.ikinci, iade.tutar], ['06XY777', 'İade', -20000])
const kira = defter([kasa({ id: 'kr', tarih: '2026-12-01', created_at: '2026-12-01T05:00:00Z', aciklama: 'Kira', kategori: 'Kira', kural: 'r1' })], [], adlar, araclar)[0]
esit('düzenli alt satırı', [kira.ikinci, kira.duzenli], ['Her ayın 1. günü', true])
esit('kasa kaydı silinebilir, tahsilat silinmez', satirlar.map((s) => s.kasaId), [null, 'k1', null, 'k0'])
esit('tahsilat günü İstanbul', satirlar[2].gun, '2026-12-10')
esit('kim: toplayan', satirlar[0].kisiler, [{ etiket: 'Ödeme toplayan', ad: 'Ayşe', zaman: null }])
esit('kim: kaydeden', satirlar[1].kisiler, [{ etiket: 'Kaydeden', ad: 'Yönetici', zaman: null }])

esit('son 5: dört satırın hepsi', sonIslemler(satirlar).length, 4)
const cok = defter([], Array.from({ length: 9 }, (_, i) => tah({ id: 'x' + i, created_at: `2026-12-0${i + 1}T10:00:00Z` })), adlar, araclar)
esit('son 5: en yeni beş', sonIslemler(cok).map((s) => s.id), ['x8', 'x7', 'x6', 'x5', 'x4'])
esit('son n', sonIslemler(cok, 2).map((s) => s.id), ['x8', 'x7'])
esit('boş', sonIslemler(defter([], [], adlar, araclar)), [])

// Day groups: one header per day, its net (a planned row is not money yet).
const gruplar = gunGruplari(satirlar)
esit('gün grupları', gruplar.map((g) => [g.gun, g.satirlar.length, g.net]), [['2026-12-10', 3, 109000], ['2026-12-08', 1, 5000]])
const planli = gunGruplari([{ ...satirlar[1], id: 'pl', planlanan: true }, satirlar[1]])
esit('planlanan net dışı', planli[0].net, -1000)
esit('başlık: bugün', gunBasligi('2026-12-10', '2026-12-10'), 'Bugün')
esit('başlık: dün', gunBasligi('2026-12-09', '2026-12-10'), 'Dün')
esit('başlık: ay başında dün', gunBasligi('2026-11-30', '2026-12-01'), 'Dün')
esit('başlık: yıl başında dün', gunBasligi('2025-12-31', '2026-01-01'), 'Dün')
esit('başlık: tarih', gunBasligi('2026-12-08', '2026-12-10'), '8 Aralık')
esit('başlık: gelecek', gunBasligi('2026-12-15', '2026-12-10'), '15 Aralık')
esit('başlık: başka yıl', gunBasligi('2025-03-02', '2026-12-10'), '2 Mart 2025')

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
