import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../../lib/supabase'
import type { AcikBilet, BiletKapatSonuc, Istisna, OdemeYontemi, UcretsizSebep } from '../../lib/types'
import type { Sekme } from './kart'
import { KART_CIKIS_YOK, kartCikisSonucu, type KartCikisi, type KartCikisOnizleme } from './cikisSaati'
import { normalizePlaka } from '../../lib/plaka'
import { useGiseInvalidate } from '../gise/api'

/**
 * Events that could not become a ticket.
 *
 * Staff-readable on purpose: two of the four kinds — an exit with no open
 * ticket, and a plate matching several — are everyday typo problems rather
 * than camera problems, and they happen at the gate where they must be fixed.
 * The rows carry no financial data. Since 075 Personel read only the WAITING
 * rows (RLS); the Yönetici reads all three tabs.
 */
export function useIstisnalar(sekme: Sekme) {
  return useQuery({
    queryKey: ['istisnalar', sekme],
    queryFn: async (): Promise<Istisna[]> => {
      let q = supabase
        .from('istisnalar')
        .select('*')
        .order('created_at', { ascending: false })
        .limit(200)
      // 075: the three tabs. Personel can read only waiting rows (RLS); the
      // screen never asks them for the other two.
      if (sekme === 'BEKLEYEN') q = q.is('cozuldu_at', null)
      else if (sekme === 'KAPATILAN') q = q.eq('kapatildi', true)
      else q = q.not('cozuldu_at', 'is', null).or('kapatildi.is.null,kapatildi.eq.false')
      const { data, error } = await q
      if (error) throw error
      return data as Istisna[]
    },
    // 1.4.3 plan (owner, 2026-11-17): a new camera card shows within ~15 s
    // while this screen is open (was 60 s). Paused while the tab is hidden.
    refetchInterval: 15_000,
  })
}

/** Unresolved count, for the badge on the vehicles screen. */
export function useAcikIstisnaSayisi() {
  return useQuery({
    queryKey: ['istisna_sayisi'],
    queryFn: async (): Promise<number> => {
      const { count, error } = await supabase
        .from('istisnalar')
        .select('id', { count: 'exact', head: true })
        .is('cozuldu_at', null)
      if (error) throw error
      return count ?? 0
    },
    staleTime: 30_000,
    refetchInterval: 120_000,
  })
}

/**
 * Marking one resolved is an RPC, not an UPDATE: `istisnalar` has no write
 * policy at all, so who resolved it and when are stamped server-side and
 * cannot be back-dated from a client.
 */
export function useIstisnaCoz() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async ({ id, not }: { id: string; not: string | null }) => {
      const { error } = await supabase.rpc('istisna_coz', { p_id: id, p_not: not })
      if (error) throw error
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ['istisnalar'] })
      void qc.invalidateQueries({ queryKey: ['istisna_sayisi'] })
    },
  })
}

export interface IstisnaBiletSonuc {
  bilet_id: string
  plaka: string
  yer_kod: string | null
  /** The camera (or an earlier tap) had already opened this event's ticket. */
  zaten_vardi: boolean
}

/**
 * One tap on an unreadable plate: opens the entry ticket at the moment the
 * camera saw the car and closes the card, in one transaction (044). No
 * automatic retry: a refusal ("plate already inside") must reach the operator
 * as it is, and a repeated tap is safe — the server answers it with the same
 * ticket.
 */
export function useIstisnaBiletAc() {
  const qc = useQueryClient()
  const giseYenile = useGiseInvalidate()
  return useMutation({
    retry: false,
    mutationFn: async ({ id, plaka }: { id: string; plaka: string }) => {
      const { data, error } = await supabase.rpc('istisna_bilet_ac', { p_id: id, p_plaka: plaka })
      if (error) throw error
      return data as IstisnaBiletSonuc
    },
    onSettled: () => {
      // Settled, not success: on a refusal the row may still have changed
      // under us (another tap, a camera retry) and the list must show it.
      void qc.invalidateQueries({ queryKey: ['istisnalar'] })
      void qc.invalidateQueries({ queryKey: ['istisna_sayisi'] })
      giseYenile()
    },
  })
}

/**
 * Tek kapı "Çıkışta açık bilet bulunamadı" camera card → Giriş aç with the
 * entry time staff typed and a reason (072, owner 2026-11-18). The server
 * re-checks the time and the reason (bilet_giris_duzelt, 046), writes the
 * audit and tells the Yönetici. No automatic retry, same as above.
 */
export function useIstisnaBiletAcSaatli() {
  const qc = useQueryClient()
  const giseYenile = useGiseInvalidate()
  return useMutation({
    retry: false,
    mutationFn: async ({
      id,
      plaka,
      girisISO,
      sebep,
    }: {
      id: string
      plaka: string
      girisISO: string
      sebep: string
    }) => {
      const { data, error } = await supabase.rpc('istisna_bilet_ac_saatli', {
        p_id: id,
        p_plaka: plaka,
        p_giris_at: girisISO,
        p_sebep: sebep,
      })
      if (error) throw error
      return data as IstisnaBiletSonuc
    },
    onSettled: () => {
      void qc.invalidateQueries({ queryKey: ['istisnalar'] })
      void qc.invalidateQueries({ queryKey: ['istisna_sayisi'] })
      giseYenile()
    },
  })
}

