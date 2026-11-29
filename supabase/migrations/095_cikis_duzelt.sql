-- ============================================================================
-- 095  Çıkışı düzelt: yanlış basılan çıkışın ödeme yöntemi ve hizmetleri
-- ============================================================================

begin;

-- Sahip (29.11): çıkış fişi yanlış bilgiyle basıldı (yanlış ödeme yöntemi,
-- unutulan ya da yanlışlıkla eklenen oto yıkama / ticari araç). Bugüne kadar
-- düzeltmenin yolu dolambaçlıydı: ödemeyi Onay'da reddedip yeniden almak ya da
-- "Araç çıkmadı" (çıkış saatini siler, ücreti yeniden hesaplatır). Bu işlem
-- çıkışı OLDUĞU GİBİ bırakır ve yalnızca şunları düzeltir (sahibin kapsamı):
--   · ödeme yöntemi (Nakit ↔ Kredi kartı ↔ Havale …),
--   · oto yıkama / ticari araç ekle ya da kaldır.
-- Elle ücret, plaka ve çıkış saati kapsam dışı.
--
-- Kurallar:
--   · Kim: Personel yalnızca kendi açık vardiyasında kapanmış bileti, Yönetici
--     her bileti (060 bilet_cikis_geri_al ile aynı).
--   · Hangi bilet: KAPALI, borcu yok (borçluda önce "Ödeme topla"), ücretsiz
--     çıkış verilmemiş, iptal isteği beklemiyor.
--   · Ücret yeniden hesaplanmaz, FARKI alınır: yeni ücret = eski ücret − eski
--     yıkama − eski (sayılan) ticari + yeni yıkama + yeni ticari. Otopark kısmı
--     (süre, süre aşımı kararı, elle ücret, anlaşma) hiç değişmez. Fiyat:
--     bilette zaten olan korunur, yeni eklenen bugünün tarifesinden (078 / 093).
--   · 093 kuralı: abonmanlı bilete ve elle yazılan anlaşmaya ticari eklenmez;
--     Peşin modunda eklenir (094).
--   · Taban: peşin ödenenin (094) ve puanla ödenenin altına inilmez.
--   · Para: çıkış kısmı = net − peşin; peşin ödemeye dokunulmaz (o giriş
--     fişinindir). Çıkış tutarı ya da yöntemi değişirse çıkışın canlı her
--     tahsilatı karşı kayıtla düşer (060 deseni), yeni tutar seçilen yöntemle
--     tek satır yazılır; ikisi de "Çıkış düzeltildi" açıklamasıyla bugünkü
--     vardiyaya ve Onay'a düşer. Hiçbir şey değişmiyorsa reddedilir.
--   · Sebep zorunlu; audit 'bilet_cikis_duzeltildi'; Yöneticiye bildirim.
--   · Kapanmış bilet yine kilitli: tetik yalnızca bu işlemin bayrağı altında
--     (`app.bilet_duzelt`) ücret, yıkama, ticari, tahsil ve yönteme izin verir.

do $$
begin
  if to_regprocedure('public.giris_fisi_bas(uuid, text, integer, integer, integer, boolean, boolean, boolean, public.odeme_yontemi)') is null then
    raise exception '095: önce 094 çalıştırılmalı.';
  end if;
end $$;

-- Yeni bildirim türü bu işlemde YALNIZCA tanımlanır; literal'i yalnızca
-- PL/pgSQL gövdesinde geçer ve çalışma anında — commit'ten sonra — çözülür
-- (035 / 050 deseni).
alter type public.bildirim_tur add value if not exists 'CIKIS_DUZELTILDI';

