-- ============================================================================
-- 123  Günlük kasa sayımı: Personel sayar, Yönetici onaylar
-- ============================================================================

begin;

-- Sahip 05.12: günde bir kasa sayımı, 21:00'de; Rapor'un para kutusunun
-- altında. Personel de sayar ve düzeltir; ikisi de Sorunlu olaylar ›
-- Onaylar'da Yönetici onayını bekler.
--   · Sayım kendi kaydıdır (kasa_sayimlari): vardiyayı kapatmaz, paraya
--     dokunmaz. O anki kasada olması gerekeni (beklenen) ve sayılanı yazar.
--     Beklenen = açık vardiyanın açılış nakdi + o vardiyanın NAKIT
--     tahsilatları; vardiya_kapat'ın formülü, ikisi ayrışmasın.
--   · Personel 20:30–23:59 (İstanbul) arasında sayar; sayımın günü o anın
--     takvim günüdür (05.12 21:30 → 05.12, yeni biten gün). Günde tek
--     canlı sayım (REDDEDILDI dışında). Ret günü boşaltır: pencere açıksa
--     yeniden sayılır.
--   · Personel beklenen'i ve farkı hiçbir cevapta görmez: tabloları okuyamaz
--     (RLS yalnızca Yönetici), kasa_say yalnızca id, gun, durum döndürür,
--     ona giden bildirimlerde fark yok.
--   · Yönetici'nin "Kasayı say"ı kapanış olarak kalır (vardiya_kapat); 20:30–
--     23:59 arasındaki kapanış o günün sayımını da ONAYLANDI yazar. Bekleyen
--     Personel sayımı reddedilir (Personel'e bildirilir); onaylı bir sayım
--     yenisiyle değişir, eski tutar düzeltme geçmişinde kalır. Başka saatteki
--     kapanış yalnızca kapanıştır.
--   · Düzeltme (kasa_sayim_duzelt) yalnızca sayılan tutarı değiştirir;
--     beklenen ilk sayımın anıdır. Sebep zorunlu. Personel'inki istektir
--     (son 7 gün; bekleyen yenisiyle değişir), Yönetici'ninki hemen.
--   · Saate bağlı her şey iç *_an işlevlerinde (kimseye açık değil); smoke
--     test onları sabit anlarla, açık işlevler now() ile çağırır.
--   · Düşen her bekleyen düzeltme (yenisi geldi, Yönetici düzeltti, kapanış
--     yeniden saydı, sayım reddedildi) 'kasa_sayim_ret' izi bırakır
--     (detay.kaynak = 'DUSTU'): Onaylar › Reddedilen'de görünür.
--   · KASA_SAYIM_KARAR bildiriminin bağlantısı sayılan günün Rapor'udur
--     (/vardiya?gun=YYYY-MM-DD): 21:00'den sonra o gün "Dün"dür.
--
-- Yeni bildirim türleri bu işlemde YALNIZCA tanımlanır; literal'leri yalnızca
-- PL/pgSQL gövdelerinde geçer (050 / 115 deseni).

do $$
begin
  if to_regprocedure('public.bilet_on_tahsil(uuid, integer, integer, public.odeme_yontemi)') is null then
    raise exception '123: 122 koşulmamış — bilet_on_tahsil yok';
  end if;
end $$;

alter type public.bildirim_tur add value if not exists 'KASA_SAYIM';
alter type public.bildirim_tur add value if not exists 'KASA_SAYIM_KARAR';

-- -------------------------------------------------------------- tablolar --
-- durum: 017'nin onay_durum'u (BEKLIYOR / ONAYLANDI / REDDEDILDI).
create table if not exists public.kasa_sayimlari (
  id             uuid primary key default gen_random_uuid(),
  gun            date not null,
  sayilan_kurus  integer not null check (sayilan_kurus >= 0),
  -- Sayım anındaki kasa; düzeltme değiştirmez.
  beklenen_kurus integer not null,
  fark_kurus     integer generated always as (sayilan_kurus - beklenen_kurus) stored,
  vardiya_id     uuid references public.vardiyalar(id) on delete set null,
  sayan_id       uuid references public.profiles(id) on delete set null,
  sayim_at       timestamptz not null default now(),
  notlar         text check (notlar is null or char_length(notlar) <= 200),
  durum          public.onay_durum not null default 'BEKLIYOR',
  karar_by       uuid references public.profiles(id) on delete set null,
  karar_at       timestamptz,
  ret_sebep      text check (ret_sebep is null or char_length(ret_sebep) <= 200)
);

-- Günde tek canlı sayım; reddedilenler geçmiş olarak kalır.
create unique index if not exists kasa_sayimlari_gun_ux
  on public.kasa_sayimlari (gun) where durum <> 'REDDEDILDI';

create table if not exists public.kasa_sayim_duzeltmeleri (
  id           uuid primary key default gen_random_uuid(),
  sayim_id     uuid not null references public.kasa_sayimlari(id) on delete restrict,
  onceki_kurus integer not null,
  yeni_kurus   integer not null check (yeni_kurus >= 0),
  sebep        text not null check (btrim(sebep) <> '' and char_length(sebep) <= 200),
  isteyen_id   uuid references public.profiles(id) on delete set null,
  istek_at     timestamptz not null default now(),
  durum        public.onay_durum not null default 'BEKLIYOR',
  karar_by     uuid references public.profiles(id) on delete set null,
  karar_at     timestamptz,
  ret_sebep    text check (ret_sebep is null or char_length(ret_sebep) <= 200)
);

-- Sayım başına tek bekleyen istek.
create unique index if not exists kasa_sayim_duzeltmeleri_bekleyen_ux
  on public.kasa_sayim_duzeltmeleri (sayim_id) where durum = 'BEKLIYOR';
create index if not exists kasa_sayim_duzeltmeleri_sayim_ix
  on public.kasa_sayim_duzeltmeleri (sayim_id);

-- Yalnızca okunur, yalnızca Yönetici: satırda beklenen ve fark var. Yazma
-- işlemlerin (RPC) işidir. Personel ve rolsüz kullanıcı sıfır satır görür.
revoke all on table public.kasa_sayimlari from public;
revoke all on table public.kasa_sayimlari from anon, authenticated, service_role;
grant select on table public.kasa_sayimlari to authenticated;
alter table public.kasa_sayimlari enable row level security;
drop policy if exists kasa_sayimlari_select on public.kasa_sayimlari;
create policy kasa_sayimlari_select on public.kasa_sayimlari
  for select to authenticated
  using (public.is_yonetici());

revoke all on table public.kasa_sayim_duzeltmeleri from public;
revoke all on table public.kasa_sayim_duzeltmeleri from anon, authenticated, service_role;
grant select on table public.kasa_sayim_duzeltmeleri to authenticated;
alter table public.kasa_sayim_duzeltmeleri enable row level security;
drop policy if exists kasa_sayim_duzeltmeleri_select on public.kasa_sayim_duzeltmeleri;
create policy kasa_sayim_duzeltmeleri_select on public.kasa_sayim_duzeltmeleri
  for select to authenticated
  using (public.is_yonetici());

-- --------------------------------------------- bildirim_yonetici_turu ----
-- 114'ün listesi + KASA_SAYIM. KASA_SAYIM_KARAR bilerek YOK (sayana gider).
-- Karşılaştırma metin üzerinden: yeni değer bu işlemde enum'a çevrilmez.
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
    'KASA_SAYIM'
  );
