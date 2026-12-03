// Giriş fişi türleri (094, sahip 29.11): Belirsiz / Peşin Ödeme / Anlaşmalı.
//
//   node tests/girisModu.check.mjs
//
// Gerçek dosyayı içe aktarır (girisModu.ts yalnızca `import type` kullanır).
// Sunucu (giris_fisi_bas) her basımın ayarını saklar; uygulama aynı biçimi
// kurar ki "aynı ayarla yeniden basım" uyarısı sunucuyla aynı karara varsın.
import assert from 'node:assert/strict'
import { formatTL } from '../src/lib/money.ts'
import { sureMetni } from '../src/features/fis/fisIcerik.ts'
import {
  ayarFarki,
  ayniAyar,
  baslangicSecimi,
  fisAyari,
  onizlemeBileti,
  pesinDegisir,
  rpcGirdisi,
  secimEksigi,
  yikamaTuruCagrisi,
} from '../src/features/fis/girisModu.ts'

const Y = { sure: sureMetni, tl: formatTL }
const ist = (s) => new Date(`${s}:00+03:00`).toISOString()

const BOS = {
  mod: 'BELIRSIZ',
  dakika: null,
  anlasmaKurus: null,
  anlasmaSaat: null,
  yikama: false,
  buyukYikama: false,
  ticari: false,
  ticariFiste: true,
  pesin: false,
  yontem: null,
}

// ------------------------------------------------------------ fisAyari ---
// Sunucunun jsonb_build_object'iyle aynı alanlar; moda ait olmayan değerler null.
assert.deepEqual(fisAyari({ ...BOS, dakika: 240, anlasmaKurus: 5, yontem: 'NAKIT', yikama: true }), {
  mod: 'BELIRSIZ',
  dakika: null,
  anlasma_kurus: null,
  anlasma_saat: null,
  yikama: true,
  ticari: false,
  ticari_fiste: null,
  pesin_yontem: null,
})
assert.deepEqual(
  fisAyari({ ...BOS, mod: 'PESIN', dakika: 240, ticari: true, ticariFiste: false, yontem: 'NAKIT', anlasmaKurus: 9 }),
  {
    mod: 'PESIN',
    dakika: 240,
    anlasma_kurus: null,
    anlasma_saat: null,
    yikama: false,
    ticari: true,
    ticari_fiste: false,
    pesin_yontem: 'NAKIT',
  },
)
// Anlaşmalı: ticari yok (093); "Peşin ödendi" kapalıysa yöntem gönderilmez.
assert.deepEqual(
  fisAyari({ ...BOS, mod: 'ANLASMALI', anlasmaKurus: 50000, anlasmaSaat: 48, ticari: true, yontem: 'HAVALE', pesin: false }),
  {
    mod: 'ANLASMALI',
    dakika: null,
    anlasma_kurus: 50000,
    anlasma_saat: 48,
    yikama: false,
    ticari: false,
    ticari_fiste: null,
    pesin_yontem: null,
  },
)
assert.equal(fisAyari({ ...BOS, mod: 'ANLASMALI', anlasmaKurus: 1, anlasmaSaat: 1, pesin: true, yontem: 'HAVALE' }).pesin_yontem, 'HAVALE')

// ------------------------------------------------------------ ayniAyar ---
{
  const a = fisAyari({ ...BOS, mod: 'PESIN', dakika: 240, yontem: 'NAKIT' })
  assert.equal(ayniAyar(a, { ...a }), true)
  // Sunucudan gelen jsonb'nin anahtar sırası farklı olabilir.
  const tersten = Object.fromEntries(Object.entries(a).reverse())
  assert.equal(ayniAyar(tersten, a), true)
  assert.equal(ayniAyar(a, { ...a, dakika: 480 }), false)
  assert.equal(ayniAyar(null, a), false)
  assert.equal(ayniAyar(undefined, a), false)
}

