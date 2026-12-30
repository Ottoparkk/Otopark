// 139 (owner 30.12): an abonman whose end date has passed stays an abonman
// until it pays or is cancelled; the screens only warn. One rule and one
// wording for both apps. Type-only imports: tests/abonmanDoldu.check.mjs runs
// this file in Node, so the Istanbul day comes in as an argument.
import type { Abonman, Bilet } from '../../lib/types'

export const DOLDU_ETIKET = 'Abonman doldu'

/** Abonman id → end date, only the ones whose date has passed. */
export type DolanHaritasi = ReadonlyMap<string, string>

export function dolanHaritasi(satirlar: readonly Pick<Abonman, 'id' | 'bitis'>[]): DolanHaritasi {
  return new Map(satirlar.map((a): [string, string] => [a.id, a.bitis]))
}

/** The last day is still paid for. Both 'YYYY-MM-DD'. */
export function dolduMu(bitis: string, gun: string): boolean {
  return bitis < gun
}

/**
 * The end date when this ticket's abonman had run out — on the exit's own day
 * for a closed ticket, today for one inside — else null.
 */
export function biletDoldu(
  b: Pick<Bilet, 'abonman_id'> & { cikis_at?: string | null },
  dolanlar: DolanHaritasi | null | undefined,
  istanbulGun: (d?: Date) => string,
): string | null {
  const bitis = b.abonman_id && dolanlar ? dolanlar.get(b.abonman_id) : undefined
  if (!bitis) return null
  return dolduMu(bitis, b.cikis_at ? istanbulGun(new Date(b.cikis_at)) : istanbulGun()) ? bitis : null
}

/** The line under the fee on Tahsilat. */
export function abonmanCikisMetni(doldu: boolean, yikama: boolean): string {
  return `${doldu ? DOLDU_ETIKET : 'Abonman'} — ${yikama ? 'otopark ücretsiz, oto yıkama alınır' : 'ücretsiz çıkış'}`
}
