/**
 * Gişe's screen state, remembered while the terminal runs (the main app's
 * useEkranDurumu): back from a ticket lands on the same tab, period, filter
 * and list length. A PIN sign-in (Devral) is a new person, so it starts over:
 * owner 03.12, Çıkanlar opens on "3 gün" every time. Type-only imports, so
 * tests/terminalGiseDurum.check.mjs can run it in Node.
 */
import type { OdemeFiltre } from './giseIslem'
import type { MusteriFiltre } from '../../src/features/gise/musteriTuru'

export type GiseFiltre = 'ICERIDE' | 'CIKAN'
export type GiseDonem = 'BUGUN' | 'UC_GUN'

export const giseDurumu = {
  filtre: 'ICERIDE' as GiseFiltre,
  donem: 'UC_GUN' as GiseDonem,
  odeme: 'TUMU' as OdemeFiltre,
  /** Owner 11.12: customer type, both lists. */
  musteri: 'TUMU' as MusteriFiltre,
  /** 0 until Gise.tsx sets the first page size (ICERIDE_SAYFA). */
  icerdeAdet: 0,
  cikanSayfa: 1,
}

/** Back to how Gişe opens. `ilkAdet` is ICERIDE_SAYFA, passed in. */
export function giseDurumunuSifirla(ilkAdet: number): void {
  giseDurumu.filtre = 'ICERIDE'
  giseDurumu.donem = 'UC_GUN'
  giseDurumu.odeme = 'TUMU'
  giseDurumu.musteri = 'TUMU'
  giseDurumu.icerdeAdet = ilkAdet
  giseDurumu.cikanSayfa = 1
}
