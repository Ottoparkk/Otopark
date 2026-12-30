// P2 terminal, whole app (owner 28.11): every call the Gişe, ticket,
// Çözülmemiş kayıtlar and Abonman screens make — same RPCs and arguments as
// the main app (src/features/gise/api.ts, istisna/api.ts, abonman/api.ts).
//
//   node tests/terminalIslem.check.mjs
import * as G from '../terminal/src/giseIslem.ts'
import * as I from '../terminal/src/istisnaIslem.ts'
import * as A from '../terminal/src/abonmanIslem.ts'
import { cikisFisiBas } from '../terminal/src/fisIslem.ts'
import { girisFisi, cikisFisi, sureMetni } from '../src/features/fis/fisIcerik.ts'
import { fisTahminSecenekleri, parcala, onTahsilSecenekleri } from '../src/features/fis/fisSecenek.ts'
import { onTahsilOnceden } from '../src/lib/bilet.ts'
import { kademeAraliklari } from '../src/features/finans/kademe.ts'
import { formatTL } from '../src/lib/money.ts'
import { formatSaat, formatTam } from '../src/lib/dates.ts'
import { ucretsizEtiket } from '../src/lib/ucretsiz.ts'
import { formatPlaka, normalizePlaka, plakaGecerli } from '../src/lib/plaka.ts'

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
  }
}
const ID = '1a2b3c4d-0000-4000-8000-000000000001'
const PLAKA = { normalizePlaka, plakaGecerli }

