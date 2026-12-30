import type { AcikBilet, Bilet, OnayDurum } from './types'

/**
 * The approval state of the money a ticket took, or null when it took none.
 *
 * The LIVE collection is the one without `iptal_of` — a cancelled ticket also
 * carries the reversal that undid it, and reading that row's state would
 * describe the correction rather than the charge.
 *
 * Null is a real answer, not a missing one: a ₺0 exit — an abonman holder, or
 * a fee fully covered by points — writes no collection at all, so there is
 * nothing to approve. Rendering "Onaylanmadı" there would invent a problem.
 *
 * Shared rather than local to one screen: Gişe and Finans describe the same
 * fact about the same ticket, and two copies of this rule would eventually
 * disagree about a cancelled one.
 */
export function onayDurumu(b: Bilet): OnayDurum | null {
  return b.tahsilat?.find((t) => t.iptal_of === null)?.durum ?? null
}

/**
 * What the stay cost after any points discount — what is owed, or what was.
 *
 * Read from the ticket rather than from the collection, because since 027 a
 * ticket can be closed WITHOUT taking the money: `tahsil_kurus` then says 0
 * while the driver still owes this.
 */
export function biletBorcu(b: Bilet): number {
  return b.ucret_kurus - b.indirim_kurus
}

/**
 * The fee a ticket screen shows, or null when there is none to show (a
 * cancelled ticket) or it is not known yet (the live price is still loading).
 *
 * An OPEN ticket's `ucret_kurus` stays 0 until exit, so reading `biletBorcu`
 * there printed ₺0 — or a negative amount once points were used — for a car
 * still inside. Open tickets take the server's live price (`ucret_hesapla`,
 * the same one Tahsilat shows and `bilet_kapat` charges), minus points,
 * floored at 0; an abonman stays free, as `bilet_kapat` makes it.
 */
export function gosterilenUcret(
  b: Pick<Bilet, 'durum' | 'ucret_kurus' | 'indirim_kurus' | 'abonman_id' | 'yikama_kurus'>,
  canliUcretKurus: number | null | undefined,
): number | null {
  if (b.durum === 'IPTAL') return null
  if (b.durum === 'KAPALI') return b.ucret_kurus - b.indirim_kurus
  // 078: parking is free for a subscriber; an oto yıkama is not.
  if (b.abonman_id) return b.yikama_kurus ?? 0
  if (canliUcretKurus == null) return null
  return Math.max(0, canliUcretKurus - b.indirim_kurus)
}

/**
 * Where a stay ends: the exit, or — for a ticket cancelled while the car was
 * inside — the cancellation, because bilet_iptal writes no `cikis_at`. Null
 * only for an open ticket, which counts up to now. Without the second case a
 * cancelled ticket's duration kept growing on screen forever.
 */
export function sureBitisi(
  b: Pick<Bilet, 'durum' | 'cikis_at' | 'iptal_at'>,
): string | null {
  if (b.cikis_at) return b.cikis_at
  if (b.durum === 'IPTAL') return b.iptal_at
  return null
}

/**
 * F14 (1.4.2): flag a car on the İçeride list that has been inside longer
 * than the "Terk edilmiş olabilir" threshold (`terk_esik_saat`, the SAME
 * setting the nightly notification uses — one number for both). Its exit may
 * have been missed. An abonman car may stay that long, so it is never
 * flagged. A missing / non-positive threshold or an unreadable entry time
 * flags nothing: a wrong warning is worse than none.
 */
export function uzunKalan(
  b: Pick<AcikBilet, 'giris_at' | 'abonman_id'>,
  esikSaat: number | null | undefined,
  simdi: Date = new Date(),
): boolean {
  if (b.abonman_id) return false
  if (typeof esikSaat !== 'number' || !Number.isFinite(esikSaat) || esikSaat <= 0) return false
  const giris = Date.parse(b.giris_at)
  if (Number.isNaN(giris)) return false
  return simdi.getTime() - giris >= esikSaat * 3_600_000
}

/**
 * Whether the money was taken. One field, and deliberately the same one the
 * "Ödeme" filter queries — a badge that disagreed with the filter that found
 * the row would be worse than no badge.
 */
export function odemeAlindi(b: Bilet): boolean {
  return b.tahsil_kurus > 0
}

/**
 * Whether a Çıkanlar row shows its payment chip (owner 02.12): an Abonman or
 * a Misafir (0 ₺ guest) that owes nothing gets none — "Ödeme alınmadı" there
 * is noise. With an oto yıkama it owes money, so the chip comes back.
 */