-- ------------------------------------------------- Yönetici bildirimleri ---
-- 084'ün listesi birebir + CIKIS_DUZELTILDI (Personele gitmez).
create or replace function public.bildirim_yonetici_turu(p_tur public.bildirim_tur)
returns boolean
language sql immutable as $fn$
  select p_tur::text in (
    'YENI_UYELIK','VARDIYA_FARK','TERK_EDILMIS','DOLULUK',
    'BILET_IPTAL','UCRET_DEGISIKLIGI','PUAN_KULLANIM','KAMERA',
    'KAMERA_HAREKET','VARDIYA_ACIK','ONAY_BEKLIYOR','PLAKA_SUPHE',
    'VARDIYA_KAPATMA','BILET_IPTAL_TALEBI','KAMERA_GERI_ACILDI',
    'KAMERA_GUNLUK','YENI_ABONMAN','UCRETSIZ_CIKIS','SURE_ASIMI',
    'PIN_KILIT','CIKIS_DUZELTILDI'
  );
$fn$;

-- ----------------------------------------------------------------- tetik ---
-- 082'nin gövdesi birebir; tek fark `app.bilet_duzelt` dalı.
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

  -- 095: Çıkışı düzelt — yalnızca ücret, yıkama, ticari, tahsil ve yöntem
  -- (koşulları ve para kayıtlarını bilet_cikis_duzelt yazar). Çıkış saati,
  -- çıkışı veren, plaka ve geri kalan her şey değişmez.
  if coalesce(current_setting('app.bilet_duzelt', true), '') = old.id::text then
    v_old := v_old - 'ucret_kurus' - 'yikama_kurus' - 'yikama_at'
                   - 'ticari_kurus' - 'ticari_at' - 'tahsil_kurus' - 'odeme_yontemi';
    v_new := v_new - 'ucret_kurus' - 'yikama_kurus' - 'yikama_at'
                   - 'ticari_kurus' - 'ticari_at' - 'tahsil_kurus' - 'odeme_yontemi';
  end if;

  -- 054: kameranın kapattığı biletin çıkış fotoğrafı — yalnızca boşken.
  if coalesce(current_setting('app.kamera_foto', true), '') = old.id::text
     and old.cikis_foto is null then
    v_old := v_old - 'cikis_foto';
    v_new := v_new - 'cikis_foto';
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

