-- ============================================================================
-- 114  Çıkış düzenlemesi: ücret, çıkış saati ve Yönetici onayı
-- ============================================================================

begin;

-- Sahip 03.12: "Çıkışı düzelt" (095) ücreti ve çıkış saatini de değiştirir;
-- Personel'in her düzeltmesi Yönetici onayına gider ("Sorunlu olaylar ›
-- Çıkış düzenlemesi"), Yönetici'ninki hemen uygulanır.
--   · Yeni seçenekler: büyük oto yıkama (113), elle ücret (boş = hesaplanan)
--     ve çıkış saati (boş = aynı).
--   · Çıkış saati değişince ücret o saate göre yeniden hesaplanır
--     (bilet_ucreti, yeni hizmetlerle). Bilette elle verilmiş ücret varsa
--     (ucret_degistirildi) eski hesap sürer: yalnızca hizmet farkı eklenir
--     ya da düşer — elle ücreti kimse farkında olmadan silmesin diye.
--   · Elle ücret bütün ücrettir; ucret_degistirildi ve ucret_sebep yazılır.
--   · Kurallar 095 / 096 / 107'nin aynısı: kendi vardiyası (Personel),
--     borçsuz, ücretsiz çıkış verilmemiş, iptal isteği yok; peşinin ve
--     puanın altına inilmez; para 060 deseniyle karşı kayıt + yeni satır.
--   · Personel: istek bileti ve parayı DEĞİŞTİRMEZ. İstek, bugün
--     reddedilecek bir düzeltmeyi kabul etmez: değişiklik bir alt işlemde
--     gerçekten denenir ve geri alınır (111 deseni), böylece tablo
--     bekçilerinin (Misafir, Otopark kapalı) mesajları aynen döner.
--   · İstekler biletin sütunlarında değil, kendi tablosunda durur
--     (cikis_duzeltme_talepleri): kapanmış biletin kilidi dar kalır, geçmiş
--     (onay, ret, geri alma, düşme) silinmez.
--   · Onayda para satırları o anki açık vardiyaya yazılır (030'dan beri
--     kasanın tek vardiyası var; istek o vardiyada yapılmışsa aynısıdır).
--   · Bilet "Araç çıkmadı" ile yeniden açılırsa bekleyen istek düşer.
--
-- bilet_cikis_duzelt, _onizle ve _hesap'ın imzası değişir; eskileri
-- kaldırılır (istemciler bu sürümle birlikte güncellenir — önce bu göç).
--
-- Yeni bildirim türleri bu işlemde YALNIZCA tanımlanır; literal'leri yalnızca
-- PL/pgSQL gövdelerinde geçer (050'nin deseni).
alter type public.bildirim_tur add value if not exists 'CIKIS_DUZELT_TALEBI';
alter type public.bildirim_tur add value if not exists 'CIKIS_DUZELT_KARAR';

do $$
begin
  if to_regprocedure('public.bilet_buyuk_yikama(uuid, boolean)') is null then
    raise exception '114: 113 koşulmamış — bilet_buyuk_yikama yok';
  end if;
end $$;

-- ---------------------------------------------------------------- tablo ---
create table if not exists public.cikis_duzeltme_talepleri (
  id               uuid primary key default gen_random_uuid(),
  bilet_id         uuid not null references public.biletler(id) on delete cascade,
  -- İstenen değerler (Çıkışı düzelt ekranının seçimi olduğu gibi).
  yikama           boolean not null,
  yikama_buyuk     boolean not null default false,
  ticari           boolean not null,
  odeme_yontemi    public.odeme_yontemi,
  ucret_kurus      integer check (ucret_kurus is null or ucret_kurus >= 0),   -- null = hesaplanan
  cikis_at         timestamptz,                                                -- null = aynı
  sebep            text not null check (char_length(sebep) between 1 and 200),
  -- İstek anındaki hesap (Sorunlu olaylar kartı gösterir; onayda yeniden hesaplanır).
  yeni_ucret_kurus integer,
  talep_eden       uuid references public.profiles(id) on delete set null,
  talep_at         timestamptz not null default now(),
  vardiya_id       uuid references public.vardiyalar(id) on delete set null,
  durum            text not null default 'BEKLIYOR'
                   check (durum in ('BEKLIYOR','ONAYLANDI','REDDEDILDI','GERI_ALINDI','DUSTU')),
  karar_by         uuid references public.profiles(id) on delete set null,
  karar_at         timestamptz,
  ret_sebep        text check (ret_sebep is null or char_length(ret_sebep) <= 200)
);

-- Bilet başına tek bekleyen istek; Sorunlu olaylar'ın listesi.
create unique index if not exists cikis_duzeltme_talepleri_bekleyen_ux
  on public.cikis_duzeltme_talepleri (bilet_id) where durum = 'BEKLIYOR';
create index if not exists cikis_duzeltme_talepleri_talep_ix
  on public.cikis_duzeltme_talepleri (talep_at desc);

-- Yalnızca okunur: yazma işlemlerin (RPC) işidir. Yönetici hepsini, Personel
-- kendi isteklerini görür; rolsüz kullanıcı hiçbirini.
revoke all on table public.cikis_duzeltme_talepleri from public;
revoke all on table public.cikis_duzeltme_talepleri from anon, authenticated, service_role;
grant select on table public.cikis_duzeltme_talepleri to authenticated;
alter table public.cikis_duzeltme_talepleri enable row level security;
drop policy if exists cikis_duzeltme_talepleri_select on public.cikis_duzeltme_talepleri;
create policy cikis_duzeltme_talepleri_select on public.cikis_duzeltme_talepleri
  for select to authenticated
  using (public.is_staff() and (public.is_yonetici() or talep_eden = auth.uid()));

-- --------------------------------------------- bildirim_yonetici_turu ----
-- 112'nin listesi + CIKIS_DUZELT_TALEBI. CIKIS_DUZELT_KARAR bilerek YOK.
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
    'ANLASMA_TALEBI','UCRET_TALEBI','CIKIS_DUZELT_TALEBI'
  );
