-- ============================================================================
-- 141  Çözülmemiş kayıtlar: Personel Çözülmüş ve Kapatılan'ı da görür
-- ============================================================================

begin;

-- Sahibin isteği 2026-12-31: Personel de Çözülmüş ve Kapatılan sekmelerini
-- görsün. 075 Personel'e yalnızca bekleyen kaydı (cozuldu_at boş) okutuyordu.
--
-- Yalnızca OKUMA kuralı değişir (003'teki ilk haline döner): Yönetici ve
-- Personel bütün kayıtları okur; onaysız kullanıcı hiçbirini görmez. Yazma
-- yetkisi yoktur ve gelmez: kapatmak istisna_coz ile, silmek yalnızca
-- Yönetici'de. Kayıtta para bilgisi yok. PASS 94 ve 261 sınar.

drop policy if exists istisnalar_select on public.istisnalar;
create policy istisnalar_select on public.istisnalar for select to authenticated
  using (public.is_staff());

do $$
begin
  if not (select relrowsecurity from pg_class where oid = 'public.istisnalar'::regclass) then
    raise exception '141: istisnalar tablosunda satır güvenliği kapalı';
  end if;
  if (select count(*) from pg_policies
       where schemaname = 'public' and tablename = 'istisnalar') <> 1 then
    raise exception '141: istisnalar tablosunda beklenmeyen bir kural var';
  end if;
  if has_table_privilege('authenticated', 'public.istisnalar', 'insert')
     or has_table_privilege('authenticated', 'public.istisnalar', 'update')
     or has_table_privilege('authenticated', 'public.istisnalar', 'delete')
     or has_table_privilege('anon', 'public.istisnalar', 'select') then
    raise exception '141: istisnalar yazmaya ya da anon rolüne açık';
  end if;
end $$;

commit;
