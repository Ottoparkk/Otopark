/**
 * Gişe and ticket calls for the terminal (owner 28.11: the whole Personel
 * app). The same RPCs and arguments as src/features/gise/api.ts — no new
 * rights; the server re-checks everything. Type-only imports; plate helpers
 * come in as `a` (tests/terminalIslem.check.mjs).
 */
import type { AcikBilet, Bilet, BiletKapatSonuc, CikisDuzeltTalebi, GunlukOzet, OdemeYontemi, UcretsizSebep } from '../../src/lib/types'
import type { DuzeltOnizleme, DuzeltSecimi } from '../../src/features/gise/duzelt'
import type { normalizePlaka, plakaGecerli } from '../../src/lib/plaka'
import type { Sunucu } from './sunucu'
import type { Tarife } from '../../src/lib/types'
import type { fisTahminSecenekleri, parcala, onTahsilSecenekleri } from '../../src/features/fis/fisSecenek'
import type { kademeAraliklari } from '../../src/features/finans/kademe'
import type { sureMetni } from '../../src/features/fis/fisIcerik'
import type { onTahsilOnceden } from '../../src/lib/bilet'

export interface PlakaAraclari {
  normalizePlaka: typeof normalizePlaka
  plakaGecerli: typeof plakaGecerli
}

export type CikanBilet = Pick<
  Bilet,
  | 'id'
  | 'plaka'
  | 'giris_at'
  | 'cikis_at'
  | 'ucret_kurus'
  | 'indirim_kurus'
  | 'tahsil_kurus'
  | 'abonman_id'
  | 'misafir_kurus'
  | 'yikama_kurus'
  | 'ucretsiz_sebep'
  | 'cikis_kaynak'
  | 'durum'
  | 'odeme_yontemi'
  | 'kapatan_vardiya_id'
  | 'cikis_by'
>

const CIKAN_SUTUNLARI =
  'id,plaka,giris_at,cikis_at,ucret_kurus,indirim_kurus,tahsil_kurus,abonman_id,misafir_kurus,yikama_kurus,ucretsiz_sebep,cikis_kaynak,durum,odeme_yontemi,kapatan_vardiya_id,cikis_by'

/** The main app's page size (src/features/gise/api.ts). */
export const CIKAN_SAYFA = 20

export type OdemeFiltre = 'TUMU' | 'ALINDI' | 'ALINMADI'

export async function gunlukOzet(s: Sunucu): Promise<GunlukOzet | null> {
  const r = await s.rpc<GunlukOzet[] | null>('gunluk_ozet', {})
  return (r && r[0]) || null
}

/** 099 N3: camera input off while a camera still reports (the main app's Personel strip). */
export async function kameraGirisiKapali(s: Sunucu): Promise<boolean> {
  return (await s.rpc<boolean | null>('kamera_girisi_kapali', {})) === true
}

export async function acikBiletler(s: Sunucu, q: string): Promise<AcikBilet[]> {
  return (await s.rpc<AcikBilet[] | null>('acik_bilet_ara', { p_q: q })) || []
}

/**
 * İçeride search on the device (owner 29.11: searching was slow). The same
 * rule as `acik_bilet_ara` (082) over the list it returns with no search,
 * which is already newest first: plate contains the normalised query
 * (the "ends with" case is inside "contains"); exact match first, then
 * plates that start with it, then the rest; a typed search shows at most 50.
 */
export function icerideAra<T extends { plaka: string }>(liste: T[], q: string, normalize: typeof normalizePlaka): T[] {
  const n = normalize(q)
  if (!n) return liste
  const sira = (p: string) => (p === n ? 0 : p.indexOf(n) === 0 ? 1 : 2)
  return liste
    .filter((b) => b.plaka.indexOf(n) >= 0)
    .map((b, i) => ({ b, i, s: sira(b.plaka) }))
    .sort((x, y) => x.s - y.s || x.i - y.i)
    .slice(0, 50)
    .map((x) => x.b)
}

/**
 * Çıkanlar as the main app asks: a half-open [gte, lt) range from
 * `cikisAraligi`, the Ödeme filter on `tahsil_kurus` (the field the row's
 * chip reads), the plate search already normalised by the caller, and pages
 * of 20 with id breaking ties. RLS decides the rest (067).
 */
