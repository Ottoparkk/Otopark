// Misafir listesi (097, sahip 29.11): sabit ücretli plakalar, A–Z, arama,
// ücret metni, form doğrulaması ve hata metni.
//
//   node tests/misafirListe.check.mjs
//
// Gerçek dosyayı içe aktarır; features/misafir/liste.ts yalnızca `import type`
// kullanır, yardımcılar (plaka, para, telefon) argümanla verilir.
import assert from 'node:assert/strict'
import { formatTL, parseTLToKurus } from '../src/lib/money.ts'
import { normalizePlaka, plakaGecerli } from '../src/lib/plaka.ts'
import { normalizeTel, telGonderilebilir } from '../src/lib/telefon.ts'
import {
  misafirAra,
  misafirEtiketi,
  misafirGirdisi,
  misafirHataMetni,
  misafirSekmesi,
  misafirSirala,
  misafirTuru,
  misafirUcretMetni,
} from '../src/features/misafir/liste.ts'

const m = (plaka, ad = '', ucret = 5000) => ({
  id: plaka, plaka, musteri_ad: ad, musteri_tel: null, ucret_kurus: ucret,
  notlar: null, olusturan: null, created_at: '2026-11-29T10:00:00Z',
})

// --- A–Z: plakaya göre; liste değişmez (kopya döner).
const ham = [m('35BBT810'), m('06ABC12'), m('34ZZ99'), m('34AB123')]
assert.deepEqual(misafirSirala(ham).map((x) => x.plaka), ['06ABC12', '34AB123', '34ZZ99', '35BBT810'])
assert.equal(ham[0].plaka, '35BBT810', 'sıralama listeyi değiştirmemeli')

// --- Arama: plaka (boşluk/küçük harf yok sayılır) ya da isim (Türkçe küçük harf).
const liste = [m('34ABC12', 'İsmail Yılmaz'), m('06XY99', 'Ayşe'), m('35BBT810', '')]
assert.equal(misafirAra(liste, '').length, 3)
assert.deepEqual(misafirAra(liste, '34 abc').map((x) => x.plaka), ['34ABC12'])
assert.deepEqual(misafirAra(liste, 'İSMAİL').map((x) => x.plaka), ['34ABC12'])
assert.deepEqual(misafirAra(liste, 'ayşe').map((x) => x.plaka), ['06XY99'])
assert.deepEqual(misafirAra(liste, 'bbt').map((x) => x.plaka), ['35BBT810'])
assert.equal(misafirAra(liste, 'yok').length, 0)

// --- İki tür (sahip 02.12): fiyatı yazılmayan Misafir (0 TL, ödemez),
// fiyatı yazılan Sabit ücretli. Tür ücretten okunur; null = ikisi de değil.
assert.equal(misafirTuru(0), 'MISAFIR')
assert.equal(misafirTuru(5000), 'SABIT')
assert.equal(misafirTuru(1), 'SABIT')
assert.equal(misafirTuru(null), null)
assert.equal(misafirTuru(undefined), null)

// Rozet: Misafir sarı, Sabit ücretli kırmızı; bilet misafir değilse yok.
assert.deepEqual(misafirEtiketi(0), { ad: 'Misafir', ton: 'sari' })
assert.deepEqual(misafirEtiketi(5000), { ad: 'Sabit ücretli', ton: 'danger' })
assert.equal(misafirEtiketi(null), null)
assert.equal(misafirEtiketi(undefined), null)

// Sekmeler: her satır ücretine göre bir sekmede; sıra korunur.
const karisik = [m('34AA1', '', 0), m('34BB2', '', 5000), m('34CC3', '', 0), m('34DD4', '', 100)]
assert.deepEqual(misafirSekmesi(karisik, 'MISAFIR').map((x) => x.plaka), ['34AA1', '34CC3'])
assert.deepEqual(misafirSekmesi(karisik, 'SABIT').map((x) => x.plaka), ['34BB2', '34DD4'])

