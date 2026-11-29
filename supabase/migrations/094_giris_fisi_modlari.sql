-- =====================================================================
-- 094  Giriş fişi: Belirsiz / Peşin Ödeme / Anlaşmalı
-- =====================================================================
begin;

-- Sahip 29.11: "Giriş fişi yazdır" üç seçenek sunar.
--   * Belirsiz: süre yok; oto yıkama / ticari araç düğmeleri ücreti değiştirir.
--   * Peşin Ödeme: tarife aralığı (2–4 saat…) seçilir, ödeme yöntemi ZORUNLU,
--     fişte "NAKİT ÖDENDİ"…; ticari araç satırı fişte isteğe bağlı (fiyat
--     yine eklenir).
--   * Anlaşmalı: tutar + gün/saat (080'deki gibi), yıkama, isteğe bağlı peşin.
--   * Peşin ödeme Onay'a düşer (BEKLIYOR) ama bileti çıkışa götürmez.
--   * Süre aşımı: Yönetici ve Personel uyarılır, kartta yazar; gerekirse
--     onlar işlem yapar — otomatik ek ücret YOK. Bu, 080'in anlaşma
--     davranışıdır (süre içinde sabit fiyat, bitişte herkese bir bildirim,
--     "Fazla süreyi ekle"). Bu yüzden Peşin de bir anlaşmadır: fiyatı
--     sunucu tarife aralığından hesaplar.
--   * Aynı ayarla yeniden basım: ekranda uyarı (fişe yazılmaz). Farklı
--     ayarla: uyarı, yine basılır, bilet güncellenir; peşin ödeme değiştiyse
--     eskisi karşı kayıtla düşer, yenisi yazılır (para düzenlenmez).
--
-- Para kuralları (094):
--   * biletler.pesin_kurus / pesin_yontem: içerideyken alınmış para.
--     Reddedilmemiş peşin tahsilat kayıtlarının toplamı = pesin_kurus.
--   * Çıkışta yalnızca kalan (ücret − peşin) alınır; kalan yoksa yöntem
--     gerekmez. Kapanınca tahsil_kurus peşini içerir (raporlar, filtreler
--     ve çıkış fişi "ödendi"yi tahsil_kurus'tan okur).
--   * Kamera kapatınca (089/090, tahsil 0 yazar) tetik tahsil_kurus'u peşine
--     yükseltir: kamera fonksiyonları yeniden yazılmaz.
--   * İçerideki peşin bilette sabit ücret (anlaşma + Peşin'de ticari +
--     yıkama) ödenenin altına inemez; puan kullanılmaz. Değişiklik fiş
--     ekranından yapılır.
-- Smoke test: PASS 151–156.

do $$
begin
  if to_regprocedure('public.bilet_ticari(uuid, boolean)') is null then
    raise exception '094: önce 093 çalıştırılmalı.';
  end if;
end $$;

-- ------------------------------------------------------------- sütunlar ---
alter table public.biletler
  add column if not exists giris_modu text
    constraint biletler_giris_modu_ck check (giris_modu in ('BELIRSIZ', 'PESIN', 'ANLASMALI')),
  add column if not exists pesin_kurus integer
    constraint biletler_pesin_kurus_ck check (pesin_kurus is null or pesin_kurus > 0),
  add column if not exists pesin_yontem public.odeme_yontemi,
  -- Ticari araç satırı giriş fişinde görünsün mü (fiyat her durumda eklenir).
  add column if not exists ticari_fiste boolean not null default true;

-- 027'nin kuralı "ya tamamı alınmıştır ya hiçbiri" idi. Peşin bilet fazla
-- süreyle (kamera ya da borçlu çıkış) kapanınca yalnızca peşin alınmıştır:
-- tahsil = peşin < ücret. Üçüncü hal olarak buna izin verilir; kalan
-- bilet_tahsil ile alınınca tahsil = ücret − indirim olur.
alter table public.biletler drop constraint if exists biletler_tahsil_ck;
alter table public.biletler add constraint biletler_tahsil_ck
  check (durum <> 'KAPALI'
         or tahsil_kurus = 0
         or tahsil_kurus = ucret_kurus - indirim_kurus
         or (pesin_kurus is not null and tahsil_kurus = pesin_kurus));

alter table public.tahsilatlar
  add column if not exists pesin boolean not null default false;

-- Her basımın seçimleri; "aynı ayarla yeniden basım" bununla anlaşılır.
alter table public.fis_basimlari
  add column if not exists ayar jsonb;

-- ------------------------------------------------------- tek fiyat yeri ---
-- 093'ün gövdesi; tek fark: anlaşma dalında Peşin modunda ticari eklenir
-- (elle yazılan anlaşmada eklenmez — 093 kuralı aynen).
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

-- -------------------------------------------------- peşin bilet tetiği ---
-- (1) Kapanış: ödenenin altında ücretle kapanmaz; tahsil_kurus peşini içerir
--     (kamera 0 yazsa bile).
-- (2) İçerideyken (fiş ekranı ve Onay reddi dışında): sabit ücret ödenenin
--     altına inemez, puan kullanılmaz. Anlaşma Tahsilat'tan değişirse bilet
--     artık Peşin değil, Anlaşmalı sayılır.
create or replace function public.biletler_pesin_guard() returns trigger
language plpgsql as $fn$
declare
  v_serbest boolean := coalesce(current_setting('app.pesin', true), '') = old.id::text;
begin
  if old.durum = 'ACIK' and new.durum = 'KAPALI' and old.pesin_kurus is not null then
    if new.ucret_kurus < old.pesin_kurus then
      raise exception 'Peşin ödenen tutarın (% ₺) altında ücretle çıkış verilemez.',
        (old.pesin_kurus / 100.0)::numeric(12,2);
    end if;
    new.tahsil_kurus  := greatest(coalesce(new.tahsil_kurus, 0), old.pesin_kurus);
    new.odeme_yontemi := coalesce(new.odeme_yontemi, old.pesin_yontem);
    return new;
  end if;

  if old.durum <> 'ACIK' or new.durum <> 'ACIK' or v_serbest then
    return new;
  end if;

  if (new.anlasma_kurus is distinct from old.anlasma_kurus
      or new.anlasma_bitis is distinct from old.anlasma_bitis)
     and old.giris_modu in ('PESIN', 'ANLASMALI') then
    new.giris_modu := case when new.anlasma_kurus is null then null else 'ANLASMALI' end;
  end if;

  if old.pesin_kurus is not null then
    if new.indirim_kurus is distinct from old.indirim_kurus then
      raise exception 'Peşin ödenmiş bilette puan kullanılmaz.';
    end if;
    -- CASE in parentheses: an IF condition ends at the first bare THEN.
    if new.anlasma_kurus is null
       or new.anlasma_kurus
          + (case when new.giris_modu = 'PESIN' then coalesce(new.ticari_kurus, 0) else 0 end)
          + coalesce(new.yikama_kurus, 0) < old.pesin_kurus then
      raise exception 'Peşin ödenmiş bilet fiş ekranından değiştirilir (ödenen: % ₺).',
        (old.pesin_kurus / 100.0)::numeric(12,2);
    end if;
  end if;
  return new;
end
$fn$;

drop trigger if exists biletler_pesin_guard_tg on public.biletler;
create trigger biletler_pesin_guard_tg
  before update on public.biletler
  for each row execute function public.biletler_pesin_guard();

-- --------------------------------------------- canlı önizleme fiyatları ---
-- Aralıkların yalnızca otopark fiyatı (yıkama, ticari, anlaşma yok; süre
-- aşımı TAM — 088 fis_tahmini gibi). Peşin'in gerçek tutarını basarken
-- giris_fisi_bas hesaplar; bu yalnızca ekrandaki önizleme içindir.
create or replace function public.giris_fisi_fiyatlari(p_bilet_id uuid, p_dakikalar integer[])
returns table (dakika integer, kurus integer)
language plpgsql stable security definer set search_path = public as $fn$
declare
  v_b public.biletler;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if coalesce(array_length(p_dakikalar, 1), 0) not between 1 and 12 then
    raise exception 'En çok 12 aralık.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id;
  if not found or v_b.durum <> 'ACIK' then
    raise exception 'Fiyat yalnızca içerideki araç için verilir.';
  end if;

  v_b.abonman_id    := null;
  v_b.anlasma_kurus := null;
  v_b.yikama_kurus  := null;
  v_b.ticari_kurus  := null;
  v_b.asim_karar    := 'TAM';

  return query
  select d, public.bilet_ucreti(v_b, v_b.giris_at + make_interval(mins => d))
    from unnest(p_dakikalar) as d
   where d between 1 and 1440
   order by d;
end
$fn$;

-- ------------------------------------------------------- fişi bas (094) ---
create or replace function public.giris_fisi_bas(
  p_bilet_id      uuid,
  p_mod           text,
  p_dakika        integer,
  p_anlasma_kurus integer,
  p_anlasma_saat  integer,
  p_yikama        boolean,
  p_ticari        boolean,
  p_ticari_fiste  boolean,
  p_pesin_yontem  public.odeme_yontemi
) returns table (basim integer, ayni boolean, pesin_kurus integer)
language plpgsql security definer set search_path = public as $fn$
declare
  v_mod     text := upper(btrim(coalesce(p_mod, '')));
  v_b       public.biletler;
  v_y       public.biletler;
  v_k       public.biletler;
  v_pesin   integer;
  v_yontem  public.odeme_yontemi;
  v_ayar    jsonb;
  v_onceki  jsonb;
  v_n       integer;
  v_vardiya uuid;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if v_mod not in ('BELIRSIZ', 'PESIN', 'ANLASMALI') then
    raise exception 'Fiş türü Belirsiz, Peşin Ödeme ya da Anlaşmalı olmalı.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.durum <> 'ACIK' then
    raise exception 'Giriş fişi yalnızca içerideki araca basılır.';
  end if;
  if v_b.abonman_id is not null then
    raise exception 'Abonman araçta giriş fişi seçenekleri kullanılmaz; ücret alınmaz.';
  end if;

  if v_mod = 'PESIN' then
    if p_dakika is null or p_dakika not between 1 and 1440 then
      raise exception 'Peşin ödeme için süre seçin.';
    end if;
    if p_pesin_yontem is null then
      raise exception 'Ödeme yöntemi seçin.';
    end if;
  elsif v_mod = 'ANLASMALI' then
    if p_anlasma_kurus is null or p_anlasma_kurus <= 0 then
      raise exception 'Anlaşma fiyatı sıfırdan büyük olmalı.';
    end if;
    if p_anlasma_saat is null or p_anlasma_saat < 1 or p_anlasma_saat > 2160 then
      raise exception 'Anlaşma süresi 1 saat ile 90 gün arasında olmalı.';
    end if;
    if coalesce(p_ticari, false) then
      raise exception 'Anlaşmalı fiyatta ticari araç ücreti ayrıca alınmaz.';
    end if;
  end if;

  v_y := v_b;

  -- Yıkama / ticari: zaten varsa kilitli fiyat kalır (078/093), yoksa o
  -- anki tarife fiyatı alınır.
  if coalesce(p_yikama, false) then
    if v_y.yikama_kurus is null then
      select t.yikama_kurus into v_y.yikama_kurus
        from public.tarifeler t where t.gecerli_bitis is null;
      if v_y.yikama_kurus is null then
        raise exception 'Oto yıkama ücreti tarifede tanımlı değil.';
      end if;
      v_y.yikama_at := now();
    end if;
  else
    v_y.yikama_kurus := null;
    v_y.yikama_at    := null;
  end if;

  if coalesce(p_ticari, false) then
    if v_y.ticari_kurus is null then
      select t.ticari_kurus into v_y.ticari_kurus
        from public.tarifeler t where t.gecerli_bitis is null;
      if v_y.ticari_kurus is null then
        raise exception 'Ticari araç ücreti tarifede tanımlı değil.';
      end if;
      v_y.ticari_at := now();
    end if;
  else
    v_y.ticari_kurus := null;
    v_y.ticari_at    := null;
  end if;

  v_y.ticari_fiste := coalesce(p_ticari_fiste, true);
  v_y.giris_modu   := v_mod;

  if v_mod = 'BELIRSIZ' then
    v_y.anlasma_kurus := null;
    v_y.anlasma_bitis := null;
  elsif v_mod = 'ANLASMALI' then
    v_y.anlasma_kurus := p_anlasma_kurus;
    v_y.anlasma_bitis := v_b.giris_at + make_interval(hours => p_anlasma_saat);
  else
    -- Peşin: aralığın otopark fiyatı, sunucuda (giris_fisi_fiyatlari ile aynı).
    v_k := v_b;
    v_k.anlasma_kurus := null;
    v_k.yikama_kurus  := null;
    v_k.ticari_kurus  := null;
    v_k.asim_karar    := 'TAM';
    v_y.anlasma_kurus := public.bilet_ucreti(v_k, v_b.giris_at + make_interval(mins => p_dakika));
    if coalesce(v_y.anlasma_kurus, 0) <= 0 then
      raise exception 'Bu süre için ücret çıkmıyor; Belirsiz seçin.';
    end if;
    v_y.anlasma_bitis := v_b.giris_at + make_interval(mins => p_dakika);
  end if;

  -- 080'in kuralı: yeni anlaşma, yeni süre.
  if v_y.anlasma_kurus is distinct from v_b.anlasma_kurus
     or v_y.anlasma_bitis is distinct from v_b.anlasma_bitis then
    v_y.anlasma_fazla_at    := null;
    v_y.anlasma_bildirim_at := null;
  end if;

  -- Para: peşin tutar = sabit ücret (anlaşma + Peşin'de ticari + yıkama).
  if v_mod = 'PESIN' or (v_mod = 'ANLASMALI' and p_pesin_yontem is not null) then
    if v_b.indirim_kurus > 0 then
      raise exception 'Önce kullanılan puanı geri alın.';
    end if;
    -- Fazla süre (anlasma_fazla_at) peşine girmez: o, çıkışta alınan kalandır.
    v_pesin  := v_y.anlasma_kurus
                + case when v_mod = 'PESIN' then coalesce(v_y.ticari_kurus, 0) else 0 end
                + coalesce(v_y.yikama_kurus, 0);
    v_yontem := p_pesin_yontem;
  end if;

  if v_pesin is distinct from v_b.pesin_kurus or v_yontem is distinct from v_b.pesin_yontem then
    v_vardiya := public.acik_vardiyam();
    -- Eski peşin ödeme düzenlenmez: karşı kaydı yazılır (060 deseni).
    -- Bekleyen kayıt karşı kayıtla birlikte REDDEDILDI olur (017 tetiği).
    insert into public.tahsilatlar (
      tur, bilet_id, tutar_kurus, yontem, vardiya_id, iptal_of, created_by, aciklama, pesin)
    select t.tur, t.bilet_id, -t.tutar_kurus, t.yontem, v_vardiya, t.id, auth.uid(),
           'Peşin ödeme değişti', true
      from public.tahsilatlar t
     where t.bilet_id = p_bilet_id
       and t.pesin
       and t.iptal_of is null
       and t.tutar_kurus > 0
       and t.durum <> 'REDDEDILDI'
       and not exists (select 1 from public.tahsilatlar r where r.iptal_of = t.id);

    if v_pesin is not null then
      insert into public.tahsilatlar (
        tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by, aciklama, pesin)
      values ('BILET', p_bilet_id, v_pesin, v_yontem, v_vardiya, auth.uid(),
              case when v_mod = 'PESIN' then 'Peşin ödeme' else 'Peşin ödeme (anlaşmalı)' end, true);
    end if;
  end if;

  perform set_config('app.pesin', p_bilet_id::text, true);
  update public.biletler set
    yikama_kurus        = v_y.yikama_kurus,
    yikama_at           = v_y.yikama_at,
    ticari_kurus        = v_y.ticari_kurus,
    ticari_at           = v_y.ticari_at,
    ticari_fiste        = v_y.ticari_fiste,
    giris_modu          = v_y.giris_modu,
    anlasma_kurus       = v_y.anlasma_kurus,
    anlasma_bitis       = v_y.anlasma_bitis,
    anlasma_fazla_at    = v_y.anlasma_fazla_at,
    anlasma_bildirim_at = v_y.anlasma_bildirim_at,
    pesin_kurus         = v_pesin,
    pesin_yontem        = v_yontem
  where id = p_bilet_id;
  perform set_config('app.pesin', '', true);

  -- Basımın ayarı. Uygulamalar aynı biçimi kurar (src/features/fis/girisModu.ts).
  v_ayar := jsonb_build_object(
    'mod',           v_mod,
    'dakika',        case when v_mod = 'PESIN' then p_dakika end,
    'anlasma_kurus', case when v_mod = 'ANLASMALI' then p_anlasma_kurus end,
    'anlasma_saat',  case when v_mod = 'ANLASMALI' then p_anlasma_saat end,
    'yikama',        v_y.yikama_kurus is not null,
    'ticari',        v_y.ticari_kurus is not null,
    'ticari_fiste',  case when v_y.ticari_kurus is not null then v_y.ticari_fiste end,
    'pesin_yontem',  v_yontem);

  select f.ayar into v_onceki
    from public.fis_basimlari f
   where f.bilet_id = p_bilet_id and f.tur = 'GIRIS'
   order by f.created_at desc
   limit 1;

  -- clock_timestamp: aynı işlemdeki iki basım da sıralanabilsin.
  insert into public.fis_basimlari (bilet_id, tur, basan, tahmin_dk, ayar, created_at)
  values (p_bilet_id, 'GIRIS', auth.uid(),
          case when v_mod = 'PESIN' then p_dakika end, v_ayar, clock_timestamp());

  select count(*)::integer into v_n from public.fis_basimlari f
   where f.bilet_id = p_bilet_id and f.tur = 'GIRIS';

  perform public.audit('giris_fisi', 'biletler', p_bilet_id,
    v_ayar || jsonb_build_object('plaka', v_b.plaka, 'pesin', v_pesin, 'basim', v_n,
                                 'onceki', v_onceki));

  return query select v_n, coalesce(v_onceki = v_ayar, false), v_pesin;
end
$fn$;

-- ---------------------------------------------------- bilet_kapat (082) ---
-- 082'nin gövdesi; 094: peşin ödenmiş bilette yalnızca kalan alınır.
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
declare
  v_b            public.biletler;
  v_cikis        timestamptz := now();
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
    -- Peşinsiz bilette 082 gibi; peşin bilette kalan yoksa peşinin yöntemi.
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

-- --------------------------------------------------- bilet_tahsil (082) ---
-- 094: kapalı bilette kalan (net − tahsil) alınır; peşin kaydı "zaten bir
-- tahsilat var" sayılmaz.
create or replace function public.bilet_tahsil(
  p_bilet_id      uuid,
  p_odeme_yontemi public.odeme_yontemi
) returns integer
language plpgsql security definer set search_path = public as $fn$
declare
  v_b       public.biletler;
  v_net     integer;
  v_kalan   integer;
  v_vardiya uuid;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_odeme_yontemi is null then
    raise exception 'Ödeme yöntemi zorunludur.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id for update;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;

  if v_b.durum <> 'KAPALI' then
    raise exception 'Yalnızca çıkışı yapılmış bir bilet tahsil edilebilir.';
  end if;

  if not (public.is_yonetici()
          or coalesce(v_b.kapatan_vardiya_id = public.acik_vardiyam(), false)) then
    raise exception 'Bu bileti tahsil etme yetkiniz yok.';
  end if;

  if public.bilet_asim_bekliyor(v_b, v_b.cikis_at) then
    raise exception 'Süre aşımı: önce karar verin.';
  end if;

  v_net := v_b.ucret_kurus - v_b.indirim_kurus;
  if v_net <= 0 then
    raise exception 'Bu bilette tahsil edilecek ücret yok.';
  end if;
  v_kalan := v_net - v_b.tahsil_kurus;
  if v_kalan <= 0 then
    raise exception 'Bu biletin ödemesi zaten alınmış.';
  end if;

  if exists (select 1 from public.tahsilatlar t
              where t.bilet_id = p_bilet_id
                and not t.pesin                                     -- 094
                and t.iptal_of is null
                and t.durum <> 'REDDEDILDI'
                and not exists (select 1 from public.tahsilatlar r where r.iptal_of = t.id)) then
    raise exception 'Bu bilet için zaten bir tahsilat kaydı var.';
  end if;

  v_vardiya := public.acik_vardiyam();

  perform set_config('app.bilet_tahsil', p_bilet_id::text, true);
  update public.biletler
     set tahsil_kurus = v_b.tahsil_kurus + v_kalan, odeme_yontemi = p_odeme_yontemi
   where id = p_bilet_id;
  perform set_config('app.bilet_tahsil', '', true);

  insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by)
  values ('BILET', p_bilet_id, v_kalan, p_odeme_yontemi, v_vardiya, auth.uid());

  perform public.audit('bilet_sonradan_tahsil', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'tutar', v_kalan, 'yontem', p_odeme_yontemi,
                       'pesin', v_b.pesin_kurus));

  return v_kalan;
end
$fn$;

-- ---------------------------------------------------- fis_basildi (088) ---
-- 094: çıkış fişi kalan borç varken basılmaz (eskiden "hiç ödenmemişken").
create or replace function public.fis_basildi(p_bilet_id uuid, p_tur text, p_tahmin_dk integer)
returns integer
language plpgsql security definer set search_path = public as $$
declare
  v_b public.biletler;
  v_n integer;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_tur not in ('GIRIS', 'CIKIS') or p_tur is null then
    raise exception 'Fiş türü GIRIS ya da CIKIS olmalı.';
  end if;

  select * into v_b from public.biletler where id = p_bilet_id;
  if not found
     or not (public.is_yonetici()
             or v_b.durum = 'ACIK'
             or coalesce(v_b.kapatan_vardiya_id = public.acik_vardiyam(), false)
             or (v_b.durum = 'KAPALI'
                 and v_b.cikis_at >= (((now() at time zone 'Europe/Istanbul')::date - 2)::timestamp
                                      at time zone 'Europe/Istanbul'))) then
    raise exception 'Bilet bulunamadı.';
  end if;

  if p_tur = 'GIRIS' then
    if v_b.durum <> 'ACIK' then
      raise exception 'Giriş fişi yalnızca içerideki araca basılır.';
    end if;
  else
    if v_b.durum <> 'KAPALI' then
      raise exception 'Çıkış fişi araç çıkış yaptıktan sonra basılır.';
    end if;
    if v_b.tahsil_kurus < v_b.ucret_kurus - v_b.indirim_kurus then  -- 094
      if public.bilet_asim_bekliyor(v_b, v_b.cikis_at) then
        raise exception 'Önce süre aşımı için karar verin.';
      end if;
      raise exception 'Önce ödeme toplayın.';
    end if;
  end if;

  insert into public.fis_basimlari (bilet_id, tur, basan, tahmin_dk, created_at)
  values (v_b.id, p_tur, auth.uid(), case when p_tur = 'GIRIS' then p_tahmin_dk end, clock_timestamp());

  select count(*) into v_n from public.fis_basimlari
   where bilet_id = v_b.id and tur = p_tur;
  return v_n;
end $$;

-- ------------------------------------------------ tahsilat_reddet (028) ---
-- 094: reddedilen kayıt biletten yalnızca kendi tutarını düşer. Peşin kayıt
-- içerideki bilette peşini kaldırır; kapalı bilette tahsil'den düşülür.
create or replace function public.tahsilat_reddet(
  p_ids uuid[], p_sebep text default null
) returns integer
language plpgsql security definer set search_path = public as $fn$
declare
  v_r record;
  v_n integer := 0;
begin
  if not public.is_yonetici() then
    raise exception 'Yalnızca Yönetici tahsilat reddedebilir.';
  end if;

  for v_r in
    with u as (
      update public.tahsilatlar
         set durum     = 'REDDEDILDI',
             onaylayan = auth.uid(),
             onay_at   = now(),
             onay_notu = nullif(btrim(coalesce(p_sebep, '')), '')
       where id = any (p_ids) and durum = 'BEKLIYOR'
      returning id, tur, tutar_kurus, bilet_id, iptal_of, pesin
    )
    select * from u
  loop
    if v_r.tur = 'BILET' and v_r.bilet_id is not null and v_r.iptal_of is null then
      if v_r.pesin then
        perform set_config('app.pesin', v_r.bilet_id::text, true);
        update public.biletler
           set pesin_kurus = null, pesin_yontem = null
         where id = v_r.bilet_id and durum = 'ACIK';
        perform set_config('app.pesin', '', true);
      end if;
      perform set_config('app.bilet_tahsil', v_r.bilet_id::text, true);
      update public.biletler
         set tahsil_kurus  = greatest(tahsil_kurus - v_r.tutar_kurus, 0),
             odeme_yontemi = case when tahsil_kurus - v_r.tutar_kurus > 0
                                  then case when v_r.pesin then odeme_yontemi
                                            else coalesce(pesin_yontem, odeme_yontemi) end
                             end
       where id = v_r.bilet_id and durum = 'KAPALI' and tahsil_kurus <> 0;
      perform set_config('app.bilet_tahsil', '', true);
    end if;

    perform public.audit('tahsilat_reddet', 'tahsilatlar', v_r.id,
      jsonb_build_object('tur', v_r.tur, 'tutar', v_r.tutar_kurus, 'pesin', v_r.pesin,
                         'sebep', btrim(coalesce(p_sebep, ''))));
    v_n := v_n + 1;
  end loop;

  return v_n;
end
$fn$;

-- ------------------------------------------- bilet_kamera_geri_ac (054) ---
-- 094: "ödeme alınmamış" = peşinden fazlası alınmamış; peşin bilette kalır.
create or replace function public.bilet_kamera_geri_ac(p_bilet_id uuid)
returns boolean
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

  if v_b.durum <> 'KAPALI' or v_b.cikis_kaynak is distinct from 'KAMERA' then
    raise exception 'Yalnızca kameranın kapattığı bir bilet geri açılabilir.';
  end if;

  if not (public.is_yonetici()
          or coalesce(v_b.kapatan_vardiya_id = public.acik_vardiyam(), false)) then
    raise exception 'Bu bileti geri açma yetkiniz yok.';
  end if;

  if v_b.tahsil_kurus > coalesce(v_b.pesin_kurus, 0)
     or exists (select 1 from public.tahsilatlar t
                 where t.bilet_id = p_bilet_id and t.iptal_of is null
                   and not t.pesin
                   and t.durum <> 'REDDEDILDI') then
    raise exception 'Bu biletin ödemesi alınmış; geri açılamaz.';
  end if;

  if exists (select 1 from public.biletler b
              where b.plaka = v_b.plaka and b.durum = 'ACIK') then
    raise exception 'Bu plakayla içeride başka bir bilet var; önce onu iptal edin.';
  end if;

  perform set_config('app.bilet_geri_ac', p_bilet_id::text, true);
  update public.biletler set
    park_yeri_id       = case
                           when exists (select 1 from public.biletler o
                                         where o.durum = 'ACIK' and o.id <> p_bilet_id
                                           and o.park_yeri_id = v_b.park_yeri_id)
                           then null else v_b.park_yeri_id
                         end,
    durum              = 'ACIK',
    cikis_at           = null,
    ucret_kurus        = 0,
    tahsil_kurus       = 0,
    odeme_yontemi      = null,
    cikis_by           = null,
    cikis_kaynak       = null,
    kapatan_vardiya_id = null,
    cikis_foto         = null,
    cikis_bekliyor_at  = null
  where id = p_bilet_id;
  perform set_config('app.bilet_geri_ac', '', true);

  perform public.audit('bilet_kamera_geri_acildi', 'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'cikis_at', v_b.cikis_at,
                       'ucret', v_b.ucret_kurus, 'vardiya', v_b.kapatan_vardiya_id,
                       'park_yeri', v_b.park_yeri_id));
  perform public.notify_yonetici('KAMERA_GERI_ACILDI', 'Kamera çıkışı geri alındı',
    v_b.plaka || ' — araç çıkmamış, bilet yeniden açık.',
    '/gise/bilet/' || p_bilet_id);

  return true;
