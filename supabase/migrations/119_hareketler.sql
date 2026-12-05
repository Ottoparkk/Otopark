-- ============================================================================
-- 119  Hareketler: Personel'in dört değişikliği hemen, Yönetici geri alır
-- ============================================================================

begin;

-- Sahip 05.12: "Sorunlu olaylar" iki bölüm olur — Onaylar (Bilet iptali,
-- Misafir & Sabit fiyat; değişmez) ve Hareketler.
--   · Personel'in dört değişikliği artık Yönetici onayı BEKLEMEZ, hemen
--     uygulanır: otopark ücreti (108), anlaşmalı fiyat (111), ücret
--     değişikliği (112) ve Çıkışı düzelt (114). Kurallar aynı (kendi
--     vardiyası, peşin, puan, misafir, elle ücret bekçileri…).
--   · Hareketler bu dört türün yapılmış değişikliklerini gösterir —
--     herkesinkini (sahip). Yönetici "İptal et" ile bileti değişiklikten
--     önceki hâline getirir (hareket_geri_al).
--   · Kapanmış bilette ücret eski hâline göre yeniden hesaplanır; alınan
--     para değişmez, fark BORÇ olur (sahip), sonra Ödeme topla ile alınır.
--     Alınan para yeni ücretten fazlaysa fazlası karşı kayıtla iade edilir
--     (benim kararım; 060 / 114 deseni: canlı satırlar karşı kayıtla düşer,
--     kalan tek satır yazılır).
--   · Geri almak için her değişikliğin izi önceki hâli taşır (detay.once).
--     Hareketler yalnızca 'once'lı izleri listeler: bu göçten öncekiler
--     geri alınamaz, listede de yoktur (benim kararım). Kaldırmalar
--     (anlaşmayı / elle ücreti kaldır, otopark ücretini aç) değişiklik
--     sayılmaz.
--   · Yalnızca en yeni değişiklik geri alınır; sonradan değişmiş, iptal
--     edilmiş, ücretsiz çıkış verilmiş, çıkışı sonradan düzeltilmiş ya da
--     çıkışta ücreti ayrıca elle değişmiş bilette geri alma yok
--     (hareket_engel; liste aynı mesajı gösterir).
--   · Dört türün onay, ret ve geri çekme işlemleri kimseye açık değil;
--     istek sütunları ve cikis_duzeltme_talepleri geçmiş olarak kalır.
--   · Gişe İçeride listesi (acik_bilet_ara) `degisim` döndürür: kartta
--     "Değişim" rozeti.
--   · Bekleyen istek varken bu göç durur: önce Sorunlu olaylar'da
--     sonuçlandırın (istek, onayı kalkmış bir yolda asılı kalmasın).
--
-- Yeni bildirim türü bu işlemde YALNIZCA tanımlanır; literal'i yalnızca
-- PL/pgSQL gövdelerinde geçer (050'nin deseni).
alter type public.bildirim_tur add value if not exists 'HAREKET_GERI';

do $$
begin
  if to_regprocedure('public.bilet_cikis_duzelt_uygula(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text)') is null then
    raise exception '119: 114 koşulmamış — bilet_cikis_duzelt_uygula yok';
  end if;
  if to_regprocedure('public.bilet_ucreti(public.biletler, timestamptz)') is null then
    raise exception '119: 116 koşulmamış — bilet_ucreti yok';
  end if;
  if exists (select 1 from public.biletler
              where otopark_talebi_at is not null or anlasma_talebi_at is not null
                 or ucret_talebi_at is not null)
     or exists (select 1 from public.cikis_duzeltme_talepleri where durum = 'BEKLIYOR') then
    raise exception '119: bekleyen otopark / anlaşma / ücret / çıkış düzenlemesi isteği var; önce Sorunlu olaylar''da sonuçlandırın.';
  end if;
end $$;

-- ----------------------------------------------------------------- tetik ---
-- 114'ün gövdesi birebir; tek fark `app.hareket_geri` dalı: geri alınan
-- değişikliğin sütunları, ücret ve para (koşulları ve para kayıtlarını
-- hareket_geri_al yazar). Giriş, çıkışı veren, plaka ve geri kalan her şey
-- değişmez.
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

  -- 119: Hareketler'den geri alma — dört türün değiştirdiği sütunlar, ücret,
  -- tahsil ve yöntem (koşulları ve para kayıtlarını hareket_geri_al yazar).
  if coalesce(current_setting('app.hareket_geri', true), '') = old.id::text then
    v_old := v_old - 'otopark_kapali_at' - 'otopark_kapali_by' - 'ticari_kurus' - 'ticari_at'
                   - 'anlasma_kurus' - 'anlasma_bitis' - 'anlasma_fazla_at' - 'anlasma_bildirim_at'
                   - 'ucret_elle_kurus' - 'ucret_elle_sebep'
                   - 'yikama_kurus' - 'yikama_at' - 'yikama_buyuk' - 'cikis_at'
                   - 'ucret_kurus' - 'ucret_degistirildi' - 'ucret_sebep'
                   - 'tahsil_kurus' - 'odeme_yontemi';
    v_new := v_new - 'otopark_kapali_at' - 'otopark_kapali_by' - 'ticari_kurus' - 'ticari_at'
                   - 'anlasma_kurus' - 'anlasma_bitis' - 'anlasma_fazla_at' - 'anlasma_bildirim_at'
                   - 'ucret_elle_kurus' - 'ucret_elle_sebep'
                   - 'yikama_kurus' - 'yikama_at' - 'yikama_buyuk' - 'cikis_at'
                   - 'ucret_kurus' - 'ucret_degistirildi' - 'ucret_sebep'
                   - 'tahsil_kurus' - 'odeme_yontemi';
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

-- ------------------------------------------------------- bilet_otopark ---
-- 108'in gövdesi; Personel'in kaldırması da hemen uygulanır. İz önceki
-- hâli (Büyük araç) taşır; Personel kaldırınca Yöneticiye bildirim.
-- Döner: 'ACIK' | 'KAPALI'.
create or replace function public.bilet_otopark(p_bilet_id uuid, p_acik boolean)
returns text
language plpgsql security definer set search_path = public as $fn$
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

  update public.biletler
     set otopark_kapali_at = now(), otopark_kapali_by = auth.uid(),
         otopark_talebi_at = null, otopark_talebi_by = null,
         ticari_kurus = null, ticari_at = null
   where id = p_bilet_id;
  perform public.audit('bilet_otopark', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'acik', false,
                       'ticari_kurus', v_b.ticari_kurus, 'yikama_kurus', v_b.yikama_kurus,
                       'once', jsonb_build_object('ticari_kurus', v_b.ticari_kurus,
                                                  'ticari_at', v_b.ticari_at)));
  if not public.is_yonetici() then
    perform public.notify_yonetici('UCRET_DEGISIKLIGI', 'Otopark ücreti kaldırıldı',
      v_b.plaka || ' — yalnızca oto yıkama alınacak', '/sorunlu?bolum=hareketler');
  end if;
  return 'KAPALI';
