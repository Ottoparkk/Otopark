/**
 * The entry fiş's three modes (094, owner 29.11): Belirsiz, Peşin Ödeme,
 * Anlaşmalı. What the staff picked on the fiş screen, the settings object the
 * server stores with each print (`fis_basimlari.ayar`, built the same way by
 * `giris_fisi_bas`), and the preview ticket drawn before anything is saved.
 *
 * Nothing here decides money: the server prices the band, takes the
 * prepayment and cancels an old one. These only shape the request, compare a
 * print with the previous one, and draw the preview from server prices.
 *
 * Pure, `import type` only (Node check: `node tests/girisModu.check.mjs`).
 */
import type { Bilet, GirisModu, OdemeYontemi } from '../../lib/types'

export interface GirisSecimi {
  mod: GirisModu
  /** Peşin Ödeme: the band's upper bound in minutes (fisSecenek). */
  dakika: number | null
  /** Anlaşmalı: the agreed price and its length in hours (080's limits). */
  anlasmaKurus: number | null
  anlasmaSaat: number | null
  yikama: boolean
  /** 113: the wash is Büyük oto yıkama (only with `yikama`). */
  buyukYikama: boolean
  ticari: boolean
  /** Print the Ticari araç line (the price counts either way). */
  ticariFiste: boolean
  /** Anlaşmalı's "Peşin ödendi" switch; Peşin Ödeme is always paid. */
  pesin: boolean
  yontem: OdemeYontemi | null
}

/** `fis_basimlari.ayar` — the same keys and nulls as the server writes. */
export interface FisAyari {
  mod: GirisModu
  dakika: number | null
  anlasma_kurus: number | null
  anlasma_saat: number | null
  yikama: boolean
  ticari: boolean
  ticari_fiste: boolean | null
  pesin_yontem: OdemeYontemi | null
}

export const MOD_ADI: Record<GirisModu, string> = {
  BELIRSIZ: 'Belirsiz',
  PESIN: 'Peşin Ödeme',
  ANLASMALI: 'Anlaşmalı',
}

const YONTEM_ADI: Record<OdemeYontemi, string> = {
  NAKIT: 'Nakit',
  KREDI_KARTI: 'Kredi kartı',
  HAVALE: 'Havale',
}

/** 080: 1 hour to 90 days. */
export const ANLASMA_EN_COK_SAAT = 2160

function ticariVar(s: GirisSecimi): boolean {
  return s.ticari && s.mod !== 'ANLASMALI'
}

function pesinYontemi(s: GirisSecimi): OdemeYontemi | null {
  if (s.mod === 'PESIN') return s.yontem
  if (s.mod === 'ANLASMALI' && s.pesin) return s.yontem
  return null
}

export function fisAyari(s: GirisSecimi): FisAyari {
  const ticari = ticariVar(s)
  return {
    mod: s.mod,
    dakika: s.mod === 'PESIN' ? s.dakika : null,
    anlasma_kurus: s.mod === 'ANLASMALI' ? s.anlasmaKurus : null,
    anlasma_saat: s.mod === 'ANLASMALI' ? s.anlasmaSaat : null,
    yikama: s.yikama,
    ticari,
    ticari_fiste: ticari ? s.ticariFiste : null,
    pesin_yontem: pesinYontemi(s),
  }
}

const ANAHTARLAR: (keyof FisAyari)[] = [
  'mod',
  'dakika',
  'anlasma_kurus',
  'anlasma_saat',
  'yikama',
  'ticari',
  'ticari_fiste',
  'pesin_yontem',
]

/** Same settings as the last print (the server's `ayni`), key order aside. */
export function ayniAyar(onceki: FisAyari | null | undefined, yeni: FisAyari): boolean {
  if (!onceki) return false
  return ANAHTARLAR.every((k) => (onceki[k] ?? null) === (yeni[k] ?? null))
}

