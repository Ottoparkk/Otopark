-- ============================================================================
-- 101  Aracın yakın planı (küçük fotoğraf)
-- ============================================================================

begin;

-- Sahip 01.12 (köprü 1.4.8 F6): kart ve bilet fotoğrafında araç küçük ve
-- kenarda, plaka okunmuyor. Köprü her olayda ikinci bir fotoğraf da gönderir:
-- aracın kutusu + %10, tam çözünürlükten (`kamera/<islem_id>-yakin.jpg`).
-- Uygulamada küçük fotoğraf yakın plan, dokununca sahne tam ekran.
--
-- Tasarım 074'ünki (sahip 20.11). 074 hiç koşulmadı ve gövdeleri 082 / 083 /
-- 095 ile eskidi (koşsaydı onları geri alırdı): burada aynı adlar, SON
-- gövdelerin üstüne. 074 dosyası koşulmamalı.
--   · Üç yeni sütun: biletler.giris_yakin / cikis_yakin, istisnalar.yakin_path.
--     Dosyaları 043'ün temizliği nesnenin yaşına göre siler: değişiklik yok.
--   · kamera_foto_bagla (054 gövdesi, sonrakiler değiştirmedi) + `p_yakin
--     text default null`: her yakın sütun eşinin koşuluyla, yalnızca boşken;
--     yol yalnızca bu olayınki. Eski webhook (adlı 4 argüman) aynı fonksiyona
--     çözülür — 4 argümanlı tanım kaldırılır, iki tanım kalmaz.
--   · Değişmezlik guard'ı (095 gövdesi): yakın sütunlar v_detach'te (gece işi
--     kapanmış bilette boşaltabilsin); app.kamera_foto bayrağı cikis_yakin'i
--     de yalnızca boşken bırakır.
--   · Gece işi (083 gövdesi): üç yakın sütunu da saklama dolunca boşaltır.
--   · Karttan açılan bilet: kartın fotoğrafını taşıyan her yol (056
--     istisna_bilet_ac, 072 _saatli, 090 kamera_yeniden_giris, 099
--     kamera_tek_kapi) bileti bilet_ac ile kartın foto_path'iyle açar. Beş
--     büyük gövdeyi kopyalamak yerine tek BEFORE INSERT tetiği: giris_foto bir
--     kartın foto_path'iyse o kartın yakin_path'i giris_yakin'e yazılır.
-- Gövdeler kaynaklarından BİREBİR; değişen her yer "101" ile işaretli.
-- 099 ve 100'den SONRA koşulur. Smoke: PASS 93 (074'ün testi, artık
-- atlanmıyor) ve PASS 177.

-- --------------------------------------------------------------- şema -----

alter table public.biletler
  add column if not exists giris_yakin text,
  add column if not exists cikis_yakin text;
alter table public.istisnalar
  add column if not exists yakin_path text;

-- ------------------------------------------------- kamera_foto_bagla -----
-- 054 gövdesi + yakın plan. Yeni imza (5 argüman) eskisinin yanına ikinci
-- tanım olarak düşerdi: önce eskisi kaldırılır.

drop function if exists public.kamera_foto_bagla(uuid, uuid, timestamptz, text);

create or replace function public.kamera_foto_bagla(
  p_islem_id uuid,
  p_bilet_id uuid,
  p_zaman    timestamptz,
  p_foto     text,
  p_yakin    text default null   -- 101: aracın yakın planı
) returns integer
language plpgsql security definer set search_path = public as $fn$
declare
  v_n integer := 0;
  v_k integer;
