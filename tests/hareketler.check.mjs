// Sorunlu olaylar › Hareketler (sahip 05.12, 119).
//
//   node tests/hareketler.check.mjs
//
// Gerçek dosyayı içe aktarır. İptal et en fazla üç uyarı sorar: fiş basılmış,
// tahsilat alınmış, ve her zaman "emin misiniz". Kart her değişikliği
// "eski → yeni" satırlarıyla gösterir; değişmeyen kısım yazılmaz.
import { geriAlUyarilari, hareketSatirlari, hareketSebebi } from '../src/features/sorunlu/hareketler.ts'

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

// --- uyarılar: sıra hep FIS, TAHSILAT, EMIN ------------------------------
esit('uyarı yok → yalnız emin', geriAlUyarilari({ fis_var: false, tahsilat_var: false }), ['EMIN'])
esit('fiş', geriAlUyarilari({ fis_var: true, tahsilat_var: false }), ['FIS', 'EMIN'])
esit('tahsilat', geriAlUyarilari({ fis_var: false, tahsilat_var: true }), ['TAHSILAT', 'EMIN'])
esit('ikisi', geriAlUyarilari({ fis_var: true, tahsilat_var: true }), ['FIS', 'TAHSILAT', 'EMIN'])

// --- satırlar --------------------------------------------------------------
const f = {
  tl: (k) => `${k / 100} TL`,
  saat: (iso) => `S(${iso})`,
  odeme: (y) => ({ NAKIT: 'Nakit', KART: 'Kart' })[y] ?? y,
}

esit(
  'otopark, büyük araç ile',
  hareketSatirlari('OTOPARK', { acik: false, ticari_kurus: 10000, yikama_kurus: 15000, once: {} }, f),
  [
    { k: 'Otopark ücreti', v: 'Alınır → Kaldırıldı' },
    { k: 'Büyük araç', v: 'Var → Yok' },
    { k: 'Oto yıkama', v: '150 TL' },
  ],
)
esit(
  'otopark, yalın',
  hareketSatirlari('OTOPARK', { acik: false, ticari_kurus: null, yikama_kurus: 15000, once: {} }, f),
  [
    { k: 'Otopark ücreti', v: 'Alınır → Kaldırıldı' },
    { k: 'Oto yıkama', v: '150 TL' },
  ],
)
esit(
  'anlaşma ilk',
  hareketSatirlari('ANLASMA', { kurus: 60000, saat: 72, bitis: 'B', onceki_kurus: null, once: {} }, f),
  [
    { k: 'Anlaşma', v: 'Yok → 600 TL' },
    { k: 'Bitiş', v: 'S(B)' },
  ],
)
esit(
  'anlaşma değişti',
  hareketSatirlari('ANLASMA', { kurus: 50000, saat: 24, bitis: 'B', onceki_kurus: 60000, once: {} }, f),
  [
    { k: 'Anlaşma', v: '600 TL → 500 TL' },
    { k: 'Bitiş', v: 'S(B)' },
  ],
)
esit(
  'ücret, tarifeden',
  hareketSatirlari('UCRET', { kurus: 5000, sebep: 'x', hesaplanan: 20000, onceki_kurus: null, once: {} }, f),
  [{ k: 'Ücret', v: 'Tarife 200 TL → 50 TL' }],
)
esit(
  'ücret, elle olandan',
  hareketSatirlari('UCRET', { kurus: 5000, sebep: 'x', hesaplanan: 20000, onceki_kurus: 8000, once: {} }, f),
  [{ k: 'Ücret', v: '80 TL → 50 TL' }],
)
const eski = { ucret: 20000, tahsil: 20000, yontem: 'NAKIT', yikama: null, buyuk: false, ticari: null, cikis: 'C1' }
esit(
  'çıkış: yalnız değişenler',
  hareketSatirlari(
    'CIKIS',
    {
      sebep: 'Saat yanlış',
      eski,
      yeni: { ucret: 35000, tahsil: 35000, yontem: 'KART', yikama: 15000, buyuk: true, ticari: 10000, cikis: 'C2', elle: false },
      once: {},
    },
    f,
  ),
  [
    { k: 'Çıkış', v: 'S(C1) → S(C2)' },
    { k: 'Ücret', v: '200 TL → 350 TL' },
    { k: 'Oto yıkama', v: 'Yok → Büyük' },
    { k: 'Büyük araç', v: 'Yok → Var' },
    { k: 'Ödeme', v: 'Nakit → Kart' },
  ],
)
esit(
  'çıkış: elle ücret, başka değişiklik yok',
  hareketSatirlari(
    'CIKIS',
    { sebep: 's', eski, yeni: { ...eski, ucret: 10000, tahsil: 10000, elle: true }, once: {} },
    f,
  ),
  [{ k: 'Ücret (elle)', v: '200 TL → 100 TL' }],
)
esit(
  'çıkış: yöntem null ise eski kalır',
  hareketSatirlari('CIKIS', { sebep: 's', eski, yeni: { ...eski, yontem: null, yikama: 12000 }, once: {} }, f),
  [{ k: 'Oto yıkama', v: 'Yok → Var' }],
)
esit('bozuk detay boş', hareketSatirlari('CIKIS', { once: {} }, f), [])
esit('bilinmeyen tür boş', hareketSatirlari('X', { once: {} }, f), [])

esit('sebep ücret', hareketSebebi({ sebep: 'Müşteri itirazı' }), 'Müşteri itirazı')
esit('sebep yok', hareketSebebi({ acik: false }), null)
esit('sebep boşluk', hareketSebebi({ sebep: '  ' }), null)

console.log(`hareketler: ${gecen} geçti, ${kalan} kaldı`)
if (kalan) process.exit(1)
