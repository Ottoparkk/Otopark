-- ============================================================================
-- 128  Günlük rapor bildirimi: Yönetici'nin telefonuna günün özeti
-- ============================================================================

begin;

-- Sahip 12.12: her gün Yönetici'ye bir bildirim (uygulama içi + Web Push,
-- send-push üzerinden). Metin (sahibin seçtiği "A", karşılaştırma satırı yok,
-- "ücretsiz kalanlar" ve "girişler" eklendi):
--
--   Perşembe cirosu: 7.429 ₺
--   Kasa 17 ₺ eksik (sayılan 4.350 ₺)          ← fazla / tuttu / sayılmadı
--   Nakit 4.367 · Kart 2.722 · Havale 340      ← 0 ₺ yöntem düşer
--   60 giriş · 52 çıkış · 12 içeride
--   3 ücretsiz çıkış · 2 ödemesiz çıkış · 1 iptal   ← 0 olan düşer; hepsi 0 ise satır yok
--
-- Gün Rapor'un günüdür (124): D−1 21:00 → D 21:00 İstanbul. Tutarlar
-- rapor_gunu ile aynı (REDDEDILDI dışarıda); giriş / çıkış / içeride
-- gun_raporu'nun kuralları; içeride günün sonundaki (21:00) durumdur.
-- "Ödemesiz" ve "ücretsiz" bilet satırından sayılır, denetim kaydından değil:
-- kameranın ödemesiz kapattığı bilet de sayılsın, sonradan tahsil edilen
-- sayılmasın (rapor gönderildiği andaki durum).
--
-- Ne zaman: günün kasa sayımı kaydedilince (21:00'den sonraysa hemen); sayım
-- 20:30–21:00 arasındaysa 21:00'de; hiç sayılmazsa 00:00'da "Kasa sayılmadı"
-- ile. Günde bir kez: bağlantı (/vardiya?gun=…) tekrar anahtarıdır. Sonraki
-- düzeltme yeniden göndermez.
--
-- notify_yonetici KULLANILMAZ: o, işlemi yapanı (auth.uid()) dışarıda bırakır;
-- Yönetici kasayı kendisi sayınca kendi raporunu alamazdı. Tercih (notif_prefs)
-- aynı biçimde gözetilir.
--
-- Yeni bildirim türü bu işlemde YALNIZCA tanımlanır; literal'i yalnızca
-- PL/pgSQL gövdelerinde geçer (050 / 115 / 123 deseni).

do $$
begin
  if to_regprocedure('public.onay_bekleyenleri_onayla()') is null then
    raise exception '128: 127 koşulmamış — onay_bekleyenleri_onayla yok';
  end if;
end $$;

alter type public.bildirim_tur add value if not exists 'GUNLUK_RAPOR';

-- ------------------------------------------------------------ tutar metni --
-- İstemcinin formatTL'i ile aynı: binlik nokta, kuruş yalnızca varsa (",50").
create or replace function public.tutar_metin(p_kurus bigint)
returns text
language sql immutable set search_path = public as $fn$
  select case when p_kurus < 0 then '-' else '' end
      || regexp_replace((abs(p_kurus) / 100)::text, '(\d)(?=(\d{3})+$)', '\1.', 'g')
      || case when abs(p_kurus) % 100 = 0 then ''
              else ',' || lpad((abs(p_kurus) % 100)::text, 2, '0') end;
$fn$;

create or replace function public.tl_metin(p_kurus bigint)
returns text
language sql immutable set search_path = public as $fn$
  select public.tutar_metin(p_kurus) || ' ₺';
$fn$;

-- ------------------------------------------------------------ rapor biçimi --
-- Saf: verilen sayılardan başlık ve gövde. Sınaması kolay olsun diye veriden
-- ayrı (smoke PASS 242 dört kasa durumunu birebir sınar).
create or replace function public.gunluk_rapor_bicim(p jsonb)
returns table (baslik text, govde text)
language plpgsql immutable set search_path = public as $fn$
declare
  v_gun      date := (p ->> 'gun')::date;
  v_gunler   text[] := array['Pazar', 'Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi'];
  v_sayim    jsonb := p -> 'sayim';
  v_sayilan  bigint;
  v_fark     bigint;
  v_satirlar text[] := '{}';
  v_parca    text[] := '{}';
  v_n        bigint;
begin
  baslik := v_gunler[extract(dow from v_gun)::int + 1] || ' cirosu: '
         || public.tl_metin(coalesce((p ->> 'toplam')::bigint, 0));

  if v_sayim is null or jsonb_typeof(v_sayim) = 'null' then
    v_satirlar := v_satirlar || 'Kasa sayılmadı'::text;
  else
    v_sayilan := (v_sayim ->> 'sayilan')::bigint;
    v_fark    := (v_sayim ->> 'fark')::bigint;
    v_satirlar := v_satirlar || (case
      when v_fark < 0 then 'Kasa ' || public.tl_metin(-v_fark) || ' eksik (sayılan ' || public.tl_metin(v_sayilan) || ')'
      when v_fark > 0 then 'Kasa ' || public.tl_metin(v_fark)  || ' fazla (sayılan ' || public.tl_metin(v_sayilan) || ')'
      else 'Kasa tuttu (' || public.tl_metin(v_sayilan) || ')'
    end);
  end if;

  v_n := coalesce((p ->> 'nakit')::bigint, 0);
  if v_n <> 0 then v_parca := v_parca || ('Nakit ' || public.tutar_metin(v_n)); end if;
  v_n := coalesce((p ->> 'kart')::bigint, 0);
  if v_n <> 0 then v_parca := v_parca || ('Kart ' || public.tutar_metin(v_n)); end if;
  v_n := coalesce((p ->> 'havale')::bigint, 0);
  if v_n <> 0 then v_parca := v_parca || ('Havale ' || public.tutar_metin(v_n)); end if;
  if cardinality(v_parca) > 0 then
    v_satirlar := v_satirlar || array_to_string(v_parca, ' · ');
  end if;

  v_satirlar := v_satirlar || (
       coalesce((p ->> 'giris')::bigint, 0)   || ' giriş · '
    || coalesce((p ->> 'cikis')::bigint, 0)   || ' çıkış · '
    || coalesce((p ->> 'iceride')::bigint, 0) || ' içeride');

  v_parca := '{}';
  v_n := coalesce((p ->> 'ucretsiz')::bigint, 0);
  if v_n <> 0 then v_parca := v_parca || (v_n || ' ücretsiz çıkış'); end if;
  v_n := coalesce((p ->> 'odemesiz')::bigint, 0);
  if v_n <> 0 then v_parca := v_parca || (v_n || ' ödemesiz çıkış'); end if;
  v_n := coalesce((p ->> 'iptal')::bigint, 0);
  if v_n <> 0 then v_parca := v_parca || (v_n || ' iptal'); end if;
  if cardinality(v_parca) > 0 then
    v_satirlar := v_satirlar || array_to_string(v_parca, ' · ');
  end if;

  govde := array_to_string(v_satirlar, E'\n');
  return next;
end
$fn$;

-- ------------------------------------------------------------ rapor verisi --
create or replace function public.gunluk_rapor_verisi(p_gun date)
returns jsonb
language plpgsql stable security definer set search_path = public as $fn$
declare
  v_bas timestamptz;
  v_bit timestamptz;
  v_j   jsonb;
begin
  if p_gun is null then
    raise exception 'Gün gerekli.';
  end if;
  v_bas := ((p_gun - 1) + time '21:00') at time zone 'Europe/Istanbul';   -- 124: 21:00 günü
  v_bit := v_bas + interval '1 day';

  select jsonb_build_object(
           'nakit',  coalesce(sum(t.tutar_kurus) filter (where t.yontem = 'NAKIT'), 0),
           'kart',   coalesce(sum(t.tutar_kurus) filter (where t.yontem = 'KREDI_KARTI'), 0),
           'havale', coalesce(sum(t.tutar_kurus) filter (where t.yontem = 'HAVALE'), 0),
           'toplam', coalesce(sum(t.tutar_kurus), 0))
    into v_j
    from public.tahsilatlar t
   where t.created_at >= v_bas and t.created_at < v_bit
     and t.durum <> 'REDDEDILDI';

  return v_j || jsonb_build_object(
    'gun', p_gun,
    'giris', (select count(*) from public.biletler b
               where b.giris_at >= v_bas and b.giris_at < v_bit),
    'cikis', (select count(*) from public.biletler b
               where b.durum = 'KAPALI' and b.cikis_at >= v_bas and b.cikis_at < v_bit),
    'iceride', (select count(*) from public.biletler b
                 where b.durum <> 'IPTAL' and b.giris_at < v_bit
                   and (b.cikis_at is null or b.cikis_at >= v_bit)),
    'ucretsiz', (select count(*) from public.biletler b
                  where b.durum = 'KAPALI' and b.cikis_at >= v_bas and b.cikis_at < v_bit
                    and b.ucretsiz_sebep is not null),
    'odemesiz', (select count(*) from public.biletler b
                  where b.durum = 'KAPALI' and b.cikis_at >= v_bas and b.cikis_at < v_bit
                    and b.ucretsiz_sebep is null
                    and b.tahsil_kurus < b.ucret_kurus - coalesce(b.indirim_kurus, 0)),
    'iptal', (select count(*) from public.biletler b
               where b.durum = 'IPTAL' and b.iptal_at >= v_bas and b.iptal_at < v_bit),
    'sayim', (select jsonb_build_object('sayilan', s.sayilan_kurus, 'fark', s.fark_kurus)
                from public.kasa_sayimlari s
               where s.gun = p_gun and s.durum <> 'REDDEDILDI'
               limit 1));
end
$fn$;

create or replace function public.gunluk_rapor_metni(p_gun date)
returns table (baslik text, govde text)
language sql stable security definer set search_path = public as $fn$
  select b.baslik, b.govde from public.gunluk_rapor_bicim(public.gunluk_rapor_verisi(p_gun)) b;
$fn$;

-- ------------------------------------------------------------------ gönder --
-- p_an: "şimdi" (smoke testi saati verir). Gün bitmeden (D 21:00) gitmez;
-- p_zorla yoksa sayım da gerekir. Döner: bu çağrı bildirim yazdı mı.
create or replace function public.gunluk_rapor_gonder_an(p_gun date, p_zorla boolean, p_an timestamptz)
returns boolean
language plpgsql security definer set search_path = public as $fn$
declare
  v_link text;
  v_r    record;
  v_n    integer;
begin
  if p_gun is null or p_an is null then
    return false;
  end if;
  if p_an < ((p_gun + time '21:00') at time zone 'Europe/Istanbul') then
    return false;
  end if;

  v_link := '/vardiya?gun=' || to_char(p_gun, 'YYYY-MM-DD');
  -- Sayım tetiği ile cron aynı anda gelirse ikinci bekler, sonra "zaten gitti" görür.
  perform pg_advisory_xact_lock(hashtext('gunluk_rapor:' || v_link));

  if exists (select 1 from public.notifications n
              where n.tur::text = 'GUNLUK_RAPOR' and n.link = v_link) then
    return false;
  end if;
  if not coalesce(p_zorla, false) and not exists (
       select 1 from public.kasa_sayimlari s
        where s.gun = p_gun and s.durum <> 'REDDEDILDI') then
    return false;
  end if;

  select * into v_r from public.gunluk_rapor_metni(p_gun);

  insert into public.notifications (profile_id, tur, baslik, govde, link)
  select p.id, 'GUNLUK_RAPOR'::text::public.bildirim_tur, v_r.baslik, v_r.govde, v_link
    from public.profiles p
   where p.rol = 'YONETICI'
     and p.durum = 'ACTIVE'
     and coalesce(p.notif_prefs ->> 'GUNLUK_RAPOR', 'true') <> 'false';
  get diagnostics v_n = row_count;
  return v_n > 0;
end
$fn$;

-- Elle (SQL editöründen) bir günü göndermek için: sayım beklemeden.
create or replace function public.gunluk_rapor_gonder(p_gun date)
returns boolean
language sql security definer set search_path = public as $fn$
  select public.gunluk_rapor_gonder_an(p_gun, true, now());
$fn$;

-- Cron 21:00 ve 00:00 İstanbul'da çalışır (sahip 12.12: 21:00): 21:00'den sonra bugünü (sayım
-- varsa), gece yarısından sonra dünü (sayılmamış olsa da) gönderir.
create or replace function public.gunluk_rapor_cron_an(p_an timestamptz)
returns boolean
language plpgsql security definer set search_path = public as $fn$
declare
  v_yerel timestamp := p_an at time zone 'Europe/Istanbul';
begin
  if v_yerel::time >= time '21:00' then
    return public.gunluk_rapor_gonder_an(v_yerel::date, false, p_an);
  end if;
  return public.gunluk_rapor_gonder_an(v_yerel::date - 1, true, p_an);
end
$fn$;

-- ------------------------------------------------------------- sayım tetiği --
-- Sayım kaydedilince (Personel ya da Yönetici, kasa_say / vardiya_kapat)
-- rapor hemen gider — gün bitmişse. Rapor yazılamazsa sayım yine kaydedilir.
create or replace function public.kasa_sayimi_gunluk_rapor()
returns trigger
language plpgsql security definer set search_path = public as $fn$
begin
  begin
    perform public.gunluk_rapor_gonder_an(new.gun, false, new.sayim_at);
  exception when others then
    raise warning 'günlük rapor gönderilemedi (%): %', new.gun, sqlerrm;
  end;
  return null;
end
$fn$;

drop trigger if exists kasa_sayimlari_gunluk_rapor on public.kasa_sayimlari;
create trigger kasa_sayimlari_gunluk_rapor
  after insert on public.kasa_sayimlari
  for each row execute function public.kasa_sayimi_gunluk_rapor();

-- -------------------------------------------------------------------- cron --
-- 18:00 ve 21:00 UTC = 21:00 ve 00:00 İstanbul (UTC+3, yaz saati yok).
do $do$
begin
  perform cron.unschedule('otopark-gunluk-rapor');
exception when others then null;
end
$do$;

select cron.schedule('otopark-gunluk-rapor', '0 18,21 * * *',
  $$select public.gunluk_rapor_cron_an(now())$$);

-- --------------------------------------------- bildirim_yonetici_turu ----
-- 123'ün listesi + GUNLUK_RAPOR. Karşılaştırma metin üzerinden: yeni değer
-- bu işlemde enum'a çevrilmez.
create or replace function public.bildirim_yonetici_turu(p_tur public.bildirim_tur)
returns boolean
language sql immutable as $fn$
  select p_tur::text in (
    'YENI_UYELIK','VARDIYA_FARK','TERK_EDILMIS','DOLULUK',
    'BILET_IPTAL','UCRET_DEGISIKLIGI','PUAN_KULLANIM','KAMERA',
    'KAMERA_HAREKET','VARDIYA_ACIK','ONAY_BEKLIYOR','PLAKA_SUPHE',
    'VARDIYA_KAPATMA','BILET_IPTAL_TALEBI','KAMERA_GERI_ACILDI',
    'KAMERA_GUNLUK','YENI_ABONMAN','UCRETSIZ_CIKIS','SURE_ASIMI',
    'PIN_KILIT','CIKIS_DUZELTILDI','OTOPARK_TALEBI','MISAFIR_TALEBI',
    'ANLASMA_TALEBI','UCRET_TALEBI','CIKIS_DUZELT_TALEBI',
    'KASA_SAYIM','GUNLUK_RAPOR'
  );
$fn$;

-- ---------------------------------------------------------------- yetki ---
-- Hepsi iç işlev: cron, tetik ve SQL editörü (sahip) çağırır; kimseye açık değil.
revoke all on function public.tutar_metin(bigint) from public;
revoke all on function public.tutar_metin(bigint) from anon, authenticated, service_role;
revoke all on function public.tl_metin(bigint) from public;
revoke all on function public.tl_metin(bigint) from anon, authenticated, service_role;
revoke all on function public.gunluk_rapor_bicim(jsonb) from public;
revoke all on function public.gunluk_rapor_bicim(jsonb) from anon, authenticated, service_role;
revoke all on function public.gunluk_rapor_verisi(date) from public;
revoke all on function public.gunluk_rapor_verisi(date) from anon, authenticated, service_role;
revoke all on function public.gunluk_rapor_metni(date) from public;
revoke all on function public.gunluk_rapor_metni(date) from anon, authenticated, service_role;
revoke all on function public.gunluk_rapor_gonder_an(date, boolean, timestamptz) from public;
revoke all on function public.gunluk_rapor_gonder_an(date, boolean, timestamptz) from anon, authenticated, service_role;
revoke all on function public.gunluk_rapor_gonder(date) from public;
revoke all on function public.gunluk_rapor_gonder(date) from anon, authenticated, service_role;
revoke all on function public.gunluk_rapor_cron_an(timestamptz) from public;
revoke all on function public.gunluk_rapor_cron_an(timestamptz) from anon, authenticated, service_role;
revoke all on function public.kasa_sayimi_gunluk_rapor() from public;
revoke all on function public.kasa_sayimi_gunluk_rapor() from anon, authenticated, service_role;

-- Yeni enum değeri bu işlemde kullanılamaz: bildirim_yonetici_turu
-- gövdenin metninden sınanır, çağrılarak değil.
do $do$
declare
  v_fn text;
  v_r  text;
begin
  foreach v_fn in array array[
    'public.tutar_metin(bigint)', 'public.tl_metin(bigint)', 'public.gunluk_rapor_bicim(jsonb)',
    'public.gunluk_rapor_verisi(date)', 'public.gunluk_rapor_metni(date)',
    'public.gunluk_rapor_gonder_an(date, boolean, timestamptz)', 'public.gunluk_rapor_gonder(date)',
    'public.gunluk_rapor_cron_an(timestamptz)', 'public.kasa_sayimi_gunluk_rapor()'
  ] loop
    foreach v_r in array array['anon', 'authenticated', 'service_role'] loop
      if has_function_privilege(v_r, v_fn, 'execute') then
        raise exception '128: % rolü % çağırabiliyor', v_r, v_fn;
      end if;
    end loop;
  end loop;

  if position('''GUNLUK_RAPOR''' in pg_get_functiondef(
       'public.bildirim_yonetici_turu(public.bildirim_tur)'::regprocedure)) = 0 then
    raise exception '128: bildirim_yonetici_turu GUNLUK_RAPOR içermiyor';
  end if;

  if public.tl_metin(742950) <> '7.429,50 ₺' or public.tl_metin(123456789) <> '1.234.567,89 ₺'
     or public.tl_metin(-1700) <> '-17 ₺' then
    raise exception '128: tl_metin yanlış (%)', public.tl_metin(123456789);
  end if;
end
$do$;

commit;
