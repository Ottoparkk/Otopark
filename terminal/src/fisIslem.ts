/**
 * The entry fiş on the P2 (spec 2026-11-28; modes 094, owner 29.11): the same
 * content as the app's FisSayfasi — Belirsiz / Peşin Ödeme / Anlaşmalı, the
 * ticket's own tariff bands priced by the server (giris_fisi_fiyatlari), and
 * on "Yazdır" the server applies the choices (giris_fisi_bas) BEFORE the paper
 * is drawn from the ticket it wrote. Type-only imports; helpers come in as `y`
 * (tests/terminalFis.check.mjs).
 */
import type { FisAraclari, FisBileti, FisOtopark, FisSatiri, cikisFisi, girisFisi, sureMetni } from '../../src/features/fis/fisIcerik'
import type { FisTahminSecenegi, fisTahminSecenekleri, parcala } from '../../src/features/fis/fisSecenek'
import type { FisAyari, GirisSecimi, rpcGirdisi, yikamaTuruCagrisi } from '../../src/features/fis/girisModu'
import type { kademeAraliklari } from '../../src/features/finans/kademe'
import type { qrKodu } from '../../src/features/fis/qrKod'
import type { Tarife } from '../../src/lib/types'
import type { Sunucu } from './sunucu'

export interface FisYardimcilari {
  fis: FisAraclari
  girisFisi: typeof girisFisi
  cikisFisi: typeof cikisFisi
  sureMetni: typeof sureMetni
  fisTahminSecenekleri: typeof fisTahminSecenekleri
  parcala: typeof parcala
  kademeAraliklari: typeof kademeAraliklari
  rpcGirdisi: typeof rpcGirdisi
  yikamaTuruCagrisi: typeof yikamaTuruCagrisi
  qrKodu: typeof qrKodu
}

export type FisBiletSatiri = FisBileti & { tarife_id: string | null; durum: string }

const BILET_SUTUNLARI =
  'id,plaka,giris_at,cikis_at,ucret_kurus,indirim_kurus,puan_kullanilan,tahsil_kurus,odeme_yontemi,abonman_id,misafir_kurus,yikama_kurus,yikama_buyuk,ticari_kurus,anlasma_kurus,anlasma_bitis,ucretsiz_sebep,giris_modu,ticari_fiste,pesin_kurus,pesin_yontem,tarife_id,durum'

/** giris_fisi_fiyatlari takes at most 12 minutes a call (094). */
const FIYAT_PARCA = 12

export interface FisVerisi {
  bilet: FisBiletSatiri
  otopark: FisOtopark
  secenekler: FisTahminSecenegi[]
  /** minute → kuruş (the band's parking price) */
  fiyatlar: Map<number, number>
  /** The last entry fiş's settings, for the same / different warning. */
  sonAyar: FisAyari | null
  /** Today's wash and ticari prices (a price locked on the ticket wins). */
  tarife: { yikama: number | null; ticari: number | null; buyukYikama: number | null }
}

async function biletOku(s: Sunucu, biletId: string): Promise<FisBiletSatiri> {
  const r = await s.sec<FisBiletSatiri>('biletler', `select=${BILET_SUTUNLARI}&id=eq.${biletId}`)
  if (!r[0]) throw new Error('Bilet bulunamadı.')
  return r[0]
}

export async function fisVerisi(s: Sunucu, biletId: string, y: FisYardimcilari): Promise<FisVerisi> {
  const [bilet, ayarlar, basimlar] = await Promise.all([
    biletOku(s, biletId),
    s.sec<{ ad: string }>('otopark_ayarlari', 'select=ad&limit=1'),
    s.sec<{ ayar: FisAyari | null }>(
      'fis_basimlari',
      `select=ayar&bilet_id=eq.${biletId}&tur=eq.GIRIS&order=created_at.desc&limit=1`,
    ),
  ])
  const otopark = { ad: ayarlar[0] ? ayarlar[0].ad : '' }
  const sonAyar = (basimlar[0] && basimlar[0].ayar) || null
  const fiyatlar = new Map<number, number>()
  const tarife = { yikama: null as number | null, ticari: null as number | null, buyukYikama: null as number | null }

  // Only an open ticket that pays the tariff gets the modes (as FisSayfasi);
  // 097: a guest's fixed price is paid at exit.
  if (bilet.durum !== 'ACIK' || bilet.abonman_id || bilet.misafir_kurus != null || !bilet.tarife_id) {
    return { bilet, otopark, secenekler: [], fiyatlar, sonAyar, tarife }
  }
  const [tarifeler, aktif] = await Promise.all([
    s.sec<Pick<Tarife, 'id' | 'tur' | 'kademeler'>>('tarifeler', `select=id,tur,kademeler&id=eq.${bilet.tarife_id}`),
    s.sec<{ yikama_kurus: number | null; ticari_kurus: number | null; buyuk_yikama_kurus: number | null }>(
      'tarifeler',
      'select=yikama_kurus,ticari_kurus,buyuk_yikama_kurus&gecerli_bitis=is.null&limit=1',
    ),
  ])
  if (aktif[0]) {
    tarife.yikama = typeof aktif[0].yikama_kurus === 'number' ? aktif[0].yikama_kurus : null
    tarife.ticari = typeof aktif[0].ticari_kurus === 'number' ? aktif[0].ticari_kurus : null
    tarife.buyukYikama = typeof aktif[0].buyuk_yikama_kurus === 'number' ? aktif[0].buyuk_yikama_kurus : null
  }
  const secenekler = y.fisTahminSecenekleri(tarifeler[0], { araliklar: y.kademeAraliklari, sure: y.sureMetni })
  for (const parca of y.parcala(
    secenekler.map((x) => x.dakika),
    FIYAT_PARCA,
  )) {
    const satirlar = await s.rpc<{ dakika: number; kurus: number }[]>('giris_fisi_fiyatlari', {
      p_bilet_id: biletId,
      p_dakikalar: parca,
    })
    for (const r of satirlar) fiyatlar.set(r.dakika, r.kurus)
  }
  return { bilet, otopark, secenekler, fiyatlar, sonAyar, tarife }
}

