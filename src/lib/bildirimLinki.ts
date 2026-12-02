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
  return link
}
