// Çıkışı düzelt (095, sahip 29.11): yanlış basılan çıkışın ödeme yöntemi ve
// oto yıkama / ticari araç düzeltmesi.
//
//   node tests/duzelt.check.mjs
//
// Gerçek dosyayı içe aktarır (duzelt.ts yalnızca `import type` kullanır).
// Parayı sunucu hesaplar (bilet_cikis_duzelt_onizle); bunlar yalnızca ekranın
// başlangıç seçimini, "Düzelt" düğmesinin neden kapalı olduğunu ve özeti
// kurar — sunucunun reddedeceği bir isteği göndermemek için.
import assert from 'node:assert/strict'
import { formatTL } from '../src/lib/money.ts'
import { parseTLToKurus } from '../src/lib/money.ts'
import { istanbulYerel, yereldenISO } from '../src/features/gise/degistir.ts'
import {
  baslangicDuzeltme,
  duzeltmeEksigi,
  duzeltmeGirdisi,
  duzeltmeOzeti,
  ticariSecilebilir,
} from '../src/features/gise/duzelt.ts'

const BILET = {
  durum: 'KAPALI',
  ucret_kurus: 40000,
  indirim_kurus: 0,
  tahsil_kurus: 40000,
  odeme_yontemi: 'NAKIT',
  yikama_kurus: null,
  ticari_kurus: null,
  abonman_id: null,
  anlasma_kurus: null,
  giris_modu: null,
  pesin_kurus: null,
}
const b = (x = {}) => ({ ...BILET, ...x })
const on = (eski, yeni, ucret = yeni) => ({ ucret_kurus: ucret, cikista_eski: eski, cikista_yeni: yeni })

// --- ticariSecilebilir: 093 / 094 kuralı (sunucunun bilet_cikis_duzelt_hesap'ı gibi)
assert.equal(ticariSecilebilir(b()), true)
assert.equal(ticariSecilebilir(b({ abonman_id: 'a1' })), false, 'abonmanda ticari yok')
assert.equal(ticariSecilebilir(b({ anlasma_kurus: 50000 })), false, 'elle anlaşmada ticari yok')
assert.equal(ticariSecilebilir(b({ anlasma_kurus: 50000, giris_modu: 'ANLASMALI' })), false)
assert.equal(ticariSecilebilir(b({ anlasma_kurus: 50000, giris_modu: 'PESIN' })), true, 'Peşin modunda var')
assert.equal(ticariSecilebilir(b({ misafir_kurus: 5000 })), false, 'misafirde ticari yok (097)')
assert.equal(ticariSecilebilir(b({ misafir_kurus: 0 })), false, '0 TL misafirde de ticari yok')
assert.equal(baslangicDuzeltme(b({ misafir_kurus: 5000, ticari_kurus: 10000 })).ticari, false)

// --- baslangicDuzeltme: biletteki hizmetler açık; yöntem her seferinde boştan (sahip 23.11)
// 114: ücret boş (hesaplanan), çıkış saati null (aynı); 113: yıkamanın türü.
const BOS = { yikama: false, buyukYikama: false, ticari: false, yontem: null, sebep: '', ucret: '', cikis: null }
assert.deepEqual(baslangicDuzeltme(b()), BOS)
assert.deepEqual(baslangicDuzeltme(b({ yikama_kurus: 15000, ticari_kurus: 10000 })), {
  ...BOS,
  yikama: true,
  ticari: true,
})
assert.deepEqual(baslangicDuzeltme(b({ yikama_kurus: 25000, yikama_buyuk: true })), { ...BOS, yikama: true, buyukYikama: true })
// Sayılmayan (anlaşmadaki) ticari açık gösterilmez — sunucu da öyle sayar.
assert.equal(baslangicDuzeltme(b({ ticari_kurus: 10000, anlasma_kurus: 50000 })).ticari, false)

// --- duzeltmeEksigi
const S = (x = {}) => ({ ...baslangicDuzeltme(b()), ...x })
assert.equal(duzeltmeEksigi(b(), S({ yontem: 'KREDI_KARTI', sebep: 'Yanlış' }), null), 'Tutar hesaplanıyor.')
// Çıkışta para varken yöntem gerekir.
assert.equal(duzeltmeEksigi(b(), S({ sebep: 'Yanlış' }), on(40000, 40000)), 'Ödeme yöntemi seçin.')
// Aynı yöntem, aynı hizmetler → değişiklik yok.
assert.equal(
  duzeltmeEksigi(b(), S({ yontem: 'NAKIT', sebep: 'Yanlış' }), on(40000, 40000)),
  'Değişiklik yok.',
)
// Yöntem değişti ama sebep yok.
assert.equal(duzeltmeEksigi(b(), S({ yontem: 'KREDI_KARTI' }), on(40000, 40000)), 'Sebep yazın.')
assert.equal(duzeltmeEksigi(b(), S({ yontem: 'KREDI_KARTI', sebep: '   ' }), on(40000, 40000)), 'Sebep yazın.')
assert.equal(duzeltmeEksigi(b(), S({ yontem: 'KREDI_KARTI', sebep: 'Kartla ödedi' }), on(40000, 40000)), null)
// Yıkama eklendi, aynı yöntem: tutar değiştiği için değişiklik var.
assert.equal(
  duzeltmeEksigi(b(), S({ yikama: true, yontem: 'NAKIT', sebep: 'Yıkama unutuldu' }), on(40000, 55000)),
  null,
)
// Çıkışta para yoksa (abonman, ya da peşin hepsini karşılıyor) yöntem istenmez.
const ab = b({ abonman_id: 'a1', ucret_kurus: 0, tahsil_kurus: 0, odeme_yontemi: null, yikama_kurus: 15000 })
assert.equal(duzeltmeEksigi(ab, { ...baslangicDuzeltme(ab), yikama: false, sebep: 'Yanlış' }, on(15000, 0)), null)
assert.equal(
  duzeltmeEksigi(ab, { ...baslangicDuzeltme(ab), sebep: 'Yanlış' }, on(15000, 15000)),
  'Ödeme yöntemi seçin.',
)
// Hiçbir şey değişmedi ve çıkışta para yok → değişiklik yok (yöntem sorulmaz).
const ab0 = b({ abonman_id: 'a1', ucret_kurus: 0, tahsil_kurus: 0, odeme_yontemi: null })
assert.equal(duzeltmeEksigi(ab0, { ...baslangicDuzeltme(ab0), sebep: 'x' }, on(0, 0)), 'Değişiklik yok.')

