// Web Push gönderim seçenekleri ve gövdesi (iPhone'da güvenilir bildirim).
//
//   node tests/push.check.mjs
//
// Gerçek dosyaları kullanır: supabase/functions/_shared/push.ts (içe aktarmasız,
// Node doğrudan çalıştırır) ve public/push-sw.js (sahte `self` ile vm'de).
//
// Bildirimsel Web Push biçimi (iOS / iPadOS 18.4+): WebKit, "Meet Declarative
// Web Push", 27.03.2025 — https://webkit.org/blog/16535/meet-declarative-web-push/
//   { "web_push": 8030, "notification": { "title": …, "body": …, "navigate": … } }
// title ve navigate zorunlu; servis çalışanı varsa push olayı yine çalışır ve
// onun gösterdiği bildirim önerileni değiştirir.
import { readFileSync } from 'node:fs'
import vm from 'node:vm'
import { pushSecenekleri, pushGovdesi, uygulamaKoku } from '../supabase/functions/_shared/push.ts'

let gecen = 0
let kalan = 0

function esit(ad, gercek, beklenen) {
  const a = JSON.stringify(gercek)
  const b = JSON.stringify(beklenen)
  if (a === b) {
    gecen += 1
  } else {
    kalan += 1
    console.error(`FAIL ${ad}\n  beklenen: ${b}\n  gelen:    ${a}`)
  }
}

// RFC 8030 §5.4: Topic en çok 32 karakter, yalnız URL güvenli base64 alfabesi.
const konuGecerli = (t) => typeof t === 'string' && t.length > 0 && t.length <= 32 && /^[A-Za-z0-9_-]+$/.test(t)

// --- gönderim seçenekleri ---------------------------------------------------
{
  const s = pushSecenekleri('GUNLUK_RAPOR')
  esit('6 saat TTL', s.TTL, 21600)
  esit('yüksek öncelik', s.urgency, 'high')
  esit('konu türden gelir', s.topic, 'GUNLUK_RAPOR')
  esit('yalnız üç seçenek', Object.keys(s).sort(), ['TTL', 'topic', 'urgency'])
  esit('aynı tür aynı konu', pushSecenekleri('GUNLUK_RAPOR').topic, pushSecenekleri('GUNLUK_RAPOR').topic)
  esit('farklı tür farklı konu', pushSecenekleri('BILET_IPTAL').topic !== s.topic, true)
  for (const tur of ['GUNLUK_RAPOR', 'ÇOK_UZUN_BİR_BİLDİRİM_TÜRÜ_ADI_OTUZ_İKİYİ_AŞAR', 'a b/c+d=', '', 'x'.repeat(40)]) {
    esit(`konu geçerli: ${JSON.stringify(tur)}`, konuGecerli(pushSecenekleri(tur).topic), true)
  }
  esit('null tür de geçerli konu', konuGecerli(pushSecenekleri(null).topic), true)
}

// --- uygulama kökü (ALLOWED_ORIGINS'ten) -----------------------------------
esit('kök: tek köken', uygulamaKoku('https://kisi.github.io'), 'https://kisi.github.io/Otopark/')
esit('kök: sondaki / atılır', uygulamaKoku('https://kisi.github.io/'), 'https://kisi.github.io/Otopark/')
esit('kök: listede ilk https', uygulamaKoku('http://localhost:5173, https://kisi.github.io'), 'https://kisi.github.io/Otopark/')
esit('kök: boş', uygulamaKoku(''), null)
esit('kök: tanımsız', uygulamaKoku(undefined), null)
esit('kök: yıldız', uygulamaKoku('*'), null)

// --- gövde ------------------------------------------------------------------
const KOK = 'https://kisi.github.io/Otopark/'
{
  const g = pushGovdesi({ title: 'Günlük rapor', body: 'Bugün 1.250 ₺', link: '/vardiya', tag: 'GUNLUK_RAPOR' }, KOK)
  // Chrome'daki push-sw.js bugünkü alanları okur.
  esit('title', g.title, 'Günlük rapor')
  esit('body', g.body, 'Bugün 1.250 ₺')
  esit('link', g.link, '/vardiya')
  esit('tag', g.tag, 'GUNLUK_RAPOR')
  // iOS 18.4+ bildirimsel biçim.
  esit('web_push 8030 (sayı)', g.web_push, 8030)
  esit('notification', g.notification, {
    title: 'Günlük rapor',
    body: 'Bugün 1.250 ₺',
    navigate: 'https://kisi.github.io/Otopark/vardiya',
  })
  esit('JSON olarak gider', JSON.parse(JSON.stringify(g)), g)
}
{
  const g = pushGovdesi({ title: 'T', body: '', link: null, tag: 'X' }, KOK)
  esit('link yoksa /', g.link, '/')
  esit('link yoksa kök açılır', g.notification.navigate, 'https://kisi.github.io/Otopark/')
  const g2 = pushGovdesi({ title: 'T', body: 'B', link: 'bilet/1?x=2', tag: 'X' }, 'https://kisi.github.io/Otopark')
  esit('eğik çizgisiz link ve kök', g2.notification.navigate, 'https://kisi.github.io/Otopark/bilet/1?x=2')
}
{
  // Kök bilinmiyorsa yanlış adres yerine bildirimsel kısım hiç gönderilmez.
  const g = pushGovdesi({ title: 'T', body: 'B', link: '/x', tag: 'X' }, null)
  esit('kök yok: eski alanlar', [g.title, g.body, g.link, g.tag], ['T', 'B', '/x', 'X'])
  esit('kök yok: web_push yok', 'web_push' in g, false)
  esit('kök yok: notification yok', 'notification' in g, false)
}