$fn$;

-- ------------------------------------------------------- iç işlevler -----

-- Sayım penceresi: 20:30–23:59 İstanbul. İçindeyse o anın takvim günü,
-- değilse null.
create or replace function public.kasa_sayimi_gunu(p_an timestamptz)
returns date
language sql stable security definer set search_path = public as $fn$
  select case when (p_an at time zone 'Europe/Istanbul')::time >= time '20:30'
              then (p_an at time zone 'Europe/Istanbul')::date end;
$fn$;

-- Kasada şu an olması gereken: açık vardiyanın açılış nakdi + NAKIT
-- tahsilatları. vardiya_kapat'taki formülün aynısı. Açık vardiya yoksa null.
create or replace function public.kasa_beklenen()
returns integer
language sql stable security definer set search_path = public as $fn$
  select v.acilis_nakit_kurus
         + coalesce((select sum(t.tutar_kurus)
                       from public.tahsilatlar t
                      where t.vardiya_id = v.id and t.yontem = 'NAKIT'), 0)::integer
    from public.vardiyalar v
   where v.kapanis_at is null
   limit 1;
$fn$;

-- Personel'in sayımı (kasa_say'ın gövdesi; p_an = sayım anı).
create or replace function public.kasa_say_an(
  p_an timestamptz, p_sayilan_kurus integer, p_not text
) returns uuid
language plpgsql security definer set search_path = public as $fn$
declare
  v_gun      date := public.kasa_sayimi_gunu(p_an);
  v_not      text := nullif(btrim(coalesce(p_not, '')), '');
  v_vardiya  uuid;
  v_beklenen integer;
  v_id       uuid;
  v_ad       text;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  -- Yönetici günü kapanışla sayar (vardiya_kapat); bu yol Personel'in.
  if public.is_yonetici() then
    raise exception 'Yönetici günün sayımını Kasayı say (vardiya kapanışı) ile yapar.';
  end if;
  if p_sayilan_kurus is null or p_sayilan_kurus < 0 then
    raise exception 'Sayılan nakit negatif olamaz.';
  end if;
  if char_length(v_not) > 200 then
    raise exception 'Not en çok 200 karakter olabilir.';
  end if;
  if v_gun is null then
    raise exception 'Kasa sayımı 20:30 ile 23:59 arasında yapılır.';
  end if;

  -- Aynı günün sayımları (Personel ya da kapanış) sırayla yazılır.
  perform pg_advisory_xact_lock(hashtext('kasa_sayimi:' || v_gun::text));

  if exists (select 1 from public.kasa_sayimlari s
              where s.gun = v_gun and s.durum <> 'REDDEDILDI') then
    raise exception 'Bu günün kasa sayımı zaten yapıldı.';
  end if;

  select v.id into v_vardiya from public.vardiyalar v where v.kapanis_at is null limit 1;
  if v_vardiya is null then
    raise exception 'Açık kasa vardiyası yok.';
  end if;
  v_beklenen := public.kasa_beklenen();

  insert into public.kasa_sayimlari as s
    (gun, sayilan_kurus, beklenen_kurus, vardiya_id, sayan_id, sayim_at, notlar, durum)
  values (v_gun, p_sayilan_kurus, v_beklenen, v_vardiya, auth.uid(), p_an, v_not, 'BEKLIYOR')
  returning s.id into v_id;

  perform public.audit('kasa_sayim_talebi', 'kasa_sayimlari', v_id,
    jsonb_build_object('tur', 'SAYIM', 'gun', v_gun, 'talep_eden', auth.uid(),
                       'sayilan', p_sayilan_kurus, 'onceki', null::integer, 'yeni', null::integer,
                       'beklenen', v_beklenen, 'fark', p_sayilan_kurus - v_beklenen,
                       'sebep', v_not, 'ret_sebep', null::text));

  select coalesce(nullif(btrim(p.ad_soyad), ''), 'Personel') into v_ad
    from public.profiles p where p.id = auth.uid();
  -- Fark yalnızca Yönetici'ye giden bu bildirimde.
  perform public.notify_yonetici('KASA_SAYIM', 'Kasa sayımı onay bekliyor',
    coalesce(v_ad, 'Personel') || ' — ' || to_char(v_gun, 'DD.MM.YYYY')
      || ' · sayılan ' || (p_sayilan_kurus / 100.0)::numeric(12,2)
      || ' ₺ · fark ' || ((p_sayilan_kurus - v_beklenen) / 100.0)::numeric(12,2) || ' ₺',
    '/sorunlu');

  return v_id;
end
$fn$;

-- Yönetici'nin kapanışı günün sayımını yazar (yalnızca vardiya_kapat'ın
-- Yönetici dalı çağırır). Pencere dışında null döner, hiçbir şey yazmaz.
--   · Gün boşsa: yeni satır, hemen ONAYLANDI.
--   · Personel'in bekleyen sayımı varsa: REDDEDILDI (sebebiyle, Personel'e
--     bildirilir), bekleyen düzeltmesi düşer; sonra yeni satır.
--   · Onaylı sayım varsa: aynı satır yeni kapanışın sayımı olur. İkinci
--     kapanış başka bir kasayı sayar (ilk kapanıştan sonra açılan vardiya),
--     bu yüzden beklenen ve vardiya da yenisidir (benim kararım; kullanıcının
--     yanlış tutarı düzeltmesi değil). Eski tutar ONAYLANDI düzeltme olarak
--     geçmişte kalır; bekleyen düzeltme düşer, isteyene bildirilir. Sayılan
--     ve beklenen aynıysa sayım değişmez: düzeltme satırı ve iz yazılmaz.
create or replace function public.kasa_gun_sayimi_yaz(
  p_an timestamptz, p_sayilan_kurus integer, p_beklenen_kurus integer, p_vardiya_id uuid
) returns uuid
language plpgsql security definer set search_path = public as $fn$
declare
  v_gun   date := public.kasa_sayimi_gunu(p_an);
  v_s     public.kasa_sayimlari;
  v_id    uuid;
  v_duz   uuid;
  v_r     record;
  v_ret   text := 'Yönetici kasayı vardiya kapanışında saydı.';
  v_sebep text := 'Vardiya kapanışında yeniden sayıldı.';