export function odemeCipiGoster(
  b: Pick<Bilet, 'abonman_id' | 'ucret_kurus' | 'indirim_kurus'> & { misafir_kurus?: number | null },
): boolean {
  const ucretsizTur = Boolean(b.abonman_id) || b.misafir_kurus === 0
  return !(ucretsizTur && b.ucret_kurus - b.indirim_kurus <= 0)
}

/**
 * The Otopark switch on the Hizmetler card (108, owner 02.12). The parking
 * fee can be dropped only while an oto yıkama is on — the car came for the
 * wash. A Personel's drop is a request until the Yönetici approves it.
 *
 * - 'YOK': no switch — an Abonman or a Misafir (0 ₺) pays no parking anyway,
 *   and an anlaşmalı fiyat is the price.
 * - 'KILITLI': no wash, so the fee stays (switch on, disabled).
 * - 'ACIK' / 'BEKLIYOR' / 'KAPALI': charged / request waiting / dropped.
 *
 * The server checks all of it again (`bilet_otopark`, `biletler_otopark_guard`).
 */
export type OtoparkDurumu = 'YOK' | 'KILITLI' | 'ACIK' | 'BEKLIYOR' | 'KAPALI'

export function otoparkDurumu(b: {
  abonman_id?: string | null
  misafir_kurus?: number | null
  anlasma_kurus?: number | null
  yikama_kurus?: number | null
  otopark_kapali_at?: string | null
  otopark_talebi_at?: string | null
}): OtoparkDurumu {
  if (b.abonman_id || b.misafir_kurus === 0 || b.anlasma_kurus != null) return 'YOK'
  if (b.otopark_kapali_at) return 'KAPALI'
  if (b.otopark_talebi_at) return 'BEKLIYOR'
  return b.yikama_kurus ? 'ACIK' : 'KILITLI'
}

/**
 * The "Sabit fiyatlı veya misafir" button on an open ticket (109, owner 02.12).
 * 'BEKLIYOR': a request waits for the Yönetici. 'YOK': no button — closed,
 * Abonman, already Misafir / Sabit ücretli, Peşin paid or points used. The
 * server checks the same (`bilet_misafir_uygun`).
 */
export function misafirIstegiDurumu(b: {
  durum: string
  abonman_id?: string | null
  misafir_kurus?: number | null
  pesin_kurus?: number | null
  indirim_kurus?: number | null
  misafir_talebi_at?: string | null
}): 'YOK' | 'ACIK' | 'BEKLIYOR' {
  if (b.durum !== 'ACIK') return 'YOK'
  if (b.misafir_talebi_at) return 'BEKLIYOR'
  if (b.abonman_id || b.misafir_kurus != null || b.pesin_kurus != null || (b.indirim_kurus ?? 0) > 0) return 'YOK'
  return 'ACIK'
}

/**
 * Which "Araç çıkmadı" box a ticket gets, or null for none (owner, 2026-11-15).
 *
 * 'KAMERA': the camera closed it and no money was taken — 054's box, no
 * reason asked (`bilet_kamera_geri_ac`). 'SEBEPLI': any other closed ticket —
 * a person gave the exit, or the debt was already collected — so a reason is
 * required and any payment is reversed (`bilet_cikis_geri_al`, 060). The
 * server checks everything again (own shift, no other open ticket).
 */
export function cikisGeriAlma(
  b: Pick<Bilet, 'durum' | 'cikis_kaynak' | 'tahsil_kurus' | 'pesin_kurus'>,
): 'KAMERA' | 'SEBEPLI' | null {
  if (b.durum !== 'KAPALI') return null
  // 094: a prepayment is not exit money — the camera box keeps it (bilet_kamera_geri_ac).
  return b.cikis_kaynak === 'KAMERA' && b.tahsil_kurus <= (b.pesin_kurus ?? 0) ? 'KAMERA' : 'SEBEPLI'
}

/**
 * What a closed ticket still owes: fee − points − what was taken (094). Since
 * a prepayment, "taken" can be part of the fee (extra time after Peşin), so
 * "owes" is no longer "nothing was taken". Open and cancelled tickets: 0.
 */
export function kalanBorc(
  b: Pick<Bilet, 'durum' | 'ucret_kurus' | 'indirim_kurus' | 'tahsil_kurus'>,
): number {
  if (b.durum !== 'KAPALI') return 0
  return Math.max(0, b.ucret_kurus - b.indirim_kurus - b.tahsil_kurus)
}