$fn$;

-- ----------------------------------------------------------------- tetik ---
-- 101'in gövdesi birebir; tek fark `app.bilet_duzelt` dalının dört yeni
-- sütunu: çıkış saati, elle ücret izi ve yıkama türü.
create or replace function public.biletler_immutable_guard() returns trigger
language plpgsql as $fn$
declare
  v_detach text[] := array[
    'park_yeri_id','vardiya_id','kapatan_vardiya_id','abonman_id',
    'giris_by','cikis_by','iptal_by',
    -- 066: ücretsiz çıkışı veren; profil silinirse `on delete set null`
    'ucretsiz_by',
    -- 082: aşım kararını veren
    'asim_karar_by',
    -- photo paths: nulled by the nightly retention purge, never money
    'giris_foto','cikis_foto',
    -- 101: aracın yakın planı — aynı saklama, aynı kural
    'giris_yakin','cikis_yakin',
    -- okuma kaydı silinirse referans düşer; para değil
    'plaka_okuma_id'
  ];
  v_old jsonb := to_jsonb(old);
  v_new jsonb := to_jsonb(new);
  v_key text;
begin
  if old.durum = 'ACIK' then
    return new;
  end if;

  if coalesce(current_setting('app.bilet_iptal', true), '') = old.id::text then
    return new;
  end if;

  -- 054: "Araç çıkmadı" — kameranın kapattığı, parası alınmamış bilet.
  if coalesce(current_setting('app.bilet_geri_ac', true), '') = old.id::text then
    return new;
  end if;

  if coalesce(current_setting('app.bilet_tahsil', true), '') = old.id::text then
    v_old := v_old - 'tahsil_kurus' - 'odeme_yontemi';
    v_new := v_new - 'tahsil_kurus' - 'odeme_yontemi';
  end if;

  -- 066: sonradan ücretsiz çıkış — yalnızca ücret ve ücretsiz çıkış izi
  -- değişebilir (koşulları `bilet_ucretsiz_cikis` denetler, app.bilet_tahsil
  -- gibi). Tahsil, yöntem, çıkış bilgileri ve geri kalan her şey değişmez.
  if coalesce(current_setting('app.bilet_ucretsiz', true), '') = old.id::text then
    v_old := v_old - 'ucret_kurus' - 'ucret_degistirildi' - 'ucret_sebep'
                   - 'ucretsiz_sebep' - 'ucretsiz_not' - 'ucretsiz_by' - 'ucretsiz_at';
    v_new := v_new - 'ucret_kurus' - 'ucret_degistirildi' - 'ucret_sebep'
                   - 'ucretsiz_sebep' - 'ucretsiz_not' - 'ucretsiz_by' - 'ucretsiz_at';
  end if;

  -- 082: kapanmış bilette süre aşımı kararı — yalnızca ücret ve karar izi
  -- (koşulları bilet_asim_karar denetler: ödeme alınmamış, kendi vardiyası).
  if coalesce(current_setting('app.bilet_asim', true), '') = old.id::text then
    v_old := v_old - 'ucret_kurus' - 'asim_karar' - 'asim_karar_by' - 'asim_karar_at';
    v_new := v_new - 'ucret_kurus' - 'asim_karar' - 'asim_karar_by' - 'asim_karar_at';
  end if;

  -- 095: Çıkışı düzelt — ücret, yıkama, ticari, tahsil ve yöntem.
  -- 114: + çıkış saati, elle ücret izi ve yıkama türü (koşulları ve para
  -- kayıtlarını bilet_cikis_duzelt_uygula yazar). Giriş, çıkışı veren,
  -- plaka ve geri kalan her şey değişmez.
  if coalesce(current_setting('app.bilet_duzelt', true), '') = old.id::text then
    v_old := v_old - 'ucret_kurus' - 'yikama_kurus' - 'yikama_at'
                   - 'ticari_kurus' - 'ticari_at' - 'tahsil_kurus' - 'odeme_yontemi'
                   - 'cikis_at' - 'ucret_degistirildi' - 'ucret_sebep' - 'yikama_buyuk';
    v_new := v_new - 'ucret_kurus' - 'yikama_kurus' - 'yikama_at'
                   - 'ticari_kurus' - 'ticari_at' - 'tahsil_kurus' - 'odeme_yontemi'
                   - 'cikis_at' - 'ucret_degistirildi' - 'ucret_sebep' - 'yikama_buyuk';
  end if;

  -- 054: kameranın kapattığı biletin çıkış fotoğrafı — yalnızca boşken.
  if coalesce(current_setting('app.kamera_foto', true), '') = old.id::text
     and old.cikis_foto is null then
    v_old := v_old - 'cikis_foto';
    v_new := v_new - 'cikis_foto';
  end if;

  -- 101: aynı bayrakla çıkışın yakın planı — yalnızca boşken (cikis_foto dolu
  -- olsa da; ikisi ayrı UPDATE ile yazılır).
  if coalesce(current_setting('app.kamera_foto', true), '') = old.id::text
     and old.cikis_yakin is null then
    v_old := v_old - 'cikis_yakin';
    v_new := v_new - 'cikis_yakin';
  end if;

  foreach v_key in array v_detach loop
    if v_new -> v_key <> 'null'::jsonb and v_new -> v_key is distinct from v_old -> v_key then
      raise exception
        'Kapanmış bilet değiştirilemez (bilet %). Düzeltme için karşı kayıt girin.', old.id;
    end if;
    v_old := v_old - v_key;
    v_new := v_new - v_key;
  end loop;

  if v_old = v_new then
    return new;
  end if;

  raise exception
    'Kapanmış bilet değiştirilemez (bilet %). Düzeltme için karşı kayıt girin.', old.id;
