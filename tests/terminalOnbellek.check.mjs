// Terminal hız katmanı (sahip 18.12: hız asıl hedef).
//
//   node tests/terminalOnbellek.check.mjs
//
// 1. terminal/src/onbellek.ts: ekranlar arası son yanıt (Gişe'ye dönünce
//    liste hemen görünür, arkada tazelenir) ve çalışan isteğin paylaşılması
//    (Gişe kartına basınca bilet okunmaya başlar, Bilet aynı isteği kullanır).
// 2. terminal/src/biletYukle.ts: Bilet'in verisi tek turda istenir (bilet
//    gelmeden diğer altı istek de yola çıkar); sonuç eskisiyle aynıdır.
import { onbellekKur } from '../terminal/src/onbellek.ts'
import { biletYukle } from '../terminal/src/biletYukle.ts'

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

// ---- 1. önbellek --------------------------------------------------------
{
  let an = 1000
  const o = onbellekKur(() => an)
  esit('boş: yok', o.oku('gise:iceride'), undefined)
  o.yaz('gise:iceride', [1, 2])
  esit('yazılan hemen okunur', o.oku('gise:iceride'), [1, 2])
  o.yaz('gise:iceride', [3])
  esit('taze yanıt eskisinin yerine', o.oku('gise:iceride'), [3])

  // Devral / çıkış: başka kişi boş başlar (067: kişiye göre görünen biletler).
  o.sahip('ayse')
  o.yaz('gise:ozet', { iceride: 37 })
  o.sahip('ayse')
  esit('aynı kişi: kalır', o.oku('gise:ozet'), { iceride: 37 })
  o.sahip('mehmet')
  esit('kişi değişti: boşalır', o.oku('gise:ozet'), undefined)
  o.yaz('gise:ozet', { iceride: 1 })
  o.sahip(null)
  esit('çıkış yapıldı: boşalır', o.oku('gise:ozet'), undefined)

  // Sınır: çok anahtar birikmez (Çıkanlar araması her harfte yeni anahtar).
  for (let i = 0; i < 100; i++) o.yaz('cikan:' + i, i)
  esit('en eski atılır', o.oku('cikan:0'), undefined)
  esit('en yeni kalır', o.oku('cikan:99'), 99)
}

// ---- 1b. çalışan isteği paylaş --------------------------------------------
{
  let an = 0
  const o = onbellekKur(() => an)
  let sayac = 0
  const yap = () => {
    sayac += 1
    return Promise.resolve('bilet-' + sayac)
  }
  const p1 = o.paylas('bilet:7', yap, 2000)
  const p2 = o.paylas('bilet:7', yap, 2000)
  esit('çalışan istek paylaşılır', [p1 === p2, sayac], [true, 1])
  esit('paylaşılan yanıt', await p2, 'bilet-1')
  an = 1500
  esit('2 sn içinde aynısı', await o.paylas('bilet:7', yap, 2000), 'bilet-1')
  an = 2500
  esit('2 sn sonra yeni istek (para tazedir)', await o.paylas('bilet:7', yap, 2000), 'bilet-2')
  esit('başka bilet ayrı', await o.paylas('bilet:8', yap, 2000), 'bilet-3')

  let hataVer = true
  const bozuk = () => (hataVer ? Promise.reject(new Error('ağ yok')) : Promise.resolve('tamam'))
  let h = null
  await o.paylas('bilet:9', bozuk, 2000).catch((e) => (h = e.message))
  esit('hata iletilir', h, 'ağ yok')
  hataVer = false
  esit('hatadan sonra yeniden dener', await o.paylas('bilet:9', bozuk, 2000), 'tamam')

  o.paylas('bilet:10', yap, 2000)
  o.sahip('baska')
  const once = sayac
  await o.paylas('bilet:10', yap, 2000)
  esit('kişi değişince paylaşım da biter', sayac, once + 1)
}