// --- Gişe ---------------------------------------------------------------------------
{
  const s = sahte({ 'rpc:gunluk_ozet': [{ toplam_kurus: 5000, arac_sayisi: 3, doluluk: 2, kapasite: 40 }] })
  esit('günlük özet', await G.gunlukOzet(s), { toplam_kurus: 5000, arac_sayisi: 3, doluluk: 2, kapasite: 40 })
  esit('günlük özet çağrısı', s.kayit[0], ['rpc:gunluk_ozet', {}])
  esit('özet boş → null', await G.gunlukOzet(sahte({ 'rpc:gunluk_ozet': [] })), null)
}
// 099 N3: kamera girişi kapalı mı (ana uygulamanın personel şeridiyle aynı RPC)
{
  const s = sahte({ 'rpc:kamera_girisi_kapali': true })
  esit('kamera girişi kapalı', await G.kameraGirisiKapali(s), true)
  esit('kamera girişi çağrısı', s.kayit[0], ['rpc:kamera_girisi_kapali', {}])
  esit('kamera girişi açık', await G.kameraGirisiKapali(sahte({ 'rpc:kamera_girisi_kapali': false })), false)
  esit('kamera girişi boş → false', await G.kameraGirisiKapali(sahte({ 'rpc:kamera_girisi_kapali': null })), false)
}
{
  const s = sahte({ 'rpc:acik_bilet_ara': null })
  esit('içeride boş', await G.acikBiletler(s, '34'), [])
  esit('içeride arama', s.kayit[0], ['rpc:acik_bilet_ara', { p_q: '34' }])
}
// Çıkanlar (period, Ödeme filter, pages): tests/terminalEksik.check.mjs
{
  const s = sahte({ 'sec:biletler': [{ id: ID }] })
  esit('bilet', await G.biletAl(s, ID), { id: ID })
  esit('bilet sorgusu', s.kayit[0][1], `select=*&id=eq.${ID}`)
  esit('bilet yok', await hata(G.biletAl(sahte({ 'sec:biletler': [] }), ID)), 'Bilet bulunamadı.')
}
{
  const s = sahte({ 'rpc:bilet_ucret_onizle': null })
  esit('ücret null → 0', await G.ucretOnizle(s, ID), 0)
  esit('ücret çağrısı', s.kayit[0], ['rpc:bilet_ucret_onizle', { p_bilet_id: ID }])
}
{
  const s = sahte({ 'rpc:vardiya_ozetim': [{ vardiya_id: 'v1' }] })
  esit('vardiyam', await G.vardiyamId(s), 'v1')
  esit('vardiya yok', await G.vardiyamId(sahte({ 'rpc:vardiya_ozetim': [] })), null)
}
{
  const s = sahte({ 'sec:tarifeler': [{ yikama_kurus: 15000 }] })
  esit('yıkama ücreti', await G.yikamaUcreti(s), 15000)
  esit('yıkama sorgusu', s.kayit[0][1], 'select=yikama_kurus&gecerli_bitis=is.null&limit=1')
  esit('yıkama yok', await G.yikamaUcreti(sahte({ 'sec:tarifeler': [] })), null)
}
{
  // 113 Büyük oto yıkama ücreti: same pattern as the wash.
  const s = sahte({ 'sec:tarifeler': [{ buyuk_yikama_kurus: 25000 }] })
  esit('büyük yıkama ücreti', await G.buyukYikamaUcreti(s), 25000)
  esit('büyük yıkama sorgusu', s.kayit[0][1], 'select=buyuk_yikama_kurus&gecerli_bitis=is.null&limit=1')
  esit('büyük yıkama yok', await G.buyukYikamaUcreti(sahte({ 'sec:tarifeler': [{ buyuk_yikama_kurus: null }] })), null)
}
{
  // 093 Ticari araç ücreti: same pattern as the wash.
  const s = sahte({ 'sec:tarifeler': [{ ticari_kurus: 10000 }] })
  esit('ticari ücreti', await G.ticariUcreti(s), 10000)
  esit('ticari sorgusu', s.kayit[0][1], 'select=ticari_kurus&gecerli_bitis=is.null&limit=1')
  esit('ticari yok', await G.ticariUcreti(sahte({ 'sec:tarifeler': [{ ticari_kurus: null }] })), null)
}
{
  // "Uzun kalış" on the İçeride row reads the same threshold as the main app (terk_esik_saat).
  const s = sahte({ 'sec:otopark_ayarlari': [{ terk_esik_saat: 48 }] })
  esit('terk eşiği', await G.terkEsikSaat(s), 48)
  esit('terk eşiği sorgusu', s.kayit[0], ['sec:otopark_ayarlari', 'select=terk_esik_saat&limit=1'])
  esit('terk eşiği yok', await G.terkEsikSaat(sahte({ 'sec:otopark_ayarlari': [] })), null)
}
{
  const s = sahte({ 'rpc:bilet_kapat': [{ ucret_kurus: 15000, indirim_kurus: 0, tahsil_kurus: 15000 }] })
  esit('kapat sonucu', await G.biletKapat(s, ID, 'NAKIT'), { ucret_kurus: 15000, indirim_kurus: 0, tahsil_kurus: 15000 })
  esit('kapat gövdesi', s.kayit[0][1], {
    p_bilet_id: ID,
    p_odeme_yontemi: 'NAKIT',
    p_ucret_override_kurus: null,
    p_sebep: null,
    p_foto: null,
    p_kaynak: 'MOBIL',
    p_tahsil: true,
  })
  esit('kapat sonuçsuz', await hata(G.biletKapat(sahte({ 'rpc:bilet_kapat': [] }), ID, null)), 'Tahsilat sonucu alınamadı.')
  // "Sadece çıkış ver" (owner 30.11): unpaid exit, no method (main app's p_tahsil=false).
  await G.biletKapat(s, ID, null, null, false)
  esit('sadece çıkış gövdesi', s.kayit[1][1], {
    p_bilet_id: ID,
    p_odeme_yontemi: null,
    p_ucret_override_kurus: null,
    p_sebep: null,
    p_foto: null,
    p_kaynak: 'MOBIL',
    p_tahsil: false,
  })
}
{
  const s = sahte({})
  await G.biletTahsil(s, ID, 'KREDI_KARTI')
  await G.ucretsizCikis(s, ID, 'POLIS', '  ekip aracı ')
  await G.kameraGeriAc(s, ID)
  await G.cikisGeriAl(s, ID, ' araç içeride ')
  await G.iptalIste(s, ID, ' yanlış plaka ')
  await G.yikama(s, ID, true)
  await G.buyukYikama(s, ID, false)
  await G.ticari(s, ID, false)
  await G.otopark(s, ID, false)
  await G.misafirIste(s, ID, 5000, '  Komşu esnaf ')
  await G.misafirGeriAl(s, ID)
  await G.anlasma(s, ID, 20000, 24)
  await G.anlasmaKaldir(s, ID)
  await G.anlasmaGeriAl(s, ID)
  await G.ucretIste(s, ID, 15000, '  Müşteri itirazı ')
  await G.ucretGeriAl(s, ID)
  await G.ucretKaldir(s, ID)
  esit('tek çağrılar', s.kayit, [
    ['rpc:bilet_tahsil', { p_bilet_id: ID, p_odeme_yontemi: 'KREDI_KARTI' }],
    ['rpc:bilet_ucretsiz_cikis', { p_bilet_id: ID, p_sebep: 'POLIS', p_not: 'ekip aracı' }],
    ['rpc:bilet_kamera_geri_ac', { p_bilet_id: ID }],
    ['rpc:bilet_cikis_geri_al', { p_bilet_id: ID, p_sebep: 'araç içeride' }],
    ['rpc:bilet_iptal', { p_bilet_id: ID, p_sebep: 'yanlış plaka' }],
    ['rpc:bilet_yikama', { p_bilet_id: ID, p_acik: true }],
    // 113: Büyük oto yıkama — the same RPC as the main app (useBiletBuyukYikama).
    ['rpc:bilet_buyuk_yikama', { p_bilet_id: ID, p_acik: false }],
    ['rpc:bilet_ticari', { p_bilet_id: ID, p_acik: false }],
    // 108: the Otopark switch — the same RPC as the main app (useBiletOtopark).
    ['rpc:bilet_otopark', { p_bilet_id: ID, p_acik: false }],
    // 109: Sabit fiyatlı / Misafir request — the same RPCs as the main app.
    ['rpc:bilet_misafir_iste', { p_bilet_id: ID, p_kurus: 5000, p_sebep: 'Komşu esnaf' }],
    ['rpc:bilet_misafir_geri_al', { p_bilet_id: ID }],
    ['rpc:bilet_anlasma', { p_bilet_id: ID, p_kurus: 20000, p_saat: 24 }],
    // 111: Kaldır (onay istemez) ve bekleyen isteği geri al — ana uygulamayla aynı.
    ['rpc:bilet_anlasma', { p_bilet_id: ID, p_kurus: null, p_saat: null }],
    ['rpc:bilet_anlasma_geri_al', { p_bilet_id: ID }],
    // 112: Değiştir'in ücreti istek olur (sunucu karar verir), geri al, kaldır.
    ['rpc:bilet_ucret_iste', { p_bilet_id: ID, p_kurus: 15000, p_sebep: 'Müşteri itirazı' }],
    ['rpc:bilet_ucret_geri_al', { p_bilet_id: ID }],
    ['rpc:bilet_ucret_kaldir', { p_bilet_id: ID }],
  ])
}
{
  const s = sahte({})
  esit('geri al sebepsiz', await hata(G.cikisGeriAl(s, ID, '  ')), 'Sebep yazın.')
  esit('iptal sebepsiz', await hata(G.iptalIste(s, ID, '')), 'İptal sebebi zorunludur.')
  esit('misafir sebepsiz', await hata(G.misafirIste(s, ID, 0, '  ')), 'Sebep yazın.')
  esit('sabit fiyat 0', await hata(G.misafirIste(s, ID, 0.5, 'x')), 'Geçerli bir ücret yazın.')
  esit('sabit fiyat eksi', await hata(G.misafirIste(s, ID, -100, 'x')), 'Geçerli bir ücret yazın.')
  esit('ücret isteği sebepsiz', await hata(G.ucretIste(s, ID, 100, ' ')), 'Sebep yazın.')
  esit('ücret isteği eksi', await hata(G.ucretIste(s, ID, -1, 'x')), 'Geçerli bir ücret yazın.')
  esit('sebepsiz çağrı yok', s.kayit.length, 0)
}
// 122 (owner 05.12): Tahsilat al — the same RPC and arguments as the main
// app (useOnTahsil): a range (minutes) or a typed price, never both.
{
  const s = sahte({ 'rpc:bilet_on_tahsil': 45000 })
  esit('tahsilat al aralık', await G.onTahsil(s, ID, 120, null, 'NAKIT'), 45000)
  await G.onTahsil(s, ID, null, 12345, 'HAVALE')
  esit('tahsilat al çağrıları', s.kayit, [
    ['rpc:bilet_on_tahsil', { p_bilet_id: ID, p_dakika: 120, p_kurus: null, p_yontem: 'NAKIT' }],
    ['rpc:bilet_on_tahsil', { p_bilet_id: ID, p_dakika: null, p_kurus: 12345, p_yontem: 'HAVALE' }],
  ])
}
// 122: the ranges come from the ticket's own tariff and are priced by
// on_tahsil_fiyatlari (Sabit ücretli and deal tickets too); a range not above
// what Peşin / points already paid is left out.
{
  const OY = { fisTahminSecenekleri, kademeAraliklari, sureMetni, parcala, onTahsilSecenekleri, onTahsilOnceden }
  const s = sahte({
    'sec:tarifeler': [{ id: 'T1', tur: 'KADEMELI', kademeler: [{ dakika: 120, kurus: 20000 }, { dakika: 240, kurus: 30000 }] }],
    'rpc:on_tahsil_fiyatlari': [{ dakika: 120, kurus: 35000 }, { dakika: 240, kurus: 45000 }],
  })
  const l = await G.onTahsilAraliklari(s, { id: ID, tarife_id: 'T1', pesin_kurus: 35000, indirim_kurus: 0 }, OY)
  esit('tahsilat al aralıklar', l.map((x) => [x.dakika, x.kurus]), [[240, 45000]])
  esit('tahsilat al aralık çağrıları', s.kayit, [
    ['sec:tarifeler', 'select=id,tur,kademeler&id=eq.T1'],
    ['rpc:on_tahsil_fiyatlari', { p_bilet_id: ID, p_dakikalar: [120, 240] }],
  ])
  const t = sahte()
  esit('tarifesiz bilet', await G.onTahsilAraliklari(t, { id: ID, tarife_id: null }, OY), [])
  esit('tarifesiz çağrı yok', t.kayit.length, 0)
}
// 110 (owner 02.12): süre aşımı kalktı — the terminal neither previews nor
// decides it (the server no longer lets anyone call those RPCs).
esit('aşım önizle yok', typeof G.asimOnizle, 'undefined')
esit('aşım kararı yok', typeof G.asimKarar, 'undefined')
{
  // 095 Çıkışı düzelt: önizleme tek satır; düzeltme sebepsiz gitmez, çıkışta
  // para yoksa yöntem gönderilmez (sunucu yok sayar ama ekran da göndermez).
  // 114: büyük yıkama, elle ücret (null = hesaplanan) ve çıkış saati (null =
  // aynı) da gider; sunucu 'UYGULANDI' (Yönetici) ya da 'BEKLIYOR' döner.
  const V = { yikama: true, buyukYikama: false, ticari: false, ucretKurus: null, cikisISO: null }
  const s = sahte({ 'rpc:bilet_cikis_duzelt_onizle': [{ ucret_kurus: 55000, cikista_eski: 40000, cikista_yeni: 55000 }] })
  esit('düzelt önizle', await G.cikisDuzeltOnizle(s, ID, V), { ucret_kurus: 55000, cikista_eski: 40000, cikista_yeni: 55000 })
  esit('düzelt önizle çağrısı', s.kayit[0], ['rpc:bilet_cikis_duzelt_onizle', {
    p_bilet_id: ID, p_yikama: true, p_yikama_buyuk: false, p_ticari: false, p_ucret: null, p_cikis: null,
  }])
  await G.cikisDuzeltOnizle(s, ID, { ...V, buyukYikama: true, ucretKurus: 30000, cikisISO: '2026-12-03T08:15:00.000Z' })
  esit('düzelt önizle 114', s.kayit[1], ['rpc:bilet_cikis_duzelt_onizle', {
    p_bilet_id: ID, p_yikama: true, p_yikama_buyuk: true, p_ticari: false, p_ucret: 30000, p_cikis: '2026-12-03T08:15:00.000Z',
  }])
  // Yıkama kapalıyken büyük gönderilmez.
  await G.cikisDuzeltOnizle(s, ID, { ...V, yikama: false, buyukYikama: true })
  esit('düzelt önizle yıkamasız büyük', s.kayit[2][1].p_yikama_buyuk, false)
  esit('düzelt önizle boş', await hata(G.cikisDuzeltOnizle(sahte({ 'rpc:bilet_cikis_duzelt_onizle': [] }), ID, V)), 'Tutar hesaplanamadı.')
  const d = sahte({ 'rpc:bilet_cikis_duzelt': [{ durum: 'BEKLIYOR', ucret_kurus: 30000, tahsil_kurus: 30000 }] })
  const D = { yikama: true, buyukYikama: false, ticari: false, yontem: 'NAKIT', sebep: '  ', ucret: '', cikis: null }
  const BOSG = { ucretKurus: null, cikisISO: null }
  esit('düzelt sebepsiz', await hata(G.cikisDuzelt(d, ID, D, BOSG)), 'Sebep yazın.')
  esit('düzelt sebepsiz çağrı yok', d.kayit.length, 0)
  esit('düzelt durum', await G.cikisDuzelt(d, ID, { ...D, ticari: true, yontem: 'KREDI_KARTI', sebep: ' kartla ödedi ' }, BOSG), 'BEKLIYOR')
  await G.cikisDuzelt(d, ID, { ...D, yikama: false, yontem: null, sebep: 'abonman' }, BOSG)
  await G.cikisDuzelt(d, ID, { ...D, buyukYikama: true, sebep: 'saat' }, { ucretKurus: 0, cikisISO: '2026-12-03T08:15:00.000Z' })
  esit('düzelt çağrıları', d.kayit, [
    ['rpc:bilet_cikis_duzelt', { p_bilet_id: ID, p_yikama: true, p_yikama_buyuk: false, p_ticari: true, p_odeme_yontemi: 'KREDI_KARTI', p_ucret_kurus: null, p_cikis_at: null, p_sebep: 'kartla ödedi' }],
    ['rpc:bilet_cikis_duzelt', { p_bilet_id: ID, p_yikama: false, p_yikama_buyuk: false, p_ticari: false, p_odeme_yontemi: null, p_ucret_kurus: null, p_cikis_at: null, p_sebep: 'abonman' }],
    ['rpc:bilet_cikis_duzelt', { p_bilet_id: ID, p_yikama: true, p_yikama_buyuk: true, p_ticari: false, p_odeme_yontemi: 'NAKIT', p_ucret_kurus: 0, p_cikis_at: '2026-12-03T08:15:00.000Z', p_sebep: 'saat' }],
  ])
  // 114: bekleyen istek (RLS: Personel yalnızca kendininkini görür) ve geri alma.
  const t = sahte({ 'sec:cikis_duzeltme_talepleri': [{ id: 'T1', sebep: 'saat' }] })
  esit('düzelt isteği', await G.cikisDuzeltTalebi(t, ID), { id: 'T1', sebep: 'saat' })
  esit('düzelt isteği sorgusu', t.kayit[0], ['sec:cikis_duzeltme_talepleri', `select=*&bilet_id=eq.${ID}&durum=eq.BEKLIYOR&limit=1`])
  esit('düzelt isteği yok', await G.cikisDuzeltTalebi(sahte({ 'sec:cikis_duzeltme_talepleri': [] }), ID), null)
  await G.cikisDuzeltGeriAl(t, 'T1')
  esit('düzelt geri al', t.kayit[1], ['rpc:cikis_duzelt_geri_al', { p_talep_id: 'T1' }])
}
{
  const s = sahte({})
  esit('plaka düzelt geçersiz', await hata(G.plakaDuzelt(s, ID, '3', PLAKA)), 'Plakayı kontrol edin.')
  await G.plakaDuzelt(s, ID, '34 abc 123', PLAKA)
  esit('plaka düzelt', s.kayit, [['rpc:bilet_plaka_duzelt', { p_bilet_id: ID, p_plaka: '34ABC123' }]])
}
{
  const s = sahte({ 'rpc:kayip_bilet_tahsil': 'b2' })
  esit('kayıp geçersiz plaka', await hata(G.kayipBilet(s, '', 'NAKIT', 'i1', PLAKA)), 'Plakayı kontrol edin.')
  esit('kayıp bilet', await G.kayipBilet(s, '06 xy 99', 'NAKIT', 'i1', PLAKA), 'b2')
  esit('kayıp gövdesi', s.kayit[0], ['rpc:kayip_bilet_tahsil', { p_plaka: '06XY99', p_odeme_yontemi: 'NAKIT', p_islem_id: 'i1' }])
}
{
  const s = sahte({ 'sec:istisnalar': [{ id: 'a' }, { id: 'b' }] })
  esit('açık istisna sayısı', await G.acikIstisnaSayisi(s), 2)
  esit('istisna sayım sorgusu', s.kayit[0][1], 'select=id&cozuldu_at=is.null&limit=200')
}

