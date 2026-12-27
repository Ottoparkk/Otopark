// 138: Otopark ayarları › Kamera, okunamayan plakayı yapay zekânın okuması
// (Kapalı / Deneme / Açık). Layout only, so this reads the source.
//
//   node tests/ikinciOkumaAyari.check.mjs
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
const e = oku('src/features/yonetim/OtoparkAyarlari.tsx')
const sql = oku('supabase/migrations/138_ikinci_okuma.sql')
const kipler = [...e.matchAll(/<option value="([A-Z]+)">/g)].map((m) => m[1])
var_('üç kip', ['KAPALI', 'DENEME', 'ACIK'].every((k) => kipler.includes(k)))
var_('sütun yoksa çizilmez', /ayar\.kamera_ikinci_okuma !== undefined && \(/.test(e))
var_('sütun yoksa gönderilmez', /ayar\.kamera_ikinci_okuma !== undefined && \{/.test(e))
var_('onay penceresi değişikliği söyler', /fark\(\s*'Yapay zekâ ile ikinci okuma/.test(e))
var_('veritabanı aynı kipler, varsayılan kapalı',
  /default 'KAPALI'\s+check \(kamera_ikinci_okuma in \('KAPALI', 'DENEME', 'ACIK'\)\)/.test(sql))
console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
