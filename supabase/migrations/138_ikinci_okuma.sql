-- ============================================================================
-- 138  İkinci okuma: köprünün okuyamadığı kartın fotoğrafını Haiku 5.5 okur
-- ============================================================================

begin;

-- Sahip 27.12: "act by itself but only haiku 5.5 ... and only for the bridge
-- definitely can't read".
--   · Yalnızca plakası okunamayan tek kapı kartı (OKUNAMADI, ORTAK). Emin
--     okunan plaka hiç sorulmaz.
--   · Kart önce yazılır; okuma 1,5 dk sonra arkadan gelir (köprünün kendi
--     yeniden denemesi bitsin, fotoğraf yüklensin). Kart bildirimi 3 dk
--     bekler (045): çözülen kart hiç çalmaz.
--   · Kip otopark_ayarlari.kamera_ikinci_okuma: KAPALI (varsayılan), DENEME
--     (yalnızca yazar, hiçbir şeyi değiştirmez; son 14 günün kartlarını da
--     okur, sonuç gerçek listeyle karşılaştırılır), ACIK (işler).
--   · Her kipte 24 saatte en çok 60 okuma.
--   · Dakikalık iş yalnızca bekleyen kart varsa Edge Function kart-oku'yu
--     çağırır. Adres ve gizli başlık 043'ün satırından (foto_temizlik_ayar):
--     yeni kurulum adımı yok.

do $$
begin
  if to_regprocedure('public.kamera_tek_kapi_099(text, uuid, timestamptz, text, jsonb, text)') is null
     or to_regclass('public.foto_temizlik_ayar') is null then
    raise exception '138: 043 ya da 118 koşulmamış';
  end if;
  if position('HIZLI_CIKIS' in pg_get_functiondef(
       'public.kamera_tek_kapi_099(text, uuid, timestamptz, text, jsonb, text)'::regprocedure)) = 0 then
    raise exception '138: önce 137 koşulmalı';
  end if;
end $$;

alter table public.otopark_ayarlari
  add column if not exists kamera_ikinci_okuma text not null default 'KAPALI'
    check (kamera_ikinci_okuma in ('KAPALI', 'DENEME', 'ACIK'));
comment on column public.otopark_ayarlari.kamera_ikinci_okuma is
  '138: okunamayan kartı Haiku okur. DENEME yalnızca yazar, ACIK işler.';

-- {at, deneme, durum: ISTENDI | HATA | TAMAM, kip, tur, plaka, guven, karar, sonuc}
alter table public.istisnalar add column if not exists ikinci_okuma jsonb;

-- --------------------------------------------------------------- adaylar ---
-- Şimdi okunabilecek kartlar, en yeni önce, günün kalan hakkı kadar.
create or replace function public.ikinci_okuma_adaylari()
returns table (kart_id uuid)
language sql stable security definer set search_path = public as $fn$
  with ayar as (
    select o.kamera_ikinci_okuma as kip from public.otopark_ayarlari o where o.id = 1
  ), hak as (
    select greatest(0, 60 - coalesce(sum((i.ikinci_okuma ->> 'deneme')::integer), 0))::integer as kalan
      from public.istisnalar i
     where i.ikinci_okuma is not null
       and (i.ikinci_okuma ->> 'at')::timestamptz > now() - interval '24 hours'
  )
  select i.id
    from public.istisnalar i, ayar
   where i.tur::text = 'OKUNAMADI' and i.yon = 'ORTAK' and i.kaynak::text = 'KAMERA'
     and i.islem_id is not null
     and coalesce(i.yakin_path, i.foto_path) is not null
     and i.created_at <= now() - interval '90 seconds'
     and ((ayar.kip = 'ACIK' and i.cozuldu_at is null and i.plaka is null
           and i.created_at > now() - interval '10 minutes')
       or (ayar.kip = 'DENEME' and i.created_at > now() - interval '14 days'))
     and (i.ikinci_okuma is null
       or ((i.ikinci_okuma ->> 'deneme')::integer < 2
           and (i.ikinci_okuma ->> 'durum' = 'HATA'
             or (i.ikinci_okuma ->> 'durum' = 'ISTENDI'
                 and (i.ikinci_okuma ->> 'at')::timestamptz < now() - interval '3 minutes'))))
   order by i.created_at desc
   limit (select kalan from hak);