// --- duzeltmeOzeti: Yeni toplam · Önceki · Fark
assert.deepEqual(duzeltmeOzeti(b(), on(40000, 55000), formatTL), [
  { etiket: 'Yeni toplam', deger: '550 ₺' },
  { etiket: 'Önceki', deger: '400 ₺' },
  { etiket: 'Fark', deger: '+150 ₺' },
])
assert.deepEqual(duzeltmeOzeti(b({ yikama_kurus: 15000 }), on(40000, 25000), formatTL)[2], {
  etiket: 'Fark',
  deger: '-150 ₺',
})
assert.deepEqual(duzeltmeOzeti(b(), on(40000, 40000), formatTL)[2], { etiket: 'Fark', deger: '0 ₺' })

// ------------------------------------------------------------------ 114
// Çıkış saati ve elle ücret (sahip 03.12). Saat İstanbul'da yazılır; çıkışın
// kendi dakikası "aynı" sayılır (saniyesi olduğu için ISO'su farklıdır).
const AR = { istanbulYerel, yereldenISO, parseTLToKurus }
const KB = b({ giris_at: '2026-12-03T06:00:00.000Z', cikis_at: '2026-12-03T10:30:27.000Z' })
const SIMDI = new Date('2026-12-03T12:00:00.000Z')
const G = (x) => duzeltmeGirdisi(KB, { ...baslangicDuzeltme(KB), ...x }, AR, SIMDI)
assert.deepEqual(G({}), { hata: null, ucretKurus: null, cikisISO: null })
assert.deepEqual(G({ cikis: '2026-12-03T13:30' }), { hata: null, ucretKurus: null, cikisISO: null }, 'çıkışın kendi dakikası aynı')
assert.deepEqual(G({ cikis: '2026-12-03T11:15' }), { hata: null, ucretKurus: null, cikisISO: '2026-12-03T08:15:00.000Z' })
assert.equal(G({ cikis: '2026-12-03T08:59' }).hata, 'Çıkış girişten önce olamaz.')
assert.equal(G({ cikis: '2026-12-03T09:00' }).hata, 'Çıkış girişten önce olamaz.', 'girişle aynı dakika da olmaz')
assert.equal(G({ cikis: '2026-12-03T15:01' }).hata, 'Çıkış saati ileride olamaz.')
assert.equal(G({ cikis: '2026-02-30T10:00' }).hata, 'Geçerli bir çıkış saati girin.')
assert.equal(G({ cikis: '' }).hata, 'Geçerli bir çıkış saati girin.')
assert.deepEqual(G({ ucret: '250' }), { hata: null, ucretKurus: 25000, cikisISO: null })
assert.deepEqual(G({ ucret: '0' }), { hata: null, ucretKurus: 0, cikisISO: null }, '0 ₺ yazılabilir')
assert.deepEqual(G({ ucret: '  ' }), { hata: null, ucretKurus: null, cikisISO: null }, 'boş = hesaplanan')
assert.equal(G({ ucret: 'abc' }).hata, 'Geçerli bir ücret yazın.')

// duzeltmeEksigi: girdi hatası önce; saat ya da elle ücret değişiklik sayılır.
const SK = (x = {}) => ({ ...baslangicDuzeltme(KB), ...x })
assert.equal(duzeltmeEksigi(KB, SK({ cikis: '2026-12-03T08:00' }), null, G({ cikis: '2026-12-03T08:00' })), 'Çıkış girişten önce olamaz.')
assert.equal(
  duzeltmeEksigi(KB, SK({ yontem: 'NAKIT', sebep: 'Saat yanlış', cikis: '2026-12-03T11:15' }), on(40000, 40000), G({ cikis: '2026-12-03T11:15' })),
  null,
  'yalnızca saat değişti: tutar aynı olsa da değişiklik var',
)
assert.equal(
  duzeltmeEksigi(KB, SK({ yontem: 'NAKIT', sebep: 'Anlaşıldı', ucret: '400' }), on(40000, 40000), G({ ucret: '400' })),
  null,
  'elle ücret yazıldı: aynı tutar olsa da değişiklik var',
)
assert.equal(duzeltmeEksigi(KB, SK({ yontem: 'NAKIT', sebep: 'x' }), on(40000, 40000), G({})), 'Değişiklik yok.')
// 113: yıkamanın türü değişti → değişiklik.
const YB = b({ yikama_kurus: 15000 })
assert.equal(
  duzeltmeEksigi(YB, { ...baslangicDuzeltme(YB), buyukYikama: true, yontem: 'NAKIT', sebep: 'Büyüktü' }, on(40000, 40000)),
  null,
)
// Yıkama kapalıyken büyük seçimi değişiklik sayılmaz.
assert.equal(
  duzeltmeEksigi(b(), { ...baslangicDuzeltme(b()), buyukYikama: true, yontem: 'NAKIT', sebep: 'x' }, on(40000, 40000)),
  'Değişiklik yok.',
)

console.log('duzelt.check: tamam')
