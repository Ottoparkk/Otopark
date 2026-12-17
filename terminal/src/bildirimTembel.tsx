import { tembelEkran } from './tembel'
import type { EkranOzellik } from './main'

/**
 * 15.12: Bildirimler (tabs, filters, icon cards) is its own chunk, loaded when
 * the screen opens (tembel.tsx).
 */
export const BildirimlerTembel = tembelEkran<EkranOzellik>('Bildirimler', () =>
  import('./ekranlar/Bildirimler').then((m) => m.Bildirimler),
)
