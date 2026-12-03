-- ============================================================================
-- 112  Elle ücret isteği (Yönetici onayı)
-- ============================================================================

begin;

-- Sahip 03.12: Personel Tahsilat › Değiştir'de ücreti artık kendisi
-- değiştiremez; "Make it a request": istediği ücret "Sorunlu olaylar ›
-- Ücret değişikliği"ne düşer ve Yönetici onayını bekler (109 / 111 deseni).
--   · Personel'in isteği bileti değiştirmez: onay gelene kadar tam ücret.
--   · Yönetici onaylarsa ücret biletin ONAYLI ELLE ÜCRETİ olur
--     (ucret_elle_kurus): bütün ücret odur, üstüne hiçbir şey eklenmez
--     (Değiştir'deki ücret de bugün böyle bütün ücrettir). Çıkışta bilet bu
--     ücretle kapanır, "ücret elle değiştirildi" izi ve sebebiyle.
--   · Onaylı elle ücret dururken hizmetler (oto yıkama, Büyük araç,
--     anlaşma, misafir, otopark ücreti) değiştirilemez: önce elle ücret
--     kaldırılır. Böylece onaylanan toplam hep doğru kalır (benim kararım).
--   · Kaldırmak onay istemez (ücreti tarifeye geri döndürür).
--   · Yönetici'nin Tahsilat'taki elle ücreti eskisi gibi çıkışta uygulanır;
--     bilet_kapat_saatli artık Personel'den elle ücret kabul etmez (kart
--     çıkışı istisna_cikis de buradan geçer).
--   · İstek, bugün reddedilecek bir ücreti kabul etmez: uygulama bir alt
--     işlemde gerçekten denenir ve geri alınır (111'in deseni).
--
-- Yeni bildirim türleri bu işlemde YALNIZCA tanımlanır; literal'leri yalnızca
-- PL/pgSQL gövdelerinde geçer (050'nin deseni).
alter type public.bildirim_tur add value if not exists 'UCRET_TALEBI';
alter type public.bildirim_tur add value if not exists 'UCRET_KARAR';

do $$
begin
  if to_regprocedure('public.bilet_anlasma_onayla(uuid)') is null then
    raise exception '112: 111 koşulmamış — bilet_anlasma_onayla yok';
  end if;
end $$;

-- ---------------------------------------------------------------- şema ----
alter table public.biletler
  add column if not exists ucret_talebi_at    timestamptz,
  add column if not exists ucret_talebi_by    uuid references public.profiles(id) on delete set null,
  add column if not exists ucret_talebi_kurus integer
    check (ucret_talebi_kurus is null or ucret_talebi_kurus >= 0),
  add column if not exists ucret_talebi_sebep text
    check (ucret_talebi_sebep is null or char_length(ucret_talebi_sebep) between 1 and 200),
  add column if not exists ucret_elle_kurus   integer
    check (ucret_elle_kurus is null or ucret_elle_kurus >= 0),
  add column if not exists ucret_elle_sebep   text
    check (ucret_elle_sebep is null or char_length(ucret_elle_sebep) between 1 and 200);

-- "Sorunlu olaylar"ın bekleyen listesi.
create index if not exists biletler_ucret_talebi_ix
  on public.biletler (ucret_talebi_at)
  where ucret_talebi_at is not null;

-- --------------------------------------------- bildirim_yonetici_turu ----
-- 111'in listesi + UCRET_TALEBI. UCRET_KARAR bilerek YOK: isteyene gider.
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
    'ANLASMA_TALEBI','UCRET_TALEBI'
  );
$fn$;

-- ------------------------------------------------------- tek fiyat yeri ---
-- 110'un gövdesi; tek fark: onaylı elle ücret (abonmandan sonra) bütün
-- ücrettir. Aynı imza: yetkiler korunur.
create or replace function public.bilet_ucreti(p_b public.biletler, p_cikis timestamptz)
returns integer
language sql stable set search_path = public as $$
  select case
           when p_b.abonman_id is not null then 0
           when p_b.ucret_elle_kurus is not null then p_b.ucret_elle_kurus   -- 112
           else
             (case
                when p_b.otopark_kapali_at is not null then 0                -- 108
                when p_b.misafir_kurus is not null then p_b.misafir_kurus      -- 097
                when p_b.anlasma_kurus is not null then
                  p_b.anlasma_kurus
                  + case when p_b.anlasma_fazla_at is not null
                         then public.ucret_hesapla(p_b.anlasma_bitis,
                                                   greatest(p_cikis, p_b.anlasma_bitis),
                                                   p_b.tarife_id)
                         else 0 end
                  + case when p_b.giris_modu = 'PESIN'                      -- 094
                         then coalesce(p_b.ticari_kurus, 0) else 0 end
                else
                  public.ucret_hesapla(p_b.giris_at, p_cikis, p_b.tarife_id)  -- 110
                  + coalesce(p_b.ticari_kurus, 0)                          -- 093
              end)
             + coalesce(p_b.yikama_kurus, 0)
         end;
$$;

-- -------------------------------------------------- uygula (iç) -----------
-- Onaylı elle ücreti kurar (p_kurus null → kaldırır) ve bekleyen isteği
-- siler. Kimseye açık değil.
create or replace function public.bilet_ucret_uygula(p_bilet_id uuid, p_kurus integer, p_sebep text)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_b     public.biletler;
  v_sebep text := nullif(btrim(coalesce(p_sebep, '')), '');
  v_pesin integer;
begin
  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.durum <> 'ACIK' then
    raise exception 'Bilet açık değil; ücret yalnızca araç içerideyken değiştirilebilir.';
  end if;

  if p_kurus is null then
    if v_b.ucret_elle_kurus is null then
      return;
    end if;
    update public.biletler set ucret_elle_kurus = null, ucret_elle_sebep = null
     where id = p_bilet_id;
    perform public.audit('bilet_ucret_elle_kaldir', 'biletler', p_bilet_id,
      jsonb_build_object('plaka', v_b.plaka, 'onceki_kurus', v_b.ucret_elle_kurus));
    return;
  end if;

  if v_b.abonman_id is not null then
    raise exception 'Abonmanlı araçta ücret değişmez.';
  end if;
  if p_kurus < 0 then
    raise exception 'Ücret negatif olamaz.';
  end if;
  if v_sebep is null then
    raise exception 'Ücret değişikliği için sebep zorunludur.';
  end if;
  if char_length(v_sebep) > 200 then
    raise exception 'Sebep en çok 200 karakter olabilir.';
  end if;
  v_pesin := coalesce(v_b.pesin_kurus, 0);
  if p_kurus < v_pesin then
    raise exception 'Peşin ödenen tutarın (% ₺) altında ücret olamaz.',
      (v_pesin / 100.0)::numeric(12,2);
  end if;
  if v_b.indirim_kurus > p_kurus then
    raise exception 'Kullanılan puan ücretten fazla. Önce puan kullanımını geri alın.';
  end if;

  update public.biletler
     set ucret_elle_kurus = p_kurus, ucret_elle_sebep = v_sebep,
         ucret_talebi_at = null, ucret_talebi_by = null,
         ucret_talebi_kurus = null, ucret_talebi_sebep = null
   where id = p_bilet_id;

  perform public.audit('bilet_ucret_elle', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'kurus', p_kurus, 'sebep', v_sebep,
                       'hesaplanan', public.bilet_ucreti(v_b, now()),
                       'onceki_kurus', v_b.ucret_elle_kurus));
