// Bilet detayı / Tahsilat › Değişim kutusu (sahip 05.12, 119).
//
//   node tests/degisim.check.mjs
//
// Gerçek dosyayı içe aktarır. Onay bekleyen istekler (iptal, misafir) önce,
// sonra bilette uygulanmış değişiklikler. İptal edilmiş bilette kutu yok.
// Misafir listesinden gelen misafir fiyatı değişiklik sayılmaz (benim
// kararım: girişte kendiliğinden konur, kimse değiştirmedi).
import { degisimler, rozetler } from '../src/lib/bilet.ts'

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

const temel = { durum: 'ACIK', ucret_degistirildi: false, ucret_sebep: null, ucret_kurus: 0 }

esit('yalın bilet', degisimler(temel), [])
esit('yalın bilet çip yok', rozetler(temel), [])
esit('misafir listeden', degisimler({ ...temel, misafir_kurus: 0 }), [])

esit('iptal bekliyor', degisimler({ ...temel, iptal_talebi_at: 't', iptal_talebi_sebep: 'yanlış' }), [
  { tur: 'BEKLIYOR', baslik: 'Bilet iptali', kurus: null, sebep: 'yanlış', rozet: null },
])
esit('bekleyen tek başına çip değil', rozetler({ ...temel, iptal_talebi_at: 't' }), [])
esit('sabit fiyat bekliyor', degisimler({ ...temel, misafir_talebi_at: 't', misafir_talebi_kurus: 5000, misafir_talebi_sebep: 's' }), [
  { tur: 'BEKLIYOR', baslik: 'Sabit fiyat', kurus: 5000, sebep: 's', rozet: null },
])
esit('misafir bekliyor', degisimler({ ...temel, misafir_talebi_at: 't', misafir_talebi_kurus: 0 }), [
  { tur: 'BEKLIYOR', baslik: 'Misafir', kurus: null, sebep: null, rozet: null },
])

esit('otopark kaldırıldı', degisimler({ ...temel, otopark_kapali_at: 't' }), [
  { tur: 'DEGISIM', baslik: 'Otopark ücreti kaldırıldı', kurus: null, sebep: null, rozet: 'Sadece yıkama' },
])
esit('çip var', rozetler({ ...temel, otopark_kapali_at: 't' }), ['Sadece yıkama'])
esit('anlaşma', degisimler({ ...temel, anlasma_kurus: 60000 }), [
  { tur: 'DEGISIM', baslik: 'Anlaşmalı fiyat', kurus: 60000, sebep: null, rozet: 'Anlaşmalı' },
])
esit('elle ücret', degisimler({ ...temel, ucret_elle_kurus: 5000, ucret_elle_sebep: 'itiraz', rozet: 'Ücret değişti' }), [
  { tur: 'DEGISIM', baslik: 'Ücret değiştirildi', kurus: 5000, sebep: 'itiraz', rozet: 'Ücret değişti' },
])
esit(
  'elle ücretle kapanmış: tek satır',
  degisimler({ ...temel, durum: 'KAPALI', ucret_elle_kurus: 5000, ucret_elle_sebep: 'itiraz', ucret_degistirildi: true, ucret_sebep: 'itiraz', rozet: 'Ücret değişti' }),
  [{ tur: 'DEGISIM', baslik: 'Ücret değiştirildi', kurus: 5000, sebep: 'itiraz', rozet: 'Ücret değişti' }],
)
esit(
  'çıkışta değişti',
  degisimler({ ...temel, durum: 'KAPALI', ucret_degistirildi: true, ucret_sebep: 'Saat yanlış', ucret_kurus: 35000 }),
  [{ tur: 'DEGISIM', baslik: 'Ücret değiştirildi', kurus: null, sebep: 'Saat yanlış', rozet: 'Ücret değişti' }],
)
esit(
  'sıra: bekleyen önce',
  degisimler({ ...temel, anlasma_kurus: 60000, iptal_talebi_at: 't' }).map((x) => x.tur),
  ['BEKLIYOR', 'DEGISIM'],
)
esit('iptal edilmiş: yok', degisimler({ ...temel, durum: 'IPTAL', otopark_kapali_at: 't' }), [])
esit('iptal edilmiş: çip yok', rozetler({ ...temel, durum: 'IPTAL', otopark_kapali_at: 't' }), [])

// 140 (sahip 31.12): "Değişim" yerine her rozet kendi adını yazar.
const pesin = { ...temel, anlasma_kurus: 30000, giris_modu: 'PESIN' }
esit('peşin', degisimler(pesin), [{ tur: 'DEGISIM', baslik: 'Peşin ödeme', kurus: 30000, sebep: null, rozet: 'Peşin' }])
esit('fişten anlaşma', rozetler({ ...temel, anlasma_kurus: 60000, giris_modu: 'ANLASMALI' }), ['Anlaşmalı'])
esit('belirsiz fiş rozet değil', rozetler({ ...temel, giris_modu: 'BELIRSIZ' }), [])
esit('iki değişiklik iki rozet', rozetler({ ...pesin, ucret_elle_kurus: 5000 }), ['Peşin', 'Ücret değişti'])
const bedava = { ...temel, durum: 'KAPALI', ucretsiz_sebep: 'DIGER', ucret_degistirildi: true, ucret_sebep: 'Ücretsiz çıkış — Diğer: tanıdık' }
esit('ücretsiz çıkış', degisimler(bedava), [
  { tur: 'DEGISIM', baslik: 'Ücretsiz çıkış', kurus: null, sebep: 'Diğer: tanıdık', rozet: 'Ücretsiz çıkış' },
])
esit('zaten ücreti olmayan ücretsiz çıkış', rozetler({ ...bedava, ucret_degistirildi: false, ucret_sebep: null }), [])
esit('anlaşmalı bilete ücretsiz çıkış', rozetler({ ...bedava, anlasma_kurus: 60000 }), ['Anlaşmalı', 'Ücretsiz çıkış'])
esit('elle ücretli bilete ücretsiz çıkış', rozetler({ ...bedava, ucret_elle_kurus: 5000 }), ['Ücretsiz çıkış'])
esit('ücretsizden sonra ücret yazıldı', rozetler({ ...bedava, ucret_kurus: 5000, ucret_sebep: 'Yanlış verildi' }), ['Ücret değişti'])
esit('İçeride satırı (sunucudan durum gelmez)', rozetler({ durum: 'ACIK', ucret_kurus: 20000, anlasma_kurus: 60000, giris_modu: null }), ['Anlaşmalı'])

console.log(`degisim: ${gecen} geçti, ${kalan} kaldı`)
if (kalan) process.exit(1)
