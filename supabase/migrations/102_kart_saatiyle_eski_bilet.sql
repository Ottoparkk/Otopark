-- ============================================================================
-- 102  Eski açık bilet, çıkış kartının saatinde kapanır
-- ============================================================================

begin;

-- Sahip 01.12 (16 MBY 67): elle açılan bilet 30.11 20:41. Araç 01.12 09:09'da
-- çıktı; kamera ön plakayı 16HBY67 (%100) okudu, yönü belirsiz OKUNAMADI
-- kartı yazdı, bilet açık kaldı. 10:24'te emin giriş 16MBY67: 090 F2 eski
-- bileti içeride son görüldüğü anda — hiç görülmemişti — kendi giriş saatinde
-- kapattı (20:41 → 20:41, 0 dk). Sahibin seçimi: "kartın saati".
--
-- 090 F2'nin her yolu (099 kamera_tek_kapi: ICERIDE, CIKTI + giriş kartı,
-- emin GIRDI) kamera_yeniden_giris → kamera_eski_bileti_kapat'tan geçer.
-- Yalnızca onun gövdesi değişir (aynı imza: create or replace yetkiyi korur).
--
-- Kural: eski bilet kapanırken şu kartlar sayılır —
--   · kamera kartı, çözülmemiş; türü OKUNAMADI, YON_BELIRSIZ ya da
--     ACIK_BILET_YOK;
--   · plakası (yoksa tahmini) bilete eşit ya da bir karakter uzak;
--   · saati biletin girişinden (ya da içeride son görüldüğü andan) sonra,
--     yeni girişten önce (eşit değil: 090 F4'ün giriş kartı yeni girişin
--     kendisidir);
--   · yönü GIRDI ya da ICERIDE değil (09:09'un yönü belirsizdi);
--   · tahmini birebir BAŞKA bir açık biletin plakası değil.
-- TEK kart varsa bilet onun saatinde kapanır (ücret o ana kadar, ödemesiz),
-- çıkış fotoğrafı ve yakın planı kartınki olur, kart çözülür, denetim kaydı
-- kartı taşır. Hiç ya da birden çok kart: bugünkü gibi. Smoke PASS 178.

do $$
begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'biletler'
                    and column_name = 'cikis_yakin') then
    raise exception '102: önce 101 çalıştırılmalı.';
  end if;
end $$;

-- ------------------------------------------- kamera_eski_bileti_kapat --
-- 090 gövdesi; "102" yorumlu satırlar yeni.
create or replace function public.kamera_eski_bileti_kapat(p_bilet uuid, p_zaman timestamptz)
returns timestamptz
language plpgsql security definer set search_path = public as $fn$
declare
  v_b       public.biletler;
  v_cikis   timestamptz;
  v_ucret   integer;
  v_vardiya uuid;
  -- 102
  v_kart    public.istisnalar;
  v_kartlar uuid[];
  v_kart_pl text;
  v_isaret  text;