begin
  if auth.uid() is not null then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_islem_id is null then
    raise exception 'İşlem kimliği zorunludur.';
  end if;
  if p_foto is distinct from ('kamera/' || p_islem_id::text || '.jpg') then
    raise exception 'Fotoğraf yolu bu kamera olayına ait değil.';
  end if;
  -- 101: yakın planın yolu da yalnızca bu olayınki.
  if p_yakin is not null
     and p_yakin is distinct from ('kamera/' || p_islem_id::text || '-yakin.jpg') then
    raise exception 'Yakın plan yolu bu kamera olayına ait değil.';
  end if;

  update public.biletler
     set giris_foto = p_foto
   where islem_id = p_islem_id and giris_kaynak = 'KAMERA'
     and durum = 'ACIK' and giris_foto is null;
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  -- 101: eşiyle aynı koşul, yalnızca boşken.
  if p_yakin is not null then
    update public.biletler
       set giris_yakin = p_yakin
     where islem_id = p_islem_id and giris_kaynak = 'KAMERA'
       and durum = 'ACIK' and giris_yakin is null;
    get diagnostics v_k = row_count;
    v_n := v_n + v_k;
  end if;

  update public.istisnalar
     set foto_path = p_foto
   where islem_id = p_islem_id and kaynak = 'KAMERA' and foto_path is null;
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  if p_yakin is not null then
    update public.istisnalar
       set yakin_path = p_yakin
     where islem_id = p_islem_id and kaynak = 'KAMERA' and yakin_path is null;
    get diagnostics v_k = row_count;
    v_n := v_n + v_k;
  end if;

  if p_bilet_id is not null and p_zaman is not null then
    update public.biletler
       set cikis_foto = p_foto
     where id = p_bilet_id and durum = 'ACIK'
       and cikis_bekliyor_at = p_zaman and cikis_foto is null;
    get diagnostics v_k = row_count;
    v_n := v_n + v_k;
    if p_yakin is not null then
      update public.biletler
         set cikis_yakin = p_yakin
       where id = p_bilet_id and durum = 'ACIK'
         and cikis_bekliyor_at = p_zaman and cikis_yakin is null;
      get diagnostics v_k = row_count;
      v_n := v_n + v_k;
    end if;

    -- 054: kameranın bu olayda kapattığı bilet.
    perform set_config('app.kamera_foto', p_bilet_id::text, true);
    update public.biletler
       set cikis_foto = p_foto
     where id = p_bilet_id and durum = 'KAPALI' and cikis_kaynak = 'KAMERA'
       and cikis_at = p_zaman and cikis_foto is null;
    get diagnostics v_k = row_count;
    v_n := v_n + v_k;
    -- 101: aynı bayrakla yakın plan (guard yalnızca boşken bırakır; cikis_foto
    -- dolu olsa da — eski webhook fotoğrafı önce bağlamış olabilir).
    if p_yakin is not null then
      update public.biletler
         set cikis_yakin = p_yakin
       where id = p_bilet_id and durum = 'KAPALI' and cikis_kaynak = 'KAMERA'
         and cikis_at = p_zaman and cikis_yakin is null;
      get diagnostics v_k = row_count;
      v_n := v_n + v_k;
    end if;
    perform set_config('app.kamera_foto', '', true);
  end if;

  return v_n;
end
$fn$;

revoke all on function public.kamera_foto_bagla(uuid, uuid, timestamptz, text, text) from public;
revoke all on function public.kamera_foto_bagla(uuid, uuid, timestamptz, text, text)
  from anon, authenticated, service_role;
grant execute on function public.kamera_foto_bagla(uuid, uuid, timestamptz, text, text)
  to service_role;

-- ---------------------------------------------- değişmezlik guard'ı -----
-- 095 gövdesi + yakın plan. `create or replace` yetkileri korur.

create or replace function public.biletler_immutable_guard() returns trigger
language plpgsql as $fn$
declare
  v_detach text[] := array[
    'park_yeri_id','vardiya_id','kapatan_vardiya_id','abonman_id',
    'giris_by','cikis_by','iptal_by',
    -- 066: ücretsiz çıkışı veren; profil silinirse `on delete set null`
    'ucretsiz_by',
    -- 082: aşım kararını veren
    'asim_karar_by',
    -- photo paths: nulled by the nightly retention purge, never money
    'giris_foto','cikis_foto',
    -- 101: aracın yakın planı — aynı saklama, aynı kural
    'giris_yakin','cikis_yakin',
    -- okuma kaydı silinirse referans düşer; para değil
    'plaka_okuma_id'
  ];
  v_old jsonb := to_jsonb(old);
  v_new jsonb := to_jsonb(new);
  v_key text;
