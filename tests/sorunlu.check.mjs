// Sorunlu olaylar — istekler gün gün (sahip 02.12).
//
//   node tests/sorunlu.check.mjs
//
// Gerçek dosyayı içe aktarır. Gün İstanbul günüdür (UTC+3, sabit), cihazın
// saat dilimi ne olursa olsun. En yeni gün üstte, gün içinde en yeni üstte.
import { gunlereBol } from '../src/features/sorunlu/gunler.ts'
import { bildirimLinki } from '../src/lib/bildirimLinki.ts'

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

const simdi = new Date('2026-12-02T09:00:00Z') // İstanbul 12:00, 02.12
const r = (id, iso) => ({ id, at: iso })
const liste = [
  r('dun-sabah', '2026-12-01T05:00:00Z'),
  r('bugun-gece', '2026-12-01T21:30:00Z'), // İstanbul 00:30, 02.12 — bugün
  r('bugun-ogle', '2026-12-02T08:00:00Z'),
  r('eski', '2026-11-28T10:00:00Z'),
  r('dun-gece', '2026-12-01T20:59:00Z'), // İstanbul 23:59, 01.12 — dün
]
const g = gunlereBol(liste, (x) => x.at, simdi)
esit('başlıklar', g.map((x) => x.baslik), ['Bugün', 'Dün', '28.11.2026'])
esit('bugün sırası', g[0].liste.map((x) => x.id), ['bugun-ogle', 'bugun-gece'])
esit('dün sırası', g[1].liste.map((x) => x.id), ['dun-gece', 'dun-sabah'])
esit('eski', g[2].liste.map((x) => x.id), ['eski'])
esit('gün anahtarı', g.map((x) => x.gun), ['2026-12-02', '2026-12-01', '2026-11-28'])
esit('boş liste', gunlereBol([], (x) => x.at, simdi), [])
esit('liste değişmez', liste[0].id, 'dun-sabah')
// Tarihi okunamayan satır kaybolmaz: en sona, başlıksız gün "Tarihsiz".
const t = gunlereBol([r('a', 'bozuk'), r('b', '2026-12-02T08:00:00Z')], (x) => x.at, simdi)
esit('tarihsiz sona', t.map((x) => x.baslik), ['Bugün', 'Tarihsiz'])

// Bilet iptali Onay'dan Sorunlu olaylar'a taşındı: 108'den önce yazılmış
// bildirimler hâlâ /finans/onay'a gider; dokununca yeni ekran açılır.
esit('eski iptal bildirimi', bildirimLinki('BILET_IPTAL_TALEBI', '/finans/onay'), '/sorunlu')
esit('yeni iptal bildirimi', bildirimLinki('BILET_IPTAL_TALEBI', '/sorunlu'), '/sorunlu')
esit('tahsilat Onay ekranında kalır', bildirimLinki('ONAY_BEKLIYOR', '/finans/onay'), '/finans/onay')
esit('başka bağlantı', bildirimLinki('BILET_IPTAL_KARAR', '/gise/bilet/x'), '/gise/bilet/x')
esit('sayım bildirimi Sorunlu olaylar', bildirimLinki('KASA_SAYIM', '/vardiya'), '/sorunlu')
esit('sayım kararı Rapor', bildirimLinki('KASA_SAYIM_KARAR', '/sorunlu'), '/vardiya')
// Karar sayılan günün Rapor'unu açar (123 bağlantıya günü yazar); 21:00'den
// sonra gelen karar "Dün"ün sayımıdır, "Bugün" değil.
esit('sayım kararı sayılan gün', bildirimLinki('KASA_SAYIM_KARAR', '/vardiya?gun=2026-12-05'), '/vardiya?gun=2026-12-05')
esit('sayım kararı gün yok', bildirimLinki('KASA_SAYIM_KARAR', '/vardiya'), '/vardiya')
esit('sayım kararı bozuk gün', bildirimLinki('KASA_SAYIM_KARAR', '/vardiya?gun=x'), '/vardiya')
esit('sayım kararı başka yol', bildirimLinki('KASA_SAYIM_KARAR', '//kotu.example/vardiya?gun=2026-12-05'), '/vardiya')

console.log(`${gecen} geçti, ${kalan} kaldı`)
process.exit(kalan === 0 ? 0 : 1)