-- ------------------------------------------------------ ortak hesap (iç) ---
-- Önizleme ve düzeltme aynı denetim ve hesabı kullanır. İç fonksiyon:
-- yalnızca aşağıdaki iki SECURITY DEFINER fonksiyonun içinden çağrılır,
-- kimseye yetki verilmez. Kimlik (is_staff) çağıranlarda denetlenir.
create or replace function public.bilet_cikis_duzelt_hesap(
  p_b       public.biletler,
  p_yikama  boolean,
  p_ticari  boolean,
  out o_ucret  integer,
  out o_yikama integer,
  out o_ticari integer,
  out o_eski   integer,
  out o_yeni   integer
)
language plpgsql stable set search_path = public as $fn$
declare
  v_ticari_sayilir boolean;   -- bu bilette ticari ücret ücrete giriyor mu
  v_eski_ticari    integer;   -- ücrete girmiş ticari tutarı
  v_tarife         integer;
  v_pesin          integer := coalesce(p_b.pesin_kurus, 0);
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

  -- 093 / 094: ticari ücret abonmanda hiç, elle yazılan anlaşmada ayrıca
  -- alınmaz; Peşin modunda alınır (bilet_ucreti ile aynı kural).
  v_ticari_sayilir := p_b.abonman_id is null
                      and (p_b.anlasma_kurus is null or p_b.giris_modu = 'PESIN');
  v_eski_ticari := case when v_ticari_sayilir then coalesce(p_b.ticari_kurus, 0) else 0 end;

  if p_ticari and not v_ticari_sayilir then
    raise exception '%', case when p_b.abonman_id is not null
      then 'Ticari araç ücreti abonmanlı bilete eklenmez.'
      else 'Ticari araç ücreti elle yazılan anlaşmaya ayrıca eklenmez.' end;
  end if;

  -- Yıkama: bilette olan fiyat korunur; yeni eklenen bugünün tarifesinden.
  if not p_yikama then
    o_yikama := null;
  elsif p_b.yikama_kurus is not null then
    o_yikama := p_b.yikama_kurus;
  else
    select t.yikama_kurus into v_tarife
      from public.tarifeler t where t.gecerli_bitis is null
     order by t.gecerli_baslangic desc limit 1;
    if v_tarife is null then
      raise exception 'Tarifede oto yıkama ücreti yok.';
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
      raise exception 'Tarifede ticari araç ücreti yok.';
    end if;
    o_ticari := v_tarife;
  end if;

  o_ucret := p_b.ucret_kurus
             - coalesce(p_b.yikama_kurus, 0) - v_eski_ticari
             + coalesce(o_yikama, 0)
             + case when v_ticari_sayilir then coalesce(o_ticari, 0) else 0 end;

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
-- Ekrandaki canlı özet için: yeni toplam ve çıkışta alınan (eski / yeni).
create or replace function public.bilet_cikis_duzelt_onizle(
  p_bilet_id uuid,
  p_yikama   boolean,
  p_ticari   boolean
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
  select * into h from public.bilet_cikis_duzelt_hesap(v_b, coalesce(p_yikama, false), coalesce(p_ticari, false));
  ucret_kurus  := h.o_ucret;
  cikista_eski := h.o_eski;
  cikista_yeni := h.o_yeni;
  return next;
end
$fn$;

-- ------------------------------------------------------------- düzeltme ---
create or replace function public.bilet_cikis_duzelt(
  p_bilet_id      uuid,
  p_yikama        boolean,
  p_ticari        boolean,
  p_odeme_yontemi public.odeme_yontemi,
  p_sebep         text
) returns table (ucret_kurus integer, tahsil_kurus integer)
language plpgsql security definer set search_path = public as $fn$
declare
  v_b       public.biletler;
  v_sebep   text := btrim(coalesce(p_sebep, ''));
  v_yikama  boolean := coalesce(p_yikama, false);
  v_ticari  boolean := coalesce(p_ticari, false);
  h         record;
  v_yontem  public.odeme_yontemi;
  v_tahsil  integer;
  v_degisti boolean;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if v_sebep = '' then
    raise exception 'Sebep zorunludur.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;

  select * into h from public.bilet_cikis_duzelt_hesap(v_b, v_yikama, v_ticari);

  -- Çıkışta alınacak bir şey yoksa yöntem yok sayılır.
  v_yontem := case when h.o_yeni > 0 then p_odeme_yontemi else null end;
  if h.o_yeni > 0 and v_yontem is null then
    raise exception 'Ödeme yöntemi zorunludur.';
  end if;

  v_degisti := h.o_ucret <> v_b.ucret_kurus
               or h.o_yikama is distinct from v_b.yikama_kurus
               or h.o_ticari is distinct from v_b.ticari_kurus
               or h.o_yeni <> h.o_eski
               or (h.o_yeni > 0 and v_yontem is distinct from v_b.odeme_yontemi);
  if not v_degisti then
    raise exception 'Değişiklik yok.';
  end if;

  -- Para: çıkış tutarı ya da yöntemi değiştiyse çıkışın canlı tahsilatları
  -- karşı kayıtla düşer (060 / 094 deseni; peşin satırlara dokunulmaz) ve
  -- yeni tutar tek satır yazılır. Yalnızca hizmet değişip para aynıysa
  -- (fiyatsız kalem olamaz, yine de) satır yazılmaz.
  if h.o_yeni <> h.o_eski
     or (h.o_yeni > 0 and v_yontem is distinct from v_b.odeme_yontemi) then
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
    ucret_kurus   = h.o_ucret,
    yikama_kurus  = h.o_yikama,
    yikama_at     = case when h.o_yikama is null then null
                         when v_b.yikama_kurus is null then now()
                         else v_b.yikama_at end,
    ticari_kurus  = h.o_ticari,
    ticari_at     = case when h.o_ticari is null then null
                         when v_b.ticari_kurus is null then now()
                         else v_b.ticari_at end,
    tahsil_kurus  = v_tahsil,
    odeme_yontemi = coalesce(v_yontem, v_b.pesin_yontem)
  where b.id = p_bilet_id;
  perform set_config('app.bilet_duzelt', '', true);

  perform public.audit('bilet_cikis_duzeltildi', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'sebep', v_sebep,
                       'eski', jsonb_build_object(
                         'ucret', v_b.ucret_kurus, 'tahsil', v_b.tahsil_kurus,
                         'yontem', v_b.odeme_yontemi, 'yikama', v_b.yikama_kurus,
                         'ticari', v_b.ticari_kurus, 'cikista', h.o_eski),
                       'yeni', jsonb_build_object(
                         'ucret', h.o_ucret, 'tahsil', v_tahsil,
                         'yontem', coalesce(v_yontem, v_b.pesin_yontem),
                         'yikama', h.o_yikama, 'ticari', h.o_ticari,
                         'cikista', h.o_yeni),
                       'pesin', v_b.pesin_kurus));
  perform public.notify_yonetici('CIKIS_DUZELTILDI', 'Çıkış düzeltildi',
    v_b.plaka || ' — ' || v_sebep,
    '/gise/bilet/' || p_bilet_id);

  ucret_kurus  := h.o_ucret;
  tahsil_kurus := v_tahsil;
  return next;