// --- Çözülmemiş kayıtlar ---------------------------------------------------------------
{
  const s = sahte({ 'sec:istisnalar': [], 'rpc:istisna_bilet_ac': { bilet_id: 'b1' } })
  await I.istisnalar(s, 'BEKLEYEN')
  esit('bekleyen sorgusu', s.kayit[0][1], 'select=*&cozuldu_at=is.null&order=created_at.desc&limit=200')
  // 141 (owner 31.12): Personel read Çözülmüş and Kapatılan too.
  const t = sahte({ 'sec:istisnalar': [] })
  await I.istisnalar(t, 'COZULMUS')
  await I.istisnalar(t, 'KAPATILAN')
  esit('çözülmüş sorgusu', t.kayit[0][1], 'select=*&cozuldu_at=not.is.null&or=(kapatildi.is.null,kapatildi.eq.false)&order=created_at.desc&limit=200')
  esit('kapatılan sorgusu', t.kayit[1][1], 'select=*&kapatildi=eq.true&order=created_at.desc&limit=200')
  // 103 (owner 01.12): Kapat needs a reason — an empty one never reaches the server.
  esit('kapat sebepsiz', await hata(I.istisnaKapat(s, 'i1', '  ')), 'Sebep yazın.')
  await I.istisnaKapat(s, 'i2', ' çift kayıt ')
  esit('kapat sebepsiz sunucuya gitmez', s.kayit.length, 2)
  esit('kapat sebepli', s.kayit[1], ['rpc:istisna_coz', { p_id: 'i2', p_not: 'çift kayıt' }])
  esit('giriş aç', await I.istisnaBiletAc(s, 'i3', '34 abc 1', PLAKA), { bilet_id: 'b1' })
  esit('giriş aç gövdesi', s.kayit[2], ['rpc:istisna_bilet_ac', { p_id: 'i3', p_plaka: '34ABC1' }])
  esit('giriş aç geçersiz', await hata(I.istisnaBiletAc(s, 'i3', 'x', PLAKA)), 'Plakayı kontrol edin.')
  // Sahip 02.12: "açık bilet yok" kartında Giriş aç yok — saatli giriş istemcide kalmadı.
  esit('saatli giriş kalktı', 'istisnaBiletAcSaatli' in I, false)
}
{
  // 105 (owner 02.12): Çıkış with an entry time, the ticket's id back.
  const s = sahte({ 'rpc:istisna_girissiz_bilet_ac': 'b9' })
  esit('girişsiz', await I.istisnaGirissizBiletAc(s, 'i6', '34kpc491', '2026-11-30T16:56:00.000Z', ' görmedi ', PLAKA), 'b9')
  esit('girişsiz gövdesi', s.kayit[0], ['rpc:istisna_girissiz_bilet_ac', { p_id: 'i6', p_plaka: '34KPC491', p_giris_at: '2026-11-30T16:56:00.000Z', p_sebep: 'görmedi' }])
  esit('girişsiz sebepsiz', await hata(I.istisnaGirissizBiletAc(s, 'i6', '34kpc491', '2026-11-30T16:56:00.000Z', ' ', PLAKA)), 'Sebep yazın.')
}
{
  // 100: Çıkış from a card at the card's time — same calls as istisna/api.ts.
  const satir = { bilet_id: 'b1', plaka: '59Y1115', giris_at: 'g', cikis_at: 'c', ucret_kurus: 15000, asim: false }
  const s = sahte({
    'rpc:istisna_cikis_onizle': [satir],
    'rpc:istisna_cikis': [{ ucret_kurus: 15000, indirim_kurus: 0, tahsil_kurus: 15000 }],
  })
  esit('kart önizleme', await I.kartCikisOnizle(s, 'i5', '59 y 1115', PLAKA), [satir])
  esit('kart önizleme gövdesi', s.kayit[0], ['rpc:istisna_cikis_onizle', { p_istisna_id: 'i5', p_plaka: '59Y1115' }])
  esit('kart önizleme boş', await I.kartCikisOnizle(sahte({ 'rpc:istisna_cikis_onizle': null }), 'i5', '59Y1115', PLAKA), [])
  esit('kart önizleme boş plaka', await I.kartCikisOnizle(sahte(), 'i5', '  ', PLAKA), [])
  const r = await I.kartCikis(s, { istisnaId: 'i5', biletId: 'b1', plaka: '59Y1115', yontem: 'NAKIT', tahsil: true })
  esit('kart çıkış sonucu', r, { ucret_kurus: 15000, indirim_kurus: 0, tahsil_kurus: 15000 })
  esit('kart çıkış gövdesi', s.kayit[1], ['rpc:istisna_cikis', {
    p_istisna_id: 'i5', p_bilet_id: 'b1', p_plaka: '59Y1115', p_odeme_yontemi: 'NAKIT', p_tahsil: true,
    p_ucret_override_kurus: null, p_sebep: null, p_ucretsiz_sebep: null, p_ucretsiz_not: null,
  }])
  await I.kartCikis(s, { istisnaId: 'i5', biletId: 'b1', plaka: '59Y1115', yontem: null, tahsil: false })
  esit('kart sadece çıkış', s.kayit[2][1].p_tahsil, false)
  await I.kartCikis(s, {
    istisnaId: 'i5', biletId: 'b1', plaka: '59Y1115', yontem: null, tahsil: true,
    elle: { kurus: 9000, sebep: ' müşteri ' },
  })
  esit('kart elle ücret', [s.kayit[3][1].p_ucret_override_kurus, s.kayit[3][1].p_sebep], [9000, 'müşteri'])
  await I.kartCikis(s, {
    istisnaId: 'i5', biletId: 'b1', plaka: '59Y1115', yontem: null, tahsil: false,
    ucretsiz: { sebep: 'POLIS', not: ' ekip ' },
  })
  esit('kart ücretsiz', [s.kayit[4][1].p_tahsil, s.kayit[4][1].p_ucretsiz_sebep, s.kayit[4][1].p_ucretsiz_not], [false, 'POLIS', 'ekip'])
  esit('kart çıkış sonuçsuz', await hata(I.kartCikis(sahte({ 'rpc:istisna_cikis': [] }), { istisnaId: 'i5', biletId: 'b1', plaka: 'x', yontem: null, tahsil: true })), 'Çıkış sonucu alınamadı.')
}