end
$fn$;

-- ---------------------------------------------------- bilet_ucret_iste -----
-- Yönetici: hemen uygulanır. Personel: istek olur. 'UYGULANDI' / 'BEKLIYOR'.
create or replace function public.bilet_ucret_iste(p_bilet_id uuid, p_kurus integer, p_sebep text)
returns text
language plpgsql security definer set search_path = public as $fn$
declare
  v_b     public.biletler;
  v_sebep text := nullif(btrim(coalesce(p_sebep, '')), '');
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_kurus is null then
    raise exception 'Ücret yazın.';
  end if;

  if public.is_yonetici() then
    perform public.bilet_ucret_uygula(p_bilet_id, p_kurus, v_sebep);
    return 'UYGULANDI';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.durum <> 'ACIK' then
    raise exception 'Bilet açık değil; ücret yalnızca araç içerideyken değiştirilebilir.';
  end if;
  if v_b.ucret_talebi_at is not null then
    raise exception 'Bu bilet için ücret isteği zaten onay bekliyor.';
  end if;

  -- Deneme: uygulama gerçekten yapılır ve alt işlemle geri alınır.
  begin
    perform public.bilet_ucret_uygula(p_bilet_id, p_kurus, v_sebep);
    raise exception using errcode = 'OT112', message = 'ücret denemesi geri alınır';
  exception when sqlstate 'OT112' then
    null;
  end;

  update public.biletler
     set ucret_talebi_at = now(), ucret_talebi_by = auth.uid(),
         ucret_talebi_kurus = p_kurus, ucret_talebi_sebep = v_sebep
   where id = p_bilet_id;
  perform public.audit('bilet_ucret_talebi', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'kurus', p_kurus, 'sebep', v_sebep,
                       'hesaplanan', public.bilet_ucreti(v_b, now())));
  perform public.notify_yonetici('UCRET_TALEBI', 'Ücret değişikliği onay bekliyor',
    v_b.plaka || ' — ' || (p_kurus / 100.0)::numeric(12,2) || ' ₺: ' || v_sebep,
    '/sorunlu');
  return 'BEKLIYOR';