// ---- 2. Bilet tek turda ---------------------------------------------------
function sahteApi(bilet) {
  const gunluk = []
  let biletCoz
  const api = {
    biletAl: (_s, id) => {
      gunluk.push('biletAl:' + id)
      return new Promise((r) => (biletCoz = () => r(bilet)))
    },
    ucretOnizle: () => (gunluk.push('ucretOnizle'), Promise.resolve(15000)),
    yikamaUcreti: () => (gunluk.push('yikama'), Promise.resolve(10000)),
    buyukYikamaUcreti: () => (gunluk.push('buyukYikama'), Promise.resolve(20000)),
    ticariUcreti: () => (gunluk.push('ticari'), Promise.resolve(5000)),
    vardiyamId: () => (gunluk.push('vardiyam'), Promise.resolve('v1')),
    fisBasimlari: () => (gunluk.push('fisler'), Promise.resolve([{ tur: 'GIRIS', created_at: 'x' }])),
    adlar: () => (gunluk.push('adlar'), Promise.resolve(new Map([['p1', 'Ayşe']]))),
    kartCikisOnizle: () => (gunluk.push('kart'), Promise.resolve([{ bilet_id: 'b1', ucret_kurus: 9000 }])),
  }
  return { api, gunluk, coz: () => biletCoz() }
}
const bekle = () => new Promise((r) => setTimeout(r, 0))
const ozet = (y) => [y.bilet.durum, y.ucret, y.yikamaTarife, y.buyukYikamaTarife, y.ticariTarife, y.vardiyam, y.fisler.length, y.adlar.size, y.kartSatir]

{
  const { api, gunluk, coz } = sahteApi({ id: 'b1', durum: 'ACIK' })
  const p = biletYukle(api, {}, 'b1', null, 'P')
  await bekle()
  esit('açık bilet: bilet gelmeden hepsi yolda', gunluk.slice().sort(), ['adlar', 'biletAl:b1', 'buyukYikama', 'fisler', 'ticari', 'ucretOnizle', 'yikama'])
  coz()
  esit('açık bilet: sonuç', ozet(await p), ['ACIK', 15000, 10000, 20000, 5000, null, 1, 1, null])
}
{
  const { api, gunluk, coz } = sahteApi({ id: 'b1', durum: 'KAPALI' })
  const p = biletYukle(api, {}, 'b1', null, 'P')
  await bekle()
  coz()
  const y = await p
  esit('kapalı bilet: ücret yok, vardiya var', ozet(y), ['KAPALI', null, 10000, 20000, 5000, 'v1', 1, 1, null])
  esit('kapalı bilet: vardiya bilet gelince sorulur', gunluk.filter((g) => g === 'vardiyam').length, 1)
}
{
  const { api, coz } = sahteApi({ id: 'b1', durum: 'IPTAL' })
  const p = biletYukle(api, {}, 'b1', null, 'P')
  await bekle()
  coz()
  esit('iptal bilet: fiyatlar yok', ozet(await p), ['IPTAL', null, null, null, null, 'v1', 1, 1, null])
}
{
  // Kapalı bilette fiyat sorgusu düşerse yalnız anahtar gizlenir (eskisi gibi).
  const { api, coz } = sahteApi({ id: 'b1', durum: 'KAPALI' })
  api.yikamaUcreti = () => Promise.reject(new Error('x'))
  api.ucretOnizle = () => Promise.reject(new Error('kapalı bilet'))
  const p = biletYukle(api, {}, 'b1', null, 'P')
  await bekle()
  coz()
  esit('kapalı: düşen fiyat sessiz, ücret sorgusu önemsiz', ozet(await p), ['KAPALI', null, null, 20000, 5000, 'v1', 1, 1, null])
}
{
  // Açık bilette yıkama fiyatı veya ücret düşerse ekran hatayı gösterir (eskisi gibi).
  const { api, coz } = sahteApi({ id: 'b1', durum: 'ACIK' })
  api.ucretOnizle = () => Promise.reject(new Error('ücret alınamadı'))
  const p = biletYukle(api, {}, 'b1', null, 'P')
  await bekle()
  coz()
  let h = null
  await p.catch((e) => (h = e.message))
  esit('açık: ücret hatası iletilir', h, 'ücret alınamadı')
}
{
  // 100: kart penceresinde ücret kartın satırından gelir, ucretOnizle sorulmaz.
  const { api, gunluk, coz } = sahteApi({ id: 'b1', durum: 'ACIK' })
  const p = biletYukle(api, {}, 'b1', { istisnaId: 'i1', plaka: '06AB1' }, 'P')
  await bekle()
  coz()
  const y = await p
  esit('kart: ücret kartın', [y.ucret, y.kartSatir && y.kartSatir.ucret_kurus], [9000, 9000])
  esit('kart: ucretOnizle sorulmaz', gunluk.indexOf('ucretOnizle'), -1)
}

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
