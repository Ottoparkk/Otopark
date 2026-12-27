// Owner 26.12, design "A": Tahsilat's button bar is the main button, then one
// row of up to three boxes (icon above the word): Tahsilat al, Sadece çıkış,
// Ücretsiz. White like the tabs; the same in the main app and the terminal.
// node tests/tahsilatCubugu.check.mjs
import { readFileSync } from 'node:fs'

let gecti = 0, kaldi = 0
function esit(ad, gercek, beklenen) {
  if (JSON.stringify(gercek) === JSON.stringify(beklenen)) { gecti++; return }
  kaldi++
  console.log(`✗ ${ad}\n  beklenen ${JSON.stringify(beklenen)}\n  gelen    ${JSON.stringify(gercek)}`)
}
const oku = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
/** The text between two marks, '' when either is missing. */
function arasi(s, bas, son) {
  const i = s.indexOf(bas)
  const j = i < 0 ? -1 : s.indexOf(son, i)
  return j < 0 ? '' : s.slice(i, j)
}
const adlar = (s) => [...s.matchAll(/ad: '([^']+)'/g)].map((m) => m[1])
const UC = ['Tahsilat al', 'Sadece çıkış', 'Ücretsiz']

// --- terminal ---
const t = oku('terminal/src/ekranlar/Bilet.tsx')
const tListe = arasi(t, 'const altEylemler: Eylem[]', '\n  return ')
esit('terminal: üç düğme, bu sırayla', adlar(tListe), UC)
const tBar = arasi(t, '<AltBar uclu={altEylemler.length > 0}>', '</AltBar>')
esit('terminal: ana düğme, sonra tek sıra', /<Dugme[\s\S]*buyuk[\s\S]*<EylemSirasi eylemler=\{altEylemler\} \/>/.test(tBar), true)
esit('terminal: çubukta eski ikili sıra yok', tBar.includes('dugme-cifti'), false)

const css = oku('terminal/src/stil.css')
const kural = (sec) => arasi(css, `\n${sec} {`, '}')
const px = (sec, oz) => Number((kural(sec).match(new RegExp(`(?:^|[\\s;{])${oz}: (\\d+)px`)) ?? [])[1] ?? 0)
esit('terminal: çubuk sekmeler gibi beyaz', /background: var\(--surface\)/.test(kural('.alt-bar-tahsil')), true)
esit('terminal: kutular ≥ 44 px', px('.eylem-kutu', 'height') >= 44, true)
// İptal İste, the page's last button, was half under the bar (26.12). The
// page leaves 96 + 12 px of its own under it; the bar starts 60 px up (tabs).
const tek = 1 + 8 + px('.alt-bar-tahsil .dugme-ana', 'min-height') + 8
const uclu = tek + px('.eylem-kutu', 'height') + 8
const bosluk = (sec) => px(sec, 'height') + 96 + 12 - 60
esit('terminal: boşluk tek düğmeli çubuğu geçer', px('.bosluk-tek', 'height') > 0 && bosluk('.bosluk-tek') >= tek, true)
esit('terminal: boşluk üç kutulu çubuğu geçer', uclu > tek + 8 && bosluk('.bosluk-uclu') >= uclu, true)

// --- main app ---
const a = oku('src/features/gise/Cikis.tsx')
esit('ana uygulama: üç düğme, bu sırayla', adlar(arasi(a, 'const altEylemler: Eylem[]', '\n  return ')), UC)
const aBar = arasi(a, '<AltCubuk gomulu={Boolean(kart)}>', '</AltCubuk>')
esit('ana uygulama: çubukta kutu sırası', /size="lg"[\s\S]*<EylemSirasi eylemler=\{altEylemler\} \/>/.test(aBar), true)
esit('ana uygulama: çubukta başka ikincil düğme yok', aBar.includes('variant="secondary"'), false)
esit('ana uygulama: kutular ≥ 44 px', /min-h-\[(4[4-9]|[5-9]\d)px\]/.test(arasi(a, 'function EylemSirasi', '\n}')), true)
esit('ana uygulama: çubuk beyaz', /<FloatingBar yuzey>/.test(a), true)

console.log(`${gecti} geçti, ${kaldi} kaldı`)
if (kaldi) process.exit(1)
