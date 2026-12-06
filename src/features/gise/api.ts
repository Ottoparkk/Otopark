import {
  keepPreviousData,
  useInfiniteQuery,
  useMutation,
  useQuery,
  useQueryClient,
} from '@tanstack/react-query'
import { supabase } from '../../lib/supabase'
import type { DuzeltOnizleme } from './duzelt'
import { yerleriSirala } from '../../lib/yerkodu'
import { compressEvidence, fotoYolu } from '../../lib/image'
import { normalizePlaka } from '../../lib/plaka'
import { cikisAraligi } from '../../lib/cikisAraligi'
import type {
  AbonmanGecerlilik,
  AcikBilet,
  Bilet,
  BiletKapatSonuc,
  CikisDuzeltTalebi,
  GunlukOzet,
  OdemeYontemi,
  OtoparkAyarlari,
  ParkYeri,
  ParkYeriDurumu,
  PuanDurumu,
  Tahsilat,
  Tarife,
  UcretsizSebep,
} from '../../lib/types'

/**
 * ⚠ A note on shapes that is easy to get wrong and expensive to debug:
 *
 * A Postgres function declared `returns table(...)` comes back through
 * PostgREST as an ARRAY of rows, even when it always produces exactly one.
 * `returns uuid` / `returns integer` come back as a bare scalar.
 *
 * Every `.rpc()` below is annotated with which it is. Treating a one-row
 * table as an object yields `undefined` everywhere with no error — the fee
 * simply renders blank.
 */

/* ============================================================== queries === */

/**
 * The camera's state for the Gişe banner (070): one of TAMAM / HABER_YOK / REDDEDILIYOR /
 * KUYRUK_TAKILDI / IZLEME_KAPANDI, readable by Yönetici and Personel.
 * A failed read shows no banner (see kameraSeridi): before 070 is run the
 * function does not exist, and a missing banner beats a false one.
 */
export function useKameraDurumOzet() {
  return useQuery({
    queryKey: ['kamera_durum_ozet'],
    queryFn: async (): Promise<string | null> => {
      const { data, error } = await supabase.rpc('kamera_durum_ozet')
      if (error) throw error
      return ((data as { durum?: unknown } | null)?.durum as string | undefined) ?? null
    },
    refetchInterval: 60_000,
    retry: 1,
  })
}

/**
 * 099 N3: is camera input switched off while a camera still reports? The
 * Personel strip (the Yönetici reads the same from kamera_durum_ozet's
 * KAPALI). A failed read — 099 not run yet — shows no strip.
 */
export function useKameraGirisiKapali() {
  return useQuery({
    queryKey: ['kamera_girisi_kapali'],
    queryFn: async (): Promise<boolean> => {
      const { data, error } = await supabase.rpc('kamera_girisi_kapali')
      if (error) throw error
      return data === true
    },
    refetchInterval: 60_000,
    retry: 1,
  })
}

export function useAyarlar() {
  return useQuery({
    queryKey: ['ayarlar'],
    queryFn: async (): Promise<OtoparkAyarlari> => {
      const { data, error } = await supabase
        .from('otopark_ayarlari')
        .select('*')
        .eq('id', 1)
        .single()
      if (error) throw error
      return data as OtoparkAyarlari
    },
    staleTime: 5 * 60_000, // settings barely change
  })
}

export function useAktifTarifeler() {
  return useQuery({
    queryKey: ['tarifeler', 'aktif'],
    queryFn: async (): Promise<Tarife[]> => {
      const { data, error } = await supabase
        .from('tarifeler')
        .select('*')
        .is('gecerli_bitis', null)
      if (error) throw error
      return data as Tarife[]
    },
    staleTime: 5 * 60_000,
  })
}

/** 078: the current oto yıkama price, or null when the tariff offers none. */
export function useYikamaUcreti(): number | null {
  const { data } = useAktifTarifeler()
  return data?.[0]?.yikama_kurus ?? null
}

/** 113: the current Büyük oto yıkama price, or null when the tariff offers none. */
export function useBuyukYikamaUcreti(): number | null {
  const { data } = useAktifTarifeler()
  return data?.[0]?.buyuk_yikama_kurus ?? null
}

/** 093: the current Ticari araç price, or null when the tariff offers none. */
export function useTicariUcreti(): number | null {
  const { data } = useAktifTarifeler()
  return data?.[0]?.ticari_kurus ?? null
}

export function useParkYerleri() {
  return useQuery({
    queryKey: ['park_yerleri'],
    queryFn: async (): Promise<ParkYeri[]> => {
      const { data, error } = await supabase
        .from('park_yerleri')
        .select('*')
        .eq('is_active', true)
        .order('kod')
      if (error) throw error
      return yerleriSirala(data as ParkYeri[])
    },
    staleTime: 5 * 60_000,
  })
}

/**
 * The bays plus what is standing on each one — what the entry picker draws.
 *
 * rpc -> TABLE, already in the server's order (P, then E, then R, by number),
 * so it is used as it arrives: re-sorting here would be a second opinion on an
 * order the server has already decided, and `ilkBosYer` depends on "first"
 * meaning the same thing on both sides.
 *
 * One call instead of park_yerleri + biletler + rezervasyonlar, and the only
 * one of the three that can answer "is this bay reserved" without the client
 * parsing a tstzrange.
 */
export function useParkYeriDurumu(enabled = true) {
  return useQuery({
    queryKey: ['park_yeri_durumu'],
    enabled,
    queryFn: async (): Promise<ParkYeriDurumu[]> => {
      const { data, error } = await supabase.rpc('park_yeri_durumu')
      if (error) throw error
      return (data ?? []) as ParkYeriDurumu[]
    },
    // Short: the bay proposed on screen must not be one somebody filled a
    // minute ago. Every entry, exit and cancellation invalidates it anyway.
    staleTime: 10_000,
  })
}

/**
 * id -> kod, for the screens that only hold a `park_yeri_id`.
 *
 * Built from the cached active-spot list rather than from park_yeri_durumu:
 * showing which bay a ticket is in needs no occupancy, and this query is
 * already in the cache for five minutes.
 */
