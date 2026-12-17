-- ============================================================================
-- 132  Personel: başka Yönetici'nin ismi ve isim + PIN personelinin rolü
-- ============================================================================

begin;

-- Sahip 17.12, Yönetim › Personel yenilenirken:
--   1. Bir Yönetici başka bir Yönetici'nin ismini değiştiremez (kendi ismini
--      ve Personel'inkini değiştirir). Shopify POS'ta da yalnızca sahibi kendi
--      bilgisini değiştirir.
--   2. Uygulamada isim + PIN ile açılan personel (084, personel-olustur) Yönetici
--      yapılamaz: e-postası ve şifresi yok, uygulamaya giremez; yalnızca
--      terminalde PIN ile devralır.
-- Ekranda düğmeler gizlenir, ama sınır burası. personel_listesi ekrana
-- kimin isim + PIN personeli olduğunu söyler (pin_personeli), Rol değiştir
-- onlarda hiç görünmesin diye.

-- ------------------------------------------------------ pin_personeli -----
-- 084: personel-olustur hesabı app_metadata.pin_personel = true ile açar;
-- app_metadata'yı yalnızca service_role yazabilir, kullanıcı değiştiremez.
create or replace function public.pin_personeli(p_id uuid)
returns boolean
language sql stable security definer set search_path = public as $fn$
  select exists (select 1 from auth.users u
                  where u.id = p_id
                    and coalesce(u.raw_app_meta_data ->> 'pin_personel', '') = 'true');
$fn$;
revoke all on function public.pin_personeli(uuid) from public;
revoke all on function public.pin_personeli(uuid) from anon, authenticated, service_role;

-- ---------------------------------------------------- personel_listesi ---
-- Gövde 018'den birebir; pin_personeli kolonu eklendi. Dönüş tipi değiştiği
-- için drop + create.
drop function if exists public.personel_listesi();
create function public.personel_listesi()
returns table (
  id uuid, ad_soyad text, rol public.rol, durum public.kullanici_durum,
  maas_kurus integer, odeme_gunu smallint, maas_yontemi public.odeme_yontemi,
  created_at timestamptz, pin_personeli boolean
)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_yonetici() then
    raise exception 'Yetkiniz yok.';
  end if;
  return query
  select p.id, p.ad_soyad, p.rol, p.durum, p.maas_kurus, p.odeme_gunu,
         p.maas_yontemi, p.created_at, public.pin_personeli(p.id)
    from public.profiles p
   order by p.durum, p.ad_soyad;
end $$;
revoke all on function public.personel_listesi() from public;
revoke all on function public.personel_listesi() from anon, authenticated, service_role;
grant execute on function public.personel_listesi() to authenticated;

-- ------------------------------------------------------ approve_signup ----
-- Gövde 002'den birebir; isim + PIN kontrolü eklendi.
create or replace function public.approve_signup(p_id uuid, p_rol public.rol)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici kayıt onaylayabilir.';
  end if;
  if p_rol is null then
    raise exception 'Rol seçilmelidir.';
  end if;
  if p_rol = 'YONETICI' and public.pin_personeli(p_id) then
    raise exception 'İsim + PIN ile eklenen personel Yönetici yapılamaz.';
  end if;

  update public.profiles set rol = p_rol, durum = 'ACTIVE'
   where id = p_id and durum = 'PENDING';
  if not found then
    raise exception 'Onay bekleyen kullanıcı bulunamadı.';
  end if;

  perform public.audit('approve_signup', 'profiles', p_id, jsonb_build_object('rol', p_rol));
end $$;

