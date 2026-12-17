import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../../lib/supabase'
import type { Bildirim, BildirimTur, Profile } from '../../lib/types'

/**
 * Unread badge count.
 *
 * `enabled` is passed in rather than checked here. Since 045 Personel receive
 * notifications too (unread plates), so every caller passes true; the RLS
 * policy re-checks the CURRENT role on every read, so a demoted user still
 * sees only what their role may see.
 */
export function useOkunmamisSayisi(enabled: boolean) {
  return useQuery({
    queryKey: ['bildirim_sayisi'],
    enabled,
    queryFn: async (): Promise<number> => {
      const { count, error } = await supabase
        .from('notifications')
        .select('id', { count: 'exact', head: true })
        .is('read_at', null)
      if (error) throw error
      return count ?? 0
    },
    staleTime: 30_000,
    refetchInterval: 120_000,
  })
}

/**
 * One tab or filter of Bildirimler (owner 15.12): asked per type list, so a
 * busy camera day cannot push the Personel rows out of a shared 100.
 */
export function useBildirimler(turler: BildirimTur[]) {
  return useQuery({
    queryKey: ['bildirimler', turler.join(',')],
    queryFn: async (): Promise<Bildirim[]> => {
      const { data, error } = await supabase
        .from('notifications')
        .select('*')
        .in('tur', turler)
        .order('created_at', { ascending: false })
        .limit(100)
      if (error) throw error
      return data as Bildirim[]
    },
  })
}

/**
 * The unread rows (id + type, newest first) as the screen opens: the tab
 * counts and the blue dots come from this snapshot, because opening the
 * screen marks everything read a moment later.
 */
export function useOkunmamislar() {
  return useQuery({
    queryKey: ['bildirim_okunmamis'],
    gcTime: 0,
    staleTime: Infinity,
    queryFn: async (): Promise<{ id: string; tur: BildirimTur }[]> => {
      const { data, error } = await supabase
        .from('notifications')
        .select('id,tur')
        .is('read_at', null)
        .order('created_at', { ascending: false })
        .limit(500)
      if (error) throw error
      return data as { id: string; tur: BildirimTur }[]
    },
  })
}

/** Marks everything currently unread as read — called when the screen opens. */
export function useHepsiniOkundu() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async () => {
      const { error } = await supabase
        .from('notifications')
        .update({ read_at: new Date().toISOString() })
        .is('read_at', null)
      if (error) throw error
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ['bildirimler'] })
      void qc.invalidateQueries({ queryKey: ['bildirim_sayisi'] })
    },
  })
}

/** Own name and notification preferences. rol/durum have NO client write path. */
export function useProfilGuncelle() {
  const qc = useQueryClient()
  return useMutation({
    retry: false,
    mutationFn: async (yama: Partial<Pick<Profile, 'ad_soyad' | 'notif_prefs'>>) => {
      const { data: sess } = await supabase.auth.getUser()
      const id = sess.user?.id
      if (!id) throw new Error('Oturum bulunamadı.')
      const { error } = await supabase.from('profiles').update(yama).eq('id', id)
      if (error) throw error
    },
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ['profil'] })
    },
  })
}
