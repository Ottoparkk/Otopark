// Gişe's top card (owner 17.12, "K1"): İçeride n / kapasite and % dolu, then
// giriş and çıkış since 21:00, then the 21:00 day line. No money on it. Main
// app and terminal. node tests/dolulukKarti.check.mjs
import { readFileSync, existsSync } from 'node:fs'
import * as gun from '../src/features/rapor/gun.ts'

let gecti = 0, kaldi = 0
function esit(ad, gercek, beklenen) {
  if (JSON.stringify(gercek) === JSON.stringify(beklenen)) { gecti++; return }
  kaldi++
  console.log(`✗ ${ad}\n  beklenen ${JSON.stringify(beklenen)}\n  gelen    ${JSON.stringify(gercek)}`)
}
const oku = (p) => (existsSync(new URL(`../${p}`, import.meta.url)) ? readFileSync(new URL(`../${p}`, import.meta.url), 'utf8') : '')

// The line's ends, in the words of someone standing at the gate: after 21:00
// the day that just began started today and ends tomorrow.
const uclar = gun.gunUclari ?? (() => null)
const an = (s) => new Date(s)
esit('20:05', uclar(an('2026-12-17T20:05:00+03:00')), { bas: 'Dün 21:00', bit: 'Bugün 21:00' })
esit('20:59', uclar(an('2026-12-17T20:59:59+03:00')), { bas: 'Dün 21:00', bit: 'Bugün 21:00' })
esit('21:00', uclar(an('2026-12-17T21:00:00+03:00')), { bas: 'Bugün 21:00', bit: 'Yarın 21:00' })
esit('23:59', uclar(an('2026-12-17T23:59:00+03:00')), { bas: 'Bugün 21:00', bit: 'Yarın 21:00' })
esit('00:00', uclar(an('2026-12-18T00:00:00+03:00')), { bas: 'Dün 21:00', bit: 'Bugün 21:00' })

// The card itself, in both apps.
const ana = oku('src/features/gise/DolulukKarti.tsx')
const terminal = oku('terminal/src/ekranlar/Gise.tsx')
const bas = terminal.indexOf('function DolulukKarti(')
const uc = bas < 0 ? '' : terminal.slice(bas, terminal.indexOf('\n}\n', bas) < 0 ? undefined : terminal.indexOf('\n}\n', bas))
for (const [ad, s] of [['ana uygulama', ana], ['terminal', uc]]) {
  esit(`${ad}: kart var`, s !== '', true)
  const sira = ['İçeride', 'dolu', 'kapasite}', 'ozet.giris', 'giriş', 'ozet.cikis', 'çıkış', 'uclar.bas', 'uclar.bit'].map((m) => s.indexOf(m, s.indexOf('return')))
  esit(`${ad}: hepsi var`, sira.filter((i) => i < 0).length, 0)
  esit(`${ad}: giriş çıkıştan önce, çizgi en altta`, sira[3] < sira[5] && sira[5] < sira[7], true)
  esit(`${ad}: para yok`, /toplam_kurus|formatTL|tahsilat/i.test(s), false)
}
const gise = oku('src/features/gise/Gise.tsx')
esit('Gişe kartı kullanır', /<DolulukKarti\b/.test(gise), true)
esit('Gişe: kartta "bugün giren" / "bugün tahsilat" yok', /bugün giren|bugün tahsilat/.test(gise + terminal), false)

console.log(`${gecti} geçti, ${kaldi} kaldı`)
if (kaldi) process.exit(1)
