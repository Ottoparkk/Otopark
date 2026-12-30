// Tahsilat'ta "Giriş fişi yazdır", ücret kartının koparılan ucu (sahip 31.12):
// son basım saati düğmenin içinde. İki uygulama da aynı kuralı kullanır.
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

const { sonBasim } = await import('../src/features/fis/sonBasim.ts')
const saat = (iso) => iso.slice(11, 16)
const b = [
  { tur: 'GIRIS', created_at: '2026-11-29T09:00:00Z' },
  { tur: 'CIKIS', created_at: '2026-11-29T13:00:00Z' },
  { tur: 'CIKIS', created_at: '2026-11-29T14:05:00Z' },
]
esit('çıkış: son saat ve sayı', sonBasim(b, 'CIKIS', saat), '14:05 · 2 kez')
esit('giriş yalnız kendi türü', sonBasim(b, 'GIRIS', saat), '09:00 · 1 kez')
esit('basılmamış', sonBasim([], 'GIRIS', saat), null)
esit('öbür tür sayılmaz', sonBasim(b.slice(1), 'GIRIS', saat), null)

const terminal = oku('terminal/src/ekranlar/Bilet.tsx')
const ana = oku('src/features/gise/Cikis.tsx')
const detay = oku('src/features/gise/BiletDetay.tsx')
esit('terminal koparılan uç', /class="fis-koparma"/.test(terminal), true)
esit('ana uygulama koparılan uç', /<FisKoparma/.test(ana), true)
for (const [ad, k] of [['terminal', terminal], ['Tahsilat', ana], ['Bilet detay', detay]])
  esit(`${ad} ortak kuralı kullanır`, /sonBasim\(/.test(k), true)
// 122: Tahsilat al sonrası giriş fişi basılmaz (fiyatı bozardı).
esit('terminal: on_tahsil biletinde yok', /const girisFisi = !panelAcik && !kart && !b\.on_tahsil/.test(terminal), true)
esit('ana: on_tahsil biletinde yok', /const girisFisi = yazici && !kapandi && !kart && !tam\?\.on_tahsil/.test(ana), true)

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
