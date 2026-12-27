// Bildirimler in three tabs (owner 15.12, design "A, three tabs"): Kamera,
// Personel, Diğer, each with its own filters; a card puts the plate first;
// the bell sits in every screen header (main app) and left of Devral
// (terminal), and Gişe's 82/50 chip is gone.
//
//   node tests/bildirimBolum.check.mjs
import { readFileSync } from 'node:fs'
import * as M from '../src/features/settings/bolumler.ts'
import {
  BOLUMLER,
  FILTRELER,
  bildirimBolumu,
  filtreTurleri,
  bolumSayilari,
  ilkBolum,
  kartMetni,
} from '../src/features/settings/bolumler.ts'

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
const oku = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8')

// ---- every type has exactly one tab and one filter
const turKaynak = oku('src/lib/types.ts')
const blok = turKaynak.slice(turKaynak.indexOf('export type BildirimTur ='))
const turler = [...blok.slice(0, blok.indexOf('\n\n')).matchAll(/\| '([A-Z_]+)'/g)].map((m) => m[1])
esit('türler okundu (44)', turler.length, 44)

esit('sekmeler', BOLUMLER.map((b) => [b.key, b.etiket]), [
  ['KAMERA', 'Kamera'],
  ['PERSONEL', 'Personel'],
  ['DIGER', 'Diğer'],
])
esit('Kamera filtreleri', FILTRELER.KAMERA.map((f) => f.etiket), [
  'Giriş / çıkış',
  'Ödeme bekliyor',
  'Çözülmemiş',
  'Arıza',
])
esit('Personel filtreleri', FILTRELER.PERSONEL.map((f) => f.etiket), [
  'Onaylar',
  'Ücretsiz çıkış',
  'Düzeltmeler',
  'Vardiya',
])
esit('Diğer filtreleri', FILTRELER.DIGER.map((f) => f.etiket), ['Günlük rapor', 'Abonman', 'Uyarılar'])

for (const t of turler) {
  const yerler = []
  for (const b of BOLUMLER) for (const f of FILTRELER[b.key]) if (f.turler.includes(t)) yerler.push(`${b.key}/${f.key}`)
  // 133 (owner 17.12): the camera's daily summary is gone; old rows show nowhere.
  if (t === 'KAMERA_GUNLUK') {
    esit(`${t} hiçbir filtrede değil (133)`, yerler.length, 0)
    continue
  }
  esit(`${t} tek bir filtrede`, yerler.length, 1)
  esit(`${t} bölümü filtresiyle aynı`, yerler[0]?.split('/')[0], bildirimBolumu(t))
}
esit('eski kamera özeti okunmamış sayısına girmez (133)', M.bolumSayilari([{ tur: 'KAMERA_GUNLUK' }, { tur: 'KAMERA' }]), { KAMERA: 1, PERSONEL: 0, DIGER: 0 })
esit('eski kamera özeti açılış sekmesini seçmez (133)', M.ilkBolum([{ tur: 'KAMERA_GUNLUK' }, { tur: 'ANLASMA_TALEBI' }]), 'PERSONEL')

esit('KAMERA_HAREKET → Kamera', bildirimBolumu('KAMERA_HAREKET'), 'KAMERA')
esit('ARAC_GIRISI → Kamera', bildirimBolumu('ARAC_GIRISI'), 'KAMERA')
esit('ODEME_BEKLIYOR → Kamera', bildirimBolumu('ODEME_BEKLIYOR'), 'KAMERA')
esit('ISTISNA → Kamera', bildirimBolumu('ISTISNA'), 'KAMERA')
esit('ANLASMA_TALEBI → Personel', bildirimBolumu('ANLASMA_TALEBI'), 'PERSONEL')
esit('UCRETSIZ_CIKIS → Personel', bildirimBolumu('UCRETSIZ_CIKIS'), 'PERSONEL')
esit('VARDIYA_ACIK → Personel', bildirimBolumu('VARDIYA_ACIK'), 'PERSONEL')
esit('GUNLUK_RAPOR → Diğer', bildirimBolumu('GUNLUK_RAPOR'), 'DIGER')
esit('ABONMAN_BITIYOR → Diğer', bildirimBolumu('ABONMAN_BITIYOR'), 'DIGER')
esit('TERK_EDILMIS → Diğer', bildirimBolumu('TERK_EDILMIS'), 'DIGER')