export function useYerKodlari(): Record<string, string> {
  const { data } = useParkYerleri()
  const harita: Record<string, string> = {}
  for (const y of data ?? []) harita[y.id] = y.kod
  return harita
}

/** rpc -> TABLE, so this is an array. Empty query string returns everything. */
export function useAcikBiletler(sorgu = '') {
  return useQuery({
    queryKey: ['acik_biletler', sorgu],
    queryFn: async (): Promise<AcikBilet[]> => {
      const { data, error } = await supabase.rpc('acik_bilet_ara', { p_q: sorgu })
      if (error) throw error
      return (data ?? []) as AcikBilet[]
    },
    // The lot changes constantly; a stale open-ticket list at a barrier is
    // worse than a brief spinner.
    staleTime: 5_000,
    refetchInterval: 30_000,
    // While a new search loads, the previous matches stay on screen instead
    // of a spinner. Swapping the list for a spinner and back on every letter
    // tore down and rebuilt every row — the main cost of typing in the search
    // on a slow device (P2 bench). Narrowing a search only removes rows, so
    // the old list is never a wrong answer, just a not-yet-narrowed one.
    placeholderData: keepPreviousData,
  })
}

/**
 * Vehicles that have already left, most recent first.
 *
 * 067 (owner, 2026-11-15): `aralik` is the Gişe period chip — an inclusive
 * Istanbul day range, turned into half-open `cikis_at` bounds by
 * `cikisAraligi` (fixed +03:00). Null is Tümü: no bound at all. Before 067
 * the chips moved only the summary card and this list ignored them.
 *
 * Pages of 20 ("Daha fazla göster"), so a 30-day range is not silently cut
 * at the newest 20.
 *
 * SCOPE IS DECIDED BY RLS, not by this query. `biletler_select` gives
 * Yönetici every exit; Personel get exits from the last 3 Istanbul days plus
 * whatever their own open shift closed (067). Their chips stop at "3 gün",
 * but the policy is the boundary.
 *
 * `enabled` is the filter switch on the Gişe screen. Closed tickets are
 * unbounded history, so when the operator has narrowed the list to "İçeride"
 * there is no reason to spend a gate phone's mobile data on rows nobody is
 * looking at.
 */
/** Approval filter on the exits list. Not the same shape as `OnayDurum`:
 *  "Onaylanmadı" covers both a decision not yet made and one made against. */
export type OnayFiltre = 'TUMU' | 'ONAYLANDI' | 'ONAYLANMADI'

/** Whether the money was taken at all — a different axis from approval:
 *  collected money still has to be approved before it counts as revenue. */
export type OdemeFiltre = 'TUMU' | 'ALINDI' | 'ALINMADI'

/** Rows per "Daha fazla göster" page on Çıkanlar. */
const CIKAN_SAYFA = 20

export function useCikanBiletler({
  sorgu = '',
  enabled = true,
  onay = 'TUMU',
  odeme = 'TUMU',
  aralik = null,
}: {
  sorgu?: string
  enabled?: boolean
  onay?: OnayFiltre
  odeme?: OdemeFiltre
  /** Inclusive Istanbul days 'YYYY-MM-DD'; null = every exit (Tümü). */
  aralik?: { bas: string; bit: string } | null
} = {}) {
  return useInfiniteQuery({
    // Every filter belongs in the key: without them a filtered result would be
    // served from the unfiltered cache and the list would not change. The
    // 'cikan_biletler' prefix is what every mutation invalidates.
    queryKey: ['cikan_biletler', sorgu, onay, odeme, aralik?.bas ?? null, aralik?.bit ?? null],
    enabled,
    initialPageParam: 0,
    // A full page means there may be more; a short one is the end.
    getNextPageParam: (son: Bilet[], _hepsi: Bilet[][], sonBaslangic: number) =>
      son.length === CIKAN_SAYFA ? sonBaslangic + CIKAN_SAYFA : undefined,
    queryFn: async ({ pageParam }): Promise<Bilet[]> => {
      // The collection rides along so the row can show whether the money was
      // approved, and RLS still applies to the embedded rows — which is
      // exactly why the badge is Yönetici-only: a Personel sees collections
      // from their own open shift and NOTHING else, so an empty embed would
      // be indistinguishable from "not approved".
      //
      // `!inner` while a filter is on, because it constrains the TICKET and
      // not merely the embedded rows: without it, "Onaylandı" would still
      // return every exit, just with the non-matching collections stripped.
      const embed =
        onay === 'TUMU'
          ? 'tahsilat:tahsilatlar(durum,iptal_of)'
          : 'tahsilat:tahsilatlar!inner(durum,iptal_of)'

      let q = supabase
        .from('biletler')
        .select(`*, ${embed}`)
        .eq('durum', 'KAPALI')
        // 107 (owner 02.12): normal and Sabit ücretli first, then Misafir,
        // then Abonman — from the server, since the list is paged. A computed
        // field (`liste_sirasi(biletler)`): run 107 before this ships.
        .order('liste_sirasi', { ascending: true })
        .order('cikis_at', { ascending: false })
        // id breaks ties, so two exits in the same instant cannot swap places
        // between pages and appear twice or not at all.
        .order('id', { ascending: false })
        .range(pageParam, pageParam + CIKAN_SAYFA - 1)

      if (aralik) {
        const { gte, lt } = cikisAraligi(aralik.bas, aralik.bit)
        q = q.gte('cikis_at', gte).lt('cikis_at', lt)
      }

      // Filtered server-side rather than after the fact: this query takes the
      // newest page, so filtering the page we happened to receive would answer
      // "unapproved among the last 20", which is not what the control says.
      if (onay === 'ONAYLANDI') q = q.eq('tahsilat.durum', 'ONAYLANDI')
      if (onay === 'ONAYLANMADI') q = q.in('tahsilat.durum', ['BEKLIYOR', 'REDDEDILDI'])

      // `tahsil_kurus` is the whole definition, which is why the badge reads
      // the same field: a row the filter found and a badge that disagreed
      // with it would be worse than no badge. A free exit — an abonman, or a
      // stay inside the grace period — took no money either, so it lands
      // under "alınmadı" truthfully; the amount beside it says "Ücretsiz".
      if (odeme === 'ALINDI') q = q.gt('tahsil_kurus', 0)
      if (odeme === 'ALINMADI') q = q.eq('tahsil_kurus', 0)

      // Plates are stored normalised, so the search term has to be too —
      // otherwise "34 abc" never matches "34ABC123".
      const aranan = normalizePlaka(sorgu)
      if (aranan) q = q.ilike('plaka', `%${aranan}%`)

      const { data, error } = await q
      if (error) throw error
      return data as Bilet[]
    },
    staleTime: 10_000,
  })
}

