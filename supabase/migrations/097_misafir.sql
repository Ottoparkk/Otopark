-- ============================================================
-- 097  Misafir listesi: sabit ücretli plakalar
-- ============================================================
begin;

-- Sahip 29.11: Yönetim'de bir Misafir bölümü. Listedeki plaka girdiğinde
-- tarife yerine bir sabit ücret öder — ziyaret başına bir kez, ne kadar
-- kalırsa kalsın (0 TL: ödeme alınmaz). Misafir biletinde anlaşmalı fiyat,
-- ticari araç ve giriş fişi seçenekleri yoktur; yalnızca oto yıkama
-- eklenebilir. Liste şimdilik yalnızca Yönetici'nindir; kayıt bitmez,
-- Yönetici düzenler (plaka dahil) ya da siler.
--
-- Biletin ücreti GİRİŞ ANINDA bilete yazılır (`biletler.misafir_kurus`):
-- misafir sonradan düzenlense de içerideki bilet değişmez — tarife
-- sürümlemesi ve abonman_id ile aynı kural.

-- ------------------------------------------------------------- tablo ------
create table public.misafirler (
  id           uuid primary key default gen_random_uuid(),
  -- Aynı biçim abonmanlar.plaka ile (001). Plaka bir kez listede olur.
  plaka        text not null unique check (plaka ~ '^[A-Z0-9]{2,15}$'),
  musteri_ad   text not null default '' check (char_length(musteri_ad) <= 80),
  -- abonmanlar.musteri_tel ile birebir: on hane, sıfırla başlamaz.
  musteri_tel  text check (musteri_tel is null or musteri_tel ~ '^[1-9][0-9]{9}$'),
  ucret_kurus  integer not null check (ucret_kurus >= 0),
  notlar       text check (notlar is null or char_length(notlar) <= 500),
  olusturan    uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at   timestamptz not null default now()
);

-- Yeni tablo otomatik yetki almaz (Supabase 30.10'dan beri); yalnızca
-- giriş yapmışa verilir, satırları RLS keser: yalnızca Yönetici.
revoke all on public.misafirler from public, anon, authenticated, service_role;
grant select, insert, update, delete on public.misafirler to authenticated;
alter table public.misafirler enable row level security;

create policy misafirler_select on public.misafirler
  for select to authenticated using (public.is_yonetici());
create policy misafirler_insert on public.misafirler
  for insert to authenticated with check (public.is_yonetici());
create policy misafirler_update on public.misafirler
  for update to authenticated using (public.is_yonetici()) with check (public.is_yonetici());
create policy misafirler_delete on public.misafirler
  for delete to authenticated using (public.is_yonetici());

-- Her yazım audit'e: istemci tabloya doğrudan yazar (abonman düzenlemesi
-- gibi), iz tetikte tutulur.
create or replace function public.misafirler_audit() returns trigger
language plpgsql security definer set search_path = public as $fn$
begin
  if tg_op = 'INSERT' then
    perform public.audit('misafir_ekle', 'misafirler', new.id,
      jsonb_build_object('plaka', new.plaka, 'ucret_kurus', new.ucret_kurus));
    return new;
  elsif tg_op = 'UPDATE' then
    perform public.audit('misafir_guncelle', 'misafirler', new.id,
      jsonb_build_object('eski', to_jsonb(old) - 'created_at' - 'olusturan',
                         'yeni', to_jsonb(new) - 'created_at' - 'olusturan'));
    return new;
  else
    perform public.audit('misafir_sil', 'misafirler', old.id,
      jsonb_build_object('plaka', old.plaka, 'ucret_kurus', old.ucret_kurus));
    return old;
  end if;
end
$fn$;

create trigger misafirler_audit
  after insert or update or delete on public.misafirler
  for each row execute function public.misafirler_audit();

-- ------------------------------------------------------ biletin ücreti -----
alter table public.biletler
  add column if not exists misafir_kurus integer check (misafir_kurus is null or misafir_kurus >= 0);

