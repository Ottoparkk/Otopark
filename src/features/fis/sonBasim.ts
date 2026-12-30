/** "14:05 · 2 kez" from a ticket's prints (oldest first); null when that fiş was never printed. */
export function sonBasim(
  basimlar: { tur: 'GIRIS' | 'CIKIS'; created_at: string }[],
  tur: 'GIRIS' | 'CIKIS',
  saat: (iso: string) => string,
): string | null {
  const bu = basimlar.filter((b) => b.tur === tur)
  const son = bu[bu.length - 1]
  return son ? `${saat(son.created_at)} · ${bu.length} kez` : null
}