export function cikanlar(
  s: Sunucu,
  // `musteri`: musteriParametreleri's string (owner 11.12), '' or absent = Tümü.
  f: { gte: string; lt: string; odeme: OdemeFiltre; q: string; sayfa: number; musteri?: string },
): Promise<CikanBilet[]> {
  let sorgu =
    `select=${CIKAN_SUTUNLARI}&durum=eq.KAPALI` + `&cikis_at=gte.${encodeURIComponent(f.gte)}&cikis_at=lt.${encodeURIComponent(f.lt)}`
  if (f.odeme === 'ALINDI') sorgu += '&tahsil_kurus=gt.0'
  if (f.odeme === 'ALINMADI') sorgu += '&tahsil_kurus=eq.0'
  if (f.musteri) sorgu += f.musteri
  if (f.q) sorgu += `&plaka=ilike.*${encodeURIComponent(f.q)}*`
  // 107 (owner 02.12): normal and Sabit ücretli first, then Misafir, then
  // Abonman — the main app's order, from the server since the list is paged.
  sorgu += `&order=liste_sirasi.asc,cikis_at.desc,id.desc&limit=${CIKAN_SAYFA}&offset=${f.sayfa * CIKAN_SAYFA}`
  return s.sec<CikanBilet>('biletler', sorgu)
}

/** Which of these tickets already have an entry fiş (088, "Fiş ver"). */
export async function girisFisleri(s: Sunucu, idler: string[]): Promise<string[]> {
  if (idler.length === 0) return []
  const r = await s.sec<{ bilet_id: string }>('fis_basimlari', `select=bilet_id&tur=eq.GIRIS&bilet_id=in.(${idler.join(',')})`)
  return r.map((x) => x.bilet_id)
}

/** A ticket's prints, oldest first ("Çıkış fişi: 14:05 · 2 kez"). */
export function fisBasimlari(s: Sunucu, id: string): Promise<{ tur: 'GIRIS' | 'CIKIS'; created_at: string }[]> {
  return s.sec('fis_basimlari', `select=tur,created_at&bilet_id=eq.${id}&order=created_at.asc`)
}

/** Staff names for "Girişi yapan" / "Çıkışı yapan" (src/lib/olusturan.ts reads the map). */
export async function adlar(s: Sunucu): Promise<Map<string, string>> {
  const r = await s.sec<{ id: string; ad_soyad: string }>('profiles', 'select=id,ad_soyad')
  const m = new Map<string, string>()
  r.forEach((p) => m.set(p.id, p.ad_soyad))
  return m
}

/** Değiştir → Giriş saati (075); the server notifies the Yönetici. */
export async function girisDuzelt(s: Sunucu, id: string, girisAt: string, sebep: string): Promise<void> {
  await s.rpc('bilet_giris_duzelt', { p_bilet_id: id, p_giris_at: girisAt, p_sebep: sebep.trim() })
}

/** Tahsilat's Müşteri section, as the main app's `ekBilgiGonder`: blanks go as null. */
export async function musteriGuncelle(
  s: Sunucu,
  id: string,
  m: { arac: string; ad: string; tel: string; not: string },
  normalizeTel: (t: string) => string,
): Promise<void> {
  const bos = (v: string) => v.trim() || null
  await s.rpc('bilet_musteri_guncelle', {
    p_bilet_id: id,
    p_arac_bilgi: bos(m.arac),
    p_musteri_ad: bos(m.ad),
    p_musteri_tel: normalizeTel(m.tel) || null,
    p_notlar: bos(m.not),
  })
}

export async function biletAl(s: Sunucu, id: string): Promise<Bilet> {
  const r = await s.sec<Bilet>('biletler', `select=*&id=eq.${id}`)
  if (!r[0]) throw new Error('Bilet bulunamadı.')
  return r[0]
}

export async function ucretOnizle(s: Sunucu, id: string): Promise<number> {
  const r = await s.rpc<number | null>('bilet_ucret_onizle', { p_bilet_id: id })
  return r === null || r === undefined ? 0 : r
}