/**
 * 105 (owner 02.12, 34KPC491): the card's Çıkış when the car left and its
 * entry was never counted — the ticket opens from the typed time, the card
 * stays open; the card's Çıkış then closes it at the card's time.
 * A repeat returns the same ticket.
 */
export function useIstisnaGirissizBiletAc() {
  const giseYenile = useGiseInvalidate()
  return useMutation({
    retry: false,
    mutationFn: async (g: { id: string; plaka: string; girisISO: string; sebep: string }) => {
      const { data, error } = await supabase.rpc('istisna_girissiz_bilet_ac', {
        p_id: g.id,
        p_plaka: g.plaka,
        p_giris_at: g.girisISO,
        p_sebep: g.sebep,
      })
      if (error) throw error
      return data as string
    },
    onSettled: () => giseYenile(),
  })
}

/**
 * 100 (owner 30.11): the card's Çıkış looks up the typed plate at once.
 * One row = exactly one open ticket with that plate whose entry is before the
 * card's time: the exit is recorded at the CARD's time and priced up to then.
 * No row = the warning on the card (cikisSaati.ts). A query, not a one-shot
 * call: switching the wash in the sheet re-prices it (yikama in the key).
 */
export function useKartCikisOnizleme(
  istisnaId: string | null,
  plaka: string,
  /** Whatever re-prices the ticket (wash, ticari, cap decision, points). */
  anahtar: unknown[] = [],
) {
  return useQuery({
    queryKey: ['istisna_cikis_onizle', istisnaId, plaka, ...anahtar],
    enabled: Boolean(istisnaId && plaka),
    queryFn: () => kartCikisOnizle(istisnaId!, plaka),
  })
}

export async function kartCikisOnizle(istisnaId: string, plaka: string): Promise<KartCikisOnizleme[]> {
  const { data, error } = await supabase.rpc('istisna_cikis_onizle', {
    p_istisna_id: istisnaId,
    p_plaka: plaka,
  })
  if (error) throw error
  return (data ?? []) as KartCikisOnizleme[]
}

export interface KartCikisGirdi {
  istisna_id: string
  bilet_id: string
  plaka: string
  odeme_yontemi: OdemeYontemi | null
  /** false = "Sadece çıkış ver" (unpaid, 027). */
  tahsil: boolean
  ucret_override_kurus?: number | null
  sebep?: string | null
  /** "Ücretsiz" (065) from the card: unpaid exit + free in one call. */
  ucretsiz?: { sebep: UcretsizSebep; not: string } | null
}

/** The exit at the card's time; the card moves to Çözülmüş (100). Never retried. */
export function useKartCikis() {
  const qc = useQueryClient()
  const giseYenile = useGiseInvalidate()
  return useMutation({
    mutationKey: ['istisna_cikis'],
    retry: false,
    mutationFn: async (g: KartCikisGirdi): Promise<BiletKapatSonuc> => {
      const { data, error } = await supabase.rpc('istisna_cikis', {
        p_istisna_id: g.istisna_id,
        p_bilet_id: g.bilet_id,
        p_plaka: g.plaka,
        p_odeme_yontemi: g.odeme_yontemi,
        p_tahsil: g.tahsil,
        p_ucret_override_kurus: g.ucret_override_kurus ?? null,
        p_sebep: g.sebep ?? null,
        p_ucretsiz_sebep: g.ucretsiz?.sebep ?? null,
        p_ucretsiz_not: g.ucretsiz?.not.trim() ?? null,
      })
      if (error) throw error
      const row = (data ?? [])[0] as BiletKapatSonuc | undefined
      if (!row) throw new Error('Çıkış sonucu alınamadı.')
      return row
    },
    onSettled: (_d, _e, g) => {
      void qc.invalidateQueries({ queryKey: ['istisnalar'] })
      void qc.invalidateQueries({ queryKey: ['istisna_sayisi'] })
      void qc.invalidateQueries({ queryKey: ['istisna_cikis_onizle'] })
      void qc.invalidateQueries({ queryKey: ['bilet', g.bilet_id] })
      void qc.invalidateQueries({ queryKey: ['cikan_biletler'] })
      giseYenile()
    },
  })
}

export type KartCikisHazirlik =
  | { tur: 'SAYFA'; kart: KartCikisi; bilet: AcikBilet }
  | { tur: 'UYARI'; metin: string }

/**
 * The card's Çıkış: the typed plate is looked up at once (100). The sheet
 * needs the ticket as the Gişe lists it (Tahsilat's `bilet`), so the one
 * open row with that id is read from the same search the Gişe uses.
 */
export async function kartCikisHazirla(istisnaId: string, plakaHam: string): Promise<KartCikisHazirlik> {
  const plaka = normalizePlaka(plakaHam)
  const s = kartCikisSonucu(plaka ? await kartCikisOnizle(istisnaId, plaka) : [])
  if (s.tur === 'UYARI') return s
  const { data, error } = await supabase.rpc('acik_bilet_ara', { p_q: s.onizleme.plaka })
  if (error) throw error
  const bilet = ((data ?? []) as AcikBilet[]).find((b) => b.id === s.onizleme.bilet_id)
  if (!bilet) return { tur: 'UYARI', metin: KART_CIKIS_YOK }
  return { tur: 'SAYFA', kart: { istisnaId, plaka, onizleme: s.onizleme }, bilet }
}