end
$fn$;

-- -------------------------------------------- bilet_cikis_geri_al (060) ---
-- 094: yalnızca çıkışta alınan para karşı kayıtla döner; peşin ödeme kalır.
create or replace function public.bilet_cikis_geri_al(p_bilet_id uuid, p_sebep text)
returns boolean
language plpgsql security definer set search_path = public as $fn$
declare
  v_b     public.biletler;
  v_sebep text := btrim(coalesce(p_sebep, ''));
  v_iade  integer;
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

  if v_b.durum <> 'KAPALI' then
    raise exception 'Yalnızca çıkışı yapılmış bir bilet geri alınabilir.';
  end if;

  if not (public.is_yonetici()
          or coalesce(v_b.kapatan_vardiya_id = public.acik_vardiyam(), false)) then
    raise exception 'Bu bileti geri açma yetkiniz yok.';
  end if;

  if exists (select 1 from public.biletler b
              where b.plaka = v_b.plaka and b.durum = 'ACIK') then
    raise exception 'Bu plakayla içeride başka bir bilet var; önce onu iptal edin.';
  end if;

  with ters as (
    insert into public.tahsilatlar (
      tur, bilet_id, tutar_kurus, yontem, vardiya_id, iptal_of, created_by, aciklama)
    select t.tur, t.bilet_id, -t.tutar_kurus, t.yontem, public.acik_vardiyam(), t.id,
           auth.uid(), 'Çıkış geri alındı'
      from public.tahsilatlar t
     where t.bilet_id = p_bilet_id
       and not t.pesin                                              -- 094
       and t.iptal_of is null
       and t.tutar_kurus > 0
       and t.durum <> 'REDDEDILDI'
       and not exists (select 1 from public.tahsilatlar r where r.iptal_of = t.id)
    returning tutar_kurus
  )
  select coalesce(-sum(tutar_kurus), 0)::integer into v_iade from ters;

  perform set_config('app.bilet_geri_ac', p_bilet_id::text, true);
  update public.biletler set
    park_yeri_id       = case
                           when exists (select 1 from public.biletler o
                                         where o.durum = 'ACIK' and o.id <> p_bilet_id
                                           and o.park_yeri_id = v_b.park_yeri_id)
                           then null else v_b.park_yeri_id
                         end,
    durum              = 'ACIK',
    cikis_at           = null,
    ucret_kurus        = 0,
    tahsil_kurus       = 0,
    odeme_yontemi      = null,
    cikis_by           = null,
    cikis_kaynak       = null,
    kapatan_vardiya_id = null,
    cikis_foto         = null,
    cikis_bekliyor_at  = null,
    ucret_degistirildi = false,
    ucret_sebep        = null
  where id = p_bilet_id;
  perform set_config('app.bilet_geri_ac', '', true);

  perform public.audit(
    case when v_b.cikis_kaynak = 'KAMERA' then 'bilet_kamera_geri_acildi'
         else 'bilet_cikis_geri_alindi' end,
    'biletler', p_bilet_id,
    jsonb_build_object('plaka', v_b.plaka, 'sebep', v_sebep,
                       'cikis_at', v_b.cikis_at, 'cikis_kaynak', v_b.cikis_kaynak,
                       'cikis_by', v_b.cikis_by, 'ucret', v_b.ucret_kurus,
                       'ucret_sebep', v_b.ucret_sebep, 'tahsil', v_b.tahsil_kurus,
                       'yontem', v_b.odeme_yontemi, 'vardiya', v_b.kapatan_vardiya_id,
                       'park_yeri', v_b.park_yeri_id, 'iade', v_iade,
                       'pesin', v_b.pesin_kurus));
  perform public.notify_yonetici('KAMERA_GERI_ACILDI', 'Çıkış geri alındı',
    v_b.plaka || ' — ' || v_sebep
      || case when v_iade > 0
              then ' · ' || (v_iade / 100.0)::numeric(12,2) || ' ₺ geri alındı'
              else '' end,
    '/gise/bilet/' || p_bilet_id);

  return true;
