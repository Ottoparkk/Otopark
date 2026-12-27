-- ============================================================================
-- 135  Kasa sayımının başlangıç saati ayarda; araç girişi Personel'e bildirilir
-- ============================================================================

-- 019'un yolu: yeni enum değeri onu ekleyen işlemde KULLANILAMAZ (55P04) ve
-- SQL editörü dosyayı tek işlemde koşar. Bu yüzden değer aşağıda yalnızca
-- plpgsql gövdesinde geçer; o gövde ilk çalıştığında (commit'ten sonra) çözülür.
alter type public.bildirim_tur add value if not exists 'ARAC_GIRISI';

begin;

-- Sahip 27.12:
--   1. Personel'in kasayı saymaya başlayacağı saat Otopark ayarları › Kasa'da
--      bir ayar olur: otopark_ayarlari.sayim_baslangic. Varsayılan 20:30,
--      123'ün sabit saati; Yönetici değiştirmedikçe hiçbir şey değişmez.
--      Bitiş 23:59'da kalır. Başlangıç en geç 21:00 (rapor gününün dönüşü).
--   2. Kameranın açtığı her bilet Personel'e de "Araç girdi" diye bildirilir.
--      Yeni tür ARAC_GIRISI: KAMERA_HAREKET Yönetici'ye özeldir ve çıkışları
--      da taşır; ayrı tür, herkesin kendi Profil anahtarını korur.

do $$
begin
  if to_regprocedure('public.kasa_sayimi_gunu(timestamptz)') is null then
    raise exception '135: 123 koşulmamış — kasa_sayimi_gunu yok';
  end if;
end $$;

alter table public.otopark_ayarlari
  add column if not exists sayim_baslangic time not null default '20:30'
    check (sayim_baslangic <= time '21:00');
comment on column public.otopark_ayarlari.sayim_baslangic is
  '135: Personel kasa sayımını bu saatten 23:59''a kadar yapar (İstanbul).';

-- ---------------------------------------------------------- kasa sayımı ---
-- 123'ün penceresi, başlangıcı ayardan. İçindeyse o anın takvim günü, değilse
-- null. Yönetici'nin bu saatten sonraki kapanışı da günün sayımıdır (123).
create or replace function public.kasa_sayimi_gunu(p_an timestamptz)
returns date
language sql stable security definer set search_path = public as $fn$
  select case when (p_an at time zone 'Europe/Istanbul')::time
                   >= coalesce((select o.sayim_baslangic from public.otopark_ayarlari o where o.id = 1),
                               time '20:30')
              then (p_an at time zone 'Europe/Istanbul')::date end;
$fn$;

-- Gövde 123'ten BİREBİR; tek fark pencere hatasındaki saat.
create or replace function public.kasa_say_an(
  p_an timestamptz, p_sayilan_kurus integer, p_not text
) returns uuid
language plpgsql security definer set search_path = public as $fn$
declare
  v_gun      date := public.kasa_sayimi_gunu(p_an);
  v_not      text := nullif(btrim(coalesce(p_not, '')), '');
  v_vardiya  uuid;
  v_beklenen integer;
  v_id       uuid;
  v_ad       text;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  -- Yönetici günü kapanışla sayar (vardiya_kapat); bu yol Personel'in.
  if public.is_yonetici() then
    raise exception 'Yönetici günün sayımını Kasayı say (vardiya kapanışı) ile yapar.';
  end if;
  if p_sayilan_kurus is null or p_sayilan_kurus < 0 then
    raise exception 'Sayılan nakit negatif olamaz.';
  end if;
  if char_length(v_not) > 200 then
    raise exception 'Not en çok 200 karakter olabilir.';
  end if;
  if v_gun is null then
    -- 135: saat ayardan.
    raise exception 'Kasa sayımı % ile 23:59 arasında yapılır.',
      to_char(coalesce((select o.sayim_baslangic from public.otopark_ayarlari o where o.id = 1),
                       time '20:30'), 'HH24:MI');
  end if;

  -- Aynı günün sayımları (Personel ya da kapanış) sırayla yazılır.
  perform pg_advisory_xact_lock(hashtext('kasa_sayimi:' || v_gun::text));

  if exists (select 1 from public.kasa_sayimlari s
              where s.gun = v_gun and s.durum <> 'REDDEDILDI') then
    raise exception 'Bu günün kasa sayımı zaten yapıldı.';
  end if;

  select v.id into v_vardiya from public.vardiyalar v where v.kapanis_at is null limit 1;
  if v_vardiya is null then
    raise exception 'Açık kasa vardiyası yok.';
  end if;
  v_beklenen := public.kasa_beklenen();

  insert into public.kasa_sayimlari as s
    (gun, sayilan_kurus, beklenen_kurus, vardiya_id, sayan_id, sayim_at, notlar, durum)
  values (v_gun, p_sayilan_kurus, v_beklenen, v_vardiya, auth.uid(), p_an, v_not, 'BEKLIYOR')
  returning s.id into v_id;

  perform public.audit('kasa_sayim_talebi', 'kasa_sayimlari', v_id,
    jsonb_build_object('tur', 'SAYIM', 'gun', v_gun, 'talep_eden', auth.uid(),
                       'sayilan', p_sayilan_kurus, 'onceki', null::integer, 'yeni', null::integer,
                       'beklenen', v_beklenen, 'fark', p_sayilan_kurus - v_beklenen,
                       'sebep', v_not, 'ret_sebep', null::text));

  select coalesce(nullif(btrim(p.ad_soyad), ''), 'Personel') into v_ad
    from public.profiles p where p.id = auth.uid();
  -- Fark yalnızca Yönetici'ye giden bu bildirimde.
  perform public.notify_yonetici('KASA_SAYIM', 'Kasa sayımı onay bekliyor',
    coalesce(v_ad, 'Personel') || ' — ' || to_char(v_gun, 'DD.MM.YYYY')
      || ' · sayılan ' || (p_sayilan_kurus / 100.0)::numeric(12,2)
      || ' ₺ · fark ' || ((p_sayilan_kurus - v_beklenen) / 100.0)::numeric(12,2) || ' ₺',
    '/sorunlu');

  return v_id;
end
$fn$;

-- ---------------------------------------------------------- araç girişi ---
-- 019'un tetiği (kameranın açtığı her yeni bilet). Yönetici'nin satırı aynı;
-- ek: etkin her Personel'e ARAC_GIRISI. notify_kisi kapalı anahtarı ve pasif
-- hesabı atlar; işi yapanın kendisine gitmez (notify_yonetici gibi).
create or replace function public.kamera_giris_bildirimi() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform public.notify_yonetici(
    'KAMERA_HAREKET', 'Araç girdi',
    new.plaka || ' — kameradan giriş',
    '/gise/bilet/' || new.id);
  perform public.notify_kisi(
    p.id, 'ARAC_GIRISI', 'Araç girdi',
    new.plaka || ' — kameradan giriş',
    '/gise/bilet/' || new.id)
     from public.profiles p
    where p.rol = 'PERSONEL'
      and p.durum = 'ACTIVE'
      and p.id is distinct from auth.uid();
  return null;
end $$;

-- ---------------------------------------------------------------- yetki ---
revoke all on function public.kasa_sayimi_gunu(timestamptz) from public;
revoke all on function public.kasa_sayimi_gunu(timestamptz) from anon, authenticated, service_role;
revoke all on function public.kasa_say_an(timestamptz, integer, text) from public;
revoke all on function public.kasa_say_an(timestamptz, integer, text) from anon, authenticated, service_role;
revoke all on function public.kamera_giris_bildirimi() from public;
revoke all on function public.kamera_giris_bildirimi() from anon, authenticated, service_role;

do $do$
declare
  v_fn text;
  v_r  text;
begin
  foreach v_fn in array array['public.kasa_sayimi_gunu(timestamptz)',
                              'public.kasa_say_an(timestamptz, integer, text)',
                              'public.kamera_giris_bildirimi()'] loop
    foreach v_r in array array['anon', 'authenticated', 'service_role'] loop
      if has_function_privilege(v_r, v_fn, 'execute') then
        raise exception 'DOĞRULAMA: % işlevi % rolüne açık.', v_fn, v_r;
      end if;
    end loop;
  end loop;
  if not has_column_privilege('authenticated', 'public.otopark_ayarlari', 'sayim_baslangic', 'select')
     or not has_column_privilege('authenticated', 'public.otopark_ayarlari', 'sayim_baslangic', 'update') then
    raise exception 'DOĞRULAMA: sayim_baslangic uygulamadan okunamıyor ya da yazılamıyor.';
  end if;
  if not exists (select 1 from pg_enum e join pg_type t on t.oid = e.enumtypid
                  where t.typname = 'bildirim_tur' and e.enumlabel = 'ARAC_GIRISI') then
    raise exception 'DOĞRULAMA: ARAC_GIRISI türü eklenmedi.';
  end if;
end
$do$;

commit;
