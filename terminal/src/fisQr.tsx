import type { QrCizim } from '../../src/features/fis/qrCiz'

/**
 * 125 (owner 10.12): the Giriş fişi's QR on the P2. The drawer (with its
 * encoder) is a separate chunk, loaded when a fiş screen opens and awaited
 * before the paper is put on the page, so Gişe's start bundle does not grow
 * (tests/terminalDerleme.check.mjs keeps its own limit for it).
 */
let ciz: ((veri: string) => QrCizim) | null = null
let modulMm = 0.75
let yukleme: Promise<void> | null = null

export function qrCiziciYukle(): Promise<void> {
  if (!yukleme) {
    yukleme = import('../../src/features/fis/qrCiz').then(
      (m) => {
        ciz = m.qrCiz
        modulMm = m.QR_MODUL_MM
      },
      () => {
        // Offline or a failed chunk: the fiş prints without a QR; try again next time.
        yukleme = null
      },
    )
  }
  return yukleme
}

export function FisQr({ veri }: { veri: string }) {
  if (!ciz) return null
  const c = ciz(veri)
  const mm = `${c.kenar * modulMm}mm`
  return (
    <svg class="fis-qr" viewBox={`0 0 ${c.kenar} ${c.kenar}`} width={mm} height={mm} shape-rendering="crispEdges" aria-hidden="true">
      <path d={c.yol} fill="currentColor" />
    </svg>
  )
}
