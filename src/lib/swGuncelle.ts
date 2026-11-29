/**
 * The app's own update check (owner 29.11). A browser only looks for a new
 * service worker when the app is opened, so a phone or a gate screen left
 * open for days never showed "Yeni sürüm hazır". This asks every 30 minutes
 * and whenever the app comes back to the screen. Finding a new version only
 * raises the banner; nothing reloads until someone taps Güncelle.
 *
 * Pure, `import type` only (Node check: `node tests/swGuncelle.check.mjs`):
 * the clock, timers, document and online test are passed in.
 */

export const KONTROL_ARALIGI_MS = 30 * 60 * 1000
/** Two asks never closer than this — switching apps fires visibility often. */
const EN_AZ_ARA_MS = 60 * 1000

interface Kayit {
  installing: unknown
  update: () => Promise<unknown>
}

interface Ortam {
  simdi: () => number
  setInterval: (fn: () => void, ms: number) => unknown
  clearInterval: (id: never) => void
  belge: {
    visibilityState: string
    addEventListener: (ad: 'visibilitychange', fn: () => void) => void
    removeEventListener: (ad: 'visibilitychange', fn: () => void) => void
  }
  cevrimici: () => boolean
}

/** Starts the checks; returns what stops them. No registration → nothing. */
export function swGuncellemeKur(r: Kayit | undefined, o: Ortam): () => void {
  if (!r) return () => {}
  let son = o.simdi()

  const sor = () => {
    if (r.installing || !o.cevrimici()) return
    if (o.simdi() - son < EN_AZ_ARA_MS) return
    son = o.simdi()
    // A dropped connection mid-ask is not worth an error; the next ask retries.
    r.update().catch(() => {})
  }
  const gorundu = () => {
    if (o.belge.visibilityState === 'visible') sor()
  }

  const id = o.setInterval(sor, KONTROL_ARALIGI_MS)
  o.belge.addEventListener('visibilitychange', gorundu)
  return () => {
    o.clearInterval(id as never)
    o.belge.removeEventListener('visibilitychange', gorundu)
  }
}
