// P2 terminal search (owner 29.11 "searching is a little bit slow"): İçeride is
// filtered on the device from the open-ticket list it already holds, by the
// same rule as `acik_bilet_ara` (082) — no 300 ms wait, no round trip.
//
//   node tests/terminalArama.check.mjs
import { icerideAra } from '../terminal/src/giseIslem.ts'
import { normalizePlaka } from '../src/lib/plaka.ts'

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

// Already in the server's no-search order: newest entry first.
const liste = [
  { id: 'a', plaka: '06AB1234', giris_at: '2026-11-29T09:00:00Z' },
  { id: 'b', plaka: '1234AB06', giris_at: '2026-11-29T08:00:00Z' },
  { id: 'c', plaka: '34ZZ12345', giris_at: '2026-11-29T07:00:00Z' },
  { id: 'd', plaka: '1234', giris_at: '2026-11-29T06:00:00Z' },
  { id: 'e', plaka: '35KL777', giris_at: '2026-11-29T05:00:00Z' },
]
const ara = (q, l = liste) => icerideAra(l, q, normalizePlaka).map((b) => b.id)

esit('boş arama: hepsi, sıra aynı', ara(''), ['a', 'b', 'c', 'd', 'e'])
esit('yalnız boşluk/işaret: hepsi', ara(' - '), ['a', 'b', 'c', 'd', 'e'])
// Exact first, then plates starting with it, then the rest newest first.
esit('tam eşleşme, sonra başlayan, sonra içeren', ara('1234'), ['d', 'b', 'a', 'c'])
esit('küçük harf ve boşluk normalleşir', ara('35 kl'), ['e'])
esit('harf + rakam karışık', ara('kl7'), ['e'])
esit('eşleşme yok', ara('999'), [])
// The server caps a typed search at 50 rows.
const cok = Array.from({ length: 70 }, (_, i) => ({ id: 'k' + i, plaka: '34T' + (1000 + i), giris_at: '2026-11-29T00:00:00Z' }))
esit('yazılı arama en çok 50', ara('34T', cok).length, 50)
esit('aramasız sınır yok', ara('', cok).length, 70)
esit(
  'listeyi değiştirmez',
  liste.map((b) => b.id),
  ['a', 'b', 'c', 'd', 'e'],
)

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