end
$fn$;

-- ---------------------------------------------------- bilet_iptal (050) ---
-- 094: içerideki biletin peşin ödemesi de karşı kayıtla düşer (eskiden
-- yalnızca kapalı biletin parası). Zaten düşmüş kayıt ikinci kez düşmez.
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
      v_b.plaka || ' — ' || btrim(p_sebep), '/finans/onay');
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

-- ------------------------------------------ anlasma_bildirim_gonder (080) ---
-- 094: Peşin biletin mesajı "Peşin süresi doldu".
create or replace function public.anlasma_bildirim_gonder() returns void
language plpgsql security definer set search_path = public as $fn$
declare
  r record;
begin
  if not pg_try_advisory_xact_lock(hashtext('anlasma_bildirim_gonder')) then
    return;
  end if;
  for r in
    select b.id, b.plaka, b.giris_modu
      from public.biletler b
     where b.durum = 'ACIK'
       and b.anlasma_bitis is not null
       and b.anlasma_bitis <= now()
       and b.anlasma_bildirim_at is null
     order by b.anlasma_bitis
     for update skip locked
  loop
    if r.giris_modu = 'PESIN' then
      perform public.notify_herkes('ANLASMA', 'Peşin süresi doldu',
        r.plaka || ': peşin ödenen süre doldu', '/gise/bilet/' || r.id);
    else
      perform public.notify_herkes('ANLASMA', 'Anlaşma süresi doldu',
        r.plaka || ': anlaşma süresi doldu', '/gise/bilet/' || r.id);
    end if;
    update public.biletler set anlasma_bildirim_at = now() where id = r.id;
  end loop;
