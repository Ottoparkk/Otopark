import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../../lib/supabase'
import type { Misafir } from '../../lib/types'
import type { MisafirGirdi } from './liste'

// 097: the table is written directly — RLS lets only a Yönetici see or touch
// a row, and a trigger audits every write (like the abonman edit).

export function useMisafirler() {
  return useQuery({
    queryKey: ['misafirler'],
    queryFn: async (): Promise<Misafir[]> => {
      const { data, error } = await supabase.from('misafirler').select('*').order('plaka')
      if (error) throw error
      return data as Misafir[]
    },
  })
}

function useMisafirInvalidate() {
  const qc = useQueryClient()
  return () => {
    void qc.invalidateQueries({ queryKey: ['misafirler'] })
    void qc.invalidateQueries({ queryKey: ['misafir_bul'] })
  }
}

export function useMisafirEkle() {
  const invalidate = useMisafirInvalidate()
  return useMutation({
    retry: false,
    mutationFn: async (girdi: MisafirGirdi) => {
      const { error } = await supabase.from('misafirler').insert(girdi)
      if (error) throw error
    },
    onSuccess: invalidate,
  })
}

/** Every field, the plate included (owner 29.11). Only future visits change. */
export function useMisafirGuncelle() {
  const invalidate = useMisafirInvalidate()
  return useMutation({
    retry: false,
    mutationFn: async ({ id, ...girdi }: MisafirGirdi & { id: string }) => {
      const { error } = await supabase.from('misafirler').update(girdi).eq('id', id)
      if (error) throw error
    },
    onSuccess: invalidate,
  })
}

export function useMisafirSil() {
  const invalidate = useMisafirInvalidate()
  return useMutation({
    retry: false,
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('misafirler').delete().eq('id', id)
      if (error) throw error
    },
    onSuccess: invalidate,
  })
}

/**
 * The gate's question (any staff, `misafir_bul`): is this plate a guest, and
 * for how much? Null when it is not. The list itself stays Yönetici only.
 */
export function useMisafirBul(plaka: string, enabled = true) {
  return useQuery({
    queryKey: ['misafir_bul', plaka],
    enabled: enabled && plaka.length >= 4,
    queryFn: async (): Promise<{ ucret_kurus: number; musteri_ad: string } | null> => {
      const { data, error } = await supabase.rpc('misafir_bul', { p_plaka: plaka })
      if (error) throw error
      return ((data ?? [])[0] as { ucret_kurus: number; musteri_ad: string }) ?? null
    },
  })
}
