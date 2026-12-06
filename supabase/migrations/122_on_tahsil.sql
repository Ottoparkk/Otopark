-- ============================================================================
-- 122  Tahsilat al: araç içerideyken son ücret peşin alınır
-- ============================================================================

begin;

-- Sahip 05.12: Tahsilat ekranında "Tahsil Et ve Çıkış Ver"in altında
-- "Tahsilat al". Araç içerideyken Giriş fişi'ndeki aralıklardan biri
-- (0–2, 2–4 saat …) ya da yazılan bir fiyat seçilir, ödeme yöntemi seçilir,
-- onaylanır. Fiş basılmaz. Ödeme Onay'a "Tahsilat alındı" diye düşer.
-- Alınan tutar SON ücrettir: araç ne kadar kalırsa kalsın çıkışta başka bir
-- şey ödenmez; gerekirse Çıkışı düzelt ile düzeltilir.
-- Sahip 05.12 (ikinci karar): Abonman ve Misafir (0 ₺) dışında her içerideki
-- bilette: anlaşmalı, Sabit ücretli, elle ücretli, otopark ücreti kapalı,
-- Peşin, puanlı. Fiyat hepsinde son ücrettir (elle ücret bilet_ucreti'nde
-- anlaşmanın, Sabit ücretin ve otopark anahtarının önündedir). Peşin'de
-- ödenen ve kullanılan puan düşülür: yalnızca fark alınır. Aralık fiyatı
-- biletin anlaşması / sabit ücreti ne olursa olsun tarifenindir (+ Büyük araç
-- + oto yıkama): on_tahsil_aralik; ekran on_tahsil_fiyatlari ile aynısını
-- görür. Bekleyen bir istek (bilet iptali, Misafir / Sabit fiyat) varken
-- alınmaz.
--
-- Var olanın üstüne kurulur:
--   · Ücret: 112'nin elle ücreti (ucret_elle_kurus, sebep "Tahsilat alındı").
--     bilet_ucreti onu abonmandan sonra ilk okur; hizmet anahtarları kilitli
--     kalır (biletler_ucret_elle_guard).
--   · Para: Peşin (094). tahsilatlar.pesin = true, BEKLIYOR; çıkış
--     (bilet_kapat_saatli) peşini ödenmiş sayar, yalnızca kalanı ister —
--     kalan 0'dır, yöntem istenmez; tahsil_kurus = pesin_kurus (094'ün
--     tahsil kısıtı buna izin verir).
--   · İşaret: biletler.on_tahsil. Giriş fişi'nin Peşin'inden ayırır; Gişe
--     kartındaki ve Tahsilat'taki "Tahsilat alındı" ondan gelir. Yalnızca
--     bilet_on_tahsil koyar, yalnızca Onay reddi kaldırır (app.on_tahsil).
--
-- Peşin bekçisi (094) içerideki peşinli bilette bir anlaşma arar; bu bilette
-- anlaşma yok, elle ücret var. Bekçi on_tahsil için kendi kuralını alır:
-- ödeme ve işaret yalnızca bu iki yoldan değişir, puan kullanılmaz, elle
-- ücret kalkamaz ve ödenenin altına inemez. Giriş fişi bu bileti Belirsiz'e
-- çeviremez (ödemeyi karşı kayıtla silerdi).

do $$
begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'biletler'
                    and column_name = 'fark_borcu') then
    raise exception '122: 121 koşulmamış — biletler.fark_borcu yok';
  end if;
end $$;

alter table public.biletler
  add column if not exists on_tahsil boolean not null default false;

-- -------------------------------------------------- peşin bilet tetiği ---
-- 094'ün gövdesi; 122: on_tahsil kuralı serbest bayraklardan önce.
create or replace function public.biletler_pesin_guard() returns trigger
language plpgsql as $fn$
declare
  v_serbest boolean := coalesce(current_setting('app.pesin', true), '') = old.id::text;
  v_on      boolean := coalesce(current_setting('app.on_tahsil', true), '') = old.id::text;
