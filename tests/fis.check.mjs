// Fiş içeriği (088) — giriş ve çıkış fişinin satırları.
//
//   node tests/fis.check.mjs
//   TZ=UTC node tests/fis.check.mjs
//
// Gerçek dosyayı içe aktarır. fisIcerik.ts çalışma zamanında hiçbir şey içe
// aktarmaz; para ve saat biçimleyicileri ona parametre olarak verilir —
// burada da GERÇEKLERİ veriliyor. Sahip 28.11: fişte süre/tolerans yazmaz
// ("No grace on the fiş"), mali değeri yoktur. Sahip 29.11: "TEKRAR BASIM"
// iki fişten de kalktı; giriş fişi Belirsiz / Peşin Ödeme / Anlaşmalı (094).
import assert from 'node:assert/strict'
import { formatTL } from '../src/lib/money.ts'
import { formatSaat, formatTam } from '../src/lib/dates.ts'
import { ucretsizEtiket } from '../src/lib/ucretsiz.ts'
import { formatPlaka } from '../src/lib/plaka.ts'
import { girisFisi, cikisFisi, sureMetni } from '../src/features/fis/fisIcerik.ts'
import { fisAdaylari, fisYazdirir } from '../src/features/fis/fisIste.ts'

const araclar = { tl: formatTL, saat: formatSaat, tam: formatTam, ucretsizEtiket, plaka: formatPlaka }
const otopark = { ad: 'Merkez Otopark', adres: 'Atatürk Cd. 1', telefon: '0212 000 00 00' }
const ist = (s) => new Date(`${s}:00+03:00`).toISOString()

const temel = {
  id: '1a2b3c4d-0000-4000-8000-000000000001',
  plaka: '34ABC123',
  giris_at: ist('2026-11-28T14:05'),
  cikis_at: null,
  ucret_kurus: 0,
  indirim_kurus: 0,
  puan_kullanilan: 0,
  tahsil_kurus: 0,
  odeme_yontemi: null,
  abonman_id: null,
  yikama_kurus: null,
  ticari_kurus: null,
  anlasma_kurus: null,
  anlasma_bitis: null,
  ucretsiz_sebep: null,
  giris_modu: null,
  ticari_fiste: true,
  pesin_kurus: null,
  pesin_yontem: null,
}
const basimAt = ist('2026-11-28T14:06')

/** Bütün satırlar düz metin, alt alta — "fişte yazıyor mu?" için. */
function metin(satirlar) {
  return satirlar
    .map((s) => {
      switch (s.t) {
        case 'satir':
          return `${s.sol} | ${s.sag}`
        case 'cizgi':
          return '---'
        default:
          return s.metin
      }
    })
    .join('\n')
}
const HER_FISTE = ['Merkez Otopark']
// Sahip 28.11: fişte adres ve telefon yok; önceden belirlenmiş bir ücret
// yoksa fiyat bilgisi (tarife, ücretsiz süre) yok; "gerçek süreye göre"
// satırı yok. Süre/tolerans hiçbir fişte yazmaz.
// Sahip 29.11: Fiş no yok — hiçbir ekran onunla bilet aramıyor (plaka arar).
const YOK = ['Fiş no', 'Mali değeri', 'Atatürk', 'Tel:', 'İlk saat', 'Sonraki', 'Ücretsiz', 'Günlük', 'Sabit', 'gerçek süreye']
const TOLERANS = /tolerans|içinde çık|dk içinde|süreniz|çıkış süresi/i
function yokMu(m, yer) {
  for (const x of YOK) assert.ok(!m.includes(x), `${yer} fişinde olmamalı: ${x}`)
  assert.ok(!TOLERANS.test(m), `${yer} fişinde süre/tolerans yazıyor`)
}

// ---------------------------------------------------------------- yardımcılar
assert.equal(sureMetni(0), '0 dk')
assert.equal(sureMetni(45), '45 dk')
assert.equal(sureMetni(120), '2 sa')
assert.equal(sureMetni(127), '2 sa 7 dk')
assert.equal(sureMetni(1440 + 185), '1 gün 3 sa 5 dk')

