-- ============================================================================
-- 109  Sabit fiyatlı / Misafir isteği (Yönetici onayı)
-- ============================================================================

begin;

-- Sahip 02.12: Tahsilat'ta büyük tutarın altında "Sabit fiyatlı veya misafir".
--   · Sabit fiyatlı: ücret + sebep; Misafir: yalnızca sebep (ücret 0).
--     Tür ücretten anlaşılır (097: 0 = Misafir, > 0 = Sabit ücretli).
--   · Yönetici seçince hemen uygulanır; Personel seçince İSTEK olur,
--     Yönetici "Sorunlu olaylar › Misafir & Sabit fiyatlı"da onaylar ya da
--     reddeder (108'in otopark isteği deseni). Onay gelene kadar tam ücret;
--     araç önce çıkarsa istek düşer (iz kalır).
--   · Uygulanınca bilet bu ücreti alır VE plaka Yönetim › Misafirler
--     listesine girer (sonraki girişler de böyle açılır). Listede zaten
--     varsa ücret ve not güncellenir, ad / telefon korunur.
--   · Anlaşmalı fiyat, Büyük araç ve Otopark anahtarı gider; oto yıkama
--     kalır ve ödenir. Abonman, zaten misafir olan, peşin ödenmiş ya da puan
--     kullanılmış bilet isteyemez.
--
-- Misafir ücreti bilete yalnızca bu yoldan yazılır: biletler_misafir_guard
-- bir tek app.bilet_misafir = bilet kimliği iken değişime izin verir (066'nın
-- app.bilet_ucretsiz deseni); bu ayarı yalnızca bilet_misafir_uygula koyar.
--
-- Yeni bildirim türleri bu işlemde YALNIZCA tanımlanır; literal'leri yalnızca
-- PL/pgSQL gövdelerinde geçer (050'nin deseni).
alter type public.bildirim_tur add value if not exists 'MISAFIR_TALEBI';
alter type public.bildirim_tur add value if not exists 'MISAFIR_KARAR';

-- ---------------------------------------------------------------- şema ----
-- misafir_talebi_by: bilet ACIK'tan çıkarken hep temizlenir (aşağıdaki
-- tetik), otopark_talebi_by gibi yabancı anahtar olabilir.
alter table public.biletler
  add column if not exists misafir_talebi_at    timestamptz,
  add column if not exists misafir_talebi_by    uuid references public.profiles(id) on delete set null,
  add column if not exists misafir_talebi_kurus integer
    check (misafir_talebi_kurus is null or misafir_talebi_kurus >= 0),
  add column if not exists misafir_talebi_sebep text
    check (misafir_talebi_sebep is null or char_length(misafir_talebi_sebep) between 1 and 200);

-- "Sorunlu olaylar"ın bekleyen listesi.
create index if not exists biletler_misafir_talebi_ix
  on public.biletler (misafir_talebi_at)
  where misafir_talebi_at is not null;

-- --------------------------------------------- bildirim_yonetici_turu ----
-- 108'in listesi + MISAFIR_TALEBI. MISAFIR_KARAR bilerek YOK: isteyene gider.
create or replace function public.bildirim_yonetici_turu(p_tur public.bildirim_tur)
returns boolean
language sql immutable as $fn$
  select p_tur::text in (
    'YENI_UYELIK','VARDIYA_FARK','TERK_EDILMIS','DOLULUK',
    'BILET_IPTAL','UCRET_DEGISIKLIGI','PUAN_KULLANIM','KAMERA',
    'KAMERA_HAREKET','VARDIYA_ACIK','ONAY_BEKLIYOR','PLAKA_SUPHE',
    'VARDIYA_KAPATMA','BILET_IPTAL_TALEBI','KAMERA_GERI_ACILDI',
    'KAMERA_GUNLUK','YENI_ABONMAN','UCRETSIZ_CIKIS','SURE_ASIMI',
    'PIN_KILIT','CIKIS_DUZELTILDI','OTOPARK_TALEBI','MISAFIR_TALEBI'
  );
$fn$;

-- ------------------------------------------------------------- bekçi ------
-- 107'nin gövdesi; tek fark ilk satırdaki istisna (yalnızca açık bilette ve
-- yalnızca bilet_misafir_uygula'nın koyduğu ayarla).
create or replace function public.biletler_misafir_guard() returns trigger
language plpgsql set search_path = public as $fn$
begin
  if new.misafir_kurus is distinct from old.misafir_kurus
     and not (old.durum = 'ACIK' and new.durum = 'ACIK'
              and coalesce(current_setting('app.bilet_misafir', true), '') = new.id::text) then
    raise exception 'Misafir ücreti bilette değiştirilemez.';
  end if;
  if new.misafir_kurus is not null then
    if new.anlasma_kurus is not null and new.anlasma_kurus is distinct from old.anlasma_kurus then
      raise exception 'Misafir araçta anlaşmalı fiyat kullanılmaz; sabit misafir ücreti geçerlidir.';
    end if;
    if new.ticari_kurus is not null and new.ticari_kurus is distinct from old.ticari_kurus then
      raise exception 'Misafir araçta büyük araç ücreti alınmaz.';
    end if;
    if new.giris_modu is not null and new.giris_modu is distinct from old.giris_modu then
      raise exception 'Misafir araçta giriş fişi seçenekleri kullanılmaz; sabit misafir ücreti geçerlidir.';
    end if;
  end if;
  return new;
end
$fn$;

-- ------------------------------------------------ uygunluk (iç, ortak) ----
-- İstek de onay da aynı koşulları denetler: onay anında bilet değişmiş
-- olabilir (peşin ödendi, puan kullanıldı).
create or replace function public.bilet_misafir_uygun(p_b public.biletler)
returns void
language plpgsql stable set search_path = public as $fn$
begin
  if p_b.durum <> 'ACIK' then
    raise exception 'Bilet açık değil; yalnızca içerideki araç sabit fiyatlı ya da misafir yapılabilir.';
  end if;
  if p_b.abonman_id is not null then
    raise exception 'Abonman araç sabit fiyatlı ya da misafir yapılamaz.';
  end if;
  if p_b.misafir_kurus is not null then
    raise exception 'Bu araç zaten misafir ya da sabit fiyatlı.';
  end if;
  if p_b.pesin_kurus is not null then
    raise exception 'Peşin ödenmiş bilet sabit fiyatlı ya da misafir yapılamaz.';
  end if;
  if coalesce(p_b.indirim_kurus, 0) > 0 or coalesce(p_b.puan_kullanilan, 0) > 0 then
    raise exception 'Bu bilette puan kullanılmış; sabit fiyatlı ya da misafir yapılamaz.';
  end if;
end
$fn$;

-- -------------------------------------------------- uygula (iç) -----------
-- Bileti sabit fiyatlı / misafir yapar ve plakayı listeye yazar. Yetki ve
-- iz çağıranda. Kimseye açık değil.
create or replace function public.bilet_misafir_uygula(
  p_bilet_id uuid, p_kurus integer, p_sebep text, p_talep_eden uuid)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_b public.biletler;
begin
  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  perform public.bilet_misafir_uygun(v_b);

  perform set_config('app.bilet_misafir', p_bilet_id::text, true);
  update public.biletler set
    misafir_kurus        = p_kurus,
    anlasma_kurus        = null,
    anlasma_bitis        = null,
    anlasma_fazla_at     = null,
    giris_modu           = null,
    ticari_kurus         = null,
    ticari_at            = null,
    otopark_kapali_at    = null,
    otopark_kapali_by    = null,
    otopark_talebi_at    = null,
    otopark_talebi_by    = null,
    misafir_talebi_at    = null,
    misafir_talebi_by    = null,
    misafir_talebi_kurus = null,
    misafir_talebi_sebep = null
  where id = p_bilet_id;
  perform set_config('app.bilet_misafir', '', true);

  -- Liste: yeni plaka biletteki adla girer (telefon yazılmaz: biçimi
  -- listeninkinden gevşek olabilir); varsa ücret ve not güncellenir.
  -- misafirler_audit izini yazar.
  insert into public.misafirler (plaka, musteri_ad, ucret_kurus, notlar, olusturan)
  values (v_b.plaka, left(coalesce(btrim(v_b.musteri_ad), ''), 80), p_kurus, p_sebep,
          coalesce(auth.uid(), p_talep_eden))
  on conflict (plaka) do update
    set ucret_kurus = excluded.ucret_kurus,
        notlar      = excluded.notlar;
end
$fn$;

-- ------------------------------------------------- bilet_misafir_iste -----
-- p_kurus: 0 = Misafir, > 0 = Sabit fiyatlı. Döner: 'UYGULANDI' (Yönetici)
-- | 'BEKLIYOR' (Personel).
create or replace function public.bilet_misafir_iste(p_bilet_id uuid, p_kurus integer, p_sebep text)
returns text
language plpgsql security definer set search_path = public as $fn$
declare
  v_b     public.biletler;
  v_sebep text := nullif(btrim(coalesce(p_sebep, '')), '');
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if v_sebep is null then
    raise exception 'Sebep zorunludur.';
  end if;
  if char_length(v_sebep) > 200 then
    raise exception 'Sebep en çok 200 karakter olabilir.';
  end if;
  if p_kurus is null or p_kurus < 0 then
    raise exception 'Geçersiz ücret.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.misafir_talebi_at is not null then
    raise exception 'Bu bilet için sabit fiyatlı / misafir isteği zaten onay bekliyor.';
  end if;
  perform public.bilet_misafir_uygun(v_b);

  if public.is_yonetici() then
    perform public.bilet_misafir_uygula(p_bilet_id, p_kurus, v_sebep, auth.uid());
    perform public.audit('bilet_misafir', 'biletler', p_bilet_id,
      jsonb_build_object('plaka', v_b.plaka, 'kurus', p_kurus, 'sebep', v_sebep,
                         'anlasma_kurus', v_b.anlasma_kurus, 'ticari_kurus', v_b.ticari_kurus,
                         'otopark_kapali', v_b.otopark_kapali_at is not null));
    return 'UYGULANDI';
  end if;

  update public.biletler
     set misafir_talebi_at = now(), misafir_talebi_by = auth.uid(),
         misafir_talebi_kurus = p_kurus, misafir_talebi_sebep = v_sebep
   where id = p_bilet_id;
  perform public.audit('bilet_misafir_talebi', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'kurus', p_kurus, 'sebep', v_sebep));
  perform public.notify_yonetici('MISAFIR_TALEBI',
    case when p_kurus = 0 then 'Misafir isteği onay bekliyor'
         else 'Sabit fiyatlı isteği onay bekliyor' end,
    v_b.plaka || ' — ' || v_sebep, '/sorunlu');
  return 'BEKLIYOR';
