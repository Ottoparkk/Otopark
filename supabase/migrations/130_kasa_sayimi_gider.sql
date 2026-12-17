-- ============================================================================
-- 130  Kasayı say: rapor_gunu'nda günün gideri (yalnızca Yönetici)
-- ============================================================================

begin;

-- Sahip 16.12, tasarım "A": Kasayı say'a basınca sayım ekranının üstünde
-- Finans'ın Net kartı gibi bir kart. Personel: bugünkü tahsilat (toplam,
-- Nakit / Kart / Havale), rapor_gunu'nun mevcut cevabı yeter. Yönetici: ek
-- olarak günün gideri ve Net (tahsilat − gider), gider varsa.
--
-- Gider = kasa_hareketleri'nin tur = 'GIDER' satırları, tarih = gün. Kasa
-- defteri satırı saat değil yalnızca tarih taşır (001), bu yüzden 21:00
-- penceresi değil o tarih; Kasa ve Finans da gideri tarihe göre gösterir.
-- Elle girilen GELIR satırları tahsilat değildir, karta girmez (bizim
-- kararımız; sahip istemedi).
--
-- rapor_gunu_an (124) değişmez: günlük rapor (128) ve smoke testi onu çağırır.
-- Yalnızca kullanıcıya açık sarmalayıcı, Yönetici'nin cevabına 'gider'
-- anahtarını ekler; Personel'in cevabında anahtar yoktur (kasa_hareketleri
-- RLS'i de Personel'e kapalı, 003).

create or replace function public.rapor_gunu(p_gun date)
returns jsonb
language sql stable security definer set search_path = public as $fn$
  select public.rapor_gunu_an(p_gun, now())
         || case when public.is_yonetici() then
              jsonb_build_object('gider', (
                select jsonb_build_object('kurus', coalesce(sum(k.tutar_kurus), 0)::bigint,
                                          'adet',  count(*))
                  from public.kasa_hareketleri k
                 where k.tur = 'GIDER' and k.tarih = p_gun))
            else '{}'::jsonb end;
$fn$;

-- create or replace yetkileri korur; yine de 124'ün kuralı yeniden yazılır.
revoke all on function public.rapor_gunu(date) from public;
revoke all on function public.rapor_gunu(date) from anon, authenticated, service_role;
grant execute on function public.rapor_gunu(date) to authenticated;

-- ---------------------------------------------------------- doğrulama -----
do $do$
declare
  v_fn text := 'public.rapor_gunu(date)';
begin
  if not has_function_privilege('authenticated', v_fn, 'execute')
     or has_function_privilege('anon', v_fn, 'execute')
     or has_function_privilege('service_role', v_fn, 'execute') then
    raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
  end if;
  if not exists (select 1 from pg_proc where oid = v_fn::regprocedure
                  and prosecdef and proconfig @> array['search_path=public']) then
    raise exception 'DOĞRULAMA: % SECURITY DEFINER + search_path=public değil.', v_fn;
  end if;
end
$do$;

commit;
