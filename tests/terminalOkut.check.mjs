// P2 terminal "Okut" (owner 09.12): photo → plate → the open ticket, or a new
// ticket and its Giriş fişi. Exact plate only; one character off opens new.
//
//   node tests/terminalOkut.check.mjs
import { normalizePlaka, plakaGecerli } from '../src/lib/plaka.ts'
import { okut, okutKarari } from '../terminal/src/okutIslem.ts'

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

// --- okutKarari: the open ticket with exactly this plate -------------------------------
const LISTE = [
  { id: 'b1', plaka: '07APG42' },
  { id: 'b2', plaka: '34ABC123' },
  { id: 'b3', plaka: '34ABC1234' },
]
esit('tam eşleşme', okutKarari('34 abc 123', LISTE, normalizePlaka), 'b2')
esit('içeren ama farklı plaka değil', okutKarari('34ABC12', LISTE, normalizePlaka), null)
esit('bir karakter fark → yok (sahip)', okutKarari('07APG042', LISTE, normalizePlaka), null)
esit('boş liste', okutKarari('34ABC123', [], normalizePlaka), null)

// --- okut: a fake server + recorded calls -----------------------------------------------
function kur(o = {}) {
  const kayit = []
  const s = { ad: 'sunucu' }
  const a = {
    normalizePlaka,
    plakaGecerli,
    fotoYolu: (yon, plaka) => `2026-12-09/${yon}-${plaka}-x.jpg`,
    plakaOku: (sv, b64) => {
      kayit.push(['oku', b64])
      if (o.oku instanceof Error) return Promise.reject(o.oku)
      return Promise.resolve(o.oku === undefined ? { plaka: '34ABC123', log_id: 'l1' } : o.oku)
    },
    acikBiletler: (sv, q) => {
      kayit.push(['ara', q])
      const r = typeof o.ara === 'function' ? o.ara() : o.ara
      if (r instanceof Error) return Promise.reject(r)
      return Promise.resolve(r || [])
    },
    girisAc: (sv, g, ar) => {
      kayit.push(['ac', { plaka: g.plaka, islemId: g.islemId, kanit: g.kanit, okuma: g.okuma, aracBilgi: g.aracBilgi }])
      if (o.ac instanceof Error) return Promise.reject(o.ac)
      return Promise.resolve(o.ac || { biletId: 'yeni1', uyari: null })
    },
  }
  return { s, a, kayit }
}
const ISLEM = '11111111-2222-4333-8444-555555555555'
const G = { okumaBase64: 'QkFTRTY0', kanit: 'BLOB', islemId: ISLEM }
const adlar = (k) => k.map((x) => x[0])

