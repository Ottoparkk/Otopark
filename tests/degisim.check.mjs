// Bilet detayı / Tahsilat › Değişim kutusu (sahip 05.12, 119).
//
//   node tests/degisim.check.mjs
//
// Gerçek dosyayı içe aktarır. Onay bekleyen istekler (iptal, misafir) önce,
// sonra bilette uygulanmış değişiklikler. İptal edilmiş bilette kutu yok.
// Misafir listesinden gelen misafir fiyatı değişiklik sayılmaz (benim
// kararım: girişte kendiliğinden konur, kimse değiştirmedi).
import { degisimler, degisimVar } from '../src/lib/bilet.ts'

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
esit('yalın bilet çip yok', degisimVar(temel), false)
esit('misafir listeden', degisimler({ ...temel, misafir_kurus: 0 }), [])

esit('iptal bekliyor', degisimler({ ...temel, iptal_talebi_at: 't', iptal_talebi_sebep: 'yanlış' }), [
  { tur: 'BEKLIYOR', baslik: 'Bilet iptali', kurus: null, sebep: 'yanlış' },
])
esit('bekleyen tek başına çip değil', degisimVar({ ...temel, iptal_talebi_at: 't' }), false)
esit('sabit fiyat bekliyor', degisimler({ ...temel, misafir_talebi_at: 't', misafir_talebi_kurus: 5000, misafir_talebi_sebep: 's' }), [
  { tur: 'BEKLIYOR', baslik: 'Sabit fiyat', kurus: 5000, sebep: 's' },
])
esit('misafir bekliyor', degisimler({ ...temel, misafir_talebi_at: 't', misafir_talebi_kurus: 0 }), [
  { tur: 'BEKLIYOR', baslik: 'Misafir', kurus: null, sebep: null },
])

esit('otopark kaldırıldı', degisimler({ ...temel, otopark_kapali_at: 't' }), [
  { tur: 'DEGISIM', baslik: 'Otopark ücreti kaldırıldı', kurus: null, sebep: null },
])
esit('çip var', degisimVar({ ...temel, otopark_kapali_at: 't' }), true)
esit('anlaşma', degisimler({ ...temel, anlasma_kurus: 60000 }), [
  { tur: 'DEGISIM', baslik: 'Anlaşmalı fiyat', kurus: 60000, sebep: null },
])
esit('elle ücret', degisimler({ ...temel, ucret_elle_kurus: 5000, ucret_elle_sebep: 'itiraz' }), [
  { tur: 'DEGISIM', baslik: 'Ücret değiştirildi', kurus: 5000, sebep: 'itiraz' },
])
esit(
  'elle ücretle kapanmış: tek satır',
  degisimler({ ...temel, durum: 'KAPALI', ucret_elle_kurus: 5000, ucret_elle_sebep: 'itiraz', ucret_degistirildi: true, ucret_sebep: 'itiraz' }),
  [{ tur: 'DEGISIM', baslik: 'Ücret değiştirildi', kurus: 5000, sebep: 'itiraz' }],
)
esit(
  'çıkışta değişti',
  degisimler({ ...temel, durum: 'KAPALI', ucret_degistirildi: true, ucret_sebep: 'Saat yanlış', ucret_kurus: 35000 }),
  [{ tur: 'DEGISIM', baslik: 'Ücret değiştirildi', kurus: null, sebep: 'Saat yanlış' }],
)
esit(
  'sıra: bekleyen önce',
  degisimler({ ...temel, anlasma_kurus: 60000, iptal_talebi_at: 't' }).map((x) => x.tur),
  ['BEKLIYOR', 'DEGISIM'],
)
esit('iptal edilmiş: yok', degisimler({ ...temel, durum: 'IPTAL', otopark_kapali_at: 't' }), [])
esit('iptal edilmiş: çip yok', degisimVar({ ...temel, durum: 'IPTAL', otopark_kapali_at: 't' }), false)

console.log(`degisim: ${gecen} geçti, ${kalan} kaldı`)
if (kalan) process.exit(1)