begin
  if old.durum = 'ACIK' then
    return new;
  end if;

  if coalesce(current_setting('app.bilet_iptal', true), '') = old.id::text then
    return new;
  end if;

  -- 054: "Araç çıkmadı" — kameranın kapattığı, parası alınmamış bilet.
  if coalesce(current_setting('app.bilet_geri_ac', true), '') = old.id::text then
    return new;
  end if;

  if coalesce(current_setting('app.bilet_tahsil', true), '') = old.id::text then
    v_old := v_old - 'tahsil_kurus' - 'odeme_yontemi';
    v_new := v_new - 'tahsil_kurus' - 'odeme_yontemi';
  end if;

  -- 066: sonradan ücretsiz çıkış — yalnızca ücret ve ücretsiz çıkış izi
  -- değişebilir (koşulları `bilet_ucretsiz_cikis` denetler, app.bilet_tahsil
  -- gibi). Tahsil, yöntem, çıkış bilgileri ve geri kalan her şey değişmez.
  if coalesce(current_setting('app.bilet_ucretsiz', true), '') = old.id::text then
    v_old := v_old - 'ucret_kurus' - 'ucret_degistirildi' - 'ucret_sebep'
                   - 'ucretsiz_sebep' - 'ucretsiz_not' - 'ucretsiz_by' - 'ucretsiz_at';
    v_new := v_new - 'ucret_kurus' - 'ucret_degistirildi' - 'ucret_sebep'
                   - 'ucretsiz_sebep' - 'ucretsiz_not' - 'ucretsiz_by' - 'ucretsiz_at';
  end if;

  -- 082: kapanmış bilette süre aşımı kararı — yalnızca ücret ve karar izi
  -- (koşulları bilet_asim_karar denetler: ödeme alınmamış, kendi vardiyası).
  if coalesce(current_setting('app.bilet_asim', true), '') = old.id::text then
    v_old := v_old - 'ucret_kurus' - 'asim_karar' - 'asim_karar_by' - 'asim_karar_at';
    v_new := v_new - 'ucret_kurus' - 'asim_karar' - 'asim_karar_by' - 'asim_karar_at';
  end if;

  -- 095: Çıkışı düzelt — yalnızca ücret, yıkama, ticari, tahsil ve yöntem
  -- (koşulları ve para kayıtlarını bilet_cikis_duzelt yazar). Çıkış saati,
  -- çıkışı veren, plaka ve geri kalan her şey değişmez.
  if coalesce(current_setting('app.bilet_duzelt', true), '') = old.id::text then
    v_old := v_old - 'ucret_kurus' - 'yikama_kurus' - 'yikama_at'
                   - 'ticari_kurus' - 'ticari_at' - 'tahsil_kurus' - 'odeme_yontemi';
    v_new := v_new - 'ucret_kurus' - 'yikama_kurus' - 'yikama_at'
                   - 'ticari_kurus' - 'ticari_at' - 'tahsil_kurus' - 'odeme_yontemi';
  end if;

  -- 054: kameranın kapattığı biletin çıkış fotoğrafı — yalnızca boşken.
  if coalesce(current_setting('app.kamera_foto', true), '') = old.id::text
     and old.cikis_foto is null then
    v_old := v_old - 'cikis_foto';
    v_new := v_new - 'cikis_foto';
  end if;

  -- 101: aynı bayrakla çıkışın yakın planı — yalnızca boşken (cikis_foto dolu
  -- olsa da; ikisi ayrı UPDATE ile yazılır).
  if coalesce(current_setting('app.kamera_foto', true), '') = old.id::text
     and old.cikis_yakin is null then
    v_old := v_old - 'cikis_yakin';
    v_new := v_new - 'cikis_yakin';
  end if;

  foreach v_key in array v_detach loop
    if v_new -> v_key <> 'null'::jsonb and v_new -> v_key is distinct from v_old -> v_key then
      raise exception
        'Kapanmış bilet değiştirilemez (bilet %). Düzeltme için karşı kayıt girin.', old.id;
    end if;
    v_old := v_old - v_key;
    v_new := v_new - v_key;
  end loop;

  if v_old = v_new then
    return new;
  end if;

  raise exception
    'Kapanmış bilet değiştirilemez (bilet %). Düzeltme için karşı kayıt girin.', old.id;
end
$fn$;

-- --------------------------------------------------------- gece işi -----
-- 083 gövdesi + yakın plan (3. adım). `create or replace` yetkileri korur.

create or replace function public.run_gunluk_bakim() returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_bugun    date := (now() at time zone 'Europe/Istanbul')::date;
  v_saklama  integer;
  v_terk     integer;
  v_sayi     integer;
  v_r        record;
