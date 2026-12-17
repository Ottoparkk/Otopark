// P2 terminal scroll memory (owner 03.12): back from a ticket to Gişe lands
// where the list was, as the main app does (src/app/useKaydirmaHafizasi.ts).
//
//   node tests/terminalKaydirma.check.mjs
import { kaydirmaGecisi, BOS_YIGIN } from '../terminal/src/kaydirma.ts'

let gecen = 0
const esit = (ad, a, b) => {
  const x = JSON.stringify(a), y = JSON.stringify(b)
  if (x !== y) { console.error('HATA ' + ad + '\n  beklenen ' + y + '\n  gelen    ' + x); process.exit(1) }
  gecen++
}

// Gişe (scrolled to 4200) → ticket → Gişe: back where it was.
let r = kaydirmaGecisi(BOS_YIGIN, '#/gise', 4200, '#/bilet/x')
esit('yeni ekran üstten', r.hedef, 0)
r = kaydirmaGecisi(r.yigin, '#/bilet/x', 900, '#/gise')
esit('Gişe yerine döner', r.hedef, 4200)
esit('dönünce yığın boşalır', r.yigin, [])

// The hardware back button sends the same hashchange: same answer.
r = kaydirmaGecisi(kaydirmaGecisi(BOS_YIGIN, '#/abonman', 1300, '#/abonman/a1').yigin, '#/abonman/a1', 0, '#/abonman')
esit('Abonman listesine geri', r.hedef, 1300)

// Two levels: Gişe → ticket → fiş → back → back.
r = kaydirmaGecisi(BOS_YIGIN, '#/gise', 3000, '#/bilet/x')
r = kaydirmaGecisi(r.yigin, '#/bilet/x', 500, '#/fis/x')
esit('fiş üstten', r.hedef, 0)
r = kaydirmaGecisi(r.yigin, '#/fis/x', 0, '#/bilet/x')
esit('bilete geri', r.hedef, 500)
r = kaydirmaGecisi(r.yigin, '#/bilet/x', 500, '#/gise')
esit('Gişe’ye geri', r.hedef, 3000)

// Onward to somewhere else (Tahsil Et → çıkış fişi → Gişe'ye dön): a new
// visit, from the top.
r = kaydirmaGecisi(BOS_YIGIN, '#/gise', 3000, '#/bilet/x')
r = kaydirmaGecisi(r.yigin, '#/bilet/x', 400, '#/cfis/x')
r = kaydirmaGecisi(r.yigin, '#/cfis/x', 0, '#/gise')
esit('başka yoldan Gişe üstten', r.hedef, 0)
esit('yığın uzamaz (aynı ekran tek kez)', r.yigin.filter((x) => x.hash === '#/gise').length <= 1, true)

// Top of the page is nothing to restore.
r = kaydirmaGecisi(kaydirmaGecisi(BOS_YIGIN, '#/gise', 0, '#/giris').yigin, '#/giris', 0, '#/gise')
esit('0 → 0', r.hedef, 0)

// Same hash again (the Gişe tab on Gişe): to the top, as before.
r = kaydirmaGecisi([{ hash: '#/abonman', y: 10 }], '#/gise', 700, '#/gise')
esit('aynı ekran: en üste', r.hedef, 0)
esit('aynı ekran: yığın aynı', r.yigin, [{ hash: '#/abonman', y: 10 }])

// Bounded: a long session never grows without end.
let y = BOS_YIGIN
for (let i = 0; i < 100; i++) y = kaydirmaGecisi(y, '#/bilet/' + i, i, '#/bilet/' + (i + 1)).yigin
esit('en fazla 20 kayıt', y.length <= 20, true)

// Pure: the input stack is not changed.
const once = [{ hash: '#/gise', y: 5 }]
kaydirmaGecisi(once, '#/bilet/x', 1, '#/gise')
esit('girdi değişmez', once, [{ hash: '#/gise', y: 5 }])

// Owner 18.12 (motion): a new page fades in, a return does not ("geri").
r = kaydirmaGecisi(BOS_YIGIN, '#/gise', 300, '#/bilet/x')
esit('ileri: geri değil', r.geri, false)
r = kaydirmaGecisi(r.yigin, '#/bilet/x', 0, '#/gise')
esit('dönüş: geri', r.geri, true)
esit('aynı ekran: geri değil', kaydirmaGecisi(BOS_YIGIN, '#/gise', 0, '#/gise').geri, false)
r = kaydirmaGecisi(kaydirmaGecisi(BOS_YIGIN, '#/gise', 0, '#/bilet/x').yigin, '#/bilet/x', 0, '#/fis/x')
esit('yığında derindeki ekrana başka yoldan: yeni ziyaret', kaydirmaGecisi(r.yigin, '#/fis/x', 0, '#/gise').geri, false)

console.log(`terminalKaydirma: ${gecen} geçti`)