-- Bilet hangi yoldan açılırsa açılsın (bilet_ac, saatli giriş, Çözülmemiş
-- kart, kameranın bütün yolları — hepsi bilet_ac'a çıkar) misafir ücreti
-- burada yazılır; 030'un büyük bilet_ac gövdesi değişmez. Abonman önce
-- gelir: geçerli abonmanı olan plaka abonman olarak girer. Kapıda yazılan
-- müşteri adı/telefonu ezilmez; boşsa misafirinki yazılır.
-- SECURITY DEFINER: misafirler'i yalnızca Yönetici görür, bileti Personel
-- ya da kamera açar.
create or replace function public.biletler_misafir_ac() returns trigger
language plpgsql security definer set search_path = public as $fn$
declare
  v_m public.misafirler;
begin
  new.misafir_kurus := null;
  if new.abonman_id is not null then
    return new;
  end if;
  select * into v_m from public.misafirler m where m.plaka = new.plaka;
  if found then
    new.misafir_kurus := v_m.ucret_kurus;
    new.musteri_ad  := coalesce(new.musteri_ad, nullif(btrim(v_m.musteri_ad), ''));
    new.musteri_tel := coalesce(new.musteri_tel, v_m.musteri_tel);
  end if;
  return new;
end
$fn$;

create trigger biletler_misafir_ac
  before insert on public.biletler
  for each row execute function public.biletler_misafir_ac();

-- Misafir ücreti bilette hiçbir yoldan değişmez (kapanmış bilet zaten
-- biletler_immutable_guard'da; bu açık bileti de kapsar). Misafir biletinde
-- anlaşma, ticari ve giriş fişi modu reddedilir — bilet_anlasma,
-- bilet_ticari, giris_fisi_bas ve bilet_cikis_duzelt'in ticari dalı bu tek
-- tetikle kapanır; büyük gövdeler yeniden yazılmaz.
create or replace function public.biletler_misafir_guard() returns trigger
language plpgsql set search_path = public as $fn$
begin
  if new.misafir_kurus is distinct from old.misafir_kurus then
    raise exception 'Misafir ücreti bilette değiştirilemez.';
  end if;
  if new.misafir_kurus is not null then
    if new.anlasma_kurus is not null and new.anlasma_kurus is distinct from old.anlasma_kurus then
      raise exception 'Misafir araçta anlaşmalı fiyat kullanılmaz; sabit misafir ücreti geçerlidir.';
    end if;
    if new.ticari_kurus is not null and new.ticari_kurus is distinct from old.ticari_kurus then
      raise exception 'Misafir araçta ticari araç ücreti alınmaz.';
    end if;
    if new.giris_modu is not null and new.giris_modu is distinct from old.giris_modu then
      raise exception 'Misafir araçta giriş fişi seçenekleri kullanılmaz; sabit misafir ücreti geçerlidir.';
    end if;
  end if;
  return new;
end
$fn$;

create trigger biletler_misafir_guard
  before update on public.biletler
  for each row execute function public.biletler_misafir_guard();

-- ------------------------------------------------------- tek fiyat yeri ---
-- 094'ün gövdesi; tek fark misafir dalı (abonmandan sonra): ziyaret başına
-- sabit ücret, süre/aşım/ticari yok, yıkama üstüne eklenir.
create or replace function public.bilet_ucreti(p_b public.biletler, p_cikis timestamptz)
returns integer
language sql stable set search_path = public as $$
  select (case
            when p_b.abonman_id is not null then 0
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
-- 082'nin gövdeleri; tek fark misafir: ücreti süreyle büyümez, karar yok.
create or replace function public.bilet_asim_bekliyor(p_b public.biletler, p_cikis timestamptz)
returns boolean
language sql stable set search_path = public as $$
  select p_b.abonman_id is null
     and p_b.misafir_kurus is null                                     -- 097
     and p_b.anlasma_kurus is null
     and p_b.asim_karar is null
     and p_b.ucretsiz_sebep is null
     and not coalesce(p_b.ucret_degistirildi, false)
     and coalesce(public.ucret_hesapla(p_b.giris_at, p_cikis, p_b.tarife_id)
                  > public.ilk_kademe_kurus(p_b.tarife_id), false);
$$;

create or replace function public.bilet_asim_onizle(p_bilet_id uuid)
returns table (ilk_kurus integer, tam_kurus integer)
language plpgsql stable security definer set search_path = public as $$
declare
  v_b   public.biletler;
  v_ilk integer;
  v_tam integer;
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
  v_tam := public.ucret_hesapla(v_b.giris_at, coalesce(v_b.cikis_at, now()), v_b.tarife_id);
  if v_tam <= v_ilk then
    return;
  end if;
  return query select v_ilk, v_tam;
end $$;

-- ---------------------------------------------------------- kapıda --------
-- Kapıdaki Personel listeyi göremez; girişte plakanın misafir ücretini
-- bununla görür (abonman_gecerli_mi gibi). Listede yoksa satır dönmez.
create or replace function public.misafir_bul(p_plaka text)
returns table (ucret_kurus integer, musteri_ad text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  return query
  select m.ucret_kurus, m.musteri_ad
    from public.misafirler m
   where m.plaka = public.normalize_plaka(p_plaka);
end $$;

-- ------------------------------------------------------------ yetkiler ----
revoke all on function public.misafir_bul(text)          from public, anon, authenticated, service_role;
revoke all on function public.misafirler_audit()         from public, anon, authenticated, service_role;
revoke all on function public.biletler_misafir_ac()      from public, anon, authenticated, service_role;
revoke all on function public.biletler_misafir_guard()   from public, anon, authenticated, service_role;
grant execute on function public.misafir_bul(text) to authenticated;

do $do$
begin
  if not has_function_privilege('authenticated', 'public.misafir_bul(text)', 'execute')
     or has_function_privilege('anon', 'public.misafir_bul(text)', 'execute')
     or has_function_privilege('service_role', 'public.misafir_bul(text)', 'execute') then
    raise exception 'DOĞRULAMA: misafir_bul yalnızca authenticated''a açık olmalı.';
  end if;
  if has_function_privilege('authenticated', 'public.biletler_misafir_ac()', 'execute')
     or has_function_privilege('authenticated', 'public.biletler_misafir_guard()', 'execute')
     or has_function_privilege('authenticated', 'public.misafirler_audit()', 'execute')
     or has_function_privilege('anon', 'public.biletler_misafir_ac()', 'execute')
     or has_function_privilege('service_role', 'public.biletler_misafir_ac()', 'execute') then
    raise exception 'DOĞRULAMA: 097 tetik fonksiyonları kimseye açık olmamalı.';
  end if;
  if has_table_privilege('anon', 'public.misafirler', 'SELECT')
     or has_table_privilege('service_role', 'public.misafirler', 'SELECT') then
    raise exception 'DOĞRULAMA: misafirler istemci dışı rollere açık.';
  end if;
end
$do$;

commit;