// --- Abonman ---------------------------------------------------------------------------
{
  const s = sahte({ 'sec:abonmanlar': [{ id: 'a1' }], 'sec:tahsilatlar': [] })
  await A.abonmanlar(s)
  esit('abonman listesi', s.kayit[0], ['sec:abonmanlar', 'select=*&order=bitis.asc'])
  esit('abonman', await A.abonmanAl(s, 'a1'), { id: 'a1' })
  esit('abonman sorgusu', s.kayit[1][1], 'select=*&id=eq.a1')
  esit('abonman yok', await hata(A.abonmanAl(sahte({ 'sec:abonmanlar': [] }), 'a1')), 'Abonman bulunamadı.')
  await A.abonmanTahsilatlari(s, 'a1')
  esit('abonman tahsilatları', s.kayit[2][1], 'select=*&abonman_id=eq.a1&order=created_at.desc')
}
{
  const s = sahte({})
  esit('tutar 0', await hata(A.abonmanTahsil(s, { id: 'a1', yontem: 'NAKIT', tutar: 0, yenile: true })), 'Tutar girin.')
  await A.abonmanTahsil(s, { id: 'a1', yontem: 'HAVALE', tutar: 150000, yenile: false })
  esit('abonman tahsil', s.kayit, [['rpc:abonman_tahsil', { p_abonman_id: 'a1', p_yontem: 'HAVALE', p_tutar_kurus: 150000, p_yenile: false }]])
}

