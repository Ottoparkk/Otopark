import type { KasaHareketi, OdemeYontemi, Tahsilat } from '../../lib/types'
import type { KimSatiri } from '../../lib/kimYapti'

/**
 * The kasa ledger: approved collections and hand-made kasa entries as one
 * list, newest first. Kasa shows all of it; Finans its last five (owner
 * 10.12). One module so the two screens cannot disagree about a row.
 *
 * Row layout (owner 10.12, "A2"): rows grouped under one header per day; the
 * plate is a ticket row's title, the person (or category) the grey line, the
 * method sits under the amount.
 *
 * Type-only imports (tests/kasaDefteri.check.mjs runs it in Node): the name
 * and day helpers come in as `araclar`.
 */

/** What a row is: picks its icon. */
export type SatirTuru = 'BILET' | 'ABONMAN' | 'GIDER' | 'GELIR'

/** One list row, whatever produced it. */
export type KasaSatiri = {
  id: string
  /** Only a hand-made row can be deleted; null on a collection or a plan. */
  kasaId: string | null
  gun: string
  /** created_at: orders rows within a day. '' on a planned row. */
  zaman: string
  tutar: number
  tur: SatirTuru
  /** The plate on a collection (when known), else the entry's description. */
  baslik: string
  /** The grey line: who collected it, or the category / repeat day. */
  ikinci: string | null
  /** Under the amount, in the method's colour. Optional on a kasa entry. */
  yontem: OdemeYontemi | null
  /** The collection's own note (Peşin ödeme…), for the detail sheet. */
  not: string | null
  duzenli: boolean
  /** Not written yet — projected from a rule, so it is not money that moved. */
  planlanan: boolean
  /** 063: who collected / approved / entered it. Empty on a planned row. */
  kisiler: KimSatiri[]
  /** Owner 17.12 ("A"): a ticket row's camera photos for the detail sheet;
   *  null when it has none (or is not a ticket). */
  fotolar: KasaFotolari | null
  /** The ticket's entry and exit time (the photos' captions, "İçeride"). */
  saatler: { giris: string; cikis: string | null } | null
}

export type KasaFotolari = {
  giris_foto: string | null
  cikis_foto: string | null
  giris_yakin: string | null
  cikis_yakin: string | null
}

export type DefterAraclari = {
  adCoz: (id: string | null | undefined, adlar: Map<string, string>) => string | null
  kaydedenSatiri: (ad: string | null, duzenli: boolean) => KimSatiri | null
  tahsilatKisileri: (t: {
    tutar_kurus: number
    iptal_of?: string | null
    durum: Tahsilat['durum']
    toplayan: string | null
    onaylayan?: string | null
    onay_at?: string | null
  }) => KimSatiri[]
  istanbulGun: (d?: Date) => string
}

/** A collection as the ledger reads it: `bilet` is the embedded ticket
 *  (plate, times and photo paths; only the plate before 17.12). */
export type DefterTahsilati = Tahsilat & {
  bilet?: {
    plaka: string
    giris_at?: string | null
    cikis_at?: string | null
    giris_foto?: string | null
    cikis_foto?: string | null
    giris_yakin?: string | null
    cikis_yakin?: string | null
  } | null
}

/** Newest first: by day ('YYYY-MM-DD' sorts as text), then by time. */
export function yeniOnce(a: KasaSatiri, b: KasaSatiri): number {
  if (a.gun !== b.gun) return a.gun < b.gun ? 1 : -1
  if (a.zaman !== b.zaman) return a.zaman < b.zaman ? 1 : -1
  return 0
}

/** "Her ayın 1. günü" from a 'YYYY-MM-DD' (the existing rule wording). */
export function tekrarGunu(gun: string): string {
  return `Her ayın ${Number(gun.slice(8, 10))}. günü`
}

/** A kasa row in list shape (the period list, the month list, Finans). */
export function kasaSatiri(
  k: KasaHareketi,
  adlar: Map<string, string>,
  a: DefterAraclari,
): KasaSatiri {
  // ONE expression behind both the icon and the filter, so a row can never
  // look recurring and then be missing from the Düzenli list.
  const duzenliMi = k.tekrar_kural_id != null
  return {
    id: k.id,
    kasaId: k.id,
    gun: k.tarih,
    zaman: k.created_at,
    tutar: k.tur === 'GELIR' ? k.tutar_kurus : -k.tutar_kurus,
    tur: k.tur === 'GELIR' ? 'GELIR' : 'GIDER',
    baslik: k.aciklama || k.kategori || '—',
    ikinci: duzenliMi
      ? tekrarGunu(k.tarih)
      : k.kategori && k.aciklama
        ? k.kategori
        : null,
    yontem: k.yontem,
    not: null,
    duzenli: duzenliMi,
    planlanan: false,
    fotolar: null,
    saatler: null,
    // Pre-063 hand-made rows recorded nobody: no line rather than a guess.
    kisiler: [a.kaydedenSatiri(a.adCoz(k.created_by, adlar), duzenliMi)].filter(
      (x): x is KimSatiri => x !== null,
    ),
  }
}

