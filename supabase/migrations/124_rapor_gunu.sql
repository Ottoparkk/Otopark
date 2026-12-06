-- ============================================================================
-- 124  Rapor günü (21:00 → 21:00) ve gün raporu 21:00 gününde
-- ============================================================================

begin;

-- Sahip 05.12: otoparkın günü 21:00'de döner. Gün D = D−1 21:00 → D 21:00,
-- İstanbul (sabit UTC+3). Toplam = ONAYLANDI + BEKLIYOR; REDDEDILDI dışarıda.
--   · rapor_gunu(gun): Rapor ekranının verisi, iki role de. Yöntem başına
--     tutar ve ödeme sayısı, geçen haftanın aynı günü (açık günde aynı saate
--     kadar), günün kasa sayımı (123).
--     Yönetici: ek olarak onay (bu günün bekleyen tahsilatları) ve sayımın
--     beklenen / farkı.
--     Personel: yalnızca bugün ve önceki 6 gün; onay, beklenen_kurus,
--     fark_kurus anahtarları cevapta HİÇ yok (null değil). Karşılaştırma
--     (onceki_toplam) yalnızca Bugün'de; bugün−7'den eski bir güne
--     bakıyorsa (geçmiş günlerin hepsi) null.
--   · Saate bağlı her şey iç rapor_gunu_an'da (kimseye açık değil); smoke
--     test onu sabit anlarla, rapor_gunu now() ile çağırır (123 deseni).
--   · gun_raporu (Günün ayrıntıları): aynı imza ve biçim; yalnızca pencere
--     21:00 gününe geçer ve toplamı REDDEDILDI'siz olur.
--   · gun_toplamlari (Finans › Raporlar) takvim gününde kalır (kapsam dışı).

do $$
begin
  if to_regprocedure('public.kasa_sayimi_gunu(timestamptz)') is null
     or to_regclass('public.kasa_sayimlari') is null then
    raise exception '124: 123 koşulmamış — kasa_sayimi_gunu / kasa_sayimlari yok';
  end if;
end $$;

