// 139 (owner 30.12): a lapsed abonman stays an abonman; Gişe, Bilet,
// Tahsilat and Giriş only warn. One rule for both apps.
//
//   node tests/abonmanDoldu.check.mjs
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { abonmanCikisMetni, biletDoldu, dolanHaritasi, DOLDU_ETIKET } from '../src/features/abonman/doldu.ts'

const oku = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8')
// Istanbul's day, like lib/dates' istanbulGun; "now" is 1 Jan 2027, 00:30.
const gun = (d = new Date('2026-12-31T21:30:00Z')) => new Date(d.getTime() + 3 * 3600e3).toISOString().slice(0, 10)
const m = dolanHaritasi([
  { id: 'dun', bitis: '2026-12-31' },
  { id: 'eski', bitis: '2026-12-01' },
])

// İçeride: against today.
assert.equal(biletDoldu({ abonman_id: 'dun', cikis_at: null }, m, gun), '2026-12-31')
assert.equal(biletDoldu({ abonman_id: 'baska', cikis_at: null }, m, gun), null) // still running
assert.equal(biletDoldu({ abonman_id: null, cikis_at: null }, m, gun), null) // not an abonman
assert.equal(biletDoldu({ abonman_id: 'dun' }, undefined, gun), null) // list not here yet
// Last day is still valid.
assert.equal(biletDoldu({ abonman_id: 'dun' }, m, () => '2026-12-31'), null)
// Çıkanlar: against the exit's own Istanbul day.
assert.equal(biletDoldu({ abonman_id: 'dun', cikis_at: '2026-12-31T20:59:00Z' }, m, gun), null)
assert.equal(biletDoldu({ abonman_id: 'dun', cikis_at: '2026-12-31T21:01:00Z' }, m, gun), '2026-12-31')
assert.equal(biletDoldu({ abonman_id: 'eski', cikis_at: '2026-12-30T09:00:00Z' }, m, gun), '2026-12-01')

assert.equal(DOLDU_ETIKET, 'Abonman doldu')
assert.equal(abonmanCikisMetni(false, false), 'Abonman — ücretsiz çıkış')
assert.equal(abonmanCikisMetni(true, false), 'Abonman doldu — ücretsiz çıkış')
assert.equal(abonmanCikisMetni(true, true), 'Abonman doldu — otopark ücretsiz, oto yıkama alınır')

// Both apps use this rule on every screen that names an abonman.
for (const p of [
  'src/features/gise/components.tsx', 'src/features/gise/Cikis.tsx', 'src/features/gise/Giris.tsx',
  'src/features/finans/raporParcalari.tsx', 'terminal/src/ekranlar/Gise.tsx',
  'terminal/src/ekranlar/Bilet.tsx', 'terminal/src/ekranlar/Giris.tsx',
]) assert.match(oku(p), /abonman\/doldu'/, `${p} ortak kuralı kullanmıyor`)
// No Doldu tab, no "tam ay" switch, no DOLDU state left in either app.
for (const p of [
  'src/features/abonman/AbonmanListe.tsx', 'src/features/abonman/AbonmanDetay.tsx', 'src/features/abonman/liste.ts',
  'src/features/yonetim/OtoparkAyarlari.tsx', 'src/features/gise/api.ts', 'src/lib/abonman.ts',
  'terminal/src/ekranlar/Abonman.tsx', 'terminal/src/giseIslem.ts',
]) assert.doesNotMatch(oku(p), /'DOLDU'|tam_ay|tamAy|TamAy/, `${p} eski kuralı taşıyor`)
console.log('abonmanDoldu: hepsi geçti')