end $fn$;

-- -------------------------------------------------- anlaşma (iç) ----------
-- 111'in gövdesi; iz yeni bitişi ve önceki hâli (dört sütun) taşır.
-- Kaldırmanın izinde 'once' yok: Hareketler'e girmez.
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
         anlasma_bildirim_at = null,
         anlasma_talebi_at = null, anlasma_talebi_by = null,
         anlasma_talebi_kurus = null, anlasma_talebi_saat = null
   where id = p_bilet_id;

  perform public.audit('bilet_anlasma', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'kurus', p_kurus, 'saat', p_saat,
                       'bitis', v_yeni.anlasma_bitis,
                       'onceki_kurus', v_b.anlasma_kurus, 'onceki_bitis', v_b.anlasma_bitis)
    || case when p_kurus is null then '{}'::jsonb
            else jsonb_build_object('once', jsonb_build_object(
                   'anlasma_kurus', v_b.anlasma_kurus, 'anlasma_bitis', v_b.anlasma_bitis,
                   'anlasma_fazla_at', v_b.anlasma_fazla_at,
                   'anlasma_bildirim_at', v_b.anlasma_bildirim_at)) end);

  if p_kurus is not null then
    perform public.notify_yonetici('ANLASMA', 'Anlaşmalı fiyat',
      v_b.plaka || ' — ' || (p_kurus / 100.0)::numeric(12,2) || ' ₺, '
        || to_char(v_yeni.anlasma_bitis at time zone 'Europe/Istanbul', 'DD.MM HH24:MI')
        || '''e kadar',
      '/sorunlu?bolum=hareketler');
  end if;
end
$fn$;

-- ------------------------------------------------------ bilet_anlasma -----
-- Aynı imza. Herkesinki hemen uygulanır.
create or replace function public.bilet_anlasma(p_bilet_id uuid, p_kurus integer, p_saat integer)
returns void
language plpgsql security definer set search_path = public as $fn$
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  perform public.bilet_anlasma_uygula(p_bilet_id, p_kurus, p_saat);
end
$fn$;

-- -------------------------------------------------- elle ücret (iç) -------
-- 112'nin gövdesi; kurmanın izi önceki elle ücreti taşır.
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
                       'onceki_kurus', v_b.ucret_elle_kurus,
                       'once', jsonb_build_object('ucret_elle_kurus', v_b.ucret_elle_kurus,
                                                  'ucret_elle_sebep', v_b.ucret_elle_sebep)));
end
$fn$;

-- ---------------------------------------------------- bilet_ucret_iste -----
-- Aynı imza. Herkesinki hemen uygulanır ('UYGULANDI'); Personel'inki
-- Yöneticiye bildirilir.
create or replace function public.bilet_ucret_iste(p_bilet_id uuid, p_kurus integer, p_sebep text)
returns text
language plpgsql security definer set search_path = public as $fn$
declare
  v_sebep text := nullif(btrim(coalesce(p_sebep, '')), '');
  v_plaka text;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_kurus is null then
    raise exception 'Ücret yazın.';
  end if;

  perform public.bilet_ucret_uygula(p_bilet_id, p_kurus, v_sebep);

  if not public.is_yonetici() then
    select b.plaka into v_plaka from public.biletler b where b.id = p_bilet_id;
    perform public.notify_yonetici('UCRET_DEGISIKLIGI', 'Ücret değiştirildi',
      v_plaka || ' — ' || (p_kurus / 100.0)::numeric(12,2) || ' ₺: ' || v_sebep,
      '/sorunlu?bolum=hareketler');
  end if;
  return 'UYGULANDI';
end
$fn$;

-- ------------------------------------------------- çıkış düzelt (iç) -----
-- 114'ün gövdesi; iz önceki hâlin 'eski'de olmayan dört sütununu taşır.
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
                       'pesin', v_b.pesin_kurus,
                       -- 119: geri almak için 'eski'de olmayanlar
                       'once', jsonb_build_object(
                         'ucret_degistirildi', coalesce(v_b.ucret_degistirildi, false),
                         'ucret_sebep', v_b.ucret_sebep,
                         'yikama_at', v_b.yikama_at,
                         'ticari_at', v_b.ticari_at)));
  perform public.notify_yonetici('CIKIS_DUZELTILDI', 'Çıkış düzeltildi',
    v_b.plaka || ' — ' || v_sebep,
    '/sorunlu?bolum=hareketler');

  ucret_kurus  := h.o_ucret;
  tahsil_kurus := v_tahsil;
  return next;
end
$fn$;

-- ------------------------------------------------------------ düzeltme ---
-- Aynı imza. Herkesinki hemen uygulanır ('UYGULANDI'); Personel yalnızca
-- kendi vardiyasının biletini (bilet_cikis_duzelt_hesap denetler).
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
  v_sebep text := btrim(coalesce(p_sebep, ''));
  r       record;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if v_sebep = '' then
    raise exception 'Sebep zorunludur.';
  end if;

  select * into r from public.bilet_cikis_duzelt_uygula(
    p_bilet_id, p_yikama, p_yikama_buyuk, p_ticari, p_odeme_yontemi,
    p_ucret_kurus, p_cikis_at, v_sebep);
  durum        := 'UYGULANDI';
  ucret_kurus  := r.ucret_kurus;
  tahsil_kurus := r.tahsil_kurus;
  return next;
end
$fn$;

-- ------------------------------------------------------------- tür ------
create or replace function public.hareket_turu(p_action text)
returns text
language sql immutable as $fn$
  select case p_action
           when 'bilet_otopark'          then 'OTOPARK'
           when 'bilet_anlasma'          then 'ANLASMA'
           when 'bilet_ucret_elle'       then 'UCRET'
           when 'bilet_cikis_duzeltildi' then 'CIKIS'
         end;
$fn$;

-- ----------------------------------------------------------- engel ------
-- Değişiklik geri alınabilir mi? null = evet; değilse Türkçe sebep. Liste
-- ve hareket_geri_al aynı denetimi kullanır.
create or replace function public.hareket_engel(p_a public.audit_log, p_b public.biletler)
returns text
language plpgsql stable security definer set search_path = public as $fn$
declare
  v_tur text := public.hareket_turu(p_a.action);
  d     jsonb := p_a.detay;
begin
  if v_tur is null or not coalesce(d ? 'once', false) then
    return 'Bu kayıt geri alınamaz.';
  end if;
  if p_b.id is null then
    return 'Bilet bulunamadı.';
  end if;
  if exists (select 1 from public.audit_log g
              where g.tablo = 'biletler' and g.row_id = p_a.row_id
                and g.action = 'hareket_geri_alindi' and (g.detay ->> 'hareket_id')::bigint = p_a.id) then
    return 'Bu değişiklik zaten geri alındı.';
  end if;
  if p_b.durum = 'IPTAL' then
    return 'İptal edilmiş bilette geri alınmaz.';
  end if;
  -- Yalnızca en yeni (geri alınmamış) değişiklik.
  if exists (select 1 from public.audit_log n
              where n.tablo = 'biletler' and n.row_id = p_a.row_id and n.id > p_a.id
                and n.action = p_a.action and n.detay ? 'once'
                and not exists (select 1 from public.audit_log g
                                 where g.tablo = 'biletler' and g.row_id = n.row_id
                                   and g.action = 'hareket_geri_alindi'
                                   and (g.detay ->> 'hareket_id')::bigint = n.id)) then
    return 'Bu bilette daha yeni bir değişiklik var; önce onu geri alın.';
  end if;

  -- Değişiklik hâlâ yerinde mi?
  if v_tur = 'OTOPARK' then
    if p_b.otopark_kapali_at is null then
      return 'Otopark ücreti zaten açık.';
    end if;
  elsif v_tur = 'ANLASMA' then
    if p_b.anlasma_kurus is distinct from (d ->> 'kurus')::integer
       or p_b.anlasma_bitis is distinct from (d ->> 'bitis')::timestamptz then
      return 'Anlaşma o günden beri değişti.';
    end if;
  elsif v_tur = 'UCRET' then
    if p_b.ucret_elle_kurus is distinct from (d ->> 'kurus')::integer then
      return 'Ücret o günden beri değişti.';
    end if;
  else
    if p_b.durum <> 'KAPALI' then
      return 'Bilet yeniden açılmış; geri alınmaz.';
    end if;
    if p_b.ucret_kurus is distinct from (d -> 'yeni' ->> 'ucret')::integer
       or p_b.cikis_at is distinct from (d -> 'yeni' ->> 'cikis')::timestamptz
       or p_b.yikama_kurus is distinct from (d -> 'yeni' ->> 'yikama')::integer
       or p_b.ticari_kurus is distinct from (d -> 'yeni' ->> 'ticari')::integer then
      return 'Bilet o günden beri değişti.';
    end if;
  end if;

  if p_b.durum = 'KAPALI' then
    if p_b.ucretsiz_sebep is not null then
      return 'Ücretsiz çıkış verilmiş bilette geri alınmaz.';
    end if;
    if v_tur <> 'CIKIS' then
      if exists (select 1 from public.audit_log n
                  where n.tablo = 'biletler' and n.row_id = p_a.row_id and n.id > p_a.id
                    and n.action = 'bilet_cikis_duzeltildi' and n.detay ? 'once'
                    and not exists (select 1 from public.audit_log g
                                     where g.tablo = 'biletler' and g.row_id = n.row_id
                                       and g.action = 'hareket_geri_alindi'
                                       and (g.detay ->> 'hareket_id')::bigint = n.id)) then
        return 'Çıkış düzeltilmiş; önce onu geri alın.';
      end if;
      -- Çıkışta Yönetici ücreti ayrıca elle yazdıysa yeniden hesap onu silerdi.
      if v_tur = 'UCRET' then
        if p_b.ucret_kurus is distinct from p_b.ucret_elle_kurus then
          return 'Çıkışta ücret elle değiştirilmiş; geri alınmaz.';
        end if;
      elsif coalesce(p_b.ucret_degistirildi, false) and p_b.ucret_elle_kurus is null then
        return 'Çıkışta ücret elle değiştirilmiş; geri alınmaz.';
      end if;
    end if;
  end if;
  return null;
end
$fn$;

-- ----------------------------------------------------------- liste ------
-- Son p_gun günün (1–31, varsayılan 7) değişiklikleri, en yenisi önce.
-- fis_var / tahsilat_var: değişiklikle aynı anda ya da sonra fiş basılmış /
-- canlı tahsilat yazılmış (İptal et uyarıları).
create or replace function public.hareketler_listesi(p_gun integer default 7)
returns table (
  hareket_id bigint, tur text, bilet_id uuid, plaka text, bilet_durum text,
  yapan_id uuid, yapan text, degisim_at timestamptz, detay jsonb,
  engel text, geri_alindi boolean, geri_alan text, geri_at timestamptz, geri_sebep text,
  fis_var boolean, tahsilat_var boolean,
  giris_foto text, cikis_foto text, giris_yakin text, cikis_yakin text
)
language plpgsql stable security definer set search_path = public as $fn$
#variable_conflict use_column
begin
  if not public.is_yonetici() then
    raise exception 'Yetkiniz yok.';
  end if;
  return query
  select a.id, public.hareket_turu(a.action), a.row_id, coalesce(b.plaka, a.detay ->> 'plaka'),
         b.durum::text, a.actor, coalesce(p.ad_soyad, ''), a.created_at, a.detay,
         public.hareket_engel(a, b),
         g.id is not null, gp.ad_soyad, g.created_at, g.detay ->> 'sebep',
         exists (select 1 from public.fis_basimlari f
                  where f.bilet_id = a.row_id and f.created_at >= a.created_at),
         exists (select 1 from public.tahsilatlar t
                  where t.bilet_id = a.row_id and t.created_at >= a.created_at
                    and t.tutar_kurus > 0 and t.iptal_of is null and t.durum <> 'REDDEDILDI'
                    and not exists (select 1 from public.tahsilatlar r where r.iptal_of = t.id)),
         b.giris_foto, b.cikis_foto, b.giris_yakin, b.cikis_yakin
    from public.audit_log a
    left join public.biletler b on b.id = a.row_id
    left join public.profiles p on p.id = a.actor
    left join lateral (
      select x.id, x.actor, x.created_at, x.detay
        from public.audit_log x
       where x.tablo = 'biletler' and x.row_id = a.row_id and x.action = 'hareket_geri_alindi'
         and (x.detay ->> 'hareket_id')::bigint = a.id
       order by x.id
       limit 1) g on true
    left join public.profiles gp on gp.id = g.actor
   where a.tablo = 'biletler'
     and a.action in ('bilet_otopark', 'bilet_anlasma', 'bilet_ucret_elle', 'bilet_cikis_duzeltildi')
     and a.detay ? 'once'
     and a.created_at >= now() - make_interval(days => greatest(1, least(coalesce(p_gun, 7), 31)))
   order by a.id desc
   limit 300;
end
$fn$;

-- -------------------------------------------------------- geri alma -----
-- Yalnızca Yönetici. Döner: ücret, tahsil ve iade edilen tutar.
create or replace function public.hareket_geri_al(p_hareket_id bigint, p_sebep text default null)
returns table (ucret_kurus integer, tahsil_kurus integer, iade_kurus integer)
language plpgsql security definer set search_path = public as $fn$
declare
  v_a      public.audit_log;
  v_b      public.biletler;
  v_nb     public.biletler;
  v_tur    text;
  v_engel  text;
  v_once   jsonb;
  v_eski   jsonb;
  v_sebep  text := nullif(btrim(coalesce(p_sebep, '')), '');
  v_pesin  integer;
  v_net    integer;
  v_tahsil integer;
  v_yontem public.odeme_yontemi;
  v_son    public.odeme_yontemi;
  v_para   boolean := false;
  v_iade   integer := 0;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici geri alabilir.';
  end if;
  if char_length(coalesce(v_sebep, '')) > 200 then
    raise exception 'Sebep en çok 200 karakter olabilir.';
  end if;

  select * into v_a from public.audit_log a where a.id = p_hareket_id and a.tablo = 'biletler';
  v_tur := public.hareket_turu(v_a.action);
  if v_a.id is null or v_tur is null or not coalesce(v_a.detay ? 'once', false) then
    raise exception 'Değişiklik bulunamadı.';
  end if;

  select * into v_b from public.biletler b where b.id = v_a.row_id for update;
  v_engel := public.hareket_engel(v_a, v_b);
  if v_engel is not null then
    raise exception '%', v_engel;
  end if;

  v_once := v_a.detay -> 'once';
  v_eski := v_a.detay -> 'eski';
  v_nb := v_b;
  if v_tur = 'OTOPARK' then
    v_nb.otopark_kapali_at := null;
    v_nb.otopark_kapali_by := null;
    v_nb.ticari_kurus      := (v_once ->> 'ticari_kurus')::integer;
    v_nb.ticari_at         := (v_once ->> 'ticari_at')::timestamptz;
  elsif v_tur = 'ANLASMA' then
    v_nb.anlasma_kurus       := (v_once ->> 'anlasma_kurus')::integer;
    v_nb.anlasma_bitis       := (v_once ->> 'anlasma_bitis')::timestamptz;
    v_nb.anlasma_fazla_at    := (v_once ->> 'anlasma_fazla_at')::timestamptz;
    v_nb.anlasma_bildirim_at := (v_once ->> 'anlasma_bildirim_at')::timestamptz;
  elsif v_tur = 'UCRET' then
    v_nb.ucret_elle_kurus := (v_once ->> 'ucret_elle_kurus')::integer;
    v_nb.ucret_elle_sebep := v_once ->> 'ucret_elle_sebep';
  else
    v_nb.cikis_at           := (v_eski ->> 'cikis')::timestamptz;
    v_nb.yikama_kurus       := (v_eski ->> 'yikama')::integer;
    v_nb.yikama_buyuk       := coalesce((v_eski ->> 'buyuk')::boolean, false);
    v_nb.yikama_at          := (v_once ->> 'yikama_at')::timestamptz;
    v_nb.ticari_kurus       := (v_eski ->> 'ticari')::integer;
    v_nb.ticari_at          := (v_once ->> 'ticari_at')::timestamptz;
    v_nb.ucret_degistirildi := coalesce((v_once ->> 'ucret_degistirildi')::boolean, false);
    v_nb.ucret_sebep        := v_once ->> 'ucret_sebep';
    v_nb.ucret_kurus        := (v_eski ->> 'ucret')::integer;
  end if;

  if v_b.durum = 'ACIK' then
    -- Açık bilet: değişen sütunlar geri yazılır; kuralları tablo bekçileri
    -- denetler (misafir, peşin, elle ücret, otopark).
    if v_b.indirim_kurus > public.bilet_ucreti(v_nb, now()) then
      raise exception 'Kullanılan puan ücretten fazla. Önce puan kullanımını geri alın.';
    end if;
    update public.biletler b set
      otopark_kapali_at   = v_nb.otopark_kapali_at,
      otopark_kapali_by   = v_nb.otopark_kapali_by,
      ticari_kurus        = v_nb.ticari_kurus,
      ticari_at           = v_nb.ticari_at,
      anlasma_kurus       = v_nb.anlasma_kurus,
      anlasma_bitis       = v_nb.anlasma_bitis,
      anlasma_fazla_at    = v_nb.anlasma_fazla_at,
      anlasma_bildirim_at = v_nb.anlasma_bildirim_at,
      ucret_elle_kurus    = v_nb.ucret_elle_kurus,
      ucret_elle_sebep    = v_nb.ucret_elle_sebep
    where b.id = v_b.id;
    select * into v_nb from public.biletler b where b.id = v_b.id;
    ucret_kurus  := public.bilet_ucreti(v_nb, now());
    tahsil_kurus := v_nb.tahsil_kurus;
  else
    -- Kapanmış bilet: ücret eski hâle göre (Çıkışı düzelt'te eski ücretin
    -- kendisi); alınan para kalır, fark borç; fazlası iade.
    if v_tur = 'UCRET' then
      v_nb.ucret_degistirildi := v_nb.ucret_elle_kurus is not null and v_b.abonman_id is null;
      v_nb.ucret_sebep := case when v_nb.ucret_degistirildi then v_nb.ucret_elle_sebep end;
    end if;
    if v_tur <> 'CIKIS' then
      v_nb.ucret_kurus := public.bilet_ucreti(v_nb, v_b.cikis_at);
    end if;

    v_pesin := coalesce(v_b.pesin_kurus, 0);
    if v_nb.ucret_kurus < v_pesin then
      raise exception 'Peşin ödenen tutarın (% ₺) altına inilemez.',
        (v_pesin / 100.0)::numeric(12,2);
    end if;
    if v_nb.ucret_kurus < v_b.indirim_kurus then
      raise exception 'Kullanılan puan ücretten fazla; geri alınamaz.';
    end if;
    v_net    := v_nb.ucret_kurus - v_b.indirim_kurus;
    v_tahsil := least(v_b.tahsil_kurus, v_net);

    select t.yontem into v_son
      from public.tahsilatlar t
     where t.bilet_id = v_b.id and not t.pesin and t.iptal_of is null
       and t.tutar_kurus > 0 and t.durum <> 'REDDEDILDI'
       and not exists (select 1 from public.tahsilatlar r where r.iptal_of = t.id)
     order by t.created_at desc
     limit 1;
    v_yontem := coalesce(case when v_tur = 'CIKIS' then (v_eski ->> 'yontem')::public.odeme_yontemi end,
                         v_son, v_b.odeme_yontemi);

    v_para := v_tahsil < v_b.tahsil_kurus
              or (v_tur = 'CIKIS' and v_tahsil > v_pesin
                  and v_yontem is distinct from v_b.odeme_yontemi);
    if v_para then
      insert into public.tahsilatlar (
        tur, bilet_id, tutar_kurus, yontem, vardiya_id, iptal_of, created_by, aciklama)
      select t.tur, t.bilet_id, -t.tutar_kurus, t.yontem, public.acik_vardiyam(), t.id,
             auth.uid(), 'Değişiklik geri alındı'
        from public.tahsilatlar t
       where t.bilet_id = v_b.id
         and not t.pesin
         and t.iptal_of is null
         and t.tutar_kurus > 0
         and t.durum <> 'REDDEDILDI'
         and not exists (select 1 from public.tahsilatlar r where r.iptal_of = t.id);
      if v_tahsil - v_pesin > 0 then
        if v_yontem is null then
          raise exception 'Ödeme yöntemi bulunamadı.';
        end if;
        insert into public.tahsilatlar (
          tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by, aciklama)
        values ('BILET', v_b.id, v_tahsil - v_pesin, v_yontem, public.acik_vardiyam(),
                auth.uid(), 'Değişiklik geri alındı');
      end if;
      v_nb.odeme_yontemi := case when v_tahsil > v_pesin then v_yontem else v_b.pesin_yontem end;
    end if;
    v_iade := v_b.tahsil_kurus - v_tahsil;
    v_nb.tahsil_kurus := v_tahsil;

    perform set_config('app.hareket_geri', v_b.id::text, true);
    update public.biletler b set
      otopark_kapali_at   = v_nb.otopark_kapali_at,
      otopark_kapali_by   = v_nb.otopark_kapali_by,
      ticari_kurus        = v_nb.ticari_kurus,
      ticari_at           = v_nb.ticari_at,
      anlasma_kurus       = v_nb.anlasma_kurus,
      anlasma_bitis       = v_nb.anlasma_bitis,
      anlasma_fazla_at    = v_nb.anlasma_fazla_at,
      anlasma_bildirim_at = v_nb.anlasma_bildirim_at,
      ucret_elle_kurus    = v_nb.ucret_elle_kurus,
      ucret_elle_sebep    = v_nb.ucret_elle_sebep,
      yikama_kurus        = v_nb.yikama_kurus,
      yikama_at           = v_nb.yikama_at,
      yikama_buyuk        = v_nb.yikama_buyuk,
      cikis_at            = v_nb.cikis_at,
      ucret_kurus         = v_nb.ucret_kurus,
      ucret_degistirildi  = v_nb.ucret_degistirildi,
      ucret_sebep         = v_nb.ucret_sebep,
      tahsil_kurus        = v_nb.tahsil_kurus,
      odeme_yontemi       = v_nb.odeme_yontemi
    where b.id = v_b.id;
    perform set_config('app.hareket_geri', '', true);

    ucret_kurus  := v_nb.ucret_kurus;
    tahsil_kurus := v_nb.tahsil_kurus;
  end if;
  iade_kurus := v_iade;

  perform public.audit('hareket_geri_alindi', 'biletler', v_b.id,
    jsonb_build_object('hareket_id', v_a.id, 'tur', v_tur, 'plaka', v_b.plaka,
                       'sebep', v_sebep, 'yapan', v_a.actor, 'durum', v_b.durum,
                       'eski_ucret', v_b.ucret_kurus, 'yeni_ucret', ucret_kurus,
                       'eski_tahsil', v_b.tahsil_kurus, 'yeni_tahsil', tahsil_kurus,
                       'iade', v_iade));
  if v_a.actor is not null and v_a.actor is distinct from auth.uid() then
    perform public.notify_kisi(v_a.actor, 'HAREKET_GERI',
      case v_tur when 'OTOPARK' then 'Otopark ücreti değişikliği geri alındı'
                 when 'ANLASMA' then 'Anlaşmalı fiyat geri alındı'
                 when 'UCRET'   then 'Ücret değişikliği geri alındı'
                 else 'Çıkış düzeltmesi geri alındı' end,
      v_b.plaka || ' — ' || coalesce(v_sebep, 'Yönetici geri aldı'),
      '/gise/bilet/' || v_b.id);
  end if;
  return next;
end
$fn$;

-- ------------------------------------------------------ İçeride listesi --
-- Sahip 05.12: değişiklik olan Gişe kartında "Değişim" rozeti. İçeride
-- listesi acik_bilet_ara'dan gelir; gövde 098'den BİREBİR, dönüşün sonuna
-- `degisim` eklendi: otopark ücreti kaldırılmış, anlaşmalı fiyat ya da elle
-- ücret var. Çıkanlar listesi biletler'i doğrudan okur, ona gerek yok.
-- Dönüş tipi değiştiği için fonksiyon düşürülüp yeniden kurulur.
drop function if exists public.acik_bilet_ara(text);

create function public.acik_bilet_ara(p_q text default null)
returns table (
  id uuid, plaka text, giris_at timestamptz,
  abonman_id uuid, park_yeri_id uuid, cikis_bekliyor_at timestamptz,
  indirim_kurus integer, puan_kullanilan integer, tarife_id uuid,
  gecikmeli_kayit boolean,
  notu_var boolean, ucret_kurus integer,
  plaka_supheli boolean,
  giris_by uuid, giris_kaynak public.kaynak,
  iptal_talebi boolean,
  iceride_goruldu_at timestamptz,                                  -- 077
  yikama_kurus integer,                                            -- 078
  anlasma_bitis timestamptz,                                       -- 080
  anlasma_fazla_at timestamptz,                                    -- 080
  asim_bekliyor boolean,                                           -- 082
  misafir_kurus integer,                                           -- 098
  degisim boolean                                                  -- 119
)
language plpgsql stable security definer set search_path = public as $fn$
declare v_q text := public.normalize_plaka(p_q);
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  return query
  select b.id, b.plaka, b.giris_at,
         b.abonman_id, b.park_yeri_id, b.cikis_bekliyor_at,
         b.indirim_kurus, b.puan_kullanilan, b.tarife_id, b.gecikmeli_kayit,
         (b.notlar is not null),
         public.bilet_ucreti(b, now()),                            -- 078
         b.plaka_supheli,
         b.giris_by, b.giris_kaynak,
         (b.iptal_talebi_at is not null),
         b.iceride_goruldu_at,
         b.yikama_kurus,
         b.anlasma_bitis,
         b.anlasma_fazla_at,
         public.bilet_asim_bekliyor(b, now()),                     -- 082
         b.misafir_kurus,                                          -- 098
         (b.otopark_kapali_at is not null or b.anlasma_kurus is not null
          or b.ucret_elle_kurus is not null)                       -- 119
    from public.biletler b
   where b.durum = 'ACIK'
     and (v_q = '' or b.plaka like '%' || v_q || '%'
                   or (length(v_q) >= 3 and right(b.plaka, length(v_q)) = v_q))
   order by
     case when v_q = '' then 2
          when b.plaka = v_q then 0
          when b.plaka like v_q || '%' then 1
          else 2 end,
     b.giris_at desc
   -- Aramasız: hepsi. Yazılı arama: en çok 50.
   limit case when v_q = '' then null else 50 end;
end $fn$;

-- ---------------------------------------------------------------- yetki --
revoke all on function public.acik_bilet_ara(text) from public;
revoke all on function public.acik_bilet_ara(text) from anon, authenticated, service_role;
grant execute on function public.acik_bilet_ara(text) to authenticated;

revoke all on function public.hareket_turu(text) from public;
revoke all on function public.hareket_turu(text) from anon, authenticated, service_role;
revoke all on function public.hareket_engel(public.audit_log, public.biletler) from public;
revoke all on function public.hareket_engel(public.audit_log, public.biletler) from anon, authenticated, service_role;

revoke all on function public.hareketler_listesi(integer) from public;
revoke all on function public.hareketler_listesi(integer) from anon, authenticated, service_role;
grant execute on function public.hareketler_listesi(integer) to authenticated;

revoke all on function public.hareket_geri_al(bigint, text) from public;
revoke all on function public.hareket_geri_al(bigint, text) from anon, authenticated, service_role;
grant execute on function public.hareket_geri_al(bigint, text) to authenticated;

-- Dört türün onay, ret ve geri çekme işlemleri: kimseye açık değil.
revoke all on function public.bilet_otopark_onayla(uuid) from public, anon, authenticated, service_role;
revoke all on function public.bilet_otopark_reddet(uuid, text) from public, anon, authenticated, service_role;
revoke all on function public.bilet_anlasma_onayla(uuid) from public, anon, authenticated, service_role;
revoke all on function public.bilet_anlasma_reddet(uuid, text) from public, anon, authenticated, service_role;
revoke all on function public.bilet_anlasma_geri_al(uuid) from public, anon, authenticated, service_role;
revoke all on function public.bilet_ucret_onayla(uuid) from public, anon, authenticated, service_role;
revoke all on function public.bilet_ucret_reddet(uuid, text) from public, anon, authenticated, service_role;
revoke all on function public.bilet_ucret_geri_al(uuid) from public, anon, authenticated, service_role;
revoke all on function public.cikis_duzelt_onayla(uuid) from public, anon, authenticated, service_role;
revoke all on function public.cikis_duzelt_reddet(uuid, text) from public, anon, authenticated, service_role;
revoke all on function public.cikis_duzelt_geri_al(uuid) from public, anon, authenticated, service_role;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  v_fn text;
begin
  foreach v_fn in array array[
    'public.acik_bilet_ara(text)',
    'public.hareketler_listesi(integer)',
    'public.hareket_geri_al(bigint, text)',
    'public.bilet_otopark(uuid, boolean)',
    'public.bilet_anlasma(uuid, integer, integer)',
    'public.bilet_ucret_iste(uuid, integer, text)',
    'public.bilet_cikis_duzelt(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text)'] loop
    if not has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
    end if;
  end loop;
  foreach v_fn in array array[
    'public.hareket_turu(text)',
    'public.hareket_engel(public.audit_log, public.biletler)',
    'public.bilet_anlasma_uygula(uuid, integer, integer)',
    'public.bilet_ucret_uygula(uuid, integer, text)',
    'public.bilet_cikis_duzelt_uygula(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text)',
    'public.bilet_otopark_onayla(uuid)', 'public.bilet_otopark_reddet(uuid, text)',
    'public.bilet_anlasma_onayla(uuid)', 'public.bilet_anlasma_reddet(uuid, text)',
    'public.bilet_anlasma_geri_al(uuid)',
    'public.bilet_ucret_onayla(uuid)', 'public.bilet_ucret_reddet(uuid, text)',
    'public.bilet_ucret_geri_al(uuid)',
    'public.cikis_duzelt_onayla(uuid)', 'public.cikis_duzelt_reddet(uuid, text)',
    'public.cikis_duzelt_geri_al(uuid)'] loop
    if has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % kimseye açık olmamalı.', v_fn;
    end if;
  end loop;
end
$do$;

commit;
