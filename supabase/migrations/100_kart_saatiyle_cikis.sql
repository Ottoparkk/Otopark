-- =====================================================================
-- 100  Çözülmemiş kayıttan çıkış, kartın saatiyle
-- =====================================================================
begin;

-- Sahibi (30.11): karttaki Çıkış'a basınca uygulama yazılan plakayı hemen
-- arar. Birebir tek açık bilet varsa çıkış KARTIN saatinde yapılır, ücret o
-- ana kadar hesaplanır, kart Çözülmüş'e geçer (Kapatılan değil). Bilet
-- yoksa, kart girişten önceyse ya da kartın Çıkış'ı yoksa hiçbir şey
-- kapanmaz. "Sadece çıkış ver" (ödemesiz) aynı yoldan, p_tahsil=false.
--
-- bilet_kapat'ın gövdesi (094) birebir bilet_kapat_saatli'ye taşınır; tek
-- fark `v_cikis := now()` yerine p_cikis. bilet_kapat aynı imzayla onu
-- now() ile çağırır, Gişe'nin davranışı değişmez. Para (tahsilat, audit)
-- şimdi alınır; yalnızca cikis_at, ücret ve aşım kartın saatine göre.
-- Smoke PASS 172-175.

do $$
begin
  if to_regprocedure('public.kamera_girisi_kapali()') is null
     or to_regclass('public.misafirler') is null then
    raise exception '100: önce 097 ve 099 çalıştırılmalı.';
  end if;
end $$;

-- ------------------------------------------- bilet_kapat_saatli (094) ---
-- 094 bilet_kapat gövdesi; "100" yorumlu satırlar yeni.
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

  if p_ucret_override_kurus is null and public.bilet_asim_bekliyor(v_b, v_cikis) then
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

-- ------------------------------------------------- bilet_kapat (094) ---
-- Aynı imza: `create or replace` mevcut yetkileri korur.
create or replace function public.bilet_kapat(
  p_bilet_id             uuid,
  p_odeme_yontemi        public.odeme_yontemi default null,
  p_ucret_override_kurus integer default null,
  p_sebep                text default null,
  p_foto                 text default null,
  p_kaynak               public.kaynak default 'MOBIL',
  p_tahsil               boolean default true
) returns table (ucret_kurus integer, indirim_kurus integer, tahsil_kurus integer)
language plpgsql security definer set search_path = public as $fn$
begin
  return query
    select * from public.bilet_kapat_saatli(p_bilet_id, now(), p_odeme_yontemi,
      p_ucret_override_kurus, p_sebep, p_foto, p_kaynak, p_tahsil);
end
$fn$;

-- --------------------------------------------- istisna_cikis_denetle ---
-- İki RPC'nin ortak denetimi. Hata metni döner (null = uygun); önizleme
-- metni yutar, çıkış onu gösterir. Kartın Çıkış'ı kart.ts eylemler().cikis
-- ile birebir. Plaka birebir (normalize_plaka); açık bilet plaka başına tek.
create or replace function public.istisna_cikis_denetle(
  p_ist   public.istisnalar,
  p_plaka text,
  out o_bilet public.biletler,
  out o_cikis timestamptz,
  out o_hata  text
)
language plpgsql stable security definer set search_path = public as $fn$
declare
  v_plaka text := public.normalize_plaka(p_plaka);
  v_n     integer;
begin
  if p_ist.cozuldu_at is not null then
    o_hata := 'Bu kayıt zaten çözülmüş.';
    return;
  end if;
  if not ((p_ist.tur::text not in ('GELECEK', 'CIKMAMIS_OLABILIR') and p_ist.yon = 'CIKIS')
          or p_ist.tur::text = 'YON_BELIRSIZ'
          or (p_ist.tur::text = 'OKUNAMADI' and p_ist.yon = 'ORTAK')
          or p_ist.tur::text = 'GIRISTE_ACIK_BILET'
          or (p_ist.tur::text = 'REDDEDILDI' and p_ist.yon = 'ORTAK')
          -- Sahip 30.11: tek kapı "çıkan aracın açık bileti yok" — plaka yanlış
          -- okunduysa doğru plaka bileti bulur (kart.ts eylemler, PASS 176).
          or (p_ist.tur::text = 'ACIK_BILET_YOK' and p_ist.yon = 'ORTAK')) then
    o_hata := 'Bu kayıttan çıkış verilemez.';
    return;
  end if;

  select count(*)::integer into v_n from public.biletler b
   where b.plaka = v_plaka and b.durum = 'ACIK';
  if v_plaka = '' or v_n <> 1 then
    o_hata := 'Bu plakayla içeride bilet bulunamadı. Doğru yazdığınızdan emin olun.';
    return;
  end if;
  select * into o_bilet from public.biletler b where b.plaka = v_plaka and b.durum = 'ACIK';

  -- Kartın saati: ekranda gösterilen (kaynak_zaman, yoksa alındığı an).
  o_cikis := least(coalesce(p_ist.kaynak_zaman, p_ist.alindi_zaman), now());
  if o_cikis < o_bilet.giris_at then
    o_hata := 'Kartın saati (' || to_char(o_cikis at time zone 'Europe/Istanbul', 'HH24:MI')
           || ') bu aracın girişinden ('
           || to_char(o_bilet.giris_at at time zone 'Europe/Istanbul', 'HH24:MI')
           || ') önce. Doğru yazdığınızdan emin olun.';
    -- "girişinden önce" PASS 174b'nin aradığı metin.
    return;
  end if;
