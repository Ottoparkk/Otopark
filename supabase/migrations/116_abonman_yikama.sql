-- ============================================================================
-- 116  Abonmanlı aracın yıkaması yeniden ücretli
-- ============================================================================

begin;

-- 112 bilet_ucreti'yi yeniden yazarken abonmanlı bileti 0'a çekti ve yıkamayı
-- da düşürdü: 110'a kadar abonmanlı araç yalnızca yıkamayı öderdi (078,
-- PASS 102c). Burada eski kural geri gelir:
--   · abonman            → yalnızca yıkama
--   · onaylı elle ücret  → bütün ücret (112, değişmedi)
--   · diğerleri          → fiyat + yıkama (110, değişmedi)
-- Aynı imza: yetkiler korunur. 112 çalıştırılmamışsa bu dosya çalışmaz.
do $do$
begin
  if to_regprocedure('public.bilet_ucret_onayla(uuid)') is null then
    raise exception '116 için önce 112 çalıştırılmalı.';
  end if;
end
$do$;

create or replace function public.bilet_ucreti(p_b public.biletler, p_cikis timestamptz)
returns integer
language sql stable set search_path = public as $$
  select case
           when p_b.abonman_id is not null then coalesce(p_b.yikama_kurus, 0)  -- 116
           when p_b.ucret_elle_kurus is not null then p_b.ucret_elle_kurus   -- 112
           else
             (case
                when p_b.otopark_kapali_at is not null then 0                -- 108
                when p_b.misafir_kurus is not null then p_b.misafir_kurus      -- 097
                when p_b.anlasma_kurus is not null then
                  p_b.anlasma_kurus
                  + case when p_b.anlasma_fazla_at is not null
                         then public.ucret_hesapla(p_b.anlasma_bitis,
                                                   greatest(p_cikis, p_b.anlasma_bitis),
                                                   p_b.tarife_id)
                         else 0 end
                  + case when p_b.giris_modu = 'PESIN'                      -- 094
                         then coalesce(p_b.ticari_kurus, 0) else 0 end
                else
                  public.ucret_hesapla(p_b.giris_at, p_cikis, p_b.tarife_id)  -- 110
                  + coalesce(p_b.ticari_kurus, 0)                          -- 093
              end)
             + coalesce(p_b.yikama_kurus, 0)
         end;
$$;

-- ------------------------------------------------------------ doğrulama --
do $do$
begin
  if public.bilet_ucreti(jsonb_populate_record(null::public.biletler, jsonb_build_object(
       'abonman_id', gen_random_uuid(), 'yikama_kurus', 15000, 'giris_at', now())), now()) <> 15000 then
    raise exception 'DOĞRULAMA: abonmanlı aracın yıkaması ücretli olmalı.';
  end if;
end
$do$;

commit;