/** The caller's open shift, for "closed ticket: own shift only" (067). */
export async function vardiyamId(s: Sunucu): Promise<string | null> {
  const r = await s.rpc<{ vardiya_id: string }[] | null>('vardiya_ozetim', {})
  return (r && r[0] && r[0].vardiya_id) || null
}

export async function yikamaUcreti(s: Sunucu): Promise<number | null> {
  const r = await s.sec<{ yikama_kurus: number | null }>('tarifeler', 'select=yikama_kurus&gecerli_bitis=is.null&limit=1')
  return r[0] && typeof r[0].yikama_kurus === 'number' ? r[0].yikama_kurus : null
}

/** 113 Büyük oto yıkama price on the current tarife; null = not offered. */
export async function buyukYikamaUcreti(s: Sunucu): Promise<number | null> {
  const r = await s.sec<{ buyuk_yikama_kurus: number | null }>('tarifeler', 'select=buyuk_yikama_kurus&gecerli_bitis=is.null&limit=1')
  return r[0] && typeof r[0].buyuk_yikama_kurus === 'number' ? r[0].buyuk_yikama_kurus : null
}

/** 093 Ticari araç price on the current tarife; null = not offered. */
export async function ticariUcreti(s: Sunucu): Promise<number | null> {
  const r = await s.sec<{ ticari_kurus: number | null }>('tarifeler', 'select=ticari_kurus&gecerli_bitis=is.null&limit=1')
  return r[0] && typeof r[0].ticari_kurus === 'number' ? r[0].ticari_kurus : null
}

/** The main app's "Uzun kalış" threshold (hours); null when unset. */
export async function terkEsikSaat(s: Sunucu): Promise<number | null> {
  const r = await s.sec<{ terk_esik_saat: number | null }>('otopark_ayarlari', 'select=terk_esik_saat&limit=1')
  return r[0] && typeof r[0].terk_esik_saat === 'number' ? r[0].terk_esik_saat : null
}

/**
 * 127 (owner 10.12): Tahsilat onayı, as the main app's useOnayAcik. Off by
 * default; a failed read (or a server before 127) counts as off.
 */
export async function onayAcik(s: Sunucu): Promise<boolean> {
  try {
    const r = await s.sec<{ onay_acik?: boolean }>('otopark_ayarlari', 'select=onay_acik&limit=1')
    return !!(r[0] && r[0].onay_acik === true)
  } catch (e) {
    return false
  }
}

/** 135 (owner 27.12): from when Personel may count the till; null = 20:30. */
export async function sayimBaslangici(s: Sunucu): Promise<string | null> {
  try {
    const r = await s.sec<{ sayim_baslangic?: string }>('otopark_ayarlari', 'select=sayim_baslangic&limit=1')
    return (r[0] && r[0].sayim_baslangic) || null
  } catch (e) {
    return null
  }
}

/** 136 (owner 27.12): a lapsed abonman renews for a month from the day it pays. */
export async function abonmanTamAy(s: Sunucu): Promise<boolean> {
  try {
    const r = await s.sec<{ abonman_tam_ay?: boolean }>('otopark_ayarlari', 'select=abonman_tam_ay&limit=1')
    return !!(r[0] && r[0].abonman_tam_ay === true)
  } catch (e) {
    return false
  }
}

/** `elle`: Değiştir's fee, applied at exit with its reason (as the main app). */
export async function biletKapat(
  s: Sunucu,
  id: string,
  yontem: OdemeYontemi | null,
  elle?: { kurus: number; sebep: string } | null,
  /** false = "Sadece çıkış ver" (unpaid, owner 30.11). */
  tahsil = true,
): Promise<BiletKapatSonuc> {
  const r = await s.rpc<BiletKapatSonuc[] | null>('bilet_kapat', {
    p_bilet_id: id,
    p_odeme_yontemi: yontem,
    p_ucret_override_kurus: elle ? elle.kurus : null,
    p_sebep: elle ? elle.sebep.trim() : null,
    p_foto: null,
    p_kaynak: 'MOBIL',
    p_tahsil: tahsil,
  })
  if (!r || !r[0]) throw new Error('Tahsilat sonucu alınamadı.')
  return r[0]
}

