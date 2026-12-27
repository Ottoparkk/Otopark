// Kasayı say bir açılır pencere (sahip 16.12, "A"): Rapor'un gün sayfasının
// üstünde açılır, kaydedince sayım aynı sayfanın altında görünür; Kasa /
// Vardiya ekranına gidilmez. Vardiya ayarları Otopark ayarları'na taşındı.
//
//   node tests/kasaSayimPenceresi.check.mjs
//
// Yerleşim işi; buradaki denetimler kaynağa bakar, canlı fark cümlesi gerçek
// işlevle sınanır.
import { readFileSync } from 'node:fs'
import { farkCumlesi } from '../src/features/rapor/tahsilatKarti.ts'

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
const oku = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8')

// Yönetici yazarken: canlı fark.
const tl = (k) => `${k / 100} ₺`
esit('eksik', farkCumlesi(-1700, tl), '17 ₺ eksik')
esit('fazla', farkCumlesi(2000, tl), '20 ₺ fazla')
esit('tuttu', farkCumlesi(0, tl), 'Kasa tuttu')

// ---- ana uygulama
const rapor = oku('src/features/rapor/Rapor.tsx')
var_('Rapor pencereyi açar', /<KasaSayimPenceresi\b/.test(rapor))
var_('Rapor Kasa / sayım ekranına gitmez', !/\/vardiya\/kasa|'\/kasa-sayimi'/.test(rapor))
var_('Rapor ?say=1 ile pencereyi açar', /get\('say'\)/.test(rapor))

const pencere = oku('src/features/rapor/KasaSayimPenceresi.tsx')
var_('pencere FormModal', /<FormModal\b/.test(pencere))
var_('pencerede tahsilat kartı', /<TahsilatKarti\b/.test(pencere))
var_('Personel kasa_say, Yönetici vardiya_kapat', /useKasaSay\(/.test(pencere) && /useVardiyaKapat\(/.test(pencere))
var_('pencerede "vardiya" kelimesi görünmez', !/>[^<{]*[Vv]ardiya[^<{]*</.test(pencere) && !/(title|label|submitLabel)="[^"]*[Vv]ardiya/.test(pencere))
var_('Kasada bırakılan yok', !/Kasada bırakılan/.test(pencere))

const app = oku('src/App.tsx')
var_('/kasa-sayimi Rapor\'a yönlenir', /path="\/kasa-sayimi" element=\{<Navigate to="\/vardiya\?say=1"/.test(app))
var_('/vardiya/kasa Rapor\'a yönlenir', /path="\/vardiya\/kasa" element=\{<Navigate to="\/vardiya\?say=1"/.test(app))
var_('Gişe kartı Rapor\'da pencereyi açar', /say=1/.test(oku('src/features/rapor/SayimKarti.tsx')) && !/'\/kasa-sayimi'/.test(oku('src/features/rapor/SayimKarti.tsx')))
var_('Vardiya raporu Kasa ekranına gitmez', !/\/vardiya\/kasa/.test(oku('src/features/finans/VardiyaRaporu.tsx')))
var_('Gişe uyarısı Kasa ekranına gitmez', !/\/vardiya\/kasa/.test(oku('src/features/gise/components.tsx')))

const ayar = oku('src/features/yonetim/OtoparkAyarlari.tsx')
var_('Otopark ayarları: açılış nakdi', /Açılış nakdi/.test(ayar) && /vardiyaAyarYamasi\(/.test(ayar))
var_('Otopark ayarları: kapanma süresi', /vardiyaAyarHatasi\(/.test(ayar))

// ---- terminal
const tRapor = oku('terminal/src/ekranlar/Rapor.tsx')
var_('terminal Rapor pencereyi açar', /<KasaSayimPenceresi\b/.test(tRapor))
var_('terminal Rapor sayım ekranına gitmez', !/ekran: 'kasaSayimi'/.test(tRapor))
const tMain = oku('terminal/src/main.tsx')
var_('terminal #/kasaSayimi Rapor\'u pencereyle açar', /case 'kasaSayimi':\s*return <Rapor(?:Tembel)? [^>]*\bsay\b/.test(tMain))
const tSayim = oku('terminal/src/ekranlar/KasaSayimi.tsx')
var_('terminal pencerede tahsilat kartı', /tahsilatKarti\(/.test(tSayim) && /export function KasaSayimPenceresi/.test(tSayim))
var_('terminal pencere alttan açılır', /onay-ortu/.test(tSayim))

// ---- 135 (owner 27.12): the start time is a setting; counted before 21:00
// the row, the pop-up and the correction say the real time.
var_('ayar: sayım başlangıcı', /label="Kasa sayımı başlangıcı"/.test(ayar) && /sayim_baslangic/.test(ayar))
var_('ayar: sütun yoksa gönderilmez', /ayar\.sayim_baslangic !== undefined &&/.test(ayar))
var_('ana Rapor ayarı kullanır', /sayimGunu\(now, sayimBas\)/.test(rapor))
var_('ana Gişe kartı ayarı kullanır', /giseKartiGorunur\(now, [^)]*, sayimBas\)/.test(oku('src/features/rapor/SayimKarti.tsx')))
var_('terminal Rapor ayarı kullanır', /sayimGunu\(now, sayimBas\)/.test(tRapor))
var_('terminal Gişe kartı ayarı kullanır', /giseKartiGorunur\(simdi, [^)]*\), sayimBas\)|giseKartiGorunur\(simdi, false, sayimBas\)/.test(oku('terminal/src/ekranlar/SayimKarti.tsx')))
for (const [ad, k] of [['ana', rapor], ['terminal', tRapor]]) {
  var_(`${ad}: sayılınca başlık gerçek saat`, /Kasa sayımı, \{sayimSaati\(kasa\.saat\)\}/.test(k))
  var_(`${ad}: kim satırı`, /sayimKimMetni\(kasa\.kim, kasa\.saat\)/.test(k))
}
// Before 21:00 the count day is the day already on screen: moving the route
// loads nothing, so the page must be read again (seen in the browser 27.12).
var_('terminal: 21:00 öncesi sayım kaydedilince gün yeniden okunur', /if \(!sg \|\| sg === gun\) rapor\.yenile\(\)/.test(tRapor))
var_('pencereler sabit 21:00 yazmaz', !/, 21:00</.test(pencere) && !/, 21:00</.test(tSayim))

console.log(`${gecen} passed, ${kalan} failed`)
if (kalan) process.exit(1)
