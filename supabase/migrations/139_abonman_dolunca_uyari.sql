-- ============================================================================
-- 139  Süresi dolan abonman abonman kalır; ekranlar yalnızca uyarır
-- ============================================================================

begin;

-- Sahip 30.12: gece işi süresi dolan abonmanı DOLDU yapmasın, uygulama yalnızca
-- uyarsın. Artık bir abonmanı bitiren tek şey "Abonmanı iptal et"tir:
--   * run_gunluk_bakim: DOLDU adımı kalkar (bitiş bildirimleri 083 aynen kalır).
--   * bilet_ac, abonman_gecerli_mi, abonman_bilet_bagla: bitiş tarihine bakmaz;
--     AKTIF ve başlamış abonman ücretsiz girer (yıkaması yine alınır, 078).
--   * abonman_tahsil: her ödeme ESKİ BİTİŞTEN bir ay. İki ay geciken iki kez
--     öder; ücretsiz park edilen ay kaybolmaz. 136'nın abonman_tam_ay ayarının
--     bu kuralda yeri yok: sütun kalır, hiçbir şey okumaz.
--   * Plaka başına tek abonman (İPTAL hariç). 001'in kuralı yalnızca çakışan
--     dönemleri engelliyordu; dolmuş abonman da yaşadığı için yetmez.
--   * DOLDU yazılamaz: Çöp'ten dönen eski satır da AKTIF olur (tarihi aynı).
-- İstemcide aynısı: src/lib/abonman.ts, src/features/abonman/doldu.ts.

-- ------------------------------------------------- plaka başına bir tane --
do $do$
declare v_p text;
begin
  select string_agg(x.plaka, ', ' order by x.plaka) into v_p
    from (select a.plaka from public.abonmanlar a where a.durum <> 'IPTAL'
           group by a.plaka having count(*) > 1) x;
  if v_p is not null then
    raise exception '139: aynı plakada birden çok abonman var, hiçbir şey değişmedi. Fazlasını iptal edin: %', v_p;
  end if;
end
$do$;

alter table public.abonmanlar drop constraint if exists abonmanlar_plaka_donem_ex;
alter table public.abonmanlar drop constraint if exists abonmanlar_plaka_tek_ex;
-- unique index değil dışlama kısıtı: abonman_ekle, _tahsil ve _plaka_degistir
-- exclusion_violation yakalıyor ve Türkçe cümleyi onlar söylüyor.
alter table public.abonmanlar
  add constraint abonmanlar_plaka_tek_ex
  exclude using btree (plaka with =) where (durum <> 'IPTAL');

-- ------------------------------------------------------- DOLDU yazılamaz --
create or replace function public.abonman_doldu_yok()
returns trigger
language plpgsql set search_path = public as $fn$
begin
  new.durum := 'AKTIF';
  return new;
end
$fn$;
revoke all on function public.abonman_doldu_yok() from public, anon, authenticated, service_role;

drop trigger if exists abonman_doldu_yok_tg on public.abonmanlar;
create trigger abonman_doldu_yok_tg
  before insert or update of durum on public.abonmanlar
  for each row when (new.durum = 'DOLDU') execute function public.abonman_doldu_yok();

update public.abonmanlar set durum = 'AKTIF' where durum = 'DOLDU';

-- ---------------------------------------------------- tek satırlık yamalar --
-- Uzun gövdeler kopyalanmaz: canlıdaki gövdede yalnızca kural değişir, yetkiler
-- ve gerisi aynen kalır. Beklenen satır bir kez bulunamazsa hiçbir şey değişmez.
do $do$
declare
  v_r   record;
  v_def text;
