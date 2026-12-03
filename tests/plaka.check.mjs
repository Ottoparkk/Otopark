// Plaka uyarısı — Giriş'teki yumuşak uyarı her plaka alanında (sahip 03.12:
// "every place in the app we write plate there should be check for the
// plate like in the giriş section both for terminal and main app").
//
//   node tests/plaka.check.mjs
//
// Gerçek dosyayı içe aktarır; src/lib/plaka.ts hiçbir şey içe aktarmaz.
import assert from 'node:assert/strict'
import { plakaUyarisi } from '../src/lib/plaka.ts'

const UYARI = 'Bu plaka alışılmadık görünüyor — yine de kaydedebilirsiniz.'

// Olağan Türk plakaları: uyarı yok (boşluk ve küçük harf fark etmez).
for (const p of ['34ABC123', '34 abc 123', '06A1234', '35AB123', '81ZZ99']) {
  assert.equal(plakaUyarisi(p), null, p)
}
// Yazılırken erken uyarma: dört karakterden kısa ya da boş.
for (const p of ['', '3', '34A', ' 34 ']) {
  assert.equal(plakaUyarisi(p), null, JSON.stringify(p))
}
// Alışılmadık: il kodu yok / 82+, harf yok, çok uzun. Uyarır, engellemez.
for (const p of ['ABCD12', '99ABC12', '341234', '34ABCD123', 'TEST1']) {
  assert.equal(plakaUyarisi(p), UYARI, p)
}

console.log('plaka.check: OK')
