/**
 * Owner 18.12 (speed first): what the terminal remembers between screens.
 *
 * - `oku` / `yaz`: the last answer of a list or summary, so going back to
 *   Gişe draws it at once and refreshes behind it (the main app's TanStack
 *   Query does the same). Never used for a fee about to be collected: Bilet
 *   always loads fresh.
 * - `paylas`: a request already running (or answered within `tazeMs`) is
 *   shared, so a Gişe card press can start the ticket's read and Bilet uses it.
 *
 * Everything is forgotten when the signed-in person changes (Devral, sign-out):
 * what a Personel sees depends on who they are (067).
 * Pure; tests/terminalOnbellek.check.mjs.
 */

/** Enough for every screen's keys; Çıkanlar search adds one per query. */
const EN_COK = 40

export interface Onbellek {
  oku<T>(anahtar: string): T | undefined
  yaz<T>(anahtar: string, veri: T): void
  paylas<T>(anahtar: string, yap: () => Promise<T>, tazeMs: number): Promise<T>
  /** The signed-in user id (null = nobody); a change forgets everything. */
  sahip(kim: string | null): void
}

export function onbellekKur(simdi: () => number): Onbellek {
  let yanit = new Map<string, unknown>()
  let istek = new Map<string, { p: Promise<unknown>; an: number }>()
  let kim: string | null = null

  return {
    oku<T>(anahtar: string) {
      return yanit.get(anahtar) as T | undefined
    },
    yaz<T>(anahtar: string, veri: T) {
      // Re-inserted last, so the oldest key is first when trimming.
      yanit.delete(anahtar)
      yanit.set(anahtar, veri)
      while (yanit.size > EN_COK) yanit.delete(yanit.keys().next().value as string)
    },
    paylas<T>(anahtar: string, yap: () => Promise<T>, tazeMs: number) {
      const k = istek.get(anahtar)
      if (k && simdi() - k.an <= tazeMs) return k.p as Promise<T>
      const harita = istek
      const p = yap()
      harita.set(anahtar, { p, an: simdi() })
      // A failure is not shared: the next call asks again.
      p.then(undefined, () => {
        const s = harita.get(anahtar)
        if (s && s.p === p) harita.delete(anahtar)
      })
      return p
    },
    sahip(yeni: string | null) {
      if (yeni === kim) return
      kim = yeni
      yanit = new Map()
      istek = new Map()
    },
  }
}

/** The terminal's one memory (main.tsx sets its owner on every render). */
export const onbellek = onbellekKur(() => Date.now())
