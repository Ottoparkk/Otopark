-- ============================================================================
-- 133  Kameranın günlük özeti kalktı
-- ============================================================================

begin;

-- Sahip 17.12: "kamera günlük özeti"ni kaldır, Günlük rapor (128-131) zaten
-- her gün 21:00'de giriş / çıkış / içeride sayılarını getiriyor.
--
-- Gece işi (run_gunluk_bakim, 058 → 083 → 101) kamera_gunluk_rapor()'u
-- çağırmaya devam eder; o fonksiyonu yeniden yazmak yerine özet fonksiyonu
-- artık hiçbir şey yazmaz ve false döner. İmza aynı, yetkiler aynı (kimseye
-- açık değil). Eski KAMERA_GUNLUK bildirimleri ve enum değeri geçmiş olarak
-- kalır; kamera_gunluk_sayim (sayım) dokunulmadan durur.

create or replace function public.kamera_gunluk_rapor(p_gun date default null) returns boolean
language plpgsql security definer set search_path = public as $fn$
begin
  return false;
end
$fn$;

revoke all on function public.kamera_gunluk_rapor(date) from public;
revoke all on function public.kamera_gunluk_rapor(date) from anon, authenticated, service_role;

do $do$
begin
  if has_function_privilege('anon', 'public.kamera_gunluk_rapor(date)', 'execute')
     or has_function_privilege('authenticated', 'public.kamera_gunluk_rapor(date)', 'execute')
     or has_function_privilege('service_role', 'public.kamera_gunluk_rapor(date)', 'execute') then
    raise exception 'DOĞRULAMA: kamera_gunluk_rapor kimseye açık olmamalı.';
  end if;
  if position('notify_yonetici' in pg_get_functiondef('public.kamera_gunluk_rapor(date)'::regprocedure)) > 0 then
    raise exception 'DOĞRULAMA: kamera_gunluk_rapor hâlâ bildirim yazıyor.';
  end if;
end
$do$;

commit;