export function useBilet(id: string | undefined) {
  return useQuery({
    queryKey: ['bilet', id],
    enabled: Boolean(id),
    queryFn: async (): Promise<Bilet> => {
      const { data, error } = await supabase.from('biletler').select('*').eq('id', id!).single()
      if (error) throw error
      return data as Bilet
    },
  })
}

/**
 * A ticket's payments with their people (063, Yönetici only: the caller sets
 * `enabled`). Personel RLS would show only their own shift's rows anyway.
 * Not cached for long — a collection or a decision in Onay changes it.
 */
export function useBiletTahsilatlari(id: string | undefined, enabled = true) {
  return useQuery({
    queryKey: ['bilet_tahsilat', id],
    enabled: enabled && Boolean(id),
    queryFn: async (): Promise<Tahsilat[]> => {
      const { data, error } = await supabase
        .from('tahsilatlar')
        .select('*')
        .eq('bilet_id', id!)
        .order('created_at', { ascending: true })
      if (error) throw error
      return data as Tahsilat[]
    },
    staleTime: 0,
  })
}

/** rpc -> TABLE with exactly one row. */
export function useGunlukOzet() {
  return useQuery({
    queryKey: ['gunluk_ozet'],
    queryFn: async (): Promise<GunlukOzet | null> => {
      const { data, error } = await supabase.rpc('gunluk_ozet')
      if (error) throw error
      return ((data ?? [])[0] as GunlukOzet) ?? null
    },
    staleTime: 20_000,
    refetchInterval: 60_000,
  })
}

/**
 * The live fee shown on the exit screen.
 *
 * The SERVER prices it — the same `ucret_hesapla` that `bilet_kapat` uses
 * internally, so the quote and the charge come from one implementation and
 * cannot drift. The exit time sent here is the device's clock, which is fine
 * for a PREVIEW; the amount actually charged is whatever `bilet_kapat`
 * returns, computed server-side at the moment of closing.
 */
export function useUcretOnizleme(bilet: AcikBilet | Bilet | null | undefined) {
  return useQuery({
    // giris_at is part of the key: a corrected entry time (046) must re-price
    // at once rather than show the old fee until the next 30-second tick.
    // yikama_kurus too (078): switching the wash re-prices at once.
    // 080: the deal's end and "extra time added" re-price at once too.
    queryKey: [
      'ucret',
      bilet?.id,
      bilet?.giris_at,
      bilet?.yikama_kurus ?? null,
      // 093: switching Ticari araç re-prices at once.
      (bilet as Bilet | null | undefined)?.ticari_kurus ?? null,
      bilet?.anlasma_bitis ?? null,
      bilet?.anlasma_fazla_at ?? null,
      // 112: an approved hand fee is the whole fee.
      (bilet as Bilet | null | undefined)?.ucret_elle_kurus ?? null,
    ],
    enabled: Boolean(bilet),
    queryFn: async (): Promise<number> => {
      // 078: bilet_ucret_onizle = bilet_ucreti(ticket, now()) — parking (0 for
      // an abonman) + oto yıkama, the very function bilet_kapat charges with.
      const { data, error } = await supabase.rpc('bilet_ucret_onizle', {
        p_bilet_id: bilet!.id,
      })
      if (error) throw error
      return (data as number | null) ?? 0 // rpc -> scalar integer (null once closed)
    },
    // Re-price every 30s so a car sitting at the barrier does not show a
    // number that quietly goes stale while the operator hunts for change.
    refetchInterval: 30_000,
    staleTime: 0,
  })
}

/** rpc -> TABLE, always exactly one row. */
export function useAbonmanKontrol(plaka: string, enabled = true) {
  return useQuery({
    queryKey: ['abonman_kontrol', plaka],
    enabled: enabled && plaka.length >= 4,
    queryFn: async (): Promise<AbonmanGecerlilik | null> => {
      const { data, error } = await supabase.rpc('abonman_gecerli_mi', { p_plaka: plaka })
      if (error) throw error
      return ((data ?? [])[0] as AbonmanGecerlilik) ?? null
    },
    staleTime: 60_000,
  })
}

/** rpc -> TABLE. Scoped to ONE plate: Personel never sees an account list. */
export function usePuanDurumu(plaka: string, enabled = true) {
  return useQuery({
    queryKey: ['puan_durumu', plaka],
    enabled: enabled && plaka.length >= 4,
    queryFn: async (): Promise<PuanDurumu | null> => {
      const { data, error } = await supabase.rpc('hesap_puan_durumu', { p_plaka: plaka })
      if (error) throw error
      return ((data ?? [])[0] as PuanDurumu) ?? null
    },
    staleTime: 30_000,
  })
}

/* ============================================================== photos === */

export interface FotoSonuc {
  path: string | null
  /** Non-null when the upload failed. Reported to the operator, never swallowed. */
  hata: string | null
}

/**
 * Uploads the evidence photo and returns its path.
 *
 * A failed upload must NOT block the ticket: at a barrier the record of the
 * car matters more than the picture of it. So this reports the failure and
 * the caller carries on without a path — visible, not silent.
 */