end
$fn$;

-- -------------------------------------------------------------- hesap ----
-- 107'nin gövdesi + büyük yıkama, elle ücret ve çıkış saati.
drop function if exists public.bilet_cikis_duzelt(uuid, boolean, boolean, public.odeme_yontemi, text);
drop function if exists public.bilet_cikis_duzelt_onizle(uuid, boolean, boolean);
drop function if exists public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean);

create or replace function public.bilet_cikis_duzelt_hesap(
  p_b            public.biletler,
  p_yikama       boolean,
  p_yikama_buyuk boolean,
  p_ticari       boolean,
  p_ucret        integer,
  p_cikis        timestamptz,
  out o_ucret  integer,
  out o_yikama integer,
  out o_buyuk  boolean,
  out o_ticari integer,
  out o_cikis  timestamptz,
  out o_eski   integer,
  out o_yeni   integer
)
language plpgsql stable set search_path = public as $fn$
declare
  v_ticari_sayilir boolean;   -- bu bilette ticari ücret ücrete giriyor mu
  v_eski_ticari    integer;   -- ücrete girmiş ticari tutarı
  v_tarife         integer;
  v_pesin          integer := coalesce(p_b.pesin_kurus, 0);
  v_nb             public.biletler;
begin
  if p_b.durum <> 'KAPALI' then
    raise exception 'Yalnızca çıkışı yapılmış bilet düzeltilir.';
  end if;
  if p_b.ucretsiz_sebep is not null then
    raise exception 'Ücretsiz çıkış verilmiş bilet düzeltilmez.';
  end if;
  if p_b.ucret_kurus - p_b.indirim_kurus - p_b.tahsil_kurus > 0 then
    raise exception 'Bu biletin ödemesi alınmamış; önce ödeme toplayın.';
  end if;
  if not (public.is_yonetici()
          or coalesce(p_b.kapatan_vardiya_id = public.acik_vardiyam(), false)) then
    raise exception 'Bu biletin çıkışını düzeltme yetkiniz yok.';
  end if;
  if p_b.iptal_talebi_at is not null then
    raise exception 'Bu bilet için iptal isteği onay bekliyor.';
  end if;

  -- 093 / 094 / 096: ticari abonmanda hiç, elle yazılan anlaşmada ayrıca
  -- alınmaz; Peşin modunda alınır (bilet_ucreti ile aynı kural).
  v_ticari_sayilir := p_b.abonman_id is null
                      and (p_b.anlasma_kurus is null
                           or p_b.giris_modu is not distinct from 'PESIN');
  v_eski_ticari := case when v_ticari_sayilir then coalesce(p_b.ticari_kurus, 0) else 0 end;

  if p_ticari and not v_ticari_sayilir then
    raise exception '%', case when p_b.abonman_id is not null
      then 'Büyük araç ücreti abonmanlı bilete eklenmez.'
      else 'Büyük araç ücreti elle yazılan anlaşmaya ayrıca eklenmez.' end;
  end if;

  -- Yıkama: aynı türde bilette olan fiyat korunur; yeni eklenen ya da türü
  -- değişen bugünün tarifesinden (113: normal ya da büyük).
  o_buyuk := p_yikama and coalesce(p_yikama_buyuk, false);
  if not p_yikama then
    o_yikama := null;
  elsif p_b.yikama_kurus is not null and coalesce(p_b.yikama_buyuk, false) = o_buyuk then
    o_yikama := p_b.yikama_kurus;
  else
    select case when o_buyuk then t.buyuk_yikama_kurus else t.yikama_kurus end into v_tarife
      from public.tarifeler t where t.gecerli_bitis is null
     order by t.gecerli_baslangic desc limit 1;
    if v_tarife is null then
      raise exception '%', case when o_buyuk then 'Tarifede büyük oto yıkama ücreti yok.'
                                else 'Tarifede oto yıkama ücreti yok.' end;
    end if;
    o_yikama := v_tarife;
  end if;

  -- Ticari: aynı. Sayılmayan (eski) ticari tutarına dokunulmaz.
  if not v_ticari_sayilir then
    o_ticari := p_b.ticari_kurus;
  elsif not p_ticari then
    o_ticari := null;
  elsif p_b.ticari_kurus is not null then
    o_ticari := p_b.ticari_kurus;
  else
    v_tarife := null;
    select t.ticari_kurus into v_tarife
      from public.tarifeler t where t.gecerli_bitis is null
     order by t.gecerli_baslangic desc limit 1;
    if v_tarife is null then
      raise exception 'Tarifede büyük araç ücreti yok.';
    end if;
    o_ticari := v_tarife;
  end if;

  -- 114: çıkış saati.
  o_cikis := coalesce(p_cikis, p_b.cikis_at);
  if o_cikis is distinct from p_b.cikis_at then
    if o_cikis <= p_b.giris_at then
      raise exception 'Çıkış girişten önce olamaz.';
    end if;
    if o_cikis > now() then
      raise exception 'Çıkış saati ileride olamaz.';
    end if;
  end if;

  -- 114: ücret. Elle yazılan bütün ücrettir. Saat değişince yeniden
  -- hesaplanır — bilette elle ücret yoksa. Yoksa 095'in fark hesabı.
  if p_ucret is not null then
    if p_ucret < 0 then
      raise exception 'Ücret negatif olamaz.';
    end if;
    o_ucret := p_ucret;
  elsif o_cikis is distinct from p_b.cikis_at and not coalesce(p_b.ucret_degistirildi, false) then
    v_nb := p_b;
    v_nb.yikama_kurus := o_yikama;
    v_nb.ticari_kurus := o_ticari;
    -- Abonmanda otopark ücretsizdir; yalnızca yıkama alınır (bilet_kapat gibi).
    o_ucret := case when p_b.abonman_id is not null then coalesce(o_yikama, 0)
                    else public.bilet_ucreti(v_nb, o_cikis) end;
  else
    o_ucret := p_b.ucret_kurus
               - coalesce(p_b.yikama_kurus, 0) - v_eski_ticari
               + coalesce(o_yikama, 0)
               + case when v_ticari_sayilir then coalesce(o_ticari, 0) else 0 end;
  end if;

  if o_ucret < v_pesin then
    raise exception 'Peşin ödenen tutarın (% ₺) altına inilemez.',
      (v_pesin / 100.0)::numeric(12,2);
  end if;
  if o_ucret < p_b.indirim_kurus then
    raise exception 'Puanla ödenen tutarın altına inilemez.';
  end if;

  o_eski := p_b.tahsil_kurus - v_pesin;
  o_yeni := o_ucret - p_b.indirim_kurus - v_pesin;