end
$fn$;

-- ------------------------------------------------ bilet_ucret_geri_al -----
create or replace function public.bilet_ucret_geri_al(p_bilet_id uuid)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_b public.biletler;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.ucret_talebi_at is null or v_b.durum <> 'ACIK' then
    return;
  end if;
  update public.biletler
     set ucret_talebi_at = null, ucret_talebi_by = null,
         ucret_talebi_kurus = null, ucret_talebi_sebep = null
   where id = p_bilet_id;
  perform public.audit('bilet_ucret_talebi_geri', 'biletler', p_bilet_id,
    jsonb_build_object('talep_eden', v_b.ucret_talebi_by, 'plaka', v_b.plaka,
                       'kurus', v_b.ucret_talebi_kurus, 'sebep', v_b.ucret_talebi_sebep));
end
$fn$;

-- ------------------------------------------------- bilet_ucret_kaldir -----
-- Onaylı elle ücreti kaldırır; onay istemez.
create or replace function public.bilet_ucret_kaldir(p_bilet_id uuid)
returns void
language plpgsql security definer set search_path = public as $fn$
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  perform public.bilet_ucret_uygula(p_bilet_id, null, null);
end
$fn$;

-- ------------------------------------------------ bilet_ucret_onayla -----
create or replace function public.bilet_ucret_onayla(p_bilet_id uuid)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_b public.biletler;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici ücret isteğine karar verebilir.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.ucret_talebi_at is null or v_b.durum <> 'ACIK' then
    raise exception 'Bu bilet için bekleyen bir ücret isteği yok.';
  end if;

  perform public.bilet_ucret_uygula(p_bilet_id, v_b.ucret_talebi_kurus, v_b.ucret_talebi_sebep);

  perform public.audit('bilet_ucret_onay', 'biletler', p_bilet_id,
    jsonb_build_object('talep_eden', v_b.ucret_talebi_by,
                       'talep_at', v_b.ucret_talebi_at,
                       'plaka', v_b.plaka, 'kurus', v_b.ucret_talebi_kurus,
                       'sebep', v_b.ucret_talebi_sebep));

  if v_b.ucret_talebi_by is not null then
    perform public.notify_kisi(v_b.ucret_talebi_by, 'UCRET_KARAR', 'Ücret değişikliği onaylandı',
      v_b.plaka || ' — isteğiniz onaylandı.', '/gise/bilet/' || p_bilet_id::text);
  end if;
end
$fn$;

