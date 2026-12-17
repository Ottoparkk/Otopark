-- ============================================================================
-- 131  Günlük rapor her gün 21:00'de
-- ============================================================================

begin;

-- Sahip 17.12: 16.12'nin raporu 00:00'da geldi; kasa sayılmamıştı, 128'in
-- kuralı da sayımı bekliyordu. İstenen: rapor her gün 21:00'de, tek bildirim.
-- Kasa o ana kadar sayılmadıysa rapor zaten "❓ Kasa sayılmadı" der; sonradan
-- gelen sayım ikinci rapor göndermez (bağlantı /vardiya?gun=… günde bir kez
-- anahtarı, 128'deki gibi).
--
-- Değişen yalnızca cron'un 21:00 kolu: sayım şartı (p_zorla = false) kalktı.
-- 00:00 kolu yedek olarak kalır: 21:00 çalışması bir sebeple kaçarsa dünün
-- raporunu gönderir, gittiyse hiçbir şey yapmaz. Sayım tetiği de kalır: 21:00
-- kaçtıysa 21:00 sonrası sayım raporu hemen gönderir; gittiyse bir şey yapmaz.
create or replace function public.gunluk_rapor_cron_an(p_an timestamptz)
returns boolean
language plpgsql security definer set search_path = public as $fn$
declare
  v_yerel timestamp := p_an at time zone 'Europe/Istanbul';
begin
  if v_yerel::time >= time '21:00' then
    return public.gunluk_rapor_gonder_an(v_yerel::date, true, p_an);
  end if;
  return public.gunluk_rapor_gonder_an(v_yerel::date - 1, true, p_an);
end
$fn$;

-- create or replace yetkileri korur; yine de 128'in kuralı yeniden yazılır:
-- yalnızca cron (postgres) çağırır.
revoke all on function public.gunluk_rapor_cron_an(timestamptz) from public;
revoke all on function public.gunluk_rapor_cron_an(timestamptz) from anon, authenticated, service_role;

-- ---------------------------------------------------------- doğrulama -----
do $do$
declare
  v_fn text := 'public.gunluk_rapor_cron_an(timestamp with time zone)';
begin
  if has_function_privilege('authenticated', v_fn, 'execute')
     or has_function_privilege('anon', v_fn, 'execute')
     or has_function_privilege('service_role', v_fn, 'execute') then
    raise exception 'DOĞRULAMA: % kimseye açık olmamalı.', v_fn;
  end if;
  if not exists (select 1 from pg_proc where oid = v_fn::regprocedure
                  and prosecdef and proconfig @> array['search_path=public']) then
    raise exception 'DOĞRULAMA: % SECURITY DEFINER + search_path=public değil.', v_fn;
  end if;
end
$do$;

commit;
