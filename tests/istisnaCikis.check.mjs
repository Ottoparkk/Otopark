// Çözülmemiş kayıt → "Çıkış" kartın saatiyle (100, sahibi 30.11).
//
//   node tests/istisnaCikis.check.mjs
//
// Karttaki Çıkış yazılan plakayı hemen arar. Birebir tek açık bilet varsa
// alt sayfa açılır ve uyarı kartı "Çıkış HH:MM olarak yapılacak", giriş →
// çıkış saatleri ve o ana kadarki ücreti gösterir. Bulunamazsa kartta uyarı.
import {
  KART_CIKIS_YOK,
  KART_CIKIS_GIRIS_YAZ,
  kartCikisBiletYok,
  kartCikisSonucu,
  kartCikisUyarisi,
  yeniBiletNotu,
} from '../src/features/istisna/cikisSaati.ts'
import { formatGunSaat } from '../src/lib/dates.ts'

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

// Gerçek biçimleyiciler yerine görünür olanlar: hangi değer nereye gitti belli olsun.
const araclar = {
  saat: (iso) => `S(${iso.slice(11, 16)})`,
  tam: (iso) => `T(${iso.slice(5, 10)} ${iso.slice(11, 16)})`,
  gunSaat: (iso) => `G(${iso.slice(5, 10)} ${iso.slice(11, 16)})`,
  gun: (iso) => iso.slice(0, 10),
  tl: (k) => `${k / 100} ₺`,
  sure: (g, c) => `D(${g.slice(11, 16)}-${c.slice(11, 16)})`,
}

const satir = {
  bilet_id: 'b1',
  plaka: '59Y1115',
  giris_at: '2026-11-30T01:10:00.000Z',
  cikis_at: '2026-11-30T03:45:00.000Z',
  ucret_kurus: 15000,
  asim: false,
}

// 1. Sayfa mı uyarı mı: yalnızca birebir tek satır sayfa açar.
esit('tek satır → sayfa', kartCikisSonucu([satir]), { tur: 'SAYFA', onizleme: satir })
esit('boş → uyarı', kartCikisSonucu([]), { tur: 'UYARI', metin: KART_CIKIS_YOK })
esit('null → uyarı', kartCikisSonucu(null), { tur: 'UYARI', metin: KART_CIKIS_YOK })
esit('iki satır → uyarı (emin değil)', kartCikisSonucu([satir, { ...satir, bilet_id: 'b2' }]), {
  tur: 'UYARI',
  metin: KART_CIKIS_YOK,
})
esit('uyarı metni', KART_CIKIS_YOK, 'Bu plakayla içeride bilet bulunamadı. Doğru yazdığınızdan emin olun.')

// 2. Uyarı kartı: başlık kartın saati, altında giriş → çıkış ve ücret.
//    104 (sahip 01.12): çıkışta gün ve ay da yazar ("Çıkış 01.12 08:10").
esit('aynı gün', kartCikisUyarisi(satir, araclar), {
  baslik: 'Çıkış G(11-30 03:45) olarak yapılacak',
  aralik: 'Giriş S(01:10) → Çıkış G(11-30 03:45)',
  sure: 'D(01:10-03:45)',
  ucret: '150 ₺',
})
esit(
  'giriş başka gün: giriş tarihiyle',
  kartCikisUyarisi({ ...satir, giris_at: '2026-11-29T19:10:00.000Z' }, araclar),
  {
    baslik: 'Çıkış G(11-30 03:45) olarak yapılacak',
    aralik: 'Giriş T(11-29 19:10) → Çıkış G(11-30 03:45)',
    sure: 'D(19:10-03:45)',
    ucret: '150 ₺',
  },
)
esit('ücretsiz kalış', kartCikisUyarisi({ ...satir, ucret_kurus: 0 }, araclar).ucret, '0 ₺')

// 3. Gerçek biçimleyici: İstanbul saatiyle "GG.AA · SS:DD" (cihazın dilimi ne olursa).
//    Sahip 01.12: tarih ile saat arasında ayraç — "01.12 08:10" karışıyordu.
esit('formatGunSaat', formatGunSaat('2026-12-01T05:10:00.000Z'), '01.12 · 08:10')
esit('formatGunSaat gece yarısı', formatGunSaat('2026-11-30T21:05:00.000Z'), '01.12 · 00:05')

// 4. 104: "Giren aracın eski bileti açık" kartında Çıkış yeni bileti de açar
//    (sunucu yeni_bilet_id döner); sonuç ekranı bunu kartın saatiyle söyler.
esit('yeni bilet notu', yeniBiletNotu('y1', '35 TN 011', satir.cikis_at, araclar.gunSaat),
  'Yeni bilet açıldı: 35 TN 011 (G(11-30 03:45))')
esit('yeni bilet yok', yeniBiletNotu(null, '35 TN 011', satir.cikis_at, araclar.gunSaat), null)
esit('eski sunucu (alan yok)', yeniBiletNotu(undefined, '35 TN 011', satir.cikis_at, araclar.gunSaat), null)

// 5. 105 (sahip 02.12, 34KPC491): "Çıkan aracın açık bileti yok" kartında
//    bilet bulunamazsa ve giriş saati yazılıysa bilet o saatten açılıp
//    çıkış kartın saatinde verilir. Saat yoksa kart onu ister. Başka
//    kartta ve başka uyarıda eskisi gibi.
esit('sayfa açıldı', kartCikisBiletYok(null, true, true), { tur: 'BITTI' })
esit('bilet yok + saat yazılı', kartCikisBiletYok(KART_CIKIS_YOK, true, true), { tur: 'GIRISSIZ' })
esit('bilet yok + saat yok', kartCikisBiletYok(KART_CIKIS_YOK, true, false),
  { tur: 'UYARI', metin: KART_CIKIS_GIRIS_YAZ })
esit('başka kart', kartCikisBiletYok(KART_CIKIS_YOK, false, true),
  { tur: 'UYARI', metin: KART_CIKIS_YOK })
esit('başka uyarı', kartCikisBiletYok('Kartın saati girişten önce.', true, true),
  { tur: 'UYARI', metin: 'Kartın saati girişten önce.' })
esit('kısa metin', KART_CIKIS_GIRIS_YAZ, "Bilet yok. Giriş saatini yazıp Çıkış'a basın.")

console.log(`istisnaCikis: ${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
