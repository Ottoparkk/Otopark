/**
 * Where tapping a notification goes.
 *
 * Bilet iptali moved from Finans › Onay to Sorunlu olaylar (owner 02.12,
 * 108). Requests written before 108 still carry `/finans/onay` and rows
 * cannot be rewritten, so those taps are sent to the new screen. A
 * collection's `/finans/onay` (ONAY_BEKLIYOR) stays where it is.
 *
 * No runtime imports (tests/sorunlu.check.mjs imports this file directly).
 */
export function bildirimLinki(tur: string, link: string): string {
  if (tur === 'BILET_IPTAL_TALEBI' && link === '/finans/onay') return '/sorunlu'
  // 123/124: a Personel's count or correction waits in Sorunlu olaylar; its
  // decision lands on Rapor, on the counted day when the link carries it
  // (after 21:00 that day is "Dün", not "Bugün"). Anything else: Bugün.
  if (tur === 'KASA_SAYIM') return '/sorunlu'
  if (tur === 'KASA_SAYIM_KARAR') {
    return /^\/vardiya\?gun=\d{4}-\d{2}-\d{2}$/.test(link) ? link : '/vardiya'
  }
  return link
}
