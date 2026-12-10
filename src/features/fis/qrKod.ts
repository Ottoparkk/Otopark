/**
 * 125 (owner 10.12): the Giriş fişi's QR holds only `OT1:` + 32 upper-case
 * hex (from `giris_fisi_qr`). Plain text, never a URL: a stranger's phone
 * shows the text and nothing opens. Scanners accept only this shape — any
 * other QR is ignored and never sent to the server. No imports (Node check:
 * tests/terminalQr.check.mjs).
 */
const KOD = /^OT1:[0-9A-F]{32}$/

/** The cleaned code, or null when the text is not one of ours. */
export function qrKodu(metin: unknown): string | null {
  if (typeof metin !== 'string') return null
  const k = metin.trim().toUpperCase()
  return KOD.test(k) ? k : null
}