$fn$;

-- ----------------------------------------------------------------- sıra ----
-- kart-oku'nun aldığı iş. Kart alınınca işaretlenir: aynı kart iki kez
-- okunmaz, ödenen her deneme günün hakkından düşer.
create or replace function public.ikinci_okuma_sirasi(p_en_cok integer default 5)
returns table (kart_id uuid, foto text)
language plpgsql security definer set search_path = public as $fn$
begin
  if auth.uid() is not null then
    raise exception 'Yetkiniz yok.';
  end if;
  perform pg_advisory_xact_lock(hashtext('ikinci_okuma_sirasi'));
  return query
    with secilen as (
      select a.kart_id as id from public.ikinci_okuma_adaylari() a
       limit greatest(0, least(coalesce(p_en_cok, 5), 50))
    )
    update public.istisnalar i
       set ikinci_okuma = jsonb_build_object(
             'at', now(), 'durum', 'ISTENDI',
             'deneme', coalesce((i.ikinci_okuma ->> 'deneme')::integer, 0) + 1)
      from secilen s
     where i.id = s.id
    returning i.id, coalesce(i.yakin_path, i.foto_path);
end
$fn$;

-- ---------------------------------------------------------------- sonuç ----
-- p_tur: ARAC | INSAN | ESYA | BOS; null = okuma yapılamadı (hata).
-- Araç plakası yalnızca üç durumda işlenir: kameranın tahminiyle birebir
-- aynı, çıkan araçta açık bir bilete birebir aynı, ya da güven en az 0,95.
-- İşleme yolu her kamera okumasıyla aynı: kamera_tek_kapi, kartın kimliği ve
-- saatiyle (041 kartı kapatır ya da plakayı karta yazar).
create or replace function public.ikinci_okuma_yaz(
  p_kart  uuid,
  p_tur   text,
  p_plaka text,
  p_guven numeric,
  p_ham   jsonb
) returns jsonb
language plpgsql security definer set search_path = public as $fn$
declare
  v_k       public.istisnalar;
  v_kip     text;
  v_plaka   text;
  v_tahmin  text;
  v_hareket text;
  v_karar   text;
  v_sonuc   jsonb;
  v_isle    boolean;
