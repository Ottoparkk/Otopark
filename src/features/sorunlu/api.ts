import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../../lib/supabase'
import type { Bilet } from '../../lib/types'
import { useIptalTalepleri } from '../finans/api'
import { useKasaSayimTalepleri } from '../rapor/api'
import type { Hareket } from './hareketler'

/**
 * Sorunlu olaylar (owner 02.12, 05.12): Onaylar — what waits for the
 * Yönetici's decision (Bilet iptali, whose hooks stay in finans/api.ts, and
 * Misafir & Sabit fiyat) — and Hareketler (119): the changes that applied at
 * once, which the Yönetici can undo. Yönetici-only: the RPCs re-check.
 */

/** 109: open tickets whose Sabit fiyatlı / Misafir request waits for a decision. */
export function useMisafirTalepleri(enabled = true) {
  return useQuery({
    enabled,
    queryKey: ['sorunlu', 'misafir'],
    queryFn: async (): Promise<Bilet[]> => {
      const { data, error } = await supabase
        .from('biletler')
        .select('*')
        .eq('durum', 'ACIK')
        .not('misafir_talebi_at', 'is', null)
        .order('misafir_talebi_at', { ascending: false })
      if (error) throw error
      return (data ?? []) as Bilet[]
    },
  })
}

/**
 * Everything waiting in Sorunlu olaylar › Onaylar: Bilet iptali, Misafir &
 * Sabit fiyat and Kasa sayımı. The Onaylar chip and Gişe's button read this,
 * so the two numbers cannot drift. Yönetici screens only.
 */
export function useOnayBekleyenSayisi(): number {
  const iptal = useIptalTalepleri()
  const misafir = useMisafirTalepleri()
  const kasa = useKasaSayimTalepleri()
  return (iptal.data?.length ?? 0) + (misafir.data?.length ?? 0) + (kasa.data?.length ?? 0)
}

/** The photos (and plate) of the tickets behind decided requests. */
export type KararBileti = Pick<
  Bilet,
  'id' | 'plaka' | 'giris_foto' | 'cikis_foto' | 'giris_yakin' | 'cikis_yakin' | 'yikama_kurus'
>

export function useKararBiletleri(ids: string[], enabled = true) {
  const anahtar = [...ids].sort()
  return useQuery({
    enabled: enabled && anahtar.length > 0,
    queryKey: ['sorunlu', 'karar_biletleri', anahtar.join(',')],
    queryFn: async (): Promise<Map<string, KararBileti>> => {
      const { data, error } = await supabase
        .from('biletler')
        .select('id, plaka, giris_foto, cikis_foto, giris_yakin, cikis_yakin, yikama_kurus')
        .in('id', anahtar)
      if (error) throw error
      return new Map(((data ?? []) as KararBileti[]).map((b) => [b.id, b]))
    },
  })
}

function tazele(qc: ReturnType<typeof useQueryClient>) {
  for (const k of ['sorunlu', 'iptal_talepleri', 'kararlar', 'acik_biletler', 'bilet', 'ucret', 'fazla', 'gunluk_ozet', 'misafirler', 'cikis_duzelt_talebi', 'bilet_tahsilat', 'cikan_biletler', 'vardiya_ozetim', 'onay', 'onay_ozet', 'kasa']) {
    void qc.invalidateQueries({ queryKey: [k] })
  }
}

/** 109: approve — the ticket gets the price and the plate joins Misafirler. */
export function useMisafirOnayla() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (biletId: string): Promise<void> => {
      const { error } = await supabase.rpc('bilet_misafir_onayla', { p_bilet_id: biletId })
      if (error) throw error
    },
    onSuccess: () => tazele(qc),
  })
}

export function useMisafirReddet() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (v: { id: string; sebep: string }): Promise<void> => {
      const { error } = await supabase.rpc('bilet_misafir_reddet', {
        p_bilet_id: v.id,
        p_sebep: v.sebep.trim() || null,
      })
      if (error) throw error
    },
    onSuccess: () => tazele(qc),
  })
}

/** 119: the last `gun` days of changes (Otopark, Anlaşma, Ücret, Çıkış), newest first. */
export function useHareketler(gun = 7, enabled = true) {
  return useQuery({
    enabled,
    queryKey: ['sorunlu', 'hareketler', gun],
    queryFn: async (): Promise<Hareket[]> => {
      const { data, error } = await supabase.rpc('hareketler_listesi', { p_gun: gun })
      if (error) throw error
      return (data ?? []) as Hareket[]
    },
  })
}

/** 119: undo one change; returns the ticket's fee, taken money and any refund. */
export function useHareketGeriAl() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (v: {
      id: number
      sebep: string
    }): Promise<{ ucret_kurus: number; tahsil_kurus: number; iade_kurus: number } | null> => {
      const { data, error } = await supabase.rpc('hareket_geri_al', {
        p_hareket_id: v.id,
        p_sebep: v.sebep.trim() || null,
      })
      if (error) throw error
      const r = (data ?? []) as { ucret_kurus: number; tahsil_kurus: number; iade_kurus: number }[]
      return r[0] ?? null
    },
    onSuccess: () => tazele(qc),
  })
}