begin
  if v_gun is null then
    return null;
  end if;

  perform pg_advisory_xact_lock(hashtext('kasa_sayimi:' || v_gun::text));

  select * into v_s from public.kasa_sayimlari s
   where s.gun = v_gun and s.durum <> 'REDDEDILDI'
   for update;

  if found and v_s.durum = 'ONAYLANDI' then
    for v_r in
      update public.kasa_sayim_duzeltmeleri d
         set durum = 'REDDEDILDI', karar_by = auth.uid(), karar_at = now(), ret_sebep = v_sebep
       where d.sayim_id = v_s.id and d.durum = 'BEKLIYOR'
      returning d.id, d.isteyen_id, d.onceki_kurus, d.yeni_kurus, d.sebep
    loop
      perform public.audit('kasa_sayim_ret', 'kasa_sayim_duzeltmeleri', v_r.id,
        jsonb_build_object('tur', 'DUZELTME', 'gun', v_s.gun, 'talep_eden', v_r.isteyen_id,
                           'sayilan', v_s.sayilan_kurus, 'onceki', v_r.onceki_kurus,
                           'yeni', v_r.yeni_kurus, 'beklenen', v_s.beklenen_kurus,
                           'fark', v_r.yeni_kurus - v_s.beklenen_kurus,
                           'sebep', v_r.sebep, 'ret_sebep', v_sebep, 'kaynak', 'DUSTU'));
      if v_r.isteyen_id is not null and v_r.isteyen_id is distinct from auth.uid() then
        perform public.notify_kisi(v_r.isteyen_id, 'KASA_SAYIM_KARAR',
          'Kasa sayımı düzeltmesi düştü',
          to_char(v_s.gun, 'DD.MM.YYYY') || ' — ' || v_sebep,
          '/vardiya?gun=' || to_char(v_s.gun, 'YYYY-MM-DD'));
      end if;
    end loop;

    -- Aynı tutar ve aynı beklenen: sayım değişmedi, geçmişe ve denetime
    -- boş bir düzeltme yazılmaz; satır ilk kapanışın anı olarak kalır.
    if p_sayilan_kurus = v_s.sayilan_kurus
       and p_beklenen_kurus is not distinct from v_s.beklenen_kurus then
      return v_s.id;
    end if;

    insert into public.kasa_sayim_duzeltmeleri as d
      (sayim_id, onceki_kurus, yeni_kurus, sebep, isteyen_id, durum, karar_by, karar_at)
    values (v_s.id, v_s.sayilan_kurus, p_sayilan_kurus, v_sebep, auth.uid(),
            'ONAYLANDI', auth.uid(), now())
    returning d.id into v_duz;

    update public.kasa_sayimlari s
       set sayilan_kurus  = p_sayilan_kurus,
           beklenen_kurus = p_beklenen_kurus,
           vardiya_id     = p_vardiya_id,
           sayan_id       = auth.uid(),
           sayim_at       = p_an,
           notlar         = null,
           karar_by       = auth.uid(),
           karar_at       = now()
     where s.id = v_s.id;

    perform public.audit('kasa_sayim_onay', 'kasa_sayim_duzeltmeleri', v_duz,
      jsonb_build_object('tur', 'DUZELTME', 'gun', v_s.gun, 'talep_eden', auth.uid(),
                         'sayilan', p_sayilan_kurus, 'onceki', v_s.sayilan_kurus,
                         'yeni', p_sayilan_kurus, 'beklenen', p_beklenen_kurus,
                         'fark', p_sayilan_kurus - p_beklenen_kurus,
                         'sebep', v_sebep, 'ret_sebep', null::text,
                         'onceki_beklenen', v_s.beklenen_kurus, 'kaynak', 'VARDIYA_KAPAT'));
    return v_s.id;
  end if;

  if found then
    -- Personel'in bekleyen sayımı: yerini kapanışın sayımına bırakır.
    update public.kasa_sayimlari s
       set durum = 'REDDEDILDI', karar_by = auth.uid(), karar_at = now(), ret_sebep = v_ret
     where s.id = v_s.id;
    for v_r in
      update public.kasa_sayim_duzeltmeleri d
         set durum = 'REDDEDILDI', karar_by = auth.uid(), karar_at = now(),
             ret_sebep = 'Sayım reddedildi.'
       where d.sayim_id = v_s.id and d.durum = 'BEKLIYOR'
      returning d.id, d.isteyen_id, d.onceki_kurus, d.yeni_kurus, d.sebep
    loop
      perform public.audit('kasa_sayim_ret', 'kasa_sayim_duzeltmeleri', v_r.id,
        jsonb_build_object('tur', 'DUZELTME', 'gun', v_s.gun, 'talep_eden', v_r.isteyen_id,
                           'sayilan', v_s.sayilan_kurus, 'onceki', v_r.onceki_kurus,
                           'yeni', v_r.yeni_kurus, 'beklenen', v_s.beklenen_kurus,
                           'fark', v_r.yeni_kurus - v_s.beklenen_kurus,
                           'sebep', v_r.sebep, 'ret_sebep', 'Sayım reddedildi.', 'kaynak', 'DUSTU'));
    end loop;
    perform public.audit('kasa_sayim_ret', 'kasa_sayimlari', v_s.id,
      jsonb_build_object('tur', 'SAYIM', 'gun', v_s.gun, 'talep_eden', v_s.sayan_id,
                         'sayilan', v_s.sayilan_kurus, 'onceki', null::integer, 'yeni', null::integer,
                         'beklenen', v_s.beklenen_kurus, 'fark', v_s.fark_kurus,
                         'sebep', v_s.notlar, 'ret_sebep', v_ret));
    if v_s.sayan_id is not null and v_s.sayan_id is distinct from auth.uid() then
      perform public.notify_kisi(v_s.sayan_id, 'KASA_SAYIM_KARAR', 'Kasa sayımı reddedildi',
        to_char(v_s.gun, 'DD.MM.YYYY') || ' — ' || v_ret,
        '/vardiya?gun=' || to_char(v_s.gun, 'YYYY-MM-DD'));
    end if;
  end if;

  insert into public.kasa_sayimlari as s
    (gun, sayilan_kurus, beklenen_kurus, vardiya_id, sayan_id, sayim_at, durum, karar_by, karar_at)
  values (v_gun, p_sayilan_kurus, p_beklenen_kurus, p_vardiya_id, auth.uid(), p_an,
          'ONAYLANDI', auth.uid(), now())
  returning s.id into v_id;

  -- 'kaynak': Onaylar › Onaylanan listesi kapanışın kendi sayımını
  -- Personel isteklerinden ayırabilsin.
  perform public.audit('kasa_sayim_onay', 'kasa_sayimlari', v_id,
    jsonb_build_object('tur', 'SAYIM', 'gun', v_gun, 'talep_eden', auth.uid(),
                       'sayilan', p_sayilan_kurus, 'onceki', null::integer, 'yeni', null::integer,
                       'beklenen', p_beklenen_kurus, 'fark', p_sayilan_kurus - p_beklenen_kurus,
                       'sebep', null::text, 'ret_sebep', null::text, 'kaynak', 'VARDIYA_KAPAT'));
  return v_id;
