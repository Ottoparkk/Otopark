-- ============================================================================
-- 126  Rapor "Çıkan araçlar": biletler Gişe'nin Çıkanlar biçiminde
-- ============================================================================

begin;

-- Sahip 10.12: Günün ayrıntıları (ve aynı listeyi kullanan Vardiya raporu)
-- "Çıkan araçlar" listesi Gişe'nin Çıkanlar listesi gibi sıralanır ve
-- etiketlenir: önce normal ve Sabit ücretli, sonra Misafir, sonra Abonman;
-- Sabit ücretli kırmızı, Misafir sarı, Abonman; borçsuz Abonman / Misafir'de
-- ödeme cipi yok.
--
-- Ön yüz bunun için Gişe'nin kartını (CikanKart) kullanır. O kart Gişe'nin
-- sorgusunu okur: `biletler.*` + `tahsilat:tahsilatlar(durum, iptal_of)`.
-- gun_raporu ve vardiya_raporu ise bu güne kadar 12 sütun döndürüyordu;
-- misafir_kurus, abonman_id, indirim_kurus (borç) ve Değişim sütunları
-- yoktu. Bu yüzden her iki işlevin `biletler` dizisi artık aynı şeyi
-- döndürür: biletin bütün sütunları (to_jsonb) + `tahsilat` (her tahsilatın
-- durum ve iptal_of'u; Yönetici'nin Onaylandı / Onay bekliyor cipi).
--
-- Değişmeyen her şey: imza, yetki (yalnızca Yönetici; işlev yeniden
-- denetler), pencere (gun_raporu 21:00 günü, 124; vardiya_raporu kapatan
-- vardiya, 091), 500 satır sınırı ve dizideki sıra (en yeni çıkış üstte).
-- Gişe sırası istemcide `grupluSirala` ile kurulur (liste sayfalı değil,
-- 500'ün hepsi gelir; 107'nin liste_sirasi sayfalı Çıkanlar içindir).
-- Diğer anahtarlar (toplam, giris, islemler, iceride, onay, vardiyalar)
-- birebir 124 / 091 gövdesi. Biletler satırı Yönetici'ye zaten açık
-- (`biletler_select`); yeni bir şey açılmaz.

do $$
begin
  if to_regprocedure('public.gun_raporu(date)') is null
     or to_regprocedure('public.vardiya_raporu(uuid)') is null
     or to_regprocedure('public.rapor_gunu_an(date, timestamptz)') is null then
    raise exception '126: önce 091 ve 124 çalıştırılmalı.';
  end if;
end $$;

-- ----------------------------------------------------------- gun_raporu ---
-- Gövde 124'ten; yalnızca 'biletler' değişti ("126" yorumlu satırlar).
create or replace function public.gun_raporu(p_gun date)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_bas timestamptz;
  v_bit timestamptz;
  v_iceride integer;