export async function fotoYukle(
  file: File,
  yon: 'giris' | 'cikis',
  plaka: string,
): Promise<FotoSonuc> {
  try {
    const sikistirilmis = await compressEvidence(file)
    const path = fotoYolu(yon, plaka)
    const { error } = await supabase.storage.from('plaka-foto').upload(path, sikistirilmis, {
      contentType: 'image/jpeg',
      upsert: false,
    })
    if (error) return { path: null, hata: 'Fotoğraf yüklenemedi, kayıt fotoğrafsız açıldı.' }
    return { path, hata: null }
  } catch {
    return { path: null, hata: 'Fotoğraf hazırlanamadı, kayıt fotoğrafsız açıldı.' }
  }
}

/** Signed URL for a private-bucket photo. */
export function useFotoUrl(path: string | null | undefined) {
  return useQuery({
    queryKey: ['foto', path],
    enabled: Boolean(path),
    queryFn: async (): Promise<string | null> => {
      const { data, error } = await supabase.storage
        .from('plaka-foto')
        .createSignedUrl(path!, 60 * 10)
      if (error) return null
      return data?.signedUrl ?? null
    },
    staleTime: 8 * 60_000, // refresh before the 10-minute signature expires
  })
}

/* ============================================================ mutations === */

/** Exported for istisna_bilet_ac (044), which opens a ticket from another screen. */
export function useGiseInvalidate() {
  const qc = useQueryClient()
  return () => {
    void qc.invalidateQueries({ queryKey: ['acik_biletler'] })
    void qc.invalidateQueries({ queryKey: ['gunluk_ozet'] })
    void qc.invalidateQueries({ queryKey: ['vardiya_ozetim'] })
    // A bay is freed by an exit or a cancellation exactly as it is taken by
    // an entry, so both pickers have to hear about all three. Without this the
    // entry screen keeps proposing a bay that was filled a moment ago and the
    // operator is told "another car is here" about a choice the app made.
    void qc.invalidateQueries({ queryKey: ['park_yeri_durumu'] })
    void qc.invalidateQueries({ queryKey: ['dolu_yerler'] })
    void qc.invalidateQueries({ queryKey: ['bilet_tahsilat'] })
  }
}

export interface BiletAcGirdi {
  plaka: string
  /** Generated ONCE per form session and reused across retries — this is what
   *  makes retry-on-blip and a double-tap both idempotent. */
  islem_id: string
  foto?: string | null
  park_yeri_id?: string | null
  /** Optional metadata (008). Blank is normalised to NULL server-side. */
  arac_bilgi?: string | null
  musteri_ad?: string | null
  musteri_tel?: string | null
  notlar?: string | null
  /** 059: an entry time chosen by hand (ISO) and its required reason. Absent =
   *  now, by the server's clock, exactly as before. */
  giris_at?: string | null
  sebep?: string | null
}

/**
 * Opening a ticket RETRIES — roughly 3 attempts over ~10 seconds.
 *
 * This is not an offline queue: nothing touches the device, nothing survives
 * an app close, nothing syncs later. It is one in-flight request being
 * retried, which covers the 2-second signal drop that happens constantly at a
 * barrier without pretending to cover a real outage.
 *
 * Safe by construction because `p_islem_id` is idempotent server-side: a
 * retry that actually succeeded but lost its response returns the original
 * ticket instead of opening a second one.
 */
export function useBiletAc() {
  const invalidate = useGiseInvalidate()
  return useMutation({
    mutationKey: ['bilet_ac'],
    retry: 3,
    retryDelay: (attempt) => Math.min(1000 * 2 ** attempt, 4000),
    mutationFn: async (girdi: BiletAcGirdi): Promise<string | null> => {
      // A chosen time goes through bilet_ac_saatli: bilet_ac + the audited
      // time correction (046) in ONE call, so a refused time never leaves a
      // ticket open at "now". Same idempotency key, so retries stay safe.
      if (girdi.giris_at) {
        const { data, error } = await supabase.rpc('bilet_ac_saatli', {
          p_plaka: girdi.plaka,
          p_islem_id: girdi.islem_id,
          p_foto: girdi.foto ?? null,
          p_park_yeri_id: girdi.park_yeri_id ?? null,
          p_arac_bilgi: girdi.arac_bilgi ?? null,
          p_musteri_ad: girdi.musteri_ad ?? null,
          p_musteri_tel: girdi.musteri_tel ?? null,
          p_notlar: girdi.notlar ?? null,
          p_giris_at: girdi.giris_at,
          p_sebep: girdi.sebep ?? '',
        })
        if (error) throw error
        return (data as string | null) ?? null
      }
      const { data, error } = await supabase.rpc('bilet_ac', {
        p_plaka: girdi.plaka,
        p_islem_id: girdi.islem_id,
        // MOBIL: the server deliberately IGNORES any client timestamp and
        // uses its own clock. Only the camera path supplies a time.
        p_kaynak: 'MOBIL',
        p_zaman: null,
        p_foto: girdi.foto ?? null,
        p_park_yeri_id: girdi.park_yeri_id ?? null,
        p_ham_yanit: null,
        p_arac_bilgi: girdi.arac_bilgi ?? null,
        p_musteri_ad: girdi.musteri_ad ?? null,
        p_musteri_tel: girdi.musteri_tel ?? null,
        p_notlar: girdi.notlar ?? null,
      })
      if (error) throw error
      return (data as string | null) ?? null // rpc -> scalar uuid
    },
    onSuccess: invalidate,
  })
}

/**
 * Correct the customer details on a ticket that is still open.
 *
 * `retry: false`, unlike opening a ticket: this one is a correction someone is
 * watching, so a failure should be told rather than papered over — and unlike
 * bilet_ac it carries no idempotency key, because there is nothing to make
 * idempotent when every call writes the same three columns outright.
 */
