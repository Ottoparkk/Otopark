// P2 terminal, the gaps against the main app (owner 28.11, "Build all of them"):
// every new call uses the same table / RPC and arguments as the main app
// (src/features/gise/api.ts, yerler/api.ts, fis/api.ts, abonman/api.ts,
// settings/api.ts).
//
//   node tests/terminalEksik.check.mjs
import * as G from '../terminal/src/giseIslem.ts'
import * as A from '../terminal/src/abonmanIslem.ts'
import * as B from '../terminal/src/bildirimIslem.ts'
import { girisAc, abonmanKontrol, misafirKontrol } from '../terminal/src/girisIslem.ts'
import { temaOku, temaYaz } from '../terminal/src/tema.ts'
import { normalizePlaka, plakaGecerli } from '../src/lib/plaka.ts'
import { parseTLToKurus } from '../src/lib/money.ts'
import { normalizeTel } from '../src/lib/telefon.ts'
import { fotoYolu } from '../src/lib/fotoYolu.ts'
import { readFileSync } from 'node:fs'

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
async function hata(p) {
  try {
    await p
    return null
  } catch (e) {
    return e.message
  }
}
function sahte(cevaplar = {}) {
  const kayit = []
  const yanit = (ad, arg) => {
    kayit.push([ad, arg])
    const c = cevaplar[ad]
    if (c instanceof Error) return Promise.reject(c)
    return Promise.resolve(typeof c === 'function' ? c(arg) : c)
  }
  return {
    kayit,
    rpc: (ad, args) => yanit(`rpc:${ad}`, args),
    sec: (tablo, sorgu) => yanit(`sec:${tablo}`, sorgu),
    guncelle: (tablo, sorgu, govde) => yanit(`guncelle:${tablo}`, { sorgu, govde }),
    yukle: (kova, yol, veri, tur) => yanit('yukle', { kova, yol, veri, tur }),
  }
}
const ID = '1a2b3c4d-0000-4000-8000-000000000001'

// --- Gişe: Çıkanlar with the main app's period, Ödeme filter, search and pages ----------
// 098 (owner 29.11): misafir_kurus so a closed guest row says "Misafir" (097 column).
const SUTUN =
  'id,plaka,giris_at,cikis_at,ucret_kurus,indirim_kurus,tahsil_kurus,abonman_id,misafir_kurus,yikama_kurus,ucretsiz_sebep,cikis_kaynak,durum,odeme_yontemi,kapatan_vardiya_id,cikis_by'
{
  const s = sahte({ 'sec:biletler': [] })
  await G.cikanlar(s, { gte: '2026-11-26T00:00:00+03:00', lt: '2026-11-29T00:00:00+03:00', odeme: 'TUMU', q: '', sayfa: 0 })
  esit(
    'çıkanlar 3 gün, ilk sayfa',
    s.kayit[0][1],
    `select=${SUTUN}&durum=eq.KAPALI&cikis_at=gte.2026-11-26T00%3A00%3A00%2B03%3A00&cikis_at=lt.2026-11-29T00%3A00%3A00%2B03%3A00` +
      '&order=liste_sirasi.asc,cikis_at.desc,id.desc&limit=20&offset=0',
  )
  await G.cikanlar(s, { gte: '2026-11-28T00:00:00+03:00', lt: '2026-11-29T00:00:00+03:00', odeme: 'ALINMADI', q: normalizePlaka('34 ab'), sayfa: 2 })
  esit(
    'çıkanlar ödeme alınmadı + arama + 3. sayfa',
    s.kayit[1][1],
    `select=${SUTUN}&durum=eq.KAPALI&cikis_at=gte.2026-11-28T00%3A00%3A00%2B03%3A00&cikis_at=lt.2026-11-29T00%3A00%3A00%2B03%3A00` +
      '&tahsil_kurus=eq.0&plaka=ilike.*34AB*&order=liste_sirasi.asc,cikis_at.desc,id.desc&limit=20&offset=40',
  )
  await G.cikanlar(s, { gte: 'a', lt: 'b', odeme: 'ALINDI', q: '', sayfa: 0 })
  esit('ödeme alındı', s.kayit[2][1].indexOf('&tahsil_kurus=gt.0&') > 0, true)
  // Owner 11.12: the customer-type filter's parameters (musteriParametreleri)
  // go in before the order, after Ödeme.
  await G.cikanlar(s, { gte: 'a', lt: 'b', odeme: 'ALINDI', q: '', sayfa: 0, musteri: '&abonman_id=is.null&misafir_kurus=eq.0' })
  esit('müşteri türü', s.kayit[3][1].indexOf('&tahsil_kurus=gt.0&abonman_id=is.null&misafir_kurus=eq.0&order=') > 0, true)
  esit('sayfa boyu', G.CIKAN_SAYFA, 20)
}