end
$fn$;

-- ----------------------------------------------------------- kasa_say -----
-- Personel'in "Sayımı kaydet"i. Cevapta beklenen ve fark YOK.
create or replace function public.kasa_say(p_sayilan_kurus integer, p_not text default null)
returns table (id uuid, gun date, durum text)
language plpgsql security definer set search_path = public as $fn$
#variable_conflict use_column
declare
  v_id uuid;
begin
  v_id := public.kasa_say_an(now(), p_sayilan_kurus, p_not);
  return query
    select s.id, s.gun, s.durum::text from public.kasa_sayimlari s where s.id = v_id;
end
$fn$;

-- -------------------------------------------------- kasa_sayim_duzelt -----
-- Yalnızca sayılan tutar değişir; beklenen ilk sayımın anıdır. Personel:
-- istek (son 7 gün: bugünün 21:00 günü D, D−6 … D), bekleyen isteğin yerini
-- alır. Yönetici: hemen; bekleyen istek düşer, isteyene bildirilir.
create or replace function public.kasa_sayim_duzelt(
  p_sayim_id uuid, p_yeni_kurus integer, p_sebep text
) returns table (id uuid, durum text)
language plpgsql security definer set search_path = public as $fn$
#variable_conflict use_column
declare
  v_s        public.kasa_sayimlari;
  v_sebep    text := nullif(btrim(coalesce(p_sebep, '')), '');
  v_yonetici boolean := public.is_yonetici();
  -- Rapor'un bugünü: 21:00'den sonra yarının tarihi.
  v_bugun    date := ((now() at time zone 'Europe/Istanbul') + interval '3 hours')::date;
  v_id       uuid;
  v_r        record;
  v_ad       text;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_yeni_kurus is null or p_yeni_kurus < 0 then
    raise exception 'Doğru tutar negatif olamaz.';
  end if;
  if v_sebep is null then
    raise exception 'Sebep zorunludur.';
  end if;
  if char_length(v_sebep) > 200 then
    raise exception 'Sebep en çok 200 karakter olabilir.';
  end if;

  select * into v_s from public.kasa_sayimlari s where s.id = p_sayim_id for update;
  if not found then
    raise exception 'Kasa sayımı bulunamadı.';
  end if;
  if v_s.durum = 'REDDEDILDI' then
    raise exception 'Reddedilmiş sayım düzeltilemez.';
  end if;
  if not v_yonetici and v_s.gun < v_bugun - 6 then
    raise exception 'Personel son 7 günün sayımını düzeltebilir.';
  end if;
  if p_yeni_kurus = v_s.sayilan_kurus then
    raise exception 'Doğru tutar kayıtlı tutarla aynı.';
  end if;

  -- Bekleyen istek: Personel'in yenisi onun yerini alır, Yönetici'nin
  -- düzeltmesi onu düşürür.
  for v_r in
    update public.kasa_sayim_duzeltmeleri d
       set durum = 'REDDEDILDI', karar_by = auth.uid(), karar_at = now(),
           ret_sebep = case when v_yonetici then 'Yönetici sayımı düzeltti.'
                            else 'Yeni düzeltme isteği geldi.' end
     where d.sayim_id = v_s.id and d.durum = 'BEKLIYOR'
    returning d.id, d.isteyen_id, d.onceki_kurus, d.yeni_kurus, d.sebep, d.ret_sebep
  loop
    perform public.audit('kasa_sayim_ret', 'kasa_sayim_duzeltmeleri', v_r.id,
      jsonb_build_object('tur', 'DUZELTME', 'gun', v_s.gun, 'talep_eden', v_r.isteyen_id,
                         'sayilan', v_s.sayilan_kurus, 'onceki', v_r.onceki_kurus,
                         'yeni', v_r.yeni_kurus, 'beklenen', v_s.beklenen_kurus,
                         'fark', v_r.yeni_kurus - v_s.beklenen_kurus,
                         'sebep', v_r.sebep, 'ret_sebep', v_r.ret_sebep, 'kaynak', 'DUSTU'));
    if v_r.isteyen_id is not null and v_r.isteyen_id is distinct from auth.uid() then
      perform public.notify_kisi(v_r.isteyen_id, 'KASA_SAYIM_KARAR',
        'Kasa sayımı düzeltmesi düştü',
        to_char(v_s.gun, 'DD.MM.YYYY') || ' — ' || v_r.ret_sebep,
        '/vardiya?gun=' || to_char(v_s.gun, 'YYYY-MM-DD'));
    end if;
  end loop;

  if v_yonetici then
    insert into public.kasa_sayim_duzeltmeleri as d
      (sayim_id, onceki_kurus, yeni_kurus, sebep, isteyen_id, durum, karar_by, karar_at)
    values (v_s.id, v_s.sayilan_kurus, p_yeni_kurus, v_sebep, auth.uid(),
            'ONAYLANDI', auth.uid(), now())
    returning d.id into v_id;

    update public.kasa_sayimlari s set sayilan_kurus = p_yeni_kurus where s.id = v_s.id;

    perform public.audit('kasa_sayim_onay', 'kasa_sayim_duzeltmeleri', v_id,
      jsonb_build_object('tur', 'DUZELTME', 'gun', v_s.gun, 'talep_eden', auth.uid(),
                         'sayilan', p_yeni_kurus, 'onceki', v_s.sayilan_kurus,
                         'yeni', p_yeni_kurus, 'beklenen', v_s.beklenen_kurus,
                         'fark', p_yeni_kurus - v_s.beklenen_kurus,
                         'sebep', v_sebep, 'ret_sebep', null::text));
    return query select v_id, 'ONAYLANDI'::text;
    return;
  end if;

  insert into public.kasa_sayim_duzeltmeleri as d
    (sayim_id, onceki_kurus, yeni_kurus, sebep, isteyen_id)
  values (v_s.id, v_s.sayilan_kurus, p_yeni_kurus, v_sebep, auth.uid())
  returning d.id into v_id;

  perform public.audit('kasa_sayim_talebi', 'kasa_sayim_duzeltmeleri', v_id,
    jsonb_build_object('tur', 'DUZELTME', 'gun', v_s.gun, 'talep_eden', auth.uid(),
                       'sayilan', v_s.sayilan_kurus, 'onceki', v_s.sayilan_kurus,
                       'yeni', p_yeni_kurus, 'beklenen', v_s.beklenen_kurus,
                       'fark', p_yeni_kurus - v_s.beklenen_kurus,
                       'sebep', v_sebep, 'ret_sebep', null::text));

  select coalesce(nullif(btrim(p.ad_soyad), ''), 'Personel') into v_ad
    from public.profiles p where p.id = auth.uid();
  perform public.notify_yonetici('KASA_SAYIM', 'Kasa sayımı düzeltmesi onay bekliyor',
    coalesce(v_ad, 'Personel') || ' — ' || to_char(v_s.gun, 'DD.MM.YYYY') || ' · '
      || (v_s.sayilan_kurus / 100.0)::numeric(12,2) || ' ₺ → '
      || (p_yeni_kurus / 100.0)::numeric(12,2) || ' ₺ · ' || v_sebep,
    '/sorunlu');

  return query select v_id, 'BEKLIYOR'::text;