/**
 * May this user act on a closed ticket — collect it, make it free, undo the
 * exit (067)? Personel read the last 3 days of exits but act only on a ticket
 * closed in their OWN open shift; the Yönetici on any. The server checks the
 * same thing in every one of those functions (034, 066, 054, 060) — this only
 * keeps the screen from offering a button that will be refused.
 */
export function kapaliBiletIslemYapabilir(
  b: Pick<Bilet, 'kapatan_vardiya_id'>,
  yonetici: boolean,
  acikVardiyaId: string | null | undefined,
): boolean {
  if (yonetici) return true
  return Boolean(b.kapatan_vardiya_id) && b.kapatan_vardiya_id === acikVardiyaId
}

/**
 * May "Çıkışı düzelt" (095) be offered? A closed ticket with nothing owed,
 * no free exit and no İptal request waiting, for the same people as any
 * closed-ticket action. A borçlu ticket uses Ödeme topla first. The server
 * (`bilet_cikis_duzelt_hesap`) checks all of it again.
 */
export function cikisDuzeltilebilir(
  b: Pick<
    Bilet,
    | 'durum'
    | 'ucret_kurus'
    | 'indirim_kurus'
    | 'tahsil_kurus'
    | 'ucretsiz_sebep'
    | 'iptal_talebi_at'
    | 'kapatan_vardiya_id'
  >,
  yonetici: boolean,
  acikVardiyaId: string | null | undefined,
): boolean {
  return (
    b.durum === 'KAPALI' &&
    !b.ucretsiz_sebep &&
    !b.iptal_talebi_at &&
    kalanBorc(b) === 0 &&
    kapaliBiletIslemYapabilir(b, yonetici, acikVardiyaId)
  )
}

/**
 * Whether a failed exit failed because the ticket is no longer open — the
 * server's `bilet_kapat` message (030). Since 054 the camera closes a ticket
 * UNPAID the moment it sees the car leave, which can land while the cashier
 * is still on the collect screen; the money is then taken on the ticket's own
 * page ("Ödeme topla"), so the screen sends them there instead of showing a
 * dead end.
 */
export function zatenKapandi(mesaj: string): boolean {
  return mesaj.includes('zaten kapatılmış')
}

/**
 * The changes box under the price on Tahsilat and Bilet detay (owner 05.12,
 * 119), for the Yönetici: what waits for approval (Bilet iptali, Misafir /
 * Sabit fiyat — the two Onaylar kinds) and what was changed on the ticket
 * (Otopark ücreti, Anlaşmalı fiyat, a hand-set fee, a fee changed at exit).
 * A cancelled ticket shows none. A Misafir price from the Misafirler list is
 * not a change: it is set at entry, nobody changed it (my call).
 * `rozet` is the badge (owner 31.12, 140): each kind says its own name,
 * instead of one "Değişim" for all.
 */
export interface DegisimSatiri {
  tur: 'BEKLIYOR' | 'DEGISIM'
  baslik: string
  kurus: number | null
  sebep: string | null
  rozet: string | null
}

type DegisimBileti = {
  durum: string
  ucret_kurus?: number | null
  ucretsiz_sebep?: string | null
  giris_modu?: string | null
  ucret_degistirildi?: boolean | null
  ucret_sebep?: string | null
  iptal_talebi_at?: string | null
  iptal_talebi_sebep?: string | null
  misafir_talebi_at?: string | null
  misafir_talebi_kurus?: number | null
  misafir_talebi_sebep?: string | null
  otopark_kapali_at?: string | null
  anlasma_kurus?: number | null
  ucret_elle_kurus?: number | null
  ucret_elle_sebep?: string | null
  on_tahsil?: boolean | null
}

/** The fee "Tahsilat al" set (122) — not a change: its own line shows it. */
const TAHSILAT_ALINDI = 'Tahsilat alındı'
/** How `bilet_ucretsiz_cikis` (066) starts its fee reason. */
const UCRETSIZ_ONEK = 'Ücretsiz çıkış — '

