-- =====================================================================
-- 099  Kamera: 1.4.7 saha kontrolü ve 29.11 akşamı düzeltmeleri
-- =====================================================================
begin;

-- Rapor: kamera-147 v4 (28.11 14:34 → 29.11 23:24). Sahibin kararları
-- (30.11, plan onayı):
--   F2  Çıkmamış olabilir kartı bekleyen araç pencereden sonra içeride
--       görülünce 090 F6 yeni bilet açıyor, kart açık kalıyordu (KIA
--       34UU4765). Bilet KARTIN saatinden açılır, kart çözülür.
--   3a  Köprü 1.4.8'in "tek karede emin" okuması (Clio 34EVR165, 0.98)
--       ÇIKTI kartında birebir tek açık bilete çıkış olur; başka tahmin
--       eskisi gibi kart (kamera_tahmin_cikis, webhook değişmez: işaret
--       gövdeyle p_ham'a gelir).
--   F4  Aynı izin plakasız girişi ve 5 dk içindeki plakasız ÇIKTI'sı iki
--       kartı da çözer (18:42/18:44 bırakıp alma, 2 dk 43 sn).
--   N3  Kamera girişi kapalıyken uygulama uyarır: kapanış anı damgalanır
--       (otopark_ayarlari.kamera_kapali_at, istemci yazamaz); Gişe şeridi
--       personele de "giriş kapalı, kamera canlı"yı gösterir
--       (kamera_girisi_kapali); 30 dk'dan uzun kapalıyken gelen kalp
--       Yönetici'ye saatte en çok bir bildirim yazar.
-- kamera_tek_kapi ve kamera_okunamadi 090'daki, kamera_tahmin_cikis 077'deki
-- (090 onu boşaltmıştı), kamera_kalp_bilgi 073'teki son haliyle yeniden
-- yazılır; değişen yerler "099" yorumlu. Smoke PASS 168-171.

do $$
begin
  if to_regprocedure('public.kamera_giris_karti(text, timestamptz, uuid, jsonb, text)') is null
     or to_regclass('public.misafirler') is null then
    raise exception '099: önce 090 ve 097 çalıştırılmalı.';
  end if;
end $$;

-- ------------------------------------------------- kamera_kapali_at --
-- N3: girişin kapatıldığı an. Açılınca boşalır, kapatılınca now(). Tetik
-- istemcinin (JWT'li çağıran) yazdığını yok sayar: Yönetici ayarları
-- kaydederken saati geri alıp bildirimi susturamasın. Sunucu tarafı
-- (SQL editörü, smoke testi) yazabilir.
alter table public.otopark_ayarlari add column if not exists kamera_kapali_at timestamptz;

-- Şu an kapalıysa ne zamandan beri bilinmez: bu migration'ın anı.
update public.otopark_ayarlari
   set kamera_kapali_at = now()
 where id = 1 and not kamera_aktif and kamera_kapali_at is null;

create or replace function public.kamera_kapali_damga()
returns trigger
language plpgsql set search_path = public as $fn$
begin
  if new.kamera_aktif then
    new.kamera_kapali_at := null;
  elsif old.kamera_aktif then
    new.kamera_kapali_at := now();
  elsif auth.uid() is not null then
    new.kamera_kapali_at := old.kamera_kapali_at;
  end if;
  return new;
end
$fn$;

drop trigger if exists otopark_ayarlari_kamera_kapali_tg on public.otopark_ayarlari;
create trigger otopark_ayarlari_kamera_kapali_tg
  before update on public.otopark_ayarlari
  for each row execute function public.kamera_kapali_damga();

-- -------------------------------------------- kamera_girisi_kapali --
-- N3: Gişe şeridi (ana uygulama ve terminal, Personel dahil). Yalnızca
-- tek bir evet/hayır: giriş kapalı VE bir kamera kalp eşiği içinde haber
-- verdi (kapalıyken de damgalanır, 073). Kamerası olmayan otoparkta
-- kamera_aktif varsayılan olarak kapalıdır: kalp yoksa şerit yok. Yönetici
-- şeridi (kamera_durum_ozet) değişmez.
create or replace function public.kamera_girisi_kapali()
returns boolean
language plpgsql stable security definer set search_path = public as $fn$
declare
  v_o    public.otopark_ayarlari;
  v_esik interval;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.' using errcode = '42501';
  end if;
  select * into v_o from public.otopark_ayarlari where id = 1;
  if not found or coalesce(v_o.kamera_aktif, false) then
    return false;
  end if;
  v_esik := make_interval(mins => coalesce(v_o.kamera_kalp_esik_dk, 15));
  return (v_o.kamera_kalp_atisi is not null and v_o.kamera_kalp_atisi >= now() - v_esik)
      or exists (select 1 from public.kamera_cihazlari c
                  where c.aktif and c.son_gorulme >= now() - v_esik)
      or exists (select 1 from public.kamera_saglik s where s.zaman >= now() - v_esik);
end
$fn$;

-- ---------------------------------------------------- kamera_tek_kapi --
create or replace function public.kamera_tek_kapi(
  p_plaka    text,
  p_islem_id uuid,
  p_zaman    timestamptz,
  p_foto     text default null,
  p_ham      jsonb default null,
  p_hareket  text default null      -- 056: köprünün gördüğü yön (ipucu)
) returns jsonb
language plpgsql security definer set search_path = public as $fn$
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
        if v_hareket = 'CIKTI' and jsonb_typeof(p_ham) = 'object'
           and p_ham -> 'ayni_iz_dondu' = 'true'::jsonb then
          v_id := public.kamera_cikis_bildir(v_plaka, p_islem_id, p_zaman, p_foto, p_ham);
          if v_id is null then
            v_sonuc := jsonb_build_object('karar', 'ISTISNA', 'bilet_id', null, 'sebep', 'ZAMAN');
            exit karar;
          end if;
          v_sonuc := jsonb_build_object('karar', 'CIKIS', 'bilet_id', v_id, 'sebep', 'AYNI_IZ_DONDU');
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
    if exists (
      select 1 from public.biletler b
       where b.plaka = v_plaka and b.durum in ('KAPALI', 'IPTAL')
         and p_zaman <= coalesce(b.cikis_at, b.iptal_at) + make_interval(mins => v_cikis_dk)
         and p_zaman >= least(b.kaynak_zaman, b.created_at) - make_interval(mins => v_giris_dk)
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

    if v_adaylar is not null and v_k.id is null then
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

-- --------------------------------------------------- kamera_okunamadi --
create or replace function public.kamera_okunamadi(
  p_yon      text,
  p_islem_id uuid,
  p_zaman    timestamptz,
  p_tahmin   text    default null,
  p_guven    numeric default null,
  p_ham      jsonb   default null
) returns uuid
language plpgsql security definer set search_path = public as $fn$
declare
  v_yon text := upper(btrim(coalesce(p_yon, '')));
  v_ham jsonb;
  -- 090
  v_kimlik uuid;
  -- 099
  v_giris_zaman timestamptz;
  v_id          uuid;
begin
  -- is_staff() guard'ı YOK ve olamaz (webhook'ta auth.uid() null). Tersi var:
  -- JWT taşıyan çağıran reddedilir. Asıl sınır grant'tır (037 deseni).
  if auth.uid() is not null then
    raise exception 'Yetkiniz yok.';
  end if;
  if v_yon not in ('GIRIS', 'ORTAK') then
    raise exception 'Okunamayan plaka kaydı yalnızca giriş ve tek kapı şeridinde yazılır.';
  end if;
  if p_islem_id is null then
    raise exception 'İşlem kimliği zorunludur.';
  end if;
  if p_zaman is null then
    raise exception 'Kamera kaydı zaman damgası olmadan kabul edilmez.';
  end if;

  -- 041
  if v_yon = 'ORTAK' then
    perform pg_advisory_xact_lock(hashtext('kamera_tek_kapi'));
  end if;
  if exists (select 1 from public.biletler b where b.islem_id = p_islem_id) then
    return null;
  end if;

  -- 090 F4: kısa ziyaret — aynı iz (köprü 1.4.7'nin giris_islem_id'si)
  --    plakasız girdi, şimdi yine plakasız: giriş kartı sistemce çözülür,
  --    personelin önünde tek kart (bu) kalır. Bozuk kimlik yok sayılır.
  v_kimlik := case
    when v_yon = 'ORTAK' and jsonb_typeof(p_ham) = 'object'
         and (p_ham ->> 'giris_islem_id')
             ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    then (p_ham ->> 'giris_islem_id')::uuid
  end;
  if v_kimlik is not null and v_kimlik <> p_islem_id then
    update public.istisnalar i
       set cozuldu_at = now(),
           cozum_notu = 'Kamera: aynı araç çıktı, plaka okunamadı'
     where i.islem_id = v_kimlik
       and i.tur::text = 'OKUNAMADI' and i.yon = 'ORTAK' and i.kaynak::text = 'KAMERA'
       and i.cozuldu_at is null and i.plaka is null
       and i.kaynak_zaman between p_zaman - interval '10 hours' and p_zaman
    returning i.kaynak_zaman into v_giris_zaman;
  end if;

  v_ham := case when jsonb_typeof(p_ham) = 'object'
                then p_ham - 'foto_base64' else '{}'::jsonb end
        || jsonb_build_object('tahmin', left(nullif(btrim(p_tahmin), ''), 32),
                              'guven', p_guven);

  v_id := public.istisna_yaz('OKUNAMADI', v_yon, null, 'KAMERA', p_islem_id,
                             v_ham, null, p_zaman);

  -- 099 F4 (29.11 18:42/18:44 bırakıp alma 2 dk 43 sn; 28.11 10:06 burnunu
  --    sokan araç, 14:51 polis): aynı iz plakasız girdi ve 5 dk içinde
  --    plakasız ÇIKTI — araç gelip gitti, içeride araç yok. Çıkış kartı da
  --    sistemce çözülür (giriş kartı yukarıda çözüldü). Kart yine yazılır:
  --    kayıt ve fotoğraf kalır. OKUNAMADI bildirimi ertelenir (045),
  --    çözülmüş karta bildirim gitmez. Daha uzun ziyaret ve ÇIKTI olmayan
  --    olay eskisi gibi personelin önünde tek kart.
  if v_id is not null and v_giris_zaman is not null
     and v_giris_zaman >= p_zaman - interval '5 minutes'
     and jsonb_typeof(p_ham) = 'object' and p_ham ->> 'hareket' = 'CIKTI' then
    update public.istisnalar
       set cozuldu_at = now(),
           cozum_notu = 'Kamera: kısa ziyaret — aynı araç 5 dakika içinde girip çıktı'
     where id = v_id and islem_id = p_islem_id and cozuldu_at is null;
  end if;
  return v_id;
end
$fn$;

-- ------------------------------------------------ kamera_tahmin_cikis --
create or replace function public.kamera_tahmin_cikis(
  p_tahmin   text,
  p_guven    numeric,
  p_islem_id uuid,
  p_zaman    timestamptz,
  p_ham      jsonb default null
) returns uuid
language plpgsql security definer set search_path = public as $fn$
declare
  v_plaka    text;
  v_giris_dk integer;
  v_limit_dk integer;
  v_b        public.biletler;
  v_id       uuid;
begin
  if auth.uid() is not null then
    raise exception 'Yetkiniz yok.';
  end if;
  if p_islem_id is null or p_zaman is null then
    return null;
  end if;

  -- 099 3a (sahibin kararı 30.11; Clio 34EVR165 28.11 19:49): 090 F1'den
  --    beri tahmin hiçbir bileti kapatmıyordu. Yalnızca köprü 1.4.8'in
  --    TEK KAREDE EMİN işaretlediği okuma (iki kırpık aynı metni ≥ 0.95
  --    okudu, 0.99'luk tek kare eşiğini geçemedi) yeniden denenir; kurallar
  --    077 D'ninki: kapıdan ÇIKTI diye izlenen kart, ≥ 0.90, birebir açık
  --    bilet, bir karakter uzak başka açık bilet yok, giriş penceresi
  --    geçmiş. İşaret JSON true olmalı ("true" metni değil). Başka her
  --    tahmin eskisi gibi karttır.
  if coalesce(p_guven, 0) < 0.90
     or jsonb_typeof(p_ham) is distinct from 'object'
     or p_ham ->> 'hareket' is distinct from 'CIKTI'
     or p_ham -> 'tek_kare_emin' is distinct from 'true'::jsonb then
    return null;
  end if;
  v_plaka := public.normalize_plaka(p_tahmin);
  if v_plaka is null or v_plaka !~ '^[A-Z0-9]{2,15}$' then
    return null;
  end if;

  -- kamera_tek_kapi ve kamera_okunamadi ile aynı kilit: kart yolu ve
  -- plakalı olaylarla yarışmasın.
  perform pg_advisory_xact_lock(hashtext('kamera_tek_kapi'));

  -- Tekrar: aynı olay bileti zaten kapattıysa aynı bilet; kart yazıldıysa
  -- kart yolu (istisna_yaz islem_id'de tekildir).
  select a.row_id into v_id from public.audit_log a
   where a.action = 'kamera_tahmin_cikis' and a.created_at > now() - interval '1 day'
     and a.detay ->> 'islem_id' = p_islem_id::text
   limit 1;
  if v_id is not null then
    return v_id;
  end if;
  if exists (select 1 from public.istisnalar i where i.islem_id = p_islem_id) then
    return null;
  end if;

  select o.tek_kapi_giris_yoksay_dk, o.kamera_gecikme_limiti_dk
    into v_giris_dk, v_limit_dk
    from public.otopark_ayarlari o where o.id = 1;
  v_giris_dk := coalesce(v_giris_dk, 3);
  v_limit_dk := coalesce(v_limit_dk, 720);
  -- Bayat / ileri saat: kamera_cikis_bildir kendi kaydını yazardı; kart
  -- yolu karar versin.
  if p_zaman > now() + interval '5 minutes'
     or p_zaman < now() - make_interval(mins => v_limit_dk) then
    return null;
  end if;

  select * into v_b from public.biletler b
   where b.durum = 'ACIK' and b.plaka = v_plaka;
  if not found then
    return null;
  end if;
  -- Benzeri varsa (bir karakter uzak başka açık bilet) tahmin edilmez.
  if exists (select 1 from public.biletler b
              where b.durum = 'ACIK' and b.id <> v_b.id
                and public.plaka_yakin(b.plaka, v_plaka)) then
    return null;
  end if;
  -- Giriş penceresi: aynı ziyaretin girişi olabilir (kamera_tek_kapi 1a).
  if p_zaman <= least(v_b.kaynak_zaman, v_b.created_at) + make_interval(mins => v_giris_dk) then
    return null;
  end if;

  v_id := public.kamera_cikis_bildir(v_plaka, p_islem_id, p_zaman, null, p_ham);
  if v_id is null then
    return null;
  end if;
  perform public.audit('kamera_tahmin_cikis', 'biletler', v_id,
    jsonb_build_object('islem_id', p_islem_id, 'guven', p_guven, 'zaman', p_zaman));
  return v_id;
end
$fn$;

-- -------------------------------------------------- kamera_kalp_bilgi --
create or replace function public.kamera_kalp_bilgi(p_cihaz_id uuid, p_bilgi jsonb)
returns void
language plpgsql security definer set search_path = public as $fn$
declare
  v_sayilar  constant text[] := array['fps', 'model_ms', 'kuyruk', 'kuyruk_en_eski_sn',
                                      'reddedilen', 'kare_gecikme_ms', 'saat_farki_sn',
                                      'emilirdi', 'emildi'];
  v_metinler constant text[] := array['surum', 'takip', 'kume'];
  v_temiz    jsonb := '{}'::jsonb;
  v_k        text;
  v_v        jsonb;
  v_kaynak   text;
  v_link     text;
  -- 099
  v_kapali   timestamptz;
begin
  -- Webhook'un service anahtarıyla, JWT'siz çağrılır (037 deseni). Asıl sınır
  -- grant'tır; JWT taşıyan çağıran ayrıca reddedilir.
  if auth.uid() is not null then
    raise exception 'Yetkiniz yok.' using errcode = '42501';
  end if;
  if p_cihaz_id is not null
     and not exists (select 1 from public.kamera_cihazlari c where c.id = p_cihaz_id) then
    return;
  end if;
  v_kaynak := coalesce(p_cihaz_id::text, 'genel');

  -- Yalnızca tanınan anahtarlar, doğru türde ve sınırlı: köprünün gövdesi
  -- güvenilmez veri sayılır (sızan anahtarla şişirilemesin).
  if jsonb_typeof(p_bilgi) = 'object' then
    for v_k, v_v in select e.key, e.value from jsonb_each(p_bilgi) e loop
      if v_k = any(v_sayilar) and jsonb_typeof(v_v) = 'number'
         and abs((v_v #>> '{}')::numeric) < 1e9 then
        v_temiz := v_temiz || jsonb_build_object(v_k, v_v);
      elsif v_k = any(v_metinler) and jsonb_typeof(v_v) = 'string'
            and length(v_v #>> '{}') <= 40 then
        v_temiz := v_temiz || jsonb_build_object(v_k, v_v);
      end if;
    end loop;
  end if;
  if v_temiz ? 'takip' and v_temiz ->> 'takip' not in ('acik', 'kapali', 'kapandi') then
    v_temiz := v_temiz - 'takip';
  end if;

  insert into public.kamera_saglik (kaynak, cihaz_id, bilgi, zaman)
  values (v_kaynak, p_cihaz_id, v_temiz, now())
  on conflict (kaynak) do update
    set bilgi = excluded.bilgi, zaman = excluded.zaman, cihaz_id = excluded.cihaz_id;

  -- 073: kamera girişi bilerek kapatıldı — kalp saklandı, kuyruk / ret /
  --    izleme uyarısı yok.
  -- 099 N3 (29.11 16:49-20:44): giriş dört saat kapalı kaldı, köprü
  --    çalıştı, gördüğü 22 araç atıldı, kimse bilmedi. Kamera canlı (bu
  --    kalp) ve giriş 30 dakikadan uzun kapalıysa Yönetici'ye saatte en çok
  --    bir bildirim (link üzerinden, 037 deseni).
  if not coalesce((select o.kamera_aktif from public.otopark_ayarlari o where o.id = 1), false) then
    select o.kamera_kapali_at into v_kapali from public.otopark_ayarlari o where o.id = 1;
    v_link := '/yonetim/ayarlar?kamera=kapali';
    if v_kapali is not null and v_kapali < now() - interval '30 minutes'
       and not exists (select 1 from public.notifications n
                        where n.tur = 'KAMERA' and n.link = v_link
                          and n.created_at > now() - interval '60 minutes') then
      perform public.notify_yonetici('KAMERA', 'Kamera girişi kapalı',
        'Kamera girişi ' || to_char(v_kapali at time zone 'Europe/Istanbul', 'DD.MM HH24:MI')
        || ' saatinden beri kapalı. Kamera çalışıyor ama gördüğü araçlar kaydedilmiyor. '
        || 'Otopark ayarlarından açın ya da araçları elle kaydedin.',
        v_link);
    end if;
    return;
  end if;

  -- Kuyruk takıldı: araçlar diske yazılıyor ama sunucuya gitmiyor (ağ, ret).
  -- Saatte en çok bir uyarı (link üzerinden, 037 deseni).
  v_link := '/yonetim/kameralar?saglik=kuyruk';
  if coalesce((v_temiz ->> 'kuyruk_en_eski_sn')::numeric, 0) >= 300
     and not exists (select 1 from public.notifications n
                      where n.tur = 'KAMERA' and n.link = v_link
                        and n.created_at > now() - interval '60 minutes') then
    perform public.notify_yonetici('KAMERA', 'Kamera araçları gönderemiyor',
      coalesce(v_temiz ->> 'kuyruk', '?') || ' araç köprüde bekliyor; en eskisi '
      || round((v_temiz ->> 'kuyruk_en_eski_sn')::numeric / 60) || ' dakikadır.',
      v_link);
  end if;
  -- Köprü son bir saatte sunucunun reddettiği araç(lar)ı attı: her biri
  -- kayıp bir araç. Ayarda bir yanlış (şerit) ya da köprüde bir hata demek.
  v_link := '/yonetim/kameralar?saglik=ret';
  if coalesce((v_temiz ->> 'reddedilen')::numeric, 0) > 0
     and not exists (select 1 from public.notifications n
                      where n.tur = 'KAMERA' and n.link = v_link
                        and n.created_at > now() - interval '60 minutes') then
    perform public.notify_yonetici('KAMERA', 'Sunucu kamera araçlarını reddediyor',
      'Son bir saatte ' || (v_temiz ->> 'reddedilen') || ' araç kaydedilemedi. '
      || 'Kameranın şeridini ve köprü günlüğünü kontrol edin.',
      v_link);
  end if;
  -- İzleme çalışırken kapandı: araçlar eski (1.3.4) kuralla, daha çok kartla.
  v_link := '/yonetim/kameralar?saglik=izleme';
  if v_temiz ->> 'takip' = 'kapandi'
     and not exists (select 1 from public.notifications n
                      where n.tur = 'KAMERA' and n.link = v_link
                        and n.created_at > now() - interval '60 minutes') then
    perform public.notify_yonetici('KAMERA', 'Kamera araç izlemesi kapandı',
      'Köprü araçları eski kuralla işliyor; daha çok kart çıkabilir. Köprü '
      || 'kendisi yeniden deniyor.',
      v_link);
  end if;
end
$fn$;

-- ---------------------------------------------------------------- yetki --
revoke all on function public.kamera_kapali_damga() from public;
revoke all on function public.kamera_kapali_damga() from anon, authenticated, service_role;

revoke all on function public.kamera_girisi_kapali() from public;
revoke all on function public.kamera_girisi_kapali() from anon, authenticated, service_role;
grant execute on function public.kamera_girisi_kapali() to authenticated;

revoke all on function public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text) from public;
revoke all on function public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)
  from anon, authenticated, service_role;
grant execute on function public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)
  to service_role;
revoke all on function public.kamera_okunamadi(text, uuid, timestamptz, text, numeric, jsonb) from public;
revoke all on function public.kamera_okunamadi(text, uuid, timestamptz, text, numeric, jsonb)
  from anon, authenticated, service_role;
grant execute on function public.kamera_okunamadi(text, uuid, timestamptz, text, numeric, jsonb)
  to service_role;
revoke all on function public.kamera_tahmin_cikis(text, numeric, uuid, timestamptz, jsonb) from public;
revoke all on function public.kamera_tahmin_cikis(text, numeric, uuid, timestamptz, jsonb)
  from anon, authenticated, service_role;
grant execute on function public.kamera_tahmin_cikis(text, numeric, uuid, timestamptz, jsonb)
  to service_role;
revoke all on function public.kamera_kalp_bilgi(uuid, jsonb) from public;
revoke all on function public.kamera_kalp_bilgi(uuid, jsonb) from anon, authenticated, service_role;
grant execute on function public.kamera_kalp_bilgi(uuid, jsonb) to service_role;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  f text;
  r text;
begin
  foreach r in array array['anon', 'authenticated', 'service_role'] loop
    if has_function_privilege(r, 'public.kamera_kapali_damga()', 'execute') then
      raise exception 'DOĞRULAMA: kamera_kapali_damga % rolüne açık.', r;
    end if;
  end loop;

  if not has_function_privilege('authenticated', 'public.kamera_girisi_kapali()', 'execute') then
    raise exception 'DOĞRULAMA: kamera_girisi_kapali authenticated rolüne kapalı.';
  end if;
  foreach r in array array['anon', 'service_role'] loop
    if has_function_privilege(r, 'public.kamera_girisi_kapali()', 'execute') then
      raise exception 'DOĞRULAMA: kamera_girisi_kapali % rolüne açık.', r;
    end if;
  end loop;

  foreach f in array array[
    'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)',
    'public.kamera_okunamadi(text, uuid, timestamptz, text, numeric, jsonb)',
    'public.kamera_tahmin_cikis(text, numeric, uuid, timestamptz, jsonb)',
    'public.kamera_kalp_bilgi(uuid, jsonb)'
  ] loop
    if not has_function_privilege('service_role', f, 'execute') then
      raise exception 'DOĞRULAMA: % service_role rolüne kapalı — webhook çağıramaz.', f;
    end if;
    foreach r in array array['anon', 'authenticated'] loop
      if has_function_privilege(r, f, 'execute') then
        raise exception 'DOĞRULAMA: % % rolüne açık.', f, r;
      end if;
    end loop;
    if not exists (select 1 from pg_proc where oid = f::regprocedure
                    and prosecdef and proconfig @> array['search_path=public']) then
      raise exception 'DOĞRULAMA: % SECURITY DEFINER + search_path=public değil.', f;
    end if;
  end loop;

  foreach f in array array['kamera_tek_kapi', 'kamera_okunamadi', 'kamera_tahmin_cikis',
                           'kamera_kalp_bilgi', 'kamera_girisi_kapali'] loop
    if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname = 'public' and p.proname = f) <> 1 then
      raise exception 'DOĞRULAMA: % tek imzayla durmuyor.', f;
    end if;
  end loop;

  if not exists (select 1 from pg_trigger
                  where tgname = 'otopark_ayarlari_kamera_kapali_tg'
                    and tgrelid = 'public.otopark_ayarlari'::regclass) then
    raise exception 'DOĞRULAMA: otopark_ayarlari_kamera_kapali_tg tetiği yok.';
  end if;

  -- Gövdeler yeni halinde mi; tek kapı kilidi duruyor mu (smoke PASS 63g).
  if position('099 F2' in pg_get_functiondef('public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)'::regprocedure)) = 0
     or position('pg_advisory_xact_lock(hashtext(''kamera_tek_kapi''))' in
                 pg_get_functiondef('public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)'::regprocedure)) = 0 then
    raise exception 'DOĞRULAMA: kamera_tek_kapi 099 gövdesinde değil.';
  end if;
  if position('kısa ziyaret' in pg_get_functiondef('public.kamera_okunamadi(text, uuid, timestamptz, text, numeric, jsonb)'::regprocedure)) = 0
     or position('pg_advisory_xact_lock(hashtext(''kamera_tek_kapi''))' in
                 pg_get_functiondef('public.kamera_okunamadi(text, uuid, timestamptz, text, numeric, jsonb)'::regprocedure)) = 0 then
    raise exception 'DOĞRULAMA: kamera_okunamadi 099 gövdesinde değil.';
  end if;
  if position('tek_kare_emin' in pg_get_functiondef('public.kamera_tahmin_cikis(text, numeric, uuid, timestamptz, jsonb)'::regprocedure)) = 0 then
    raise exception 'DOĞRULAMA: kamera_tahmin_cikis 099 gövdesinde değil.';
  end if;
  if position('kamera=kapali' in pg_get_functiondef('public.kamera_kalp_bilgi(uuid, jsonb)'::regprocedure)) = 0 then
    raise exception 'DOĞRULAMA: kamera_kalp_bilgi 099 gövdesinde değil.';
  end if;
end
$do$;

commit;
