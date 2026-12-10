/**
 * 125 (owner 10.12): the terminal's "Fiş okut" — the text a QR gave → the
 * ticket to open. Only our `OT1:` code goes to the server (`bilet_qr_ac`);
 * any other QR is "yabanci" and the camera keeps looking. Not found and not
 * visible get the same answer from the server. Type-only imports; `qrKodu`
 * comes in as an argument (tests/terminalQr.check.mjs).
 */
import type { qrKodu as QrKodu } from '../../src/features/fis/qrKod'
import type { Sunucu } from './sunucu'

export type QrSonuc = { tur: 'bilet'; id: string } | { tur: 'yabanci' } | { tur: 'yok' }

export async function qrAc(s: Pick<Sunucu, 'rpc'>, metin: string, qrKodu: typeof QrKodu): Promise<QrSonuc> {
  const kod = qrKodu(metin)
  if (!kod) return { tur: 'yabanci' }
  const id = await s.rpc<string | null>('bilet_qr_ac', { p_kod: kod })
  return id ? { tur: 'bilet', id } : { tur: 'yok' }
}
