-- ============================================================================
-- 104  "Sadece çıkış ver" süre aşımı kararı istemez; eski bilet yalnızca abone ve misafirde kendiliğinden kapanır
-- ============================================================================
begin;

-- Sahip 01.12 (35 TN 011, kart 08:10): karttan "Sadece çıkış ver" "Önce süre
-- aşımı için karar verin" diye durdu; aşım paneli de tutarı kartın saatine
-- değil şimdiye göre gösterdi (1 gün 14 sa, 1.000 ₺).
--
-- 1. bilet_kapat_saatli: aşım kararı yalnızca ödemeli çıkışta istenir.
--    Ödemesiz çıkış kameranın kapattığı bilet gibi olur: ilk kademe borç,
--    asim_karar boş; karar ödeme alınırken (bilet_tahsil eskisi gibi
--    reddeder, bilet_asim_karar kapalı bilette çalışır — 082). Gişe
--    (bilet_kapat) ve kart (istisna_cikis) aynı yoldan. Smoke PASS 180.
-- 2. bilet_asim_onizle(bilet, çıkış): açık bilette verilen saat girişle şimdi
--    arasına sıkışır; kapanmış bilette cikis_at. Kullanılan saat bitis_at
--    olarak döner ("Kaldığı süre" o ana kadar). Smoke PASS 181.
-- 3. kamera_eski_bileti_kapat: emin girişte eski açık bilet yalnızca abonman
--    ve misafir biletinde kendiliğinden kapanır ("normal müşteride para
--    kaçar"). Normal bilette null döner; çağıranlar (099 kamera_tek_kapi)
--    zaten 056 gibi GIRISTE_ACIK_BILET kartı yazar ya da giriş kartını
--    insana açık bırakır. Smoke PASS 182.
-- 4. istisna_cikis: GIRISTE_ACIK_BILET kartında Çıkış eski bileti kartın
--    saatinde kapatır ve yeni ziyaretin biletini aynı saatten, kartın
--    kimliği ve fotoğrafıyla açar (sahibin seçimi). Dönüşe yeni_bilet_id
--    eklenir (dönüş türü değiştiği için drop + create + yetki). PASS 183.

do $$
begin
  if to_regprocedure('public.istisna_cikis(uuid, uuid, text, public.odeme_yontemi, boolean, integer, text, public.ucretsiz_sebep, text)') is null
     or not exists (select 1 from information_schema.columns
                     where table_schema = 'public' and table_name = 'biletler'
                       and column_name = 'giris_yakin') then
    raise exception '104: önce 100, 101 ve 102 çalıştırılmalı.';
  end if;
end $$;

-- ------------------------------------------- bilet_kapat_saatli (100) ---
-- 100 gövdesi; "104" yorumlu satır değişti. Aynı imza: yetki korunur.
create or replace function public.bilet_kapat_saatli(
  p_bilet_id             uuid,
  p_cikis                timestamptz,
  p_odeme_yontemi        public.odeme_yontemi,
  p_ucret_override_kurus integer,
  p_sebep                text,
  p_foto                 text,
  p_kaynak               public.kaynak,
  p_tahsil               boolean
) returns table (ucret_kurus integer, indirim_kurus integer, tahsil_kurus integer)
language plpgsql security definer set search_path = public as $fn$
declare
  v_b            public.biletler;
  v_cikis        timestamptz := p_cikis;                           -- 100
  v_hesaplanan   integer;
  v_ucret        integer;
  v_net          integer;
  v_pesin        integer;
  v_kalan        integer;
  v_tahsil       integer;
  v_yontem       public.odeme_yontemi;
  v_vardiya      uuid;
  v_degistirildi boolean := false;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;

  if p_kaynak = 'KAMERA' then
    raise exception 'Çıkış kaynağı KAMERA olamaz.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.durum <> 'ACIK' then
    raise exception 'Bu bilet zaten kapatılmış veya iptal edilmiş.';
  end if;

  -- 100: geleceğe ya da girişten önceye çıkış yazılmaz.
  if v_cikis is null or v_cikis > now() then
    raise exception 'Çıkış saati geçersiz.';
  end if;
  if v_cikis < v_b.giris_at then
    raise exception 'Çıkış saati girişten önce olamaz.';
  end if;

  -- 104: yalnızca ödemeli çıkışta. Ödemesizde bilet_ucreti ilk kademede
  -- durur (karar boş), karar ödeme alınırken verilir.
  if p_tahsil and p_ucret_override_kurus is null
     and public.bilet_asim_bekliyor(v_b, v_cikis) then
    raise exception 'Süre aşımı: önce karar verin.';
  end if;

  v_hesaplanan := public.bilet_ucreti(v_b, v_cikis);
  v_ucret := v_hesaplanan;

  if p_ucret_override_kurus is not null and p_ucret_override_kurus <> v_hesaplanan then
    if p_ucret_override_kurus < 0 then
      raise exception 'Ücret negatif olamaz.';
    end if;
    if coalesce(btrim(p_sebep), '') = '' then
      raise exception 'Ücret değişikliği için sebep zorunludur.';
    end if;
    v_ucret        := p_ucret_override_kurus;
    v_degistirildi := true;
  end if;

  v_pesin := coalesce(v_b.pesin_kurus, 0);                         -- 094
  if v_ucret < v_pesin then
    raise exception 'Peşin ödenen tutarın (% ₺) altında ücretle çıkış verilemez.',
      (v_pesin / 100.0)::numeric(12,2);
  end if;

  if v_b.indirim_kurus > v_ucret then
    raise exception 'Kullanılan puan ücretten fazla. Önce puan kullanımını geri alın.';
  end if;

  v_net   := v_ucret - v_b.indirim_kurus;
  v_kalan := greatest(v_net - v_pesin, 0);                         -- 094

  if p_tahsil then
    if v_kalan > 0 and p_odeme_yontemi is null then
      raise exception 'Ödeme yöntemi zorunludur.';
    end if;
    v_tahsil := v_pesin + v_kalan;
    v_yontem := case when v_kalan > 0 or v_b.pesin_yontem is null
                     then p_odeme_yontemi else v_b.pesin_yontem end;
  else
    if p_odeme_yontemi is not null then
      raise exception 'Ödemesiz çıkışta ödeme yöntemi olmaz.';
    end if;
    v_tahsil := v_pesin;                                           -- 094: peşin alınmıştı
    v_yontem := v_b.pesin_yontem;
  end if;

  v_vardiya := public.acik_vardiyam();

  update public.biletler set
    cikis_at           = v_cikis,
    ucret_kurus        = v_ucret,
    tahsil_kurus       = v_tahsil,
    odeme_yontemi      = v_yontem,
    durum              = 'KAPALI',
    cikis_by           = auth.uid(),
    cikis_kaynak       = p_kaynak,
    cikis_foto         = coalesce(p_foto, v_b.cikis_foto),
    kapatan_vardiya_id = v_vardiya,
    ucret_degistirildi = v_degistirildi,
    ucret_sebep        = case when v_degistirildi then btrim(p_sebep) else v_b.ucret_sebep end
  where id = p_bilet_id;

  if p_tahsil and v_kalan > 0 then
    insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by)
    values ('BILET', p_bilet_id, v_kalan, p_odeme_yontemi, v_vardiya, auth.uid());
  end if;

  if not p_tahsil and v_net - v_pesin > 0 then
    perform public.audit('bilet_odemesiz_cikis', 'biletler', p_bilet_id,
      jsonb_build_object('plaka', v_b.plaka, 'borc', v_net - v_pesin));
  end if;

  if v_degistirildi then
    perform public.audit('bilet_ucret_degisikligi', 'biletler', p_bilet_id,
      jsonb_build_object('hesaplanan', v_hesaplanan, 'uygulanan', v_ucret,
                         'sebep', btrim(p_sebep), 'plaka', v_b.plaka));
    perform public.notify_yonetici('UCRET_DEGISIKLIGI', 'Ücret değiştirildi',
      v_b.plaka || ' — hesaplanan ' || (v_hesaplanan / 100.0)::numeric(12,2)
        || ' ₺, uygulanan ' || (v_ucret / 100.0)::numeric(12,2) || ' ₺',
      '/gise/bilet/' || p_bilet_id);
  end if;

  return query select v_ucret, v_b.indirim_kurus, v_tahsil;