// --- Gişe: "Fiş ver" — camera entries with no entry fiş yet (088) ------------------------
{
  const s = sahte({ 'sec:fis_basimlari': [{ bilet_id: 'b1' }] })
  esit('fişliler', await G.girisFisleri(s, ['b1', 'b2']), ['b1'])
  esit('fişli sorgusu', s.kayit[0][1], 'select=bilet_id&tur=eq.GIRIS&bilet_id=in.(b1,b2)')
  const bos = sahte()
  esit('aday yoksa sorgu yok', await G.girisFisleri(bos, []), [])
  esit('aday yoksa çağrı yok', bos.kayit.length, 0)
}
{
  const s = sahte({ 'sec:fis_basimlari': [{ tur: 'CIKIS', created_at: 'x' }] })
  esit('bilet fişleri', await G.fisBasimlari(s, ID), [{ tur: 'CIKIS', created_at: 'x' }])
  esit('bilet fiş sorgusu', s.kayit[0][1], `select=tur,created_at&bilet_id=eq.${ID}&order=created_at.asc`)
}

// --- who: staff names (useAdlar); the label itself is src/lib/olusturan.ts ----------------
{
  const s = sahte({ 'sec:profiles': [{ id: 'p1', ad_soyad: 'Ayşe' }, { id: 'p2', ad_soyad: 'Mehmet' }] })
  esit('adlar', Array.from((await G.adlar(s)).entries()), [['p1', 'Ayşe'], ['p2', 'Mehmet']])
  esit('adlar sorgusu', s.kayit[0][1], 'select=id,ad_soyad')
}

// --- No bays on the terminal (owner 29.11: "we are not going to use it") ------------------
esit('yer çağrıları yok', ['yerDurumu', 'doluYerler', 'yerDegistir', 'rezervasyonlar'].filter((k) => k in G), [])

// --- Tahsilat / Bilet: Değiştir (entry time, fee override), Müşteri ------------------------
{
  const s = sahte({ 'rpc:bilet_giris_duzelt': null })
  await G.girisDuzelt(s, ID, '2026-11-28T05:30:00.000Z', ' kamera geç okudu ')
  esit('giriş düzelt', s.kayit[0], ['rpc:bilet_giris_duzelt', { p_bilet_id: ID, p_giris_at: '2026-11-28T05:30:00.000Z', p_sebep: 'kamera geç okudu' }])
}
{
  const s = sahte({ 'rpc:bilet_kapat': [{ ucret_kurus: 9000, indirim_kurus: 0, tahsil_kurus: 9000 }] })
  await G.biletKapat(s, ID, 'NAKIT', { kurus: 9000, sebep: 'müşteri itirazı' })
  esit('elle ücret', s.kayit[0][1].p_ucret_override_kurus, 9000)
  esit('elle ücret sebebi', s.kayit[0][1].p_sebep, 'müşteri itirazı')
  await G.biletKapat(s, ID, 'NAKIT')
  esit('elle ücret yoksa null', [s.kayit[1][1].p_ucret_override_kurus, s.kayit[1][1].p_sebep], [null, null])
}
{
  const s = sahte({ 'rpc:bilet_musteri_guncelle': null })
  await G.musteriGuncelle(s, ID, { arac: ' Gri Doblo ', ad: '', tel: '0532 111 22 33', not: '  ' }, normalizeTel)
  esit('müşteri güncelle', s.kayit[0], [
    'rpc:bilet_musteri_guncelle',
    { p_bilet_id: ID, p_arac_bilgi: 'Gri Doblo', p_musteri_ad: null, p_musteri_tel: '5321112233', p_notlar: null },
  ])
}

