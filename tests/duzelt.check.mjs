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
import {
  baslangicDuzeltme,
  duzeltmeEksigi,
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
assert.deepEqual(baslangicDuzeltme(b()), { yikama: false, ticari: false, yontem: null, sebep: '' })
assert.deepEqual(baslangicDuzeltme(b({ yikama_kurus: 15000, ticari_kurus: 10000 })), {
  yikama: true,
  ticari: true,
  yontem: null,
  sebep: '',
})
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

console.log('duzelt.check: tamam')