-- ------------------------------------------------ bilet_ucret_reddet -----
create or replace function public.bilet_ucret_reddet(p_bilet_id uuid, p_sebep text)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_b     public.biletler;
  v_sebep text := nullif(btrim(coalesce(p_sebep, '')), '');
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici ücret isteğine karar verebilir.';
  end if;
  if char_length(v_sebep) > 200 then
    raise exception 'Sebep en çok 200 karakter olabilir.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.ucret_talebi_at is null or v_b.durum <> 'ACIK' then
    raise exception 'Bu bilet için bekleyen bir ücret isteği yok.';
  end if;

  update public.biletler
     set ucret_talebi_at = null, ucret_talebi_by = null,
         ucret_talebi_kurus = null, ucret_talebi_sebep = null
   where id = p_bilet_id;

  perform public.audit('bilet_ucret_ret', 'biletler', p_bilet_id,
    jsonb_build_object('talep_eden', v_b.ucret_talebi_by,
                       'talep_at', v_b.ucret_talebi_at,
                       'plaka', v_b.plaka, 'kurus', v_b.ucret_talebi_kurus,
                       'sebep', v_b.ucret_talebi_sebep, 'ret_sebep', v_sebep));

  if v_b.ucret_talebi_by is not null then
    perform public.notify_kisi(v_b.ucret_talebi_by, 'UCRET_KARAR', 'Ücret değişikliği reddedildi',
      v_b.plaka || ' — ' || coalesce(v_sebep, 'isteğiniz reddedildi.'),
      '/gise/bilet/' || p_bilet_id::text);
  end if;
end
$fn$;

-- ------------------------------------------- isteğin düşmesi (tetik) ----
create or replace function public.bilet_ucret_talebi_temizle()
returns trigger
language plpgsql security definer set search_path = public as $fn$
begin
  if old.durum = 'ACIK' and new.durum <> 'ACIK' and old.ucret_talebi_at is not null then
    new.ucret_talebi_at    := null;
    new.ucret_talebi_by    := null;
    new.ucret_talebi_kurus := null;
    new.ucret_talebi_sebep := null;
    perform public.audit('bilet_ucret_talebi_dustu', 'biletler', old.id,
      jsonb_build_object('talep_eden', old.ucret_talebi_by, 'yeni_durum', new.durum,
                         'plaka', old.plaka, 'kurus', old.ucret_talebi_kurus));
  end if;
  return new;
end
$fn$;

drop trigger if exists bilet_ucret_talebi_temizle_tg on public.biletler;
create trigger bilet_ucret_talebi_temizle_tg
  before update on public.biletler
  for each row execute function public.bilet_ucret_talebi_temizle();

-- ------------------------------------ elle ücret dururken hizmet bekçisi --
-- Onaylı elle ücret bütün ücrettir; hizmet değişirse toplam yanlış olur.
create or replace function public.biletler_ucret_elle_guard()
returns trigger
language plpgsql security definer set search_path = public as $fn$
begin
  if old.durum = 'ACIK' and new.durum = 'ACIK'
     and old.ucret_elle_kurus is not null and new.ucret_elle_kurus is not null
     and (new.yikama_kurus      is distinct from old.yikama_kurus
       or new.ticari_kurus      is distinct from old.ticari_kurus
       or new.anlasma_kurus     is distinct from old.anlasma_kurus
       or new.anlasma_bitis     is distinct from old.anlasma_bitis
       or new.misafir_kurus     is distinct from old.misafir_kurus
       or new.otopark_kapali_at is distinct from old.otopark_kapali_at) then
    raise exception 'Önce elle ücreti kaldırın.';
  end if;
  return new;
end
$fn$;

drop trigger if exists biletler_ucret_elle_guard_tg on public.biletler;
create trigger biletler_ucret_elle_guard_tg
  before update on public.biletler
  for each row execute function public.biletler_ucret_elle_guard();

