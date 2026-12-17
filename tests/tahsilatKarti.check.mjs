// Kasayı say'ın üstündeki "Bugünkü tahsilat" kartı (sahip 16.12, tasarım A).
//
//   node tests/tahsilatKarti.check.mjs
//
// Gerçek dosyayı içe aktarır (tahsilatKarti.ts yalnızca saf kod içerir).
import { readFileSync } from 'node:fs'
import { tahsilatKarti } from '../src/features/rapor/tahsilatKarti.ts'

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
function var_(ad, kosul) {
  if (kosul) gecen += 1
  else {
    kalan += 1
    console.error(`FAIL ${ad}`)
  }
}

const v = (ek = {}) => ({
  gun: '2026-12-16',
  kapandi: false,
  toplam: 742900,
  nakit: { kurus: 436700, adet: 41 },
  kart: { kurus: 272200, adet: 20 },
  havale: { kurus: 34000, adet: 3 },
  ...ek,
})

// Personel: rapor_gunu'nun cevabında gider yok.
esit('personel kartı', tahsilatKarti(v()), {
  toplam: 742900,
  alt: "64 ödeme, dün 21:00'den beri",
  nakit: 436700,
  kart: 272200,
  havale: 34000,
  gider: null,
})

// Yönetici, gider varsa: Net = tahsilat − gider.
esit('yönetici gider', tahsilatKarti(v({ gider: { kurus: 25000, adet: 2 } })).gider, { kurus: 25000, net: 717900 })
// Gider 0 ise kart Personel'inki gibi (tasarım A: "gider yoksa").
esit('yönetici gider yok', tahsilatKarti(v({ gider: { kurus: 0, adet: 0 } })).gider, null)
// Gider tahsilattan büyük: Net eksi.
esit('net eksi', tahsilatKarti(v({ toplam: 10000, gider: { kurus: 25000, adet: 1 } })).gider, { kurus: 25000, net: -15000 })

// Alt satır: 21:00'de kapanmış gün (21:00–23:59 sayımı) ve boş gün.
esit('kapanmış gün', tahsilatKarti(v({ kapandi: true })).alt, '64 ödeme, dün 21:00 – bugün 21:00')
const bos = { kurus: 0, adet: 0 }
esit('ödeme yok', tahsilatKarti(v({ toplam: 0, nakit: bos, kart: bos, havale: bos })).alt, 'Henüz ödeme yok')
esit('kapanmış boş gün', tahsilatKarti(v({ toplam: 0, nakit: bos, kart: bos, havale: bos, kapandi: true })).alt, 'Ödeme yok')
esit('tek ödeme', tahsilatKarti(v({ nakit: { kurus: 5000, adet: 1 }, kart: bos, havale: bos, toplam: 5000 })).alt,
  "1 ödeme, dün 21:00'den beri")

// Kart Kasayı say penceresinde (owner 16.12): ana uygulama (iki rol) ve terminal.
const oku = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8')
var_('ana uygulama penceresi kartı gösterir', /<TahsilatKarti\b/.test(oku('src/features/rapor/KasaSayimPenceresi.tsx')))
var_('terminal sayımı kartı gösterir', /tahsilatKarti\(/.test(oku('terminal/src/ekranlar/KasaSayimi.tsx')))
// Chrome 56'da grid yok: terminal kartı flex ile dizilir.
const stil = oku('terminal/src/stil.css')
const blok = stil.slice(stil.indexOf('.tahsilat-kart'))
var_('terminal kart stili var', stil.indexOf('.tahsilat-kart') >= 0)
var_('terminal kartında grid yok', !/display:\s*grid/.test(blok.slice(0, blok.indexOf('/* -- son: tahsilat-kart'))))

console.log(`${gecen} passed, ${kalan} failed`)
if (kalan) process.exit(1)
