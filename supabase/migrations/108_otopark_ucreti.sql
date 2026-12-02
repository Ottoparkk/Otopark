-- ============================================================================
-- 108  Otopark ücreti açılır / kapanır (oto yıkamayla) + Yönetici onayı
-- ============================================================================

begin;

-- Sahip 02.12: Hizmetler'de "Otopark" da Oto yıkama gibi bir anahtar.
--   · Yalnızca oto yıkama varken kapatılabilir (araç yalnızca yıkamaya
--     gelmiştir).
--   · Yönetici kapatınca hemen; Personel kapatınca İSTEK olur, Yönetici
--     "Sorunlu olaylar" ekranında onaylar ya da reddeder (050'nin bilet
--     iptali deseni). Onay gelene kadar tam ücret: araç önce çıkarsa istek
--     düşer (iz kalır).
--   · Kapanınca Büyük araç da gider: yalnızca yıkama ödenir.
--   · Yalnızca normal ve Sabit ücretli bilette. Abonman ve Misafir (0 TL)
--     zaten otopark ödemez; anlaşmalıda fiyat anlaşmadır.
--
-- Kurallar tek yerde, bir tetikte (biletler_otopark_guard): yıkama kalkınca
-- ücret kendiliğinden geri gelir; ücret kapalıyken anlaşma / Büyük araç
-- eklenemez; kapanmış bilette Çıkışı düzelt (farkla fiyatlar) yıkamayı
-- çıkarıp ücreti kaybettiremez. Böylece bilet_yikama, bilet_ticari,
-- bilet_anlasma, giris_fisi_bas ve bilet_cikis_duzelt yeniden yazılmaz.
--
-- Yeni bildirim türleri bu işlemde YALNIZCA tanımlanır; literal'leri yalnızca
-- PL/pgSQL gövdelerinde geçer ve çalışma anında — commit'ten sonra — çözülür
-- (050'nin deseni).
alter type public.bildirim_tur add value if not exists 'OTOPARK_TALEBI';
alter type public.bildirim_tur add value if not exists 'OTOPARK_KARAR';

-- ---------------------------------------------------------------- şema ----
-- otopark_kapali_by bilerek yabancı anahtar DEĞİL: kapanmış bilette kalır ve
-- profil silinirse `on delete set null` kapanmış bileti değiştirmeye
-- çalışırdı (biletler_immutable_guard). Kim olduğu audit_log'da da var.
-- otopark_talebi_by ise bilet ACIK'tan çıkarken hep temizlenir (aşağıdaki
-- tetik), iptal_talebi_by gibi yabancı anahtar olabilir.
alter table public.biletler
  add column if not exists otopark_kapali_at timestamptz,
  add column if not exists otopark_kapali_by uuid,
  add column if not exists otopark_talebi_at timestamptz,
  add column if not exists otopark_talebi_by uuid references public.profiles(id) on delete set null;

-- "Sorunlu olaylar"ın bekleyen listesi.
create index if not exists biletler_otopark_talebi_ix
  on public.biletler (otopark_talebi_at)
  where otopark_talebi_at is not null;

-- --------------------------------------------- bildirim_yonetici_turu ----
-- 095'in listesi + OTOPARK_TALEBI (Yöneticiye). OTOPARK_KARAR bilerek YOK:
-- isteyen Personel'e gider (BILET_IPTAL_KARAR gibi).
create or replace function public.bildirim_yonetici_turu(p_tur public.bildirim_tur)
returns boolean
language sql immutable as $fn$
  select p_tur::text in (
    'YENI_UYELIK','VARDIYA_FARK','TERK_EDILMIS','DOLULUK',
    'BILET_IPTAL','UCRET_DEGISIKLIGI','PUAN_KULLANIM','KAMERA',
    'KAMERA_HAREKET','VARDIYA_ACIK','ONAY_BEKLIYOR','PLAKA_SUPHE',
    'VARDIYA_KAPATMA','BILET_IPTAL_TALEBI','KAMERA_GERI_ACILDI',
    'KAMERA_GUNLUK','YENI_ABONMAN','UCRETSIZ_CIKIS','SURE_ASIMI',
    'PIN_KILIT','CIKIS_DUZELTILDI','OTOPARK_TALEBI'
  );
$fn$;