begin
  select * into v_b from public.biletler where id = p_bilet for update;
  if not found or v_b.durum <> 'ACIK' or p_zaman is null then
    return null;
  end if;

  v_cikis := greatest(v_b.giris_at,
                      least(coalesce(v_b.iceride_goruldu_at, v_b.giris_at), p_zaman));

  -- 102: aradaki tek çıkış kartı.
  select array_agg(k.id) into v_kartlar
    from (select i.id,
                 coalesce(i.plaka, public.normalize_plaka(i.ham_yanit ->> 'tahmin')) as pl
            from public.istisnalar i
           where i.kaynak = 'KAMERA'
             and i.cozuldu_at is null
             and i.tur::text in ('OKUNAMADI', 'YON_BELIRSIZ', 'ACIK_BILET_YOK')
             and i.kaynak_zaman > greatest(v_b.giris_at, coalesce(v_b.iceride_goruldu_at, v_b.giris_at))
             and i.kaynak_zaman < p_zaman
             and coalesce(i.ham_yanit ->> 'hareket', '') not in ('GIRDI', 'ICERIDE')) k
   where (k.pl = v_b.plaka or public.plaka_yakin(k.pl, v_b.plaka))
     and not exists (select 1 from public.biletler o
                      where o.durum = 'ACIK' and o.id <> v_b.id and o.plaka = k.pl);
  if cardinality(v_kartlar) = 1 then
    select * into v_kart from public.istisnalar where id = v_kartlar[1];
    v_cikis   := v_kart.kaynak_zaman;
    v_kart_pl := coalesce(v_kart.plaka, public.normalize_plaka(v_kart.ham_yanit ->> 'tahmin'));
    v_isaret  := 'Kamera: çıkışı kartın saatinde ('
                 || to_char(v_cikis at time zone 'Europe/Istanbul', 'DD.MM HH24:MI') || ')';
  else
    v_isaret := 'Kamera: çıkışı görülmedi';
  end if;

  v_ucret := public.bilet_ucreti(v_b, v_cikis);
  if v_b.indirim_kurus > v_ucret then
    return null;
  end if;

  select v.id into v_vardiya from public.vardiyalar v
   where v.kapanis_at is null
   limit 1;

  -- İşaret notun BAŞINA: 500 karakterlik bir not onu kesmesin.
  update public.biletler set
    cikis_at           = v_cikis,
    ucret_kurus        = v_ucret,
    tahsil_kurus       = 0,
    odeme_yontemi      = null,
    durum              = 'KAPALI',
    cikis_by           = null,
    cikis_kaynak       = 'KAMERA',
    cikis_bekliyor_at  = v_cikis,
    kapatan_vardiya_id = v_vardiya,
    cikis_foto         = coalesce(v_kart.foto_path, cikis_foto),    -- 102
    cikis_yakin        = coalesce(v_kart.yakin_path, cikis_yakin),  -- 102
    notlar             = left(concat_ws(' · ', v_isaret,
                                        nullif(btrim(coalesce(v_b.notlar, '')), '')), 500)
  where id = p_bilet and durum = 'ACIK';

  -- 102: kart çözülür.
  if v_kart.id is not null then
    update public.istisnalar
       set cozuldu_at = now(),
           cozum_notu = 'Kamera: araç yeniden girdi; ' || v_b.plaka
                        || ' bileti bu kartın saatinde kapandı'
     where id = v_kart.id and cozuldu_at is null;
  end if;

  perform public.audit('kamera_cikis_gorulmedi', 'biletler', p_bilet,
    jsonb_build_object('plaka', v_b.plaka, 'cikis_at', v_cikis, 'ucret', v_ucret,
                       'borc', v_ucret - v_b.indirim_kurus, 'yeni_giris', p_zaman,
                       'vardiya', v_vardiya,
                       'kart', v_kart.id, 'kart_plaka', v_kart_pl));     -- 102
  return v_cikis;
end
$fn$;

revoke all on function public.kamera_eski_bileti_kapat(uuid, timestamptz) from public;
revoke all on function public.kamera_eski_bileti_kapat(uuid, timestamptz)
  from anon, authenticated, service_role;

-- ------------------------------------------------------------ doğrulama ---
do $do$
declare
  r text;
begin
  foreach r in array array['anon', 'authenticated', 'service_role'] loop
    if has_function_privilege(r, 'public.kamera_eski_bileti_kapat(uuid, timestamptz)', 'execute') then
      raise exception '102: kamera_eski_bileti_kapat % rolüne açık kaldı', r;
    end if;
  end loop;
  if position('kartın saatinde' in pg_get_functiondef(
       'public.kamera_eski_bileti_kapat(uuid, timestamptz)'::regprocedure)) = 0 then
    raise exception '102: kamera_eski_bileti_kapat 102 gövdesinde değil';
  end if;
end
$do$;

commit;