/** What changed since the last print, in Turkish, for the warning. */
export function ayarFarki(
  a: FisAyari,
  b: FisAyari,
  y: { sure: (dakika: number) => string; tl: (kurus: number) => string },
): string {
  const p: string[] = []
  if (a.mod !== b.mod) {
    p.push(`${MOD_ADI[a.mod]} → ${MOD_ADI[b.mod]}`)
  } else if (b.mod === 'PESIN' && a.dakika !== b.dakika && a.dakika !== null && b.dakika !== null) {
    p.push(`süre ${y.sure(a.dakika)} → ${y.sure(b.dakika)}`)
  } else if (b.mod === 'ANLASMALI') {
    if (a.anlasma_kurus !== b.anlasma_kurus && a.anlasma_kurus !== null && b.anlasma_kurus !== null) {
      p.push(`anlaşma ${y.tl(a.anlasma_kurus)} → ${y.tl(b.anlasma_kurus)}`)
    }
    if (a.anlasma_saat !== b.anlasma_saat && a.anlasma_saat !== null && b.anlasma_saat !== null) {
      p.push(`süre ${y.sure(a.anlasma_saat * 60)} → ${y.sure(b.anlasma_saat * 60)}`)
    }
  }
  if (a.yikama !== b.yikama) p.push(b.yikama ? 'oto yıkama eklendi' : 'oto yıkama kaldırıldı')
  if (a.ticari !== b.ticari) p.push(b.ticari ? 'büyük araç eklendi' : 'büyük araç kaldırıldı')
  else if (b.ticari && a.ticari_fiste !== b.ticari_fiste) {
    p.push(b.ticari_fiste ? 'büyük araç fişte gösterilecek' : 'büyük araç fişte gizlenecek')
  }
  if (a.pesin_yontem !== b.pesin_yontem) {
    if (a.pesin_yontem === null && b.pesin_yontem !== null) p.push(`peşin ödeme: ${YONTEM_ADI[b.pesin_yontem]}`)
    else if (b.pesin_yontem === null) p.push('peşin ödeme kaldırıldı')
    else if (a.pesin_yontem !== null) p.push(`ödeme ${YONTEM_ADI[a.pesin_yontem]} → ${YONTEM_ADI[b.pesin_yontem]}`)
  }
  return p.join(', ')
}

/**
 * Whether printing these settings cancels the earlier prepayment (and records
 * a new one): the server compares amount and method. The amount is the fixed
 * fee — band or deal, Peşin's ticari, and the wash — so the deal's length and
 * the "print the ticari line" switch do not move it.
 */
export function pesinDegisir(onceki: FisAyari | null | undefined, yeni: FisAyari): boolean {
  if (!onceki || onceki.pesin_yontem === null) return false
  if (yeni.pesin_yontem !== onceki.pesin_yontem) return true
  return (
    onceki.mod !== yeni.mod ||
    onceki.dakika !== yeni.dakika ||
    onceki.anlasma_kurus !== yeni.anlasma_kurus ||
    onceki.yikama !== yeni.yikama ||
    (yeni.mod === 'PESIN' && onceki.ticari !== yeni.ticari)
  )
}

/** What still blocks "Yazdır" — the server's own words where it has them. */
export function secimEksigi(s: GirisSecimi): string | null {
  if (s.mod === 'PESIN') {
    if (s.dakika === null) return 'Peşin ödeme için süre seçin.'
    if (s.yontem === null) return 'Ödeme yöntemi seçin.'
  }
  if (s.mod === 'ANLASMALI') {
    if (s.anlasmaKurus === null || s.anlasmaKurus <= 0) return 'Anlaşma fiyatı girin.'
    if (s.anlasmaSaat === null || s.anlasmaSaat < 1 || s.anlasmaSaat > ANLASMA_EN_COK_SAAT) {
      return 'Anlaşma süresi 1 saat ile 90 gün arasında olmalı.'
    }
    if (s.pesin && s.yontem === null) return 'Ödeme yöntemi seçin.'
  }
  return null
}

/** `giris_fisi_bas`'s arguments. */
export function rpcGirdisi(biletId: string, s: GirisSecimi) {
  const a = fisAyari(s)
  return {
    p_bilet_id: biletId,
    p_mod: a.mod,
    p_dakika: a.dakika,
    p_anlasma_kurus: a.anlasma_kurus,
    p_anlasma_saat: a.anlasma_saat,
    p_yikama: a.yikama,
    p_ticari: a.ticari,
    p_ticari_fiste: s.ticariFiste,
    p_pesin_yontem: a.pesin_yontem,
  }
}

export type GirisModuBileti = Pick<
  Bilet,
  | 'giris_at'
  | 'giris_modu'
  | 'anlasma_kurus'
  | 'anlasma_bitis'
  | 'yikama_kurus'
  | 'yikama_buyuk'
  | 'ticari_kurus'
  | 'ticari_fiste'
  | 'pesin_kurus'
  | 'pesin_yontem'
>