end
$fn$;

-- ---------------------------------------------------------------- yetki ---

revoke all on function public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean) from public;
revoke all on function public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean)
  from anon, authenticated, service_role;

revoke all on function public.bilet_cikis_duzelt_onizle(uuid, boolean, boolean) from public;
revoke all on function public.bilet_cikis_duzelt_onizle(uuid, boolean, boolean)
  from anon, authenticated, service_role;
grant execute on function public.bilet_cikis_duzelt_onizle(uuid, boolean, boolean) to authenticated;

revoke all on function public.bilet_cikis_duzelt(uuid, boolean, boolean, public.odeme_yontemi, text) from public;
revoke all on function public.bilet_cikis_duzelt(uuid, boolean, boolean, public.odeme_yontemi, text)
  from anon, authenticated, service_role;
grant execute on function public.bilet_cikis_duzelt(uuid, boolean, boolean, public.odeme_yontemi, text) to authenticated;

-- ------------------------------------------------------------ doğrulama ---

do $do$
declare
  f text;
  r text;
begin
  foreach f in array array[
    'public.bilet_cikis_duzelt(uuid, boolean, boolean, public.odeme_yontemi, text)',
    'public.bilet_cikis_duzelt_onizle(uuid, boolean, boolean)'] loop
    if not has_function_privilege('authenticated', f, 'execute') then
      raise exception '095: % authenticated rolüne kapalı — ekran çalışmaz', f;
    end if;
    foreach r in array array['anon', 'service_role'] loop
      if has_function_privilege(r, f, 'execute') then
        raise exception '095: % % rolüne açık kaldı', f, r;
      end if;
    end loop;
  end loop;

  foreach r in array array['anon', 'authenticated', 'service_role'] loop
    if has_function_privilege(r, 'public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean)', 'execute') then
      raise exception '095: iç hesap fonksiyonu % rolüne açık kaldı', r;
    end if;
  end loop;

  if not exists (select 1 from pg_trigger
                  where tgname = 'biletler_immutable' and tgrelid = 'public.biletler'::regclass) then
    raise exception '095: biletler_immutable tetiği yok';
  end if;
  if position('app.bilet_duzelt' in pg_get_functiondef('public.biletler_immutable_guard()'::regprocedure)) = 0 then
    raise exception '095: tetik app.bilet_duzelt dalını içermiyor';
  end if;
end
$do$;

commit;
