-- ============================================================================
-- 134  Gişe kartı: giriş ve çıkış 21:00 gününde
-- ============================================================================

begin;

-- Sahip 17.12: Gişe'nin üst kartı artık para göstermez; İçeride ile günün
-- giriş ve çıkış sayısını gösterir, gün de Rapor'daki gibi 21:00'de döner
-- (D−1 21:00 → D 21:00, İstanbul).
--
-- gunluk_ozet'e iki alan eklenir: giris, cikis. Sayım kuralı Günlük rapor'un
-- (128, gunluk_rapor_verisi) kuralıdır; kart ile 21:00 bildirimi aynı sayıyı
-- söyler. PASS 248 ikisini karşılaştırır.
--
-- Eski alanlar (toplam_kurus, arac_sayisi) yerinde kalır: henüz yenilenmemiş
-- telefonlar onları okuyor. Dönüş biçimi değiştiği için fonksiyon silinip
-- yeniden kurulur (Postgres "or replace" ile alan eklemeye izin vermez).

do $$
begin
  if to_regprocedure('public.gunluk_rapor_verisi(date)') is null then
    raise exception '134: 128 koşulmamış — gunluk_rapor_verisi yok';
  end if;
end $$;

drop function if exists public.gunluk_ozet();

create function public.gunluk_ozet()
returns table (toplam_kurus bigint, arac_sayisi bigint, doluluk integer, kapasite integer,
               giris integer, cikis integer)
language plpgsql stable security definer set search_path = public as $fn$
declare
  v_gun date := (now() at time zone 'Europe/Istanbul')::date;
  -- 124: 21:00'den sonra yarının günü.
  v_bas timestamptz := (((now() at time zone 'Europe/Istanbul') + interval '3 hours')::date - 1 + time '21:00')
                       at time zone 'Europe/Istanbul';
  v_bit timestamptz := v_bas + interval '1 day';
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;

  return query
  select
    (select coalesce(sum(t.tutar_kurus), 0)::bigint from public.tahsilatlar t
      where (t.created_at at time zone 'Europe/Istanbul')::date = v_gun),
    (select count(*)::bigint from public.biletler b
      where (b.giris_at at time zone 'Europe/Istanbul')::date = v_gun
        and b.durum <> 'IPTAL'),
    (select count(*)::integer from public.biletler b where b.durum = 'ACIK'),
    (select o.kapasite from public.otopark_ayarlari o where o.id = 1),
    (select count(*)::integer from public.biletler b
      where b.giris_at >= v_bas and b.giris_at < v_bit),
    (select count(*)::integer from public.biletler b
      where b.durum = 'KAPALI' and b.cikis_at >= v_bas and b.cikis_at < v_bit);
end
$fn$;

revoke all on function public.gunluk_ozet() from public;
revoke all on function public.gunluk_ozet() from anon, authenticated, service_role;
grant execute on function public.gunluk_ozet() to authenticated;

do $do$
begin
  if not has_function_privilege('authenticated', 'public.gunluk_ozet()', 'execute')
     or has_function_privilege('anon', 'public.gunluk_ozet()', 'execute')
     or has_function_privilege('service_role', 'public.gunluk_ozet()', 'execute') then
    raise exception 'DOĞRULAMA: gunluk_ozet yalnızca authenticated rolüne açık olmalı.';
  end if;
end
$do$;

commit;
