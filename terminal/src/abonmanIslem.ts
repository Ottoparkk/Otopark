/**
 * Abonman on the terminal: list, one abonman, its payments, and "Tahsilat
 * al" — every staff role collects (062). Same calls as
 * src/features/abonman/api.ts (tests/terminalIslem.check.mjs).
 */
import type { Abonman, OdemeYontemi, Tahsilat } from '../../src/lib/types'
import type { Sunucu } from './sunucu'

export function abonmanlar(s: Sunucu): Promise<Abonman[]> {
  return s.sec<Abonman>('abonmanlar', 'select=*&order=bitis.asc')
}

export async function abonmanAl(s: Sunucu, id: string): Promise<Abonman> {
  const r = await s.sec<Abonman>('abonmanlar', `select=*&id=eq.${id}`)
  if (!r[0]) throw new Error('Abonman bulunamadı.')
  return r[0]
}

export function abonmanTahsilatlari(s: Sunucu, id: string): Promise<Tahsilat[]> {
  return s.sec<Tahsilat>('tahsilatlar', `select=*&abonman_id=eq.${id}&order=created_at.desc`)
}

export async function abonmanTahsil(s: Sunucu, g: { id: string; yontem: OdemeYontemi; tutar: number; yenile: boolean }): Promise<void> {
  if (!(g.tutar > 0)) throw new Error('Tutar girin.')
  await s.rpc('abonman_tahsil', {
    p_abonman_id: g.id,
    p_yontem: g.yontem,
    p_tutar_kurus: g.tutar,
    p_yenile: g.yenile,
  })
}

export interface AbonmanFormu {
  plaka: string
  ad: string
  tel: string
  /** TL as typed. */
  ucret: string
  gun: number
  tutar: string
  /** The first payment was typed; otherwise it follows the monthly fee. */
  tutarElle: boolean
  yontem: OdemeYontemi | null
}

export interface AbonmanGirdi {
  plaka: string
  musteri_ad: string
  musteri_tel: string | null
  ucret_kurus: number
  yenileme_gunu: number
  park_yeri_id: string | null
  notlar: string | null
  tutar_kurus: number
  yontem: OdemeYontemi | null
}

export interface AbonmanAraclari {
  normalizePlaka: (p: string) => string
  plakaGecerli: (p: string) => boolean
  parseTLToKurus: (t: string) => number | null
  normalizeTel: (t: string) => string
}

/**
 * "+ Abonman ekle" checks, in the main app's order and words
 * (src/features/abonman/AbonmanListe.tsx). The terminal is a Personel's
 * device, so a ₺0 first payment is refused (the server says the same).
 */
export function abonmanFormu(f: AbonmanFormu, a: AbonmanAraclari): { hata: string } | { girdi: AbonmanGirdi } {
  const p = a.normalizePlaka(f.plaka)
  if (!a.plakaGecerli(p)) return { hata: 'Geçerli bir plaka girin.' }
  const kurus = a.parseTLToKurus(f.ucret || '0')
  if (kurus === null) return { hata: 'Geçerli bir aylık ücret girin.' }
  const ilk = a.parseTLToKurus((f.tutarElle ? f.tutar : f.ucret) || '0')
  if (ilk === null || ilk < 0) return { hata: 'Geçerli bir ilk ödeme tutarı girin.' }
  if (ilk === 0) return { hata: 'İlk ödeme tutarını girin.' }
  if (!f.yontem) return { hata: 'Ödeme yöntemi seçin.' }
  return {
    girdi: {
      plaka: p,
      musteri_ad: f.ad.trim(),
      musteri_tel: a.normalizeTel(f.tel) || null,
      ucret_kurus: kurus,
      yenileme_gunu: f.gun,
      // No bays on the terminal (owner 29.11).
      park_yeri_id: null,
      notlar: null,
      tutar_kurus: ilk,
      yontem: f.yontem,
    },
  }
}

/** 062 `abonman_ekle`: the abonman and its first payment in one call. Never retried. */
export function abonmanEkle(s: Sunucu, g: AbonmanGirdi): Promise<string> {
  return s.rpc<string>('abonman_ekle', {
    p_plaka: g.plaka,
    p_musteri_ad: g.musteri_ad,
    p_musteri_tel: g.musteri_tel,
    p_ucret_kurus: g.ucret_kurus,
    p_yenileme_gunu: g.yenileme_gunu,
    p_park_yeri_id: g.park_yeri_id,
    p_notlar: g.notlar,
    p_tutar_kurus: g.tutar_kurus,
    p_yontem: g.tutar_kurus > 0 ? g.yontem : null,
  })
}