// --- Giriş: abonman check, bay, customer, chosen time --------------------------------------
{
  const s = sahte({ 'rpc:abonman_gecerli_mi': [{ gecerli: true, musteri_ad: 'Kemal', bitis_tarihi: '2026-12-01' }] })
  esit('abonman geçerli', await abonmanKontrol(s, '34AB1234'), { gecerli: true, musteri_ad: 'Kemal', bitis_tarihi: '2026-12-01' })
  esit('abonman sorgusu', s.kayit[0], ['rpc:abonman_gecerli_mi', { p_plaka: '34AB1234' }])
  esit('abonman yok', await abonmanKontrol(sahte({ 'rpc:abonman_gecerli_mi': [] }), '34AB1234'), null)
}
// 097: misafir — kapıda sabit ücret (misafir_bul, ilk satır; yoksa null).
{
  const s = sahte({ 'rpc:misafir_bul': [{ ucret_kurus: 5000, musteri_ad: 'Ayşe' }] })
  esit('misafir', await misafirKontrol(s, '34AB1234'), { ucret_kurus: 5000, musteri_ad: 'Ayşe' })
  esit('misafir sorgusu', s.kayit[0], ['rpc:misafir_bul', { p_plaka: '34AB1234' }])
  esit('misafir değil', await misafirKontrol(sahte({ 'rpc:misafir_bul': [] }), '34AB1234'), null)
  esit('misafir 0 TL', await misafirKontrol(sahte({ 'rpc:misafir_bul': [{ ucret_kurus: 0, musteri_ad: '' }] }), '34AB1234'),
    { ucret_kurus: 0, musteri_ad: '' })
}
const GA = {
  normalizePlaka,
  plakaGecerli,
  fotoYolu: (yon, plaka) => fotoYolu(yon, plaka, 'abcdef12-0000-4000-8000-000000000000', new Date('2026-11-28T10:00:00Z')),
}
const ISLEM = '11111111-2222-4333-8444-555555555555'
const g = (o = {}) => ({ plaka: '34abc123', islemId: ISLEM, kanit: null, okuma: null, aracBilgi: null, ...o })
{
  const s = sahte({ 'rpc:bilet_ac': 'b-1' })
  await girisAc(s, g({ parkYeriId: 'y3', aracBilgi: 'Gri', musteriAd: ' Ali ', musteriTel: '5321112233', notlar: ' anahtar bizde ' }), GA)
  esit('giriş müşteri, yer gönderilmez', s.kayit[0][1], {
    p_plaka: '34ABC123',
    p_islem_id: ISLEM,
    p_kaynak: 'MOBIL',
    p_zaman: null,
    p_foto: null,
    p_park_yeri_id: null,
    p_ham_yanit: null,
    p_arac_bilgi: 'Gri',
    p_musteri_ad: 'Ali',
    p_musteri_tel: '5321112233',
    p_notlar: 'anahtar bizde',
  })
}
{
  const s = sahte({ 'rpc:bilet_ac_saatli': 'b-2' })
  const r = await girisAc(s, g({ girisAt: '2026-11-28T05:00:00.000Z', sebep: ' araç önceden girmiş ' }), GA)
  esit('saatli giriş', s.kayit[0], [
    'rpc:bilet_ac_saatli',
    {
      p_plaka: '34ABC123',
      p_islem_id: ISLEM,
      p_foto: null,
      p_park_yeri_id: null,
      p_arac_bilgi: null,
      p_musteri_ad: null,
      p_musteri_tel: null,
      p_notlar: null,
      p_giris_at: '2026-11-28T05:00:00.000Z',
      p_sebep: 'araç önceden girmiş',
    },
  ])
  esit('saatli sonuç', r, { biletId: 'b-2', uyari: null })
}