end
$fn$;

-- ------------------------------------------ kamera_cikis_bildir (089) ---
-- 089'un gövdesi; tek fark: borç peşin düşülerek hesaplanır (tetik
-- tahsil_kurus'u peşine yükseltir). CREATE OR REPLACE yetkileri korur.
create or replace function public.kamera_cikis_bildir(
  p_plaka    text,
  p_islem_id uuid,
  p_zaman    timestamptz,
  p_foto     text default null,
  p_ham      jsonb default null
) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_plaka    text;
  v_limit_dk integer;
  v_id       uuid;
  v_adaylar  uuid[];
  v_kuyruk   text;
  v_b        public.biletler;
  v_ucret    integer;
  v_net      integer;
  v_vardiya  uuid;
  v_sebep    text;
  v_cikis_dk integer;
begin
  -- 054: yalnızca kamera (eskiden `is_staff() or auth.uid() is null`).
  if auth.uid() is not null then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_zaman is null then
    raise exception 'Kamera kaydı zaman damgası olmadan kabul edilmez.';
  end if;

  v_plaka := public.normalize_plaka(p_plaka);

  -- 054: tek kapının "çıkıştan sonra" süresi (048) burada da aynı çıkışın
  -- penceresidir: tekrar gelen çıkış ve az önce geri açılan bilet.
  select o.kamera_gecikme_limiti_dk, o.tek_kapi_cikis_yoksay_dk
    into v_limit_dk, v_cikis_dk
    from public.otopark_ayarlari o where o.id = 1;
  v_limit_dk := coalesce(v_limit_dk, 720);
  v_cikis_dk := coalesce(v_cikis_dk, 5);

  if p_zaman > now() + interval '5 minutes' then
    perform public.istisna_yaz('GELECEK', 'CIKIS', v_plaka, 'KAMERA', p_islem_id,
                               p_ham, p_foto, p_zaman);
    return null;
  end if;
  if p_zaman < now() - make_interval(mins => v_limit_dk) then
    perform public.istisna_yaz('BAYAT', 'CIKIS', v_plaka, 'KAMERA', p_islem_id,
                               p_ham, p_foto, p_zaman);
    return null;
  end if;

  select b.id into v_id from public.biletler b
   where b.durum = 'ACIK' and b.plaka = v_plaka;

  if v_id is null then
    -- 054: aynı çıkış yeniden geldi (iki şeritli CIKIS kapısı: cevap kayboldu
    -- ve köprü tekrar gönderdi, ya da aynı aracın ikinci karesi). Bilet zaten
    -- kameranın kapattığı; "açık bilet yok" kaydı ve uyarısı yanlış olurdu.
    -- Tek kapı bunu 2. adımında zaten yok sayar (048) — aynı pencere.
    select b.id into v_id from public.biletler b
     where b.plaka = v_plaka and b.durum = 'KAPALI' and b.cikis_kaynak = 'KAMERA'
       and p_zaman between b.cikis_at - make_interval(mins => v_cikis_dk)
                       and b.cikis_at + make_interval(mins => v_cikis_dk)
     order by b.cikis_at desc
     limit 1;
    if v_id is not null then
      return v_id;
    end if;

    -- 089: Personelin ödemesini alıp kapattığı bilet; araç şimdi çıkıyor.
    v_id := public.odenmis_cikis(v_plaka, p_zaman, p_islem_id, true);
    if v_id is not null then
      return v_id;
    end if;

    v_kuyruk := right(v_plaka, 4);
    if length(v_kuyruk) = 4 then
      select array_agg(b.id) into v_adaylar from public.biletler b
       where b.durum = 'ACIK' and right(b.plaka, 4) = v_kuyruk;
    end if;

    if v_adaylar is null or array_length(v_adaylar, 1) is null then
      perform public.istisna_yaz('ACIK_BILET_YOK', 'CIKIS', v_plaka, 'KAMERA', p_islem_id,
                                 p_ham, p_foto, p_zaman);
      return null;
    end if;
    -- 054: benzer plaka tahmin edilmez — tek aday da olsa insana gider.
    perform public.istisna_yaz('COKLU_ESLESME', 'CIKIS', v_plaka, 'KAMERA', p_islem_id,
                               p_ham, p_foto, p_zaman, v_adaylar);
    return null;
  end if;

  -- 054: bileti kapat (ödemesiz). Ücret 030'un `bilet_kapat` kuralıyla aynı,
  -- yalnızca saat OLAYIN saati.
  select * into v_b from public.biletler where id = v_id for update;
  -- Kilidi beklerken biri bileti kapattı ya da iptal etti: 002'deki gibi
  -- hiçbir şey yazılmaz (ne denetim ne "ödeme bekliyor" bildirimi).
  if v_b.durum <> 'ACIK' then
    return v_id;
  end if;

  -- Kapatılamayan çıkışlar ÖNCE: ucret_hesapla girişten önceki bir çıkışta
  -- hata verir ("Çıkış zamanı girişten önce olamaz") ve tüm olayı düşürürdü.
  if p_zaman < v_b.giris_at then
    v_sebep := 'çıkış saati girişten önce';
  elsif exists (select 1 from public.audit_log a
                 where a.tablo = 'biletler' and a.row_id = v_id
                   and a.action = 'bilet_kamera_geri_acildi'
                   and a.created_at >= p_zaman - make_interval(mins => v_cikis_dk)) then
    -- Personel az önce "Araç çıkmadı" dedi; araç hâlâ kameranın önünde
    -- olabilir. Kamera aynı anda tersini söyleyemez: insan karar verir.
    v_sebep := 'az önce "Araç çıkmadı" denildi';
  else
    -- 078: otopark (abonmanda 0) + oto yıkama, tek yerden.
    v_ucret := public.bilet_ucreti(v_b, p_zaman);
    if v_b.indirim_kurus > v_ucret then
      v_sebep := 'kullanılan puan ücretten fazla';
    end if;
  end if;

  if v_sebep is not null then
    -- Kapatılamaz: eskisi gibi yalnızca damga; insan karar verir.
    update public.biletler
       set cikis_bekliyor_at = p_zaman, cikis_foto = coalesce(cikis_foto, p_foto)
     where id = v_id and durum = 'ACIK';
    perform public.notify_yonetici('KAMERA_HAREKET', 'Araç çıkış yaptı',
      v_b.plaka || ' — bilet kendiliğinden kapatılamadı (' || v_sebep
        || '); çıkışı elle yapın.',
      '/gise/bilet/' || v_id);
    return v_id;
  end if;

  -- 094: peşin ödenen düşülür; borç yoksa "ödeme bekliyor" gönderilmez.
  v_net := v_ucret - v_b.indirim_kurus - coalesce(v_b.pesin_kurus, 0);

  -- Açık kasa vardiyası (030: kasa başına tek). `acik_vardiyam()` burada
  -- kullanılamaz: is_staff() ister, kamerada auth.uid() boştur.
  select v.id into v_vardiya from public.vardiyalar v
   where v.kapanis_at is null
   limit 1;

  update public.biletler set
    cikis_at           = p_zaman,
    ucret_kurus        = v_ucret,
    tahsil_kurus       = 0,
    odeme_yontemi      = null,
    durum              = 'KAPALI',
    cikis_by           = null,
    cikis_kaynak       = 'KAMERA',
    cikis_foto         = coalesce(p_foto, v_b.cikis_foto),
    cikis_bekliyor_at  = p_zaman,
    kapatan_vardiya_id = v_vardiya
  where id = v_id and durum = 'ACIK';

  perform public.audit('bilet_kamera_kapatti', 'biletler', v_id,
    jsonb_build_object('plaka', v_b.plaka, 'ucret', v_ucret, 'borc', v_net,
                       'zaman', p_zaman, 'vardiya', v_vardiya));

  if v_net > 0 then
    if v_vardiya is not null then
      perform public.notify_herkes('ODEME_BEKLIYOR', 'Araç çıktı — ödeme bekliyor',
        v_b.plaka || ' · ' || (v_net / 100.0)::numeric(12,2) || ' ₺',
        '/gise/bilet/' || v_id);
    else
      perform public.notify_yonetici('ODEME_BEKLIYOR', 'Araç çıktı — ödeme bekliyor',
        v_b.plaka || ' · ' || (v_net / 100.0)::numeric(12,2)
          || ' ₺ (açık vardiya yoktu)',
        '/gise/bilet/' || v_id);
    end if;
  end if;

  return v_id;
