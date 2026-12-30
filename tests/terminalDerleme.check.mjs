// P2 terminal (plan 2026-11-28, Task 1): the built terminal must run in the
// P2's Chrome 56 and stay small.
//
//   npm run build && node tests/terminalDerleme.check.mjs
//
// Chrome 56 has no ES modules, no CSS grid, no flex `gap`; ES2017 at most.
// Budget (spec): JS ≤ 100 KB gzip, CSS ≤ 15 KB gzip. And the main app's
// service worker must never answer /Otopark/terminal/ with the main app.
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs'
import { basename, join } from 'node:path'
import { gzipSync } from 'node:zlib'
import { parse } from 'acorn'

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

const KOK = new URL('../dist/terminal/', import.meta.url)
const kokYol = KOK.pathname.replace(/^\/([A-Za-z]:)/, '$1')

function dosyalar(dizin) {
  const sonuc = []
  for (const ad of readdirSync(dizin)) {
    const yol = join(dizin, ad)
    if (statSync(yol).isDirectory()) sonuc.push(...dosyalar(yol))
    else sonuc.push(yol)
  }
  return sonuc
}

const htmlVar = existsSync(join(kokYol, 'index.html'))
esit('dist/terminal/index.html var', htmlVar, true)

if (htmlVar) {
  const html = readFileSync(join(kokYol, 'index.html'), 'utf8')
  // Every script that boots the app must run without module support: either
  // a classic script, or nomodule. A type="module" script may exist only if a
  // nomodule twin does the work (plugin-legacy's pattern).
  const betikler = [...html.matchAll(/<script\b[^>]*>/g)].map((m) => m[0])
  const nomodule = betikler.filter((b) => /\bnomodule\b/.test(b))
  const klasik = betikler.filter((b) => !/type=["']module["']/.test(b))
  esit('klasik ya da nomodule betik var', nomodule.length + klasik.length > 0, true)
  esit('index.html servis çalışanı kaydetmez', /serviceWorker/.test(html), false)

  const tum = dosyalar(kokYol)
  const js = tum.filter((f) => f.endsWith('.js'))
  const css = tum.filter((f) => f.endsWith('.css'))
  esit('en az bir JS dosyası', js.length > 0, true)

  for (const f of js) {
    const kaynak = readFileSync(f, 'utf8')
    // plugin-legacy's modern-browser detection stub is inline in the HTML,
    // not here; every emitted .js must parse as an ES2017 classic script.
    let hata = null
    try {
      parse(kaynak, { ecmaVersion: 2017, sourceType: 'script' })
    } catch (e) {
      hata = `${e.message}`
    }
    esit(`ES2017 klasik betik: ${f.slice(kokYol.length)}`, hata, null)
    esit(`servis çalışanı yok: ${f.slice(kokYol.length)}`, /serviceWorker\.register/.test(kaynak), false)
  }

  const YASAK = [/display:\s*grid/, /(^|[;{\s])gap:/, /(^|[;{\s])inset:/, /aspect-ratio/, /:is\(/, /oklch\(/, /color-mix\(/, /@layer/]
  // In legacy-only mode Vite injects the CSS from inside the JS, so no .css
  // file may be emitted at all: scan the terminal's source CSS as well.
  const kaynakKok = new URL('../terminal/src/', import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')
  const kaynakCss = dosyalar(kaynakKok).filter((f) => f.endsWith('.css'))
  esit('terminal kaynak CSS dosyası var', kaynakCss.length > 0, true)
  for (const f of [...css, ...kaynakCss]) {
    const kaynak = readFileSync(f, 'utf8').replace(/\/\*[\s\S]*?\*\//g, '')
    for (const y of YASAK) esit(`CSS ${y} yok: ${basename(f)}`, y.test(kaynak), false)
  }

  const gz = (liste) => liste.reduce((t, f) => t + gzipSync(readFileSync(f)).length, 0)
  // 125 (owner 10.12): what loads at start (the scripts index.html names)
  // keeps the 100 KB limit, so Gişe opens as fast as before. The QR reader
  // (Fiş okut) and the QR drawer (Giriş fişi) are chunks loaded only on
  // those screens, each with its own small limit.
  const baslangicAdi = new Set([...html.matchAll(/(?:src|data-src)="\/Otopark\/terminal\/([^"]+\.js)"/g)].map((m) => m[1]))
  const baslangic = js.filter((f) => baslangicAdi.has(f.slice(kokYol.length).split('\\').join('/')))
  const tembel = js.filter((f) => !baslangic.includes(f))
  esit('başlangıç betikleri bulundu (polyfill + giriş)', baslangic.length, 2)
  const jsBoyut = gz(baslangic)
  const cssBoyut = gz(css)
  esit(`başlangıç JS ≤ 100 KB gzip (${jsBoyut})`, jsBoyut <= 102400, true)
  for (const f of tembel) {
    const b = gz([f])
    esit(`sonradan yüklenen parça ≤ 20 KB gzip: ${basename(f)} (${b})`, b <= 20480, true)
  }
  const tembelBoyut = gz(tembel)
  esit(`sonradan yüklenenler toplam ≤ 35 KB gzip (${tembelBoyut})`, tembelBoyut <= 35840, true)
  const tembelJs = tembel.map((f) => readFileSync(f, 'utf8')).join(' ')
  esit('QR okuyucu sonradan yüklenen bir parçada', /BarcodeDetector/.test(tembelJs), true)
  esit('QR okuyucu başlangıçta yok', baslangic.some((f) => /BarcodeDetector/.test(readFileSync(f, 'utf8'))), false)
  esit(`CSS ≤ 15 KB gzip (${cssBoyut})`, cssBoyut <= 15360, true)
  // Owner 18.12: Rapor, Sayımı düzelt and the Kasa sayımı sheet load when
  // opened (about once a day), to make room for the speed work in the start files.
  const baslangicJs = baslangic.map((f) => readFileSync(f, 'utf8')).join(' ')
  for (const m of ['Düzeltmeyi gönder', 'Yönetici onaylayınca kesinleşir'])
    esit(`başlangıçta yok, sonradan yüklenir: ${m}`, [baslangicJs.includes(m), tembelJs.includes(m)], [false, true])

  // 31.12: the Fiş okut screen loads with its QR reader, on open.
  esit('Fiş okut ekranı sonradan yüklenir', [baslangicJs, tembelJs].map((x) => x.includes('Bu kod otopark fişi değil.')), [false, true])

  // Owner 29.11: no parking spots on the terminal (the main app keeps them for now).
  const butunJs = js.map((f) => readFileSync(f, 'utf8')).join(' ')
  for (const y of ['park_yeri_durumu', 'bilet_yer_degistir', 'rezervasyonlar', 'Park yeri']) esit(`terminalde yok: ${y}`, butunJs.includes(y), false)

  // Owner 29.11: "Add to Home Screen" opens the terminal like an app (Chrome 56
  // reads the manifest: full screen, upright). Still no service worker.
  esit('index.html manifest bağlar', /<link rel="manifest" href="\/Otopark\/terminal\/manifest\.webmanifest"/.test(html), true)
  const mYol = join(kokYol, 'manifest.webmanifest')
  esit('manifest dosyası var', existsSync(mYol), true)
  if (existsSync(mYol)) {
    let m = null
    try {
      m = JSON.parse(readFileSync(mYol, 'utf8'))
    } catch (e) {
      m = null
    }
    esit('manifest JSON', m !== null, true)
    if (m) {
      esit('manifest kapsamı', [m.start_url, m.scope, m.display, m.orientation, m.lang], [
        '/Otopark/terminal/',
        '/Otopark/terminal/',
        'standalone',
        'portrait',
        'tr',
      ])
      esit('manifest adı', Boolean(m.name && m.short_name), true)
      const ikonlar = Array.isArray(m.icons) ? m.icons : []
      esit('192 px ikon var', ikonlar.some((i) => i.sizes === '192x192'), true)
      // Icons are the main app's, served next to it on Pages (dist/icons).
      const distKok = join(kokYol, '..')
      for (const i of ikonlar) {
        const yol = new URL(i.src, 'https://x/Otopark/terminal/').pathname.replace(/^\/Otopark\//, '')
        esit(`ikon dosyası var: ${i.src}`, existsSync(join(distKok, yol)), true)
      }
    }
  }
}

// The main app's Workbox navigateFallback must not cover /Otopark/terminal/.
const viteAna = readFileSync(new URL('../vite.config.ts', import.meta.url), 'utf8')
esit('ana uygulama terminali yakalamaz', /navigateFallbackDenylist[^\]]*Otopark\\\/terminal\\\//.test(viteAna), true)

// Owner 02.12: no yellow box on a tapped button (Android's tap highlight and
// Chrome 56's focus ring). The P2 is a touch device; there is no keyboard focus to show.
const stil = readFileSync(new URL('../terminal/src/stil.css', import.meta.url), 'utf8').replace(/\/\*[\s\S]*?\*\//g, '')
esit('dokunma vurgusu yok', /\*\s*\{[^}]*-webkit-tap-highlight-color:\s*transparent/.test(stil), true)
esit('odak çerçevesi yok', /:focus\s*\{[^}]*outline:\s*(none|0)/.test(stil), true)

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
