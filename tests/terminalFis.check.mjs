// P2 terminal (plan 2026-11-28, Task 6): the entry fiş — what it loads, its
// number first, then its lines.
//
//   node tests/terminalFis.check.mjs
import { fisVerisi, girisFisiBas } from '../terminal/src/fisIslem.ts'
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
}

const BILET = {
  id: '1a2b3c4d-0000-4000-8000-000000000001',
  plaka: '34ABC123',
  giris_at: '2026-11-28T11:05:00.000Z',
  cikis_at: null,
  ucret_kurus: 0,
  indirim_kurus: 0,
  puan_kullanilan: 0,
  tahsil_kurus: 0,
  odeme_yontemi: null,
  abonman_id: null,
  yikama_kurus: null,
  anlasma_kurus: null,
  anlasma_bitis: null,
  ucretsiz_sebep: null,
  giris_modu: null,
  ticari_fiste: true,
  pesin_kurus: null,
  pesin_yontem: null,
  tarife_id: 't1',
  durum: 'ACIK',
}
const KADEMELER = [60, 120, 180, 240, 360, 480, 720, 1440].map((dakika, i) => ({ dakika, kurus: (i + 1) * 5000 }))

function sahte(cevaplar = {}) {
  const kayit = []
  const yanit = (ad, arg) => {
    kayit.push([ad, arg])
    const c = cevaplar[ad]
    if (c instanceof Error) return Promise.reject(c)
    return Promise.resolve(typeof c === 'function' ? c(arg) : c)
  }
  return {
    kayit,
    rpc: (ad, args) => yanit(`rpc:${ad}`, args),
    sec: (tablo, sorgu) => yanit(`sec:${tablo}`, sorgu),
  }
}
const adlar = (s) => s.kayit.map((k) => k[0])
const fiyatla = (args) => args.p_dakikalar.map((d) => ({ dakika: d, kurus: d * 100 }))

// --- fisVerisi (094): bilet, son giriş fişinin ayarı, aralık fiyatları, tarife ----------
const SUTUNLAR =
  'id,plaka,giris_at,cikis_at,ucret_kurus,indirim_kurus,puan_kullanilan,tahsil_kurus,odeme_yontemi,abonman_id,misafir_kurus,yikama_kurus,yikama_buyuk,ticari_kurus,anlasma_kurus,anlasma_bitis,ucretsiz_sebep,giris_modu,ticari_fiste,pesin_kurus,pesin_yontem,tarife_id,durum'
