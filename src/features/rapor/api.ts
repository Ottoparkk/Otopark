import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../../lib/supabase'
import type { RaporGunu } from './types'

/**
 * Rapor (21:00 day) and the day's kasa sayımı — 123 / 124.
 *
 * Every RPC here re-checks the role on the server: rapor_gunu refuses a
 * Personel's day older than today − 6 and never returns onay / beklenen /
 * fark to them; the four decisions are Yönetici-only. The client only asks.
 */

/** One 21:00 day ('YYYY-MM-DD' = D−1 21:00 → D 21:00), both roles. */
export function useRaporGunu(gun: string | undefined) {
  return useQuery({
    queryKey: ['rapor_gunu', gun],
    enabled: Boolean(gun),
    // An open day keeps moving while the screen is up; a closed one does not.
    refetchInterval: (q) => (q.state.data && !q.state.data.kapandi ? 60_000 : false),
    queryFn: async (): Promise<RaporGunu> => {
      const { data, error } = await supabase.rpc('rapor_gunu', { p_gun: gun })
      if (error) throw error
      return data as RaporGunu
    },
  })
}

/** A waiting count or correction, as Sorunlu olaylar › Onaylar lists it (Yönetici). */
export interface KasaSayimTalebi {
  tur: 'SAYIM' | 'DUZELTME'
  /** The count's id for SAYIM, the correction's id for DUZELTME — what the decision takes. */
  id: string
  sayim_id: string
  gun: string
  sayilan_kurus: number
  onceki_kurus: number | null
  yeni_kurus: number | null
  beklenen_kurus: number
  /** SAYIM: sayılan − beklenen. DUZELTME: yeni − beklenen (if approved). */
  fark_kurus: number
  isteyen_id: string | null
  istek_at: string
  notlar: string | null
  sebep: string | null
}

export function useKasaSayimTalepleri(enabled = true) {
  return useQuery({
    queryKey: ['kasa_sayim_talepleri'],
    enabled,
    queryFn: async (): Promise<KasaSayimTalebi[]> => {
      const { data, error } = await supabase.rpc('kasa_sayim_talepleri')
      if (error) throw error
      return (data ?? []) as KasaSayimTalebi[]
    },
  })
}

/**
 * Everything a count, a correction or a decision moves: the Rapor days, the
 * Onaylar list and its decided tabs, the Gişe card's "counted yet?" answer
 * (Task 6 reads rapor_gunu too), and the bell.
 */
function kasaTazele(qc: ReturnType<typeof useQueryClient>) {
  for (const k of [
    'rapor_gunu',
    'gun_raporu',
    'kasa_sayim_talepleri',
    'kararlar',
    'sorunlu',
    'bildirimler',
    'bildirim_sayisi',
  ]) {
    void qc.invalidateQueries({ queryKey: [k] })
  }
}

/**
 * Personel's 21:00 count (20:30–23:59 Istanbul; the server refuses outside).
 * The answer has no beklenen / fark — by design (123).
 */
export function useKasaSay() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (v: {
      sayilanKurus: number
      not?: string
    }): Promise<{ id: string; gun: string; durum: string }> => {
      const { data, error } = await supabase.rpc('kasa_say', {
        p_sayilan_kurus: v.sayilanKurus,
        p_not: v.not?.trim() || null,
      })
      if (error) throw error
      const satir = (data as { id: string; gun: string; durum: string }[] | null)?.[0]
      if (!satir) throw new Error('Sayım kaydedilemedi.')
      return satir
    },
    onSuccess: () => kasaTazele(qc),
  })
}

/** Correct a count: Personel → request (BEKLIYOR); Yönetici → applied at once. */
export function useKasaSayimDuzelt() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (v: {
      sayimId: string
      yeniKurus: number
      sebep: string
    }): Promise<{ id: string; durum: string }> => {
      const { data, error } = await supabase.rpc('kasa_sayim_duzelt', {
        p_sayim_id: v.sayimId,
        p_yeni_kurus: v.yeniKurus,
        p_sebep: v.sebep.trim(),
      })
      if (error) throw error
      const satir = (data as { id: string; durum: string }[] | null)?.[0]
      if (!satir) throw new Error('Düzeltme kaydedilemedi.')
      return satir
    },
    onSuccess: () => kasaTazele(qc),
  })
}

/* ------------------------------------------------ Yönetici decisions --- */

function karar(rpc: string) {
  return function useKarar() {
    const qc = useQueryClient()
    return useMutation({
      // Decisions never retry themselves: a silent replay decides twice.
      retry: false,
      mutationFn: async (id: string): Promise<void> => {
        const { error } = await supabase.rpc(rpc, { p_id: id })
        if (error) throw error
      },
      onSuccess: () => kasaTazele(qc),
    })
  }
}

function ret(rpc: string) {
  return function useRet() {
    const qc = useQueryClient()
    return useMutation({
      retry: false,
      mutationFn: async (v: { id: string; sebep?: string }): Promise<void> => {
        const { error } = await supabase.rpc(rpc, { p_id: v.id, p_sebep: v.sebep?.trim() || null })
        if (error) throw error
      },
      onSuccess: () => kasaTazele(qc),
    })
  }
}

/** Approve a waiting Personel count (id = kasa_sayimlari.id). */
export const useKasaSayimOnayla = karar('kasa_sayim_onayla')
/** Reject a waiting count; the day is "Sayılmadı" again. Reason optional. */
export const useKasaSayimReddet = ret('kasa_sayim_reddet')
/** Approve a waiting correction (id = kasa_sayim_duzeltmeleri.id). */
export const useKasaDuzeltmeOnayla = karar('kasa_duzeltme_onayla')
/** Reject a waiting correction; the old amount stays. Reason optional. */
export const useKasaDuzeltmeReddet = ret('kasa_duzeltme_reddet')