esit('Tümü = bölümün bütün türleri', filtreTurleri('DIGER', null).sort(), [
  'ABONMAN_BITIYOR',
  'DOLULUK',
  'GUNLUK_RAPOR',
  'TERK_EDILMIS',
  'YENI_ABONMAN',
  'YENI_UYELIK',
])
esit('Çözülmemiş filtresi', filtreTurleri('KAMERA', 'COZULMEMIS'), ['ISTISNA', 'PLAKA_SUPHE'])
esit('bilinmeyen filtre = Tümü', filtreTurleri('KAMERA', 'YOK').length, 6)

// ---- unread counts per tab, and which tab opens first
const okunmamis = [
  { tur: 'ANLASMA_TALEBI' },
  { tur: 'KAMERA_HAREKET' },
  { tur: 'ODEME_BEKLIYOR' },
  { tur: 'GUNLUK_RAPOR' },
  { tur: 'KAMERA_HAREKET' },
]
esit('sayılar', bolumSayilari(okunmamis), { KAMERA: 3, PERSONEL: 1, DIGER: 1 })
esit('boş liste sayıları', bolumSayilari([]), { KAMERA: 0, PERSONEL: 0, DIGER: 0 })
esit('ilk sekme = en yeni okunmamışın sekmesi', ilkBolum(okunmamis), 'PERSONEL')
esit('okunmamış yoksa Kamera', ilkBolum([]), 'KAMERA')

// ---- card text: plate first, amounts as the app writes them
const tl = (k) => `${k / 100} TL` // stand-in; the app passes formatTL
esit(
  'ödeme bekliyor: plaka önde, tutar biçimli',
  kartMetni({ tur: 'ODEME_BEKLIYOR', baslik: 'Araç çıktı — ödeme bekliyor', govde: '52EM099 · 200.00 ₺' }, tl),
  { plaka: '52EM099', baslik: '52EM099 · Araç çıktı — ödeme bekliyor', govde: '200 TL' },
)
esit(
  'kamera girişi',
  kartMetni({ tur: 'KAMERA_HAREKET', baslik: 'Araç girdi', govde: '35DC3534 — kameradan giriş' }, tl),
  { plaka: '35DC3534', baslik: '35DC3534 · Araç girdi', govde: 'Kameradan giriş' },
)
esit(
  'anlaşma isteği: tutar metnin içinde',
  kartMetni(
    { tur: 'ANLASMA_TALEBI', baslik: 'Anlaşmalı fiyat onay bekliyor', govde: '35AG0765 — 400.00 ₺, 4 saat' },
    tl,
  ),
  { plaka: '35AG0765', baslik: '35AG0765 · Anlaşmalı fiyat onay bekliyor', govde: '400 TL, 4 saat' },
)
esit(
  'kuruşlu tutar',
  kartMetni({ tur: 'ODEME_BEKLIYOR', baslik: 'Araç çıktı — ödeme bekliyor', govde: '34RKU100 · 1234.50 ₺' }, tl),
  { plaka: '34RKU100', baslik: '34RKU100 · Araç çıktı — ödeme bekliyor', govde: '1234.5 TL' },
)
esit(
  'plakasız bildirim olduğu gibi',
  kartMetni(
    {
      tur: 'KAMERA',
      baslik: 'singlegate kamerasından haber yok',
      govde: 'Son kayıt: 13.12.2026 00:07. Girişler ve çıkışlar kaydedilmiyor olabilir.',
    },
    tl,
  ),
  {
    plaka: null,
    baslik: 'singlegate kamerasından haber yok',
    govde: 'Son kayıt: 13.12.2026 00:07. Girişler ve çıkışlar kaydedilmiyor olabilir.',
  },
)
esit(
  'plaka gibi olmayan baş (EFES) plaka sayılmaz',
  kartMetni({ tur: 'UCRET_TALEBI', baslik: 'Ücret değişikliği onay bekliyor', govde: 'EFES — 0.00 ₺: Abone' }, tl),
  { plaka: null, baslik: 'Ücret değişikliği onay bekliyor', govde: 'EFES — 0 TL: Abone' },
)
esit(
  'günlük rapor gövdesi bozulmaz',
  kartMetni({ tur: 'GUNLUK_RAPOR', baslik: 'Günlük rapor · Salı', govde: '💰 Ciro 800 ₺\n❓ Kasa sayılmadı' }, tl),
  { plaka: null, baslik: 'Günlük rapor · Salı', govde: '💰 Ciro 800 ₺\n❓ Kasa sayılmadı' },
)
esit(
  'gövdesiz',
  kartMetni({ tur: 'DOLULUK', baslik: 'Otopark doluyor', govde: null }, tl),
  { plaka: null, baslik: 'Otopark doluyor', govde: null },
)