begin
  if auth.uid() is not null then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_tur is not null and p_tur not in ('ARAC', 'INSAN', 'ESYA', 'BOS') then
    raise exception 'Bilinmeyen tür: %', p_tur;
  end if;
  -- Kilit sırası kamera_tek_kapi ile aynı (önce kapı, sonra satır).
  perform pg_advisory_xact_lock(hashtext('kamera_tek_kapi'));
  select * into v_k from public.istisnalar where id = p_kart for update;
  if not found or v_k.tur::text <> 'OKUNAMADI' or v_k.yon <> 'ORTAK'
     or v_k.kaynak::text <> 'KAMERA' then
    raise exception 'Bu kart ikinci okumaya uygun değil.';
  end if;
  select o.kamera_ikinci_okuma into v_kip from public.otopark_ayarlari o where o.id = 1;

  if p_tur is null then
    update public.istisnalar
       set ikinci_okuma = coalesce(ikinci_okuma, '{"deneme": 1}'::jsonb)
             || jsonb_build_object('at', now(), 'durum', 'HATA',
                                   'hata', left(coalesce(p_ham ->> 'hata', ''), 200))
     where id = p_kart;
    return jsonb_build_object('karar', 'HATA');
  end if;

  v_plaka := nullif(public.normalize_plaka(p_plaka), '');
  -- Kamera okumasıdır: 040'ın günlük sayımına girer.
  insert into public.plaka_okuma_log (saglayici, ham_yanit, guven, onerilen, gecen_ms, kaynak)
  values ('claude-haiku-5-5', p_ham, least(1, greatest(0, p_guven)), v_plaka,
          case when p_ham ->> 'gecen_ms' ~ '^[0-9]{1,7}$' then (p_ham ->> 'gecen_ms')::integer end,
          'KAMERA');

  v_tahmin  := nullif(public.normalize_plaka(v_k.ham_yanit ->> 'tahmin'), '');
  v_hareket := v_k.ham_yanit ->> 'hareket';
  v_karar := case
    when p_tur <> 'ARAC' then 'ARAC_DEGIL'
    -- vlm.ts'nin TR_PLAKA'sı: Q, W, X yok.
    when v_plaka is null or v_plaka !~
      '^(0[1-9]|[1-7][0-9]|8[01])([A-PR-VYZ][0-9]{4,5}|[A-PR-VYZ]{2}[0-9]{3,4}|[A-PR-VYZ]{3}[0-9]{2,3})$'
      then 'OKUNAMADI'
    -- Yönü bilinmeyen araç içeride de olabilir: plaka karta öneri kalır.
    when v_hareket is null or v_hareket not in ('GIRDI', 'CIKTI') then 'YON_YOK'
    -- Işık geçişinde ya da kapıdaki kalabalıkta kartlar art arda gelir ve
    -- fotoğraftaki araç çoğu kez park hâlindedir: insan baksın.
    when (select count(*) from public.istisnalar i
           where i.tur::text = 'OKUNAMADI' and i.yon = 'ORTAK' and i.kaynak::text = 'KAMERA'
             and i.id <> v_k.id
             and i.kaynak_zaman > v_k.kaynak_zaman - interval '3 minutes'
             and i.kaynak_zaman < v_k.kaynak_zaman + interval '3 minutes') >= 3 then 'KUME'
    when v_hareket = 'CIKTI' and exists (select 1 from public.biletler b
           where b.durum = 'ACIK' and b.plaka = v_plaka) then 'ACIK_BILET'
    when v_plaka = v_tahmin then 'TAHMIN_AYNI'
    when p_guven >= 0.95 then 'GUVEN'
    else 'ONERI' end;
  v_isle := v_kip = 'ACIK' and v_k.cozuldu_at is null and v_k.plaka is null;
  -- Bir insan ya da köprünün yeniden denemesi önce davrandı.
  if v_kip = 'ACIK' and not v_isle then
    v_karar := 'GEC';
  end if;

  update public.istisnalar
     set ikinci_okuma = coalesce(ikinci_okuma, '{"deneme": 1}'::jsonb)
           || jsonb_build_object('at', now(), 'durum', 'TAMAM', 'kip', v_kip, 'tur', p_tur,
                                 'plaka', v_plaka, 'guven', p_guven, 'karar', v_karar)
   where id = p_kart;

  if v_isle and v_karar = 'ARAC_DEGIL' then
    update public.istisnalar
       set cozuldu_at = now(),
           cozum_notu = 'İkinci okuma: araç değil ('
             || case p_tur when 'INSAN' then 'insan' when 'ESYA' then 'eşya' else 'boş' end || ')'
     where id = p_kart and cozuldu_at is null;
  elsif v_isle and v_karar in ('ACIK_BILET', 'TAHMIN_AYNI', 'GUVEN') then
    v_sonuc := public.kamera_tek_kapi(v_plaka, v_k.islem_id, v_k.kaynak_zaman, v_k.foto_path,
                 (v_k.ham_yanit - 'tahmin' - 'guven') || '{"ikinci_okuma": true}'::jsonb, v_hareket);
    if v_k.foto_path is not null then
      perform public.kamera_foto_bagla(v_k.islem_id,
        case when v_sonuc ->> 'karar' = 'CIKIS' then (v_sonuc ->> 'bilet_id')::uuid end,
        v_k.kaynak_zaman, v_k.foto_path, v_k.yakin_path);
    end if;
    update public.istisnalar
       set ikinci_okuma = ikinci_okuma || jsonb_build_object('sonuc', v_sonuc),
           cozum_notu = replace(cozum_notu, 'Kamera yeniden denedi ve okudu', 'İkinci okuma')
     where id = p_kart;
    perform public.audit('kamera_ikinci_okuma', 'istisnalar', p_kart,
      jsonb_build_object('plaka', v_plaka, 'guven', p_guven, 'karar', v_karar, 'sonuc', v_sonuc));
  elsif v_isle and v_karar <> 'OKUNAMADI' and v_tahmin is null then
    -- Karta öneri: plaka alanı bununla başlar (039'un tahmini gibi).
    update public.istisnalar
       set ham_yanit = coalesce(ham_yanit, '{}'::jsonb)
             || jsonb_build_object('tahmin', v_plaka, 'guven', p_guven)
     where id = p_kart;
  end if;

  return jsonb_build_object('karar', v_karar, 'kip', v_kip, 'sonuc', v_sonuc);
end
$fn$;

-- --------------------------------------------------------------- tetikle ---
create or replace function public.ikinci_okuma_tetikle() returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_ayar public.foto_temizlik_ayar;
begin
  if (select o.kamera_ikinci_okuma from public.otopark_ayarlari o where o.id = 1)
       is not distinct from 'KAPALI'
     or not exists (select 1 from public.ikinci_okuma_adaylari()) then
    return;
  end if;
  select * into v_ayar from public.foto_temizlik_ayar where id = 1;
  if not found or v_ayar.url !~ '/foto-temizle/?$' then
    return;
  end if;
  perform net.http_post(
    url                  := regexp_replace(v_ayar.url, '/foto-temizle/?$', '/kart-oku'),
    body                 := '{}'::jsonb,
    headers              := jsonb_build_object(
                              'Content-Type', 'application/json',
                              'x-temizlik-secret', v_ayar.gizli),
    timeout_milliseconds := 60000
  );
end
$fn$;

-- ------------------------------------------------------------- yetkiler ----
revoke all on function public.ikinci_okuma_adaylari() from public, anon, authenticated, service_role;
revoke all on function public.ikinci_okuma_tetikle()  from public, anon, authenticated, service_role;
revoke all on function public.ikinci_okuma_sirasi(integer) from public, anon, authenticated, service_role;
revoke all on function public.ikinci_okuma_yaz(uuid, text, text, numeric, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.ikinci_okuma_sirasi(integer) to service_role;
grant execute on function public.ikinci_okuma_yaz(uuid, text, text, numeric, jsonb) to service_role;

select cron.schedule('otopark-ikinci-okuma', '* * * * *', $$select public.ikinci_okuma_tetikle()$$);

-- ------------------------------------------------------------- doğrulama ---
do $do$
declare
  f text;
  r text;
begin
  foreach f in array array[
    'public.ikinci_okuma_adaylari()', 'public.ikinci_okuma_tetikle()',
    'public.ikinci_okuma_sirasi(integer)',
    'public.ikinci_okuma_yaz(uuid, text, text, numeric, jsonb)'] loop
    foreach r in array array['anon', 'authenticated', 'service_role'] loop
      if has_function_privilege(r, f, 'execute')
         is distinct from (r = 'service_role' and (f like '%sirasi%' or f like '%yaz(%')) then
        raise exception '138: % için % yetkisi yanlış', f, r;
      end if;
    end loop;
  end loop;
  if (select kamera_ikinci_okuma from public.otopark_ayarlari where id = 1) is null then
    raise exception '138: ayar satırı yok';
  end if;
  if not exists (select 1 from cron.job where jobname = 'otopark-ikinci-okuma') then
    raise exception '138: dakikalık iş kurulmadı';
  end if;
end
$do$;

commit;
