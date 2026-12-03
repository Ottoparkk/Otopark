-- ============================================================================
-- 113  Büyük oto yıkama
-- ============================================================================

begin;

-- Sahip 03.12: ikinci bir yıkama, "Büyük oto yıkama", tarifede kendi
-- ücretiyle. Bilette iki anahtar: biri açılınca öteki kapanır (tek yıkama).
-- Fişte fark yoktur: "Oto yıkama" ve fiyatı.
--   · Seçilen fiyat eskisi gibi biletler.yikama_kurus'a kilitlenir; türü
--     yalnızca yikama_buyuk söyler. Böylece ücret (bilet_ucreti), puan
--     sınırı, Peşin, Otopark ücreti bekçisi, Çıkışı düzelt ve fiş
--     değişmeden çalışır.
--   · bilet_yikama aynı imzayla normal yıkamayı açar (büyük açıksa onun
--     yerine geçer, fiyat yeniden alınır); kapatınca yıkama tümden kalkar.
--     bilet_buyuk_yikama büyüğü açar / kapatır (bilet_ticari'nin deseni).
--   · Giriş fişi (giris_fisi_bas) değişmez: biletteki yıkamanın fiyatını
--     korur; istemci büyük yıkamayı fişten önce bilet_buyuk_yikama ile
--     açar. Yıkamasız basılan fişte işaret bir tetikle düşer.
--   · tarife_guncelle'ye varsayılanlı son parametre: p_buyuk_yikama_kurus
--     (10 argümanlı imza düşürülür, 078/093 gibi).

do $$
begin
  if to_regprocedure('public.bilet_ucret_iste(uuid, integer, text)') is null then
    raise exception '113: 112 koşulmamış — bilet_ucret_iste yok';
  end if;
end $$;

-- ---------------------------------------------------------------- şema ----
alter table public.tarifeler
  add column if not exists buyuk_yikama_kurus integer
    check (buyuk_yikama_kurus is null or buyuk_yikama_kurus > 0);

alter table public.biletler
  add column if not exists yikama_buyuk boolean not null default false;

-- ------------------------------------------------------ tarife_guncelle ---
-- 107'nin gövdesi + p_buyuk_yikama_kurus.
drop function if exists public.tarife_guncelle(integer, integer, integer, integer, integer,
  public.tarife_tur, integer, jsonb, integer, integer);

create function public.tarife_guncelle(
  p_ucretsiz_dakika    integer,
  p_ilk_saat_kurus     integer,
  p_sonraki_saat_kurus integer,
  p_gunluk_tavan_kurus integer,
  p_kayip_bilet_kurus  integer,
  p_tur                public.tarife_tur default 'SURELI',
  p_sabit_kurus        integer default 0,
  p_kademeler          jsonb default null,
  p_yikama_kurus       integer default null,                      -- 078
  p_ticari_kurus       integer default null,                      -- 093
  p_buyuk_yikama_kurus integer default null                       -- 113
) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_kesim    timestamptz;
  v_id       uuid;
  v_kademeli boolean := (p_tur::text = 'KADEMELI');
  v_sabit    boolean := (p_tur::text = 'SABIT');
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici tarife değiştirebilir.';
  end if;

  if v_sabit and coalesce(p_sabit_kurus, 0) <= 0 then
    raise exception 'Sabit tarifede ücret sıfırdan büyük olmalı.';
  end if;
  if p_yikama_kurus is not null and p_yikama_kurus <= 0 then
    raise exception 'Oto yıkama ücreti sıfırdan büyük olmalı (ya da boş bırakılmalı).';
  end if;
  -- 113: boş = büyük yıkama anahtarı yok; girilirse sıfırdan büyük.
  if p_buyuk_yikama_kurus is not null and p_buyuk_yikama_kurus <= 0 then
    raise exception 'Büyük oto yıkama ücreti sıfırdan büyük olmalı (ya da boş bırakılmalı).';
  end if;
  if p_ticari_kurus is not null and p_ticari_kurus <= 0 then
    raise exception 'Büyük araç ücreti sıfırdan büyük olmalı (ya da boş bırakılmalı).';
  end if;
  if v_kademeli and not public.kademeler_gecerli(p_kademeler) then
    raise exception 'Kademe listesi geçersiz: kademeler artan sırada, son kademe 24 saatte bitmeli ve ücretler azalmamalı.';
  end if;

  perform pg_advisory_xact_lock(hashtext('tarife'));

  select greatest(now(), t.gecerli_baslangic + interval '1 millisecond')
    into v_kesim
    from public.tarifeler t
   where t.gecerli_bitis is null;
  v_kesim := coalesce(v_kesim, now());

  update public.tarifeler set gecerli_bitis = v_kesim
   where gecerli_bitis is null;

  insert into public.tarifeler (
    ucretsiz_dakika, ilk_saat_kurus, sonraki_saat_kurus,
    gunluk_tavan_kurus, kayip_bilet_kurus, tur, sabit_kurus, kademeler,
    gecerli_baslangic, olusturan, yikama_kurus, ticari_kurus, buyuk_yikama_kurus)
  values (
    p_ucretsiz_dakika,
    case when v_sabit or v_kademeli then 0 else p_ilk_saat_kurus end,
    case when v_sabit or v_kademeli then 0 else p_sonraki_saat_kurus end,
    case when v_sabit or v_kademeli then 0 else p_gunluk_tavan_kurus end,
    p_kayip_bilet_kurus,
    p_tur,
    case when v_sabit then p_sabit_kurus else 0 end,
    case when v_kademeli then p_kademeler else null end,
    v_kesim, auth.uid(), p_yikama_kurus, p_ticari_kurus, p_buyuk_yikama_kurus)
  returning id into v_id;

  perform public.audit('tarife_guncelle', 'tarifeler', v_id,
    jsonb_build_object('tur', p_tur,
                       'sabit', p_sabit_kurus,
                       'ilk_saat', p_ilk_saat_kurus,
                       'sonraki_saat', p_sonraki_saat_kurus,
                       'gunluk_tavan', p_gunluk_tavan_kurus,
                       'kademeler', case when v_kademeli then p_kademeler end,
                       'yikama', p_yikama_kurus,
                       'ticari', p_ticari_kurus,
                       'buyuk_yikama', p_buyuk_yikama_kurus));
  return v_id;
end $$;

-- ------------------------------------------------- yıkama ekle / kaldır ---
-- 078'in gövdesi; normal yıkama. Büyük açıksa onun yerine geçer.
create or replace function public.bilet_yikama(p_bilet_id uuid, p_acik boolean)
returns integer
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  return public.bilet_yikama_ayarla(p_bilet_id, p_acik, false);
end $$;

-- Büyük yıkama: açınca normalin yerine geçer; kapatınca (büyükse) kaldırır.
create or replace function public.bilet_buyuk_yikama(p_bilet_id uuid, p_acik boolean)
returns integer
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  return public.bilet_yikama_ayarla(p_bilet_id, p_acik, true);
end $$;

-- İç: iki anahtarın ortak gövdesi. Kimseye açık değil.
create or replace function public.bilet_yikama_ayarla(p_bilet_id uuid, p_acik boolean, p_buyuk boolean)
returns integer
language plpgsql security definer set search_path = public as $$
declare
  v_b     public.biletler;
  v_yeni  public.biletler;
  v_fiyat integer;
begin
  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.durum <> 'ACIK' then
    raise exception 'Bilet açık değil; yıkama yalnızca araç içerideyken değiştirilebilir.';
  end if;

  if p_acik then
    -- Aynı tür zaten açık: kilitli fiyat kalır (çift dokunuş yenilemez).
    if v_b.yikama_kurus is not null and v_b.yikama_buyuk = p_buyuk then
      return v_b.yikama_kurus;
    end if;
    select case when p_buyuk then t.buyuk_yikama_kurus else t.yikama_kurus end
      into v_fiyat
      from public.tarifeler t where t.gecerli_bitis is null;
    if v_fiyat is null then
      raise exception '% ücreti tarifede tanımlı değil.',
        case when p_buyuk then 'Büyük oto yıkama' else 'Oto yıkama' end;
    end if;
    v_yeni := v_b;
    v_yeni.yikama_kurus := v_fiyat;
    if v_b.indirim_kurus > public.bilet_ucreti(v_yeni, now()) then
      raise exception 'Kullanılan puan ücretten fazla. Önce puan kullanımını geri alın.';
    end if;
    update public.biletler
       set yikama_kurus = v_fiyat, yikama_buyuk = p_buyuk,
           yikama_at = coalesce(v_b.yikama_at, now())
     where id = p_bilet_id;
  else
    -- Büyüğün "kapat"ı yalnızca büyük yıkamayı kaldırır.
    if v_b.yikama_kurus is null or (p_buyuk and not v_b.yikama_buyuk) then
      return null;
    end if;
    v_yeni := v_b;
    v_yeni.yikama_kurus := null;
    if v_b.indirim_kurus > public.bilet_ucreti(v_yeni, now()) then
      raise exception 'Kullanılan puan ücretten fazla. Önce puan kullanımını geri alın.';
    end if;
    v_fiyat := null;
    update public.biletler set yikama_kurus = null, yikama_at = null, yikama_buyuk = false
     where id = p_bilet_id;
  end if;

  perform public.audit('bilet_yikama', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'acik', p_acik, 'buyuk', p_buyuk,
                       'kurus', coalesce(v_fiyat, v_b.yikama_kurus)));
  return v_fiyat;
