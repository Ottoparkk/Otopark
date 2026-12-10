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
import { formatTLFis } from '../src/lib/money.ts'
import { readFileSync } from 'node:fs'
import { formatSaat, formatTam } from '../src/lib/dates.ts'
import { ucretsizEtiket } from '../src/lib/ucretsiz.ts'
import { formatPlaka } from '../src/lib/plaka.ts'
import { girisFisi, cikisFisi, sureMetni } from '../src/features/fis/fisIcerik.ts'
import { fisAdaylari, fisYazdirir } from '../src/features/fis/fisIste.ts'

const araclar = { tl: formatTLFis, saat: formatSaat, tam: formatTam, ucretsizEtiket, plaka: formatPlaka }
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
const YOK = ['Fiş no', 'Atatürk', 'Tel:', 'İlk saat', 'Sonraki', 'Ücretsiz', 'Günlük', 'Sabit', 'gerçek süreye']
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
  // Sahip 10.12: QR yalnızca sunucu kod verince (giris_fisi_qr, 125); kodsuz basımda yok.
  assert.ok(!s.some((x) => x.t === 'qr'), 'kodsuz giriş fişinde QR olmamalı')
  assert.ok(!m.includes('TEKRAR BASIM'))
  assert.ok(!m.includes('Tahmini'))
  assert.ok(!m.includes('Hesaplanan'))
  assert.ok(!m.includes(' TL'), 'önceden belirlenmiş ücret yokken fişte para yazmaz')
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
  assert.ok(m.includes('Oto yıkama | 150 TL'), m)
  assert.ok(m.includes('Büyük araç | 100 TL'), m)
  assert.ok(!m.includes('TOPLAM') && !m.includes('ÖDENDİ') && !m.includes('bitişi'), m)
  const gizli = metin(girisFisi({ otopark, bilet: { ...b, ticari_fiste: false }, basimAt }, araclar))
  assert.ok(!gizli.includes('Büyük araç'), gizli)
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
  assert.ok(m.includes('Park ücreti (4 sa) | 200 TL'), m)
  assert.ok(m.includes('Büyük araç | 100 TL'), m)
  assert.ok(m.includes('Oto yıkama | 150 TL'), m)
  assert.ok(m.indexOf('Park ücreti') < m.indexOf('Büyük araç') && m.indexOf('Büyük araç') < m.indexOf('Oto yıkama'), m)
  assert.ok(m.includes('Süre bitişi | 18:05'), m)
  assert.ok(s.some((x) => x.t === 'satir' && x.sol === 'TOPLAM' && x.sag === '450 TL' && x.kalin), m)
  assert.ok(s.some((x) => x.t === 'baslik' && x.metin === 'NAKİT ÖDENDİ'), m)
  assert.ok(!m.includes('Anlaşma'), m)

  const gizli = metin(girisFisi({ otopark, bilet: { ...p, ticari_fiste: false }, basimAt }, araclar))
  assert.ok(gizli.includes('Park ücreti (4 sa) | 300 TL') && !gizli.includes('Büyük araç'), gizli)
  assert.ok(gizli.includes('TOPLAM | 450 TL'), gizli)

  assert.ok(metin(girisFisi({ otopark, bilet: { ...p, pesin_yontem: 'KREDI_KARTI' }, basimAt }, araclar)).includes('KREDİ KARTI ÖDENDİ'))
  assert.ok(metin(girisFisi({ otopark, bilet: { ...p, pesin_yontem: 'HAVALE' }, basimAt }, araclar)).includes('HAVALE ÖDENDİ'))

  // Yöntem seçilmeden önizleme: TOPLAM var, ödendi yok.
  const once = metin(girisFisi({ otopark, bilet: { ...p, pesin_kurus: null, pesin_yontem: null }, basimAt }, araclar))
  assert.ok(once.includes('TOPLAM | 450 TL') && !once.includes('ÖDENDİ'), once)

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
  assert.ok(m.includes('Anlaşmalı fiyat | 500 TL'), m)
  assert.ok(m.includes('Anlaşma bitişi | 30.11.2026 14:05'), m)
  assert.ok(m.includes('Oto yıkama | 150 TL'), m)
  assert.ok(m.includes('TOPLAM | 650 TL'), m)
  assert.ok(!m.includes('Büyük araç') && !m.includes('ÖDENDİ'), m)
  const odendi = metin(girisFisi({ otopark, bilet: { ...a, pesin_kurus: 65000, pesin_yontem: 'HAVALE' }, basimAt }, araclar))
  assert.ok(odendi.includes('HAVALE ÖDENDİ'), odendi)
}