// ------------------------------------------------------------ ayarFarki ---
{
  const once = fisAyari({ ...BOS, mod: 'PESIN', dakika: 240, yontem: 'NAKIT' })
  assert.equal(ayarFarki(once, fisAyari({ ...BOS, mod: 'PESIN', dakika: 480, yontem: 'NAKIT' }), Y), 'süre 4 sa → 8 sa')
  assert.equal(
    ayarFarki(once, fisAyari({ ...BOS, mod: 'PESIN', dakika: 240, yontem: 'KREDI_KARTI', yikama: true }), Y),
    'oto yıkama eklendi, ödeme Nakit → Kredi kartı',
  )
  assert.equal(ayarFarki(once, fisAyari(BOS), Y), 'Peşin Ödeme → Belirsiz, peşin ödeme kaldırıldı')
  const an = fisAyari({ ...BOS, mod: 'ANLASMALI', anlasmaKurus: 50000, anlasmaSaat: 48 })
  assert.equal(
    ayarFarki(an, fisAyari({ ...BOS, mod: 'ANLASMALI', anlasmaKurus: 60000, anlasmaSaat: 24, pesin: true, yontem: 'HAVALE' }), Y),
    'anlaşma 500 ₺ → 600 ₺, süre 2 gün → 1 gün, peşin ödeme: Havale',
  )
  const ti = fisAyari({ ...BOS, ticari: true, ticariFiste: true })
  assert.equal(ayarFarki(ti, fisAyari({ ...BOS, ticari: true, ticariFiste: false }), Y), 'büyük araç fişte gizlenecek')
  assert.equal(ayarFarki(ti, fisAyari(BOS), Y), 'büyük araç kaldırıldı')
}

// --------------------------------------------------------- pesinDegisir ---
// Önceki peşin ödeme iptal edilip yenisi yazılacak mı (sunucunun para kararı).
{
  const once = fisAyari({ ...BOS, mod: 'PESIN', dakika: 240, ticari: true, yontem: 'NAKIT' })
  assert.equal(pesinDegisir(once, fisAyari({ ...BOS, mod: 'PESIN', dakika: 240, ticari: true, ticariFiste: false, yontem: 'NAKIT' })), false)
  assert.equal(pesinDegisir(once, fisAyari({ ...BOS, mod: 'PESIN', dakika: 480, ticari: true, yontem: 'NAKIT' })), true)
  assert.equal(pesinDegisir(once, fisAyari({ ...BOS, mod: 'PESIN', dakika: 240, ticari: true, yontem: 'HAVALE' })), true)
  assert.equal(pesinDegisir(once, fisAyari(BOS)), true)
  // Peşin yoktu: iptal edilecek bir şey yok.
  assert.equal(pesinDegisir(fisAyari(BOS), fisAyari({ ...BOS, mod: 'PESIN', dakika: 240, yontem: 'NAKIT' })), false)
  assert.equal(pesinDegisir(null, fisAyari(BOS)), false)
  // Anlaşmalı peşinde yalnızca süre değişirse tutar aynı (anlaşma + yıkama).
  const an = fisAyari({ ...BOS, mod: 'ANLASMALI', anlasmaKurus: 50000, anlasmaSaat: 48, pesin: true, yontem: 'HAVALE' })
  assert.equal(pesinDegisir(an, { ...an, anlasma_saat: 24 }), false)
  assert.equal(pesinDegisir(an, { ...an, anlasma_kurus: 40000 }), true)
}

// --------------------------------------------------------- secimEksigi ---
assert.equal(secimEksigi(BOS), null)
assert.equal(secimEksigi({ ...BOS, mod: 'PESIN', yontem: 'NAKIT' }), 'Peşin ödeme için süre seçin.')
assert.equal(secimEksigi({ ...BOS, mod: 'PESIN', dakika: 240 }), 'Ödeme yöntemi seçin.')
assert.equal(secimEksigi({ ...BOS, mod: 'PESIN', dakika: 240, yontem: 'NAKIT' }), null)
assert.equal(secimEksigi({ ...BOS, mod: 'ANLASMALI', anlasmaSaat: 24 }), 'Anlaşma fiyatı girin.')
assert.equal(secimEksigi({ ...BOS, mod: 'ANLASMALI', anlasmaKurus: 50000 }), 'Anlaşma süresi 1 saat ile 90 gün arasında olmalı.')
assert.equal(secimEksigi({ ...BOS, mod: 'ANLASMALI', anlasmaKurus: 50000, anlasmaSaat: 2161 }), 'Anlaşma süresi 1 saat ile 90 gün arasında olmalı.')
assert.equal(secimEksigi({ ...BOS, mod: 'ANLASMALI', anlasmaKurus: 50000, anlasmaSaat: 24, pesin: true }), 'Ödeme yöntemi seçin.')
assert.equal(secimEksigi({ ...BOS, mod: 'ANLASMALI', anlasmaKurus: 50000, anlasmaSaat: 24 }), null)

