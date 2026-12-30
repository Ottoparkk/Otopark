// Bilet › Hizmetler: terminal, ana uygulamanın simgelerini çizer (sahip 31.12).
import { readFileSync } from 'node:fs'

let gecen = 0
let kalan = 0
function esit(ad, bulunan, beklenen) {
  if (JSON.stringify(bulunan) === JSON.stringify(beklenen)) gecen++
  else {
    kalan++
    console.error(`KALDI ${ad}\n  beklenen: ${JSON.stringify(beklenen)}\n  bulunan:  ${JSON.stringify(bulunan)}`)
  }
}
const oku = (yol) => readFileSync(new URL('../' + yol, import.meta.url), 'utf8')
const ana = oku('src/components/ui/icons.tsx')
const terminal = oku('terminal/src/simgeler.tsx')
const bilet = oku('terminal/src/ekranlar/Bilet.tsx')

/** Bir simgenin çizim satırları (path / rect / circle). */
function cizim(kaynak, ad) {
  const bas = kaynak.indexOf(`export const ${ad} `)
  if (bas < 0) return null
  const son = kaynak.indexOf('\n)', bas)
  return kaynak.slice(bas, son).match(/<(path|rect|circle)[^>]*>/g)
}
for (const ad of ['Araba', 'Yikama', 'Kamyon', 'Takvim']) {
  esit(`${ad} aynı çizim`, cizim(terminal, `Simge${ad}`), cizim(ana, `Icon${ad}`))
  esit(`${ad} boş değil`, (cizim(ana, `Icon${ad}`) || []).length > 0, true)
}
for (const [ad, simge] of [
  ['Otopark', 'SimgeAraba'],
  ['Oto yıkama', 'SimgeYikama'],
  ['Büyük oto yıkama', 'SimgeYikama'],
  ['Büyük araç', 'SimgeKamyon'],
])
  esit(`${ad} satırı`, new RegExp(`<HizmetAnahtari\\s+ad="${ad}"\\s+simge=\\{<${simge} `).test(bilet), true)
esit('Anlaşmalı fiyat: ekle ve süre bloğu', (bilet.match(/<SimgeTakvim /g) || []).length, 2)

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