end $$;

-- ----------------------------------------- yıkama yoksa büyük de yok ----
-- Açık bilette yıkamayı kaldıran her yol (giriş fişi, Otopark, Misafir…)
-- büyük işaretini de düşürür. Kapanmış bilete dokunmaz (114'ün işi).
create or replace function public.biletler_yikama_buyuk_temizle()
returns trigger
language plpgsql as $fn$
begin
  -- Çöp kutusundan geri yüklenen eski satırda (007/010/049'un
  -- jsonb_populate_record'u) sütun yoktur: null → false.
  if new.yikama_buyuk is null then
    new.yikama_buyuk := false;
  end if;
  if new.durum = 'ACIK' and new.yikama_kurus is null and new.yikama_buyuk then
    new.yikama_buyuk := false;
  end if;
  return new;
end
$fn$;

drop trigger if exists biletler_yikama_buyuk_temizle_tg on public.biletler;
create trigger biletler_yikama_buyuk_temizle_tg
  before insert or update on public.biletler
  for each row execute function public.biletler_yikama_buyuk_temizle();

-- -------------------------------------------------------------- yetkiler ---
revoke all on function public.tarife_guncelle(integer, integer, integer, integer, integer,
  public.tarife_tur, integer, jsonb, integer, integer, integer) from public;
revoke all on function public.tarife_guncelle(integer, integer, integer, integer, integer,
  public.tarife_tur, integer, jsonb, integer, integer, integer) from anon, authenticated, service_role;
grant execute on function public.tarife_guncelle(integer, integer, integer, integer, integer,
  public.tarife_tur, integer, jsonb, integer, integer, integer) to authenticated;

revoke all on function public.bilet_yikama(uuid, boolean) from public;
revoke all on function public.bilet_yikama(uuid, boolean) from anon, authenticated, service_role;
grant execute on function public.bilet_yikama(uuid, boolean) to authenticated;

revoke all on function public.bilet_buyuk_yikama(uuid, boolean) from public;
revoke all on function public.bilet_buyuk_yikama(uuid, boolean) from anon, authenticated, service_role;
grant execute on function public.bilet_buyuk_yikama(uuid, boolean) to authenticated;

revoke all on function public.bilet_yikama_ayarla(uuid, boolean, boolean) from public;
revoke all on function public.bilet_yikama_ayarla(uuid, boolean, boolean) from anon, authenticated, service_role;
revoke all on function public.biletler_yikama_buyuk_temizle() from public;
revoke all on function public.biletler_yikama_buyuk_temizle() from anon, authenticated, service_role;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  v_fn text;
begin
  foreach v_fn in array array['public.tarife_guncelle(integer, integer, integer, integer, integer, public.tarife_tur, integer, jsonb, integer, integer, integer)',
                              'public.bilet_yikama(uuid, boolean)',
                              'public.bilet_buyuk_yikama(uuid, boolean)'] loop
    if not has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
    end if;
  end loop;
  foreach v_fn in array array['public.bilet_yikama_ayarla(uuid, boolean, boolean)',
                              'public.biletler_yikama_buyuk_temizle()'] loop
    if has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % kimseye açık olmamalı.', v_fn;
    end if;
  end loop;
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'tarife_guncelle') <> 1 then
    raise exception 'DOĞRULAMA: tarife_guncelle birden çok imzayla duruyor.';
  end if;
end
$do$;

commit;
