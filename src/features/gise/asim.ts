/**
 * Süre aşımı onayı (082). On a KADEMELI tariff a normal ticket stops at the
 * first tier's price; the full tariff price needs a person's "Onayla". The
 * server decides whether a ticket is over (bilet_asim_onizle returns a row
 * only then) and enforces the decision before exit and collection; this only
 * picks what the ticket screen shows.
 *
 * Only `import type` here — tests/asim.check.mjs imports this file in Node.
 */

export type AsimKarar = 'TAM' | 'ILK'
export type AsimDurumu = 'YOK' | 'BEKLIYOR' | AsimKarar

export interface AsimOnizleme {
  ilk_kurus: number
  tam_kurus: number
  /** 104: the time the server priced to (a card's time, else now / cikis_at). */
  bitis_at?: string | null
}

export interface AsimBilet {
  abonman_id: string | null
  /** 097: a guest pays a fixed price — never an over-time decision. */
  misafir_kurus?: number | null
  anlasma_kurus?: number | null
  asim_karar?: AsimKarar | null
  ucretsiz_sebep?: string | null
  ucret_degistirildi?: boolean | null
}

export function asimDurumu(b: AsimBilet, onizle: AsimOnizleme | null | undefined): AsimDurumu {
  if (b.asim_karar === 'TAM' || b.asim_karar === 'ILK') return b.asim_karar
  // Abonman, a deal, a free exit and a hand-set fee are each a decision already.
  if (
    b.abonman_id ||
    b.misafir_kurus != null ||
    b.anlasma_kurus != null ||
    b.ucretsiz_sebep ||
    b.ucret_degistirildi
  )
    return 'YOK'
  return onizle && onizle.tam_kurus > onizle.ilk_kurus ? 'BEKLIYOR' : 'YOK'
}

export function asimKararMetni(karar: AsimKarar, ad: string | null | undefined): string {
  const metin = karar === 'TAM' ? 'Tam ücret onaylandı' : 'İlk kademe ücreti bırakıldı'
  return ad ? `${metin} · ${ad}` : metin
}

export const ASIM_KARAR_ONCE = 'Önce süre aşımı için karar verin.'

/**
 * 104 (owner 01.12): only "Tahsil Et ve Çıkış Ver" waits for the decision.
 * "Sadece çıkış ver" leaves the first tier owed, like a camera close; the
 * decision is made when the money is collected. A hand-set fee is a
 * decision of its own. The server agrees (bilet_kapat_saatli, bilet_tahsil).
 */
export function asimEngeli(g: { sadece: boolean; override: boolean; bekliyor: boolean }): string | null {
  return g.bekliyor && !g.sadece && !g.override ? ASIM_KARAR_ONCE : null
}

/** 104: the line "Sadece çıkış ver"'s box adds while the decision is waiting. */
export function sadeceAsimNotu(
  bekliyor: boolean,
  ilkKurus: number | null | undefined,
  tl: (kurus: number) => string,
): string | null {
  if (!bekliyor) return null
  const tutar = ilkKurus != null ? ` (${tl(ilkKurus)})` : ''
  return `Süre aşımı kararı ödeme alınırken verilir; şimdilik ilk kademe${tutar} borç yazılır.`
}

/**
 * 104: where "Kaldığı süre" ends — the time the server priced to (a card's
 * time in the card sheet), else the ticket's exit; null = now.
 */
export function asimBitis(onizle: AsimOnizleme, cikisAt: string | null | undefined): string | null {
  return onizle.bitis_at ?? cikisAt ?? null
}
