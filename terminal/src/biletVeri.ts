import { normalizePlaka, plakaGecerli } from '../../src/lib/plaka'
import type { KartCikisi } from '../../src/features/istisna/cikisSaati'
import * as G from './giseIslem'
import { kartCikisOnizle } from './istisnaIslem'
import { biletYukle, type BiletYuk } from './biletYukle'
import { onbellek } from './onbellek'
import type { Sunucu } from './sunucu'

const API = { ...G, kartCikisOnizle }
const PLAKA = { normalizePlaka, plakaGecerli }
/** A read started by a card press is reused if Bilet mounts within this. */
const TAZE_MS = 2000

/**
 * The ticket screen's data. Only its FIRST load may take the read a Gişe card
 * press started (`ilk`, under 2 s old); every later load (the 30 s refresh,
 * after collecting, after a change) asks the server again. The card sheet
 * (100) always asks again, since its fee is the card's.
 */
export function biletVerisi(s: Sunucu, id: string, kart: KartCikisi | null, ilk: boolean): Promise<BiletYuk> {
  if (kart || !ilk) return biletYukle(API, s, id, kart, PLAKA)
  return onbellek.paylas('bilet:' + id, () => biletYukle(API, s, id, null, PLAKA), TAZE_MS)
}

/** Owner 18.12: a Gişe card press starts the read ~100–200 ms before the tap ends. */
export function biletOnYukle(s: Sunucu, id: string): void {
  onbellek.paylas('bilet:' + id, () => biletYukle(API, s, id, null, PLAKA), TAZE_MS).then(undefined, () => undefined)
}
