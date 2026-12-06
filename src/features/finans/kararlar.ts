/**
 * Onay ekranı — the pure parts: decided requests (Bilet iptali, Otopark,
 * Sabit fiyatlı / Misafir, Anlaşmalı fiyat) read back from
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

export type KararTur = 'BILET_IPTAL' | 'OTOPARK' | 'MISAFIR' | 'ANLASMA' | 'UCRET' | 'CIKIS_DUZELT' | 'KASA_SAYIM'
export type KararSonuc = 'ONAY' | 'RET'
export type OnayKategori = 'BILET' | 'BILET_IPTAL'

/** The action names the RPCs write (050, 108, 109, 111, 112, 114, 123). One place, so a typo cannot hide history. */
export const KARAR_AKSIYONLARI: Record<KararTur, Record<KararSonuc, string>> = {
  BILET_IPTAL: { ONAY: 'bilet_iptal_onay', RET: 'bilet_iptal_ret' },
  // 108: Personel's request to drop the parking fee when a wash is on.
  OTOPARK: { ONAY: 'bilet_otopark_onay', RET: 'bilet_otopark_ret' },
  // 109: Personel's Sabit fiyatlı / Misafir request (kurus 0 = Misafir).
  MISAFIR: { ONAY: 'bilet_misafir_onay', RET: 'bilet_misafir_ret' },
  // 111: Personel's Anlaşmalı fiyat (price + hours from entry).
  ANLASMA: { ONAY: 'bilet_anlasma_onay', RET: 'bilet_anlasma_ret' },
  // 112: Personel's fee change (Değiştir) on an open ticket.
  UCRET: { ONAY: 'bilet_ucret_onay', RET: 'bilet_ucret_ret' },
  // 114: Personel's Çıkışı düzelt on a closed ticket (fee, time, services).
  CIKIS_DUZELT: { ONAY: 'bilet_cikis_duzelt_onay', RET: 'bilet_cikis_duzelt_ret' },
  // 123: Personel's daily till count and its correction (one action name for both).
  KASA_SAYIM: { ONAY: 'kasa_sayim_onay', RET: 'kasa_sayim_ret' },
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
  /** 109: the requested price in kuruş (0 = Misafir); 111: the deal's price. */
  kurus: number | null
  /** 111: the deal's length in hours; null on other kinds. */
  saat: number | null
  /** 114: the asked exit time; null when unchanged or on other kinds. */
  cikis: string | null
  /**
   * 123, KASA_SAYIM only (absent on the other kinds): SAYIM or DUZELTME, the
   * Istanbul day 'YYYY-MM-DD', and the amounts in kuruş. `fark` may be negative.
   */
  kasa_tur?: 'SAYIM' | 'DUZELTME' | null
  gun?: string | null
  sayilan?: number | null
  onceki?: number | null
  yeni?: number | null
  beklenen?: number | null
  fark?: number | null
}

function nesne(v: unknown): Record<string, unknown> {
  return v !== null && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, unknown>) : {}
}

function metin(v: unknown): string | null {
  if (typeof v !== 'string') return null
  const t = v.trim()
  return t === '' ? null : t
}

function kurus(v: unknown): number | null {
  return typeof v === 'number' && Number.isInteger(v) && v >= 0 ? v : null
}

/** Any whole number: a count's difference can be below zero. */
function tam(v: unknown): number | null {
  return typeof v === 'number' && Number.isInteger(v) ? v : null
}

function gunMetni(v: unknown): string | null {
  return typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null
}

function saat(v: unknown): number | null {
  return typeof v === 'number' && Number.isInteger(v) && v > 0 ? v : null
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
  const kasa =
    c.tur === 'KASA_SAYIM'
      ? {
          kasa_tur: d.tur === 'SAYIM' ? ('SAYIM' as const) : d.tur === 'DUZELTME' ? ('DUZELTME' as const) : null,
          gun: gunMetni(d.gun),
          sayilan: kurus(d.sayilan),
          onceki: kurus(d.onceki),
          yeni: kurus(d.yeni),
          beklenen: kurus(d.beklenen),
          fark: tam(d.fark),
        }
      : {}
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
    // 114 writes the new total as "yeni_ucret" ("ucret" is the hand fee or null).
    kurus: kurus(d.kurus) ?? kurus(d.yeni_ucret),
    saat: saat(d.saat),
    cikis: metin(d.cikis),
    ...kasa,
  }
}

/**
 * Caption of the Finans "Onay" card. Collections only since 02.12 (owner):
 * Bilet iptali moved to Sorunlu olaylar. 115: plus new abones waiting.
 */
export function onayAltYazisi(n: { tahsilat: number; abone?: number }): string {
  const parca: string[] = []
  if (n.tahsilat > 0) parca.push(n.tahsilat + ' tahsilat')
  if ((n.abone ?? 0) > 0) parca.push(n.abone + ' yeni abone')
  return parca.length > 0 ? parca.join(' · ') + ' bekliyor' : 'bekleyen yok'
}

/**
 * 115 (owner 03.12): Onay has two sections. Bilet = every collection that is
 * not an abonman payment; Abone = abonman payments and the new abones.
 */
export type OnayBolum = 'BILET' | 'ABONE'

export function onayBolumu(k: { tur: string }): OnayBolum {
  return k.tur === 'ABONMAN' ? 'ABONE' : 'BILET'
}

/** `?bolum=abone` (the YENI_ABONMAN notification's link) opens Abone. */
export function bolumParam(v: string | null): OnayBolum | null {
  return v === 'abone' ? 'ABONE' : v === 'bilet' ? 'BILET' : null
}

/**
 * The collection rows of one section. A new abone's first payment is shown on
 * its own card (approving the abone approves it), so it is left out here —
 * `yeniAboneOdemeleri` holds those payments' ids.
 */
export function bolumSatirlari<T extends { id: string; tur: string }>(
  kayitlar: readonly T[],
  bolum: OnayBolum,
  yeniAboneOdemeleri: ReadonlySet<string>,
): T[] {
  return kayitlar.filter((k) => onayBolumu(k) === bolum && !yeniAboneOdemeleri.has(k.id))
}

/** The counts on the two section buttons. */
export function bolumSayilari(
  kayitlar: readonly { id: string; tur: string }[],
  yeniAboneOdemeleri: ReadonlySet<string>,
  yeniAbone: number,
): { bilet: number; abone: number } {
  return {
    bilet: bolumSatirlari(kayitlar, 'BILET', yeniAboneOdemeleri).length,
    abone: bolumSatirlari(kayitlar, 'ABONE', yeniAboneOdemeleri).length + yeniAbone,
  }
}

/**
 * The payments shown on new abones' cards: the ones taken before the
 * decision (the first payment). Approving the abone decides them too, so the
 * payment list leaves them out. Later monthly payments are ordinary rows.
 * A missing embed counts as none.
 */
export function yeniAboneOdemeleri(
  aboneler: readonly {
    onay_at?: string | null
    tahsilatlar?: readonly { id: string; created_at: string }[] | null
  }[],
): Set<string> {
  const idler = new Set<string>()
  for (const a of aboneler) {
    for (const t of a.tahsilatlar ?? []) {
      if (!a.onay_at || t.created_at <= a.onay_at) idler.add(t.id)
    }
  }
  return idler
}