end
$fn$;

-- ---------------------------------------------- bilet_misafir_geri_al -----
-- İsteyen (ya da başka bir görevli) bekleyen isteği geri çeker.
create or replace function public.bilet_misafir_geri_al(p_bilet_id uuid)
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
  if v_b.misafir_talebi_at is null or v_b.durum <> 'ACIK' then
    return;
  end if;
  update public.biletler
     set misafir_talebi_at = null, misafir_talebi_by = null,
         misafir_talebi_kurus = null, misafir_talebi_sebep = null
   where id = p_bilet_id;
  perform public.audit('bilet_misafir_talebi_geri', 'biletler', p_bilet_id,
    jsonb_build_object('talep_eden', v_b.misafir_talebi_by, 'plaka', v_b.plaka,
                       'kurus', v_b.misafir_talebi_kurus, 'sebep', v_b.misafir_talebi_sebep));
end
$fn$;

-- ----------------------------------------------- bilet_misafir_onayla -----
create or replace function public.bilet_misafir_onayla(p_bilet_id uuid)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_b public.biletler;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici sabit fiyatlı / misafir isteğine karar verebilir.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.misafir_talebi_at is null or v_b.durum <> 'ACIK' then
    raise exception 'Bu bilet için bekleyen bir sabit fiyatlı / misafir isteği yok.';
  end if;

  perform public.bilet_misafir_uygula(p_bilet_id, v_b.misafir_talebi_kurus,
                                      v_b.misafir_talebi_sebep, v_b.misafir_talebi_by);

  perform public.audit('bilet_misafir_onay', 'biletler', p_bilet_id,
    jsonb_build_object('talep_eden', v_b.misafir_talebi_by,
                       'talep_at', v_b.misafir_talebi_at,
                       'plaka', v_b.plaka, 'kurus', v_b.misafir_talebi_kurus,
                       'sebep', v_b.misafir_talebi_sebep));

  if v_b.misafir_talebi_by is not null then
    perform public.notify_kisi(v_b.misafir_talebi_by, 'MISAFIR_KARAR',
      case when v_b.misafir_talebi_kurus = 0 then 'Misafir onaylandı'
           else 'Sabit fiyat onaylandı' end,
      v_b.plaka || ' — isteğiniz onaylandı.', '/gise/bilet/' || p_bilet_id::text);
  end if;
