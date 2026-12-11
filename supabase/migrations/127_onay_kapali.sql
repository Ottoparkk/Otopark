-- ============================================================
-- 127  Onay kapalı: tahsilat ve Personel'in abonmanı doğrudan kasaya
-- ============================================================
begin;

-- Sahip (10.12): Finans › Onay kalkar. Bilet ve abonman tahsilatı onay
-- beklemeden kasaya girer; Personel'in eklediği abonman hemen geçerli olur.
-- Özellik silinmez, bir ayarın arkasında durur: otopark_ayarlari.onay_acik
-- (Yönetim › Otopark ayarları › Tahsilat onayı). Açılırsa 017 / 115'in eski
-- davranışı aynen geri gelir; kapatılınca bekleyen her şey o anda onaylanır.
--
-- Bilerek DOKUNULMAYAN onaylar: Sorunlu olaylar › Onaylar (bilet iptali,
-- Misafir / Sabit fiyat isteği, kasa sayımı) ve hesap kaydı onayı.

alter table public.otopark_ayarlari
  add column if not exists onay_acik boolean not null default false;
comment on column public.otopark_ayarlari.onay_acik is
  '127: true = tahsilat ve Personel abonmanı Yönetici onayı bekler (017, 115). false (varsayılan) = doğrudan kasaya.';

-- Tek okuma yeri. Satır yoksa kapalı sayılır: varsayılan ne ise o.
create or replace function public.onay_acik() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select o.onay_acik from public.otopark_ayarlari o where o.id = 1), false);
$$;

-- ---------------------------------------------- tahsilat_durum_ata -----
-- 017'nin gövdesi; yalnızca sondaki "127" bloğu yeni. Ters kayıt (iptal_of)
-- aslının durumunu alır, o yüzden önce o kural, sonra bu.
create or replace function public.tahsilat_durum_ata() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_d public.onay_durum;
begin
  if new.iptal_of is not null then
    select t.durum into v_d from public.tahsilatlar t where t.id = new.iptal_of;

    if v_d = 'BEKLIYOR' then
      -- Hiç deftere girmedi; ikisi de girmemeli. Aksi hâlde net sıfır bir
      -- çift kuyrukta karar bekler, yalnızca biri onaylanırsa defter şişerdi.
      update public.tahsilatlar
         set durum     = 'REDDEDILDI',
             onay_notu = coalesce(onay_notu, 'İptal edildi')
       where id = new.iptal_of;
      new.durum     := 'REDDEDILDI';
      new.onay_notu := coalesce(new.onay_notu, 'İptal edildi');
    else
      -- Ters kayıt, defterden tam da aslının içinde bulunduğu anda çıkmalı.
      new.durum := coalesce(v_d, new.durum);
    end if;
  end if;

  -- Çöpten geri alınan 017 ÖNCESİ satırlar `durum` taşımaz: cop_geri_al
  -- jsonb_populate_record kullanır, eksik anahtar NULL olur ve açık NULL
  -- kolon varsayılanına DÜŞMEZ — bu satır olmasa geri alma not-null hatası
  -- verirdi. O satırlar gate'ten önce zaten defterdeydi.
  new.durum := coalesce(new.durum, 'ONAYLANDI');

  -- 127: onay kapalıyken yeni tahsilat beklemeden kasaya girer. Onaylayan
  -- boş kalır: kimse onaylamadı, ayar onayladı (onay_at ise ne zaman).
  if new.durum = 'BEKLIYOR' and not public.onay_acik() then
    new.durum     := 'ONAYLANDI';
    new.onay_at   := now();
    new.onaylayan := null;
  end if;
  return new;
end $$;