end $$;

-- ---------------------------------------------------------------- yetkiler --
revoke all on function public.biletler_pesin_guard() from public, anon, authenticated, service_role;
revoke all on function public.anlasma_bildirim_gonder() from public, anon, authenticated, service_role;
revoke all on function public.bilet_ucreti(public.biletler, timestamptz) from public, anon, authenticated, service_role;

revoke all on function public.giris_fisi_fiyatlari(uuid, integer[]) from public, anon, authenticated, service_role;
revoke all on function public.giris_fisi_bas(uuid, text, integer, integer, integer, boolean, boolean, boolean, public.odeme_yontemi)
  from public, anon, authenticated, service_role;
revoke all on function public.bilet_kapat(uuid, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)
  from public, anon, authenticated, service_role;
revoke all on function public.bilet_tahsil(uuid, public.odeme_yontemi) from public, anon, authenticated, service_role;
revoke all on function public.fis_basildi(uuid, text, integer) from public, anon, authenticated, service_role;
revoke all on function public.tahsilat_reddet(uuid[], text) from public, anon, authenticated, service_role;
revoke all on function public.bilet_kamera_geri_ac(uuid) from public, anon, authenticated, service_role;
revoke all on function public.bilet_cikis_geri_al(uuid, text) from public, anon, authenticated, service_role;
revoke all on function public.bilet_iptal(uuid, text) from public, anon, authenticated, service_role;

