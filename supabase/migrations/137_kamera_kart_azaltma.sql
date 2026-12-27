-- ============================================================
-- 137  Kamera: gereksiz çözülmemiş kayıtları azalt
-- ============================================================
begin;

-- 18, 22, 23, 24 ve 25.12'de 146 kayıt insan bekledi (günde ~29). Bunların 26'sı
-- plakası emin okunan araçlardı; ayrıca iyi okunan üç geçiş sunucuda atıldı.
-- Beş günün gerçek listesiyle karşılaştırıldı. Sahibin kararları 27.12:
--
-- a. Emin GİREN araç, içeride bir harf uzak plaka varken de bilet açar. Emin
--    ÇIKAN araç sık karışan TEK benzeri kapatır (090 F3); çiftlere V/Y, H/N ve
--    H/M eklendi (35V3135/35Y3135, 35CNJ844/35CHJ844).
-- b. "Az önce girdi / çıktı" pencereleri (3 ve 5 dk) içinde de, 60 sn'den fazla
--    sonra ve yönü bilinen geçiş sayılır. Kayıtlardaki gerçek geçişler 74 ve
--    76 sn arayla; aynı geçişin tekrarları saniyeler içinde geliyor.
-- c. Yeniden giren NORMAL müşterinin eski bileti de borç olarak kapanır, yenisi
--    açılır (104'te insana giderdi). Yönetici "Çıkışı görülmedi" bildirimini
--    alır. Kapatılamayan bilet (kullanılan puan ücretten fazla) yine insana.
-- d. İçeride görülüp bilet açılan aracın girişi saniyeler sonra gelirse bilet
--    düzelir.
--
-- kamera_tek_kapi (118) değişmez; gövdesi olan 099 fonksiyonu yenilenir.

-- ------------------------------------------------- a. karışan harfler --
create or replace function public.plaka_harf_karisir(a text, b text)
returns boolean
language sql
immutable
set search_path = public
as $fn$
  select coalesce(
    length(a) = length(b)
    and (select count(*) from generate_series(1, length(a)) as g(i)
          where substr(a, g.i, 1) <> substr(b, g.i, 1)) = 1
    and exists (select 1
                  from generate_series(1, length(a)) as g(i),
                       unnest(array['OD0', 'HMN', 'VY', 'B8', 'I1', 'S5', 'Z2', 'G6']) as k(grup)
                 where substr(a, g.i, 1) <> substr(b, g.i, 1)
                   and strpos(k.grup, substr(a, g.i, 1)) > 0
                   and strpos(k.grup, substr(b, g.i, 1)) > 0),
    false);
$fn$;

-- ------------------------------------------- c. eski bilet borç olur --
create or replace function public.kamera_eski_bileti_kapat(p_bilet uuid, p_zaman timestamp with time zone)
returns timestamp with time zone
language plpgsql
security definer
set search_path = public
as $fn$
declare
  v_b       public.biletler;
  v_cikis   timestamptz;
  v_ucret   integer;
  v_vardiya uuid;
  -- 102
  v_kart    public.istisnalar;
  v_kartlar uuid[];
  v_kart_pl text;
  v_isaret  text;
  -- 137
  v_son     timestamptz;
  v_en_az   integer;
begin
  select * into v_b from public.biletler where id = p_bilet for update;
  if not found or v_b.durum <> 'ACIK' or p_zaman is null then
    return null;
  end if;

  -- 137 (sahip 27.12, 104'ün yerine): normal bilet de kendiliğinden, borç
  -- olarak kapanır. Son 2 dakikadaki "içeride" görülmesi eski ziyaretin
  -- değil, şimdi giren aracındır (köprü içerideki izi girişten önce sorar):
  -- saat sayılmaz, müşteriye bu ana kadarki süre yazılmasın.
  v_son := case when v_b.iceride_goruldu_at <= p_zaman - interval '2 minutes'
                then v_b.iceride_goruldu_at end;
  v_cikis := greatest(v_b.giris_at, coalesce(v_son, v_b.giris_at));

  -- 102: aradaki tek çıkış kartı.
  select array_agg(k.id) into v_kartlar
    from (select i.id,
                 coalesce(i.plaka, public.normalize_plaka(i.ham_yanit ->> 'tahmin')) as pl
            from public.istisnalar i
           where i.kaynak = 'KAMERA'
             and i.cozuldu_at is null
             and i.tur::text in ('OKUNAMADI', 'YON_BELIRSIZ', 'ACIK_BILET_YOK')
             and i.kaynak_zaman > greatest(v_b.giris_at, coalesce(v_son, v_b.giris_at))
             and i.kaynak_zaman < p_zaman
             and coalesce(i.ham_yanit ->> 'hareket', '') not in ('GIRDI', 'ICERIDE')) k
   where (k.pl = v_b.plaka or public.plaka_yakin(k.pl, v_b.plaka))
     and not exists (select 1 from public.biletler o
                      where o.durum = 'ACIK' and o.id <> v_b.id and o.plaka = k.pl);
  if cardinality(v_kartlar) = 1 then
    select * into v_kart from public.istisnalar where id = v_kartlar[1];
    v_cikis   := v_kart.kaynak_zaman;
    v_kart_pl := coalesce(v_kart.plaka, public.normalize_plaka(v_kart.ham_yanit ->> 'tahmin'));
    v_isaret  := 'Kamera: çıkışı kartın saatinde ('
                 || to_char(v_cikis at time zone 'Europe/Istanbul', 'DD.MM HH24:MI') || ')';
  else
    v_isaret := 'Kamera: çıkışı görülmedi';
  end if;

  -- 137 (sahip 27.12, "smallest tariff"): araç içeride hiç görülmediyse çıkış
  -- saati giriş saatidir ve ücret 0 çıkardı. En düşük tarife yazılır: ücretsiz
  -- sürenin bittiği ilk dakikanın ücreti. bilet_ucreti'nden geçer; Abonman,
  -- Misafir ve sabit fiyat kendi fiyatında kalır.
  v_ucret := public.bilet_ucreti(v_b, v_cikis);
  if v_kart.id is null and v_son is null then
    v_en_az := public.bilet_ucreti(v_b, v_cikis + make_interval(mins => 1 + coalesce(
      (select t.ucretsiz_dakika from public.tarifeler t where t.id = v_b.tarife_id), 0)));
    if v_en_az > v_ucret then
      v_ucret  := v_en_az;
      v_isaret := v_isaret || ', en düşük tarife';
    end if;
  end if;
  if v_b.indirim_kurus > v_ucret then
    return null;
  end if;

  select v.id into v_vardiya from public.vardiyalar v
   where v.kapanis_at is null
   limit 1;

  -- İşaret notun BAŞINA: 500 karakterlik bir not onu kesmesin.
  update public.biletler set
    cikis_at           = v_cikis,
    ucret_kurus        = v_ucret,
    tahsil_kurus       = 0,
    odeme_yontemi      = null,
    durum              = 'KAPALI',
    cikis_by           = null,
    cikis_kaynak       = 'KAMERA',
    cikis_bekliyor_at  = v_cikis,
    kapatan_vardiya_id = v_vardiya,
    cikis_foto         = coalesce(v_kart.foto_path, cikis_foto),    -- 102
    cikis_yakin        = coalesce(v_kart.yakin_path, cikis_yakin),  -- 102
    notlar             = left(concat_ws(' · ', v_isaret,
                                        nullif(btrim(coalesce(v_b.notlar, '')), '')), 500)
  where id = p_bilet and durum = 'ACIK';

  -- 102: kart çözülür.
  if v_kart.id is not null then
    update public.istisnalar
       set cozuldu_at = now(),
           cozum_notu = 'Kamera: araç yeniden girdi; ' || v_b.plaka
                        || ' bileti bu kartın saatinde kapandı'
     where id = v_kart.id and cozuldu_at is null;
  end if;

  perform public.audit('kamera_cikis_gorulmedi', 'biletler', p_bilet,
    jsonb_build_object('plaka', v_b.plaka, 'cikis_at', v_cikis, 'ucret', v_ucret,
                       'borc', v_ucret - v_b.indirim_kurus, 'yeni_giris', p_zaman,
                       'vardiya', v_vardiya,
                       'kart', v_kart.id, 'kart_plaka', v_kart_pl));     -- 102
  return v_cikis;
end
$fn$;

-- ------------------------------------------------- a, b, d. tek kapı --
create or replace function public.kamera_tek_kapi_099(p_plaka text, p_islem_id uuid, p_zaman timestamp with time zone, p_foto text DEFAULT NULL::text, p_ham jsonb DEFAULT NULL::jsonb, p_hareket text DEFAULT NULL::text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $fn$
declare
  v_plaka    text;
  v_giris_dk integer;
  v_cikis_dk integer;
  v_b        public.biletler;
  v_id       uuid;
  v_adaylar  uuid[];
  v_yeni     boolean;
  -- 041
  v_okunamadi uuid;
  v_sonuc     jsonb;
  -- 056
  v_hareket   text;
  -- 090
  v_limit_dk  integer;
  v_k         public.istisnalar;
  v_bilet     uuid;
  v_aday      public.biletler;
  -- 137
  v_iz        boolean;
begin
  if auth.uid() is not null then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_islem_id is null then
    raise exception 'İşlem kimliği zorunludur.';
  end if;
  if p_zaman is null then
    raise exception 'Kamera kaydı zaman damgası olmadan kabul edilmez.';
  end if;

  v_plaka := public.normalize_plaka(p_plaka);
  if v_plaka is null or v_plaka !~ '^[A-Z0-9]{2,15}$' then
    raise exception 'Geçersiz plaka: %', coalesce(p_plaka, '(boş)');
  end if;

  -- 056: tanınan üç değerden biri değilse ipucu YOK sayılır (048'in kararı).
  v_hareket := case when p_hareket in ('GIRDI', 'CIKTI', 'ICERIDE') then p_hareket end;

  -- Oku-karar ver-yaz, birden çok ifadede: iki olay aynı anda gelirse ikisi
  -- de "bilet yok" okuyup ikisi de giriş açmaya kalkmasın. bilet_ac kendi
  -- kilidini (bilet_ac_yer) BUNDAN SONRA alır ve kimse ikisini ters sırada
  -- almaz, dolayısıyla kilitlenme olmaz.
  perform pg_advisory_xact_lock(hashtext('kamera_tek_kapi'));

  -- 0. Tekrar oynatma. Köprü cevabı göremediyse aynı islem_id ile yeniden
  --    dener; ilk seferde açılan bilet "az önce giren araç" diye yok
  --    sayılmamalı, aynı cevap dönmeli.
  select b.id into v_id from public.biletler b where b.islem_id = p_islem_id;
  if v_id is not null then
    return jsonb_build_object('karar', 'GIRIS', 'bilet_id', v_id, 'sebep', 'TEKRAR');
  end if;
  -- 041: İlk deneme plakayı okuyamadıysa (039) kaydı bu olayın kimliğini
  --    taşır, ama o kayıt bir KARAR değildir — "okuyamadım" demektir. Bu
  --    deneme okuduysa karar verilir; kayıt aşağıda kapanır ya da plakayı
  --    alır. Yalnızca ÇÖZÜLMEMİŞ ve tek kapıya ait OKUNAMADI: bir insan onu
  --    çözdüyse karar onundur; başka türden kayıt bu olayın kendi kararıdır.
  select i.id into v_okunamadi from public.istisnalar i
   where i.islem_id = p_islem_id and i.tur = 'OKUNAMADI'
     and i.yon = 'ORTAK' and i.cozuldu_at is null;
  if v_okunamadi is null
     and exists (select 1 from public.istisnalar i where i.islem_id = p_islem_id) then
    return jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null, 'sebep', 'TEKRAR');
  end if;

  select o.tek_kapi_giris_yoksay_dk, o.tek_kapi_cikis_yoksay_dk, o.kamera_gecikme_limiti_dk
    into v_giris_dk, v_cikis_dk, v_limit_dk
    from public.otopark_ayarlari o where o.id = 1;
  v_giris_dk := coalesce(v_giris_dk, 3);
  v_cikis_dk := coalesce(v_cikis_dk, 5);
  v_limit_dk := coalesce(v_limit_dk, 720);

  <<karar>>
  begin
    -- 056 — İ. Köprü aracı otoparkın İÇİNDE gezerken gördü (giriş de çıkış da
    --    değil). Biletli araç asla kapatılmaz. 090: bileti olmayana bilet
    --    açılır (giriş kartından ya da görüldüğü andan, F4 / F6).
    if v_hareket = 'ICERIDE' then
      -- Açık bileti var: içerideki biletli araç — hiçbir şey.
      select * into v_b from public.biletler b
       where b.durum = 'ACIK' and b.plaka = v_plaka;
      if found then
        -- 090 F4: aynı izin plakasız giriş kartı (yalnızca köprünün verdiği
        --    kimlikle). Bilet karttan en çok 15 dk önce açıldıysa aynı
        --    ziyaret: kart çözülür. Daha eskiyse araç çıkışı görülmeden
        --    yeniden girmiştir: F2 kartın saati ve kimliğiyle (eski bilet
        --    içeride en son görüldüğü anda kapanır — o saat aşağıda
        --    güncellenmeden önce). Kapanamazsa kart insana açık kalır.
        v_k := public.kamera_giris_karti(v_plaka, p_zaman, p_islem_id, p_ham, 'KIMLIK');
        if v_k.id is not null and v_b.giris_at < v_k.kaynak_zaman - interval '15 minutes' then
          v_id := public.kamera_yeniden_giris(v_b.id, v_plaka, v_k.islem_id, v_k.kaynak_zaman,
                                              v_k.foto_path, p_ham);
          if v_id is not null then
            update public.biletler set iceride_goruldu_at = p_zaman
             where id = v_id and durum = 'ACIK';
            update public.istisnalar
               set plaka = coalesce(plaka, v_plaka),
                   cozuldu_at = now(),
                   cozum_notu = 'Kamera: plaka içeride okundu, bilet açıldı: ' || v_plaka
             where id = v_k.id and cozuldu_at is null;
            v_sonuc := jsonb_build_object('karar', 'GIRIS', 'bilet_id', v_id,
                                          'sebep', 'ESKI_BILET_KAPANDI');
            exit karar;
          end if;
        elsif v_k.id is not null then
          update public.istisnalar
             set plaka = coalesce(plaka, v_plaka),
                 cozuldu_at = now(),
                 cozum_notu = 'Kamera: aynı araç içeride okundu, bileti var: ' || v_plaka
           where id = v_k.id and cozuldu_at is null;
        end if;
        -- 077 H: bilet aracın içeride en son görüldüğü anı taşır (İçeride
        --    listesi gösterir). Saat geri gitmez; açık bilette guard yok.
        update public.biletler
           set iceride_goruldu_at = greatest(coalesce(iceride_goruldu_at, p_zaman), p_zaman)
         where durum = 'ACIK' and plaka = v_plaka;
        v_sonuc := jsonb_build_object('karar', 'YOKSAY', 'bilet_id', null, 'sebep', 'ICERIDE_ACIK');
        exit karar;
      end if;
      -- Bir karakter uzak plakalı açık bilet: aynı aracın yanlış okunması.
      if exists (select 1 from public.biletler b
                  where b.durum = 'ACIK' and public.plaka_yakin(b.plaka, v_plaka)) then
        v_sonuc := jsonb_build_object('karar', 'YOKSAY', 'bilet_id', null, 'sebep', 'ICERIDE_BENZER');
        exit karar;
      end if;
      -- 072: KAMERA bu plakanın biletini çıkış diye kapattı ve araç kapanıştan
      --    SONRA, çıkış süresi içinde içeride görüldü: araç çıkmamış olabilir.
      --    Bilet değişmez; o bileti taşıyan tek kart insana gider ("Araç
      --    çıkmadı" bilette). Personelin kapattığı bilet aşağıdaki gibi yok
      --    sayılır (ödeyip kapıya giden araç olağandır). Birebir plaka; bir
      --    karakter uzak okuma aşağıda YENI_CIKIS_BENZER kalır.
      select * into v_b from public.biletler b
       where b.plaka = v_plaka and b.durum = 'KAPALI' and b.cikis_kaynak::text = 'KAMERA'
         and p_zaman > b.cikis_at
         and p_zaman <= b.cikis_at + make_interval(mins => v_cikis_dk)
       order by b.cikis_at desc
       limit 1;
      if found then
        if exists (select 1 from public.istisnalar i
                    where i.tur::text = 'CIKMAMIS_OLABILIR' and i.cozuldu_at is null
                      and v_b.id = any(i.aday_bilet_ids)) then
          v_sonuc := jsonb_build_object('karar', 'YOKSAY', 'bilet_id', null,
                                        'sebep', 'CIKMAMIS_KAYITLI');
          exit karar;
        end if;
        perform public.istisna_yaz('CIKMAMIS_OLABILIR', 'ORTAK', v_plaka, 'KAMERA', p_islem_id,
                                   p_ham, p_foto, p_zaman, array[v_b.id]);
        v_sonuc := jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null,
                                      'sebep', 'CIKMAMIS_OLABILIR');
        exit karar;
      end if;
      -- Bileti az önce kapandı (adım 2'nin penceresi): ödeyip çıkmak üzere.
      if exists (
        select 1 from public.biletler b
         where b.plaka = v_plaka and b.durum in ('KAPALI', 'IPTAL')
           and p_zaman <= coalesce(b.cikis_at, b.iptal_at) + make_interval(mins => v_cikis_dk)
           and p_zaman >= least(b.kaynak_zaman, b.created_at) - make_interval(mins => v_giris_dk)
      ) then
        v_sonuc := jsonb_build_object('karar', 'YOKSAY', 'bilet_id', null, 'sebep', 'YENI_CIKIS');
        exit karar;
      end if;
      -- 089: Personel ödemeyi aldı, bileti kapattı; müşteri arabasına
      --      yürüyor, araç hâlâ içeride. Ödenmiş bilet bekliyor: kart yok.
      --      Çıkış kaydı yazılmaz (araç henüz çıkmadı).
      v_id := public.odenmis_cikis(v_plaka, p_zaman, p_islem_id, false);
      if v_id is not null then
        v_sonuc := jsonb_build_object('karar', 'YOKSAY', 'bilet_id', v_id, 'sebep', 'ODENMIS_ICERIDE');
        exit karar;
      end if;
      -- Az önce kapanan bir bilete BİR KARAKTER uzak: ödeyip çıkan aracın
      -- yanlış okunması (adım 4'ün sorgusu, aynı pencere).
      if exists (
        select 1
          from (select b.plaka from public.biletler b
                 where b.durum in ('KAPALI', 'IPTAL')
                   and p_zaman <= coalesce(b.cikis_at, b.iptal_at) + make_interval(mins => v_cikis_dk)
                   and p_zaman >= least(b.kaynak_zaman, b.created_at) - make_interval(mins => v_giris_dk)
                offset 0) y
         where public.plaka_yakin(y.plaka, v_plaka)
      ) then
        v_sonuc := jsonb_build_object('karar', 'YOKSAY', 'bilet_id', null,
                                      'sebep', 'YENI_CIKIS_BENZER');
        exit karar;
      end if;
      -- 090 F4 (sahibin kararı 28.11; 077 E2'nin yerine): plakası okunamayan
      --    giriş kartı bu araca bağlanırsa bilet KARTIN saatinden ve
      --    kimliğiyle açılır (kartın fotoğrafı giriş fotoğrafı olur), kart
      --    sistemce çözülür. 077'de kart yalnızca plakayı alıp açık kalırdı.
      v_k := public.kamera_giris_karti(v_plaka, p_zaman, p_islem_id, p_ham, 'ICERIDE');
      if v_k.id is not null then
        v_id := public.bilet_ac(v_plaka, v_k.islem_id, 'KAMERA', v_k.kaynak_zaman, v_k.foto_path,
                                null, p_ham, null, null, null, 'Kamera: giriş kartından açıldı');
        if v_id is not null then
          update public.istisnalar
             set plaka = coalesce(plaka, v_plaka),
                 cozuldu_at = now(),
                 cozum_notu = 'Kamera: plaka içeride okundu, bilet açıldı: ' || v_plaka
           where id = v_k.id and cozuldu_at is null;
          v_sonuc := jsonb_build_object('karar', 'GIRIS', 'bilet_id', v_id, 'sebep', 'GIRIS_KARTI');
          exit karar;
        end if;
        -- Kartın saati bayat çıktı: bilet_ac kaydını yazamadı (kartın
        -- islem_id'si zaten var). Aşağıda görüldüğü andan açılır.
      end if;
      -- 090 F6 (sahibin kararı 28.11; ICERIDE_BILETSIZ kartının yerine):
      --    içeride görülen, bileti ve giriş kartı olmayan araç — bilet
      --    açılır, işaretlenir, Yönetici bilgilenir. Saat: 1.4.6'dan kalan
      --    açık "İçeride, bileti yok" kartı varsa onun saati (kart çözülür),
      --    yoksa bu görülme.
      select * into v_k from public.istisnalar i
       where i.plaka = v_plaka and i.tur::text = 'ICERIDE_BILETSIZ' and i.cozuldu_at is null
         and i.kaynak_zaman between p_zaman - interval '10 hours' and p_zaman
         and i.kaynak_zaman > now() - interval '11 hours'
         and i.kaynak_zaman >= now() - make_interval(mins => v_limit_dk)   -- bilet_ac'ın sınırı
       order by i.kaynak_zaman
       limit 1;
      -- 099 F2 (KIA 34UU4765, 28.11 22:42-22:47): kameranın çıkış diye
      --    kapattığı araç pencere içinde içeride görülmüş, Çıkmamış olabilir
      --    kartı açılmıştı; pencere geçti, araç yine içeride. Bilet o KARTIN
      --    saatinden açılır, kart çözülür — açık kalsaydı "Araç çıkmadı" bir
      --    araca ikinci açık bilet verirdi. Eski bilet kapalı kalır.
      --    Yalnızca insanın çözmediği kart; sınırlar yukarıdakiyle aynı.
      if v_k.id is null then
        select * into v_k from public.istisnalar i
         where i.plaka = v_plaka and i.tur::text = 'CIKMAMIS_OLABILIR' and i.cozuldu_at is null
           and i.kaynak_zaman between p_zaman - interval '10 hours' and p_zaman
           and i.kaynak_zaman > now() - interval '11 hours'
           and i.kaynak_zaman >= now() - make_interval(mins => v_limit_dk)
         order by i.kaynak_zaman
         limit 1;
      end if;
      v_id := public.bilet_ac(v_plaka, p_islem_id, 'KAMERA', coalesce(v_k.kaynak_zaman, p_zaman),
                              coalesce(v_k.foto_path, p_foto), null, p_ham, null, null, null,
                              'Kamera: girişi görülmedi, içeride görüldü');
      if v_id is null then
        -- Saati bayat ya da ileri tarihli; bilet_ac kaydını yazdı.
        v_sonuc := jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null, 'sebep', 'ZAMAN');
        exit karar;
      end if;
      if v_k.id is not null then
        update public.istisnalar
           set cozuldu_at = now(),
               cozum_notu = 'Kamera: içeride yeniden görüldü, bilet açıldı'
         where id = v_k.id and cozuldu_at is null;
      end if;
      perform public.notify_yonetici('KAMERA_HAREKET', 'Girişi görülmedi',
        v_plaka || ' — kamera girişini görmedi, araç içeride görüldü; bilet '
          || to_char(coalesce(v_k.kaynak_zaman, p_zaman) at time zone 'Europe/Istanbul',
                     'DD.MM HH24:MI')
          || ' saatinden açıldı.',
        '/gise/bilet/' || v_id);
      v_sonuc := jsonb_build_object('karar', 'GIRIS', 'bilet_id', v_id, 'sebep', 'ICERIDE_GORULDU');
      exit karar;
    end if;

    -- 1. Bu plakanın AÇIK bileti var.
    select * into v_b from public.biletler b
     where b.durum = 'ACIK' and b.plaka = v_plaka;
    if found then
      -- 1a. Olay ziyaretin başından en çok giriş süresi sonra (ya da ÖNCE):
      --     araç hâlâ kameranın önünde / aynı ziyaretin geç gelen girişi. 048
      if p_zaman <= least(v_b.kaynak_zaman, v_b.created_at)
                    + make_interval(mins => v_giris_dk) then
        -- 077 K (sahada 24.11 09:32/09:34): köprü AYNI izi kapıdan girerken
        --    ve şimdi ÇIKARKEN izledi (`ayni_iz_dondu`, köprü 1.4.6): araç
        --    gerçekten döndü. Bilet her kamera çıkışı gibi kapanır (ödemesiz;
        --    ücret tarifeden — ücretsiz süre içindeyse 0). İşaretsiz olay
        --    eskisi gibi aynı ziyaretin tekrarı.
        -- 137: bilet açıldıktan 60 sn'den fazla sonra ÇIKTI diyen köprü de
        --    aynı (35T6663, 23.12: 74 sn içeride kaldı, çıkışı atılmıştı).
        v_iz := jsonb_typeof(p_ham) = 'object' and p_ham -> 'ayni_iz_dondu' = 'true'::jsonb;
        if v_hareket = 'CIKTI'
           and (v_iz is true or p_zaman > v_b.giris_at + interval '60 seconds') then
          v_id := public.kamera_cikis_bildir(v_plaka, p_islem_id, p_zaman, p_foto, p_ham);
          if v_id is null then
            v_sonuc := jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null, 'sebep', 'ZAMAN');
            exit karar;
          end if;
          v_sonuc := jsonb_build_object('karar', 'CIKIS', 'bilet_id', v_id, 'sebep',
                                        case when v_iz is true then 'AYNI_IZ_DONDU' else 'HIZLI_CIKIS' end);
          exit karar;
        end if;
        -- 137: araç önce içeride görüldü, bilet oradan açıldı; girişi
        --    saniyeler sonra geldi (35HG741, 59AGN200, 35AC577). Bilet girişin
        --    saatini alır, "girişi görülmedi" notu ve bildirimi kalkar.
        if v_hareket = 'GIRDI' and v_b.giris_kaynak::text = 'KAMERA'
           and starts_with(v_b.notlar, 'Kamera: girişi görülmedi, içeride görüldü') then
          update public.biletler
             set giris_at = least(giris_at, p_zaman),
                 notlar   = nullif(ltrim(substr(notlar,
                              length('Kamera: girişi görülmedi, içeride görüldü') + 1), ' ·'), '')
           where id = v_b.id and durum = 'ACIK';
          delete from public.notifications
           where baslik = 'Girişi görülmedi' and link = '/gise/bilet/' || v_b.id;
          perform public.audit('kamera_giris_duzeltildi', 'biletler', v_b.id,
            jsonb_build_object('plaka', v_plaka, 'eski_giris', v_b.giris_at, 'giris', p_zaman,
                               'islem_id', p_islem_id));
          v_sonuc := jsonb_build_object('karar', 'YOKSAY', 'bilet_id', v_b.id,
                                        'sebep', 'GIRIS_DUZELTILDI');
          exit karar;
        end if;
        v_sonuc := jsonb_build_object('karar', 'YOKSAY', 'bilet_id', v_b.id, 'sebep', 'YENI_GIRIS');
        exit karar;
      end if;
      -- 090 F4: çıkan (ya da yönü bilinmeyen) aracın, köprünün kimliğiyle
      --    bağlanan plakasız giriş kartı var. Bilet karttan en çok 15 dk önce
      --    açıldıysa aynı ziyaret: kart çözülür, bilet aşağıda (1b) kapanır.
      --    Daha eskiyse araç çıkışı görülmeden yeniden girmişti: eski bilet
      --    kapanır, yenisi kartın saatinden açılıp bu çıkışla kapanır.
      --    İleri tarihli olayda yapılmaz (açılan bilet kapanamazdı).
      if v_hareket is distinct from 'GIRDI' and p_zaman <= now() + interval '5 minutes' then
        v_k := public.kamera_giris_karti(v_plaka, p_zaman, p_islem_id, p_ham, 'KIMLIK');
        if v_k.id is not null and v_b.giris_at < v_k.kaynak_zaman - interval '15 minutes' then
          v_bilet := public.kamera_yeniden_giris(v_b.id, v_plaka, v_k.islem_id, v_k.kaynak_zaman,
                                                 v_k.foto_path, p_ham);
          if v_bilet is not null then
            v_id := public.kamera_cikis_bildir(v_plaka, p_islem_id, p_zaman, p_foto, p_ham);
            update public.istisnalar
               set plaka = coalesce(plaka, v_plaka),
                   cozuldu_at = now(),
                   cozum_notu = 'Kamera: plaka çıkışta okundu, bilet açılıp kapandı: ' || v_plaka
             where id = v_k.id and cozuldu_at is null;
            if v_id is null then
              v_sonuc := jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null, 'sebep', 'ZAMAN');
              exit karar;
            end if;
            v_sonuc := jsonb_build_object('karar', 'CIKIS', 'bilet_id', v_id, 'sebep', 'GIRIS_KARTI');
            exit karar;
          end if;
        elsif v_k.id is not null then
          update public.istisnalar
             set plaka = coalesce(plaka, v_plaka),
                 cozuldu_at = now(),
                 cozum_notu = 'Kamera: aynı araç çıktı, bileti var: ' || v_plaka
           where id = v_k.id and cozuldu_at is null;
        end if;
      end if;
      -- 056: köprü aracı GİRERKEN gördü ama eski açık bileti var.
      if v_hareket = 'GIRDI' then
        -- 090 F2 (sahibin kararı 28.11): araç çıkmış, çıkışı görülmemiş,
        --    şimdi yeniden giriyor. Eski bilet içeride en son görüldüğü
        --    saatte (yoksa kendi giriş saatinde) ödemesiz kapanır, Yönetici
        --    bilgilenir, yeni bilet açılır (kamera_yeniden_giris). Olayın
        --    saati geçersizse ya da eski bilet kapanamazsa 056 gibi insana.
        v_id := public.kamera_yeniden_giris(v_b.id, v_plaka, p_islem_id, p_zaman, p_foto, p_ham);
        if v_id is not null then
          v_sonuc := jsonb_build_object('karar', 'GIRIS', 'bilet_id', v_id,
                                        'sebep', 'ESKI_BILET_KAPANDI');
          exit karar;
        end if;
        perform public.istisna_yaz('GIRISTE_ACIK_BILET', 'ORTAK', v_plaka, 'KAMERA', p_islem_id,
                                   p_ham, p_foto, p_zaman, array[v_b.id]);
        v_sonuc := jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null, 'sebep', 'GIRIS_ACIK_BILET');
        exit karar;
      end if;
      -- 1b. İçerideydi, şimdi kapıda: yalnızca "kapıda" damgası.
      v_id := public.kamera_cikis_bildir(v_plaka, p_islem_id, p_zaman, p_foto, p_ham);
      if v_id is null then
        -- Saati bayat ya da ileri tarihli; kamera_cikis_bildir kaydını yazdı.
        v_sonuc := jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null, 'sebep', 'ZAMAN');
        exit karar;
      end if;
      v_sonuc := jsonb_build_object('karar', 'CIKIS', 'bilet_id', v_id, 'sebep', 'ACIK_BILET');
      exit karar;
    end if;

    -- 2a. 089 (sahip 28.11, çıkış fişi): Personel ödemeyi aldı ve bileti
    --     kapattı; araç dakikalar sonra kapıdan çıkıyor. Ödenmiş bilete
    --     bağlanır (yeni bilet açılmaz); uyarı süresini aşan gecikme Dikkat'e
    --     yazılır. Köprü aracı GİRERKEN gördüyse bu yeni bir ziyarettir.
    if v_hareket is distinct from 'GIRDI' then
      v_id := public.odenmis_cikis(v_plaka, p_zaman, p_islem_id, true);
      if v_id is not null then
        v_sonuc := jsonb_build_object('karar', 'YOKSAY', 'bilet_id', v_id, 'sebep', 'ODENMIS_CIKIS');
        exit karar;
      end if;
    end if;

    -- 2. Bu plakanın bileti az önce kapandı: ödeyip çıkan araç. Bu modun var
    --    olma sebebi bu satır — onsuz çıkan araca yeniden bilet açılırdı.
    --    coalesce sırası bilerek: kapanmış bir bilet sonradan iptal edilirse
    --    aracın çıktığı an cikis_at'tir, iptalin yapıldığı an değil.
    --    048: olay o ziyaretin içinde (başından giriş süresi önceden kapanışından
    --    çıkış süresi sonrasına kadar) ise aynı ziyarettir.
    --    137: çıkıştan 60 sn'den fazla sonra GİRERKEN görülen araç geri dönmüştür
    --    (35DEB144, 24.12: 76 sn): yeni ziyaret, aşağıda bilet açılır.
    if exists (
      select 1 from public.biletler b
       where b.plaka = v_plaka and b.durum in ('KAPALI', 'IPTAL')
         and p_zaman <= coalesce(b.cikis_at, b.iptal_at) + make_interval(mins => v_cikis_dk)
         and p_zaman >= least(b.kaynak_zaman, b.created_at) - make_interval(mins => v_giris_dk)
         and not (v_hareket is not distinct from 'GIRDI' and b.durum = 'KAPALI'
                  and p_zaman > b.cikis_at + interval '60 seconds')
    ) then
      v_sonuc := jsonb_build_object('karar', 'YOKSAY', 'bilet_id', null, 'sebep', 'YENI_CIKIS');
      exit karar;
    end if;

    -- 090 F4: ÇIKAN, bileti olmayan aracın köprünün kimliğiyle bağlanan
    --    plakasız giriş kartı (aynı iz). Bu bağ benzer aramasından (adım 3,
    --    4) güçlüdür: bulunursa o adımlar atlanır ve bilet aşağıda karttan
    --    açılır. Yalnızca tahmine dayanan bağ (b) ise adım 4'ten SONRA
    --    denenir — elle açılmış gerçek bilete benzer bir yanlış okuma
    --    hayalet bilet açmasın. İleri tarihli olayda hiçbiri.
    v_k := null;
    if v_hareket = 'CIKTI' and p_zaman <= now() + interval '5 minutes' then
      v_k := public.kamera_giris_karti(v_plaka, p_zaman, p_islem_id, p_ham, 'KIMLIK');
    end if;

    -- 3. Tam eşleşme yok ama içerideki bir araca BİR KARAKTER uzak.
    select array_agg(b.id order by b.created_at),
           bool_or(p_zaman <= least(b.kaynak_zaman, b.created_at)
                              + make_interval(mins => v_giris_dk))   -- 048
      into v_adaylar, v_yeni
      from public.biletler b
     where b.durum = 'ACIK' and public.plaka_yakin(b.plaka, v_plaka);

    -- 137: GİREN aracın plakası emin okundu; içerideki benzer plaka başka
    --    araçtır (ya da eski bir yanlış okuma). Bilet açılır, kart yazılmaz
    --    (34VA2115 her gelişinde kart oluyordu). Benzeri az önce girdiyse (3a)
    --    eskisi gibi aynı aracın ikinci okuması sayılır.
    if v_adaylar is not null and v_k.id is null
       and (v_hareket is distinct from 'GIRDI' or v_yeni) then
      -- 3a. Benzeri az önce girdi: aynı aracın ikinci, farklı okunmuş karesi.
      if v_yeni then
        v_sonuc := jsonb_build_object('karar', 'YOKSAY', 'bilet_id', null,
                                      'sebep', 'YENI_GIRIS_BENZER');
        exit karar;
      end if;
      -- 090 F3 (sahibin kararı 28.11): köprü aracı ÇIKARKEN gördü, içeride
      --    TEK benzer bilet var ve fark sık karışan bir harf çifti: o araç.
      --    Bilet her kamera çıkışı gibi kapanır; denetim kaydı okunanı taşır.
      if v_hareket = 'CIKTI' and cardinality(v_adaylar) = 1 then
        select * into v_aday from public.biletler b where b.id = v_adaylar[1];
        if public.plaka_harf_karisir(v_plaka, v_aday.plaka) then
          v_id := public.kamera_cikis_bildir(v_aday.plaka, p_islem_id, p_zaman, p_foto, p_ham);
          if v_id is null then
            v_sonuc := jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null, 'sebep', 'ZAMAN');
            exit karar;
          end if;
          perform public.audit('kamera_benzer_harf', 'biletler', v_id,
            jsonb_build_object('okunan', v_plaka, 'bilet_plaka', v_aday.plaka,
                               'islem_id', p_islem_id, 'zaman', p_zaman));
          v_sonuc := jsonb_build_object('karar', 'CIKIS', 'bilet_id', v_id, 'sebep', 'BENZER_HARF');
          exit karar;
        end if;
      end if;
      -- 3b. Çıkan aracın yanlış okunması da olabilir, benzer plakalı yeni bir
      --     araç da. İkisi de makul; hangisi olduğuna insan karar verir.
      perform public.istisna_yaz('YON_BELIRSIZ', 'ORTAK', v_plaka, 'KAMERA', p_islem_id,
                                 p_ham, p_foto, p_zaman, v_adaylar);
      v_sonuc := jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null, 'sebep', 'BENZER_ACIK');
      exit karar;
    end if;

    -- 4. Az önce kapanan bir bilete bir karakter uzak: ödeyip çıkan araç,
    --    çıkarken yanlış okunmuş. Bilet açmak hayalet bilet olurdu. İç sorgu
    --    `offset 0` ile ayrı tutuluyor ki önce zaman süzülsün, plaka_yakin
    --    yalnızca olayın çevresindeki birkaç dakikanın satırlarında çalışsın.
    --    048: pencere adım 2'deki gibi olayın saatine göre.
    --    090: köprünün kimliğiyle bağlanan kart varsa atlanır (yukarıda).
    if v_k.id is null and exists (
      select 1
        from (select b.plaka from public.biletler b
               where b.durum in ('KAPALI', 'IPTAL')
                 and p_zaman <= coalesce(b.cikis_at, b.iptal_at) + make_interval(mins => v_cikis_dk)
                 and p_zaman >= least(b.kaynak_zaman, b.created_at) - make_interval(mins => v_giris_dk)
                 -- 137: adım 2'deki gibi, girerken görülen araç.
                 and not (v_hareket is not distinct from 'GIRDI' and b.durum = 'KAPALI'
                          and p_zaman > b.cikis_at + interval '60 seconds')
              offset 0) y
       where public.plaka_yakin(y.plaka, v_plaka)
    ) then
      v_sonuc := jsonb_build_object('karar', 'YOKSAY', 'bilet_id', null,
                                    'sebep', 'YENI_CIKIS_BENZER');
      exit karar;
    end if;

    -- 090 F4: bilet kartın saatinden ve kimliğiyle açılır, hemen kamera
    --    çıkışı gibi kapanır (ödemesiz), kart çözülür. Kart: yukarıdaki
    --    kimlik bağı ya da şimdi tahmin bağı (son 10 saatte tahmini
    --    birebir bu plaka olan TEK plakasız kart).
    if v_hareket = 'CIKTI' and p_zaman <= now() + interval '5 minutes' then
      if v_k.id is null then
        v_k := public.kamera_giris_karti(v_plaka, p_zaman, p_islem_id, p_ham, 'CIKTI');
      end if;
      if v_k.id is not null then
        v_bilet := public.bilet_ac(v_plaka, v_k.islem_id, 'KAMERA', v_k.kaynak_zaman, v_k.foto_path,
                                   null, p_ham, null, null, null, 'Kamera: giriş kartından açıldı');
        if v_bilet is not null then
          v_id := public.kamera_cikis_bildir(v_plaka, p_islem_id, p_zaman, p_foto, p_ham);
          update public.istisnalar
             set plaka = coalesce(plaka, v_plaka),
                 cozuldu_at = now(),
                 cozum_notu = 'Kamera: plaka çıkışta okundu, bilet açılıp kapandı: ' || v_plaka
           where id = v_k.id and cozuldu_at is null;
          if v_id is null then
            v_sonuc := jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null, 'sebep', 'ZAMAN');
            exit karar;
          end if;
          v_sonuc := jsonb_build_object('karar', 'CIKIS', 'bilet_id', v_id, 'sebep', 'GIRIS_KARTI');
          exit karar;
        end if;
      end if;
    end if;

    -- 056: köprü aracı ÇIKARKEN gördü ve açık bileti yok — bugünkü kural ona
    --      HAYALET giriş açardı (sahada 11.11 11:35 / 13:46). Bilet açılmaz;
    --      mevcut ACIK_BILET_YOK türüyle insana.
    if v_hareket = 'CIKTI' then
      perform public.istisna_yaz('ACIK_BILET_YOK', 'ORTAK', v_plaka, 'KAMERA', p_islem_id,
                                 p_ham, p_foto, p_zaman);
      v_sonuc := jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null, 'sebep', 'CIKIS_BILETSIZ');
      exit karar;
    end if;

    -- 5. Hiçbiri değil: yeni gelen araç.
    v_id := public.bilet_ac(v_plaka, p_islem_id, 'KAMERA', p_zaman, p_foto, null, p_ham);
    if v_id is null then
      -- Saati bayat ya da ileri tarihli; bilet_ac kaydını yazdı.
      v_sonuc := jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null, 'sebep', 'ZAMAN');
      exit karar;
    end if;
    v_sonuc := jsonb_build_object('karar', 'GIRIS', 'bilet_id', v_id, 'sebep', 'YENI_ARAC');
  end karar;

  -- 041: Önceki "okunamadı" kaydı. Karar insan gerektirmiyorsa (giriş, çıkış,
  --    yok sayma) araç işlendi: kayıt sistemce kapanır — cozuldu_by BOŞ
  --    kalır (bunu bir insan yapmadı; ekran yalnızca cozuldu_at'e ve nota
  --    bakar), notta okunan plaka ve karar durur. Karar yine insanınsa
  --    (benzer plaka, bayat saat) kayıt AÇIK kalır ve okunan plakayı alır:
  --    personel "plaka okunamadı" yerine plakayı görür. İkinci kayıt yok
  --    (yukarıdaki istisna_yaz tekil indekse çarptı), ikinci bildirim yok.
  --    `cozuldu_at is null` koşulu iki koldan da: kilit altında olsak da
  --    bir insanın kararını asla ezmesin.
  if v_okunamadi is not null then
    if v_sonuc ->> 'karar' = 'ISTISNA' then
      update public.istisnalar
         set plaka = coalesce(plaka, v_plaka),
             ham_yanit = coalesce(ham_yanit, '{}'::jsonb)
               || jsonb_build_object('sonradan_okunan', v_plaka,
                                     'sonradan_sebep', v_sonuc ->> 'sebep')
       where id = v_okunamadi and cozuldu_at is null;
    else
      update public.istisnalar
         set cozuldu_at = now(),
             cozum_notu = 'Kamera yeniden denedi ve okudu: ' || v_plaka || ' → '
               || (v_sonuc ->> 'karar') || ' (' || (v_sonuc ->> 'sebep') || ')'
       where id = v_okunamadi and cozuldu_at is null;
    end if;
  end if;

  -- 069: Bilet açıldı ya da kapandı: aynı aracın az önceki tahmin kartı da
  --    işlendi. Kapanış koşulları yukarıdaki başlıkta; `cozuldu_at is null`
  --    kilit altında olsak da bir insanın kararını asla ezmesin diye.
  if v_sonuc ->> 'karar' in ('GIRIS', 'CIKIS') then
    update public.istisnalar i
       set cozuldu_at = now(),
           cozum_notu = 'Kamera yeniden denedi ve okudu: ' || v_plaka || ' → '
             || (v_sonuc ->> 'karar') || ' (' || (v_sonuc ->> 'sebep') || ')'
     where i.tur::text = 'OKUNAMADI'
       and i.yon = 'ORTAK'
       and i.kaynak = 'KAMERA'
       and i.cozuldu_at is null
       and i.plaka is null
       and public.normalize_plaka(i.ham_yanit ->> 'tahmin') = v_plaka
       and i.kaynak_zaman between p_zaman - make_interval(mins => v_giris_dk)
                              and p_zaman + make_interval(mins => v_giris_dk);
  end if;

  -- 069 (1c): yönü bilinmeden gönderilen emin plaka bilet açtı / kapattı.
  if v_sonuc ->> 'karar' in ('GIRIS', 'CIKIS')
     and jsonb_typeof(p_ham) = 'object' and p_ham -> 'yon_bilinmiyor' = 'true'::jsonb then
    perform public.audit('kamera_yon_bilinmiyor', 'biletler', (v_sonuc ->> 'bilet_id')::uuid,
                         jsonb_build_object('karar', v_sonuc ->> 'karar',
                                            'sebep', v_sonuc ->> 'sebep'));
  end if;

  return v_sonuc;