// --------------------------------------------- giriş fişi: yıkama, anlaşma
{
  const b = { ...temel, yikama_kurus: 15000, anlasma_kurus: 30000, anlasma_bitis: ist('2026-11-28T18:00') }
  const m = metin(girisFisi({ otopark, bilet: b, basimAt }, araclar))
  yokMu(m, 'anlaşmalı giriş')
  assert.ok(m.includes('Oto yıkama | 150 TL'))
  assert.ok(m.includes('Anlaşmalı fiyat | 300 TL'))
  assert.ok(m.includes('Anlaşma bitişi | 18:00'))
}

// ------------------------------------------------------- giriş fişi: abonman
{
  const m = metin(girisFisi({ otopark, bilet: { ...temel, abonman_id: 'ab-1' }, basimAt }, araclar))
  yokMu(m, 'abonman giriş')
  assert.ok(m.includes('Abonman | Ücret alınmaz'))
}

// ------------------------------------------- 097 misafir: sabit ücret, 0 TL (02.12: "Sabit ücret" satırı)
{
  const m = metin(girisFisi({ otopark, bilet: { ...temel, misafir_kurus: 5000 }, basimAt }, araclar))
  // 02.12: the Sabit ücretli's own line is allowed; every other banned word
  // (tariff "Sabit" included) is still checked.
  yokMu(m.replace('Sabit ücret | 50 TL', ''), 'sabit ücretli giriş')
  assert.ok(m.includes('Sabit ücret | 50 TL'), m)
  assert.ok(!m.includes('TOPLAM'), 'yalnızca sabit ücrette toplam satırı gereksiz')
  const my = metin(girisFisi({ otopark, bilet: { ...temel, misafir_kurus: 5000, yikama_kurus: 15000 }, basimAt }, araclar))
  assert.ok(my.includes('Sabit ücret | 50 TL') && my.includes('Oto yıkama | 150 TL'), my)
  assert.ok(my.includes('TOPLAM | 200 TL'), my)
  const m0 = metin(girisFisi({ otopark, bilet: { ...temel, misafir_kurus: 0 }, basimAt }, araclar))
  assert.ok(m0.includes('Misafir | Ücret alınmaz'), m0)

  const kapali = { ...temel, cikis_at: ist('2026-11-28T16:12') }
  const c = { ...kapali, misafir_kurus: 5000, ucret_kurus: 20000, yikama_kurus: 15000, tahsil_kurus: 20000, odeme_yontemi: 'NAKIT' }
  const mc = metin(cikisFisi({ otopark, bilet: c, basimAt }, araclar))
  assert.ok(mc.includes('Sabit ücret | 50 TL'), mc)
  assert.ok(!mc.includes('Park ücreti'), mc)
  assert.ok(mc.includes('Oto yıkama | 150 TL') && mc.includes('TOPLAM | 200 TL'), mc)
  const mc0 = metin(cikisFisi({ otopark, bilet: { ...kapali, misafir_kurus: 0 }, basimAt }, araclar))
  assert.ok(mc0.includes('Misafir | Ücret alınmaz') && mc0.includes('TOPLAM | 0 TL'), mc0)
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
  // 109 (sahip 02.12): "Mali değeri yoktur" artık her fişin son satırı (aşağıda).
  assert.ok(!m.includes('Fiş no'), 'çıkış fişinde Fiş no olmamalı (sahip 29.11)')
  assert.ok(m.includes('ÇIKIŞ FİŞİ'))
  assert.ok(s.some((x) => x.t === 'buyuk' && x.metin === '34 ABC 123'))
  assert.ok(m.includes('Giriş | 28.11.2026 14:05'))
  assert.ok(m.includes('Çıkış | 28.11.2026 16:12'))
  assert.ok(m.includes('Süre | 2 sa 7 dk'))
  assert.ok(m.includes('Park ücreti | 200 TL'))
  assert.ok(m.includes('Oto yıkama | 150 TL'))
  assert.ok(m.includes('Puan indirimi | -20 TL'))
  assert.ok(s.some((x) => x.t === 'satir' && x.sol === 'TOPLAM' && x.sag === '330 TL' && x.kalin))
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
  assert.ok(m.includes('TOPLAM | 0 TL'))
  assert.ok(!m.includes('ÖDENDİ'))
  assert.ok(!m.includes('Ödeme |'))

  const m2 = metin(cikisFisi({ otopark, bilet: { ...kapali, abonman_id: 'ab-1' }, basimAt }, araclar))
  assert.ok(m2.includes('Abonman | Ücret alınmaz'))
  assert.ok(m2.includes('TOPLAM | 0 TL'))

  // Ücretsiz süre içinde çıkış: 0 ₺, ödeme satırı yok.
  const m3 = metin(cikisFisi({ otopark, bilet: kapali, basimAt }, araclar))
  assert.ok(m3.includes('TOPLAM | 0 TL'))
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
  assert.ok(m.includes('Park ücreti | 200 TL') && m.includes('Büyük araç | 100 TL') && m.includes('Oto yıkama | 150 TL'), m)
  assert.ok(m.includes('TOPLAM | 450 TL'), m)
  assert.ok(m.includes('Peşin (Nakit) | 450 TL'), m)
  assert.ok(!m.includes('Çıkışta') && !m.includes('Ödeme |'), m)
  assert.ok(m.includes('ÖDENDİ'), m)
  // Ticari satırı fişte gizliyse çıkışta da park ücretine katılır.
  const g = metin(cikisFisi({ otopark, bilet: { ...c, ticari_fiste: false }, basimAt }, araclar))
  assert.ok(g.includes('Park ücreti | 300 TL') && !g.includes('Büyük araç'), g)
  // Fazla süre eklendi, kalan çıkışta kartla alındı.
  const f = metin(
    cikisFisi({ otopark, bilet: { ...c, ucret_kurus: 53000, tahsil_kurus: 53000, odeme_yontemi: 'KREDI_KARTI' }, basimAt }, araclar),
  )
  assert.ok(f.includes('Park ücreti | 280 TL') && f.includes('TOPLAM | 530 TL'), f)
  assert.ok(f.includes('Peşin (Nakit) | 450 TL') && f.includes('Çıkışta (Kredi kartı) | 80 TL'), f)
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
  assert.ok(m.includes('Büyük araç | 100 TL'), m)
  assert.ok(m.indexOf('Büyük araç') > m.indexOf('Oto yıkama'), 'ticari yıkamanın altında olmalı')
  // Anlaşmada ve abonmanda alınmaz: satır yok.
  const ma = metin(girisFisi({ otopark, bilet: { ...temel, ticari_kurus: 10000, anlasma_kurus: 30000 }, basimAt }, araclar))
  assert.ok(!ma.includes('Büyük araç'), ma)
  const mb = metin(girisFisi({ otopark, bilet: { ...temel, ticari_kurus: 10000, abonman_id: 'ab' }, basimAt }, araclar))
  assert.ok(!mb.includes('Büyük araç'), mb)

  // Çıkış fişi: park ücreti ticari ve yıkama olmadan, sonra ikisi ayrı satır.
  const c = { ...temel, cikis_at: ist('2026-11-28T16:12'), ucret_kurus: 45000, yikama_kurus: 15000, ticari_kurus: 10000, tahsil_kurus: 45000, odeme_yontemi: 'NAKIT' }
  const mc = metin(cikisFisi({ otopark, bilet: c, basimAt }, araclar))
  assert.ok(mc.includes('Park ücreti | 200 TL'), mc)
  assert.ok(mc.includes('Büyük araç | 100 TL'), mc)
  assert.ok(mc.includes('Oto yıkama | 150 TL'), mc)
  assert.ok(mc.indexOf('Büyük araç') < mc.indexOf('Oto yıkama'), 'çıkışta ticari yıkamanın üstünde')
  // Anlaşmalı biletin ücreti anlaşmadır: ticari satırı yok, park ücreti bölünmez.
  const ca = { ...c, ucret_kurus: 30000, yikama_kurus: null, anlasma_kurus: 30000, tahsil_kurus: 30000 }
  const mca = metin(cikisFisi({ otopark, bilet: ca, basimAt }, araclar))
  assert.ok(mca.includes('Park ücreti | 300 TL') && !mca.includes('Büyük araç'), mca)
}