begin
  for v_r in
    select * from (values
      ('public.bilet_ac(text, uuid, public.kaynak, timestamptz, text, uuid, jsonb, text, text, text, text)',
       $q$\(now\(\) at time zone 'Europe/Istanbul'\)::date between a\.baslangic and a\.bitis$q$,
       $q$a.baslangic <= (now() at time zone 'Europe/Istanbul')::date   /* 139 */$q$),
      ('public.abonman_gecerli_mi(text)',
       $q$\(now\(\) at time zone 'Europe/Istanbul'\)::date between a\.baslangic and a\.bitis$q$,
       $q$a.baslangic <= (now() at time zone 'Europe/Istanbul')::date   /* 139 */$q$),
      ('public.abonman_bilet_bagla()',
       $q$v_bugun not between new\.baslangic and new\.bitis$q$,
       $q$v_bugun < new.baslangic /* 139 */$q$),
      ('public.run_gunluk_bakim()',
       $q$update public\.abonmanlar\s+set durum = 'DOLDU'\s+where durum = 'AKTIF' and bitis < v_bugun;$q$,
       $q$/* 139: süresi dolan abonman AKTIF kalır, ekranlar uyarır. */$q$),
      -- Yerine yenisi eklenmiş abonman Çöp'ten dönerken Türkçe cümle.
      ('public.cop_geri_al(uuid)',
       $q$when unique_violation then(\s+raise exception 'Bu kayıt zaten geri alınmış)$q$,
       $q$when unique_violation or exclusion_violation then   /* 139 */\1$q$)
    ) x(fn, eski, yeni)
  loop
    v_def := pg_get_functiondef(v_r.fn::regprocedure);
    continue when position('/* 139' in v_def) > 0;   -- dosya ikinci kez çalıştı
    if (select count(*) from regexp_matches(v_def, v_r.eski, 'g')) <> 1 then
      raise exception '139: % beklenen kuralı içermiyor, hiçbir şey değişmedi', v_r.fn;
    end if;
    execute regexp_replace(v_def, v_r.eski, v_r.yeni);
  end loop;
end
$do$;

-- ------------------------------------------------------------- tahsilat ---
comment on column public.otopark_ayarlari.abonman_tam_ay is
  '136, 139''dan beri kullanılmıyor: her ödeme eski bitişten bir ay ekler.';

-- Gövde 136'dan; tek fark dönem hesabı.
create or replace function public.abonman_tahsil(
  p_abonman_id  uuid,
  p_yontem      public.odeme_yontemi,
  p_tutar_kurus integer default null,
  p_yenile      boolean default false
) returns uuid
language plpgsql security definer set search_path = public as $fn$
declare
  v_a       public.abonmanlar;
  v_tutar   integer;
  v_vardiya uuid;
  v_id      uuid;
  v_gun     integer;
  v_bit     date;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;

  v_vardiya := public.acik_vardiyam();
  if not public.is_yonetici() and v_vardiya is null then
    raise exception 'Önce vardiya açın — ödeme kasaya yazılır.';
  end if;

  select * into v_a from public.abonmanlar where id = p_abonman_id for update;
  if not found then
    raise exception 'Abonman bulunamadı.';
  end if;
  if v_a.durum = 'IPTAL' then
    raise exception 'İptal edilmiş abonman tahsil edilemez.';
  end if;
  if v_a.durum::text = 'BEKLIYOR' then   -- 115
    raise exception 'Abonman onay bekliyor; Yönetici onaylayınca tahsil edilir.';
  end if;

  v_tutar := coalesce(p_tutar_kurus, v_a.ucret_kurus);
  if v_tutar is null or v_tutar <= 0 then
    raise exception 'Tahsilat tutarı sıfırdan büyük olmalı.';
  end if;
  if p_yontem is null then
    raise exception 'Ödeme yöntemi zorunludur.';
  end if;

  insert into public.tahsilatlar (tur, abonman_id, tutar_kurus, yontem, vardiya_id, created_by, aciklama)
  values ('ABONMAN', p_abonman_id, v_tutar, p_yontem, v_vardiya, auth.uid(), v_a.plaka)
  returning id into v_id;

  if p_yenile then
    v_gun := coalesce(v_a.yenileme_gunu, extract(day from v_a.bitis)::integer);
    -- 139: dolmuş ya da süren, hep eski bitişten bir ay; başlangıç korunur.
    v_bit := public.abonman_sonraki_yenileme(v_gun, v_a.bitis);
    begin
      update public.abonmanlar
         set bitis = v_bit, durum = 'AKTIF', yenileme_gunu = v_gun
       where id = p_abonman_id;
    exception when exclusion_violation then
      raise exception 'Bu plakanın bu dönemde başka bir abonmanı var.';
    end;
  end if;

  perform public.audit('abonman_tahsil', 'abonmanlar', p_abonman_id,
    jsonb_build_object('tutar', v_tutar, 'yontem', p_yontem, 'vardiya', v_vardiya,
                       'yenile', p_yenile, 'eski_bitis', v_a.bitis,
                       'yeni_bitis', coalesce(v_bit, v_a.bitis)));
  return v_id;
end
$fn$;

revoke all on function public.abonman_tahsil(uuid, public.odeme_yontemi, integer, boolean)
  from public, anon, authenticated, service_role;
grant execute on function public.abonman_tahsil(uuid, public.odeme_yontemi, integer, boolean)
  to authenticated;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  v_fn text := 'public.abonman_tahsil(uuid, public.odeme_yontemi, integer, boolean)';
begin
  if not has_function_privilege('authenticated', v_fn, 'execute')
     or has_function_privilege('anon', v_fn, 'execute')
     or has_function_privilege('service_role', v_fn, 'execute') then
    raise exception '139: % yalnızca authenticated''a açık olmalı.', v_fn;
  end if;
  if has_function_privilege('anon', 'public.abonman_doldu_yok()', 'execute')
     or has_function_privilege('authenticated', 'public.abonman_doldu_yok()', 'execute')
     or has_function_privilege('authenticated', 'public.run_gunluk_bakim()', 'execute')
     or has_function_privilege('authenticated', 'public.abonman_bilet_bagla()', 'execute')
     or has_function_privilege('anon', 'public.abonman_gecerli_mi(text)', 'execute')
     or not has_function_privilege('authenticated', 'public.abonman_gecerli_mi(text)', 'execute') then
    raise exception '139: fonksiyon yetkileri değişmiş.';
  end if;
  if exists (select 1 from public.abonmanlar where durum = 'DOLDU') then
    raise exception '139: DOLDU satır kaldı.';
  end if;
end
$do$;

commit;