-- ------------------------------------------------------------ set_role ----
-- Gövde 002'den birebir; isim + PIN kontrolü eklendi.
create or replace function public.set_role(p_id uuid, p_rol public.rol)
returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici rol değiştirebilir.';
  end if;
  if p_id = auth.uid() then
    raise exception 'Kendi rolünüzü değiştiremezsiniz.';
  end if;
  if p_rol = 'YONETICI' and public.pin_personeli(p_id) then
    raise exception 'İsim + PIN ile eklenen personel Yönetici yapılamaz.';
  end if;

  -- Serialise the count-then-decide (002).
  perform pg_advisory_xact_lock(hashtext('yonetici_sayisi'));

  if p_rol is distinct from 'YONETICI'
     and exists (select 1 from public.profiles p
                  where p.id = p_id and p.rol = 'YONETICI' and p.durum = 'ACTIVE')
     and (select count(*) from public.profiles p
           where p.rol = 'YONETICI' and p.durum = 'ACTIVE') <= 1 then
    raise exception 'Son aktif Yönetici görevden alınamaz.';
  end if;

  update public.profiles set rol = p_rol where id = p_id;
  perform public.audit('set_role', 'profiles', p_id, jsonb_build_object('rol', p_rol));
end $$;

-- ------------------------------------------------- personel_ad_degistir ---
-- Gövde 092'den birebir; başka Yönetici kontrolü eklendi.
create or replace function public.personel_ad_degistir(p_profile_id uuid, p_ad_soyad text)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_yeni text := regexp_replace(btrim(coalesce(p_ad_soyad, '')), '\s+', ' ', 'g');
  v_eski text;
  v_rol  public.rol;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici isim değiştirebilir.';
  end if;
  if char_length(v_yeni) < 2 or char_length(v_yeni) > 80 then
    raise exception 'İsim 2 ile 80 karakter arasında olmalı.';
  end if;

  select p.ad_soyad, p.rol into v_eski, v_rol from public.profiles p where p.id = p_profile_id for update;
  if not found then
    raise exception 'Kişi bulunamadı.';
  end if;
  if v_rol = 'YONETICI' and p_profile_id is distinct from auth.uid() then
    raise exception 'Başka bir Yönetici''nin ismi değiştirilemez.';
  end if;

  update public.profiles set ad_soyad = v_yeni where id = p_profile_id;

  perform public.audit('personel_ad_degistir', 'profiles', p_profile_id,
                       jsonb_build_object('eski', v_eski, 'yeni', v_yeni));
end
$fn$;

-- create or replace yetkileri korur; yine de kurallar yeniden yazılır.
revoke all on function public.approve_signup(uuid, public.rol) from public;
revoke all on function public.approve_signup(uuid, public.rol) from anon, authenticated, service_role;
grant execute on function public.approve_signup(uuid, public.rol) to authenticated;
revoke all on function public.set_role(uuid, public.rol) from public;
revoke all on function public.set_role(uuid, public.rol) from anon, authenticated, service_role;
grant execute on function public.set_role(uuid, public.rol) to authenticated;
revoke all on function public.personel_ad_degistir(uuid, text) from public;
revoke all on function public.personel_ad_degistir(uuid, text) from anon, authenticated, service_role;
grant execute on function public.personel_ad_degistir(uuid, text) to authenticated;

-- ---------------------------------------------------------- doğrulama -----
do $do$
declare
  v_fn text;
begin
  if has_function_privilege('authenticated', 'public.pin_personeli(uuid)', 'execute')
     or has_function_privilege('anon', 'public.pin_personeli(uuid)', 'execute')
     or has_function_privilege('service_role', 'public.pin_personeli(uuid)', 'execute') then
    raise exception 'DOĞRULAMA: pin_personeli kimseye açık olmamalı.';
  end if;
  foreach v_fn in array array['public.personel_listesi()',
                              'public.approve_signup(uuid, public.rol)',
                              'public.set_role(uuid, public.rol)',
                              'public.personel_ad_degistir(uuid, text)'] loop
    if not has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
    end if;
    if not exists (select 1 from pg_proc where oid = v_fn::regprocedure
                    and prosecdef and proconfig @> array['search_path=public']) then
      raise exception 'DOĞRULAMA: % SECURITY DEFINER + search_path=public değil.', v_fn;
    end if;
  end loop;
end
$do$;

commit;