end
$fn$;

-- ----------------------------------------------- bilet_misafir_reddet -----
create or replace function public.bilet_misafir_reddet(p_bilet_id uuid, p_sebep text)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_b     public.biletler;
  v_sebep text := nullif(btrim(coalesce(p_sebep, '')), '');
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici sabit fiyatlı / misafir isteğine karar verebilir.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.misafir_talebi_at is null or v_b.durum <> 'ACIK' then
    raise exception 'Bu bilet için bekleyen bir sabit fiyatlı / misafir isteği yok.';
  end if;

  update public.biletler
     set misafir_talebi_at = null, misafir_talebi_by = null,
         misafir_talebi_kurus = null, misafir_talebi_sebep = null
   where id = p_bilet_id;

  perform public.audit('bilet_misafir_ret', 'biletler', p_bilet_id,
    jsonb_build_object('talep_eden', v_b.misafir_talebi_by,
                       'talep_at', v_b.misafir_talebi_at,
                       'plaka', v_b.plaka, 'kurus', v_b.misafir_talebi_kurus,
                       'sebep', v_b.misafir_talebi_sebep, 'ret_sebep', v_sebep));

  if v_b.misafir_talebi_by is not null then
    perform public.notify_kisi(v_b.misafir_talebi_by, 'MISAFIR_KARAR',
      case when v_b.misafir_talebi_kurus = 0 then 'Misafir reddedildi'
           else 'Sabit fiyat reddedildi' end,
      v_b.plaka || ' — ' || coalesce(v_sebep, 'isteğiniz reddedildi.'),
      '/gise/bilet/' || p_bilet_id::text);
  end if;