-- -------------------------------------------------------- rapor_gunu_an ---
-- p_an = "şimdi". Bugünün günü 123'teki ifadeyle: 21:00'den sonra yarın.
-- Ödeme sayısı (adet) yalnızca artı satırları sayar (017 rapor_gunluk gibi);
-- ters kayıtlar tutardan düşer, sayıya girmez.
create or replace function public.rapor_gunu_an(p_gun date, p_an timestamptz)
returns jsonb
language plpgsql stable security definer set search_path = public as $fn$
declare
  v_yonetici boolean := public.is_yonetici();
  v_bugun    date;
  v_bas      timestamptz;
  v_bit      timestamptz;
  v_t        record;
  v_onceki   bigint;
  v_s        public.kasa_sayimlari;
  v_sayim    jsonb;
  v_j        jsonb;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_gun is null or p_an is null then
    raise exception 'Gün gerekli.';
  end if;

  v_bugun := ((p_an at time zone 'Europe/Istanbul') + interval '3 hours')::date;
  if p_gun > v_bugun then
    raise exception 'Gelecek bir gün seçilemez.';
  end if;
  -- Personel: bugün ve önceki 6 gün (sahip: "1 hafta").
  if not v_yonetici and p_gun < v_bugun - 6 then
    raise exception 'Personel son 7 günü görebilir.';
  end if;

  -- D−1 21:00 → D 21:00 İstanbul. (AT TIME ZONE "+"dan sıkı bağlar: parantez.)
  v_bas := ((p_gun - 1) + time '21:00') at time zone 'Europe/Istanbul';
  v_bit := v_bas + interval '1 day';

  select coalesce(sum(t.tutar_kurus), 0)::bigint                                       as toplam,
         coalesce(sum(t.tutar_kurus) filter (where t.yontem = 'NAKIT'), 0)::bigint       as nakit_kurus,
         count(*) filter (where t.yontem = 'NAKIT' and t.tutar_kurus > 0)                as nakit_adet,
         coalesce(sum(t.tutar_kurus) filter (where t.yontem = 'KREDI_KARTI'), 0)::bigint as kart_kurus,
         count(*) filter (where t.yontem = 'KREDI_KARTI' and t.tutar_kurus > 0)          as kart_adet,
         coalesce(sum(t.tutar_kurus) filter (where t.yontem = 'HAVALE'), 0)::bigint      as havale_kurus,
         count(*) filter (where t.yontem = 'HAVALE' and t.tutar_kurus > 0)               as havale_adet
    into v_t
    from public.tahsilatlar t
   where t.created_at >= v_bas and t.created_at < v_bit
     and t.durum <> 'REDDEDILDI';

  -- Geçen haftanın aynı günü: açık günde aynı saate kadar (p_an − 7 gün),
  -- kapanmış günde bütün gün (087 gun_toplamlari'nın kuralı).
  -- Personel'in karşılaştırması: karşılaşılan gün (p_gun − 7) bugün − 7'den
  -- eskiyse null. Personel bugün−6 … bugün'ü görebildiğinden bu, yalnızca
  -- Bugün'ün "Geçen <gün> bu saatte" satırını bırakır (onaylı tasarım);
  -- geçmiş günlerde karşılaştırma yok.
  if not v_yonetici and p_gun - 7 < v_bugun - 7 then
    v_onceki := null;
  else
    select coalesce(sum(t.tutar_kurus), 0)::bigint into v_onceki
      from public.tahsilatlar t
     where t.created_at >= v_bas - interval '7 days'
       and t.created_at <  least(v_bit, p_an) - interval '7 days'
       and t.durum <> 'REDDEDILDI';
  end if;

  -- Günün sayımı: o takvim gününün canlı (REDDEDILDI dışı) satırı; yalnızca
  -- reddedilmiş varsa null (gün "Sayılmadı"). duzeltme: bekleyen istek.
  select * into v_s from public.kasa_sayimlari s
   where s.gun = p_gun and s.durum <> 'REDDEDILDI';
  if found then
    v_sayim := jsonb_build_object(
      'id',            v_s.id,
      'sayilan_kurus', v_s.sayilan_kurus,
      'durum',         v_s.durum::text,
      'sayan_ad',      (select p.ad_soyad from public.profiles p where p.id = v_s.sayan_id),
      'sayim_at',      v_s.sayim_at,
      'duzeltme',      (select jsonb_build_object('id', d.id, 'yeni_kurus', d.yeni_kurus,
                                                  'durum', d.durum::text)
                          from public.kasa_sayim_duzeltmeleri d
                         where d.sayim_id = v_s.id and d.durum = 'BEKLIYOR'
                         order by d.istek_at desc
                         limit 1));
    -- Beklenen ve fark yalnızca Yönetici'nin cevabında.
    if v_yonetici then
      v_sayim := v_sayim || jsonb_build_object('beklenen_kurus', v_s.beklenen_kurus,
                                               'fark_kurus',     v_s.fark_kurus);
    end if;
  end if;

  v_j := jsonb_build_object(
    'gun',           p_gun,
    'bas',           v_bas,
    'bit',           v_bit,
    'kapandi',       p_an >= v_bit,
    'toplam',        v_t.toplam,
    'nakit',         jsonb_build_object('kurus', v_t.nakit_kurus,  'adet', v_t.nakit_adet),
    'kart',          jsonb_build_object('kurus', v_t.kart_kurus,   'adet', v_t.kart_adet),
    'havale',        jsonb_build_object('kurus', v_t.havale_kurus, 'adet', v_t.havale_adet),
    'onceki_toplam', v_onceki,
    'sayim',         v_sayim);

  -- Onay bekleyen yalnızca Yönetici'ye: bu günün BEKLIYOR tahsilatları
  -- (gun_raporu'nun onay'ı ile aynı tanım).
  if v_yonetici then
    v_j := v_j || jsonb_build_object('onay', (
      select jsonb_build_object('adet', count(*), 'tutar', coalesce(sum(t.tutar_kurus), 0))
        from public.tahsilatlar t
       where t.durum = 'BEKLIYOR' and t.created_at >= v_bas and t.created_at < v_bit));
  end if;

  return v_j;
end
$fn$;

-- ----------------------------------------------------------- rapor_gunu ---
create or replace function public.rapor_gunu(p_gun date)
returns jsonb
language sql stable security definer set search_path = public as $fn$
  select public.rapor_gunu_an(p_gun, now());
$fn$;

-- ----------------------------------------------------------- gun_raporu ---
-- Gövde 091'den; yalnızca iki değişiklik ("124" yorumlu satırlar): pencere
-- D−1 21:00 → D 21:00 ve toplam REDDEDILDI'siz. Biçim aynı (ön yüz
-- GunRaporu okur). vardiyalar[].toplam vardiyanın kendi bütün toplamı olarak
-- kaldı (vardiya_raporu ile aynı).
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

    'biletler', coalesce((
      select jsonb_agg(x order by x.cikis_at desc)
        from (select b.id, b.plaka, b.giris_at, b.cikis_at, b.durum,
                     b.ucret_kurus, b.tahsil_kurus, b.odeme_yontemi,
                     b.giris_kaynak, b.cikis_kaynak, b.cikis_by, b.ucretsiz_sebep
                from public.biletler b
               where b.durum = 'KAPALI' and b.cikis_at >= v_bas and b.cikis_at < v_bit
               order by b.cikis_at desc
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

-- ---------------------------------------------------------------- yetki ---
-- İç işlev kimseye açık değil (yalnızca rapor_gunu çağırır; smoke test sahip
-- olarak çağırır).
revoke all on function public.rapor_gunu_an(date, timestamptz) from public;
revoke all on function public.rapor_gunu_an(date, timestamptz) from anon, authenticated, service_role;

revoke all on function public.rapor_gunu(date) from public;
revoke all on function public.rapor_gunu(date) from anon, authenticated, service_role;
grant execute on function public.rapor_gunu(date) to authenticated;

-- create or replace yetkileri korur; yine de 091'in kuralı yeniden yazılır.
revoke all on function public.gun_raporu(date) from public;
revoke all on function public.gun_raporu(date) from anon, authenticated, service_role;
grant execute on function public.gun_raporu(date) to authenticated;

-- ---------------------------------------------------------- doğrulama -----
do $do$
declare
  v_fn text;
begin
  foreach v_fn in array array['public.rapor_gunu(date)', 'public.gun_raporu(date)'] loop
    if not has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
    end if;
    if not exists (select 1 from pg_proc where oid = v_fn::regprocedure
                    and prosecdef and proconfig @> array['search_path=public']) then
      raise exception 'DOĞRULAMA: % SECURITY DEFINER + search_path=public değil.', v_fn;
    end if;
  end loop;

  v_fn := 'public.rapor_gunu_an(date, timestamptz)';
  if has_function_privilege('public', v_fn, 'execute')
     or has_function_privilege('anon', v_fn, 'execute')
     or has_function_privilege('authenticated', v_fn, 'execute')
     or has_function_privilege('service_role', v_fn, 'execute') then
    raise exception 'DOĞRULAMA: % kimseye açık olmamalı.', v_fn;
  end if;
  if not exists (select 1 from pg_proc where oid = v_fn::regprocedure
                  and prosecdef and proconfig @> array['search_path=public']) then
    raise exception 'DOĞRULAMA: % SECURITY DEFINER + search_path=public değil.', v_fn;
  end if;

  -- gun_raporu yeni pencerede ve redsiz.
  if position('time ''21:00''' in pg_get_functiondef('public.gun_raporu(date)'::regprocedure)) = 0
     or position('REDDEDILDI' in pg_get_functiondef('public.gun_raporu(date)'::regprocedure)) = 0 then
    raise exception 'DOĞRULAMA: gun_raporu 21:00 gününe geçmemiş ya da REDDEDILDI''yi sayıyor.';
  end if;
end
$do$;

commit;