begin
  select o.foto_saklama_gun, o.terk_esik_saat
    into v_saklama, v_terk
    from public.otopark_ayarlari o where o.id = 1;
  v_saklama := coalesce(v_saklama, 30);
  v_terk    := coalesce(v_terk, 48);

  -- 1. Subscriptions that ran out yesterday stop being AKTIF. The ticket
  --    flow reads durum, so this is what makes a lapsed car start paying.
  update public.abonmanlar
     set durum = 'DOLDU'
   where durum = 'AKTIF' and bitis < v_bugun;

  -- 2. 083: ending soon — Personel and Yönetici, 4 days before and on the
  --    last day, again every month after a renewal (abonman_bitis_bildirimleri).
  perform public.abonman_bitis_bildirimleri(v_bugun);

  -- 3. KVKK retention. A plate is personal data; the ticket is kept as an
  --    accounting record, the photo is evidence with a short life.
  --    024 forbids 0, so this guard is a backstop now, not a setting.
  if v_saklama > 0 then
    -- 043: the FILES are removed by the Edge Function foto-temizle through
    -- the Storage API (step 8). A SQL delete on the storage table removed
    -- only the metadata row: the file stayed in the bucket, orphaned,
    -- still counted against the 1 GB and kept past this retention (KVKK).

    -- Drop the now-dangling paths so the UI shows "no photo" instead of a
    -- broken image. Permitted on closed tickets by the immutability guard,
    -- which treats a reference going NULL as a detach, not an edit.
    update public.biletler
       set giris_foto = null
     where giris_foto is not null
       and created_at < now() - make_interval(days => v_saklama);
    update public.biletler
       set cikis_foto = null
     where cikis_foto is not null
       and created_at < now() - make_interval(days => v_saklama);
    update public.istisnalar
       set foto_path = null
     where foto_path is not null
       and created_at < now() - make_interval(days => v_saklama);
    -- 101: aracın yakın planı, aynı saklama.
    update public.biletler
       set giris_yakin = null
     where giris_yakin is not null
       and created_at < now() - make_interval(days => v_saklama);
    update public.biletler
       set cikis_yakin = null
     where cikis_yakin is not null
       and created_at < now() - make_interval(days => v_saklama);
    update public.istisnalar
       set yakin_path = null
     where yakin_path is not null
       and created_at < now() - make_interval(days => v_saklama);
  end if;

  -- 4. Abandoned vehicles: still open long past any plausible stay. One
  --    notice per ticket — the link doubles as the dedupe key.
  for v_r in
    select b.id, b.plaka, b.giris_at
      from public.biletler b
     where b.durum = 'ACIK'
       and b.giris_at < now() - make_interval(hours => v_terk)
       and not exists (
         select 1 from public.notifications n
          where n.tur = 'TERK_EDILMIS'
            and n.link = '/gise/bilet/' || b.id::text)
  loop
    perform public.notify_yonetici('TERK_EDILMIS', 'Terk edilmiş olabilir',
      v_r.plaka || ' — ' || round(extract(epoch from (now() - v_r.giris_at)) / 3600.0)
        || ' saattir içeride.',
      '/gise/bilet/' || v_r.id::text);
  end loop;

  -- 5. Onay kuyruğunda unutulan tahsilat. Ciro yalnızca ONAYLANDI satırlarını
  --    sayar, yani bekleyen para kasayı sessizce eksik gösterir.
  select count(*)::integer into v_sayi
    from public.tahsilatlar t
   where t.durum = 'BEKLIYOR' and t.created_at < now() - interval '48 hours';
  if v_sayi > 0 and not exists (
       select 1 from public.notifications n
        where n.tur = 'ONAY_BEKLIYOR' and n.created_at > now() - interval '20 hours')
  then
    perform public.notify_yonetici('ONAY_BEKLIYOR', 'Onay bekleyen tahsilat',
      v_sayi || ' tahsilat 48 saatten uzun süredir onay bekliyor.', '/finans/onay');
  end if;

  -- 6. Çözülmemiş istisna. Son 20 saatte aynı türden bildirim gittiyse
  --    tekrarlanmaz — tek tek bildirilen yeni kayıtlar da bu kapsamdadır,
  --    ve bu bilinçli: zaten haber verilmiş bir şey iki kez duyurulmaz.
  select count(*)::integer into v_sayi
    from public.istisnalar i
   where i.cozuldu_at is null and i.alindi_zaman < now() - interval '48 hours';
  if v_sayi > 0 and not exists (
       select 1 from public.notifications n
        where n.tur = 'ISTISNA' and n.created_at > now() - interval '20 hours')
  then
    perform public.notify_yonetici('ISTISNA', 'Çözülmemiş kayıt',
      v_sayi || ' kayıt 48 saatten uzun süredir bekliyor.', '/istisnalar');
  end if;

  -- 7. Onay bekleyen üyelik. Kayıt anında bir bildirim gider; kaçarsa kişi
  --    uygulamayı hiç kullanamaz ve kimse bunu bir daha duymazdı.
  select count(*)::integer into v_sayi
    from public.profiles p
   where p.durum = 'PENDING' and p.created_at < now() - interval '48 hours';
  if v_sayi > 0 and not exists (
       select 1 from public.notifications n
        where n.tur = 'YENI_UYELIK' and n.created_at > now() - interval '20 hours')
  then
    perform public.notify_yonetici('YENI_UYELIK', 'Onay bekleyen kayıt',
      v_sayi || ' kişi 48 saatten uzun süredir onay bekliyor.', '/yonetim/personel');
  end if;

  -- 8. 043: delete the expired photo FILES through the Storage API (the
  --    request is sent after this transaction commits; foto-temizle lists
  --    with foto_temizlik_listesi, which uses the same retention). Own
  --    sub-block: a cleanup problem must never undo steps 1–7.
  begin
    perform public.foto_temizlik_tetikle();
  exception when others then
    raise warning 'fotoğraf temizliği tetiklenemedi: %', sqlerrm;
  end;

  -- 9. 058: kameranın dünkü özeti Yönetici'ye (kamera açıkken, günde bir).
  --    Kendi alt bloğu: özetteki bir sorun 1–8'i asla geri almaz.
  begin
    perform public.kamera_gunluk_rapor();
  exception when others then
    raise warning 'kamera günlük özeti yazılamadı: %', sqlerrm;
  end;