export function useBiletMusteriGuncelle() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (girdi: {
      bilet_id: string
      arac_bilgi: string | null
      musteri_ad: string | null
      musteri_tel: string | null
      notlar: string | null
    }) => {
      const { error } = await supabase.rpc('bilet_musteri_guncelle', {
        p_bilet_id: girdi.bilet_id,
        p_arac_bilgi: girdi.arac_bilgi,
        p_musteri_ad: girdi.musteri_ad,
        p_musteri_tel: girdi.musteri_tel,
        p_notlar: girdi.notlar,
      })
      if (error) throw error
    },
    onSuccess: (_d, girdi) => {
      invalidate()
      // The detail panel and the customer panel both read ['bilet', id]; the
      // list invalidation above does not cover it.
      void qc.invalidateQueries({ queryKey: ['bilet', girdi.bilet_id] })
    },
  })
}

export interface BiletKapatGirdi {
  bilet_id: string
  odeme_yontemi: OdemeYontemi | null
  ucret_override_kurus?: number | null
  sebep?: string | null
  foto?: string | null
  /** false: the car leaves, the money is not taken. Defaults to collecting. */
  tahsil?: boolean
}

/**
 * Takes the money for a ticket that already left without paying.
 *
 * Never retries, for the same reason closing does not: a request that
 * succeeded but whose response was lost would collect twice. The server
 * refuses a second collection anyway (`tahsil_kurus <> 0`), which is the
 * real guard — this only keeps the client from asking.
 */
export function useBiletTahsil() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (girdi: { bilet_id: string; odeme_yontemi: OdemeYontemi }) => {
      const { error } = await supabase.rpc('bilet_tahsil', {
        p_bilet_id: girdi.bilet_id,
        p_odeme_yontemi: girdi.odeme_yontemi,
      })
      if (error) throw error
    },
    onSuccess: (_d, girdi) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', girdi.bilet_id] })
      // 054: the row's "Ödeme topla" mark goes as soon as the money is in.
      void qc.invalidateQueries({ queryKey: ['cikan_biletler'] })
    },
  })
}

/**
 * "Araç çıkmadı" (054): reopens a ticket the camera closed by mistake. Only a
 * camera-closed ticket whose money was never taken; a Personel only within the
 * shift it closed in — all checked server-side (`bilet_kamera_geri_ac`).
 * Never retried: a second tap must surface the server's reason, not repeat.
 */
export function useBiletGeriAc() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (bilet_id: string) => {
      const { error } = await supabase.rpc('bilet_kamera_geri_ac', { p_bilet_id: bilet_id })
      if (error) throw error
    },
    onSuccess: (_d, bilet_id) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', bilet_id] })
      // The car is inside again: it leaves the "Çıktı" list.
      void qc.invalidateQueries({ queryKey: ['cikan_biletler'] })
    },
  })
}

/**
 * "Araç çıkmadı" for every other closed ticket (060, owner 2026-11-15): a
 * person gave the exit to the wrong car, or the debt was already collected.
 * Reason required; any payment is reversed by a counter-entry — a pending
 * one drops out of Onay. Own shift for a Personel, all checked server-side
 * (`bilet_cikis_geri_al`). Never retried, like `useBiletGeriAc`.
 */
export function useBiletCikisGeriAl() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (girdi: { bilet_id: string; sebep: string }) => {
      const { error } = await supabase.rpc('bilet_cikis_geri_al', {
        p_bilet_id: girdi.bilet_id,
        p_sebep: girdi.sebep,
      })
      if (error) throw error
    },
    onSuccess: (_d, girdi) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['cikan_biletler'] })
      // The reversed payment leaves Onay and changes the till's count.
      void qc.invalidateQueries({ queryKey: ['onay'] })
      void qc.invalidateQueries({ queryKey: ['onay_ozet'] })
      void qc.invalidateQueries({ queryKey: ['kasa'] })
    },
  })
}

/**
 * "Çıkışı düzelt" (095) live summary: the ticket's new total and what the
 * exit takes before / after, priced by the server for the switches chosen.
 * The server's refusal (e.g. Peşin floor) comes back as the query's error.
 */
export function useCikisDuzeltOnizle(
  biletId: string | undefined,
  v: { yikama: boolean; buyukYikama: boolean; ticari: boolean; ucretKurus: number | null; cikisISO: string | null },
  enabled = true,
) {
  return useQuery({
    queryKey: ['cikis_duzelt_onizle', biletId, v.yikama, v.buyukYikama, v.ticari, v.ucretKurus, v.cikisISO],
    enabled: enabled && Boolean(biletId),
    queryFn: async (): Promise<DuzeltOnizleme> => {
      // 114: büyük yıkama, elle ücret (null = hesaplanan) ve çıkış saati (null = aynı).
      const { data, error } = await supabase.rpc('bilet_cikis_duzelt_onizle', {
        p_bilet_id: biletId!,
        p_yikama: v.yikama,
        p_yikama_buyuk: v.yikama && v.buyukYikama,
        p_ticari: v.ticari,
        p_ucret: v.ucretKurus,
        p_cikis: v.cikisISO,
      })
      if (error) throw error
      const satir = (data ?? [])[0] as DuzeltOnizleme | undefined
      if (!satir) throw new Error('Tutar hesaplanamadı.')
      return satir
    },
    retry: false,
    staleTime: 0,
  })
}

/**
 * "Çıkışı düzelt" (095): payment method and Oto yıkama / Ticari of a closed,
 * paid ticket; 114: also the fee and the exit time. A Yönetici's applies at
 * once ('UYGULANDI': counter-entries + the new row, both in Onay); 119:
 * a Personel's too — the Yönetici can undo it in Sorunlu olaylar ›
 * Hareketler. Never retried, like every money call.
 */
