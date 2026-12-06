// P2 terminal: Personel's 21:00 kasa sayımı (Gişe kartı, sayım, kaydedildi).
//
//   node tests/terminalSayim.check.mjs
//
// Gerçek dosyayı içe aktarır. Gün kuralı ana uygulamanın gun.ts'iyle aynı
// anlarda karşılaştırılır; tutar ayrıştırması terminale özgüdür (kararı:
// "7.350" binlik ayracıdır, ana uygulamanın parseTLToKurus'u onu reddeder).
import * as T from '../terminal/src/sayimIslem.ts'
import * as G from '../src/features/rapor/gun.ts'
import * as F from '../src/features/rapor/sayimForm.ts'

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
const d = (s) => new Date(s)

// --- kart görünürlüğü (Task 1 anları) ---
esit('kart 20:44', T.giseKartiGorunur(d('2026-12-05T20:44:00+03:00'), false), false)
esit('kart 20:45', T.giseKartiGorunur(d('2026-12-05T20:45:00+03:00'), false), true)
esit('kart 20:45 sayım var', T.giseKartiGorunur(d('2026-12-05T20:45:00+03:00'), true), false)
esit('kart 23:59', T.giseKartiGorunur(d('2026-12-05T23:59:00+03:00'), false), true)
esit('kart 00:00', T.giseKartiGorunur(d('2026-12-06T00:00:00+03:00'), false), false)
esit('sayım günü 20:29', T.sayimGunu(d('2026-12-05T20:29:00+03:00')), null)
esit('sayım günü 20:30', T.sayimGunu(d('2026-12-05T20:30:00+03:00')), '2026-12-05')
esit('sayım günü 23:59', T.sayimGunu(d('2026-12-05T23:59:00+03:00')), '2026-12-05')
esit('sayım günü 00:00', T.sayimGunu(d('2026-12-06T00:00:00+03:00')), null)

// Ana uygulamayla aynı: dakika dakika iki gün, iki saat dilimi.
function karsilastir(zon) {
  let fark = 0
  const bas = Date.parse('2026-12-04T12:00:00Z')
  for (let dk = 0; dk < 2 * 24 * 60; dk++) {
    const an = new Date(bas + dk * 60000)
    if (T.sayimGunu(an) !== G.sayimGunu(an)) fark++
    for (const v of [false, true]) if (T.giseKartiGorunur(an, v) !== G.giseKartiGorunur(an, v)) fark++
  }
  esit(`ana uygulamayla aynı (${zon})`, fark, 0)
}
karsilastir('cihaz')
process.env.TZ = 'America/New_York'
esit('TZ etkin', new Date('2026-12-05T20:00:00Z').getHours(), 15)
esit('kart 20:45 New_York', T.giseKartiGorunur(d('2026-12-05T20:45:00+03:00'), false), true)
esit('kart 20:44 New_York', T.giseKartiGorunur(d('2026-12-05T20:44:00+03:00'), false), false)
karsilastir('New_York')

// --- tutar ayrıştırma ---
esit('7.350', T.tutarKurus('7.350'), 735000)
esit('7350,50', T.tutarKurus('7350,50'), 735050)
esit('7350', T.tutarKurus('7350'), 735000)
esit('1.234.567', T.tutarKurus('1.234.567'), 123456700)
esit('7,5', T.tutarKurus('7,5'), 750)
esit('7,05', T.tutarKurus('7,05'), 705)
esit('7.350,25', T.tutarKurus('7.350,25'), 735025)
esit('0', T.tutarKurus('0'), 0)
esit('boşluk + ₺', T.tutarKurus(' 7.350 ₺ '), 735000)
esit('boş', T.tutarKurus(''), null)
esit('abc', T.tutarKurus('abc'), null)
esit('7.35', T.tutarKurus('7.35'), null)
esit('7350.50', T.tutarKurus('7350.50'), null)
esit('-5', T.tutarKurus('-5'), null)
esit('7,555', T.tutarKurus('7,555'), null)
esit('1.23.456', T.tutarKurus('1.23.456'), null)
esit('.350', T.tutarKurus('.350'), null)
esit('0.350', T.tutarKurus('0.350'), null)
esit('007.350', T.tutarKurus('007.350'), null)
esit('0,35', T.tutarKurus('0,35'), 35)
esit('1.000', T.tutarKurus('1.000'), 100000)
esit('7,', T.tutarKurus('7,'), null)
esit('sunucu sınırı aşılır', T.tutarKurus('21.474.837'), null)
esit('sunucu sınırı', T.tutarKurus('21.474.836'), 2147483600)

