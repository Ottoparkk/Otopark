// Küçük fotoğraf aracın yakın planı, dokununca sahne (101, köprü 1.4.8 F6).
//
//   node tests/fotoYakin.check.mjs
//
// Gerçek dosyayı içe aktarır; lib/fotoYakin.ts hiçbir şey içe aktarmaz.
// Aynı kural ana uygulamada (BiletFoto, PlakaKontrol) ve terminalde (Foto).
import { buyukFoto, kucukFoto } from '../src/lib/fotoYakin.ts'

let gecen = 0
let kalan = 0

function esit(ad, gercek, beklenen) {
  const a = JSON.stringify(gercek)
  const b = JSON.stringify(beklenen)
  if (a === b) {
    gecen += 1
  } else {
    kalan += 1
    console.error(`✗ ${ad}\n    beklenen: ${b}\n    gelen:    ${a}`)
  }
}

// Küçük fotoğraf: yakın plan varsa o, yoksa sahne (eski olay, telefon fotoğrafı).
esit('küçük: yakın plan', kucukFoto('sahne', 'yakin'), 'yakin')
esit('küçük: yakın plan yok', kucukFoto('sahne', null), 'sahne')
esit('küçük: yakın plan undefined', kucukFoto('sahne', undefined), 'sahne')
esit('küçük: yakın plan boş', kucukFoto('sahne', ''), 'sahne')
esit('küçük: yalnızca yakın plan', kucukFoto(null, 'yakin'), 'yakin')
esit('küçük: hiçbiri', kucukFoto(null, null), null)
esit('küçük: ikisi de undefined', kucukFoto(undefined, undefined), null)

// Tam ekran: her zaman sahne (aracın nerede olduğu); sahne yoksa yakın plan.
esit('büyük: sahne', buyukFoto('sahne', 'yakin'), 'sahne')
esit('büyük: yakın plan yok', buyukFoto('sahne', null), 'sahne')
esit('büyük: sahne yok', buyukFoto(null, 'yakin'), 'yakin')
esit('büyük: sahne boş', buyukFoto('', 'yakin'), 'yakin')
esit('büyük: hiçbiri', buyukFoto(undefined, null), null)

console.log(`${gecen} geçti, ${kalan} kaldı`)
process.exit(kalan === 0 ? 0 : 1)
