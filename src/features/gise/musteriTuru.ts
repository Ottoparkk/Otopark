/**
 * Gişe's customer-type filter (owner 11.12): Tümü (default), Abone, Misafir,
 * Sabit ücretli, Müşteri. Shared by the main app and the terminal.
 *
 * The kinds are the ones Gişe already colours and sorts by (`listeGrubu`,
 * iceride.ts; `misafirTuru`, misafir/liste.ts): an abonman ticket is Abone
 * whatever else it carries; otherwise a misafir price of 0 is Misafir, above
 * 0 Sabit ücretli, none a plain Müşteri.
 *
 * İçeride filters the list it already has (`musteriSuz`). Çıkanlar is paged,
 * so filtering a received page would answer "Misafir among the last 20": its
 * filter goes into the query (`musteriSorgusu`). Both read the same rule;
 * tests/musteriTuru.check.mjs proves they agree.
 *
 * Import-free so that check runs it under Node.
 */

export type MusteriFiltre = 'TUMU' | 'ABONE' | 'MISAFIR' | 'SABIT' | 'MUSTERI'
export type MusteriTuru = Exclude<MusteriFiltre, 'TUMU'>

/** `etiket` is the menu's name; `kisa` the trigger's (owner 17.12, design
 *  "A": the trigger sits on the İçeride / Çıkanlar row, ~90 px at 360). */
export const MUSTERI_FILTRELERI: { deger: MusteriFiltre; etiket: string; kisa: string }[] = [
  { deger: 'TUMU', etiket: 'Tümü', kisa: 'Tümü' },
  { deger: 'ABONE', etiket: 'Abone', kisa: 'Abone' },
  { deger: 'MISAFIR', etiket: 'Misafir', kisa: 'Misafir' },
  { deger: 'SABIT', etiket: 'Sabit ücretli', kisa: 'Sabit' },
  { deger: 'MUSTERI', etiket: 'Müşteri', kisa: 'Müşteri' },
]

type Turlu = { abonman_id?: string | null; misafir_kurus?: number | null }

export function musteriTuru(b: Turlu): MusteriTuru {
  if (b.abonman_id) return 'ABONE'
  const m = b.misafir_kurus ?? null
  if (m === null) return 'MUSTERI'
  return m === 0 ? 'MISAFIR' : 'SABIT'
}

/** A copy of `liste` with only `filtre`'s kind, order kept. */
export function musteriSuz<T extends Turlu>(liste: readonly T[], filtre: MusteriFiltre): T[] {
  return filtre === 'TUMU' ? liste.slice() : liste.filter((b) => musteriTuru(b) === filtre)
}

/** One PostgREST condition: [operator, column, value]. `not_is` is
 *  `.not(col, 'is', null)`. */
export type MusteriKosulu =
  | ['is' | 'not_is', 'abonman_id' | 'misafir_kurus', null]
  | ['eq' | 'gt', 'misafir_kurus', number]

/** The same rule as `musteriTuru`, as conditions on `biletler`. */
export function musteriSorgusu(filtre: MusteriFiltre): MusteriKosulu[] {
  switch (filtre) {
    case 'TUMU':
      return []
    case 'ABONE':
      return [['not_is', 'abonman_id', null]]
    case 'MISAFIR':
      return [['is', 'abonman_id', null], ['eq', 'misafir_kurus', 0]]
    case 'SABIT':
      return [['is', 'abonman_id', null], ['gt', 'misafir_kurus', 0]]
    case 'MUSTERI':
      return [['is', 'abonman_id', null], ['is', 'misafir_kurus', null]]
  }
}

/** The terminal's form of `musteriSorgusu`: PostgREST query parameters,
 *  each starting with '&' ('' for Tümü). */
export function musteriParametreleri(filtre: MusteriFiltre): string {
  return musteriSorgusu(filtre)
    .map(([op, kolon, deger]) => `&${kolon}=${op === 'not_is' ? 'not.is' : op}.${deger === null ? 'null' : deger}`)
    .join('')
}
