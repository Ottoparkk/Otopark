// Rapor günü 21:00 -> 21:00 (İstanbul, sabit UTC+3).
//
//   node tests/raporGunu.check.mjs
//
// Gerçek dosyayı içe aktarır. Cihaz saat dilimi sonucu değiştirmemeli:
// aynı denetimler process.env.TZ = America/New_York ile de çalışır
// (Windows'ta ortam değişkeni TZ başlangıçta okunmaz; çalışırken atanır).
import {
  raporGunu,
  gunAraligi,
  sayimGunu,
  giseKartiGorunur,
  personelEnEskiGun,
  gunIlerlemesi,
  takvimGunu,
  kapanisRaporu,
  sayimSaati,
  sayimKimMetni,
  vardiyaRaporGunu,
} from '../src/features/rapor/gun.ts'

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

function denetle(zon) {
  const oncekiKalan = kalan

  esit('gün 20:59:59', raporGunu(d('2026-12-05T20:59:59+03:00')), '2026-12-05')
  esit('gün 21:00:00', raporGunu(d('2026-12-05T21:00:00+03:00')), '2026-12-06')
  esit('gün 00:30', raporGunu(d('2026-12-06T00:30:00+03:00')), '2026-12-06')
  esit('gün ay sonu', raporGunu(d('2026-12-31T22:00:00+03:00')), '2027-01-01')

  esit('aralık', gunAraligi('2026-12-06'), {
    bas: '2026-12-05T21:00:00+03:00',
    bit: '2026-12-06T21:00:00+03:00',
  })
  esit('aralık ay başı', gunAraligi('2027-01-01'), {
    bas: '2026-12-31T21:00:00+03:00',
    bit: '2027-01-01T21:00:00+03:00',
  })

  esit('sayım 20:29', sayimGunu(d('2026-12-05T20:29:00+03:00')), null)
  esit('sayım 20:30', sayimGunu(d('2026-12-05T20:30:00+03:00')), '2026-12-05')
  esit('sayım 23:59', sayimGunu(d('2026-12-05T23:59:00+03:00')), '2026-12-05')
  esit('sayım 00:00', sayimGunu(d('2026-12-06T00:00:00+03:00')), null)

  // 135 (owner 27.12): the start is a setting; without one, 20:30.
  esit('ayar 19:00, 18:59', sayimGunu(d('2026-12-05T18:59:00+03:00'), '19:00:00'), null)
  esit('ayar 19:00, 19:00', sayimGunu(d('2026-12-05T19:00:00+03:00'), '19:00:00'), '2026-12-05')
  esit('ayar 21:00, 20:59', sayimGunu(d('2026-12-05T20:59:00+03:00'), '21:00'), null)
  esit('ayar yok = 20:30', [sayimGunu(d('2026-12-05T20:29:00+03:00'), null), sayimGunu(d('2026-12-05T20:30:00+03:00'), undefined)], [null, '2026-12-05'])
  esit('ayar bozuk = 20:30', sayimGunu(d('2026-12-05T20:29:00+03:00'), 'x'), null)
  esit('ayar 19:00, gece yarısı kapalı', sayimGunu(d('2026-12-06T00:00:00+03:00'), '19:00'), null)
  esit('kart ayardan 15 dk sonra', [giseKartiGorunur(d('2026-12-05T19:14:00+03:00'), false, '19:00:00'), giseKartiGorunur(d('2026-12-05T19:15:00+03:00'), false, '19:00:00')], [false, true])
  esit('kart ayar 21:00', [giseKartiGorunur(d('2026-12-05T21:14:00+03:00'), false, '21:00'), giseKartiGorunur(d('2026-12-05T21:15:00+03:00'), false, '21:00')], [false, true])
  // The row's name says when the till was really counted, if before 21:00.
  esit('başlık saati', [sayimSaati('19:42'), sayimSaati('20:59'), sayimSaati('21:00'), sayimSaati('23:10'), sayimSaati()], ['19:42', '20:59', '21:00', '21:00', '21:00'])
  esit('saat iki kez yazılmaz', [sayimKimMetni('Ali', '19:42'), sayimKimMetni('Ali', '21:10')], ['Ali saydı', 'Ali saydı, 21:10'])
  esit('kart 20:44', giseKartiGorunur(d('2026-12-05T20:44:00+03:00'), false), false)
  esit('kart 20:45', giseKartiGorunur(d('2026-12-05T20:45:00+03:00'), false), true)
  esit('kart 20:45 sayım var', giseKartiGorunur(d('2026-12-05T20:45:00+03:00'), true), false)
  esit('kart 23:59', giseKartiGorunur(d('2026-12-05T23:59:00+03:00'), false), true)
  esit('kart 00:00', giseKartiGorunur(d('2026-12-06T00:00:00+03:00'), false), false)

  // Takvim günü: bir sayımın düşeceği gün (21:00'de dönmez, gece yarısı döner).
  esit('takvim 20:59', takvimGunu(d('2026-12-05T20:59:00+03:00')), '2026-12-05')
  esit('takvim 21:30', takvimGunu(d('2026-12-05T21:30:00+03:00')), '2026-12-05')
  esit('takvim 23:59', takvimGunu(d('2026-12-05T23:59:00+03:00')), '2026-12-05')
  esit('takvim 00:30', takvimGunu(d('2026-12-06T00:30:00+03:00')), '2026-12-06')

  // Yönetici'nin kapanışından sonra Rapor: 21:00–23:59 arası sayılan gün (Dün),
  // başka saatte Bugün (parametresiz).
  esit('kapanış 15:00', kapanisRaporu(d('2026-12-05T15:00:00+03:00')), '/vardiya')
  esit('kapanış 20:45', kapanisRaporu(d('2026-12-05T20:45:00+03:00')), '/vardiya')
  esit('kapanış 21:05', kapanisRaporu(d('2026-12-05T21:05:00+03:00')), '/vardiya?gun=2026-12-05')
  esit('kapanış 23:59', kapanisRaporu(d('2026-12-05T23:59:00+03:00')), '/vardiya?gun=2026-12-05')
  esit('kapanış 00:10', kapanisRaporu(d('2026-12-06T00:10:00+03:00')), '/vardiya')

  // Vardiya raporundan geri: kapanışın 21:00 günü; tam 21:00'de kapanan
  // biten güne aittir; açık vardiya bugüne.
  const simdi = d('2026-12-06T10:00:00+03:00')
  esit('vardiya 20:10 kapandı', vardiyaRaporGunu('2026-12-05T17:10:00Z', simdi), '2026-12-05')
  esit('vardiya 21:05 kapandı', vardiyaRaporGunu('2026-12-05T18:05:00Z', simdi), '2026-12-06')
  esit('vardiya tam 21:00', vardiyaRaporGunu('2026-12-05T18:00:00Z', simdi), '2026-12-05')
  esit('vardiya açık', vardiyaRaporGunu(null, simdi), '2026-12-06')
  esit('vardiya açık 21:30', vardiyaRaporGunu(null, d('2026-12-06T21:30:00+03:00')), '2026-12-07')

  esit('personel en eski', personelEnEskiGun(d('2026-12-05T14:48:00+03:00')), '2026-11-29')

  const ilerleme = gunIlerlemesi(d('2026-12-05T14:48:00+03:00'))
  esit('ilerleme 14:48', Math.abs(ilerleme - 0.742) <= 0.001, true)
  esit('ilerleme 21:00', gunIlerlemesi(d('2026-12-05T21:00:00+03:00')), 0)
  console.log(`${zon}: saat dilimi ${new Date('2026-12-05T20:00:00Z').getHours() - 20} sa fark, ${kalan - oncekiKalan} hata`)
}

denetle('cihaz')
process.env.TZ = 'America/New_York'
// Dilim gerçekten değişti mi? 20:00Z New York'ta 15:00 olmalı.
esit('TZ etkin', new Date('2026-12-05T20:00:00Z').getHours(), 15)
denetle('New_York')

console.log(`${gecen} geçti, ${kalan} kaldı`)
process.exit(kalan === 0 ? 0 : 1)
