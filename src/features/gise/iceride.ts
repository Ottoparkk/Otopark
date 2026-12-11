/**
 * How much of the İçeride list is drawn.
 *
 * Owner, 2026-11-22: on a slow device (the P2, Chrome 119, 1 GB) creating
 * every row was the biggest cost of opening Gişe, so the list opens with the
 * first 25 cars and "Daha fazla göster" adds 25 at a time.
 *
 * Two rules keep it from hiding a car:
 * - Nothing goes silently: `kalan` is how many are behind the button and
 *   `kalanUzun` how many of THOSE are long-stayers. The list is newest first
 *   (acik_bilet_ara, 052), so the cars a cut hides are exactly the oldest —
 *   the possibly-abandoned ones the button must name.
 * - A search is never cut: once anything is typed, every match is drawn, so
 *   finding a car never depends on the button.
 *
 * Pure and import-free so tests/iceride.check.mjs can run it under Node; the
 * long-stay rule (`uzunKalan`, src/lib/bilet.ts) is passed in.
 */
export const ICERIDE_SAYFA = 25

export function icerideGorunen<T>(
  liste: readonly T[],
  adet: number,
  aramaVar: boolean,
  uzunMu: (b: T) => boolean,
): { gorunen: T[]; kalan: number; kalanUzun: number } {
  if (aramaVar || liste.length <= adet) {
    return { gorunen: liste.slice(), kalan: 0, kalanUzun: 0 }
  }
  const gizli = liste.slice(adet)
  return {
    gorunen: liste.slice(0, adet),
    kalan: gizli.length,
    kalanUzun: gizli.filter(uzunMu).length,
  }
}

/**
 * The Gişe lists' groups (owner 02.12): 1 = normal and Sabit ücretli
 * together, always on top; 2 = Misafir (a guest with a 0 ₺ price); 3 =
 * Abonman. The server's `liste_sirasi` (107) is the same rule, for the paged
 * Çıkanlar list.
 */
export function listeGrubu(b: { abonman_id?: string | null; misafir_kurus?: number | null }): 1 | 2 | 3 {
  if (b.abonman_id) return 3
  return b.misafir_kurus === 0 ? 2 : 1
}

/**
 * A copy sorted by group, then by `tarih` newest first (a missing date last
 * in its group), then by id descending, like the server's `id desc` tie-break.
 */
export function grupluSirala<T extends { id: string; abonman_id?: string | null; misafir_kurus?: number | null }>(
  liste: readonly T[],
  tarih: (b: T) => string | null | undefined,
): T[] {
  const zaman = (b: T) => {
    const t = tarih(b)
    return t ? Date.parse(t) : Number.NEGATIVE_INFINITY
  }
  return [...liste].sort(
    (x, y) =>
      listeGrubu(x) - listeGrubu(y) ||
      zaman(y) - zaman(x) ||
      (x.id < y.id ? 1 : x.id > y.id ? -1 : 0),
  )
}

/**
 * The Çıkanlar order (owner 10.12) for a list that arrives whole, not paged:
 * Rapor's "Çıkan araçlar" (gun_raporu / vardiya_raporu, 126). Same groups,
 * newest exit first — what Gişe's paged list gets from `liste_sirasi`.
 */
export function cikanSirala<T extends { id: string; cikis_at: string | null; abonman_id?: string | null; misafir_kurus?: number | null }>(
  liste: readonly T[],
): T[] {
  return grupluSirala(liste, (b) => b.cikis_at)
}

/**
 * 077 H: "İçeride görüldü 14:35" — the single-gate bridge last saw this
 * open-ticket car moving inside the yard (`iceride_goruldu_at`). Null when it
 * never did, or before 077 ran (the field is then absent). The clock format
 * is passed in (formatSaat: Istanbul time) so Node can check this file.
 */
export function icerideGorulduMetni(
  bilet: { iceride_goruldu_at?: string | null },
  saat: (iso: string) => string,
): string | null {
  return bilet.iceride_goruldu_at ? `İçeride görüldü ${saat(bilet.iceride_goruldu_at)}` : null
}
