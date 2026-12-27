// Profil › Bildirimler switches (owner 17.12, design "A" without the
// list / phone split): three sections like the Bildirimler screen, each with
// its own switch, one for all, work-waiting rows first. Owner 17.12 later:
// too much text, so a row is its name and its switch, nothing under it.
// node tests/bildirimAyar.check.mjs
import { readFileSync } from 'node:fs'
import * as A from '../src/features/settings/bildirimAyar.ts'
import { bildirimBolumu } from '../src/features/settings/bolumler.ts'

let gecti = 0, kaldi = 0
function esit(ad, gercek, beklenen) {
  const g = JSON.stringify(gercek), b = JSON.stringify(beklenen)
  if (g === b) { gecti++; return }
  kaldi++
  console.log(`✗ ${ad}\n  beklenen ${b}\n  gelen    ${g}`)
}
const turler = (bolumler) => bolumler.flatMap((b) => b.satirlar.map((s) => s.tur))

const yon = A.ayarBolumleri(true, false)
const yonOnay = A.ayarBolumleri(true, true)
const per = A.ayarBolumleri(false, false)

esit('Yönetici: üç bölüm, sırayla', yon.map((b) => b.etiket), ['Kamera', 'Personel', 'Diğer'])
esit('Süre aşımı yok (110\'dan beri gönderilmiyor)', turler(yon).includes('SURE_ASIMI'), false)
esit('Kamera günlük özeti yok (133, Günlük rapor var)', turler(yon).includes('KAMERA_GUNLUK'), false)
esit('Vardiya kapatma isteği yok', turler(yon).includes('VARDIYA_KAPATMA'), false)
esit('Onay kapalı: Onay bekleyen tahsilat yok', turler(yon).includes('ONAY_BEKLIYOR'), false)
esit('Onay açık: Onay bekleyen tahsilat var', turler(yonOnay).includes('ONAY_BEKLIYOR'), true)
esit('Yönetici: 23 anahtar (133: kamera özeti yok)', turler(yon).length, 23)
const hepsi = [...turler(yon), ...turler(yonOnay), ...turler(per)]
esit('her tür bir kez', turler(yonOnay).length, new Set(turler(yonOnay)).size)
esit('her satır Bildirimler ekranındaki sekmesinde',
  [...yon, ...per].flatMap((b) => b.satirlar.filter((s) => bildirimBolumu(s.tur) !== b.key).map((s) => s.tur)), [])
esit('satırda açıklama yok, yalnız ad', hepsi.length > 0 && [...yon, ...yonOnay, ...per].every((b) => b.satirlar.every((s) => !('aciklama' in s))), true)

// 135 (owner 27.12): camera entries reach Personel; the Yönetici keeps KAMERA_HAREKET.
esit('Araç girişi yalnız Personel\'de', [turler(per).includes('ARAC_GIRISI'), turler(yon).includes('ARAC_GIRISI')], [true, false])
esit('Personel: kendine gidenler',
  turler(per).sort(),
  ['ABONMAN_BITIYOR', 'ARAC_GIRISI', 'BILET_IPTAL_KARAR', 'HAREKET_GERI', 'ISTISNA', 'KASA_SAYIM_KARAR', 'MISAFIR_KARAR', 'ODEME_BEKLIYOR', 'VARDIYA_DEGISIM'])

// İş bekleyenler bölümün başında.
for (const b of [...yon, ...per]) {
  const ilkNormal = b.satirlar.findIndex((s) => !s.isBekler)
  const sonIs = b.satirlar.map((s) => Boolean(s.isBekler)).lastIndexOf(true)
  esit(`${b.etiket}: iş bekleyenler önce`, sonIs < ilkNormal || ilkNormal === -1, true)
}
const kamera = yon.find((b) => b.key === 'KAMERA')
esit('Kamera: iş bekleyenler', kamera.satirlar.filter((s) => s.isBekler).map((s) => s.tur), ['ODEME_BEKLIYOR', 'ISTISNA', 'KAMERA'])
esit('Doluluk eşiği satırda', turler(yon).filter((t) => yon.flatMap((b) => b.satirlar).find((s) => s.tur === t).esik), ['DOLULUK'])

// Counting and the group switches.
const prefs = { KAMERA_HAREKET: false, ISTISNA: true }
const kt = kamera.satirlar.map((s) => s.tur)
esit('açık sayısı: yazılmayan açıktır', A.acikSayisi(prefs, kt), kt.length - 1)
esit('sayaç: hepsi', A.sayacMetni(5, 5), 'Hepsi açık')
esit('sayaç: hiçbiri', A.sayacMetni(0, 5), 'Hepsi kapalı')
esit('sayaç: bazısı', A.sayacMetni(4, 5), '4/5 açık')
esit('toplu kapat', A.topluYama(prefs, ['ODEME_BEKLIYOR', 'ISTISNA'], false), { KAMERA_HAREKET: false, ISTISNA: false, ODEME_BEKLIYOR: false })
esit('toplu aç başka türe dokunmaz', A.topluYama(prefs, ['KAMERA_HAREKET'], true), { KAMERA_HAREKET: true, ISTISNA: true })
esit('toplu yama girdiyi değiştirmez', prefs, { KAMERA_HAREKET: false, ISTISNA: true })


esit('doluluk: 1-100', [A.dolulukHatasi('90'), A.dolulukHatasi('0'), A.dolulukHatasi('101'), A.dolulukHatasi('')],
  [null, 'Yüzde 1 ile 100 arasında olmalı.', 'Yüzde 1 ile 100 arasında olmalı.', 'Yüzde 1 ile 100 arasında olmalı.'])

// Labels: no "vardiya" on screen any more.
const tipler = readFileSync(new URL('../src/lib/types.ts', import.meta.url), 'utf8')
esit('Vardiya farkı → Kasa eksik / fazla', /VARDIYA_FARK: 'Kasa eksik \/ fazla'/.test(tipler), true)
esit('Açık kalan vardiya → Kasa kendiliğinden kapandı', /VARDIYA_ACIK: 'Kasa kendiliğinden kapandı'/.test(tipler), true)
const ekran = readFileSync(new URL('../src/features/settings/Ayarlar.tsx', import.meta.url), 'utf8')
const kart = readFileSync(new URL('../src/features/settings/BildirimAyarlari.tsx', import.meta.url), 'utf8')
esit('Profil bu listeyi kullanır', /<BildirimAyarlari\b/.test(ekran) && /ayarBolumleri\(/.test(kart) && !/TERCIH_TURLERI/.test(ekran), true)
esit('Anlık bildirim: durum + Aç / Kapat düğmesi (design A), anahtar değil', /Anlık bildirim/.test(ekran) && !/label="Anlık bildirim"/.test(ekran) && /'Kapat' : 'Aç'/.test(ekran) && /disablePush\(/.test(ekran), true)
esit('Profil\'de Gelen bildirimler bağlantısı yok (owner 17.12)', /Gelen bildirimler/.test(ekran), false)
esit('7 gün sayacı yok', /sikMetni|useSonYediGun|Son 7 gün/.test(kart) || 'sikMetni' in A || 'turSayilari' in A, false)
esit('İş bekler yazısı yok (sıra yeter)', /İş bekler/.test(kart), false)
esit('Doluluk sayfası cümleyi bir kez söyler', (kart.match(/yüzdeye gelince/g) ?? []).length, 1)

console.log(`${gecti} geçti, ${kaldi} kaldı`)
if (kaldi) process.exit(1)
