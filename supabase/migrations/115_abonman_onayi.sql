-- ============================================================================
-- 115  Abonman onayı, plaka değişikliği, içerideki biletin abonmana geçmesi
-- ============================================================================

begin;

-- Sahip 03.12:
--   · Yeni abonman onaylanmadan sayılmaz. Beklerken listede "Onay bekliyor".
--     Personel'in eklediği abonman BEKLIYOR yazılır; Yönetici'ninki hemen
--     AKTIF (108–114 deseni; benim kararım). Onay ve ret Finans › Onay ›
--     Abone'de.
--   · Bekleyen abonmanın aracı onaya kadar normal öder: bilet_ac ve
--     abonman_gecerli_mi zaten yalnızca AKTIF arar, değişiklik gerekmez.
--     Gece işi (025/083) yalnızca AKTIF'e dokunur. Bekleyen abonman tahsil
--     edilmez, uzatılmaz.
--   · Onay, abonmanın bekleyen ödemelerini de onaylar; ret abonmanı iptal
--     eder ve ödemelerini reddeder (tek karar; benim kararım).
--   · Düzenle'de plaka değişir — yalnızca Yönetici (abonman_plaka_degistir).
--   · Onaylanınca, ya da AKTIF abonmanın plakası değişince, o plakanın
--     İÇERİDEKİ bileti abonmana geçer (yalnızca araç içerideyken; kapanmış
--     ziyaret değişmez). Plaka değişince eski plakanın bu abonmana bağlı
--     içerideki bileti çözülür (yanlış plaka hiç abone değildi). Peşin ya da
--     puan kullanılmış, ödemesi alınmış bilet bağlanmaz: para sessizce
--     bedavaya dönmesin (benim kararlarım). Yenileme (DOLDU → AKTIF)
--     bilerek dışarıda.
--
-- Yeni enum değerleri bu işlemde YALNIZCA tanımlanır; literal'leri yalnızca
-- PL/pgSQL gövdelerinde geçer (050 / 112 deseni).
alter type public.abonman_durum add value if not exists 'BEKLIYOR';
alter type public.bildirim_tur  add value if not exists 'ABONMAN_KARAR';

do $$
begin
  if to_regprocedure('public.cikis_duzelt_onayla(uuid)') is null then
    raise exception '115: 114 koşulmamış — cikis_duzelt_onayla yok';
  end if;
end $$;

-- ---------------------------------------------------------------- şema ----
-- Kararı veren, anı ve sonucu. Yönetici'nin eklediği abonmanda boş kalır
-- (onay istemedi). onay_karar ayrı sütun: onaylanıp sonra iptal edilen
-- abonman da IPTAL olur, ret ile karışmasın (Onay › Abone geçmişi).
alter table public.abonmanlar
  add column if not exists onaylayan  uuid references public.profiles(id) on delete set null,
  add column if not exists onay_at    timestamptz,
  add column if not exists onay_karar text,
  add column if not exists ret_sebep  text;

alter table public.abonmanlar drop constraint if exists abonmanlar_onay_karar_ck;
alter table public.abonmanlar add constraint abonmanlar_onay_karar_ck
  check (onay_karar is null or onay_karar in ('ONAYLANDI', 'REDDEDILDI'));
alter table public.abonmanlar drop constraint if exists abonmanlar_ret_sebep_ck;
alter table public.abonmanlar add constraint abonmanlar_ret_sebep_ck
  check (ret_sebep is null or char_length(ret_sebep) <= 200);

