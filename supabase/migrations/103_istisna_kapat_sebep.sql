-- ============================================================================
-- 103  Çözülmemiş kaydı kapatmak sebep ister
-- ============================================================================

begin;

-- Sahip (01.12): çözülmemiş kaydı Kapat ile kapatan herkes — Personel de
-- Yönetici de — sebep yazar. Sebep kaydın notu olur, Yönetici onu Kapatılan
-- sekmesinde görür. Boş ya da yalnızca boşluk reddedilir, kart açık kalır.
-- Sınır sunucuda (uygulama ve terminal de alanı zorunlu tutar).
--
-- Gövde 075'ten BİREBİR; tek ek sebep denetimi. Aynı imza → create or replace
-- yetkileri korur; yine de aşağıda yeniden kurulup sınanır. Smoke PASS 179
-- (PASS 94b artık sebeple kapatır).

-- ----------------------------------------------------------- istisna_coz --
create or replace function public.istisna_coz(p_id uuid, p_not text default null)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  -- 103
  if nullif(btrim(coalesce(p_not, '')), '') is null then
    raise exception 'Kapatmak için sebep yazın.';
  end if;
  update public.istisnalar
     set cozuldu_by = auth.uid(), cozuldu_at = now(), cozum_notu = nullif(btrim(p_not), ''),
         kapatildi = true
   where id = p_id and cozuldu_at is null;
end $$;

revoke all on function public.istisna_coz(uuid, text)
  from public, anon, authenticated, service_role;
grant execute on function public.istisna_coz(uuid, text) to authenticated;

-- ------------------------------------------------------------ doğrulama ---
do $do$
begin
  if not has_function_privilege('authenticated', 'public.istisna_coz(uuid, text)', 'execute')
     or has_function_privilege('anon', 'public.istisna_coz(uuid, text)', 'execute')
     or has_function_privilege('service_role', 'public.istisna_coz(uuid, text)', 'execute') then
    raise exception '103: istisna_coz yetkileri yanlış';
  end if;
  if position('sebep yazın' in pg_get_functiondef('public.istisna_coz(uuid, text)'::regprocedure)) = 0 then
    raise exception '103: istisna_coz 103 gövdesinde değil';
  end if;
end
$do$;

commit;
