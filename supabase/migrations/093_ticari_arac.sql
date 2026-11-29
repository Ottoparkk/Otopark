-- =====================================================================
-- 093  Ticari araç ücreti
-- =====================================================================
-- Sahibin isteği (29.11.2026): büyük (ticari) araçtan daha fazla alınır.
-- Yönetici "Ticari araç ücreti"ni tarifeye girer; personel bilete Giriş'te
-- ya da Tahsilat'ta (Hizmetler, Oto yıkama'nın altında) ekler. 078'in oto
-- yıkama deseni birebir:
--
--   * tarifeler.ticari_kurus — boş = düğme yok.
--   * biletler.ticari_kurus  — eklendiği andaki fiyat, bilete KİLİTLİ.
--   * biletler.ticari_at     — ne zaman eklendi. Kim eklediyse denetim
--     kaydında (078 ile aynı sebep: `_by` + `on delete set null` kapanmış
--     bilette biletler_immutable_guard'ı tetiklerdi).
--   * Sabit ek ücret, bir kez (sahip). Sahip: abonmanda ALINMAZ (abonman
--     otoparkı karşılar); anlaşmalı fiyatın ÜSTÜNE eklenmez (anlaşma
--     toplamdır). Süre aşımında hem ilk kademe hem tam ücretin üstüne eklenir.
--   * Tek fiyat yeri yine bilet_ucreti: bilet_kapat, kamera çıkışı, önizleme,
--     acik_bilet_ara'nın ücreti, fiş tahmini ve ücretsiz çıkışın bağışladığı
--     tutar kendiliğinden ticariyi içerir.
--   * Puan ticariyi ödeyebilir (otopark ücretidir); yıkamayı yine ödeyemez
--     (puan_kullan değişmedi).
--   * Kamera ticari eklemez; yalnızca insan (bilet_ticari). Bildirim yok
--     (yıkama gibi).
-- Smoke test: PASS 147–150 (73h ve 111 güncellendi).

begin;

-- ------------------------------------------------------------- sütunlar ---
alter table public.tarifeler
  add column if not exists ticari_kurus integer
    check (ticari_kurus is null or ticari_kurus > 0);

alter table public.biletler
  add column if not exists ticari_kurus integer
    check (ticari_kurus is null or ticari_kurus > 0),
  add column if not exists ticari_at timestamptz;

-- ------------------------------------------------------- bilet_ucreti -----
-- 082'nin gövdesi birebir; ticari yalnızca tarifeyle hesaplanan iki dala
-- (tam ücret ve ilk kademe) eklenir. Abonman 0, anlaşma kendi fiyatı.
-- Aynı imza: `create or replace` yetkileri (kimseye) korur.
create or replace function public.bilet_ucreti(p_b public.biletler, p_cikis timestamptz)
returns integer
language sql stable set search_path = public as $$
  select (case
            when p_b.abonman_id is not null then 0
            when p_b.anlasma_kurus is not null then
              p_b.anlasma_kurus
              + case when p_b.anlasma_fazla_at is not null
                     then public.ucret_hesapla(p_b.anlasma_bitis,
                                               greatest(p_cikis, p_b.anlasma_bitis),
                                               p_b.tarife_id)
                     else 0 end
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

-- -------------------------------------------------------- tarife (078) ----
-- 078'in gövdesi birebir + en sonda varsayılanlı `p_ticari_kurus`. İmza
-- değiştiği için 9 argümanlı sürüm düşürülür; mevcut 5–9 argümanlı çağrılar
-- aynen çalışır (ticari boş kalır).
drop function if exists public.tarife_guncelle(integer, integer, integer, integer, integer,
                                               public.tarife_tur, integer, jsonb, integer);

create or replace function public.tarife_guncelle(
  p_ucretsiz_dakika    integer,
  p_ilk_saat_kurus     integer,
  p_sonraki_saat_kurus integer,
  p_gunluk_tavan_kurus integer,
  p_kayip_bilet_kurus  integer,
  p_tur                public.tarife_tur default 'SURELI',
  p_sabit_kurus        integer default 0,
  p_kademeler          jsonb default null,
  p_yikama_kurus       integer default null,                      -- 078
  p_ticari_kurus       integer default null                       -- 093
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

  -- Sunucu tarafı sınır: istemcideki doğrulama yalnızca mesaj içindir.
  if v_sabit and coalesce(p_sabit_kurus, 0) <= 0 then
    raise exception 'Sabit tarifede ücret sıfırdan büyük olmalı.';
  end if;
  -- 078: boş = yıkama yok; girilirse sıfırdan büyük.
  if p_yikama_kurus is not null and p_yikama_kurus <= 0 then
    raise exception 'Oto yıkama ücreti sıfırdan büyük olmalı (ya da boş bırakılmalı).';
  end if;
  -- 093: boş = ticari araç düğmesi yok; girilirse sıfırdan büyük.
  if p_ticari_kurus is not null and p_ticari_kurus <= 0 then
    raise exception 'Ticari araç ücreti sıfırdan büyük olmalı (ya da boş bırakılmalı).';
  end if;
  if v_kademeli and not public.kademeler_gecerli(p_kademeler) then
    raise exception 'Kademe listesi geçersiz: kademeler artan sırada, son kademe 24 saatte bitmeli ve ücretler azalmamalı.';
  end if;

  -- Two concurrent edits must not both close the current row and race to
  -- insert; the partial unique index would refuse the loser with a confusing
  -- error instead of simply serialising.
  perform pg_advisory_xact_lock(hashtext('tarife'));

  select greatest(now(), t.gecerli_baslangic + interval '1 millisecond')
    into v_kesim
    from public.tarifeler t
   where t.gecerli_bitis is null;
  v_kesim := coalesce(v_kesim, now());

  update public.tarifeler set gecerli_bitis = v_kesim
   where gecerli_bitis is null;

  -- Kullanılmayan alanlar sıfırlanır: saklanan ama kullanılmayan bir sayı
  -- ileride "acaba bu mu geçerliydi" sorusunu doğurur (013). Kademe listesi
  -- yalnızca kademeli tarifede yazılır.
  insert into public.tarifeler (
    ucretsiz_dakika, ilk_saat_kurus, sonraki_saat_kurus,
    gunluk_tavan_kurus, kayip_bilet_kurus, tur, sabit_kurus, kademeler,
    gecerli_baslangic, olusturan, yikama_kurus, ticari_kurus)
  values (
    p_ucretsiz_dakika,
    case when v_sabit or v_kademeli then 0 else p_ilk_saat_kurus end,
    case when v_sabit or v_kademeli then 0 else p_sonraki_saat_kurus end,
    case when v_sabit or v_kademeli then 0 else p_gunluk_tavan_kurus end,
    p_kayip_bilet_kurus,
    p_tur,
    case when v_sabit then p_sabit_kurus else 0 end,
    case when v_kademeli then p_kademeler else null end,
    v_kesim, auth.uid(), p_yikama_kurus, p_ticari_kurus)
  returning id into v_id;

  perform public.audit('tarife_guncelle', 'tarifeler', v_id,
    jsonb_build_object('tur', p_tur,
                       'sabit', p_sabit_kurus,
                       'ilk_saat', p_ilk_saat_kurus,
                       'sonraki_saat', p_sonraki_saat_kurus,
                       'gunluk_tavan', p_gunluk_tavan_kurus,
                       'kademeler', case when v_kademeli then p_kademeler end,
                       'yikama', p_yikama_kurus,
                       'ticari', p_ticari_kurus));
  return v_id;
end $$;

-- ------------------------------------------- ticari araç ekle / kaldır ---
-- bilet_yikama (078) birebir + iki ret (sahip 29.11): abonmanlı araç ve
-- anlaşmalı fiyatlı bilet. Ekleme: zaten ekliyse aynı fiyat döner. Kaldırma:
-- kullanılmış puan ticarisiz ücretten fazlaysa reddedilir.
create or replace function public.bilet_ticari(p_bilet_id uuid, p_acik boolean)
returns integer
language plpgsql security definer set search_path = public as $$
declare
  v_b     public.biletler;
  v_yeni  public.biletler;
  v_fiyat integer;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.durum <> 'ACIK' then
    raise exception 'Bilet açık değil; ticari araç ücreti yalnızca araç içerideyken değiştirilebilir.';
  end if;

  if p_acik then
    if v_b.ticari_kurus is not null then
      return v_b.ticari_kurus;
    end if;
    if v_b.abonman_id is not null then
      raise exception 'Abonman araçta ticari araç ücreti alınmaz.';
    end if;
    if v_b.anlasma_kurus is not null then
      raise exception 'Anlaşmalı fiyatta ticari araç ücreti ayrıca alınmaz.';
    end if;
    select t.ticari_kurus into v_fiyat
      from public.tarifeler t where t.gecerli_bitis is null;
    if v_fiyat is null then
      raise exception 'Ticari araç ücreti tarifede tanımlı değil.';
    end if;
    update public.biletler set ticari_kurus = v_fiyat, ticari_at = now()
     where id = p_bilet_id;
  else
    if v_b.ticari_kurus is null then
      return null;
    end if;
    v_yeni := v_b;
    v_yeni.ticari_kurus := null;
    if v_b.indirim_kurus > public.bilet_ucreti(v_yeni, now()) then
      raise exception 'Kullanılan puan ücretten fazla. Önce puan kullanımını geri alın.';
    end if;
    v_fiyat := null;
    update public.biletler set ticari_kurus = null, ticari_at = null
     where id = p_bilet_id;
  end if;

  perform public.audit('bilet_ticari', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'acik', p_acik,
                       'kurus', coalesce(v_fiyat, v_b.ticari_kurus)));
  return v_fiyat;
end $$;

-- ------------------------------------------------------------- yetkiler ---
revoke all on function
  public.tarife_guncelle(integer, integer, integer, integer, integer,
                         public.tarife_tur, integer, jsonb, integer, integer)
  from public, anon, authenticated, service_role;
grant execute on function
  public.tarife_guncelle(integer, integer, integer, integer, integer,
                         public.tarife_tur, integer, jsonb, integer, integer)
  to authenticated;

revoke all on function public.bilet_ticari(uuid, boolean) from public;
revoke all on function public.bilet_ticari(uuid, boolean) from anon, authenticated, service_role;
grant execute on function public.bilet_ticari(uuid, boolean) to authenticated;

do $$
declare
  f_ucret  constant text := 'public.bilet_ucreti(public.biletler, timestamptz)';
  f_tarife constant text := 'public.tarife_guncelle(integer, integer, integer, integer, integer, public.tarife_tur, integer, jsonb, integer, integer)';
  f_ticari constant text := 'public.bilet_ticari(uuid, boolean)';
  f text;
begin
  if has_function_privilege('authenticated', f_ucret, 'execute')
     or has_function_privilege('anon', f_ucret, 'execute')
     or has_function_privilege('service_role', f_ucret, 'execute') then
    raise exception '093: bilet_ucreti kimseye açık olmamalı';
  end if;
  foreach f in array array[f_tarife, f_ticari] loop
    if not has_function_privilege('authenticated', f, 'execute')
       or has_function_privilege('anon', f, 'execute')
       or has_function_privilege('service_role', f, 'execute') then
      raise exception '093: % yalnızca authenticated için olmalı', f;
    end if;
  end loop;
  if to_regprocedure('public.tarife_guncelle(integer, integer, integer, integer, integer, public.tarife_tur, integer, jsonb, integer)') is not null then
    raise exception '093: eski tarife_guncelle imzası düşmedi';
  end if;
end $$;

commit;
