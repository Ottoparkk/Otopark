/**
 * Opening the live camera for "Fiş okut" (owner 27.12: it sometimes landed on
 * the photo app). One failed try used to be the end; the photo app (Okut) or
 * the last stream can still hold the camera for a moment. So: ask again after
 * growing waits, treat a stream without a picture as not open, and say why
 * when it really does not open. Type-only file, no DOM
 * (tests/terminalKamera.check.mjs).
 */

/** Waits between the tries, ms (4 s in all). */
export const BEKLEMELER = [400, 800, 1200, 1600]
/** A camera that never answers; long enough to press "İzin ver". */
export const SURE_SINIRI = 12000

export type KameraSonucu = 'ACIK' | 'IZIN_YOK' | 'KAMERA_YOK' | 'OKUYUCU_YOK' | 'IPTAL'

export interface Akis {
  getTracks: () => { stop: () => void }[]
}

export interface KameraOrtami<T extends Akis> {
  /** getUserMedia's `video` part; `true` = any camera. */
  iste: (secim: MediaTrackConstraints | true) => Promise<T>
  /** Puts the stream on screen; rejects when no picture comes, or with `OkuyucuYok`. */
  oynat: (akis: T) => Promise<unknown>
  bekle: (ms: number) => Promise<unknown>
  /** Is the screen still waiting for this camera? */
  acik: () => boolean
}

const ARKA: MediaTrackConstraints = { facingMode: { ideal: 'environment' }, width: { ideal: 1280 } }
// Chrome 56 still uses the older names.
const IZIN = ['NotAllowedError', 'PermissionDeniedError', 'SecurityError']
const KOSUL = ['OverconstrainedError', 'ConstraintNotSatisfiedError']

export function akisiKapat(akis: Akis) {
  akis.getTracks().forEach((t) => t.stop())
}

export async function kameraAc<T extends Akis>(ortam: KameraOrtami<T>): Promise<KameraSonucu> {
  let secim: MediaTrackConstraints | true = ARKA
  for (let i = 0; ; i++) {
    let akis: T | null = null
    try {
      const istek = Promise.resolve(ortam.iste(secim))
      akis = await Promise.race([istek, ortam.bekle(SURE_SINIRI).then(() => null)])
      if (!akis) {
        // No second request over an open permission question. A stream that
        // still comes would hold the camera for nobody.
        istek.then(akisiKapat, () => undefined)
        return ortam.acik() ? 'KAMERA_YOK' : 'IPTAL'
      }
      if (!ortam.acik()) {
        akisiKapat(akis)
        return 'IPTAL'
      }
      await ortam.oynat(akis)
      return 'ACIK'
    } catch (e) {
      if (akis) akisiKapat(akis)
      if (!ortam.acik()) return 'IPTAL'
      const ad = (e as Error).name
      if (ad === 'OkuyucuYok') return 'OKUYUCU_YOK'
      if (IZIN.indexOf(ad) >= 0) return 'IZIN_YOK'
      if (KOSUL.indexOf(ad) >= 0) secim = true
    }
    const ara = BEKLEMELER[i]
    if (ara === undefined) return 'KAMERA_YOK'
    await ortam.bekle(ara)
    if (!ortam.acik()) return 'IPTAL'
  }
}