// --- Abonman ekle: same checks and read-back as the main app -------------------------------
const AA = { normalizePlaka, plakaGecerli, parseTLToKurus, normalizeTel }
const form = (o = {}) => ({ plaka: '34 ab 1234', ad: ' Kemal ', tel: '0532 111 22 33', ucret: '1500', gun: 5, tutar: '', tutarElle: false, yontem: 'NAKIT', ...o })
{
  esit('geçersiz plaka', A.abonmanFormu(form({ plaka: 'x' }), AA), { hata: 'Geçerli bir plaka girin.' })
  esit('geçersiz ücret', A.abonmanFormu(form({ ucret: 'abc' }), AA), { hata: 'Geçerli bir aylık ücret girin.' })
  esit('geçersiz ilk ödeme', A.abonmanFormu(form({ tutarElle: true, tutar: 'abc' }), AA), { hata: 'Geçerli bir ilk ödeme tutarı girin.' })
  esit('ilk ödeme sıfır', A.abonmanFormu(form({ tutarElle: true, tutar: '0' }), AA), { hata: 'İlk ödeme tutarını girin.' })
  esit('yöntem yok', A.abonmanFormu(form({ yontem: null }), AA), { hata: 'Ödeme yöntemi seçin.' })
  esit('geçerli form', A.abonmanFormu(form({ yer: 'y5' }), AA), {
    girdi: {
      plaka: '34AB1234',
      musteri_ad: 'Kemal',
      musteri_tel: '5321112233',
      ucret_kurus: 150000,
      yenileme_gunu: 5,
      park_yeri_id: null,
      notlar: null,
      tutar_kurus: 150000,
      yontem: 'NAKIT',
    },
  })
  esit('elle ilk ödeme', A.abonmanFormu(form({ tutarElle: true, tutar: '750' }), AA).girdi.tutar_kurus, 75000)
}
{
  const s = sahte({ 'rpc:abonman_ekle': 'a-1' })
  const girdi = A.abonmanFormu(form(), AA).girdi
  esit('abonman ekle sonucu', await A.abonmanEkle(s, girdi), 'a-1')
  esit('abonman ekle', s.kayit[0], [
    'rpc:abonman_ekle',
    {
      p_plaka: '34AB1234',
      p_musteri_ad: 'Kemal',
      p_musteri_tel: '5321112233',
      p_ucret_kurus: 150000,
      p_yenileme_gunu: 5,
      p_park_yeri_id: null,
      p_notlar: null,
      p_tutar_kurus: 150000,
      p_yontem: 'NAKIT',
    },
  ])
}
{
  const s = sahte({ 'sec:abonmanlar': [] })
  await A.abonmanlar(s)
  esit('abonman listesi hepsi (Aktif / Doldu / İptal)', s.kayit[0][1], 'select=*&order=bitis.asc')
}