end
$fn$;

revoke all on function public.istisna_cikis_denetle(public.istisnalar, text)
  from public, anon, authenticated, service_role;

-- ---------------------------------------------- istisna_cikis_onizle ---
-- Sayfa açılmadan önce: bilet, giriş, çıkış (kartın saati) ve o ana kadar
-- ücret. Uygun değilse boş döner (uygulama kartta uyarı gösterir).
create or replace function public.istisna_cikis_onizle(p_istisna_id uuid, p_plaka text)
returns table (bilet_id uuid, plaka text, giris_at timestamptz, cikis_at timestamptz,
               ucret_kurus integer, asim boolean)
language plpgsql stable security definer set search_path = public as $fn$
declare
  v_ist public.istisnalar;
  v_d   record;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  select * into v_ist from public.istisnalar i where i.id = p_istisna_id;
  if not found then
    return;
  end if;
  select * into v_d from public.istisna_cikis_denetle(v_ist, p_plaka);
  if v_d.o_hata is not null then
    return;
  end if;
  return query select (v_d.o_bilet).id, (v_d.o_bilet).plaka, (v_d.o_bilet).giris_at, v_d.o_cikis,
                      public.bilet_ucreti(v_d.o_bilet, v_d.o_cikis),
                      public.bilet_asim_bekliyor(v_d.o_bilet, v_d.o_cikis);
end
$fn$;

revoke all on function public.istisna_cikis_onizle(uuid, text)
  from public, anon, authenticated, service_role;
grant execute on function public.istisna_cikis_onizle(uuid, text) to authenticated;

-- ----------------------------------------------------- istisna_cikis ---
-- p_bilet_id: önizlemenin gösterdiği bilet. Arada değiştiyse (başkası
-- çıkış verdi, plaka düzeltildi) reddedilir; personel yeniden bakar.
create or replace function public.istisna_cikis(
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
) returns table (ucret_kurus integer, indirim_kurus integer, tahsil_kurus integer)
language plpgsql security definer set search_path = public as $fn$
declare
  v_ist public.istisnalar;
  v_d   record;
  v_s   record;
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

  update public.istisnalar
     set cozuldu_by = auth.uid(), cozuldu_at = now(), kapatildi = false,
         cozum_notu = 'Çıkış ' || to_char(v_d.o_cikis at time zone 'Europe/Istanbul', 'HH24:MI')
                      || ' (kartın saati): ' || (v_d.o_bilet).plaka
   where id = p_istisna_id;

  perform public.audit('istisna_cikis', 'biletler', p_bilet_id,
    jsonb_build_object('istisna_id', p_istisna_id, 'plaka', (v_d.o_bilet).plaka,
                       'cikis_at', v_d.o_cikis, 'tahsil', p_tahsil));

  return query select v_s.ucret_kurus, v_s.indirim_kurus, v_s.tahsil_kurus;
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
    'public.istisna_cikis_onizle(uuid, text)'] loop
    if not has_function_privilege('authenticated', v_txt, 'execute') then
      raise exception '100: % authenticated rolüne kapalı', v_txt;
    end if;
    if has_function_privilege('anon', v_txt, 'execute')
       or has_function_privilege('service_role', v_txt, 'execute') then
      raise exception '100: % anon / service_role rolüne açık', v_txt;
    end if;
  end loop;
  foreach v_txt in array array[
    'public.bilet_kapat_saatli(uuid, timestamptz, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)',
    'public.istisna_cikis_denetle(public.istisnalar, text)'] loop
    if has_function_privilege('anon', v_txt, 'execute')
       or has_function_privilege('authenticated', v_txt, 'execute')
       or has_function_privilege('service_role', v_txt, 'execute') then
      raise exception '100: % istemciye açık', v_txt;
    end if;
  end loop;
  if not has_function_privilege('authenticated',
       'public.bilet_kapat(uuid, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)', 'execute') then
    raise exception '100: bilet_kapat authenticated rolüne kapandı';
  end if;
end $$;

commit;
