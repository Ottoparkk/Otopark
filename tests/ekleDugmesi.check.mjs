// Owner 17.12: the header "+" on Abonman and Sabit Fiyatlı ve Misafirler is
// "Ekle +" (word first, then the plus), main app and terminal. Personel's
// add button is the same one. node tests/ekleDugmesi.check.mjs
import { readFileSync, existsSync } from 'node:fs'

let gecti = 0, kaldi = 0
function esit(ad, gercek, beklenen) {
  if (JSON.stringify(gercek) === JSON.stringify(beklenen)) { gecti++; return }
  kaldi++
  console.log(`✗ ${ad}\n  beklenen ${JSON.stringify(beklenen)}\n  gelen    ${JSON.stringify(gercek)}`)
}
const oku = (p) => (existsSync(new URL(`../${p}`, import.meta.url)) ? readFileSync(new URL(`../${p}`, import.meta.url), 'utf8') : '')

const bilesen = oku('src/components/ui/EkleDugmesi.tsx')
esit('ortak düğme var', bilesen !== '', true)
esit('önce "Ekle", sonra +', /Ekle\s*\n?\s*<IconArti/.test(bilesen), true)
esit('dokunma alanı ≥ 44 px', /min-h-\[44px\]/.test(bilesen), true)

for (const p of ['src/features/abonman/AbonmanListe.tsx', 'src/features/misafir/MisafirListe.tsx', 'src/features/yonetim/Personel.tsx']) {
  const s = oku(p)
  esit(`${p}: EkleDugmesi kullanır`, /<EkleDugmesi\b/.test(s), true)
  esit(`${p}: yalnız + simgeli kare düğme yok`, /size-11 items-center justify-center rounded-chip bg-accent/.test(s), false)
}

const t = oku('terminal/src/ekranlar/Abonman.tsx')
esit('terminal Abonman: "Ekle +"', /class="ust-ekle"/.test(t) && /Ekle \+/.test(t), true)
esit('terminal stil: ust-ekle var', /\.ust-ekle\s*\{/.test(oku('terminal/src/stil.css')), true)

console.log(`${gecti} geçti, ${kaldi} kaldı`)
if (kaldi) process.exit(1)