end
$fn$;

-- ------------------------------------------------------------ önizleme ---
create or replace function public.bilet_cikis_duzelt_onizle(
  p_bilet_id     uuid,
  p_yikama       boolean,
  p_yikama_buyuk boolean,
  p_ticari       boolean,
  p_ucret        integer,
  p_cikis        timestamptz
) returns table (ucret_kurus integer, cikista_eski integer, cikista_yeni integer)
language plpgsql stable security definer set search_path = public as $fn$
declare
  v_b public.biletler;
  h   record;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  select * into h from public.bilet_cikis_duzelt_hesap(
    v_b, coalesce(p_yikama, false), coalesce(p_yikama_buyuk, false), coalesce(p_ticari, false),
    p_ucret, p_cikis);
  ucret_kurus  := h.o_ucret;
  cikista_eski := h.o_eski;
  cikista_yeni := h.o_yeni;
  return next;
end
$fn$;

-- ------------------------------------------------------- uygula (iç) -----
-- 095'in bilet_cikis_duzelt gövdesi + saat, elle ücret ve yıkama türü.
-- Kimseye açık değil: Yönetici'nin düzeltmesi ve onay buradan geçer.
create or replace function public.bilet_cikis_duzelt_uygula(
  p_bilet_id      uuid,
  p_yikama        boolean,
  p_yikama_buyuk  boolean,
  p_ticari        boolean,
  p_odeme_yontemi public.odeme_yontemi,
  p_ucret         integer,
  p_cikis         timestamptz,
  p_sebep         text
) returns table (ucret_kurus integer, tahsil_kurus integer)
language plpgsql security definer set search_path = public as $fn$
declare
  v_b       public.biletler;
  v_sebep   text := btrim(coalesce(p_sebep, ''));
  h         record;
  v_yontem  public.odeme_yontemi;
  v_tahsil  integer;
  v_degisti boolean;
  v_para    boolean;
