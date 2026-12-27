/**
 * Bildirimler in three tabs (owner 15.12, design "A, three tabs"):
 * Kamera, Personel, Diğer, each with its own filters, and the card text
 * with the plate first. Shared by the main app and the terminal.
 *
 * Type-only imports: tests/bildirimBolum.check.mjs imports this file in
 * Node, and the terminal bundles it for Chrome 56.
 */
import type { BildirimTur } from '../../lib/types'

export type BildirimBolum = 'KAMERA' | 'PERSONEL' | 'DIGER'

export interface BildirimFiltre {
  key: string
  etiket: string
  turler: BildirimTur[]
}

export const BOLUMLER: { key: BildirimBolum; etiket: string }[] = [
  { key: 'KAMERA', etiket: 'Kamera' },
  { key: 'PERSONEL', etiket: 'Personel' },
  { key: 'DIGER', etiket: 'Diğer' },
]

/**
 * Every type sits in exactly one filter (the check proves it). Requests and
 * their answers share "Onaylar"; the vardiya ones go to "Vardiya".
 */
export const FILTRELER: Record<BildirimBolum, BildirimFiltre[]> = {
  KAMERA: [
    { key: 'GIRIS_CIKIS', etiket: 'Giriş / çıkış', turler: ['KAMERA_HAREKET', 'ARAC_GIRISI'] },
    { key: 'ODEME', etiket: 'Ödeme bekliyor', turler: ['ODEME_BEKLIYOR'] },
    { key: 'COZULMEMIS', etiket: 'Çözülmemiş', turler: ['ISTISNA', 'PLAKA_SUPHE'] },
    { key: 'ARIZA', etiket: 'Arıza', turler: ['KAMERA'] },
  ],
  PERSONEL: [
    {
      key: 'ONAY',
      etiket: 'Onaylar',
      turler: [
        'ONAY_BEKLIYOR',
        'BILET_IPTAL_TALEBI',
        'BILET_IPTAL_KARAR',
        'OTOPARK_TALEBI',
        'OTOPARK_KARAR',
        'MISAFIR_TALEBI',
        'MISAFIR_KARAR',
        'ANLASMA_TALEBI',
        'ANLASMA_KARAR',
        'UCRET_TALEBI',
        'UCRET_KARAR',
        'CIKIS_DUZELT_TALEBI',
        'CIKIS_DUZELT_KARAR',
        'ABONMAN_KARAR',
        'KASA_SAYIM',
        'KASA_SAYIM_KARAR',
      ],
    },
    { key: 'UCRETSIZ', etiket: 'Ücretsiz çıkış', turler: ['UCRETSIZ_CIKIS'] },
    {
      key: 'DUZELTME',
      etiket: 'Düzeltmeler',
      turler: [
        'CIKIS_DUZELTILDI',
        'KAMERA_GERI_ACILDI',
        'HAREKET_GERI',
        'UCRET_DEGISIKLIGI',
        'BILET_IPTAL',
        'ANLASMA',
        'SURE_ASIMI',
        'PUAN_KULLANIM',
      ],
    },
    {
      key: 'VARDIYA',
      etiket: 'Vardiya',
      turler: ['VARDIYA_ACIK', 'VARDIYA_FARK', 'VARDIYA_DEGISIM', 'VARDIYA_KAPATMA', 'VARDIYA_KARAR', 'PIN_KILIT'],
    },
  ],
  DIGER: [
    { key: 'RAPOR', etiket: 'Günlük rapor', turler: ['GUNLUK_RAPOR'] },
    { key: 'ABONMAN', etiket: 'Abonman', turler: ['ABONMAN_BITIYOR', 'YENI_ABONMAN'] },
    { key: 'UYARI', etiket: 'Uyarılar', turler: ['DOLULUK', 'TERK_EDILMIS', 'YENI_UYELIK'] },
  ],
}

export function bildirimBolumu(tur: BildirimTur): BildirimBolum {
  for (const b of BOLUMLER) {
    for (const f of FILTRELER[b.key]) if (f.turler.indexOf(tur) >= 0) return b.key
  }
  return 'DIGER'
}

/** The types to ask for: one filter, or the whole tab when none (or an unknown one) is picked. */
export function filtreTurleri(bolum: BildirimBolum, filtre: string | null): BildirimTur[] {
  const liste = FILTRELER[bolum]
  for (const f of liste) if (f.key === filtre) return f.turler.slice()
  const hepsi: BildirimTur[] = []
  for (const f of liste) for (const t of f.turler) hepsi.push(t)
  return hepsi
}

