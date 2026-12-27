/**
 * kart-oku — a second read for cards whose plate the bridge could not read (138).
 *
 * Called by the database itself: every minute ikinci_okuma_tetikle() POSTs
 * here through pg_net, only while a card is waiting. Which cards, how many a
 * day (60) and what a read may change are all decided in SQL
 * (ikinci_okuma_sirasi, ikinci_okuma_yaz). This function only fetches the
 * stored photo and asks the model once.
 *
 * Auth: the x-temizlik-secret header vs FOTO_TEMIZLIK_SECRET, as foto-temizle:
 * same caller, same settings row, nothing new to set up. JWT verification is
 * OFF because pg_net presents none. The worst a leaked secret allows is
 * running the same capped queue early.
 *
 * Logs counts only, never plates.
 */
import { createClient } from 'npm:@supabase/supabase-js@2.112.3'
import { json, safeEqual } from '../_shared/http.ts'
import { bytesToBase64, kartOku } from '../_shared/ocr.ts'

const KOVA = 'plaka-foto'
/** Cards per call; the next minute takes the rest. */
const BIR_SEFERDE = 5

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return json({ hata: 'Yalnızca POST.' }, 405)

  const expected = Deno.env.get('FOTO_TEMIZLIK_SECRET') ?? ''
  const given = req.headers.get('x-temizlik-secret') ?? ''
  if (expected.length < 16 || !safeEqual(given, expected)) {
    console.warn('kart-oku: yetkisiz istek')
    return json({ hata: 'Yetkisiz.' }, 401)
  }

  const admin = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    { auth: { persistSession: false } },
  )

  const { data, error } = await admin.rpc('ikinci_okuma_sirasi', { p_en_cok: BIR_SEFERDE })
  if (error) {
    console.error('kart-oku: sıra alınamadı:', error.message)
    return json({ hata: 'Sıra alınamadı.' }, 500)
  }
  const kartlar = (data ?? []) as { kart_id: string; foto: string }[]

  const sonuclar = await Promise.all(
    kartlar.map(async (k) => {
      const bas = Date.now()
      let satir: Record<string, unknown>
      try {
        const { data: dosya, error: indirme } = await admin.storage.from(KOVA).download(k.foto)
        if (indirme || !dosya) throw new Error(`fotoğraf alınamadı: ${indirme?.message ?? 'boş'}`)
        const okuma = await kartOku(
          bytesToBase64(new Uint8Array(await dosya.arrayBuffer())),
          'image/jpeg',
        )
        satir = {
          p_tur: okuma.tur,
          p_plaka: okuma.plaka,
          p_guven: okuma.guven,
          p_ham: { ...(okuma.raw as Record<string, unknown>), gecen_ms: Date.now() - bas },
        }
      } catch (e) {
        const hata = (e instanceof Error ? e.message : String(e)).slice(0, 200)
        console.error('kart-oku: okunamadı:', hata)
        satir = { p_tur: null, p_plaka: null, p_guven: null, p_ham: { hata } }
      }
      const { error: yazma } = await admin.rpc('ikinci_okuma_yaz', { p_kart: k.kart_id, ...satir })
      if (yazma) console.error('kart-oku: sonuç yazılamadı:', yazma.message)
      return satir.p_tur !== null && !yazma
    }),
  )

  const okunan = sonuclar.filter(Boolean).length
  console.log(`kart-oku: ${kartlar.length} kart, ${okunan} okundu`)
  return json({ kart: kartlar.length, okunan }, 200)
})