/** An approved collection in list shape. Undone by cancelling its ticket,
 *  never deleted here, so `kasaId` is null. */
export function tahsilatSatiri(
  t: DefterTahsilati,
  adlar: Map<string, string>,
  a: DefterAraclari,
): KasaSatiri {
  const bilet = t.tur === 'BILET'
  const toplayan = a.adCoz(t.created_by, adlar)
  // An abonman collection already carries its plate as `aciklama`.
  const plaka = bilet ? (t.bilet?.plaka ?? null) : t.aciklama
  const b = bilet ? t.bilet : null
  const fotolar: KasaFotolari | null =
    b && (b.giris_foto || b.cikis_foto)
      ? {
          giris_foto: b.giris_foto ?? null,
          cikis_foto: b.cikis_foto ?? null,
          giris_yakin: b.giris_yakin ?? null,
          cikis_yakin: b.cikis_yakin ?? null,
        }
      : null
  return {
    id: t.id,
    kasaId: null,
    gun: a.istanbulGun(new Date(t.created_at)),
    zaman: t.created_at,
    tutar: t.tutar_kurus,
    tur: bilet ? 'BILET' : 'ABONMAN',
    baslik: plaka || t.aciklama || (bilet ? 'Bilet tahsilatı' : 'Abonman tahsilatı'),
    ikinci: t.iptal_of ? 'İade' : toplayan,
    yontem: t.yontem,
    not: bilet && plaka ? t.aciklama : null,
    // A collection comes from a car leaving: one-off by definition.
    duzenli: false,
    planlanan: false,
    fotolar,
    saatler: b?.giris_at ? { giris: b.giris_at, cikis: b.cikis_at ?? null } : null,
    kisiler: a.tahsilatKisileri({
      tutar_kurus: t.tutar_kurus,
      iptal_of: t.iptal_of,
      durum: t.durum,
      toplayan,
      onaylayan: a.adCoz(t.onaylayan, adlar),
      onay_at: t.onay_at,
    }),
  }
}

/** Both sources as one list, newest first. */
export function defter(
  kasa: KasaHareketi[],
  tahsilatlar: DefterTahsilati[],
  adlar: Map<string, string>,
  a: DefterAraclari,
): KasaSatiri[] {
  return [
    ...kasa.map((k) => kasaSatiri(k, adlar, a)),
    ...tahsilatlar.map((t) => tahsilatSatiri(t, adlar, a)),
  ].sort(yeniOnce)
}

/** Finans' "Son işlemler": the newest `n` of an already-sorted ledger. */
export function sonIslemler(satirlar: KasaSatiri[], n = 5): KasaSatiri[] {
  return satirlar.slice(0, n)
}

export type GunGrubu = { gun: string; net: number; satirlar: KasaSatiri[] }

/** Consecutive rows of one day under one header, in the order given. The
 *  day's net leaves planned rows out: that money has not moved. */
export function gunGruplari(satirlar: KasaSatiri[]): GunGrubu[] {
  const gruplar: GunGrubu[] = []
  for (const r of satirlar) {
    let g = gruplar[gruplar.length - 1]
    if (!g || g.gun !== r.gun) {
      g = { gun: r.gun, net: 0, satirlar: [] }
      gruplar.push(g)
    }
    g.satirlar.push(r)
    if (!r.planlanan) g.net += r.tutar
  }
  return gruplar
}

const AYLAR = [
  'Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran',
  'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık',
]

/** "Bugün", "Dün", "8 Aralık", or "2 Mart 2025" in another year. Plain
 *  calendar dates, so no timezone can shift them. */
export function gunBasligi(gun: string, bugun: string): string {
  if (gun === bugun) return 'Bugün'
  const [y = 0, m = 1, d = 1] = bugun.split('-').map(Number)
  const dun = new Date(Date.UTC(y, m - 1, d - 1)).toISOString().slice(0, 10)
  if (gun === dun) return 'Dün'
  const [gy = 0, gm = 1, gd = 1] = gun.split('-').map(Number)
  const ad = `${gd} ${AYLAR[gm - 1] ?? ''}`
  return gy === y ? ad : `${ad} ${gy}`
}
