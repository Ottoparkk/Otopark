/**
 * The main screens: the bottom tabs, per role (AppShell draws them; the
 * check compares the two). Owner 17.12: the notifications bell shows only
 * on these, never on a page opened from one. The terminal keeps its bell on
 * Gişe only (`UstZil`).
 */
export const ANA_EKRANLAR = {
  YONETICI: ['/gise', '/vardiya', '/finans', '/yonetim'],
  PERSONEL: ['/gise', '/vardiya', '/abonman', '/ayarlar'],
} as const

export function anaEkran(yol: string, yonetici: boolean): boolean {
  const temiz = yol.length > 1 ? yol.replace(/\/+$/, '') : yol
  const liste: readonly string[] = yonetici ? ANA_EKRANLAR.YONETICI : ANA_EKRANLAR.PERSONEL
  return liste.indexOf(temiz) >= 0
}