end
$fn$;

-- -------------------------------------------------- sayımın kararı -------
create or replace function public.kasa_sayim_onayla(p_id uuid)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_s public.kasa_sayimlari;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici kasa sayımına karar verebilir.';
  end if;
  select * into v_s from public.kasa_sayimlari s where s.id = p_id for update;
  if not found then
    raise exception 'Kasa sayımı bulunamadı.';
  end if;
  if v_s.durum <> 'BEKLIYOR' then
    raise exception 'Bu sayım onay bekleyen bir sayım değil.';
  end if;

  update public.kasa_sayimlari s
     set durum = 'ONAYLANDI', karar_by = auth.uid(), karar_at = now()
   where s.id = p_id;

  perform public.audit('kasa_sayim_onay', 'kasa_sayimlari', p_id,
    jsonb_build_object('tur', 'SAYIM', 'gun', v_s.gun, 'talep_eden', v_s.sayan_id,
                       'sayilan', v_s.sayilan_kurus, 'onceki', null::integer, 'yeni', null::integer,
                       'beklenen', v_s.beklenen_kurus, 'fark', v_s.fark_kurus,
                       'sebep', v_s.notlar, 'ret_sebep', null::text));

  -- Personel'e giden bildirimde fark yok.
  if v_s.sayan_id is not null and v_s.sayan_id is distinct from auth.uid() then
    perform public.notify_kisi(v_s.sayan_id, 'KASA_SAYIM_KARAR', 'Kasa sayımı onaylandı',
      to_char(v_s.gun, 'DD.MM.YYYY') || ' — '
        || (v_s.sayilan_kurus / 100.0)::numeric(12,2) || ' ₺ onaylandı.',
      '/vardiya?gun=' || to_char(v_s.gun, 'YYYY-MM-DD'));
  end if;
end
$fn$;

-- Ret günü boşaltır: o günün 20:30–23:59 penceresi açıksa yeniden sayılır.
-- Sayımın bekleyen düzeltmesi de düşer.
create or replace function public.kasa_sayim_reddet(p_id uuid, p_sebep text default null)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_s     public.kasa_sayimlari;
  v_sebep text := nullif(btrim(coalesce(p_sebep, '')), '');
  v_r     record;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici kasa sayımına karar verebilir.';
  end if;
  if char_length(v_sebep) > 200 then
    raise exception 'Sebep en çok 200 karakter olabilir.';
  end if;
  select * into v_s from public.kasa_sayimlari s where s.id = p_id for update;
  if not found then
    raise exception 'Kasa sayımı bulunamadı.';
  end if;
  if v_s.durum <> 'BEKLIYOR' then
    raise exception 'Bu sayım onay bekleyen bir sayım değil.';
  end if;

  update public.kasa_sayimlari s
     set durum = 'REDDEDILDI', karar_by = auth.uid(), karar_at = now(), ret_sebep = v_sebep
   where s.id = p_id;
  for v_r in
    update public.kasa_sayim_duzeltmeleri d
       set durum = 'REDDEDILDI', karar_by = auth.uid(), karar_at = now(),
           ret_sebep = 'Sayım reddedildi.'
     where d.sayim_id = p_id and d.durum = 'BEKLIYOR'
    returning d.id, d.isteyen_id, d.onceki_kurus, d.yeni_kurus, d.sebep
  loop
    perform public.audit('kasa_sayim_ret', 'kasa_sayim_duzeltmeleri', v_r.id,
      jsonb_build_object('tur', 'DUZELTME', 'gun', v_s.gun, 'talep_eden', v_r.isteyen_id,
                         'sayilan', v_s.sayilan_kurus, 'onceki', v_r.onceki_kurus,
                         'yeni', v_r.yeni_kurus, 'beklenen', v_s.beklenen_kurus,
                         'fark', v_r.yeni_kurus - v_s.beklenen_kurus,
                         'sebep', v_r.sebep, 'ret_sebep', 'Sayım reddedildi.', 'kaynak', 'DUSTU'));
  end loop;

  perform public.audit('kasa_sayim_ret', 'kasa_sayimlari', p_id,
    jsonb_build_object('tur', 'SAYIM', 'gun', v_s.gun, 'talep_eden', v_s.sayan_id,
                       'sayilan', v_s.sayilan_kurus, 'onceki', null::integer, 'yeni', null::integer,
                       'beklenen', v_s.beklenen_kurus, 'fark', v_s.fark_kurus,
                       'sebep', v_s.notlar, 'ret_sebep', v_sebep));

  if v_s.sayan_id is not null and v_s.sayan_id is distinct from auth.uid() then
    perform public.notify_kisi(v_s.sayan_id, 'KASA_SAYIM_KARAR', 'Kasa sayımı reddedildi',
      to_char(v_s.gun, 'DD.MM.YYYY') || ' — ' || coalesce(v_sebep, 'sayım reddedildi.'),
      '/vardiya?gun=' || to_char(v_s.gun, 'YYYY-MM-DD'));
  end if;