const AYAR = { mod: 'PESIN', dakika: 240, anlasma_kurus: null, anlasma_saat: null, yikama: false, ticari: false, ticari_fiste: null, pesin_yontem: 'NAKIT' }
{
  const s = sahte({
    'sec:biletler': [BILET],
    'sec:tarifeler': (q) =>
      q.includes('gecerli_bitis') ? [{ yikama_kurus: 15000, ticari_kurus: 10000, buyuk_yikama_kurus: 25000 }] : [{ id: 't1', tur: 'KADEMELI', kademeler: KADEMELER }],
    'sec:otopark_ayarlari': [{ ad: 'Merkez Otopark' }],
    'sec:fis_basimlari': [{ ayar: AYAR }],
    'rpc:giris_fisi_fiyatlari': fiyatla,
  })
  const v = await fisVerisi(s, BILET.id, Y)
  esit('bilet sorgusu (094 sütunları)', s.kayit[0][1], `select=${SUTUNLAR}&id=eq.${BILET.id}`)
  esit('son giriş fişi sorgusu', s.kayit.find((k) => k[0] === 'sec:fis_basimlari')[1],
    `select=ayar&bilet_id=eq.${BILET.id}&tur=eq.GIRIS&order=created_at.desc&limit=1`)
  esit('son ayar', v.sonAyar, AYAR)
  esit('biletin kendi tarifesi', s.kayit.filter((k) => k[0] === 'sec:tarifeler').map((k) => k[1]),
    ['select=id,tur,kademeler&id=eq.t1', 'select=yikama_kurus,ticari_kurus,buyuk_yikama_kurus&gecerli_bitis=is.null&limit=1'])
  esit('bugünkü yıkama / ticari / büyük yıkama', v.tarife, { yikama: 15000, ticari: 10000, buyukYikama: 25000 })
  esit('otopark adı', v.otopark, { ad: 'Merkez Otopark' })
  esit('seçenekler kademeler', v.secenekler.map((x) => x.dakika), [60, 120, 180, 240, 360, 480, 720, 1440])
  const fiyat = s.kayit.filter((k) => k[0] === 'rpc:giris_fisi_fiyatlari').map((k) => k[1])
  esit('8 kademe → tek çağrı (sunucu 12 alır)', fiyat.length, 1)
  esit('fiyat gövdesi', fiyat[0], { p_bilet_id: BILET.id, p_dakikalar: [60, 120, 180, 240, 360, 480, 720, 1440] })
  esit('fiyatlar', [...v.fiyatlar.entries()].slice(0, 2), [[60, 6000], [120, 12000]])
  esit('eski tahmin çağrısı yok', adlar(s).includes('rpc:fis_tahmini'), false)
}
{
  const s = sahte({
    'sec:biletler': [{ ...BILET, abonman_id: 'a1' }],
    'sec:otopark_ayarlari': [{ ad: 'Merkez Otopark' }],
    'sec:fis_basimlari': [],
  })
  const v = await fisVerisi(s, BILET.id, Y)
  esit('abonmanda seçenek yok', v.secenekler, [])
  esit('abonmanda tarife/fiyat sorulmaz', adlar(s).some((a) => a === 'sec:tarifeler' || a === 'rpc:giris_fisi_fiyatlari'), false)
  esit('basılmamış: son ayar yok', v.sonAyar, null)
}
{
  // 097: misafir sabit ücret öder, çıkışta; giriş fişi seçenekleri yok (0 TL'de de).
  for (const ucret of [5000, 0]) {
    const s = sahte({
      'sec:biletler': [{ ...BILET, misafir_kurus: ucret }],
      'sec:otopark_ayarlari': [{ ad: 'Merkez Otopark' }],
      'sec:fis_basimlari': [],
    })
    const v = await fisVerisi(s, BILET.id, Y)
    esit('misafirde seçenek yok', v.secenekler, [])
    esit('misafirde tarife/fiyat sorulmaz', adlar(s).some((a) => a === 'sec:tarifeler' || a === 'rpc:giris_fisi_fiyatlari'), false)
  }
}
{
  const s = sahte({
    'sec:biletler': [{ ...BILET, durum: 'KAPALI' }],
    'sec:otopark_ayarlari': [{ ad: 'Merkez Otopark' }],
    'sec:fis_basimlari': [],
  })
  esit('kapalı bilette seçenek yok', (await fisVerisi(s, BILET.id, Y)).secenekler, [])
}
{
  const s = sahte({ 'sec:biletler': [], 'sec:otopark_ayarlari': [{ ad: 'X' }], 'sec:fis_basimlari': [] })
  esit('bilet yok', await hata(fisVerisi(s, BILET.id, Y)), 'Bilet bulunamadı.')
}

