// Rapor → Günün ayrıntıları / Vardiya raporu → "Çıkan araçlar" listesi.
//
//   node tests/raporCikanlar.check.mjs
//
// Sahip (10.12): liste Gişe'nin Çıkanlar listesi gibi sıralanır ve etiketlenir:
// önce normal ve Sabit ücretli, sonra Misafir, sonra Abonman; her grupta en
// yeni çıkış üstte. Etiketler Gişe kartınınki: Sabit ücretli kırmızı, Misafir
// sarı, Abonman; borcu olmayan Abonman / Misafir'de ödeme cipi yok.
// Satırlar gun_raporu / vardiya_raporu'nun 126'dan sonraki biçiminde.
import { cikanSirala } from '../src/features/gise/iceride.ts'
import { misafirEtiketi } from '../src/features/misafir/liste.ts'
import { odemeCipiGoster } from '../src/lib/bilet.ts'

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

// gun_raporu 126 satırı: biletler'in bütün sütunları + tahsilat.
const satir = (id, cikis, ek = {}) => ({
  id,
  plaka: `ZZ${id}`,
  giris_at: '2026-02-14 08:00:00+03',
  cikis_at: cikis,
  durum: 'KAPALI',
  ucret_kurus: 5000,
  indirim_kurus: 0,
  tahsil_kurus: 5000,
  odeme_yontemi: 'NAKIT',
  abonman_id: null,
  misafir_kurus: null,
  tahsilat: [{ durum: 'ONAYLANDI', iptal_of: null }],
  ...ek,
})

// Sunucunun sırası: en yeni çıkış üstte (cikis_at desc), gruplar karışık.
const sunucu = [
  satir('a1', '2026-02-14T20:00:00+03:00', { abonman_id: 'ab-1', ucret_kurus: 0, tahsil_kurus: 0, odeme_yontemi: null, tahsilat: [] }),
  satir('m1', '2026-02-14T19:00:00+03:00', { misafir_kurus: 0, ucret_kurus: 0, tahsil_kurus: 0, odeme_yontemi: null, tahsilat: [] }),
  satir('s1', '2026-02-14T18:00:00+03:00', { misafir_kurus: 7500, ucret_kurus: 7500, tahsil_kurus: 7500 }),
  satir('n1', '2026-02-14T17:00:00+03:00'),
  satir('a2', '2026-02-14T16:00:00+03:00', { abonman_id: 'ab-2', ucret_kurus: 3000, tahsil_kurus: 0, odeme_yontemi: null, tahsilat: [] }),
  satir('n2', '2026-02-14T21:00:00+03:00'),
  satir('m2', '2026-02-14T15:00:00+03:00', { misafir_kurus: 0, ucret_kurus: 0, tahsil_kurus: 0, odeme_yontemi: null, tahsilat: [] }),
]

const sirali = cikanSirala(sunucu)
// 1. Gruplar: normal + Sabit ücretli (en yeni üstte), Misafir, Abonman.
esit('Gişe sırası', sirali.map((b) => b.id), ['n2', 's1', 'n1', 'm1', 'm2', 'a1', 'a2'])
// 2. Kopya döner; sunucunun dizisi bozulmaz.
esit('kopya', sunucu.map((b) => b.id), ['a1', 'm1', 's1', 'n1', 'a2', 'n2', 'm2'])
// 3. Çıkış saati olmayan (vardiya_raporu "nulls last") kendi grubunun sonunda.
esit(
  'çıkışsız sona',
  cikanSirala([satir('x', null), satir('y', '2026-02-14T10:00:00+03:00')]).map((b) => b.id),
  ['y', 'x'],
)
// 4. Aynı anda iki çıkış: id azalan (sunucunun "id desc" kuralı).
esit(
  'aynı an id desc',
  cikanSirala([satir('k1', '2026-02-14T10:00:00+03:00'), satir('k2', '2026-02-14T10:00:00+03:00')]).map((b) => b.id),
  ['k2', 'k1'],
)
// 5. 126'dan önceki biçim (abonman_id / misafir_kurus yok): bugünkü gibi en yeni üstte.
esit(
  '126 öncesi',
  cikanSirala(sunucu.map(({ abonman_id, misafir_kurus, ...b }) => b)).map((b) => b.id),
  ['n2', 'a1', 'm1', 's1', 'n1', 'a2', 'm2'],
)

// 6. Etiketler, Gişe kartıyla aynı kurallar, bu satırlarla.
const bul = (id) => sunucu.find((b) => b.id === id)
esit('Sabit ücretli kırmızı', misafirEtiketi(bul('s1').misafir_kurus), { ad: 'Sabit ücretli', ton: 'danger' })
esit('Misafir sarı', misafirEtiketi(bul('m1').misafir_kurus), { ad: 'Misafir', ton: 'sari' })
esit('normalde etiket yok', misafirEtiketi(bul('n1').misafir_kurus), null)
esit('borçsuz Abonman: ödeme cipi yok', odemeCipiGoster(bul('a1')), false)
esit('borçsuz Misafir: ödeme cipi yok', odemeCipiGoster(bul('m1')), false)
esit('yıkamalı Abonman: ödeme cipi var', odemeCipiGoster(bul('a2')), true)
esit('Sabit ücretli: ödeme cipi var', odemeCipiGoster(bul('s1')), true)
esit('normal: ödeme cipi var', odemeCipiGoster(bul('n1')), true)

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