// ------------------------------------------------------ giriş fişi, tahminsiz
{
  const s = girisFisi({ otopark, bilet: temel, basimAt }, araclar)
  const m = metin(s)
  for (const x of HER_FISTE) assert.ok(m.includes(x), `giriş fişinde yok: ${x}`)
  yokMu(m, 'giriş')
  assert.ok(m.includes('GİRİŞ FİŞİ'))
  assert.ok(s.some((x) => x.t === 'buyuk' && x.metin === '34 ABC 123'), 'plaka büyük yazılmalı')
  assert.ok(m.includes('Giriş | 28.11.2026 14:05'))
  // Sahip 28.11: QR yok (taranmadığı sürece işe yaramıyor, kâğıt yiyor).
  assert.ok(!s.some((x) => x.t === 'qr'), 'giriş fişinde QR olmamalı')
  assert.ok(!m.includes('TEKRAR BASIM'))
  assert.ok(!m.includes('Tahmini'))
  assert.ok(!m.includes('Hesaplanan'))
  assert.ok(!m.includes('₺'), 'önceden belirlenmiş ücret yokken fişte para yazmaz')
}

// ------------------------------- giriş fişi yeniden basılınca TEKRAR yazmaz
// Sahip 29.11: aynı ayarla yeniden basım yalnızca ekranda uyarılır, fişe yazılmaz.
{
  const m = metin(girisFisi({ otopark, bilet: temel, basim: 2, basimAt }, araclar))
  assert.ok(!m.includes('TEKRAR'), m)
  assert.ok(!m.includes('Tahmini') && !m.includes('Hesaplanan'), 'tahmin satırı Peşin Ödeme ile değişti')
}

// ------------------------------------------------------ giriş fişi: Belirsiz
// Süre yok; yalnızca yıkama ve (fişte gösterilsin denirse) ticari araç.
{
  const b = { ...temel, giris_modu: 'BELIRSIZ', yikama_kurus: 15000, ticari_kurus: 10000 }
  const m = metin(girisFisi({ otopark, bilet: b, basimAt }, araclar))
  yokMu(m, 'belirsiz giriş')
  assert.ok(m.includes('Oto yıkama | 150 ₺'), m)
  assert.ok(m.includes('Ticari araç | 100 ₺'), m)
  assert.ok(!m.includes('TOPLAM') && !m.includes('ÖDENDİ') && !m.includes('bitişi'), m)
  const gizli = metin(girisFisi({ otopark, bilet: { ...b, ticari_fiste: false }, basimAt }, araclar))
  assert.ok(!gizli.includes('Ticari'), gizli)
}

