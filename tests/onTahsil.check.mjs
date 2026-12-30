// Tahsilat al (sahip 05.12, 122).
//
//   node tests/onTahsil.check.mjs
//
// Gerçek dosyaları içe aktarır.
// - Düğme Abonman ve Misafir (0 ₺) dışında her içerideki bilette (sahip
//   05.12); istek bekleyen ve zaten alınmış bilette yok (sunucu aynısını
//   bilet_on_tahsil'de denetler).
// - Aralıklar Giriş fişi'nin aralıklarıdır; fiyatı sunucu verir
//   (on_tahsil_fiyatlari: tarife + yıkama + Büyük araç). Peşin'de ödenen ve
//   kullanılan puan düşülür: ödenenden yüksek olmayan aralık listede yok.
// - "Tahsilat alındı" bir Değişim değildir; Yönetici fiyatı sonra
//   değiştirirse Değişim olur.
// - Peşin satırının adı: Tahsilat al'dan geldiyse "Tahsilat alındı".
import { onTahsilOlur, onTahsilOnceden, degisimler, rozetler, pesinEtiketi, hizmetDegisir } from '../src/lib/bilet.ts'
import { fisTahminSecenekleri, onTahsilSecenekleri } from '../src/features/fis/fisSecenek.ts'
import { elleUcret } from '../src/features/gise/degistir.ts'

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

// --- düğme ------------------------------------------------------------------
const yalin = { durum: 'ACIK', indirim_kurus: 0 }
esit('yalın bilet', onTahsilOlur(yalin), true)
esit('yıkama, Büyük araç açık', onTahsilOlur({ ...yalin, yikama_kurus: 15000, ticari_kurus: 10000 }), true)
esit('kapalı', onTahsilOlur({ ...yalin, durum: 'KAPALI' }), false)
esit('iptal', onTahsilOlur({ ...yalin, durum: 'IPTAL' }), false)
esit('abonman', onTahsilOlur({ ...yalin, abonman_id: 'a' }), false)
esit('misafir', onTahsilOlur({ ...yalin, misafir_kurus: 0 }), false)
esit('sabit ücretli', onTahsilOlur({ ...yalin, misafir_kurus: 5000 }), true)
esit('anlaşma', onTahsilOlur({ ...yalin, anlasma_kurus: 60000 }), true)
esit('elle ücret', onTahsilOlur({ ...yalin, ucret_elle_kurus: 5000 }), true)
esit('otopark kapalı', onTahsilOlur({ ...yalin, otopark_kapali_at: 't' }), true)
esit('puan', onTahsilOlur({ ...yalin, indirim_kurus: 100 }), true)
esit('peşin (Giriş fişi)', onTahsilOlur({ ...yalin, pesin_kurus: 30000 }), true)
esit('zaten alındı', onTahsilOlur({ ...yalin, on_tahsil: true, pesin_kurus: 30000 }), false)
esit('iptal bekliyor', onTahsilOlur({ ...yalin, iptal_talebi_at: 't' }), false)
esit('misafir bekliyor', onTahsilOlur({ ...yalin, misafir_talebi_at: 't' }), false)

// --- aralıklar --------------------------------------------------------------
const y = {
  araliklar: (k) => k.map((x, i) => ({ etiket: `${i === 0 ? 0 : k[i - 1].dakika / 60}–${x.dakika / 60} saat` })),
  sure: (d) => `${d / 60} saat`,
}
const kademeli = { tur: 'KADEMELI', kademeler: [{ dakika: 120, kurus: 20000 }, { dakika: 240, kurus: 30000 }] }
const secenekler = fisTahminSecenekleri(kademeli, y)
const fiyatlar = [{ dakika: 120, kurus: 45000 }, { dakika: 240, kurus: 55000 }]
esit('aralıklar Giriş fişi ile aynı, fiyat sunucudan', onTahsilSecenekleri(secenekler, fiyatlar, 0), [
  { dakika: 120, etiket: '0–2 saat', kurus: 45000 },
  { dakika: 240, etiket: '2–4 saat', kurus: 55000 },
])
esit('ödenenden yüksek olmayan aralık yok', onTahsilSecenekleri(secenekler, fiyatlar, 45000).map((s) => s.dakika), [240])
esit('fiyatı gelmemiş aralık yok', onTahsilSecenekleri(secenekler, [{ dakika: 240, kurus: 30000 }], 0).map((s) => s.dakika), [240])
esit('ücretsiz aralık yok', onTahsilSecenekleri(secenekler, [{ dakika: 120, kurus: 0 }, { dakika: 240, kurus: 30000 }], 0).map((s) => s.dakika), [240])
esit('fiyat yok', onTahsilSecenekleri(secenekler, undefined, 0), [])

// --- düşülen: Peşin'de ödenen + kullanılan puan ------------------------------
esit('hiçbiri', onTahsilOnceden({}), 0)
esit('Peşin', onTahsilOnceden({ pesin_kurus: 30000 }), 30000)
esit('puan', onTahsilOnceden({ indirim_kurus: 2000 }), 2000)

// --- Değişim değil ----------------------------------------------------------
const alindi = {
  durum: 'ACIK', on_tahsil: true, pesin_kurus: 45000, pesin_yontem: 'NAKIT',
  ucret_elle_kurus: 45000, ucret_elle_sebep: 'Tahsilat alındı',
}
esit('açık: Değişim değil', degisimler(alindi), [])
esit('açık: çip yok', rozetler(alindi), [])
esit('kapanmış: Değişim değil', degisimler({
  durum: 'KAPALI', on_tahsil: true, ucret_degistirildi: true, ucret_sebep: 'Tahsilat alındı',
}), [])
esit('Yönetici sonra değiştirdi', degisimler({ ...alindi, ucret_elle_kurus: 50000, ucret_elle_sebep: 'Fazla kaldı' }), [
  { tur: 'DEGISIM', baslik: 'Ücret değiştirildi', kurus: 50000, sebep: 'Fazla kaldı', rozet: 'Ücret değişti' },
])
esit('aynı sebep, işaretsiz bilet yine değişiklik', rozetler({
  durum: 'ACIK', ucret_elle_kurus: 5000, ucret_elle_sebep: 'Tahsilat alındı',
}), ['Ücret değişti'])

// --- peşin satırının adı ----------------------------------------------------
esit('Tahsilat al', pesinEtiketi({ on_tahsil: true }), 'Tahsilat alındı')
esit('Giriş fişi Peşin', pesinEtiketi({ on_tahsil: false }), 'Peşin ödendi')
esit('eski bilet (alan yok)', pesinEtiketi({}), 'Peşin ödendi')

// --- ödendi: Kaldır kutusu ve Hizmetler yok ----------------------------------
// Sunucu ikisini de reddeder (ücret kaldırılamaz, anahtarlar kilitli);
// değişiklik çıkıştan sonra Çıkışı düzelt ile (sahip 05.12).
esit('Kaldır kutusu yok', elleUcret(alindi), null)
esit('Yönetici sonra değiştirse de yok', elleUcret({ ...alindi, ucret_elle_kurus: 50000, ucret_elle_sebep: 'Fazla kaldı' }), null)
esit('normal elle ücret kalır', elleUcret({ durum: 'ACIK', ucret_elle_kurus: 5000, ucret_elle_sebep: 'x' }), { kurus: 5000, sebep: 'x' })
esit('Hizmetler kapalı', hizmetDegisir(alindi), false)
esit('Hizmetler açık', hizmetDegisir({ durum: 'ACIK' }), true)

console.log(`${gecen}/${gecen + kalan} geçti`)
if (kalan > 0) process.exit(1)
