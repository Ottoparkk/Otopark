/**
 * Çözülmemiş kayıtlar on the terminal: the same calls as
 * src/features/istisna/api.ts (tests/terminalIslem.check.mjs).
 */
import type { BiletKapatSonuc, Istisna, OdemeYontemi, UcretsizSebep } from '../../src/lib/types'
import type { KartCikisOnizleme } from '../../src/features/istisna/cikisSaati'
import type { Sunucu } from './sunucu'
import type { PlakaAraclari } from './giseIslem'

function plakaHazirla(plaka: string, a: PlakaAraclari): string {
  const p = a.normalizePlaka(plaka)
  if (!a.plakaGecerli(p)) throw new Error('Plakayı kontrol edin.')
  return p
}

export interface IstisnaBiletSonuc {
  bilet_id: string
  plaka: string
  yer_kod: string | null
  zaten_vardi: boolean
}

export function bekleyenIstisnalar(s: Sunucu): Promise<Istisna[]> {
  return s.sec<Istisna>('istisnalar', 'select=*&cozuldu_at=is.null&order=created_at.desc&limit=200')
}

/**
 * "Kapat": resolved without a ticket; the Yönetici sees it under Kapatılan.
 * 103: `sebep` is required (the server refuses an empty one).
 */
export async function istisnaKapat(s: Sunucu, id: string, sebep: string): Promise<void> {
  if (!sebep.trim()) throw new Error('Sebep yazın.')
  await s.rpc('istisna_coz', { p_id: id, p_not: sebep.trim() })
}

export async function istisnaBiletAc(s: Sunucu, id: string, plaka: string, a: PlakaAraclari): Promise<IstisnaBiletSonuc> {
  const p = plakaHazirla(plaka, a)
  return s.rpc<IstisnaBiletSonuc>('istisna_bilet_ac', { p_id: id, p_plaka: p })
}

export async function istisnaBiletAcSaatli(
  s: Sunucu,
  id: string,
  plaka: string,
  girisIso: string,
  sebep: string,
  a: PlakaAraclari,
): Promise<IstisnaBiletSonuc> {
  const p = plakaHazirla(plaka, a)
  if (!sebep.trim()) throw new Error('Sebep yazın.')
  return s.rpc<IstisnaBiletSonuc>('istisna_bilet_ac_saatli', {
    p_id: id,
    p_plaka: p,
    p_giris_at: girisIso,
    p_sebep: sebep.trim(),
  })
}

/**
 * 105: Çıkış on the tek kapı "no open ticket" card with an entry time — the
 * ticket opens from then, the card stays open (src/features/istisna/api.ts).
 */
export async function istisnaGirissizBiletAc(
  s: Sunucu,
  id: string,
  plaka: string,
  girisIso: string,
  sebep: string,
  a: PlakaAraclari,
): Promise<string> {
  const p = plakaHazirla(plaka, a)
  if (!sebep.trim()) throw new Error('Sebep yazın.')
  return s.rpc<string>('istisna_girissiz_bilet_ac', {
    p_id: id,
    p_plaka: p,
    p_giris_at: girisIso,
    p_sebep: sebep.trim(),
  })
}

/** 100: the typed plate, looked up at once (src/features/istisna/api.ts). */
export async function kartCikisOnizle(
  s: Sunucu,
  istisnaId: string,
  plaka: string,
  a: PlakaAraclari,
): Promise<KartCikisOnizleme[]> {
  const p = a.normalizePlaka(plaka)
  if (!p) return []
  const r = await s.rpc<KartCikisOnizleme[] | null>('istisna_cikis_onizle', { p_istisna_id: istisnaId, p_plaka: p })
  return r || []
}

export interface KartCikisGirdi {
  istisnaId: string
  biletId: string
  plaka: string
  yontem: OdemeYontemi | null
  /** false = "Sadece çıkış ver". */
  tahsil: boolean
  /** Değiştir's fee, with its reason. */
  elle?: { kurus: number; sebep: string } | null
  /** "Ücretsiz" from the card: unpaid exit + free in one call. */
  ucretsiz?: { sebep: UcretsizSebep; not: string } | null
}

// 104: "Yeni bilet açıldı: …" travels to the exit fiş screen (as Giriş's
// uyariAl): a card's paid or free exit goes there, not back to the list.
let bekleyenYeniBilet: string | null = null
export function yeniBiletNotuKoy(not: string | null): void {
  bekleyenYeniBilet = not
}
export function yeniBiletNotuAl(): string | null {
  const n = bekleyenYeniBilet
  bekleyenYeniBilet = null
  return n
}

/** The exit at the card's time; the card moves to Çözülmüş (100). */
export async function kartCikis(s: Sunucu, g: KartCikisGirdi): Promise<BiletKapatSonuc> {
  const r = await s.rpc<BiletKapatSonuc[] | null>('istisna_cikis', {
    p_istisna_id: g.istisnaId,
    p_bilet_id: g.biletId,
    p_plaka: g.plaka,
    p_odeme_yontemi: g.yontem,
    p_tahsil: g.tahsil,
    p_ucret_override_kurus: g.elle ? g.elle.kurus : null,
    p_sebep: g.elle ? g.elle.sebep.trim() : null,
    p_ucretsiz_sebep: g.ucretsiz ? g.ucretsiz.sebep : null,
    p_ucretsiz_not: g.ucretsiz ? g.ucretsiz.not.trim() : null,
  })
  if (!r || !r[0]) throw new Error('Çıkış sonucu alınamadı.')
  return r[0]
}
