/**
 * Bildirimler on the terminal: the same `notifications` rows as the main
 * app's bell (src/features/bildirim). RLS shows each person their own.
 * Type-only imports (tests/terminalEksik.check.mjs).
 */
import type { Bildirim } from '../../src/lib/types'
import type { Sunucu } from './sunucu'
import type { Yol } from './yol'

export function bildirimler(s: Sunucu): Promise<Bildirim[]> {
  return s.sec<Bildirim>('notifications', 'select=*&order=created_at.desc&limit=100')
}

export async function okunmamisSayisi(s: Sunucu): Promise<number> {
  return (await s.sec<{ id: string }>('notifications', 'select=id&read_at=is.null&limit=100')).length
}

/** "Tümünü okundu say" — every unread row of this person. */
export async function hepsiniOkundu(s: Sunucu, simdiIso: string): Promise<void> {
  await s.guncelle('notifications', 'read_at=is.null', { read_at: simdiIso })
}

const UUID = '([0-9a-f-]{36})'

/** A notification's app link as a terminal screen; null when the terminal has no such screen. */
export function bildirimYolu(link: string | null): Yol | null {
  if (!link) return null
  let m = new RegExp(`^/gise/bilet/${UUID}$`).exec(link)
  if (m) return { ekran: 'bilet', biletId: m[1] } as Yol
  m = new RegExp(`^(?:/yonetim)?/abonman/${UUID}$`).exec(link)
  if (m) return { ekran: 'abonmanDetay', id: m[1] } as Yol
  if (link === '/istisnalar') return { ekran: 'istisnalar' } as Yol
  if (link === '/gise') return { ekran: 'gise' } as Yol
  return null
}
