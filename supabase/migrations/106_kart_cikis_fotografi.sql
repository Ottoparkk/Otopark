-- ============================================================================
-- 106  Kartın Çıkış'ı kartın fotoğrafını bilete yazar
-- ============================================================================
begin;

-- Sahip 02.12 (35CLS67 10:12 kartı, 34KPC491 30.11): kartın Çıkış'ıyla
-- kapanan biletin çıkış fotoğrafı boştu. Köprü fotoğrafı kaydediyor —
-- kartta duruyor — ama istisna_cikis (100, 104) bilet_kapat_saatli'ye
-- fotoğrafı null geçiyordu. Giriş aç (072), "Giren aracın eski bileti açık"
-- Çıkış'ı (104) ve kameranın kendi kapatışı (054, 102) kartın fotoğrafını
-- zaten taşıyor; eksik olan yalnızca bu yoldu.
--
--   1. istisna_cikis: kartın foto_path'i biletin cikis_foto'su, kartın
--      yakin_path'i cikis_yakin'i olur (ödemeli, "Sadece çıkış", Ücretsiz).
--      104 gövdesi; "106" yorumlu satırlar yeni. Aynı imza: yetki korunur.
--   2. Doldurma: daha önce karttan kapanmış (audit 'istisna_cikis') ve
--      fotoğrafı boş kalmış biletler kartın fotoğrafını alır. Kapanmış bilet
--      değişmez (biletler_immutable_guard); app.kamera_foto bayrağı (054,
--      101) yalnızca BOŞ çıkış fotoğrafı / yakın planı doldurmaya izin
--      verir ve her satırdan sonra silinir. Saklama süresi (foto_saklama_gun)
--      dışındaki biletler doldurulmaz: dosyası silinmiş olabilir, gece
--      temizliği zaten boşaltırdı.
-- Smoke PASS 185. PASS 41 listesi değişmez (yeni fonksiyon yok).

do $$
begin
  if to_regprocedure('public.istisna_cikis(uuid, uuid, text, public.odeme_yontemi, boolean, integer, text, public.ucretsiz_sebep, text)') is null
     or to_regprocedure('public.bilet_kapat_saatli(uuid, timestamptz, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)') is null then
    raise exception '106: önce 104 çalıştırılmalı.';
  end if;
end $$;

