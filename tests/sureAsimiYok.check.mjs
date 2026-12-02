// Süre aşımı kalktı (110, sahip 02.12) — hiçbir ekran karar sormaz.
//
//   node tests/sureAsimiYok.check.mjs
//
// 082 normal bileti ilk kademede tutup bir kişinin kararını bekliyordu
// ("Tam ücret" / "İlk kademe", "Önce süre aşımı için karar verin"). 110'dan
// sonra ücret her zaman tarifenin tam fiyatı; sunucu bilet_asim_karar ve
// bilet_asim_onizle'yi kimseye açmaz. Bu denetim ana uygulamanın ve
// terminalin kaynağında o yolların kalmadığını doğrular.
//
// Geçmiş için kalanlar bilerek dışarıda: SURE_ASIMI bildirim etiketi
// (src/lib/types.ts, eski bildirimler) ve vardiya raporundaki
// "Süre aşımı kararı" etiketi (src/features/finans/vardiyaEtiket.ts, eski
// audit satırları).
import { readFileSync, readdirSync, statSync } from 'node:fs'
import { join } from 'node:path'

let gecen = 0
let kalan = 0
function esit(ad, gercek, beklenen) {
  const a = JSON.stringify(gercek)
  const b = JSON.stringify(beklenen)
  if (a === b) {
    gecen++
  } else {
    kalan++
    console.log(`FAIL ${ad}\n  beklenen: ${b}\n  gelen:    ${a}`)
  }
}

const kok = new URL('..', import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')
function dosyalar(dizin) {
  const out = []
  for (const ad of readdirSync(dizin)) {
    const yol = join(dizin, ad)
    if (statSync(yol).isDirectory()) out.push(...dosyalar(yol))
    else if (/\.(ts|tsx)$/.test(ad)) out.push(yol)
  }
  return out
}

const HARIC = [/src[\\/]lib[\\/]types\.ts$/, /src[\\/]features[\\/]finans[\\/]vardiyaEtiket\.ts$/, /src[\\/]features[\\/]gise[\\/]asim\.ts$/]
const YASAK = [
  'bilet_asim_onizle',
  'bilet_asim_karar',
  "features/gise/asim'",
  "from './asim'",
  'AsimBlogu',
  'useAsim',
  'asimOnizle',
  'asimKarar',
  'asimEngeli',
  'sadeceAsimNotu',
  'Süre aşımı',
  'süre aşımı için karar',
]

const bulunan = []
for (const d of ['src', 'terminal/src']) {
  for (const f of dosyalar(join(kok, d))) {
    if (HARIC.some((r) => r.test(f))) continue
    const k = readFileSync(f, 'utf8')
    for (const y of YASAK) if (k.includes(y)) bulunan.push(f.slice(kok.length) + ': ' + y)
  }
}
esit('süre aşımı kaynakta kalmadı', bulunan, [])

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