export async function biletTahsil(s: Sunucu, id: string, yontem: OdemeYontemi): Promise<void> {
  await s.rpc('bilet_tahsil', { p_bilet_id: id, p_odeme_yontemi: yontem })
}

export async function ucretsizCikis(s: Sunucu, id: string, sebep: UcretsizSebep, not: string): Promise<void> {
  await s.rpc('bilet_ucretsiz_cikis', { p_bilet_id: id, p_sebep: sebep, p_not: not.trim() })
}

export async function kameraGeriAc(s: Sunucu, id: string): Promise<void> {
  await s.rpc('bilet_kamera_geri_ac', { p_bilet_id: id })
}

export async function cikisGeriAl(s: Sunucu, id: string, sebep: string): Promise<void> {
  if (!sebep.trim()) throw new Error('Sebep yazın.')
  await s.rpc('bilet_cikis_geri_al', { p_bilet_id: id, p_sebep: sebep.trim() })
}

/** 095 "Çıkışı düzelt": the server prices the new total and exit amount. */
export async function cikisDuzeltOnizle(
  s: Sunucu,
  id: string,
  v: { yikama: boolean; buyukYikama: boolean; ticari: boolean; ucretKurus: number | null; cikisISO: string | null },
): Promise<DuzeltOnizleme> {
  // 114: büyük yıkama, elle ücret (null = hesaplanan), çıkış saati (null = aynı).
  const r = await s.rpc<DuzeltOnizleme[] | null>('bilet_cikis_duzelt_onizle', {
    p_bilet_id: id,
    p_yikama: v.yikama,
    p_yikama_buyuk: v.yikama && v.buyukYikama,
    p_ticari: v.ticari,
    p_ucret: v.ucretKurus,
    p_cikis: v.cikisISO,
  })
  if (!r || !r[0]) throw new Error('Tutar hesaplanamadı.')
  return r[0]
}

/**
 * 095: payment method / wash / Ticari of a closed, paid ticket; 114: also the
 * fee and the exit time. A Yönetici's applies ('UYGULANDI'); a Personel's is
 * a request the Yönetici decides ('BEKLIYOR').
 */
export async function cikisDuzelt(
  s: Sunucu,
  id: string,
  d: DuzeltSecimi,
  g: { ucretKurus: number | null; cikisISO: string | null },
): Promise<'UYGULANDI' | 'BEKLIYOR'> {
  if (!d.sebep.trim()) throw new Error('Sebep yazın.')
  const r = await s.rpc<{ durum: 'UYGULANDI' | 'BEKLIYOR' }[] | null>('bilet_cikis_duzelt', {
    p_bilet_id: id,
    p_yikama: d.yikama,
    p_yikama_buyuk: d.yikama && d.buyukYikama,
    p_ticari: d.ticari,
    p_odeme_yontemi: d.yontem,
    p_ucret_kurus: g.ucretKurus,
    p_cikis_at: g.cikisISO,
    p_sebep: d.sebep.trim(),
  })
  return (r && r[0] && r[0].durum) || 'UYGULANDI'
}

/** 114: the ticket's waiting Çıkış düzenlemesi request (RLS: own for Personel). */
export async function cikisDuzeltTalebi(s: Sunucu, id: string): Promise<CikisDuzeltTalebi | null> {
  const r = await s.sec<CikisDuzeltTalebi>('cikis_duzeltme_talepleri', `select=*&bilet_id=eq.${id}&durum=eq.BEKLIYOR&limit=1`)
  return r[0] || null
}

export async function cikisDuzeltGeriAl(s: Sunucu, talepId: string): Promise<void> {
  await s.rpc('cikis_duzelt_geri_al', { p_talep_id: talepId })
}

/** A Personel's İptal is a request the Yönetici approves (050). */
export async function iptalIste(s: Sunucu, id: string, sebep: string): Promise<void> {
  if (!sebep.trim()) throw new Error('İptal sebebi zorunludur.')
  await s.rpc('bilet_iptal', { p_bilet_id: id, p_sebep: sebep.trim() })
}