end
$fn$;

revoke all on function public.bilet_kapat_saatli(uuid, timestamptz, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)
  from public, anon, authenticated, service_role;

-- ------------------------------------------- bilet_asim_onizle (097) ---
-- 097 gövdesi; çıkış saati parametresi ve bitis_at yeni (104). Dönüş türü
-- değiştiği için eski tek parametreli sürüm kaldırılır.
drop function if exists public.bilet_asim_onizle(uuid);

create function public.bilet_asim_onizle(p_bilet_id uuid, p_cikis timestamptz default null)
returns table (ilk_kurus integer, tam_kurus integer, bitis_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare
  v_b     public.biletler;
  v_ilk   integer;
  v_tam   integer;
  v_bitis timestamptz;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id;
  if not found or v_b.durum = 'IPTAL'
     or v_b.abonman_id is not null or v_b.anlasma_kurus is not null
     or v_b.misafir_kurus is not null then                             -- 097
    return;
  end if;
  if v_b.durum <> 'ACIK'
     and not (public.is_yonetici()
              or coalesce(v_b.kapatan_vardiya_id = public.acik_vardiyam(), false)) then
    return;
  end if;
  v_ilk := public.ilk_kademe_kurus(v_b.tarife_id);
  if v_ilk is null then
    return;
  end if;
  -- 104: kapanmış bilette cikis_at; açık bilette verilen saat (kartın
  -- saati) girişle şimdi arasına sıkışır, verilmediyse şimdi.
  if v_b.cikis_at is not null then
    v_bitis := v_b.cikis_at;
  else
    v_bitis := greatest(v_b.giris_at, least(coalesce(p_cikis, now()), now()));
  end if;
  v_tam := public.ucret_hesapla(v_b.giris_at, v_bitis, v_b.tarife_id);
  if v_tam <= v_ilk then
    return;
  end if;
  return query select v_ilk, v_tam, v_bitis;
end $$;

revoke all on function public.bilet_asim_onizle(uuid, timestamptz) from public;
revoke all on function public.bilet_asim_onizle(uuid, timestamptz) from anon, authenticated, service_role;
grant execute on function public.bilet_asim_onizle(uuid, timestamptz) to authenticated;

-- ------------------------------------- kamera_eski_bileti_kapat (102) ---
-- 102 gövdesi; "104" yorumlu satırlar yeni. Aynı imza: yetki korunur.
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

  -- 104 (sahip 01.12): yalnızca abonman ve misafir bileti kendiliğinden
  -- kapanır. Normal bilet insana: çağıran kart yazar / kartı açık bırakır.
  if v_b.abonman_id is null and v_b.misafir_kurus is null then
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

-- ----------------------------------------------------- istisna_cikis ---
-- 100 gövdesi; "104" yorumlu satırlar yeni. Dönüşe yeni_bilet_id eklendi.
drop function if exists public.istisna_cikis(uuid, uuid, text, public.odeme_yontemi, boolean, integer, text, public.ucretsiz_sebep, text);

create function public.istisna_cikis(
  p_istisna_id           uuid,
  p_bilet_id             uuid,
  p_plaka                text,
  p_odeme_yontemi        public.odeme_yontemi default null,
  p_tahsil               boolean default true,
  p_ucret_override_kurus integer default null,
  p_sebep                text default null,
  -- "Ücretsiz" (065) karttan: ödemesiz çıkış + aynı işlemde ücretsiz
  -- (078 bilet_ucretsiz_cikis'in kapalı bilet yolu). Biri yarım kalmaz.
  p_ucretsiz_sebep       public.ucretsiz_sebep default null,
  p_ucretsiz_not         text default null
) returns table (ucret_kurus integer, indirim_kurus integer, tahsil_kurus integer,
                 yeni_bilet_id uuid)                                     -- 104
language plpgsql security definer set search_path = public as $fn$
declare
  v_ist  public.istisnalar;
  v_d    record;
  v_s    record;
  v_yeni uuid;                                                           -- 104
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;

  -- Kart kilidi: aynı karta iki dokunuş sırayla; ikincisi "zaten çözülmüş".
  select * into v_ist from public.istisnalar i where i.id = p_istisna_id for update;
  if not found then
    raise exception 'Kayıt bulunamadı.';
  end if;
  select * into v_d from public.istisna_cikis_denetle(v_ist, p_plaka);
  if v_d.o_hata is not null then
    raise exception '%', v_d.o_hata;
  end if;
  if (v_d.o_bilet).id is distinct from p_bilet_id then
    raise exception 'Bu plakayla içeride bilet bulunamadı. Doğru yazdığınızdan emin olun.';
  end if;

  if p_ucretsiz_sebep is not null then
    if p_tahsil or p_odeme_yontemi is not null or p_ucret_override_kurus is not null then
      raise exception 'Ücretsiz çıkışta ödeme ve ücret değişikliği olmaz.';
    end if;
    if coalesce(btrim(p_ucretsiz_not), '') = '' then
      raise exception 'Not zorunludur.';
    end if;
  end if;

  select * into v_s from public.bilet_kapat_saatli(p_bilet_id, v_d.o_cikis, p_odeme_yontemi,
    p_ucret_override_kurus, p_sebep, null, 'MOBIL', p_tahsil) s;

  if p_ucretsiz_sebep is not null then
    perform public.bilet_ucretsiz_cikis(p_bilet_id, p_ucretsiz_sebep, p_ucretsiz_not);
    select b.ucret_kurus, b.indirim_kurus, b.tahsil_kurus into v_s
      from public.biletler b where b.id = p_bilet_id;
  end if;

  -- 104: "Giren aracın eski bileti açık" — araç şimdi içeride. Yeni
  -- ziyaretin bileti kartın saatinden, kartın kimliği ve fotoğrafıyla
  -- açılır (istisna_bilet_ac 056 gibi: MOBIL açılır, sonra tarihlenir).
  -- O kimlikle bilet zaten varsa (kamera tekrarı) yenisi açılmaz.
  if v_ist.tur::text = 'GIRISTE_ACIK_BILET' then
    if v_ist.islem_id is not null then
      select b.id into v_yeni from public.biletler b
       where b.islem_id = v_ist.islem_id and b.durum = 'ACIK';
    end if;
    if v_yeni is null
       and not exists (select 1 from public.biletler b where b.islem_id = v_ist.islem_id) then
      v_yeni := public.bilet_ac((v_d.o_bilet).plaka, coalesce(v_ist.islem_id, gen_random_uuid()),
                                'MOBIL', null, v_ist.foto_path);
      if v_yeni is null then
        raise exception 'Yeni bilet açılamadı.';
      end if;
      update public.biletler
         set giris_at        = v_d.o_cikis,
             kaynak_zaman    = v_d.o_cikis,
             gecikmeli_kayit = (v_d.o_cikis < now() - interval '2 minutes'),
             giris_yakin     = coalesce(giris_yakin, v_ist.yakin_path),
             notlar          = left(concat_ws(' · ', 'Kamera: eski bileti açıkken girdi (kart)',
                                              nullif(btrim(coalesce(notlar, '')), '')), 500)
       where id = v_yeni and durum = 'ACIK';
      perform public.audit('istisna_bilet_acildi', 'biletler', v_yeni,
        jsonb_build_object('istisna_id', p_istisna_id, 'plaka', (v_d.o_bilet).plaka,
                           'giris_at', v_d.o_cikis, 'eski_bilet', p_bilet_id));
    end if;
  end if;

  update public.istisnalar
     set cozuldu_by = auth.uid(), cozuldu_at = now(), kapatildi = false,
         cozum_notu = 'Çıkış ' || to_char(v_d.o_cikis at time zone 'Europe/Istanbul', 'HH24:MI')
                      || ' (kartın saati): ' || (v_d.o_bilet).plaka
                      || case when v_yeni is not null then '; yeni bilet açıldı' else '' end  -- 104
   where id = p_istisna_id;

  perform public.audit('istisna_cikis', 'biletler', p_bilet_id,
    jsonb_build_object('istisna_id', p_istisna_id, 'plaka', (v_d.o_bilet).plaka,
                       'cikis_at', v_d.o_cikis, 'tahsil', p_tahsil,
                       'yeni_bilet', v_yeni));                                         -- 104

  return query select v_s.ucret_kurus, v_s.indirim_kurus, v_s.tahsil_kurus, v_yeni;
end
$fn$;

revoke all on function public.istisna_cikis(uuid, uuid, text, public.odeme_yontemi, boolean, integer, text, public.ucretsiz_sebep, text)
  from public, anon, authenticated, service_role;
grant execute on function public.istisna_cikis(uuid, uuid, text, public.odeme_yontemi, boolean, integer, text, public.ucretsiz_sebep, text)
  to authenticated;

-- ------------------------------------------------------------ doğrulama ---
do $$
declare
  v_txt text;
begin
  foreach v_txt in array array[
    'public.istisna_cikis(uuid, uuid, text, public.odeme_yontemi, boolean, integer, text, public.ucretsiz_sebep, text)',
    'public.bilet_asim_onizle(uuid, timestamptz)'] loop
    if not has_function_privilege('authenticated', v_txt, 'execute') then
      raise exception '104: % authenticated rolüne kapalı', v_txt;
    end if;
    if has_function_privilege('anon', v_txt, 'execute')
       or has_function_privilege('service_role', v_txt, 'execute') then
      raise exception '104: % anon / service_role rolüne açık', v_txt;
    end if;
  end loop;
  foreach v_txt in array array[
    'public.bilet_kapat_saatli(uuid, timestamptz, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)',
    'public.kamera_eski_bileti_kapat(uuid, timestamptz)'] loop
    if has_function_privilege('anon', v_txt, 'execute')
       or has_function_privilege('authenticated', v_txt, 'execute')
       or has_function_privilege('service_role', v_txt, 'execute') then
      raise exception '104: % istemciye açık', v_txt;
    end if;
  end loop;
  if to_regprocedure('public.bilet_asim_onizle(uuid)') is not null then
    raise exception '104: eski bilet_asim_onizle(uuid) kaldı';
  end if;
  if position('104 (sahip 01.12)' in (select prosrc from pg_proc
       where oid = 'public.kamera_eski_bileti_kapat(uuid, timestamptz)'::regprocedure)) = 0 then
    raise exception '104: kamera_eski_bileti_kapat 104 gövdesinde değil';
  end if;
end $$;

commit;