// --------------------------------------------------- giriş fişi: Peşin Ödeme
// Aralığın fiyatı, ticari (isteğe bağlı satır), yıkama, süre bitişi, TOPLAM,
// "NAKİT ÖDENDİ". Ticari satırı gizliyse tutarı park ücretine katılır.
{
  const p = {
    ...temel,
    giris_modu: 'PESIN',
    anlasma_kurus: 20000,
    anlasma_bitis: ist('2026-11-28T18:05'),
    yikama_kurus: 15000,
    ticari_kurus: 10000,
    pesin_kurus: 45000,
    pesin_yontem: 'NAKIT',
  }
  const s = girisFisi({ otopark, bilet: p, basimAt }, araclar)
  const m = metin(s)
  yokMu(m, 'peşin giriş')
  assert.ok(m.includes('Park ücreti (4 sa) | 200 ₺'), m)
  assert.ok(m.includes('Ticari araç | 100 ₺'), m)
  assert.ok(m.includes('Oto yıkama | 150 ₺'), m)
  assert.ok(m.indexOf('Park ücreti') < m.indexOf('Ticari araç') && m.indexOf('Ticari araç') < m.indexOf('Oto yıkama'), m)
  assert.ok(m.includes('Süre bitişi | 18:05'), m)
  assert.ok(s.some((x) => x.t === 'satir' && x.sol === 'TOPLAM' && x.sag === '450 ₺' && x.kalin), m)
  assert.ok(s.some((x) => x.t === 'baslik' && x.metin === 'NAKİT ÖDENDİ'), m)
  assert.ok(!m.includes('Anlaşma'), m)

  const gizli = metin(girisFisi({ otopark, bilet: { ...p, ticari_fiste: false }, basimAt }, araclar))
  assert.ok(gizli.includes('Park ücreti (4 sa) | 300 ₺') && !gizli.includes('Ticari'), gizli)
  assert.ok(gizli.includes('TOPLAM | 450 ₺'), gizli)

  assert.ok(metin(girisFisi({ otopark, bilet: { ...p, pesin_yontem: 'KREDI_KARTI' }, basimAt }, araclar)).includes('KREDİ KARTI ÖDENDİ'))
  assert.ok(metin(girisFisi({ otopark, bilet: { ...p, pesin_yontem: 'HAVALE' }, basimAt }, araclar)).includes('HAVALE ÖDENDİ'))

  // Yöntem seçilmeden önizleme: TOPLAM var, ödendi yok.
  const once = metin(girisFisi({ otopark, bilet: { ...p, pesin_kurus: null, pesin_yontem: null }, basimAt }, araclar))
  assert.ok(once.includes('TOPLAM | 450 ₺') && !once.includes('ÖDENDİ'), once)

  // 24 saatlik aralık ertesi güne düşer: tarih de yazar.
  const uzun = metin(girisFisi({ otopark, bilet: { ...p, anlasma_bitis: ist('2026-11-29T14:05') }, basimAt }, araclar))
  assert.ok(uzun.includes('Park ücreti (1 gün)') && uzun.includes('Süre bitişi | 29.11.2026 14:05'), uzun)

  // Aralık fiyatı henüz yoksa (önizleme) park satırı ve TOPLAM yazmaz.
  const fiyatsiz = metin(girisFisi({ otopark, bilet: { ...p, anlasma_kurus: null }, basimAt }, araclar))
  assert.ok(!fiyatsiz.includes('Park ücreti') && !fiyatsiz.includes('TOPLAM'), fiyatsiz)
}

// ----------------------------------------------------- giriş fişi: Anlaşmalı
{
  const a = { ...temel, giris_modu: 'ANLASMALI', anlasma_kurus: 50000, anlasma_bitis: ist('2026-11-30T14:05'), yikama_kurus: 15000, ticari_kurus: 10000 }
  const m = metin(girisFisi({ otopark, bilet: a, basimAt }, araclar))
  yokMu(m, 'anlaşmalı giriş')
  assert.ok(m.includes('Anlaşmalı fiyat | 500 ₺'), m)
  assert.ok(m.includes('Anlaşma bitişi | 30.11.2026 14:05'), m)
  assert.ok(m.includes('Oto yıkama | 150 ₺'), m)
  assert.ok(m.includes('TOPLAM | 650 ₺'), m)
  assert.ok(!m.includes('Ticari') && !m.includes('ÖDENDİ'), m)
  const odendi = metin(girisFisi({ otopark, bilet: { ...a, pesin_kurus: 65000, pesin_yontem: 'HAVALE' }, basimAt }, araclar))
  assert.ok(odendi.includes('HAVALE ÖDENDİ'), odendi)
}

// --------------------------------------------- giriş fişi: yıkama, anlaşma
{
  const b = { ...temel, yikama_kurus: 15000, anlasma_kurus: 30000, anlasma_bitis: ist('2026-11-28T18:00') }
  const m = metin(girisFisi({ otopark, bilet: b, basimAt }, araclar))
  yokMu(m, 'anlaşmalı giriş')
  assert.ok(m.includes('Oto yıkama | 150 ₺'))
  assert.ok(m.includes('Anlaşmalı fiyat | 300 ₺'))
  assert.ok(m.includes('Anlaşma bitişi | 18:00'))
}

// ------------------------------------------------------- giriş fişi: abonman
{
  const m = metin(girisFisi({ otopark, bilet: { ...temel, abonman_id: 'ab-1' }, basimAt }, araclar))
  yokMu(m, 'abonman giriş')
  assert.ok(m.includes('Abonman | Ücret alınmaz'))
}

