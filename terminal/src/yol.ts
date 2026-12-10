/**
 * The terminal's screens as hash routes (spec 2026-11-28: no router library,
 * no 404 trick for deep links). Pure (tests/terminalYol.check.mjs).
 */

export type Yol =
  | { ekran: 'kurulum' }
  | { ekran: 'pin' }
  | { ekran: 'gise' }
  | { ekran: 'giris' }
  // Okut (owner 09.12): photo → plate → ticket.
  | { ekran: 'okut' }
  // Fiş okut (125, owner 10.12): the Giriş fişi's QR → its ticket.
  | { ekran: 'fisOkut' }
  | { ekran: 'fis'; biletId: string }
  // Whole terminal (owner 28.11): the rest of the Personel app.
  | { ekran: 'kayip' }
  | { ekran: 'istisnalar' }
  | { ekran: 'abonman' }
  | { ekran: 'profil' }
  | { ekran: 'bildirimler' }
  | { ekran: 'kasaSayimi' }
  | { ekran: 'cfis'; biletId: string }
  | { ekran: 'bilet'; biletId: string }
  | { ekran: 'abonmanDetay'; id: string }
  // Rapor (owner 06.12): Personel's 21:00 day (none = today) and the pen's
  // correction, which carries its day like the main app's ?gun=.
  | { ekran: 'rapor'; gun?: string }
  | { ekran: 'sayimDuzelt'; id: string; gun: string }

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const GUN = /^\d{4}-\d{2}-\d{2}$/
const TEK = ['kurulum', 'pin', 'gise', 'giris', 'okut', 'fisOkut', 'kayip', 'istisnalar', 'abonman', 'profil', 'bildirimler', 'kasaSayimi', 'rapor'] as const

/** '#/fis/<uuid>' → {ekran:'fis', biletId}; anything unknown → null. */
export function yolOku(hash: string): Yol | null {
  const parca = hash.replace(/^#\/?/, '').split('/')
  const [ad, id, fazla] = parca
  if (ad === 'duzelt') {
    return parca.length === 3 && id && UUID.test(id) && fazla && GUN.test(fazla)
      ? { ekran: 'sayimDuzelt', id, gun: fazla }
      : null
  }
  if (fazla !== undefined) return null
  if (ad === 'rapor' && id !== undefined) return GUN.test(id) ? { ekran: 'rapor', gun: id } : null
  if (ad === 'fis') return id && UUID.test(id) ? { ekran: 'fis', biletId: id } : null
  if (ad === 'cfis') return id && UUID.test(id) ? { ekran: 'cfis', biletId: id } : null
  if (ad === 'bilet') return id && UUID.test(id) ? { ekran: 'bilet', biletId: id } : null
  if (ad === 'abonman' && id !== undefined) return UUID.test(id) ? { ekran: 'abonmanDetay', id } : null
  if (id !== undefined) return null
  const tek = TEK.find((t) => t === ad)
  return tek ? { ekran: tek } : null
}

export function yolYaz(y: Yol): string {
  switch (y.ekran) {
    case 'fis':
    case 'cfis':
    case 'bilet':
      return `#/${y.ekran}/${y.biletId}`
    case 'abonmanDetay':
      return `#/abonman/${y.id}`
    case 'rapor':
      return y.gun ? `#/rapor/${y.gun}` : '#/rapor'
    case 'sayimDuzelt':
      return `#/duzelt/${y.id}/${y.gun}`
    default:
      return `#/${y.ekran}`
  }
}

/**
 * The screen to show. Not yet a terminal → Kurulum. Nobody signed in → PIN.
 * Signed in → the asked screen (PIN there means Devral), else Gişe; Kurulum
 * is never shown to a signed-in device.
 */
export function acilisYolu(terminalVar: boolean, oturumVar: boolean, istenen: Yol | null): Yol {
  if (!terminalVar) return { ekran: 'kurulum' }
  if (!oturumVar) return { ekran: 'pin' }
  if (!istenen || istenen.ekran === 'kurulum') return { ekran: 'gise' }
  return istenen
}