export function useCikisDuzelt() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (girdi: {
      bilet_id: string
      yikama: boolean
      yikama_buyuk: boolean
      ticari: boolean
      odeme_yontemi: OdemeYontemi | null
      ucret_kurus: number | null
      cikis_at: string | null
      sebep: string
    }): Promise<'UYGULANDI'> => {
      const { data, error } = await supabase.rpc('bilet_cikis_duzelt', {
        p_bilet_id: girdi.bilet_id,
        p_yikama: girdi.yikama,
        p_yikama_buyuk: girdi.yikama && girdi.yikama_buyuk,
        p_ticari: girdi.ticari,
        p_odeme_yontemi: girdi.odeme_yontemi,
        p_ucret_kurus: girdi.ucret_kurus,
        p_cikis_at: girdi.cikis_at,
        p_sebep: girdi.sebep,
      })
      if (error) throw error
      void data
      return 'UYGULANDI'
    },
    onSuccess: (_d, girdi) => {
      void qc.invalidateQueries({ queryKey: ['cikis_duzelt_talebi', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['sorunlu'] })
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['bilet_tahsilat', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['cikan_biletler'] })
      void qc.invalidateQueries({ queryKey: ['fis_basimlari'] })
      void qc.invalidateQueries({ queryKey: ['onay'] })
      void qc.invalidateQueries({ queryKey: ['onay_ozet'] })
      void qc.invalidateQueries({ queryKey: ['kasa'] })
    },
  })
}

/**
 * 114: the ticket's waiting Çıkış düzenlemesi request, and its withdrawal.
 * Unused since 119 (no request can wait any more); kept only because
 * CikisDuzeltIstegi.tsx imports them — the file and these two can go.
 */
export function useCikisDuzeltTalebi(biletId: string | undefined, enabled = true) {
  return useQuery({
    queryKey: ['cikis_duzelt_talebi', biletId],
    enabled: enabled && Boolean(biletId),
    queryFn: async (): Promise<CikisDuzeltTalebi | null> => {
      const { data, error } = await supabase
        .from('cikis_duzeltme_talepleri')
        .select('*')
        .eq('bilet_id', biletId!)
        .eq('durum', 'BEKLIYOR')
        .maybeSingle()
      if (error) throw error
      return (data as CikisDuzeltTalebi | null) ?? null
    },
  })
}

export function useCikisDuzeltGeriAl() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (v: { talep_id: string; bilet_id: string }) => {
      const { error } = await supabase.rpc('cikis_duzelt_geri_al', { p_talep_id: v.talep_id })
      if (error) throw error
    },
    onSuccess: (_d, v) => {
      void qc.invalidateQueries({ queryKey: ['cikis_duzelt_talebi', v.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['sorunlu'] })
    },
  })
}

/**
 * Closing a ticket takes money, so it NEVER retries.
 *
 * A silent retry on a payment is how a double charge happens. The operator is
 * standing right there: an explicit failure they can tap again is strictly
 * better than an automatic retry they cannot see.
 */
export interface BiletUcretsizGirdi {
  bilet_id: string
  sebep: UcretsizSebep
  not: string
}

/**
 * 065: free exit — reason + required note, any role. Closes the ticket at
 * 0 ₺ with no payment row; the Yönetici is notified. `retry: false`, like
 * bilet_kapat: a second attempt on a ticket that did close is refused anyway.
 */
export function useBiletUcretsizCikis() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    mutationKey: ['bilet_ucretsiz_cikis'],
    retry: false,
    mutationFn: async (girdi: BiletUcretsizGirdi): Promise<void> => {
      const { error } = await supabase.rpc('bilet_ucretsiz_cikis', {
        p_bilet_id: girdi.bilet_id,
        p_sebep: girdi.sebep,
        p_not: girdi.not.trim(),
      })
      if (error) throw error
    },
    onSuccess: (_d, girdi) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['cikan_biletler'] })
    },
  })
}

/**
 * 078: switch oto yıkama on / off on an OPEN ticket. The server takes the
 * price from the tariff and locks it onto the ticket; the client sends only
 * on/off. Never retried: a failure is told, not repeated.
 */
export function useBiletYikama() {
  return useYikamaMutasyonu('bilet_yikama')
}

/**
 * 113 (owner 03.12): Büyük oto yıkama — its own price in the tariff; turning
 * it on replaces a normal wash (and the other way round). Off removes only a
 * büyük wash. The fiş still prints "Oto yıkama".
 */
export function useBiletBuyukYikama() {
  return useYikamaMutasyonu('bilet_buyuk_yikama')
}

function useYikamaMutasyonu(rpc: 'bilet_yikama' | 'bilet_buyuk_yikama') {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (girdi: { bilet_id: string; acik: boolean }): Promise<number | null> => {
      const { data, error } = await supabase.rpc(rpc, {
        p_bilet_id: girdi.bilet_id,
        p_acik: girdi.acik,
      })
      if (error) throw error
      return (data as number | null) ?? null
    },
    onSuccess: (_d, girdi) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['ucret', girdi.bilet_id] })
    },
  })
}

/**
 * 108: the Otopark switch. Off drops the parking fee at once ('KAPALI') —
 * since 119 a Personel's too; the Yönetici can undo it in Sorunlu olaylar ›
 * Hareketler. On: the fee is back. Only with a wash — the server refuses the
 * rest (`bilet_otopark`).
 */
export function useBiletOtopark() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (girdi: { bilet_id: string; acik: boolean }): Promise<string> => {
      const { data, error } = await supabase.rpc('bilet_otopark', {
        p_bilet_id: girdi.bilet_id,
        p_acik: girdi.acik,
      })
      if (error) throw error
      return data as string
    },
    onSuccess: (_d, girdi) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['ucret', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['sorunlu'] })
    },
  })
}

/**
 * 109: "Sabit fiyatlı veya misafir" (owner 02.12). kurus 0 = Misafir, > 0 =
 * Sabit fiyatlı. A Yönetici's applies at once (UYGULANDI); a Personel's waits
 * in Sorunlu olaylar (BEKLIYOR). The server checks everything again.
 */
export function useMisafirIste() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (girdi: { bilet_id: string; kurus: number; sebep: string }): Promise<string> => {
      const { data, error } = await supabase.rpc('bilet_misafir_iste', {
        p_bilet_id: girdi.bilet_id,
        p_kurus: girdi.kurus,
        p_sebep: girdi.sebep.trim(),
      })
      if (error) throw error
      return data as string
    },
    onSuccess: (_d, girdi) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['ucret', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['sorunlu'] })
      void qc.invalidateQueries({ queryKey: ['misafirler'] })
    },
  })
}

