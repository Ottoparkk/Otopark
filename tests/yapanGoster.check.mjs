// Owner 10.12: "Otomatik" is not needed. A card / row names who did it only
// when it was a person or the camera; with neither it shows nothing.
//
//   node tests/yapanGoster.check.mjs
import { yapanGoster, olusturanAdi } from '../src/lib/olusturan.ts'

let gecen = 0
let kalan = 0
function esit(ad, gercek, beklenen) {
  if (JSON.stringify(gercek) === JSON.stringify(beklenen)) gecen += 1
  else {
    kalan += 1
    console.log(`FAIL ${ad}: ${JSON.stringify(gercek)} ≠ ${JSON.stringify(beklenen)}`)
  }
}

esit('kişi', yapanGoster('u1', 'MOBIL'), true)
esit('kamera', yapanGoster(null, 'KAMERA'), true)
esit('kimse yok (Otomatik)', yapanGoster(null, 'MOBIL'), false)
esit('kimse yok, kaynak yok', yapanGoster(null, null), false)
// Same rule as olusturanAdi's `!id`: an unset or empty id is nobody too.
esit('id yok (undefined)', yapanGoster(undefined, 'MOBIL'), false)
esit('id boş', yapanGoster('', 'MOBIL'), false)
esit('silinmiş kişi hâlâ yazılır', olusturanAdi('u9', 'MOBIL', new Map()), 'Bilinmiyor')

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