// --- servis çalışanı iki biçimi de okur -------------------------------------
function swKur() {
  const dinleyici = {}
  const gosterilen = []
  const acilan = []
  const self = {
    addEventListener: (ad, fn) => {
      dinleyici[ad] = fn
    },
    registration: {
      showNotification: (baslik, secenek) => {
        gosterilen.push({ baslik, ...secenek })
        return Promise.resolve()
      },
    },
  }
  const clients = {
    matchAll: () => Promise.resolve([]),
    openWindow: (url) => {
      acilan.push(url)
      return Promise.resolve()
    },
  }
  vm.runInNewContext(readFileSync(new URL('../public/push-sw.js', import.meta.url), 'utf8'), { self, clients })
  async function it(veri) {
    let bekle
    dinleyici.push({
      data: { json: () => veri, text: () => JSON.stringify(veri) },
      waitUntil: (p) => {
        bekle = p
      },
    })
    await bekle
    const n = gosterilen.at(-1)
    let tik
    dinleyici.notificationclick({
      notification: { data: n.data, close: () => {} },
      waitUntil: (p) => {
        tik = p
      },
    })
    await tik
    return { n, url: acilan.at(-1) }
  }
  return it
}
{
  const it = swKur()
  const tam = pushGovdesi({ title: 'Günlük rapor', body: 'B', link: '/vardiya', tag: 'GUNLUK_RAPOR' }, KOK)
  let r = await it(tam)
  esit('sw yeni gövde: başlık', r.n.baslik, 'Günlük rapor')
  esit('sw yeni gövde: tag', r.n.tag, 'GUNLUK_RAPOR')
  esit('sw yeni gövde: tıklama', r.url, '/Otopark/vardiya')

  r = await it({ title: 'Eski', body: 'B', link: '/finans', tag: 'T' })
  esit('sw eski gövde: başlık', r.n.baslik, 'Eski')
  esit('sw eski gövde: tıklama', r.url, '/Otopark/finans')

  r = await it({ web_push: 8030, notification: { title: 'Yalnız bildirimsel', body: 'G', navigate: 'https://kisi.github.io/Otopark/bilet/7' } })
  esit('sw yalnız notification: başlık', r.n.baslik, 'Yalnız bildirimsel')
  esit('sw yalnız notification: gövde', r.n.body, 'G')
  esit('sw yalnız notification: tıklama', r.url, 'https://kisi.github.io/Otopark/bilet/7')
}

// --- uygulama açıkken dokunma (sahip 18.12: Günlük rapor o günün Rapor'unu açmıyordu) ---
// Telefonda uygulama çoğunlukla arkada uyur: tıklama onu bulur. navigate()
// denetlenmeyen sayfada reddeder ve sonucu bakılmıyordu; uygulama olduğu yerde
// öne geliyordu. Şimdi uygulamaya adres yollanır, kendi yönlendiricisi gider.
{
  const dinleyici = {}
  const olay = []
  const pencere = (url) => ({
    url,
    focus: () => { olay.push('focus ' + url); return Promise.resolve() },
    navigate: () => { olay.push('navigate ' + url); return Promise.reject(new TypeError('not controlled')) },
    postMessage: (m) => olay.push('mesaj ' + url + ' ' + JSON.stringify(m)),
  })
  const clients = {
    matchAll: () => Promise.resolve([pencere('https://kisi.github.io/Otopark/terminal/'), pencere('https://kisi.github.io/Otopark/gise')]),
    openWindow: (u) => { olay.push('open ' + u); return Promise.resolve() },
  }
  vm.runInNewContext(readFileSync(new URL('../public/push-sw.js', import.meta.url), 'utf8'), {
    self: { addEventListener: (ad, fn) => { dinleyici[ad] = fn } }, clients,
  })
  let tik
  dinleyici.notificationclick({ notification: { data: { link: '/vardiya?gun=2026-12-17' }, close: () => {} }, waitUntil: (p) => { tik = p } })
  await tik.catch((e) => olay.push('HATA ' + e.message))
  esit('açık uygulama: adres mesajla gider, öne gelir; terminal sayfasına dokunulmaz', olay, [
    'mesaj https://kisi.github.io/Otopark/gise {"tur":"OTOPARK_GIT","url":"/Otopark/vardiya?gun=2026-12-17"}',
    'focus https://kisi.github.io/Otopark/gise',
  ])
}

// Uygulamanın tarafı: gelen adresten yönlendiricinin yolu; başka köken yok.
const { bildirimYolu } = await import('../src/lib/bildirimGit.ts').catch(() => ({ bildirimYolu: () => 'YOK' }))
const KOKEN = 'https://kisi.github.io'
esit('yol: /Otopark/… göreli', bildirimYolu('/Otopark/vardiya?gun=2026-12-17', KOKEN), '/vardiya?gun=2026-12-17')
esit('yol: tam adres', bildirimYolu('https://kisi.github.io/Otopark/bilet/7#x', KOKEN), '/bilet/7#x')
esit('yol: kök', bildirimYolu('/Otopark/', KOKEN), '/')
esit('yol: başka köken yok', bildirimYolu('https://kotu.example/Otopark/gise', KOKEN), null)
esit('yol: Otopark dışı yok', bildirimYolu('/baska/yer', KOKEN), null)
esit('yol: terminal yok', bildirimYolu('/Otopark/terminal/', KOKEN), null)
esit('yol: bozuk', bildirimYolu(42, KOKEN), null)
const uyg = readFileSync(new URL('../src/App.tsx', import.meta.url), 'utf8')
esit('App mesajı dinler', /<BildirimGecisi\s*\/>/.test(uyg), true)

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
