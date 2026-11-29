// The app's own update check (owner 29.11): an app left open never asked
// for a new version, so the Güncelle banner only came after a full restart.
// swGuncellemeKur asks every 30 minutes and whenever the app comes back to
// the screen; it skips while offline or while an update is installing, waits
// at least a minute between two asks, and never lets a failed ask escape.
// Run: node tests/swGuncelle.check.mjs
import assert from 'node:assert/strict'
import { swGuncellemeKur, KONTROL_ARALIGI_MS } from '../src/lib/swGuncelle.ts'

function ortamYap() {
  let saat = 1_000_000
  const zamanlayicilar = []
  const dinleyiciler = {}
  const ortam = {
    simdi: () => saat,
    setInterval: (fn, ms) => { zamanlayicilar.push({ fn, ms }); return zamanlayicilar.length },
    clearInterval: (id) => { zamanlayicilar[id - 1] = null },
    belge: {
      visibilityState: 'hidden',
      addEventListener: (ad, fn) => { dinleyiciler[ad] = fn },
      removeEventListener: (ad) => { delete dinleyiciler[ad] },
    },
    cevrimici: () => true,
  }
  return { ortam, zamanlayicilar, dinleyiciler, ileri: (ms) => { saat += ms } }
}
function kayitYap() {
  const r = { installing: null, cagri: 0, update() { this.cagri++; return Promise.resolve() } }
  return r
}

// Every 30 minutes.
assert.equal(KONTROL_ARALIGI_MS, 30 * 60 * 1000)
{
  const { ortam, zamanlayicilar, ileri } = ortamYap()
  const r = kayitYap()
  swGuncellemeKur(r, ortam)
  assert.equal(zamanlayicilar.length, 1)
  assert.equal(zamanlayicilar[0].ms, KONTROL_ARALIGI_MS)
  ileri(KONTROL_ARALIGI_MS)
  zamanlayicilar[0].fn()
  assert.equal(r.cagri, 1, 'interval asks')
}

// Coming back to the screen asks; going away does not.
{
  const { ortam, dinleyiciler, ileri } = ortamYap()
  const r = kayitYap()
  swGuncellemeKur(r, ortam)
  assert.ok(dinleyiciler.visibilitychange, 'listens for visibility')
  ileri(5 * 60 * 1000)
  ortam.belge.visibilityState = 'hidden'
  dinleyiciler.visibilitychange()
  assert.equal(r.cagri, 0, 'hidden does not ask')
  ortam.belge.visibilityState = 'visible'
  dinleyiciler.visibilitychange()
  assert.equal(r.cagri, 1, 'visible asks')
  // A second return within a minute does not ask again.
  ileri(20 * 1000)
  dinleyiciler.visibilitychange()
  assert.equal(r.cagri, 1, 'one ask per minute at most')
  ileri(60 * 1000)
  dinleyiciler.visibilitychange()
  assert.equal(r.cagri, 2)
}

// Offline or already installing: no ask.
{
  const { ortam, zamanlayicilar, ileri } = ortamYap()
  const r = kayitYap()
  swGuncellemeKur(r, ortam)
  ortam.cevrimici = () => false
  ileri(KONTROL_ARALIGI_MS)
  zamanlayicilar[0].fn()
  assert.equal(r.cagri, 0, 'offline skips')
  ortam.cevrimici = () => true
  r.installing = {}
  ileri(KONTROL_ARALIGI_MS)
  zamanlayicilar[0].fn()
  assert.equal(r.cagri, 0, 'installing skips')
}

// A failed ask (network drop mid-request) is swallowed, not an unhandled rejection.
{
  const { ortam, zamanlayicilar, ileri } = ortamYap()
  let yakalanmadi = false
  const dinle = () => { yakalanmadi = true }
  process.on('unhandledRejection', dinle)
  const r = { installing: null, update: () => Promise.reject(new Error('ag yok')) }
  swGuncellemeKur(r, ortam)
  ileri(KONTROL_ARALIGI_MS)
  zamanlayicilar[0].fn()
  await new Promise((ok) => setTimeout(ok, 20))
  process.off('unhandledRejection', dinle)
  assert.equal(yakalanmadi, false, 'failure swallowed')
}

// No registration (dev, unsupported): nothing set up. Cleanup removes both.
{
  const { ortam, zamanlayicilar, dinleyiciler } = ortamYap()
  assert.doesNotThrow(() => swGuncellemeKur(undefined, ortam))
  assert.equal(zamanlayicilar.length, 0)
  const temizle = swGuncellemeKur(kayitYap(), ortam)
  temizle()
  assert.equal(zamanlayicilar[0], null)
  assert.equal(dinleyiciler.visibilitychange, undefined)
}

console.log('swGuncelle: all checks passed')