begin
  if old.durum = 'ACIK' and new.durum = 'KAPALI' and old.pesin_kurus is not null then
    if new.ucret_kurus < old.pesin_kurus then
      raise exception 'Peşin ödenen tutarın (% ₺) altında ücretle çıkış verilemez.',
        (old.pesin_kurus / 100.0)::numeric(12,2);
    end if;
    new.tahsil_kurus  := greatest(coalesce(new.tahsil_kurus, 0), old.pesin_kurus);
    new.odeme_yontemi := coalesce(new.odeme_yontemi, old.pesin_yontem);
    return new;
  end if;

  if old.durum <> 'ACIK' or new.durum <> 'ACIK' then
    return new;
  end if;

  -- 122: Tahsilat al.
  if not v_on then
    if new.on_tahsil is distinct from old.on_tahsil then
      raise exception 'Tahsilat alındı işareti yalnızca Tahsilat al ile değişir.';
    end if;
    if old.on_tahsil then
      if new.pesin_kurus is distinct from old.pesin_kurus
         or new.pesin_yontem is distinct from old.pesin_yontem then
        raise exception 'Tahsilatı alınmış bilette ödeme buradan değişmez; Onay''da reddedilir.';
      end if;
      if new.indirim_kurus is distinct from old.indirim_kurus then
        raise exception 'Peşin ödenmiş bilette puan kullanılmaz.';
      end if;
      if new.ucret_elle_kurus is null or new.ucret_elle_kurus < old.pesin_kurus then
        raise exception 'Tahsilatı alınmış bilette ücret kaldırılamaz, ödenenin (% ₺) altına inemez.',
          (old.pesin_kurus / 100.0)::numeric(12,2);
      end if;
      return new;
    end if;
  end if;

  if v_serbest or v_on then
    return new;
  end if;

  if (new.anlasma_kurus is distinct from old.anlasma_kurus
      or new.anlasma_bitis is distinct from old.anlasma_bitis)
     and old.giris_modu in ('PESIN', 'ANLASMALI') then
    new.giris_modu := case when new.anlasma_kurus is null then null else 'ANLASMALI' end;
  end if;

  if old.pesin_kurus is not null then
    if new.indirim_kurus is distinct from old.indirim_kurus then
      raise exception 'Peşin ödenmiş bilette puan kullanılmaz.';
    end if;
    -- CASE in parentheses: an IF condition ends at the first bare THEN.
    if new.anlasma_kurus is null
       or new.anlasma_kurus
          + (case when new.giris_modu = 'PESIN' then coalesce(new.ticari_kurus, 0) else 0 end)
          + coalesce(new.yikama_kurus, 0) < old.pesin_kurus then
      raise exception 'Peşin ödenmiş bilet fiş ekranından değiştirilir (ödenen: % ₺).',
        (old.pesin_kurus / 100.0)::numeric(12,2);
    end if;
  end if;
  return new;
end
$fn$;

-- ----------------------------------------------- aralığın fiyatı (122) ---
-- Giriş fişi'nin aralığı: tarifenin o süreye fiyatı + Büyük araç + oto
-- yıkama. Biletin anlaşması, sabit ücreti, elle ücreti, otopark anahtarı
-- sayılmaz: Tahsilat al onların yerine geçer.
create or replace function public.on_tahsil_aralik(p_b public.biletler, p_dakika integer)
returns integer
language sql stable set search_path = public as $fn$
  select public.ucret_hesapla(p_b.giris_at, p_b.giris_at + make_interval(mins => p_dakika), p_b.tarife_id)
         + coalesce(p_b.ticari_kurus, 0)
         + coalesce(p_b.yikama_kurus, 0);
$fn$;