end
$fn$;

-- ------------------------------------------- isteğin düşmesi (tetik) ----
-- 108'in bilet_otopark_talebi_temizle'si gibi: bilet ACIK'tan çıkınca
-- bekleyen istek düşer, iz kalır. Tam ücret alınır.
create or replace function public.bilet_misafir_talebi_temizle()
returns trigger
language plpgsql security definer set search_path = public as $fn$
begin
  if old.durum = 'ACIK' and new.durum <> 'ACIK' and old.misafir_talebi_at is not null then
    new.misafir_talebi_at    := null;
    new.misafir_talebi_by    := null;
    new.misafir_talebi_kurus := null;
    new.misafir_talebi_sebep := null;
    perform public.audit('bilet_misafir_talebi_dustu', 'biletler', old.id,
      jsonb_build_object('talep_eden', old.misafir_talebi_by, 'yeni_durum', new.durum,
                         'plaka', old.plaka, 'kurus', old.misafir_talebi_kurus));
  end if;
  return new;
end
$fn$;

drop trigger if exists bilet_misafir_talebi_temizle_tg on public.biletler;
create trigger bilet_misafir_talebi_temizle_tg
  before update on public.biletler
  for each row execute function public.bilet_misafir_talebi_temizle();

-- -------------------------------------------------------------- yetkiler ---
revoke all on function public.bilet_misafir_iste(uuid, integer, text) from public;
revoke all on function public.bilet_misafir_iste(uuid, integer, text) from anon, authenticated, service_role;
grant execute on function public.bilet_misafir_iste(uuid, integer, text) to authenticated;

revoke all on function public.bilet_misafir_geri_al(uuid) from public;
revoke all on function public.bilet_misafir_geri_al(uuid) from anon, authenticated, service_role;
grant execute on function public.bilet_misafir_geri_al(uuid) to authenticated;

revoke all on function public.bilet_misafir_onayla(uuid) from public;
revoke all on function public.bilet_misafir_onayla(uuid) from anon, authenticated, service_role;
grant execute on function public.bilet_misafir_onayla(uuid) to authenticated;

revoke all on function public.bilet_misafir_reddet(uuid, text) from public;
revoke all on function public.bilet_misafir_reddet(uuid, text) from anon, authenticated, service_role;
grant execute on function public.bilet_misafir_reddet(uuid, text) to authenticated;

revoke all on function public.bilet_misafir_uygun(public.biletler) from public;
revoke all on function public.bilet_misafir_uygun(public.biletler) from anon, authenticated, service_role;
revoke all on function public.bilet_misafir_uygula(uuid, integer, text, uuid) from public;
revoke all on function public.bilet_misafir_uygula(uuid, integer, text, uuid) from anon, authenticated, service_role;
revoke all on function public.bilet_misafir_talebi_temizle() from public;
revoke all on function public.bilet_misafir_talebi_temizle() from anon, authenticated, service_role;
revoke all on function public.biletler_misafir_guard() from public;
revoke all on function public.biletler_misafir_guard() from anon, authenticated, service_role;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  v_fn text;
begin
  foreach v_fn in array array['public.bilet_misafir_iste(uuid, integer, text)',
                              'public.bilet_misafir_geri_al(uuid)',
                              'public.bilet_misafir_onayla(uuid)',
                              'public.bilet_misafir_reddet(uuid, text)'] loop
    if not has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
    end if;
  end loop;
  foreach v_fn in array array['public.bilet_misafir_uygun(public.biletler)',
                              'public.bilet_misafir_uygula(uuid, integer, text, uuid)',
                              'public.bilet_misafir_talebi_temizle()',
                              'public.biletler_misafir_guard()'] loop
    if has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % kimseye açık olmamalı.', v_fn;
    end if;
  end loop;
end
$do$;

commit;