-- -------------------------------------------- onay_bekleyenleri_onayla --
-- Onay kapanınca kuyrukta kalan her şey kasaya: bekleyen abonmanlar AKTIF
-- (115'in abonman_bilet_bagla tetiği içerideki bileti bağlar), bekleyen
-- tahsilatlar ONAYLANDI. Reddedilen dokunulmaz. Her satır audit'e.
create or replace function public.onay_bekleyenleri_onayla() returns integer
language plpgsql security definer set search_path = public as $$
declare
  v_r record;
  v_n integer := 0;
begin
  for v_r in
    update public.abonmanlar
       set durum = 'AKTIF', onay_at = now(), onay_karar = 'ONAYLANDI'
     where durum::text = 'BEKLIYOR'
    returning id, plaka
  loop
    perform public.audit('abonman_otomatik_onay', 'abonmanlar', v_r.id,
      jsonb_build_object('plaka', v_r.plaka));
  end loop;

  for v_r in
    update public.tahsilatlar
       set durum = 'ONAYLANDI', onay_at = now()
     where durum = 'BEKLIYOR'
    returning id, tur, tutar_kurus
  loop
    perform public.audit('tahsilat_otomatik_onay', 'tahsilatlar', v_r.id,
      jsonb_build_object('tur', v_r.tur, 'tutar', v_r.tutar_kurus));
    v_n := v_n + 1;
  end loop;

  return v_n;
end $$;

-- Ayar kapanınca (true → false) bekleyenler hemen onaylanır; her değişim audit'e.
create or replace function public.onay_ayari_degisti() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform public.audit('onay_ayari', 'otopark_ayarlari', null,
    jsonb_build_object('acik', new.onay_acik));
  if old.onay_acik and not new.onay_acik then
    perform public.onay_bekleyenleri_onayla();
  end if;
  return null;
end $$;

drop trigger if exists onay_ayari_degisti_tg on public.otopark_ayarlari;
create trigger onay_ayari_degisti_tg
  after update of onay_acik on public.otopark_ayarlari
  for each row when (old.onay_acik is distinct from new.onay_acik)
  execute function public.onay_ayari_degisti();

-- ------------------------------------------------------- abonman_ekle -----
-- 115'in gövdesi; "127" yorumlu satırlar değişti. Aynı imza: yetki korunur.
-- Vardiya şartı ve "ilk ödeme sıfırdan büyük" Personel kuralı yerinde kalır.
create or replace function public.abonman_ekle(
  p_plaka          text,
  p_musteri_ad     text,
  p_musteri_tel    text,
  p_ucret_kurus    integer,
  p_yenileme_gunu  integer,
  p_park_yeri_id   uuid,
  p_notlar         text,
  p_tutar_kurus    integer,
  p_yontem         public.odeme_yontemi
) returns uuid
language plpgsql security definer set search_path = public as $fn$
declare
  v_plaka   text := public.normalize_plaka(p_plaka);
  v_tel     text := nullif(btrim(coalesce(p_musteri_tel, '')), '');
  v_tutar   integer := coalesce(p_tutar_kurus, 0);
  v_bugun   date := (now() at time zone 'Europe/Istanbul')::date;
  v_bitis   date;
  v_vardiya uuid;
  v_id      uuid;
  v_ekleyen text;
  v_ek      text;
  v_onayli  boolean := public.is_yonetici();   -- 115
  -- 127: onay kapalıyken (varsayılan) Personel'inki de hemen geçerli.
  v_gecerli boolean := v_onayli or not public.onay_acik();
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;

  v_vardiya := public.acik_vardiyam();
  if not v_onayli and v_vardiya is null then
    raise exception 'Önce vardiya açın — ödeme kasaya yazılır.';
  end if;

  if v_plaka !~ '^[A-Z0-9]{2,15}$' then
    raise exception 'Geçerli bir plaka girin.';
  end if;
  if p_yenileme_gunu is null or p_yenileme_gunu not between 1 and 31 then
    raise exception 'Ödeme günü 1 ile 31 arasında olmalı.';
  end if;
  if p_ucret_kurus is null or p_ucret_kurus < 0 then
    raise exception 'Geçerli bir aylık ücret girin.';
  end if;
  if v_tel is not null and v_tel !~ '^[1-9][0-9]{9}$' then
    raise exception 'Telefon 10 haneli olmalı (5XXXXXXXXX).';
  end if;
  if v_tutar < 0 then
    raise exception 'Tutar negatif olamaz.';
  end if;
  if v_tutar = 0 and not v_onayli then
    raise exception 'İlk ödeme tutarı sıfırdan büyük olmalı.';
  end if;
  if v_tutar > 0 and p_yontem is null then
    raise exception 'Ödeme yöntemi zorunludur.';
  end if;

  v_bitis := public.abonman_sonraki_yenileme(p_yenileme_gunu, v_bugun);

  begin
    insert into public.abonmanlar (
      plaka, musteri_ad, musteri_tel, baslangic, bitis, ucret_kurus,
      park_yeri_id, notlar, yenileme_gunu, durum, olusturan)
    values (
      v_plaka, coalesce(btrim(p_musteri_ad), ''), v_tel, v_bugun, v_bitis, p_ucret_kurus,
      p_park_yeri_id, nullif(btrim(coalesce(p_notlar, '')), ''), p_yenileme_gunu,
      -- 115: Personel'inki Yönetici onayını bekler.
      (case when v_gecerli then 'AKTIF' else 'BEKLIYOR' end)::public.abonman_durum,   -- 127
      auth.uid())
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'Bu plakanın bu dönemde başka bir abonmanı var.';
  end;

  if v_tutar > 0 then
    insert into public.tahsilatlar (tur, abonman_id, tutar_kurus, yontem, vardiya_id, created_by, aciklama)
    values ('ABONMAN', v_id, v_tutar, p_yontem, v_vardiya, auth.uid(), v_plaka);
  end if;

  perform public.audit('abonman_ekle', 'abonmanlar', v_id,
    jsonb_build_object('plaka', v_plaka, 'ucret', p_ucret_kurus, 'gun', p_yenileme_gunu,
                       'bitis', v_bitis, 'ilk_odeme', v_tutar,
                       'yontem', case when v_tutar > 0 then p_yontem end,
                       'vardiya', v_vardiya,
                       'onay_bekliyor', not v_gecerli));   -- 127

  v_ek := case
            when p_yenileme_gunu % 10 = 0 then case p_yenileme_gunu when 20 then 'si' else 'u' end
            else (array['i','si','ü','ü','i','sı','si','i','u'])[p_yenileme_gunu % 10]
          end;
  select coalesce(nullif(btrim(p.ad_soyad), ''), 'Bir personel') into v_ekleyen
    from public.profiles p where p.id = auth.uid();

  -- 115: bekleyen abonman Onay › Abone'ye götürür.
  perform public.notify_yonetici('YENI_ABONMAN',
    case when v_gecerli then 'Yeni abonman' else 'Yeni abonman onay bekliyor' end,   -- 127
    coalesce(v_ekleyen, 'Bir personel') || ' yeni abonman ekledi: ' || v_plaka
      || ' · ' || (p_ucret_kurus / 100.0)::numeric(12,2) || ' ₺ · ayın '
      || p_yenileme_gunu || '''' || v_ek
      || case when v_tutar > 0 then '' else ' · ödeme alınmadı' end,
    case when v_gecerli then '/abonman/' || v_id else '/finans/onay?bolum=abone' end);   -- 127

  return v_id;
end
$fn$;

-- ----------------------------------------------------------- bugün -----
-- Ayar kapalı açıldığı için şu an bekleyen her şey şimdi kasaya.
select public.onay_bekleyenleri_onayla();

-- -------------------------------------------------------------- grants ---
revoke all on function public.onay_acik()                from public, anon, authenticated, service_role;
revoke all on function public.onay_bekleyenleri_onayla() from public, anon, authenticated, service_role;
revoke all on function public.onay_ayari_degisti()       from public, anon, authenticated, service_role;
revoke all on function public.tahsilat_durum_ata()       from public, anon, authenticated, service_role;

-- -------------------------------------------------------------- verify ---
do $$
declare v_f text;
begin
  foreach v_f in array array['public.onay_acik()', 'public.onay_bekleyenleri_onayla()',
                             'public.onay_ayari_degisti()', 'public.tahsilat_durum_ata()'] loop
    if has_function_privilege('authenticated', v_f, 'execute')
       or has_function_privilege('anon', v_f, 'execute')
       or has_function_privilege('service_role', v_f, 'execute') then
      raise exception '127: % kimseye açık olmamalı', v_f;
    end if;
  end loop;

  if not has_function_privilege('authenticated',
       'public.abonman_ekle(text, text, text, integer, integer, uuid, text, integer, public.odeme_yontemi)', 'execute')
     or has_function_privilege('anon',
       'public.abonman_ekle(text, text, text, integer, integer, uuid, text, integer, public.odeme_yontemi)', 'execute') then
    raise exception '127: abonman_ekle yetkisi değişti';
  end if;

  if position('onay_acik' in pg_get_functiondef('public.tahsilat_durum_ata()'::regprocedure)) = 0
     or position('v_gecerli' in pg_get_functiondef(
          'public.abonman_ekle(text, text, text, integer, integer, uuid, text, integer, public.odeme_yontemi)'::regprocedure)) = 0 then
    raise exception '127: tahsilat_durum_ata / abonman_ekle güncellenmedi';
  end if;

  if not exists (select 1 from pg_trigger where tgname = 'onay_ayari_degisti_tg' and not tgisinternal)
     or not exists (select 1 from pg_trigger where tgname = 'tahsilat_durum_tg' and not tgisinternal) then
    raise exception '127: tetikler eksik';
  end if;

  if public.onay_acik() then
    raise exception '127: onay açık kaldı';
  end if;
  if exists (select 1 from public.tahsilatlar where durum = 'BEKLIYOR')
     or exists (select 1 from public.abonmanlar where durum::text = 'BEKLIYOR') then
    raise exception '127: bekleyen kaldı';
  end if;
end $$;

commit;