// ------------------------------------------- otopark ücreti kalkmış (108)
// Sahip 02.12: yalnızca yıkama ödenir — Park ücreti ve Büyük araç satırı yok.
{
  const b = {
    ...temel,
    cikis_at: ist('2026-11-28T16:12'),
    ucret_kurus: 15000,
    yikama_kurus: 15000,
    tahsil_kurus: 15000,
    odeme_yontemi: 'NAKIT',
    otopark_kapali_at: ist('2026-11-28T15:00'),
  }
  const m = metin(cikisFisi({ otopark, bilet: b, basimAt }, araclar))
  assert.ok(!m.includes('Park ücreti') && !m.includes('Büyük araç'), m)
  assert.ok(m.includes('Oto yıkama | 150 TL') && m.includes('TOPLAM | 150 TL'), m)
  const ms = metin(cikisFisi({ otopark, bilet: { ...b, misafir_kurus: 5000 }, basimAt }, araclar))
  assert.ok(!ms.includes('Sabit ücret') && ms.includes('Oto yıkama | 150 TL'), ms)
}

// ------------------- 109 (sahip 02.12): fişte "TL", en altta "Mali değeri yoktur"
{
  assert.equal(formatTLFis(15000), '150 TL')
  assert.equal(formatTLFis(15050), '150,50 TL')
  assert.equal(formatTLFis(0), '0 TL')
  const g = girisFisi({ otopark, bilet: temel, basim: 1, basimAt }, araclar)
  const c = cikisFisi({ otopark, bilet: { ...temel, cikis_at: ist('2026-11-28T16:12'), ucret_kurus: 20000, tahsil_kurus: 20000, odeme_yontemi: 'NAKIT' }, basimAt }, araclar)
  for (const [ad, s] of [['giriş', g], ['çıkış', c]]) {
    const son = s[s.length - 1]
    assert.deepEqual(son, { t: 'alt', metin: 'Mali değeri yoktur' }, ad + ' fişinin son satırı')
    assert.ok(!metin(s).includes('₺'), ad + ' fişinde ₺ olmamalı')
  }
  // Both screens hand the fiş the TL formatter, not formatTL.
  for (const f of ['src/features/fis/FisSayfasi.tsx', 'terminal/src/ekranlar/Fis.tsx']) {
    const kod = readFileSync(new URL('../' + f, import.meta.url), 'utf8')
    assert.ok(/tl: formatTLFis/.test(kod) && !/tl: formatTL,/.test(kod), f + ' fişe formatTLFis vermeli')
  }
}