export async function yikama(s: Sunucu, id: string, acik: boolean): Promise<void> {
  await s.rpc('bilet_yikama', { p_bilet_id: id, p_acik: acik })
}

/** 113: Büyük oto yıkama — on replaces a normal wash; off removes only a büyük one. */
export async function buyukYikama(s: Sunucu, id: string, acik: boolean): Promise<void> {
  await s.rpc('bilet_buyuk_yikama', { p_bilet_id: id, p_acik: acik })
}

/** 093: the server refuses it on an abonman or an anlaşma (owner 29.11). */
export async function ticari(s: Sunucu, id: string, acik: boolean): Promise<void> {
  await s.rpc('bilet_ticari', { p_bilet_id: id, p_acik: acik })
}

/**
 * 108: the Otopark switch (owner 02.12). Off only with a wash; a Yönetici's
 * off applies at once, a Personel's waits for approval. The server returns
 * KAPALI / BEKLIYOR / ACIK.
 */
export async function otopark(s: Sunucu, id: string, acik: boolean): Promise<string | null> {
  return s.rpc<string | null>('bilet_otopark', { p_bilet_id: id, p_acik: acik })
}

/**
 * 109: "Sabit fiyatlı veya misafir" (owner 02.12). kurus 0 = Misafir, > 0 =
 * Sabit fiyatlı; a reason is required. A Yönetici's applies at once
 * (UYGULANDI), a Personel's waits in Sorunlu olaylar (BEKLIYOR).
 */
export async function misafirIste(s: Sunucu, id: string, kurus: number, sebep: string): Promise<string | null> {
  if (!Number.isInteger(kurus) || kurus < 0) throw new Error('Geçerli bir ücret yazın.')
  if (!sebep.trim()) throw new Error('Sebep yazın.')
  return s.rpc<string | null>('bilet_misafir_iste', { p_bilet_id: id, p_kurus: kurus, p_sebep: sebep.trim() })
}

export async function misafirGeriAl(s: Sunucu, id: string): Promise<void> {
  await s.rpc('bilet_misafir_geri_al', { p_bilet_id: id })
}

/** 080/111: a Yönetici's deal applies at once; a Personel's waits in Sorunlu olaylar. */
export async function anlasma(s: Sunucu, id: string, kurus: number, saat: number): Promise<void> {
  await s.rpc('bilet_anlasma', { p_bilet_id: id, p_kurus: kurus, p_saat: saat })
}

/** 111: removing a deal needs no approval. */
export async function anlasmaKaldir(s: Sunucu, id: string): Promise<void> {
  await s.rpc('bilet_anlasma', { p_bilet_id: id, p_kurus: null, p_saat: null })
}

export async function anlasmaGeriAl(s: Sunucu, id: string): Promise<void> {
  await s.rpc('bilet_anlasma_geri_al', { p_bilet_id: id })
}

/**
 * 112: Değiştir's fee. The terminal does not know the role, so it always
 * asks; the server applies a Yönetici's at once (UYGULANDI) and makes a
 * Personel's a request (BEKLIYOR) for Sorunlu olaylar.
 */
export async function ucretIste(s: Sunucu, id: string, kurus: number, sebep: string): Promise<string | null> {
  if (!Number.isInteger(kurus) || kurus < 0) throw new Error('Geçerli bir ücret yazın.')
  if (!sebep.trim()) throw new Error('Sebep yazın.')
  return s.rpc<string | null>('bilet_ucret_iste', { p_bilet_id: id, p_kurus: kurus, p_sebep: sebep.trim() })
}

export async function ucretGeriAl(s: Sunucu, id: string): Promise<void> {
  await s.rpc('bilet_ucret_geri_al', { p_bilet_id: id })
}

/** 112: removing an approved fee needs no approval. */
/**
 * 122 Tahsilat al (owner 05.12): the final fee paid now — a Giriş fişi range
 * (minutes) or a typed price, never both; the server prices the range and
 * returns the amount (main app useOnTahsil).
 */