/** 109: withdraw a pending Sabit fiyatlı / Misafir request. */
export function useMisafirGeriAl() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (biletId: string): Promise<void> => {
      const { error } = await supabase.rpc('bilet_misafir_geri_al', { p_bilet_id: biletId })
      if (error) throw error
    },
    onSuccess: (_d, biletId) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', biletId] })
      void qc.invalidateQueries({ queryKey: ['sorunlu'] })
    },
  })
}

/**
 * 093: switch the Ticari araç fee on / off on an OPEN ticket — the wash's
 * pattern. The server refuses it on an abonman or an anlaşma (owner 29.11).
 */
export function useBiletTicari() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (girdi: { bilet_id: string; acik: boolean }): Promise<number | null> => {
      const { data, error } = await supabase.rpc('bilet_ticari', {
        p_bilet_id: girdi.bilet_id,
        p_acik: girdi.acik,
      })
      if (error) throw error
      return (data as number | null) ?? null
    },
    onSuccess: (_d, girdi) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['ucret', girdi.bilet_id] })
    },
  })
}

/**
 * 080: set, change or remove (kurus null) the agreed price on an OPEN ticket.
 * The server counts the time from entry. 111: a Yönetici's set applies at
 * once; a Personel's waits in Sorunlu olaylar; removing needs no approval.
 */
export function useBiletAnlasma() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (girdi: { bilet_id: string; kurus: number | null; saat: number | null }) => {
      const { error } = await supabase.rpc('bilet_anlasma', {
        p_bilet_id: girdi.bilet_id,
        p_kurus: girdi.kurus,
        p_saat: girdi.saat,
      })
      if (error) throw error
    },
    onSuccess: (_d, girdi) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['ucret', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['fazla', girdi.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['sorunlu'] })
    },
  })
}

/**
 * 112: Değiştir's fee applies at once ('UYGULANDI') — since 119 a
 * Personel's too; the Yönetici can undo it in Sorunlu olaylar › Hareketler.
 */
export function useUcretIste() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (g: { biletId: string; kurus: number; sebep: string }): Promise<string | null> => {
      const { data, error } = await supabase.rpc('bilet_ucret_iste', {
        p_bilet_id: g.biletId,
        p_kurus: g.kurus,
        p_sebep: g.sebep,
      })
      if (error) throw error
      return (data as string | null) ?? null
    },
    onSuccess: (_d, g) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', g.biletId] })
      void qc.invalidateQueries({ queryKey: ['ucret', g.biletId] })
      void qc.invalidateQueries({ queryKey: ['sorunlu'] })
    },
  })
}

/** 112: remove a hand-set fee (no approval); the tariff is back. */
export function useUcretGeriAl(rpc: 'bilet_ucret_kaldir') {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (biletId: string): Promise<void> => {
      const { error } = await supabase.rpc(rpc, { p_bilet_id: biletId })
      if (error) throw error
    },
    onSuccess: (_d, biletId) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', biletId] })
      void qc.invalidateQueries({ queryKey: ['ucret', biletId] })
      void qc.invalidateQueries({ queryKey: ['sorunlu'] })
    },
  })
}

/** 080: "Fazla süreyi ekle" — staff choose to charge the time past the deal. */
export function useAnlasmaFazla() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (bilet_id: string) => {
      const { error } = await supabase.rpc('bilet_anlasma_fazla', { p_bilet_id: bilet_id })
      if (error) throw error
    },
    onSuccess: (_d, bilet_id) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', bilet_id] })
      void qc.invalidateQueries({ queryKey: ['ucret', bilet_id] })
      void qc.invalidateQueries({ queryKey: ['fazla', bilet_id] })
    },
  })
}

/** 080: the extra time's price (tariff from the deal's end to now), for the button. */
export function useFazlaOnizleme(bilet: Bilet | null | undefined, aktif: boolean) {
  return useQuery({
    queryKey: ['fazla', bilet?.id, bilet?.anlasma_bitis ?? null, bilet?.anlasma_fazla_at ?? null],
    enabled: Boolean(bilet) && aktif,
    queryFn: async (): Promise<number> => {
      const { data, error } = await supabase.rpc('bilet_fazla_onizle', { p_bilet_id: bilet!.id })
      if (error) throw error
      return (data as number | null) ?? 0
    },
    refetchInterval: 30_000,
    staleTime: 0,
  })
}

export function useBiletKapat() {
  const invalidate = useGiseInvalidate()
  return useMutation({
    mutationKey: ['bilet_kapat'],
    retry: false,
    mutationFn: async (girdi: BiletKapatGirdi): Promise<BiletKapatSonuc> => {
      const { data, error } = await supabase.rpc('bilet_kapat', {
        p_bilet_id: girdi.bilet_id,
        p_odeme_yontemi: girdi.odeme_yontemi,
        p_ucret_override_kurus: girdi.ucret_override_kurus ?? null,
        p_sebep: girdi.sebep ?? null,
        p_foto: girdi.foto ?? null,
        p_kaynak: 'MOBIL',
        p_tahsil: girdi.tahsil ?? true,
      })
      if (error) throw error
      // rpc -> TABLE: one row, and it carries the amount ACTUALLY charged.
      const row = (data ?? [])[0] as BiletKapatSonuc | undefined
      if (!row) throw new Error('Tahsilat sonucu alınamadı.')
      return row
    },
    onSuccess: invalidate,
  })
}

/**
 * "Tahsilat al" (122, owner 05.12): the final fee paid upfront while the car
 * stays inside — a Giriş fişi range (`dakika`, priced by the server) or a
 * typed price (`kurus`). The payment waits in Onay as "Tahsilat alındı";
 * the exit then asks nothing more. Returns the amount taken.
 */
