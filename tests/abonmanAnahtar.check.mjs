// Abonman tahsilatı: "Yeni dönem başlat" / "Dönemi uzat" is a switch, not a
// tinted button (owner 27.12); the terminal says and shows the same.
// Layout only, so this reads the source; the browser check comes after.
//
//   node tests/abonmanAnahtar.check.mjs
import { readFileSync } from 'node:fs'
let gecen = 0
let kalan = 0
function var_(ad, kosul) {
  if (kosul) gecen += 1
  else {
    kalan += 1
    console.error(`FAIL ${ad}`)
  }
}
const oku = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8')
const ana = oku('src/features/abonman/AbonmanDetay.tsx')
const ter = oku('terminal/src/ekranlar/Abonman.tsx')
const AD = /suresiVar \? 'Dönemi uzat' : 'Yeni dönem başlat'/

var_('ana: Toggle', /<Toggle\s+checked=\{yenile\}\s+onChange=\{setYenile\}/.test(ana))
var_('ana: boyalı düğme yok', !/aria-pressed=\{yenile\}/.test(ana))
var_('ana: ad', AD.test(ana))
var_('terminal: anahtar', /role="switch"\s+aria-checked=\{yenile\}/.test(ter) && /dugmecik/.test(ter))
var_('terminal: ana uygulamanın adı', AD.test(ter) && !/Süreyi bir ay uzat/.test(ter))
var_('terminal: Evet / Hayır yok', !/'Evet' : 'Hayır'/.test(ter))
var_('terminal: tarih aynı kuraldan', /yenilemeDonemi\(/.test(ter))
// 136: the setting, sent only once its column exists, read by both apps.
const ayar = oku('src/features/yonetim/OtoparkAyarlari.tsx')
var_('ayar: anahtar', /label="Süresi dolana tam ay"/.test(ayar))
var_('ayar: sütun yoksa gönderilmez', /ayar\.abonman_tam_ay !== undefined && \{/.test(ayar))
var_('ana: ayar döneme geçer', /yenilemeDonemi\(a, istanbulGun\(\), tamAy\)/.test(ana))
var_('terminal: ayar döneme geçer', /yenilemeDonemi\(a, istanbulGun\(\), tamAy\)/.test(ter))
console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