// ------------------------------------------------------------ rpcGirdisi ---
assert.deepEqual(rpcGirdisi('b1', { ...BOS, mod: 'PESIN', dakika: 240, yikama: true, ticari: true, ticariFiste: false, yontem: 'NAKIT' }), {
  p_bilet_id: 'b1',
  p_mod: 'PESIN',
  p_dakika: 240,
  p_anlasma_kurus: null,
  p_anlasma_saat: null,
  p_yikama: true,
  p_ticari: true,
  p_ticari_fiste: false,
  p_pesin_yontem: 'NAKIT',
})
assert.deepEqual(rpcGirdisi('b1', { ...BOS, mod: 'ANLASMALI', anlasmaKurus: 50000, anlasmaSaat: 48, ticari: true, yontem: 'HAVALE' }), {
  p_bilet_id: 'b1',
  p_mod: 'ANLASMALI',
  p_dakika: null,
  p_anlasma_kurus: 50000,
  p_anlasma_saat: 48,
  p_yikama: false,
  p_ticari: false,
  p_ticari_fiste: true,
  p_pesin_yontem: null,
})

// ------------------------------------------------------- baslangicSecimi ---
// Ekran biletin şu anki hâlinden açılır: hemen basmak "aynı ayar" olur.
const BILET = {
  giris_at: ist('2026-11-28T14:05'),
  giris_modu: null,
  anlasma_kurus: null,
  anlasma_bitis: null,
  yikama_kurus: null,
  ticari_kurus: null,
  ticari_fiste: true,
  pesin_kurus: null,
  pesin_yontem: null,
}
assert.deepEqual(baslangicSecimi(BILET), BOS)
assert.deepEqual(
  baslangicSecimi({
    ...BILET,
    giris_modu: 'PESIN',
    anlasma_kurus: 20000,
    anlasma_bitis: ist('2026-11-28T18:05'),
    yikama_kurus: 15000,
    ticari_kurus: 10000,
    ticari_fiste: false,
    pesin_kurus: 45000,
    pesin_yontem: 'NAKIT',
  }),
  { ...BOS, mod: 'PESIN', dakika: 240, yikama: true, ticari: true, ticariFiste: false, pesin: true, yontem: 'NAKIT' },
)
assert.deepEqual(
  baslangicSecimi({ ...BILET, giris_modu: 'ANLASMALI', anlasma_kurus: 50000, anlasma_bitis: ist('2026-11-30T14:05') }),
  { ...BOS, mod: 'ANLASMALI', anlasmaKurus: 50000, anlasmaSaat: 48 },
)
// 080'in Tahsilat'tan eklenen anlaşması (mod yok) Anlaşmalı sayılır.
assert.equal(baslangicSecimi({ ...BILET, anlasma_kurus: 30000, anlasma_bitis: ist('2026-11-28T18:05') }).mod, 'ANLASMALI')

// --------------------------------------------------------- onizlemeBileti ---
// Önizleme seçimlerden kurulan bilettir; fiyatlar sunucudan (aralık) ve
// tariften (yıkama / ticari) gelir. Bilette kilitli fiyat varsa o kalır.
{
  const F = { parkKurus: 20000, yikamaKurus: 15000, ticariKurus: 10000 }
  const p = onizlemeBileti(BILET, { ...BOS, mod: 'PESIN', dakika: 240, yikama: true, ticari: true, ticariFiste: false, yontem: 'NAKIT' }, F)
  assert.equal(p.giris_modu, 'PESIN')
  assert.equal(p.anlasma_kurus, 20000)
  assert.equal(p.anlasma_bitis, ist('2026-11-28T18:05'))
  assert.equal(p.yikama_kurus, 15000)
  assert.equal(p.ticari_kurus, 10000)
  assert.equal(p.ticari_fiste, false)
  assert.equal(p.pesin_yontem, 'NAKIT')
  assert.equal(p.pesin_kurus, 45000)

  // Yöntem seçilmeden: ödendi yazmaz.
  const y = onizlemeBileti(BILET, { ...BOS, mod: 'PESIN', dakika: 240 }, F)
  assert.equal(y.pesin_yontem, null)
  assert.equal(y.pesin_kurus, null)

  // Kilitli yıkama fiyatı (078) korunur.
  const k = onizlemeBileti({ ...BILET, yikama_kurus: 12000 }, { ...BOS, yikama: true }, F)
  assert.equal(k.yikama_kurus, 12000)

  // Anlaşmalı: ticari eklenmez; peşin = anlaşma + yıkama.
  const a = onizlemeBileti(BILET, { ...BOS, mod: 'ANLASMALI', anlasmaKurus: 50000, anlasmaSaat: 48, yikama: true, ticari: true, pesin: true, yontem: 'HAVALE' }, F)
  assert.equal(a.ticari_kurus, null)
  assert.equal(a.anlasma_bitis, ist('2026-11-30T14:05'))
  assert.equal(a.pesin_kurus, 65000)

  // Belirsiz: süre ve para yok.
  const b = onizlemeBileti({ ...BILET, anlasma_kurus: 1, anlasma_bitis: ist('2026-11-28T15:05'), pesin_kurus: 1, pesin_yontem: 'NAKIT' }, { ...BOS, yikama: true }, F)
  assert.equal(b.anlasma_kurus, null)
  assert.equal(b.anlasma_bitis, null)
  assert.equal(b.pesin_kurus, null)
  assert.equal(b.pesin_yontem, null)

  // Aralık fiyatı henüz gelmediyse Peşin önizlemesi fiyatsız (null) — sahte sayı yok.
  const n = onizlemeBileti(BILET, { ...BOS, mod: 'PESIN', dakika: 240, yontem: 'NAKIT' }, { ...F, parkKurus: null })
  assert.equal(n.anlasma_kurus, null)
}