begin
  if v_sebep = '' then
    raise exception 'Sebep zorunludur.';
  end if;
  if char_length(v_sebep) > 200 then
    raise exception 'Sebep en çok 200 karakter olabilir.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;

  select * into h from public.bilet_cikis_duzelt_hesap(
    v_b, coalesce(p_yikama, false), coalesce(p_yikama_buyuk, false), coalesce(p_ticari, false),
    p_ucret, p_cikis);

  -- Çıkışta alınacak bir şey yoksa yöntem yok sayılır.
  v_yontem := case when h.o_yeni > 0 then p_odeme_yontemi else null end;
  if h.o_yeni > 0 and v_yontem is null then
    raise exception 'Ödeme yöntemi zorunludur.';
  end if;

  v_para := h.o_yeni <> h.o_eski
            or (h.o_yeni > 0 and v_yontem is distinct from v_b.odeme_yontemi);
  v_degisti := v_para
               or h.o_ucret <> v_b.ucret_kurus
               or h.o_yikama is distinct from v_b.yikama_kurus
               or h.o_buyuk is distinct from coalesce(v_b.yikama_buyuk, false)
               or h.o_ticari is distinct from v_b.ticari_kurus
               or h.o_cikis is distinct from v_b.cikis_at
               or (p_ucret is not null and not coalesce(v_b.ucret_degistirildi, false));
  if not v_degisti then
    raise exception 'Değişiklik yok.';
  end if;

  -- Para (060 / 094 deseni; peşin satırlara dokunulmaz): çıkışın canlı
  -- tahsilatları karşı kayıtla düşer, yeni tutar tek satır yazılır.
  if v_para then
    insert into public.tahsilatlar (
      tur, bilet_id, tutar_kurus, yontem, vardiya_id, iptal_of, created_by, aciklama)
    select t.tur, t.bilet_id, -t.tutar_kurus, t.yontem, public.acik_vardiyam(), t.id,
           auth.uid(), 'Çıkış düzeltildi'
      from public.tahsilatlar t
     where t.bilet_id = p_bilet_id
       and not t.pesin
       and t.iptal_of is null
       and t.tutar_kurus > 0
       and t.durum <> 'REDDEDILDI'
       and not exists (select 1 from public.tahsilatlar r where r.iptal_of = t.id);

    if h.o_yeni > 0 then
      insert into public.tahsilatlar (
        tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by, aciklama)
      values ('BILET', p_bilet_id, h.o_yeni, v_yontem, public.acik_vardiyam(),
              auth.uid(), 'Çıkış düzeltildi');
    end if;
  end if;

  v_tahsil := h.o_ucret - v_b.indirim_kurus;

  perform set_config('app.bilet_duzelt', p_bilet_id::text, true);
  update public.biletler b set
    ucret_kurus        = h.o_ucret,
    yikama_kurus       = h.o_yikama,
    yikama_buyuk       = h.o_buyuk,
    yikama_at          = case when h.o_yikama is null then null
                              when v_b.yikama_kurus is null then now()
                              else v_b.yikama_at end,
    ticari_kurus       = h.o_ticari,
    ticari_at          = case when h.o_ticari is null then null
                              when v_b.ticari_kurus is null then now()
                              else v_b.ticari_at end,
    tahsil_kurus       = v_tahsil,
    odeme_yontemi      = coalesce(v_yontem, v_b.pesin_yontem),
    cikis_at           = h.o_cikis,
    ucret_degistirildi = case when p_ucret is not null then true else v_b.ucret_degistirildi end,
    ucret_sebep        = case when p_ucret is not null then v_sebep else v_b.ucret_sebep end
  where b.id = p_bilet_id;
  perform set_config('app.bilet_duzelt', '', true);

  perform public.audit('bilet_cikis_duzeltildi', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'sebep', v_sebep,
                       'eski', jsonb_build_object(
                         'ucret', v_b.ucret_kurus, 'tahsil', v_b.tahsil_kurus,
                         'yontem', v_b.odeme_yontemi, 'yikama', v_b.yikama_kurus,
                         'buyuk', coalesce(v_b.yikama_buyuk, false),
                         'ticari', v_b.ticari_kurus, 'cikis', v_b.cikis_at,
                         'cikista', h.o_eski),
                       'yeni', jsonb_build_object(
                         'ucret', h.o_ucret, 'tahsil', v_tahsil,
                         'yontem', coalesce(v_yontem, v_b.pesin_yontem),
                         'yikama', h.o_yikama, 'buyuk', h.o_buyuk,
                         'ticari', h.o_ticari, 'cikis', h.o_cikis,
                         'elle', p_ucret is not null, 'cikista', h.o_yeni),
                       'pesin', v_b.pesin_kurus));
  perform public.notify_yonetici('CIKIS_DUZELTILDI', 'Çıkış düzeltildi',
    v_b.plaka || ' — ' || v_sebep,
    '/gise/bilet/' || p_bilet_id);

  ucret_kurus  := h.o_ucret;
  tahsil_kurus := v_tahsil;
  return next;