export function useOnTahsil() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (v: {
      bilet_id: string
      dakika: number | null
      kurus: number | null
      yontem: OdemeYontemi
    }): Promise<number> => {
      const { data, error } = await supabase.rpc('bilet_on_tahsil', {
        p_bilet_id: v.bilet_id,
        p_dakika: v.dakika,
        p_kurus: v.kurus,
        p_yontem: v.yontem,
      })
      if (error) throw error
      return data as number
    },
    onSuccess: (_d, v) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', v.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['ucret', v.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['onay'] })
      void qc.invalidateQueries({ queryKey: ['onay_ozet'] })
    },
  })
}

export function useBiletIptal() {
  const invalidate = useGiseInvalidate()
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async ({ bilet_id, sebep }: { bilet_id: string; sebep: string }) => {
      const { error } = await supabase.rpc('bilet_iptal', {
        p_bilet_id: bilet_id,
        p_sebep: sebep,
      })
      if (error) throw error
    },
    onSuccess: (_d, v) => {
      invalidate()
      void qc.invalidateQueries({ queryKey: ['bilet', v.bilet_id] })
    },
  })
}

export function usePuanKullan() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async ({ bilet_id, puan }: { bilet_id: string; puan: number }): Promise<number> => {
      const { data, error } = await supabase.rpc('puan_kullan', {
        p_bilet_id: bilet_id,
        p_puan: puan,
      })
      if (error) throw error
      return (data as number) ?? 0 // rpc -> scalar integer (indirim, kuruş)
    },
    onSuccess: (_d, v) => {
      void qc.invalidateQueries({ queryKey: ['acik_biletler'] })
      void qc.invalidateQueries({ queryKey: ['bilet', v.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['puan_durumu'] })
    },
  })
}

export function usePuanGeriAl() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (bilet_id: string) => {
      const { error } = await supabase.rpc('puan_kullanim_geri_al', { p_bilet_id: bilet_id })
      if (error) throw error
    },
    onSuccess: (_d, bilet_id) => {
      void qc.invalidateQueries({ queryKey: ['acik_biletler'] })
      void qc.invalidateQueries({ queryKey: ['bilet', bilet_id] })
      void qc.invalidateQueries({ queryKey: ['puan_durumu'] })
    },
  })
}

/** A car at the exit with no entry record — charges the lost-ticket fee. */
export function useKayipBilet() {
  const invalidate = useGiseInvalidate()
  return useMutation({
    retry: false, // it takes money
    mutationFn: async (girdi: {
      plaka: string
      odeme_yontemi: OdemeYontemi
      islem_id: string
    }): Promise<string> => {
      const { data, error } = await supabase.rpc('kayip_bilet_tahsil', {
        p_plaka: girdi.plaka,
        p_odeme_yontemi: girdi.odeme_yontemi,
        p_islem_id: girdi.islem_id,
      })
      if (error) throw error
      return data as string
    },
    onSuccess: invalidate,
  })
}

/**
 * Links an OCR read to the ticket it produced and flags it when the model's
 * confidence was below the settings threshold (029).
 *
 * Called AFTER bilet_ac rather than folded into it: adding a parameter to
 * bilet_ac would mean dropping and recreating the one entry point on the money
 * path, and an ambiguous overload there would break every entry. This failing
 * costs a badge, nothing more — which is why it is fire-and-forget.
 *
 * It also records `kabul_edilen` for the accuracy log, so it REPLACES the
 * separate usePlakaKabul call rather than joining it.
 */
export function useBiletOkumaBagla() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (g: { bilet_id: string; log_id: string; kabul: string }) => {
      const { error } = await supabase.rpc('bilet_okuma_bagla', {
        p_bilet_id: g.bilet_id,
        p_okuma_id: g.log_id,
        p_kabul: g.kabul,
      })
      if (error) throw error
    },
    // WITHOUT this the badge never shows on the screen the operator lands on.
    // bilet_ac's own onSuccess has already invalidated `acik_biletler` by the
    // time this RPC is even sent, so the list refetches while plaka_supheli is
    // still false and then sits there, correct-looking and wrong, until some
    // unrelated refetch happens.
    onSuccess: (_d, g) => {
      void qc.invalidateQueries({ queryKey: ['acik_biletler'] })
      void qc.invalidateQueries({ queryKey: ['bilet', g.bilet_id] })
    },
  })
}

/** "Doğru" — the operator checked the plate with their own eyes. */
export function useBiletPlakaDogrula() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (bilet_id: string) => {
      const { error } = await supabase.rpc('bilet_plaka_dogrula', { p_bilet_id: bilet_id })
      if (error) throw error
    },
    onSuccess: (_d, bilet_id) => {
      void qc.invalidateQueries({ queryKey: ['bilet', bilet_id] })
      void qc.invalidateQueries({ queryKey: ['acik_biletler'] })
    },
  })
}

/** "Yanlış, düzelt" — corrects the plate and clears the flag in one call. */
export function useBiletPlakaDuzelt() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (g: { bilet_id: string; plaka: string }) => {
      const { error } = await supabase.rpc('bilet_plaka_duzelt', {
        p_bilet_id: g.bilet_id,
        p_plaka: g.plaka,
      })
      if (error) throw error
    },
    onSuccess: (_d, g) => {
      void qc.invalidateQueries({ queryKey: ['bilet', g.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['acik_biletler'] })
    },
  })
}

/**
 * "Değiştir" → giriş saati (046). Any active staff, open tickets only, reason
 * required — re-checked server-side, audited, reported to the Yönetici.
 * Not retried: a lost reply followed by a retry is harmless (the same time is
 * a no-op), but a retry the operator did not ask for is not.
 */
export function useBiletGirisDuzelt() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (g: { bilet_id: string; giris_at: string; sebep: string }) => {
      const { error } = await supabase.rpc('bilet_giris_duzelt', {
        p_bilet_id: g.bilet_id,
        p_giris_at: g.giris_at,
        p_sebep: g.sebep,
      })
      if (error) throw error
    },
    onSuccess: (_d, g) => {
      void qc.invalidateQueries({ queryKey: ['bilet', g.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['acik_biletler'] })
      void qc.invalidateQueries({ queryKey: ['ucret', g.bilet_id] })
    },
  })
}

