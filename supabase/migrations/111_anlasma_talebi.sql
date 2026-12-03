-- ============================================================================
-- 111  Anlaşmalı fiyat isteği (Yönetici onayı)
-- ============================================================================

begin;

-- Sahip 03.12: Personel anlaşmalı fiyat verince "Sorunlu olaylar ›
-- Anlaşmalı fiyat"a düşer ve Yönetici onayını bekler (108 / 109 deseni).
--   · Yönetici kurar ya da değiştirirse hemen uygulanır (080 gibi) ve
--     bekleyen isteği siler.
--   · Personel kurar ya da değiştirirse İSTEK olur: bilet değişmez, tam
--     ücret (ya da eski anlaşma) geçerlidir. Yönetici onaylarsa anlaşma
--     girişten sayılarak kurulur; reddederse istek silinir. Araç önce
--     çıkarsa istek düşer. Her adımın izi kalır.
--   · Kaldırmak onay istemez (ücreti tarifeye geri döndürür).
--   · İstek, bugün reddedilecek bir anlaşmayı kabul etmez: değişiklik bir
--     alt işlemde gerçekten denenir ve geri alınır, böylece 080'in, tablo
--     bekçilerinin (Misafir, Peşin, Otopark kapalı) ve puan sınırının kendi
--     mesajları aynen döner.
-- bilet_anlasma'nın imzası aynı kalır (istemciler değişmez); uygulayan
-- gövde bilet_anlasma_uygula'ya taşınır. Peşin (giris_fisi_bas) anlaşma
-- sütunlarını kendisi yazar, bu işlem ona dokunmaz.
--
-- Yeni bildirim türleri bu işlemde YALNIZCA tanımlanır; literal'leri yalnızca
-- PL/pgSQL gövdelerinde geçer (050'nin deseni).
alter type public.bildirim_tur add value if not exists 'ANLASMA_TALEBI';
alter type public.bildirim_tur add value if not exists 'ANLASMA_KARAR';

do $$
begin
  if to_regprocedure('public.bilet_misafir_iste(uuid, integer, text)') is null then
    raise exception '111: 109 koşulmamış — bilet_misafir_iste yok';
  end if;
end $$;

-- ---------------------------------------------------------------- şema ----
alter table public.biletler
  add column if not exists anlasma_talebi_at    timestamptz,
  add column if not exists anlasma_talebi_by    uuid references public.profiles(id) on delete set null,
  add column if not exists anlasma_talebi_kurus integer
    check (anlasma_talebi_kurus is null or anlasma_talebi_kurus > 0),
  add column if not exists anlasma_talebi_saat  integer
    check (anlasma_talebi_saat is null or anlasma_talebi_saat between 1 and 2160);

-- "Sorunlu olaylar"ın bekleyen listesi.
create index if not exists biletler_anlasma_talebi_ix
  on public.biletler (anlasma_talebi_at)
  where anlasma_talebi_at is not null;

-- --------------------------------------------- bildirim_yonetici_turu ----
-- 109'un listesi + ANLASMA_TALEBI. ANLASMA_KARAR bilerek YOK: isteyene gider.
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
    'ANLASMA_TALEBI'
  );
$fn$;

-- -------------------------------------------------- uygula (iç) -----------
-- 080'in bilet_anlasma gövdesi (yetki denetimi hariç) + kurulunca bekleyen
-- isteği siler. p_kurus null → kaldır. Kimseye açık değil.
create or replace function public.bilet_anlasma_uygula(p_bilet_id uuid, p_kurus integer, p_saat integer)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_b    public.biletler;
  v_yeni public.biletler;