end
$fn$;

-- ---------------------------------------------- düzeltmenin kararı -------
-- Kilit sırası kasa_sayim_duzelt ile aynı: önce sayım, sonra düzeltme.
create or replace function public.kasa_duzeltme_onayla(p_id uuid)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_sayim uuid;
  v_s     public.kasa_sayimlari;
  v_d     public.kasa_sayim_duzeltmeleri;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici düzeltmeye karar verebilir.';
  end if;
  select d.sayim_id into v_sayim from public.kasa_sayim_duzeltmeleri d where d.id = p_id;
  if v_sayim is null then
    raise exception 'Düzeltme isteği bulunamadı.';
  end if;
  select * into v_s from public.kasa_sayimlari s where s.id = v_sayim for update;
  select * into v_d from public.kasa_sayim_duzeltmeleri d where d.id = p_id for update;
  if v_d.durum <> 'BEKLIYOR' then
    raise exception 'Bu düzeltme onay bekleyen bir istek değil.';
  end if;
  if v_s.durum = 'REDDEDILDI' then
    raise exception 'Sayım reddedilmiş; düzeltme uygulanamaz.';
  end if;
  if v_s.sayilan_kurus <> v_d.onceki_kurus then
    raise exception 'Sayım bu istekten sonra değişti.';
  end if;

  -- Yalnızca sayılan; beklenen ilk sayımın anı olarak kalır.
  update public.kasa_sayimlari s set sayilan_kurus = v_d.yeni_kurus where s.id = v_s.id;
  update public.kasa_sayim_duzeltmeleri d
     set durum = 'ONAYLANDI', karar_by = auth.uid(), karar_at = now()
   where d.id = p_id;

  perform public.audit('kasa_sayim_onay', 'kasa_sayim_duzeltmeleri', p_id,
    jsonb_build_object('tur', 'DUZELTME', 'gun', v_s.gun, 'talep_eden', v_d.isteyen_id,
                       'sayilan', v_d.yeni_kurus, 'onceki', v_d.onceki_kurus,
                       'yeni', v_d.yeni_kurus, 'beklenen', v_s.beklenen_kurus,
                       'fark', v_d.yeni_kurus - v_s.beklenen_kurus,
                       'sebep', v_d.sebep, 'ret_sebep', null::text));

  if v_d.isteyen_id is not null and v_d.isteyen_id is distinct from auth.uid() then
    perform public.notify_kisi(v_d.isteyen_id, 'KASA_SAYIM_KARAR',
      'Kasa sayımı düzeltmesi onaylandı',
      to_char(v_s.gun, 'DD.MM.YYYY') || ' — '
        || (v_d.yeni_kurus / 100.0)::numeric(12,2) || ' ₺ onaylandı.',
      '/vardiya?gun=' || to_char(v_s.gun, 'YYYY-MM-DD'));
  end if;
end
$fn$;

create or replace function public.kasa_duzeltme_reddet(p_id uuid, p_sebep text default null)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_sayim uuid;
  v_s     public.kasa_sayimlari;
  v_d     public.kasa_sayim_duzeltmeleri;
  v_sebep text := nullif(btrim(coalesce(p_sebep, '')), '');
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici düzeltmeye karar verebilir.';
  end if;
  if char_length(v_sebep) > 200 then
    raise exception 'Sebep en çok 200 karakter olabilir.';
  end if;
  select d.sayim_id into v_sayim from public.kasa_sayim_duzeltmeleri d where d.id = p_id;
  if v_sayim is null then
    raise exception 'Düzeltme isteği bulunamadı.';
  end if;
  select * into v_s from public.kasa_sayimlari s where s.id = v_sayim for update;
  select * into v_d from public.kasa_sayim_duzeltmeleri d where d.id = p_id for update;
  if v_d.durum <> 'BEKLIYOR' then
    raise exception 'Bu düzeltme onay bekleyen bir istek değil.';
  end if;

  update public.kasa_sayim_duzeltmeleri d
     set durum = 'REDDEDILDI', karar_by = auth.uid(), karar_at = now(), ret_sebep = v_sebep
   where d.id = p_id;

  perform public.audit('kasa_sayim_ret', 'kasa_sayim_duzeltmeleri', p_id,
    jsonb_build_object('tur', 'DUZELTME', 'gun', v_s.gun, 'talep_eden', v_d.isteyen_id,
                       'sayilan', v_s.sayilan_kurus, 'onceki', v_d.onceki_kurus,
                       'yeni', v_d.yeni_kurus, 'beklenen', v_s.beklenen_kurus,
                       'fark', v_d.yeni_kurus - v_s.beklenen_kurus,
                       'sebep', v_d.sebep, 'ret_sebep', v_sebep));

  if v_d.isteyen_id is not null and v_d.isteyen_id is distinct from auth.uid() then
    perform public.notify_kisi(v_d.isteyen_id, 'KASA_SAYIM_KARAR',
      'Kasa sayımı düzeltmesi reddedildi',
      to_char(v_s.gun, 'DD.MM.YYYY') || ' — ' || coalesce(v_sebep, 'düzeltme reddedildi.'),
      '/vardiya?gun=' || to_char(v_s.gun, 'YYYY-MM-DD'));
  end if;
end
$fn$;

