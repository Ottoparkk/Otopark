import type { Sunucu } from './sunucu'
import type { Bilet } from '../../src/lib/types'
import type { KartCikisi, KartCikisOnizleme } from '../../src/features/istisna/cikisSaati'
import type { PlakaAraclari } from './giseIslem'

/**
 * What the ticket screen (Bilet / Tahsilat) needs, in ONE round trip (owner
 * 18.12, speed): every request leaves together with the ticket's own read,
 * instead of after it. What depends on the ticket's state (open, closed) is
 * picked when it arrives; a lookup the state does not need is ignored.
 * Type-only imports; the calls come in through `api`
 * (tests/terminalOnbellek.check.mjs).
 */
export interface BiletApi {
  biletAl(s: Sunucu, id: string): Promise<Bilet>
  ucretOnizle(s: Sunucu, id: string): Promise<number>
  yikamaUcreti(s: Sunucu): Promise<number | null>
  buyukYikamaUcreti(s: Sunucu): Promise<number | null>
  ticariUcreti(s: Sunucu): Promise<number | null>
  vardiyamId(s: Sunucu): Promise<string | null>
  fisBasimlari(s: Sunucu, id: string): Promise<{ tur: 'GIRIS' | 'CIKIS'; created_at: string }[]>
  adlar(s: Sunucu): Promise<Map<string, string>>
  kartCikisOnizle(s: Sunucu, istisnaId: string, plaka: string, a: PlakaAraclari): Promise<KartCikisOnizleme[]>
}

export interface BiletYuk {
  bilet: Bilet
  ucret: number | null
  yikamaTarife: number | null
  /** 113: Büyük oto yıkama price; null = not offered. */
  buyukYikamaTarife: number | null
  ticariTarife: number | null
  vardiyam: string | null
  fisler: { tur: 'GIRIS' | 'CIKIS'; created_at: string }[]
  adlar: Map<string, string>
  /** 100: the card's row (card time + fee then); null = no longer valid. */
  kartSatir: KartCikisOnizleme | null
}

// The extras never block the ticket: a failed name or price lookup shows less, not nothing.
function sessiz<T>(p: Promise<T>, yedek: T): Promise<T> {
  return p.then(
    (v) => v,
    () => yedek,
  )
}

/** Started before we know it is needed: its failure must not be "unhandled". */
function erken<T>(p: Promise<T>): Promise<T> {
  p.then(undefined, () => undefined)
  return p
}

export async function biletYukle(
  api: BiletApi,
  s: Sunucu,
  id: string,
  kart: KartCikisi | null,
  plaka: PlakaAraclari,
): Promise<BiletYuk> {
  const biletP = api.biletAl(s, id)
  // 100: in the card's sheet the fee is the card's (card time), re-checked each load.
  const kartP = kart ? erken(api.kartCikisOnizle(s, kart.istisnaId, kart.plaka, plaka)) : null
  const ucretP = kart ? null : erken(api.ucretOnizle(s, id))
  const yikamaP = erken(api.yikamaUcreti(s))
  // 113 / 093: a failed lookup only hides the Büyük oto yıkama / Ticari switch.
  const buyukP = sessiz(api.buyukYikamaUcreti(s), null)
  const ticariP = sessiz(api.ticariUcreti(s), null)
  const fislerP = sessiz(api.fisBasimlari(s, id), [])
  const adlarP = sessiz(api.adlar(s), new Map<string, string>())

  const bilet = await biletP
  const acik = bilet.durum === 'ACIK'
  // 114: a closed ticket's Çıkışı düzelt offers the tarife's prices too — quietly.
  const kapali = bilet.durum === 'KAPALI'
  const kartSatir =
    acik && kartP ? await kartP.then((r) => (r.length === 1 && r[0] && r[0].bilet_id === id ? r[0] : null)) : null
  const [ucret, yikamaTarife, buyukYikamaTarife, ticariTarife, vardiyam, fisler, adlar] = await Promise.all([
    acik ? (kart ? Promise.resolve(kartSatir ? kartSatir.ucret_kurus : null) : (ucretP as Promise<number>)) : Promise.resolve(null),
    acik ? yikamaP : kapali ? sessiz(yikamaP, null) : Promise.resolve(null),
    acik || kapali ? buyukP : Promise.resolve(null),
    acik || kapali ? ticariP : Promise.resolve(null),
    acik ? Promise.resolve(null) : api.vardiyamId(s),
    fislerP,
    adlarP,
  ])
  return { bilet, ucret, yikamaTarife, buyukYikamaTarife, ticariTarife, vardiyam, fisler, adlar, kartSatir }
}