/** Unread per tab, from the unread rows taken when the screen opened. */
/** Tümü's group order where it differs from the chips (design B: what needs
 * someone first). Other tabs keep the chip order. */
const GRUP_SIRASI: Partial<Record<BildirimBolum, string[]>> = {
  KAMERA: ['ODEME', 'COZULMEMIS', 'ARIZA', 'GIRIS_CIKIS'],
}

/**
 * Tümü grouped by filter (owner 15.12, "B"): in GRUP_SIRASI (else chip) order, each
 * group keeping the list's order (newest first from the server); empty
 * groups and other tabs' types are left out.
 */
export function tumuGruplari<T extends { tur: BildirimTur }>(
  bolum: BildirimBolum,
  liste: T[],
): { filtre: BildirimFiltre; satirlar: T[] }[] {
  const sira = GRUP_SIRASI[bolum]
  const filtreler = sira
    ? FILTRELER[bolum].slice().sort((a, b) => sira.indexOf(a.key) - sira.indexOf(b.key))
    : FILTRELER[bolum]
  return filtreler
    .map((filtre) => ({ filtre, satirlar: liste.filter((b) => filtre.turler.indexOf(b.tur) >= 0) }))
    .filter((g) => g.satirlar.length > 0)
}

export function bolumSayilari(okunmamis: { tur: BildirimTur }[]): Record<BildirimBolum, number> {
  const s: Record<BildirimBolum, number> = { KAMERA: 0, PERSONEL: 0, DIGER: 0 }
  for (const o of okunmamis) if (gosterilir(o.tur)) s[bildirimBolumu(o.tur)] += 1
  return s
}

/** In some filter. KAMERA_GUNLUK (the camera's daily summary) left every
 * filter in 133 (owner 17.12, Günlük rapor covers it): old rows show nowhere. */
function gosterilir(tur: BildirimTur): boolean {
  for (const b of BOLUMLER) for (const f of FILTRELER[b.key]) if (f.turler.indexOf(tur) >= 0) return true
  return false
}

/** The tab to open on: the newest unread's (rows newest first), else Kamera. */
export function ilkBolum(okunmamis: { tur: BildirimTur }[]): BildirimBolum {
  const ilk = okunmamis.filter((o) => gosterilir(o.tur))[0]
  return ilk ? bildirimBolumu(ilk.tur) : 'KAMERA'
}

// A Turkish plate at the very start of the body, then "—" or "·".
const PLAKA_BASTA = /^(\d{2}[A-ZÇĞİÖŞÜ]{1,3}\d{2,5})\s*[—·]\s*([\s\S]*)$/
// The server writes amounts as "200.00 ₺".
const TUTAR = /(\d+)\.(\d{2}) ₺/g

function tutarlar(metin: string, tl: (kurus: number) => string): string {
  return metin.replace(TUTAR, (_m, lira: string, kurus: string) => tl(Number(lira) * 100 + Number(kurus)))
}

/**
 * What a card shows: the plate in front of the title when the body starts
 * with one, the rest of the body under it, amounts as the app writes them
 * (`tl` is formatTL, passed in so Node can run this file).
 */
export function kartMetni(
  b: { tur: BildirimTur; baslik: string; govde: string | null },
  tl: (kurus: number) => string,
): { plaka: string | null; baslik: string; govde: string | null } {
  if (b.govde === null) return { plaka: null, baslik: tutarlar(b.baslik, tl), govde: null }
  const m = PLAKA_BASTA.exec(b.govde)
  if (!m) return { plaka: null, baslik: tutarlar(b.baslik, tl), govde: tutarlar(b.govde, tl) }
  const plaka = m[1] ?? ''
  const kalan = tutarlar(m[2] ?? '', tl)
  return {
    plaka,
    baslik: `${plaka} · ${tutarlar(b.baslik, tl)}`,
    govde: kalan ? ilkHarfBuyuk(kalan) : null,
  }
}

/** First letter upper case, Turkish İ by hand: Chrome 56 (P2) ignores 'tr-TR'. */
function ilkHarfBuyuk(s: string): string {
  const c = s.charAt(0)
  return (c === 'i' ? 'İ' : c.toUpperCase()) + s.slice(1)
}