// ------------------------------------------ 113: Büyük oto yıkama = "Oto yıkama"
// Sahip 03.12: fişte fark yok — büyük yıkama da "Oto yıkama" satırıyla,
// kendi fiyatıyla basılır; "Büyük oto yıkama" fişte hiç geçmez.
{
  const b = { ...temel, giris_modu: 'BELIRSIZ', yikama_kurus: 25000, yikama_buyuk: true }
  const m = metin(girisFisi({ otopark, bilet: b, basimAt }, araclar))
  assert.ok(m.includes('Oto yıkama | 250 TL'), m)
  assert.ok(!m.includes('Büyük oto') && !m.includes('Büyük yıkama'), m)
  const c = { ...temel, cikis_at: ist('2026-11-28T16:12'), ucret_kurus: 45000, yikama_kurus: 25000, yikama_buyuk: true, tahsil_kurus: 45000, odeme_yontemi: 'NAKIT' }
  const mc = metin(cikisFisi({ otopark, bilet: c, basimAt }, araclar))
  assert.ok(mc.includes('Oto yıkama | 250 TL'), mc)
  assert.ok(!mc.includes('Büyük oto') && !mc.includes('Büyük yıkama'), mc)
}

// ------------------------------------------- 125: Giriş fişi QR (sahip 10.12)
// Terminal okutunca bilet açılır. QR yalnızca giriş fişinde, metnin altında,
// "Basım" satırından önce; içinde yalnızca kod (plaka, saat yok). Her modda.
{
  const KOD = 'OT1:0123456789ABCDEF0123456789ABCDEF'
  const modlar = [
    temel,
    { ...temel, abonman_id: 'a1' },
    { ...temel, misafir_kurus: 0 },
    { ...temel, misafir_kurus: 5000, yikama_kurus: 15000 },
    { ...temel, giris_modu: 'PESIN', anlasma_kurus: 20000, anlasma_bitis: ist('2026-11-28T16:05'), pesin_kurus: 20000, pesin_yontem: 'NAKIT' },
    { ...temel, giris_modu: 'ANLASMALI', anlasma_kurus: 30000, anlasma_bitis: ist('2026-11-29T14:05') },
    { ...temel, giris_modu: 'BELIRSIZ', yikama_kurus: 15000 },
  ]
  for (const b of modlar) {
    const s = girisFisi({ otopark, bilet: b, basimAt, qr: KOD }, araclar)
    const qr = s.filter((x) => x.t === 'qr')
    assert.deepEqual(qr, [{ t: 'qr', veri: KOD }], `QR bir kez, yalnızca kod: ${JSON.stringify(b)}`)
    const i = s.findIndex((x) => x.t === 'qr')
    assert.equal(s[i + 1].t, 'alt', 'QR sonrası Basım')
    assert.ok(s[i + 1].metin.startsWith('Basım'), 'QR Basım satırından hemen önce')
    assert.equal(s[i - 1].t, 'cizgi', 'QR çizginin altında')
    assert.deepEqual(s.filter((x) => x.t !== 'qr'), girisFisi({ otopark, bilet: b, basimAt }, araclar), 'QR başka satırı değiştirmez')
    assert.ok(!metin(s.filter((x) => x.t !== 'qr')).includes(KOD), 'kod metin olarak basılmaz')
  }
  const bos = girisFisi({ otopark, bilet: temel, basimAt, qr: null }, araclar)
  assert.ok(!bos.some((x) => x.t === 'qr'), 'qr null → QR yok')
  const c = { ...temel, cikis_at: ist('2026-11-28T16:12'), ucret_kurus: 45000, tahsil_kurus: 45000, odeme_yontemi: 'NAKIT' }
  assert.ok(!cikisFisi({ otopark, bilet: c, basimAt, qr: KOD }, araclar).some((x) => x.t === 'qr'), 'çıkış fişinde QR yok')
}

console.log('fis.check: tamam')
