// Kasa ledger (owner 10.12): collections + kasa entries as ONE list, newest
// first; Finans shows its last 5, Kasa the whole of it.
//
//   node tests/kasaDefteri.check.mjs
import { defter, sonIslemler, gunGruplari, gunBasligi } from '../src/features/finans/kasaDefteri.ts'
import { adCoz, kaydedenSatiri, tahsilatKisileri } from '../src/lib/kimYapti.ts'
import { istanbulGun } from '../src/lib/dates.ts'
import { readFileSync } from 'node:fs'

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
  bilet: o.plaka ? { plaka: o.plaka, ...(o.foto ?? {}) } : null, created_by: 'u1',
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

// Owner 17.12 (design "A"): a ticket row's detail sheet shows its Giriş /
// Çıkış photos side by side with their times, and how long the car stayed.
const FOTO = { giris_foto: 'g/1.jpg', cikis_foto: 'c/1.jpg', giris_yakin: 'g/1y.jpg', cikis_yakin: null }
const SAAT = { giris_at: '2026-12-10T11:12:00Z', cikis_at: '2026-12-10T13:47:00Z' }
const fotolu = defter([], [tah({ id: 'f', created_at: '2026-12-10T06:00:00Z', plaka: '35FOT01', foto: { ...FOTO, ...SAAT } })], adlar, araclar)[0]
esit('bilet: foto yolları', fotolu.fotolar, FOTO)
esit('bilet: giriş / çıkış saati', fotolu.saatler, { giris: SAAT.giris_at, cikis: SAAT.cikis_at })
const fotosuz = defter([], [tah({ id: 'f0', created_at: '2026-12-10T06:00:00Z', plaka: '35FOT02', foto: { giris_foto: null, cikis_foto: null, ...SAAT } })], adlar, araclar)[0]
esit('bilet: iki foto da yoksa null', fotosuz.fotolar, null)
esit('bilet: foto yokken saatler durur', fotosuz.saatler, { giris: SAAT.giris_at, cikis: SAAT.cikis_at })
const tekFoto = defter([], [tah({ id: 'f1', created_at: '2026-12-10T06:00:00Z', plaka: '35FOT03', foto: { giris_foto: null, cikis_foto: 'c/3.jpg' } })], adlar, araclar)[0]
esit('bilet: tek foto', tekFoto.fotolar, { giris_foto: null, cikis_foto: 'c/3.jpg', giris_yakin: null, cikis_yakin: null })
esit('bilet: saat yoksa null', tekFoto.saatler, null)
esit('abonman ve kasa: foto ve saat yok', [satirlar[0].fotolar, satirlar[1].fotolar, satirlar[0].saatler, satirlar[1].saatler], [null, null, null, null])
esit('plakasız bilet: foto yok', [plakasiz.fotolar, plakasiz.saatler], [null, null])
const kaynak = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8')
esit('sorgu foto ve saatleri getirir', /bilet:biletler\(plaka, giris_at, cikis_at, giris_foto, cikis_foto, giris_yakin, cikis_yakin\)/.test(kaynak('src/features/finans/api.ts')), true)
esit('ayrıntı sayfası iki fotoğrafı gösterir', /<FotoCifti\b/.test(kaynak('src/features/finans/KasaSatirKarti.tsx')), true)

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