end
$fn$;

-- ------------------------------------------- karttan açılan bilet -----
-- Kartın fotoğrafıyla açılan bilet kartın yakın planını da alır. Yalnızca
-- giris_yakin boşken ve giris_foto bir kamera yoluysa; kart bulunmazsa ya da
-- yakın planı yoksa boş kalır.

create or replace function public.biletler_yakin_karttan() returns trigger
language plpgsql security definer set search_path = public as $fn$
begin
  if new.giris_yakin is null and new.giris_foto like 'kamera/%' then
    select i.yakin_path into new.giris_yakin
      from public.istisnalar i
     where i.foto_path = new.giris_foto and i.yakin_path is not null
     limit 1;
  end if;
  return new;
end
$fn$;

revoke all on function public.biletler_yakin_karttan() from public;
revoke all on function public.biletler_yakin_karttan() from anon, authenticated, service_role;

drop trigger if exists biletler_yakin_karttan on public.biletler;
create trigger biletler_yakin_karttan
  before insert on public.biletler
  for each row execute function public.biletler_yakin_karttan();

-- ------------------------------------------------------------ doğrulama ---

do $do$
declare
  f text := 'public.kamera_foto_bagla(uuid, uuid, timestamptz, text, text)';
  r text;
begin
  if to_regprocedure('public.kamera_foto_bagla(uuid, uuid, timestamptz, text)') is not null then
    raise exception '101: eski 4 argümanlı kamera_foto_bagla duruyor';
  end if;
  if not has_function_privilege('service_role', f, 'execute') then
    raise exception '101: kamera_foto_bagla service_role rolüne kapalı — webhook çalışmaz';
  end if;
  foreach r in array array['anon', 'authenticated'] loop
    if has_function_privilege(r, f, 'execute') then
      raise exception '101: kamera_foto_bagla % rolüne açık kaldı', r;
    end if;
  end loop;
  foreach r in array array['anon', 'authenticated', 'service_role'] loop
    if has_function_privilege(r, 'public.biletler_yakin_karttan()', 'execute') then
      raise exception '101: biletler_yakin_karttan % rolüne açık kaldı', r;
    end if;
  end loop;
  if not exists (select 1 from pg_trigger
                  where tgname = 'biletler_yakin_karttan' and tgrelid = 'public.biletler'::regclass) then
    raise exception '101: biletler_yakin_karttan tetiği yok';
  end if;
  if position('cikis_yakin' in pg_get_functiondef('public.biletler_immutable_guard()'::regprocedure)) = 0
     or position('app.bilet_duzelt' in pg_get_functiondef('public.biletler_immutable_guard()'::regprocedure)) = 0 then
    raise exception '101: guard yakın planı ya da 095 dalını içermiyor';
  end if;
  if position('yakin_path' in pg_get_functiondef('public.run_gunluk_bakim()'::regprocedure)) = 0 then
    raise exception '101: gece işi yakın planı boşaltmıyor';
  end if;
end
$do$;

commit;
