// Fiş QR (125, owner 10.12): the code on the Giriş fişi, how it is drawn, and
// the terminal's scan → ticket flow. Imports the real files.
//
//   node tests/terminalQr.check.mjs
import qrcode from 'qrcode-generator'
import { qrKodu } from '../src/features/fis/qrKod.ts'
import { qrCiz, QR_MODUL_MM } from '../src/features/fis/qrCiz.ts'
import { qrAc } from '../terminal/src/qrIslem.ts'
import { girisQr, girisFisiBas, girisFisiYalin } from '../terminal/src/fisIslem.ts'
import { girisFisi, cikisFisi, sureMetni } from '../src/features/fis/fisIcerik.ts'
import { fisTahminSecenekleri, parcala } from '../src/features/fis/fisSecenek.ts'
import { kademeAraliklari } from '../src/features/finans/kademe.ts'
import { rpcGirdisi, yikamaTuruCagrisi } from '../src/features/fis/girisModu.ts'
import { formatTLFis } from '../src/lib/money.ts'
import { formatSaat, formatTam } from '../src/lib/dates.ts'
import { ucretsizEtiket } from '../src/lib/ucretsiz.ts'
import { formatPlaka } from '../src/lib/plaka.ts'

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
async function hata(p) {
  try {
    await p
    return null
  } catch (e) {
    return e.message
  }
}

const KOD = 'OT1:0123456789ABCDEF0123456789ABCDEF'

// --- qrKodu: only our code, nothing else -----------------------------------------------
esit('kod', qrKodu(KOD), KOD)
esit('küçük harf büyür', qrKodu(KOD.toLowerCase()), KOD)
esit('boşluk kırpılır', qrKodu(`  ${KOD}\n`), KOD)
esit('adres değil', qrKodu(`https://ottoparkk.github.io/Otopark/?k=${KOD}`), null)
esit('eksik hane', qrKodu(KOD.slice(0, -1)), null)
esit('fazla hane', qrKodu(KOD + '0'), null)
esit('onaltılık dışı', qrKodu('OT1:0123456789ABCDEF0123456789ABCDEG'), null)
esit('başka ön ek', qrKodu('OT2:0123456789ABCDEF0123456789ABCDEF'), null)
esit('boş', qrKodu(''), null)
esit('metin değil', qrKodu(null), null)
esit('sayı değil', qrKodu(42), null)

// --- qrCiz: the paper QR (version 2, alphanumeric, level M, 4-module quiet zone) --------
{
  const c = qrCiz(KOD)
  esit('sürüm 2: 25 modül + 8 sessiz', c.kenar, 33)
  esit('modül 0,75 mm (203 dpi\'de 6 nokta)', QR_MODUL_MM, 0.75)
  // Read the path back into a grid and compare with the encoder's own matrix.
  const izgara = Array.from({ length: c.kenar }, () => Array(c.kenar).fill(false))
  for (const m of c.yol.matchAll(/M(\d+) (\d+)h(\d+)v1h-\3z/g)) {
    const [x, y, w] = [Number(m[1]), Number(m[2]), Number(m[3])]
    for (let i = 0; i < w; i++) {
      if (izgara[y][x + i]) esit('üst üste çizim yok', [x + i, y], null)
      izgara[y][x + i] = true
    }
  }
  esit('yol yalnızca M…h…v1h-…z parçaları', c.yol.replace(/M(\d+) (\d+)h(\d+)v1h-\3z/g, ''), '')
  const q = qrcode(2, 'M')
  q.addData(KOD, 'Alphanumeric')
  q.make()
  let ayni = true
  for (let y = 0; y < c.kenar; y++)
    for (let x = 0; x < c.kenar; x++) {
      const ic = x >= 4 && y >= 4 && x < 29 && y < 29
      if (izgara[y][x] !== (ic ? q.isDark(y - 4, x - 4) : false)) ayni = false
    }
  esit('ızgara kodlayıcının matrisiyle aynı, sessiz bölge boş', ayni, true)
  esit('sol üst konum işareti', [izgara[4][4], izgara[4][10], izgara[5][5], izgara[6][6]], [true, true, false, true])
  esit('aynı kod aynı çizim', qrCiz(KOD).yol, c.yol)
  esit('başka kod başka çizim', qrCiz('OT1:FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF').yol === c.yol, false)
}

// --- qrAc: scan → ticket id, never a URL -------------------------------------------------
function sahte(cevaplar = {}) {
  const kayit = []
  const yanit = (ad, arg) => {
    kayit.push([ad, arg])
    const c = cevaplar[ad]
    if (c instanceof Error) return Promise.reject(c)
    return Promise.resolve(typeof c === 'function' ? c(arg) : c)
  }
  return { kayit, rpc: (ad, args) => yanit(`rpc:${ad}`, args), sec: (tablo, sorgu) => yanit(`sec:${tablo}`, sorgu) }
}
{
  const s = sahte({ 'rpc:bilet_qr_ac': 'b-1' })
  esit('bulunan bilet', await qrAc(s, `  ${KOD.toLowerCase()} `, qrKodu), { tur: 'bilet', id: 'b-1' })
  esit('sunucuya temiz kod', s.kayit, [['rpc:bilet_qr_ac', { p_kod: KOD }]])
}
{
  const s = sahte({ 'rpc:bilet_qr_ac': null })
  esit('bulunmayan ya da görünmeyen', await qrAc(s, KOD, qrKodu), { tur: 'yok' })
}
{
  const s = sahte({ 'rpc:bilet_qr_ac': 'b-1' })
  esit('yabancı QR', await qrAc(s, 'https://example.com/x', qrKodu), { tur: 'yabanci' })
  esit('yabancı QR sunucuya gitmez', s.kayit, [])
}
{
  const s = sahte({ 'rpc:bilet_qr_ac': new Error('Bağlantı yok.') })
  esit('sunucu hatası yukarı', await hata(qrAc(s, KOD, qrKodu)), 'Bağlantı yok.')
}

