// Fiş okut's camera (owner 27.12: "it does not always open the in-app
// camera, it opens the photo app"). The camera is asked for again while it is
// still held by the photo app, a hung or black camera counts as not open, and
// the photo app is never one tap away while the camera is opening or looking.
//
//   node tests/terminalKamera.check.mjs
import { readFileSync } from 'node:fs'
import { kameraAc, BEKLEMELER, SURE_SINIRI } from '../terminal/src/kameraIslem.ts'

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

const adli = (name) => Object.assign(new Error(name), { name })
const akis = (ad) => ({ ad, durdu: 0, getTracks() { return [{ stop: () => (this.durdu += 1) }] } })

/** iste: one entry per getUserMedia call (a stream, an Error, or 'ASILI' = never answers). */
function kur({ iste, oynat = () => Promise.resolve(), acik = () => true }) {
  const k = { istekler: [], beklemeler: [], oynatilan: [] }
  const ortam = {
    iste: (secim) => {
      const c = iste[Math.min(k.istekler.length, iste.length - 1)]
      k.istekler.push(secim)
      if (c === 'ASILI') return new Promise(() => undefined)
      return c instanceof Error ? Promise.reject(c) : Promise.resolve(c)
    },
    oynat: (a) => {
      k.oynatilan.push(a.ad)
      return oynat(a, k.oynatilan.length)
    },
    // The clock is fake: a wait ends at once, except the limits, which end
    // only when nothing else is left to happen.
    bekle: (ms) => {
      if (ms === SURE_SINIRI) return new Promise((r) => setTimeout(r, 20))
      k.beklemeler.push(ms)
      return Promise.resolve()
    },
    acik: () => acik(k),
  }
  return { k, ortam }
}

{
  const { k, ortam } = kur({ iste: [akis('a')] })
  esit('ilk denemede açılır', await kameraAc(ortam), 'ACIK')
  esit('tek istek, bekleme yok', [k.istekler.length, k.beklemeler], [1, []])
  esit('arka kamera istenir, zorunlu değil', k.istekler[0].facingMode, { ideal: 'environment' })
}
{
  // The photo app (Okut) has just closed and still holds the camera.
  const { k, ortam } = kur({ iste: [adli('NotReadableError'), adli('TrackStartError'), akis('a')] })
  esit('meşgul kamera yeniden istenir', await kameraAc(ortam), 'ACIK')
  esit('arada giderek uzayan bekleme', k.beklemeler, BEKLEMELER.slice(0, 2))
}
{
  const { k, ortam } = kur({ iste: [adli('NotReadableError')] })
  esit('hep meşgul: açılamadı', await kameraAc(ortam), 'KAMERA_YOK')
  esit('deneme sayısı sınırlı', k.istekler.length, BEKLEMELER.length + 1)
  esit('toplam bekleme 3-6 sn', BEKLEMELER.reduce((a, b) => a + b, 0) >= 3000 && BEKLEMELER.reduce((a, b) => a + b, 0) <= 6000, true)
}
for (const ad of ['NotAllowedError', 'PermissionDeniedError', 'SecurityError']) {
  const { k, ortam } = kur({ iste: [adli(ad)] })
  esit(`${ad}: izin yok, yeniden sorulmaz`, [await kameraAc(ortam), k.istekler.length], ['IZIN_YOK', 1])
}
{
  // An odd constraint must not cost the camera: the next try asks for any camera.
  const { k, ortam } = kur({ iste: [adli('OverconstrainedError'), akis('a')] })
  esit('koşul uymazsa herhangi bir kamera', await kameraAc(ortam), 'ACIK')
  esit('ikinci istek koşulsuz', k.istekler[1], true)
}
{
  const { k, ortam } = kur({ iste: ['ASILI'] })
  esit('yanıt vermeyen kamera sonsuza dek bekletmez', await kameraAc(ortam), 'KAMERA_YOK')
  esit('yanıt beklerken ikinci izin penceresi açılmaz', k.istekler.length, 1)
}
{
  // Answered after the limit: that stream would keep the camera busy for ever.
  const gec = akis('gec')
  const ortam = {
    iste: () => new Promise((r) => setTimeout(() => r(gec), 40)),
    oynat: () => Promise.resolve(),
    bekle: () => new Promise((r) => setTimeout(r, 5)),
    acik: () => true,
  }
  esit('geç gelen', await kameraAc(ortam), 'KAMERA_YOK')
  await new Promise((r) => setTimeout(r, 60))
  esit('geç gelen kamera kapatılır', gec.durdu, 1)
}
{
  // Black picture: the stream is there, the video never plays.
  const a = akis('a')
  const b = akis('b')
  const { k, ortam } = kur({ iste: [a, b], oynat: (_a, n) => (n === 1 ? Promise.reject(new Error('kare yok')) : Promise.resolve()) })
  esit('görüntü gelmezse yeniden açılır', await kameraAc(ortam), 'ACIK')
  esit('görüntüsüz akış kapatılır, açık kalan kapanmaz', [a.durdu, b.durdu, k.oynatilan], [1, 0, ['a', 'b']])
}
{
  const a = akis('a')
  const { k, ortam } = kur({ iste: [a], acik: (x) => x.istekler.length === 0 })
  esit('ekrandan çıkıldıysa', await kameraAc(ortam), 'IPTAL')
  esit('açılan kamera kapatılır, oynatılmaz', [a.durdu, k.oynatilan], [1, []])
}
{
  const a = akis('a')
  const { k, ortam } = kur({ iste: [a], oynat: () => Promise.reject(adli('OkuyucuYok')) })
  esit('okuyucu inmediyse kamera suçlanmaz', await kameraAc(ortam), 'OKUYUCU_YOK')
  esit('kamera kapatılır, yeniden denenmez', [a.durdu, k.istekler.length], [1, 1])
}

// ---- the screen
const ekran = readFileSync(new URL('../terminal/src/ekranlar/FisOkut.tsx', import.meta.url), 'utf8')
const var_ = (ad, kosul) => esit(ad, kosul, true)
var_('ekran kameraAc kullanır', /kameraAc\(/.test(ekran))
esit('fotoğraf uygulaması tek yerde', (ekran.match(/capture="environment"/g) ?? []).length, 1)
var_('fotoğraf yalnız kamera açılamayınca', /\{kameraYok && \([\s\S]{0,500}?capture="environment"/.test(ekran))
var_('açılamayınca ana düğme kamerayı yeniden dener', /kameraYok[\s\S]*?metin="Kamerayı yeniden aç"/.test(ekran))
var_('uygulamaya dönünce kamera yeniden açılır', /visibilitychange/.test(ekran))
var_('hata, vizörün içinde: düğmeler parmağın altına kaymaz', !/qr-vizor-kapali'?[^\n]*kameraYok/.test(ekran) && /qr-vizor-metin/.test(ekran))

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