{
  const { s, a, kayit } = kur({ ara: [{ id: 'b2', plaka: '34ABC123' }] })
  esit('açık bilet → o bilet', await okut(s, G, a), { tur: 'BILET', biletId: 'b2', plaka: '34ABC123' })
  esit('açık bilet → giriş açılmaz', adlar(kayit), ['oku', 'ara'])
  esit('arama okunan plakayla', kayit[1][1], '34ABC123')
}
{
  // Abonman / Misafir tickets are open tickets too: the same rule.
  const { s, a } = kur({ oku: { plaka: '16MBY67', log_id: 'l2' }, ara: [{ id: 'ab', plaka: '16MBY67', abonman_id: 'x' }] })
  esit('abonman bileti de bulunur', await okut(s, G, a), { tur: 'BILET', biletId: 'ab', plaka: '16MBY67' })
}
{
  const { s, a, kayit } = kur({ oku: { plaka: '07APG042', log_id: 'l3' }, ara: [{ id: 'b1', plaka: '07APG42' }] })
  esit('bir karakter fark → yeni bilet', await okut(s, G, a), { tur: 'YENI', biletId: 'yeni1', plaka: '07APG042', uyari: null })
  esit('yeni bilet girdisi', kayit[2][1], { plaka: '07APG042', islemId: ISLEM, kanit: 'BLOB', okuma: { plaka: '07APG042', log_id: 'l3' }, aracBilgi: null })
}
{
  const { s, a, kayit } = kur({ ac: { biletId: 'yeni2', uyari: 'Fotoğraf yüklenemedi, kayıt fotoğrafsız açıldı.' } })
  esit('bilet yok → açılır, uyarı taşınır', await okut(s, G, a), {
    tur: 'YENI',
    biletId: 'yeni2',
    plaka: '34ABC123',
    uyari: 'Fotoğraf yüklenemedi, kayıt fotoğrafsız açıldı.',
  })
  esit('sıra: oku, ara, aç', adlar(kayit), ['oku', 'ara', 'ac'])
}
{
  const { s, a, kayit } = kur({ oku: { plaka: null, log_id: 'l4' } })
  esit('zayıf okuma → elle', await okut(s, G, a), { tur: 'ELLE', hata: 'Plaka okunamadı. Plakayı yazın.', plaka: null, okuma: { plaka: null, log_id: 'l4' } })
  esit('zayıf okuma → hiçbir şey açılmaz', adlar(kayit), ['oku'])
}
{
  const { s, a, kayit } = kur({ oku: new Error('Plaka okuma kapalı.') })
  esit('okuma kapalı → elle', await okut(s, G, a), { tur: 'ELLE', hata: 'Plaka okuma kapalı.', plaka: null, okuma: null })
  esit('okuma kapalı → açılmaz', adlar(kayit), ['oku'])
}
{
  const { s, a } = kur({ oku: new Error('') })
  esit('boş hata metni', (await okut(s, G, a)).hata, 'Plaka okunamadı. Plakayı yazın.')
}
{
  const { s, a, kayit } = kur({ ara: new Error('Bağlantı yok.') })
  esit('arama hatası → elle, plaka dolu', await okut(s, G, a), { tur: 'ELLE', hata: 'Bağlantı yok.', plaka: '34ABC123', okuma: { plaka: '34ABC123', log_id: 'l1' } })
  esit('arama hatası → açılmaz', adlar(kayit), ['oku', 'ara'])
}
{
  // Someone opened the same plate meanwhile: look again and show that ticket.
  let n = 0
  const { s, a, kayit } = kur({
    ara: () => (n++ === 0 ? [] : [{ id: 'baska', plaka: '34ABC123' }]),
    ac: new Error('Bu plaka için zaten açık bir bilet var: 34ABC123'),
  })
  esit('aynı anda açılmış → o bilet', await okut(s, G, a), { tur: 'BILET', biletId: 'baska', plaka: '34ABC123' })
  esit('yeniden aranır', adlar(kayit), ['oku', 'ara', 'ac', 'ara'])
}
{
  const { s, a } = kur({ ac: new Error('Vardiya açık değil.') })
  esit('açma hatası → elle, plaka dolu', await okut(s, G, a), {
    tur: 'ELLE',
    hata: 'Vardiya açık değil.',
    plaka: '34ABC123',
    okuma: { plaka: '34ABC123', log_id: 'l1' },
  })
}
{
  // A typed plate after ELLE: no second read, the same lookup-then-open path.
  const okuma = { plaka: null, log_id: 'l4' }
  const { s, a, kayit } = kur()
  esit('elle plaka → açılır', await okut(s, { ...G, plakaElle: '35 ta 530', okuma }, a), { tur: 'YENI', biletId: 'yeni1', plaka: '35TA530', uyari: null })
  esit('elle plaka → okuma yok', adlar(kayit), ['ara', 'ac'])
  esit('elle plaka → aynı işlem ve okuma kaydı', kayit[1][1], { plaka: '35TA530', islemId: ISLEM, kanit: 'BLOB', okuma, aracBilgi: null })
}
{
  const { s, a } = kur({ ara: [{ id: 'b9', plaka: '35TA530' }] })
  esit('elle plaka → açık bilet', await okut(s, { ...G, plakaElle: '35TA530' }, a), { tur: 'BILET', biletId: 'b9', plaka: '35TA530' })
}
{
  const { s, a, kayit } = kur()
  esit('elle geçersiz plaka', await okut(s, { ...G, plakaElle: ' - ' }, a), { tur: 'ELLE', hata: 'Plakayı kontrol edin.', plaka: null, okuma: null })
  esit('geçersiz → hiçbir çağrı', kayit.length, 0)
}
{
  // A server read that is not a valid plate is treated as unread.
  const { s, a, kayit } = kur({ oku: { plaka: '?', log_id: 'l5' } })
  esit('geçersiz okuma → elle', (await okut(s, G, a)).tur, 'ELLE')
  esit('geçersiz okuma → açılmaz', adlar(kayit), ['oku'])
}

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan) process.exit(1)