// --- girisFisiBas (094): seçimler sunucuya, fiş sunucunun yazdığı biletten ------------------
const OTOPARK = { ad: 'Merkez Otopark' }
const simdi = () => '2026-11-28T11:06:00.000Z'
const metin = (satirlar) => satirlar.map((x) => x.metin ?? `${x.sol ?? ''} ${x.sag ?? ''}`).join('\n')
const SECIM = {
  mod: 'PESIN',
  dakika: 240,
  anlasmaKurus: null,
  anlasmaSaat: null,
  yikama: true,
  ticari: true,
  ticariFiste: false,
  pesin: true,
  yontem: 'NAKIT',
}
const SONRA = {
  ...BILET,
  giris_modu: 'PESIN',
  anlasma_kurus: 20000,
  anlasma_bitis: '2026-11-28T15:05:00.000Z',
  yikama_kurus: 15000,
  ticari_kurus: 10000,
  ticari_fiste: false,
  pesin_kurus: 45000,
  pesin_yontem: 'NAKIT',
}
{
  const s = sahte({ 'rpc:giris_fisi_bas': [{ basim: 1, ayni: false, pesin_kurus: 45000 }], 'sec:biletler': [SONRA] })
  const r = await girisFisiBas(s, { bilet: BILET, otopark: OTOPARK, secim: SECIM }, simdi, Y)
  esit('önce sunucu', s.kayit[0], ['rpc:giris_fisi_bas', rpcGirdisi(BILET.id, SECIM)])
  esit('sonra bilet yeniden okunur', s.kayit[1], ['sec:biletler', `select=${SUTUNLAR}&id=eq.${BILET.id}`])
  esit('fiş sunucunun biletinden', r.satirlar, girisFisi({ otopark: OTOPARK, bilet: SONRA, basimAt: simdi() }, Y.fis))
  esit('basım ve ayni', [r.basim, r.ayni], [1, false])
  esit('peşin fişte ödendi', metin(r.satirlar).includes('NAKİT ÖDENDİ'), true)
  esit('ticari gizli', metin(r.satirlar).includes('Büyük araç'), false)
  esit('tekrar yazmaz', metin(r.satirlar).includes('TEKRAR'), false)
  esit('güncel bilet döner', r.bilet, SONRA)
}
{
  const s = sahte({ 'rpc:giris_fisi_bas': [{ basim: 3, ayni: true, pesin_kurus: null }], 'sec:biletler': [BILET] })
  const r = await girisFisiBas(s, { bilet: BILET, otopark: OTOPARK, secim: { ...SECIM, mod: 'BELIRSIZ', yontem: null } }, simdi, Y)
  esit('aynı ayarla üçüncü basım', [r.basim, r.ayni], [3, true])
  esit('yine TEKRAR yazmaz', metin(r.satirlar).includes('TEKRAR'), false)
}
{
  const s = sahte({ 'rpc:giris_fisi_bas': new Error('Ödeme yöntemi seçin.') })
  esit('sunucu reddederse basılmaz', await hata(girisFisiBas(s, { bilet: BILET, otopark: OTOPARK, secim: SECIM }, simdi, Y)), 'Ödeme yöntemi seçin.')
  esit('reddedilince bilet okunmaz', adlar(s), ['rpc:giris_fisi_bas'])
}
// 113: Büyük oto yıkama — fişten önce yıkamanın türü kendi anahtarıyla değişir
// (giris_fisi_bas biletteki fiyatı korur); fişte "Oto yıkama" yazar.
{
  const BUYUK = { ...SONRA, yikama_kurus: 25000, yikama_buyuk: true, pesin_kurus: 55000 }
  const s = sahte({
    'rpc:bilet_buyuk_yikama': 25000,
    'rpc:giris_fisi_bas': [{ basim: 1, ayni: false, pesin_kurus: 55000 }],
    'sec:biletler': [BUYUK],
  })
  const r = await girisFisiBas(s, { bilet: BILET, otopark: OTOPARK, secim: { ...SECIM, buyukYikama: true } }, simdi, Y)
  esit('113: önce yıkamanın türü', s.kayit[0], ['rpc:bilet_buyuk_yikama', { p_bilet_id: BILET.id, p_acik: true }])
  esit('113: sonra fiş', s.kayit[1][0], 'rpc:giris_fisi_bas')
  esit('113: fişte Oto yıkama', metin(r.satirlar).includes('Oto yıkama'), true)
  esit('113: fişte Büyük oto yıkama yazmaz', metin(r.satirlar).includes('Büyük oto'), false)
}
{
  const s = sahte({ 'rpc:giris_fisi_bas': [{ basim: 1, ayni: false, pesin_kurus: 45000 }], 'sec:biletler': [SONRA] })
  await girisFisiBas(s, { bilet: { ...BILET, yikama_kurus: 15000, yikama_buyuk: false }, otopark: OTOPARK, secim: { ...SECIM, buyukYikama: false } }, simdi, Y)
  esit('113: tür aynıysa ek çağrı yok', adlar(s)[0], 'rpc:giris_fisi_bas')
}

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
