import type { OdemeYontemi } from '../../lib/types'

/** Server JSON of rapor_gunu(p_gun). Keys marked optional are absent for Personel. */
export interface RaporToplam {
  kurus: number
  adet: number
}

export interface RaporDuzeltme {
  id: string
  yeni_kurus: number
  durum: string
}

export interface RaporSayim {
  id: string
  sayilan_kurus: number
  durum: string
  sayan_ad: string | null
  sayim_at: string
  beklenen_kurus?: number
  fark_kurus?: number
  duzeltme: RaporDuzeltme | null
}

export interface RaporGunu {
  gun: string
  bas: string
  bit: string
  kapandi: boolean
  toplam: number
  nakit: RaporToplam
  kart: RaporToplam
  havale: RaporToplam
  /** null = no comparison (Personel: the compared day is older than their 7 days). */
  onceki_toplam: number | null
  onay?: { adet: number; tutar: number }
  /** Yönetici only (130): the day's GIDER rows in the Kasa ledger. */
  gider?: RaporToplam
  sayim: RaporSayim | null
}

export interface RaporSatir {
  yontem: OdemeYontemi
  kurus: number
  adet: number
  yuzde: number
}

export type KasaGorunumu =
  | { tur: 'SAYILMADI'; saydir: boolean }
  | {
      tur: 'SAYILDI'
      sayilan: number
      fark: number | null
      beklenen: number | null
      onayBekliyor: boolean
      duzeltme: { yeni: number } | null
      kalem: boolean
      kim: string
      saat: string
    }

export interface RaporGorunumu {
  satirlar: RaporSatir[]
  karsilastirma: { yuzde: number; yon: 'artti' | 'azaldi' | 'ayni' } | null
  onaySatiri: { tutar: number; adet: number } | null
  ayrintilar: boolean
  kasa: KasaGorunumu
  satirTiklanir: boolean
}
