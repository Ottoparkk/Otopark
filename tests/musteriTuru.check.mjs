// Gişe's customer-type filter (owner 11.12): Tümü (default), Abone, Misafir,
// Sabit ücretli, Müşteri. İçeride filters the list it has; Çıkanlar is paged,
// so its filter goes into the server query.
//
//   node tests/musteriTuru.check.mjs
import {
  MUSTERI_FILTRELERI,
  musteriTuru,
  musteriSuz,
  musteriSorgusu,
  musteriParametreleri,
} from '../src/features/gise/musteriTuru.ts'

let gecen = 0
let kalan = 0
function esit(ad, gercek, beklenen) {
  if (JSON.stringify(gercek) === JSON.stringify(beklenen)) gecen += 1
  else {
    kalan += 1
    console.log(`FAIL ${ad}:\n  ${JSON.stringify(gercek)}\n≠ ${JSON.stringify(beklenen)}`)
  }
}

const abone = { id: 'a', abonman_id: 'ab1', misafir_kurus: null }
// An abonman ticket is Abone even if a misafir price was ever set on it.
const aboneMisafir = { id: 'am', abonman_id: 'ab2', misafir_kurus: 0 }
const misafir = { id: 'm', abonman_id: null, misafir_kurus: 0 }
const sabit = { id: 's', abonman_id: null, misafir_kurus: 15000 }
const musteri = { id: 'n', abonman_id: null, misafir_kurus: null }
const eski = { id: 'e', abonman_id: null } // misafir_kurus absent (older rows)
const hepsi = [abone, aboneMisafir, misafir, sabit, musteri, eski]

esit('seçenekler ve sıra', MUSTERI_FILTRELERI.map((f) => [f.deger, f.etiket]), [
  ['TUMU', 'Tümü'],
  ['ABONE', 'Abone'],
  ['MISAFIR', 'Misafir'],
  ['SABIT', 'Sabit ücretli'],
  ['MUSTERI', 'Müşteri'],
])

esit('tür', hepsi.map(musteriTuru), ['ABONE', 'ABONE', 'MISAFIR', 'SABIT', 'MUSTERI', 'MUSTERI'])

esit('tümü: hepsi, sıra aynı', musteriSuz(hepsi, 'TUMU').map((b) => b.id), ['a', 'am', 'm', 's', 'n', 'e'])
esit('abone', musteriSuz(hepsi, 'ABONE').map((b) => b.id), ['a', 'am'])
esit('misafir', musteriSuz(hepsi, 'MISAFIR').map((b) => b.id), ['m'])
esit('sabit', musteriSuz(hepsi, 'SABIT').map((b) => b.id), ['s'])
esit('müşteri', musteriSuz(hepsi, 'MUSTERI').map((b) => b.id), ['n', 'e'])
esit('tümü yeni dizi', musteriSuz(hepsi, 'TUMU') !== hepsi, true)

// Server filters for the paged Çıkanlar query, as [operator, column, value]:
// the same four kinds as `musteriTuru`, so a row and the list cannot disagree.
esit('sorgu: tümü', musteriSorgusu('TUMU'), [])
esit('sorgu: abone', musteriSorgusu('ABONE'), [['not_is', 'abonman_id', null]])
esit('sorgu: misafir', musteriSorgusu('MISAFIR'), [['is', 'abonman_id', null], ['eq', 'misafir_kurus', 0]])
esit('sorgu: sabit', musteriSorgusu('SABIT'), [['is', 'abonman_id', null], ['gt', 'misafir_kurus', 0]])
esit('sorgu: müşteri', musteriSorgusu('MUSTERI'), [['is', 'abonman_id', null], ['is', 'misafir_kurus', null]])

// The query and the client rule agree on every sample row.
const uyar = (b, [op, kolon, deger]) => {
  const v = b[kolon] ?? null
  if (op === 'is') return v === deger
  if (op === 'not_is') return v !== deger
  if (op === 'eq') return v === deger
  if (op === 'gt') return v !== null && v > deger
  throw new Error(op)
}
for (const f of ['ABONE', 'MISAFIR', 'SABIT', 'MUSTERI']) {
  esit(`sorgu = istemci: ${f}`,
    hepsi.filter((b) => musteriSorgusu(f).every((k) => uyar(b, k))).map((b) => b.id),
    musteriSuz(hepsi, f).map((b) => b.id))
}

// The terminal's PostgREST query string, from the same conditions.
esit('parametre: tümü', musteriParametreleri('TUMU'), '')
esit('parametre: abone', musteriParametreleri('ABONE'), '&abonman_id=not.is.null')
esit('parametre: misafir', musteriParametreleri('MISAFIR'), '&abonman_id=is.null&misafir_kurus=eq.0')
esit('parametre: sabit', musteriParametreleri('SABIT'), '&abonman_id=is.null&misafir_kurus=gt.0')
esit('parametre: müşteri', musteriParametreleri('MUSTERI'), '&abonman_id=is.null&misafir_kurus=is.null')

// Owner 17.12, design "A": the menu sits on the İçeride / Çıkanlar row as
// plain text behind a thin line. At 360 px that row has ~90 px left, so the
// trigger uses a short name ("Sabit"); the menu keeps the full one.
esit('kısa adlar', MUSTERI_FILTRELERI.map((f) => f.kisa), ['Tümü', 'Abone', 'Misafir', 'Sabit', 'Müşteri'])
esit('menü adları aynı', MUSTERI_FILTRELERI.map((f) => f.etiket), ['Tümü', 'Abone', 'Misafir', 'Sabit ücretli', 'Müşteri'])
esit('kısa ad ≤ 7 harf', MUSTERI_FILTRELERI.every((f) => [...(f.kisa || '')].length <= 7), true)

import { readFileSync } from 'node:fs'
const oku = (y) => readFileSync(new URL('../' + y, import.meta.url), 'utf8')
// Main app: the type menu is inside the "Araç filtresi" row, not the other.
const ana = oku('src/features/gise/Cikis.tsx')
const arac = ana.slice(ana.indexOf('aria-label="Araç filtresi"'), ana.indexOf('aria-label="Liste filtresi"'))
const liste = ana.slice(ana.indexOf('aria-label="Liste filtresi"'), ana.indexOf('BolumBasligi metin="İçeride"'))
esit('ana: tür menüsü İçeride / Çıkanlar satırında', arac.includes('<MusteriMenusu'), true)
esit('ana: alt satırda tür menüsü yok', liste.includes('Müşteri türü') || liste.includes('MusteriMenusu'), false)
// Terminal: the select is in the same row as the İçeride / Çıkanlar chips.
const ter = oku('terminal/src/ekranlar/Gise.tsx')
const ilk = ter.slice(ter.indexOf("setFiltre('ICERIDE')"), ter.indexOf('<div class="cipler">', ter.indexOf("setFiltre('CIKAN')")))
esit('terminal: tür menüsü İçeride / Çıkanlar satırında', ilk.includes('aria-label="Müşteri türü"') && ilk.includes('musteri-metin'), true)
esit('terminal: CSS sınıfı var', oku('terminal/src/stil.css').includes('.musteri-metin'), true)

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
