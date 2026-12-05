-- ============================================================================
-- 120  Fark borcu: kısmen ödenmiş kapalı bilet, Ödeme topla kalanı alır
-- ============================================================================

begin;

-- 119'un sahip kararı (05.12): kapanmış, ödenmiş bilette değişiklik geri
-- alınınca ücret eski hâline döner, alınan para kalır, FARK BORÇ olur.
-- 094'ün kısıtı kapalı bilette yalnızca üç hâle izin veriyordu (hiç, tam,
-- yalnızca peşin); "kısmen ödenmiş" dördüncü hâl yoktu ve hareket_geri_al
-- biletler_tahsil_ck'ye takıldı (smoke PASS 212b). Bu göç:
--   · kısıtı genişletir: kapalı bilette alınan para 0 ile net ücret
--     arasında olabilir (fazlası hâlâ yasak — fazlası iade edilir);
--   · bilet_tahsil (Ödeme topla) kısmen ödenmiş bilette yalnızca kalanı
--     alır; gövde 094'ten BİREBİR, tek fark "zaten bir tahsilat kaydı var"
--     denetiminin yalnızca hiç alınmamış bilette çalışması.

alter table public.biletler drop constraint if exists biletler_tahsil_ck;
alter table public.biletler add constraint biletler_tahsil_ck
  check (durum <> 'KAPALI'
         or (tahsil_kurus >= 0 and tahsil_kurus <= ucret_kurus - indirim_kurus)
         or (pesin_kurus is not null and tahsil_kurus = pesin_kurus));

create or replace function public.bilet_tahsil(
  p_bilet_id      uuid,
  p_odeme_yontemi public.odeme_yontemi
) returns integer
language plpgsql security definer set search_path = public as $fn$
declare
  v_b       public.biletler;
  v_net     integer;
  v_kalan   integer;
  v_vardiya uuid;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_odeme_yontemi is null then
    raise exception 'Ödeme yöntemi zorunludur.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;

  if v_b.durum <> 'KAPALI' then
    raise exception 'Yalnızca çıkışı yapılmış bir bilet tahsil edilebilir.';
  end if;

  if not (public.is_yonetici()
          or coalesce(v_b.kapatan_vardiya_id = public.acik_vardiyam(), false)) then
    raise exception 'Bu bileti tahsil etme yetkiniz yok.';
  end if;

  if public.bilet_asim_bekliyor(v_b, v_b.cikis_at) then
    raise exception 'Süre aşımı: önce karar verin.';
  end if;

  v_net := v_b.ucret_kurus - v_b.indirim_kurus;
  if v_net <= 0 then
    raise exception 'Bu bilette tahsil edilecek ücret yok.';
  end if;
  v_kalan := v_net - v_b.tahsil_kurus;
  if v_kalan <= 0 then
    raise exception 'Bu biletin ödemesi zaten alınmış.';
  end if;

  -- 120: peşinden fazlası alınmışsa (Hareketler geri alması fark borcu
  -- bıraktı) yalnızca kalan alınır; ikinci kayıt bu yüzden olağan. Hiç
  -- alınmamış (tahsil ≤ peşin) bilette canlı kayıt varsa tutarsızlıktır.
  if v_b.tahsil_kurus <= coalesce(v_b.pesin_kurus, 0)
     and exists (select 1 from public.tahsilatlar t
              where t.bilet_id = p_bilet_id
                and not t.pesin                                     -- 094
                and t.iptal_of is null
                and t.durum <> 'REDDEDILDI'
                and not exists (select 1 from public.tahsilatlar r where r.iptal_of = t.id)) then
    raise exception 'Bu bilet için zaten bir tahsilat kaydı var.';
  end if;

  v_vardiya := public.acik_vardiyam();

  perform set_config('app.bilet_tahsil', p_bilet_id::text, true);
  update public.biletler
     set tahsil_kurus = v_b.tahsil_kurus + v_kalan, odeme_yontemi = p_odeme_yontemi
   where id = p_bilet_id;
  perform set_config('app.bilet_tahsil', '', true);

  insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by)
  values ('BILET', p_bilet_id, v_kalan, p_odeme_yontemi, v_vardiya, auth.uid());

  perform public.audit('bilet_sonradan_tahsil', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'tutar', v_kalan, 'yontem', p_odeme_yontemi,
                       'pesin', v_b.pesin_kurus));

  return v_kalan;
end
$fn$;


revoke all on function public.bilet_tahsil(uuid, public.odeme_yontemi) from public;
revoke all on function public.bilet_tahsil(uuid, public.odeme_yontemi) from anon, authenticated, service_role;
grant execute on function public.bilet_tahsil(uuid, public.odeme_yontemi) to authenticated;

do $do$
begin
  if not has_function_privilege('authenticated', 'public.bilet_tahsil(uuid, public.odeme_yontemi)', 'execute')
     or has_function_privilege('anon', 'public.bilet_tahsil(uuid, public.odeme_yontemi)', 'execute')
     or has_function_privilege('service_role', 'public.bilet_tahsil(uuid, public.odeme_yontemi)', 'execute') then
    raise exception 'DOĞRULAMA: bilet_tahsil yalnızca authenticated''a açık olmalı.';
  end if;
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.biletler'::regclass and conname = 'biletler_tahsil_ck') then
    raise exception 'DOĞRULAMA: biletler_tahsil_ck kurulmadı.';
  end if;
end
$do$;

commit;