end
$fn$;

-- ------------------------------------------------------------ düzeltme ---
-- Yönetici: hemen uygulanır ('UYGULANDI'). Personel: istek ('BEKLIYOR').
create or replace function public.bilet_cikis_duzelt(
  p_bilet_id      uuid,
  p_yikama        boolean,
  p_yikama_buyuk  boolean,
  p_ticari        boolean,
  p_odeme_yontemi public.odeme_yontemi,
  p_ucret_kurus   integer,
  p_cikis_at      timestamptz,
  p_sebep         text
) returns table (durum text, ucret_kurus integer, tahsil_kurus integer)
language plpgsql security definer set search_path = public as $fn$
declare
  v_b      public.biletler;
  v_sebep  text := btrim(coalesce(p_sebep, ''));
  v_ucret  integer;
  v_tahsil integer;
  r        record;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if v_sebep = '' then
    raise exception 'Sebep zorunludur.';
  end if;

  if public.is_yonetici() then
    select * into r from public.bilet_cikis_duzelt_uygula(
      p_bilet_id, p_yikama, p_yikama_buyuk, p_ticari, p_odeme_yontemi,
      p_ucret_kurus, p_cikis_at, v_sebep);
    durum        := 'UYGULANDI';
    ucret_kurus  := r.ucret_kurus;
    tahsil_kurus := r.tahsil_kurus;
    return next;
    return;
  end if;

  select * into v_b from public.biletler b where b.id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;

  -- Kuru deneme: bugün reddedilecek istek kabul edilmez. Değişiklik bir alt
  -- işlemde gerçekten yapılır (para, bekçiler, iz) ve OT114 ile geri alınır;
  -- değişkenler geri alınmaz, hesaplanan tutarlar kalır.
  begin
    select * into r from public.bilet_cikis_duzelt_uygula(
      p_bilet_id, p_yikama, p_yikama_buyuk, p_ticari, p_odeme_yontemi,
      p_ucret_kurus, p_cikis_at, v_sebep);
    v_ucret  := r.ucret_kurus;
    v_tahsil := r.tahsil_kurus;
    raise exception using errcode = 'OT114', message = 'kuru deneme';
  exception when sqlstate 'OT114' then
    null;
  end;

  if exists (select 1 from public.cikis_duzeltme_talepleri t
              where t.bilet_id = p_bilet_id and t.durum = 'BEKLIYOR') then
    raise exception 'Bu bilet için çıkış düzenlemesi zaten onay bekliyor.';
  end if;

  insert into public.cikis_duzeltme_talepleri (
    bilet_id, yikama, yikama_buyuk, ticari, odeme_yontemi, ucret_kurus, cikis_at,
    sebep, yeni_ucret_kurus, talep_eden, vardiya_id)
  values (p_bilet_id, coalesce(p_yikama, false),
          coalesce(p_yikama, false) and coalesce(p_yikama_buyuk, false),
          coalesce(p_ticari, false), p_odeme_yontemi, p_ucret_kurus,
          case when p_cikis_at is distinct from v_b.cikis_at then p_cikis_at end,
          v_sebep, v_ucret, auth.uid(), public.acik_vardiyam());

  perform public.audit('bilet_cikis_duzelt_talebi', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'sebep', v_sebep,
                       'yikama', coalesce(p_yikama, false), 'buyuk', coalesce(p_yikama_buyuk, false),
                       'ticari', coalesce(p_ticari, false), 'yontem', p_odeme_yontemi,
                       'ucret', p_ucret_kurus, 'cikis', p_cikis_at,
                       'eski_ucret', v_b.ucret_kurus, 'yeni_ucret', v_ucret));
  perform public.notify_yonetici('CIKIS_DUZELT_TALEBI', 'Çıkış düzenlemesi onay bekliyor',
    v_b.plaka || ' — ' || v_sebep, '/sorunlu');

  durum        := 'BEKLIYOR';
  ucret_kurus  := v_ucret;
  tahsil_kurus := v_tahsil;
  return next;
end
$fn$;

