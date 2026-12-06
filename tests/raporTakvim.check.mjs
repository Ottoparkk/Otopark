// Rapor ekranının gün başlığı, gün seçici takvimi ve gün çizgisi etiketleri.
//
//   node tests/raporTakvim.check.mjs
//
// Gerçek dosyayı içe aktarır (src/features/rapor/takvim.ts, yalnızca saf
// tarih aritmetiği; saat dilimi yok).
import {
  gunKaydir,
  gunAdi,
  gunBasligi,
  gecenMetni,
  ayKaydir,
  ayHucreleri,
  ayBasligi,
  gunSecilir,
  izKonumu,
} from '../src/features/rapor/takvim.ts'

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

// --- gün aritmetiği
esit('kaydır -1', gunKaydir('2026-12-05', -1), '2026-12-04')
esit('kaydır ay sınırı', gunKaydir('2026-12-01', -1), '2026-11-30')
esit('kaydır yıl sınırı', gunKaydir('2026-12-31', 1), '2027-01-01')
esit('kaydır -6', gunKaydir('2026-12-05', -6), '2026-11-29')

// --- başlık (mockup: "Bugün ▾" / "5 Aralık Cumartesi")
esit('gün adı', gunAdi('2026-12-04'), '4 Aralık')
esit('başlık bugün', gunBasligi('2026-12-05', '2026-12-05'), { baslik: 'Bugün', alt: '5 Aralık Cumartesi' })
esit('başlık dün', gunBasligi('2026-12-04', '2026-12-05'), { baslik: 'Dün', alt: '4 Aralık Cuma' })
esit('başlık eski', gunBasligi('2026-11-26', '2026-12-05'), { baslik: '26 Kasım', alt: 'Perşembe' })
esit('başlık geçen yıl', gunBasligi('2025-12-26', '2026-12-05'), { baslik: '26 Aralık', alt: 'Cuma 2025' })

// --- karşılaştırma metni (açık gün "bu saatte", kapanmış gün değil)
esit('geçen açık', gecenMetni('2026-12-05', false), 'Geçen cumartesi bu saatte')
esit('geçen kapalı', gecenMetni('2026-12-04', true), 'Geçen cuma')
esit('geçen pazartesi', gecenMetni('2026-11-30', true), 'Geçen pazartesi')

// --- takvim
esit('ay geri', ayKaydir('2026-01', -1), '2025-12')
esit('ay ileri', ayKaydir('2026-12', 1), '2027-01')
esit('ay başlığı', ayBasligi('2026-11'), 'Kasım 2026')
const kasim = ayHucreleri('2026-11') // 1 Kasım 2026 Pazar -> 6 boş hücre
esit('kasım boş', kasim.slice(0, 6), [null, null, null, null, null, null])
esit('kasım ilk', kasim[6], '2026-11-01')
esit('kasım uzunluk', kasim.length, 36)
esit('kasım son', kasim[35], '2026-11-30')
const aralik = ayHucreleri('2026-12') // 1 Aralık 2026 Salı -> 1 boş hücre
esit('aralık boş', aralik.slice(0, 2), [null, '2026-12-01'])
esit('aralık uzunluk', aralik.length, 32)
esit('şubat 2028', ayHucreleri('2028-02').filter(Boolean).length, 29)

// --- seçilebilir gün: gelecek kapalı; Personel'de enEski'den eskisi kapalı
const sinirY = { bugun: '2026-12-05', enEski: null }
const sinirP = { bugun: '2026-12-05', enEski: '2026-11-29' }
esit('yönetici bugün', gunSecilir('2026-12-05', sinirY), true)
esit('yönetici yarın', gunSecilir('2026-12-06', sinirY), false)
esit('yönetici eski', gunSecilir('2025-01-01', sinirY), true)
esit('personel sınır', gunSecilir('2026-11-29', sinirP), true)
esit('personel sınır öncesi', gunSecilir('2026-11-28', sinirP), false)
esit('personel yarın', gunSecilir('2026-12-06', sinirP), false)

// --- gün çizgisi: uçtaki etiket şimdiki saatle çakışınca gizlenir
esit('iz 21:05', izKonumu(0.003), { yuzde: 0, bas: false, bit: true, hiza: 'sol' })
esit('iz 14:48', izKonumu(0.74), { yuzde: 74, bas: true, bit: true, hiza: 'orta' })
esit('iz 20:50', izKonumu(0.993), { yuzde: 99, bas: true, bit: false, hiza: 'sag' })
esit('iz taşma', izKonumu(1.4), { yuzde: 100, bas: true, bit: false, hiza: 'sag' })

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