export async function onTahsil(
  s: Sunucu,
  id: string,
  dakika: number | null,
  kurus: number | null,
  yontem: OdemeYontemi,
): Promise<number> {
  return s.rpc<number>('bilet_on_tahsil', { p_bilet_id: id, p_dakika: dakika, p_kurus: kurus, p_yontem: yontem })
}

/** Helpers passed in (Node checks cannot follow the app's value imports). */
export interface OnTahsilYardimcilari {
  fisTahminSecenekleri: typeof fisTahminSecenekleri
  kademeAraliklari: typeof kademeAraliklari
  sureMetni: typeof sureMetni
  parcala: typeof parcala
  onTahsilSecenekleri: typeof onTahsilSecenekleri
  onTahsilOnceden: typeof onTahsilOnceden
}

/**
 * 122 Tahsilat al's ranges (main app OnTahsilPenceresi): the ticket's own
 * tariff bands, priced by the server (`on_tahsil_fiyatlari`: tariff + wash +
 * Büyük araç, whatever deal or fixed price the ticket has). A range not
 * above what Peşin / points already paid is left out.
 */
export async function onTahsilAraliklari(
  s: Sunucu,
  b: { id: string; tarife_id: string | null; pesin_kurus?: number | null; indirim_kurus?: number | null },
  y: OnTahsilYardimcilari,
): Promise<{ dakika: number; etiket: string; kurus: number }[]> {
  if (!b.tarife_id) return []
  const tarifeler = await s.sec<Pick<Tarife, 'id' | 'tur' | 'kademeler'>>(
    'tarifeler',
    `select=id,tur,kademeler&id=eq.${b.tarife_id}`,
  )
  const secenekler = y.fisTahminSecenekleri(tarifeler[0], { araliklar: y.kademeAraliklari, sure: y.sureMetni })
  const fiyatlar: { dakika: number; kurus: number }[] = []
  for (const parca of y.parcala(
    secenekler.map((x) => x.dakika),
    12,
  )) {
    const satirlar = await s.rpc<{ dakika: number; kurus: number }[]>('on_tahsil_fiyatlari', {
      p_bilet_id: b.id,
      p_dakikalar: parca,
    })
    for (const r of satirlar) fiyatlar.push(r)
  }
  return y.onTahsilSecenekleri(secenekler, fiyatlar, y.onTahsilOnceden(b))
}

export async function ucretKaldir(s: Sunucu, id: string): Promise<void> {
  await s.rpc('bilet_ucret_kaldir', { p_bilet_id: id })
}

function plakaHazirla(plaka: string, a: PlakaAraclari): string {
  const p = a.normalizePlaka(plaka)
  if (!a.plakaGecerli(p)) throw new Error('Plakayı kontrol edin.')
  return p
}

export async function plakaDuzelt(s: Sunucu, id: string, plaka: string, a: PlakaAraclari): Promise<void> {
  const p = plakaHazirla(plaka, a)
  await s.rpc('bilet_plaka_duzelt', { p_bilet_id: id, p_plaka: p })
}

export function kayipBilet(s: Sunucu, plaka: string, yontem: OdemeYontemi, islemId: string, a: PlakaAraclari): Promise<string> {
  let p: string
  try {
    p = plakaHazirla(plaka, a)
  } catch (e) {
    return Promise.reject(e)
  }
  return s.rpc<string>('kayip_bilet_tahsil', { p_plaka: p, p_odeme_yontemi: yontem, p_islem_id: islemId })
}

export async function acikIstisnaSayisi(s: Sunucu): Promise<number> {
  return (await s.sec<{ id: string }>('istisnalar', 'select=id&cozuldu_at=is.null&limit=200')).length
}

/** "Çıkış fişi: 14:05 · 2 kez" from a ticket's prints; null when none of that type. */
export function fisSatiri(
  basimlar: { tur: 'GIRIS' | 'CIKIS'; created_at: string }[],
  tur: 'GIRIS' | 'CIKIS',
  saat: (iso: string) => string,
): string | null {
  const bu = basimlar.filter((b) => b.tur === tur)
  const son = bu[bu.length - 1]
  if (!son) return null
  return `${tur === 'GIRIS' ? 'Giriş fişi' : 'Çıkış fişi'}: ${saat(son.created_at)} · ${bu.length} kez`
}
