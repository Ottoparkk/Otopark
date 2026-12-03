/**
 * Anlaşmalı fiyat (080) — time maths for the deal block and the İçeride card.
 * The server prices the deal (bilet_ucreti); these helpers only draw the time
 * bar, the end time and the "Anlaşma bitti" warning.
 *
 * The deal counts from the car's entry: end = entry + hours (bilet_anlasma).
 *
 * No runtime imports (tests/anlasma.check.mjs runs this file in Node, which
 * cannot resolve the app's extensionless paths): the duration formatter is
 * passed in.
 */

export type AnlasmaBirim = 'saat' | 'gun'

/** Same limits as the server: 1 hour to 90 days, whole hours. */
export const ANLASMA_EN_FAZLA_SAAT = 2160

export function anlasmaSaat(sayi: number, birim: AnlasmaBirim): number {
  return birim === 'gun' ? sayi * 24 : sayi
}

export function anlasmaSaatGecerli(saat: number): boolean {
  return Number.isInteger(saat) && saat >= 1 && saat <= ANLASMA_EN_FAZLA_SAAT
}

export function anlasmaBitis(girisIso: string, saat: number): Date {
  return new Date(Date.parse(girisIso) + saat * 3_600_000)
}

/**
 * "30.11 13:03" in Istanbul time, whatever the device's zone. Turkey is a
 * fixed UTC+3 (no DST since 2016), so plain arithmetic — no Intl
 * formatToParts, which Chrome 56 (the P2 terminal) does not have.
 */
export function bitisMetni(d: Date | string): string {
  const t = new Date((typeof d === 'string' ? Date.parse(d) : d.getTime()) + 3 * 3_600_000)
  const iki = (n: number) => (n < 10 ? '0' : '') + n
  return `${iki(t.getUTCDate())}.${iki(t.getUTCMonth() + 1)} ${iki(t.getUTCHours())}:${iki(t.getUTCMinutes())}`
}

export interface AnlasmaDurumu {
  doldu: boolean
  /** Share of the deal time used, 0–100 (the bar). */
  yuzde: number
  /** Minutes left, rounded up (never shows "0 dk kaldı" while time remains). */
  kalanDk: number
  /** Minutes past the end, rounded down. */
  asimDk: number
}

export function anlasmaDurumu(girisIso: string, bitisIso: string, simdiMs: number): AnlasmaDurumu {
  const bas = Date.parse(girisIso)
  const son = Date.parse(bitisIso)
  const toplam = son - bas
  const yuzde = toplam > 0 ? Math.max(0, Math.min(100, Math.round(((simdiMs - bas) / toplam) * 100))) : 100
  if (simdiMs >= son) {
    return { doldu: true, yuzde: 100, kalanDk: 0, asimDk: Math.floor((simdiMs - son) / 60_000) }
  }
  return { doldu: false, yuzde, kalanDk: Math.ceil((son - simdiMs) / 60_000), asimDk: 0 }
}

/** "1 gün 20 sa kaldı" / "2 sa 10 dk aşıldı". */
export function kalanMetni(d: AnlasmaDurumu, formatSure: (dakika: number) => string): string {
  return d.doldu ? `${formatSure(d.asimDk)} aşıldı` : `${formatSure(d.kalanDk)} kaldı`
}

/** İçeride card warning: the time is over and nobody added the extra time yet. */
export function anlasmaBittiUyarisi(
  b: { anlasma_bitis?: string | null; anlasma_fazla_at?: string | null },
  simdiMs: number,
): boolean {
  return Boolean(b.anlasma_bitis) && !b.anlasma_fazla_at && simdiMs >= Date.parse(b.anlasma_bitis as string)
}

/** "3 gün" / "5 saat" — how the deal was agreed (main app, terminal, Sorunlu olaylar). */
export function anlasmaSureEtiketi(saat: number): string {
  return saat % 24 === 0 ? `${saat / 24} gün` : `${saat} saat`
}

/**
 * The form's first values. Owner 03.12: a new deal opens on Saat; an
 * existing one opens in its own unit (whole days → Gün).
 */
export function anlasmaFormBaslangic(mevcutSaat: number | null): { birim: AnlasmaBirim; sayi: string } {
  if (mevcutSaat === null) return { birim: 'saat', sayi: '' }
  return mevcutSaat % 24 === 0
    ? { birim: 'gun', sayi: String(mevcutSaat / 24) }
    : { birim: 'saat', sayi: String(mevcutSaat) }
}

/** 111: a Personel's deal waiting for the Yönetici, or null. */
export function anlasmaIstegi(b: {
  durum: string
  anlasma_talebi_at?: string | null
  anlasma_talebi_kurus?: number | null
  anlasma_talebi_saat?: number | null
}): { kurus: number; saat: number } | null {
  if (b.durum !== 'ACIK' || !b.anlasma_talebi_at || !b.anlasma_talebi_kurus || !b.anlasma_talebi_saat) return null
  return { kurus: b.anlasma_talebi_kurus, saat: b.anlasma_talebi_saat }
}

/**
 * 111: the visible Kaldır button. Not on a Peşin ticket's paid time — that
 * changes on the fiş screen (the server refuses it too).
 */
export function anlasmaKaldirilabilir(b: {
  durum: string
  anlasma_kurus?: number | null
  giris_modu?: string | null
}): boolean {
  return b.durum === 'ACIK' && b.anlasma_kurus != null && b.giris_modu !== 'PESIN'
}