// ---------------------------------------------- 113: Büyük oto yıkama ---
// Sahip 03.12: fişte iki yıkama anahtarı (biri açılınca öteki kapanır).
// Fiyat biletteki kilitli fiyattır, tür değişirse tarifenin o türü.
{
  const F = { parkKurus: 20000, yikamaKurus: 15000, ticariKurus: 10000, buyukYikamaKurus: 25000 }
  // Biletteki büyük yıkamadan açılır.
  assert.equal(baslangicSecimi({ ...BILET, yikama_kurus: 25000, yikama_buyuk: true }).buyukYikama, true)
  assert.equal(baslangicSecimi({ ...BILET, yikama_kurus: 15000, yikama_buyuk: false }).buyukYikama, false)
  // Önizleme: büyük seçilince tarifenin büyük fiyatı; peşine sayılır.
  const p = onizlemeBileti(BILET, { ...BOS, mod: 'PESIN', dakika: 240, yikama: true, buyukYikama: true, yontem: 'NAKIT' }, F)
  assert.equal(p.yikama_kurus, 25000)
  assert.equal(p.yikama_buyuk, true)
  assert.equal(p.pesin_kurus, 45000)
  // Bilette büyük kilitliyse o kalır; normale geçince normalin fiyatı.
  const k = onizlemeBileti({ ...BILET, yikama_kurus: 22000, yikama_buyuk: true }, { ...BOS, yikama: true, buyukYikama: true }, F)
  assert.equal(k.yikama_kurus, 22000)
  const n = onizlemeBileti({ ...BILET, yikama_kurus: 22000, yikama_buyuk: true }, { ...BOS, yikama: true }, F)
  assert.equal(n.yikama_kurus, 15000)
  assert.equal(n.yikama_buyuk, false)
  // Yıkama kapalıysa büyük de yok.
  assert.equal(onizlemeBileti(BILET, { ...BOS, buyukYikama: true }, F).yikama_buyuk, false)
  // Fişten önce yapılacak çağrı: tür değişirse ya da büyük yeni açılırsa.
  assert.deepEqual(yikamaTuruCagrisi(BILET, { ...BOS, yikama: true, buyukYikama: true }), { rpc: 'bilet_buyuk_yikama', acik: true })
  assert.deepEqual(
    yikamaTuruCagrisi({ ...BILET, yikama_kurus: 15000, yikama_buyuk: false }, { ...BOS, yikama: true, buyukYikama: true }),
    { rpc: 'bilet_buyuk_yikama', acik: true },
  )
  assert.deepEqual(
    yikamaTuruCagrisi({ ...BILET, yikama_kurus: 25000, yikama_buyuk: true }, { ...BOS, yikama: true }),
    { rpc: 'bilet_yikama', acik: true },
  )
  assert.equal(yikamaTuruCagrisi({ ...BILET, yikama_kurus: 25000, yikama_buyuk: true }, { ...BOS, yikama: true, buyukYikama: true }), null)
  assert.equal(yikamaTuruCagrisi(BILET, { ...BOS, yikama: true }), null)
  assert.equal(yikamaTuruCagrisi({ ...BILET, yikama_kurus: 25000, yikama_buyuk: true }, BOS), null)
}

console.log('girisModu.check: tamam')