// --- Çıkış fişi: number first, then lines ---------------------------------------------------
{
  const Y = {
    fis: { tl: formatTL, saat: formatSaat, tam: formatTam, ucretsizEtiket, plaka: formatPlaka },
    girisFisi,
    cikisFisi,
    sureMetni,
    fisTahminSecenekleri,
    parcala,
    kademeAraliklari,
  }
  const BILET = {
    id: ID, plaka: '34ABC123', giris_at: '2026-11-28T08:00:00.000Z', cikis_at: '2026-11-28T10:00:00.000Z',
    ucret_kurus: 15000, indirim_kurus: 0, puan_kullanilan: 0, tahsil_kurus: 15000, odeme_yontemi: 'NAKIT',
    abonman_id: null, yikama_kurus: null, anlasma_kurus: null, anlasma_bitis: null, ucretsiz_sebep: null,
  }
  const OTOPARK = { ad: 'Merkez Otopark' }
  const simdi = () => '2026-11-28T10:01:00.000Z'
  const s = sahte({ 'rpc:fis_basildi': 1 })
  const satirlar = await cikisFisiBas(s, { bilet: BILET, otopark: OTOPARK }, simdi, Y)
  esit('çıkış önce numara', s.kayit[0], ['rpc:fis_basildi', { p_bilet_id: ID, p_tur: 'CIKIS', p_tahmin_dk: null }])
  esit('çıkış satırları', satirlar, cikisFisi({ otopark: OTOPARK, bilet: BILET, basim: 1, basimAt: simdi() }, Y.fis))
  const r = sahte({ 'rpc:fis_basildi': new Error('Önce ödeme toplayın.') })
  esit('çıkış numarası alınamazsa basılmaz', await hata(cikisFisiBas(r, { bilet: BILET, otopark: OTOPARK }, simdi, Y)), 'Önce ödeme toplayın.')
}

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