// ---- the bell: every main-app screen header, not on Gişe as 82/50 any more
const gise = oku('src/features/gise/Gise.tsx')
esit('Gişe 82/50 rozeti yok', gise.includes('DolulukRozeti'), false)
const ust = oku('src/components/ui/primitives.tsx')
const baslik = ust.slice(ust.indexOf('export function ScreenHeader'))
esit('ScreenHeader zili çizer', baslik.slice(0, baslik.indexOf('/* ----')).includes('<BildirimZili'), true)
esit('Rapor zil çizmez (owner 17.12)', oku('src/features/rapor/Rapor.tsx').includes('<BildirimZili'), false)
const bildirimler = oku('src/features/settings/Bildirimler.tsx')
esit('Bildirimler ekranında zil yok', /zil=\{false\}/.test(bildirimler), true)

// ---- terminal: bell left of Devral, same tabs
const tGise = oku('terminal/src/ekranlar/Gise.tsx')
const devral = tGise.indexOf('metin="Devral"')
const ustSatir = tGise.slice(tGise.lastIndexOf('ust={', devral), devral)
esit('terminal Gişe: zil Devral\'ın solunda', devral > 0 && ustSatir.includes('<UstZil'), true)
// Chrome 56 (P2 bench, 15.12) ignores 'tr-TR' in toLocaleUpperCase: "iptal" became "Iptal".
{
  const asil = String.prototype.toLocaleUpperCase
  String.prototype.toLocaleUpperCase = function () { return this.toUpperCase() }
  try {
    esit('Türkçe büyük İ, eski tarayıcıda da', kartMetni({ tur: 'BILET_IPTAL_KARAR', baslik: 'İptal isteği onaylandı', govde: '06XY99 — iptal edildi.' }, tl).govde, 'İptal edildi.')
    esit('ı → I', kartMetni({ tur: 'KAMERA_HAREKET', baslik: 'x', govde: '06XY99 — ışık' }, tl).govde, 'Işık')
  } finally {
    String.prototype.toLocaleUpperCase = asil
  }
}

esit('terminal: Bildirimler Gişe sekmesinde (zil Gişe\'de)', /'bildirimler'\s*\n?\s*\?\s*'profil'/.test(oku('terminal/src/main.tsx')), false)
// Tümü grouped by filter (owner 15.12, "B"): the tab's filter order, each
// group newest first (the server's order kept), empty groups left out.
{
  const l = [
    { id: '1', tur: 'KAMERA_HAREKET' },
    { id: '2', tur: 'ODEME_BEKLIYOR' },
    { id: '3', tur: 'ISTISNA' },
    { id: '4', tur: 'KAMERA_HAREKET' },
    { id: '5', tur: 'PLAKA_SUPHE' },
  ]
  const g = typeof M.tumuGruplari === 'function' ? M.tumuGruplari('KAMERA', l) : []
  esit('Tümü grupları: tasarım B sırası (Ödeme, Çözülmemiş, Arıza, Giriş / çıkış), boşlar yok', g.map((x) => x.filtre.key), ['ODEME', 'COZULMEMIS', 'GIRIS_CIKIS'])
  esit('Tümü grupları: grup içi sıra korunur', g.map((x) => x.satirlar.map((s) => s.id).join(',')), ['2', '3,5', '1,4'])
  esit('Tümü: Kamera grup sırası', M.tumuGruplari('KAMERA', [{ tur: 'KAMERA_GUNLUK' }, { tur: 'KAMERA_HAREKET' }, { tur: 'KAMERA' }, { tur: 'ISTISNA' }, { tur: 'ODEME_BEKLIYOR' }]).map((x) => x.filtre.key), ['ODEME', 'COZULMEMIS', 'ARIZA', 'GIRIS_CIKIS'])
  esit('Tümü grupları: boş liste', typeof M.tumuGruplari === 'function' ? M.tumuGruplari('DIGER', []) : null, [])
  esit('Tümü grupları: başka sekmenin türü düşer', typeof M.tumuGruplari === 'function' ? M.tumuGruplari('DIGER', [{ id: 'x', tur: 'KAMERA' }]).length : null, 0)
}
esit('ana uygulama Tümü gruplar', oku('src/features/settings/Bildirimler.tsx').includes('tumuGruplari('), true)
esit('terminal Tümü gruplar', oku('terminal/src/ekranlar/Bildirimler.tsx').includes('tumuGruplari('), true)

const tBil = oku('terminal/src/ekranlar/Bildirimler.tsx')
esit('terminal Bildirimler sekmeleri kullanır', tBil.includes('BOLUMLER') && tBil.includes('kartMetni'), true)

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan) process.exit(1)