-- ----------------------------------------------------------- geri alma ---
create or replace function public.cikis_duzelt_geri_al(p_talep_id uuid)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_t public.cikis_duzeltme_talepleri;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  select * into v_t from public.cikis_duzeltme_talepleri t where t.id = p_talep_id for update;
  if not found or v_t.durum <> 'BEKLIYOR' then
    raise exception 'Bekleyen bir çıkış düzenlemesi isteği yok.';
  end if;
  if not (public.is_yonetici() or v_t.talep_eden = auth.uid()) then
    raise exception 'İsteği yalnızca isteyen ya da Yönetici geri alabilir.';
  end if;

  update public.cikis_duzeltme_talepleri t
     set durum = 'GERI_ALINDI', karar_by = auth.uid(), karar_at = now()
   where t.id = p_talep_id;

  perform public.audit('bilet_cikis_duzelt_talebi_geri', 'biletler', v_t.bilet_id,
    jsonb_build_object('talep_id', v_t.id, 'talep_eden', v_t.talep_eden));
end
$fn$;

-- ----------------------------------------------------------------- onay ---
create or replace function public.cikis_duzelt_onayla(p_talep_id uuid)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_t     public.cikis_duzeltme_talepleri;
  v_plaka text;
  r       record;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici çıkış düzenlemesine karar verebilir.';
  end if;
  select * into v_t from public.cikis_duzeltme_talepleri t where t.id = p_talep_id for update;
  if not found or v_t.durum <> 'BEKLIYOR' then
    raise exception 'Bekleyen bir çıkış düzenlemesi isteği yok.';
  end if;

  -- O anki biletle yeniden hesaplanır ve uygulanır; bugün geçmeyen istek
  -- kendi mesajıyla reddedilir (Yönetici isteği reddedebilir).
  select * into r from public.bilet_cikis_duzelt_uygula(
    v_t.bilet_id, v_t.yikama, v_t.yikama_buyuk, v_t.ticari, v_t.odeme_yontemi,
    v_t.ucret_kurus, v_t.cikis_at, v_t.sebep);

  update public.cikis_duzeltme_talepleri t
     set durum = 'ONAYLANDI', karar_by = auth.uid(), karar_at = now()
   where t.id = p_talep_id;

  select b.plaka into v_plaka from public.biletler b where b.id = v_t.bilet_id;
  perform public.audit('bilet_cikis_duzelt_onay', 'biletler', v_t.bilet_id,
    jsonb_build_object('talep_id', v_t.id, 'talep_eden', v_t.talep_eden,
                       'talep_at', v_t.talep_at, 'plaka', v_plaka,
                       'yikama', v_t.yikama, 'buyuk', v_t.yikama_buyuk, 'ticari', v_t.ticari,
                       'yontem', v_t.odeme_yontemi, 'ucret', v_t.ucret_kurus,
                       'cikis', v_t.cikis_at, 'sebep', v_t.sebep,
                       'yeni_ucret', r.ucret_kurus));

  if v_t.talep_eden is not null then
    perform public.notify_kisi(v_t.talep_eden, 'CIKIS_DUZELT_KARAR', 'Çıkış düzenlemesi onaylandı',
      v_plaka || ' — isteğiniz onaylandı.', '/gise/bilet/' || v_t.bilet_id::text);
  end if;
end
$fn$;

-- ------------------------------------------------------------------ ret ---
create or replace function public.cikis_duzelt_reddet(p_talep_id uuid, p_sebep text)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_t     public.cikis_duzeltme_talepleri;
  v_sebep text := nullif(btrim(coalesce(p_sebep, '')), '');
  v_plaka text;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici çıkış düzenlemesine karar verebilir.';
  end if;
  if char_length(v_sebep) > 200 then
    raise exception 'Sebep en çok 200 karakter olabilir.';
  end if;
  select * into v_t from public.cikis_duzeltme_talepleri t where t.id = p_talep_id for update;
  if not found or v_t.durum <> 'BEKLIYOR' then
    raise exception 'Bekleyen bir çıkış düzenlemesi isteği yok.';
  end if;

  update public.cikis_duzeltme_talepleri t
     set durum = 'REDDEDILDI', karar_by = auth.uid(), karar_at = now(), ret_sebep = v_sebep
   where t.id = p_talep_id;

  select b.plaka into v_plaka from public.biletler b where b.id = v_t.bilet_id;
  perform public.audit('bilet_cikis_duzelt_ret', 'biletler', v_t.bilet_id,
    jsonb_build_object('talep_id', v_t.id, 'talep_eden', v_t.talep_eden,
                       'talep_at', v_t.talep_at, 'plaka', v_plaka,
                       'ucret', v_t.ucret_kurus, 'yeni_ucret', v_t.yeni_ucret_kurus,
                       'cikis', v_t.cikis_at, 'sebep', v_t.sebep, 'ret_sebep', v_sebep));

  if v_t.talep_eden is not null then
    perform public.notify_kisi(v_t.talep_eden, 'CIKIS_DUZELT_KARAR', 'Çıkış düzenlemesi reddedildi',
      v_plaka || ' — ' || coalesce(v_sebep, 'isteğiniz reddedildi.'),
      '/gise/bilet/' || v_t.bilet_id::text);
  end if;