// ------------------------------------------- 097 misafir: sabit ücret, 0 TL
{
  const m = metin(girisFisi({ otopark, bilet: { ...temel, misafir_kurus: 5000 }, basimAt }, araclar))
  yokMu(m, 'misafir giriş')
  assert.ok(m.includes('Misafir ücreti | 50 ₺'), m)
  assert.ok(!m.includes('TOPLAM'), 'yalnızca sabit ücrette toplam satırı gereksiz')
  const my = metin(girisFisi({ otopark, bilet: { ...temel, misafir_kurus: 5000, yikama_kurus: 15000 }, basimAt }, araclar))
  assert.ok(my.includes('Misafir ücreti | 50 ₺') && my.includes('Oto yıkama | 150 ₺'), my)
  assert.ok(my.includes('TOPLAM | 200 ₺'), my)
  const m0 = metin(girisFisi({ otopark, bilet: { ...temel, misafir_kurus: 0 }, basimAt }, araclar))
  assert.ok(m0.includes('Misafir | Ücret alınmaz'), m0)

  const kapali = { ...temel, cikis_at: ist('2026-11-28T16:12') }
  const c = { ...kapali, misafir_kurus: 5000, ucret_kurus: 20000, yikama_kurus: 15000, tahsil_kurus: 20000, odeme_yontemi: 'NAKIT' }
  const mc = metin(cikisFisi({ otopark, bilet: c, basimAt }, araclar))
  assert.ok(mc.includes('Misafir ücreti | 50 ₺'), mc)
  assert.ok(!mc.includes('Park ücreti'), mc)
  assert.ok(mc.includes('Oto yıkama | 150 ₺') && mc.includes('TOPLAM | 200 ₺'), mc)
  const mc0 = metin(cikisFisi({ otopark, bilet: { ...kapali, misafir_kurus: 0 }, basimAt }, araclar))
  assert.ok(mc0.includes('Misafir | Ücret alınmaz') && mc0.includes('TOPLAM | 0 ₺'), mc0)
}

// ------------------------------------------------------- çıkış fişi, ödenmiş
{
  const b = {
    ...temel,
    cikis_at: ist('2026-11-28T16:12'),
    ucret_kurus: 35000,
    yikama_kurus: 15000,
    indirim_kurus: 2000,
    puan_kullanilan: 20,
    tahsil_kurus: 33000,
    odeme_yontemi: 'KREDI_KARTI',
  }
  const s = cikisFisi({ otopark, bilet: b, basimAt }, araclar)
  const m = metin(s)
  for (const x of HER_FISTE) assert.ok(m.includes(x), `çıkış fişinde yok: ${x}`)
  assert.ok(!m.includes('Atatürk') && !m.includes('Tel:'), 'çıkış fişinde adres/telefon olmamalı')
  assert.ok(!m.includes('Mali değeri'), 'çıkış fişinde "Mali değeri yoktur" olmamalı (sahip 28.11)')
  assert.ok(!m.includes('Fiş no'), 'çıkış fişinde Fiş no olmamalı (sahip 29.11)')
  assert.ok(m.includes('ÇIKIŞ FİŞİ'))
  assert.ok(s.some((x) => x.t === 'buyuk' && x.metin === '34 ABC 123'))
  assert.ok(m.includes('Giriş | 28.11.2026 14:05'))
  assert.ok(m.includes('Çıkış | 28.11.2026 16:12'))
  assert.ok(m.includes('Süre | 2 sa 7 dk'))
  assert.ok(m.includes('Park ücreti | 200 ₺'))
  assert.ok(m.includes('Oto yıkama | 150 ₺'))
  assert.ok(m.includes('Puan indirimi | -20 ₺'))
  assert.ok(s.some((x) => x.t === 'satir' && x.sol === 'TOPLAM' && x.sag === '330 ₺' && x.kalin))
  assert.ok(m.includes('Ödeme | Kredi kartı'))
  assert.ok(m.includes('ÖDENDİ'))
  assert.ok(!s.some((x) => x.t === 'qr'), 'çıkış fişinde QR olmamalı')
  assert.ok(!TOLERANS.test(m))
  assert.ok(!m.includes('TEKRAR BASIM'))
  // Sahip 29.11: yeniden basımda da "TEKRAR BASIM" yazmaz.
  assert.ok(!metin(cikisFisi({ otopark, bilet: b, basim: 3, basimAt }, araclar)).includes('TEKRAR'))
}