// --- girisQr: the code for this print; never blocks the fiş ----------------------------
{
  const s = sahte({ 'rpc:giris_fisi_qr': KOD })
  esit('kod alınır', await girisQr(s, 'b-1', qrKodu), KOD)
  esit('doğru çağrı', s.kayit, [['rpc:giris_fisi_qr', { p_bilet_id: 'b-1' }]])
}
esit('sunucu hatası → QR yok', await girisQr(sahte({ 'rpc:giris_fisi_qr': new Error('x') }), 'b-1', qrKodu), null)
esit('biçimsiz cevap → QR yok', await girisQr(sahte({ 'rpc:giris_fisi_qr': 'http://x' }), 'b-1', qrKodu), null)
esit('boş cevap → QR yok', await girisQr(sahte({}), 'b-1', qrKodu), null)

// --- the two Giriş fişi paths put the code on the paper --------------------------------
const Y = {
  fis: { tl: formatTLFis, saat: formatSaat, tam: formatTam, ucretsizEtiket, plaka: formatPlaka },
  girisFisi,
  cikisFisi,
  sureMetni,
  fisTahminSecenekleri,
  parcala,
  kademeAraliklari,
  rpcGirdisi,
  yikamaTuruCagrisi,
  qrKodu,
}
const OTOPARK = { ad: 'Merkez Otopark' }
const simdi = () => '2026-12-10T11:06:00.000Z'
const BILET = {
  id: 'b-1', plaka: '34ABC123', giris_at: '2026-12-10T11:05:00.000Z', cikis_at: null, ucret_kurus: 0, indirim_kurus: 0,
  puan_kullanilan: 0, tahsil_kurus: 0, odeme_yontemi: null, abonman_id: null, misafir_kurus: null, yikama_kurus: null,
  yikama_buyuk: false, ticari_kurus: null, anlasma_kurus: null, anlasma_bitis: null, ucretsiz_sebep: null, giris_modu: null,
  ticari_fiste: true, pesin_kurus: null, pesin_yontem: null, tarife_id: 't1', durum: 'ACIK',
}
const SECIM = { mod: 'BELIRSIZ', dakika: null, anlasmaKurus: null, anlasmaSaat: null, yikama: false, ticari: false, ticariFiste: true, pesin: false, yontem: null }
{
  const s = sahte({ 'rpc:giris_fisi_bas': [{ basim: 1, ayni: false, pesin_kurus: null }], 'sec:biletler': [BILET], 'rpc:giris_fisi_qr': KOD })
  const r = await girisFisiBas(s, { bilet: BILET, otopark: OTOPARK, secim: SECIM }, simdi, Y)
  esit('seçenekli: önce basım kaydı', s.kayit[0][0], 'rpc:giris_fisi_bas')
  esit('seçenekli: QR kodu basım kaydından sonra', s.kayit.slice(1).map((k) => k[0]).sort(), ['rpc:giris_fisi_qr', 'sec:biletler'])
  esit('seçenekli: fişte QR', r.satirlar, girisFisi({ otopark: OTOPARK, bilet: BILET, basimAt: simdi(), qr: KOD }, Y.fis))
}
{
  const s = sahte({ 'rpc:giris_fisi_bas': [{ basim: 1, ayni: false, pesin_kurus: null }], 'sec:biletler': [BILET], 'rpc:giris_fisi_qr': new Error('x') })
  const r = await girisFisiBas(s, { bilet: BILET, otopark: OTOPARK, secim: SECIM }, simdi, Y)
  esit('seçenekli: QR alınamazsa fiş yine basılır', r.satirlar, girisFisi({ otopark: OTOPARK, bilet: BILET, basimAt: simdi() }, Y.fis))
}
{
  const s = sahte({ 'rpc:giris_fisi_bas': new Error('Ödeme yöntemi seçin.') })
  esit('seçenekli: basım reddedilirse kod alınmaz', await hata(girisFisiBas(s, { bilet: BILET, otopark: OTOPARK, secim: SECIM }, simdi, Y)), 'Ödeme yöntemi seçin.')
  esit('seçenekli: reddedilince yalnızca basım çağrısı', s.kayit.map((k) => k[0]), ['rpc:giris_fisi_bas'])
}
{
  const AB = { ...BILET, abonman_id: 'a1' }
  const s = sahte({ 'rpc:fis_basildi': 2, 'rpc:giris_fisi_qr': KOD })
  const r = await girisFisiYalin(s, { bilet: AB, otopark: OTOPARK }, simdi, Y)
  esit('yalın: önce fis_basildi', s.kayit[0], ['rpc:fis_basildi', { p_bilet_id: 'b-1', p_tur: 'GIRIS', p_tahmin_dk: null }])
  esit('yalın: sonra kod', s.kayit[1], ['rpc:giris_fisi_qr', { p_bilet_id: 'b-1' }])
  esit('yalın: fişte QR', r, girisFisi({ otopark: OTOPARK, bilet: AB, basimAt: simdi(), qr: KOD }, Y.fis))
}
{
  const s = sahte({ 'rpc:fis_basildi': new Error('Giriş fişi yalnızca içerideki araca basılır.') })
  esit('yalın: reddedilirse basılmaz', await hata(girisFisiYalin(s, { bilet: BILET, otopark: OTOPARK }, simdi, Y)), 'Giriş fişi yalnızca içerideki araca basılır.')
  esit('yalın: reddedilince kod alınmaz', s.kayit.map((k) => k[0]), ['rpc:fis_basildi'])
}

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