-- ------------------------------------------------------- abonman_ekle -----
-- 062'nin gövdesi; "115" yorumlu satırlar değişti. Aynı imza: yetki korunur.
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
      (case when v_onayli then 'AKTIF' else 'BEKLIYOR' end)::public.abonman_durum,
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
                       'onay_bekliyor', not v_onayli));   -- 115

  v_ek := case
            when p_yenileme_gunu % 10 = 0 then case p_yenileme_gunu when 20 then 'si' else 'u' end
            else (array['i','si','ü','ü','i','sı','si','i','u'])[p_yenileme_gunu % 10]
          end;
  select coalesce(nullif(btrim(p.ad_soyad), ''), 'Bir personel') into v_ekleyen
    from public.profiles p where p.id = auth.uid();

  -- 115: bekleyen abonman Onay › Abone'ye götürür.
  perform public.notify_yonetici('YENI_ABONMAN',
    case when v_onayli then 'Yeni abonman' else 'Yeni abonman onay bekliyor' end,
    coalesce(v_ekleyen, 'Bir personel') || ' yeni abonman ekledi: ' || v_plaka
      || ' · ' || (p_ucret_kurus / 100.0)::numeric(12,2) || ' ₺ · ayın '
      || p_yenileme_gunu || '''' || v_ek
      || case when v_tutar > 0 then '' else ' · ödeme alınmadı' end,
    case when v_onayli then '/abonman/' || v_id else '/finans/onay?bolum=abone' end);

  return v_id;
end
$fn$;

-- ------------------------------------------------------ abonman_tahsil -----
-- 062'nin gövdesi; tek fark bekleyen abonmanın reddi (115).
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
  v_bugun   date := (now() at time zone 'Europe/Istanbul')::date;
  v_gun     integer;
  v_bas     date;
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
    if v_a.durum = 'AKTIF' and v_a.bitis >= v_bugun then
      v_bas := v_a.baslangic;
      v_bit := public.abonman_sonraki_yenileme(v_gun, v_a.bitis);
    else
      v_bas := v_bugun;
      v_bit := public.abonman_sonraki_yenileme(v_gun, v_bugun);
    end if;
    begin
      update public.abonmanlar
         set baslangic = v_bas, bitis = v_bit, durum = 'AKTIF', yenileme_gunu = v_gun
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

-- -------------------------------------------- içerideki bilet (tetik) -----
-- Hangi yoldan olursa olsun (onay, Yönetici'nin eklemesi, plaka değişikliği,
-- Yönetici'nin doğrudan düzenlemesi) aynı kural. Açık bilette
-- biletler_immutable_guard abonman_id'ye karışmaz (ACIK serbest).
create or replace function public.abonman_bilet_bagla()
returns trigger
language plpgsql security definer set search_path = public as $fn$
declare
  v_bugun date := (now() at time zone 'Europe/Istanbul')::date;
  v_r     record;
begin
  -- Plaka değişti: eski plakanın bu abonmana bağlı içerideki bileti çözülür.
  if tg_op = 'UPDATE' and new.plaka is distinct from old.plaka then
    for v_r in
      update public.biletler b
         set abonman_id = null
       where b.abonman_id = new.id and b.durum = 'ACIK' and b.plaka = old.plaka
      returning b.id, b.plaka
    loop
      perform public.audit('bilet_abonmandan_cozuldu', 'biletler', v_r.id,
        jsonb_build_object('abonman', new.id, 'plaka', v_r.plaka, 'yeni_plaka', new.plaka));
    end loop;
  end if;

  if new.durum::text <> 'AKTIF' or v_bugun not between new.baslangic and new.bitis then
    return null;
  end if;
  if tg_op = 'UPDATE' then
    -- Yalnızca onay (BEKLIYOR → AKTIF) ya da AKTIF'te plaka değişikliği.
    -- Yenileme (DOLDU → AKTIF) bilerek dışarıda.
    if old.durum::text = 'AKTIF' and new.plaka is not distinct from old.plaka then
      return null;
    end if;
    if old.durum::text not in ('AKTIF', 'BEKLIYOR') then
      return null;
    end if;
  end if;

  for v_r in
    update public.biletler b
       set abonman_id = new.id
     where b.plaka = new.plaka and b.durum = 'ACIK' and b.abonman_id is null
       and b.pesin_kurus is null
       and coalesce(b.indirim_kurus, 0) = 0
       and coalesce(b.tahsil_kurus, 0) = 0
    returning b.id, b.plaka
  loop
    perform public.audit('bilet_abonmana_baglandi', 'biletler', v_r.id,
      jsonb_build_object('abonman', new.id, 'plaka', v_r.plaka,
                         'sebep', case when tg_op = 'INSERT' then 'ekleme'
                                       when old.durum::text = 'BEKLIYOR' then 'onay'
                                       else 'plaka' end));
  end loop;
  return null;
end
$fn$;

drop trigger if exists abonman_bilet_bagla_tg on public.abonmanlar;
create trigger abonman_bilet_bagla_tg
  after insert or update of durum, plaka on public.abonmanlar
  for each row execute function public.abonman_bilet_bagla();

-- ------------------------------------------------------ abonman_onayla -----
create or replace function public.abonman_onayla(p_id uuid)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_a   public.abonmanlar;
  v_ids uuid[];
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici abonmana karar verebilir.';
  end if;
  select * into v_a from public.abonmanlar where id = p_id for update;
  if not found then
    raise exception 'Abonman bulunamadı.';
  end if;
  if v_a.durum::text <> 'BEKLIYOR' then
    raise exception 'Bu abonman onay bekleyen bir abonman değil.';
  end if;

  update public.abonmanlar
     set durum = 'AKTIF', onaylayan = auth.uid(), onay_at = now(), onay_karar = 'ONAYLANDI'
   where id = p_id;

  select array_agg(t.id) into v_ids
    from public.tahsilatlar t
   where t.abonman_id = p_id and t.durum = 'BEKLIYOR' and t.iptal_of is null;
  if v_ids is not null then
    perform public.tahsilat_onayla(v_ids);
  end if;

  perform public.audit('abonman_onay', 'abonmanlar', p_id,
    jsonb_build_object('plaka', v_a.plaka, 'ekleyen', v_a.olusturan,
                       'odemeler', coalesce(cardinality(v_ids), 0)));

  if v_a.olusturan is not null then
    perform public.notify_kisi(v_a.olusturan, 'ABONMAN_KARAR', 'Abonman onaylandı',
      v_a.plaka || ' — abonman onaylandı.', '/abonman/' || p_id::text);
  end if;
end
$fn$;

-- ------------------------------------------------------ abonman_reddet -----
create or replace function public.abonman_reddet(p_id uuid, p_sebep text)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_a     public.abonmanlar;
  v_ids   uuid[];
  v_sebep text := nullif(btrim(coalesce(p_sebep, '')), '');
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici abonmana karar verebilir.';
  end if;
  if char_length(v_sebep) > 200 then
    raise exception 'Sebep en çok 200 karakter olabilir.';
  end if;
  select * into v_a from public.abonmanlar where id = p_id for update;
  if not found then
    raise exception 'Abonman bulunamadı.';
  end if;
  if v_a.durum::text <> 'BEKLIYOR' then
    raise exception 'Bu abonman onay bekleyen bir abonman değil.';
  end if;

  update public.abonmanlar
     set durum = 'IPTAL', onaylayan = auth.uid(), onay_at = now(),
         onay_karar = 'REDDEDILDI', ret_sebep = v_sebep
   where id = p_id;

  select array_agg(t.id) into v_ids
    from public.tahsilatlar t
   where t.abonman_id = p_id and t.durum = 'BEKLIYOR' and t.iptal_of is null;
  if v_ids is not null then
    perform public.tahsilat_reddet(v_ids, coalesce(v_sebep, 'Abonman reddedildi'));
  end if;

  perform public.audit('abonman_ret', 'abonmanlar', p_id,
    jsonb_build_object('plaka', v_a.plaka, 'ekleyen', v_a.olusturan,
                       'ret_sebep', v_sebep, 'odemeler', coalesce(cardinality(v_ids), 0)));

  if v_a.olusturan is not null then
    perform public.notify_kisi(v_a.olusturan, 'ABONMAN_KARAR', 'Abonman reddedildi',
      v_a.plaka || ' — ' || coalesce(v_sebep, 'abonman reddedildi.'),
      '/abonman/' || p_id::text);
  end if;
end
$fn$;

-- ---------------------------------------------- abonman_plaka_degistir -----
create or replace function public.abonman_plaka_degistir(p_id uuid, p_plaka text)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_a     public.abonmanlar;
  v_plaka text := public.normalize_plaka(p_plaka);
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici abonmanın plakasını değiştirebilir.';
  end if;
  if v_plaka is null or v_plaka !~ '^[A-Z0-9]{2,15}$' then
    raise exception 'Geçerli bir plaka girin.';
  end if;
  select * into v_a from public.abonmanlar where id = p_id for update;
  if not found then
    raise exception 'Abonman bulunamadı.';
  end if;
  if v_a.durum = 'IPTAL' then
    raise exception 'İptal edilmiş abonmanın plakası değiştirilemez.';
  end if;
  if v_a.plaka = v_plaka then
    return;
  end if;

  begin
    update public.abonmanlar set plaka = v_plaka where id = p_id;
  exception when exclusion_violation then
    raise exception 'Bu plakanın bu dönemde başka bir abonmanı var.';
  end;

  perform public.audit('abonman_plaka_degistir', 'abonmanlar', p_id,
    jsonb_build_object('eski', v_a.plaka, 'yeni', v_plaka));
end
$fn$;

-- ---------------------------------------------------------------- yetki ----
revoke all on function public.abonman_bilet_bagla() from public;
revoke all on function public.abonman_bilet_bagla() from anon, authenticated, service_role;

revoke all on function public.abonman_onayla(uuid) from public;
revoke all on function public.abonman_onayla(uuid) from anon, authenticated, service_role;
grant execute on function public.abonman_onayla(uuid) to authenticated;

revoke all on function public.abonman_reddet(uuid, text) from public;
revoke all on function public.abonman_reddet(uuid, text) from anon, authenticated, service_role;
grant execute on function public.abonman_reddet(uuid, text) to authenticated;

revoke all on function public.abonman_plaka_degistir(uuid, text) from public;
revoke all on function public.abonman_plaka_degistir(uuid, text) from anon, authenticated, service_role;
grant execute on function public.abonman_plaka_degistir(uuid, text) to authenticated;

-- create or replace yetkileri korur; yine de 062'nin kuralı yeniden yazılır.
revoke all on function public.abonman_ekle(text, text, text, integer, integer, uuid, text, integer, public.odeme_yontemi)
  from public, anon, authenticated, service_role;
grant execute on function public.abonman_ekle(text, text, text, integer, integer, uuid, text, integer, public.odeme_yontemi)
  to authenticated;
revoke all on function public.abonman_tahsil(uuid, public.odeme_yontemi, integer, boolean)
  from public, anon, authenticated, service_role;
grant execute on function public.abonman_tahsil(uuid, public.odeme_yontemi, integer, boolean)
  to authenticated;

-- ---------------------------------------------------------- doğrulama -----
do $do$
declare
  v_fn text;
begin
  foreach v_fn in array array[
    'public.abonman_ekle(text, text, text, integer, integer, uuid, text, integer, public.odeme_yontemi)',
    'public.abonman_tahsil(uuid, public.odeme_yontemi, integer, boolean)',
    'public.abonman_onayla(uuid)',
    'public.abonman_reddet(uuid, text)',
    'public.abonman_plaka_degistir(uuid, text)'] loop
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
  if has_function_privilege('authenticated', 'public.abonman_bilet_bagla()', 'execute')
     or has_function_privilege('anon', 'public.abonman_bilet_bagla()', 'execute')
     or has_function_privilege('service_role', 'public.abonman_bilet_bagla()', 'execute') then
    raise exception 'DOĞRULAMA: abonman_bilet_bagla kimseye açık olmamalı.';
  end if;
  if not exists (select 1 from pg_trigger
                  where tgname = 'abonman_bilet_bagla_tg'
                    and tgrelid = 'public.abonmanlar'::regclass) then
    raise exception 'DOĞRULAMA: abonman_bilet_bagla_tg tetiği yok.';
  end if;
end
$do$;

commit;
