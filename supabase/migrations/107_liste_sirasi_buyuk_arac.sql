-- ============================================================
-- 107  Gişe listelerinin sırası + "Büyük araç"
-- ============================================================
begin;

-- Sahip 02.12, iki iş:
--
-- 1) İçeride ve Çıkanlar'da sıra: önce normal ve Sabit ücretli (birlikte),
--    sonra Misafir (0 TL), en sonda Abonman; her grup kendi içinde tarihe
--    göre. İçeride listesinin hepsi istemciye gelir, orada sıralanır
--    (src/features/gise/iceride.ts `grupluSirala`, aynı kural). Çıkanlar
--    20'şer sayfalanır; sıra sunucudan gelmezse "Daha fazla göster" normal
--    biletleri abonmanların altına eklerdi. Bunun için PostgREST hesaplı
--    alanı: `order=liste_sirasi.asc,cikis_at.desc,id.desc`. Adsız parametre:
--    /rpc altında RPC olarak görünmez. Tablo değişmez, yalnızca okunur.
--    BU GÖÇ ÖN YÜZDEN ÖNCE: olmayan bir alanla sıralama isteği PostgREST'te
--    hata verir, Çıkanlar boş kalırdı.
--
-- 2) "Ticari araç" artık her yerde "Büyük araç". Kullanıcıya dönen sunucu
--    mesajları beş fonksiyonda; her biri SON gövdesinden harfi harfine
--    yeniden yazılır, tek fark bu söz (gövde içindeki yorumlar dahil — smoke
--    PASS 187 gövdelerin hiçbirinde eski sözü aramaz). İmzalar aynı,
--    `create or replace` yetkileri korur. Kolon ve fonksiyon adları
--    (ticari_kurus, bilet_ticari, …) değişmez: kimse görmez.

-- ------------------------------------------------------- liste_sirasi -----
create or replace function public.liste_sirasi(public.biletler)
returns smallint
language sql immutable set search_path = public as $$
  select (case
            when $1.abonman_id is not null then 3
            when $1.misafir_kurus = 0 then 2
            else 1                                 -- normal ve Sabit ücretli
          end)::smallint;
$$;

revoke all on function public.liste_sirasi(public.biletler) from public, anon, authenticated, service_role;
grant execute on function public.liste_sirasi(public.biletler) to authenticated;

-- ---------------------------------------------------------- Büyük araç ---
-- tarife_guncelle: the body of 093, unchanged except "ticari araç" → "büyük araç" (2×).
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
  -- 093: boş = büyük araç düğmesi yok; girilirse sıfırdan büyük.
  if p_ticari_kurus is not null and p_ticari_kurus <= 0 then
    raise exception 'Büyük araç ücreti sıfırdan büyük olmalı (ya da boş bırakılmalı).';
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

-- bilet_ticari: the body of 093, unchanged except "ticari araç" → "büyük araç" (4×).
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
    raise exception 'Bilet açık değil; büyük araç ücreti yalnızca araç içerideyken değiştirilebilir.';
  end if;

  if p_acik then
    if v_b.ticari_kurus is not null then
      return v_b.ticari_kurus;
    end if;
    if v_b.abonman_id is not null then
      raise exception 'Abonman araçta büyük araç ücreti alınmaz.';
    end if;
    if v_b.anlasma_kurus is not null then
      raise exception 'Anlaşmalı fiyatta büyük araç ücreti ayrıca alınmaz.';
    end if;
    select t.ticari_kurus into v_fiyat
      from public.tarifeler t where t.gecerli_bitis is null;
    if v_fiyat is null then
      raise exception 'Büyük araç ücreti tarifede tanımlı değil.';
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

-- giris_fisi_bas: the body of 094, unchanged except "ticari araç" → "büyük araç" (2×).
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
      raise exception 'Anlaşmalı fiyatta büyük araç ücreti ayrıca alınmaz.';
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
        raise exception 'Büyük araç ücreti tarifede tanımlı değil.';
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

-- bilet_cikis_duzelt_hesap: the body of 096, unchanged except "ticari araç" → "büyük araç" (3×).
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
  -- 096: giris_modu NULL olabilir → `is not distinct from` (asla NULL dönmez).
  v_ticari_sayilir := p_b.abonman_id is null
                      and (p_b.anlasma_kurus is null
                           or p_b.giris_modu is not distinct from 'PESIN');
  v_eski_ticari := case when v_ticari_sayilir then coalesce(p_b.ticari_kurus, 0) else 0 end;

  if p_ticari and not v_ticari_sayilir then
    raise exception '%', case when p_b.abonman_id is not null
      then 'Büyük araç ücreti abonmanlı bilete eklenmez.'
      else 'Büyük araç ücreti elle yazılan anlaşmaya ayrıca eklenmez.' end;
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
      raise exception 'Tarifede büyük araç ücreti yok.';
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

-- biletler_misafir_guard: the body of 097, unchanged except "ticari araç" → "büyük araç" (1×).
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
      raise exception 'Misafir araçta büyük araç ücreti alınmaz.';
    end if;
    if new.giris_modu is not null and new.giris_modu is distinct from old.giris_modu then
      raise exception 'Misafir araçta giriş fişi seçenekleri kullanılmaz; sabit misafir ücreti geçerlidir.';
    end if;
  end if;
  return new;
end
$fn$;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  v_txt text;
begin
  if not has_function_privilege('authenticated', 'public.liste_sirasi(public.biletler)', 'execute')
     or has_function_privilege('anon', 'public.liste_sirasi(public.biletler)', 'execute')
     or has_function_privilege('service_role', 'public.liste_sirasi(public.biletler)', 'execute') then
    raise exception 'DOĞRULAMA: liste_sirasi yalnızca authenticated''a açık olmalı.';
  end if;
  select string_agg(p.proname, ', ') into v_txt
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.prosrc ilike '%ticari araç%';
  if v_txt is not null then
    raise exception 'DOĞRULAMA: sunucu mesajında hâlâ "ticari araç" var: %', v_txt;
  end if;
end
$do$;

commit;