// --- form doğrulaması (ana uygulamanın sayimForm iletileri) ---
esit('girdi boş', T.sayimGirdisi('  '), { hata: 'Sayılan nakdi girin.' })
esit('girdi bozuk', T.sayimGirdisi('abc'), { hata: 'Geçerli bir tutar girin.' })
esit('girdi tamam', T.sayimGirdisi('7.350'), { kurus: 735000 })

// --- düzeltme formu (owner 06.12): ana uygulamanın duzeltmeGirdisi, terminalin ayrıştırıcısıyla ---
for (const [ad, metin, sebep, onceki] of [
  ['boş', ' ', 'x', 100],
  ['bozuk', '7.35', 'x', 100],
  ['sebep yok', '7.350', '  ', 100],
  ['aynı tutar', '7.350', 'x', 735000],
  ['tamam', '7.350', '  yanlış saydım ', 700000],
  ['virgüllü', '7350,50', 'x', 700000],
]) {
  esit(`düzeltme ${ad}`, T.duzeltmeGirdisi(metin, sebep, onceki), F.duzeltmeGirdisi(metin, sebep, onceki, T.tutarKurus))
}
esit('düzeltme 7.350 binlik', T.duzeltmeGirdisi('7.350', 'x', 1), { kurus: 735000, sebep: 'x' })

// --- sunucu kaydı: REDDEDILDI canlı değildir ---
esit('sayım yok', T.canliSayim(null), null)
esit('bekliyor', T.canliSayim({ sayilan_kurus: 5, durum: 'BEKLIYOR', sayim_at: 'x' }), { kurus: 5, saat: 'x', bekliyor: true })
esit('onaylandı', T.canliSayim({ sayilan_kurus: 5, durum: 'ONAYLANDI', sayim_at: 'x' }), { kurus: 5, saat: 'x', bekliyor: false })
esit('reddedildi', T.canliSayim({ sayilan_kurus: 5, durum: 'REDDEDILDI', sayim_at: 'x' }), null)

// --- RPC çağrıları ---
function sahte(cevaplar) {
  const kayit = []
  return {
    kayit,
    rpc: (ad, args) => {
      kayit.push([ad, args])
      const c = cevaplar[ad]
      return c instanceof Error ? Promise.reject(c) : Promise.resolve(c)
    },
  }
}
{
  const s = sahte({ rapor_gunu: { gun: '2026-12-05', sayim: null } })
  const v = await T.raporGunuAl(s, '2026-12-05')
  esit('rapor_gunu args', s.kayit, [['rapor_gunu', { p_gun: '2026-12-05' }]])
  esit('rapor_gunu cevap', v.sayim, null)
}
{
  const s = sahte({ kasa_say: [{ id: 'a', gun: '2026-12-05', durum: 'BEKLIYOR' }] })
  const r = await T.kasaSay(s, 735000, '  not  ')
  esit('kasa_say args', s.kayit, [['kasa_say', { p_sayilan_kurus: 735000, p_not: 'not' }]])
  esit('kasa_say cevap', r.durum, 'BEKLIYOR')
}
{
  const s = sahte({ kasa_say: [{ id: 'a', gun: '2026-12-05', durum: 'BEKLIYOR' }] })
  await T.kasaSay(s, 100, '   ')
  esit('boş not null', s.kayit[0][1].p_not, null)
}
{
  const s = sahte({ kasa_say: [] })
  let m = null
  try {
    await T.kasaSay(s, 100, '')
  } catch (e) {
    m = e.message
  }
  esit('boş cevap', m, 'Sayım kaydedilemedi.')
}

{
  const s = sahte({ kasa_sayim_duzelt: [{ id: 'd', durum: 'BEKLIYOR' }] })
  const r = await T.kasaSayimDuzelt(s, 'a', 700000, '  sebep  ')
  esit('kasa_sayim_duzelt args', s.kayit, [['kasa_sayim_duzelt', { p_sayim_id: 'a', p_yeni_kurus: 700000, p_sebep: 'sebep' }]])
  esit('kasa_sayim_duzelt cevap', r, { id: 'd', durum: 'BEKLIYOR' })
}
{
  const s = sahte({ kasa_sayim_duzelt: null })
  let m = null
  try {
    await T.kasaSayimDuzelt(s, 'a', 1, 'x')
  } catch (e) {
    m = e.message
  }
  esit('düzeltme boş cevap', m, 'Düzeltme kaydedilemedi.')
}

console.log(`${gecen} geçti, ${kalan} kaldı`)
process.exit(kalan === 0 ? 0 : 1)