// --- Ücret metni: Misafir "Ücret alınmaz", Sabit ücretli yalnızca tutar.
const tl = (k) => k / 100 + ' ₺'
assert.equal(misafirUcretMetni(0, tl), 'Ücret alınmaz')
assert.equal(misafirUcretMetni(5000, tl), '50 ₺')
assert.equal(misafirUcretMetni(5000, formatTL), formatTL(5000))

// --- Form: plaka normalize, telefon isteğe bağlı. Sabit ücretli: ücret
// zorunlu ve 0'dan büyük. Misafir: ücret alanı yok, her zaman 0 yazılır.
const yard = { normalizePlaka, plakaGecerli, parseTLToKurus, normalizeTel, telGonderilebilir }
const f = (o) => ({ plaka: '34 abc 12', ad: '  Ali  ', tel: '', ucret: '50', notlar: '', ...o })

assert.deepEqual(misafirGirdisi(f({}), yard, 'SABIT'), {
  girdi: { plaka: '34ABC12', musteri_ad: 'Ali', musteri_tel: null, ucret_kurus: 5000, notlar: null },
})
assert.deepEqual(misafirGirdisi(f({ tel: '0532 123 45 67', notlar: ' kapı ' }), yard, 'SABIT').girdi, {
  plaka: '34ABC12', musteri_ad: 'Ali', musteri_tel: '5321234567', ucret_kurus: 5000, notlar: 'kapı',
})
assert.equal(misafirGirdisi(f({ plaka: 'X' }), yard, 'SABIT').hata, 'Geçerli bir plaka girin.')
assert.equal(misafirGirdisi(f({ ucret: '' }), yard, 'SABIT').hata, 'Sabit ücreti girin.')
assert.equal(misafirGirdisi(f({ ucret: '0' }), yard, 'SABIT').hata, 'Sabit ücret 0 olamaz.')
assert.equal(misafirGirdisi(f({ ucret: '0,00' }), yard, 'SABIT').hata, 'Sabit ücret 0 olamaz.')
assert.equal(misafirGirdisi(f({ ucret: 'abc' }), yard, 'SABIT').hata, 'Geçerli bir sabit ücret girin.')
assert.equal(misafirGirdisi(f({ ucret: '-5' }), yard, 'SABIT').hata, 'Geçerli bir sabit ücret girin.')
assert.equal(misafirGirdisi(f({ tel: '123' }), yard, 'SABIT').hata, 'Telefon 10 haneli olmalı (5XXXXXXXXX).')

// Misafir: yazılı ücret (eski form değeri dahil) yok sayılır, 0 gider.
assert.deepEqual(misafirGirdisi(f({ ucret: '' }), yard, 'MISAFIR'), {
  girdi: { plaka: '34ABC12', musteri_ad: 'Ali', musteri_tel: null, ucret_kurus: 0, notlar: null },
})
assert.equal(misafirGirdisi(f({ ucret: '50' }), yard, 'MISAFIR').girdi.ucret_kurus, 0)
assert.equal(misafirGirdisi(f({ ucret: 'abc' }), yard, 'MISAFIR').girdi.ucret_kurus, 0)
assert.equal(misafirGirdisi(f({ plaka: 'X' }), yard, 'MISAFIR').hata, 'Geçerli bir plaka girin.')
assert.equal(misafirGirdisi(f({ tel: '123' }), yard, 'MISAFIR').hata, 'Telefon 10 haneli olmalı (5XXXXXXXXX).')

// --- Hata metni: aynı plaka (23505) Türkçe; diğerleri sunucunun cümlesi ya da yedek.
const yedek = (e, y) => (e && e.message) || y
assert.equal(misafirHataMetni({ code: '23505', message: 'duplicate key' }, yedek), 'Bu plaka zaten listede.')
assert.equal(misafirHataMetni({ code: '42501', message: 'Yetkiniz yok.' }, yedek), 'Yetkiniz yok.')
assert.equal(misafirHataMetni(null, yedek), 'Misafir kaydedilemedi.')

console.log('misafirListe.check: hepsi geçti')
