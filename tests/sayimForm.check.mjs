// Kasa sayımı ve düzeltme formu: tutar ve sebep doğrulaması.
//
//   node tests/sayimForm.check.mjs
//
// Gerçek dosyayı içe aktarır; para ayrıştırıcısı dışarıdan verilir.
import { sayimGirdisi, duzeltmeGirdisi } from '../src/features/rapor/sayimForm.ts'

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

// parseTLToKurus ile aynı davranış (src/lib/money.ts).
const parse = (m) => {
  const c = m.replace(/[₺\s]/g, '')
  const x = /^(\d{1,9})(?:[.,](\d{1,2}))?$/.exec(c)
  if (!x) return null
  return Number(x[1]) * 100 + (x[2] ? Number(x[2].padEnd(2, '0')) : 0)
}

esit('boş tutar', sayimGirdisi('', parse), { hata: 'Sayılan nakdi girin.' })
esit('bozuk tutar', sayimGirdisi('abc', parse), { hata: 'Geçerli bir tutar girin.' })
esit('tutar', sayimGirdisi('7350', parse), { kurus: 735000 })
esit('virgüllü', sayimGirdisi('7350,5', parse), { kurus: 735050 })
esit('sıfır olur', sayimGirdisi('0', parse), { kurus: 0 })

esit('düzeltme boş tutar', duzeltmeGirdisi('', 'x', 100, parse), { hata: 'Doğru tutarı girin.' })
esit('düzeltme bozuk', duzeltmeGirdisi('x', 'x', 100, parse), { hata: 'Geçerli bir tutar girin.' })
esit('düzeltme sebepsiz', duzeltmeGirdisi('74', '   ', 100, parse), { hata: 'Sebebi yazın.' })
esit('düzeltme aynı tutar', duzeltmeGirdisi('1', 'x', 100, parse), { hata: 'Tutar kaydedilenle aynı.' })
esit('düzeltme', duzeltmeGirdisi('74', '  50 ₺ kalmış ', 100, parse), { kurus: 7400, sebep: '50 ₺ kalmış' })

console.log(`${gecen} geçti, ${kalan} kaldı`)
process.exit(kalan === 0 ? 0 : 1)