begin
  if not public.is_yonetici() then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_gun is null then
    raise exception 'Gün gerekli.';
  end if;

  v_bas := ((p_gun - 1) + time '21:00') at time zone 'Europe/Istanbul';   -- 124: 21:00 günü
  v_bit := v_bas + interval '1 day';

  if now() < v_bit then
    select count(*) into v_iceride from public.biletler where durum = 'ACIK';
  else
    select count(*) into v_iceride
      from public.biletler b
     where b.durum <> 'IPTAL'
       and b.giris_at < v_bit
       and (b.cikis_at is null or b.cikis_at >= v_bit);
  end if;

  return jsonb_build_object(
    'gun', p_gun,

    'toplam', (
      select jsonb_build_object(
        'nakit',  coalesce(sum(t.tutar_kurus) filter (where t.yontem = 'NAKIT'), 0),
        'kart',   coalesce(sum(t.tutar_kurus) filter (where t.yontem = 'KREDI_KARTI'), 0),
        'havale', coalesce(sum(t.tutar_kurus) filter (where t.yontem = 'HAVALE'), 0),
        'toplam', coalesce(sum(t.tutar_kurus), 0),
        'arac', (select count(*) from public.biletler b
                  where b.durum = 'KAPALI' and b.cikis_at >= v_bas and b.cikis_at < v_bit))
        from public.tahsilatlar t
       where t.created_at >= v_bas and t.created_at < v_bit
         and t.durum <> 'REDDEDILDI'),                                   -- 124: red dışarıda

    -- 126: Gişe'nin Çıkanlar satırı — bütün sütunlar + tahsilat onay durumu.
    'biletler', coalesce((
      select jsonb_agg(
               to_jsonb(x.b) || jsonb_build_object('tahsilat', coalesce((
                 select jsonb_agg(jsonb_build_object('durum', t.durum, 'iptal_of', t.iptal_of))
                   from public.tahsilatlar t
                  where t.bilet_id = (x.b).id), '[]'::jsonb))
               order by (x.b).cikis_at desc, (x.b).id desc)
        from (select b
                from public.biletler b
               where b.durum = 'KAPALI' and b.cikis_at >= v_bas and b.cikis_at < v_bit
               order by b.cikis_at desc, b.id desc
               limit 500) x), '[]'::jsonb),

    'giris', (
      select jsonb_build_object(
        'toplam', count(*),
        'kamera', count(*) filter (where b.giris_kaynak = 'KAMERA'))
        from public.biletler b
       where b.giris_at >= v_bas and b.giris_at < v_bit),

    'islemler', coalesce((
      select jsonb_agg(x order by x.created_at desc)
        from (select a.actor, a.action, a.row_id, a.detay, a.created_at,
                     (select b.plaka from public.biletler b
                       where a.tablo = 'biletler' and b.id = a.row_id) as plaka
                from public.audit_log a
               where a.created_at >= v_bas and a.created_at < v_bit
                 and a.action in (
                   'bilet_iptal', 'bilet_iptal_talebi', 'bilet_iptal_onay', 'bilet_iptal_ret',
                   'bilet_ucretsiz_cikis', 'bilet_odemesiz_cikis', 'bilet_cikis_geri_alindi',
                   'bilet_kamera_geri_acildi', 'bilet_asim_karar', 'bilet_ucret_degisikligi',
                   'bilet_anlasma', 'kayip_bilet', 'bilet_sil', 'tahsilat_reddet',
                   'vardiya_devir', 'pin_kilit',
                   'odeme_sonrasi_gec_cikis')                                   -- 089
               order by a.created_at desc
               limit 300) x), '[]'::jsonb),

    'iceride', v_iceride,

    'onay', (
      select jsonb_build_object('adet', count(*), 'tutar', coalesce(sum(t.tutar_kurus), 0))
        from public.tahsilatlar t
       where t.durum = 'BEKLIYOR' and t.created_at >= v_bas and t.created_at < v_bit),

    'vardiyalar', coalesce((
      select jsonb_agg(x order by x.acilis_at)
        from (select v.id, v.personel_id,
                     (select p.ad_soyad from public.profiles p where p.id = v.personel_id) as personel_ad,
                     v.acilis_at, v.kapanis_at, v.fark_kurus, v.sayilan_nakit_kurus,
                     (select coalesce(sum(t.tutar_kurus), 0)
                        from public.tahsilatlar t where t.vardiya_id = v.id) as toplam
                from public.vardiyalar v
               where v.acilis_at < v_bit
                 and (v.kapanis_at is null or v.kapanis_at > v_bas)) x), '[]'::jsonb)
  );
end $$;

