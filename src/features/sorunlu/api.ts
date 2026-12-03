import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../../lib/supabase'
import type { Bilet, CikisDuzeltTalebi } from '../../lib/types'

/**
 * Sorunlu olaylar (owner 02.12): what waits for the Yönetici's decision,
 * one tab per kind. Bilet iptali's hooks stay in finans/api.ts (050), the
 * Otopark ücreti ones (108) live here. Yönetici-only: RLS lets a Personel
 * read open tickets, but the decisions are refused by the RPCs.
 */

/** 108: open tickets whose parking-fee drop waits for a decision. */
export function useOtoparkTalepleri(enabled = true) {
  return useQuery({
    enabled,
    queryKey: ['sorunlu', 'otopark'],
    queryFn: async (): Promise<Bilet[]> => {
      const { data, error } = await supabase
        .from('biletler')
        .select('*')
        .eq('durum', 'ACIK')
        .not('otopark_talebi_at', 'is', null)
        .order('otopark_talebi_at', { ascending: false })
      if (error) throw error
      return (data ?? []) as Bilet[]
    },
  })
}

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

/** 111: open tickets whose Anlaşmalı fiyat request waits for a decision. */
export function useAnlasmaTalepleri(enabled = true) {
  return useQuery({
    enabled,
    queryKey: ['sorunlu', 'anlasma'],
    queryFn: async (): Promise<Bilet[]> => {
      const { data, error } = await supabase
        .from('biletler')
        .select('*')
        .eq('durum', 'ACIK')
        .not('anlasma_talebi_at', 'is', null)
        .order('anlasma_talebi_at', { ascending: false })
      if (error) throw error
      return (data ?? []) as Bilet[]
    },
  })
}

/** 112: open tickets whose hand-set fee waits for a decision. */
export function useUcretTalepleri(enabled = true) {
  return useQuery({
    enabled,
    queryKey: ['sorunlu', 'ucret'],
    queryFn: async (): Promise<Bilet[]> => {
      const { data, error } = await supabase
        .from('biletler')
        .select('*')
        .eq('durum', 'ACIK')
        .not('ucret_talebi_at', 'is', null)
        .order('ucret_talebi_at', { ascending: false })
      if (error) throw error
      return (data ?? []) as Bilet[]
    },
  })
}

/**
 * 114: a closed ticket with the Çıkışı düzelt request that waits on it.
 * The list is the requests (their own table), each carrying its ticket.
 */
export type CikisDuzeltBileti = Bilet & { duzelt_talebi: CikisDuzeltTalebi }

export function useCikisDuzeltTalepleri(enabled = true) {
  return useQuery({
    enabled,
    queryKey: ['sorunlu', 'cikis_duzelt'],
    queryFn: async (): Promise<CikisDuzeltBileti[]> => {
      const { data, error } = await supabase
        .from('cikis_duzeltme_talepleri')
        .select('*, bilet:biletler(*)')
        .eq('durum', 'BEKLIYOR')
        .order('talep_at', { ascending: false })
      if (error) throw error
      type Satir = CikisDuzeltTalebi & { bilet: Bilet | null }
      return ((data ?? []) as Satir[])
        .filter((t) => t.bilet)
        .map(({ bilet, ...t }) => ({ ...(bilet as Bilet), duzelt_talebi: t }))
    },
  })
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
  for (const k of ['sorunlu', 'kararlar', 'acik_biletler', 'bilet', 'ucret', 'fazla', 'gunluk_ozet', 'misafirler', 'cikis_duzelt_talebi', 'bilet_tahsilat', 'cikan_biletler', 'vardiya_ozetim', 'onay', 'onay_ozet', 'kasa']) {
    void qc.invalidateQueries({ queryKey: [k] })
  }
}

export function useOtoparkOnayla() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (biletId: string): Promise<void> => {
      const { error } = await supabase.rpc('bilet_otopark_onayla', { p_bilet_id: biletId })
      if (error) throw error
    },
    onSuccess: () => tazele(qc),
  })
}

export function useOtoparkReddet() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (v: { id: string; sebep: string }): Promise<void> => {
      const { error } = await supabase.rpc('bilet_otopark_reddet', {
        p_bilet_id: v.id,
        p_sebep: v.sebep.trim() || null,
      })
      if (error) throw error
    },
    onSuccess: () => tazele(qc),
  })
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

/** 111: approve — the deal is set from the car's entry. */
export function useAnlasmaOnayla() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (biletId: string): Promise<void> => {
      const { error } = await supabase.rpc('bilet_anlasma_onayla', { p_bilet_id: biletId })
      if (error) throw error
    },
    onSuccess: () => tazele(qc),
  })
}

export function useAnlasmaReddet() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (v: { id: string; sebep: string }): Promise<void> => {
      const { error } = await supabase.rpc('bilet_anlasma_reddet', {
        p_bilet_id: v.id,
        p_sebep: v.sebep.trim() || null,
      })
      if (error) throw error
    },
    onSuccess: () => tazele(qc),
  })
}

/** 112: approve — the asked price becomes the ticket's whole fee. */
export function useUcretOnayla() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (biletId: string): Promise<void> => {
      const { error } = await supabase.rpc('bilet_ucret_onayla', { p_bilet_id: biletId })
      if (error) throw error
    },
    onSuccess: () => tazele(qc),
  })
}

export function useUcretReddet() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (v: { id: string; sebep: string }): Promise<void> => {
      const { error } = await supabase.rpc('bilet_ucret_reddet', {
        p_bilet_id: v.id,
        p_sebep: v.sebep.trim() || null,
      })
      if (error) throw error
    },
    onSuccess: () => tazele(qc),
  })
}

/** 114: approve — the correction is applied as it stands now. Takes the request's id. */
export function useCikisDuzeltOnayla() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (talepId: string): Promise<void> => {
      const { error } = await supabase.rpc('cikis_duzelt_onayla', { p_talep_id: talepId })
      if (error) throw error
    },
    onSuccess: () => tazele(qc),
  })
}

export function useCikisDuzeltReddet() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (v: { id: string; sebep: string }): Promise<void> => {
      const { error } = await supabase.rpc('cikis_duzelt_reddet', {
        p_talep_id: v.id,
        p_sebep: v.sebep.trim() || null,
      })
      if (error) throw error
    },
    onSuccess: () => tazele(qc),
  })
}