-- ------------------------------------------------------- tek fiyat yeri ---
-- 097'nin gövdesi; tek fark otopark dalı (abonmandan sonra, misafirden
-- önce): otopark ücreti kapalıysa 0 — Büyük araç da yok — üstüne yıkama.
create or replace function public.bilet_ucreti(p_b public.biletler, p_cikis timestamptz)
returns integer
language sql stable set search_path = public as $$
  select (case
            when p_b.abonman_id is not null then 0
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
            when p_b.asim_karar = 'TAM' then
              public.ucret_hesapla(p_b.giris_at, p_cikis, p_b.tarife_id)
              + coalesce(p_b.ticari_kurus, 0)                          -- 093
            else
              least(public.ucret_hesapla(p_b.giris_at, p_cikis, p_b.tarife_id),
                    public.ilk_kademe_kurus(p_b.tarife_id))
              + coalesce(p_b.ticari_kurus, 0)                          -- 093
          end)
         + coalesce(p_b.yikama_kurus, 0);
$$;

-- ---------------------------------------------------- süre aşımı yok ------
-- 097'nin gövdesi; tek fark: otopark ücreti kapalıysa süre ücreti yok,
-- karar da yok.
create or replace function public.bilet_asim_bekliyor(p_b public.biletler, p_cikis timestamptz)
returns boolean
language sql stable set search_path = public as $$
  select p_b.abonman_id is null
     and p_b.misafir_kurus is null                                     -- 097
     and p_b.otopark_kapali_at is null                                 -- 108
     and p_b.anlasma_kurus is null
     and p_b.asim_karar is null
     and p_b.ucretsiz_sebep is null
     and not coalesce(p_b.ucret_degistirildi, false)
     and coalesce(public.ucret_hesapla(p_b.giris_at, p_cikis, p_b.tarife_id)
                  > public.ilk_kademe_kurus(p_b.tarife_id), false);
$$;

-- 104'ün gövdesi; tek fark "108" satırı. Aynı imza: yetkiler korunur.
create or replace function public.bilet_asim_onizle(p_bilet_id uuid, p_cikis timestamptz default null)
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
     or v_b.misafir_kurus is not null                                  -- 097
     or v_b.otopark_kapali_at is not null then                         -- 108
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

-- ------------------------------------------------------------- bekçi ------
-- Hangi RPC yazarsa yazsın aynı kurallar.
create or replace function public.biletler_otopark_guard()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.durum = 'ACIK' and new.durum = 'ACIK' then
    -- Yıkama kalktı: otopark ücreti geri gelir, bekleyen istek düşer.
    if new.yikama_kurus is null
       and (new.otopark_kapali_at is not null or new.otopark_talebi_at is not null) then
      if old.otopark_talebi_at is not null then
        perform public.audit('bilet_otopark_talebi_dustu', 'biletler', old.id,
          jsonb_build_object('talep_eden', old.otopark_talebi_by,
                             'sebep', 'yikama_kalkti', 'plaka', old.plaka));
      end if;
      new.otopark_kapali_at := null;
      new.otopark_kapali_by := null;
      new.otopark_talebi_at := null;
      new.otopark_talebi_by := null;
    end if;

    if new.otopark_kapali_at is not null then
      if old.otopark_kapali_at is null then
        -- Kapanış anı: kapatılabilir bir bilet mi?
        if new.abonman_id is not null or new.misafir_kurus = 0
           or new.anlasma_kurus is not null then
          raise exception 'Bu biletin otopark ücreti kaldırılamaz.';
        end if;
        if coalesce(new.indirim_kurus, 0) > 0 or coalesce(new.puan_kullanilan, 0) > 0 then
          raise exception 'Bu bilette puan kullanılmış; otopark ücreti kaldırılamaz.';
        end if;
      end if;
      if new.anlasma_kurus is not null or new.ticari_kurus is not null then
        raise exception 'Otopark ücreti kaldırılmış; önce otopark ücretini açın.';
      end if;
    end if;
    return new;
  end if;

  -- Kapanmış bilet: Çıkışı düzelt farkla fiyatlar; yıkama çıkarsa ya da
  -- Büyük araç eklenirse otopark ücreti kaybolurdu.
  if old.durum <> 'ACIK' and old.otopark_kapali_at is not null and new.otopark_kapali_at is not null
     and ((old.yikama_kurus is not null and new.yikama_kurus is null)
          or (old.ticari_kurus is null and new.ticari_kurus is not null)) then
    raise exception 'Otopark ücreti kaldırılmış biletin oto yıkaması çıkarılamaz, Büyük araç eklenemez.';
  end if;
  return new;
