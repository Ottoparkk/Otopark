// PL/pgSQL: an IF / ELSIF condition ends at the FIRST `then` outside
// parentheses. A bare `case when … then … end` inside the condition is
// therefore cut off at the CASE's own `then`, and CREATE FUNCTION fails with
// "syntax error at end of input" (094, owner 29.11). Same for WHILE … LOOP.
// Wrap such a CASE in parentheses.
//
//   node tests/plpgsqlIf.check.mjs
//
// Reads every file in supabase/migrations/ (comments and '…' strings are
// blanked first; $…$ bodies are kept, since they are the PL/pgSQL code).
import fs from 'node:fs'
import path from 'node:path'

const KLASOR = path.join(import.meta.dirname, '..', 'supabase', 'migrations')

function temizle(s) {
  let o = ''
  let i = 0
  while (i < s.length) {
    if (s.startsWith('--', i)) {
      while (i < s.length && s[i] !== '\n') { o += ' '; i++ }
      continue
    }
    if (s.startsWith('/*', i)) {
      const j = s.indexOf('*/', i + 2)
      const son = j < 0 ? s.length : j + 2
      o += s.slice(i, son).replace(/[^\n]/g, ' ')
      i = son
      continue
    }
    if (s[i] === "'") {
      let j = i + 1
      while (j < s.length) {
        if (s[j] === "'" && s[j + 1] === "'") { j += 2; continue }
        if (s[j] === "'") break
        j++
      }
      o += s.slice(i, j + 1).replace(/[^\n]/g, ' ')
      i = j + 1
      continue
    }
    o += s[i]
    i++
  }
  return o
}

// Returns the 1-based lines of IF / ELSIF / WHILE conditions that hold a
// CASE at parenthesis depth 0.
export function caseIceren(sql) {
  const t = temizle(sql).toLowerCase()
  const bulunan = []
  const re = /(^|[\s;(])(if|elsif|while)\s/g
  let m
  while ((m = re.exec(t))) {
    const bas = m.index + m[1].length
    const once = t.slice(Math.max(0, bas - 12), bas)
    if (/\bend\s+$/.test(once)) continue // "end if"
    const bitis = m[2] === 'while' ? 'loop' : 'then'
    let derinlik = 0
    let caseVar = false
    const kelime = /[a-z_]+|[();]/g
    kelime.lastIndex = bas + m[2].length
    let k
    while ((k = kelime.exec(t))) {
      const w = k[0]
      if (w === ';') break // "if exists" in DDL, etc.
      if (w === '(') derinlik++
      else if (w === ')') derinlik--
      else if (derinlik === 0 && w === 'case') caseVar = true
      else if (derinlik === 0 && w === bitis) break
    }
    if (caseVar) bulunan.push(t.slice(0, bas).split('\n').length)
  }
  return bulunan
}

let hata = 0
// The rule itself, on small samples.
const ornekler = [
  ['if a or b + case when x = 1 then 1 else 0 end < 3 then', [1]],
  ['if a or b + (case when x = 1 then 1 else 0 end) < 3 then', []],
  ['elsif case when x then true end then', [1]],
  ['end if;\nif x then y := case when z then 1 end; end if;', []],
  ["alter table t add column if not exists c text; select case when 'if' then 1 end;", []],
]
for (const [sql, beklenen] of ornekler) {
  const g = JSON.stringify(caseIceren(sql))
  if (g !== JSON.stringify(beklenen)) {
    console.log('KURAL HATASI', JSON.stringify(sql), '→', g, 'beklenen', JSON.stringify(beklenen))
    hata++
  }
}

for (const ad of fs.readdirSync(KLASOR).filter((f) => f.endsWith('.sql')).sort()) {
  for (const satir of caseIceren(fs.readFileSync(path.join(KLASOR, ad), 'utf8'))) {
    console.log(`HATA ${ad}:${satir} — IF/ELSIF/WHILE koşulunda parantezsiz CASE`)
    hata++
  }
}

if (hata) {
  console.log(`\n${hata} hata`)
  process.exit(1)
}
console.log('plpgsqlIf: tüm göçler temiz')