export function degisimler(b: DegisimBileti): DegisimSatiri[] {
  if (b.durum === 'IPTAL') return []
  const onTahsilUcreti = !!b.on_tahsil
  const s: DegisimSatiri[] = []
  if (b.iptal_talebi_at) {
    s.push({ tur: 'BEKLIYOR', baslik: 'Bilet iptali', kurus: null, sebep: b.iptal_talebi_sebep ?? null, rozet: null })
  }
  if (b.misafir_talebi_at) {
    const k = b.misafir_talebi_kurus ?? 0
    s.push({
      tur: 'BEKLIYOR',
      baslik: k > 0 ? 'Sabit fiyat' : 'Misafir',
      kurus: k > 0 ? k : null,
      sebep: b.misafir_talebi_sebep ?? null,
      rozet: null,
    })
  }
  if (b.otopark_kapali_at) {
    s.push({ tur: 'DEGISIM', baslik: 'Otopark ücreti kaldırıldı', kurus: null, sebep: null, rozet: 'Sadece yıkama' })
  }
  if (b.anlasma_kurus != null) {
    // 094: a Peşin fiş is stored as a deal priced from the tariff.
    const pesin = b.giris_modu === 'PESIN'
    s.push({
      tur: 'DEGISIM',
      baslik: pesin ? 'Peşin ödeme' : 'Anlaşmalı fiyat',
      kurus: b.anlasma_kurus,
      sebep: null,
      rozet: pesin ? 'Peşin' : 'Anlaşmalı',
    })
  }
  // 066: let out free although there was a fee. A fee written afterwards
  // (Çıkışı düzelt) makes it a changed fee again.
  if (b.ucretsiz_sebep && b.ucret_degistirildi && !b.ucret_kurus) {
    const sebep = b.ucret_sebep ?? null
    s.push({
      tur: 'DEGISIM',
      baslik: 'Ücretsiz çıkış',
      kurus: null,
      sebep: sebep?.startsWith(UCRETSIZ_ONEK) ? sebep.slice(UCRETSIZ_ONEK.length) : sebep,
      rozet: 'Ücretsiz çıkış',
    })
  } else if (b.ucret_elle_kurus != null) {
    if (!(onTahsilUcreti && b.ucret_elle_sebep === TAHSILAT_ALINDI)) {
      s.push({ tur: 'DEGISIM', baslik: 'Ücret değiştirildi', kurus: b.ucret_elle_kurus, sebep: b.ucret_elle_sebep ?? null, rozet: 'Ücret değişti' })
    }
  } else if (b.ucret_degistirildi && !(onTahsilUcreti && b.ucret_sebep === TAHSILAT_ALINDI)) {
    s.push({ tur: 'DEGISIM', baslik: 'Ücret değiştirildi', kurus: null, sebep: b.ucret_sebep ?? null, rozet: 'Ücret değişti' })
  }
  return s
}

/** The change badges on Gişe cards and the box, one per kind of change. */
export function rozetler(b: DegisimBileti): string[] {
  return degisimler(b).flatMap((x) => x.rozet ?? [])
}

/**
 * The "Tahsilat al" button on Tahsilat (owner 05.12, 122): the customer pays
 * a final fee upfront while the car stays inside. On every open ticket but
 * Abonman and Misafir (0 ₺) (owner 05.12) — Sabit ücretli, anlaşma, a
 * hand-set fee, Otopark ücreti off, points and Peşin included; not twice,
 * and not while an İptal / Misafir request waits. The server checks the same
 * (`bilet_on_tahsil`).
 */
export function onTahsilOlur(b: {
  durum: string
  abonman_id?: string | null
  misafir_kurus?: number | null
  on_tahsil?: boolean | null
  iptal_talebi_at?: string | null
  misafir_talebi_at?: string | null
}): boolean {
  return (
    b.durum === 'ACIK' &&
    !b.abonman_id &&
    b.misafir_kurus !== 0 &&
    !b.on_tahsil &&
    !b.iptal_talebi_at &&
    !b.misafir_talebi_at
  )
}

/**
 * What "Tahsilat al" takes off the price (122): what Peşin already paid and
 * the points used. Only the rest is collected; the price must exceed this.
 */
export function onTahsilOnceden(b: { pesin_kurus?: number | null; indirim_kurus?: number | null }): number {
  return (b.pesin_kurus ?? 0) + (b.indirim_kurus ?? 0)
}

/** The name of a ticket's prepaid line: "Tahsilat al" (122) or Giriş fişi's Peşin (094). */
export function pesinEtiketi(b: { on_tahsil?: boolean | null }): string {
  return b.on_tahsil ? TAHSILAT_ALINDI : 'Peşin ödendi'
}

/**
 * 122 (owner 05.12): once Tahsilat al is taken nothing changes while the car
 * is inside (the server locks the switches and the deal); a correction is
 * Çıkışı düzelt after the exit. So no Hizmetler card on such a ticket.
 */
export function hizmetDegisir(b: { on_tahsil?: boolean | null }): boolean {
  return !b.on_tahsil
}