end
$fn$;

-- ------------------------------------------------------------ yetkiler --
revoke all on function public.plaka_harf_karisir(text, text) from public, anon, authenticated, service_role;
revoke all on function public.kamera_eski_bileti_kapat(uuid, timestamptz) from public, anon, authenticated, service_role;
revoke all on function public.kamera_tek_kapi_099(text, uuid, timestamptz, text, jsonb, text)
  from public, anon, authenticated, service_role;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  f text;
begin
  foreach f in array array[
    'public.plaka_harf_karisir(text, text)',
    'public.kamera_eski_bileti_kapat(uuid, timestamptz)',
    'public.kamera_tek_kapi_099(text, uuid, timestamptz, text, jsonb, text)'] loop
    if has_function_privilege('anon', f, 'execute')
       or has_function_privilege('authenticated', f, 'execute')
       or has_function_privilege('service_role', f, 'execute') then
      raise exception '137: % kimseye açık olmamalı', f;
    end if;
  end loop;
  if not has_function_privilege('service_role',
       'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)', 'execute') then
    raise exception '137: kamera kapısı service_role için kapalı';
  end if;
  if not public.plaka_harf_karisir('35V3135', '35Y3135')
     or not public.plaka_harf_karisir('35CNJ844', '35CHJ844')
     or public.plaka_harf_karisir('35KT0484', '35KT0184') then
    raise exception '137: karışan harfler yanlış';
  end if;
end
$do$;

commit;
