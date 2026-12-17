/**
 * Scroll memory for the hash routes (owner 03.12): back from a ticket lands
 * where Gişe's list was, as the main app's useKaydirmaHafizasi does.
 *
 * Hash routes have no history keys, so a stack of the screens left behind
 * stands in for them: going A → B → A (the Gişe button or the hardware back)
 * puts A back where it was; any other arrival is a new visit, from the top.
 * Pure, so tests/terminalKaydirma.check.mjs can run it in Node.
 */
export interface KaydirmaKaydi {
  hash: string
  y: number
}

export const BOS_YIGIN: readonly KaydirmaKaydi[] = []
const EN_FAZLA = 20

/**
 * Leaving `eski` (scrolled to `eskiY`) for `yeni`. `hedef` is where `yeni`
 * should scroll to; the same screen again (the Gişe tab on Gişe) goes to
 * the top, as it always did. `geri`: a return to the screen just left
 * (owner 18.12: only a new page fades in).
 */
export function kaydirmaGecisi(
  yigin: readonly KaydirmaKaydi[],
  eski: string,
  eskiY: number,
  yeni: string,
): { yigin: KaydirmaKaydi[]; hedef: number; geri: boolean } {
  if (yeni === eski) return { yigin: yigin.slice(), hedef: 0, geri: false }
  const son = yigin[yigin.length - 1]
  if (son && son.hash === yeni) return { yigin: yigin.slice(0, -1), hedef: son.y, geri: true }
  // Reached some other way while it was still on the stack: a new visit, and
  // what was above it is stale.
  const i = yigin.findIndex((k) => k.hash === yeni)
  if (i >= 0) return { yigin: yigin.slice(0, i), hedef: 0, geri: false }
  return { yigin: yigin.concat([{ hash: eski, y: Math.max(0, Math.round(eskiY)) }]).slice(-EN_FAZLA), hedef: 0, geri: false }
}
