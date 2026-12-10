// Giriş fişi › Anlaşmalı: a new deal opens on Saat (owner 03.12, again 10.12
// "when we press anlaşmalı the süre should be selected saat auto").
//
//   node tests/fisAnlasma.check.mjs
//
// The rule lives in one place, anlasmaFormBaslangic (tests/anlasma.check.mjs).
// The fiş screens are .tsx, which Node cannot import, so this checks that
// both apps' fiş screens take their first unit from that helper and keep no
// copy of their own (the old copy opened an empty deal on Gün).
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { anlasmaFormBaslangic } from '../src/features/gise/anlasma.ts'

assert.deepEqual(anlasmaFormBaslangic(null), { birim: 'saat', sayi: '' })

for (const yol of ['src/features/fis/FisSayfasi.tsx', 'terminal/src/ekranlar/Fis.tsx']) {
  const s = readFileSync(new URL('../' + yol, import.meta.url), 'utf8')
  assert.match(s, /anlasmaFormBaslangic\(s\.anlasmaSaat\)/, `${yol}: süre anlasmaFormBaslangic'ten gelmeli`)
  assert.doesNotMatch(s, /saat === null \|\| saat % 24 === 0/, `${yol}: boş anlaşma Gün'le açılıyor`)
}
console.log('fisAnlasma.check: tamam')
