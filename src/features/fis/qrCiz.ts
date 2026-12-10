import qrcode from 'qrcode-generator'

/**
 * 125: the fiş's QR as one SVG path, in module units with a 4-module quiet
 * zone. `OT1:` + 32 hex is all QR-alphanumeric, so it fits version 2 at level
 * M (25 modules, 33 with the quiet zone). Drawn 0.75 mm a module — 6 dots on
 * the P2's 203 dpi head — so about 25 mm square (owner 10.12: the fiş's
 * length is no concern). Each run of dark modules in a row is one rectangle:
 * `M x y h w v1 h -w z`, which keeps the path short and the edges on whole
 * modules (shape-rendering crispEdges). Loaded lazily by the terminal.
 */
export const QR_MODUL_MM = 0.75
const SESSIZ = 4

export interface QrCizim {
  /** Modules per side, quiet zone included (the SVG viewBox). */
  kenar: number
  /** SVG path data of the dark modules. */
  yol: string
}

export function qrCiz(veri: string): QrCizim {
  const q = qrcode(0, 'M')
  q.addData(veri, 'Alphanumeric')
  q.make()
  const n = q.getModuleCount()
  let yol = ''
  for (let y = 0; y < n; y++) {
    let x = 0
    while (x < n) {
      if (!q.isDark(y, x)) {
        x++
        continue
      }
      let w = 1
      while (x + w < n && q.isDark(y, x + w)) w++
      yol += `M${x + SESSIZ} ${y + SESSIZ}h${w}v1h-${w}z`
      x += w
    }
  }
  return { kenar: n + 2 * SESSIZ, yol }
}
