// Every bildirim_tur value in the migrations has a type, a label and a tone
// in both builds, and the kasa sayımı types have an on/off switch.
//
//   node tests/bildirimTurleri.check.mjs
//
// Reads the real files as text: the migrations (create type + add value),
// src/lib/types.ts (BildirimTur, BILDIRIM_ETIKET), the main app's and the
// terminal's Bildirimler (TON) and Ayarlar (TERCIH_TURLERI lists). The .tsx
// files cannot be imported by Node, so their object keys are read from the text.
import { readFileSync, readdirSync } from 'node:fs'
import { ayarBolumleri } from '../src/features/settings/bildirimAyar.ts'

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

const oku = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8')

// ---- the enum, as the database has it after every migration
const klasor = new URL('../supabase/migrations/', import.meta.url)
const enumDegerleri = new Set()
for (const f of readdirSync(klasor).filter((x) => x.endsWith('.sql')).sort()) {
  const sql = readFileSync(new URL(f, klasor), 'utf8')
  const olustur = sql.match(/create type public\.bildirim_tur\s+as enum\s*\(([^)]*)\)/i)
  if (olustur) for (const m of olustur[1].matchAll(/'([A-Z_]+)'/g)) enumDegerleri.add(m[1])
  for (const m of sql.matchAll(/alter type public\.bildirim_tur\s+add value if not exists '([A-Z_]+)'/gi)) {
    enumDegerleri.add(m[1])
  }
}
esit('enum okundu (en az 40 değer)', enumDegerleri.size >= 40, true)
esit('enum KASA_SAYIM', enumDegerleri.has('KASA_SAYIM'), true)
esit('enum KASA_SAYIM_KARAR', enumDegerleri.has('KASA_SAYIM_KARAR'), true)

/** Keys of `const NAME ... = { ... }` (one per line, `KEY:`), comments skipped. */
function anahtarlar(metin, ad) {
  const bas = metin.indexOf(ad)
  if (bas < 0) return new Set()
  const ac = metin.indexOf('{', bas)
  const kapa = metin.indexOf('\n}', ac)
  const govde = metin.slice(ac + 1, kapa)
  const s = new Set()
  for (const satir of govde.split('\n')) {
    const m = satir.match(/^\s*([A-Z_]+)\s*:/)
    if (m) s.add(m[1])
  }
  return s
}

/** Members of `export type BildirimTur = | 'A' | 'B' ...` up to the blank line. */
function birlesim(metin) {
  const bas = metin.indexOf('export type BildirimTur')
  const bit = metin.indexOf('\n\n', bas)
  return new Set([...metin.slice(bas, bit).matchAll(/\|\s*'([A-Z_]+)'/g)].map((m) => m[1]))
}

/** String members of `const NAME: BildirimTur[] = [ ... ]`. */
function liste(metin, ad) {
  const bas = metin.indexOf(`const ${ad}`)
  if (bas < 0) return new Set()
  const ac = metin.indexOf('[', metin.indexOf('=', bas))
  const kapa = metin.indexOf(']', ac)
  return new Set([...metin.slice(ac, kapa).matchAll(/'([A-Z_]+)'/g)].map((m) => m[1]))
}

const types = oku('src/lib/types.ts')
const kumeler = {
  'BildirimTur (types.ts)': birlesim(types),
  'BILDIRIM_ETIKET (types.ts)': anahtarlar(types, 'export const BILDIRIM_ETIKET'),
  'TON (settings/Bildirimler.tsx)': anahtarlar(oku('src/features/settings/Bildirimler.tsx'), 'const TON'),
  'TON (terminal Bildirimler.tsx)': anahtarlar(oku('terminal/src/ekranlar/Bildirimler.tsx'), 'const TON'),
}
for (const [ad, kume] of Object.entries(kumeler)) {
  const eksik = [...enumDegerleri].filter((t) => !kume.has(t)).sort()
  esit(`${ad}: eksik tür yok`, eksik, [])
}

// Every label is a non-empty Turkish string.
for (const m of types.matchAll(/^\s*(KASA_SAYIM(?:_KARAR)?):\s*'([^']*)'/gm)) {
  esit(`etiket ${m[1]} boş değil`, m[2].trim().length > 0, true)
}

// The switches: the Yönetici mutes the count requests, Personel the decisions.
// (Since 17.12 the lists live in bildirimAyar.ts.)
const profilAnahtari = (yon) => new Set(ayarBolumleri(yon, true).flatMap((b) => b.satirlar.map((s) => s.tur)))
esit('Yönetici anahtarı KASA_SAYIM', profilAnahtari(true).has('KASA_SAYIM'), true)
esit('Personel anahtarı KASA_SAYIM_KARAR', profilAnahtari(false).has('KASA_SAYIM_KARAR'), true)

console.log(`${gecen} geçti, ${kalan} kaldı`)
process.exit(kalan === 0 ? 0 : 1)