end $$;

drop trigger if exists biletler_otopark_guard_tg on public.biletler;
create trigger biletler_otopark_guard_tg
  before update on public.biletler
  for each row execute function public.biletler_otopark_guard();

-- ------------------------------------------- isteğin düşmesi (tetik) ----
-- 050'nin bilet_iptal_talebi_temizle'si gibi: bilet ACIK'tan çıkınca
-- (çıkış, kamera, iptal) bekleyen istek düşer, iz kalır. Tam ücret alınır.
create or replace function public.bilet_otopark_talebi_temizle()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.durum = 'ACIK' and new.durum <> 'ACIK' and old.otopark_talebi_at is not null then
    new.otopark_talebi_at := null;
    new.otopark_talebi_by := null;
    perform public.audit('bilet_otopark_talebi_dustu', 'biletler', old.id,
      jsonb_build_object('talep_eden', old.otopark_talebi_by,
                         'yeni_durum', new.durum, 'plaka', old.plaka));
  end if;
  return new;
end $$;

drop trigger if exists bilet_otopark_talebi_temizle_tg on public.biletler;
create trigger bilet_otopark_talebi_temizle_tg
  before update on public.biletler
  for each row execute function public.bilet_otopark_talebi_temizle();

-- ------------------------------------------------------- bilet_otopark ---
-- p_acik = false: kapat (Yönetici hemen; Personel istek). true: aç — kim
-- olursa olsun; Personel bekleyen isteğini böyle geri çeker.
-- Döner: 'ACIK' | 'BEKLIYOR' | 'KAPALI'.
create or replace function public.bilet_otopark(p_bilet_id uuid, p_acik boolean)
returns text
language plpgsql security definer set search_path = public as $$
declare
  v_b public.biletler;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_acik is null then
    raise exception 'Geçersiz istek.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.durum <> 'ACIK' then
    raise exception 'Bilet açık değil; otopark ücreti yalnızca araç içerideyken değiştirilebilir.';
  end if;

  if p_acik then
    if v_b.otopark_kapali_at is null and v_b.otopark_talebi_at is null then
      return 'ACIK';
    end if;
    update public.biletler
       set otopark_kapali_at = null, otopark_kapali_by = null,
           otopark_talebi_at = null, otopark_talebi_by = null
     where id = p_bilet_id;
    perform public.audit('bilet_otopark', 'biletler', p_bilet_id,
      jsonb_build_object('plaka', v_b.plaka, 'acik', true,
                         'istek_geri', v_b.otopark_talebi_at is not null));
    return 'ACIK';
  end if;

  if v_b.otopark_kapali_at is not null then
    return 'KAPALI';
  end if;
  if v_b.abonman_id is not null or v_b.misafir_kurus = 0 or v_b.anlasma_kurus is not null then
    raise exception 'Bu biletin otopark ücreti kaldırılamaz.';
  end if;
  if v_b.yikama_kurus is null then
    raise exception 'Otopark ücreti yalnızca oto yıkama varken kaldırılabilir.';
  end if;
  if coalesce(v_b.indirim_kurus, 0) > 0 or coalesce(v_b.puan_kullanilan, 0) > 0 then
    raise exception 'Bu bilette puan kullanılmış; otopark ücreti kaldırılamaz.';
  end if;

  if public.is_yonetici() then
    update public.biletler
       set otopark_kapali_at = now(), otopark_kapali_by = auth.uid(),
           otopark_talebi_at = null, otopark_talebi_by = null,
           ticari_kurus = null, ticari_at = null
     where id = p_bilet_id;
    perform public.audit('bilet_otopark', 'biletler', p_bilet_id,
      jsonb_build_object('plaka', v_b.plaka, 'acik', false,
                         'ticari_kurus', v_b.ticari_kurus));
    return 'KAPALI';
  end if;

  if v_b.otopark_talebi_at is not null then
    raise exception 'Bu bilet için otopark ücreti isteği zaten onay bekliyor.';
  end if;
  update public.biletler
     set otopark_talebi_at = now(), otopark_talebi_by = auth.uid()
   where id = p_bilet_id;
  perform public.audit('bilet_otopark_talebi', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'yikama_kurus', v_b.yikama_kurus));
  perform public.notify_yonetici('OTOPARK_TALEBI', 'Otopark ücreti onay bekliyor',
    v_b.plaka || ' — yalnızca oto yıkama alınsın mı?', '/sorunlu');
  return 'BEKLIYOR';