-- ------------------------------------------- bilet_kapat_saatli (104) ---
-- 104'ün gövdesi; "112" yorumlu satırlar değişti. Aynı imza: yetki korunur.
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
  v_sebep        text;                                             -- 112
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

  if p_tahsil and p_ucret_override_kurus is null
     and public.bilet_asim_bekliyor(v_b, v_cikis) then
    raise exception 'Süre aşımı: önce karar verin.';
  end if;

  v_hesaplanan := public.bilet_ucreti(v_b, v_cikis);
  v_ucret := v_hesaplanan;
  v_sebep := v_b.ucret_sebep;

  if p_ucret_override_kurus is not null and p_ucret_override_kurus <> v_hesaplanan then
    -- 112: Personel'in elle ücreti istek olur (bilet_ucret_iste).
    if not public.is_yonetici() then
      raise exception 'Ücret değişikliği Yönetici onayı ister.';
    end if;
    if p_ucret_override_kurus < 0 then
      raise exception 'Ücret negatif olamaz.';
    end if;
    if coalesce(btrim(p_sebep), '') = '' then
      raise exception 'Ücret değişikliği için sebep zorunludur.';
    end if;
    v_ucret        := p_ucret_override_kurus;
    v_degistirildi := true;
    v_sebep        := btrim(p_sebep);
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
    v_tahsil := v_pesin;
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
    -- 112: onaylı elle ücretle kapanan bilet de "elle değiştirildi"dir.
    ucret_degistirildi = v_degistirildi
                         or (v_b.ucret_elle_kurus is not null and v_b.abonman_id is null),
    ucret_sebep        = case when v_degistirildi then v_sebep
                              when v_b.ucret_elle_kurus is not null and v_b.abonman_id is null
                                then v_b.ucret_elle_sebep
                              else v_b.ucret_sebep end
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
                         'sebep', v_sebep, 'plaka', v_b.plaka));
    perform public.notify_yonetici('UCRET_DEGISIKLIGI', 'Ücret değiştirildi',
      v_b.plaka || ' — hesaplanan ' || (v_hesaplanan / 100.0)::numeric(12,2)
        || ' ₺, uygulanan ' || (v_ucret / 100.0)::numeric(12,2) || ' ₺',
      '/gise/bilet/' || p_bilet_id);
  end if;

  return query select v_ucret, v_b.indirim_kurus, v_tahsil;
end
$fn$;

-- -------------------------------------------------------------- yetkiler ---
revoke all on function public.bilet_kapat_saatli(uuid, timestamptz, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)
  from public, anon, authenticated, service_role;

revoke all on function public.bilet_ucret_iste(uuid, integer, text) from public;
revoke all on function public.bilet_ucret_iste(uuid, integer, text) from anon, authenticated, service_role;
grant execute on function public.bilet_ucret_iste(uuid, integer, text) to authenticated;

revoke all on function public.bilet_ucret_geri_al(uuid) from public;
revoke all on function public.bilet_ucret_geri_al(uuid) from anon, authenticated, service_role;
grant execute on function public.bilet_ucret_geri_al(uuid) to authenticated;

revoke all on function public.bilet_ucret_kaldir(uuid) from public;
revoke all on function public.bilet_ucret_kaldir(uuid) from anon, authenticated, service_role;
grant execute on function public.bilet_ucret_kaldir(uuid) to authenticated;

revoke all on function public.bilet_ucret_onayla(uuid) from public;
revoke all on function public.bilet_ucret_onayla(uuid) from anon, authenticated, service_role;
grant execute on function public.bilet_ucret_onayla(uuid) to authenticated;

revoke all on function public.bilet_ucret_reddet(uuid, text) from public;
revoke all on function public.bilet_ucret_reddet(uuid, text) from anon, authenticated, service_role;
grant execute on function public.bilet_ucret_reddet(uuid, text) to authenticated;

revoke all on function public.bilet_ucret_uygula(uuid, integer, text) from public;
revoke all on function public.bilet_ucret_uygula(uuid, integer, text) from anon, authenticated, service_role;
revoke all on function public.bilet_ucret_talebi_temizle() from public;
revoke all on function public.bilet_ucret_talebi_temizle() from anon, authenticated, service_role;
revoke all on function public.biletler_ucret_elle_guard() from public;
revoke all on function public.biletler_ucret_elle_guard() from anon, authenticated, service_role;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  v_fn text;
begin
  foreach v_fn in array array['public.bilet_ucret_iste(uuid, integer, text)',
                              'public.bilet_ucret_geri_al(uuid)',
                              'public.bilet_ucret_kaldir(uuid)',
                              'public.bilet_ucret_onayla(uuid)',
                              'public.bilet_ucret_reddet(uuid, text)'] loop
    if not has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
    end if;
  end loop;
  foreach v_fn in array array['public.bilet_ucret_uygula(uuid, integer, text)',
                              'public.bilet_ucret_talebi_temizle()',
                              'public.biletler_ucret_elle_guard()',
                              'public.bilet_kapat_saatli(uuid, timestamptz, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)'] loop
    if has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % kimseye açık olmamalı.', v_fn;
    end if;
  end loop;
end
$do$;

commit;
