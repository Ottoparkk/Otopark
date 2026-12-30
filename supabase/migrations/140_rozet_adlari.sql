-- ============================================================================
-- 140  Gişe rozeti neyin değiştiğini söyler (İçeride listesi)
-- ============================================================================

begin;

-- Sahip 31.12: "Değişim" yerine Anlaşmalı, Peşin, Sadece yıkama, Ücret değişti.
-- 122'nin gövdesi; dönüşün sonuna rozetin adını belirleyen beş alan eklenir.
-- Kural tek yerde, istemcidedir (src/lib/bilet.ts, `degisimler`). Alanlar yeni
-- bir şey açmaz: personel açık biletin satırını zaten okur (067). `degisim`
-- eski sürüm açık kalan telefonlar için durur.
-- Dönüş tipi değiştiği için fonksiyon düşürülüp yeniden kurulur.
drop function if exists public.acik_bilet_ara(text);

create function public.acik_bilet_ara(p_q text default null)
returns table (
  id uuid, plaka text, giris_at timestamptz,
  abonman_id uuid, park_yeri_id uuid, cikis_bekliyor_at timestamptz,
  indirim_kurus integer, puan_kullanilan integer, tarife_id uuid,
  gecikmeli_kayit boolean,
  notu_var boolean, ucret_kurus integer,
  plaka_supheli boolean,
  giris_by uuid, giris_kaynak public.kaynak,
  iptal_talebi boolean,
  iceride_goruldu_at timestamptz,                                  -- 077
  yikama_kurus integer,                                            -- 078
  anlasma_bitis timestamptz,                                       -- 080
  anlasma_fazla_at timestamptz,                                    -- 080
  asim_bekliyor boolean,                                           -- 082
  misafir_kurus integer,                                           -- 098
  degisim boolean,                                                 -- 119
  on_tahsil boolean,                                               -- 122
  anlasma_kurus integer, giris_modu text,                          -- 140
  otopark_kapali_at timestamptz,                                   -- 140
  ucret_elle_kurus integer, ucret_elle_sebep text                  -- 140
)
language plpgsql stable security definer set search_path = public as $fn$
declare v_q text := public.normalize_plaka(p_q);
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  return query
  select b.id, b.plaka, b.giris_at,
         b.abonman_id, b.park_yeri_id, b.cikis_bekliyor_at,
         b.indirim_kurus, b.puan_kullanilan, b.tarife_id, b.gecikmeli_kayit,
         (b.notlar is not null),
         public.bilet_ucreti(b, now()),                            -- 078
         b.plaka_supheli,
         b.giris_by, b.giris_kaynak,
         (b.iptal_talebi_at is not null),
         b.iceride_goruldu_at,
         b.yikama_kurus,
         b.anlasma_bitis,
         b.anlasma_fazla_at,
         public.bilet_asim_bekliyor(b, now()),                     -- 082
         b.misafir_kurus,                                          -- 098
         (b.otopark_kapali_at is not null or b.anlasma_kurus is not null
          or (b.ucret_elle_kurus is not null                       -- 119
              and not (b.on_tahsil and b.ucret_elle_sebep is not distinct from 'Tahsilat alındı'))),
         b.on_tahsil,                                              -- 122
         b.anlasma_kurus, b.giris_modu, b.otopark_kapali_at,       -- 140
         b.ucret_elle_kurus, b.ucret_elle_sebep                    -- 140
    from public.biletler b
   where b.durum = 'ACIK'
     and (v_q = '' or b.plaka like '%' || v_q || '%'
                   or (length(v_q) >= 3 and right(b.plaka, length(v_q)) = v_q))
   order by
     case when v_q = '' then 2
          when b.plaka = v_q then 0
          when b.plaka like v_q || '%' then 1
          else 2 end,
     b.giris_at desc
   -- Aramasız: hepsi. Yazılı arama: en çok 50.
   limit case when v_q = '' then null else 50 end;
end $fn$;

revoke all on function public.acik_bilet_ara(text) from public;
revoke all on function public.acik_bilet_ara(text) from anon, authenticated, service_role;
grant execute on function public.acik_bilet_ara(text) to authenticated;

-- ------------------------------------------------------------ doğrulama --
do $do$
begin
  if not has_function_privilege('authenticated', 'public.acik_bilet_ara(text)', 'execute')
     or has_function_privilege('anon', 'public.acik_bilet_ara(text)', 'execute')
     or has_function_privilege('service_role', 'public.acik_bilet_ara(text)', 'execute') then
    raise exception 'DOĞRULAMA: acik_bilet_ara yalnızca authenticated''a açık olmalı.';
  end if;
  if not exists (select 1 from pg_proc where oid = 'public.acik_bilet_ara(text)'::regprocedure
                  and prosecdef and proconfig @> array['search_path=public']) then
    raise exception 'DOĞRULAMA: acik_bilet_ara SECURITY DEFINER + search_path=public değil.';
  end if;
end
$do$;

commit;
