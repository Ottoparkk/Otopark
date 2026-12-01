/**
 * Onay ekranı — the pure parts: decided Bilet iptali requests read back from
 * `audit_log`, and the caption of the Finans "Onay" card.
 *
 * Why audit_log: a decided request leaves no row of its own — rejecting a
 * ticket-cancel request erases it (050). The audit entry written inside the
 * same RPC is the only record of the decision, and it is Yönetici-only to
 * read (`audit_select`), which is exactly who sees this screen.
 *
 * Vardiya close requests (035) are gone from the screen (owner, 30.11): since
 * 085 no screen can file one, so their old decisions are no longer cards.
 *
 * `detay` is jsonb written by SQL, so every field is checked rather than
 * trusted: an unexpected shape becomes null and the card shows a dash. It
 * never throws — a history list must not take the pending list down with it.
 *
 * No runtime imports (tests/kararlar.check.mjs imports this file directly).
 */

export type KararTur = 'BILET_IPTAL'
export type KararSonuc = 'ONAY' | 'RET'
export type OnayKategori = 'BILET' | 'BILET_IPTAL'

/** The action names the RPC writes (050). One place, so a typo cannot hide history. */
export const KARAR_AKSIYONLARI: Record<KararTur, Record<KararSonuc, string>> = {
  BILET_IPTAL: { ONAY: 'bilet_iptal_onay', RET: 'bilet_iptal_ret' },
}

export function kararAksiyonu(tur: KararTur, sonuc: KararSonuc): string {
  return KARAR_AKSIYONLARI[tur][sonuc]
}

/** The audit_log columns this module reads. */
export interface AuditSatiri {
  id: number | string
  actor: string | null
  action: string
  row_id: string | null
  detay?: unknown
  created_at: string
}

export interface Karar {
  id: string
  tur: KararTur
  sonuc: KararSonuc
  karar_at: string
  /** Who decided; null if that profile is gone. */
  karar_veren: string | null
  /** The ticket the decision was about. */
  satir_id: string | null
  talep_eden: string | null
  plaka: string | null
  /** The requester's reason. */
  sebep: string | null
  /** The Yönetici's reason for a rejection. */
  ret_sebep: string | null
}

function nesne(v: unknown): Record<string, unknown> {
  return v !== null && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, unknown>) : {}
}

function metin(v: unknown): string | null {
  if (typeof v !== 'string') return null
  const t = v.trim()
  return t === '' ? null : t
}

function cozumle(action: string): { tur: KararTur; sonuc: KararSonuc } | null {
  for (const tur of Object.keys(KARAR_AKSIYONLARI) as KararTur[]) {
    for (const sonuc of ['ONAY', 'RET'] as const) {
      if (KARAR_AKSIYONLARI[tur][sonuc] === action) return { tur, sonuc }
    }
  }
  return null
}

/** One audit row → one decision card; null for any other action. */
export function kararSatiri(r: AuditSatiri): Karar | null {
  const c = cozumle(r.action)
  if (!c) return null
  const d = nesne(r.detay)
  return {
    id: String(r.id),
    tur: c.tur,
    sonuc: c.sonuc,
    karar_at: r.created_at,
    karar_veren: r.actor ?? null,
    satir_id: r.row_id ?? null,
    talep_eden: metin(d.talep_eden),
    plaka: metin(d.plaka),
    // In 050 "sebep" is always the requester's; the Yönetici's is "ret_sebep".
    sebep: metin(d.sebep),
    ret_sebep: c.sonuc === 'RET' ? metin(d.ret_sebep) : null,
  }
}

/** Caption of the Finans "Onay" card: every queue that is waiting, by name. */
export function onayAltYazisi(n: { tahsilat: number; iptal: number }): string {
  const parcalar: string[] = []
  if (n.tahsilat > 0) parcalar.push(n.tahsilat + ' tahsilat')
  if (n.iptal > 0) parcalar.push(n.iptal + ' bilet iptali')
  if (parcalar.length === 0) return 'bekleyen yok'
  if (parcalar.length === 1) return parcalar[0] + ' bekliyor'
  return parcalar.join(' + ')
}