-- ---------------------------------------------- kasa_sayim_talepleri -----
-- Onaylar › Kasa sayımı: bekleyen sayımlar ve düzeltmeler, en yenisi önce.
-- Düzeltmede fark_kurus yeni tutarın farkıdır (onaylanırsa olacak fark).
create or replace function public.kasa_sayim_talepleri()
returns jsonb
language plpgsql stable security definer set search_path = public as $fn$
begin
  if not public.is_yonetici() then
    raise exception 'Yetkiniz yok.';
  end if;
  return (
    select coalesce(jsonb_agg(x.j order by x.istek_at desc), '[]'::jsonb)
      from (
        select s.sayim_at as istek_at,
               jsonb_build_object(
                 'tur', 'SAYIM', 'id', s.id, 'sayim_id', s.id, 'gun', s.gun,
                 'sayilan_kurus', s.sayilan_kurus, 'onceki_kurus', null::integer,
                 'yeni_kurus', null::integer, 'beklenen_kurus', s.beklenen_kurus,
                 'fark_kurus', s.fark_kurus, 'isteyen_id', s.sayan_id,
                 'istek_at', s.sayim_at, 'notlar', s.notlar, 'sebep', null::text) as j
          from public.kasa_sayimlari s
         where s.durum = 'BEKLIYOR'
        union all
        select d.istek_at,
               jsonb_build_object(
                 'tur', 'DUZELTME', 'id', d.id, 'sayim_id', d.sayim_id, 'gun', s.gun,
                 'sayilan_kurus', s.sayilan_kurus, 'onceki_kurus', d.onceki_kurus,
                 'yeni_kurus', d.yeni_kurus, 'beklenen_kurus', s.beklenen_kurus,
                 'fark_kurus', d.yeni_kurus - s.beklenen_kurus, 'isteyen_id', d.isteyen_id,
                 'istek_at', d.istek_at, 'notlar', s.notlar, 'sebep', d.sebep)
          from public.kasa_sayim_duzeltmeleri d
          join public.kasa_sayimlari s on s.id = d.sayim_id
         where d.durum = 'BEKLIYOR'
      ) x
  );
end
$fn$;

-- ------------------------------------------------------------ kapatma -----
-- Gövde 085'ten BİREBİR; tek ek "123" yorumlu satır: Yönetici'nin
-- kapanışı 20:30–23:59 arasındaysa günün kasa sayımını da yazar. İmza ve
-- dönüş aynı: create or replace yetkileri korur (yine de aşağıda yeniden).
create or replace function public.vardiya_kapat(
  p_sayilan_nakit_kurus integer, p_notlar text default null,
  p_birakilan_kurus integer default null
) returns table (kapandi boolean, beklenen_kurus integer, sayilan_kurus integer,
                 fark_kurus integer)
language plpgsql security definer set search_path = public as $fn$
declare
  v_v        public.vardiyalar;
  v_nakit    integer;
  v_beklenen integer;
  v_fark     integer;
  v_ad       text;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_sayilan_nakit_kurus is null or p_sayilan_nakit_kurus < 0 then
    raise exception 'Sayılan nakit negatif olamaz.';
  end if;
  if p_birakilan_kurus is not null and p_birakilan_kurus < 0 then
    raise exception 'Kesede bırakılan tutar negatif olamaz.';
  end if;

  select * into v_v from public.vardiyalar
   where kapanis_at is null for update;
  if not found then
    raise exception 'Açık kasa vardiyası yok.';
  end if;

  select coalesce(sum(t.tutar_kurus), 0)::integer into v_nakit
    from public.tahsilatlar t
   where t.vardiya_id = v_v.id and t.yontem = 'NAKIT';

  v_beklenen := v_v.acilis_nakit_kurus + v_nakit;
  v_fark     := p_sayilan_nakit_kurus - v_beklenen;

  v_ad := coalesce((select p.ad_soyad from public.profiles p where p.id = auth.uid()),
                   'Personel');

  -- Personel kapatmaz, İSTER. Çekmece Yönetici onaylayana kadar açık kalır;
  -- aynı personel sayımını düzeltip yeniden gönderebilir (satırın üstüne
  -- yazılır, ikinci bir istek doğmaz).
  if not public.is_yonetici() then
    update public.vardiyalar
       set kapatma_talebi_at    = now(),
           kapatma_talebi_by    = auth.uid(),
           talep_sayilan_kurus  = p_sayilan_nakit_kurus,
           talep_beklenen_kurus = v_beklenen,
           talep_notlar         = nullif(btrim(p_notlar), '')
     where id = v_v.id;

    perform public.audit('vardiya_kapatma_talebi', 'vardiyalar', v_v.id,
      jsonb_build_object('beklenen', v_beklenen, 'sayilan', p_sayilan_nakit_kurus,
                         'fark', v_fark));
    -- Farkı bildirimin İÇİNE yazmak şart. Kapanış artık onayda olduğu için
    -- oradaki VARDIYA_FARK satırı `notify_yonetici`nin "çağıranı hariç tut"
    -- kuralına takılır — onaylayan Yöneticinin kendisidir — ve tek Yöneticili
    -- bir kasada fark hiçbir bildirimde görünmezdi. Farkı gören ilk mesaj bu.
    perform public.notify_yonetici('VARDIYA_KAPATMA', 'Vardiya kapatma isteği',
      v_ad || ' — sayılan ' || (p_sayilan_nakit_kurus / 100.0)::numeric(12,2)
        || ' TL, fark ' || (v_fark / 100.0)::numeric(12,2) || ' TL',
      '/finans/onay');

    -- `return query` akışı DURDURMAZ; bu `return` olmasa Yönetici dalı da
    -- çalışır ve vardiya sessizce kapanırdı.
    return query select false, v_beklenen, p_sayilan_nakit_kurus, v_fark;
    return;
  end if;

  -- Yönetici kendi sayımıyla doğrudan kapatır. Bekleyen bir istek varsa
  -- birlikte temizlenir: kapanmış satırda kalan istek hiçbir listede
  -- görünmez ve isteği yapan personel isteğinin ne olduğunu asla öğrenemezdi.
  update public.vardiyalar
     set kapanis_at           = now(),
         sayilan_nakit_kurus  = p_sayilan_nakit_kurus,
         beklenen_nakit_kurus = v_beklenen,
         fark_kurus           = v_fark,
         kapanis_kaynak       = 'ELLE',
         kapatan_id           = auth.uid(),
         notlar               = nullif(btrim(p_notlar), ''),
         kapatma_talebi_at    = null,
         kapatma_talebi_by    = null,
         talep_sayilan_kurus  = null,
         talep_beklenen_kurus = null,
         talep_notlar         = null
   where id = v_v.id;

  if v_v.kapatma_talebi_by is not null and v_v.kapatma_talebi_by <> auth.uid() then
    perform public.notify_kisi(v_v.kapatma_talebi_by, 'VARDIYA_KARAR',
      'Vardiya kapatıldı',
      'Vardiya Yönetici tarafından kendi sayımıyla kapatıldı.', '/vardiya');
  end if;

  if v_fark <> 0 then
    perform public.audit('vardiya_fark', 'vardiyalar', v_v.id,
      jsonb_build_object('beklenen', v_beklenen, 'sayilan', p_sayilan_nakit_kurus,
                         'fark', v_fark));
    perform public.notify_yonetici('VARDIYA_FARK', 'Vardiya farkı',
      v_ad || ' — fark ' || (v_fark / 100.0)::numeric(12,2) || ' TL',
      '/finans/vardiyalar');
  end if;

  -- 123: 20:30–23:59 arasındaki kapanış günün kasa sayımıdır (ONAYLANDI);
  -- başka saatte hiçbir şey yazmaz.
  perform public.kasa_gun_sayimi_yaz(now(), p_sayilan_nakit_kurus, v_beklenen, v_v.id);

  -- 085: kasa vardiyasız kalmaz. Yönetici kesede bıraktığı tutarı söyler;
  -- söylemezse ayardaki açılış nakdi. Kişi aynı kalır (çalışan değişmedi).
  insert into public.vardiyalar (personel_id, acilis_nakit_kurus, otomatik_acildi)
  values (v_v.personel_id,
          coalesce(p_birakilan_kurus,
                   (select o.vardiya_acilis_nakit_kurus from public.otopark_ayarlari o where o.id = 1),
                   0),
          v_v.personel_id is null);

  return query select true, v_beklenen, p_sayilan_nakit_kurus, v_fark;
