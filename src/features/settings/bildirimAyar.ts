import type { BildirimTur } from '../../lib/types'
import type { BildirimBolum } from './bolumler'

/**
 * Profil › Bildirimler (owner 17.12, design "A"; the list / phone split was
 * dropped): the switches in the Bildirimler screen's three sections, each
 * section with its own switch and one for all. A switch off means the
 * notification is never written (`notify_yonetici` / `notify_kisi` check
 * `notif_prefs`), so it neither rings nor shows in the list.
 *
 * Inside a section the rows that wait for someone to act come first. A row
 * is only its name and switch (owner 17.12: too much text otherwise). Left out on purpose: SURE_ASIMI (never sent since 110), KAMERA_GUNLUK (133),
 * VARDIYA_KAPATMA (never sent since 085), the 111-114 requests (never sent
 * since 119), and ONAY_BEKLIYOR while 127's switch is off.
 * `tests/bildirimAyar.check.mjs` keeps every row in its Bildirimler tab.
 */

export type AyarSatiri = {
  tur: BildirimTur
  isBekler?: true
  /** The row carries its own limit (Rocket Money's "below $200"). */
  esik?: 'DOLULUK'
}

export type AyarBolumu = { key: BildirimBolum; etiket: string; satirlar: AyarSatiri[] }

const IS = true as const

const YONETICI: AyarBolumu[] = [
  {
    key: 'KAMERA',
    etiket: 'Kamera',
    satirlar: [
      { tur: 'ODEME_BEKLIYOR', isBekler: IS },
      { tur: 'ISTISNA', isBekler: IS },
      { tur: 'KAMERA', isBekler: IS },
      { tur: 'KAMERA_HAREKET' },
    ],
  },
  {
    key: 'PERSONEL',
    etiket: 'Personel',
    satirlar: [
      { tur: 'ONAY_BEKLIYOR', isBekler: IS },
      { tur: 'BILET_IPTAL_TALEBI', isBekler: IS },
      { tur: 'MISAFIR_TALEBI', isBekler: IS },
      { tur: 'KASA_SAYIM', isBekler: IS },
      { tur: 'VARDIYA_FARK' },
      { tur: 'VARDIYA_ACIK' },
      { tur: 'UCRETSIZ_CIKIS' },
      { tur: 'UCRET_DEGISIKLIGI' },
      { tur: 'ANLASMA' },
      { tur: 'CIKIS_DUZELTILDI' },
      { tur: 'KAMERA_GERI_ACILDI' },
      { tur: 'BILET_IPTAL' },
      { tur: 'PUAN_KULLANIM' },
      { tur: 'PIN_KILIT' },
    ],
  },
  {
    key: 'DIGER',
    etiket: 'Diğer',
    satirlar: [
      { tur: 'YENI_UYELIK', isBekler: IS },
      { tur: 'GUNLUK_RAPOR' },
      { tur: 'DOLULUK', esik: 'DOLULUK' },
      { tur: 'TERK_EDILMIS' },
      { tur: 'ABONMAN_BITIYOR' },
      { tur: 'YENI_ABONMAN' },
    ],
  },
]

// What reaches a Personel: the camera's work for them, the answers to their
// own requests and counts, the shift-end reminder, an abonman ending.
const PERSONEL: AyarBolumu[] = [
  {
    key: 'KAMERA',
    etiket: 'Kamera',
    satirlar: [
      { tur: 'ODEME_BEKLIYOR', isBekler: IS },
      { tur: 'ISTISNA', isBekler: IS },
      { tur: 'ARAC_GIRISI' },
    ],
  },
  {
    key: 'PERSONEL',
    etiket: 'Benim işlerim',
    satirlar: [
      { tur: 'BILET_IPTAL_KARAR' },
      { tur: 'MISAFIR_KARAR' },
      { tur: 'KASA_SAYIM_KARAR' },
      { tur: 'HAREKET_GERI' },
      { tur: 'VARDIYA_DEGISIM' },
    ],
  },
  {
    key: 'DIGER',
    etiket: 'Diğer',
    satirlar: [{ tur: 'ABONMAN_BITIYOR' }],
  },
]

export function ayarBolumleri(yonetici: boolean, onayAcik: boolean): AyarBolumu[] {
  return (yonetici ? YONETICI : PERSONEL)
    .map((b) => ({ ...b, satirlar: b.satirlar.filter((s) => onayAcik || s.tur !== 'ONAY_BEKLIYOR') }))
    .filter((b) => b.satirlar.length > 0)
}

/** A type nobody switched off is on (the server's `coalesce(..., 'true')`). */
export function acikSayisi(prefs: Record<string, boolean>, turler: BildirimTur[]): number {
  return turler.filter((t) => prefs[t] !== false).length
}

export function sayacMetni(acik: number, toplam: number): string {
  if (acik === toplam) return 'Hepsi açık'
  if (acik === 0) return 'Hepsi kapalı'
  return `${acik}/${toplam} açık`
}

/** One write for a section (or all): every listed type on or off, the rest kept. */
export function topluYama(
  prefs: Record<string, boolean>,
  turler: BildirimTur[],
  acik: boolean,
): Record<string, boolean> {
  const yeni = { ...prefs }
  for (const t of turler) yeni[t] = acik
  return yeni
}

/** `otopark_ayarlari.doluluk_uyari_yuzde` is `check (between 1 and 100)`. */
export function dolulukHatasi(deger: string): string | null {
  const n = Number(deger)
  return /^\d{1,3}$/.test(deger) && n >= 1 && n <= 100 ? null : 'Yüzde 1 ile 100 arasında olmalı.'
}