// ------------------------------------------- çıkış fişi: ücretsiz, abonman, 0
{
  const kapali = { ...temel, cikis_at: ist('2026-11-28T14:20') }
  const m = metin(
    cikisFisi({ otopark, bilet: { ...kapali, ucretsiz_sebep: 'POLIS' }, basimAt }, araclar),
  )
  assert.ok(m.includes('Ücretsiz çıkış | Polis / resmi araç'))
  assert.ok(m.includes('TOPLAM | 0 ₺'))
  assert.ok(!m.includes('ÖDENDİ'))
  assert.ok(!m.includes('Ödeme |'))

  const m2 = metin(cikisFisi({ otopark, bilet: { ...kapali, abonman_id: 'ab-1' }, basimAt }, araclar))
  assert.ok(m2.includes('Abonman | Ücret alınmaz'))
  assert.ok(m2.includes('TOPLAM | 0 ₺'))

  // Ücretsiz süre içinde çıkış: 0 ₺, ödeme satırı yok.
  const m3 = metin(cikisFisi({ otopark, bilet: kapali, basimAt }, araclar))
  assert.ok(m3.includes('TOPLAM | 0 ₺'))
  assert.ok(!m3.includes('Park ücreti'))
}

// ---------------------------------- borçlu ya da çıkmamış bilete çıkış fişi yok
// Sunucu (fis_basildi) zaten reddeder; içerik de kendi başına basmaz.
assert.throws(
  () =>
    cikisFisi(
      { otopark, bilet: { ...temel, cikis_at: ist('2026-11-28T16:12'), ucret_kurus: 20000 }, basimAt },
      araclar,
    ),
  /Önce ödeme toplayın/,
)
assert.throws(() => cikisFisi({ otopark, bilet: temel, basimAt }, araclar), /çıkış yaptıktan sonra/)
// 094: peşin ödenmiş, fazla süre eklenmiş, kalan alınmamış: yine borçlu.
assert.throws(
  () =>
    cikisFisi(
      {
        otopark,
        bilet: {
          ...temel,
          cikis_at: ist('2026-11-28T19:12'),
          ucret_kurus: 28000,
          tahsil_kurus: 20000,
          giris_modu: 'PESIN',
          anlasma_kurus: 20000,
          pesin_kurus: 20000,
          pesin_yontem: 'NAKIT',
          odeme_yontemi: 'NAKIT',
        },
        basimAt,
      },
      araclar,
    ),
  /Önce ödeme toplayın/,
)

// ------------------------------------------ çıkış fişi: peşin ödenmiş bilet (094)
{
  const c = {
    ...temel,
    cikis_at: ist('2026-11-28T17:40'),
    giris_modu: 'PESIN',
    anlasma_kurus: 20000,
    anlasma_bitis: ist('2026-11-28T18:05'),
    yikama_kurus: 15000,
    ticari_kurus: 10000,
    pesin_kurus: 45000,
    pesin_yontem: 'NAKIT',
    ucret_kurus: 45000,
    tahsil_kurus: 45000,
    odeme_yontemi: 'NAKIT',
  }
  const m = metin(cikisFisi({ otopark, bilet: c, basimAt }, araclar))
  // Peşin modunda ticari ücrete dahildir (093'ün anlaşma kuralının istisnası).
  assert.ok(m.includes('Park ücreti | 200 ₺') && m.includes('Ticari araç | 100 ₺') && m.includes('Oto yıkama | 150 ₺'), m)
  assert.ok(m.includes('TOPLAM | 450 ₺'), m)
  assert.ok(m.includes('Peşin (Nakit) | 450 ₺'), m)
  assert.ok(!m.includes('Çıkışta') && !m.includes('Ödeme |'), m)
  assert.ok(m.includes('ÖDENDİ'), m)
  // Ticari satırı fişte gizliyse çıkışta da park ücretine katılır.
  const g = metin(cikisFisi({ otopark, bilet: { ...c, ticari_fiste: false }, basimAt }, araclar))
  assert.ok(g.includes('Park ücreti | 300 ₺') && !g.includes('Ticari'), g)
  // Fazla süre eklendi, kalan çıkışta kartla alındı.
  const f = metin(
    cikisFisi({ otopark, bilet: { ...c, ucret_kurus: 53000, tahsil_kurus: 53000, odeme_yontemi: 'KREDI_KARTI' }, basimAt }, araclar),
  )
  assert.ok(f.includes('Park ücreti | 280 ₺') && f.includes('TOPLAM | 530 ₺'), f)
  assert.ok(f.includes('Peşin (Nakit) | 450 ₺') && f.includes('Çıkışta (Kredi kartı) | 80 ₺'), f)
}