end $$;

-- ------------------------------------------------ bilet_otopark_onayla ---
create or replace function public.bilet_otopark_onayla(p_bilet_id uuid)
returns void
language plpgsql security definer set search_path = public as $$
declare
  v_b public.biletler;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici otopark isteğine karar verebilir.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.otopark_talebi_at is null or v_b.durum <> 'ACIK' then
    raise exception 'Bu bilet için bekleyen bir otopark isteği yok.';
  end if;

  -- Koşulları bekçi yeniden denetler (yıkama hâlâ var mı, anlaşma yok mu).
  update public.biletler
     set otopark_kapali_at = now(), otopark_kapali_by = auth.uid(),
         otopark_talebi_at = null, otopark_talebi_by = null,
         ticari_kurus = null, ticari_at = null
   where id = p_bilet_id;

  perform public.audit('bilet_otopark_onay', 'biletler', p_bilet_id,
    jsonb_build_object('talep_eden', v_b.otopark_talebi_by,
                       'talep_at', v_b.otopark_talebi_at,
                       'plaka', v_b.plaka, 'ticari_kurus', v_b.ticari_kurus));

  if v_b.otopark_talebi_by is not null then
    perform public.notify_kisi(v_b.otopark_talebi_by, 'OTOPARK_KARAR',
      'Otopark ücreti kaldırıldı',
      v_b.plaka || ' — isteğiniz onaylandı.', '/gise/bilet/' || p_bilet_id::text);
  end if;
end $$;

-- ------------------------------------------------ bilet_otopark_reddet ---
create or replace function public.bilet_otopark_reddet(p_bilet_id uuid, p_sebep text)
returns void
language plpgsql security definer set search_path = public as $$
declare
  v_b     public.biletler;
  v_sebep text;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici otopark isteğine karar verebilir.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.otopark_talebi_at is null or v_b.durum <> 'ACIK' then
    raise exception 'Bu bilet için bekleyen bir otopark isteği yok.';
  end if;

  v_sebep := nullif(btrim(p_sebep), '');

  update public.biletler
     set otopark_talebi_at = null, otopark_talebi_by = null
   where id = p_bilet_id;

  perform public.audit('bilet_otopark_ret', 'biletler', p_bilet_id,
    jsonb_build_object('talep_eden', v_b.otopark_talebi_by,
                       'talep_at', v_b.otopark_talebi_at,
                       'ret_sebep', v_sebep, 'plaka', v_b.plaka));

  if v_b.otopark_talebi_by is not null then
    perform public.notify_kisi(v_b.otopark_talebi_by, 'OTOPARK_KARAR',
      'Otopark ücreti kaldırılmadı',
      v_b.plaka || ' — ' || coalesce(v_sebep, 'isteğiniz reddedildi.'),
      '/gise/bilet/' || p_bilet_id::text);
  end if;
end $$;