-- Ekran: aralıkların fiyatı (bilet_on_tahsil'in alacağı tutarın aynısı).
create or replace function public.on_tahsil_fiyatlari(p_bilet_id uuid, p_dakikalar integer[])
returns table (dakika integer, kurus integer)
language plpgsql stable security definer set search_path = public as $fn$
declare
  v_b public.biletler;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if coalesce(array_length(p_dakikalar, 1), 0) not between 1 and 12 then
    raise exception 'En çok 12 aralık.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id;
  if not found or v_b.durum <> 'ACIK' then
    raise exception 'Fiyat yalnızca içerideki araç için verilir.';
  end if;
  return query
  select d, public.on_tahsil_aralik(v_b, d)
    from unnest(p_dakikalar) as d
   where d between 1 and 1440
   order by d;
end
$fn$;

-- ------------------------------------------------------ bilet_on_tahsil --
-- Ya p_dakika (Giriş fişi aralığı, sunucuda fiyatlanır: on_tahsil_aralik)
-- ya p_kurus (yazılan fiyat, bütün ücret). Dönen: şimdi alınan tutar
-- (fiyat − Peşin'de ödenen − kullanılan puan).
create or replace function public.bilet_on_tahsil(
  p_bilet_id uuid,
  p_dakika   integer,
  p_kurus    integer,
  p_yontem   public.odeme_yontemi
) returns integer
language plpgsql security definer set search_path = public as $fn$
declare
  v_b       public.biletler;
  v_tutar   integer;
  v_onceden integer;
  v_alinan  integer;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if (p_dakika is null) = (p_kurus is null) then
    raise exception 'Bir süre ya da bir fiyat seçin.';
  end if;
  if p_dakika is not null and p_dakika not between 1 and 1440 then
    raise exception 'Süre 1 dakika ile 24 saat arasında olmalı.';
  end if;
  if p_kurus is not null and p_kurus <= 0 then
    raise exception 'Fiyat sıfırdan büyük olmalı.';
  end if;
  if p_yontem is null then
    raise exception 'Ödeme yöntemi seçin.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.durum <> 'ACIK' then
    raise exception 'Tahsilat al yalnızca içerideki araçta kullanılır.';
  end if;
  if v_b.on_tahsil then
    raise exception 'Bu biletin ödemesi zaten alınmış.';
  end if;
  if v_b.abonman_id is not null or v_b.misafir_kurus = 0 then
    raise exception 'Tahsilat al Abonman ve Misafir bilette kullanılmaz.';
  end if;
  if v_b.iptal_talebi_at is not null or v_b.misafir_talebi_at is not null then
    raise exception 'Bu bilette bekleyen bir istek var; önce o sonuçlanmalı.';
  end if;

  if p_dakika is not null then
    v_tutar := public.on_tahsil_aralik(v_b, p_dakika);
    if coalesce(v_tutar, 0) <= 0 then
      raise exception 'Bu süre için ücret çıkmıyor.';
    end if;
  else
    v_tutar := p_kurus;
  end if;

  -- Peşin'de ödenen ve kullanılan puan düşülür; yalnızca fark alınır.
  v_onceden := coalesce(v_b.pesin_kurus, 0);
  if v_onceden > 0 and v_tutar <= v_onceden then
    raise exception 'Fiyat peşin ödenenden (% ₺) yüksek olmalı.',
      (v_onceden / 100.0)::numeric(12,2);
  end if;
  if v_b.indirim_kurus > 0 and v_tutar <= v_onceden + v_b.indirim_kurus then
    raise exception 'Fiyat kullanılan puandan (% ₺) yüksek olmalı.',
      (v_b.indirim_kurus / 100.0)::numeric(12,2);
  end if;
  v_alinan := v_tutar - v_onceden - v_b.indirim_kurus;

  insert into public.tahsilatlar (
    tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by, aciklama, pesin)
  values ('BILET', p_bilet_id, v_alinan, p_yontem, public.acik_vardiyam(), auth.uid(),
          'Tahsilat alındı', true);

  -- Peşin'in yöntemi kalır (çıkışta biletin yöntemi o olur); her ödemenin
  -- kendi yöntemi tahsilat kaydındadır.
  perform set_config('app.on_tahsil', p_bilet_id::text, true);
  update public.biletler set
    ucret_elle_kurus = v_tutar,
    ucret_elle_sebep = 'Tahsilat alındı',
    pesin_kurus      = v_onceden + v_alinan,
    pesin_yontem     = coalesce(v_b.pesin_yontem, p_yontem),
    on_tahsil        = true
  where id = p_bilet_id;
  perform set_config('app.on_tahsil', '', true);

  -- once_elle / once_sebep: Onay reddi biletin eski elle ücretini buradan
  -- geri koyar (tahsilat_reddet).
  perform public.audit('bilet_on_tahsil', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'kurus', v_tutar, 'alinan', v_alinan,
                       'dakika', p_dakika, 'yazilan', p_kurus is not null, 'yontem', p_yontem,
                       'hesaplanan', public.bilet_ucreti(v_b, now()),
                       'once_elle', v_b.ucret_elle_kurus, 'once_sebep', v_b.ucret_elle_sebep));
  return v_alinan;
end
$fn$;

-- ------------------------------------------------ tahsilat_reddet (094) ---
-- 094'ün gövdesi; 122: reddedilen "Tahsilat alındı" içerideki bileti önceki
-- hâline döndürür: işaret kalkar, peşinden alınan fark düşer (Giriş fişi'nin
-- Peşin'i kalır), elle ücret Tahsilat al'dan önceki değerine döner (Yönetici
-- sonradan başka bir ücret koyduysa o kalır). Tahsilat alınmış bilette
-- Giriş fişi'nin Peşin'i reddedilirse yalnızca o tutar peşinden düşer: işaret
-- ve son ücret kalır, düşen tutar çıkışta alınır.
create or replace function public.tahsilat_reddet(
  p_ids uuid[], p_sebep text default null
) returns integer
language plpgsql security definer set search_path = public as $fn$
declare
  v_r    record;
  v_n    integer := 0;
  v_geri boolean;                                                   -- 122
  v_once jsonb;                                                     -- 122
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici tahsilat reddedebilir.';
  end if;

  for v_r in
    with u as (
      update public.tahsilatlar
         set durum     = 'REDDEDILDI',
             onaylayan = auth.uid(),
             onay_at   = now(),
             onay_notu = nullif(btrim(coalesce(p_sebep, '')), '')
       where id = any (p_ids) and durum = 'BEKLIYOR'
      returning id, tur, tutar_kurus, bilet_id, iptal_of, pesin, aciklama
    )
    select * from u
  loop
    if v_r.tur = 'BILET' and v_r.bilet_id is not null and v_r.iptal_of is null then
      if v_r.pesin then
        -- 122: reddedilen "Tahsilat alındı" mı, eski elle ücret ne idi.
        v_geri := v_r.aciklama is not distinct from 'Tahsilat alındı';
        v_once := null;
        if v_geri then
          select a.detay into v_once from public.audit_log a
           where a.action = 'bilet_on_tahsil' and a.row_id = v_r.bilet_id
           order by a.id desc limit 1;
        end if;
        perform set_config('app.pesin', v_r.bilet_id::text, true);
        perform set_config('app.on_tahsil', v_r.bilet_id::text, true);    -- 122
        update public.biletler
           set pesin_kurus      = case when on_tahsil
                                       then nullif(greatest(pesin_kurus - v_r.tutar_kurus, 0), 0) end,
               pesin_yontem     = case when on_tahsil and pesin_kurus - v_r.tutar_kurus > 0
                                       then pesin_yontem end,
               ucret_elle_kurus = case when v_geri and on_tahsil and ucret_elle_sebep = 'Tahsilat alındı'
                                       then (v_once ->> 'once_elle')::integer else ucret_elle_kurus end,
               ucret_elle_sebep = case when v_geri and on_tahsil and ucret_elle_sebep = 'Tahsilat alındı'
                                       then v_once ->> 'once_sebep' else ucret_elle_sebep end,
               on_tahsil        = on_tahsil and not v_geri
         where id = v_r.bilet_id and durum = 'ACIK';
        perform set_config('app.on_tahsil', '', true);
        perform set_config('app.pesin', '', true);
      end if;
      perform set_config('app.bilet_tahsil', v_r.bilet_id::text, true);
      update public.biletler
         set tahsil_kurus  = greatest(tahsil_kurus - v_r.tutar_kurus, 0),
             odeme_yontemi = case when tahsil_kurus - v_r.tutar_kurus > 0
                                  then case when v_r.pesin then odeme_yontemi
                                            else coalesce(pesin_yontem, odeme_yontemi) end
                             end
       where id = v_r.bilet_id and durum = 'KAPALI' and tahsil_kurus <> 0;
      perform set_config('app.bilet_tahsil', '', true);
    end if;

    perform public.audit('tahsilat_reddet', 'tahsilatlar', v_r.id,
      jsonb_build_object('tur', v_r.tur, 'tutar', v_r.tutar_kurus, 'pesin', v_r.pesin,
                         'sebep', btrim(coalesce(p_sebep, ''))));
    v_n := v_n + 1;
  end loop;

  return v_n;
end
$fn$;

-- ------------------------------------------------------ İçeride listesi --
-- 119'un gövdesi; 122: dönüşün sonuna `on_tahsil` (kartta "Tahsilat alındı").
-- Tahsilat al'ın koyduğu elle ücret bir "Değişim" değildir; Yönetici sonra
-- fiyatı değiştirirse (sebep değişir) yine Değişim olur.
-- Dönüş tipi değiştiği için fonksiyon düşürülüp yeniden kurulur.
drop function if exists public.acik_bilet_ara(text);

create function public.acik_bilet_ara(p_q text default null)
returns table (
  id uuid, plaka text, giris_at timestamptz,
  abonman_id uuid, park_yeri_id uuid, cikis_bekliyor_at timestamptz,
  indirim_kurus integer, puan_kullanilan integer, tarife_id uuid,
  gecikmeli_kayit boolean,
  notu_var boolean, ucret_kurus integer,
  plaka_supheli boolean,
  giris_by uuid, giris_kaynak public.kaynak,
  iptal_talebi boolean,
  iceride_goruldu_at timestamptz,                                  -- 077
  yikama_kurus integer,                                            -- 078
  anlasma_bitis timestamptz,                                       -- 080
  anlasma_fazla_at timestamptz,                                    -- 080
  asim_bekliyor boolean,                                           -- 082
  misafir_kurus integer,                                           -- 098
  degisim boolean,                                                 -- 119
  on_tahsil boolean                                                -- 122
)
language plpgsql stable security definer set search_path = public as $fn$
declare v_q text := public.normalize_plaka(p_q);
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  return query
  select b.id, b.plaka, b.giris_at,
         b.abonman_id, b.park_yeri_id, b.cikis_bekliyor_at,
         b.indirim_kurus, b.puan_kullanilan, b.tarife_id, b.gecikmeli_kayit,
         (b.notlar is not null),
         public.bilet_ucreti(b, now()),                            -- 078
         b.plaka_supheli,
         b.giris_by, b.giris_kaynak,
         (b.iptal_talebi_at is not null),
         b.iceride_goruldu_at,
         b.yikama_kurus,
         b.anlasma_bitis,
         b.anlasma_fazla_at,
         public.bilet_asim_bekliyor(b, now()),                     -- 082
         b.misafir_kurus,                                          -- 098
         (b.otopark_kapali_at is not null or b.anlasma_kurus is not null
          or (b.ucret_elle_kurus is not null                       -- 119
              and not (b.on_tahsil and b.ucret_elle_sebep is not distinct from 'Tahsilat alındı'))),
         b.on_tahsil                                               -- 122
    from public.biletler b
   where b.durum = 'ACIK'
     and (v_q = '' or b.plaka like '%' || v_q || '%'
                   or (length(v_q) >= 3 and right(b.plaka, length(v_q)) = v_q))
   order by
     case when v_q = '' then 2
          when b.plaka = v_q then 0
          when b.plaka like v_q || '%' then 1
          else 2 end,
     b.giris_at desc
   -- Aramasız: hepsi. Yazılı arama: en çok 50.
   limit case when v_q = '' then null else 50 end;
end $fn$;

-- ---------------------------------------------------------------- yetki --
revoke all on function public.acik_bilet_ara(text) from public;
revoke all on function public.acik_bilet_ara(text) from anon, authenticated, service_role;
grant execute on function public.acik_bilet_ara(text) to authenticated;

revoke all on function public.on_tahsil_aralik(public.biletler, integer) from public;
revoke all on function public.on_tahsil_aralik(public.biletler, integer) from anon, authenticated, service_role;

revoke all on function public.on_tahsil_fiyatlari(uuid, integer[]) from public;
revoke all on function public.on_tahsil_fiyatlari(uuid, integer[]) from anon, authenticated, service_role;
grant execute on function public.on_tahsil_fiyatlari(uuid, integer[]) to authenticated;

revoke all on function public.bilet_on_tahsil(uuid, integer, integer, public.odeme_yontemi) from public;
revoke all on function public.bilet_on_tahsil(uuid, integer, integer, public.odeme_yontemi) from anon, authenticated, service_role;
grant execute on function public.bilet_on_tahsil(uuid, integer, integer, public.odeme_yontemi) to authenticated;

revoke all on function public.tahsilat_reddet(uuid[], text) from public;
revoke all on function public.tahsilat_reddet(uuid[], text) from anon, authenticated, service_role;
grant execute on function public.tahsilat_reddet(uuid[], text) to authenticated;

revoke all on function public.biletler_pesin_guard() from public;
revoke all on function public.biletler_pesin_guard() from anon, authenticated, service_role;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  f text;
begin
  foreach f in array array[
    'public.on_tahsil_fiyatlari(uuid, integer[])',
    'public.bilet_on_tahsil(uuid, integer, integer, public.odeme_yontemi)',
    'public.tahsilat_reddet(uuid[], text)',
    'public.acik_bilet_ara(text)'] loop
    if not has_function_privilege('authenticated', f, 'execute')
       or has_function_privilege('anon', f, 'execute')
       or has_function_privilege('service_role', f, 'execute') then
      raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', f;
    end if;
    if not exists (select 1 from pg_proc where oid = f::regprocedure
                    and prosecdef and proconfig @> array['search_path=public']) then
      raise exception 'DOĞRULAMA: % SECURITY DEFINER + search_path=public değil.', f;
    end if;
  end loop;
  if has_function_privilege('authenticated', 'public.on_tahsil_aralik(public.biletler, integer)', 'execute')
     or has_function_privilege('anon', 'public.on_tahsil_aralik(public.biletler, integer)', 'execute')
     or has_function_privilege('service_role', 'public.on_tahsil_aralik(public.biletler, integer)', 'execute') then
    raise exception 'DOĞRULAMA: on_tahsil_aralik kimseye açık olmamalı.';
  end if;
  if has_function_privilege('authenticated', 'public.biletler_pesin_guard()', 'execute')
     or has_function_privilege('anon', 'public.biletler_pesin_guard()', 'execute')
     or has_function_privilege('service_role', 'public.biletler_pesin_guard()', 'execute') then
    raise exception 'DOĞRULAMA: biletler_pesin_guard kimseye açık olmamalı.';
  end if;
  if not exists (select 1 from pg_trigger
                  where tgname = 'biletler_pesin_guard_tg' and tgrelid = 'public.biletler'::regclass) then
    raise exception 'DOĞRULAMA: biletler_pesin_guard_tg tetiği yok.';
  end if;
end
$do$;

commit;
