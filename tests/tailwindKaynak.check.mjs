// Tailwind scans the whole project for class names. The camera clips in
// reports/ end in .ts, so it read 19 GB of video as TypeScript and a build
// took 7 minutes (27.12). reports/ must stay out of the scan.
//
//   node tests/tailwindKaynak.check.mjs
import { readFileSync } from 'node:fs'

const css = readFileSync(new URL('../src/styles/index.css', import.meta.url), 'utf8')
const yol = /^@source not '([^']+)';/m.exec(css)
const hedef = yol && new URL(yol[1] + '/', new URL('../src/styles/', import.meta.url)).href
const beklenen = new URL('../reports/', import.meta.url).href
if (hedef !== beklenen) {
  console.error(`FAIL reports/ Tailwind taramasında (${hedef ?? '@source not yok'})`)
  process.exit(1)
}
console.log('1 geçti, 0 kaldı')