function dakikaFarki(bas: string, son: string): number {
  return Math.round((new Date(son).getTime() - new Date(bas).getTime()) / 60_000)
}

/** The screen opens on the ticket as it is, so printing at once is "the same". */
export function baslangicSecimi(b: GirisModuBileti): GirisSecimi {
  const mod: GirisModu = b.giris_modu ?? (b.anlasma_kurus != null ? 'ANLASMALI' : 'BELIRSIZ')
  const sure = b.anlasma_bitis ? dakikaFarki(b.giris_at, b.anlasma_bitis) : null
  return {
    mod,
    dakika: mod === 'PESIN' ? sure : null,
    anlasmaKurus: mod === 'ANLASMALI' ? (b.anlasma_kurus ?? null) : null,
    anlasmaSaat: mod === 'ANLASMALI' && sure !== null ? Math.round(sure / 60) : null,
    yikama: b.yikama_kurus != null,
    buyukYikama: b.yikama_kurus != null && Boolean(b.yikama_buyuk),
    ticari: b.ticari_kurus != null,
    ticariFiste: b.ticari_fiste ?? true,
    pesin: b.pesin_kurus != null,
    yontem: b.pesin_yontem ?? null,
  }
}

export interface OnizlemeFiyatlari {
  /** Peşin Ödeme: the band's parking price from `giris_fisi_fiyatlari`; null = not loaded. */
  parkKurus: number | null
  /** Today's tariff prices; a price already locked on the ticket wins. */
  yikamaKurus: number | null
  ticariKurus: number | null
  /** 113: today's Büyük oto yıkama price. */
  buyukYikamaKurus?: number | null
}

/** The ticket as it would be after printing these choices — the live preview. */
export function onizlemeBileti<B extends GirisModuBileti>(b: B, s: GirisSecimi, f: OnizlemeFiyatlari): B {
  const sonra = (dakika: number) => new Date(new Date(b.giris_at).getTime() + dakika * 60_000).toISOString()
  // 113: the locked price stays while the kind is the same.
  const buyuk = s.yikama && s.buyukYikama
  const yikama = !s.yikama
    ? null
    : b.yikama_kurus != null && Boolean(b.yikama_buyuk) === buyuk
      ? b.yikama_kurus
      : buyuk
        ? (f.buyukYikamaKurus ?? null)
        : f.yikamaKurus
  const ticari = ticariVar(s) ? (b.ticari_kurus ?? f.ticariKurus) : null
  let anlasma: number | null = null
  let bitis: string | null = null
  if (s.mod === 'PESIN' && s.dakika !== null) {
    anlasma = f.parkKurus
    bitis = sonra(s.dakika)
  } else if (s.mod === 'ANLASMALI') {
    anlasma = s.anlasmaKurus
    bitis = s.anlasmaSaat ? sonra(s.anlasmaSaat * 60) : null
  }
  const yontem = pesinYontemi(s)
  const pesin =
    yontem !== null && anlasma !== null
      ? anlasma + (s.mod === 'PESIN' ? (ticari ?? 0) : 0) + (yikama ?? 0)
      : null
  return {
    ...b,
    giris_modu: s.mod,
    anlasma_kurus: anlasma,
    anlasma_bitis: bitis,
    yikama_kurus: yikama,
    yikama_buyuk: buyuk,
    ticari_kurus: ticari,
    ticari_fiste: s.ticariFiste,
    pesin_kurus: pesin,
    pesin_yontem: pesin === null ? null : yontem,
  }
}

/**
 * 113: giris_fisi_bas keeps the ticket's wash price and only knows "a
 * wash", so a kind change is made first with the switch's own RPC. null =
 * nothing to do (no wash, or the kind is already right — giris_fisi_bas
 * adds a normal wash and removes any wash itself).
 */
export function yikamaTuruCagrisi(
  b: Pick<GirisModuBileti, 'yikama_kurus' | 'yikama_buyuk'>,
  s: Pick<GirisSecimi, 'yikama' | 'buyukYikama'>,
): { rpc: 'bilet_yikama' | 'bilet_buyuk_yikama'; acik: true } | null {
  if (!s.yikama) return null
  const simdiBuyuk = b.yikama_kurus != null && Boolean(b.yikama_buyuk)
  if (s.buyukYikama && !simdiBuyuk) return { rpc: 'bilet_buyuk_yikama', acik: true }
  if (!s.buyukYikama && simdiBuyuk) return { rpc: 'bilet_yikama', acik: true }
  return null
}