grant execute on function public.giris_fisi_fiyatlari(uuid, integer[]) to authenticated;
grant execute on function public.giris_fisi_bas(uuid, text, integer, integer, integer, boolean, boolean, boolean, public.odeme_yontemi)
  to authenticated;
grant execute on function public.bilet_kapat(uuid, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)
  to authenticated;
grant execute on function public.bilet_tahsil(uuid, public.odeme_yontemi) to authenticated;
grant execute on function public.fis_basildi(uuid, text, integer) to authenticated;
grant execute on function public.tahsilat_reddet(uuid[], text) to authenticated;
grant execute on function public.bilet_kamera_geri_ac(uuid) to authenticated;
grant execute on function public.bilet_cikis_geri_al(uuid, text) to authenticated;
grant execute on function public.bilet_iptal(uuid, text) to authenticated;

do $do$
declare
  f text;
begin
  foreach f in array array[
    'public.giris_fisi_fiyatlari(uuid, integer[])',
    'public.giris_fisi_bas(uuid, text, integer, integer, integer, boolean, boolean, boolean, public.odeme_yontemi)',
    'public.bilet_kapat(uuid, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)',
    'public.bilet_tahsil(uuid, public.odeme_yontemi)',
    'public.fis_basildi(uuid, text, integer)',
    'public.tahsilat_reddet(uuid[], text)',
    'public.bilet_kamera_geri_ac(uuid)',
    'public.bilet_cikis_geri_al(uuid, text)',
    'public.bilet_iptal(uuid, text)'] loop
    if not has_function_privilege('authenticated', f, 'execute')
       or has_function_privilege('anon', f, 'execute')
       or has_function_privilege('service_role', f, 'execute') then
      raise exception '094: % yalnızca authenticated için olmalı', f;
    end if;
    if not exists (select 1 from pg_proc where oid = f::regprocedure
                    and prosecdef and proconfig @> array['search_path=public']) then
      raise exception '094: % SECURITY DEFINER + search_path=public değil', f;
    end if;
  end loop;
  foreach f in array array[
    'public.biletler_pesin_guard()',
    'public.anlasma_bildirim_gonder()',
    'public.bilet_ucreti(public.biletler, timestamptz)'] loop
    if has_function_privilege('authenticated', f, 'execute')
       or has_function_privilege('anon', f, 'execute')
       or has_function_privilege('service_role', f, 'execute') then
      raise exception '094: % kimseye açık olmamalı', f;
    end if;
  end loop;
  if not exists (select 1 from pg_trigger
                  where tgname = 'biletler_pesin_guard_tg' and tgrelid = 'public.biletler'::regclass) then
    raise exception '094: biletler_pesin_guard_tg tetiği kurulmadı';
  end if;
end
$do$;

commit;