end
$fn$;

-- ---------------------------------------------------------------- yetki ---
-- İç işlevler kimseye açık değil (yalnızca bu dosyadaki işlevler çağırır;
-- smoke test sahip olarak çağırır).
revoke all on function public.kasa_sayimi_gunu(timestamptz) from public;
revoke all on function public.kasa_sayimi_gunu(timestamptz) from anon, authenticated, service_role;
revoke all on function public.kasa_beklenen() from public;
revoke all on function public.kasa_beklenen() from anon, authenticated, service_role;
revoke all on function public.kasa_say_an(timestamptz, integer, text) from public;
revoke all on function public.kasa_say_an(timestamptz, integer, text) from anon, authenticated, service_role;
revoke all on function public.kasa_gun_sayimi_yaz(timestamptz, integer, integer, uuid) from public;
revoke all on function public.kasa_gun_sayimi_yaz(timestamptz, integer, integer, uuid) from anon, authenticated, service_role;

revoke all on function public.kasa_say(integer, text) from public;
revoke all on function public.kasa_say(integer, text) from anon, authenticated, service_role;
grant execute on function public.kasa_say(integer, text) to authenticated;

revoke all on function public.kasa_sayim_duzelt(uuid, integer, text) from public;
revoke all on function public.kasa_sayim_duzelt(uuid, integer, text) from anon, authenticated, service_role;
grant execute on function public.kasa_sayim_duzelt(uuid, integer, text) to authenticated;

revoke all on function public.kasa_sayim_onayla(uuid) from public;
revoke all on function public.kasa_sayim_onayla(uuid) from anon, authenticated, service_role;
grant execute on function public.kasa_sayim_onayla(uuid) to authenticated;

revoke all on function public.kasa_sayim_reddet(uuid, text) from public;
revoke all on function public.kasa_sayim_reddet(uuid, text) from anon, authenticated, service_role;
grant execute on function public.kasa_sayim_reddet(uuid, text) to authenticated;

revoke all on function public.kasa_duzeltme_onayla(uuid) from public;
revoke all on function public.kasa_duzeltme_onayla(uuid) from anon, authenticated, service_role;
grant execute on function public.kasa_duzeltme_onayla(uuid) to authenticated;

revoke all on function public.kasa_duzeltme_reddet(uuid, text) from public;
revoke all on function public.kasa_duzeltme_reddet(uuid, text) from anon, authenticated, service_role;
grant execute on function public.kasa_duzeltme_reddet(uuid, text) to authenticated;

revoke all on function public.kasa_sayim_talepleri() from public;
revoke all on function public.kasa_sayim_talepleri() from anon, authenticated, service_role;
grant execute on function public.kasa_sayim_talepleri() to authenticated;

-- create or replace yetkileri korur; yine de 085'in kuralı yeniden yazılır.
revoke all on function public.vardiya_kapat(integer, text, integer) from public;
revoke all on function public.vardiya_kapat(integer, text, integer) from anon, authenticated, service_role;
grant execute on function public.vardiya_kapat(integer, text, integer) to authenticated;

-- ---------------------------------------------------------- doğrulama -----
-- Yeni enum değerleri bu işlemde kullanılamaz: bildirim_yonetici_turu
-- gövdenin metninden sınanır, çağrılarak değil.
do $do$
declare
  v_fn text;
  v_t  text;
begin
  foreach v_fn in array array[
    'public.kasa_say(integer, text)',
    'public.kasa_sayim_duzelt(uuid, integer, text)',
    'public.kasa_sayim_onayla(uuid)',
    'public.kasa_sayim_reddet(uuid, text)',
    'public.kasa_duzeltme_onayla(uuid)',
    'public.kasa_duzeltme_reddet(uuid, text)',
    'public.kasa_sayim_talepleri()',
    'public.vardiya_kapat(integer, text, integer)'] loop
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

  foreach v_fn in array array[
    'public.kasa_sayimi_gunu(timestamptz)',
    'public.kasa_beklenen()',
    'public.kasa_say_an(timestamptz, integer, text)',
    'public.kasa_gun_sayimi_yaz(timestamptz, integer, integer, uuid)'] loop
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
  end loop;

  foreach v_t in array array['public.kasa_sayimlari', 'public.kasa_sayim_duzeltmeleri'] loop
    if not (select c.relrowsecurity from pg_class c where c.oid = v_t::regclass)
       or has_table_privilege('anon', v_t, 'select')
       or has_table_privilege('service_role', v_t, 'select')
       or not has_table_privilege('authenticated', v_t, 'select')
       or has_table_privilege('authenticated', v_t, 'insert')
       or has_table_privilege('authenticated', v_t, 'update')
       or has_table_privilege('authenticated', v_t, 'delete') then
      raise exception 'DOĞRULAMA: % yetkileri yanlış.', v_t;
    end if;
  end loop;

  if position('''KASA_SAYIM''' in
              pg_get_functiondef('public.bildirim_yonetici_turu(public.bildirim_tur)'::regprocedure)) = 0 then
    raise exception 'DOĞRULAMA: KASA_SAYIM Yönetici listesinde değil.';
  end if;
  if position('kasa_gun_sayimi_yaz' in
              pg_get_functiondef('public.vardiya_kapat(integer, text, integer)'::regprocedure)) = 0 then
    raise exception 'DOĞRULAMA: vardiya_kapat günün sayımını yazmıyor.';
  end if;
end
$do$;

commit;