-- ----------------------------------------------------------- bilet_iptal ---
-- 094'ün gövdesi harfi harfine; tek fark Yöneticiye giden iptal isteği
-- bildiriminin bağlantısı: Bilet iptali Finans › Onay'dan Sorunlu olaylar'a
-- taşındı (sahip 02.12). Aynı imza: yetkiler korunur.
create or replace function public.bilet_iptal(p_bilet_id uuid, p_sebep text)
returns void
language plpgsql security definer set search_path = public as $$
declare
  v_b       public.biletler;
  v_vardiya uuid;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if coalesce(btrim(p_sebep), '') = '' then
    raise exception 'İptal sebebi zorunludur.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.durum = 'IPTAL' then
    raise exception 'Bu bilet zaten iptal edilmiş.';
  end if;
  if v_b.durum = 'KAPALI' and not public.is_yonetici() then
    raise exception 'Kapanmış bileti yalnızca Yönetici iptal edebilir.';
  end if;
  if not public.is_yonetici() then
    if v_b.iptal_talebi_at is not null then
      raise exception 'Bu bilet için iptal isteği zaten onay bekliyor.';
    end if;
    update public.biletler
       set iptal_talebi_at    = now(),
           iptal_talebi_by    = auth.uid(),
           iptal_talebi_sebep = btrim(p_sebep)
     where id = p_bilet_id;
    perform public.audit('bilet_iptal_talebi', 'biletler', p_bilet_id,
      jsonb_build_object('sebep', btrim(p_sebep), 'plaka', v_b.plaka));
    perform public.notify_yonetici('BILET_IPTAL_TALEBI', 'Bilet iptali onay bekliyor',
      v_b.plaka || ' — ' || btrim(p_sebep), '/sorunlu');
    return;
  end if;
  v_vardiya := public.acik_vardiyam();
  insert into public.tahsilatlar (
    tur, bilet_id, tutar_kurus, yontem, vardiya_id, iptal_of, created_by, aciklama, pesin)
  select t.tur, t.bilet_id, -t.tutar_kurus, t.yontem, v_vardiya, t.id, auth.uid(), 'Bilet iptali', t.pesin
    from public.tahsilatlar t
   where t.bilet_id = p_bilet_id and t.iptal_of is null and t.tutar_kurus > 0
     and (v_b.durum = 'KAPALI' or t.pesin)                          -- 094
     and t.durum <> 'REDDEDILDI'
     and not exists (select 1 from public.tahsilatlar r where r.iptal_of = t.id);
  if v_b.durum = 'KAPALI' then
    perform set_config('app.bilet_iptal', p_bilet_id::text, true);
  end if;
  update public.biletler
     set durum = 'IPTAL', iptal_sebep = btrim(p_sebep), iptal_by = auth.uid(), iptal_at = now()
   where id = p_bilet_id;
  insert into public.puan_hareketleri (hesap_id, tur, puan, bilet_id, kural_id, created_by, aciklama)
  select ph.hesap_id, 'IPTAL', -ph.puan, ph.bilet_id, ph.kural_id, auth.uid(), 'Bilet iptali'
    from public.puan_hareketleri ph
   where ph.bilet_id = p_bilet_id and ph.tur in ('KAZANIM', 'KULLANIM');
  perform public.audit('bilet_iptal', 'biletler', p_bilet_id,
    jsonb_build_object('sebep', btrim(p_sebep), 'plaka', v_b.plaka,
                       'onceki_durum', v_b.durum, 'tahsil', v_b.tahsil_kurus,
                       'pesin', v_b.pesin_kurus));
  perform public.notify_yonetici('BILET_IPTAL', 'Bilet iptal edildi',
    v_b.plaka || ' — ' || btrim(p_sebep), '/finans/biletler');
end $$;

-- -------------------------------------------------------------- yetkiler ---
revoke all on function public.bilet_otopark(uuid, boolean) from public;
revoke all on function public.bilet_otopark(uuid, boolean) from anon, authenticated, service_role;
grant execute on function public.bilet_otopark(uuid, boolean) to authenticated;

revoke all on function public.bilet_otopark_onayla(uuid) from public;
revoke all on function public.bilet_otopark_onayla(uuid) from anon, authenticated, service_role;
grant execute on function public.bilet_otopark_onayla(uuid) to authenticated;

revoke all on function public.bilet_otopark_reddet(uuid, text) from public;
revoke all on function public.bilet_otopark_reddet(uuid, text) from anon, authenticated, service_role;
grant execute on function public.bilet_otopark_reddet(uuid, text) to authenticated;

revoke all on function public.biletler_otopark_guard() from public;
revoke all on function public.biletler_otopark_guard() from anon, authenticated, service_role;
revoke all on function public.bilet_otopark_talebi_temizle() from public;
revoke all on function public.bilet_otopark_talebi_temizle() from anon, authenticated, service_role;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  v_fn text;
begin
  foreach v_fn in array array['public.bilet_otopark(uuid, boolean)',
                              'public.bilet_otopark_onayla(uuid)',
                              'public.bilet_otopark_reddet(uuid, text)'] loop
    if not has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
    end if;
  end loop;
  foreach v_fn in array array['public.biletler_otopark_guard()',
                              'public.bilet_otopark_talebi_temizle()'] loop
    if has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % kimseye açık olmamalı.', v_fn;
    end if;
  end loop;
end
$do$;

commit;