begin
  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.durum <> 'ACIK' then
    raise exception 'Bilet açık değil; anlaşma yalnızca araç içerideyken değiştirilebilir.';
  end if;
  if v_b.abonman_id is not null then
    raise exception 'Abonmanlı araca anlaşmalı fiyat gerekmez.';
  end if;

  v_yeni := v_b;
  if p_kurus is null then
    if v_b.anlasma_kurus is null then
      return;
    end if;
    v_yeni.anlasma_kurus := null;
    v_yeni.anlasma_bitis := null;
  else
    if p_kurus <= 0 then
      raise exception 'Anlaşma fiyatı sıfırdan büyük olmalı.';
    end if;
    if p_saat is null or p_saat < 1 or p_saat > 2160 then
      raise exception 'Anlaşma süresi 1 saat ile 90 gün arasında olmalı.';
    end if;
    v_yeni.anlasma_kurus := p_kurus;
    v_yeni.anlasma_bitis := v_b.giris_at + make_interval(hours => p_saat);
  end if;
  v_yeni.anlasma_fazla_at := null;
  v_yeni.anlasma_bildirim_at := null;

  if v_b.indirim_kurus > public.bilet_ucreti(v_yeni, now()) then
    raise exception 'Kullanılan puan ücretten fazla. Önce puan kullanımını geri alın.';
  end if;

  update public.biletler
     set anlasma_kurus = v_yeni.anlasma_kurus,
         anlasma_bitis = v_yeni.anlasma_bitis,
         anlasma_fazla_at = null,
         anlasma_bildirim_at = null
   where id = p_bilet_id;

  -- Kurulan anlaşma bekleyen isteğin yerini alır (kaldırmak dokunmaz).
  if p_kurus is not null and v_b.anlasma_talebi_at is not null then
    update public.biletler
       set anlasma_talebi_at = null, anlasma_talebi_by = null,
           anlasma_talebi_kurus = null, anlasma_talebi_saat = null
     where id = p_bilet_id;
  end if;

  perform public.audit('bilet_anlasma', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'kurus', p_kurus, 'saat', p_saat,
                       'onceki_kurus', v_b.anlasma_kurus, 'onceki_bitis', v_b.anlasma_bitis));

  if p_kurus is not null then
    perform public.notify_yonetici('ANLASMA', 'Anlaşmalı fiyat',
      v_b.plaka || ' — ' || (p_kurus / 100.0)::numeric(12,2) || ' ₺, '
        || to_char(v_yeni.anlasma_bitis at time zone 'Europe/Istanbul', 'DD.MM HH24:MI')
        || '''e kadar',
      '/gise/bilet/' || p_bilet_id);
  end if;
end
$fn$;

-- ------------------------------------------------------ bilet_anlasma -----
-- Aynı imza. Kaldırmak ve Yöneticinin kurması hemen uygulanır; Personel'in
-- kurması / değiştirmesi istek olur.
create or replace function public.bilet_anlasma(p_bilet_id uuid, p_kurus integer, p_saat integer)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_b public.biletler;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;

  if p_kurus is null or public.is_yonetici() then
    perform public.bilet_anlasma_uygula(p_bilet_id, p_kurus, p_saat);
    return;
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.durum <> 'ACIK' then
    raise exception 'Bilet açık değil; anlaşma yalnızca araç içerideyken değiştirilebilir.';
  end if;
  if v_b.abonman_id is not null then
    raise exception 'Abonmanlı araca anlaşmalı fiyat gerekmez.';
  end if;
  if v_b.anlasma_talebi_at is not null then
    raise exception 'Bu bilet için anlaşmalı fiyat isteği zaten onay bekliyor.';
  end if;

  -- Deneme: değişiklik gerçekten yapılır ve alt işlemle geri alınır. Her
  -- ret kendi mesajıyla dışarı çıkar; yalnızca bizim işaretimiz yutulur.
  begin
    perform public.bilet_anlasma_uygula(p_bilet_id, p_kurus, p_saat);
    raise exception using errcode = 'OT111', message = 'anlaşma denemesi geri alınır';
  exception when sqlstate 'OT111' then
    null;
  end;

  update public.biletler
     set anlasma_talebi_at = now(), anlasma_talebi_by = auth.uid(),
         anlasma_talebi_kurus = p_kurus, anlasma_talebi_saat = p_saat
   where id = p_bilet_id;
  perform public.audit('bilet_anlasma_talebi', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'kurus', p_kurus, 'saat', p_saat,
                       'onceki_kurus', v_b.anlasma_kurus));
  perform public.notify_yonetici('ANLASMA_TALEBI', 'Anlaşmalı fiyat onay bekliyor',
    v_b.plaka || ' — ' || (p_kurus / 100.0)::numeric(12,2) || ' ₺, '
      || case when p_saat % 24 = 0 then (p_saat / 24)::text || ' gün'
              else p_saat::text || ' saat' end,
    '/sorunlu');
end
$fn$;

-- ---------------------------------------------- bilet_anlasma_geri_al -----
-- İsteyen (ya da başka bir görevli) bekleyen isteği geri çeker.
create or replace function public.bilet_anlasma_geri_al(p_bilet_id uuid)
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
  if v_b.anlasma_talebi_at is null or v_b.durum <> 'ACIK' then
    return;
  end if;
  update public.biletler
     set anlasma_talebi_at = null, anlasma_talebi_by = null,
         anlasma_talebi_kurus = null, anlasma_talebi_saat = null
   where id = p_bilet_id;
  perform public.audit('bilet_anlasma_talebi_geri', 'biletler', p_bilet_id,
    jsonb_build_object('talep_eden', v_b.anlasma_talebi_by, 'plaka', v_b.plaka,
                       'kurus', v_b.anlasma_talebi_kurus, 'saat', v_b.anlasma_talebi_saat));
end
$fn$;

-- ----------------------------------------------- bilet_anlasma_onayla -----
-- Onay anında her şey yeniden denetlenir (bilet_anlasma_uygula).
create or replace function public.bilet_anlasma_onayla(p_bilet_id uuid)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_b public.biletler;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici anlaşmalı fiyat isteğine karar verebilir.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.anlasma_talebi_at is null or v_b.durum <> 'ACIK' then
    raise exception 'Bu bilet için bekleyen bir anlaşmalı fiyat isteği yok.';
  end if;

  perform public.bilet_anlasma_uygula(p_bilet_id, v_b.anlasma_talebi_kurus, v_b.anlasma_talebi_saat);

  perform public.audit('bilet_anlasma_onay', 'biletler', p_bilet_id,
    jsonb_build_object('talep_eden', v_b.anlasma_talebi_by,
                       'talep_at', v_b.anlasma_talebi_at,
                       'plaka', v_b.plaka, 'kurus', v_b.anlasma_talebi_kurus,
                       'saat', v_b.anlasma_talebi_saat));

  if v_b.anlasma_talebi_by is not null then
    perform public.notify_kisi(v_b.anlasma_talebi_by, 'ANLASMA_KARAR', 'Anlaşmalı fiyat onaylandı',
      v_b.plaka || ' — isteğiniz onaylandı.', '/gise/bilet/' || p_bilet_id::text);
  end if;
end
$fn$;

-- ----------------------------------------------- bilet_anlasma_reddet -----
create or replace function public.bilet_anlasma_reddet(p_bilet_id uuid, p_sebep text)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_b     public.biletler;
  v_sebep text := nullif(btrim(coalesce(p_sebep, '')), '');
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici anlaşmalı fiyat isteğine karar verebilir.';
  end if;
  if char_length(v_sebep) > 200 then
    raise exception 'Sebep en çok 200 karakter olabilir.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.anlasma_talebi_at is null or v_b.durum <> 'ACIK' then
    raise exception 'Bu bilet için bekleyen bir anlaşmalı fiyat isteği yok.';
  end if;

  update public.biletler
     set anlasma_talebi_at = null, anlasma_talebi_by = null,
         anlasma_talebi_kurus = null, anlasma_talebi_saat = null
   where id = p_bilet_id;

  perform public.audit('bilet_anlasma_ret', 'biletler', p_bilet_id,
    jsonb_build_object('talep_eden', v_b.anlasma_talebi_by,
                       'talep_at', v_b.anlasma_talebi_at,
                       'plaka', v_b.plaka, 'kurus', v_b.anlasma_talebi_kurus,
                       'saat', v_b.anlasma_talebi_saat, 'ret_sebep', v_sebep));

  if v_b.anlasma_talebi_by is not null then
    perform public.notify_kisi(v_b.anlasma_talebi_by, 'ANLASMA_KARAR', 'Anlaşmalı fiyat reddedildi',
      v_b.plaka || ' — ' || coalesce(v_sebep, 'isteğiniz reddedildi.'),
      '/gise/bilet/' || p_bilet_id::text);
  end if;
end
$fn$;

-- ------------------------------------------- isteğin düşmesi (tetik) ----
-- 109'un bilet_misafir_talebi_temizle'si gibi: bilet ACIK'tan çıkınca
-- bekleyen istek düşer, iz kalır.
create or replace function public.bilet_anlasma_talebi_temizle()
returns trigger
language plpgsql security definer set search_path = public as $fn$
begin
  if old.durum = 'ACIK' and new.durum <> 'ACIK' and old.anlasma_talebi_at is not null then
    new.anlasma_talebi_at    := null;
    new.anlasma_talebi_by    := null;
    new.anlasma_talebi_kurus := null;
    new.anlasma_talebi_saat  := null;
    perform public.audit('bilet_anlasma_talebi_dustu', 'biletler', old.id,
      jsonb_build_object('talep_eden', old.anlasma_talebi_by, 'yeni_durum', new.durum,
                         'plaka', old.plaka, 'kurus', old.anlasma_talebi_kurus,
                         'saat', old.anlasma_talebi_saat));
  end if;
  return new;
end
$fn$;

drop trigger if exists bilet_anlasma_talebi_temizle_tg on public.biletler;
create trigger bilet_anlasma_talebi_temizle_tg
  before update on public.biletler
  for each row execute function public.bilet_anlasma_talebi_temizle();

-- -------------------------------------------------------------- yetkiler ---
revoke all on function public.bilet_anlasma(uuid, integer, integer) from public;
revoke all on function public.bilet_anlasma(uuid, integer, integer) from anon, authenticated, service_role;
grant execute on function public.bilet_anlasma(uuid, integer, integer) to authenticated;

revoke all on function public.bilet_anlasma_geri_al(uuid) from public;
revoke all on function public.bilet_anlasma_geri_al(uuid) from anon, authenticated, service_role;
grant execute on function public.bilet_anlasma_geri_al(uuid) to authenticated;

revoke all on function public.bilet_anlasma_onayla(uuid) from public;
revoke all on function public.bilet_anlasma_onayla(uuid) from anon, authenticated, service_role;
grant execute on function public.bilet_anlasma_onayla(uuid) to authenticated;

revoke all on function public.bilet_anlasma_reddet(uuid, text) from public;
revoke all on function public.bilet_anlasma_reddet(uuid, text) from anon, authenticated, service_role;
grant execute on function public.bilet_anlasma_reddet(uuid, text) to authenticated;

revoke all on function public.bilet_anlasma_uygula(uuid, integer, integer) from public;
revoke all on function public.bilet_anlasma_uygula(uuid, integer, integer) from anon, authenticated, service_role;
revoke all on function public.bilet_anlasma_talebi_temizle() from public;
revoke all on function public.bilet_anlasma_talebi_temizle() from anon, authenticated, service_role;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  v_fn text;
begin
  foreach v_fn in array array['public.bilet_anlasma(uuid, integer, integer)',
                              'public.bilet_anlasma_geri_al(uuid)',
                              'public.bilet_anlasma_onayla(uuid)',
                              'public.bilet_anlasma_reddet(uuid, text)'] loop
    if not has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
    end if;
  end loop;
  foreach v_fn in array array['public.bilet_anlasma_uygula(uuid, integer, integer)',
                              'public.bilet_anlasma_talebi_temizle()'] loop
    if has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % kimseye açık olmamalı.', v_fn;
    end if;
  end loop;
end
$do$;

commit;
