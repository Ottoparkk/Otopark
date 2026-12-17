import type { KullaniciDurum, Rol } from '../../lib/types'

/**
 * Yönetim › Personel (owner 17.12, "A's list with B's menu", after Square and
 * Shopify): a plain list grouped by role, and one bottom menu per person.
 * This file decides what that menu offers; the server refuses the same things
 * (132, PASS 247), so hiding a row is never the only guard.
 *
 * - yourself: pay and your own name (role and delete are never self-served);
 * - another Yönetici: no name change (132);
 * - a name + PIN worker (`pin_personeli`): never Rol, they cannot sign in.
 */
export type Eylem = 'ODEMELER' | 'ISIM' | 'PIN' | 'SAAT' | 'ROL' | 'SIL' | 'GERI_VER'

export type EylemKisi = {
  id: string
  ad_soyad: string
  rol: Rol | null
  durum: KullaniciDurum
  pin_personeli: boolean
}

export function eylemler(k: EylemKisi, ben: boolean): Eylem[] {
  if (k.durum === 'DISABLED') return ben ? ['ODEMELER'] : ['ODEMELER', 'GERI_VER']
  const personel = k.rol === 'PERSONEL'
  const e: Eylem[] = ['ODEMELER']
  if (ben || k.rol !== 'YONETICI') e.push('ISIM')
  if (personel) e.push('PIN', 'SAAT')
  if (!ben && !k.pin_personeli) e.push('ROL')
  if (!ben) e.push('SIL')
  return e
}

export type Grup<T> = { etiket: string; kisiler: T[] }

/** Active people by role, then the deleted ones; each by name; empty groups dropped. */
export function gruplar<T extends EylemKisi>(liste: T[]): Grup<T>[] {
  const ada = (a: T, b: T) => a.ad_soyad.localeCompare(b.ad_soyad, 'tr')
  const aktif = liste.filter((k) => k.durum === 'ACTIVE')
  return [
    { etiket: 'Yönetici', kisiler: aktif.filter((k) => k.rol === 'YONETICI').sort(ada) },
    { etiket: 'Personel', kisiler: aktif.filter((k) => k.rol !== 'YONETICI').sort(ada) },
    { etiket: 'Silinen', kisiler: liste.filter((k) => k.durum === 'DISABLED').sort(ada) },
  ].filter((g) => g.kisiler.length > 0)
}

export function basHarf(ad: string): string {
  const parcalar = ad.trim().split(/\s+/).filter(Boolean)
  const ilk = parcalar[0]?.[0]
  if (!ilk) return '?'
  const son = parcalar.length > 1 ? (parcalar[parcalar.length - 1]?.[0] ?? '') : ''
  return (ilk + son).toLocaleUpperCase('tr')
}