-- ----------------------------------------------------- istisna_cikis ---
create or replace function public.istisna_cikis(
  p_istisna_id           uuid,
  p_bilet_id             uuid,
  p_plaka                text,
  p_odeme_yontemi        public.odeme_yontemi default null,
  p_tahsil               boolean default true,
  p_ucret_override_kurus integer default null,
  p_sebep                text default null,
  -- "Ücretsiz" (065) karttan: ödemesiz çıkış + aynı işlemde ücretsiz
  -- (078 bilet_ucretsiz_cikis'in kapalı bilet yolu). Biri yarım kalmaz.
  p_ucretsiz_sebep       public.ucretsiz_sebep default null,
  p_ucretsiz_not         text default null
) returns table (ucret_kurus integer, indirim_kurus integer, tahsil_kurus integer,
                 yeni_bilet_id uuid)                                     -- 104
language plpgsql security definer set search_path = public as $fn$
declare
  v_ist  public.istisnalar;
  v_d    record;
  v_s    record;
  v_yeni uuid;                                                           -- 104
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;

  -- Kart kilidi: aynı karta iki dokunuş sırayla; ikincisi "zaten çözülmüş".
  select * into v_ist from public.istisnalar i where i.id = p_istisna_id for update;
  if not found then
    raise exception 'Kayıt bulunamadı.';
  end if;
  select * into v_d from public.istisna_cikis_denetle(v_ist, p_plaka);
  if v_d.o_hata is not null then
    raise exception '%', v_d.o_hata;
  end if;
  if (v_d.o_bilet).id is distinct from p_bilet_id then
    raise exception 'Bu plakayla içeride bilet bulunamadı. Doğru yazdığınızdan emin olun.';
  end if;

  if p_ucretsiz_sebep is not null then
    if p_tahsil or p_odeme_yontemi is not null or p_ucret_override_kurus is not null then
      raise exception 'Ücretsiz çıkışta ödeme ve ücret değişikliği olmaz.';
    end if;
    if coalesce(btrim(p_ucretsiz_not), '') = '' then
      raise exception 'Not zorunludur.';
    end if;
  end if;

  -- 106: kartın yakın planı bilet AÇIKKEN yazılır (bayrak gerekmez); kartın
  -- fotoğrafı kapatışta çıkış fotoğrafı olur. Çıkış hata verirse ikisi de geri.
  if v_ist.yakin_path is not null then
    update public.biletler set cikis_yakin = v_ist.yakin_path
     where id = p_bilet_id and durum = 'ACIK';
  end if;

  select * into v_s from public.bilet_kapat_saatli(p_bilet_id, v_d.o_cikis, p_odeme_yontemi,
    p_ucret_override_kurus, p_sebep, v_ist.foto_path, 'MOBIL', p_tahsil) s;    -- 106

  if p_ucretsiz_sebep is not null then
    perform public.bilet_ucretsiz_cikis(p_bilet_id, p_ucretsiz_sebep, p_ucretsiz_not);
    select b.ucret_kurus, b.indirim_kurus, b.tahsil_kurus into v_s
      from public.biletler b where b.id = p_bilet_id;
  end if;

  -- 104: "Giren aracın eski bileti açık" — araç şimdi içeride. Yeni
  -- ziyaretin bileti kartın saatinden, kartın kimliği ve fotoğrafıyla
  -- açılır (istisna_bilet_ac 056 gibi: MOBIL açılır, sonra tarihlenir).
  -- O kimlikle bilet zaten varsa (kamera tekrarı) yenisi açılmaz.
  if v_ist.tur::text = 'GIRISTE_ACIK_BILET' then
    if v_ist.islem_id is not null then
      select b.id into v_yeni from public.biletler b
       where b.islem_id = v_ist.islem_id and b.durum = 'ACIK';
    end if;
    if v_yeni is null
       and not exists (select 1 from public.biletler b where b.islem_id = v_ist.islem_id) then
      v_yeni := public.bilet_ac((v_d.o_bilet).plaka, coalesce(v_ist.islem_id, gen_random_uuid()),
                                'MOBIL', null, v_ist.foto_path);
      if v_yeni is null then
        raise exception 'Yeni bilet açılamadı.';
      end if;
      update public.biletler
         set giris_at        = v_d.o_cikis,
             kaynak_zaman    = v_d.o_cikis,
             gecikmeli_kayit = (v_d.o_cikis < now() - interval '2 minutes'),
             giris_yakin     = coalesce(giris_yakin, v_ist.yakin_path),
             notlar          = left(concat_ws(' · ', 'Kamera: eski bileti açıkken girdi (kart)',
                                              nullif(btrim(coalesce(notlar, '')), '')), 500)
       where id = v_yeni and durum = 'ACIK';
      perform public.audit('istisna_bilet_acildi', 'biletler', v_yeni,
        jsonb_build_object('istisna_id', p_istisna_id, 'plaka', (v_d.o_bilet).plaka,
                           'giris_at', v_d.o_cikis, 'eski_bilet', p_bilet_id));
    end if;
  end if;

  update public.istisnalar
     set cozuldu_by = auth.uid(), cozuldu_at = now(), kapatildi = false,
         cozum_notu = 'Çıkış ' || to_char(v_d.o_cikis at time zone 'Europe/Istanbul', 'HH24:MI')
                      || ' (kartın saati): ' || (v_d.o_bilet).plaka
                      || case when v_yeni is not null then '; yeni bilet açıldı' else '' end  -- 104
   where id = p_istisna_id;

  perform public.audit('istisna_cikis', 'biletler', p_bilet_id,
    jsonb_build_object('istisna_id', p_istisna_id, 'plaka', (v_d.o_bilet).plaka,
                       'cikis_at', v_d.o_cikis, 'tahsil', p_tahsil,
                       'yeni_bilet', v_yeni));                                         -- 104

  return query select v_s.ucret_kurus, v_s.indirim_kurus, v_s.tahsil_kurus, v_yeni;
end
$fn$;

revoke all on function public.istisna_cikis(uuid, uuid, text, public.odeme_yontemi, boolean, integer, text, public.ucretsiz_sebep, text)
  from public, anon, authenticated, service_role;
grant execute on function public.istisna_cikis(uuid, uuid, text, public.odeme_yontemi, boolean, integer, text, public.ucretsiz_sebep, text)
  to authenticated;

-- ------------------------------------------- eski karttan çıkışlar ---
do $$
declare
  v_r      record;
  v_n      integer := 0;
  v_kalan  integer;
  v_gun    integer;
begin
  select coalesce(o.foto_saklama_gun, 30) into v_gun
    from public.otopark_ayarlari o where o.id = 1;
  v_gun := coalesce(v_gun, 30);

  for v_r in
    select distinct on (b.id) b.id, i.foto_path, i.yakin_path
      from public.audit_log a
      join public.istisnalar i on i.id = (a.detay ->> 'istisna_id')::uuid
      join public.biletler b on b.id = a.row_id
     where a.action = 'istisna_cikis'
       and b.durum = 'KAPALI'
       and ((b.cikis_foto is null and i.foto_path is not null)
            or (b.cikis_yakin is null and i.yakin_path is not null))
       and b.created_at >= now() - make_interval(days => v_gun)
     order by b.id, a.created_at desc
  loop
    perform set_config('app.kamera_foto', v_r.id::text, true);
    update public.biletler
       set cikis_foto  = coalesce(cikis_foto, v_r.foto_path),
           cikis_yakin = coalesce(cikis_yakin, v_r.yakin_path)
     where id = v_r.id;
    perform set_config('app.kamera_foto', '', true);
    v_n := v_n + 1;
  end loop;

  select count(*) into v_kalan
    from public.audit_log a
    join public.istisnalar i on i.id = (a.detay ->> 'istisna_id')::uuid
    join public.biletler b on b.id = a.row_id
   where a.action = 'istisna_cikis'
     and b.durum = 'KAPALI'
     and ((b.cikis_foto is null and i.foto_path is not null)
          or (b.cikis_yakin is null and i.yakin_path is not null))
     and b.created_at >= now() - make_interval(days => v_gun);
  if v_kalan <> 0 then
    raise exception '106: % biletin çıkış fotoğrafı doldurulamadı', v_kalan;
  end if;
  raise notice '106: % eski karttan çıkışın fotoğrafı dolduruldu', v_n;
end $$;

-- ------------------------------------------------------------ doğrulama ---
do $$
declare
  f constant text := 'public.istisna_cikis(uuid, uuid, text, public.odeme_yontemi, boolean, integer, text, public.ucretsiz_sebep, text)';
begin
  if not exists (select 1 from pg_proc where oid = f::regprocedure
                  and prosecdef and proconfig @> array['search_path=public']) then
    raise exception '106: % SECURITY DEFINER + search_path=public değil', f;
  end if;
  if not has_function_privilege('authenticated', f, 'execute') then
    raise exception '106: % authenticated rolüne kapalı', f;
  end if;
  if has_function_privilege('anon', f, 'execute')
     or has_function_privilege('service_role', f, 'execute') then
    raise exception '106: % anon / service_role rolüne açık', f;
  end if;
  if current_setting('app.kamera_foto', true) is distinct from ''
     and current_setting('app.kamera_foto', true) is not null then
    raise exception '106: app.kamera_foto bayrağı açık kaldı';
  end if;
end $$;

commit;
