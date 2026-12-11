// Park yerleri are gone from the main app too (owner 10.12; the terminal
// dropped them on 29.11). No screen shows, picks or sets a bay. The DB
// tables and RPCs stay; Kapasite stays, Doluluk needs it.
//
//   node tests/parkYeriYok.check.mjs
import { readFileSync } from 'node:fs'

let gecen = 0
let kalan = 0
const oku = (yol) => readFileSync(new URL('../' + yol, import.meta.url), 'utf8')
// Comments may still name the old feature; only code counts.
const kod = (yol) =>
  oku(yol)
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/\{\/\*[\s\S]*?\*\/\}/g, '')
    .split('\n')
    .map((s) => s.replace(/(^|\s)\/\/.*$/, ''))
    .join('\n')

function yok(yol, parcalar) {
  const k = kod(yol)
  for (const p of parcalar) {
    if (k.includes(p)) {
      kalan += 1
      console.log(`FAIL ${yol}: "${p}" hâlâ var`)
    } else gecen += 1
  }
}
function var_(yol, parcalar) {
  const k = kod(yol)
  for (const p of parcalar) {
    if (k.includes(p)) gecen += 1
    else {
      kalan += 1
      console.log(`FAIL ${yol}: "${p}" yok`)
    }
  }
}

yok('src/features/gise/Gise.tsx', ['ParkYerleri', "'../yerler/Yerler'", 'yerKod'])
yok('src/features/gise/Giris.tsx', ['useParkYeriDurumu', 'label="Park yeri"', 'Yer atanmadı', 'Park yeri ${', 'yerkodu'])
yok('src/features/gise/components.tsx', ['k="Park yeri"', 'yerKod'])
yok('src/features/gise/BiletDetay.tsx', ['useYerKodlari', 'yerKod'])
yok('src/features/gise/Cikis.tsx', ['useYerKodlari', 'yerKod'])
yok('src/features/abonman/AbonmanListe.tsx', ['Ayrılmış yer', 'useParkYerleri'])
yok('src/features/abonman/AbonmanDetay.tsx', ['Ayrılmış yer', 'useParkYerleri', 'park_yeri_id'])
yok('src/features/yonetim/OtoparkAyarlari.tsx', ['Engelli', 'Rezerve', 'useYerDuzeniUret', 'useTumParkYerleri', 'yerkodu'])
var_('src/features/yonetim/OtoparkAyarlari.tsx', ['Kapasite'])
yok('src/features/yonetim/Panel.tsx', ['park yerleri'])
yok('src/features/istisna/Istisnalar.tsx', ['yer_kod'])
// Owner 11.12: the bay hooks and their cache refreshes went too.
yok('src/features/gise/api.ts', ['useParkYerleri', 'useParkYeriDurumu', 'useYerKodlari', 'yerkodu', 'park_yeri_durumu', 'dolu_yerler'])
yok('src/features/finans/api.ts', ['park_yeri_durumu', 'dolu_yerler'])

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