// ------------------------------------- kim fiş basar (sahip 28.11): Personel
// P2'yi Personel kullanır; Yönetici'ye ve onaysız hesaba fiş düğmesi yok.
assert.equal(fisYazdirir({ rol: 'PERSONEL', durum: 'ACTIVE' }), true)
assert.equal(fisYazdirir({ rol: 'YONETICI', durum: 'ACTIVE' }), false)
assert.equal(fisYazdirir({ rol: 'PERSONEL', durum: 'DISABLED' }), false)
assert.equal(fisYazdirir({ rol: null, durum: 'PENDING' }), false)
assert.equal(fisYazdirir(null), false)

// ------------------------------------- 093 ticari araç (sahip 29.11)
{
  // Giriş fişi: Oto yıkama'nın altında "Ticari araç".
  const m = metin(girisFisi({ otopark, bilet: { ...temel, yikama_kurus: 15000, ticari_kurus: 10000 }, basimAt }, araclar))
  assert.ok(m.includes('Ticari araç | 100 ₺'), m)
  assert.ok(m.indexOf('Ticari araç') > m.indexOf('Oto yıkama'), 'ticari yıkamanın altında olmalı')
  // Anlaşmada ve abonmanda alınmaz: satır yok.
  const ma = metin(girisFisi({ otopark, bilet: { ...temel, ticari_kurus: 10000, anlasma_kurus: 30000 }, basimAt }, araclar))
  assert.ok(!ma.includes('Ticari araç'), ma)
  const mb = metin(girisFisi({ otopark, bilet: { ...temel, ticari_kurus: 10000, abonman_id: 'ab' }, basimAt }, araclar))
  assert.ok(!mb.includes('Ticari araç'), mb)

  // Çıkış fişi: park ücreti ticari ve yıkama olmadan, sonra ikisi ayrı satır.
  const c = { ...temel, cikis_at: ist('2026-11-28T16:12'), ucret_kurus: 45000, yikama_kurus: 15000, ticari_kurus: 10000, tahsil_kurus: 45000, odeme_yontemi: 'NAKIT' }
  const mc = metin(cikisFisi({ otopark, bilet: c, basimAt }, araclar))
  assert.ok(mc.includes('Park ücreti | 200 ₺'), mc)
  assert.ok(mc.includes('Ticari araç | 100 ₺'), mc)
  assert.ok(mc.includes('Oto yıkama | 150 ₺'), mc)
  assert.ok(mc.indexOf('Ticari araç') < mc.indexOf('Oto yıkama'), 'çıkışta ticari yıkamanın üstünde')
  // Anlaşmalı biletin ücreti anlaşmadır: ticari satırı yok, park ücreti bölünmez.
  const ca = { ...c, ucret_kurus: 30000, yikama_kurus: null, anlasma_kurus: 30000, tahsil_kurus: 30000 }
  const mca = metin(cikisFisi({ otopark, bilet: ca, basimAt }, araclar))
  assert.ok(mca.includes('Park ücreti | 300 ₺') && !mca.includes('Ticari araç'), mca)
}

console.log('fis.check: tamam')