-- ------------------------------------------------------- vardiya_raporu ---
-- Gövde 091'den; yalnızca 'biletler' değişti ("126" yorumlu satırlar).
create or replace function public.vardiya_raporu(p_vardiya_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_v   public.vardiyalar;
  v_son timestamptz;
  v_iceride integer;
begin
  if not public.is_yonetici() then
    raise exception 'Yetkiniz yok.';
  end if;

  select * into v_v from public.vardiyalar where id = p_vardiya_id;
  if not found then
    raise exception 'Vardiya bulunamadı.';
  end if;
  v_son := coalesce(v_v.kapanis_at, now());

  if v_v.kapanis_at is null then
    select count(*) into v_iceride from public.biletler where durum = 'ACIK';
  else
    select count(*) into v_iceride
      from public.biletler b
     where b.durum <> 'IPTAL'
       and b.giris_at <= v_v.kapanis_at
       and (b.cikis_at is null or b.cikis_at > v_v.kapanis_at);
  end if;

  return jsonb_build_object(
    'vardiya', to_jsonb(v_v) || jsonb_build_object(
      'personel_ad', (select p.ad_soyad from public.profiles p where p.id = v_v.personel_id)),

    'toplam', (
      select jsonb_build_object(
        'nakit',  coalesce(sum(t.tutar_kurus) filter (where t.yontem = 'NAKIT'), 0),
        'kart',   coalesce(sum(t.tutar_kurus) filter (where t.yontem = 'KREDI_KARTI'), 0),
        'havale', coalesce(sum(t.tutar_kurus) filter (where t.yontem = 'HAVALE'), 0),
        'toplam', coalesce(sum(t.tutar_kurus), 0),
        'arac', (select count(*) from public.biletler b
                  where b.kapatan_vardiya_id = v_v.id and b.durum = 'KAPALI'))
        from public.tahsilatlar t
       where t.vardiya_id = v_v.id),

    -- 126: Gişe'nin Çıkanlar satırı — bütün sütunlar + tahsilat onay durumu.
    'biletler', coalesce((
      select jsonb_agg(
               to_jsonb(x.b) || jsonb_build_object('tahsilat', coalesce((
                 select jsonb_agg(jsonb_build_object('durum', t.durum, 'iptal_of', t.iptal_of))
                   from public.tahsilatlar t
                  where t.bilet_id = (x.b).id), '[]'::jsonb))
               order by (x.b).cikis_at desc nulls last, (x.b).id desc)
        from (select b
                from public.biletler b
               where b.kapatan_vardiya_id = v_v.id
               order by b.cikis_at desc nulls last, b.id desc
               limit 500) x), '[]'::jsonb),

    'giris', (
      select jsonb_build_object(
        'toplam', count(*),
        'kamera', count(*) filter (where b.giris_kaynak = 'KAMERA'))
        from public.biletler b
       where b.giris_at >= v_v.acilis_at and b.giris_at <= v_son),

    'islemler', coalesce((
      select jsonb_agg(x order by x.created_at desc)
        from (select a.actor, a.action, a.row_id, a.detay, a.created_at,
                     (select b.plaka from public.biletler b
                       where a.tablo = 'biletler' and b.id = a.row_id) as plaka
                from public.audit_log a
               where a.created_at >= v_v.acilis_at and a.created_at <= v_son
                 and a.action in (
                   'bilet_iptal', 'bilet_iptal_talebi', 'bilet_iptal_onay', 'bilet_iptal_ret',
                   'bilet_ucretsiz_cikis', 'bilet_odemesiz_cikis', 'bilet_cikis_geri_alindi',
                   'bilet_kamera_geri_acildi', 'bilet_asim_karar', 'bilet_ucret_degisikligi',
                   'bilet_anlasma', 'kayip_bilet', 'bilet_sil', 'tahsilat_reddet',
                   'vardiya_devir', 'pin_kilit',
                   'odeme_sonrasi_gec_cikis')                                   -- 089
               order by a.created_at desc
               limit 300) x), '[]'::jsonb),

    'iceride', v_iceride,

    'onay', (
      select jsonb_build_object('adet', count(*), 'tutar', coalesce(sum(t.tutar_kurus), 0))
        from public.tahsilatlar t
       where t.vardiya_id = v_v.id and t.durum = 'BEKLIYOR')
  );
end $$;

-- ---------------------------------------------------------------- yetki ---
-- create or replace yetkileri korur; yine de kural yeniden yazılır.
revoke all on function public.gun_raporu(date) from public;
revoke all on function public.gun_raporu(date) from anon, authenticated, service_role;
grant execute on function public.gun_raporu(date) to authenticated;

revoke all on function public.vardiya_raporu(uuid) from public;
revoke all on function public.vardiya_raporu(uuid) from anon, authenticated, service_role;
grant execute on function public.vardiya_raporu(uuid) to authenticated;

-- ---------------------------------------------------------- doğrulama -----
do $do$
declare
  v_fn text;
begin
  foreach v_fn in array array['public.gun_raporu(date)', 'public.vardiya_raporu(uuid)'] loop
    if not has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
    end if;
    if not exists (select 1 from pg_proc where oid = v_fn::regprocedure
                    and prosecdef and proconfig @> array['search_path=public']) then
      raise exception 'DOĞRULAMA: % SECURITY DEFINER + search_path=public değil.', v_fn;
    end if;
    if position('to_jsonb(x.b)' in pg_get_functiondef(v_fn::regprocedure)) = 0
       or position('is_yonetici' in pg_get_functiondef(v_fn::regprocedure)) = 0 then
      raise exception 'DOĞRULAMA: % biletleri Gişe biçiminde değil ya da Yönetici denetimi yok.', v_fn;
    end if;
  end loop;

  -- 124'ün kuralı korunur: gun_raporu 21:00 gününde ve redsiz.
  if position('time ''21:00''' in pg_get_functiondef('public.gun_raporu(date)'::regprocedure)) = 0
     or position('REDDEDILDI' in pg_get_functiondef('public.gun_raporu(date)'::regprocedure)) = 0 then
    raise exception 'DOĞRULAMA: gun_raporu 21:00 gününe geçmemiş ya da REDDEDILDI''yi sayıyor.';
  end if;
end
$do$;

commit;
