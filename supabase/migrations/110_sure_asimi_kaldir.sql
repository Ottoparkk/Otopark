-- ============================================================================
-- 110  Süre aşımı kalkar: ücret her zaman tarifenin tam fiyatı
-- ============================================================================

begin;

-- Sahip 02.12: "kademe aşıldı" (süre aşımı, 082) tamamen kalksın.
--   · 082 normal bileti ilk kademede (200 ₺) tutuyor, tam fiyat için bir
--     kişinin kararını bekliyordu. Kamera karar veremediği için kameranın
--     kapattığı her bilet 200 ₺'de takılı kalıyordu; 104'ten beri Gişe'nin
--     "Sadece çıkış ver"i de.
--   · Artık ücret her zaman kalınan sürenin tam tarife fiyatı (bilet_ucreti).
--     Karar paneli yok, "Önce süre aşımı için karar verin" yok.
--   · bilet_asim_bekliyor hep false döner: bilet_kapat, bilet_kapat_saatli,
--     bilet_tahsil, fis_basildi, istisna_cikis(_onizle) ve acik_bilet_ara onu
--     çağırır; büyük gövdeleri yeniden yazmadan hepsi karar beklemez olur.
--   · bilet_asim_karar ve bilet_asim_onizle durur (geçmiş, eski sürümler)
--     ama kimse çağıramaz. asim_karar* sütunları geçmiş olarak kalır;
--     SURE_ASIMI bildirim türü enum'da kalır, artık gönderilmez.
--   · Bir kez: ödemesi alınmamış, ilk kademede kapanmış bütün biletler tam
--     fiyata çekilir (sahip: "all unpaid ones"). Ödemesi alınmış bilet asla
--     değişmez; "ilk kademe kalsın" (ILK) denmiş, elle ücretli, ücretsiz
--     çıkışlı, abonman / misafir / anlaşmalı / puanlı bilet olduğu gibi.
--
-- Smoke test: PASS 108–111, 180, 181 yeni kurala göre; PASS 194 düzeltme.

-- ------------------------------------------------------- tek fiyat yeri ---
-- 108'in gövdesi; tek fark: ilk kademe tavanı yok. 082'nin iki dalı
-- (asim_karar = 'TAM' ve tavanlı else) tek dal oldu. Aynı imza: yetkiler
-- korunur.
create or replace function public.bilet_ucreti(p_b public.biletler, p_cikis timestamptz)
returns integer
language sql stable set search_path = public as $$
  select (case
            when p_b.abonman_id is not null then 0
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
         + coalesce(p_b.yikama_kurus, 0);
$$;

-- ------------------------------------------------- süre aşımı yok ---------
-- Yalnızca eski çağıranlar derlensin diye durur. Aynı imza.
create or replace function public.bilet_asim_bekliyor(p_b public.biletler, p_cikis timestamptz)
returns boolean
language sql stable set search_path = public as $$
  select false;
$$;

-- ------------------------------------------- karar / önizleme kapalı ------
revoke all on function public.bilet_asim_karar(uuid, boolean) from public;
revoke all on function public.bilet_asim_karar(uuid, boolean) from anon, authenticated, service_role;
revoke all on function public.bilet_asim_onizle(uuid, timestamptz) from public;
revoke all on function public.bilet_asim_onizle(uuid, timestamptz) from anon, authenticated, service_role;

-- ------------------------------------------- takılı biletleri düzelt ------
-- Ödemesi alınmamış, ilk kademede kapanmış biletleri tam fiyata çeker.
-- 082'nin koruma istisnası (app.bilet_asim): kapanmış bilette yalnızca
-- ücret ve karar izi değişebilir. Kaç bilet değiştiğini döner. Kimseye
-- açık değil; aşağıda bir kez çağrılır (smoke PASS 194 da çağırır).
create or replace function public.sure_asimi_ucret_duzelt()
returns integer
language plpgsql security definer set search_path = public as $fn$
declare
  v_b    public.biletler;
  v_yeni integer;
  v_n    integer := 0;
begin
  for v_b in
    select b.*
      from public.biletler b
     where b.durum = 'KAPALI'
       and b.cikis_at is not null
       and b.tahsil_kurus = 0
       and coalesce(b.indirim_kurus, 0) = 0
       and b.asim_karar is null
       and b.ucretsiz_sebep is null
       and not coalesce(b.ucret_degistirildi, false)
       and b.abonman_id is null
       and b.misafir_kurus is null
       and b.anlasma_kurus is null
       and b.pesin_kurus is null
       and b.otopark_kapali_at is null
       and not exists (select 1 from public.tahsilatlar t
                        where t.bilet_id = b.id
                          and t.iptal_of is null
                          and t.durum <> 'REDDEDILDI')
     order by b.cikis_at
     for update of b
  loop
    v_yeni := public.bilet_ucreti(v_b, v_b.cikis_at);
    if v_yeni is null or v_yeni <= v_b.ucret_kurus then
      continue;
    end if;
    perform set_config('app.bilet_asim', v_b.id::text, true);
    update public.biletler set ucret_kurus = v_yeni where id = v_b.id;
    perform set_config('app.bilet_asim', '', true);
    perform public.audit('bilet_sure_asimi_kaldirildi', 'biletler', v_b.id,
      jsonb_build_object('plaka', v_b.plaka, 'eski', v_b.ucret_kurus, 'yeni', v_yeni,
                         'cikis_at', v_b.cikis_at, 'cikis_kaynak', v_b.cikis_kaynak));
    v_n := v_n + 1;
  end loop;
  return v_n;
end
$fn$;

revoke all on function public.sure_asimi_ucret_duzelt() from public;
revoke all on function public.sure_asimi_ucret_duzelt() from anon, authenticated, service_role;

do $do$
declare
  v_n integer;
begin
  v_n := public.sure_asimi_ucret_duzelt();
  raise notice '110: % bilet tam fiyata çekildi.', v_n;
end
$do$;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  v_fn text;
begin
  foreach v_fn in array array['public.bilet_asim_karar(uuid, boolean)',
                              'public.bilet_asim_onizle(uuid, timestamptz)',
                              'public.sure_asimi_ucret_duzelt()',
                              'public.bilet_asim_bekliyor(public.biletler, timestamptz)',
                              'public.ilk_kademe_kurus(uuid)'] loop
    if has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % kimseye açık olmamalı.', v_fn;
    end if;
  end loop;
  if exists (select 1 from public.biletler b
              where b.durum = 'KAPALI' and b.tahsil_kurus = 0 and b.asim_karar is null
                and b.ucretsiz_sebep is null and not coalesce(b.ucret_degistirildi, false)
                and b.abonman_id is null and b.misafir_kurus is null and b.anlasma_kurus is null
                and b.pesin_kurus is null and b.otopark_kapali_at is null
                and coalesce(b.indirim_kurus, 0) = 0
                and not exists (select 1 from public.tahsilatlar t
                                 where t.bilet_id = b.id and t.iptal_of is null and t.durum <> 'REDDEDILDI')
                and b.ucret_kurus < public.bilet_ucreti(b, b.cikis_at)) then
    raise exception 'DOĞRULAMA: tam fiyata çekilmemiş ödemesiz bilet kaldı.';
  end if;
end
$do$;

commit;
