import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../app/providers/AuthProvider'
import { useGiseInvalidate } from '../gise/api'
import { fisYazdirir } from './fisIste'
import { parcala } from './fisSecenek'
import { rpcGirdisi, yikamaTuruCagrisi, type FisAyari, type GirisSecimi } from './girisModu'
import { qrKodu } from './qrKod'
import type { Bilet, Tarife } from '../../lib/types'

/** Whether this account gets the fiş buttons (Personel, owner 28.11). */
export function useFisYazdirir(): boolean {
  return fisYazdirir(useAuth().profile)
}

/** One print of a fiş (088 `fis_basimlari`). */
export interface FisBasimi {
  id: string
  bilet_id: string
  tur: 'GIRIS' | 'CIKIS'
  basan: string | null
  tahmin_dk: number | null
  /** 094: an entry fiş's settings (mode, band, switches, prepayment). */
  ayar?: FisAyari | null
  created_at: string
}

export type FisTur = FisBasimi['tur']

/**
 * Records an EXIT fiş print and returns its number (`returns integer` → a
 * bare scalar). The server refuses it while money is owed or the 082 decision
 * is pending — its Turkish text is what the sheet shows. The entry fiş goes
 * through useGirisFisiBas (094).
 */
export function useFisBasildi() {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: async (v: { biletId: string; tur: FisTur; tahminDk: number | null }): Promise<number> => {
      const { data, error } = await supabase.rpc('fis_basildi', {
        p_bilet_id: v.biletId,
        p_tur: v.tur,
        p_tahmin_dk: v.tahminDk,
      })
      if (error) throw error
      return data as number
    },
    onSuccess: (_n, v) => {
      void qc.invalidateQueries({ queryKey: ['fis_basimlari', v.biletId] })
      void qc.invalidateQueries({ queryKey: ['giris_fisleri'] })
    },
  })
}

/**
 * The tariff the ticket was priced with — its own snapshot (`tarife_id`), not
 * today's active one, so the choices match what the car will really pay.
 */
export function useBiletTarifesi(tarifeId: string | undefined) {
  return useQuery({
    queryKey: ['tarife', tarifeId],
    enabled: Boolean(tarifeId),
    staleTime: 5 * 60_000,
    queryFn: async (): Promise<Pick<Tarife, 'id' | 'tur' | 'kademeler'>> => {
      const { data, error } = await supabase
        .from('tarifeler')
        .select('id, tur, kademeler')
        .eq('id', tarifeId!)
        .single()
      if (error) throw error
      return data as Pick<Tarife, 'id' | 'tur' | 'kademeler'>
    },
  })
}

/**
 * 094: each band's parking price for this ticket (`giris_fisi_fiyatlari`,
 * full tariff, no wash / ticari). Map minute → kuruş. Up to 12 per call.
 */
export function useGirisFisiFiyatlari(biletId: string | undefined, dakikalar: number[], enabled: boolean) {
  return useQuery({
    queryKey: ['giris_fisi_fiyatlari', biletId, dakikalar],
    enabled: enabled && Boolean(biletId) && dakikalar.length > 0,
    staleTime: 60_000,
    queryFn: async (): Promise<Map<number, number>> => {
      const m = new Map<number, number>()
      for (const parca of parcala(dakikalar, 12)) {
        const { data, error } = await supabase.rpc('giris_fisi_fiyatlari', {
          p_bilet_id: biletId!,
          p_dakikalar: parca,
        })
        if (error) throw error
        for (const r of data as { dakika: number; kurus: number }[]) m.set(r.dakika, r.kurus)
      }
      return m
    },
  })
}

/**
 * 122: "Tahsilat al" range prices (`on_tahsil_fiyatlari`: tariff + oto
 * yıkama + Büyük araç, whatever deal or fixed price the ticket has) — the
 * amount `bilet_on_tahsil` charges. Map minute → kuruş. Up to 12 per call.
 */
export function useOnTahsilFiyatlari(biletId: string | undefined, dakikalar: number[], enabled: boolean) {
  return useQuery({
    queryKey: ['on_tahsil_fiyatlari', biletId, dakikalar],
    enabled: enabled && Boolean(biletId) && dakikalar.length > 0,
    staleTime: 60_000,
    queryFn: async (): Promise<Map<number, number>> => {
      const m = new Map<number, number>()
      for (const parca of parcala(dakikalar, 12)) {
        const { data, error } = await supabase.rpc('on_tahsil_fiyatlari', {
          p_bilet_id: biletId!,
          p_dakikalar: parca,
        })
        if (error) throw error
        for (const r of data as { dakika: number; kurus: number }[]) m.set(r.dakika, r.kurus)
      }
      return m
    },
  })
}