// --- Bildirimler -------------------------------------------------------------------------
{
  const s = sahte({ 'sec:notifications': [] })
  await B.bildirimler(s, ['KAMERA_HAREKET', 'ODEME_BEKLIYOR'])
  esit('bildirim sorgusu (15.12: sekmenin türleri)', s.kayit[0][1], 'select=*&tur=in.(KAMERA_HAREKET,ODEME_BEKLIYOR)&order=created_at.desc&limit=100')
}
{
  const s = sahte({ 'sec:notifications': [{ id: 'a', tur: 'KAMERA' }] })
  esit('açılıştaki okunmamışlar', await B.okunmamislar(s), [{ id: 'a', tur: 'KAMERA' }])
  esit('okunmamışlar sorgusu', s.kayit[0][1], 'select=id,tur&read_at=is.null&order=created_at.desc&limit=500')
}
{
  const s = sahte({ 'sec:notifications': [{ id: 1 }, { id: 2 }] })
  esit('okunmamış sayısı', await B.okunmamisSayisi(s), 2)
  esit('okunmamış sorgusu', s.kayit[0][1], 'select=id&read_at=is.null&limit=100')
}
{
  const s = sahte({ 'guncelle:notifications': null })
  await B.hepsiniOkundu(s, '2026-11-28T10:00:00.000Z')
  esit('hepsi okundu', s.kayit[0], ['guncelle:notifications', { sorgu: 'read_at=is.null', govde: { read_at: '2026-11-28T10:00:00.000Z' } }])
}
{
  esit('bilet bağlantısı', B.bildirimYolu(`/gise/bilet/${ID}`), { ekran: 'bilet', biletId: ID })
  esit('istisna bağlantısı', B.bildirimYolu('/istisnalar'), { ekran: 'istisnalar' })
  esit('abonman bağlantısı', B.bildirimYolu(`/abonman/${ID}`), { ekran: 'abonmanDetay', id: ID })
  esit('eski abonman bağlantısı', B.bildirimYolu(`/yonetim/abonman/${ID}`), { ekran: 'abonmanDetay', id: ID })
  esit('gişe bağlantısı', B.bildirimYolu('/gise'), { ekran: 'gise' })
  esit('yönetici sayfası terminalde yok', B.bildirimYolu('/finans/onay'), null)
  esit('bağlantı yok', B.bildirimYolu(null), null)
}

// --- Koyu mod, per device (main app: Profil → Görünüm) ----------------------------------
{
  const d = new Map()
  const depo = { getItem: (k) => (d.has(k) ? d.get(k) : null), setItem: (k, v) => d.set(k, v), removeItem: (k) => d.delete(k) }
  esit('varsayılan açık tema', temaOku(depo), 'light')
  temaYaz(depo, 'dark')
  esit('koyu kaydedilir', temaOku(depo), 'dark')
  esit('bozuk değer açık', temaOku({ getItem: () => 'mor' }), 'light')
  esit('depo hatası açık', temaOku({ getItem: () => { throw new Error('x') } }), 'light')
}

// --- the fiş line under the fiş button (BiletDetay: "Çıkış fişi: 14:05 · 2 kez") ------------
{
  const saat = (iso) => iso.slice(11, 16)
  const b = [
    { tur: 'GIRIS', created_at: '2026-11-28T09:00:00' },
    { tur: 'CIKIS', created_at: '2026-11-28T14:01:00' },
    { tur: 'CIKIS', created_at: '2026-11-28T14:05:00' },
  ]
  esit('çıkış fişi satırı', G.fisSatiri(b, 'CIKIS', saat), 'Çıkış fişi: 14:05 · 2 kez')
  esit('giriş fişi satırı', G.fisSatiri(b, 'GIRIS', saat), 'Giriş fişi: 09:00 · 1 kez')
  esit('basılmamış', G.fisSatiri([], 'GIRIS', saat), null)
}

// --- Çözülmemiş "Giriş aç" with a typed time (bug: the terminal's regex had lost its
// backslashes, /^d{2}:d{2}$/, so every typed time was refused). The terminal now uses
// the main app's own check behind the same datetime field — since 02.12 for Çıkış
// (kartGirissizCikis, which runs kartGirisSaati), Giriş aç there is gone. ----------
{
  const kaynak = readFileSync(new URL('../terminal/src/ekranlar/Istisnalar.tsx', import.meta.url), 'utf8')
  esit('bozuk saat kalıbı yok', kaynak.includes('/^d{2}:d{2}$/'), false)
  esit('ana uygulamanın saat denetimi', kaynak.includes('kartGirissizCikis('), true)
  esit('tarih ve saat alanı', kaynak.includes('type="datetime-local"'), true)
  esit('onay sayfası', kaynak.includes('Giriş açılsın mı?'), true)
}


console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