export interface GirisBasimi {
  satirlar: FisSatiri[]
  basim: number
  ayni: boolean
  /** The ticket as the server left it (mode, prepayment…). */
  bilet: FisBiletSatiri
}

/**
 * The server applies the choices and records the print first; a refusal
 * means nothing prints. The paper is drawn from the ticket it wrote.
 */
export async function girisFisiBas(
  s: Sunucu,
  v: { bilet: FisBileti; otopark: FisOtopark; secim: GirisSecimi },
  simdi: () => string,
  y: FisYardimcilari,
): Promise<GirisBasimi> {
  // 113: the wash kind first (giris_fisi_bas keeps the ticket's wash price).
  const tur = y.yikamaTuruCagrisi(v.bilet, v.secim)
  if (tur) await s.rpc(tur.rpc, { p_bilet_id: v.bilet.id, p_acik: tur.acik })
  const r = await s.rpc<{ basim: number; ayni: boolean; pesin_kurus: number | null }[]>(
    'giris_fisi_bas',
    y.rpcGirdisi(v.bilet.id, v.secim),
  )
  const sonuc = r && r[0] ? r[0] : { basim: 1, ayni: false }
  const [bilet, qr] = await Promise.all([biletOku(s, v.bilet.id), girisQr(s, v.bilet.id, y.qrKodu)])
  return {
    satirlar: y.girisFisi({ otopark: v.otopark, bilet, basimAt: simdi(), qr }, y.fis),
    basim: sonuc.basim,
    ayni: sonuc.ayni,
    bilet,
  }
}

/**
 * 125: this print's QR code (`giris_fisi_qr`), asked once the print is
 * recorded. Each print gets a new code, so an older paper stops opening the
 * ticket. A failure prints the fiş without a QR rather than not at all.
 */
export async function girisQr(s: Pick<Sunucu, 'rpc'>, biletId: string, kodu: typeof qrKodu): Promise<string | null> {
  try {
    return kodu(await s.rpc<string | null>('giris_fisi_qr', { p_bilet_id: biletId }))
  } catch (e) {
    return null
  }
}

/** The entry fiş without choices (Abonman, Misafir): record the print, then its QR. */
export async function girisFisiYalin(
  s: Sunucu,
  v: { bilet: FisBileti; otopark: FisOtopark },
  simdi: () => string,
  y: FisYardimcilari,
): Promise<FisSatiri[]> {
  await s.rpc<number>('fis_basildi', { p_bilet_id: v.bilet.id, p_tur: 'GIRIS', p_tahmin_dk: null })
  const qr = await girisQr(s, v.bilet.id, y.qrKodu)
  return y.girisFisi({ otopark: v.otopark, bilet: v.bilet, basimAt: simdi(), qr }, y.fis)
}

/** The exit fiş: the server refuses a number while money is owed (088 / 094). */
export async function cikisFisiBas(
  s: Sunucu,
  v: { bilet: FisBileti; otopark: FisOtopark },
  simdi: () => string,
  y: FisYardimcilari,
): Promise<FisSatiri[]> {
  await s.rpc<number>('fis_basildi', { p_bilet_id: v.bilet.id, p_tur: 'CIKIS', p_tahmin_dk: null })
  return y.cikisFisi({ otopark: v.otopark, bilet: v.bilet, basimAt: simdi() }, y.fis)
}