export interface GirisBasimSonucu {
  basim: number
  ayni: boolean
  pesin_kurus: number | null
  /** The ticket as the server left it — the paper is drawn from this. */
  bilet: Bilet
}

/**
 * 094: applies the fiş screen's choices to the ticket and records the print
 * (`giris_fisi_bas`): mode, band or deal, wash, ticari, and the prepayment —
 * an old one cancelled by a counter-entry when it changed. `returns table` →
 * an array of one row.
 */
export function useGirisFisiBas() {
  const qc = useQueryClient()
  const invalidate = useGiseInvalidate()
  return useMutation({
    mutationFn: async (v: { biletId: string; bilet: Bilet; secim: GirisSecimi }): Promise<GirisBasimSonucu> => {
      // 113: the wash's kind (normal / büyük) is set first; giris_fisi_bas
      // then keeps whichever wash the ticket carries.
      const tur = yikamaTuruCagrisi(v.bilet, v.secim)
      if (tur) {
        const y = await supabase.rpc(tur.rpc, { p_bilet_id: v.biletId, p_acik: true })
        if (y.error) throw y.error
      }
      const { data, error } = await supabase.rpc('giris_fisi_bas', rpcGirdisi(v.biletId, v.secim))
      if (error) throw error
      const r = (data as Omit<GirisBasimSonucu, 'bilet'>[] | null)?.[0] ?? { basim: 1, ayni: false, pesin_kurus: null }
      const b = await supabase.from('biletler').select('*').eq('id', v.biletId).single()
      if (b.error) throw b.error
      return { ...r, bilet: b.data as Bilet }
    },
    onSuccess: (r, v) => {
      qc.setQueryData(['bilet', v.biletId], r.bilet)
      invalidate()
      void qc.invalidateQueries({ queryKey: ['ucret', v.biletId] })
      void qc.invalidateQueries({ queryKey: ['fazla', v.biletId] })
      void qc.invalidateQueries({ queryKey: ['fis_basimlari', v.biletId] })
      void qc.invalidateQueries({ queryKey: ['giris_fisleri'] })
      void qc.invalidateQueries({ queryKey: ['onay'] })
      void qc.invalidateQueries({ queryKey: ['onay_ozet'] })
    },
  })
}

/**
 * 125 (owner 10.12): this Giriş fişi print's QR code (`giris_fisi_qr`), asked
 * once the print is recorded; each print gets a new code and the old paper
 * stops opening the ticket. A failure prints the fiş without a QR.
 */
export async function girisQrAl(biletId: string): Promise<string | null> {
  try {
    const { data, error } = await supabase.rpc('giris_fisi_qr', { p_bilet_id: biletId })
    return error ? null : qrKodu(data)
  } catch {
    return null
  }
}

/** A ticket's prints, oldest first (the detail screen's "Fiş: 14:05 · 2 kez"). */
export function useFisBasimlari(biletId: string | undefined, enabled = true) {
  return useQuery({
    queryKey: ['fis_basimlari', biletId],
    enabled: enabled && Boolean(biletId),
    queryFn: async (): Promise<FisBasimi[]> => {
      const { data, error } = await supabase
        .from('fis_basimlari')
        .select('*')
        .eq('bilet_id', biletId!)
        .order('created_at')
      if (error) throw error
      return data as FisBasimi[]
    },
  })
}

/**
 * Which of these tickets already have an entry fiş — Gişe marks recent camera
 * entries without one ("Gişe asks to print", owner 28.11).
 */
export function useGirisFisleri(biletIdleri: string[], enabled: boolean) {
  const ids = [...biletIdleri].sort()
  return useQuery({
    queryKey: ['giris_fisleri', ids],
    enabled: enabled && ids.length > 0,
    staleTime: 30_000,
    queryFn: async (): Promise<Set<string>> => {
      const { data, error } = await supabase
        .from('fis_basimlari')
        .select('bilet_id')
        .eq('tur', 'GIRIS')
        .in('bilet_id', ids)
      if (error) throw error
      return new Set((data as { bilet_id: string }[]).map((r) => r.bilet_id))
    },
  })
}
