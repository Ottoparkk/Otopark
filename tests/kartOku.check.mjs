// İkinci okuma (138): köprünün okuyamadığı kartı YALNIZCA Haiku 5.5 okur.
//
//   node tests/kartOku.check.mjs
//
// Sahip 27.12: "only haiku 5.5 i dont want it to be expensive". Bu yüzden
// burada sabitlenen: tek model, tek ödenen istek, ne Sonnet ikinci görüşü ne
// başka yedek. Ağ ve Deno.env taklit edilir; sağlayıcıya istek gitmez.
import { register } from 'node:module'
import { readFileSync } from 'node:fs'

const kanca =
  'export async function resolve(s, c, n) {' +
  ' if (s.startsWith("npm:zod@")) return n("zod", c);' +
  ' return n(s, c) }'
register('data:text/javascript,' + encodeURIComponent(kanca), import.meta.url)
globalThis.Deno = { env: { get: () => 'test' } }

const { kartOku } = await import('../supabase/functions/_shared/ocr.ts')
const vlm = await import('../supabase/functions/_shared/vlm.ts')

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

const HAIKU = 'claude-haiku-5-5'
const ALAN = { nesne: 'arac', plaka: '34ABC123', guven: 0.97, okunamadi: false, il: '34', harfler: 'ABC', rakamlar: '123' }
let istekler = []
function sahne(alan, ek = {}) {
  istekler = []
  globalThis.fetch = (url, o) => {
    istekler.push(JSON.parse(o.body))
    if (ek.durum) return Promise.resolve(new Response('hata', { status: ek.durum }))
    return Promise.resolve(Response.json({
      model: HAIKU, stop_reason: ek.stop ?? 'end_turn', usage: { input_tokens: 1, output_tokens: 1 },
      content: [{ type: 'thinking', thinking: '' }, { type: 'text', text: JSON.stringify({ ...ALAN, ...alan }) }],
    }))
  }
}
const oku = async () => {
  try {
    const s = await kartOku('AAAA', 'image/jpeg')
    return { tur: s.tur, plaka: s.plaka, guven: s.guven }
  } catch (e) {
    return { hata: String(e.message) }
  }
}
const modeller = () => istekler.map((i) => i.model)

sahne({})
esit('araç: plaka ve güven', await oku(), { tur: 'ARAC', plaka: '34ABC123', guven: 0.97 })
esit('araç: tek istek, Haiku 5.5', modeller(), [HAIKU])
const g = istekler[0]
esit('şema nesneyi sorar', g.output_config?.format?.schema?.properties?.nesne?.enum, ['arac', 'insan', 'esya', 'bos'])
esit('efor düşük', g.output_config?.effort, 'low')
esit('görsel metinden önce', g.messages[0].content.map((c) => c.type), ['image', 'text'])
esit('kart istemi plaka kurallarını taşır', /Q, W ve X KULLANILMAZ/.test(g.messages[0].content[1].text), true)
esit('kart istemi ana nesneyi sorar', /nesne/.test(g.messages[0].content[1].text), true)

// 0,50–0,65: plaka-oku burada Sonnet'e sorar. İkinci okuma ASLA sormaz.
sahne({ guven: 0.6 })
esit('sınırda okuma: değişmeden döner', await oku(), { tur: 'ARAC', plaka: '34ABC123', guven: 0.6 })
esit('sınırda okuma: Sonnet yok', modeller(), [HAIKU])

sahne({}, { stop: 'refusal' })
esit('ret: hata olur', 'hata' in (await oku()), true)
esit('ret: başka modele gidilmez', modeller(), [HAIKU])

sahne({ rakamlar: '128' })
esit('iki yazım çelişirse güven düşer', (await oku()).guven, vlm.CELISKI_TAVANI)

sahne({ okunamadi: true })
esit('okunamadı: plaka boş', await oku(), { tur: 'ARAC', plaka: '', guven: 0 })

const BOS = { plaka: '', guven: 0, okunamadi: true, il: '', harfler: '', rakamlar: '' }
for (const [nesne, tur] of [['insan', 'INSAN'], ['esya', 'ESYA'], ['bos', 'BOS']]) {
  sahne({ ...BOS, nesne })
  esit(`${nesne}: araç değil`, await oku(), { tur, plaka: '', guven: 0 })
}
// İnsan dedi ama plaka da yazdı: arkadaki park hâlindeki aracın plakası
// olabilir. Kart ne kapanır ne plaka işlenir.
sahne({ nesne: 'insan' })
esit('çelişkili cevap: kart insana kalır', await oku(), { tur: 'ARAC', plaka: '', guven: 0 })

sahne({}, { durum: 529 })
esit('sunucu hatası: hata olur', /529/.test((await oku()).hata ?? ''), true)
esit('sunucu hatası: tek istek', istekler.length, 1)

// Edge Function'ın kaynağı: gizli başlık, iş listesi, sonuç yazımı.
const kaynak = readFileSync(new URL('../supabase/functions/kart-oku/index.ts', import.meta.url), 'utf8')
esit('kart-oku gizli başlığı sabit sürede karşılaştırır', /safeEqual\(given, expected\)/.test(kaynak), true)
esit('kart-oku işi veritabanından alır', /rpc\('ikinci_okuma_sirasi'/.test(kaynak), true)
esit('kart-oku sonucu veritabanına yazar', /rpc\('ikinci_okuma_yaz'/.test(kaynak), true)
esit('kart-oku model seçmez', /claude|plakaOku/.test(kaynak.replace(/\/\*[\s\S]*?\*\/|\/\/.*/g, '')), false)

console.log(`${gecen} geçti, ${kalan} kaldı`)
process.exit(kalan > 0 ? 1 : 0)