end
$fn$;

-- ------------------------------------------- isteğin düşmesi (tetik) ----
-- Bilet kapalılıktan çıkınca ("Araç çıkmadı", iptal) bekleyen istek düşer.
create or replace function public.cikis_duzelt_talebi_dusur()
returns trigger
language plpgsql security definer set search_path = public as $fn$
declare
  v_t record;
begin
  if old.durum = 'KAPALI' and new.durum <> 'KAPALI' then
    for v_t in
      update public.cikis_duzeltme_talepleri t
         set durum = 'DUSTU', karar_at = now()
       where t.bilet_id = new.id and t.durum = 'BEKLIYOR'
      returning t.id, t.talep_eden
    loop
      perform public.audit('bilet_cikis_duzelt_talebi_dustu', 'biletler', new.id,
        jsonb_build_object('talep_id', v_t.id, 'talep_eden', v_t.talep_eden,
                           'yeni_durum', new.durum, 'plaka', new.plaka));
    end loop;
  end if;
  return null;
end
$fn$;

drop trigger if exists cikis_duzelt_talebi_dusur_tg on public.biletler;
create trigger cikis_duzelt_talebi_dusur_tg
  after update of durum on public.biletler
  for each row execute function public.cikis_duzelt_talebi_dusur();

-- -------------------------------------------------------------- yetkiler ---
revoke all on function public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean, boolean, integer, timestamptz) from public;
revoke all on function public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean, boolean, integer, timestamptz)
  from anon, authenticated, service_role;

revoke all on function public.bilet_cikis_duzelt_uygula(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text) from public;
revoke all on function public.bilet_cikis_duzelt_uygula(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text)
  from anon, authenticated, service_role;

revoke all on function public.cikis_duzelt_talebi_dusur() from public;
revoke all on function public.cikis_duzelt_talebi_dusur() from anon, authenticated, service_role;

revoke all on function public.bilet_cikis_duzelt_onizle(uuid, boolean, boolean, boolean, integer, timestamptz) from public;
revoke all on function public.bilet_cikis_duzelt_onizle(uuid, boolean, boolean, boolean, integer, timestamptz)
  from anon, authenticated, service_role;
grant execute on function public.bilet_cikis_duzelt_onizle(uuid, boolean, boolean, boolean, integer, timestamptz) to authenticated;

revoke all on function public.bilet_cikis_duzelt(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text) from public;
revoke all on function public.bilet_cikis_duzelt(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text)
  from anon, authenticated, service_role;
grant execute on function public.bilet_cikis_duzelt(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text) to authenticated;

revoke all on function public.cikis_duzelt_geri_al(uuid) from public;
revoke all on function public.cikis_duzelt_geri_al(uuid) from anon, authenticated, service_role;
grant execute on function public.cikis_duzelt_geri_al(uuid) to authenticated;

revoke all on function public.cikis_duzelt_onayla(uuid) from public;
revoke all on function public.cikis_duzelt_onayla(uuid) from anon, authenticated, service_role;
grant execute on function public.cikis_duzelt_onayla(uuid) to authenticated;

revoke all on function public.cikis_duzelt_reddet(uuid, text) from public;
revoke all on function public.cikis_duzelt_reddet(uuid, text) from anon, authenticated, service_role;
grant execute on function public.cikis_duzelt_reddet(uuid, text) to authenticated;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  v_fn text;
begin
  foreach v_fn in array array[
    'public.bilet_cikis_duzelt(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text)',
    'public.bilet_cikis_duzelt_onizle(uuid, boolean, boolean, boolean, integer, timestamptz)',
    'public.cikis_duzelt_geri_al(uuid)',
    'public.cikis_duzelt_onayla(uuid)',
    'public.cikis_duzelt_reddet(uuid, text)'] loop
    if not has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
    end if;
  end loop;
  foreach v_fn in array array[
    'public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean, boolean, integer, timestamptz)',
    'public.bilet_cikis_duzelt_uygula(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text)',
    'public.cikis_duzelt_talebi_dusur()'] loop
    if has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % kimseye açık olmamalı.', v_fn;
    end if;
  end loop;
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public'
         and p.proname in ('bilet_cikis_duzelt', 'bilet_cikis_duzelt_onizle', 'bilet_cikis_duzelt_hesap')) <> 3 then
    raise exception 'DOĞRULAMA: çıkış düzelt fonksiyonları birden çok imzayla duruyor.';
  end if;
  if has_table_privilege('anon', 'public.cikis_duzeltme_talepleri', 'select')
     or has_table_privilege('authenticated', 'public.cikis_duzeltme_talepleri', 'insert')
     or not has_table_privilege('authenticated', 'public.cikis_duzeltme_talepleri', 'select') then
    raise exception 'DOĞRULAMA: cikis_duzeltme_talepleri yetkileri yanlış.';
  end if;
end
$do$;

commit;
