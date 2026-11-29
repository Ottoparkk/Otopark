/**
 * Koyu mod, per device (the main app's Profil → Görünüm). The page reads
 * `data-theme` on <html>; stil.css carries the dark tokens.
 */
import type { Depo } from './sunucu'

export type Tema = 'light' | 'dark'
export const TEMA_ANAHTARI = 'op.terminal.tema'

export function temaOku(depo: Pick<Depo, 'getItem'> | null): Tema {
  try {
    return depo && depo.getItem(TEMA_ANAHTARI) === 'dark' ? 'dark' : 'light'
  } catch (e) {
    return 'light'
  }
}

export function temaYaz(depo: Pick<Depo, 'setItem'> | null, t: Tema): void {
  try {
    if (depo) depo.setItem(TEMA_ANAHTARI, t)
  } catch (e) {
    // A locked-down browser: the choice lasts until reload.
  }
}

/** Puts the theme on <html> (browser only; never called by the Node check). */
export function temaUygula(t: Tema): void {
  document.documentElement.setAttribute('data-theme', t)
}
