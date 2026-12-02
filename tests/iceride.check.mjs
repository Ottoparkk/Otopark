// Gişe → İçeride: kaç araç çizilir, kaçı düğmenin arkasında kalır.
//
//   node tests/iceride.check.mjs
//
// Sahip (2026-11-22): yavaş cihazda (P2) liste ilk 25 araçla açılır, gerisi
// "Daha fazla göster" ile. Kurallar: hiçbir araç sessizce gizlenmez (kalan ve
// içindeki uzun kalanlar sayılır), arama yazılıysa sınır yoktur.
import { ICERIDE_SAYFA, grupluSirala, icerideGorulduMetni, icerideGorunen, listeGrubu } from '../src/features/gise/iceride.ts'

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

// Araç n: { no: n, uzun: n numaralılar listede }
const liste = (adet, uzunlar = []) =>
  Array.from({ length: adet }, (_, i) => ({ no: i + 1, uzun: uzunlar.includes(i + 1) }))
const uzunMu = (b) => b.uzun
const ozet = (s) => ({ ilk: s.gorunen[0]?.no ?? null, son: s.gorunen.at(-1)?.no ?? null, adet: s.gorunen.length, kalan: s.kalan, kalanUzun: s.kalanUzun })

esit('sayfa 25', ICERIDE_SAYFA, 25)

// 1. Az araç: hepsi görünür
esit('10 araç', ozet(icerideGorunen(liste(10), 25, false, uzunMu)), { ilk: 1, son: 10, adet: 10, kalan: 0, kalanUzun: 0 })
esit('tam 25 araç', ozet(icerideGorunen(liste(25), 25, false, uzunMu)), { ilk: 1, son: 25, adet: 25, kalan: 0, kalanUzun: 0 })

// 2. Çok araç: ilk 25, gerisi sayılır
esit('60 araç, 25 göster', ozet(icerideGorunen(liste(60), 25, false, uzunMu)), { ilk: 1, son: 25, adet: 25, kalan: 35, kalanUzun: 0 })
esit('60 araç, 50 göster', ozet(icerideGorunen(liste(60), 50, false, uzunMu)), { ilk: 1, son: 50, adet: 50, kalan: 10, kalanUzun: 0 })
esit('adet listeden büyük', ozet(icerideGorunen(liste(30), 75, false, uzunMu)), { ilk: 1, son: 30, adet: 30, kalan: 0, kalanUzun: 0 })

// 3. Uzun kalanlar: yalnızca GİZLİ olanlar sayılır
esit('gizlide 2 uzun kalan', ozet(icerideGorunen(liste(40, [30, 40]), 25, false, uzunMu)), { ilk: 1, son: 25, adet: 25, kalan: 15, kalanUzun: 2 })
esit('görünen uzun kalan sayılmaz', ozet(icerideGorunen(liste(40, [3, 26]), 25, false, uzunMu)), { ilk: 1, son: 25, adet: 25, kalan: 15, kalanUzun: 1 })

// 4. Boş liste
esit('boş', ozet(icerideGorunen([], 25, false, uzunMu)), { ilk: null, son: null, adet: 0, kalan: 0, kalanUzun: 0 })

// 5. Arama yazılıysa sınır yok
esit('arama: 40 eşleşmenin hepsi', ozet(icerideGorunen(liste(40, [40]), 25, true, uzunMu)), { ilk: 1, son: 40, adet: 40, kalan: 0, kalanUzun: 0 })

// 6. Liste değiştirilmez (React state'i)
const l = liste(30)
icerideGorunen(l, 25, false, uzunMu)
esit('girdi değişmez', l.length, 30)

// 077 H: köprü açık biletli aracı otoparkın içinde gördüyse satır o saati
// söyler (saat biçimi dışarıdan: uygulamada İstanbul saati, formatSaat).
const saat = (iso) => `[${iso}]`
esit('içeride görüldü: saat var',
  icerideGorulduMetni({ iceride_goruldu_at: '2026-11-25T07:35:00Z' }, saat),
  'İçeride görüldü [2026-11-25T07:35:00Z]')
esit('içeride görüldü: yok', icerideGorulduMetni({ iceride_goruldu_at: null }, saat), null)
esit('içeride görüldü: 077 öncesi alan hiç yok', icerideGorulduMetni({}, saat), null)

// --- Sıra (sahip 02.12): önce normal ve Sabit ücretli (birlikte), sonra
// Misafir (0 TL), en sonda Abonman; her grup kendi içinde tarihe göre,
// en yeni üstte. Liste kopyalanır, kendisi değişmez.
esit('grup: normal', listeGrubu({ abonman_id: null, misafir_kurus: null }), 1)
esit('grup: alan hiç yok (eski satır)', listeGrubu({}), 1)
esit('grup: Sabit ücretli', listeGrubu({ abonman_id: null, misafir_kurus: 5000 }), 1)
esit('grup: Misafir', listeGrubu({ abonman_id: null, misafir_kurus: 0 }), 2)
esit('grup: Abonman', listeGrubu({ abonman_id: 'a1', misafir_kurus: null }), 3)

const sb = (id, saat, o = {}) => ({ id, giris_at: `2026-12-02T${saat}:00Z`, abonman_id: null, misafir_kurus: null, ...o })
const karisik = [
  sb('ab-yeni', '10:00', { abonman_id: 'a1' }),
  sb('normal-eski', '06:00'),
  sb('misafir-eski', '05:00', { misafir_kurus: 0 }),
  sb('sabit-yeni', '09:30', { misafir_kurus: 5000 }),
  sb('ab-eski', '04:00', { abonman_id: 'a2' }),
  sb('misafir-yeni', '09:50', { misafir_kurus: 0 }),
  sb('normal-yeni', '09:00'),
]
const sirali = grupluSirala(karisik, (b) => b.giris_at)
esit('sıra: grup, sonra en yeni üstte', sirali.map((b) => b.id), [
  'sabit-yeni', 'normal-yeni', 'normal-eski',
  'misafir-yeni', 'misafir-eski',
  'ab-yeni', 'ab-eski',
])
esit('sıra: liste değişmez', karisik[0].id, 'ab-yeni')
// Aynı an: id büyük olan üstte (sunucunun `id desc`'i gibi), sıra kararlı.
const ayni = [sb('b1', '08:00'), sb('b3', '08:00'), sb('b2', '08:00')]
esit('sıra: aynı anda id', grupluSirala(ayni, (b) => b.giris_at).map((b) => b.id), ['b3', 'b2', 'b1'])
// Tarihi olmayan (olmamalı) grubunun sonuna.
esit('sıra: tarihsiz sona', grupluSirala([sb('t', '01:00', { giris_at: null }), sb('v', '02:00')], (b) => b.giris_at).map((b) => b.id), ['v', 't'])

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
