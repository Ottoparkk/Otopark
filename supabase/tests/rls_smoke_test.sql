-- ============================================================
--  Otopark — RLS & invariant smoke test
--  Paste the whole file into the Supabase SQL editor and run. One
--  transaction, rolled back at the end: safe against the live project.
--  Success: ALL TESTS PASSED (rolled back). Failure: FAIL: <what broke>
--  Kept short on purpose: the editor refuses a query over ~1 MB. One
--  title line per PASS; the why lives in the migration it tests.
-- ============================================================
begin;

create or replace function pg_temp.login(p_id uuid) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_id::text, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;

create or replace function pg_temp.logout() returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  execute 'reset role';
end $$;

create or replace function pg_temp.audit_kisi_yaz(p_kisi uuid, p_bilet uuid) returns void
language sql as $$
  insert into public.audit_log (actor, action, tablo, row_id, detay)
  values (p_kisi, 'bilet_yikama', 'biletler', p_bilet, '{}'::jsonb);
$$;

create or replace function pg_temp.kamera() returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
end $$;

create or replace function pg_temp.kimlik(p_id uuid) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_id::text, 'role', 'authenticated')::text, true);
end $$;

do $$
declare
  u_yonetici uuid := gen_random_uuid();
  u_personel uuid := gen_random_uuid();
  u_personel2 uuid := gen_random_uuid();
  u_pending  uuid := gen_random_uuid();
  u_disabled uuid := gen_random_uuid();

  v_n            integer;
  v_n2           integer;
  v_bigint       bigint;
  v_bigint2      bigint;
  v_id           uuid;
  v_id2          uuid;
  v_bilet        uuid;
  v_bilet2       uuid;
  v_tarife_eski  uuid;
  v_tarife_yeni  uuid;
  v_hesap        uuid;
  v_vardiya      uuid;
  v_eski_vardiya uuid;
  v_yer          uuid;
  v_abonman      uuid;
  v_islem        uuid;
  v_ucret        integer;
  v_ucret2       integer;
  v_tr           public.tarifeler;                 -- PASS 100-103 (078)
  v_bt           public.biletler;                  -- PASS 149 (093)
  v_gun          date;
  v_ts           timestamptz;
  v_ts2          timestamptz;
  v_txt          text;
  v_txt2         text;
  v_txt3         text;
  v_bool         boolean;
  v_json         jsonb;
  v_json2        jsonb;
  v_rec          record;
  v_rec2         record;                           -- PASS 158 (095)
  v_bt2          public.biletler;                  -- PASS 157 (095)
  v_tr2          public.tarifeler;                 -- PASS 211-216 (119)
  v_liste        text[];
  v_beklenen     text[];
  v_sayim        uuid;                             -- PASS 224-230 (123)
  v_duz          uuid;                             -- PASS 224-230 (123)
  v_duz2         uuid;                             -- PASS 224-230 (123)
  v_json3        jsonb;                            -- PASS 231-234 (124)
  v_json4        jsonb;                            -- PASS 231-234 (124)
begin

--  FIXTURES

perform pg_temp.logout();

insert into auth.users (instance_id, id, aud, role, email, encrypted_password,
                        email_confirmed_at, created_at, updated_at,
                        raw_app_meta_data, raw_user_meta_data)
select '00000000-0000-0000-0000-000000000000'::uuid, v.id, 'authenticated', 'authenticated',
       v.email, '', now(), now(), now(), '{}'::jsonb,
       jsonb_build_object('ad_soyad', v.ad)
  from (values
    (u_yonetici, 'test_yonetici@otopark.local', 'Test Yönetici'),
    (u_personel, 'test_personel@otopark.local', 'Test Personel'),
    (u_personel2,'test_personel2@otopark.local','Test Personel 2'),
    (u_pending,  'test_pending@otopark.local',  'Test Bekleyen'),
    (u_disabled, 'test_disabled@otopark.local', 'Test Kapalı')
  ) as v(id, email, ad);

select count(*) into v_n from public.profiles
 where id in (u_yonetici, u_personel, u_personel2, u_pending, u_disabled)
   and durum = 'PENDING' and rol is null;
if v_n <> 5 then
  raise exception 'FAIL: handle_new_user 5 PENDING profil oluşturmadı (bulunan: %)', v_n;
end if;
raise notice 'PASS 01: yeni kayıtlar PENDING + rol NULL olarak açılıyor';

update public.profiles set rol = 'YONETICI', durum = 'ACTIVE' where id = u_yonetici;
update public.profiles set rol = 'PERSONEL', durum = 'ACTIVE' where id in (u_personel, u_personel2);
update public.profiles set rol = 'PERSONEL', durum = 'DISABLED' where id = u_disabled;

select id into v_tarife_eski from public.tarifeler
 where gecerli_bitis is null;
if v_tarife_eski is null then
  raise exception 'FAIL: 005_seed çalıştırılmamış — aktif tarife yok';
end if;

insert into public.park_yerleri (kod, tip, rezerve)
values ('TEST-' || substr(gen_random_uuid()::text, 1, 8), 'NORMAL', true)
returning id into v_yer;

update public.otopark_ayarlari set onay_acik = true, sayim_baslangic = '20:30', abonman_tam_ay = false where id = 1;

--  02–04  PENDING / NULL-role and DISABLED see nothing

perform pg_temp.login(u_pending);

select count(*) into v_n from public.biletler;             if v_n <> 0 then raise exception 'FAIL 02: PENDING bilet görüyor'; end if;
select count(*) into v_n from public.tarifeler;            if v_n <> 0 then raise exception 'FAIL 02: PENDING tarife görüyor'; end if;
select count(*) into v_n from public.abonmanlar;           if v_n <> 0 then raise exception 'FAIL 02: PENDING abonman görüyor'; end if;
select count(*) into v_n from public.tahsilatlar;          if v_n <> 0 then raise exception 'FAIL 02: PENDING tahsilat görüyor'; end if;
select count(*) into v_n from public.kasa_hareketleri;     if v_n <> 0 then raise exception 'FAIL 02: PENDING kasa görüyor'; end if;
select count(*) into v_n from public.audit_log;            if v_n <> 0 then raise exception 'FAIL 02: PENDING audit görüyor'; end if;
select count(*) into v_n from public.hesaplar;             if v_n <> 0 then raise exception 'FAIL 02: PENDING hesap görüyor'; end if;
select count(*) into v_n from public.puan_hareketleri;     if v_n <> 0 then raise exception 'FAIL 02: PENDING puan görüyor'; end if;
select count(*) into v_n from public.otopark_ayarlari;     if v_n <> 0 then raise exception 'FAIL 02: PENDING ayar görüyor'; end if;
select count(*) into v_n from public.park_yerleri;         if v_n <> 0 then raise exception 'FAIL 02: PENDING park yeri görüyor'; end if;
select count(*) into v_n from public.istisnalar;           if v_n <> 0 then raise exception 'FAIL 02: PENDING istisna görüyor'; end if;
raise notice 'PASS 02: PENDING/rol NULL kullanıcı hiçbir tabloda satır görmüyor';

begin
  perform public.bilet_ac('34TEST01', gen_random_uuid());
  raise exception 'FAIL 03: PENDING bilet açabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.gunluk_ozet();
  raise exception 'FAIL 03: PENDING günlük özet alabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
raise notice 'PASS 03: PENDING kullanıcı yazamıyor ve özet RPC''lerini çağıramıyor';

perform pg_temp.login(u_disabled);
select count(*) into v_n from public.biletler;   if v_n <> 0 then raise exception 'FAIL 04: DISABLED bilet görüyor'; end if;
select count(*) into v_n from public.tarifeler;  if v_n <> 0 then raise exception 'FAIL 04: DISABLED tarife görüyor'; end if;
begin
  perform public.bilet_ac('34TEST02', gen_random_uuid());
  raise exception 'FAIL 04: DISABLED bilet açabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
raise notice 'PASS 04: DISABLED hesap bir sonraki istekte erişimini kaybediyor';

--  05  Fee math, hand-checked against literals

perform pg_temp.logout();

if public.ucret_hesapla_core('2026-01-01 09:00+03','2026-01-01 09:10+03',15,6000,3000,25000) <> 0 then
  raise exception 'FAIL 05a: ücretsiz süre içinde ücret çıktı';
end if;
if public.ucret_hesapla_core('2026-01-01 09:00+03','2026-01-01 09:15+03',15,6000,3000,25000) <> 0 then
  raise exception 'FAIL 05b: ücretsiz sürenin tam sınırı ücretlendirildi';
end if;
if public.ucret_hesapla_core('2026-01-01 09:00+03','2026-01-01 09:16+03',15,6000,3000,25000) <> 6000 then
  raise exception 'FAIL 05c: ücretsiz süre aşımında ilk saat ücreti uygulanmadı';
end if;
if public.ucret_hesapla_core('2026-01-01 09:00+03','2026-01-01 10:00+03',15,6000,3000,25000) <> 6000 then
  raise exception 'FAIL 05d: tam 1 saat ilk saat ücreti değil';
end if;
if public.ucret_hesapla_core('2026-01-01 09:00+03','2026-01-01 10:01+03',15,6000,3000,25000) <> 9000 then
  raise exception 'FAIL 05e: saat sınırı yukarı yuvarlanmadı';
end if;
if public.ucret_hesapla_core('2026-01-01 09:00+03','2026-01-01 19:00+03',15,6000,3000,25000) <> 25000 then
  raise exception 'FAIL 05f: günlük tavan uygulanmadı';
end if;
if public.ucret_hesapla_core('2026-01-01 09:00+03','2026-01-02 09:00+03',15,6000,3000,25000) <> 25000 then
  raise exception 'FAIL 05g: 24 saat bir tam gün olarak ücretlendirilmedi';
end if;
if public.ucret_hesapla_core('2026-01-01 09:00+03','2026-01-02 10:00+03',15,6000,3000,25000) <> 31000 then
  raise exception 'FAIL 05h: 25 saat yanlış (beklenen 31000)';
end if;
if public.ucret_hesapla_core('2026-01-01 09:00+03','2026-01-01 19:00+03',15,6000,3000,0) <> 33000 then
  raise exception 'FAIL 05i: tavan 0 iken sınırsız davranmadı';
end if;
if public.ucret_hesapla_core('2026-01-01 09:00+03','2026-01-01 11:00+03',15,3000,1500,10000) <> 4500 then
  raise exception 'FAIL 05j: araç tipine göre tarife farkı uygulanmadı';
end if;
begin
  perform public.ucret_hesapla_core('2026-01-01 10:00+03','2026-01-01 09:00+03',15,6000,3000,25000);
  raise exception 'FAIL 05k: çıkış girişten önce olmasına rağmen hesaplandı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
raise notice 'PASS 05: ücret matematiği (ücretsiz süre, saat yuvarlama, tavan, tip, ters zaman) doğru';

--  06  Personel: what they can and cannot see

perform pg_temp.logout();

insert into public.abonmanlar (plaka, musteri_ad, baslangic, bitis, ucret_kurus)
values ('34ABON01', 'Abonman Müşteri',
        (now() at time zone 'Europe/Istanbul')::date - 5,
        (now() at time zone 'Europe/Istanbul')::date + 25, 150000)
returning id into v_abonman;

insert into public.abonmanlar (plaka, musteri_ad, baslangic, bitis, ucret_kurus)
select p, 'Smoke 104 abone',
       (now() at time zone 'Europe/Istanbul')::date - 1,
       (now() at time zone 'Europe/Istanbul')::date + 30, 0
  from unnest(array['ZZ76DD404', 'ZZ136AB01', 'ZZ137CD02', 'ZZ139LM02', 'ZZ140NP03',
                    'ZZ178MB01', 'ZZ178CD02', 'ZZ178EF03', 'ZZ178GH04', 'ZZ178JK05']) as p;

insert into public.kasa_hareketleri (tur, tutar_kurus, aciklama) values ('GIDER', 5000, 'test gider');
insert into public.hesaplar (ad) values ('Test Puan Hesabı') returning id into v_hesap;
insert into public.hesap_araclari (hesap_id, plaka) values (v_hesap, '34PUAN01');

perform pg_temp.login(u_personel);

select count(*) into v_n from public.abonmanlar where id = v_abonman;
if v_n <> 1 then raise exception 'FAIL 06a: Personel abonmanı göremiyor (062''den beri görmeli)'; end if;
select count(*) into v_n from public.kasa_hareketleri;
if v_n <> 0 then raise exception 'FAIL 06b: Personel kasa görüyor'; end if;
select count(*) into v_n from public.audit_log;
if v_n <> 0 then raise exception 'FAIL 06c: Personel audit log görüyor'; end if;
select count(*) into v_n from public.hesaplar;
if v_n <> 0 then raise exception 'FAIL 06d: Personel puan hesaplarını görüyor'; end if;
select count(*) into v_n from public.puan_hareketleri;
if v_n <> 0 then raise exception 'FAIL 06e: Personel puan hareketlerini görüyor'; end if;
select count(*) into v_n from public.puan_kurallari;
if v_n <> 0 then raise exception 'FAIL 06f: Personel kazanım oranını görüyor'; end if;
select count(*) into v_n from public.plaka_okuma_log;
if v_n <> 0 then raise exception 'FAIL 06g: Personel plaka okuma logunu görüyor'; end if;
select count(*) into v_n from public.tarifeler;
if v_n = 0 then raise exception 'FAIL 06h: Personel tarifeyi göremiyor (görmeli)'; end if;
raise notice 'PASS 06: Personel kasa, audit, puan ve okuma logunu göremiyor; tarifeyi ve abonmanları görüyor';

select a.gecerli into v_bool from public.abonman_gecerli_mi('34ABON01') a;
if not v_bool then raise exception 'FAIL 06i: abonman_gecerli_mi geçerli abonmanı bulamadı'; end if;
select a.gecerli into v_bool from public.abonman_gecerli_mi('34YOK999') a;
if v_bool then raise exception 'FAIL 06j: abonman_gecerli_mi olmayan aboneyi geçerli saydı'; end if;
perform public.gunluk_ozet();
perform public.hesap_puan_durumu('34PUAN01');
raise notice 'PASS 07: Personel kapsamlı RPC''leri (abonman/günlük özet/puan) çağırabiliyor';

begin
  insert into public.tarifeler (ilk_saat_kurus, sonraki_saat_kurus)
  values (1, 1);
  raise exception 'FAIL 08: Personel tarife ekleyebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  update public.tarifeler set ilk_saat_kurus = 1 where id = v_tarife_eski;
  get diagnostics v_n = row_count;
  if v_n <> 0 then raise exception 'FAIL 08: Personel tarife güncelleyebildi (% satır)', v_n; end if;
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.tarife_guncelle(15, 1, 1, 0, 0);
  raise exception 'FAIL 08: Personel tarife_guncelle çağırabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
raise notice 'PASS 08: Personel tarife ekleyemiyor/güncelleyemiyor, RPC de reddediyor';

begin
  perform public.set_role(u_personel2, 'YONETICI');
  raise exception 'FAIL 09: Personel rol değiştirebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.approve_signup(u_pending, 'YONETICI');
  raise exception 'FAIL 09: Personel kayıt onaylayabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  update public.profiles set rol = 'YONETICI' where id = u_personel;
  get diagnostics v_n = row_count;
  if v_n <> 0 then raise exception 'FAIL 09: Personel kendi rolünü yükseltebildi'; end if;
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
update public.profiles set ad_soyad = 'Test Personel (düzenlendi)' where id = u_personel;
get diagnostics v_n = row_count;
if v_n <> 1 then raise exception 'FAIL 09: Personel kendi adını düzenleyemedi'; end if;
raise notice 'PASS 09: rol/durum istemciden yazılamıyor (kolon izni + RPC koruması)';

--  10  Ticket lifecycle, idempotency, money identity

perform pg_temp.logout();
update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE'
 where kapanis_at is null;
perform pg_temp.login(u_personel);
select public.vardiya_ac(10000) into v_vardiya;

v_islem := gen_random_uuid();
select public.bilet_ac('34 abc 123', v_islem) into v_bilet;
if v_bilet is null then raise exception 'FAIL 10a: bilet açılamadı'; end if;

select plaka into v_txt from public.biletler where id = v_bilet;
if v_txt <> '34ABC123' then raise exception 'FAIL 10b: plaka normalize edilmedi (%)', v_txt; end if;

select public.bilet_ac('34 abc 123', v_islem) into v_bilet2;
if v_bilet2 <> v_bilet then raise exception 'FAIL 10c: aynı islem_id ikinci bilet üretti'; end if;
select count(*) into v_n from public.biletler where islem_id = v_islem;
if v_n <> 1 then raise exception 'FAIL 10c: islem_id için % satır var', v_n; end if;
raise notice 'PASS 10: bilet açılıyor, plaka normalize ediliyor, aynı islem_id tekrarı no-op';

begin
  perform public.bilet_ac('34ABC123', gen_random_uuid());
  raise exception 'FAIL 11: aynı plakaya ikinci açık bilet verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
raise notice 'PASS 11: bir plaka için ikinci açık bilet kısmi tekil indeksle reddediliyor';

begin
  update public.biletler set ucret_kurus = 999999 where id = v_bilet;
  get diagnostics v_n = row_count;
  if v_n <> 0 then raise exception 'FAIL 12: istemci ücret yazabildi'; end if;
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  insert into public.tahsilatlar (tur, tutar_kurus, yontem) values ('BILET', 100000, 'NAKIT');
  raise exception 'FAIL 12: istemci tahsilat ekleyebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
raise notice 'PASS 12: istemci ücret/tahsilat yazamıyor (RPC dışında yol yok)';

--  13  The clock rule

v_islem := gen_random_uuid();
select public.bilet_ac('34SAAT01', v_islem, 'MOBIL',
                       now() - interval '5 hours') into v_bilet2;
select giris_at into v_ts from public.biletler where id = v_bilet2;
if v_ts < now() - interval '1 minute' then
  raise exception 'FAIL 13a: telefon girişinde istemci saati kullanıldı (%)', v_ts;
end if;

begin
  perform public.bilet_ac('34SAHTE1', gen_random_uuid(), 'KAMERA',
                          now() - interval '5 hours');
  raise exception 'FAIL 13b: personel KAMERA kaynağını kullanabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%istemciden%' then
    raise exception 'FAIL 13b: beklenmeyen hata: %', sqlerrm;
  end if;
end;
if exists (select 1 from public.biletler where plaka = '34SAHTE1') then
  raise exception 'FAIL 13c: reddedilen KAMERA çağrısı yine de bilet açtı';
end if;

begin
  select b.tahsil_kurus into v_ucret2
    from public.bilet_kapat(v_bilet, 'NAKIT', null, null, null, 'KAMERA') b;
  raise exception 'FAIL 13d: çıkış kaynağı KAMERA kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%KAMERA olamaz%' then
    raise exception 'FAIL 13d: beklenmeyen hata: %', sqlerrm;
  end if;
end;
raise notice 'PASS 13: telefon girişi sunucu saatini kullanıyor; istemci KAMERA kaynağını ne girişte ne çıkışta kullanamıyor';

perform pg_temp.kamera();

begin
  perform public.bilet_ac('34KAM001', gen_random_uuid(), 'KAMERA', null);
  raise exception 'FAIL 14: kamera zaman damgasız kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaman damgası%' then
    raise exception 'FAIL 14: beklenmeyen hata: %', sqlerrm;
  end if;
end;
raise notice 'PASS 14: zaman damgası olmayan kamera kaydı reddediliyor';

v_ts := now() - interval '3 hours';
select public.bilet_ac('34KAM002', gen_random_uuid(), 'KAMERA', v_ts) into v_bilet2;
select giris_at, gecikmeli_kayit into v_ts2, v_bool
  from public.biletler where id = v_bilet2;
if abs(extract(epoch from (v_ts2 - v_ts))) > 1 then
  raise exception 'FAIL 15a: kamera kaydı orijinal zamanını korumadı (% vs %)', v_ts2, v_ts;
end if;
if not v_bool then raise exception 'FAIL 15b: gecikmeli kayıt işaretlenmedi'; end if;

perform pg_temp.login(u_personel);
select public.ucret_hesapla(v_ts2, now(), v_tarife_eski) into v_ucret;
select public.ucret_hesapla(v_ts,  now(), v_tarife_eski) into v_ucret2;
if v_ucret <> v_ucret2 then
  raise exception 'FAIL 15c: tekrar oynatılan kayıt farklı ücretlendi (% vs %)', v_ucret, v_ucret2;
end if;
if v_ucret = 0 then raise exception 'FAIL 15d: 3 saatlik park ücretsiz çıktı'; end if;
raise notice 'PASS 15: tekrar oynatılan kamera kaydı orijinal zamanıyla, canlı kayıtla aynı ücretle';

perform pg_temp.kamera();   -- back to the camera for 16 and 17

select count(*) into v_n from public.istisnalar;
select public.bilet_ac('34ESKI01', gen_random_uuid(), 'KAMERA',
                       now() - interval '13 hours') into v_bilet2;
if v_bilet2 is not null then raise exception 'FAIL 16a: 13 saatlik bayat kayıt bilet açtı'; end if;
select count(*) into v_n from public.istisnalar where tur = 'BAYAT' and plaka = '34ESKI01';
if v_n <> 1 then raise exception 'FAIL 16b: BAYAT istisnası yazılmadı'; end if;
select count(*) into v_n from public.biletler where plaka = '34ESKI01';
if v_n <> 0 then raise exception 'FAIL 16c: bayat kayıt için bilet oluştu'; end if;

select public.bilet_ac('34GELE01', gen_random_uuid(), 'KAMERA',
                       now() + interval '1 hour') into v_bilet2;
if v_bilet2 is not null then raise exception 'FAIL 16d: gelecek tarihli kayıt bilet açtı'; end if;
select count(*) into v_n from public.istisnalar where tur = 'GELECEK' and plaka = '34GELE01';
if v_n <> 1 then raise exception 'FAIL 16e: GELECEK istisnası yazılmadı'; end if;
raise notice 'PASS 16: bayat kayıt işaretlenip bilet açılmıyor, gelecek tarihli kayıt reddediliyor';

select public.kamera_cikis_bildir('34YOKBI01', gen_random_uuid(), now()) into v_bilet2;
if v_bilet2 is not null then raise exception 'FAIL 17a: olmayan araç için çıkış eşleşti'; end if;
select count(*) into v_n from public.istisnalar
 where tur = 'ACIK_BILET_YOK' and plaka = '34YOKBI01';
if v_n <> 1 then raise exception 'FAIL 17b: ACIK_BILET_YOK istisnası yazılmadı'; end if;
select count(*) into v_n from public.biletler where plaka = '34YOKBI01';
if v_n <> 0 then raise exception 'FAIL 17c: çıkış kaydı hayalet bilet yarattı'; end if;
raise notice 'PASS 17: girişi olmayan çıkış işaretleniyor, hayalet bilet oluşmuyor';

perform pg_temp.login(u_personel);

--  18  Closing: money identity and immutability

select b.tahsil_kurus into v_ucret
  from public.bilet_kapat(v_bilet, 'NAKIT') b;

select ucret_kurus, indirim_kurus, tahsil_kurus, durum
  into v_rec from public.biletler where id = v_bilet;
if v_rec.durum <> 'KAPALI' then raise exception 'FAIL 18a: bilet kapanmadı'; end if;
if v_rec.tahsil_kurus <> v_rec.ucret_kurus - v_rec.indirim_kurus then
  raise exception 'FAIL 18b: tahsil <> ücret - indirim';
end if;

select id into v_id from public.biletler where plaka = '34KAM002' and durum = 'ACIK';
if v_id is null then raise exception 'FAIL 18c: 3 saatlik kamera bileti bulunamadı'; end if;

select public.ucret_hesapla(b.giris_at, now(), b.tarife_id) into v_ucret2
  from public.biletler b where b.id = v_id;
select b.tahsil_kurus into v_ucret from public.bilet_kapat(v_id, 'NAKIT') b;

if v_ucret <> v_ucret2 then
  raise exception 'FAIL 18d: gösterilen ücret (%) tahsil edilenden (%) farklı', v_ucret2, v_ucret;
end if;
select t.tur, t.sabit_kurus, t.ucretsiz_dakika, t.ilk_saat_kurus,
       t.sonraki_saat_kurus, t.gunluk_tavan_kurus, t.kademeler
  into v_rec
  from public.tarifeler t
  join public.biletler b on b.tarife_id = t.id
 where b.id = v_id;

if v_rec.ucretsiz_dakika >= 180 then
  v_n2 := 0;                                   -- ücretsiz süre 3 saati yutuyor
elsif v_rec.tur = 'SABIT' then
  v_n2 := v_rec.sabit_kurus;                   -- giriş başına tek fiyat
elsif v_rec.tur::text = 'KADEMELI' then
  select (k.e ->> 'kurus')::integer into v_n2
    from jsonb_array_elements(v_rec.kademeler) with ordinality as k(e, sira)
   where (k.e ->> 'dakika')::integer >= 180
   order by k.sira
   limit 1;
else
  v_n2 := v_rec.ilk_saat_kurus + 2 * v_rec.sonraki_saat_kurus;
  if v_rec.gunluk_tavan_kurus > 0 then
    v_n2 := least(v_n2, v_rec.gunluk_tavan_kurus);
  end if;
end if;

if v_n2 is null then
  raise exception 'FAIL 18e: tarifeden beklenen ücret hesaplanamadı (tür %)', v_rec.tur;
end if;
if v_ucret <> v_n2 then
  raise exception 'FAIL 18e: 3 saatlik park % kuruş çıktı, tarifeye göre % olmalıydı',
    v_ucret, v_n2;
end if;
select count(*) into v_n from public.tahsilatlar
 where bilet_id = v_id and tutar_kurus = v_n2 and yontem = 'NAKIT';
if v_n <> 1 then
  raise exception 'FAIL 18f: % kuruşluk tahsilat satırı yazılmadı', v_n2;
end if;
raise notice 'PASS 18: gösterilen ücret = tahsil edilen ücret (3 saat = % kuruş, tarifeye göre), tahsilat yazılıyor', v_n2;

begin
  update public.biletler set ucret_kurus = 1 where id = v_bilet;
  raise exception 'FAIL 19: kapanmış bilet değiştirilebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
begin
  update public.biletler set ucret_kurus = 1 where id = v_bilet;
  raise exception 'FAIL 19: kapanmış bilet postgres olarak bile değiştirilebildi (guard yok)';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
raise notice 'PASS 19: kapanmış bilet değişmez (tetikleyici sahibi bile geçemiyor)';

perform pg_temp.login(u_personel);
select public.bilet_ac(p_plaka => '34YER001',
                       p_islem_id => gen_random_uuid(), p_park_yeri_id => v_yer) into v_id;
select park_yeri_id into v_id2 from public.biletler where id = v_id;
if v_id2 is null then raise exception 'FAIL 20a: park yeri bilete yazılmadı'; end if;
perform public.bilet_kapat(v_id, 'NAKIT');
perform pg_temp.logout();

delete from public.park_yerleri where id = v_yer;   -- must not raise

select park_yeri_id into v_id2 from public.biletler where id = v_id;
if v_id2 is not null then raise exception 'FAIL 20b: silinen yer bilette kaldı'; end if;
select durum into v_txt from public.biletler where id = v_id;
if v_txt <> 'KAPALI' then raise exception 'FAIL 20c: bilet durumu bozuldu (%)', v_txt; end if;
raise notice 'PASS 20: silinen park yeri kapanmış bileti kilitlemiyor (referans NULL''a düşüyor)';

--  21  Reservations and subscriptions: overlap refused by the database

insert into public.park_yerleri (kod, tip, rezerve)
values ('TEST-EX-' || substr(gen_random_uuid()::text, 1, 6), 'NORMAL', true)
returning id into v_yer;

insert into public.rezervasyonlar (park_yeri_id, plaka, gecerlilik)
values (v_yer, '34REZ001', tstzrange(now(), now() + interval '30 days'));
begin
  insert into public.rezervasyonlar (park_yeri_id, plaka, gecerlilik)
  values (v_yer, '34REZ002', tstzrange(now() + interval '10 days', now() + interval '40 days'));
  raise exception 'FAIL 21: çakışan rezervasyon kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
insert into public.rezervasyonlar (park_yeri_id, plaka, gecerlilik)
values (v_yer, '34REZ003', tstzrange(now() + interval '31 days', now() + interval '60 days'));
raise notice 'PASS 21: aynı yerde çakışan rezervasyon EXCLUDE ile reddediliyor, bitişik olan kabul';

begin
  insert into public.abonmanlar (plaka, baslangic, bitis, ucret_kurus)
  values ('34ABON01',
          (now() at time zone 'Europe/Istanbul')::date + 10,
          (now() at time zone 'Europe/Istanbul')::date + 40, 150000);
  raise exception 'FAIL 22: aynı plakaya çakışan abonman kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
raise notice 'PASS 22: aynı plakada çakışan abonman dönemi reddediliyor';

--  23  Tariff versioning does not re-price a car already inside

perform pg_temp.login(u_personel);
v_islem := gen_random_uuid();
select public.bilet_ac('34FIYAT1', v_islem) into v_bilet2;
select tarife_id into v_id from public.biletler where id = v_bilet2;

perform pg_temp.login(u_yonetici);
select public.tarife_guncelle(15, 99000, 99000, 0, 40000) into v_tarife_yeni;

select tarife_id into v_id2 from public.biletler where id = v_bilet2;
if v_id2 <> v_id then raise exception 'FAIL 23a: içerideki aracın tarifesi değişti'; end if;
if v_id2 = v_tarife_yeni then raise exception 'FAIL 23b: eski bilet yeni tarifeye bağlandı'; end if;
select count(*) into v_n from public.tarifeler
 where gecerli_bitis is null;
if v_n <> 1 then raise exception 'FAIL 23c: % açık tarife var, 1 bekleniyordu', v_n; end if;
select gecerli_bitis into v_ts from public.tarifeler where id = v_tarife_eski;
if v_ts is null then raise exception 'FAIL 23d: eski tarife kapatılmadı'; end if;
raise notice 'PASS 23: tarife sürümleniyor; içerideki araç girdiği fiyatı koruyor';

--  24  Fee override needs a reason, and is audited + notified

perform pg_temp.login(u_yonetici);
begin
  perform public.bilet_kapat(v_bilet2, 'NAKIT', 100, null);
  raise exception 'FAIL 24: sebepsiz ücret değişikliği kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

select count(*) into v_n from public.audit_log where action = 'bilet_ucret_degisikligi';
perform public.bilet_kapat(v_bilet2, 'NAKIT', 100, 'Müşteri itirazı - test');
perform pg_temp.logout();
select count(*) into v_bigint from public.audit_log where action = 'bilet_ucret_degisikligi';
if v_bigint <= v_n then raise exception 'FAIL 24: ücret değişikliği audit''e yazılmadı'; end if;
select ucret_kurus, tahsil_kurus into v_rec from public.biletler where id = v_bilet2;
if v_rec.ucret_kurus <> 100 or v_rec.tahsil_kurus <> 100 then
  raise exception 'FAIL 24: değiştirilen ücret uygulanmadı';
end if;
raise notice 'PASS 24: ücret değişikliği (Yönetici) sebep istiyor, audit''e düşüyor';

--  25  Points: cooldown, ₺0 stays, redemption caps, append-only ledger

perform pg_temp.login(u_yonetici);
update public.otopark_ayarlari set puan_aktif = true where id = 1;
perform public.puan_kural_guncelle(10, 100, 6, 0);   -- 10 puan/giriş, 1 puan = 1,00 ₺

perform pg_temp.login(u_personel);
select public.bilet_ac('34PUAN01', gen_random_uuid()) into v_bilet;
perform pg_temp.logout();
select coalesce(sum(puan), 0) into v_n from public.puan_hareketleri where hesap_id = v_hesap;
if v_n <> 10 then raise exception 'FAIL 25a: girişte puan kazanılmadı (bakiye %)', v_n; end if;

perform pg_temp.login(u_personel);
perform public.bilet_kapat(v_bilet, 'NAKIT');
select public.bilet_ac('34PUAN01', gen_random_uuid()) into v_bilet;
perform pg_temp.logout();
select coalesce(sum(puan), 0) into v_n from public.puan_hareketleri where hesap_id = v_hesap;
if v_n <> 10 then raise exception 'FAIL 25b: bekleme süresi içinde tekrar puan verildi (%)', v_n; end if;
raise notice 'PASS 25: girişte puan kazanılıyor, bekleme süresi içinde tekrar kazanılmıyor';

insert into public.hesap_araclari (hesap_id, plaka) values (v_hesap, '34ABON01');
perform pg_temp.login(u_personel);
select public.bilet_ac('34ABON01', gen_random_uuid()) into v_id;
perform pg_temp.logout();
select abonman_id into v_id2 from public.biletler where id = v_id;
if v_id2 is null then raise exception 'FAIL 26a: abonman girişi abonmana bağlanmadı'; end if;
select coalesce(sum(puan), 0) into v_n from public.puan_hareketleri where hesap_id = v_hesap;
if v_n <> 10 then raise exception 'FAIL 26b: ücretsiz abonman girişinde puan verildi'; end if;
raise notice 'PASS 26: ₺0 abonman girişinde puan kazanılmıyor';

perform pg_temp.login(u_personel);
begin
  perform public.puan_kullan(v_bilet, 99999);
  raise exception 'FAIL 27: bakiyeden fazla puan kullanılabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.puan_kullan(v_id, 5);
  raise exception 'FAIL 27: abonman bileti üzerinde puan kullanılabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
raise notice 'PASS 27: puan kullanımı bakiye ve ücret ile sınırlı, abonmanda kapalı';

perform pg_temp.login(u_yonetici);
begin
  update public.puan_hareketleri set puan = 9999 where hesap_id = v_hesap;
  get diagnostics v_n = row_count;
  if v_n <> 0 then raise exception 'FAIL 28: puan hareketi güncellenebildi'; end if;
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  delete from public.puan_hareketleri where hesap_id = v_hesap;
  get diagnostics v_n = row_count;
  if v_n <> 0 then raise exception 'FAIL 28: puan hareketi silinebildi'; end if;
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
raise notice 'PASS 28: puan defteri yalnızca ekleme (Yönetici bile değiştiremiyor/silemiyor)';

--  29  Shifts

perform pg_temp.login(u_personel);
begin
  perform public.vardiya_ac(0);
  raise exception 'FAIL 29: ikinci açık vardiya açılabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

select v.fark_kurus into v_ucret from public.vardiya_kapat(0, 'test kapanış') v;
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
perform public.vardiya_kapatma_onayla(v_vardiya);
perform pg_temp.logout();
select beklenen_nakit_kurus, sayilan_nakit_kurus, fark_kurus
  into v_rec from public.vardiyalar where id = v_vardiya;
if v_rec.fark_kurus <> 0 - v_rec.beklenen_nakit_kurus then
  raise exception 'FAIL 29: vardiya farkı yanlış hesaplandı';
end if;
select count(*) into v_n from public.notifications
 where tur::text = 'VARDIYA_KAPATMA' and profile_id = u_yonetici
   and govde like '%fark%';
if v_n = 0 then
  raise exception 'FAIL 29: kapatma isteği ve farkı Yöneticiye bildirilmedi';
end if;
raise notice 'PASS 29: tek açık vardiya kuralı ve fark hesabı + bildirimi doğru';

insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             cikis_kaynak, kapatan_vardiya_id)
values (gen_random_uuid(), 'ZZ30ESKI', now() - interval '10 days 1 hour',
        now() - interval '10 days', v_tarife_yeni, 'KAPALI', 'KAMERA', v_vardiya);
perform pg_temp.login(u_personel);
select count(*) into v_n from public.biletler where plaka = 'ZZ30ESKI';
if v_n <> 0 then raise exception 'FAIL 30: kapanmış vardiyanın eski biletleri hâlâ görünüyor'; end if;
select count(*) into v_n from public.biletler where id = v_bilet2;
if v_n <> 1 then raise exception 'FAIL 30: bugünkü çıkış 3 günlük pencerede görünmüyor (067)'; end if;
perform pg_temp.logout();
raise notice 'PASS 30: vardiya kapanınca eski biletler Personel görüşünden çıkıyor; son 3 günün çıkışları kalıyor (067)';

--  31  Last-Yönetici protection

perform pg_temp.logout();
update public.profiles set durum = 'DISABLED'
 where rol = 'YONETICI' and durum = 'ACTIVE' and id <> u_yonetici;

perform pg_temp.login(u_yonetici);
begin
  perform public.set_role(u_yonetici, 'PERSONEL');
  raise exception 'FAIL 31: kendi rolünü değiştirebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

perform pg_temp.logout();
update public.profiles set rol = 'YONETICI', durum = 'ACTIVE' where id = u_personel2;
perform pg_temp.login(u_personel2);
begin
  perform public.set_role(u_yonetici, 'PERSONEL');   -- allowed: two remain
exception when others then
  raise exception 'FAIL 31: iki Yönetici varken görevden alma reddedildi: %', sqlerrm;
end;
begin
  perform public.set_status(u_personel2, 'DISABLED');
  raise exception 'FAIL 31: kendi hesabını kapatabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
update public.profiles set rol = 'YONETICI', durum = 'ACTIVE' where id = u_yonetici;

raise notice 'PASS 31: son Yönetici korunuyor, kendi rolü/durumu değiştirilemiyor';

--  32  Internal and cron functions are unreachable from the client

perform pg_temp.logout();

if has_function_privilege('authenticated', 'public.audit(text,text,uuid,jsonb)', 'execute')
   or has_function_privilege('authenticated',
        'public.notify_yonetici(public.bildirim_tur,text,text,text)', 'execute')
   or has_function_privilege('authenticated', 'public.puan_kazandir(uuid,text)', 'execute') then
  raise exception 'FAIL 32: iç fonksiyonlar istemciye açık';
end if;

if has_function_privilege('authenticated', 'public.run_gunluk_bakim()', 'execute')
   or has_function_privilege('authenticated', 'public.run_kamera_kontrol()', 'execute') then
  raise exception 'FAIL 32: cron fonksiyonları istemciye açık';
end if;

if has_function_privilege('public', 'public.run_gunluk_bakim()', 'execute') then
  raise exception 'FAIL 32: PUBLIC hâlâ cron fonksiyonunu çalıştırabiliyor';
end if;
raise notice 'PASS 32: audit/notify/puan_kazandir ve cron fonksiyonları istemciye kapalı';

--  33  Lost ticket, and cancelling a closed ticket writes a counter-entry

perform pg_temp.login(u_personel);
select public.vardiya_ac(0) into v_vardiya;
select public.kayip_bilet_tahsil('34KAYIP1', 'NAKIT', gen_random_uuid()) into v_bilet;
select durum, kayip_bilet, tahsil_kurus into v_rec from public.biletler where id = v_bilet;
if v_rec.durum <> 'KAPALI' or not v_rec.kayip_bilet then
  raise exception 'FAIL 33a: kayıp bilet kapalı olarak açılmadı';
end if;
if v_rec.tahsil_kurus <= 0 then raise exception 'FAIL 33b: kayıp bilet ücreti alınmadı'; end if;

begin
  perform public.bilet_iptal(v_bilet, 'test');
  raise exception 'FAIL 33c: Personel kapanmış bileti iptal edebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

perform pg_temp.login(u_personel2);   -- now a Yönetici
perform public.bilet_iptal(v_bilet, 'Test iptali');
perform pg_temp.logout();
select durum into v_txt from public.biletler where id = v_bilet;
if v_txt <> 'IPTAL' then raise exception 'FAIL 33d: bilet iptal edilmedi'; end if;
select coalesce(sum(tutar_kurus), 0) into v_n from public.tahsilatlar where bilet_id = v_bilet;
if v_n <> 0 then raise exception 'FAIL 33e: iptal karşı kaydı net sıfır yapmadı (%)', v_n; end if;
select count(*) into v_n from public.tahsilatlar
 where bilet_id = v_bilet and iptal_of is not null;
if v_n <> 1 then raise exception 'FAIL 33f: iptal karşı kaydı yazılmadı'; end if;
raise notice 'PASS 33: kayıp bilet tahsil ediliyor; kapanmış bilet iptali karşı kayıtla nötrleniyor';

--  34  Tek tarife (006): araç tipi kaldırıldıktan sonraki değişmezler

perform pg_temp.logout();

if exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace
            where n.nspname = 'public' and t.typname = 'arac_tipi') then
  raise exception 'FAIL 34: arac_tipi tipi hâlâ var';
end if;
if exists (select 1 from information_schema.columns
            where table_schema = 'public' and column_name = 'arac_tipi') then
  raise exception 'FAIL 34: arac_tipi kolonu hâlâ var';
end if;
if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = 'bilet_arac_tipi_duzelt') then
  raise exception 'FAIL 34: bilet_arac_tipi_duzelt hâlâ var';
end if;

begin
  insert into public.tarifeler (ilk_saat_kurus, sonraki_saat_kurus)
  values (1, 1);
  raise exception 'FAIL 34: ikinci aktif tarife kabul edildi';
exception when unique_violation then
  null;  -- expected
when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

raise notice 'PASS 34: araç tipi tamamen kaldırıldı; tek aktif tarife DB''de zorunlu';

--  35  Park yerleri / rezervasyonlar: Personel READS, never WRITES

perform pg_temp.login(u_personel);

select count(*) into v_n from public.park_yerleri;
if v_n = 0 then raise exception 'FAIL 35: Personel park yerlerini göremiyor'; end if;
select count(*) into v_n from public.rezervasyonlar;
if v_n = 0 then raise exception 'FAIL 35: Personel rezervasyonları göremiyor'; end if;

begin
  insert into public.park_yerleri (kod, tip, rezerve) values ('P-999', 'NORMAL', false);
  raise exception 'FAIL 35: Personel park yeri ekleyebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

update public.park_yerleri set is_active = false;
get diagnostics v_n = row_count;
if v_n <> 0 then raise exception 'FAIL 35: Personel park yerini güncelleyebildi (% satır)', v_n; end if;

begin
  delete from public.rezervasyonlar;
  get diagnostics v_n = row_count;
  if v_n <> 0 then
    raise exception 'FAIL 35: Personel rezervasyon silebildi (% satır)', v_n;
  end if;
exception
  when insufficient_privilege then null;
  when others then raise;
end;

begin
  insert into public.rezervasyonlar (park_yeri_id, plaka, gecerlilik)
  values (v_yer, '34REZ999',
          tstzrange(now() + interval '100 days', now() + interval '110 days'));
  raise exception 'FAIL 35: Personel rezervasyon ekleyebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

raise notice 'PASS 35: Personel park yeri/rezervasyon okuyor, hiçbirini yazamıyor';

--  36  Çöp Kutusu (007): silme para geri alır, geri alma geri getirir

perform pg_temp.login(u_yonetici);

perform pg_temp.login(u_personel);
begin
  perform public.bilet_sil(gen_random_uuid());
  raise exception 'FAIL 36: Personel bilet silebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
select count(*) into v_n from public.cop;
if v_n <> 0 then raise exception 'FAIL 36: Personel çöp kutusunu görüyor'; end if;

begin
  delete from public.kasa_hareketleri;
  raise exception 'FAIL 36: Personel doğrudan DELETE yapabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

perform pg_temp.login(u_personel);
select public.acik_vardiyam() into v_vardiya;
if v_vardiya is null then
  select public.vardiya_ac(0) into v_vardiya;
end if;
select public.bilet_ac('34COP001', gen_random_uuid()) into v_bilet;

perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '3 hours' where id = v_bilet;
perform pg_temp.login(u_personel);

perform public.bilet_kapat(v_bilet, 'NAKIT');

select coalesce(sum(t.tutar_kurus), 0) into v_n
  from public.tahsilatlar t where t.vardiya_id = v_vardiya and t.yontem = 'NAKIT';
if v_n <= 0 then raise exception 'FAIL 36: kurulum — tahsilat yazılmadı'; end if;

perform pg_temp.login(u_yonetici);
perform public.bilet_sil(v_bilet);

if exists (select 1 from public.biletler where id = v_bilet) then
  raise exception 'FAIL 36: bilet silinmedi';
end if;
select count(*) into v_n from public.tahsilatlar where bilet_id = v_bilet;
if v_n <> 0 then raise exception 'FAIL 36: tahsilat bilete bağlı kaldı'; end if;
select count(*) into v_n from public.tahsilatlar
 where vardiya_id = v_vardiya and bilet_id is null and tur = 'BILET';
if v_n <> 0 then raise exception 'FAIL 36: kopmuş tahsilat kaldı (% satır)', v_n; end if;

select count(*) into v_n from public.cop
 where tablo = 'biletler' and kayit_id = v_bilet;
if v_n <> 1 then raise exception 'FAIL 36: bilet çöpe düşmedi'; end if;
select id into v_id from public.cop where tablo = 'biletler' and kayit_id = v_bilet;
select jsonb_array_length(ek -> 'tahsilatlar') into v_n from public.cop where id = v_id;
if v_n < 1 then raise exception 'FAIL 36: tahsilat anlık görüntüsü alınmadı'; end if;

perform public.cop_geri_al(v_id);
if not exists (select 1 from public.biletler where id = v_bilet) then
  raise exception 'FAIL 36: bilet geri gelmedi';
end if;
select count(*) into v_n from public.tahsilatlar where bilet_id = v_bilet;
if v_n <> 1 then raise exception 'FAIL 36: tahsilat geri gelmedi'; end if;
if exists (select 1 from public.cop where id = v_id) then
  raise exception 'FAIL 36: geri alınan kayıt çöpte kaldı';
end if;

perform pg_temp.login(u_personel);
perform public.vardiya_kapat(500000, null);
perform pg_temp.login(u_yonetici);
perform public.vardiya_kapatma_onayla(v_vardiya);
select sayilan_nakit_kurus, beklenen_nakit_kurus into v_rec
  from public.vardiyalar where id = v_vardiya;
v_n := v_rec.beklenen_nakit_kurus;
perform public.bilet_sil(v_bilet);
select sayilan_nakit_kurus, beklenen_nakit_kurus, fark_kurus into v_rec
  from public.vardiyalar where id = v_vardiya;
if v_rec.sayilan_nakit_kurus <> 500000 then
  raise exception 'FAIL 36: sayılan nakit değiştirildi';
end if;
if v_rec.beklenen_nakit_kurus >= v_n then
  raise exception 'FAIL 36: kapanmış vardiyanın beklenen nakdi düşmedi';
end if;
if v_rec.fark_kurus <> v_rec.sayilan_nakit_kurus - v_rec.beklenen_nakit_kurus then
  raise exception 'FAIL 36: fark yeniden hesaplanmadı';
end if;

begin
  perform public.tarife_sil((select id from public.tarifeler where gecerli_bitis is null));
  raise exception 'FAIL 36: geçerli tarife silinebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

insert into public.hesaplar (ad) values ('Çöp Test') returning id into v_hesap;

perform pg_temp.logout();
insert into public.puan_hareketleri (hesap_id, tur, puan, kural_id)
select v_hesap, 'DUZELTME', 10, k.id from public.puan_kurallari k
 where k.gecerli_bitis is null;
perform pg_temp.login(u_yonetici);
begin
  perform public.kayit_sil('hesaplar', v_hesap);
  raise exception 'FAIL 36: puan hareketi olan hesap silindi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
if not exists (select 1 from public.puan_hareketleri where hesap_id = v_hesap) then
  raise exception 'FAIL 36: puan defteri yok edildi';
end if;

begin
  perform public.kayit_sil('profiles', u_personel);
  raise exception 'FAIL 36: izin listesi dışı tablo silinebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

raise notice 'PASS 36: silme parayı geri alıyor, çöp kutusu geri getiriyor, sayılan nakit korunuyor';

--  PASS 37  Müşteri bilgisi (008)
perform pg_temp.login(u_personel);

v_bilet := public.bilet_ac('37AAA111', gen_random_uuid(), 'MOBIL', null, null, null, null,
                           '  Volkswagen Passat  ', '  Ahmet Yılmaz  ', ' 532 111 22 33 ');
if v_bilet is null then
  raise exception 'FAIL 37a: bilet açılmadı';
end if;
select arac_bilgi, musteri_ad, musteri_tel into v_txt, v_txt2, v_txt3
  from public.biletler where id = v_bilet;
if v_txt <> 'Volkswagen Passat' or v_txt2 <> 'Ahmet Yılmaz' or v_txt3 <> '5321112233' then
  raise exception 'FAIL 37a: normalizasyon yanlış (%, %, %)', v_txt, v_txt2, v_txt3;
end if;

v_bilet2 := public.bilet_ac('37BBB222', gen_random_uuid(), 'MOBIL', null, null, null, null,
                            '   ', '', null);
select arac_bilgi, musteri_ad, musteri_tel into v_txt, v_txt2, v_txt3
  from public.biletler where id = v_bilet2;
if v_txt is not null or v_txt2 is not null or v_txt3 is not null then
  raise exception 'FAIL 37b: boş alan '''' olarak yazıldı, NULL olmalıydı';
end if;

begin
  perform public.bilet_musteri_guncelle(v_bilet, null, null, '12345');
  raise exception 'FAIL 37c: geçersiz numara kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

perform public.bilet_musteri_guncelle(v_bilet, 'Renault Clio', null, '5330001122');
select arac_bilgi, musteri_ad, musteri_tel into v_txt, v_txt2, v_txt3
  from public.biletler where id = v_bilet;
if v_txt <> 'Renault Clio' or v_txt2 is not null or v_txt3 <> '5330001122' then
  raise exception 'FAIL 37d: güncelleme kısmi kaldı (%, %, %)', v_txt, v_txt2, v_txt3;
end if;

begin
  update public.biletler set musteri_ad = 'Sızıntı' where id = v_bilet;
  raise exception 'FAIL 37e: istemci biletler tablosunu doğrudan güncelleyebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
if exists (select 1 from public.biletler where id = v_bilet and musteri_ad = 'Sızıntı') then
  raise exception 'FAIL 37e: doğrudan güncelleme yazdı';
end if;

if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
perform public.bilet_kapat(v_bilet, 'NAKIT');
begin
  perform public.bilet_musteri_guncelle(v_bilet, 'Sonradan', null, null);
  raise exception 'FAIL 37f: kapanmış bilette müşteri bilgisi değiştirilebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
if exists (select 1 from public.biletler where id = v_bilet and arac_bilgi = 'Sonradan') then
  raise exception 'FAIL 37f: kapanmış bilet değişti';
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('37CCC333', gen_random_uuid(), 'MOBIL', null, null, null, null,
                            null, null, null, '  Ön tamponda çizik var  ');
select notlar into v_txt from public.biletler where id = v_bilet2;
if v_txt <> 'Ön tamponda çizik var' then
  raise exception 'FAIL 37g: not normalize edilmedi (%)', v_txt;
end if;

select a.notu_var, a.ucret_kurus into v_bool, v_ucret
  from public.acik_bilet_ara('37CCC333') a where a.id = v_bilet2;
if not v_bool then
  raise exception 'FAIL 37g: notu_var listede false';
end if;
if v_ucret is distinct from public.ucret_hesapla(
     (select giris_at from public.biletler where id = v_bilet2), now(),
     (select tarife_id from public.biletler where id = v_bilet2)) then
  raise exception 'FAIL 37g: liste ücreti ucret_hesapla ile uyuşmuyor (%)', v_ucret;
end if;

select a.notu_var into v_bool from public.acik_bilet_ara('37BBB222') a;
if v_bool then
  raise exception 'FAIL 37g: notsuz bilette notu_var true';
end if;

perform public.bilet_musteri_guncelle(v_bilet2, null, null, null, null);
if (select notlar from public.biletler where id = v_bilet2) is not null then
  raise exception 'FAIL 37g: not temizlenemedi';
end if;
perform pg_temp.logout();

raise notice 'PASS 37: müşteri bilgisi ve not normalize ediliyor, liste ücreti sunucudan geliyor';

--  38  Yer düzeni (009): kapasiteden üretilir, küçültmek kapatır ama silmez

perform pg_temp.logout();
update public.biletler
   set park_yeri_id = null
 where durum = 'ACIK' and park_yeri_id is not null;
update public.rezervasyonlar r
   set gecerlilik = tstzrange(timestamptz '1900-01-01 00:00+00' + make_interval(days => s.rn),
                              timestamptz '1900-01-01 01:00+00' + make_interval(days => s.rn))
  from (select x.id, row_number() over (order by x.id)::int as rn
          from public.rezervasyonlar x
         where upper(x.gecerlilik) is null or upper(x.gecerlilik) > now()) s
 where r.id = s.id;
if exists (select 1 from public.biletler where durum = 'ACIK' and park_yeri_id is not null)
   or exists (select 1 from public.rezervasyonlar
               where upper(gecerlilik) is null or upper(gecerlilik) > now()) then
  raise exception 'FAIL 38: fixture — otopark boşaltılamadı (yerde açık bilet ya da güncel rezervasyon kaldı)';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.park_yerleri_uret(3, 1, 1, false);
  raise exception 'FAIL 38a: Personel yer düzeni üretebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

perform pg_temp.login(u_yonetici);

begin
  perform public.park_yerleri_uret(-1, 0, 0, false);
  raise exception 'FAIL 38b: negatif yer sayısı kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.park_yerleri_uret(2001, 0, 0, false);
  raise exception 'FAIL 38b: 2000 üstü yer sayısı kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

v_json := public.park_yerleri_uret(5, 2, 1, false);
select count(*) into v_n from public.park_yerleri
 where is_active
   and kod in ('P-01','P-02','P-03','P-04','P-05','E-01','E-02','R-01');
if v_n <> 8 then raise exception 'FAIL 38c: 8 aktif yer bekleniyordu, % var', v_n; end if;
if (select tip from public.park_yerleri where kod = 'E-01') <> 'ENGELLI' then
  raise exception 'FAIL 38c: E-01 engelli değil';
end if;
if not (select rezerve from public.park_yerleri where kod = 'R-01') then
  raise exception 'FAIL 38c: R-01 rezerve değil';
end if;
if (select rezerve from public.park_yerleri where kod = 'P-01') then
  raise exception 'FAIL 38c: P-01 rezerve işaretlenmiş';
end if;

v_json := public.park_yerleri_uret(5, 2, 1, false);
if (v_json->>'eklenen')::int <> 0
   or (v_json->>'guncellenen')::int <> 0
   or (v_json->>'kapanan')::int <> 0 then
  raise exception 'FAIL 38d: ikinci çalıştırma değişiklik yaptı: %', v_json;
end if;

select id into v_yer from public.park_yerleri where kod = 'P-05';
v_json := public.park_yerleri_uret(3, 2, 1, false);
if (v_json->>'kapanan')::int <> 2 then
  raise exception 'FAIL 38e: 2 yer kapanmalıydı: %', v_json;
end if;
if not exists (select 1 from public.park_yerleri where kod = 'P-05' and not is_active) then
  raise exception 'FAIL 38e: P-05 silinmiş ya da hâlâ aktif';
end if;
v_json := public.park_yerleri_uret(5, 2, 1, false);
if (select id from public.park_yerleri where kod = 'P-05') <> v_yer then
  raise exception 'FAIL 38e: P-05 yeniden yaratılmış, geri açılmamış';
end if;
if (v_json->>'eklenen')::int <> 0 then
  raise exception 'FAIL 38e: geri açmak yerine yeni satır eklendi: %', v_json;
end if;

select public.bilet_ac('34YER005', gen_random_uuid(), 'MOBIL', null, null, v_yer)
  into v_bilet;
v_json := public.park_yerleri_uret(4, 2, 1, false);
if not exists (select 1 from public.park_yerleri where kod = 'P-05' and is_active) then
  raise exception 'FAIL 38f: dolu yer kapatıldı';
end if;
if not (v_json->'atlanan' @> '["P-05"]'::jsonb) then
  raise exception 'FAIL 38f: dolu yer raporlanmadı: %', v_json;
end if;

select id into v_yer from public.park_yerleri where kod = 'P-04';
insert into public.rezervasyonlar (park_yeri_id, plaka, gecerlilik)
values (v_yer, '34REZ38',
        tstzrange(now() + interval '200 days', now() + interval '210 days'));
v_json := public.park_yerleri_uret(3, 2, 1, false);
if not exists (select 1 from public.park_yerleri where kod = 'P-04' and is_active) then
  raise exception 'FAIL 38g: rezervasyonlu yer kapatıldı';
end if;
if not (v_json->'atlanan' @> '["P-04"]'::jsonb) then
  raise exception 'FAIL 38g: rezervasyonlu yer raporlanmadı: %', v_json;
end if;

insert into public.park_yerleri (kod, tip, rezerve) values ('X-38', 'NORMAL', false);
v_json := public.park_yerleri_uret(3, 2, 1, false);
if not exists (select 1 from public.park_yerleri where kod = 'X-38' and is_active) then
  raise exception 'FAIL 38h: düzen dışı yer istenmeden kapatıldı';
end if;
v_json := public.park_yerleri_uret(3, 2, 1, true);
if exists (select 1 from public.park_yerleri where kod = 'X-38' and is_active) then
  raise exception 'FAIL 38h: düzen dışı yer opt-in ile de kapanmadı';
end if;
if not exists (select 1 from public.park_yerleri where kod = 'X-38') then
  raise exception 'FAIL 38h: düzen dışı yer silinmiş';
end if;

if has_function_privilege('authenticated', 'public.yer_mesgul(uuid)', 'execute') then
  raise exception 'FAIL 38i: yer_mesgul istemciye açık';
end if;
perform pg_temp.logout();

raise notice 'PASS 38: yer düzeni kapasiteden üretiliyor; dolu/rezerveli yer kapanmıyor, hiçbiri silinmiyor';

--  39  Park yeri seçimi (010): elle seçilen doğrulanır, kamera kendi bulur

perform pg_temp.login(u_personel);

select count(*) into v_n from public.park_yeri_durumu();
if v_n = 0 then raise exception 'FAIL 39a: personel park yeri durumunu okuyamadı'; end if;
select dolu_plaka into v_txt from public.park_yeri_durumu() where kod = 'P-05';
if v_txt is distinct from '34YER005' then
  raise exception 'FAIL 39a: dolu yerin plakası gelmedi (%)', coalesce(v_txt, 'yok');
end if;
select rezervasyonlu into v_bool from public.park_yeri_durumu() where kod = 'P-04';
if not coalesce(v_bool, false) then
  raise exception 'FAIL 39a: rezervasyonlu yer işaretlenmedi';
end if;
select kod into v_txt from public.park_yeri_durumu() limit 1;
if v_txt <> 'P-01' then
  raise exception 'FAIL 39a: doğal sıra bozuk (ilk sıra: %)', coalesce(v_txt, 'yok');
end if;

if has_function_privilege('authenticated', 'public.yer_listesi()', 'execute') then
  raise exception 'FAIL 39b: yer_listesi istemciye açık';
end if;
if has_function_privilege('authenticated', 'public.bos_park_yeri()', 'execute') then
  raise exception 'FAIL 39b: bos_park_yeri istemciye açık';
end if;
if not has_function_privilege('authenticated', 'public.park_yeri_durumu()', 'execute') then
  raise exception 'FAIL 39b: park_yeri_durumu personele kapalı';
end if;

perform pg_temp.kamera();
select public.bilet_ac('39KAM001', gen_random_uuid(), 'KAMERA', now()) into v_bilet;
if v_bilet is null then raise exception 'FAIL 39c: kamera girişi bilet açmadı'; end if;
select p.kod into v_txt
  from public.biletler b join public.park_yerleri p on p.id = b.park_yeri_id
 where b.id = v_bilet;
if v_txt is distinct from 'P-01' then
  raise exception 'FAIL 39c: kamera girişi ilk boş yere konmadı (%)', coalesce(v_txt, 'yer yok');
end if;

perform pg_temp.login(u_personel);
select id into v_yer from public.park_yerleri where kod = 'P-02';
perform public.bilet_ac('39DOLU02', gen_random_uuid(), 'MOBIL', null, null, v_yer);
select id into v_yer from public.park_yerleri where kod = 'P-03';
perform public.bilet_ac('39DOLU03', gen_random_uuid(), 'MOBIL', null, null, v_yer);

perform pg_temp.logout();
select public.bos_park_yeri() into v_id;
if v_id is not null then
  raise exception 'FAIL 39c: otomatik atama engelli/rezerve/rezervasyonlu yeri seçti (%)',
    (select kod from public.park_yerleri where id = v_id);
end if;

perform pg_temp.kamera();
select public.bilet_ac('39KAM002', gen_random_uuid(), 'KAMERA', now()) into v_bilet2;
if v_bilet2 is null then
  raise exception 'FAIL 39d: otopark doluyken kamera kaydı kaybedildi';
end if;
if (select park_yeri_id from public.biletler where id = v_bilet2) is not null then
  raise exception 'FAIL 39d: boş yer yokken bir yer atandı';
end if;

perform pg_temp.login(u_personel);
select id into v_yer from public.park_yerleri where kod = 'P-01';
v_islem := gen_random_uuid();
begin
  perform public.bilet_ac('39RED001', v_islem, 'MOBIL', null, null, v_yer);
  raise exception 'FAIL 39e: dolu park yerine ikinci araç konuldu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%başka bir araç%' then
    raise exception 'FAIL 39e: beklenmeyen hata: %', sqlerrm;
  end if;
end;
if exists (select 1 from public.biletler where islem_id = v_islem) then
  raise exception 'FAIL 39e: reddedilen girişten bilet kaldı';
end if;

select id into v_yer from public.park_yerleri where kod = 'X-38';
begin
  perform public.bilet_ac('39RED002', gen_random_uuid(), 'MOBIL', null, null, v_yer);
  raise exception 'FAIL 39e: kullanım dışı yere araç konuldu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%kullanım dışı%' then
    raise exception 'FAIL 39e: beklenmeyen hata (pasif yer): %', sqlerrm;
  end if;
end;

begin
  perform public.bilet_ac('39RED003', gen_random_uuid(), 'MOBIL', null, null, gen_random_uuid());
  raise exception 'FAIL 39e: olmayan park yeri kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%bulunamadı%' then
    raise exception 'FAIL 39e: beklenmeyen hata (olmayan yer): %', sqlerrm;
  end if;
end;

select id into v_yer from public.park_yerleri where kod = 'E-01';
v_islem := gen_random_uuid();
select public.bilet_ac('39TEK001', v_islem, 'MOBIL', null, null, v_yer) into v_bilet;
if v_bilet is null then raise exception 'FAIL 39f: engelli yer elle seçilemedi'; end if;
select public.bilet_ac('39TEK001', v_islem, 'MOBIL', null, null, v_yer) into v_bilet2;
if v_bilet2 is distinct from v_bilet then
  raise exception 'FAIL 39f: yerli girişin tekrarı aynı bileti döndürmedi';
end if;
select count(*) into v_n from public.biletler where islem_id = v_islem;
if v_n <> 1 then raise exception 'FAIL 39f: tekrar % bilet üretti', v_n; end if;

if not exists (select 1 from pg_indexes
                where schemaname = 'public' and indexname = 'biletler_acik_yer_ux') then
  raise exception 'FAIL 39g: biletler_acik_yer_ux indeksi yok';
end if;

select id into v_yer from public.park_yerleri where kod = 'R-01';
select public.bilet_ac('39COP001', gen_random_uuid(), 'MOBIL', null, null, v_yer) into v_bilet;
perform pg_temp.login(u_yonetici);
perform public.bilet_sil(v_bilet);
perform pg_temp.login(u_personel);
select public.bilet_ac('39COP002', gen_random_uuid(), 'MOBIL', null, null, v_yer) into v_bilet2;
perform pg_temp.login(u_yonetici);
select id into v_id from public.cop where tablo = 'biletler' and kayit_id = v_bilet;
if v_id is null then raise exception 'FAIL 39h: silinen bilet çöpe düşmedi'; end if;
perform public.cop_geri_al(v_id);
if not exists (select 1 from public.biletler where id = v_bilet) then
  raise exception 'FAIL 39h: bilet park yeri yüzünden geri alınamadı';
end if;
if (select park_yeri_id from public.biletler where id = v_bilet) is not null then
  raise exception 'FAIL 39h: geri alınan bilet dolu yeri geri aldı';
end if;
if (select park_yeri_id from public.biletler where id = v_bilet2) is distinct from v_yer then
  raise exception 'FAIL 39h: yerde duran aracın kaydı bozuldu';
end if;
perform pg_temp.logout();

raise notice 'PASS 39: park yeri elle seçiliyor ve doğrulanıyor, kamera ilk boş yeri alıyor, bir yerde tek araç';

--  40  Aracı başka yere taşı (011)

perform pg_temp.login(u_personel);

select b.id into v_bilet from public.biletler b
 where b.plaka = '39DOLU02' and b.durum = 'ACIK';
select id into v_yer  from public.park_yerleri where kod = 'P-02';
select id into v_id   from public.park_yerleri where kod = 'P-04';
if v_bilet is null or v_yer is null or v_id is null then
  raise exception 'FAIL 40a: kurulum — PASS 39 durumu yok';
end if;

perform public.bilet_yer_degistir(v_bilet, v_id);
if (select park_yeri_id from public.biletler where id = v_bilet) is distinct from v_id then
  raise exception 'FAIL 40a: araç taşınmadı';
end if;
if exists (select 1 from public.biletler
            where park_yeri_id = v_yer and durum = 'ACIK') then
  raise exception 'FAIL 40a: eski yer boşalmadı';
end if;

select b.giris_at into v_ts from public.biletler b where b.id = v_bilet;
if v_ts is null or (select durum from public.biletler where id = v_bilet) <> 'ACIK' then
  raise exception 'FAIL 40a: taşıma bileti bozdu';
end if;

select b.id into v_bilet2 from public.biletler b
 where b.plaka = '39DOLU03' and b.durum = 'ACIK';
begin
  perform public.bilet_yer_degistir(v_bilet2, v_id);
  raise exception 'FAIL 40b: dolu yere taşındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%başka bir araç%' then
    raise exception 'FAIL 40b: beklenmeyen hata: %', sqlerrm;
  end if;
end;

begin
  perform public.bilet_yer_degistir(v_bilet2,
    (select id from public.park_yerleri where kod = 'X-38'));
  raise exception 'FAIL 40c: kullanım dışı yere taşındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%kullanım dışı%' then
    raise exception 'FAIL 40c: beklenmeyen hata: %', sqlerrm;
  end if;
end;

begin
  perform public.bilet_yer_degistir(v_bilet2, gen_random_uuid());
  raise exception 'FAIL 40c: olmayan yere taşındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%bulunamadı%' then
    raise exception 'FAIL 40c: beklenmeyen hata (olmayan yer): %', sqlerrm;
  end if;
end;

perform pg_temp.logout();
select count(*) into v_n from public.audit_log where action = 'bilet_yer_degistir';
perform pg_temp.login(u_personel);
perform public.bilet_yer_degistir(v_bilet, v_id);
if (select park_yeri_id from public.biletler where id = v_bilet) is distinct from v_id then
  raise exception 'FAIL 40d: aynı yere taşıma bileti bozdu';
end if;
perform pg_temp.logout();
select count(*) into v_n2 from public.audit_log where action = 'bilet_yer_degistir';
if v_n2 <> v_n then
  raise exception 'FAIL 40d: yapılmayan taşıma denetim kaydı yazdı';
end if;
if v_n < 1 then
  raise exception 'FAIL 40d: taşıma denetime yazılmadı';
end if;

select b.id into v_bilet2 from public.biletler b where b.durum = 'KAPALI' limit 1;
perform pg_temp.login(u_personel);
if v_bilet2 is null then raise exception 'FAIL 40e: kurulum — kapanmış bilet yok'; end if;
begin
  perform public.bilet_yer_degistir(v_bilet2, v_yer);
  raise exception 'FAIL 40e: kapanmış biletin yeri değiştirildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%kapanmış%' then
    raise exception 'FAIL 40e: beklenmeyen hata: %', sqlerrm;
  end if;
end;

select public.bilet_ac('40YENI01', gen_random_uuid(), 'MOBIL', null, null, v_yer) into v_bilet2;
if v_bilet2 is null then raise exception 'FAIL 40f: boşalan yere giriş yapılamadı'; end if;

perform pg_temp.login(u_pending);
begin
  perform public.bilet_yer_degistir(v_bilet, v_yer);
  raise exception 'FAIL 40g: PENDING kullanıcı araç taşıdı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then
    raise exception 'FAIL 40g: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

raise notice 'PASS 40: araç başka yere taşınıyor; dolu/pasif hedef ve kapanmış bilet reddediliyor';

--  41  İstemci rollerinin EXECUTE yüzeyi (012)

select coalesce(array_agg(distinct p.proname order by p.proname), '{}'::text[])
  into v_liste
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.prokind = 'f'
   and has_function_privilege('anon', p.oid, 'execute');

v_beklenen := array[
  'acik_vardiyam', 'bildirim_yonetici_turu', 'biletler_immutable_guard',
  'handle_new_user', 'is_staff', 'is_yonetici', 'normalize_plaka'];

if exists (select 1 from unnest(v_liste) x where x <> all(v_beklenen)) then
  raise exception 'FAIL 41a: anon fazladan fonksiyon çağırabiliyor: %',
    (select string_agg(x, ', ') from unnest(v_liste) x where x <> all(v_beklenen));
end if;
if exists (select 1 from unnest(v_beklenen) x where x <> all(v_liste)) then
  raise exception 'FAIL 41a: anon''un ihtiyacı olan yetki kapatılmış: %',
    (select string_agg(x, ', ') from unnest(v_beklenen) x where x <> all(v_liste));
end if;

select coalesce(array_agg(distinct p.proname order by p.proname), '{}'::text[])
  into v_liste
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.prokind = 'f'
   and has_function_privilege('service_role', p.oid, 'execute');

v_beklenen := array[
  'bildirim_yonetici_turu', 'bilet_ac', 'biletler_immutable_guard',
  'foto_temizlik_hata', 'foto_temizlik_listesi',
  'handle_new_user', 'kamera_cikis_bildir', 'kamera_eslestir', 'kamera_foto_bagla',
  'kamera_kalp', 'kamera_kalp_bilgi', 'kamera_kalp_cihaz', 'kamera_okuma_bagla', 'kamera_okuma_hatasi',
  'ikinci_okuma_sirasi', 'ikinci_okuma_yaz',
  'kamera_okuma_siniri', 'kamera_okunamadi', 'kamera_reddedildi', 'kamera_tahmin_cikis',
  'kamera_tek_kapi',
  'personel_pin_olustur', 'terminal_personel_listesi', 'terminal_pin_dogrula'];

if exists (select 1 from unnest(v_liste) x where x <> all(v_beklenen)) then
  raise exception 'FAIL 41b: service_role fazladan fonksiyon çağırabiliyor: %',
    (select string_agg(x, ', ') from unnest(v_liste) x where x <> all(v_beklenen));
end if;
if exists (select 1 from unnest(v_beklenen) x where x <> all(v_liste)) then
  raise exception 'FAIL 41b: kameranın/push''un ihtiyacı olan yetki kapatılmış: %',
    (select string_agg(x, ', ') from unnest(v_beklenen) x where x <> all(v_liste));
end if;

foreach v_txt in array array[
  'public.yer_mesgul(uuid)', 'public.yer_listesi()', 'public.bos_park_yeri()',
  'public.vardiya_yeniden_hesapla(uuid)', 'public.cop_yaz()',
  'public.tahsilat_durum_ata()', 'public.kamera_giris_bildirimi()',
  'public.kamera_cikis_bildirimi()',
  'public.run_vardiya_kurtarma()',
  'public.run_vardiya_otomatik_ac()',
  'public.okuma_supheli_mi(uuid, text)',
  'public.plaka_yakin(text, text)',
  'public.foto_temizlik_tetikle()',
  'public.notify_herkes(public.bildirim_tur, text, text, text)',
  'public.istisna_bildirim_gonder()',
  'public.kamera_okunamadi_kapat()',
  'public.kamera_gunluk_sayim(date)',
  'public.kamera_gunluk_rapor(date)'
] loop
  if has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 41c: % istemciye açık', v_txt;
  end if;
end loop;

select coalesce(array_agg(distinct c.relname order by c.relname), '{}'::text[])
  into v_liste
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
 where n.nspname = 'public' and c.relkind in ('r', 'v')
   and (has_table_privilege('anon', c.oid, 'SELECT')
        or has_table_privilege('anon', c.oid, 'INSERT')
        or has_table_privilege('anon', c.oid, 'UPDATE')
        or has_table_privilege('anon', c.oid, 'DELETE'));
if array_length(v_liste, 1) is not null then
  raise exception 'FAIL 41d: anon şu tablolara erişebiliyor: %',
    array_to_string(v_liste, ', ');
end if;

raise notice 'PASS 41: anon ve service_role yalnızca kendilerine ayrılan fonksiyonları çağırabiliyor';

--  42  Sabit ücretli tarife (013)

perform pg_temp.login(u_yonetici);
select public.tarife_guncelle(15, 0, 0, 0, 40000, 'SABIT', 5000) into v_id;

if public.ucret_hesapla(now() - interval '10 minutes', now(), v_id) <> 0 then
  raise exception 'FAIL 42a: ücretsiz süre içinde ücret alındı';
end if;

if public.ucret_hesapla(now() - interval '16 minutes', now(), v_id) <> 5000
   or public.ucret_hesapla(now() - interval '10 hours', now(), v_id) <> 5000
   or public.ucret_hesapla(now() - interval '3 days', now(), v_id) <> 5000 then
  raise exception 'FAIL 42b: sabit tarife süreye göre değişiyor';
end if;

select ilk_saat_kurus + sonraki_saat_kurus + gunluk_tavan_kurus into v_ucret
  from public.tarifeler where id = v_id;
if v_ucret <> 0 then
  raise exception 'FAIL 42c: sabit tarifede saatlik alanlar sıfırlanmadı';
end if;

begin
  perform public.tarife_guncelle(15, 0, 0, 0, 0, 'SABIT', 0);
  raise exception 'FAIL 42d: ücretsiz sabit tarife kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%sıfırdan büyük%' then
    raise exception 'FAIL 42d: beklenmeyen hata: %', sqlerrm;
  end if;
end;

perform public.tarife_guncelle(15, 6000, 3000, 25000, 40000, 'SURELI', 0);
if public.ucret_hesapla(now() - interval '10 hours', now(), v_id) <> 5000 then
  raise exception 'FAIL 42e: eski sabit tarife yeni sürümden etkilendi';
end if;
perform pg_temp.logout();

raise notice 'PASS 42: sabit tarife süreden bağımsız tek ücret alıyor, sürümleme korunuyor';

--  43  Düzenli kasa kaydı (014)

perform pg_temp.login(u_yonetici);
select public.kasa_tekrar_ekle('GIDER', 12345, 5::smallint, 'Kira', 'Aylık kira') into v_id;

select count(*) into v_n from public.kasa_hareketleri
 where tekrar_kural_id = v_id
   and tarih = (now() at time zone 'Europe/Istanbul')::date;
if v_n <> 1 then raise exception 'FAIL 43a: ilk kayıt yazılmadı (%)', v_n; end if;

select next_run into v_ts from public.kasa_tekrar_kurallari where id = v_id;
if v_ts::date <= (now() at time zone 'Europe/Istanbul')::date then
  raise exception 'FAIL 43b: next_run bugün ya da öncesi (%)', v_ts;
end if;

perform pg_temp.logout();
update public.kasa_tekrar_kurallari
   set next_run = (now() at time zone 'Europe/Istanbul')::date
 where id = v_id;
perform public.kasa_tekrar_uygula();
perform public.kasa_tekrar_uygula();
select count(*) into v_n from public.kasa_hareketleri where tekrar_kural_id = v_id;
if v_n <> 1 then
  raise exception 'FAIL 43c: tekrar aynı güne % satır yazdı', v_n;
end if;

update public.kasa_tekrar_kurallari
   set is_active = false, next_run = (now() at time zone 'Europe/Istanbul')::date
 where id = v_id;
perform public.kasa_tekrar_uygula();
select count(*) into v_n2 from public.kasa_hareketleri where tekrar_kural_id = v_id;
if v_n2 <> v_n then raise exception 'FAIL 43d: durdurulmuş kural yazmaya devam etti'; end if;

perform pg_temp.login(u_personel);
select count(*) into v_n from public.kasa_tekrar_kurallari;
if v_n <> 0 then raise exception 'FAIL 43e: personel düzenli kayıtları görüyor'; end if;
begin
  perform public.kasa_tekrar_ekle('GIDER', 500, 5::smallint, null, 'Deneme');
  raise exception 'FAIL 43e: personel düzenli kayıt kurdu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yalnızca Yönetici%' then
    raise exception 'FAIL 43e: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

raise notice 'PASS 43: düzenli kasa kaydı ayda bir kez yazıyor, tekrar koşusu çift kayıt üretmiyor';

--  44  Rapor RPC'leri personele kapalı + yöntem dağılımı (015)

perform pg_temp.login(u_yonetici);
insert into public.kasa_hareketleri (tur, tutar_kurus, aciklama, yontem, tarih)
values ('GIDER', 7000, '44 test gideri', 'NAKIT',
        (now() at time zone 'Europe/Istanbul')::date);

select gider_kurus into v_ucret from public.yontem_ozet(
  (now() at time zone 'Europe/Istanbul')::date,
  (now() at time zone 'Europe/Istanbul')::date) where yontem = 'NAKIT';
if coalesce(v_ucret, 0) < 7000 then
  raise exception 'FAIL 44a: nakit gideri dağılımda görünmüyor (%)', coalesce(v_ucret, 0);
end if;

insert into public.kasa_hareketleri (tur, tutar_kurus, aciklama, tarih)
values ('GIDER', 5000, '44 yöntemsiz', (now() at time zone 'Europe/Istanbul')::date);
select coalesce(sum(gider_kurus), 0) into v_ucret2 from public.yontem_ozet(
  (now() at time zone 'Europe/Istanbul')::date,
  (now() at time zone 'Europe/Istanbul')::date);
if v_ucret2 <> v_ucret then
  raise exception 'FAIL 44b: yöntemsiz satır bir kovaya yazıldı';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.yontem_ozet(current_date, current_date);
  raise exception 'FAIL 44c: personel yöntem dağılımını okudu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then
    raise exception 'FAIL 44c: beklenmeyen hata: %', sqlerrm;
  end if;
end;
begin
  perform public.rapor_ozet(current_date, current_date);
  raise exception 'FAIL 44c: personel rapor özetini okudu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then
    raise exception 'FAIL 44c: beklenmeyen hata (rapor_ozet): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

raise notice 'PASS 44: rapor RPC''leri personele kapalı, yöntem dağılımı doğru kovalıyor';

--  45  Personel ödemeleri (016)

perform pg_temp.login(u_yonetici);
select id into v_id from public.profiles where id = u_personel;
perform public.maas_guncelle(v_id, 3000000);              -- 30.000 TL

select coalesce(sum(tutar_kurus), 0) into v_ucret
  from public.kasa_hareketleri where kategori = 'Personel';
perform public.maas_ode(v_id, 'NAKIT');
select coalesce(sum(tutar_kurus), 0) into v_ucret2
  from public.kasa_hareketleri where kategori = 'Personel';
if v_ucret2 - v_ucret <> 3000000 then
  raise exception 'FAIL 45a: borçsuz maaş % çıktı', v_ucret2 - v_ucret;
end if;

perform public.avans_ver(v_id, 1500000, 'NAKIT');
select borc_kurus into v_n from public.personel_ozet(v_id);
if v_n <> 1500000 then raise exception 'FAIL 45b: borç % (1500000 bekleniyor)', v_n; end if;

select coalesce(sum(tutar_kurus), 0) into v_ucret
  from public.kasa_hareketleri where kategori = 'Personel';
perform public.maas_ode(v_id, 'NAKIT');
select coalesce(sum(tutar_kurus), 0) into v_ucret2
  from public.kasa_hareketleri where kategori = 'Personel';
if v_ucret2 - v_ucret <> 1500000 then
  raise exception 'FAIL 45b: avanslı maaş % çıktı (1500000 bekleniyor)', v_ucret2 - v_ucret;
end if;
select borc_kurus into v_n from public.personel_ozet(v_id);
if v_n <> 0 then raise exception 'FAIL 45b: borç kapanmadı (%)', v_n; end if;

perform public.avans_ver(v_id, 4000000, 'NAKIT');          -- 40.000 > 30.000
select coalesce(sum(tutar_kurus), 0) into v_ucret
  from public.kasa_hareketleri where kategori = 'Personel';
perform public.maas_ode(v_id, 'NAKIT');
select coalesce(sum(tutar_kurus), 0) into v_ucret2
  from public.kasa_hareketleri where kategori = 'Personel';
if v_ucret2 <> v_ucret then
  raise exception 'FAIL 45c: net sıfır maaş kasadan para çıkardı (%)', v_ucret2 - v_ucret;
end if;
if not exists (select 1 from public.kasa_hareketleri
                where personel_id = v_id and tutar_kurus = 0) then
  raise exception 'FAIL 45c: sıfır tutarlı maaş satırı kasada görünmüyor';
end if;
select borc_kurus into v_n from public.personel_ozet(v_id);
if v_n <> 1000000 then raise exception 'FAIL 45c: devreden borç % (1000000)', v_n; end if;

select borc_kurus into v_n from public.personel_ozet(v_id);
perform public.prim_ver(v_id, 500000, 'NAKIT');
select borc_kurus into v_n2 from public.personel_ozet(v_id);
if v_n2 <> v_n then raise exception 'FAIL 45d: prim borcu değiştirdi'; end if;

if extract(day from (now() at time zone 'Europe/Istanbul')) <= 28 then
  perform public.maas_guncelle(v_id, 3000000,
    extract(day from (now() at time zone 'Europe/Istanbul'))::smallint, 'NAKIT');
  select count(*) into v_n from public.personel_odemeler
   where profile_id = v_id and tur = 'MAAS';
  perform pg_temp.logout();
  perform public.maas_otomatik();
  perform public.maas_otomatik();
  select count(*) into v_n2 from public.personel_odemeler
   where profile_id = v_id and tur = 'MAAS';
  if v_n2 <> v_n then
    raise exception 'FAIL 45f: gece işi aynı ay % fazladan maaş yazdı', v_n2 - v_n;
  end if;

  delete from public.personel_odemeler where profile_id = v_id and tur = 'MAAS';
  perform public.maas_otomatik();
  if not exists (select 1 from public.personel_odemeler
                  where profile_id = v_id and tur = 'MAAS') then
    raise exception 'FAIL 45f: gece işi vadesi gelen maaşı ödemedi';
  end if;
else
  perform public.maas_guncelle(v_id, 3000000, 28::smallint, 'NAKIT');
  perform pg_temp.logout();
  delete from public.personel_odemeler where profile_id = v_id and tur = 'MAAS';
  perform public.maas_otomatik();
  if exists (select 1 from public.personel_odemeler
              where profile_id = v_id and tur = 'MAAS') then
    raise exception 'FAIL 45f: gece işi ayın 29–31''inde maaş ödedi';
  end if;
  raise notice '     (45f: bugün ayın %''i — ödeme günü 28 ile sınırlı; "vadesi geleni öder" kısmı ayın 1–28''inde sınanır)',
    extract(day from (now() at time zone 'Europe/Istanbul'));
end if;

perform pg_temp.login(u_yonetici);
perform public.maas_guncelle(v_id, 3000000, null, null);
if (select o.odeme_gunu from public.personel_ozet(v_id) o) is not null then
  raise exception 'FAIL 45f: otomatik ödeme kapatılamadı';
end if;

perform pg_temp.login(u_personel);
select count(*) into v_n from public.personel_odemeler;
if v_n <> 0 then raise exception 'FAIL 45e: personel ödeme defterini görüyor'; end if;
begin
  perform public.avans_ver(u_personel, 100, 'NAKIT');
  raise exception 'FAIL 45e: personel kendine avans verdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yalnızca Yönetici%' then
    raise exception 'FAIL 45e: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

raise notice 'PASS 45: maaş avans borcunu düşerek ödeniyor, kalan borç devrediyor, prim düşülmüyor';

--  46. TAHSİLAT ONAYI
v_gun := (now() at time zone 'Europe/Istanbul')::date;
perform pg_temp.login(u_yonetici);

if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;

select ciro_kurus into v_bigint from public.rapor_ozet(v_gun, v_gun);
select public.bilet_ac('34ONAY01', gen_random_uuid()) into v_bilet;
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '3 hours' where id = v_bilet;
perform pg_temp.login(u_yonetici);
select b.tahsil_kurus into v_ucret
  from public.bilet_kapat(v_bilet, 'NAKIT', null, null, null, 'MOBIL') b;
if v_ucret <= 0 then
  raise exception 'FAIL 46a: ücretsiz bilet — onay testi ölçtüğünü ölçemez';
end if;

select id into v_id from public.tahsilatlar
 where bilet_id = v_bilet and iptal_of is null;
if (select durum from public.tahsilatlar where id = v_id) <> 'BEKLIYOR' then
  raise exception 'FAIL 46a: tahsilat BEKLIYOR doğmadı';
end if;
if (select ciro_kurus from public.rapor_ozet(v_gun, v_gun)) <> v_bigint then
  raise exception 'FAIL 46a: onaysız tahsilat ciroya girdi';
end if;

select toplam_kurus into v_bigint2 from public.vardiya_ozetim();
if v_bigint2 < v_ucret then
  raise exception 'FAIL 46g: bekleyen tahsilat vardiya özetinden düştü';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.tahsilat_onayla(array[v_id]);
  raise exception 'FAIL 46b: personel tahsilat onayladı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yalnızca Yönetici%' then
    raise exception 'FAIL 46b: beklenmeyen hata: %', sqlerrm;
  end if;
end;
begin
  perform public.tahsilat_reddet(array[v_id], 'olmaz');
  raise exception 'FAIL 46b: personel tahsilat reddetti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yalnızca Yönetici%' then
    raise exception 'FAIL 46b: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.login(u_yonetici);

if public.tahsilat_onayla(array[v_id]) <> 1 then
  raise exception 'FAIL 46c: onay 1 satır bildirmedi';
end if;
if (select ciro_kurus from public.rapor_ozet(v_gun, v_gun)) <> v_bigint + v_ucret then
  raise exception 'FAIL 46c: onaylanan tahsilat ciroya yansımadı';
end if;
if public.tahsilat_onayla(array[v_id]) <> 0 then
  raise exception 'FAIL 46c: karara bağlanmış tahsilat yeniden onaylandı';
end if;
if (select ciro_kurus from public.rapor_ozet(v_gun, v_gun)) <> v_bigint + v_ucret then
  raise exception 'FAIL 46c: ikinci onay ciroyu iki kez saydı';
end if;

select public.bilet_ac('34ONAY02', gen_random_uuid()) into v_bilet2;
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '3 hours' where id = v_bilet2;
perform pg_temp.login(u_yonetici);
perform public.bilet_kapat(v_bilet2, 'NAKIT', null, null, null, 'MOBIL');
select id into v_id2 from public.tahsilatlar
 where bilet_id = v_bilet2 and iptal_of is null;
if public.tahsilat_reddet(array[v_id2], 'Kasada karşılığı yok') <> 1 then
  raise exception 'FAIL 46d: ret 1 satır bildirmedi';
end if;
if (select ciro_kurus from public.rapor_ozet(v_gun, v_gun)) <> v_bigint + v_ucret then
  raise exception 'FAIL 46d: reddedilen tahsilat ciroyu oynattı';
end if;
select onay_notu into v_txt from public.tahsilatlar where id = v_id2;
if v_txt <> 'Kasada karşılığı yok' then
  raise exception 'FAIL 46d: ret sebebi kaydedilmedi';
end if;

perform public.bilet_iptal(v_bilet, 'Test iptali');
if (select durum from public.tahsilatlar where iptal_of = v_id) <> 'ONAYLANDI' then
  raise exception 'FAIL 46e: onaylı tahsilatın ters kaydı onaylı doğmadı';
end if;
if (select ciro_kurus from public.rapor_ozet(v_gun, v_gun)) <> v_bigint then
  raise exception 'FAIL 46e: iptalden sonra ciro başa dönmedi';
end if;

select adet into v_n from public.onay_ozet();
select public.bilet_ac('34ONAY03', gen_random_uuid()) into v_bilet2;
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '3 hours' where id = v_bilet2;
perform pg_temp.login(u_yonetici);
perform public.bilet_kapat(v_bilet2, 'NAKIT', null, null, null, 'MOBIL');
select id into v_id2 from public.tahsilatlar
 where bilet_id = v_bilet2 and iptal_of is null;
perform public.bilet_iptal(v_bilet2, 'Test iptali 2');
if (select durum from public.tahsilatlar where id = v_id2) <> 'REDDEDILDI'
   or (select durum from public.tahsilatlar where iptal_of = v_id2) <> 'REDDEDILDI' then
  raise exception 'FAIL 46f: onaysız tahsilatın iptali kuyrukta kaldı';
end if;
select adet into v_n2 from public.onay_ozet();
if v_n2 <> v_n then
  raise exception 'FAIL 46f: iptal edilmiş çift onay kuyruğunu şişirdi';
end if;

select count(*) into v_n from public.rapor_gunluk(v_gun - 30, v_gun);
if v_n <> 31 then
  raise exception 'FAIL 46h: rapor_gunluk 31 gün yerine % gün döndü', v_n;
end if;

perform pg_temp.login(u_personel);
begin
  perform * from public.onay_listesi('BEKLIYOR');
  raise exception 'FAIL 46i: personel onay listesini okudu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then
    raise exception 'FAIL 46i: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, durum)
values ('BILET', null, 1234, 'NAKIT', null) returning id into v_id2;
if (select durum from public.tahsilatlar where id = v_id2) <> 'ONAYLANDI' then
  raise exception 'FAIL 46j: geri alınan eski tahsilat onaylı doğmadı';
end if;

raise notice 'PASS 46: tahsilat onayı — ciro yalnızca onaylananı sayar, vardiya sayımı hepsini';

--  47. MAAŞ KOLONLARI İSTEMCİYE KAPALI
if has_column_privilege('authenticated', 'public.profiles', 'maas_kurus', 'SELECT')
   or has_column_privilege('authenticated', 'public.profiles', 'odeme_gunu', 'SELECT')
   or has_column_privilege('authenticated', 'public.profiles', 'maas_yontemi', 'SELECT') then
  raise exception 'FAIL 47a: personel herkesin maaşını okuyabiliyor';
end if;

if not has_column_privilege('authenticated', 'public.profiles', 'ad_soyad', 'SELECT')
   or not has_column_privilege('authenticated', 'public.profiles', 'rol', 'SELECT')
   or not has_column_privilege('authenticated', 'public.profiles', 'durum', 'SELECT') then
  raise exception 'FAIL 47b: kimlik kolonları da kapanmış';
end if;

perform pg_temp.login(u_yonetici);
select count(*) into v_n from public.personel_listesi();
if v_n = 0 then raise exception 'FAIL 47c: personel listesi boş döndü'; end if;

perform pg_temp.login(u_personel);
begin
  perform * from public.personel_listesi();
  raise exception 'FAIL 47d: personel maaş listesini okudu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then
    raise exception 'FAIL 47d: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

raise notice 'PASS 47: maaş kolonları istemciye kapalı, liste yalnızca Yöneticiye açık';

begin
  update public.otopark_ayarlari set foto_saklama_gun = 0 where id = 1;
  raise exception 'FAIL 48a: saklama süresi 0 kabul edildi';
exception when check_violation then null;
end;

begin
  update public.otopark_ayarlari set foto_saklama_gun = 31 where id = 1;
  raise exception 'FAIL 48b: saklama süresi 31 kabul edildi';
exception when check_violation then null;
end;

update public.otopark_ayarlari set foto_saklama_gun = 30 where id = 1;
if (select foto_saklama_gun from public.otopark_ayarlari where id = 1) <> 30 then
  raise exception 'FAIL 48c: aralık içindeki değer yazılamadı';
end if;

raise notice 'PASS 48: fotoğraf saklama süresi 1-30 gün ile sınırlı';

update public.vardiyalar
   set kapanis_at = now(), kapanis_kaynak = 'ELLE'
 where kapanis_at is null;

update public.otopark_ayarlari set vardiya_esik_saat = 16 where id = 1;

insert into public.vardiyalar (personel_id, acilis_at, acilis_nakit_kurus)
values (u_personel2, now() - interval '30 hours', 5000)
returning id into v_vardiya;

perform pg_temp.login(u_personel);
begin
  perform * from public.vardiya_zorla_kapat(v_vardiya, null, null);
  raise exception 'FAIL 49a: Personel başkasının vardiyasını kapattı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yalnızca Yönetici%' then
    raise exception 'FAIL 49a: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform public.run_vardiya_kurtarma();

if not exists (select 1 from public.vardiyalar
                where id = v_vardiya
                  and kapanis_at is not null
                  and kapanis_kaynak = 'OTOMATIK'
                  and sayilan_nakit_kurus is null
                  and fark_kurus is null) then
  raise exception 'FAIL 49b: açık kalan vardiya otomatik kapatılmadı ya da sayım uyduruldu';
end if;

if (select beklenen_nakit_kurus from public.vardiyalar where id = v_vardiya) <> 5000 then
  raise exception 'FAIL 49c: otomatik kapanışta beklenen nakit yanlış';
end if;

select count(*) into v_n from public.notifications
 where tur = 'VARDIYA_ACIK' and profile_id = u_yonetici;
if v_n = 0 then
  raise exception 'FAIL 49d: otomatik kapanış Yöneticiye bildirilmedi';
end if;

begin
  update public.vardiyalar set sayilan_nakit_kurus = 5000 where id = v_vardiya;
  raise exception 'FAIL 49e: otomatik kapanışa sayım yazılabildi';
exception when check_violation then null;
end;

v_eski_vardiya := v_vardiya;   -- (h) otomatik kapanan satıra geri dönecek

insert into public.vardiyalar (personel_id, acilis_at, acilis_nakit_kurus)
values (u_personel2, now() - interval '2 hours', 5000)
returning id into v_vardiya;

perform pg_temp.login(u_yonetici);
perform * from public.vardiya_zorla_kapat(v_vardiya, 7000, 'sayıldı');
perform pg_temp.logout();

if not exists (select 1 from public.vardiyalar
                where id = v_vardiya and kapanis_kaynak = 'YONETICI'
                  and sayilan_nakit_kurus = 7000 and fark_kurus = 2000) then
  raise exception 'FAIL 49f: Yönetici kapanışında fark yanlış';
end if;

if has_function_privilege('authenticated', 'public.run_vardiya_kurtarma()', 'execute')
   or has_function_privilege('anon', 'public.run_vardiya_kurtarma()', 'execute') then
  raise exception 'FAIL 49g: kurtarma işi istemciye açık';
end if;

update public.vardiyalar
   set beklenen_nakit_kurus = 999
 where id = v_eski_vardiya;
perform public.vardiya_yeniden_hesapla(v_eski_vardiya);
if (select fark_kurus from public.vardiyalar where id = v_eski_vardiya) is not null then
  raise exception 'FAIL 49h: sayılmamış vardiyaya yeniden hesapla fark uydurdu';
end if;
if (select beklenen_nakit_kurus from public.vardiyalar where id = v_eski_vardiya) <> 5000 then
  raise exception 'FAIL 49h: yeniden hesap beklenen nakdi düzeltmedi';
end if;

raise notice 'PASS 49: açık kalan vardiya kurtarılıyor, uydurma sayım engelleniyor';

perform pg_temp.login(u_yonetici);

perform public.maas_guncelle(u_personel2, 500000, 5::smallint, null);
select o.maas_yontemi::text into v_txt from public.personel_ozet(u_personel2) o;
if v_txt is distinct from 'NAKIT' then
  raise exception 'FAIL 50a: otomatik maaş yöntemsiz kaldı';
end if;

perform public.maas_guncelle(u_personel2, 500000, null, null);
select o.maas_yontemi::text, o.odeme_gunu into v_txt, v_n
  from public.personel_ozet(u_personel2) o;
if v_n is not null or v_txt is not null then
  raise exception 'FAIL 50b: otomatik ödeme kapatılamadı';
end if;

select public.kasa_tekrar_ekle('GIDER'::public.kasa_tur, 25000, 7::smallint,
                               'test', 'yöntemsiz kural', null, true) into v_id;
if (select yontem from public.kasa_tekrar_kurallari where id = v_id)
     is distinct from 'NAKIT' then
  raise exception 'FAIL 50c: düzenli kayıt kuralı yöntemsiz kuruldu';
end if;
if (select yontem from public.kasa_hareketleri where tekrar_kural_id = v_id)
     is distinct from 'NAKIT' then
  raise exception 'FAIL 50c: kuralın ilk kaydı yöntemsiz yazıldı';
end if;
perform pg_temp.logout();

begin
  update public.profiles set odeme_gunu = 5, maas_yontemi = null where id = u_personel2;
  raise exception 'FAIL 50d: yöntemsiz otomatik ödeme günü yazılabildi';
exception when check_violation then null;
end;

if exists (select 1 from information_schema.columns
            where table_schema = 'public' and table_name = 'kasa_tekrar_kurallari'
              and column_name = 'yontem' and is_nullable = 'YES') then
  raise exception 'FAIL 50e: kural yöntemi hâlâ NULL olabiliyor';
end if;

raise notice 'PASS 50: otomatik ödemeler yöntemsiz doğamıyor';

perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
select public.acik_vardiyam() into v_vardiya;

select public.bilet_ac('34BORC01', gen_random_uuid()) into v_bilet;
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '3 hours' where id = v_bilet;
perform pg_temp.login(u_personel);

begin
  perform * from public.bilet_kapat(v_bilet, 'NAKIT', null, null, null, 'MOBIL', false);
  raise exception 'FAIL 51a: ödemesiz çıkışta ödeme yöntemi kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Ödemesiz çıkışta%' then
    raise exception 'FAIL 51a: beklenmeyen hata: %', sqlerrm;
  end if;
end;

perform * from public.bilet_kapat(v_bilet, null, null, null, null, 'MOBIL', false);

select b.ucret_kurus, b.tahsil_kurus into v_ucret, v_ucret2
  from public.biletler b where b.id = v_bilet;
if v_ucret <= 0 then raise exception 'FAIL 51b: kurulum — ücret sıfır çıktı'; end if;
if v_ucret2 <> 0 then raise exception 'FAIL 51b: ödemesiz çıkışta para tahsil edildi'; end if;
if (select durum from public.biletler where id = v_bilet) <> 'KAPALI' then
  raise exception 'FAIL 51b: bilet kapanmadı';
end if;
select count(*) into v_n from public.tahsilatlar where bilet_id = v_bilet;
if v_n <> 0 then
  raise exception 'FAIL 51b: ödemesiz çıkış ciroya giren bir tahsilat yazdı';
end if;

select public.bilet_tahsil(v_bilet, 'NAKIT') into v_n;
if v_n <> v_ucret then raise exception 'FAIL 51c: yanlış tutar tahsil edildi'; end if;
if (select tahsil_kurus from public.biletler where id = v_bilet) <> v_ucret then
  raise exception 'FAIL 51c: bilet tahsil edilmiş görünmüyor';
end if;
select count(*) into v_n from public.tahsilatlar
 where bilet_id = v_bilet and durum = 'BEKLIYOR' and yontem = 'NAKIT';
if v_n <> 1 then raise exception 'FAIL 51c: tahsilat satırı doğmadı'; end if;

if (select kapatan_vardiya_id from public.biletler where id = v_bilet)
     is distinct from v_vardiya then
  raise exception 'FAIL 51c: sonradan tahsil çıkışın vardiyasını değiştirdi';
end if;

begin
  perform public.bilet_tahsil(v_bilet, 'NAKIT');
  raise exception 'FAIL 51d: aynı bilet iki kez tahsil edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten alınmış%' then
    raise exception 'FAIL 51d: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

begin
  perform set_config('app.bilet_tahsil', v_bilet::text, true);
  update public.biletler set tahsil_kurus = v_ucret - 1 where id = v_bilet;
  perform set_config('app.bilet_tahsil', '', true);
  raise exception 'FAIL 51e: kısmi tahsilat yazılabildi';
exception
  when check_violation then perform set_config('app.bilet_tahsil', '', true);
  when others then
    perform set_config('app.bilet_tahsil', '', true);
    raise;
end;

begin
  update public.biletler set plaka = '34HILE99' where id = v_bilet;
  raise exception 'FAIL 51f: kapanmış biletin plakası değiştirilebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Kapanmış bilet değiştirilemez%' then
    raise exception 'FAIL 51f: beklenmeyen hata: %', sqlerrm;
  end if;
end;

begin
  perform set_config('app.bilet_tahsil', v_bilet::text, true);
  update public.biletler set ucret_kurus = ucret_kurus + 1000 where id = v_bilet;
  perform set_config('app.bilet_tahsil', '', true);
  raise exception 'FAIL 51f: tahsil bayrağı ücreti de değiştirmeye izin verdi';
exception when others then
  perform set_config('app.bilet_tahsil', '', true);
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Kapanmış bilet değiştirilemez%' then
    raise exception 'FAIL 51f: beklenmeyen hata: %', sqlerrm;
  end if;
end;

raise notice 'PASS 51: ödemesiz çıkış borç bırakıyor, sonradan tahsil bir kez çalışıyor';

perform pg_temp.login(u_yonetici);
select public.bilet_ac('34RED001', gen_random_uuid()) into v_bilet;
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '3 hours' where id = v_bilet;

perform pg_temp.login(u_yonetici);
perform * from public.bilet_kapat(v_bilet, 'NAKIT');
select b.ucret_kurus into v_ucret from public.biletler b where b.id = v_bilet;
if v_ucret <= 0 then raise exception 'FAIL 52: kurulum — ücret sıfır çıktı'; end if;

select t.id into v_id2 from public.tahsilatlar t
 where t.bilet_id = v_bilet and t.durum = 'BEKLIYOR';
if v_id2 is null then raise exception 'FAIL 52: kurulum — tahsilat doğmadı'; end if;

if public.tahsilat_reddet(array[v_id2], 'test') <> 1 then
  raise exception 'FAIL 52a: red uygulanmadı';
end if;
if (select tahsil_kurus from public.biletler where id = v_bilet) <> 0
   or (select odeme_yontemi from public.biletler where id = v_bilet) is not null then
  raise exception 'FAIL 52a: reddedilen tahsilat bileti hâlâ ödenmiş gösteriyor';
end if;
if (select durum from public.tahsilatlar where id = v_id2) <> 'REDDEDILDI' then
  raise exception 'FAIL 52a: tahsilat reddedilmedi';
end if;
perform pg_temp.logout();

perform pg_temp.logout();
update public.vardiyalar
   set kapanis_at = now(), kapanis_kaynak = 'ELLE'
 where kapanis_at is null;

perform pg_temp.login(u_personel);
perform public.vardiya_ac(0);
begin
  perform public.bilet_tahsil(v_bilet, 'NAKIT');
  raise exception 'FAIL 52b: Personel başka vardiyanın biletini tahsil etti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%yetkiniz yok%' then
    raise exception 'FAIL 52b: beklenmeyen hata: %', sqlerrm;
  end if;
end;

perform public.vardiya_kapat(0, null);
perform pg_temp.login(u_yonetici);
perform public.vardiya_kapatma_onayla(public.acik_vardiyam());
perform pg_temp.login(u_personel);
if public.acik_vardiyam() is not null then
  raise exception 'FAIL 52b2: kurulum — vardiya kapanmadı';
end if;
begin
  perform public.bilet_tahsil(v_bilet, 'NAKIT');
  raise exception 'FAIL 52b2: vardiyası olmayan personel bilet tahsil etti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%yetkiniz yok%' then
    raise exception 'FAIL 52b2: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
if public.bilet_tahsil(v_bilet, 'NAKIT') <> v_ucret then
  raise exception 'FAIL 52c: reddedilen bilet yeniden tahsil edilemedi';
end if;
if (select tahsil_kurus from public.biletler where id = v_bilet) <> v_ucret then
  raise exception 'FAIL 52c: yeniden tahsil bilete yazılmadı';
end if;
perform pg_temp.logout();

raise notice 'PASS 52: red bileti borçlu bırakıyor ve yeniden tahsil edilebiliyor';

perform pg_temp.logout();
insert into public.plaka_okuma_log (saglayici, guven, onerilen)
values ('claude-haiku-4-5', 0.78, '34SUP001') returning id into v_id2;

perform pg_temp.login(u_yonetici);
select public.bilet_ac('34SUP001', gen_random_uuid()) into v_bilet;

if not public.bilet_okuma_bagla(v_bilet, v_id2, '34SUP001') then
  raise exception 'FAIL 53a: düşük güvenli okuma şüpheli işaretlenmedi';
end if;
if not (select b.plaka_supheli from public.biletler b where b.id = v_bilet) then
  raise exception 'FAIL 53a: bayrak bilete yazılmadı';
end if;
if (select l.kabul_edilen from public.plaka_okuma_log l where l.id = v_id2) <> '34SUP001' then
  raise exception 'FAIL 53a: doğruluk kaydı yazılmadı';
end if;

if not exists (select 1 from public.acik_bilet_ara('34SUP001') x
                where x.id = v_bilet and x.plaka_supheli) then
  raise exception 'FAIL 53b: acik_bilet_ara şüpheyi göstermiyor';
end if;

perform public.bilet_plaka_dogrula(v_bilet);
if (select b.plaka_supheli from public.biletler b where b.id = v_bilet) then
  raise exception 'FAIL 53c: doğrulama bayrağı kaldırmadı';
end if;
perform pg_temp.logout();

insert into public.plaka_okuma_log (saglayici, guven, onerilen)
values ('claude-haiku-4-5', 0.78, '34SUP009') returning id into v_id2;
perform pg_temp.login(u_yonetici);
select public.bilet_ac('34SUP002', gen_random_uuid()) into v_bilet;
if public.bilet_okuma_bagla(v_bilet, v_id2, '34SUP002') then
  raise exception 'FAIL 53d: operatörün düzelttiği plaka şüpheli sayıldı';
end if;
perform pg_temp.logout();

insert into public.plaka_okuma_log (saglayici, guven, onerilen)
values ('claude-haiku-4-5', 0.97, '34SUP003') returning id into v_id2;
perform pg_temp.login(u_yonetici);
select public.bilet_ac('34SUP003', gen_random_uuid()) into v_bilet;
if public.bilet_okuma_bagla(v_bilet, v_id2, '34SUP003') then
  raise exception 'FAIL 53e: yüksek güvenli okuma şüpheli sayıldı';
end if;

begin
  perform public.bilet_plaka_duzelt(v_bilet, '34SUP002');
  raise exception 'FAIL 53f: içeride bulunan bir plakaya düzeltmeye izin verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten açık bir bilet%' then
    raise exception 'FAIL 53f: beklenmeyen hata: %', sqlerrm;
  end if;
end;

if public.bilet_plaka_duzelt(v_bilet, '34 sup 777') <> '34SUP777' then
  raise exception 'FAIL 53f: plaka düzeltilmedi ya da normalize edilmedi';
end if;
if (select b.plaka from public.biletler b where b.id = v_bilet) <> '34SUP777' then
  raise exception 'FAIL 53f: düzeltme bilete yazılmadı';
end if;
perform pg_temp.logout();

insert into public.plaka_okuma_log (saglayici, guven, onerilen)
values ('claude-haiku-4-5', 0.60, '34SUP004') returning id into v_id2;
perform pg_temp.login(u_yonetici);
select public.bilet_ac('34SUP004', gen_random_uuid()) into v_bilet;
if public.bilet_okuma_bagla(v_bilet, v_id2, '34SUP004') then
  raise exception 'FAIL 53g: bastırılmış okuma şüpheli sayıldı';
end if;
if (select b.plaka_supheli from public.biletler b where b.id = v_bilet) then
  raise exception 'FAIL 53g: bastırılmış okuma bilete bayrak yazdı';
end if;
perform pg_temp.logout();

insert into public.plaka_okuma_log (saglayici, guven, onerilen)
values ('claude-haiku-4-5', 0.80, '34SUP005') returning id into v_id2;
perform pg_temp.login(u_yonetici);
select public.bilet_ac('34SUP005', gen_random_uuid()) into v_bilet;
perform pg_temp.logout();

if not public.kamera_okuma_bagla(v_bilet, v_id2) then
  raise exception 'FAIL 53h: kamera bileti şüpheli işaretlenmedi';
end if;
if not (select b.plaka_supheli from public.biletler b where b.id = v_bilet) then
  raise exception 'FAIL 53h: kamera bayrağı bilete yazılmadı';
end if;
if (select l.kabul_edilen from public.plaka_okuma_log l where l.id = v_id2) is not null then
  raise exception 'FAIL 53h: kamera yolu kabul_edilen yazdı';
end if;

if has_function_privilege('authenticated', 'public.kamera_okuma_bagla(uuid, uuid)', 'execute')
   or has_function_privilege('anon', 'public.kamera_okuma_bagla(uuid, uuid)', 'execute') then
  raise exception 'FAIL 53i: kamera_okuma_bagla istemciye açık';
end if;

raise notice 'PASS 53: düşük güvenli okuma işaretleniyor, doğrulanıyor ve düzeltiliyor';

--  54  Vardiya kasaya ait, kişiye değil (030)

perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
select public.acik_vardiyam() into v_vardiya;
select public.bilet_ac('34ORT001', gen_random_uuid()) into v_bilet;
perform pg_temp.logout();

perform pg_temp.login(u_personel2);
if public.acik_vardiyam() is distinct from v_vardiya then
  raise exception 'FAIL 54a: vardiya hâlâ kişiye özel';
end if;

begin
  perform public.vardiya_ac(0);
  raise exception 'FAIL 54b: kasada ikinci vardiya açılabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

perform public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and kapatan_vardiya_id = v_vardiya) then
  raise exception 'FAIL 54c: başka personelin kapattığı bilet vardiyaya bağlanmadı';
end if;

perform pg_temp.login(u_pending);
if public.acik_vardiyam() is not null then
  raise exception 'FAIL 54d: acik_vardiyam bekleyen kullanıcıya vardiya döndürdü';
end if;
select count(*) into v_n from public.tahsilatlar;
if v_n <> 0 then
  raise exception 'FAIL 54d: bekleyen kullanıcı tahsilatları görüyor (%)', v_n;
end if;
select count(*) into v_n from public.vardiyalar;
if v_n <> 0 then
  raise exception 'FAIL 54d: bekleyen kullanıcı vardiyaları görüyor (%)', v_n;
end if;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
if not exists (select 1 from public.vardiyalar where id = v_vardiya) then
  raise exception 'FAIL 54e: personel açık vardiyayı göremiyor';
end if;
perform public.vardiya_kapat(0, null);
if not exists (select 1 from public.vardiyalar
                where id = v_vardiya and kapanis_at is null) then
  raise exception 'FAIL 54e: personelin isteği vardiyayı doğrudan kapattı';
end if;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
perform public.vardiya_kapatma_onayla(v_vardiya);
perform pg_temp.logout();

perform pg_temp.login(u_personel);
if exists (select 1 from public.vardiyalar where id = v_vardiya) then
  raise exception 'FAIL 54e: personel kapanmış vardiyayı hâlâ görüyor';
end if;
perform pg_temp.logout();

select kapatan_id into v_id from public.vardiyalar where id = v_vardiya;
if v_id is distinct from u_personel then
  raise exception 'FAIL 54f: sayan kişi kapatan_id''ye yazılmadı';
end if;

begin
  insert into public.vardiyalar (personel_id, otomatik_acildi) values (null, false);
  raise exception 'FAIL 54g: açanı olmayan elle vardiya yazılabildi';
exception when check_violation then null;
end;
insert into public.vardiyalar (personel_id, otomatik_acildi) values (null, true)
  returning id into v_id;
delete from public.vardiyalar where id = v_id;

raise notice 'PASS 54: vardiya kasaya ait — ortak, tek, ve rolsüz kullanıcıya kapalı';

--  55  Kaydı kim açtı: liste satırı da taşımalı (031)

perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
select public.bilet_ac('34KIM001', gen_random_uuid()) into v_bilet;
select a.giris_by, a.giris_kaynak::text into v_id, v_txt
  from public.acik_bilet_ara('34KIM001') a where a.id = v_bilet;
if v_id is distinct from u_personel then
  raise exception 'FAIL 55: acik_bilet_ara girişi yapanı döndürmedi';
end if;
if v_txt is distinct from 'MOBIL' then
  raise exception 'FAIL 55: acik_bilet_ara kaynağı döndürmedi (%)', v_txt;
end if;
perform pg_temp.logout();

raise notice 'PASS 55: açık bilet listesi girişi yapanı ve kaynağı taşıyor';

--  56  Vardiya kapatma onayı (035)

update public.vardiyalar
   set kapanis_at           = now(),
       kapanis_kaynak       = 'ELLE',
       kapatma_talebi_at    = null,
       kapatma_talebi_by    = null,
       talep_sayilan_kurus  = null,
       talep_beklenen_kurus = null,
       talep_notlar         = null
 where kapanis_at is null;

perform pg_temp.login(u_personel);
select public.vardiya_ac(0) into v_vardiya;

select v.kapandi into v_bool from public.vardiya_kapat(12345, 'ilk sayım') v;
if v_bool then
  raise exception 'FAIL 56a: personelin sayımı vardiyayı doğrudan kapattı';
end if;
if not exists (select 1 from public.vardiyalar
                where id = v_vardiya and kapanis_at is null) then
  raise exception 'FAIL 56a: istek sırasında vardiya kapandı';
end if;
select kapatma_talebi_by, talep_sayilan_kurus into v_id, v_n
  from public.vardiyalar where id = v_vardiya;
if v_id is distinct from u_personel or v_n is distinct from 12345 then
  raise exception 'FAIL 56a: kapatma isteği yazılmadı (% / %)', v_id, v_n;
end if;

begin
  perform public.vardiya_kapatma_onayla(v_vardiya);
  raise exception 'FAIL 56b: personel kendi kapatma isteğini onayladı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 56b: beklenmeyen hata (onayla): %', sqlerrm;
  end if;
end;
begin
  perform public.vardiya_kapatma_reddet(v_vardiya, null);
  raise exception 'FAIL 56b: personel kapatma isteğini reddedebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 56b: beklenmeyen hata (reddet): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
perform public.vardiya_kapatma_reddet(v_vardiya, 'tekrar say');
if not exists (select 1 from public.vardiyalar
                where id = v_vardiya and kapanis_at is null
                  and kapatma_talebi_at is null
                  and talep_sayilan_kurus is null) then
  raise exception 'FAIL 56c: ret sonrası vardiya ya da istek durumu yanlış';
end if;

begin
  perform public.vardiya_kapatma_onayla(v_vardiya);
  raise exception 'FAIL 56d: istek yokken vardiya kapatıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%kapatma isteği yok%' then
    raise exception 'FAIL 56d: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

if not public.bildirim_yonetici_turu('VARDIYA_KAPATMA') then
  raise exception 'FAIL 56e: VARDIYA_KAPATMA yönetici tipi sayılmıyor';
end if;
if public.bildirim_yonetici_turu('VARDIYA_KARAR') then
  raise exception 'FAIL 56e: VARDIYA_KARAR yönetici tipi sayıldı';
end if;
if not public.bildirim_yonetici_turu('PLAKA_SUPHE') then
  raise exception 'FAIL 56e: PLAKA_SUPHE yönetici tipi sayılmıyor';
end if;
perform pg_temp.login(u_personel);
if not exists (select 1 from public.notifications
                where profile_id = u_personel and tur::text = 'VARDIYA_KARAR') then
  raise exception 'FAIL 56e: personel kendi kapatma kararını göremiyor';
end if;

select coalesce(sum(t.tutar_kurus), 0)::integer into v_n
  from public.tahsilatlar t
 where t.vardiya_id = v_vardiya and t.yontem = 'NAKIT';
perform public.vardiya_kapat(50000, 'ikinci sayım');
select public.kayip_bilet_tahsil('34SONRA1', 'NAKIT', gen_random_uuid()) into v_bilet;
select coalesce(sum(t.tutar_kurus), 0)::integer into v_ucret
  from public.tahsilatlar t
 where t.vardiya_id = v_vardiya and t.yontem = 'NAKIT';
if v_ucret <= v_n then
  raise exception 'FAIL 56f: sayımdan sonra nakit tahsilat üretilemedi';
end if;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
select * into v_rec from public.vardiya_kapatma_onayla(v_vardiya);
perform pg_temp.logout();

select acilis_nakit_kurus into v_n from public.vardiyalar where id = v_vardiya;
if v_rec.beklenen_kurus is distinct from v_n + v_ucret then
  raise exception 'FAIL 56f: beklenen yeniden hesaplanmadı (% yerine %)',
    v_n + v_ucret, v_rec.beklenen_kurus;
end if;
if v_rec.fark_kurus is distinct from 50000 - (v_n + v_ucret) then
  raise exception 'FAIL 56f: fark eski beklenene göre hesaplandı (%)',
    v_rec.fark_kurus;
end if;

select kapatan_id, sayilan_nakit_kurus, notlar, kapanis_at
  into v_id, v_n, v_txt, v_ts
  from public.vardiyalar where id = v_vardiya;
if v_ts is null then
  raise exception 'FAIL 56g: onay vardiyayı kapatmadı';
end if;
if v_id is distinct from u_personel then
  raise exception 'FAIL 56g: kapatan_id sayan kişi değil (%)', v_id;
end if;
if v_n is distinct from 50000 or v_txt is distinct from 'ikinci sayım' then
  raise exception 'FAIL 56g: isteğin sayımı/notu kayda geçmedi (% / %)', v_n, v_txt;
end if;
if exists (select 1 from public.vardiyalar
            where id = v_vardiya and kapatma_talebi_at is not null) then
  raise exception 'FAIL 56g: kapanan vardiyada istek temizlenmedi';
end if;

raise notice 'PASS 56: vardiya kapatma isteği Yönetici onayından geçiyor';

--  57  Kamera eşleştirme ve şerit başına nöbet (036)

perform pg_temp.logout();
delete from public.kamera_eslestirme;
delete from public.kamera_cihazlari;
delete from public.notifications where tur = 'KAMERA';

perform pg_temp.login(u_personel);
begin
  perform public.kamera_kod_uret('Deneme', 'GIRIS');
  raise exception 'FAIL 57a: personel kurulum kodu üretebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 57a: beklenmeyen hata (kod_uret): %', sqlerrm;
  end if;
end;
begin
  perform public.kamera_bekleyen_kodlar();
  raise exception 'FAIL 57a: personel bekleyen kodları görebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 57a: beklenmeyen hata (bekleyen_kodlar): %', sqlerrm;
  end if;
end;
begin
  perform public.kamera_cihaz_kaldir(gen_random_uuid());
  raise exception 'FAIL 57a: personel kamera kaldırabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 57a: beklenmeyen hata (cihaz_kaldir): %', sqlerrm;
  end if;
end;
begin
  perform public.kamera_cihaz_durum(gen_random_uuid(), false);
  raise exception 'FAIL 57a: personel kamerayı devre dışı bırakabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 57a: beklenmeyen hata (cihaz_durum): %', sqlerrm;
  end if;
end;
begin
  perform public.kamera_kod_durum(gen_random_uuid());
  raise exception 'FAIL 57a: personel kurulum kodunun durumunu okuyabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 57a: beklenmeyen hata (kod_durum): %', sqlerrm;
  end if;
end;
begin
  perform public.kamera_eski_kopru_unut();
  raise exception 'FAIL 57a: personel eski köprü nöbetini kapatabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 57a: beklenmeyen hata (eski_kopru_unut): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

if has_function_privilege('authenticated', 'public.kamera_eslestir(text)', 'execute')
   or has_function_privilege('anon', 'public.kamera_eslestir(text)', 'execute') then
  raise exception 'FAIL 57b: kamera_eslestir istemciye açık';
end if;
if has_function_privilege('authenticated', 'public.kamera_kalp_cihaz(uuid)', 'execute')
   or has_function_privilege('anon', 'public.kamera_kalp_cihaz(uuid)', 'execute') then
  raise exception 'FAIL 57b: kamera_kalp_cihaz istemciye açık';
end if;
if has_table_privilege('authenticated', 'public.kamera_eslestirme', 'SELECT')
   or has_table_privilege('service_role', 'public.kamera_eslestirme', 'SELECT') then
  raise exception 'FAIL 57b: kamera_eslestirme okunabiliyor';
end if;
if has_column_privilege('authenticated', 'public.kamera_cihazlari', 'gizli_hash', 'SELECT') then
  raise exception 'FAIL 57b: gizli_hash istemciye açık';
end if;
if not has_column_privilege('service_role', 'public.kamera_cihazlari', 'gizli_hash', 'SELECT') then
  raise exception 'FAIL 57b: webhook gizli_hash okuyamıyor — eşleştirilen her kamera 401 alır';
end if;
if has_table_privilege('service_role', 'public.kamera_cihazlari', 'INSERT')
   or has_table_privilege('service_role', 'public.kamera_cihazlari', 'UPDATE')
   or has_table_privilege('service_role', 'public.kamera_cihazlari', 'DELETE') then
  raise exception 'FAIL 57b: service_role kamera_cihazlari tablosuna yazabiliyor';
end if;
if has_table_privilege('authenticated', 'public.kamera_cihazlari', 'INSERT')
   or has_table_privilege('authenticated', 'public.kamera_cihazlari', 'UPDATE')
   or has_table_privilege('authenticated', 'public.kamera_cihazlari', 'DELETE') then
  raise exception 'FAIL 57b: istemci kamera_cihazlari tablosuna yazabiliyor';
end if;
if not has_column_privilege('authenticated', 'public.kamera_cihazlari', 'durum_at', 'SELECT') then
  raise exception 'FAIL 57b: ekranın okuduğu durum_at kolonu kapalı';
end if;
if has_function_privilege('anon', 'public.kamera_eski_kopru_unut()', 'execute')
   or has_function_privilege('service_role', 'public.kamera_eski_kopru_unut()', 'execute') then
  raise exception 'FAIL 57b: kamera_eski_kopru_unut istemci dışı bir role açık';
end if;
if has_function_privilege('anon', 'public.kamera_kod_durum(uuid)', 'execute')
   or has_function_privilege('service_role', 'public.kamera_kod_durum(uuid)', 'execute') then
  raise exception 'FAIL 57b: kamera_kod_durum istemci dışı bir role açık';
end if;

perform pg_temp.login(u_yonetici);
select public.kamera_kod_uret('Çıkış bariyeri', 'CIKIS') into v_json;
v_txt := v_json ->> 'kod';
if length(v_txt) <> 11 or substr(v_txt, 6, 1) <> '-' then
  raise exception 'FAIL 57c: kod biçimi XXXXX-XXXXX değil: %', v_txt;
end if;
v_islem := (v_json ->> 'id')::uuid;
if v_islem is null then
  raise exception 'FAIL 57c: kod_uret satır kimliğini döndürmedi';
end if;
select public.kamera_kod_durum(v_islem) into v_json;
if v_json ->> 'durum' <> 'BEKLIYOR' then
  raise exception 'FAIL 57c: yeni kodun durumu BEKLIYOR değil (%)', v_json ->> 'durum';
end if;
if v_json ? 'kod' or v_json::text like '%' || replace(v_txt, '-', '') || '%' then
  raise exception 'FAIL 57c: durum sorgusu kodu geri verdi';
end if;
select public.kamera_kod_durum(gen_random_uuid()) into v_json;
if v_json ->> 'durum' <> 'YOK' then
  raise exception 'FAIL 57c: olmayan kodun durumu YOK değil (%)', v_json ->> 'durum';
end if;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
if exists (select 1 from public.kamera_cihazlari) then
  raise exception 'FAIL 57c: personel kamera listesini görebiliyor';
end if;
perform pg_temp.logout();

perform pg_temp.kamera();
select public.kamera_eslestir(' ' || lower(v_txt) || ' ') into v_json;
perform pg_temp.logout();

v_id  := (v_json ->> 'cihaz')::uuid;
v_txt2 := v_json ->> 'gizli';
if v_json ->> 'yon' <> 'CIKIS' then
  raise exception 'FAIL 57c: şerit taşınmadı (%)', v_json ->> 'yon';
end if;
if length(v_txt2) <> 64 then
  raise exception 'FAIL 57c: gizli anahtar 64 karakter değil (%)', length(v_txt2);
end if;
if not exists (select 1 from public.kamera_cihazlari
                where id = v_id
                  and gizli_hash = encode(sha256(convert_to(v_txt2, 'UTF8')), 'hex')) then
  raise exception 'FAIL 57c: saklanan hash dönen anahtarla uyuşmuyor';
end if;
if exists (select 1 from public.kamera_cihazlari where gizli_hash = v_txt2) then
  raise exception 'FAIL 57c: gizli anahtar düz metin saklanmış';
end if;
if not exists (select 1 from public.kamera_eslestirme
                where kullanildi_at is not null and cihaz_id = v_id) then
  raise exception 'FAIL 57c: kod kullanıldı olarak işaretlenmedi';
end if;
perform pg_temp.login(u_yonetici);
select public.kamera_kod_durum(v_islem) into v_json;
perform pg_temp.logout();
if v_json ->> 'durum' <> 'KULLANILDI' or (v_json ->> 'cihaz_id')::uuid is distinct from v_id then
  raise exception 'FAIL 57c: kullanılan kodun durumu cihazı göstermiyor (%)', v_json;
end if;

update public.otopark_ayarlari set kamera_kalp_atisi = null where id = 1;
perform pg_temp.kamera();
select public.kamera_eslestir(v_txt) into v_json;
perform pg_temp.logout();
if (v_json ->> 'cihaz')::uuid is distinct from v_id then
  raise exception 'FAIL 57d: yeniden deneme başka bir cihaz açtı';
end if;
if (select count(*) from public.kamera_cihazlari) <> 1 then
  raise exception 'FAIL 57d: yeniden deneme ikinci bir cihaz satırı bıraktı';
end if;
v_txt3 := v_json ->> 'gizli';
if length(v_txt3) <> 64 or v_txt3 = v_txt2 then
  raise exception 'FAIL 57d: yeniden deneme yeni bir anahtar üretmedi';
end if;
if exists (select 1 from public.kamera_cihazlari
            where gizli_hash = encode(sha256(convert_to(v_txt2, 'UTF8')), 'hex')) then
  raise exception 'FAIL 57d: yeniden denemeden sonra eski anahtar hâlâ geçerli';
end if;
if not exists (select 1 from public.kamera_cihazlari
                where id = v_id
                  and gizli_hash = encode(sha256(convert_to(v_txt3, 'UTF8')), 'hex')) then
  raise exception 'FAIL 57d: yeni anahtarın hash''i saklanmadı';
end if;

update public.kamera_eslestirme set bitis = now() - interval '1 minute'
 where cihaz_id = v_id;
perform pg_temp.kamera();
begin
  perform public.kamera_eslestir(v_txt);
  raise exception 'FAIL 57d: süresi dolmuş kodla yeniden eşleştirilebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlstate <> 'KE001' or lower(sqlerrm) not like '%süresi dolmuş%' then
    raise exception 'FAIL 57d: beklenmeyen hata (yeniden, süre): % %', sqlstate, sqlerrm;
  end if;
end;
perform pg_temp.logout();
update public.kamera_eslestirme set bitis = now() + interval '10 minutes'
 where cihaz_id = v_id;

perform pg_temp.kamera();
perform public.kamera_kalp_cihaz(v_id);
begin
  perform public.kamera_eslestir(v_txt);
  raise exception 'FAIL 57d: bağlanmış kameranın kodu ikinci kez kullanılabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlstate <> 'KE001' or lower(sqlerrm) not like '%zaten kullanılmış%' then
    raise exception 'FAIL 57d: beklenmeyen hata (tekrar): % %', sqlstate, sqlerrm;
  end if;
end;
perform pg_temp.logout();
if not exists (select 1 from public.kamera_cihazlari
                where id = v_id and son_gorulme is not null
                  and gizli_hash = encode(sha256(convert_to(v_txt3, 'UTF8')), 'hex')) then
  raise exception 'FAIL 57d: reddedilen deneme çalışan kameranın anahtarını değiştirdi';
end if;
if (select kamera_kalp_atisi from public.otopark_ayarlari where id = 1) is not null then
  raise exception 'FAIL 57d: cihaz kalp atışı genel damgayı da vurdu';
end if;

perform pg_temp.login(u_yonetici);
select public.kamera_kod_uret('Süresi dolacak', 'GIRIS') into v_json;
v_txt := v_json ->> 'kod';
v_islem := (v_json ->> 'id')::uuid;
perform pg_temp.logout();
update public.kamera_eslestirme set bitis = now() - interval '1 minute'
 where kullanildi_at is null;
perform pg_temp.login(u_yonetici);
select public.kamera_kod_durum(v_islem) into v_json;
perform pg_temp.logout();
if v_json ->> 'durum' <> 'DOLDU' then
  raise exception 'FAIL 57d: süresi dolan kodun durumu DOLDU değil (%)', v_json ->> 'durum';
end if;
perform pg_temp.kamera();
begin
  perform public.kamera_eslestir(v_txt);
  raise exception 'FAIL 57d: süresi dolmuş kod kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlstate <> 'KE001' or lower(sqlerrm) not like '%süresi dolmuş%' then
    raise exception 'FAIL 57d: beklenmeyen hata (süre): % %', sqlstate, sqlerrm;
  end if;
end;
begin
  perform public.kamera_eslestir('ZZZZZ-ZZZZZ');
  raise exception 'FAIL 57d: olmayan kod kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlstate <> 'KE001' or lower(sqlerrm) not like '%geçersiz%' then
    raise exception 'FAIL 57d: beklenmeyen hata (olmayan): % %', sqlstate, sqlerrm;
  end if;
end;
perform pg_temp.logout();

delete from public.notifications where tur = 'KAMERA';
select kamera_kalp_esik_dk into v_n from public.otopark_ayarlari where id = 1;
update public.otopark_ayarlari set kamera_aktif = true where id = 1;

update public.kamera_cihazlari
   set son_gorulme = now() - make_interval(mins => v_n + 10) where id = v_id;
insert into public.kamera_cihazlari (ad, yon, gizli_hash, son_gorulme)
values ('Giriş bariyeri', 'GIRIS', repeat('a', 64), now())
returning id into v_id2;

perform public.run_kamera_kontrol();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and profile_id = u_yonetici
       and link = '/yonetim/kameralar?c=' || v_id::text) <> 1 then
  raise exception 'FAIL 57e: ölü kamera için tam olarak bir uyarı üretilmedi';
end if;
if exists (select 1 from public.notifications
            where tur = 'KAMERA' and link = '/yonetim/kameralar?c=' || v_id2::text) then
  raise exception 'FAIL 57e: canlı kamera için uyarı üretildi';
end if;

perform public.run_kamera_kontrol();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and profile_id = u_yonetici
       and link = '/yonetim/kameralar?c=' || v_id::text) <> 1 then
  raise exception 'FAIL 57e: aynı kamera için uyarı tekrarlandı';
end if;

update public.kamera_cihazlari
   set son_gorulme = now() - make_interval(mins => v_n + 10) where id = v_id2;
perform public.run_kamera_kontrol();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and profile_id = u_yonetici
       and link = '/yonetim/kameralar?c=' || v_id2::text) <> 1 then
  raise exception 'FAIL 57e: ikinci ölü kamera susturuldu — 036 öncesi hata geri geldi';
end if;

delete from public.notifications where tur = 'KAMERA';
perform pg_temp.login(u_yonetici);
perform public.kamera_cihaz_durum(v_id, false);
perform public.kamera_cihaz_durum(v_id2, false);
perform pg_temp.logout();
perform public.run_kamera_kontrol();
if exists (select 1 from public.notifications where tur = 'KAMERA') then
  raise exception 'FAIL 57e: devre dışı kamera hâlâ uyarı üretiyor';
end if;

perform pg_temp.login(u_yonetici);
perform public.kamera_cihaz_durum(v_id, true);
perform pg_temp.logout();
perform public.run_kamera_kontrol();
if exists (select 1 from public.notifications where tur = 'KAMERA') then
  raise exception 'FAIL 57e: yeniden etkinleştirilen kamera anında uyarı üretti';
end if;
if (select son_gorulme from public.kamera_cihazlari where id = v_id)
     is distinct from now() - make_interval(mins => v_n + 10) then
  raise exception 'FAIL 57e: etkinleştirme son_gorulme değerini değiştirdi';
end if;
update public.kamera_cihazlari
   set durum_at = now() - make_interval(mins => v_n + 10) where id = v_id;
perform public.run_kamera_kontrol();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and profile_id = u_yonetici
       and link = '/yonetim/kameralar?c=' || v_id::text) <> 1 then
  raise exception 'FAIL 57e: tanınan süre dolduğu hâlde sessiz kamera uyarı üretmedi';
end if;

delete from public.notifications where tur = 'KAMERA';
update public.kamera_cihazlari set aktif = true, son_gorulme = now(), durum_at = null;
v_ts := now() - make_interval(mins => v_n + 10);
update public.otopark_ayarlari set kamera_kalp_atisi = v_ts where id = 1;
perform public.kamera_kalp_cihaz(v_id2);
if (select kamera_kalp_atisi from public.otopark_ayarlari where id = 1)
     is distinct from v_ts then
  raise exception 'FAIL 57f: eşleştirilmiş kamera elle kurulmuş köprünün damgasını tazeledi';
end if;
perform public.run_kamera_kontrol();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and profile_id = u_yonetici
       and link = '/yonetim/kameralar') <> 1 then
  raise exception 'FAIL 57f: canlı bir eşleştirilmiş kamera, ölü elle kurulmuş köprüyü susturdu';
end if;
if exists (select 1 from public.notifications
            where tur = 'KAMERA' and link like '/yonetim/kameralar?c=%') then
  raise exception 'FAIL 57f: canlı eşleştirilmiş kameralar için uyarı üretildi';
end if;
perform public.run_kamera_kontrol();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and profile_id = u_yonetici
       and link = '/yonetim/kameralar') <> 1 then
  raise exception 'FAIL 57f: elle kurulmuş köprü uyarısı aynı saat içinde tekrarlandı';
end if;

delete from public.notifications where tur = 'KAMERA';
perform pg_temp.login(u_yonetici);
perform public.kamera_eski_kopru_unut();
perform pg_temp.logout();
if (select kamera_kalp_atisi from public.otopark_ayarlari where id = 1) is not null then
  raise exception 'FAIL 57f: eski köprü nöbeti kapanmadı';
end if;
perform public.run_kamera_kontrol();
if exists (select 1 from public.notifications where tur = 'KAMERA') then
  raise exception 'FAIL 57f: kapatılan eski köprü nöbeti hâlâ uyarı üretiyor';
end if;

delete from public.kamera_cihazlari;
update public.otopark_ayarlari set kamera_kalp_atisi = v_ts where id = 1;
perform public.run_kamera_kontrol();
if not exists (select 1 from public.notifications
                where tur = 'KAMERA' and link = '/yonetim/kameralar') then
  raise exception 'FAIL 57f: cihazsız kurulumda genel kamera kontrolü çalışmadı';
end if;

raise notice 'PASS 57: kamera eşleştirme tek kullanımlık, anahtar hash''li, nöbet şerit başına';

--  58  Tek kapı (037)

perform pg_temp.logout();

if has_function_privilege('anon',
     'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)', 'execute')
   or has_function_privilege('authenticated',
     'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)', 'execute') then
  raise exception 'FAIL 58a: kamera_tek_kapi istemciye açık';
end if;
if not has_function_privilege('service_role',
     'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)', 'execute') then
  raise exception 'FAIL 58a: webhook kamera_tek_kapi çağıramıyor';
end if;
foreach v_txt in array array['anon', 'authenticated', 'service_role'] loop
  if has_function_privilege(v_txt, 'public.plaka_yakin(text, text)', 'execute') then
    raise exception 'FAIL 58a: plaka_yakin % rolüne açık', v_txt;
  end if;
end loop;

perform set_config('request.jwt.claims',
  json_build_object('sub', u_personel::text, 'role', 'authenticated')::text, true);
begin
  perform public.kamera_tek_kapi('ZZ58TK001', gen_random_uuid(), now());
  raise exception 'FAIL 58a: JWT taşıyan çağıran tek kapı kararını tetikleyebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 58a: beklenmeyen hata (jwt): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

if public.plaka_yakin('34ABC123', '34ABC123') then
  raise exception 'FAIL 58b: aynı plaka "yakın" sayıldı';
end if;
if not public.plaka_yakin('34ABC123', '34ABC128') then
  raise exception 'FAIL 58b: tek karakter değişimi yakalanmadı';
end if;
if not public.plaka_yakin('34ABC123', '34ABC12')
   or not public.plaka_yakin('34ABC12', '34ABC123') then
  raise exception 'FAIL 58b: düşen/eklenen tek karakter yakalanmadı';
end if;
if not public.plaka_yakin('34ABC123', '4ABC123')
   or not public.plaka_yakin('34ABC123', '34ABC1234') then
  raise exception 'FAIL 58b: baştan düşen ya da sona eklenen karakter yakalanmadı';
end if;
if public.plaka_yakin('34ABC123', '34ABD128') then
  raise exception 'FAIL 58b: iki fark "yakın" sayıldı';
end if;
if public.plaka_yakin('34ABC123', '43ABC123') then
  raise exception 'FAIL 58b: yer değiştiren iki karakter "yakın" sayıldı';
end if;
if public.plaka_yakin('34ABC123', '34ABC1') then
  raise exception 'FAIL 58b: iki karakter eksik "yakın" sayıldı';
end if;
if public.plaka_yakin('AB12', 'AB13') then
  raise exception 'FAIL 58b: kısa plakada yakınlık kuralı çalıştı';
end if;
if public.plaka_yakin(null, '34ABC123') or public.plaka_yakin('34ABC123', null) then
  raise exception 'FAIL 58b: null plaka "yakın" sayıldı';
end if;

select tek_kapi_giris_yoksay_dk, tek_kapi_cikis_yoksay_dk
  into v_n, v_n2 from public.otopark_ayarlari where id = 1;
if v_n is null or v_n2 is null then
  raise exception 'FAIL 58c: tek kapı süreleri tanımlı değil';
end if;
begin
  update public.otopark_ayarlari set tek_kapi_giris_yoksay_dk = 1 where id = 1;
  raise exception 'FAIL 58c: giriş yok sayma süresi 2 dakikanın altına indi';
exception when check_violation then
  null;
end;
begin
  update public.otopark_ayarlari set tek_kapi_cikis_yoksay_dk = 0 where id = 1;
  raise exception 'FAIL 58c: çıkış yok sayma süresi sıfıra indi';
exception when check_violation then
  null;
end;

select count(*) into v_bigint from public.tahsilatlar;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ58TK001', v_islem, now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'GIRIS' then
  raise exception 'FAIL 58d: yeni araç için karar GIRIS değil (%)', v_json;
end if;
v_bilet := (v_json ->> 'bilet_id')::uuid;
if not exists (select 1 from public.biletler
                where id = v_bilet and plaka = 'ZZ58TK001' and durum = 'ACIK'
                  and giris_kaynak = 'KAMERA' and cikis_bekliyor_at is null) then
  raise exception 'FAIL 58d: giriş bileti beklenen hâlde açılmadı';
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ58TK001', v_islem, now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'GIRIS' or (v_json ->> 'bilet_id')::uuid is distinct from v_bilet then
  raise exception 'FAIL 58e: tekrar oynatılan giriş aynı bileti döndürmedi (%)', v_json;
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ58TK001', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'YOKSAY' then
  raise exception 'FAIL 58f: az önce giren araç yok sayılmadı (%)', v_json;
end if;
if (select cikis_bekliyor_at from public.biletler where id = v_bilet) is not null then
  raise exception 'FAIL 58f: az önce giren araç "kapıda" diye işaretlendi';
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ58TK007', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'YOKSAY' then
  raise exception 'FAIL 58g: az önce girenin yanlış okunmuş hâli yok sayılmadı (%)', v_json;
end if;
if exists (select 1 from public.biletler where plaka = 'ZZ58TK007')
   or exists (select 1 from public.istisnalar where plaka = 'ZZ58TK007') then
  raise exception 'FAIL 58g: yanlış okuma hayalet bilet ya da kayıt üretti';
end if;

update public.biletler
   set created_at = now() - make_interval(mins => v_n + 1) where id = v_bilet;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ58TK007', v_islem, now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'ISTISNA' then
  raise exception 'FAIL 58h: belirsiz okuma insana gitmedi (%)', v_json;
end if;
if exists (select 1 from public.biletler where plaka = 'ZZ58TK007') then
  raise exception 'FAIL 58h: belirsiz okuma için bilet açıldı';
end if;
if (select cikis_bekliyor_at from public.biletler where id = v_bilet) is not null then
  raise exception 'FAIL 58h: belirsiz okuma benzer plakalı bileti "kapıda" yaptı';
end if;
if (select count(*) from public.istisnalar
     where islem_id = v_islem and tur::text = 'YON_BELIRSIZ' and yon = 'ORTAK'
       and plaka = 'ZZ58TK007' and aday_bilet_ids = array[v_bilet]) <> 1 then
  raise exception 'FAIL 58h: YON_BELIRSIZ kaydı adayıyla birlikte yazılmadı';
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ58TK007', v_islem, now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'ISTISNA'
   or (select count(*) from public.istisnalar where plaka = 'ZZ58TK007') <> 1 then
  raise exception 'FAIL 58h: tekrar oynatılan belirsiz okuma ikinci kayıt üretti';
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ58TK001', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'CIKIS' or (v_json ->> 'bilet_id')::uuid is distinct from v_bilet then
  raise exception 'FAIL 58i: içerideki araç için karar CIKIS değil (%)', v_json;
end if;
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'KAPALI' and cikis_at = now()
                  and cikis_kaynak = 'KAMERA' and cikis_bekliyor_at = now()
                  and tahsil_kurus = 0 and odeme_yontemi is null) then
  raise exception 'FAIL 58i: çıkış olayı bileti olayın saatinde ödemesiz kapatmadı';
end if;
if (select count(*) from public.biletler where plaka = 'ZZ58TK001') <> 1 then
  raise exception 'FAIL 58i: çıkış olayı ikinci bilet açtı';
end if;
select count(*) into v_bigint2 from public.tahsilatlar;
if v_bigint2 <> v_bigint then
  raise exception 'FAIL 58i: kamera olayı tahsilat yazdı';
end if;

perform pg_temp.login(u_yonetici);
perform public.bilet_iptal(v_bilet, 'Test — tek kapı');
perform pg_temp.logout();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ58TK001', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'YOKSAY' then
  raise exception 'FAIL 58j: az önce kapanan araç yok sayılmadı (%)', v_json;
end if;
if exists (select 1 from public.biletler where plaka = 'ZZ58TK001' and durum = 'ACIK') then
  raise exception 'FAIL 58j: ödeyip çıkan araca yeniden bilet açıldı';
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ58TK007', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'YOKSAY' then
  raise exception 'FAIL 58k: az önce kapananın yanlış okunmuş hâli yok sayılmadı (%)', v_json;
end if;
if exists (select 1 from public.biletler where plaka = 'ZZ58TK007') then
  raise exception 'FAIL 58k: çıkan aracın yanlış okuması hayalet bilet açtı';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum,
                             iptal_sebep, iptal_at, created_at)
select gen_random_uuid(), 'ZZ58TK500', now() - interval '2 hours', t.id, 'IPTAL',
       'Test — eski kayıt', now() - interval '1 hour', now() - interval '2 hours'
  from public.tarifeler t order by t.id limit 1;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ58TK500', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'GIRIS'
   or not exists (select 1 from public.biletler
                   where plaka = 'ZZ58TK500' and durum = 'ACIK') then
  raise exception 'FAIL 58l: bir saat önce çıkan araç geri gelince bilet açılmadı (%)', v_json;
end if;

select kamera_gecikme_limiti_dk into v_n2 from public.otopark_ayarlari where id = 1;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ58BYT77', gen_random_uuid(),
         now() - make_interval(mins => v_n2 + 60)) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'ISTISNA' or exists (select 1 from public.biletler where plaka = 'ZZ58BYT77') then
  raise exception 'FAIL 58m: bayat olay bilet açtı ya da işaretlenmedi (%)', v_json;
end if;
if not exists (select 1 from public.istisnalar
                where plaka = 'ZZ58BYT77' and tur::text = 'BAYAT') then
  raise exception 'FAIL 58m: bayat olay için BAYAT kaydı yok';
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ58GLC33', gen_random_uuid(),
         now() + interval '1 hour') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'ISTISNA' or exists (select 1 from public.biletler where plaka = 'ZZ58GLC33') then
  raise exception 'FAIL 58m: ileri tarihli olay bilet açtı ya da işaretlenmedi (%)', v_json;
end if;
if not exists (select 1 from public.istisnalar
                where plaka = 'ZZ58GLC33' and tur::text = 'GELECEK') then
  raise exception 'FAIL 58m: ileri tarihli olay için GELECEK kaydı yok';
end if;

perform pg_temp.kamera();
begin
  perform public.kamera_tek_kapi('ZZ58TK902', gen_random_uuid(), null);
  raise exception 'FAIL 58m: zaman damgasız olay kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.kamera_tek_kapi('!', gen_random_uuid(), now());
  raise exception 'FAIL 58m: geçersiz plaka kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

delete from public.kamera_eslestirme where kullanildi_at is null;
perform pg_temp.login(u_yonetici);
begin
  perform public.kamera_kod_uret('Bozuk', 'SAGA');
  raise exception 'FAIL 58n: anlamsız şerit kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%ORTAK%' then
    raise exception 'FAIL 58n: şerit reddi ORTAK seçeneğini söylemiyor: %', sqlerrm;
  end if;
end;
select public.kamera_kod_uret('Tek kapı kamerası', 'ortak') into v_json;
perform pg_temp.logout();
v_txt := v_json ->> 'kod';
perform pg_temp.kamera();
select public.kamera_eslestir(v_txt) into v_json;
perform pg_temp.logout();
v_id := (v_json ->> 'cihaz')::uuid;
if v_json ->> 'yon' <> 'ORTAK'
   or not exists (select 1 from public.kamera_cihazlari where id = v_id and yon = 'ORTAK') then
  raise exception 'FAIL 58n: ORTAK şeridi eşleştirmede taşınmadı (%)', v_json ->> 'yon';
end if;

delete from public.notifications where tur = 'KAMERA';
select kamera_kalp_esik_dk into v_n from public.otopark_ayarlari where id = 1;
update public.kamera_cihazlari
   set son_gorulme = now() - make_interval(mins => v_n + 10) where id = v_id;
perform public.run_kamera_kontrol();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and profile_id = u_yonetici
       and link = '/yonetim/kameralar?c=' || v_id::text
       and govde like '%Girişler ve çıkışlar%') <> 1 then
  raise exception 'FAIL 58o: tek kapı kamerası uyarısı girişleri ve çıkışları birlikte söylemiyor';
end if;

raise notice 'PASS 58: tek kapıda yön bilet durumundan, belirsiz okuma insana, para yine insanda';

--  59  Yanlış "Kapıda" işareti kapıdaki personel tarafından kaldırılır (038)

perform pg_temp.logout();
if not exists (select 1 from public.profiles
                where id = u_personel and rol = 'PERSONEL' and durum = 'ACTIVE') then
  raise exception 'FAIL 59: fixture — u_personel aktif bir Personel değil';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
select gen_random_uuid(), 'ZZ59KPD01', now() - interval '1 hour', t.id, 'ACIK'
  from public.tarifeler t where t.gecerli_bitis is null order by t.id limit 1
returning id into v_bilet;
update public.biletler set cikis_bekliyor_at = now() where id = v_bilet;
select cikis_bekliyor_at into v_ts from public.biletler where id = v_bilet;
if v_ts is null then
  raise exception 'FAIL 59: fixture — kamera çıkış olayı bileti damgalamadı';
end if;

foreach v_id in array array[u_pending, u_disabled] loop
  perform pg_temp.login(v_id);
  begin
    perform public.bilet_kapida_temizle(v_bilet);
    raise exception 'FAIL 59a: rolsüz/devre dışı kullanıcı kapıda işaretini kaldırdı';
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    if sqlerrm not like '%Yetkiniz yok%' then
      raise exception 'FAIL 59a: beklenmeyen hata: %', sqlerrm;
    end if;
  end;
  perform pg_temp.logout();
end loop;
if (select cikis_bekliyor_at from public.biletler where id = v_bilet) is distinct from v_ts then
  raise exception 'FAIL 59a: reddedilen çağrı damgayı değiştirdi';
end if;

perform pg_temp.login(u_personel);
select public.bilet_kapida_temizle(v_bilet) into v_bool;
perform pg_temp.logout();
if v_bool is distinct from true then
  raise exception 'FAIL 59b: kaldırma true dönmedi (%)', v_bool;
end if;
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'ACIK' and cikis_bekliyor_at is null) then
  raise exception 'FAIL 59b: damga kaldırılmadı ya da bilet açık kalmadı';
end if;
if (select count(*) from public.audit_log
     where action = 'bilet_kapida_temizlendi' and row_id = v_bilet
       and actor = u_personel and (detay ->> 'eski')::timestamptz = v_ts) <> 1 then
  raise exception 'FAIL 59b: kaldırma audit_log''a eski damgasıyla yazılmadı';
end if;

perform pg_temp.login(u_personel);
select public.bilet_kapida_temizle(v_bilet) into v_bool;
perform pg_temp.logout();
if v_bool is distinct from false then
  raise exception 'FAIL 59c: işaretsiz bilette true döndü (%)', v_bool;
end if;
if (select count(*) from public.audit_log
     where action = 'bilet_kapida_temizlendi' and row_id = v_bilet) <> 1 then
  raise exception 'FAIL 59c: işaretsiz bilette ikinci iz yazıldı';
end if;

update public.biletler set cikis_bekliyor_at = now() where id = v_bilet;
perform pg_temp.login(u_yonetici);
perform public.bilet_iptal(v_bilet, 'Test — kapıda işareti');
perform pg_temp.logout();
select cikis_bekliyor_at into v_ts2 from public.biletler where id = v_bilet;
if v_ts2 is null then
  raise exception 'FAIL 59d: fixture — iptal öncesi bilet yeniden damgalanmadı';
end if;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_kapida_temizle(v_bilet);
  raise exception 'FAIL 59d: kapanmış biletin işareti kaldırıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%açık değil%' then
    raise exception 'FAIL 59d: beklenmeyen hata: %', sqlerrm;
  end if;
end;
begin
  perform public.bilet_kapida_temizle(gen_random_uuid());
  raise exception 'FAIL 59e: olmayan bilet için hata verilmedi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%bulunamadı%' then
    raise exception 'FAIL 59e: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if (select cikis_bekliyor_at from public.biletler where id = v_bilet) is distinct from v_ts2 then
  raise exception 'FAIL 59d: kapanmış biletin damgası değişti';
end if;

if not has_function_privilege('authenticated', 'public.bilet_kapida_temizle(uuid)', 'execute') then
  raise exception 'FAIL 59f: bilet_kapida_temizle authenticated rolüne kapalı';
end if;
foreach v_txt in array array['anon', 'service_role'] loop
  if has_function_privilege(v_txt, 'public.bilet_kapida_temizle(uuid)', 'execute') then
    raise exception 'FAIL 59f: bilet_kapida_temizle % rolüne açık', v_txt;
  end if;
end loop;

raise notice 'PASS 59: yanlış kapıda işaretini yalnızca aktif personel, yalnızca açık bilette, izli kaldırıyor';

--  60  Okunamayan plaka çözülmemiş kayıt olur (039)

perform pg_temp.logout();

if not exists (select 1 from public.profiles
                where id = u_yonetici and rol = 'YONETICI' and durum = 'ACTIVE'
                  and coalesce(notif_prefs ->> 'ISTISNA', 'true') <> 'false'
                  and coalesce(notif_prefs ->> 'KAMERA', 'true') <> 'false') then
  raise exception 'FAIL 60: fixture — u_yonetici aktif Yönetici değil ya da ISTISNA/KAMERA bildirimlerini susturmuş';
end if;

if not has_function_privilege('service_role',
     'public.kamera_okunamadi(text, uuid, timestamptz, text, numeric, jsonb)', 'execute') then
  raise exception 'FAIL 60a: kamera_okunamadi service_role rolüne kapalı';
end if;
foreach v_txt in array array['anon', 'authenticated'] loop
  if has_function_privilege(v_txt,
       'public.kamera_okunamadi(text, uuid, timestamptz, text, numeric, jsonb)', 'execute') then
    raise exception 'FAIL 60a: kamera_okunamadi % rolüne açık', v_txt;
  end if;
end loop;

select count(*) into v_n from public.notifications
 where tur = 'ISTISNA' and profile_id = u_yonetici;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now() - interval '1 minute', '34AB12', 0.62,
         jsonb_build_object('cihaz', 'test-60', 'foto_base64', 'QUJD'))
  into v_id;
perform pg_temp.logout();
if v_id is null or not exists (
     select 1 from public.istisnalar
      where id = v_id and islem_id = v_islem and tur::text = 'OKUNAMADI'
        and yon = 'GIRIS' and plaka is null and kaynak = 'KAMERA'
        and kaynak_zaman = now() - interval '1 minute'
        and ham_yanit ->> 'tahmin' = '34AB12'
        and (ham_yanit ->> 'guven')::numeric = 0.62
        and ham_yanit ->> 'cihaz' = 'test-60'
        and not (ham_yanit ? 'foto_base64')) then
  raise exception 'FAIL 60b: okunamayan araç doğru kaydedilmedi';
end if;
if (select count(*) from public.notifications
     where tur = 'ISTISNA' and profile_id = u_yonetici) <> v_n
   or not (select bildirim_bekliyor from public.istisnalar where id = v_id) then
  raise exception 'FAIL 60b: bildirim hemen gitti ya da kayıt "bildirim bekliyor" değil (045)';
end if;

perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now(), null, null, null) into v_id2;
perform pg_temp.logout();
if v_id2 is distinct from v_id
   or (select count(*) from public.istisnalar where islem_id = v_islem) <> 1
   or (select count(*) from public.notifications
        where tur = 'ISTISNA' and profile_id = u_yonetici) <> v_n then
  raise exception 'FAIL 60c: tekrarlanan olay ikinci kayıt ya da bildirim üretti';
end if;

perform pg_temp.kamera();
select public.kamera_okunamadi('ORTAK', gen_random_uuid(), now(), null, null, null) into v_id2;
if v_id2 is null or not exists (select 1 from public.istisnalar
                                 where id = v_id2 and yon = 'ORTAK'
                                   and tur::text = 'OKUNAMADI') then
  raise exception 'FAIL 60d: tek kapıda okunamayan araç kaydedilmedi';
end if;
begin
  perform public.kamera_okunamadi('CIKIS', gen_random_uuid(), now(), null, null, null);
  raise exception 'FAIL 60d: çıkış şeridi kayıt yazdı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.kamera_okunamadi('GIRIS', null, now(), null, null, null);
  raise exception 'FAIL 60d: işlem kimliği olmadan kayıt yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.kamera_okunamadi('GIRIS', gen_random_uuid(), null, null, null, null);
  raise exception 'FAIL 60d: zaman damgası olmadan kayıt yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

perform set_config('request.jwt.claims',
  json_build_object('sub', u_personel::text, 'role', 'authenticated')::text, true);
begin
  perform public.kamera_okunamadi('GIRIS', gen_random_uuid(), now(), null, null, null);
  raise exception 'FAIL 60e: JWT taşıyan çağıran kayıt yazabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 60e: beklenmeyen hata (jwt): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

raise notice 'PASS 60: okunamayan plaka giriş ve tek kapıda çözülmemiş kayıt oluyor, bir kez bildiriliyor';

--  61  Plaka okuma servisi çöktüğünde haber verilir (039)

perform pg_temp.logout();

if not has_function_privilege('service_role',
     'public.kamera_okuma_hatasi(text, uuid, timestamptz, text, boolean, jsonb)', 'execute') then
  raise exception 'FAIL 61a: kamera_okuma_hatasi service_role rolüne kapalı';
end if;
foreach v_txt in array array['anon', 'authenticated'] loop
  if has_function_privilege(v_txt,
       'public.kamera_okuma_hatasi(text, uuid, timestamptz, text, boolean, jsonb)', 'execute') then
    raise exception 'FAIL 61a: kamera_okuma_hatasi % rolüne açık', v_txt;
  end if;
end loop;

delete from public.notifications where tur = 'KAMERA' and baslik = 'Plaka okuma çalışmıyor';
select count(*) into v_n from public.notifications
 where tur = 'ISTISNA' and profile_id = u_yonetici;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
perform public.kamera_okuma_hatasi('GIRIS', v_islem, now(),
          'Anthropic 400: credit balance is too low', false, null);
perform pg_temp.logout();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and baslik = 'Plaka okuma çalışmıyor'
       and profile_id = u_yonetici and link = '/istisnalar'
       and govde like '%credit balance is too low%'
       and govde like '%Anthropic bakiyesini%') <> 1 then
  raise exception 'FAIL 61b: okuma hatası Yöneticiye tam bir kez bildirilmedi';
end if;
if exists (select 1 from public.istisnalar where islem_id = v_islem) then
  raise exception 'FAIL 61b: son deneme olmayan hata kayıt yazdı';
end if;

perform pg_temp.kamera();
perform public.kamera_okuma_hatasi('GIRIS', v_islem, now(), 'Anthropic 401', false, null);
perform public.kamera_okuma_hatasi('CIKIS', gen_random_uuid(), now(), 'Anthropic 401', false, null);
perform pg_temp.logout();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and baslik = 'Plaka okuma çalışmıyor'
       and profile_id = u_yonetici) <> 1 then
  raise exception 'FAIL 61c: aynı saat içinde ikinci uyarı gönderildi';
end if;

update public.notifications set created_at = now() - interval '61 minutes'
 where tur = 'KAMERA' and baslik = 'Plaka okuma çalışmıyor';
perform pg_temp.kamera();
perform public.kamera_okuma_hatasi('CIKIS', gen_random_uuid(), now(), 'Anthropic 529', false, null);
perform pg_temp.logout();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and baslik = 'Plaka okuma çalışmıyor'
       and profile_id = u_yonetici) <> 2 then
  raise exception 'FAIL 61d: bir saat sonra uyarı yinelenmedi';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
perform public.kamera_okuma_hatasi('GIRIS', v_islem, now() - interval '30 seconds',
          'Anthropic 400: ' || repeat('x', 600), true,
          jsonb_build_object('cihaz', 'test-61', 'foto_base64', 'QUJD'));
perform public.kamera_okuma_hatasi('GIRIS', v_islem, now(), 'Anthropic 400', true, null);
perform pg_temp.logout();
if (select count(*) from public.istisnalar
     where islem_id = v_islem and tur::text = 'OKUNAMADI' and yon = 'GIRIS'
       and plaka is null and kaynak = 'KAMERA'
       and kaynak_zaman = now() - interval '30 seconds'
       and ham_yanit ->> 'hata' like 'Anthropic 400: x%'
       and length(ham_yanit ->> 'hata') <= 300
       and ham_yanit ->> 'cihaz' = 'test-61'
       and not (ham_yanit ? 'foto_base64')) <> 1 then
  raise exception 'FAIL 61e: son denemedeki okuma hatası tek ve doğru kayıt olmadı';
end if;
if (select count(*) from public.notifications
     where tur = 'ISTISNA' and profile_id = u_yonetici) <> v_n then
  raise exception 'FAIL 61e: okuma hatası kaydı araç başına bildirim üretti';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
perform public.kamera_okuma_hatasi('CIKIS', v_islem, now(), 'Anthropic 401', true, null);
perform pg_temp.logout();
if exists (select 1 from public.istisnalar where islem_id = v_islem) then
  raise exception 'FAIL 61f: çıkış şeridindeki okuma hatası kayıt yazdı';
end if;

perform pg_temp.kamera();
begin
  perform public.kamera_okuma_hatasi('SAGA', gen_random_uuid(), now(), 'x', true, null);
  raise exception 'FAIL 61g: anlamsız şerit kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.kamera_okuma_hatasi('GIRIS', null, now(), 'x', true, null);
  raise exception 'FAIL 61g: işlem kimliği olmadan kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.kamera_okuma_hatasi('GIRIS', gen_random_uuid(), null, 'x', true, null);
  raise exception 'FAIL 61g: zaman damgası olmadan kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
perform set_config('request.jwt.claims',
  json_build_object('sub', u_personel::text, 'role', 'authenticated')::text, true);
begin
  perform public.kamera_okuma_hatasi('GIRIS', gen_random_uuid(), now(), 'x', true, null);
  raise exception 'FAIL 61g: JWT taşıyan çağıran okuma hatası bildirebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 61g: beklenmeyen hata (jwt): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

if exists (select 1 from public.biletler where plaka = 'ZZ61TK001' and durum = 'ACIK') then
  raise exception 'FAIL 61h: fixture — ZZ61TK001 zaten içeride';
end if;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
perform public.kamera_okuma_hatasi('ORTAK', v_islem, now(), 'Anthropic 529: overloaded', false, null);
select public.kamera_tek_kapi('ZZ61TK001', v_islem, now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' <> 'GIRIS' or (v_json ->> 'bilet_id') is null then
  raise exception 'FAIL 61h: okuma hatasından sonraki başarılı deneme bilet açmadı (%)', v_json;
end if;

raise notice 'PASS 61: okuma servisi çöktüğünde saatte bir uyarı, son denemede araç başına kayıt';

--  62  Ücretli kamera okumalarına sınır (040)

perform pg_temp.logout();

if not exists (
  select 1 from information_schema.columns c
   where c.table_schema = 'public' and c.table_name = 'plaka_okuma_log'
     and c.column_name = 'kaynak'
     and c.udt_schema = 'public' and c.udt_name = 'kaynak'
     and c.is_nullable = 'YES' and c.column_default is null
) then
  raise exception 'FAIL 62a: plaka_okuma_log.kaynak yok ya da biçimi yanlış (kaynak enum, boş olabilir, varsayılansız)';
end if;
if not exists (
  select 1 from pg_indexes i
   where i.schemaname = 'public' and i.tablename = 'plaka_okuma_log'
     and i.indexdef like '%(created_at DESC)%'
     and i.indexdef like '%WHERE%kaynak%KAMERA%'
) then
  raise exception 'FAIL 62a: kamera okumaları için kısmi indeks yok';
end if;

if not has_function_privilege('service_role', 'public.kamera_okuma_siniri()', 'execute') then
  raise exception 'FAIL 62b: kamera_okuma_siniri service_role rolüne kapalı — webhook çağıramaz';
end if;
foreach v_txt in array array['anon', 'authenticated'] loop
  if has_function_privilege(v_txt, 'public.kamera_okuma_siniri()', 'execute') then
    raise exception 'FAIL 62b: kamera_okuma_siniri % rolüne açık', v_txt;
  end if;
end loop;

select count(*) filter (where l.created_at >= now() - interval '60 seconds'),
       count(*)
  into v_n, v_n2
  from public.plaka_okuma_log l
 where l.kaynak = 'KAMERA' and l.created_at >= now() - interval '24 hours';

perform pg_temp.kamera();
insert into public.plaka_okuma_log (saglayici, ham_yanit, guven, onerilen, kaynak)
values ('test-62', '{"test": 62}'::jsonb, 0.9, 'ZZ62AA001', 'KAMERA')
returning id into v_id;
insert into public.plaka_okuma_log (saglayici, ham_yanit, guven, onerilen)
values ('test-62-telefon', '{}'::jsonb, 0.9, 'ZZ62AA002')
returning id into v_id2;
insert into public.plaka_okuma_log (saglayici, kaynak, created_at)
values ('test-62', 'KAMERA', now() - interval '2 hours'),
       ('test-62', 'KAMERA', now() - interval '2 hours'),
       ('test-62', 'KAMERA', now() - interval '25 hours');
perform pg_temp.logout();

if (select l.kaynak::text from public.plaka_okuma_log l where l.id = v_id)
     is distinct from 'KAMERA' then
  raise exception 'FAIL 62c: kamera okuması KAMERA diye yazılamadı';
end if;
if (select l.kaynak from public.plaka_okuma_log l where l.id = v_id2) is not null then
  raise exception 'FAIL 62c: kaynaksız (telefon) okuma kendiliğinden bir kaynak aldı';
end if;

perform pg_temp.login(u_personel);
begin
  insert into public.plaka_okuma_log (saglayici, kaynak) values ('sahte-62', 'KAMERA');
  raise exception 'FAIL 62d: personel okuma günlüğüne kamera satırı yazabildi';
exception when insufficient_privilege then null;
end;
begin
  update public.plaka_okuma_log set kaynak = null where id = v_id;
exception when insufficient_privilege then null;
end;
begin
  delete from public.plaka_okuma_log where id = v_id;
exception when insufficient_privilege then null;
end;
perform pg_temp.login(u_yonetici);
begin
  insert into public.plaka_okuma_log (saglayici, kaynak) values ('sahte-62', 'KAMERA');
  raise exception 'FAIL 62d: Yönetici okuma günlüğüne kamera satırı yazabildi';
exception when insufficient_privilege then null;
end;
begin
  update public.plaka_okuma_log set kaynak = null where id = v_id;
exception when insufficient_privilege then null;
end;
begin
  delete from public.plaka_okuma_log where id = v_id;
exception when insufficient_privilege then null;
end;
perform pg_temp.logout();

if (select l.kaynak::text from public.plaka_okuma_log l where l.id = v_id)
     is distinct from 'KAMERA' then
  raise exception 'FAIL 62d: istemci bir kamera okumasını sildi ya da etiketini değiştirdi';
end if;
if exists (select 1 from public.plaka_okuma_log where saglayici = 'sahte-62') then
  raise exception 'FAIL 62d: istemcinin sahte satırı günlükte kaldı';
end if;

delete from public.notifications
 where tur = 'KAMERA'
   and baslik in ('Plaka okuma çalışmıyor', 'Kamera okuma sınırı aşıldı');
perform pg_temp.kamera();
perform public.kamera_okuma_hatasi('CIKIS', gen_random_uuid(), now(), 'Anthropic 529', false, null);
perform public.kamera_okuma_siniri();
perform pg_temp.logout();

if (select count(*) from public.notifications
     where tur = 'KAMERA' and baslik = 'Kamera okuma sınırı aşıldı'
       and profile_id = u_yonetici
       and govde like ('%son 1 dakikada ' || (v_n + 1) || ', son 24 saatte '
                       || (v_n2 + 3) || ' okuma%')) <> 1 then
  raise exception 'FAIL 62e: sınır uyarısı Yöneticiye doğru sayılarla tam bir kez gitmedi (beklenen % / %): %',
    v_n + 1, v_n2 + 3,
    (select string_agg(n.govde, ' | ') from public.notifications n
      where n.tur = 'KAMERA' and n.baslik = 'Kamera okuma sınırı aşıldı'
        and n.profile_id = u_yonetici);
end if;
if (select count(*) from public.notifications
     where tur = 'KAMERA' and baslik = 'Plaka okuma çalışmıyor'
       and profile_id = u_yonetici) <> 1 then
  raise exception 'FAIL 62e: okuma servisi uyarısı yazılmadı ya da kayboldu';
end if;
if exists (select 1 from public.notifications
            where baslik = 'Kamera okuma sınırı aşıldı' and profile_id = u_personel) then
  raise exception 'FAIL 62e: sınır uyarısı personele gitti';
end if;

select n.link into v_txt from public.notifications n
 where n.tur = 'KAMERA' and n.baslik = 'Kamera okuma sınırı aşıldı'
   and n.profile_id = u_yonetici;
if v_txt is null or v_txt = '/yonetim/kameralar' or v_txt like '/yonetim/kameralar?c=%' then
  raise exception 'FAIL 62f: sınır uyarısının linki kamera nöbetçisinin tekilleştirmesine çarpıyor (%)', v_txt;
end if;

perform pg_temp.kamera();
perform public.kamera_okuma_siniri();
perform pg_temp.logout();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and baslik = 'Kamera okuma sınırı aşıldı'
       and profile_id = u_yonetici) <> 1 then
  raise exception 'FAIL 62g: aynı saat içinde ikinci sınır uyarısı gönderildi';
end if;
update public.notifications set created_at = now() - interval '61 minutes'
 where tur = 'KAMERA' and baslik = 'Kamera okuma sınırı aşıldı';
perform pg_temp.kamera();
perform public.kamera_okuma_siniri();
perform pg_temp.logout();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and baslik = 'Kamera okuma sınırı aşıldı'
       and profile_id = u_yonetici) <> 2 then
  raise exception 'FAIL 62g: bir saat sonra sınır uyarısı yinelenmedi';
end if;

perform set_config('request.jwt.claims',
  json_build_object('sub', u_yonetici::text, 'role', 'authenticated')::text, true);
begin
  perform public.kamera_okuma_siniri();
  raise exception 'FAIL 62h: JWT taşıyan çağıran sınır uyarısı üretebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 62h: beklenmeyen hata (jwt): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

raise notice 'PASS 62: kamera okumaları etiketli ve istemciye kapalı, sınır uyarısı saatte bir, nöbetçiyi susturmuyor';

--  63  Tek kapı: kaybolan 422'den sonraki yeniden deneme aracı işler (041)

perform pg_temp.logout();

v_liste := array['ZZ63GR101', 'ZZ63CZ202', 'ZZ63BN303', 'ZZ63BN308', 'ZZ63BN309',
                 'ZZ63CK404', 'ZZ63TS505'];
if exists (select 1 from public.biletler b, unnest(v_liste) as p(plaka)
            where b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka)) then
  raise exception 'FAIL 63: fixture — ZZ63 plakalarından birine eşit ya da bir karakter yakın bilet var';
end if;

select tek_kapi_giris_yoksay_dk into v_n2 from public.otopark_ayarlari where id = 1;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ63BN303', gen_random_uuid(), now()) into v_json;
v_bilet := case when v_json ->> 'karar' = 'GIRIS' then (v_json ->> 'bilet_id')::uuid end;
select public.kamera_tek_kapi('ZZ63CK404', gen_random_uuid(), now()) into v_json;
v_bilet2 := case when v_json ->> 'karar' = 'GIRIS' then (v_json ->> 'bilet_id')::uuid end;
perform pg_temp.logout();
if v_bilet is null or v_bilet2 is null then
  raise exception 'FAIL 63: fixture — içerideki iki araç açılamadı (%)', v_json;
end if;
update public.biletler
   set created_at = now() - make_interval(mins => v_n2 + 1)
 where id in (v_bilet, v_bilet2);

select count(*) into v_n from public.notifications
 where tur = 'ISTISNA' and profile_id = u_yonetici;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('ORTAK', v_islem, now(), 'ZZ63GR1O1', 0.58, null) into v_id;
select public.kamera_tek_kapi('ZZ63GR101', v_islem, now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS'
   or v_json ->> 'sebep' is distinct from 'YENI_ARAC' then
  raise exception 'FAIL 63a: okunamayan ilk denemeden sonra okuyan deneme aracı işlemedi (%)', v_json;
end if;
v_id2 := (v_json ->> 'bilet_id')::uuid;
if not exists (select 1 from public.biletler
                where id = v_id2 and islem_id = v_islem and plaka = 'ZZ63GR101'
                  and durum = 'ACIK' and giris_kaynak = 'KAMERA') then
  raise exception 'FAIL 63a: bilet bu olayın kimliğiyle açılmadı';
end if;
if (select count(*) from public.istisnalar where islem_id = v_islem) <> 1
   or not exists (
     select 1 from public.istisnalar
      where id = v_id and tur::text = 'OKUNAMADI'
        and cozuldu_at is not null and cozuldu_by is null
        and cozum_notu = 'Kamera yeniden denedi ve okudu: ZZ63GR101 → GIRIS (YENI_ARAC)') then
  raise exception 'FAIL 63a: önceki okunamadı kaydı sistemce kapanmadı';
end if;
if (select count(*) from public.notifications
     where tur = 'ISTISNA' and profile_id = u_yonetici) <> v_n then
  raise exception 'FAIL 63a: bildirim gitti — kendiliğinden kapanan kayıt için hiç bildirim gitmemeli (045)';
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ63GR101', v_islem, now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS'
   or v_json ->> 'sebep' is distinct from 'TEKRAR'
   or (v_json ->> 'bilet_id')::uuid is distinct from v_id2
   or (select count(*) from public.biletler where plaka = 'ZZ63GR101') <> 1 then
  raise exception 'FAIL 63b: tekrar oynatma aynı bileti döndürmedi (%)', v_json;
end if;
if (select cozum_notu from public.istisnalar where id = v_id)
     is distinct from 'Kamera yeniden denedi ve okudu: ZZ63GR101 → GIRIS (YENI_ARAC)' then
  raise exception 'FAIL 63b: tekrar oynatma kapanış notunu değiştirdi';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('ORTAK', v_islem, now(), null, null, null) into v_id;
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
perform public.istisna_coz(v_id, 'Test 63c — kapıda bakıldı');
perform pg_temp.logout();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ63CZ202', v_islem, now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'ISTISNA'
   or v_json ->> 'sebep' is distinct from 'TEKRAR' then
  raise exception 'FAIL 63c: insanın çözdüğü kayıttan sonra karar yeniden verildi (%)', v_json;
end if;
if exists (select 1 from public.biletler where plaka = 'ZZ63CZ202') then
  raise exception 'FAIL 63c: insanın çözdüğü olay için bilet açıldı';
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_by = u_yonetici and plaka is null
                  and cozum_notu = 'Test 63c — kapıda bakıldı') then
  raise exception 'FAIL 63c: insanın çözdüğü kayıt değiştirildi';
end if;

select count(*) into v_n from public.notifications
 where tur = 'ISTISNA' and profile_id = u_yonetici;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('ORTAK', v_islem, now(), 'ZZ63BN3O8', 0.55, null) into v_id;
select public.kamera_tek_kapi('ZZ63BN308', v_islem, now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'ISTISNA'
   or v_json ->> 'sebep' is distinct from 'BENZER_ACIK' then
  raise exception 'FAIL 63d: okuyan yeniden denemede belirsiz okuma kararı verilmedi (%)', v_json;
end if;
if (select count(*) from public.istisnalar where islem_id = v_islem) <> 1
   or not exists (
     select 1 from public.istisnalar
      where id = v_id and tur::text = 'OKUNAMADI' and cozuldu_at is null
        and plaka = 'ZZ63BN308'
        and ham_yanit ->> 'sonradan_okunan' = 'ZZ63BN308'
        and ham_yanit ->> 'sonradan_sebep' = 'BENZER_ACIK'
        and ham_yanit ->> 'tahmin' = 'ZZ63BN3O8') then
  raise exception 'FAIL 63d: önceki kayıt açık kalıp okunan plakayı taşımadı';
end if;
if (select count(*) from public.notifications
     where tur = 'ISTISNA' and profile_id = u_yonetici) <> v_n
   or not (select bildirim_bekliyor from public.istisnalar where id = v_id) then
  raise exception 'FAIL 63d: bildirim hemen gitti ya da açık kayıt "bildirim bekliyor" değil (045)';
end if;
if exists (select 1 from public.biletler where plaka = 'ZZ63BN308')
   or (select cikis_bekliyor_at from public.biletler where id = v_bilet) is not null then
  raise exception 'FAIL 63d: belirsiz okuma bilet açtı ya da benzer bileti "kapıda" yaptı';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('ORTAK', v_islem, now(), null, null, null) into v_id;
select public.kamera_tek_kapi('ZZ63CK404', v_islem, now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'CIKIS'
   or v_json ->> 'sebep' is distinct from 'ACIK_BILET'
   or (v_json ->> 'bilet_id')::uuid is distinct from v_bilet2 then
  raise exception 'FAIL 63e: okuyan yeniden deneme çıkışı işlemedi (%)', v_json;
end if;
if not exists (select 1 from public.biletler
                where id = v_bilet2 and durum = 'KAPALI' and cikis_kaynak = 'KAMERA'
                  and cikis_at is not null and tahsil_kurus = 0) then
  raise exception 'FAIL 63e: çıkan aracın bileti kamerayla ödemesiz kapanmadı';
end if;
if not exists (
     select 1 from public.istisnalar
      where id = v_id and cozuldu_at is not null and cozuldu_by is null
        and cozum_notu = 'Kamera yeniden denedi ve okudu: ZZ63CK404 → CIKIS (ACIK_BILET)') then
  raise exception 'FAIL 63e: önceki okunamadı kaydı sistemce kapanmadı';
end if;

select count(*) into v_n from public.notifications
 where tur = 'ISTISNA' and profile_id = u_yonetici;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ63TS505', v_islem, now()) into v_json;
select public.kamera_okunamadi('ORTAK', v_islem, now(), 'ZZ63TS5O5', 0.41, null) into v_id;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' then
  raise exception 'FAIL 63f: kurulum — ZZ63TS505 girişi açılmadı (%)', v_json;
end if;
if v_id is not null or exists (select 1 from public.istisnalar where islem_id = v_islem) then
  raise exception 'FAIL 63f: bileti açılmış olay için okunamadı kaydı yazıldı';
end if;
if (select count(*) from public.notifications
     where tur = 'ISTISNA' and profile_id = u_yonetici) <> v_n then
  raise exception 'FAIL 63f: bileti açılmış olay bildirim üretti';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ63BN309', v_islem, now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'ISTISNA'
   or v_json ->> 'sebep' is distinct from 'BENZER_ACIK' then
  raise exception 'FAIL 63g: kurulum — belirsiz okuma kaydı yazılmadı (%)', v_json;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ63BN309', v_islem, now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'ISTISNA'
   or v_json ->> 'sebep' is distinct from 'TEKRAR'
   or (select count(*) from public.istisnalar where islem_id = v_islem) <> 1
   or not exists (
     select 1 from public.istisnalar
      where islem_id = v_islem and tur::text = 'YON_BELIRSIZ'
        and cozuldu_at is null and plaka = 'ZZ63BN309'
        and not (coalesce(ham_yanit, '{}'::jsonb) ? 'sonradan_okunan')) then
  raise exception 'FAIL 63g: olayın kendi kaydı yeniden denemede kısa kesilmedi ya da değişti (%)', v_json;
end if;

foreach v_txt in array array[
  'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)',
  'public.kamera_okunamadi(text, uuid, timestamptz, text, numeric, jsonb)'
] loop
  if not has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 63g: % service_role rolüne kapalı — webhook çağıramaz', v_txt;
  end if;
  if has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('authenticated', v_txt, 'execute') then
    raise exception 'FAIL 63g: % istemciye açık', v_txt;
  end if;
end loop;

if (select count(distinct p.proname) from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname in ('kamera_tek_kapi', 'kamera_okunamadi')
       and p.prosrc like '%pg_advisory_xact_lock(hashtext(''kamera_tek_kapi''))%') <> 2 then
  raise exception 'FAIL 63g: kamera_okunamadi tek kapı kilidini almıyor — yeniden denemeyle yarışabilir';
end if;

raise notice 'PASS 63: tek kapıda kaybolan 422''den sonraki yeniden deneme aracı işliyor, okunamadı kaydı kendiliğinden kapanıyor';

--  64  Kamera fotoğrafı saklanır (042)

perform pg_temp.logout();

v_txt2 := case when to_regprocedure('public.kamera_foto_bagla(uuid, uuid, timestamptz, text, text)') is not null
               then 'public.kamera_foto_bagla(uuid, uuid, timestamptz, text, text)'
               else 'public.kamera_foto_bagla(uuid, uuid, timestamptz, text)' end;
if to_regprocedure(v_txt2) is null then
  raise exception 'FAIL 64a: kamera_foto_bagla yok — 042 koşulmamış';
end if;
if not has_function_privilege('service_role', v_txt2, 'execute') then
  raise exception 'FAIL 64a: kamera_foto_bagla service_role rolüne kapalı — webhook bağlayamaz';
end if;
foreach v_txt in array array['anon', 'authenticated'] loop
  if has_function_privilege(v_txt, v_txt2, 'execute') then
    raise exception 'FAIL 64a: kamera_foto_bagla % rolüne açık', v_txt;
  end if;
end loop;

v_liste := array['ZZ64GA111', 'ZZ64CX222', 'ZZ64KP333', 'ZZ64MB444', 'ZZ64BY555',
                 'ZZ64YB666', 'ZZ64YB668', 'ZZ64OT777'];
if exists (select 1 from public.biletler b, unnest(v_liste) as p(plaka)
            where b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka)) then
  raise exception 'FAIL 64: fixture — ZZ64 plakalarından birine eşit ya da bir karakter yakın bilet var';
end if;

perform set_config('request.jwt.claims',
  json_build_object('sub', u_personel::text, 'role', 'authenticated')::text, true);
begin
  perform public.kamera_foto_bagla(gen_random_uuid(), null, null, 'kamera/x.jpg');
  raise exception 'FAIL 64b: JWT taşıyan çağıran fotoğraf bağlayabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if lower(sqlerrm) not like '%yetkiniz yok%' then
    raise exception 'FAIL 64b: beklenmeyen hata (jwt): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

v_islem := 'abcdef12-3456-4789-abcd-ef1234567890'::uuid;
perform pg_temp.kamera();
foreach v_txt in array array[
  'kamera/' || gen_random_uuid()::text || '.jpg',
  'kamera/' || upper(v_islem::text) || '.jpg',
  'kamera/' || v_islem::text || '.png',
  '../kamera/' || v_islem::text || '.jpg',
  '2026-10-28/giris-34ABC123-1a2b3c4d.jpg'
] loop
  begin
    perform public.kamera_foto_bagla(v_islem, null, null, v_txt);
    raise exception 'FAIL 64b: olaya ait olmayan yol kabul edildi: %', v_txt;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
  end;
end loop;
begin
  perform public.kamera_foto_bagla(v_islem, null, null, null);
  raise exception 'FAIL 64b: boş yol kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.kamera_foto_bagla(null, null, null, 'kamera/' || v_islem::text || '.jpg');
  raise exception 'FAIL 64b: işlem kimliği olmadan kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

v_islem := gen_random_uuid();
v_txt2 := 'kamera/' || v_islem::text || '.jpg';
perform pg_temp.kamera();
select public.bilet_ac('ZZ64GA111', v_islem, 'KAMERA', now()) into v_bilet;
select public.kamera_foto_bagla(v_islem, v_bilet, now(), v_txt2) into v_n;
select public.kamera_foto_bagla(v_islem, v_bilet, now(), v_txt2) into v_n2;
perform pg_temp.logout();
if v_bilet is null or v_n <> 1 or v_n2 <> 0
   or not exists (select 1 from public.biletler
                   where id = v_bilet and giris_foto = v_txt2 and cikis_foto is null) then
  raise exception 'FAIL 64c: kamera bileti fotoğrafını almadı ya da ikinci çağrı değiştirdi (% / %)', v_n, v_n2;
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.bilet_ac('ZZ64CX222', v_islem, 'KAMERA', now() - interval '1 hour') into v_bilet2;
v_islem := gen_random_uuid();
v_txt2 := 'kamera/' || v_islem::text || '.jpg';
v_ts := now() - interval '10 seconds';
select public.kamera_cikis_bildir('ZZ64CX222', v_islem, v_ts) into v_id;
select public.kamera_foto_bagla(v_islem, v_bilet2, v_ts + interval '1 second', v_txt2) into v_n;
select public.kamera_foto_bagla(v_islem, v_bilet2, v_ts, v_txt2) into v_n2;
perform pg_temp.logout();
if v_id is distinct from v_bilet2 or v_n <> 0 or v_n2 <> 1
   or not exists (select 1 from public.biletler
                   where id = v_bilet2 and durum = 'KAPALI' and cikis_kaynak = 'KAMERA'
                     and cikis_foto = v_txt2 and giris_foto is null
                     and cikis_at = v_ts and cikis_bekliyor_at = v_ts) then
  raise exception 'FAIL 64d: kameranın kapattığı biletin çıkış fotoğrafı yanlış bağlandı (% / %)', v_n, v_n2;
end if;
perform pg_temp.kamera();
select public.kamera_foto_bagla(v_islem, v_bilet2, v_ts, v_txt2) into v_n;
perform pg_temp.logout();
if v_n <> 0 then
  raise exception 'FAIL 64d: dolu çıkış fotoğrafı yeniden yazıldı';
end if;

v_islem := gen_random_uuid();
v_txt2 := 'kamera/' || v_islem::text || '.jpg';
perform pg_temp.kamera();
select public.bilet_ac('ZZ64KP333', v_islem, 'KAMERA', now()) into v_bilet;
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
perform public.bilet_iptal(v_bilet, 'Test — 64e');
perform pg_temp.logout();
perform pg_temp.kamera();
select public.kamera_foto_bagla(v_islem, v_bilet, now(), v_txt2) into v_n;
perform pg_temp.logout();
if v_n <> 0 or (select giris_foto from public.biletler where id = v_bilet) is not null then
  raise exception 'FAIL 64e: kapanmış bilete fotoğraf yazıldı';
end if;

v_islem := gen_random_uuid();
v_txt2 := 'kamera/' || v_islem::text || '.jpg';
insert into public.biletler (islem_id, plaka, giris_at, tarife_id)
select v_islem, 'ZZ64MB444', now(), t.id from public.tarifeler t order by t.id limit 1
returning id into v_bilet;
perform pg_temp.kamera();
select public.kamera_foto_bagla(v_islem, v_bilet, now(), v_txt2) into v_n;
perform pg_temp.logout();
if v_n <> 0 or (select giris_foto from public.biletler where id = v_bilet) is not null then
  raise exception 'FAIL 64f: telefonla açılmış bilete kamera fotoğrafı yazıldı';
end if;

v_islem := gen_random_uuid();
v_txt2 := 'kamera/' || v_islem::text || '.jpg';
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now(), null, null, null) into v_id;
select public.kamera_foto_bagla(v_islem, null, null, v_txt2) into v_n;
select public.kamera_foto_bagla(v_islem, null, null, v_txt2) into v_n2;
perform pg_temp.logout();
if v_id is null or v_n <> 1 or v_n2 <> 0
   or (select foto_path from public.istisnalar where id = v_id) is distinct from v_txt2 then
  raise exception 'FAIL 64g: okunamayan plaka kaydı fotoğrafını almadı (% / %)', v_n, v_n2;
end if;

select kamera_gecikme_limiti_dk into v_n2 from public.otopark_ayarlari where id = 1;
v_islem := gen_random_uuid();
v_txt2 := 'kamera/' || v_islem::text || '.jpg';
perform pg_temp.kamera();
select public.bilet_ac('ZZ64BY555', v_islem, 'KAMERA',
         now() - make_interval(mins => coalesce(v_n2, 720) + 60)) into v_bilet;
select public.kamera_foto_bagla(v_islem, v_bilet, now(), v_txt2) into v_n;
perform pg_temp.logout();
if v_bilet is not null or v_n <> 1
   or not exists (select 1 from public.istisnalar
                   where islem_id = v_islem and tur::text = 'BAYAT' and foto_path = v_txt2) then
  raise exception 'FAIL 64g: bayat olay kaydı fotoğrafını almadı (%)', v_n;
end if;

select tek_kapi_giris_yoksay_dk into v_n2 from public.otopark_ayarlari where id = 1;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ64YB666', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
v_bilet := case when v_json ->> 'karar' = 'GIRIS' then (v_json ->> 'bilet_id')::uuid end;
if v_bilet is null then
  raise exception 'FAIL 64: fixture — ZZ64YB666 girişi açılmadı (%)', v_json;
end if;
update public.biletler
   set created_at = now() - make_interval(mins => v_n2 + 1) where id = v_bilet;
v_islem := gen_random_uuid();
v_txt2 := 'kamera/' || v_islem::text || '.jpg';
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ64YB668', v_islem, now()) into v_json;
select public.kamera_foto_bagla(v_islem, (v_json ->> 'bilet_id')::uuid, now(), v_txt2) into v_n;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'ISTISNA'
   or v_json ->> 'sebep' is distinct from 'BENZER_ACIK' or v_n <> 1
   or not exists (select 1 from public.istisnalar
                   where islem_id = v_islem and tur::text = 'YON_BELIRSIZ' and foto_path = v_txt2)
   or (select giris_foto from public.biletler where id = v_bilet) is not null then
  raise exception 'FAIL 64g: tek kapıdaki belirsiz okuma kaydı fotoğrafını almadı (% / %)', v_json, v_n;
end if;

v_islem := gen_random_uuid();
v_txt2 := 'kamera/' || v_islem::text || '.jpg';
perform pg_temp.kamera();
perform public.kamera_okunamadi('ORTAK', v_islem, now(), null, null, null);
select public.kamera_tek_kapi('ZZ64OT777', v_islem, now()) into v_json;
select public.kamera_foto_bagla(v_islem, (v_json ->> 'bilet_id')::uuid, now(), v_txt2) into v_n;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' or v_n <> 2
   or not exists (select 1 from public.biletler
                   where islem_id = v_islem and giris_foto = v_txt2)
   or not exists (select 1 from public.istisnalar
                   where islem_id = v_islem and tur::text = 'OKUNAMADI' and foto_path = v_txt2) then
  raise exception 'FAIL 64h: tek kapıdaki okunamadı + yeniden deneme fotoğrafı iki yere bağlanmadı (% / %)', v_json, v_n;
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_foto_bagla(v_islem, gen_random_uuid(), now(),
         'kamera/' || v_islem::text || '.jpg') into v_n;
perform pg_temp.logout();
if v_n <> 0 then
  raise exception 'FAIL 64i: hiçbir kayda ait olmayan olay % yere bağlandı', v_n;
end if;

raise notice 'PASS 64: kamera fotoğrafı yalnızca olayın kendi biletine, damgasına ya da kaydına, boşsa ve bir kez bağlanıyor';

--  65  Fotoğraf temizliği Storage API ile (043)
--  025'in gece işi saklama süresini aşan fotoğrafları `delete from
perform pg_temp.logout();

if to_regprocedure('public.foto_temizlik_listesi(integer)') is null
   or to_regprocedure('public.foto_temizlik_hata(text)') is null
   or to_regprocedure('public.foto_temizlik_tetikle()') is null
   or to_regclass('public.foto_temizlik_ayar') is null then
  raise exception 'FAIL 65a: fotoğraf temizliği yok — 043 koşulmamış';
end if;

foreach v_txt in array array['public.foto_temizlik_listesi(integer)',
                             'public.foto_temizlik_hata(text)'] loop
  if has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('authenticated', v_txt, 'execute') then
    raise exception 'FAIL 65b: % istemciye açık', v_txt;
  end if;
  if not has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 65b: % foto-temizle''ye (service_role) kapalı', v_txt;
  end if;
end loop;
if has_table_privilege('anon', 'public.foto_temizlik_ayar', 'select')
   or has_table_privilege('authenticated', 'public.foto_temizlik_ayar', 'select')
   or has_table_privilege('authenticated', 'public.foto_temizlik_ayar', 'insert')
   or has_table_privilege('authenticated', 'public.foto_temizlik_ayar', 'update') then
  raise exception 'FAIL 65b: temizliğin gizli anahtarı istemciye açık';
end if;

v_txt := pg_get_functiondef('public.run_gunluk_bakim()'::regprocedure);
if v_txt ~* 'delete\s+from\s+storage\.objects' then
  raise exception 'FAIL 65c: run_gunluk_bakim fotoğrafları hâlâ SQL ile siliyor';
end if;
if position('foto_temizlik_tetikle' in v_txt) = 0 then
  raise exception 'FAIL 65c: run_gunluk_bakim fotoğraf temizliğini tetiklemiyor';
end if;
if v_txt !~* 'set\s+giris_foto\s*=\s*null' or v_txt !~* 'set\s+cikis_foto\s*=\s*null'
   or v_txt !~* 'set\s+foto_path\s*=\s*null' then
  raise exception 'FAIL 65c: run_gunluk_bakim eski fotoğraf yollarını artık boşaltmıyor';
end if;
select string_agg(p.proname, ', ') into v_txt2
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.prokind in ('f', 'p')
   and pg_get_functiondef(p.oid) ~* 'delete\s+from\s+storage\.objects';
if v_txt2 is not null then
  raise exception 'FAIL 65c: SQL ile storage silen fonksiyon kaldı: %', v_txt2;
end if;

insert into storage.buckets (id, name, public)
values ('zz-test-65', 'zz-test-65', false)
on conflict (id) do nothing;
insert into storage.objects (bucket_id, name, created_at, updated_at, metadata) values
  ('plaka-foto', 'zz-test-65/a-cok-eski.jpg', '2000-01-01', '2000-01-01', '{"size": 100}'),
  ('plaka-foto', 'zz-test-65/b-cok-eski.jpg', '2000-01-02', '2000-01-02', '{"size": 100}'),
  ('plaka-foto', 'zz-test-65/c-11-gun.jpg', now() - interval '11 days',
                 now() - interval '11 days', '{"size": 100}'),
  ('plaka-foto', 'zz-test-65/d-9-gun.jpg', now() - interval '9 days',
                 now() - interval '9 days', '{"size": 100}'),
  ('zz-test-65', 'zz-test-65/e-baska-kova.jpg', '2000-01-01', '2000-01-01', '{"size": 100}');
update public.otopark_ayarlari set foto_saklama_gun = 10 where id = 1;

perform pg_temp.kamera();
select coalesce(array_agg(x), '{}'::text[]) into v_liste
  from public.foto_temizlik_listesi(5000) as t(x);
perform pg_temp.logout();
if not ('zz-test-65/a-cok-eski.jpg' = any(v_liste)
        and 'zz-test-65/b-cok-eski.jpg' = any(v_liste)) then
  raise exception 'FAIL 65d: saklama süresini (10 gün) aşan fotoğraf listede yok';
end if;
if not ('zz-test-65/c-11-gun.jpg' = any(v_liste))
   and (cardinality(v_liste) < 1000
        or exists (select 1 from storage.objects o
                    where o.bucket_id = 'plaka-foto' and o.name = any(v_liste)
                      and o.created_at > now() - interval '11 days')) then
  raise exception 'FAIL 65d: saklama süresini (10 gün) aşan fotoğraf listede yok';
end if;
if 'zz-test-65/d-9-gun.jpg' = any(v_liste) then
  raise exception 'FAIL 65d: saklama süresi dolmamış (9 gün) fotoğraf silinecekler listesinde';
end if;
if 'zz-test-65/e-baska-kova.jpg' = any(v_liste) then
  raise exception 'FAIL 65d: başka kovadaki dosya silinecekler listesinde';
end if;
if cardinality(v_liste) > 1000 then
  raise exception 'FAIL 65d: liste 1000''i aştı (%)', cardinality(v_liste);
end if;

perform pg_temp.kamera();
select array_agg(x order by o) into v_liste
  from public.foto_temizlik_listesi(2) with ordinality as t(x, o);
select count(*) into v_n from public.foto_temizlik_listesi(-5);
perform pg_temp.logout();
if v_liste is distinct from array['zz-test-65/a-cok-eski.jpg', 'zz-test-65/b-cok-eski.jpg'] then
  raise exception 'FAIL 65d: limit/sıra yanlış — en eski ikisi beklenirken %', v_liste;
end if;
if v_n <> 0 then
  raise exception 'FAIL 65d: eksi limit % satır döndürdü', v_n;
end if;

update public.otopark_ayarlari set foto_saklama_gun = 30 where id = 1;
perform pg_temp.kamera();
select coalesce(array_agg(x), '{}'::text[]) into v_liste
  from public.foto_temizlik_listesi(1000) as t(x);
perform pg_temp.logout();
if 'zz-test-65/c-11-gun.jpg' = any(v_liste) then
  raise exception 'FAIL 65d: ayar 30 gün iken 11 günlük fotoğraf listede — ayara uyulmuyor';
end if;

update public.otopark_ayarlari set foto_saklama_gun = 1 where id = 1;
select count(*) into v_n from storage.objects where name like 'zz-test-65/%';
perform public.run_gunluk_bakim();
select count(*) into v_n2 from storage.objects where name like 'zz-test-65/%';
if v_n2 <> v_n then
  raise exception 'FAIL 65e: gece işi storage.objects''ten SQL ile % satır sildi', v_n - v_n2;
end if;
update public.otopark_ayarlari set foto_saklama_gun = 30 where id = 1;

delete from public.foto_temizlik_ayar;
delete from public.notifications
 where tur = 'KAMERA' and baslik in ('Fotoğraf temizliği kurulmamış',
                                     'Fotoğraf temizliği başarısız');
perform public.foto_temizlik_tetikle();
perform public.foto_temizlik_tetikle();
select count(*) into v_n from public.notifications
 where profile_id = u_yonetici and tur = 'KAMERA'
   and baslik = 'Fotoğraf temizliği kurulmamış';
if v_n <> 1 then
  raise exception 'FAIL 65f: kurulmamış temizlik için % uyarı (1 beklenirdi)', v_n;
end if;
select count(*) into v_n from public.notifications
 where profile_id = u_personel and baslik like 'Fotoğraf temizliği%';
if v_n <> 0 then
  raise exception 'FAIL 65f: temizlik uyarısı Personele gitti';
end if;

delete from public.notifications where baslik = 'Fotoğraf temizliği kurulmamış';
insert into public.foto_temizlik_ayar (id, url, gizli)
values (1, 'https://zz-test-65.invalid/functions/v1/foto-temizle', repeat('x', 32));
perform public.foto_temizlik_tetikle();
select count(*) into v_n from public.notifications
 where baslik = 'Fotoğraf temizliği kurulmamış';
if v_n <> 0 then
  raise exception 'FAIL 65g: kurulu temizlik yine de "kurulmamış" uyarısı yazdı';
end if;
if to_regclass('net.http_request_queue') is not null then
  execute 'select count(*), max(headers ->> ''x-temizlik-secret'')
             from net.http_request_queue where url = $1'
    into v_n, v_txt
    using 'https://zz-test-65.invalid/functions/v1/foto-temizle';
  if v_n <> 1 or v_txt is distinct from repeat('x', 32) then
    raise exception 'FAIL 65g: istek kuyruğa gizli başlıkla girmedi (% satır)', v_n;
  end if;
else
  raise notice '     (65g: net.http_request_queue yok — kuyruk kontrolü atlandı)';
end if;

perform pg_temp.kamera();
perform public.foto_temizlik_hata('Storage 503 ' || repeat('y', 1000));
perform public.foto_temizlik_hata('ikinci hata');
perform pg_temp.logout();
select count(*), max(govde) into v_n, v_txt from public.notifications
 where profile_id = u_yonetici and tur = 'KAMERA'
   and baslik = 'Fotoğraf temizliği başarısız';
if v_n <> 1 then
  raise exception 'FAIL 65h: temizlik hatası için % uyarı (1 beklenirdi)', v_n;
end if;
if position('Storage 503' in v_txt) = 0 or length(v_txt) > 400 then
  raise exception 'FAIL 65h: uyarı metni hatayı taşımıyor ya da çok uzun (% karakter)', length(v_txt);
end if;

raise notice 'PASS 65: fotoğraflar SQL ile değil Storage API ile silinir; liste saklama ayarına uyar; kurulum eksikliği ve hata Yöneticiye günde bir kez söylenir';

--  66  Okunamayan plakadan tek dokunuşla giriş (044)
perform pg_temp.logout();
if to_regprocedure('public.istisna_bilet_ac(uuid,text)') is null then
  raise exception 'FAIL 66: istisna_bilet_ac yok — 044 çalıştırılmadı';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now() - interval '10 minutes',
                               'ZZ66GR1O1', 0.42, null) into v_id;
perform pg_temp.logout();
update public.istisnalar set foto_path = 'kamera/' || v_islem || '.jpg' where id = v_id;
v_yer := public.bos_park_yeri();
perform pg_temp.login(u_personel);
select public.istisna_bilet_ac(v_id, ' zz 66 gr 101 ') into v_json;
perform pg_temp.logout();
v_bilet := (v_json ->> 'bilet_id')::uuid;
if v_bilet is null or (v_json ->> 'zaten_vardi')::boolean is distinct from false
   or v_json ->> 'plaka' is distinct from 'ZZ66GR101' then
  raise exception 'FAIL 66a: beklenmeyen dönüş %', v_json;
end if;
if not exists (
  select 1 from public.biletler b
   where b.id = v_bilet and b.durum = 'ACIK' and b.plaka = 'ZZ66GR101'
     and b.islem_id = v_islem
     and b.giris_at = now() - interval '10 minutes'
     and b.kaynak_zaman = now() - interval '10 minutes'
     and b.gecikmeli_kayit
     and b.giris_by = u_personel and b.giris_kaynak = 'MOBIL'
     and b.giris_foto = 'kamera/' || v_islem || '.jpg'
     and b.park_yeri_id is not distinct from v_yer) then
  raise exception 'FAIL 66a: bilet yanlış açıldı (zaman/kaynak/foto/yer)';
end if;
if (v_json ->> 'yer_kod') is distinct from (select p.kod from public.park_yerleri p where p.id = v_yer) then
  raise exception 'FAIL 66a: yer kodu dönmedi (%)', v_json;
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_by = u_personel and cozuldu_at is not null
                  and cozum_notu = 'Bilet açıldı: ZZ66GR101') then
  raise exception 'FAIL 66a: kayıt personel adına notla kapanmadı';
end if;
select count(*) into v_n from public.audit_log
 where action = 'istisna_bilet_acildi' and row_id = v_bilet and actor = u_personel;
if v_n <> 1 then
  raise exception 'FAIL 66a: % denetim satırı (1 beklenirdi)', v_n;
end if;

perform pg_temp.login(u_personel);
select public.istisna_bilet_ac(v_id, 'ZZ66FARK1') into v_json;
perform pg_temp.logout();
if (v_json ->> 'bilet_id')::uuid is distinct from v_bilet
   or (v_json ->> 'zaten_vardi')::boolean is distinct from true then
  raise exception 'FAIL 66b: tekrar dokunuş aynı bileti döndürmedi (%)', v_json;
end if;
select count(*) into v_n from public.biletler where islem_id = v_islem;
if v_n <> 1 or exists (select 1 from public.biletler where plaka = 'ZZ66FARK1') then
  raise exception 'FAIL 66b: tekrar dokunuş ikinci bilet açtı';
end if;
if (select cozum_notu from public.istisnalar where id = v_id) is distinct from 'Bilet açıldı: ZZ66GR101' then
  raise exception 'FAIL 66b: tekrar dokunuş kapanış notunu değiştirdi';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now(), null, null, null) into v_id2;
perform pg_temp.logout();
foreach v_txt in array array[u_pending::text, u_disabled::text] loop
  perform pg_temp.login(v_txt::uuid);
  begin
    perform public.istisna_bilet_ac(v_id2, 'ZZ66YT202');
    raise exception 'FAIL 66c: yetkisiz kullanıcı bilet açtı';
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    if lower(sqlerrm) not like '%yetkiniz yok%' then
      raise exception 'FAIL 66c: yanlış ret sebebi: %', sqlerrm;
    end if;
  end;
  perform pg_temp.logout();
end loop;
if exists (select 1 from public.biletler where islem_id = v_islem)
   or exists (select 1 from public.istisnalar where id = v_id2 and cozuldu_at is not null) then
  raise exception 'FAIL 66c: reddedilen çağrı iz bıraktı';
end if;

select public.istisna_yaz('ACIK_BILET_YOK', 'CIKIS', 'ZZ66AB404', 'KAMERA',
                          gen_random_uuid(), null, null, now()) into v_id;
perform pg_temp.login(u_personel);
begin
  perform public.istisna_bilet_ac(v_id, 'ZZ66AB404');
  raise exception 'FAIL 66d: açık bilet yok kaydından giriş açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Bu kayıttan giriş açılamaz%' then
    raise exception 'FAIL 66d: yanlış ret sebebi: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.biletler where plaka = 'ZZ66AB404')
   or exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 66d: reddedilen çağrı iz bıraktı';
end if;

perform pg_temp.login(u_personel);
perform public.bilet_ac('ZZ66IC303', gen_random_uuid());
begin
  perform public.istisna_bilet_ac(v_id2, 'ZZ66IC303');
  raise exception 'FAIL 66e: içerideki plakaya ikinci bilet açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten açık bir bilet var%' then
    raise exception 'FAIL 66e: yanlış ret sebebi: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.biletler where islem_id = v_islem)
   or exists (select 1 from public.istisnalar where id = v_id2 and cozuldu_at is not null) then
  raise exception 'FAIL 66e: başarısız çağrı bilet açtı ya da kaydı kapattı';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now() - interval '3 minutes', null, null, null) into v_id;
select public.bilet_ac('ZZ66KM505', v_islem, 'KAMERA', now() - interval '3 minutes') into v_bilet2;
perform pg_temp.logout();
select giris_at into v_ts from public.biletler where id = v_bilet2;
perform pg_temp.login(u_personel);
select public.istisna_bilet_ac(v_id, 'ZZ66XX999') into v_json;
perform pg_temp.logout();
if (v_json ->> 'bilet_id')::uuid is distinct from v_bilet2
   or (v_json ->> 'zaten_vardi')::boolean is distinct from true
   or v_json ->> 'plaka' is distinct from 'ZZ66KM505' then
  raise exception 'FAIL 66f: kameranın bileti dönmedi (%)', v_json;
end if;
if exists (select 1 from public.biletler where plaka = 'ZZ66XX999')
   or not exists (select 1 from public.biletler
                   where id = v_bilet2 and plaka = 'ZZ66KM505' and giris_at = v_ts
                     and giris_kaynak = 'KAMERA') then
  raise exception 'FAIL 66f: kameranın biletine dokunuldu ya da yeni bilet açıldı';
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_at is not null and cozuldu_by is null
                  and cozum_notu = 'Kamera yeniden denedi ve okudu: ZZ66KM505 → GIRIS') then
  raise exception 'FAIL 66f: kayıt kamera notuyla kendiliğinden kapanmadı (045)';
end if;

select coalesce(kamera_gecikme_limiti_dk, 720) into v_n2 from public.otopark_ayarlari where id = 1;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now() + interval '1 hour', null, null, null) into v_id;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
select public.istisna_bilet_ac(v_id, 'ZZ66IL606') into v_json;
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = (v_json ->> 'bilet_id')::uuid and giris_at = now()
                  and not gecikmeli_kayit) then
  raise exception 'FAIL 66g: ileri saatli olay bileti ileri tarihe yazdı';
end if;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now() - make_interval(mins => v_n2 + 60),
                               null, null, null) into v_id;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
select public.istisna_bilet_ac(v_id, 'ZZ66GR707') into v_json;
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = (v_json ->> 'bilet_id')::uuid and giris_at = now()) then
  raise exception 'FAIL 66g: sınırdan eski saatli olay bileti geçmişe yazdı';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now() - make_interval(mins => v_n2 + 60),
                               null, null, null) into v_id;
perform pg_temp.logout();
update public.istisnalar set alindi_zaman = now() - make_interval(mins => v_n2 + 60) where id = v_id;
perform pg_temp.login(u_personel);
begin
  perform public.istisna_bilet_ac(v_id, 'ZZ66ES808');
  raise exception 'FAIL 66g2: çok eski kayıttan bilet açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%çok eski%' then
    raise exception 'FAIL 66g2: yanlış ret sebebi: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.biletler where islem_id = v_islem)
   or exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 66g2: reddedilen çağrı iz bıraktı';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now(), null, null, null) into v_id;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.istisna_coz(v_id, 'Test 66h');
begin
  perform public.istisna_bilet_ac(v_id, 'ZZ66KP909');
  raise exception 'FAIL 66h: kapatılmış kayıttan bilet açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten kapatılmış%' then
    raise exception 'FAIL 66h: yanlış ret sebebi: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.biletler where islem_id = v_islem) then
  raise exception 'FAIL 66h: kapatılmış kayıttan bilet açıldı';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('ORTAK', v_islem, now() - interval '1 minute', null, null, null) into v_id;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
select public.istisna_bilet_ac(v_id, 'ZZ66TK111') into v_json;
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = (v_json ->> 'bilet_id')::uuid and plaka = 'ZZ66TK111'
                  and islem_id = v_islem and giris_at = now() - interval '1 minute'
                  and not gecikmeli_kayit)
   or not exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 66i: tek kapı kaydından giriş açılmadı';
end if;

if has_function_privilege('anon', 'public.istisna_bilet_ac(uuid,text)', 'execute')
   or has_function_privilege('service_role', 'public.istisna_bilet_ac(uuid,text)', 'execute')
   or not has_function_privilege('authenticated', 'public.istisna_bilet_ac(uuid,text)', 'execute') then
  raise exception 'FAIL 66j: istisna_bilet_ac yetkileri yanlış';
end if;

raise notice 'PASS 66: okunamayan plakadan giriş tek işlemde açılır, kameranın gördüğü ana yazılır, saati bozuk/eski kayıt bileti geçmişe yazamaz, tekrar dokunuş ikinci bilet açmaz';

--  67  Okunamayan plaka bildirimi: yeniden denemelerden SONRA, herkese (045)
perform pg_temp.logout();
if to_regprocedure('public.istisna_bildirim_gonder()') is null then
  raise exception 'FAIL 67: istisna_bildirim_gonder yok — 045 çalıştırılmadı';
end if;

update public.istisnalar set bildirim_bekliyor = false where bildirim_bekliyor;
update public.profiles set notif_prefs = coalesce(notif_prefs, '{}'::jsonb) - 'ISTISNA'
 where id in (u_yonetici, u_personel, u_personel2);

select jsonb_build_object(
         'y',  count(*) filter (where profile_id = u_yonetici),
         'p',  count(*) filter (where profile_id = u_personel),
         'p2', count(*) filter (where profile_id = u_personel2),
         'b',  count(*) filter (where profile_id = u_pending),
         'd',  count(*) filter (where profile_id = u_disabled))
  into v_json
  from public.notifications where tur = 'ISTISNA';

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now(), null, null, null) into v_id;
perform pg_temp.logout();
if (select count(*) from public.notifications where tur = 'ISTISNA'
     and profile_id in (u_yonetici, u_personel, u_personel2))
   <> (v_json ->> 'y')::int + (v_json ->> 'p')::int + (v_json ->> 'p2')::int
   or not (select bildirim_bekliyor from public.istisnalar where id = v_id) then
  raise exception 'FAIL 67a: bildirim hemen gitti ya da kayıt bekliyor işaretli değil';
end if;

perform public.istisna_bildirim_gonder();
if (select count(*) from public.notifications where tur = 'ISTISNA'
     and profile_id in (u_yonetici, u_personel, u_personel2))
   <> (v_json ->> 'y')::int + (v_json ->> 'p')::int + (v_json ->> 'p2')::int
   or not (select bildirim_bekliyor from public.istisnalar where id = v_id) then
  raise exception 'FAIL 67b: 3 dakika dolmadan bildirim gitti';
end if;

update public.istisnalar set created_at = now() - interval '4 minutes' where id = v_id;
update public.profiles set notif_prefs = coalesce(notif_prefs, '{}'::jsonb) || '{"ISTISNA": false}'::jsonb
 where id = u_personel2;
perform public.istisna_bildirim_gonder();
perform public.istisna_bildirim_gonder();
if (select count(*) from public.notifications where tur = 'ISTISNA' and profile_id = u_yonetici
      and baslik = 'Çözülmemiş kayıt' and govde = 'OKUNAMADI — plaka okunamadı' and link = '/istisnalar')
     < 1
   or (select count(*) from public.notifications where tur = 'ISTISNA' and profile_id = u_yonetici)
     <> (v_json ->> 'y')::int + 1
   or (select count(*) from public.notifications where tur = 'ISTISNA' and profile_id = u_personel)
     <> (v_json ->> 'p')::int + 1
   or (select count(*) from public.notifications where tur = 'ISTISNA' and profile_id = u_personel2)
     <> (v_json ->> 'p2')::int
   or (select count(*) from public.notifications where tur = 'ISTISNA' and profile_id = u_pending)
     <> (v_json ->> 'b')::int
   or (select count(*) from public.notifications where tur = 'ISTISNA' and profile_id = u_disabled)
     <> (v_json ->> 'd')::int then
  raise exception 'FAIL 67c: bildirim herkese tek kez gitmedi (ya da gitmemesi gerekene gitti)';
end if;
if (select bildirim_bekliyor from public.istisnalar where id = v_id) then
  raise exception 'FAIL 67c: gönderilen bildirimin işareti inmedi';
end if;

if public.bildirim_yonetici_turu('ISTISNA') then
  raise exception 'FAIL 67d: ISTISNA hâlâ yalnızca Yönetici türü';
end if;
perform pg_temp.login(u_personel);
select count(*) into v_n from public.notifications where tur = 'ISTISNA';
perform pg_temp.logout();
if v_n < 1 then
  raise exception 'FAIL 67d: personel kendi ISTISNA bildirimini göremiyor';
end if;

select count(*) into v_n from public.notifications where tur = 'ISTISNA' and profile_id = u_yonetici;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now(), null, null, null) into v_id2;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.istisna_coz(v_id2, 'Test 67e');
perform pg_temp.logout();
update public.istisnalar set created_at = now() - interval '4 minutes' where id = v_id2;
perform public.istisna_bildirim_gonder();
if (select count(*) from public.notifications where tur = 'ISTISNA' and profile_id = u_yonetici) <> v_n
   or (select bildirim_bekliyor from public.istisnalar where id = v_id2) then
  raise exception 'FAIL 67e: kapatılmış kayıt için bildirim gitti ya da işaret inmedi';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
perform public.kamera_okuma_hatasi('GIRIS', v_islem, now(), 'Test 67f', true, null);
perform pg_temp.logout();
select id into v_id2 from public.istisnalar where islem_id = v_islem;
if v_id2 is null or (select bildirim_bekliyor from public.istisnalar where id = v_id2) then
  raise exception 'FAIL 67f: arıza kaydı yazılmadı ya da bildirim bekliyor işaretli';
end if;
update public.istisnalar set created_at = now() - interval '4 minutes' where id = v_id2;
perform public.istisna_bildirim_gonder();
if (select count(*) from public.notifications where tur = 'ISTISNA' and profile_id = u_yonetici) <> v_n then
  raise exception 'FAIL 67f: arıza kaydı araç başına bildirim üretti';
end if;

select count(*) into v_n2 from public.notifications where tur = 'ISTISNA' and profile_id = u_personel;
select public.istisna_yaz('ACIK_BILET_YOK', 'CIKIS', 'ZZ67AB707', 'KAMERA',
                          gen_random_uuid(), null, null, now()) into v_id2;
if (select count(*) from public.notifications where tur = 'ISTISNA' and profile_id = u_yonetici) <> v_n + 1
   or (select count(*) from public.notifications where tur = 'ISTISNA' and profile_id = u_personel) <> v_n2
   or (select bildirim_bekliyor from public.istisnalar where id = v_id2) then
  raise exception 'FAIL 67g: açık bilet yok kaydı hemen ve yalnızca Yöneticiye gitmedi';
end if;

select count(*) into v_n from public.notifications where tur = 'ISTISNA' and profile_id = u_yonetici;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now(), null, null, null) into v_id2;
select public.bilet_ac('ZZ67GR808', v_islem, 'KAMERA', now()) into v_bilet;
perform pg_temp.logout();
if v_bilet is null or not exists (
     select 1 from public.istisnalar
      where id = v_id2 and cozuldu_at is not null and cozuldu_by is null
        and cozum_notu = 'Kamera yeniden denedi ve okudu: ZZ67GR808 → GIRIS') then
  raise exception 'FAIL 67h: giriş şeridinde kameranın açtığı bilet kaydı kapatmadı';
end if;
update public.istisnalar set created_at = now() - interval '4 minutes' where id = v_id2;
perform public.istisna_bildirim_gonder();
if (select count(*) from public.notifications where tur = 'ISTISNA' and profile_id = u_yonetici) <> v_n then
  raise exception 'FAIL 67h: kendiliğinden kapanan kayıt için bildirim gitti';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now(), null, null, null) into v_id2;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.bilet_ac('ZZ67MB909', v_islem);
perform pg_temp.logout();
if (select cozuldu_at from public.istisnalar where id = v_id2) is not null then
  raise exception 'FAIL 67i: elle açılan bilet kaydı tetikle kapattı';
end if;

if to_regclass('cron.job') is not null and not exists (
     select 1 from cron.job
      where jobname = 'otopark-istisna-bildirim' and schedule = '* * * * *'
        and command like '%istisna_bildirim_gonder%') then
  raise exception 'FAIL 67j: otopark-istisna-bildirim işi kurulu değil';
end if;

raise notice 'PASS 67: okunamayan plaka bildirimi 3 dk bekler, kayıt hâlâ açıksa herkese bir kez gider; kendiliğinden kapanan kayıt (giriş şeridi dâhil) hiç bildirim üretmez';

--  68  Giriş saatini düzelt (046)
perform pg_temp.logout();
if to_regprocedure('public.bilet_giris_duzelt(uuid, timestamptz, text)') is null then
  raise exception 'FAIL 68: bilet_giris_duzelt yok — 046 çalıştırılmadı';
end if;
if not exists (select 1 from public.profiles
                where id = u_personel and rol = 'PERSONEL' and durum = 'ACTIVE') then
  raise exception 'FAIL 68: fixture — u_personel aktif bir Personel değil';
end if;

update public.profiles set notif_prefs = coalesce(notif_prefs, '{}'::jsonb) - 'UCRET_DEGISIKLIGI'
 where id in (u_yonetici, u_personel2);

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
select gen_random_uuid(), 'ZZ68GRS01', now() - interval '2 hours', t.id, 'ACIK'
  from public.tarifeler t where t.gecerli_bitis is null order by t.id limit 1
returning id, giris_at into v_bilet, v_ts;

foreach v_id in array array[u_pending, u_disabled] loop
  perform pg_temp.login(v_id);
  begin
    perform public.bilet_giris_duzelt(v_bilet, now() - interval '3 hours', 'Test 68a');
    raise exception 'FAIL 68a: rolsüz/devre dışı kullanıcı giriş saatini değiştirdi';
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    if sqlerrm not like '%Yetkiniz yok%' then
      raise exception 'FAIL 68a: beklenmeyen hata: %', sqlerrm;
    end if;
  end;
  perform pg_temp.logout();
end loop;

perform pg_temp.login(u_personel);
foreach v_txt in array array['ileri', 'eski', 'sebep_bos', 'sebep_null', 'saat_null'] loop
  begin
    case v_txt
      when 'ileri' then
        perform public.bilet_giris_duzelt(v_bilet, now() + interval '5 minutes', 'Test 68b');
      when 'eski' then
        perform public.bilet_giris_duzelt(v_bilet, now() - interval '1 year 1 day', 'Test 68c');
      when 'sebep_bos' then
        perform public.bilet_giris_duzelt(v_bilet, now() - interval '3 hours', '   ');
      when 'sebep_null' then
        perform public.bilet_giris_duzelt(v_bilet, now() - interval '3 hours', null);
      else
        perform public.bilet_giris_duzelt(v_bilet, null, 'Test 68e');
    end case;
    raise exception 'FAIL 68b-e: % girdisi kabul edildi', v_txt;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    v_txt2 := case v_txt
                when 'ileri'      then '%ileri bir zaman%'
                when 'eski'       then '%bir yıldan eski%'
                when 'saat_null'  then '%Giriş saati boş%'
                else '%Sebep zorunlu%' end;
    if sqlerrm not like v_txt2 then
      raise exception 'FAIL 68b-e: % için beklenmeyen hata: %', v_txt, sqlerrm;
    end if;
  end;
end loop;
perform pg_temp.logout();
if (select giris_at from public.biletler where id = v_bilet) is distinct from v_ts then
  raise exception 'FAIL 68a-e: reddedilen çağrı giriş saatini değiştirdi';
end if;
if exists (select 1 from public.audit_log
            where action = 'bilet_giris_duzeltildi' and row_id = v_bilet) then
  raise exception 'FAIL 68a-e: reddedilen çağrı audit_log''a yazdı';
end if;

v_ts2 := date_trunc('minute', now()) - interval '3 hours';
perform pg_temp.login(u_personel);
perform public.bilet_giris_duzelt(v_bilet, v_ts2, '  Kamera geç okudu  ');
perform pg_temp.logout();
if (select giris_at from public.biletler where id = v_bilet) is distinct from v_ts2 then
  raise exception 'FAIL 68f: giriş saati değişmedi';
end if;
if not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK') then
  raise exception 'FAIL 68f: bilet açık kalmadı';
end if;
if (select count(*) from public.audit_log
     where action = 'bilet_giris_duzeltildi' and row_id = v_bilet and actor = u_personel
       and (detay ->> 'eski')::timestamptz = v_ts
       and (detay ->> 'yeni')::timestamptz = v_ts2
       and detay ->> 'sebep' = 'Kamera geç okudu'
       and detay ->> 'plaka' = 'ZZ68GRS01') <> 1 then
  raise exception 'FAIL 68f: değişiklik audit_log''a eski/yeni/sebep ile yazılmadı';
end if;
if (select count(*) from public.notifications
     where profile_id = u_yonetici and tur = 'UCRET_DEGISIKLIGI'
       and link = '/gise/bilet/' || v_bilet
       and baslik = 'Giriş saati değiştirildi'
       and govde like 'ZZ68GRS01 — %Kamera geç okudu') <> 1 then
  raise exception 'FAIL 68f: Yöneticiye tek bir giriş saati bildirimi gitmedi';
end if;
if not exists (select 1 from public.profiles
                where id in (u_personel, u_personel2) and rol = 'PERSONEL' and durum = 'ACTIVE') then
  raise exception 'FAIL 68f: fixture — Personel rolünde test kullanıcısı kalmadı';
end if;
if exists (select 1 from public.notifications n
             join public.profiles p on p.id = n.profile_id
            where p.id in (u_personel, u_personel2) and p.rol = 'PERSONEL'
              and n.link = '/gise/bilet/' || v_bilet) then
  raise exception 'FAIL 68f: Personel giriş saati bildirimi aldı';
end if;
if exists (select 1 from public.profiles p
            where p.id in (u_personel, u_personel2)
              and p.rol = 'YONETICI' and p.durum = 'ACTIVE'
              and (select count(*) from public.notifications n
                    where n.profile_id = p.id and n.tur = 'UCRET_DEGISIKLIGI'
                      and n.link = '/gise/bilet/' || v_bilet) <> 1) then
  raise exception 'FAIL 68f: her aktif Yöneticiye tek bir giriş saati bildirimi gitmedi';
end if;

perform pg_temp.login(u_personel);
perform public.bilet_giris_duzelt(v_bilet, v_ts2, 'Test 68g');
perform pg_temp.logout();
if (select count(*) from public.audit_log
     where action = 'bilet_giris_duzeltildi' and row_id = v_bilet) <> 1
   or (select count(*) from public.notifications
        where profile_id = u_yonetici and link = '/gise/bilet/' || v_bilet) <> 1 then
  raise exception 'FAIL 68g: aynı saat ikinci iz ya da bildirim yazdı';
end if;

perform pg_temp.login(u_yonetici);
perform public.bilet_giris_duzelt(v_bilet, v_ts2 - interval '30 minutes', 'Test 68h');
perform pg_temp.logout();
if (select count(*) from public.audit_log
     where action = 'bilet_giris_duzeltildi' and row_id = v_bilet) <> 2 then
  raise exception 'FAIL 68h: Yöneticinin değişikliği audit_log''a yazılmadı';
end if;
if (select count(*) from public.notifications
     where profile_id = u_yonetici and link = '/gise/bilet/' || v_bilet) <> 1 then
  raise exception 'FAIL 68h: Yönetici kendi değişikliği için bildirim aldı';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum,
                             indirim_kurus, puan_kullanilan)
select gen_random_uuid(), 'ZZ68GRS02', now() - interval '5 hours', t.id, 'ACIK', 100000000, 1
  from public.tarifeler t where t.gecerli_bitis is null order by t.id limit 1
returning id, giris_at into v_bilet2, v_ts;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_giris_duzelt(v_bilet2, now() - interval '1 minute', 'Test 68i');
  raise exception 'FAIL 68i: puanı aşan ücrete düşüren saat kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%puan%' then
    raise exception 'FAIL 68i: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if (select giris_at from public.biletler where id = v_bilet2) is distinct from v_ts then
  raise exception 'FAIL 68i: reddedilen çağrı giriş saatini değiştirdi';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, iptal_sebep)
select gen_random_uuid(), 'ZZ68GRS03', now() - interval '5 hours', t.id, 'IPTAL', 'Test 68j'
  from public.tarifeler t where t.gecerli_bitis is null order by t.id limit 1
returning id into v_id2;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_giris_duzelt(v_id2, now() - interval '6 hours', 'Test 68j');
  raise exception 'FAIL 68j: kapanmış biletin giriş saati değişti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%açık değil%' then
    raise exception 'FAIL 68j: beklenmeyen hata: %', sqlerrm;
  end if;
end;
begin
  perform public.bilet_giris_duzelt(gen_random_uuid(), now() - interval '6 hours', 'Test 68j');
  raise exception 'FAIL 68j: olmayan bilet için hata verilmedi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%bulunamadı%' then
    raise exception 'FAIL 68j: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

if not has_function_privilege('authenticated',
     'public.bilet_giris_duzelt(uuid, timestamptz, text)', 'execute') then
  raise exception 'FAIL 68k: bilet_giris_duzelt authenticated rolüne kapalı';
end if;
foreach v_txt in array array['anon', 'service_role'] loop
  if has_function_privilege(v_txt, 'public.bilet_giris_duzelt(uuid, timestamptz, text)', 'execute') then
    raise exception 'FAIL 68k: bilet_giris_duzelt % rolüne açık', v_txt;
  end if;
end loop;

raise notice 'PASS 68: giriş saati yalnızca aktif personelce, yalnızca açık bilette, sebeple düzeltilir; ileri/çok eski saat ve puanı aşan ücret reddedilir; iz yazılır, Yöneticiye bildirim gider';

--  69  Edge Function'ların tablo yetkileri yazılı (047)
perform pg_temp.logout();
foreach v_txt in array array[
  'public.profiles:SELECT',            -- plaka-oku, send-push: rol/durum/tercih
  'public.otopark_ayarlari:SELECT',    -- kamera-webhook, plaka-oku: ayarlar
  'public.biletler:SELECT',            -- kamera-webhook: açık bilet sayımı
  'public.plaka_okuma_log:SELECT',     -- okuma sınırı sayımı
  'public.plaka_okuma_log:INSERT',     -- her okuma kaydı
  'public.push_subscriptions:SELECT',  -- send-push: aboneler
  'public.push_subscriptions:DELETE',  -- send-push: ölü abonelikleri temizler
  'public.kamera_cihazlari:SELECT'     -- kamera-webhook: cihaz doğrulama (036)
] loop
  if not has_table_privilege('service_role', split_part(v_txt, ':', 1), split_part(v_txt, ':', 2)) then
    raise exception 'FAIL 69: service_role % yetkisi yok — 047 çalıştırılmadı', v_txt;
  end if;
end loop;

raise notice 'PASS 69: Edge Function''ların ihtiyaç duyduğu tablo yetkileri service_role''e yazılı verilmiş';

--  70  Tek kapı geç gelen olayı OLAYIN saatiyle değerlendirir (048)
perform pg_temp.logout();
update public.otopark_ayarlari
   set tek_kapi_giris_yoksay_dk = 3, tek_kapi_cikis_yoksay_dk = 5,
       kamera_gecikme_limiti_dk = 720
 where id = 1;

v_liste := array['ZZ70AA001', 'ZZ70BB002', 'ZZ70CC003', 'ZZ70DD004', 'ZZ70DD094',
                 'ZZ70EE005', 'ZZ70EE095'];
if exists (select 1 from public.biletler b, unnest(v_liste) as p(plaka)
            where b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka)) then
  raise exception 'FAIL 70: fixture — ZZ70 plakalarından birine eşit ya da bir karakter yakın bilet var';
end if;

v_ts := now() - interval '60 minutes';

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ70AA001', v_islem, v_ts) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' then
  raise exception 'FAIL 70a: geç gelen giriş bilet açmadı (%)', v_json;
end if;
v_bilet := (v_json ->> 'bilet_id')::uuid;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ70AA001', gen_random_uuid(), v_ts + interval '1 minute') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' then
  raise exception 'FAIL 70a: aynı aracın bir dakika sonraki karesi yok sayılmadı (%)', v_json;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ70AA001', gen_random_uuid(), v_ts + interval '30 minutes') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'CIKIS'
   or (v_json ->> 'bilet_id')::uuid is distinct from v_bilet then
  raise exception 'FAIL 70a: girişiyle birlikte gelen çıkış işlenmedi (%)', v_json;
end if;
if (select cikis_bekliyor_at from public.biletler where id = v_bilet)
   is distinct from v_ts + interval '30 minutes' then
  raise exception 'FAIL 70a: "kapıda" damgası olayın saatini taşımıyor';
end if;
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'KAPALI' and cikis_kaynak = 'KAMERA'
                  and cikis_at = v_ts + interval '30 minutes' and tahsil_kurus = 0
                  and ucret_kurus = public.ucret_hesapla(giris_at, v_ts + interval '30 minutes',
                                                         tarife_id)) then
  raise exception 'FAIL 70a: geç gelen çıkış bileti olayın saatinde, o ana kadarki ücretle kapatmadı';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum,
                             iptal_sebep, iptal_at, created_at)
select gen_random_uuid(), 'ZZ70BB002', v_ts + interval '1 minute', t.id, 'IPTAL',
       'Test — kesintide elle kapandı', v_ts + interval '30 minutes', v_ts + interval '1 minute'
  from public.tarifeler t order by t.id limit 1;
foreach v_txt in array array['0', '30', '34'] loop
  perform pg_temp.kamera();
  select public.kamera_tek_kapi('ZZ70BB002', gen_random_uuid(),
           v_ts + make_interval(mins => v_txt::integer)) into v_json;
  perform pg_temp.logout();
  if v_json ->> 'karar' is distinct from 'YOKSAY' then
    raise exception 'FAIL 70b: kapanmış ziyaretin T0+% olayı yok sayılmadı (%)', v_txt, v_json;
  end if;
end loop;
if (select count(*) from public.biletler where plaka = 'ZZ70BB002') <> 1 then
  raise exception 'FAIL 70b: kapanmış ziyaretin geç olayı hayalet bilet açtı';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, created_at)
select gen_random_uuid(), 'ZZ70CC003', v_ts + interval '1 minute', t.id, 'ACIK',
       v_ts + interval '1 minute'
  from public.tarifeler t order by t.id limit 1
returning id into v_bilet2;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ70CC003', gen_random_uuid(), v_ts) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY'
   or (select cikis_bekliyor_at from public.biletler where id = v_bilet2) is not null then
  raise exception 'FAIL 70c: elle girilen aracın geç gelen girişi "kapıda" damgası bastı (%)', v_json;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ70CC003', gen_random_uuid(), v_ts + interval '30 minutes') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'CIKIS'
   or (select cikis_bekliyor_at from public.biletler where id = v_bilet2)
      is distinct from v_ts + interval '30 minutes' then
  raise exception 'FAIL 70c: elle girilen aracın geç gelen çıkışı işlenmedi (%)', v_json;
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ70DD004', gen_random_uuid(), v_ts) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' then
  raise exception 'FAIL 70d: fixture — ZZ70DD004 girişi açılmadı (%)', v_json;
end if;
v_bilet := (v_json ->> 'bilet_id')::uuid;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ70DD094', gen_random_uuid(), v_ts + interval '1 minute') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' then
  raise exception 'FAIL 70d: girişten bir dakika sonraki benzer okuma yok sayılmadı (%)', v_json;
end if;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ70DD094', v_islem, v_ts + interval '30 minutes') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'ISTISNA'
   or v_json ->> 'sebep' is distinct from 'BENZER_ACIK'
   or exists (select 1 from public.biletler where plaka = 'ZZ70DD094')
   or (select cikis_bekliyor_at from public.biletler where id = v_bilet) is not null
   or not exists (select 1 from public.istisnalar
                   where islem_id = v_islem and tur::text = 'YON_BELIRSIZ') then
  raise exception 'FAIL 70d: yarım saat sonraki benzer okuma insana gitmedi (%)', v_json;
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum,
                             iptal_sebep, iptal_at, created_at)
select gen_random_uuid(), 'ZZ70EE005', v_ts, t.id, 'IPTAL',
       'Test — kesintide elle kapandı', v_ts + interval '30 minutes', v_ts
  from public.tarifeler t order by t.id limit 1;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ70EE095', gen_random_uuid(), v_ts + interval '31 minutes') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY'
   or exists (select 1 from public.biletler where plaka = 'ZZ70EE095') then
  raise exception 'FAIL 70e: kapanmış ziyaretin benzer okuması bilet açtı (%)', v_json;
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ70BB002', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS'
   or not exists (select 1 from public.biletler where plaka = 'ZZ70BB002' and durum = 'ACIK') then
  raise exception 'FAIL 70f: kapanıştan çok sonra gelen araca bilet açılmadı (%)', v_json;
end if;

raise notice 'PASS 70: tek kapı geç gelen olayı olayın saatiyle değerlendirir — birlikte gelen çıkış kaybolmaz, kapanmış ziyaret hayalet bilet açmaz, elle girilen araç sahte çıkış almaz';

--  71  Eski vardiyayı silme (049)
perform pg_temp.logout();
if not exists (select 1 from public.profiles
                where id = u_yonetici and rol = 'YONETICI' and durum = 'ACTIVE')
   or not exists (select 1 from public.profiles
                   where id = u_personel and rol = 'PERSONEL' and durum = 'ACTIVE') then
  raise exception 'FAIL 71: fixture — u_yonetici Yönetici ya da u_personel Personel değil';
end if;

insert into public.vardiyalar (personel_id, acilis_at, kapanis_at, acilis_nakit_kurus,
                               beklenen_nakit_kurus, sayilan_nakit_kurus, fark_kurus,
                               kapanis_kaynak)
values (u_personel, now() - interval '40 days', now() - interval '39 days 16 hours', 0,
        4000, 3500, -500, 'ELLE')
returning id into v_id;
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi,
                             vardiya_id, kapatan_vardiya_id, created_at)
select gen_random_uuid(), 'ZZ71VRD01', now() - interval '40 days',
       now() - interval '39 days 20 hours', t.id, 'KAPALI', 4000, 4000, 'NAKIT',
       v_id, v_id, now() - interval '40 days'
  from public.tarifeler t order by t.id limit 1
returning id into v_bilet;
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, durum)
values ('BILET', v_bilet, 4000, 'NAKIT', v_id, 'ONAYLANDI')
returning id into v_id2;

perform pg_temp.login(u_personel);
begin
  perform public.vardiya_sil(v_id);
  raise exception 'FAIL 71a: Personel vardiya sildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yalnızca Yönetici%' then
    raise exception 'FAIL 71a: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

select id into v_vardiya from public.vardiyalar where kapanis_at is null limit 1;
if v_vardiya is null then
  insert into public.vardiyalar (personel_id, acilis_at, acilis_nakit_kurus)
  values (u_personel, now() - interval '1 hour', 0)
  returning id into v_vardiya;
end if;
perform pg_temp.login(u_yonetici);
begin
  perform public.vardiya_sil(v_vardiya);
  raise exception 'FAIL 71b: açık vardiya silindi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Açık vardiya silinemez%' then
    raise exception 'FAIL 71b: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.vardiyalar where id = v_vardiya and silindi_at is not null) then
  raise exception 'FAIL 71b: açık vardiya silindi olarak işaretlendi';
end if;

perform pg_temp.login(u_yonetici);
perform public.vardiya_sil(v_id);
select count(*) into v_n from public.vardiyalar where id = v_id;
perform pg_temp.logout();
if v_n <> 0 then
  raise exception 'FAIL 71c: silinen vardiya Yöneticiye hâlâ görünüyor';
end if;
if not exists (select 1 from public.vardiyalar
                where id = v_id and silindi_at is not null and silen = u_yonetici) then
  raise exception 'FAIL 71c: vardiya satırı silindi olarak işaretlenmedi';
end if;
select id into v_id2 from public.cop where tablo = 'vardiyalar' and kayit_id = v_id;
if v_id2 is null then
  raise exception 'FAIL 71c: silinen vardiya Çöp Kutusu''na düşmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'vardiya_sil' and row_id = v_id and actor = u_yonetici) then
  raise exception 'FAIL 71c: silme audit_log''a yazılmadı';
end if;

if not exists (select 1 from public.biletler
                where id = v_bilet and vardiya_id = v_id and kapatan_vardiya_id = v_id
                  and tahsil_kurus = 4000 and durum = 'KAPALI')
   or not exists (select 1 from public.tahsilatlar
                   where bilet_id = v_bilet and vardiya_id = v_id
                     and tutar_kurus = 4000 and durum = 'ONAYLANDI') then
  raise exception 'FAIL 71d: vardiya silinince bilet ya da tahsilat değişti';
end if;

perform pg_temp.login(u_yonetici);
begin
  perform public.vardiya_sil(v_id);
  raise exception 'FAIL 71e: silinmiş vardiya ikinci kez silindi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
perform public.cop_geri_al(v_id2);
select count(*) into v_n from public.vardiyalar where id = v_id;
perform pg_temp.logout();
if v_n <> 1
   or exists (select 1 from public.vardiyalar where id = v_id and silindi_at is not null)
   or exists (select 1 from public.cop where id = v_id2) then
  raise exception 'FAIL 71f: Geri al vardiyayı geri getirmedi';
end if;
if not exists (select 1 from public.tahsilatlar
                where bilet_id = v_bilet and vardiya_id = v_id and tutar_kurus = 4000) then
  raise exception 'FAIL 71f: geri alınan vardiyanın tahsilat bağı kayboldu';
end if;

perform pg_temp.login(u_yonetici);
perform public.vardiya_sil(v_id);
perform pg_temp.logout();
select id into v_id2 from public.cop where tablo = 'vardiyalar' and kayit_id = v_id;
perform pg_temp.login(u_yonetici);
perform public.cop_kalici_sil(v_id2);
perform pg_temp.logout();
if exists (select 1 from public.vardiyalar where id = v_id)
   or exists (select 1 from public.cop where id = v_id2) then
  raise exception 'FAIL 71g: kalıcı sil vardiyayı silmedi';
end if;
if not exists (select 1 from public.biletler
                where id = v_bilet and vardiya_id is null and kapatan_vardiya_id is null
                  and tahsil_kurus = 4000 and durum = 'KAPALI')
   or not exists (select 1 from public.tahsilatlar
                   where bilet_id = v_bilet and vardiya_id is null
                     and tutar_kurus = 4000 and durum = 'ONAYLANDI') then
  raise exception 'FAIL 71g: kalıcı silmede bilet ya da tahsilat tutarı değişti';
end if;

if has_function_privilege('anon', 'public.vardiya_sil(uuid)', 'execute')
   or has_function_privilege('service_role', 'public.vardiya_sil(uuid)', 'execute')
   or not has_function_privilege('authenticated', 'public.vardiya_sil(uuid)', 'execute') then
  raise exception 'FAIL 71h: vardiya_sil yetkileri yanlış';
end if;

raise notice 'PASS 71: eski vardiyayı yalnızca Yönetici siler, yalnızca kapanmışsa; silinen herkesten gizlenir ve çöpe düşer; para hiç değişmez; geri al ve kalıcı sil çalışır';

--  72  Personelin bilet iptali Yönetici onayına düşer (050)
perform pg_temp.logout();
if not exists (select 1 from public.profiles
                where id = u_yonetici and rol = 'YONETICI' and durum = 'ACTIVE')
   or not exists (select 1 from public.profiles
                   where id = u_personel and rol = 'PERSONEL' and durum = 'ACTIVE') then
  raise exception 'FAIL 72: fixture — u_yonetici Yönetici ya da u_personel Personel değil';
end if;
v_liste := array['ZZ72IPT01', 'ZZ72IPT02', 'ZZ72IPT03', 'ZZ72IPT04'];
if exists (select 1 from public.biletler b, unnest(v_liste) as p(plaka)
            where b.plaka = p.plaka and b.durum = 'ACIK') then
  raise exception 'FAIL 72: fixture — ZZ72 plakalarından birinin açık bileti var';
end if;
update public.profiles set notif_prefs = coalesce(notif_prefs, '{}'::jsonb) - 'BILET_IPTAL_TALEBI'
 where id = u_yonetici;
update public.profiles set notif_prefs = coalesce(notif_prefs, '{}'::jsonb) - 'BILET_IPTAL_KARAR'
 where id = u_personel;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
select gen_random_uuid(), 'ZZ72IPT01', now() - interval '1 hour', t.id, 'ACIK'
  from public.tarifeler t order by t.id limit 1
returning id into v_bilet;

perform pg_temp.login(u_personel);
perform public.bilet_iptal(v_bilet, '  Yanlış plaka girildi  ');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'ACIK'
                  and iptal_talebi_at is not null and iptal_talebi_by = u_personel
                  and iptal_talebi_sebep = 'Yanlış plaka girildi') then
  raise exception 'FAIL 72a: personelin iptali istek olarak yazılmadı ya da bilet kapandı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_iptal_talebi' and row_id = v_bilet and actor = u_personel) then
  raise exception 'FAIL 72a: iptal isteği audit_log''a yazılmadı';
end if;
if not exists (select 1 from public.notifications
                where profile_id = u_yonetici and tur::text = 'BILET_IPTAL_TALEBI'
                  and link = '/sorunlu') then  -- 108: Sorunlu olaylar
  raise exception 'FAIL 72a: Yöneticiye iptal isteği bildirimi gitmedi';
end if;
perform pg_temp.login(u_personel);
select a.iptal_talebi into v_bool from public.acik_bilet_ara('ZZ72IPT01') a where a.id = v_bilet;
perform pg_temp.logout();
if v_bool is distinct from true then
  raise exception 'FAIL 72a: Gişe listesi bekleyen iptal isteğini göstermiyor';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.bilet_iptal(v_bilet, 'ikinci istek');
  raise exception 'FAIL 72b: bekleyen isteğin üstüne ikinci istek yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%onay bekliyor%' then
    raise exception 'FAIL 72b: beklenmeyen hata: %', sqlerrm;
  end if;
end;

begin
  perform public.bilet_iptal_onayla(v_bilet);
  raise exception 'FAIL 72c: personel iptal isteğini onayladı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yalnızca Yönetici%' then
    raise exception 'FAIL 72c: beklenmeyen hata (onayla): %', sqlerrm;
  end if;
end;
begin
  perform public.bilet_iptal_reddet(v_bilet, null);
  raise exception 'FAIL 72c: personel iptal isteğini reddetti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yalnızca Yönetici%' then
    raise exception 'FAIL 72c: beklenmeyen hata (reddet): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
perform public.bilet_iptal_reddet(v_bilet, '  Araç hâlâ içeride  ');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'ACIK' and iptal_talebi_at is null
                  and iptal_talebi_by is null and iptal_talebi_sebep is null) then
  raise exception 'FAIL 72d: ret sonrası bilet açık değil ya da istek silinmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_iptal_ret' and row_id = v_bilet and actor = u_yonetici
                  and (detay ->> 'talep_eden')::uuid = u_personel
                  and detay ->> 'sebep' = 'Yanlış plaka girildi'
                  and detay ->> 'ret_sebep' = 'Araç hâlâ içeride') then
  raise exception 'FAIL 72d: ret audit_log''a isteyen ve sebeplerle yazılmadı';
end if;
if not exists (select 1 from public.notifications
                where profile_id = u_personel and tur::text = 'BILET_IPTAL_KARAR'
                  and govde like '%Araç hâlâ içeride%') then
  raise exception 'FAIL 72d: isteyene ret bildirimi gitmedi';
end if;

perform pg_temp.login(u_personel);
perform public.bilet_iptal(v_bilet, 'Test girişi');
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
perform public.bilet_iptal_onayla(v_bilet);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'IPTAL' and iptal_sebep = 'Test girişi'
                  and iptal_talebi_at is null) then
  raise exception 'FAIL 72e: onay bileti personelin sebebiyle iptal etmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_iptal_onay' and row_id = v_bilet and actor = u_yonetici
                  and (detay ->> 'talep_eden')::uuid = u_personel
                  and detay ->> 'sebep' = 'Test girişi') then
  raise exception 'FAIL 72e: onay audit_log''a yazılmadı';
end if;
if exists (select 1 from public.audit_log
            where action = 'bilet_iptal_talebi_dustu' and row_id = v_bilet) then
  raise exception 'FAIL 72e: onaylanan istek "düştü" diye de yazıldı';
end if;
if (select count(*) from public.notifications
     where profile_id = u_personel and tur::text = 'BILET_IPTAL_KARAR') <> 2 then
  raise exception 'FAIL 72e: isteyene onay bildirimi gitmedi';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
select gen_random_uuid(), 'ZZ72IPT02', now() - interval '1 hour', t.id, 'ACIK'
  from public.tarifeler t order by t.id limit 1
returning id into v_bilet2;
perform pg_temp.login(u_personel);
perform public.bilet_iptal(v_bilet2, 'Yanlış giriş');
perform pg_temp.logout();
update public.biletler set durum = 'KAPALI', cikis_at = now() where id = v_bilet2;
if not exists (select 1 from public.biletler
                where id = v_bilet2 and durum = 'KAPALI' and iptal_talebi_at is null
                  and iptal_talebi_by is null and iptal_talebi_sebep is null) then
  raise exception 'FAIL 72f: çıkan aracın iptal isteği düşmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_iptal_talebi_dustu' and row_id = v_bilet2) then
  raise exception 'FAIL 72f: düşen istek audit_log''a yazılmadı';
end if;
perform pg_temp.login(u_yonetici);
begin
  perform public.bilet_iptal_onayla(v_bilet2);
  raise exception 'FAIL 72f: düşmüş istek onaylandı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%iptal isteği yok%' then
    raise exception 'FAIL 72f: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
begin
  perform public.bilet_iptal(v_bilet2, 'Kapanmışı iptal');
  raise exception 'FAIL 72g: personel kapanmış bilet için iptal yazdı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%yalnızca Yönetici%' then
    raise exception 'FAIL 72g: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
select gen_random_uuid(), 'ZZ72IPT03', now() - interval '1 hour', t.id, 'ACIK'
  from public.tarifeler t order by t.id limit 1
returning id into v_bilet2;
perform pg_temp.login(u_yonetici);
perform public.bilet_iptal(v_bilet2, 'Yönetici iptali');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet2 and durum = 'IPTAL' and iptal_talebi_at is null) then
  raise exception 'FAIL 72h: Yönetici iptali doğrudan iptal etmedi';
end if;

if not public.bildirim_yonetici_turu('BILET_IPTAL_TALEBI') then
  raise exception 'FAIL 72i: BILET_IPTAL_TALEBI Yönetici türü değil';
end if;
if public.bildirim_yonetici_turu('BILET_IPTAL_KARAR') then
  raise exception 'FAIL 72i: BILET_IPTAL_KARAR Yönetici türü sayıldı (isteyen personele gider)';
end if;
foreach v_txt in array array['public.bilet_iptal_onayla(uuid)',
                             'public.bilet_iptal_reddet(uuid, text)',
                             'public.bilet_iptal(uuid, text)',
                             'public.acik_bilet_ara(text)'] loop
  if has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute')
     or not has_function_privilege('authenticated', v_txt, 'execute') then
    raise exception 'FAIL 72i: % yetkileri yanlış', v_txt;
  end if;
end loop;
if has_function_privilege('authenticated', 'public.bilet_iptal_talebi_temizle()', 'execute') then
  raise exception 'FAIL 72i: istek temizleme tetiği istemciye açık';
end if;

raise notice 'PASS 72: personelin bilet iptali Yönetici onayına düşer; onay iptal eder, ret açık bırakır, ikisi de iz ve bildirim bırakır; çıkan aracın isteği düşer; Yönetici doğrudan iptal eder';

--  73  Kademeli tarife (051)
perform pg_temp.logout();
v_json := '[{"dakika":120,"kurus":20000},{"dakika":240,"kurus":30000},
            {"dakika":480,"kurus":40000},{"dakika":1440,"kurus":50000}]'::jsonb;

foreach v_txt in array array[
    '0:0', '5:0', '6:20000', '120:20000', '121:30000', '240:30000', '241:40000',
    '480:40000', '481:50000', '1440:50000', '1441:70000', '1800:90000',
    '2880:100000', '2881:120000'] loop
  v_n  := split_part(v_txt, ':', 1)::integer;
  v_n2 := split_part(v_txt, ':', 2)::integer;
  if public.ucret_kademeli(v_n, 5, v_json) <> v_n2 then
    raise exception 'FAIL 73a: % dakika % kuruş olmalıydı, % çıktı',
      v_n, v_n2, public.ucret_kademeli(v_n, 5, v_json);
  end if;
end loop;

foreach v_txt in array array[
    '[{"dakika":120,"kurus":20000},{"dakika":480,"kurus":40000}]',
    '[{"dakika":240,"kurus":30000},{"dakika":120,"kurus":20000},{"dakika":1440,"kurus":50000}]',
    '[]',
    '[{"dakika":120,"kurus":-1},{"dakika":1440,"kurus":50000}]',
    '[{"dakika":120.5,"kurus":20000},{"dakika":1440,"kurus":50000}]',
    '[{"dakika":120,"kurus":30000},{"dakika":1440,"kurus":20000}]',
    '{"dakika":1440,"kurus":50000}',
    '[{"dakika":1440}]'] loop
  if public.kademeler_gecerli(v_txt::jsonb) then
    raise exception 'FAIL 73b: geçersiz kademe listesi kabul edildi: %', v_txt;
  end if;
end loop;
if not public.kademeler_gecerli(v_json)
   or not public.kademeler_gecerli('[{"dakika":1440,"kurus":50000}]'::jsonb) then
  raise exception 'FAIL 73b: geçerli kademe listesi reddedildi';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.tarife_guncelle(5, 0, 0, 0, 20000, 'KADEMELI', 0, v_json);
  raise exception 'FAIL 73c: Personel kademeli tarife yazdı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yalnızca Yönetici%' then
    raise exception 'FAIL 73c: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
select public.tarife_guncelle(15, 6000, 3000, 25000, 40000, 'SURELI', 0) into v_tarife_eski;
v_ucret := public.ucret_hesapla(now() - interval '3 hours', now(), v_tarife_eski);
select public.tarife_guncelle(5, 0, 0, 0, 20000, 'KADEMELI', 0, v_json) into v_id;
perform pg_temp.logout();
if public.ucret_hesapla(now() - interval '3 hours', now(), v_tarife_eski) <> v_ucret then
  raise exception 'FAIL 73d: kademeli tarifeye geçmek eski tarifeyle fiyatlanan aracı etkiledi';
end if;
if not exists (select 1 from public.tarifeler
                where id = v_id and tur::text = 'KADEMELI' and kademeler = v_json
                  and ilk_saat_kurus = 0 and sonraki_saat_kurus = 0
                  and gunluk_tavan_kurus = 0 and sabit_kurus = 0
                  and ucretsiz_dakika = 5 and kayip_bilet_kurus = 20000
                  and gecerli_bitis is null) then
  raise exception 'FAIL 73d: kademeli tarife beklenen biçimde yazılmadı';
end if;

foreach v_txt in array array['5:0', '6:20000', '120:20000', '121:30000',
                             '1441:70000', '1800:90000', '2880:100000'] loop
  v_n  := split_part(v_txt, ':', 1)::integer;
  v_n2 := split_part(v_txt, ':', 2)::integer;
  if public.ucret_hesapla(now() - make_interval(mins => v_n), now(), v_id) <> v_n2 then
    raise exception 'FAIL 73e: ucret_hesapla % dakikada % kuruş olmalıydı', v_n, v_n2;
  end if;
end loop;
if public.ucret_hesapla(now() - interval '120 minutes 30 seconds', now(), v_id) <> 30000 then
  raise exception 'FAIL 73e: kademe sınırında saniye yukarı yuvarlanmadı';
end if;

perform pg_temp.login(u_yonetici);
begin
  perform public.tarife_guncelle(5, 0, 0, 0, 20000, 'KADEMELI', 0,
    '[{"dakika":120,"kurus":20000}]'::jsonb);
  raise exception 'FAIL 73f: 24 saatte bitmeyen liste kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Kademe listesi geçersiz%' then
    raise exception 'FAIL 73f: beklenmeyen hata: %', sqlerrm;
  end if;
end;
begin
  perform public.tarife_guncelle(5, 0, 0, 0, 20000, 'KADEMELI', 0, null);
  raise exception 'FAIL 73f: listesiz kademeli tarife kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Kademe listesi geçersiz%' then
    raise exception 'FAIL 73f: beklenmeyen hata (liste yok): %', sqlerrm;
  end if;
end;
select public.tarife_guncelle(15, 6000, 3000, 25000, 40000, 'SURELI', 0, v_json) into v_id2;
perform pg_temp.logout();
if exists (select 1 from public.tarifeler where id = v_id2 and kademeler is not null) then
  raise exception 'FAIL 73f: süreli tarifeye kademe listesi yazıldı';
end if;

perform pg_temp.login(u_yonetici);
select public.tarife_guncelle(15, 0, 0, 0, 40000, 'SABIT', 5000) into v_id2;
perform pg_temp.logout();
if public.ucret_hesapla(now() - interval '10 hours', now(), v_id2) <> 5000
   or public.ucret_hesapla(now() - interval '10 minutes', now(), v_id2) <> 0 then
  raise exception 'FAIL 73g: sabit tarife sonucu değişti';
end if;

v_txt := 'public.tarife_guncelle(integer, integer, integer, integer, integer, public.tarife_tur, integer, jsonb, integer, integer, integer)';
if has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('service_role', v_txt, 'execute')
   or not has_function_privilege('authenticated', v_txt, 'execute') then
  raise exception 'FAIL 73h: tarife_guncelle yetkileri yanlış';
end if;
if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = 'tarife_guncelle') <> 1 then
  raise exception 'FAIL 73h: tarife_guncelle birden çok imzayla duruyor';
end if;
foreach v_txt in array array['public.ucret_kademeli(bigint, integer, jsonb)',
                             'public.kademeler_gecerli(jsonb)'] loop
  if has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 73h: % istemciye açık', v_txt;
  end if;
end loop;

raise notice 'PASS 73: kademeli tarife sahibin listesini doğru fiyatlar (sınır alt kademede, 24 saat sonrası gün + kademe), geçersiz liste reddedilir, süreli/sabit ve içerideki araç etkilenmez';

--  74  "Kapıda" işareti uygulamadan kalktı (052)
perform pg_temp.logout();
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
select gen_random_uuid(), 'ZZ74KPA01', now() - interval '2 hours', t.id, 'ACIK'
  from public.tarifeler t where t.gecerli_bitis is null order by t.id limit 1
returning id into v_bilet;
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
select gen_random_uuid(), 'ZZ74KPA02', now() - interval '1 hour', t.id, 'ACIK'
  from public.tarifeler t where t.gecerli_bitis is null order by t.id limit 1
returning id into v_bilet2;
update public.biletler set cikis_bekliyor_at = now() - interval '2 minutes' where id = v_bilet;

perform pg_temp.login(u_personel);
select a.id into v_id from public.acik_bilet_ara('ZZ74KPA') a limit 1;
perform pg_temp.logout();
if v_id is distinct from v_bilet2 then
  raise exception 'FAIL 74a: açık bilet listesi hâlâ görünmeyen kapıda damgasıyla sıralıyor';
end if;

raise notice 'PASS 74: görünmeyen kapıda damgası açık bilet listesini sıralamaz';

--  75  Kamera bileti kapatır; ödeme "Ödeme topla" ile toplanır (053, 054)
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
select public.tarife_guncelle(15, 0, 0, 0, 40000, 'SABIT', 5000) into v_tarife_yeni;
perform pg_temp.logout();

update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE'
 where kapanis_at is null;
perform pg_temp.login(u_personel);
select public.vardiya_ac(0) into v_vardiya;
perform pg_temp.logout();

v_liste := array['ZZ75KMR01', 'ZZ75KMR02', 'ZZ75KMR04', 'ZZ75KMR05', 'ZZ75KMR06',
                 'ZZ75KMR07', 'ZZ75KMR08', 'ZZ75KMR09', 'ZZ75KMR10', 'ZZ75KMR11',
                 'ZZ75KMR12', 'ZZ75KMR13', 'ZZ75MOB03', 'ZZ75Q9T1'];
if exists (select 1 from public.park_yerleri where kod in ('ZZ75-P', 'ZZ75-R')) then
  raise exception 'FAIL 75: fixture — ZZ75-P / ZZ75-R park yeri zaten var';
end if;
if exists (select 1 from public.biletler b, unnest(v_liste) as p(plaka)
            where b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka)) then
  raise exception 'FAIL 75: fixture — ZZ75 plakalarından birine eşit ya da bir karakter yakın bilet var';
end if;
if exists (select 1 from public.biletler where durum = 'ACIK' and right(plaka, 4) = 'Q9T1') then
  raise exception 'FAIL 75: fixture — içeride sonu Q9T1 olan bilet var';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ75KMR01', now() - interval '2 hours', v_tarife_yeni, 'ACIK')
returning id into v_bilet;
select count(*) into v_bigint from public.tahsilatlar;
v_ts := now() - interval '1 minute';
perform pg_temp.kamera();
select public.kamera_cikis_bildir('ZZ75KMR01', gen_random_uuid(), v_ts, null, null) into v_id;
perform pg_temp.logout();
if v_id is distinct from v_bilet then
  raise exception 'FAIL 75a: kameranın çıkışı bileti döndürmedi';
end if;
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'KAPALI' and cikis_at = v_ts
                  and cikis_bekliyor_at = v_ts and cikis_kaynak = 'KAMERA'
                  and cikis_by is null and ucret_kurus = 5000 and indirim_kurus = 0
                  and tahsil_kurus = 0 and odeme_yontemi is null
                  and kapatan_vardiya_id = v_vardiya) then
  raise exception 'FAIL 75a: kamera bileti olayın saatinde, doğru ücretle, ödemesiz, açık vardiyaya kapatmadı';
end if;
select count(*) into v_bigint2 from public.tahsilatlar;
if v_bigint2 <> v_bigint then
  raise exception 'FAIL 75a: kameranın kapatması tahsilat yazdı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_kamera_kapatti' and row_id = v_bilet) then
  raise exception 'FAIL 75a: kameranın kapatması denetime yazılmadı';
end if;

if not exists (select 1 from public.notifications
                where tur::text = 'ODEME_BEKLIYOR' and profile_id = u_personel
                  and link = '/gise/bilet/' || v_bilet)
   or not exists (select 1 from public.notifications
                   where tur::text = 'ODEME_BEKLIYOR' and profile_id = u_yonetici
                     and link = '/gise/bilet/' || v_bilet) then
  raise exception 'FAIL 75b: ödeme bekliyor bildirimi Personel''e ve Yönetici''ye gitmedi';
end if;
select count(*) into v_n from public.notifications
 where tur::text = 'ODEME_BEKLIYOR' and link = '/gise/bilet/' || v_bilet;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ75KMR01', gen_random_uuid(), v_ts) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY'
   or (select count(*) from public.biletler where plaka = 'ZZ75KMR01') <> 1
   or (select count(*) from public.notifications
        where tur::text = 'ODEME_BEKLIYOR' and link = '/gise/bilet/' || v_bilet) <> v_n
   or (select cikis_at from public.biletler where id = v_bilet) is distinct from v_ts then
  raise exception 'FAIL 75c: aynı çıkışın tekrarı yok sayılmadı (%)', v_json;
end if;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_cikis_bildir('ZZ75KMR01', v_islem, v_ts + interval '30 seconds', null, null)
  into v_id;
perform pg_temp.logout();
if v_id is distinct from v_bilet
   or exists (select 1 from public.istisnalar where islem_id = v_islem)
   or (select count(*) from public.notifications
        where tur::text = 'ODEME_BEKLIYOR' and link = '/gise/bilet/' || v_bilet) <> v_n
   or (select cikis_at from public.biletler where id = v_bilet) is distinct from v_ts then
  raise exception 'FAIL 75c: iki şeritli kapıdan tekrar gelen çıkış kayıt ya da bildirim yazdı';
end if;

perform pg_temp.login(u_personel);
select public.bilet_tahsil(v_bilet, 'NAKIT') into v_ucret;
perform pg_temp.logout();
select id into v_id2 from public.tahsilatlar
 where bilet_id = v_bilet and iptal_of is null and tutar_kurus = 5000
   and yontem = 'NAKIT' and vardiya_id = v_vardiya and durum::text = 'BEKLIYOR';
if v_ucret <> 5000 or v_id2 is null
   or not exists (select 1 from public.biletler
                   where id = v_bilet and tahsil_kurus = 5000 and odeme_yontemi = 'NAKIT') then
  raise exception 'FAIL 75d: Personel kameranın kapattığı borcu toplayamadı ya da tahsilat onay beklemiyor';
end if;
perform pg_temp.login(u_yonetici);
perform public.tahsilat_onayla(array[v_id2]);
perform pg_temp.logout();
if (select durum::text from public.tahsilatlar where id = v_id2) <> 'ONAYLANDI' then
  raise exception 'FAIL 75d: Yönetici toplanan ödemeyi onaylayamadı';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.bilet_kamera_geri_ac(v_bilet);
  raise exception 'FAIL 75e: parası alınmış bilet geri açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%ödemesi alınmış%' then
    raise exception 'FAIL 75e: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ75KMR02', now() - interval '1 hour', v_tarife_yeni, 'ACIK')
returning id into v_bilet2;
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ75KMR02', gen_random_uuid(), now(), null, null);
perform pg_temp.logout();
select count(*) into v_bigint from public.tahsilatlar;
perform pg_temp.login(u_personel);
select public.bilet_kamera_geri_ac(v_bilet2) into v_bool;
perform pg_temp.logout();
if v_bool is distinct from true
   or not exists (select 1 from public.biletler
                   where id = v_bilet2 and durum = 'ACIK' and cikis_at is null
                     and cikis_by is null and cikis_kaynak is null
                     and kapatan_vardiya_id is null and cikis_foto is null
                     and cikis_bekliyor_at is null and ucret_kurus = 0
                     and tahsil_kurus = 0 and odeme_yontemi is null) then
  raise exception 'FAIL 75f: kameranın kapattığı bilet temiz biçimde geri açılmadı';
end if;
if (select count(*) from public.tahsilatlar) <> v_bigint then
  raise exception 'FAIL 75f: geri açma tahsilat yazdı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_kamera_geri_acildi' and row_id = v_bilet2
                  and actor = u_personel)
   or not exists (select 1 from public.notifications
                   where tur::text = 'KAMERA_GERI_ACILDI' and profile_id = u_yonetici
                     and link = '/gise/bilet/' || v_bilet2) then
  raise exception 'FAIL 75f: geri açma denetime ya da Yönetici bildirimine yazılmadı';
end if;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_kamera_geri_ac(v_bilet2);
  raise exception 'FAIL 75f: açık bilet "geri açıldı"';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%kameranın kapattığı%' then
    raise exception 'FAIL 75f: beklenmeyen hata (açık): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
select count(*) into v_n from public.notifications
 where tur::text = 'KAMERA_HAREKET' and profile_id = u_yonetici
   and link = '/gise/bilet/' || v_bilet2;
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ75KMR02', gen_random_uuid(), now(), null, null);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet2 and durum = 'ACIK' and cikis_bekliyor_at = now())
   or (select count(*) from public.notifications
        where tur::text = 'KAMERA_HAREKET' and profile_id = u_yonetici
          and link = '/gise/bilet/' || v_bilet2) <> v_n + 1 then
  raise exception 'FAIL 75f: geri açılan bilet hemen yeniden kapandı ya da Yönetici uyarılmadı';
end if;
update public.audit_log
   set created_at = now() - make_interval(mins => 1 + coalesce(
         (select o.tek_kapi_cikis_yoksay_dk from public.otopark_ayarlari o where o.id = 1), 5))
 where action = 'bilet_kamera_geri_acildi' and row_id = v_bilet2;
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ75KMR02', gen_random_uuid(), now(), null, null);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet2 and durum = 'KAPALI' and cikis_kaynak = 'KAMERA') then
  raise exception 'FAIL 75f: çıkış süresi geçince kamera geri açılan bileti kapatmadı';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ75MOB03', now() - interval '1 hour', v_tarife_yeni, 'ACIK')
returning id into v_id;
perform pg_temp.login(u_personel);
perform * from public.bilet_kapat(v_id, null, null, null, null, 'MOBIL', false);
begin
  perform public.bilet_kamera_geri_ac(v_id);
  raise exception 'FAIL 75g: elle kapatılan bilet kamera yoluyla geri açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%kameranın kapattığı%' then
    raise exception 'FAIL 75g: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ75KMR04', now() - interval '1 hour', v_tarife_yeni, 'ACIK')
returning id into v_id;
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ75KMR04', gen_random_uuid(), now(), null, null);
perform pg_temp.logout();
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ75KMR04', now(), v_tarife_yeni, 'ACIK');
perform pg_temp.login(u_yonetici);
begin
  perform public.bilet_kamera_geri_ac(v_id);
  raise exception 'FAIL 75h: içeride aynı plakalı bilet varken geri açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%önce onu iptal%' then
    raise exception 'FAIL 75h: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
insert into public.park_yerleri (kod, tip, rezerve) values ('ZZ75-R', 'NORMAL', false)
returning id into v_yer;
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, park_yeri_id)
values (gen_random_uuid(), 'ZZ75KMR13', now() - interval '1 hour', v_tarife_yeni, 'ACIK', v_yer)
returning id into v_id;
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ75KMR13', gen_random_uuid(), now(), null, null);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.bilet_kamera_geri_ac(v_id);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_id and durum = 'ACIK' and park_yeri_id = v_yer) then
  raise exception 'FAIL 75h: boş kalan park yeri geri açmada korunmadı';
end if;
insert into public.park_yerleri (kod, tip, rezerve) values ('ZZ75-P', 'NORMAL', false)
returning id into v_yer;
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, park_yeri_id)
values (gen_random_uuid(), 'ZZ75KMR11', now() - interval '1 hour', v_tarife_yeni, 'ACIK', v_yer)
returning id into v_id;
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ75KMR11', gen_random_uuid(), now(), null, null);
perform pg_temp.logout();
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, park_yeri_id)
values (gen_random_uuid(), 'ZZ75KMR12', now(), v_tarife_yeni, 'ACIK', v_yer)
returning id into v_id2;
perform pg_temp.login(u_personel);
begin
  select public.bilet_kamera_geri_ac(v_id) into v_bool;
exception when others then
  raise exception 'FAIL 75h: yeri dolmuş bilet geri açılamadı: %', sqlerrm;
end;
perform pg_temp.logout();
if v_bool is distinct from true
   or not exists (select 1 from public.biletler
                   where id = v_id and durum = 'ACIK' and park_yeri_id is null)
   or not exists (select 1 from public.biletler
                   where id = v_id2 and durum = 'ACIK' and park_yeri_id = v_yer) then
  raise exception 'FAIL 75h: yeri dolmuş bilet yanlış geri açıldı (yer yeni araçta kalmalı)';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ75Q9T1', now() - interval '1 hour', v_tarife_yeni, 'ACIK')
returning id into v_id;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_cikis_bildir('YY99Q9T1', v_islem, now(), null, null) into v_id2;
perform pg_temp.logout();
if v_id2 is not null
   or not exists (select 1 from public.biletler
                   where id = v_id and durum = 'ACIK' and cikis_bekliyor_at is null)
   or not exists (select 1 from public.istisnalar
                   where islem_id = v_islem and tur::text = 'COKLU_ESLESME' and yon = 'CIKIS'
                     and aday_bilet_ids = array[v_id]) then
  raise exception 'FAIL 75i: benzer plakalı çıkış bileti kapattı ya da insana gitmedi';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, indirim_kurus)
values (gen_random_uuid(), 'ZZ75KMR05', now() - interval '1 hour', v_tarife_yeni, 'ACIK', 9000)
returning id into v_id;
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ75KMR05', gen_random_uuid(), now(), null, null);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_id and durum = 'ACIK' and cikis_bekliyor_at = now())
   or not exists (select 1 from public.notifications
                   where tur::text = 'KAMERA_HAREKET' and profile_id = u_yonetici
                     and link = '/gise/bilet/' || v_id) then
  raise exception 'FAIL 75j: puanı ücretten fazla bilet kapandı ya da Yönetici uyarılmadı';
end if;
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ75KMR06', now(), v_tarife_yeni, 'ACIK')
returning id into v_id;
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ75KMR06', gen_random_uuid(), now() - interval '5 minutes',
                                   null, null);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_id and durum = 'ACIK'
                  and cikis_bekliyor_at = now() - interval '5 minutes') then
  raise exception 'FAIL 75j: girişten önceki çıkış olayı bileti kapattı';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ75KMR07', now() - interval '5 minutes', v_tarife_yeni, 'ACIK')
returning id into v_id;
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ75KMR07', gen_random_uuid(), now(), null, null);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_id and durum = 'KAPALI' and ucret_kurus = 0 and tahsil_kurus = 0)
   or exists (select 1 from public.notifications
               where tur::text = 'ODEME_BEKLIYOR' and link = '/gise/bilet/' || v_id) then
  raise exception 'FAIL 75k: ücretsiz çıkış kapanmadı ya da gereksiz bildirim yazdı';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ75KMR08', now() - interval '1 hour', v_tarife_yeni, 'ACIK')
returning id into v_id;
v_islem := gen_random_uuid();
v_txt2 := 'kamera/' || v_islem::text || '.jpg';
v_ts := now() - interval '20 seconds';
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ75KMR08', v_islem, v_ts, null, null);
select public.kamera_foto_bagla(v_islem, v_id, v_ts, v_txt2) into v_n;
select public.kamera_foto_bagla(v_islem, v_id, v_ts, v_txt2) into v_n2;
perform pg_temp.logout();
if v_n <> 1 or v_n2 <> 0
   or not exists (select 1 from public.biletler
                   where id = v_id and durum = 'KAPALI' and cikis_foto = v_txt2) then
  raise exception 'FAIL 75l: kameranın kapattığı biletin fotoğrafı bağlanmadı (% / %)', v_n, v_n2;
end if;
begin
  update public.biletler set cikis_foto = 'kamera/baska.jpg' where id = v_bilet;
  raise exception 'FAIL 75l: kapanmış bilete fotoğraf yazılabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Kapanmış bilet değiştirilemez%' then
    raise exception 'FAIL 75l: beklenmeyen hata: %', sqlerrm;
  end if;
end;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ75KMR09', now() - interval '1 hour', v_tarife_yeni, 'ACIK')
returning id into v_id;
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ75KMR09', gen_random_uuid(), now(), null, null);
perform pg_temp.logout();
update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE'
 where kapanis_at is null;
perform pg_temp.login(u_personel);
perform public.vardiya_ac(0);
begin
  perform public.bilet_tahsil(v_id, 'NAKIT');
  raise exception 'FAIL 75m: Personel başka vardiyanın kamera borcunu topladı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%yetkiniz yok%' then
    raise exception 'FAIL 75m: beklenmeyen hata (tahsil): %', sqlerrm;
  end if;
end;
begin
  perform public.bilet_kamera_geri_ac(v_id);
  raise exception 'FAIL 75m: Personel başka vardiyanın kamera biletini geri açtı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%yetkiniz yok%' then
    raise exception 'FAIL 75m: beklenmeyen hata (geri aç): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
select public.bilet_kamera_geri_ac(v_id) into v_bool;
perform pg_temp.logout();
if v_bool is distinct from true then
  raise exception 'FAIL 75m: Yönetici başka vardiyanın kamera biletini geri açamadı';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ75KMR10', now() - interval '1 hour', v_tarife_yeni, 'ACIK')
returning id into v_id;
update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE'
 where kapanis_at is null;
select count(*) into v_n from public.notifications
 where tur::text = 'ODEME_BEKLIYOR' and profile_id = u_personel and link = '/gise/bilet/' || v_id;
select count(*) into v_n2 from public.notifications
 where tur::text = 'ODEME_BEKLIYOR' and profile_id = u_yonetici and link = '/gise/bilet/' || v_id;
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ75KMR10', gen_random_uuid(), now(), null, null);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_id and durum = 'KAPALI' and kapatan_vardiya_id is null)
   or (select count(*) from public.notifications
        where tur::text = 'ODEME_BEKLIYOR' and profile_id = u_yonetici
          and link = '/gise/bilet/' || v_id) <> v_n2 + 1
   or (select count(*) from public.notifications
        where tur::text = 'ODEME_BEKLIYOR' and profile_id = u_personel
          and link = '/gise/bilet/' || v_id) <> v_n then
  raise exception 'FAIL 75n: vardiyasız kapanış ya da bildirimi yanlış';
end if;

v_txt := 'public.bilet_kamera_geri_ac(uuid)';
if not has_function_privilege('authenticated', v_txt, 'execute')
   or has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('service_role', v_txt, 'execute') then
  raise exception 'FAIL 75o: bilet_kamera_geri_ac yetkileri yanlış';
end if;
v_txt := 'public.kamera_cikis_bildir(text, uuid, timestamptz, text, jsonb)';
if not has_function_privilege('service_role', v_txt, 'execute')
   or has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('authenticated', v_txt, 'execute') then
  raise exception 'FAIL 75o: kamera_cikis_bildir yetkileri yanlış';
end if;
perform pg_temp.login(u_yonetici);
begin
  perform public.kamera_cikis_bildir('ZZ75KMR02', gen_random_uuid(), now() - interval '50 minutes',
                                     null, null);
  raise exception 'FAIL 75o: bir insan kamera çıkışı yazabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
if exists (select 1 from pg_trigger where tgname = 'kamera_cikis_bildirim_tg'
                                       and tgrelid = 'public.biletler'::regclass) then
  raise exception 'FAIL 75o: eski çıkış bildirim tetiği duruyor — iki bildirim gider';
end if;

raise notice 'PASS 75: kamera bileti olayın saatinde ödemesiz kapatır, herkes bildirim alır, borç kendi vardiyasında toplanıp Onay''a düşer, "Araç çıkmadı" yalnızca kameranın parasız kapattığını geri açar, benzer plaka kapatmaz';

--  76  Tek kapı: köprünün yön ipucu yalnızca YANLIŞ TAHMİNİ durdurur (055, 056)
perform pg_temp.logout();

v_txt := 'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)';
if to_regprocedure(v_txt) is null then
  raise exception 'FAIL 76a: kamera_tek_kapi ipucu parametresiyle yok — 056 çalıştırılmadı';
end if;
if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = 'kamera_tek_kapi') <> 1 then
  raise exception 'FAIL 76a: kamera_tek_kapi birden çok imzayla tanımlı';
end if;
if not has_function_privilege('service_role', v_txt, 'execute')
   or has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('authenticated', v_txt, 'execute') then
  raise exception 'FAIL 76a: kamera_tek_kapi yetkileri yanlış';
end if;
select tek_kapi_giris_yoksay_dk, tek_kapi_cikis_yoksay_dk
  into v_n, v_n2 from public.otopark_ayarlari where id = 1;
v_n := coalesce(v_n, 3);

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76AA101', gen_random_uuid(), now(), null, null, 'XYZ') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' then
  raise exception 'FAIL 76b: tanınmayan ipucu kararı değiştirdi (%)', v_json;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76BB202', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS'
   or not exists (select 1 from public.biletler where plaka = 'ZZ76BB202' and durum = 'ACIK') then
  raise exception 'FAIL 76b: giren ve bileti olmayan araç girmedi (%)', v_json;
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76CC303', v_islem, now(), null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'ISTISNA' or v_json ->> 'sebep' is distinct from 'CIKIS_BILETSIZ' then
  raise exception 'FAIL 76c: çıkan ve bileti olmayan araç insana gitmedi (%)', v_json;
end if;
if exists (select 1 from public.biletler where plaka = 'ZZ76CC303') then
  raise exception 'FAIL 76c: çıkan araca hayalet giriş bileti açıldı';
end if;
if (select count(*) from public.istisnalar
     where islem_id = v_islem and tur::text = 'ACIK_BILET_YOK' and yon = 'ORTAK'
       and plaka = 'ZZ76CC303' and cozuldu_at is null) <> 1 then
  raise exception 'FAIL 76c: ACIK_BILET_YOK kaydı (tek kapı) yazılmadı';
end if;
select id into v_id2 from public.istisnalar where islem_id = v_islem;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76CC303', v_islem, now(), null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'ISTISNA' or v_json ->> 'sebep' is distinct from 'TEKRAR'
   or (select count(*) from public.istisnalar where plaka = 'ZZ76CC303') <> 1 then
  raise exception 'FAIL 76h: tekrar oynatılan olay ikinci kayıt üretti (%)', v_json;
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76DD404', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
v_bilet := (v_json ->> 'bilet_id')::uuid;
if v_json ->> 'karar' is distinct from 'GIRIS' or v_bilet is null then
  raise exception 'FAIL 76e: hazırlık bileti açılmadı (%)', v_json;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76DD404', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' or v_json ->> 'sebep' is distinct from 'YENI_GIRIS' then
  raise exception 'FAIL 76e: az önce giren araç yok sayılmadı (%)', v_json;
end if;

update public.biletler
   set created_at = now() - make_interval(mins => v_n + 1) where id = v_bilet;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76DD404', v_islem, now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' or v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI' then
  raise exception 'FAIL 76d: giren aracın eski bileti kapanıp yenisi açılmadı (%)', v_json;
end if;
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'KAPALI' and cikis_kaynak::text = 'KAMERA'
                  and tahsil_kurus = 0 and notlar like '%çıkışı görülmedi%') then
  raise exception 'FAIL 76d: giren aracın eski bileti "çıkışı görülmedi" diye kapanmadı';
end if;
if exists (select 1 from public.istisnalar where islem_id = v_islem) then
  raise exception 'FAIL 76d: eski bileti olan girişte kart açıldı';
end if;
v_bilet := (v_json ->> 'bilet_id')::uuid;
update public.biletler
   set created_at = now() - make_interval(mins => v_n + 1) where id = v_bilet;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76DD404', gen_random_uuid(), now(), null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'CIKIS' or (v_json ->> 'bilet_id')::uuid is distinct from v_bilet
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'KAPALI') then
  raise exception 'FAIL 76f: çıkan aracın bileti kapanmadı (%)', v_json;
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76EE505', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
v_bilet2 := (v_json ->> 'bilet_id')::uuid;
if v_json ->> 'karar' is distinct from 'GIRIS' or v_bilet2 is null then
  raise exception 'FAIL 76g: hazırlık bileti açılmadı (%)', v_json;
end if;
update public.biletler
   set created_at = now() - make_interval(mins => v_n + 1) where id = v_bilet2;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76EE505', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' or v_json ->> 'sebep' is distinct from 'ICERIDE_ACIK'
   or not exists (select 1 from public.biletler
                   where id = v_bilet2 and durum = 'ACIK' and cikis_bekliyor_at is null) then
  raise exception 'FAIL 76g: içerideki biletli araç için bir şey yapıldı (%)', v_json;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76EE506', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' or v_json ->> 'sebep' is distinct from 'ICERIDE_BENZER'
   or exists (select 1 from public.biletler where plaka = 'ZZ76EE506')
   or exists (select 1 from public.istisnalar where plaka = 'ZZ76EE506') then
  raise exception 'FAIL 76g: benzer plakalı içerideki araç iz bıraktı (%)', v_json;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76DD404', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' or v_json ->> 'sebep' is distinct from 'YENI_CIKIS' then
  raise exception 'FAIL 76g: bileti az önce kapanan araç yok sayılmadı (%)', v_json;
end if;
update public.istisnalar set cozuldu_at = now()
 where tur::text = 'OKUNAMADI' and yon = 'ORTAK' and cozuldu_at is null
   and kaynak_zaman > now() - interval '30 minutes';
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76FF606', v_islem, now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' or v_json ->> 'sebep' is distinct from 'ICERIDE_GORULDU'
   or not exists (select 1 from public.biletler
                   where id = (v_json ->> 'bilet_id')::uuid and plaka = 'ZZ76FF606'
                     and durum = 'ACIK' and islem_id = v_islem)
   or exists (select 1 from public.istisnalar where plaka = 'ZZ76FF606') then
  raise exception 'FAIL 76g: içeride bileti olmayan araca bilet açılmadı (%)', v_json;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76FF606', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' or v_json ->> 'sebep' is distinct from 'ICERIDE_ACIK'
   or (select count(*) from public.biletler where plaka = 'ZZ76FF606') <> 1 then
  raise exception 'FAIL 76g: içeride yeniden görülen araç ikinci bilet ya da kart açtı (%)', v_json;
end if;
v_islem := gen_random_uuid();
v_id := public.istisna_yaz('ICERIDE_BILETSIZ', 'ORTAK', 'ZZ76GH707', 'KAMERA', v_islem,
                           null, null, now());
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ76DD405', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' or v_json ->> 'sebep' is distinct from 'YENI_CIKIS_BENZER'
   or exists (select 1 from public.istisnalar where plaka = 'ZZ76DD405')
   or exists (select 1 from public.biletler where plaka = 'ZZ76DD405') then
  raise exception 'FAIL 76g: az önce çıkanın benzeri içeride kart açtı (%)', v_json;
end if;

perform pg_temp.login(u_personel);
select public.istisna_bilet_ac(v_id, 'ZZ76GH707') into v_json;
perform pg_temp.logout();
if (v_json ->> 'zaten_vardi')::boolean is distinct from false
   or not exists (select 1 from public.biletler
                   where id = (v_json ->> 'bilet_id')::uuid and plaka = 'ZZ76GH707'
                     and durum = 'ACIK' and islem_id = v_islem)
   or not exists (select 1 from public.istisnalar
                   where id = v_id and cozuldu_by = u_personel and cozuldu_at is not null) then
  raise exception 'FAIL 76i: içeride bileti olmayan araç için giriş açılmadı (%)', v_json;
end if;
perform pg_temp.login(u_personel);
begin
  perform public.istisna_bilet_ac(v_id2, 'ZZ76CC303');
  raise exception 'FAIL 76i: çıkışta bileti olmayan araç kaydından giriş açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Bu kayıttan giriş açılamaz%' then
    raise exception 'FAIL 76i: yanlış ret sebebi: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

raise notice 'PASS 76: tek kapıda köprünün yön ipucu — çıkan biletsiz araca hayalet giriş yok; girenin eski bileti çıkışı görülmedi diye kapanır, yenisi açılır (090); içerideki biletli araç asla kapatılmaz, biletsizine bilet açılır (090); eski ICERIDE_BILETSIZ kartından "Giriş aç"';

--  77  Kameranın günlük özeti Yönetici'ye (057, 058)
perform pg_temp.logout();

foreach v_txt in array array['public.kamera_gunluk_sayim(date)', 'public.kamera_gunluk_rapor(date)'] loop
  if to_regprocedure(v_txt) is null then
    raise exception 'FAIL 77a: % yok — 058 çalıştırılmadı', v_txt;
  end if;
  if has_function_privilege('public', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 77a: % bir role açık', v_txt;
  end if;
end loop;
if not public.bildirim_yonetici_turu('KAMERA_GUNLUK') then
  raise exception 'FAIL 77a: KAMERA_GUNLUK Yönetici''ye özel değil';
end if;

v_gun := (now() at time zone 'Europe/Istanbul')::date;
v_json := public.kamera_gunluk_sayim(v_gun);
perform pg_temp.kamera();
perform public.kamera_tek_kapi('ZZ77KG001', gen_random_uuid(), now());
perform pg_temp.logout();
perform pg_temp.kamera();
perform public.kamera_tek_kapi('ZZ77KG202', gen_random_uuid(), now());
perform pg_temp.logout();
select id into v_bilet from public.biletler where plaka = 'ZZ77KG202' and durum = 'ACIK';
update public.biletler set created_at = now() - interval '30 minutes' where id = v_bilet;
perform pg_temp.kamera();
perform public.kamera_tek_kapi('ZZ77KG202', gen_random_uuid(), now());
perform pg_temp.logout();
if not exists (select 1 from public.biletler where id = v_bilet and durum = 'KAPALI'
                                              and cikis_kaynak::text = 'KAMERA') then
  raise exception 'FAIL 77b: hazırlık — kamera çıkışı kapatmadı';
end if;
perform pg_temp.kamera();
perform public.kamera_okunamadi('ORTAK', gen_random_uuid(), now(), null, null, null);
perform pg_temp.logout();
v_json2 := public.kamera_gunluk_sayim(v_gun);
if (v_json2 ->> 'giris')::int - (v_json ->> 'giris')::int is distinct from 2
   or (v_json2 ->> 'cikis')::int - (v_json ->> 'cikis')::int is distinct from 1
   or (v_json2 ->> 'personele')::int - (v_json ->> 'personele')::int is distinct from 1
   or (v_json2 ->> 'acik')::int - (v_json ->> 'acik')::int is distinct from 1 then
  raise exception 'FAIL 77b: sayım farkı yanlış (önce %, sonra %)', v_json, v_json2;
end if;

select kamera_aktif into v_bool from public.otopark_ayarlari where id = 1;
update public.otopark_ayarlari set kamera_aktif = true where id = 1;
select count(*) into v_n from public.notifications
 where tur::text = 'KAMERA_GUNLUK' and link = '/yonetim/kameralar?gun=' || v_gun::text;
if public.kamera_gunluk_rapor(v_gun) is distinct from false
   or (select count(*) from public.notifications
        where tur::text = 'KAMERA_GUNLUK' and link = '/yonetim/kameralar?gun=' || v_gun::text) <> v_n then
  raise exception 'FAIL 77c: kamera açıkken de günlük özet yazılmamalı (133, Günlük rapor var)';
end if;

update public.otopark_ayarlari set kamera_aktif = false where id = 1;
if public.kamera_gunluk_rapor(v_gun - 3) is distinct from false
   or exists (select 1 from public.notifications
               where tur::text = 'KAMERA_GUNLUK' and profile_id = u_yonetici
                 and link = '/yonetim/kameralar?gun=' || (v_gun - 3)::text) then
  raise exception 'FAIL 77d: kamera kapalıyken günlük özet yazıldı';
end if;
update public.otopark_ayarlari set kamera_aktif = v_bool where id = 1;

v_txt := pg_get_functiondef('public.run_gunluk_bakim()'::regprocedure);
if position('kamera_gunluk_rapor(' in v_txt) = 0 then
  raise exception 'FAIL 77e: run_gunluk_bakim kameranın günlük özetini çağırmıyor';
end if;

raise notice 'PASS 77: kameranın günlük sayımı doğru; özet bildirimi artık yazılmaz (133, Günlük rapor yeter)';

--  78  Araç Girişi'nde giriş saati (059)
perform pg_temp.logout();
if to_regprocedure('public.bilet_ac_saatli(text, uuid, text, uuid, text, text, text, text, timestamptz, text)') is null then
  raise exception 'FAIL 78: bilet_ac_saatli yok — 059 çalıştırılmadı';
end if;
if not exists (select 1 from public.profiles
                where id = u_personel and rol = 'PERSONEL' and durum = 'ACTIVE') then
  raise exception 'FAIL 78: fixture — u_personel aktif bir Personel değil';
end if;

if has_function_privilege('anon',
     'public.bilet_ac_saatli(text, uuid, text, uuid, text, text, text, text, timestamptz, text)', 'execute')
   or has_function_privilege('service_role',
     'public.bilet_ac_saatli(text, uuid, text, uuid, text, text, text, text, timestamptz, text)', 'execute')
   or not has_function_privilege('authenticated',
     'public.bilet_ac_saatli(text, uuid, text, uuid, text, text, text, text, timestamptz, text)', 'execute') then
  raise exception 'FAIL 78a: bilet_ac_saatli yetkileri yanlış';
end if;

perform pg_temp.login(u_pending);
begin
  perform public.bilet_ac_saatli('ZZ78SAAT1', gen_random_uuid(), null, null, null, null, null, null,
                                 now() - interval '3 hours', 'Test 78b');
  raise exception 'FAIL 78b: rolsüz kullanıcı saatli giriş açtı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then
    raise exception 'FAIL 78b: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
foreach v_txt in array array['ileri', 'eski', 'sebep_bos', 'saat_null'] loop
  begin
    case v_txt
      when 'ileri' then
        perform public.bilet_ac_saatli('ZZ78SAAT1', gen_random_uuid(), null, null, null, null, null, null,
                                       now() + interval '5 minutes', 'Test 78c');
      when 'eski' then
        perform public.bilet_ac_saatli('ZZ78SAAT1', gen_random_uuid(), null, null, null, null, null, null,
                                       now() - interval '1 year 1 day', 'Test 78c');
      when 'sebep_bos' then
        perform public.bilet_ac_saatli('ZZ78SAAT1', gen_random_uuid(), null, null, null, null, null, null,
                                       now() - interval '3 hours', '   ');
      else
        perform public.bilet_ac_saatli('ZZ78SAAT1', gen_random_uuid(), null, null, null, null, null, null,
                                       null, 'Test 78c');
    end case;
    raise exception 'FAIL 78c: % girdisi kabul edildi', v_txt;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    v_txt2 := case v_txt
                when 'ileri'     then '%ileri bir zaman%'
                when 'eski'      then '%bir yıldan eski%'
                when 'saat_null' then '%Giriş saati boş%'
                else '%Sebep zorunlu%' end;
    if sqlerrm not like v_txt2 then
      raise exception 'FAIL 78c: % için beklenmeyen hata: %', v_txt, sqlerrm;
    end if;
  end;
end loop;
perform pg_temp.logout();
if exists (select 1 from public.biletler where plaka = 'ZZ78SAAT1') then
  raise exception 'FAIL 78b-c: reddedilen saatli giriş bilet bıraktı';
end if;

v_islem := gen_random_uuid();
v_ts2 := date_trunc('minute', now()) - interval '3 hours';
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac_saatli('ZZ78SAAT1', v_islem, null, null, null, null, null, null,
                                  v_ts2, '  Araç önceden girmiş  ');
perform pg_temp.logout();
if v_bilet is null
   or not exists (select 1 from public.biletler
                   where id = v_bilet and plaka = 'ZZ78SAAT1' and durum = 'ACIK'
                     and giris_at = v_ts2 and giris_by = u_personel) then
  raise exception 'FAIL 78d: bilet seçilen saatte açılmadı';
end if;
if (select count(*) from public.audit_log
     where action = 'bilet_giris_duzeltildi' and row_id = v_bilet and actor = u_personel
       and (detay ->> 'yeni')::timestamptz = v_ts2
       and detay ->> 'sebep' = 'Araç önceden girmiş') <> 1 then
  raise exception 'FAIL 78d: saatli giriş audit_log''a yazılmadı';
end if;
if (select count(*) from public.notifications
     where profile_id = u_yonetici and tur = 'UCRET_DEGISIKLIGI'
       and link = '/gise/bilet/' || v_bilet) <> 1 then
  raise exception 'FAIL 78d: Yöneticiye tek bir giriş saati bildirimi gitmedi';
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac_saatli('ZZ78SAAT1', v_islem, null, null, null, null, null, null,
                                   v_ts2, 'Araç önceden girmiş');
perform pg_temp.logout();
if v_bilet2 is distinct from v_bilet
   or (select count(*) from public.biletler where plaka = 'ZZ78SAAT1') <> 1
   or (select count(*) from public.audit_log
        where action = 'bilet_giris_duzeltildi' and row_id = v_bilet) <> 1
   or (select count(*) from public.notifications
        where profile_id = u_yonetici and link = '/gise/bilet/' || v_bilet) <> 1 then
  raise exception 'FAIL 78e: yeniden deneme ikinci bilet, iz ya da bildirim yazdı';
end if;

raise notice 'PASS 78: Araç Girişi''nde seçilen saat — tek çağrıda açılır ve düzeltilir, reddedilen hiçbir şey bırakmaz, iz ve Yönetici bildirimi yazılır, yeniden deneme aynı bileti döner';

--  79  Yanlışlıkla çıkış verilen araç geri içeri (060)
perform pg_temp.logout();
if to_regprocedure('public.bilet_cikis_geri_al(uuid, text)') is null then
  raise exception 'FAIL 79: bilet_cikis_geri_al yok — 060 çalıştırılmadı';
end if;
if not exists (select 1 from public.profiles
                where id = u_personel and rol = 'PERSONEL' and durum = 'ACTIVE')
   or not exists (select 1 from public.profiles
                   where id = u_yonetici and rol = 'YONETICI' and durum = 'ACTIVE') then
  raise exception 'FAIL 79: fixture — u_personel / u_yonetici rolü beklenen gibi değil';
end if;

if has_function_privilege('anon', 'public.bilet_cikis_geri_al(uuid, text)', 'execute')
   or has_function_privilege('service_role', 'public.bilet_cikis_geri_al(uuid, text)', 'execute')
   or not has_function_privilege('authenticated', 'public.bilet_cikis_geri_al(uuid, text)', 'execute') then
  raise exception 'FAIL 79a: bilet_cikis_geri_al yetkileri yanlış';
end if;

update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE'
 where kapanis_at is null;
perform pg_temp.login(u_personel);
perform public.vardiya_ac(0);
perform pg_temp.logout();
select v.id into v_vardiya from public.vardiyalar v where v.kapanis_at is null;

v_ts2 := now() - interval '2 hours';
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ79GERI1', v_ts2, v_tarife_yeni, 'ACIK')
returning id into v_bilet;
perform pg_temp.login(u_yonetici);
perform public.bilet_ucret_iste(v_bilet, 1234, 'Test 79b ücret');   -- 112
perform pg_temp.login(u_personel);
perform * from public.bilet_kapat(v_bilet, null, null, null, null, 'MOBIL', false);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'KAPALI' and ucret_degistirildi
                  and kapatan_vardiya_id = v_vardiya) then
  raise exception 'FAIL 79b: fixture — bilet elle, ücreti değişmiş, vardiyada kapanmadı';
end if;
select count(*) into v_bigint from public.tahsilatlar;
perform pg_temp.login(u_pending);
begin
  perform public.bilet_cikis_geri_al(v_bilet, 'Test 79a');
  raise exception 'FAIL 79a: rolsüz kullanıcı çıkışı geri aldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then
    raise exception 'FAIL 79a: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
begin
  perform public.bilet_cikis_geri_al(v_bilet, '   ');
  raise exception 'FAIL 79b: boş sebeple geri alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Sebep zorunlu%' then
    raise exception 'FAIL 79b: beklenmeyen hata (sebep): %', sqlerrm;
  end if;
end;
if not exists (select 1 from public.biletler where id = v_bilet and durum = 'KAPALI') then
  raise exception 'FAIL 79b: reddedilen geri alma bileti açtı';
end if;
select public.bilet_cikis_geri_al(v_bilet, '  Yanlış araca çıkış verildi  ') into v_bool;
perform pg_temp.logout();
if v_bool is distinct from true
   or not exists (select 1 from public.biletler
                   where id = v_bilet and durum = 'ACIK' and giris_at = v_ts2
                     and cikis_at is null and cikis_by is null and cikis_kaynak is null
                     and kapatan_vardiya_id is null and cikis_foto is null
                     and cikis_bekliyor_at is null and ucret_kurus = 0
                     and tahsil_kurus = 0 and odeme_yontemi is null
                     and not ucret_degistirildi and ucret_sebep is null) then
  raise exception 'FAIL 79b: elle kapatılan bilet temiz biçimde geri açılmadı';
end if;
if (select count(*) from public.tahsilatlar) <> v_bigint then
  raise exception 'FAIL 79b: parasız geri alma tahsilat yazdı';
end if;
if (select count(*) from public.audit_log
     where action = 'bilet_cikis_geri_alindi' and row_id = v_bilet and actor = u_personel
       and detay ->> 'sebep' = 'Yanlış araca çıkış verildi') <> 1
   or (select count(*) from public.notifications
        where tur::text = 'KAMERA_GERI_ACILDI' and profile_id = u_yonetici
          and link = '/gise/bilet/' || v_bilet) <> 1 then
  raise exception 'FAIL 79b: geri alma denetime ya da Yönetici bildirimine yazılmadı';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.bilet_cikis_geri_al(v_bilet, 'Test 79e');
  raise exception 'FAIL 79e: açık bilet geri alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%çıkışı yapılmış%' then
    raise exception 'FAIL 79e: beklenmeyen hata (açık): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ79GERI2', now() - interval '2 hours', v_tarife_yeni, 'ACIK')
returning id into v_bilet2;
perform pg_temp.login(u_personel);
perform * from public.bilet_kapat(v_bilet2, 'NAKIT', null, null, null, 'MOBIL', true);
perform pg_temp.logout();
select id, tutar_kurus into v_id2, v_ucret from public.tahsilatlar
 where bilet_id = v_bilet2 and iptal_of is null and durum::text = 'BEKLIYOR';
if v_id2 is null or v_ucret <= 0 then
  raise exception 'FAIL 79c: fixture — ödenmiş çıkış onay bekleyen bir tahsilat yazmadı';
end if;
perform pg_temp.login(u_personel);
perform public.bilet_cikis_geri_al(v_bilet2, 'Yanlış araç seçildi');
perform pg_temp.logout();
if (select durum::text from public.tahsilatlar where id = v_id2) <> 'REDDEDILDI'
   or not exists (select 1 from public.tahsilatlar
                   where iptal_of = v_id2 and tutar_kurus = -v_ucret and yontem = 'NAKIT'
                     and vardiya_id = v_vardiya and durum::text = 'REDDEDILDI')
   or (select count(*) from public.tahsilatlar where iptal_of = v_id2) <> 1 then
  raise exception 'FAIL 79c: bekleyen ödeme karşı kayıtla Onay''dan düşmedi';
end if;
if not exists (select 1 from public.biletler
                where id = v_bilet2 and durum = 'ACIK' and tahsil_kurus = 0
                  and odeme_yontemi is null and ucret_kurus = 0) then
  raise exception 'FAIL 79c: ödenmiş bilet borçsuz açık hâle gelmedi';
end if;
if (select (detay ->> 'iade')::integer from public.audit_log
     where action = 'bilet_cikis_geri_alindi' and row_id = v_bilet2) is distinct from v_ucret then
  raise exception 'FAIL 79c: geri alınan tutar denetime yazılmadı';
end if;

perform pg_temp.login(u_personel);
perform * from public.bilet_kapat(v_bilet2, 'KREDI_KARTI', null, null, null, 'MOBIL', true);
perform pg_temp.logout();
select id, tutar_kurus into v_id, v_ucret from public.tahsilatlar
 where bilet_id = v_bilet2 and iptal_of is null and durum::text = 'BEKLIYOR';
perform pg_temp.login(u_yonetici);
perform public.tahsilat_onayla(array[v_id]);
perform pg_temp.logout();
if v_id is null or (select durum::text from public.tahsilatlar where id = v_id) <> 'ONAYLANDI' then
  raise exception 'FAIL 79d: fixture — ödeme onaylanmadı';
end if;
perform pg_temp.login(u_personel);
perform public.bilet_cikis_geri_al(v_bilet2, 'Yine yanlış araç');
perform pg_temp.logout();
if (select durum::text from public.tahsilatlar where id = v_id) <> 'ONAYLANDI'
   or not exists (select 1 from public.tahsilatlar
                   where iptal_of = v_id and tutar_kurus = -v_ucret and yontem = 'KREDI_KARTI'
                     and durum::text = 'ONAYLANDI')
   or (select count(*) from public.tahsilatlar where iptal_of = v_id2) <> 1 then
  raise exception 'FAIL 79d: onaylanmış ödemeye tek ve doğru ters kayıt yazılmadı';
end if;
if not exists (select 1 from public.biletler
                where id = v_bilet2 and durum = 'ACIK' and tahsil_kurus = 0) then
  raise exception 'FAIL 79d: onaylanmış ödemeli bilet geri açılmadı';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ79GERI3', now() - interval '2 hours', v_tarife_yeni, 'ACIK')
returning id into v_id;
perform pg_temp.login(u_personel);
perform * from public.bilet_kapat(v_id, null, null, null, null, 'MOBIL', false);
perform pg_temp.logout();
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ79GERI3', now(), v_tarife_yeni, 'ACIK');
perform pg_temp.login(u_personel);
begin
  perform public.bilet_cikis_geri_al(v_id, 'Test 79e');
  raise exception 'FAIL 79e: içeride aynı plakalı bilet varken geri alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%önce onu iptal%' then
    raise exception 'FAIL 79e: beklenmeyen hata (aynı plaka): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if not exists (select 1 from public.biletler where id = v_id and durum = 'KAPALI') then
  raise exception 'FAIL 79e: reddedilen geri alma bileti açtı (aynı plaka)';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ79GERI4', now() - interval '2 hours', v_tarife_yeni, 'ACIK')
returning id into v_id;
perform pg_temp.login(u_yonetici);
perform public.bilet_iptal(v_id, 'Test 79e iptal');
begin
  perform public.bilet_cikis_geri_al(v_id, 'Test 79e');
  raise exception 'FAIL 79e: iptal edilmiş bilet geri alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%çıkışı yapılmış%' then
    raise exception 'FAIL 79e: beklenmeyen hata (iptal): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ79GERI5', now() - interval '2 hours', v_tarife_yeni, 'ACIK')
returning id into v_id;
perform pg_temp.login(u_personel);
perform * from public.bilet_kapat(v_id, null, null, null, null, 'MOBIL', false);
perform pg_temp.logout();
update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE'
 where kapanis_at is null;
perform pg_temp.login(u_personel);
perform public.vardiya_ac(0);
begin
  perform public.bilet_cikis_geri_al(v_id, 'Test 79e');
  raise exception 'FAIL 79e: Personel başka vardiyanın biletini geri aldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%yetkiniz yok%' then
    raise exception 'FAIL 79e: beklenmeyen hata (vardiya): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
select public.bilet_cikis_geri_al(v_id, 'Yönetici düzeltti') into v_bool;
perform pg_temp.logout();
if v_bool is distinct from true
   or not exists (select 1 from public.biletler where id = v_id and durum = 'ACIK') then
  raise exception 'FAIL 79e: Yönetici başka vardiyanın biletini geri alamadı';
end if;
select v.id into v_vardiya from public.vardiyalar v where v.kapanis_at is null;

foreach v_txt in array array['ZZ79KMR01', 'ZZ79KMR02'] loop
  insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
  values (gen_random_uuid(), v_txt, now() - interval '2 hours', v_tarife_yeni, 'ACIK')
  returning id into v_id;
  perform pg_temp.kamera();
  perform public.kamera_cikis_bildir(v_txt, gen_random_uuid(), now(), null, null);
  perform pg_temp.logout();
  if not exists (select 1 from public.biletler
                  where id = v_id and durum = 'KAPALI' and cikis_kaynak = 'KAMERA'
                    and kapatan_vardiya_id = v_vardiya) then
    raise exception 'FAIL 79f-g: fixture — kamera % biletini vardiyada kapatmadı', v_txt;
  end if;
  v_n := 0;
  if v_txt = 'ZZ79KMR02' then
    perform pg_temp.login(u_personel);
    select public.bilet_tahsil(v_id, 'NAKIT') into v_n;
    perform pg_temp.logout();
  end if;
  perform pg_temp.login(u_personel);
  select public.bilet_cikis_geri_al(v_id, 'Araç kapıda bekledi') into v_bool;
  perform pg_temp.logout();
  if v_bool is distinct from true
     or not exists (select 1 from public.biletler
                     where id = v_id and durum = 'ACIK' and cikis_kaynak is null
                       and tahsil_kurus = 0)
     or (select count(*) from public.audit_log
          where action = 'bilet_kamera_geri_acildi' and row_id = v_id
            and detay ->> 'sebep' = 'Araç kapıda bekledi') <> 1
     or exists (select 1 from public.audit_log
                 where action = 'bilet_cikis_geri_alindi' and row_id = v_id) then
    raise exception 'FAIL 79f-g: kameranın kapattığı % bileti doğru geri açılmadı', v_txt;
  end if;
  if v_n > 0 and not exists (select 1 from public.tahsilatlar t
                              join public.tahsilatlar a on a.id = t.iptal_of
                             where a.bilet_id = v_id and t.tutar_kurus = -v_n) then
    raise exception 'FAIL 79g: kamera biletinin toplanan ödemesi geri alınmadı';
  end if;
  perform pg_temp.kamera();
  perform public.kamera_cikis_bildir(v_txt, gen_random_uuid(), now(), null, null);
  perform pg_temp.logout();
  if not exists (select 1 from public.biletler where id = v_id and durum = 'ACIK') then
    raise exception 'FAIL 79f-g: geri açılan % bileti kamera hemen yeniden kapattı', v_txt;
  end if;
end loop;

raise notice 'PASS 79: yanlışlıkla verilen çıkış geri alınır — sebepli, kendi vardiyası ya da Yönetici, para karşı kayıtla geri döner, bilet ilk giriş saatiyle açık, kamera hemen yeniden kapatmaz';

--  80  Abonman: ödeme günü, Personel ekler ve tahsil eder (061, 062)
perform pg_temp.logout();
if to_regprocedure('public.abonman_ekle(text, text, text, integer, integer, uuid, text, integer, public.odeme_yontemi)') is null
   or to_regprocedure('public.abonman_tahsil(uuid, public.odeme_yontemi, integer, boolean)') is null
   or to_regprocedure('public.abonman_sonraki_yenileme(integer, date)') is null then
  raise exception 'FAIL 80: 062 çalıştırılmadı (abonman_ekle / abonman_tahsil / abonman_sonraki_yenileme yok)';
end if;
if not exists (select 1 from public.profiles
                where id = u_personel and rol = 'PERSONEL' and durum = 'ACTIVE')
   or not exists (select 1 from public.profiles
                   where id = u_yonetici and rol = 'YONETICI' and durum = 'ACTIVE') then
  raise exception 'FAIL 80: fixture — u_personel / u_yonetici rolü beklenen gibi değil';
end if;

if to_regprocedure('public.abonman_tahsil(uuid, public.odeme_yontemi, integer)') is not null then
  raise exception 'FAIL 80a: eski abonman_tahsil(uuid, odeme_yontemi, integer) duruyor';
end if;
foreach v_txt in array array[
    'public.abonman_ekle(text, text, text, integer, integer, uuid, text, integer, public.odeme_yontemi)',
    'public.abonman_tahsil(uuid, public.odeme_yontemi, integer, boolean)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 80a: % yetkileri yanlış', v_txt;
  end if;
end loop;
foreach v_txt2 in array array['anon', 'authenticated', 'service_role'] loop
  if has_function_privilege(v_txt2, 'public.abonman_sonraki_yenileme(integer, date)', 'execute') then
    raise exception 'FAIL 80a: abonman_sonraki_yenileme % rolüne açık', v_txt2;
  end if;
end loop;
if not public.bildirim_yonetici_turu('YENI_ABONMAN') then
  raise exception 'FAIL 80a: YENI_ABONMAN Yönetici''ye özel bildirim değil';
end if;

foreach v_txt in array array[
    '13|2026-11-13|2026-12-13', '13|2026-11-12|2026-11-13', '31|2027-02-15|2027-02-28',
    '31|2027-02-28|2027-03-31', '31|2028-02-15|2028-02-29', '30|2028-02-29|2028-03-30',
    '1|2026-12-01|2027-01-01',  '15|2026-12-20|2027-01-15', '31|2026-04-30|2026-05-31',
    '31|2026-03-31|2026-04-30', '29|2027-01-31|2027-02-28', '1|2026-11-30|2026-12-01'] loop
  if public.abonman_sonraki_yenileme(split_part(v_txt, '|', 1)::integer,
                                     split_part(v_txt, '|', 2)::date)
     is distinct from split_part(v_txt, '|', 3)::date then
    raise exception 'FAIL 80b: sonraki ödeme günü yanlış (gün|tarih|beklenen = %): %', v_txt,
      public.abonman_sonraki_yenileme(split_part(v_txt, '|', 1)::integer,
                                      split_part(v_txt, '|', 2)::date);
  end if;
end loop;

v_gun := (now() at time zone 'Europe/Istanbul')::date;

perform pg_temp.login(u_pending);
begin
  perform public.abonman_ekle('ZZ80ABN1', 'X', null, 100000, 5, null, null, 100000, 'NAKIT');
  raise exception 'FAIL 80c: rolsüz kullanıcı abonman ekledi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then
    raise exception 'FAIL 80c: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE'
 where kapanis_at is null;
perform pg_temp.login(u_personel);
begin
  perform public.abonman_ekle('ZZ80ABN1', 'X', null, 100000, 5, null, null, 100000, 'NAKIT');
  raise exception 'FAIL 80d: vardiyasız Personel abonman ekledi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%vardiya%' then
    raise exception 'FAIL 80d: beklenmeyen hata (ekle): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.abonmanlar where plaka = 'ZZ80ABN1') then
  raise exception 'FAIL 80d: reddedilen ekleme abonman bıraktı';
end if;

select count(*) into v_bigint from public.tahsilatlar;
perform pg_temp.login(u_yonetici);
v_id := public.abonman_ekle('zz80 abn0', 'Ücretsiz Müşteri', null, 0, 13, null, null, 0, null);
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar
                where id = v_id and plaka = 'ZZ80ABN0' and durum = 'AKTIF' and yenileme_gunu = 13
                  and baslangic = v_gun
                  and bitis = public.abonman_sonraki_yenileme(13, v_gun)
                  and olusturan = u_yonetici) then
  raise exception 'FAIL 80d: Yönetici''nin ücretsiz abonmanı doğru eklenmedi';
end if;
if (select count(*) from public.tahsilatlar) <> v_bigint then
  raise exception 'FAIL 80d: ilk ödemesiz abonman tahsilat yazdı';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.abonman_tahsil(v_id, 'NAKIT', 100000, true);
  raise exception 'FAIL 80d: vardiyasız Personel abonman tahsil etti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%vardiya%' then
    raise exception 'FAIL 80d: beklenmeyen hata (tahsil): %', sqlerrm;
  end if;
end;
perform public.vardiya_ac(0);
perform pg_temp.logout();
select v.id into v_vardiya from public.vardiyalar v where v.kapanis_at is null;

select ad_soyad into v_txt3 from public.profiles where id = u_personel;
perform pg_temp.login(u_personel);
v_abonman := public.abonman_ekle('ZZ80ABN1', '  Test Müşteri  ', '5321234567', 150000, 5, null,
                                 null, 150000, 'NAKIT');
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar
                where id = v_abonman and plaka = 'ZZ80ABN1' and musteri_ad = 'Test Müşteri'
                  and musteri_tel = '5321234567' and ucret_kurus = 150000 and yenileme_gunu = 5
                  and durum::text = 'BEKLIYOR' and baslangic = v_gun
                  and bitis = public.abonman_sonraki_yenileme(5, v_gun)
                  and olusturan = u_personel) then
  raise exception 'FAIL 80e: Personel''in abonmanı doğru eklenmedi';
end if;
if (select count(*) from public.tahsilatlar
     where abonman_id = v_abonman and tur::text = 'ABONMAN' and tutar_kurus = 150000
       and yontem = 'NAKIT' and vardiya_id = v_vardiya and durum::text = 'BEKLIYOR'
       and created_by = u_personel and iptal_of is null) <> 1 then
  raise exception 'FAIL 80e: ilk ödeme vardiyaya, onay bekler hâlde yazılmadı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'abonman_ekle' and row_id = v_abonman and actor = u_personel) then
  raise exception 'FAIL 80e: abonman ekleme denetime yazılmadı';
end if;
if (select count(*) from public.notifications
     where profile_id = u_yonetici and tur::text = 'YENI_ABONMAN'
       and link = '/finans/onay?bolum=abone'   -- 115: onay bekler
       and govde like '%' || v_txt3 || '%' and govde like '%ZZ80ABN1%') <> 1 then
  raise exception 'FAIL 80e: Yönetici''ye Personel''in adıyla tek bildirim gitmedi';
end if;
perform pg_temp.login(u_personel);
select a.gecerli into v_bool from public.abonman_gecerli_mi('ZZ80ABN1') a;
perform pg_temp.logout();
if v_bool is distinct from false then
  raise exception 'FAIL 80e: onay bekleyen abonman girişte geçerli görünüyor';
end if;
perform pg_temp.login(u_yonetici);
perform public.abonman_onayla(v_abonman);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
select a.gecerli into v_bool from public.abonman_gecerli_mi('ZZ80ABN1') a;
perform pg_temp.logout();
if v_bool is distinct from true then
  raise exception 'FAIL 80e: yeni abonman girişte geçerli görünmüyor';
end if;

select count(*) into v_bigint from public.tahsilatlar;
perform pg_temp.login(u_personel);
foreach v_txt in array array['tutar0', 'gun0', 'gun32', 'cakisma'] loop
  begin
    case v_txt
      when 'tutar0' then
        perform public.abonman_ekle('ZZ80ABN2', 'X', null, 100000, 5, null, null, 0, null);
      when 'gun0' then
        perform public.abonman_ekle('ZZ80ABN2', 'X', null, 100000, 0, null, null, 100000, 'NAKIT');
      when 'gun32' then
        perform public.abonman_ekle('ZZ80ABN2', 'X', null, 100000, 32, null, null, 100000, 'NAKIT');
      else
        perform public.abonman_ekle('ZZ80ABN1', 'X', null, 100000, 5, null, null, 100000, 'NAKIT');
    end case;
    raise exception 'FAIL 80f: % kabul edildi', v_txt;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    v_txt2 := case v_txt
                when 'tutar0' then '%sıfırdan büyük%'
                when 'cakisma' then '%başka bir abonmanı var%'
                else '%1 ile 31%' end;
    if sqlerrm not like v_txt2 then
      raise exception 'FAIL 80f: % için beklenmeyen hata: %', v_txt, sqlerrm;
    end if;
  end;
end loop;
perform pg_temp.logout();
if exists (select 1 from public.abonmanlar where plaka = 'ZZ80ABN2')
   or (select count(*) from public.abonmanlar where plaka = 'ZZ80ABN1') <> 1
   or (select count(*) from public.tahsilatlar) <> v_bigint then
  raise exception 'FAIL 80f: reddedilen ekleme abonman ya da tahsilat bıraktı';
end if;

select bitis, baslangic into v_ts2, v_ts from (select bitis::timestamptz, baslangic::timestamptz
  from public.abonmanlar where id = v_abonman) x;
perform pg_temp.login(u_personel);
select public.abonman_tahsil(v_abonman, 'KREDI_KARTI', 150000, true) into v_id2;
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar
                where id = v_abonman and baslangic = v_ts::date and durum = 'AKTIF'
                  and bitis = public.abonman_sonraki_yenileme(5, v_ts2::date))
   or not exists (select 1 from public.tahsilatlar
                   where id = v_id2 and abonman_id = v_abonman and tutar_kurus = 150000
                     and yontem = 'KREDI_KARTI' and vardiya_id = v_vardiya and durum::text = 'BEKLIYOR') then
  raise exception 'FAIL 80g: süren abonman bir sonraki ödeme gününe uzamadı ya da ödeme vardiyaya yazılmadı';
end if;
select bitis::timestamptz into v_ts2 from public.abonmanlar where id = v_abonman;
select count(*) into v_bigint from public.tahsilatlar where abonman_id = v_abonman;
perform pg_temp.login(u_personel);
perform public.abonman_tahsil(v_abonman, 'NAKIT', 50000, false);
perform pg_temp.logout();
if (select bitis from public.abonmanlar where id = v_abonman) <> v_ts2::date
   or (select count(*) from public.tahsilatlar where abonman_id = v_abonman) <> v_bigint + 1 then
  raise exception 'FAIL 80g: uzatmasız tahsilat bitişi değiştirdi ya da ödeme yazmadı';
end if;

update public.abonmanlar
   set baslangic = v_gun - 60, bitis = v_gun - 20, durum = 'AKTIF'
 where id = v_id;
perform pg_temp.login(u_personel);
perform public.abonman_tahsil(v_id, 'NAKIT', 100000, true);
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar
                where id = v_id and durum = 'AKTIF' and baslangic = v_gun - 60
                  and bitis = public.abonman_sonraki_yenileme(13, v_gun - 20)) then
  raise exception 'FAIL 80g: süresi dolan abonman eski bitişinden uzamadı (139)';
end if;

update public.abonmanlar set durum = 'IPTAL' where id = v_id;
select count(*) into v_bigint from public.tahsilatlar;
perform pg_temp.login(u_personel);
begin
  perform public.abonman_tahsil(v_id, 'NAKIT', 100000, true);
  raise exception 'FAIL 80g: iptal edilmiş abonman tahsil edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%İptal edilmiş%' then
    raise exception 'FAIL 80g: beklenmeyen hata (iptal): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if (select count(*) from public.tahsilatlar) <> v_bigint then
  raise exception 'FAIL 80g: reddedilen tahsilat satır bıraktı';
end if;

perform pg_temp.login(u_personel);
update public.abonmanlar set ucret_kurus = 1 where id = v_abonman;
get diagnostics v_n = row_count;
delete from public.abonmanlar where id = v_abonman;
get diagnostics v_n2 = row_count;
if v_n <> 0 or v_n2 <> 0 then
  raise exception 'FAIL 80h: Personel abonmanı doğrudan değiştirdi/sildi (% / %)', v_n, v_n2;
end if;
begin
  insert into public.abonmanlar (plaka, baslangic, bitis, ucret_kurus)
  values ('ZZ80ABN3', v_gun, v_gun + 30, 1);
  raise exception 'FAIL 80h: Personel abonmanı doğrudan ekledi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%row-level security%' then
    raise exception 'FAIL 80h: beklenmeyen hata (ekleme): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar where id = v_abonman and ucret_kurus = 150000) then
  raise exception 'FAIL 80h: Personel''in denemesi abonmanı değiştirdi';
end if;

raise notice 'PASS 80: abonman ödeme günüyle — Personel görür, ilk ödemeyle ekler (Yönetici adıyla bilgilenir) ve tahsil eder; uzatma aynı çağrıda; düzenleme Yönetici''de';

--  81  Kim yaptı: toplayan ve onaylayan (063)
perform pg_temp.logout();
if to_regprocedure('public.kasa_hareketi_kaydeden()') is null then
  raise exception 'FAIL 81: 063 çalıştırılmadı (kasa_hareketi_kaydeden yok)';
end if;
if not exists (select 1 from public.profiles
                where id = u_personel and rol = 'PERSONEL' and durum = 'ACTIVE')
   or not exists (select 1 from public.profiles
                   where id = u_yonetici and rol = 'YONETICI' and durum = 'ACTIVE') then
  raise exception 'FAIL 81: fixture — u_personel / u_yonetici rolü beklenen gibi değil';
end if;
select ad_soyad into v_txt  from public.profiles where id = u_personel;
select ad_soyad into v_txt2 from public.profiles where id = u_yonetici;

if not has_function_privilege('authenticated', 'public.onay_listesi(public.onay_durum)', 'execute')
   or has_function_privilege('anon', 'public.onay_listesi(public.onay_durum)', 'execute')
   or has_function_privilege('service_role', 'public.onay_listesi(public.onay_durum)', 'execute') then
  raise exception 'FAIL 81a: onay_listesi yetkileri yanlış';
end if;
foreach v_txt3 in array array['anon', 'authenticated', 'service_role'] loop
  if has_function_privilege(v_txt3, 'public.kasa_hareketi_kaydeden()', 'execute') then
    raise exception 'FAIL 81a: kasa_hareketi_kaydeden % rolüne açık', v_txt3;
  end if;
end loop;
if not exists (select 1 from pg_trigger
                where tgrelid = 'public.kasa_hareketleri'::regclass
                  and tgname = 'kasa_hareketi_kaydeden_tg' and not tgisinternal) then
  raise exception 'FAIL 81a: kasa_hareketi_kaydeden_tg tetiği yok';
end if;

v_gun := (now() at time zone 'Europe/Istanbul')::date;
perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
v_id  := public.abonman_ekle('ZZ81ABN1', 'zz81 bir', null, 90000, 7, null, null, 90000, 'NAKIT');
v_id2 := public.abonman_ekle('ZZ81ABN2', 'zz81 iki', null, 80000, 9, null, null, 80000, 'KREDI_KARTI');
perform pg_temp.logout();
select t.id into v_islem from public.tahsilatlar t where t.abonman_id = v_id  and t.iptal_of is null;
select t.id into v_hesap from public.tahsilatlar t where t.abonman_id = v_id2 and t.iptal_of is null;
if v_islem is null or v_hesap is null then
  raise exception 'FAIL 81b: fixture — abonman ödemeleri yazılmadı';
end if;

perform pg_temp.login(u_yonetici);
select * into v_rec from public.onay_listesi('BEKLIYOR') o where o.id = v_islem;
if not found then
  raise exception 'FAIL 81b: bekleyen ödeme onay_listesi''nde yok';
end if;
if v_rec.personel is distinct from v_txt
   or v_rec.onaylayan is not null or v_rec.onay_at is not null then
  raise exception 'FAIL 81b: bekleyen satır yanlış (toplayan %, onaylayan %, an %)',
    v_rec.personel, v_rec.onaylayan, v_rec.onay_at;
end if;

if public.tahsilat_onayla(array[v_islem]) <> 1 then
  raise exception 'FAIL 81c: tahsilat_onayla satırı onaylamadı';
end if;
select * into v_rec from public.onay_listesi('ONAYLANDI') o where o.id = v_islem;
if not found then
  raise exception 'FAIL 81c: onaylanan ödeme onay_listesi(ONAYLANDI)''nda yok';
end if;
if v_rec.personel is distinct from v_txt
   or v_rec.onaylayan is distinct from v_txt2
   or v_rec.onay_at is null then
  raise exception 'FAIL 81c: onaylanan satır yanlış (toplayan %, onaylayan %, an %)',
    v_rec.personel, v_rec.onaylayan, v_rec.onay_at;
end if;

if public.tahsilat_reddet(array[v_hesap], 'zz81 deneme') <> 1 then
  raise exception 'FAIL 81d: tahsilat_reddet satırı reddetmedi';
end if;
select * into v_rec from public.onay_listesi('REDDEDILDI') o where o.id = v_hesap;
if not found then
  raise exception 'FAIL 81d: reddedilen ödeme onay_listesi(REDDEDILDI)''nda yok';
end if;
if v_rec.personel is distinct from v_txt
   or v_rec.onaylayan is distinct from v_txt2
   or v_rec.onay_at is null
   or v_rec.onay_notu is distinct from 'zz81 deneme' then
  raise exception 'FAIL 81d: reddedilen satır yanlış (toplayan %, reddeden %, not %)',
    v_rec.personel, v_rec.onaylayan, v_rec.onay_notu;
end if;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
begin
  perform * from public.onay_listesi('ONAYLANDI');
  raise exception 'FAIL 81e: Personel onay_listesi''ni okudu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then
    raise exception 'FAIL 81e: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
insert into public.kasa_hareketleri (tur, tutar_kurus, aciklama, kategori, yontem)
values ('GIDER', 1234, 'zz81 elle', 'Diğer', 'NAKIT')
returning id into v_id;
insert into public.kasa_hareketleri (tur, tutar_kurus, aciklama, kategori, yontem, created_by)
values ('GELIR', 4321, 'zz81 taklit', 'Diğer', 'NAKIT', u_personel)
returning id into v_id2;
perform pg_temp.logout();
if (select created_by from public.kasa_hareketleri where id = v_id) is distinct from u_yonetici then
  raise exception 'FAIL 81f: elle girilen kasa kaydında kaydeden Yönetici değil';
end if;
if (select created_by from public.kasa_hareketleri where id = v_id2) is distinct from u_yonetici then
  raise exception 'FAIL 81f: kasa kaydında kaydeden taklit edilebildi';
end if;

insert into public.kasa_tekrar_kurallari (tur, tutar_kurus, kategori, aciklama, yontem,
                                         odeme_gunu, next_run, created_by)
values ('GIDER', 5555, 'Diğer', 'zz81 kural', 'HAVALE', 5, v_gun + 400, u_yonetici)
returning id into v_id;
insert into public.kasa_hareketleri (tur, tutar_kurus, aciklama, kategori, yontem,
                                     tekrar_kural_id, tarih)
values ('GIDER', 5555, 'zz81 kural', 'Diğer', 'HAVALE', v_id, v_gun + 400)
returning id into v_id2;
if (select created_by from public.kasa_hareketleri where id = v_id2) is distinct from u_yonetici then
  raise exception 'FAIL 81g: düzenli kayıt satırı kuralı yazanı almadı';
end if;

insert into public.kasa_hareketleri (tur, tutar_kurus, aciklama, kategori, yontem, created_by)
values ('GELIR', 777, 'zz81 cop', 'Diğer', 'NAKIT', u_personel)
returning id into v_id;
if (select created_by from public.kasa_hareketleri where id = v_id) is distinct from u_personel then
  raise exception 'FAIL 81h: fixture — oturumsuz eklemede gönderilen kaydeden korunmadı';
end if;
delete from public.kasa_hareketleri where id = v_id;
select c.id into v_id2 from public.cop c
 where c.tablo = 'kasa_hareketleri' and c.kayit_id = v_id;
if v_id2 is null then
  raise exception 'FAIL 81h: fixture — silinen kasa kaydı çöpe düşmedi';
end if;
perform pg_temp.login(u_yonetici);
perform public.cop_geri_al(v_id2);
perform pg_temp.logout();
if (select created_by from public.kasa_hareketleri where id = v_id) is distinct from u_personel then
  raise exception 'FAIL 81h: çöpten geri alınan kasa kaydının kaydedeni değişti';
end if;

raise notice 'PASS 81: kim yaptı — onay_listesi toplayanı ve onaylayanı/reddedeni adıyla, anıyla verir; kasa kaydının kaydedeni hep dolar, taklit edilemez';

--  82  Ücretsiz çıkış: sebep + zorunlu not (064, 065)
perform pg_temp.logout();
if to_regprocedure('public.bilet_ucretsiz_cikis(uuid, public.ucretsiz_sebep, text)') is null then
  raise exception 'FAIL 82: 065 çalıştırılmadı (bilet_ucretsiz_cikis yok)';
end if;
if not exists (select 1 from public.profiles
                where id = u_personel and rol = 'PERSONEL' and durum = 'ACTIVE')
   or not exists (select 1 from public.profiles
                   where id = u_yonetici and rol = 'YONETICI' and durum = 'ACTIVE') then
  raise exception 'FAIL 82: fixture — u_personel / u_yonetici rolü beklenen gibi değil';
end if;
select ad_soyad into v_txt from public.profiles where id = u_personel;

select string_agg(e.enumlabel, ',' order by e.enumsortorder) into v_txt2
  from pg_enum e where e.enumtypid = 'public.ucretsiz_sebep'::regtype;
if v_txt2 is distinct from 'FIYAT_SORDU,POLIS,ACIL,PERSONEL,DIGER' then
  raise exception 'FAIL 82a: ucretsiz_sebep değerleri beklenmedik: %', v_txt2;
end if;
v_txt3 := 'public.bilet_ucretsiz_cikis(uuid, public.ucretsiz_sebep, text)';
if not has_function_privilege('authenticated', v_txt3, 'execute')
   or has_function_privilege('anon', v_txt3, 'execute')
   or has_function_privilege('service_role', v_txt3, 'execute') then
  raise exception 'FAIL 82a: bilet_ucretsiz_cikis yetkileri yanlış';
end if;
if not public.bildirim_yonetici_turu('UCRETSIZ_CIKIS') then
  raise exception 'FAIL 82a: UCRETSIZ_CIKIS Yönetici''ye özel bildirim değil';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ82UCR1', now() - interval '3 hours', v_tarife_yeni, 'ACIK')
returning id into v_bilet;
v_ucret := public.ucret_hesapla(now() - interval '3 hours', now(), v_tarife_yeni);
if coalesce(v_ucret, 0) <= 0 then
  raise exception 'FAIL 82: fixture — 3 saatlik kalışın ücreti yok (%)', v_ucret;
end if;

perform pg_temp.login(u_pending);
begin
  perform public.bilet_ucretsiz_cikis(v_bilet, 'POLIS', 'Ekip aracı');
  raise exception 'FAIL 82b: rolsüz kullanıcı ücretsiz çıkış verdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then
    raise exception 'FAIL 82b: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
foreach v_txt2 in array array['', '   ', repeat('x', 201)] loop
  begin
    perform public.bilet_ucretsiz_cikis(v_bilet, 'POLIS', v_txt2);
    raise exception 'FAIL 82c: geçersiz notla (% karakter) ücretsiz çıkış verildi', length(v_txt2);
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    if sqlerrm not like '%Not%' then
      raise exception 'FAIL 82c: beklenmeyen hata (not): %', sqlerrm;
    end if;
  end;
end loop;
begin
  perform public.bilet_ucretsiz_cikis(v_bilet, 'POLIS', null);
  raise exception 'FAIL 82c: notsuz ücretsiz çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Not%' then
    raise exception 'FAIL 82c: beklenmeyen hata (null not): %', sqlerrm;
  end if;
end;
begin
  perform public.bilet_ucretsiz_cikis(v_bilet, null, 'Ekip aracı');
  raise exception 'FAIL 82c: sebepsiz ücretsiz çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Sebep%' then
    raise exception 'FAIL 82c: beklenmeyen hata (sebep): %', sqlerrm;
  end if;
end;
v_vardiya := public.acik_vardiyam();
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'ACIK' and ucretsiz_sebep is null) then
  raise exception 'FAIL 82c: reddedilen deneme bileti değiştirdi';
end if;

select count(*) into v_bigint from public.tahsilatlar;
perform pg_temp.login(u_personel);
perform public.bilet_ucretsiz_cikis(v_bilet, 'POLIS', '  Ekip aracı  ');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'KAPALI'
                  and ucret_kurus = 0 and tahsil_kurus = 0 and odeme_yontemi is null
                  and ucretsiz_sebep = 'POLIS' and ucretsiz_not = 'Ekip aracı'
                  and ucret_degistirildi and ucret_sebep like 'Ücretsiz çıkış%'
                  and cikis_by = u_personel and cikis_kaynak = 'MOBIL'
                  and kapatan_vardiya_id is not distinct from v_vardiya
                  and cikis_at is not null) then
  raise exception 'FAIL 82d: bilet ücretsiz çıkışla doğru kapanmadı';
end if;
if (select count(*) from public.tahsilatlar) <> v_bigint then
  raise exception 'FAIL 82d: ücretsiz çıkış tahsilat satırı yazdı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_ucretsiz_cikis' and row_id = v_bilet
                  and actor = u_personel
                  and (detay ->> 'hesaplanan')::integer > 0
                  and detay ->> 'sebep' = 'POLIS') then
  raise exception 'FAIL 82d: denetim kaydı yok ya da eksik';
end if;
if (select count(*) from public.notifications
     where profile_id = u_yonetici and tur::text = 'UCRETSIZ_CIKIS'
       and link = '/gise/bilet/' || v_bilet
       and govde like '%' || v_txt || '%' and govde like '%ZZ82UCR1%'
       and govde like '%Polis%' and govde like '%Ekip aracı%') <> 1 then
  raise exception 'FAIL 82d: Yönetici''ye Personel''in adıyla tek bildirim gitmedi';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.bilet_ucretsiz_cikis(v_bilet, 'DIGER', 'Tekrar');
  raise exception 'FAIL 82e: kapanmış bilete ikinci kez ücretsiz çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten%' then
    raise exception 'FAIL 82e: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum,
                             indirim_kurus, puan_kullanilan)
values (gen_random_uuid(), 'ZZ82UCR2', now() - interval '3 hours', v_tarife_yeni, 'ACIK', 100, 10)
returning id into v_bilet2;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_ucretsiz_cikis(v_bilet2, 'FIYAT_SORDU', 'Fiyat sordu, çıktı');
  raise exception 'FAIL 82f: puan kullanılmış bilete ücretsiz çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%puan%' then
    raise exception 'FAIL 82f: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if not exists (select 1 from public.biletler where id = v_bilet2 and durum = 'ACIK') then
  raise exception 'FAIL 82f: reddedilen deneme bileti kapattı';
end if;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ82UCR3', now() - interval '3 hours', v_tarife_yeni, 'ACIK')
returning id into v_id;
perform pg_temp.login(u_yonetici);
perform public.bilet_ucretsiz_cikis(v_id, 'ACIL', 'Ambulans');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_id and durum = 'KAPALI' and ucretsiz_sebep = 'ACIL'
                  and cikis_by = u_yonetici) then
  raise exception 'FAIL 82g: Yönetici''nin ücretsiz çıkışı bileti kapatmadı';
end if;
if exists (select 1 from public.notifications
            where profile_id = u_yonetici and tur::text = 'UCRETSIZ_CIKIS'
              and link = '/gise/bilet/' || v_id) then
  raise exception 'FAIL 82g: Yönetici kendi ücretsiz çıkışı için bildirim aldı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_ucretsiz_cikis' and row_id = v_id
                  and actor = u_yonetici) then
  raise exception 'FAIL 82g: Yönetici''nin ücretsiz çıkışı denetime yazılmadı';
end if;

perform pg_temp.login(u_yonetici);
perform public.bilet_cikis_geri_al(v_id, 'Araç içeride');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_id and durum = 'ACIK'
                  and ucretsiz_sebep is null and ucretsiz_not is null) then
  raise exception 'FAIL 82h: geri açılan ücretsiz çıkışın sebebi/notu kaldı';
end if;

raise notice 'PASS 82: ücretsiz çıkış — her rol, sebep ve zorunlu notla; para yazılmaz, bilet 0 ₺ kapanır, Yönetici adıyla bilgilenir; geri açılınca sebep düşer';

--  83  Sonradan ücretsiz (066): kameranın ya da "Çıkış Ver"in borçlu
--  Sahip (2026-11-15): kamera aracı ödemesiz kapatınca (054) bilet "Ödeme

select ad_soyad into v_txt from public.profiles where id = u_personel;

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ83SON1', now() - interval '3 hours', v_tarife_yeni, 'ACIK')
returning id into v_bilet;
perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
v_vardiya := public.acik_vardiyam();
perform * from public.bilet_kapat(v_bilet, null, null, null, null, 'MOBIL', false);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'KAPALI' and ucret_kurus = 5000
                  and tahsil_kurus = 0 and kapatan_vardiya_id = v_vardiya) then
  raise exception 'FAIL 83a: fixture — bilet 5000 kuruş borçlu kapanmadı';
end if;

perform pg_temp.login(u_pending);
begin
  perform public.bilet_ucretsiz_cikis(v_bilet, 'POLIS', 'Ekip aracı');
  raise exception 'FAIL 83b: PENDING kapalı bilete ücretsiz çıkış verdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then
    raise exception 'FAIL 83b: beklenmeyen hata (PENDING): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
begin
  perform public.bilet_ucretsiz_cikis(v_bilet, 'POLIS', '   ');
  raise exception 'FAIL 83b: notsuz sonradan ücretsiz verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Not%' then
    raise exception 'FAIL 83b: beklenmeyen hata (not): %', sqlerrm;
  end if;
end;
begin
  perform public.bilet_ucretsiz_cikis(v_bilet, null, 'Ekip aracı');
  raise exception 'FAIL 83b: sebepsiz sonradan ücretsiz verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Sebep%' then
    raise exception 'FAIL 83b: beklenmeyen hata (sebep): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and ucret_kurus = 5000 and ucretsiz_sebep is null) then
  raise exception 'FAIL 83b: reddedilen deneme bileti değiştirdi';
end if;

select count(*) into v_bigint from public.tahsilatlar;
select cikis_at into v_ts from public.biletler where id = v_bilet;
perform pg_temp.login(u_personel);
perform public.bilet_ucretsiz_cikis(v_bilet, 'POLIS', '  Ekip aracı, kamera çıkışı  ');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'KAPALI'
                  and cikis_at = v_ts and cikis_by = u_personel and cikis_kaynak = 'MOBIL'
                  and ucret_kurus = 0 and tahsil_kurus = 0 and odeme_yontemi is null
                  and ucretsiz_sebep = 'POLIS' and ucretsiz_not = 'Ekip aracı, kamera çıkışı'
                  and ucretsiz_by = u_personel and ucretsiz_at is not null
                  and ucret_degistirildi and ucret_sebep like 'Ücretsiz çıkış%') then
  raise exception 'FAIL 83c: kapalı bilet sonradan ücretsize doğru dönmedi';
end if;
if (select count(*) from public.tahsilatlar) <> v_bigint then
  raise exception 'FAIL 83c: sonradan ücretsiz tahsilat satırı yazdı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_ucretsiz_cikis' and row_id = v_bilet
                  and actor = u_personel
                  and (detay ->> 'hesaplanan')::integer = 5000
                  and (detay ->> 'sonradan')::boolean) then
  raise exception 'FAIL 83c: denetim kaydı yok ya da eksik (hesaplanan / sonradan)';
end if;
if (select count(*) from public.notifications
     where profile_id = u_yonetici and tur::text = 'UCRETSIZ_CIKIS'
       and link = '/gise/bilet/' || v_bilet
       and govde like '%' || v_txt || '%' and govde like '%ZZ83SON1%') <> 1 then
  raise exception 'FAIL 83c: Yönetici''ye Personel''in adıyla tek bildirim gitmedi';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.bilet_ucretsiz_cikis(v_bilet, 'DIGER', 'Tekrar');
  raise exception 'FAIL 83d: ikinci kez sonradan ücretsiz verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten ücretsiz%' then
    raise exception 'FAIL 83d: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ83SON2', now() - interval '3 hours', v_tarife_yeni, 'ACIK')
returning id into v_bilet2;
perform pg_temp.login(u_personel);
perform * from public.bilet_kapat(v_bilet2, 'NAKIT');
begin
  perform public.bilet_ucretsiz_cikis(v_bilet2, 'FIYAT_SORDU', 'Fiyat sordu');
  raise exception 'FAIL 83e: ödenmiş bilete sonradan ücretsiz verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%ödeme%' then
    raise exception 'FAIL 83e: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet2 and ucret_kurus = 5000 and tahsil_kurus = 5000
                  and ucretsiz_sebep is null)
   or (select count(*) from public.tahsilatlar
        where bilet_id = v_bilet2 and iptal_of is null and tutar_kurus = 5000) <> 1 then
  raise exception 'FAIL 83e: reddedilen deneme ödenmiş bileti değiştirdi';
end if;

begin
  update public.biletler set ucret_kurus = 0 where id = v_bilet2;
  raise exception 'FAIL 83f: kapanmış biletin ücreti bayraksız değişti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Kapanmış bilet değiştirilemez%' then
    raise exception 'FAIL 83f: beklenmeyen hata (bayraksız): %', sqlerrm;
  end if;
end;
begin
  perform set_config('app.bilet_ucretsiz', v_bilet2::text, true);
  update public.biletler set tahsil_kurus = 1 where id = v_bilet2;
  raise exception 'FAIL 83f: app.bilet_ucretsiz tahsil tutarını değiştirtti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Kapanmış bilet değiştirilemez%' then
    raise exception 'FAIL 83f: beklenmeyen hata (bayraklı): %', sqlerrm;
  end if;
end;
perform set_config('app.bilet_ucretsiz', '', true);

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
values (gen_random_uuid(), 'ZZ83SON3', now() - interval '3 hours', v_tarife_yeni, 'ACIK')
returning id into v_id;
perform pg_temp.login(u_personel);
perform public.bilet_ucretsiz_cikis(v_id, 'ACIL', 'Ambulans');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_id and durum = 'KAPALI'
                  and ucretsiz_by = u_personel and ucretsiz_at = cikis_at) then
  raise exception 'FAIL 83g: açık bilet yolu vereni/zamanı yazmadı';
end if;
if exists (select 1 from public.biletler
            where ucretsiz_sebep is not null and ucretsiz_at is null) then
  raise exception 'FAIL 83g: zamanı boş ücretsiz çıkış var (geçmiş doldurulmadı)';
end if;

perform pg_temp.login(u_yonetici);
perform public.bilet_cikis_geri_al(v_bilet, 'Araç içeride');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'ACIK'
                  and ucretsiz_sebep is null and ucretsiz_not is null
                  and ucretsiz_by is null and ucretsiz_at is null) then
  raise exception 'FAIL 83h: geri açılan sonradan ücretsizin izleri kaldı';
end if;

raise notice 'PASS 83: borçlu kapanmış bilete sonradan ücretsiz çıkış — tahsil yetkisiyle, para yazılmaz, koruma dar; veren ve zaman yazılır';

--  84  Personel'in Çıkanlar penceresi (067): son 3 İstanbul günü
--  Sahip (2026-11-15): Personel "Bugün" ve "3 gün" görür, daha geriyi görmez.

v_ts := ((now() at time zone 'Europe/Istanbul')::date - 2)::timestamp
          at time zone 'Europe/Istanbul';

insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum, cikis_kaynak)
values (gen_random_uuid(), 'ZZ84PNC1', v_ts - interval '59 minutes', v_ts + interval '1 minute',
        v_tarife_yeni, 'KAPALI', 'KAMERA')
returning id into v_bilet;
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum, cikis_kaynak)
values (gen_random_uuid(), 'ZZ84PNC2', v_ts - interval '61 minutes', v_ts - interval '1 minute',
        v_tarife_yeni, 'KAPALI', 'KAMERA')
returning id into v_bilet2;
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             iptal_sebep, iptal_at)
values (gen_random_uuid(), 'ZZ84PNC3', v_ts - interval '59 minutes', v_ts + interval '1 minute',
        v_tarife_yeni, 'IPTAL', 'Deneme', v_ts + interval '1 minute')
returning id into v_id;

perform pg_temp.login(u_personel);
if not exists (select 1 from public.biletler where id = v_bilet) then
  raise exception 'FAIL 84a: Personel 3 günlük penceredeki çıkışı göremiyor';
end if;
if exists (select 1 from public.biletler where id = v_bilet2) then
  raise exception 'FAIL 84a: Personel 3 günden eski çıkışı görüyor';
end if;
if exists (select 1 from public.biletler where id = v_id) then
  raise exception 'FAIL 84a: Personel başka vardiyanın iptal biletini görüyor';
end if;
perform pg_temp.logout();

perform pg_temp.login(u_pending);
select count(*) into v_n from public.biletler where id in (v_bilet, v_bilet2, v_id);
perform pg_temp.logout();
if v_n <> 0 then
  raise exception 'FAIL 84b: PENDING penceredeki biletleri görüyor (%)', v_n;
end if;
perform pg_temp.login(u_yonetici);
select count(*) into v_n from public.biletler where id in (v_bilet, v_bilet2, v_id);
perform pg_temp.logout();
if v_n <> 3 then
  raise exception 'FAIL 84b: Yönetici tüm biletleri göremiyor (% / 3)', v_n;
end if;

perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
v_vardiya := public.acik_vardiyam();
begin
  perform public.bilet_tahsil(v_bilet, 'NAKIT');
  raise exception 'FAIL 84c: Personel penceredeki başka vardiya biletini tahsil etti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%yetkiniz yok%' then
    raise exception 'FAIL 84c: beklenmeyen hata (tahsil): %', sqlerrm;
  end if;
end;
begin
  perform public.bilet_ucretsiz_cikis(v_bilet, 'DIGER', 'Deneme');
  raise exception 'FAIL 84c: Personel penceredeki başka vardiya biletine ücretsiz verdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%yetkiniz yok%' then
    raise exception 'FAIL 84c: beklenmeyen hata (ücretsiz): %', sqlerrm;
  end if;
end;
perform pg_temp.logout();

insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             cikis_kaynak, kapatan_vardiya_id)
values (gen_random_uuid(), 'ZZ84PNC4', v_ts - interval '10 days 1 hour', v_ts - interval '10 days',
        v_tarife_yeni, 'KAPALI', 'MOBIL', v_vardiya)
returning id into v_id2;
perform pg_temp.login(u_personel);
if not exists (select 1 from public.biletler where id = v_id2) then
  raise exception 'FAIL 84d: Personel kendi vardiyasının eski biletini göremiyor';
end if;
perform pg_temp.logout();

raise notice 'PASS 84: Personel kapanmış çıkışları son 3 İstanbul gününde okur, daha eskisini görmez; işlem yine kendi vardiyasında';

--  85  Abonmanı kim ekledi (sahip 2026-11-15)
--  Abonman listesi ve detayı "Ekleyen: Ad" gösterir. Veri 062'den beri var:

perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
v_id := public.abonman_ekle('ZZ85ABN1', 'zz85 bir', null, 70000, 3, null, null, 70000, 'NAKIT');
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
v_id2 := public.abonman_ekle('ZZ85ABN2', 'zz85 iki', null, 60000, 4, null, null, 0, null);
perform pg_temp.logout();

if not exists (select 1 from public.abonmanlar where id = v_id and olusturan = u_personel) then
  raise exception 'FAIL 85a: Personelin eklediği abonmanda ekleyen yazılmadı';
end if;
if not exists (select 1 from public.abonmanlar where id = v_id2 and olusturan = u_yonetici) then
  raise exception 'FAIL 85a: Yöneticinin eklediği abonmanda ekleyen yazılmadı';
end if;

perform pg_temp.login(u_personel);
select count(*) into v_n from public.abonmanlar
 where (id = v_id and olusturan = u_personel)
    or (id = v_id2 and olusturan = u_yonetici);
perform pg_temp.logout();
if v_n <> 2 then
  raise exception 'FAIL 85b: Personel abonmanı ekleyeni okuyamıyor (% / 2)', v_n;
end if;

raise notice 'PASS 85: abonmanı ekleyen kişi yazılır (Personel ve Yönetici) ve listede okunur';

--  86  Tek kapı: giriş süresi 3 → 2 dakika, elle yazılan bilette de (068)
--  Sahip (2026-11-15), sahada 35 KV 044: bilet personelce yazıldıktan 3 dakika

perform pg_temp.logout();
update public.otopark_ayarlari
   set tek_kapi_giris_yoksay_dk = 2, kamera_gecikme_limiti_dk = 720
 where id = 1;
begin
  update public.otopark_ayarlari set tek_kapi_giris_yoksay_dk = 1 where id = 1;
  raise exception 'FAIL 86a: giriş yok sayma süresi 1 dakikaya indi';
exception when check_violation then
  null;
end;
if (select column_default from information_schema.columns
     where table_schema = 'public' and table_name = 'otopark_ayarlari'
       and column_name = 'tek_kapi_giris_yoksay_dk') is distinct from '2' then
  raise exception 'FAIL 86a: giriş yok sayma süresinin varsayılanı 2 değil';
end if;

if exists (select 1 from public.biletler b,
                  unnest(array['ZZ86ELL01', 'ZZ86KAM02']) as p(plaka)
            where b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka)) then
  raise exception 'FAIL 86: fixture — ZZ86 plakalarından birine eşit ya da bir karakter yakın bilet var';
end if;

v_ts := now() - interval '10 minutes';

insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, giris_kaynak, created_at)
values (gen_random_uuid(), 'ZZ86ELL01', v_ts, v_tarife_yeni, 'ACIK', 'MOBIL', v_ts)
returning id into v_bilet;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ86ELL01', gen_random_uuid(), v_ts + interval '1 minute',
                              null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' or v_json ->> 'sebep' is distinct from 'YENI_GIRIS'
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK') then
  raise exception 'FAIL 86b: elle yazılan bilet 2 dakika dolmadan kapandı (%)', v_json;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ86ELL01', gen_random_uuid(), v_ts + interval '150 seconds',
                              null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'CIKIS' or (v_json ->> 'bilet_id')::uuid is distinct from v_bilet then
  raise exception 'FAIL 86b: elle yazılan bilet 2,5 dakikada çıkışla kapanmadı (%)', v_json;
end if;
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'KAPALI' and cikis_kaynak = 'KAMERA'
                  and tahsil_kurus = 0) then
  raise exception 'FAIL 86b: elle yazılan bilet kamera çıkışıyla ödemesiz kapanmadı';
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ86KAM02', gen_random_uuid(), v_ts) into v_json;
perform pg_temp.logout();
v_id := (v_json ->> 'bilet_id')::uuid;
if v_json ->> 'karar' is distinct from 'GIRIS' or v_id is null then
  raise exception 'FAIL 86c: hazırlık bileti açılmadı (%)', v_json;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ86KAM02', gen_random_uuid(), v_ts + interval '1 minute') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' or v_json ->> 'sebep' is distinct from 'YENI_GIRIS'
   or not exists (select 1 from public.biletler where id = v_id and durum = 'ACIK') then
  raise exception 'FAIL 86c: kamera bileti 2 dakika dolmadan kapandı (%)', v_json;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ86KAM02', gen_random_uuid(), v_ts + interval '150 seconds') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'CIKIS' or (v_json ->> 'bilet_id')::uuid is distinct from v_id
   or not exists (select 1 from public.biletler where id = v_id and durum = 'KAPALI') then
  raise exception 'FAIL 86c: kamera bileti 2,5 dakikada çıkışla kapanmadı (%)', v_json;
end if;

raise notice 'PASS 86: giriş süresi 2 dakika (alt sınır 2), elle yazılan ve kameranın açtığı bilette aynı';

--  Sahada 17.11 (35 CJE 033): köprü aynı aracın bir parçasını emin olmadan
perform pg_temp.logout();
update public.otopark_ayarlari
   set tek_kapi_giris_yoksay_dk = 2, kamera_gecikme_limiti_dk = 720
 where id = 1;
if exists (select 1 from public.biletler b,
                  unnest(array['ZZ87AA101', 'ZZ87BB102', 'ZZ87CC103', 'ZZ87DD104',
                               'ZZ87EE105', 'ZZ87FF106', 'ZZ87GG107']) as p(plaka)
            where b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka)) then
  raise exception 'FAIL 87: fixture — ZZ87 plakalarından birine eşit ya da bir karakter yakın bilet var';
end if;

perform pg_temp.kamera();
select public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '30 seconds',
                               'ZZ87AA101', 0.6, null) into v_id;
select public.kamera_tek_kapi('ZZ87AA101', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' then
  raise exception 'FAIL 87a: emin okuma bilet açmadı (%)', v_json;
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_at is not null and cozuldu_by is null
                  and cozum_notu = 'Kamera yeniden denedi ve okudu: ZZ87AA101 → GIRIS (YENI_ARAC)') then
  raise exception 'FAIL 87a: birebir tahmin kartı kendiliğinden kapanmadı';
end if;

perform pg_temp.kamera();
select public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '30 seconds',
                               'ZZ87BB1O2', 0.6, null) into v_id;
select public.kamera_tek_kapi('ZZ87BB102', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' then
  raise exception 'FAIL 87b: emin okuma bilet açmadı (%)', v_json;
end if;
if exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 87b: bir karakter uzak tahmin kartı kapandı';
end if;

perform pg_temp.kamera();
select public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '10 minutes',
                               'ZZ87CC103', 0.6, null) into v_id;
select public.kamera_tek_kapi('ZZ87CC103', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' then
  raise exception 'FAIL 87c: emin okuma bilet açmadı (%)', v_json;
end if;
if exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 87c: 10 dakika önceki tahmin kartı kapandı';
end if;

perform pg_temp.kamera();
select public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '30 seconds',
                               'ZZ87DD104', 0.6, null) into v_id;
perform pg_temp.logout();
v_ts := now() - interval '5 seconds';
update public.istisnalar
   set cozuldu_by = u_yonetici, cozuldu_at = v_ts, cozum_notu = 'ZZ87 elle'
 where id = v_id;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ87DD104', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_by = u_yonetici and cozuldu_at = v_ts
                  and cozum_notu = 'ZZ87 elle') then
  raise exception 'FAIL 87d: insanın çözdüğü kart değişti';
end if;

v_ts := now() - interval '10 minutes';
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, giris_kaynak, created_at)
values (gen_random_uuid(), 'ZZ87EE105', v_ts, v_tarife_yeni, 'ACIK', 'MOBIL', v_ts)
returning id into v_bilet;
perform pg_temp.kamera();
select public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '20 seconds',
                               'ZZ87EE105', 0.6, null) into v_id;
select public.kamera_tek_kapi('ZZ87EE105', gen_random_uuid(), now(), null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'CIKIS' or (v_json ->> 'bilet_id')::uuid is distinct from v_bilet then
  raise exception 'FAIL 87e: emin "çıktı" bileti kapatmadı (%)', v_json;
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_at is not null and cozuldu_by is null
                  and cozum_notu = 'Kamera yeniden denedi ve okudu: ZZ87EE105 → CIKIS (ACIK_BILET)') then
  raise exception 'FAIL 87e: çıkışta birebir tahmin kartı kendiliğinden kapanmadı';
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ87FF106', gen_random_uuid(), now(), null,
                              '{"yon_bilinmiyor": true}'::jsonb) into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' or v_json ->> 'sebep' is distinct from 'YENI_ARAC' then
  raise exception 'FAIL 87f: yönü bilinmeyen emin plaka bilet açmadı (%)', v_json;
end if;
if not exists (select 1 from public.audit_log
                where action = 'kamera_yon_bilinmiyor' and tablo = 'biletler'
                  and row_id = (v_json ->> 'bilet_id')::uuid
                  and detay ->> 'karar' = 'GIRIS') then
  raise exception 'FAIL 87f: yönü bilinmeyen olay denetim kaydına yazılmadı';
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ87GG107', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if exists (select 1 from public.audit_log
            where action = 'kamera_yon_bilinmiyor'
              and row_id = (v_json ->> 'bilet_id')::uuid) then
  raise exception 'FAIL 87f: işaretsiz olay da yön bilinmiyor diye yazıldı';
end if;

raise notice 'PASS 87: tahmin kartı, aynı plaka emin okunup bilet açılınca / kapanınca kendiliğinden kapanır; yönü bilinmeyen emin plaka denetim kaydında';

--  Plan 2026-11-17 adım 2 (sahibin onayı). Köprü 1.4.3 kalp atışına sayılar

foreach v_txt in array array['public.kamera_durum_ozet()', 'public.kamera_karne(integer)'] loop
  if has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute')
     or not has_function_privilege('authenticated', v_txt, 'execute') then
    raise exception 'FAIL 88a: % yetkileri yanlış', v_txt;
  end if;
end loop;
if has_function_privilege('anon', 'public.kamera_kalp_bilgi(uuid, jsonb)', 'execute')
   or has_function_privilege('authenticated', 'public.kamera_kalp_bilgi(uuid, jsonb)', 'execute')
   or not has_function_privilege('service_role', 'public.kamera_kalp_bilgi(uuid, jsonb)', 'execute') then
  raise exception 'FAIL 88a: kamera_kalp_bilgi yalnızca service_role olmalı';
end if;

perform pg_temp.logout();
update public.otopark_ayarlari set kamera_aktif = true, kamera_kalp_atisi = now(), kamera_kalp_esik_dk = 15 where id = 1;
update public.kamera_cihazlari set son_gorulme = now() where aktif and son_gorulme is not null;
update public.kamera_saglik set zaman = now() - interval '1 day' where kaynak <> 'genel';
perform pg_temp.kamera();
perform public.kamera_kalp_bilgi(null, jsonb_build_object(
  'surum', '1.4.3', 'fps', 8.6, 'kuyruk', 0, 'kuyruk_en_eski_sn', 0, 'takip', 'acik',
  'bilinmeyen', 'x', 'kume', repeat('k', 500)));
perform pg_temp.logout();
select bilgi into v_json from public.kamera_saglik where kaynak = 'genel';
if v_json ->> 'surum' is distinct from '1.4.3' or (v_json ->> 'fps')::numeric <> 8.6
   or v_json ? 'bilinmeyen' or v_json ? 'kume' then
  raise exception 'FAIL 88b: kalp bilgisi süzülmeden saklandı (%)', v_json;
end if;
perform pg_temp.login(u_yonetici);
begin
  perform public.kamera_kalp_bilgi(null, '{}'::jsonb);
  raise exception 'FAIL 88b: oturumlu kullanıcı kalp bilgisi yazabildi';
exception when insufficient_privilege then null;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
select public.kamera_durum_ozet() into v_json;
perform pg_temp.logout();
if v_json ->> 'durum' is distinct from 'TAMAM' then
  raise exception 'FAIL 88c: sağlıklı kamera TAMAM değil (%)', v_json;
end if;
perform pg_temp.kamera();
perform public.kamera_kalp_bilgi(null, '{"kuyruk": 4, "kuyruk_en_eski_sn": 600, "takip": "acik"}');
perform pg_temp.logout();
if not exists (select 1 from public.notifications
                where tur = 'KAMERA' and link = '/yonetim/kameralar?saglik=kuyruk'
                  and profile_id = u_yonetici)
   and not exists (select 1 from public.notifications          -- canlı: son saatte zaten vardı
                    where tur = 'KAMERA' and link = '/yonetim/kameralar?saglik=kuyruk'
                      and created_at < now() and created_at > now() - interval '60 minutes') then
  raise exception 'FAIL 88c: takılı kuyruk Yöneticiye bildirilmedi';
end if;
select count(*) into v_n from public.notifications
 where tur = 'KAMERA' and link = '/yonetim/kameralar?saglik=kuyruk';
perform pg_temp.kamera();
perform public.kamera_kalp_bilgi(null, '{"kuyruk": 5, "kuyruk_en_eski_sn": 900, "takip": "acik"}');
perform pg_temp.logout();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and link = '/yonetim/kameralar?saglik=kuyruk') <> v_n then
  raise exception 'FAIL 88c: takılı kuyruk uyarısı saat dolmadan tekrarlandı';
end if;
perform pg_temp.login(u_yonetici);
select public.kamera_durum_ozet() into v_json;
perform pg_temp.logout();
if v_json ->> 'durum' is distinct from 'KUYRUK_TAKILDI' then
  raise exception 'FAIL 88c: takılı kuyruk görünmedi (%)', v_json;
end if;
perform pg_temp.kamera();
perform public.kamera_kalp_bilgi(null, '{"kuyruk": 0, "kuyruk_en_eski_sn": 0, "takip": "kapandi"}');
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
select public.kamera_durum_ozet() into v_json;
perform pg_temp.logout();
if v_json ->> 'durum' is distinct from 'IZLEME_KAPANDI' then
  raise exception 'FAIL 88c: kapanan izleme görünmedi (%)', v_json;
end if;
perform pg_temp.kamera();
perform public.kamera_kalp_bilgi(null, '{"kuyruk": 4, "kuyruk_en_eski_sn": 600, "takip": "kapandi", "reddedilen": 2}');
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
select public.kamera_durum_ozet() into v_json;
perform pg_temp.logout();
if v_json ->> 'durum' is distinct from 'REDDEDILIYOR' then
  raise exception 'FAIL 88c: reddedilen araç görünmedi (%)', v_json;
end if;
if not exists (select 1 from public.notifications
                where tur = 'KAMERA' and link = '/yonetim/kameralar?saglik=ret'
                  and profile_id = u_yonetici)
   and not exists (select 1 from public.notifications
                    where tur = 'KAMERA' and link = '/yonetim/kameralar?saglik=ret'
                      and created_at < now() and created_at > now() - interval '60 minutes') then
  raise exception 'FAIL 88c: reddedilen araç Yöneticiye bildirilmedi';
end if;
update public.otopark_ayarlari set kamera_kalp_atisi = now() - interval '1 hour' where id = 1;
perform pg_temp.login(u_yonetici);
select public.kamera_durum_ozet() into v_json;
perform pg_temp.logout();
if v_json ->> 'durum' is distinct from 'HABER_YOK' then
  raise exception 'FAIL 88c: susan köprü HABER_YOK değil (%)', v_json;
end if;
update public.otopark_ayarlari set kamera_kalp_atisi = now() where id = 1;

perform pg_temp.login(u_pending);
begin
  perform public.kamera_durum_ozet();
  raise exception 'FAIL 88d: PENDING kullanıcı kamera durumunu okudu';
exception when insufficient_privilege then null;
end;
if exists (select 1 from public.kamera_saglik) then
  raise exception 'FAIL 88d: PENDING kullanıcı kamera_saglik satırı gördü';
end if;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
begin
  perform public.kamera_durum_ozet();
  raise exception 'FAIL 88d: Personel kamera durumunu okudu (şerit yalnızca Yöneticinin)';
exception when insufficient_privilege then null;
end;
begin
  perform public.kamera_karne(7);
  raise exception 'FAIL 88d: Personel karneyi okudu';
exception when insufficient_privilege then null;
end;
if exists (select 1 from public.kamera_saglik) then
  raise exception 'FAIL 88d: Personel kamera_saglik satırı gördü';
end if;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
select public.kamera_karne(7) into v_json;
perform pg_temp.logout();
if jsonb_array_length(v_json) <> 7
   or v_json -> 0 ->> 'gun' is distinct from to_char(now() at time zone 'Europe/Istanbul', 'YYYY-MM-DD') then
  raise exception 'FAIL 88e: karne 7 gün, bugün başta değil (%)', v_json -> 0;
end if;
v_n := (v_json -> 0 ->> 'kamera_giris')::integer;
v_bilet := null;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ88KRN01', gen_random_uuid(), now()) into v_json;
perform public.kamera_okunamadi('ORTAK', gen_random_uuid(), now(), null, null, null);
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
select public.kamera_karne(7) into v_json2;
perform pg_temp.logout();
if (v_json2 -> 0 ->> 'kamera_giris')::integer <> v_n + 1 then
  raise exception 'FAIL 88e: kamera girişi karnede sayılmadı (%)', v_json2 -> 0;
end if;
if (v_json2 -> 0 ->> 'kart_plakasiz')::integer < 1 or (v_json2 -> 0 -> 'kart_tur' ->> 'OKUNAMADI')::integer < 1 then
  raise exception 'FAIL 88e: plakasız kart karnede yok (%)', v_json2 -> 0;
end if;
begin
  perform pg_temp.login(u_yonetici);
  perform public.kamera_karne(0);
  raise exception 'FAIL 88e: 0 günlük karne kabul edildi';
exception when raise_exception then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 88: kalp sayıları süzülüp saklanır; Yönetici şeridi (Personel okuyamaz) TAMAM / HABER_YOK / REDDEDILIYOR / KUYRUK_TAKILDI / IZLEME_KAPANDI; karne yalnızca Yönetici';

--  Plan 2026-11-17 adım 3 (sahibin cevabı: reddedilen araç personel kartı

if has_function_privilege('anon', 'public.kamera_reddedildi(text, uuid, timestamptz, text, text, jsonb)', 'execute')
   or has_function_privilege('authenticated', 'public.kamera_reddedildi(text, uuid, timestamptz, text, text, jsonb)', 'execute')
   or not has_function_privilege('service_role', 'public.kamera_reddedildi(text, uuid, timestamptz, text, text, jsonb)', 'execute') then
  raise exception 'FAIL 89a: kamera_reddedildi yalnızca service_role olmalı';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_reddedildi('GIRIS', v_islem, now(), 'zz89 aa101', 'PASS 89 deneme: sebep A',
                                '{"x": 1}'::jsonb) into v_bilet;
perform pg_temp.logout();
if not exists (select 1 from public.istisnalar i
                where i.id = v_bilet and i.tur::text = 'REDDEDILDI' and i.yon = 'GIRIS'
                  and i.plaka = 'ZZ89AA101' and i.kaynak = 'KAMERA' and i.islem_id = v_islem
                  and i.ham_yanit ->> 'ret_sebebi' = 'PASS 89 deneme: sebep A'
                  and i.ham_yanit ->> 'x' = '1' and i.cozuldu_at is null) then
  raise exception 'FAIL 89b: reddedilen araç kartı yanlış yazıldı';
end if;

perform pg_temp.kamera();
select public.kamera_reddedildi('GIRIS', v_islem, now(), 'ZZ89AA101', 'PASS 89 deneme: sebep A', null) into v_txt;
perform pg_temp.logout();
if v_txt::uuid is distinct from v_bilet
   or (select count(*) from public.istisnalar where islem_id = v_islem) <> 1 then
  raise exception 'FAIL 89c: aynı olay ikinci kart yazdı';
end if;

select count(*) into v_n from public.profiles p
 where p.rol is not null and p.durum = 'ACTIVE'
   and coalesce(p.notif_prefs ->> 'ISTISNA', 'true') <> 'false';
if v_n > 0 and not exists (select 1 from public.notifications
                            where tur = 'ISTISNA' and govde like '%ZZ89AA101%') then
  raise exception 'FAIL 89d: reddedilen araç bildirilmedi';
end if;
perform pg_temp.kamera();
perform public.kamera_reddedildi('CIKIS', gen_random_uuid(), now(), 'ZZ89BB102', 'PASS 89 deneme: sebep A', null);
perform public.kamera_reddedildi('ORTAK', gen_random_uuid(), now(), 'ZZ89CC103', 'PASS 89 deneme: sebep B', null);
perform pg_temp.logout();
if (select count(*) from public.istisnalar where plaka in ('ZZ89BB102', 'ZZ89CC103')
      and tur::text = 'REDDEDILDI') <> 2 then
  raise exception 'FAIL 89d: ikinci ve üçüncü reddedilen araç kart olmadı';
end if;
if exists (select 1 from public.notifications where tur = 'ISTISNA' and govde like '%ZZ89BB102%') then
  raise exception 'FAIL 89d: aynı sebep saat dolmadan yeniden bildirildi';
end if;
if v_n > 0 and not exists (select 1 from public.notifications
                            where tur = 'ISTISNA' and govde like '%ZZ89CC103%') then
  raise exception 'FAIL 89d: başka sebep bildirilmedi';
end if;

perform pg_temp.kamera();
select public.kamera_reddedildi('GIRIS', gen_random_uuid(), now(), '', 'PASS 89 deneme: sebep C', null) into v_txt;
perform pg_temp.logout();
if not exists (select 1 from public.istisnalar where id = v_txt::uuid and plaka is null) then
  raise exception 'FAIL 89e: plakasız ret kart olmadı';
end if;
begin
  perform pg_temp.kamera();
  perform public.kamera_reddedildi('SAG', gen_random_uuid(), now(), 'ZZ89DD104', 'x', null);
  raise exception 'FAIL 89e: tanınmayan şerit kabul edildi';
exception when raise_exception then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform pg_temp.kamera();   -- üstteki blok geri alınınca rol de geri döndü
  perform public.kamera_reddedildi('GIRIS', null, now(), 'ZZ89DD104', 'x', null);
  raise exception 'FAIL 89e: islem_id olmadan kabul edildi';
exception when raise_exception then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
begin
  perform public.kamera_reddedildi('GIRIS', gen_random_uuid(), now(), 'ZZ89EE105', 'x', null);
  raise exception 'FAIL 89f: oturumlu kullanıcı kart yazabildi';
exception when insufficient_privilege then null;
end;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
if not exists (select 1 from public.istisnalar where id = v_bilet) then
  raise exception 'FAIL 89f: personel reddedilen araç kartını görmüyor';
end if;
perform pg_temp.logout();
perform pg_temp.login(u_pending);
if exists (select 1 from public.istisnalar where id = v_bilet) then
  raise exception 'FAIL 89f: PENDING kullanıcı kartı gördü';
end if;
perform pg_temp.logout();

raise notice 'PASS 89: sunucunun reddettiği kamera aracı REDDEDILDI kartı olur; aynı sebep saatte bir bildirilir; yalnızca service_role';

--  90  Tek kapı: kameranın çıkış diye kapattığı araç içeride görülürse kart (072)
perform pg_temp.logout();

if not exists (select 1 from pg_enum e join pg_type t on t.oid = e.enumtypid
                where t.typname = 'istisna_tur' and e.enumlabel = 'CIKMAMIS_OLABILIR') then
  raise exception 'FAIL 90a: istisna_tur CIKMAMIS_OLABILIR yok — 072 çalıştırılmadı';
end if;
if not exists (select 1 from pg_trigger
                where tgname = 'cikmamis_kart_kapat_tg' and tgrelid = 'public.biletler'::regclass) then
  raise exception 'FAIL 90a: cikmamis_kart_kapat_tg tetiği yok';
end if;
foreach v_txt in array array['anon', 'authenticated', 'service_role'] loop
  if has_function_privilege(v_txt, 'public.cikmamis_kart_kapat()', 'execute') then
    raise exception 'FAIL 90a: cikmamis_kart_kapat % rolüne açık', v_txt;
  end if;
end loop;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ90AA101', gen_random_uuid(), now() - interval '30 minutes') into v_json;
perform pg_temp.logout();
v_bilet := (v_json ->> 'bilet_id')::uuid;
if v_json ->> 'karar' is distinct from 'GIRIS' or v_bilet is null then
  raise exception 'FAIL 90b: hazırlık girişi açılmadı (%)', v_json;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ90AA101', gen_random_uuid(), now() - interval '2 minutes',
                              null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'CIKIS'
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'KAPALI'
                                                 and cikis_kaynak::text = 'KAMERA') then
  raise exception 'FAIL 90b: hazırlık — kamera çıkışı kapatmadı (%)', v_json;
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ90AA101', gen_random_uuid(), now() - interval '3 minutes',
                              null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' or v_json ->> 'sebep' is distinct from 'YENI_CIKIS'
   or exists (select 1 from public.istisnalar where plaka = 'ZZ90AA101') then
  raise exception 'FAIL 90c: kapanıştan önceki görülme kart açtı (%)', v_json;
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ90AA101', v_islem, now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'ISTISNA' or v_json ->> 'sebep' is distinct from 'CIKMAMIS_OLABILIR' then
  raise exception 'FAIL 90d: kameranın kapattığı araç içeride görülünce kart açılmadı (%)', v_json;
end if;
select id into v_id from public.istisnalar
 where islem_id = v_islem and tur::text = 'CIKMAMIS_OLABILIR' and yon = 'ORTAK'
   and kaynak::text = 'KAMERA' and plaka = 'ZZ90AA101' and aday_bilet_ids = array[v_bilet]
   and cozuldu_at is null;
if v_id is null then
  raise exception 'FAIL 90d: CIKMAMIS_OLABILIR kartı bileti taşımıyor';
end if;
if not exists (select 1 from public.biletler where id = v_bilet and durum = 'KAPALI') then
  raise exception 'FAIL 90d: kart bileti değiştirdi';
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ90AA101', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' or v_json ->> 'sebep' is distinct from 'CIKMAMIS_KAYITLI'
   or (select count(*) from public.istisnalar where plaka = 'ZZ90AA101') <> 1 then
  raise exception 'FAIL 90e: ikinci CIKMAMIS_OLABILIR kartı açıldı (%)', v_json;
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ90AA102', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' or v_json ->> 'sebep' is distinct from 'YENI_CIKIS_BENZER'
   or exists (select 1 from public.istisnalar where plaka = 'ZZ90AA102') then
  raise exception 'FAIL 90f: benzer okuma kart açtı (%)', v_json;
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ90BB202', gen_random_uuid(), now() - interval '40 minutes') into v_json;
perform pg_temp.logout();
v_bilet2 := (v_json ->> 'bilet_id')::uuid;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ90BB202', gen_random_uuid(), now() - interval '10 minutes',
                              null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'CIKIS' then
  raise exception 'FAIL 90g: hazırlık — kamera çıkışı kapatmadı (%)', v_json;
end if;
update public.istisnalar set cozuldu_at = now()
 where tur::text = 'OKUNAMADI' and yon = 'ORTAK' and cozuldu_at is null
   and kaynak_zaman > now() - interval '30 minutes';
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ90BB202', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ICERIDE_GORULDU'
   or exists (select 1 from public.istisnalar
               where plaka = 'ZZ90BB202' and tur::text = 'CIKMAMIS_OLABILIR') then
  raise exception 'FAIL 90g: pencere dışında CIKMAMIS_OLABILIR kartı açıldı (%)', v_json;
end if;

perform pg_temp.login(u_yonetici);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
select public.bilet_ac('ZZ90CC303', gen_random_uuid()) into v_id2;
perform public.bilet_kapat(v_id2, 'NAKIT', null, null, null, 'MOBIL');
perform pg_temp.logout();
if not exists (select 1 from public.biletler where id = v_id2 and durum = 'KAPALI'
                                              and cikis_kaynak::text = 'MOBIL') then
  raise exception 'FAIL 90h: hazırlık — personel kapanışı yapılamadı';
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ90CC303', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY' or v_json ->> 'sebep' is distinct from 'YENI_CIKIS'
   or exists (select 1 from public.istisnalar where plaka = 'ZZ90CC303') then
  raise exception 'FAIL 90h: personelin kapattığı bilet için kart açıldı (%)', v_json;
end if;

perform pg_temp.login(u_personel);
if not exists (select 1 from public.istisnalar where id = v_id) then
  raise exception 'FAIL 90i: personel CIKMAMIS_OLABILIR kartını görmüyor';
end if;
perform pg_temp.logout();
perform pg_temp.login(u_pending);
if exists (select 1 from public.istisnalar where id = v_id) then
  raise exception 'FAIL 90i: PENDING kullanıcı kartı gördü';
end if;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
perform public.bilet_kamera_geri_ac(v_bilet);
perform pg_temp.logout();
if not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK') then
  raise exception 'FAIL 90j: hazırlık — bilet geri açılmadı';
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_at is not null and cozuldu_by = u_yonetici
                  and cozum_notu like '%Araç çıkmadı%') then
  raise exception 'FAIL 90j: bilet geri açılınca CIKMAMIS_OLABILIR kartı kapanmadı';
end if;

raise notice 'PASS 90: kameranın çıkış diye kapattığı araç 5 dk içinde içeride görülürse bileti taşıyan tek kart; personel kapanışı, önceki görülme, pencere dışı ve benzer okuma eskisi gibi; bilet geri açılınca kart kapanır';

--  91  Tek kapı "Çıkışta açık bilet bulunamadı" → Giriş aç, yazılan saatle (072)
perform pg_temp.logout();

v_txt := 'public.istisna_bilet_ac_saatli(uuid, text, timestamptz, text)';
if to_regprocedure(v_txt) is null then
  raise exception 'FAIL 91a: istisna_bilet_ac_saatli yok — 072 çalıştırılmadı';
end if;
if has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('service_role', v_txt, 'execute')
   or not has_function_privilege('authenticated', v_txt, 'execute') then
  raise exception 'FAIL 91a: istisna_bilet_ac_saatli yetkileri yanlış';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ91KM101', v_islem, now(), null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
select id into v_id from public.istisnalar
 where islem_id = v_islem and tur::text = 'ACIK_BILET_YOK' and yon = 'ORTAK' and cozuldu_at is null;
if v_id is null then
  raise exception 'FAIL 91b: hazırlık — ACIK_BILET_YOK (tek kapı) kartı yazılmadı (%)', v_json;
end if;

foreach v_txt2 in array array['sebep', 'ileri', 'eski', 'bos'] loop
  perform pg_temp.login(u_personel);
  begin
    perform public.istisna_bilet_ac_saatli(
      v_id, 'ZZ91KM101',
      case v_txt2 when 'ileri' then now() + interval '1 hour'
                  when 'eski'  then now() - interval '2 years'
                  when 'bos'   then null
                  else now() - interval '2 hours' end,
      case v_txt2 when 'sebep' then '   ' else 'Araç girmiş, kamera çıkış sandı' end);
    raise exception 'FAIL 91c: % kabul edildi', v_txt2;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    if (v_txt2 = 'sebep' and sqlerrm not like '%Sebep zorunludur%')
       or (v_txt2 = 'ileri' and sqlerrm not like '%ileri bir zaman%')
       or (v_txt2 = 'eski' and sqlerrm not like '%bir yıldan eski%')
       or (v_txt2 = 'bos' and sqlerrm not like '%Giriş saati boş%') then
      raise exception 'FAIL 91c: % için yanlış ret sebebi: %', v_txt2, sqlerrm;
    end if;
  end;
  perform pg_temp.logout();
end loop;
if exists (select 1 from public.biletler where plaka = 'ZZ91KM101')
   or not exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is null) then
  raise exception 'FAIL 91c: reddedilen deneme iz bıraktı';
end if;

perform pg_temp.login(u_pending);
begin
  perform public.istisna_bilet_ac_saatli(v_id, 'ZZ91KM101', now() - interval '2 hours', 'x');
  raise exception 'FAIL 91d: PENDING kullanıcı giriş açtı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

v_ts := date_trunc('minute', now()) - interval '2 hours';
perform pg_temp.login(u_personel);
select public.istisna_bilet_ac_saatli(v_id, 'ZZ91KM101', v_ts, '  Araç girmiş, kamera çıkış sandı ')
  into v_json;
perform pg_temp.logout();
v_bilet := (v_json ->> 'bilet_id')::uuid;
if (v_json ->> 'zaten_vardi')::boolean is distinct from false
   or not exists (select 1 from public.biletler
                   where id = v_bilet and plaka = 'ZZ91KM101' and durum = 'ACIK'
                     and giris_at = v_ts and islem_id = v_islem
                     and giris_kaynak::text = 'MOBIL') then
  raise exception 'FAIL 91e: yazılan saatle giriş açılmadı (%)', v_json;
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_by = u_personel and cozuldu_at is not null) then
  raise exception 'FAIL 91e: kart kapanmadı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_giris_duzeltildi' and row_id = v_bilet
                  and detay ->> 'sebep' = 'Araç girmiş, kamera çıkış sandı')
   or not exists (select 1 from public.audit_log
                   where action = 'istisna_bilet_acildi' and row_id = v_bilet) then
  raise exception 'FAIL 91e: denetim kaydı eksik';
end if;

perform pg_temp.login(u_personel);
select public.istisna_bilet_ac_saatli(v_id, 'ZZ91KM101', v_ts, 'x') into v_json;
perform pg_temp.logout();
if (v_json ->> 'zaten_vardi')::boolean is distinct from true
   or (v_json ->> 'bilet_id')::uuid is distinct from v_bilet
   or (select count(*) from public.biletler where plaka = 'ZZ91KM101') <> 1 then
  raise exception 'FAIL 91f: ikinci dokunuş ikinci bilet açtı (%)', v_json;
end if;

v_id2 := public.istisna_yaz('ACIK_BILET_YOK', 'CIKIS', 'ZZ91BB202', 'KAMERA', gen_random_uuid(),
                            null, null, now());
perform pg_temp.login(u_personel);
begin
  perform public.istisna_bilet_ac_saatli(v_id2, 'ZZ91BB202', now() - interval '1 hour', 'x');
  raise exception 'FAIL 91g: çıkış şeridi kartından giriş açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Bu kayıttan giriş açılamaz%' then
    raise exception 'FAIL 91g: yanlış ret sebebi: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
v_id2 := public.istisna_yaz('ICERIDE_BILETSIZ', 'ORTAK', 'ZZ91CC303', 'KAMERA', gen_random_uuid(),
                            null, null, now());
perform pg_temp.login(u_personel);
begin
  perform public.istisna_bilet_ac_saatli(v_id2, 'ZZ91CC303', now() - interval '1 hour', 'x');
  raise exception 'FAIL 91g: başka türden kartla saatli giriş açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Bu kayıttan giriş açılamaz%' then
    raise exception 'FAIL 91g: yanlış ret sebebi: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
v_id2 := public.istisna_yaz('ACIK_BILET_YOK', 'ORTAK', 'ZZ91DD404', 'MOBIL', gen_random_uuid(),
                            null, null, now());
perform pg_temp.login(u_personel);
begin
  perform public.istisna_bilet_ac_saatli(v_id2, 'ZZ91DD404', now() - interval '1 hour', 'x');
  raise exception 'FAIL 91g: elle yazılmış karttan giriş açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Bu kayıttan giriş açılamaz%' then
    raise exception 'FAIL 91g: yanlış ret sebebi: %', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.biletler where plaka in ('ZZ91BB202', 'ZZ91CC303', 'ZZ91DD404')) then
  raise exception 'FAIL 91g: reddedilen kart bilet açtı';
end if;

raise notice 'PASS 91: tek kapı "açık bilet yok" kamera kartından giriş, personelin yazdığı saat ve zorunlu sebeple; ileri / çok eski / boş saat ve sebepsiz reddedilir; başka kartlardan açılmaz';

--  92  Kamera girişi kapalıyken sahte uyarı yok; cron geçmişi temizlenir;
perform pg_temp.logout();
select kamera_aktif into v_bool from public.otopark_ayarlari where id = 1;

update public.otopark_ayarlari
   set kamera_aktif = false, kamera_kalp_atisi = now() - interval '1 hour', kamera_kalp_esik_dk = 15
 where id = 1;
perform pg_temp.login(u_yonetici);
select public.kamera_durum_ozet() into v_json;
perform pg_temp.logout();
if v_json ->> 'durum' is distinct from 'KAPALI' then
  raise exception 'FAIL 92a: kapalı kamera KAPALI değil (%)', v_json;
end if;
update public.otopark_ayarlari set kamera_aktif = true where id = 1;
perform pg_temp.login(u_yonetici);
select public.kamera_durum_ozet() into v_json;
perform pg_temp.logout();
if v_json ->> 'durum' is distinct from 'HABER_YOK' then
  raise exception 'FAIL 92a: açılan kamera eski kurala dönmedi (%)', v_json;
end if;

delete from public.notifications where tur = 'KAMERA';
update public.kamera_cihazlari
   set son_gorulme = now() - interval '1 day', durum_at = now() - interval '1 day'
 where aktif and son_gorulme is not null;
update public.otopark_ayarlari set kamera_aktif = false where id = 1;
perform public.run_kamera_kontrol();
if exists (select 1 from public.notifications where tur = 'KAMERA') then
  raise exception 'FAIL 92b: kapalı kamera için "haber yok" uyarısı yazıldı';
end if;
update public.otopark_ayarlari set kamera_aktif = true where id = 1;
perform public.run_kamera_kontrol();
if not exists (select 1 from public.notifications
                where tur = 'KAMERA' and link = '/yonetim/kameralar' and profile_id = u_yonetici) then
  raise exception 'FAIL 92b: açık ve susan köprü için uyarı yazılmadı';
end if;

delete from public.notifications where tur = 'KAMERA';
update public.otopark_ayarlari set kamera_aktif = false, kamera_kalp_atisi = now() where id = 1;
perform pg_temp.kamera();
perform public.kamera_kalp_bilgi(null,
  '{"kuyruk": 4, "kuyruk_en_eski_sn": 600, "reddedilen": 2, "takip": "kapandi"}');
perform pg_temp.logout();
if exists (select 1 from public.notifications where tur = 'KAMERA') then
  raise exception 'FAIL 92c: kapalı kameranın kalbi uyarı üretti';
end if;
if (select (bilgi ->> 'kuyruk_en_eski_sn')::numeric from public.kamera_saglik where kaynak = 'genel')
     is distinct from 600 then
  raise exception 'FAIL 92c: kapalı kameranın kalp bilgisi saklanmadı';
end if;
update public.otopark_ayarlari set kamera_aktif = true where id = 1;
perform pg_temp.kamera();
perform public.kamera_kalp_bilgi(null,
  '{"kuyruk": 4, "kuyruk_en_eski_sn": 600, "reddedilen": 2, "takip": "kapandi"}');
perform pg_temp.logout();
if not exists (select 1 from public.notifications
                where tur = 'KAMERA' and link = '/yonetim/kameralar?saglik=kuyruk' and profile_id = u_yonetici) then
  raise exception 'FAIL 92c: açık kameranın takılı kuyruğu bildirilmedi';
end if;
update public.otopark_ayarlari set kamera_aktif = v_bool where id = 1;

select command into v_txt from cron.job where jobname = 'otopark-cron-temizlik';
if v_txt is null then
  raise exception 'FAIL 92d: otopark-cron-temizlik işi yok — 073 çalıştırılmadı';
end if;
if position('delete from cron.job_run_details' in lower(v_txt)) = 0
   or position('7 days' in v_txt) = 0 then
  raise exception 'FAIL 92d: temizlik işinin komutu beklenen değil (%)', v_txt;
end if;

if not exists (select 1 from pg_indexes where schemaname = 'public'
                and indexname = 'biletler_kamera_created_ix') then
  raise exception 'FAIL 92e: biletler_kamera_created_ix yok';
end if;
if not exists (select 1 from pg_indexes where schemaname = 'public'
                and indexname = 'notifications_tur_link_ix') then
  raise exception 'FAIL 92e: notifications_tur_link_ix yok';
end if;
if exists (select 1 from pg_indexes where schemaname = 'public'
            and indexname = 'biletler_kapali_cikis_ix') then
  raise exception 'FAIL 92e: kopya dizin biletler_kapali_cikis_ix duruyor';
end if;
if not exists (select 1 from pg_indexes where schemaname = 'public'
                and indexname = 'biletler_kapali_ix') then
  raise exception 'FAIL 92e: biletler_kapali_ix (asıl dizin) yok';
end if;

if has_function_privilege('anon', 'public.kamera_durum_ozet()', 'execute')
   or has_function_privilege('service_role', 'public.kamera_durum_ozet()', 'execute')
   or not has_function_privilege('authenticated', 'public.kamera_durum_ozet()', 'execute') then
  raise exception 'FAIL 92f: kamera_durum_ozet yetkileri değişti';
end if;
if has_function_privilege('anon', 'public.kamera_kalp_bilgi(uuid, jsonb)', 'execute')
   or has_function_privilege('authenticated', 'public.kamera_kalp_bilgi(uuid, jsonb)', 'execute')
   or not has_function_privilege('service_role', 'public.kamera_kalp_bilgi(uuid, jsonb)', 'execute') then
  raise exception 'FAIL 92f: kamera_kalp_bilgi yetkileri değişti';
end if;
if has_function_privilege('anon', 'public.run_kamera_kontrol()', 'execute')
   or has_function_privilege('authenticated', 'public.run_kamera_kontrol()', 'execute') then
  raise exception 'FAIL 92f: run_kamera_kontrol dışarı açıldı';
end if;

raise notice 'PASS 92: kamera girişi kapalıyken şerit KAPALI, "haber yok" / kuyruk / ret uyarısı yok, kalp bilgisi saklanır; açılınca eski kural; cron geçmişi günlük temizlenir; iki dizin var, kopya dizin yok';

--  93  Aracın yakın planı (074)
perform pg_temp.logout();

if to_regprocedure('public.kamera_foto_bagla(uuid, uuid, timestamptz, text, text)') is null then
  raise exception 'FAIL 93a: 5 argümanlı kamera_foto_bagla yok — 101 koşulmamış';
end if;

if (select count(*) from information_schema.columns
     where table_schema = 'public'
       and ((table_name = 'biletler' and column_name in ('giris_yakin', 'cikis_yakin'))
         or (table_name = 'istisnalar' and column_name = 'yakin_path'))
       and data_type = 'text' and is_nullable = 'YES') <> 3 then
  raise exception 'FAIL 93a: yakın plan sütunları yok — 101 koşulmamış';
end if;
if to_regprocedure('public.kamera_foto_bagla(uuid, uuid, timestamptz, text)') is not null then
  raise exception 'FAIL 93a: eski 4 argümanlı kamera_foto_bagla duruyor (iki tanım)';
end if;
v_txt := 'public.kamera_foto_bagla(uuid, uuid, timestamptz, text, text)';
if to_regprocedure(v_txt) is null then
  raise exception 'FAIL 93a: 5 argümanlı kamera_foto_bagla yok';
end if;
if not has_function_privilege('service_role', v_txt, 'execute')
   or has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('authenticated', v_txt, 'execute') then
  raise exception 'FAIL 93a: kamera_foto_bagla yetkileri yanlış';
end if;

v_liste := array['ZZ93GA101', 'ZZ93TM202', 'ZZ93CX303', 'ZZ93KP404', 'ZZ93IS505', 'ZZ93SA606'];
if exists (select 1 from public.biletler b, unnest(v_liste) as p(plaka)
            where b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka)) then
  raise exception 'FAIL 93: fixture — ZZ93 plakalarından birine eşit ya da bir karakter yakın bilet var';
end if;

v_islem := gen_random_uuid();
v_txt2 := 'kamera/' || v_islem::text || '.jpg';
perform pg_temp.kamera();
select public.bilet_ac('ZZ93GA101', v_islem, 'KAMERA', now()) into v_bilet;
foreach v_txt in array array[
  'kamera/' || gen_random_uuid()::text || '-yakin.jpg',
  'kamera/' || upper(v_islem::text) || '-yakin.jpg',
  'kamera/' || v_islem::text || '-yakin.png',
  '../kamera/' || v_islem::text || '-yakin.jpg',
  'kamera/' || v_islem::text || '.jpg'
] loop
  begin
    perform public.kamera_foto_bagla(v_islem, v_bilet, now(), v_txt2, v_txt);
    raise exception 'FAIL 93b: olaya ait olmayan yakın plan yolu kabul edildi: %', v_txt;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
  end;
end loop;
perform pg_temp.logout();
if (select giris_foto from public.biletler where id = v_bilet) is not null then
  raise exception 'FAIL 93b: reddedilen çağrı sahne fotoğrafını yazdı';
end if;

v_txt3 := 'kamera/' || v_islem::text || '-yakin.jpg';
perform pg_temp.kamera();
select public.kamera_foto_bagla(v_islem, v_bilet, now(), v_txt2, v_txt3) into v_n;
select public.kamera_foto_bagla(v_islem, v_bilet, now(), v_txt2, v_txt3) into v_n2;
perform pg_temp.logout();
if v_n <> 2 or v_n2 <> 0
   or not exists (select 1 from public.biletler
                   where id = v_bilet and giris_foto = v_txt2 and giris_yakin = v_txt3
                     and cikis_foto is null and cikis_yakin is null) then
  raise exception 'FAIL 93c: girişte yakın plan bağlanmadı ya da ikinci çağrı değiştirdi (% / %)', v_n, v_n2;
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.bilet_ac('ZZ93TM202', v_islem, 'KAMERA', now()) into v_id;
select public.kamera_foto_bagla(p_islem_id => v_islem, p_bilet_id => v_id, p_zaman => now(),
                                p_foto => 'kamera/' || v_islem::text || '.jpg') into v_n;
select public.kamera_foto_bagla(v_islem, v_id, now(), 'kamera/' || v_islem::text || '.jpg',
                                'kamera/' || v_islem::text || '-yakin.jpg') into v_n2;
perform pg_temp.logout();
if v_n <> 1 or v_n2 <> 1
   or not exists (select 1 from public.biletler
                   where id = v_id and giris_foto = 'kamera/' || v_islem::text || '.jpg'
                     and giris_yakin = 'kamera/' || v_islem::text || '-yakin.jpg') then
  raise exception 'FAIL 93c2: eski çağrı ya da sonradan gelen yakın plan yanlış (% / %)', v_n, v_n2;
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.bilet_ac('ZZ93CX303', v_islem, 'KAMERA', now() - interval '1 hour') into v_bilet2;
perform pg_temp.logout();
update public.biletler set created_at = now() - interval '40 days' where id = v_bilet2;
v_islem := gen_random_uuid();
v_ts := now() - interval '10 seconds';
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ93CX303', v_islem, v_ts);
select public.kamera_foto_bagla(v_islem, v_bilet2, v_ts, 'kamera/' || v_islem::text || '.jpg',
                                'kamera/' || v_islem::text || '-yakin.jpg') into v_n;
select public.kamera_foto_bagla(v_islem, v_bilet2, v_ts, 'kamera/' || v_islem::text || '.jpg',
                                'kamera/' || v_islem::text || '-yakin.jpg') into v_n2;
perform pg_temp.logout();
if v_n <> 2 or v_n2 <> 0
   or not exists (select 1 from public.biletler
                   where id = v_bilet2 and durum = 'KAPALI' and cikis_kaynak = 'KAMERA'
                     and cikis_foto = 'kamera/' || v_islem::text || '.jpg'
                     and cikis_yakin = 'kamera/' || v_islem::text || '-yakin.jpg'
                     and giris_yakin is null) then
  raise exception 'FAIL 93d: kameranın kapattığı biletin yakın planı bağlanmadı (% / %)', v_n, v_n2;
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.bilet_ac('ZZ93KP404', v_islem, 'KAMERA', now() - interval '1 hour') into v_id2;
v_islem := gen_random_uuid();
v_ts2 := now() - interval '20 seconds';
perform public.kamera_cikis_bildir('ZZ93KP404', v_islem, v_ts2);
select public.kamera_foto_bagla(v_islem, v_id2, v_ts2, 'kamera/' || v_islem::text || '.jpg') into v_n;
perform pg_temp.logout();
begin
  update public.biletler set cikis_yakin = 'kamera/' || v_islem::text || '-yakin.jpg' where id = v_id2;
  raise exception 'FAIL 93d2: kapanmış bilete bayraksız yakın plan yazılabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Kapanmış bilet değiştirilemez%' then
    raise exception 'FAIL 93d2: beklenmeyen hata: %', sqlerrm;
  end if;
end;
perform pg_temp.kamera();
select public.kamera_foto_bagla(v_islem, v_id2, v_ts2, 'kamera/' || v_islem::text || '.jpg',
                                'kamera/' || v_islem::text || '-yakin.jpg') into v_n2;
perform pg_temp.logout();
if v_n <> 1 or v_n2 <> 1
   or not exists (select 1 from public.biletler
                   where id = v_id2 and durum = 'KAPALI'
                     and cikis_foto = 'kamera/' || v_islem::text || '.jpg'
                     and cikis_yakin = 'kamera/' || v_islem::text || '-yakin.jpg') then
  raise exception 'FAIL 93d2: cikis_foto doluyken yakın plan bağlanmadı (% / %)', v_n, v_n2;
end if;

begin
  update public.biletler set cikis_yakin = 'kamera/baska-yakin.jpg' where id = v_bilet2;
  raise exception 'FAIL 93e: kapanmış biletin yakın planı değiştirilebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Kapanmış bilet değiştirilemez%' then
    raise exception 'FAIL 93e: beklenmeyen hata: %', sqlerrm;
  end if;
end;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now() - interval '10 minutes',
                               'ZZ93IS5O5', 0.42, null) into v_id;
select public.kamera_foto_bagla(v_islem, null, null, 'kamera/' || v_islem::text || '.jpg',
                                'kamera/' || v_islem::text || '-yakin.jpg') into v_n;
perform pg_temp.logout();
if v_n <> 2 or not exists (select 1 from public.istisnalar
                            where id = v_id and foto_path = 'kamera/' || v_islem::text || '.jpg'
                              and yakin_path = 'kamera/' || v_islem::text || '-yakin.jpg') then
  raise exception 'FAIL 93f: kamera kaydı yakın planı almadı (%)', v_n;
end if;
perform pg_temp.login(u_personel);
select public.istisna_bilet_ac(v_id, 'ZZ93IS505') into v_json;
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = (v_json ->> 'bilet_id')::uuid
                  and giris_foto = 'kamera/' || v_islem::text || '.jpg'
                  and giris_yakin = 'kamera/' || v_islem::text || '-yakin.jpg') then
  raise exception 'FAIL 93f: karttan açılan bilet yakın planı taşımıyor (%)', v_json;
end if;
update public.istisnalar set created_at = now() - interval '40 days' where id = v_id;

v_islem := gen_random_uuid();
v_id2 := public.istisna_yaz('ACIK_BILET_YOK', 'ORTAK', 'ZZ93SA606', 'KAMERA', v_islem,
                            null, null, now());
perform pg_temp.kamera();
perform public.kamera_foto_bagla(v_islem, null, null, 'kamera/' || v_islem::text || '.jpg',
                                 'kamera/' || v_islem::text || '-yakin.jpg');
perform pg_temp.logout();
perform pg_temp.login(u_personel);
select public.istisna_bilet_ac_saatli(v_id2, 'ZZ93SA606', date_trunc('minute', now()) - interval '2 hours',
                                      'PASS 93g deneme') into v_json;
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = (v_json ->> 'bilet_id')::uuid
                  and giris_foto = 'kamera/' || v_islem::text || '.jpg'
                  and giris_yakin = 'kamera/' || v_islem::text || '-yakin.jpg') then
  raise exception 'FAIL 93g: saatli girişle açılan bilet yakın planı taşımıyor (%)', v_json;
end if;

v_txt := pg_get_functiondef('public.run_gunluk_bakim()'::regprocedure);
if v_txt !~* 'set\s+giris_yakin\s*=\s*null' or v_txt !~* 'set\s+cikis_yakin\s*=\s*null'
   or v_txt !~* 'set\s+yakin_path\s*=\s*null' then
  raise exception 'FAIL 93h: run_gunluk_bakim yakın plan yollarını boşaltmıyor';
end if;
perform public.run_gunluk_bakim();
if not exists (select 1 from public.biletler
                where id = v_bilet2 and durum = 'KAPALI'
                  and cikis_foto is null and cikis_yakin is null) then
  raise exception 'FAIL 93h: süresi dolan kapanmış biletin fotoğrafları boşalmadı';
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and foto_path is null and yakin_path is null) then
  raise exception 'FAIL 93h: süresi dolan kaydın fotoğrafları boşalmadı';
end if;
if (select giris_yakin from public.biletler where id = v_bilet) is null then
  raise exception 'FAIL 93h: süresi dolmamış yakın plan boşaltıldı';
end if;

raise notice 'PASS 93: aracın yakın planı sahne fotoğrafının yanına aynı kurallarla bağlanır (girişte, kameranın kapattığı bilette, kayıtta); yol yalnızca bu olayınki; eski 4 argümanlı çağrı çalışır; karttan açılan bilet taşır; gece işi boşaltır';

--  94  Çözülmemiş kayıtlar: Bekleyen / Çözülmüş / Kapatılan (075)
perform pg_temp.logout();

if not exists (select 1 from information_schema.columns
                where table_schema = 'public' and table_name = 'istisnalar'
                  and column_name = 'kapatildi' and data_type = 'boolean'
                  and is_nullable = 'YES') then
  raise exception 'FAIL 94a: istisnalar.kapatildi (boolean, boş geçilebilir) yok — 075 koşulmamış';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now() - interval '5 minutes',
                               null, null, null) into v_id;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.istisna_coz(v_id, 'Test 94b');   -- 103: sebep zorunlu
perform pg_temp.logout();
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_at is not null and cozuldu_by = u_personel
                  and kapatildi is true) then
  raise exception 'FAIL 94b: Kapat kaydı kapatıldı olarak işaretlemedi';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now() - interval '5 minutes',
                               'ZZ94GR101', 0.40, null) into v_id2;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
select public.istisna_bilet_ac(v_id2, 'ZZ94GR101') into v_json;
perform pg_temp.logout();
if (v_json ->> 'bilet_id') is null
   or not exists (select 1 from public.istisnalar
                   where id = v_id2 and cozuldu_at is not null and cozuldu_by = u_personel
                     and kapatildi is not true) then
  raise exception 'FAIL 94c: Giriş aç ile çözülen kayıt yanlış işaretlendi (%)', v_json;
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
perform public.kamera_okunamadi('GIRIS', v_islem, now() - interval '5 minutes', null, null, null);
perform pg_temp.logout();

perform pg_temp.login(u_personel);
select count(*) into v_n from public.istisnalar where islem_id = v_islem;
perform pg_temp.logout();
if v_n <> 1 then
  raise exception 'FAIL 94d: personel bekleyen kaydı görmüyor';
end if;

perform pg_temp.login(u_yonetici);
select count(*) into v_n from public.istisnalar where islem_id = v_islem or id in (v_id, v_id2);
perform pg_temp.logout();
if v_n <> 3 then
  raise exception 'FAIL 94d: Yönetici % kayıt görüyor (3 beklenirdi)', v_n;
end if;

perform pg_temp.login(u_pending);
select count(*) into v_n from public.istisnalar where islem_id = v_islem or id in (v_id, v_id2);
perform pg_temp.logout();
if v_n <> 0 then
  raise exception 'FAIL 94d: onaysız kullanıcı % kayıt görüyor', v_n;
end if;

if exists (select 1 from public.istisnalar
            where kapatildi is true and (cozuldu_at is null or cozuldu_by is null)) then
  raise exception 'FAIL 94e: bekleyen ya da kameranın çözdüğü kayıt kapatılmış görünüyor';
end if;

if not has_function_privilege('authenticated', 'public.istisna_coz(uuid, text)', 'execute')
   or has_function_privilege('anon', 'public.istisna_coz(uuid, text)', 'execute') then
  raise exception 'FAIL 94f: istisna_coz yetkileri değişmiş';
end if;

raise notice 'PASS 94: Kapat kaydı kapatıldı olarak işaretler, Giriş aç çözülmüş bırakır; personel bekleyeni görür, Yönetici hepsini, onaysız hiçbirini; bekleyen ya da kameranın çözdüğü kayıt kapatılmış sayılmaz';

--  95  İçeride listesi bütün açık biletleri getirir (076)
perform pg_temp.logout();
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum)
select gen_random_uuid(), 'ZZ95A' || lpad(n::text, 3, '0'),
       now() - interval '1 hour' - make_interval(mins => 52 - n), t.id, 'ACIK'
  from generate_series(1, 51) n,
       (select id from public.tarifeler where gecerli_bitis is null order by id limit 1) t;

perform pg_temp.login(u_personel);
select count(*) into v_n from public.acik_bilet_ara(null);
select count(*) into v_n2 from public.acik_bilet_ara('');
perform pg_temp.logout();
select count(*) into v_bigint from public.biletler where durum = 'ACIK';
if v_n <> v_bigint or v_n2 <> v_bigint then
  raise exception 'FAIL 95a: İçeride listesi % / % açık bileti getiriyor, olması gereken % (076 koşuldu mu?)',
    v_n, v_n2, v_bigint;
end if;

perform pg_temp.login(u_personel);
if not exists (select 1 from public.acik_bilet_ara(null) a where a.plaka = 'ZZ95A001') then
  perform pg_temp.logout();
  raise exception 'FAIL 95b: en eski açık bilet İçeride listesine gelmiyor';
end if;

select count(*) into v_n from public.acik_bilet_ara('ZZ95A');
perform pg_temp.logout();
if v_n <> 50 then
  raise exception 'FAIL 95c: yazılı arama 50 yerine % satır getirdi', v_n;
end if;

if not has_function_privilege('authenticated', 'public.acik_bilet_ara(text)', 'execute')
   or has_function_privilege('anon', 'public.acik_bilet_ara(text)', 'execute')
   or has_function_privilege('service_role', 'public.acik_bilet_ara(text)', 'execute') then
  raise exception 'FAIL 95d: acik_bilet_ara yetkileri değişmiş';
end if;

raise notice 'PASS 95: İçeride listesi bütün açık biletleri getirir (en eskisi dahil); yazılı arama 50 ile sınırlı; yetkiler aynı';

--  96  Tek kapı: ÇIKTI kartının emin tahmini bileti kapatır — benzeri yoksa (077 D)
perform pg_temp.logout();

v_txt := 'public.kamera_tahmin_cikis(text, numeric, uuid, timestamptz, jsonb)';
if to_regprocedure(v_txt) is null then
  raise exception 'FAIL 96a: kamera_tahmin_cikis yok — 077 çalıştırılmadı';
end if;
if not has_function_privilege('service_role', v_txt, 'execute')
   or has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('authenticated', v_txt, 'execute') then
  raise exception 'FAIL 96a: kamera_tahmin_cikis yetkileri yanlış';
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ96KK101', gen_random_uuid(), 'KAMERA', now() - interval '30 minutes');
v_islem := gen_random_uuid();
v_id := public.kamera_tahmin_cikis('ZZ96KK101', 0.93, v_islem, now(),
                                   jsonb_build_object('hareket', 'CIKTI'));
perform pg_temp.logout();
if v_id is not null
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK') then
  raise exception 'FAIL 96b: çıkış tahmini bileti kapattı (090 kapattı) (%)', v_id;
end if;
if exists (select 1 from public.audit_log
            where action = 'kamera_tahmin_cikis' and row_id = v_bilet) then
  raise exception 'FAIL 96b: kapalı kural denetim kaydı yazdı';
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ96KL201', gen_random_uuid(), 'KAMERA', now() - interval '30 minutes');
v_bilet2 := public.bilet_ac('ZZ96KL208', gen_random_uuid(), 'KAMERA', now() - interval '30 minutes');
v_id := public.kamera_tahmin_cikis('ZZ96KL201', 0.97, gen_random_uuid(), now(),
                                   jsonb_build_object('hareket', 'CIKTI'));
perform pg_temp.logout();
if v_id is not null or exists (select 1 from public.biletler
                                where id in (v_bilet, v_bilet2) and durum <> 'ACIK') then
  raise exception 'FAIL 96c: benzeri varken tahminle bilet kapandı';
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ96KM301', gen_random_uuid(), 'KAMERA', now() - interval '30 minutes');
if public.kamera_tahmin_cikis('ZZ96KM301', 0.89, gen_random_uuid(), now(),
                              jsonb_build_object('hareket', 'CIKTI')) is not null
   or public.kamera_tahmin_cikis('ZZ96KM301', 0.95, gen_random_uuid(), now(),
                                 jsonb_build_object('hareket', 'GIRDI')) is not null
   or public.kamera_tahmin_cikis('ZZ96KM301', 0.95, gen_random_uuid(), now(), null) is not null then
  perform pg_temp.logout();
  raise exception 'FAIL 96d: düşük güven ya da ÇIKTI olmayan kart bileti kapattı';
end if;
perform pg_temp.logout();
if not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK') then
  raise exception 'FAIL 96d: bilet kapandı';
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ96KN401', gen_random_uuid(), 'KAMERA', now() - interval '1 minute');
if public.kamera_tahmin_cikis('ZZ96KN401', 0.99, gen_random_uuid(), now(),
                              jsonb_build_object('hareket', 'CIKTI')) is not null
   or public.kamera_tahmin_cikis('ZZ96KP999', 0.99, gen_random_uuid(), now(),
                                 jsonb_build_object('hareket', 'CIKTI')) is not null then
  perform pg_temp.logout();
  raise exception 'FAIL 96e: pencere içinde ya da tam bileti olmayan tahmin bir şey kapattı';
end if;
perform pg_temp.logout();

raise notice 'PASS 96: ÇIKTI kartının tahmini hiçbir bileti kapatmaz (090); yalnızca kamera çağırır';

--  97  Tek kapı: içeride okunan plaka az önceki giriş kartına bağlanır (077 E2)
perform pg_temp.logout();
update public.istisnalar set cozuldu_at = now()
 where tur::text = 'OKUNAMADI' and yon = 'ORTAK' and cozuldu_at is null
   and kaynak_zaman > now() - interval '30 minutes';

v_islem := gen_random_uuid();
perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '3 minutes', null, null,
                                jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ97MM101', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS'
   or v_json ->> 'sebep' is distinct from 'GIRIS_KARTI' then
  raise exception 'FAIL 97a: içeride okuma giriş kartına bağlanmadı (%)', v_json;
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_at is not null and cozuldu_by is null)
   or exists (select 1 from public.istisnalar
               where plaka = 'ZZ97MM101' and tur::text = 'ICERIDE_BILETSIZ')
   or not exists (select 1 from public.biletler
                   where id = (v_json ->> 'bilet_id')::uuid and plaka = 'ZZ97MM101'
                     and durum = 'ACIK' and giris_at = now() - interval '3 minutes'
                     and islem_id = v_islem) then
  raise exception 'FAIL 97a: kart çözülmedi, bilet kartın saatinden açılmadı ya da ikinci kart açıldı';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '2 minutes', null, null,
                                jsonb_build_object('hareket', 'CIKTI'));
v_id2 := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '1 minute',
                                 'ZZ97MX999', 0.7, jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ97ML202', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ICERIDE_GORULDU'
   or exists (select 1 from public.istisnalar where id in (v_id, v_id2) and plaka is not null) then
  raise exception 'FAIL 97b: çıkış kartı ya da başka tahminli kart plakayı aldı (%)', v_json;
end if;

perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '20 minutes',
                                null, null, jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ97MN303', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ICERIDE_GORULDU'
   or exists (select 1 from public.istisnalar where id = v_id and plaka is not null) then
  raise exception 'FAIL 97c: eski kart plakayı aldı (%)', v_json;
end if;

raise notice 'PASS 97: içeride emin okunan plaka son 15 dk içindeki plakasız giriş kartından bilet açar (090); çıkış kartı, başka tahmin ve eski tahminsiz kart bağlanmaz';

--  98  Tek kapı: aynı iz girip 2 dk içinde çıktı — bilet kapanır (077 K)
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ98PP101', gen_random_uuid(), now() - interval '1 minute',
                              null, null, 'GIRDI') into v_json;
v_bilet := (v_json ->> 'bilet_id')::uuid;
select public.kamera_tek_kapi('ZZ98PP101', gen_random_uuid(), now(), null,
                              jsonb_build_object('ayni_iz_dondu', true), 'CIKTI') into v_json2;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS'
   or v_json2 ->> 'karar' is distinct from 'CIKIS'
   or v_json2 ->> 'sebep' is distinct from 'AYNI_IZ_DONDU'
   or not exists (select 1 from public.biletler b
                   where b.id = v_bilet and b.durum = 'KAPALI' and b.cikis_kaynak::text = 'KAMERA'
                     and b.ucret_kurus = public.ucret_hesapla(b.giris_at, b.cikis_at, b.tarife_id)) then
  raise exception 'FAIL 98a: aynı izin dönüşü bileti kapatmadı (% / %)', v_json, v_json2;
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ98PL202', gen_random_uuid(), now() - interval '1 minute',
                              null, null, 'GIRDI') into v_json;
v_bilet := (v_json ->> 'bilet_id')::uuid;
select public.kamera_tek_kapi('ZZ98PL202', gen_random_uuid(), now(), null, null, 'CIKTI') into v_json;
select public.kamera_tek_kapi('ZZ98PL202', gen_random_uuid(), now(), null,
                              jsonb_build_object('ayni_iz_dondu', true), 'GIRDI') into v_json2;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'YENI_GIRIS' or v_json2 ->> 'sebep' is distinct from 'YENI_GIRIS'
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK') then
  raise exception 'FAIL 98b: işaretsiz ya da GİRDİ ipuçlu olay bileti kapattı (% / %)', v_json, v_json2;
end if;

raise notice 'PASS 98: aynı izin 2 dk içindeki dönüşü bileti kapatır; işaretsiz ya da ÇIKTI olmayan olay eskisi gibi yok sayılır';

--  99  İçeride görüldü saati (077 H)
perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ99TT101', gen_random_uuid(), 'KAMERA', now() - interval '40 minutes');
select public.kamera_tek_kapi('ZZ99TT101', gen_random_uuid(), now() - interval '5 minutes',
                              null, null, 'ICERIDE') into v_json;
select public.kamera_tek_kapi('ZZ99TT101', gen_random_uuid(), now() - interval '10 minutes',
                              null, null, 'ICERIDE') into v_json2;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ICERIDE_ACIK' or v_json2 ->> 'sebep' is distinct from 'ICERIDE_ACIK'
   or not exists (select 1 from public.biletler
                   where id = v_bilet and durum = 'ACIK'
                     and iceride_goruldu_at = now() - interval '5 minutes') then
  raise exception 'FAIL 99a: içeride görüldü saati yazılmadı ya da geri gitti (% / %)', v_json, v_json2;
end if;

perform pg_temp.login(u_personel);
select a.iceride_goruldu_at into v_ts from public.acik_bilet_ara('ZZ99TT101') a where a.id = v_bilet;
perform pg_temp.logout();
if v_ts is distinct from now() - interval '5 minutes' then
  raise exception 'FAIL 99b: İçeride listesi içeride görüldü saatini getirmiyor (%)', v_ts;
end if;
if not has_function_privilege('authenticated', 'public.acik_bilet_ara(text)', 'execute')
   or has_function_privilege('anon', 'public.acik_bilet_ara(text)', 'execute')
   or has_function_privilege('service_role', 'public.acik_bilet_ara(text)', 'execute') then
  raise exception 'FAIL 99b: acik_bilet_ara yetkileri değişmiş';
end if;

raise notice 'PASS 99: açık biletli araç içeride görülünce bilet o saati taşır (geri gitmez), İçeride listesi gösterir';

--  100  Oto yıkama ücreti tarifede (078)
select * into v_tr from public.tarifeler where gecerli_bitis is null;
perform pg_temp.login(u_personel);
begin
  perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
    v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler, 15000);
  raise exception 'FAIL 100a: Personel oto yıkama ücretini değiştirebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yönetici%' then
    raise exception 'FAIL 100a: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler, 15000);
perform pg_temp.logout();
select yikama_kurus into v_n from public.tarifeler where gecerli_bitis is null;
if v_n is distinct from 15000 then
  raise exception 'FAIL 100b: Yönetici yıkama ücretini kaydedemedi (%)', v_n;
end if;

raise notice 'PASS 100: oto yıkama ücretini yalnızca Yönetici tarifeye girer';

--  101  Bilete yıkama ekle / kaldır (078 bilet_yikama, bilet_ucret_onizle)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ100YK1', gen_random_uuid());
v_n := public.bilet_yikama(v_bilet, true);
perform pg_temp.logout();
if v_n is distinct from 15000
   or not exists (select 1 from public.biletler
                   where id = v_bilet and yikama_kurus = 15000 and yikama_at is not null) then
  raise exception 'FAIL 101a: yıkama bilete eklenmedi (%)', v_n;
end if;

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler, 20000);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
v_n := public.bilet_yikama(v_bilet, true);
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
select public.ucret_hesapla(giris_at, now(), tarife_id) into v_ucret2
  from public.biletler where id = v_bilet;
if v_n is distinct from 15000
   or (select yikama_kurus from public.biletler where id = v_bilet) is distinct from 15000 then
  raise exception 'FAIL 101b: tarife değişince biletteki yıkama fiyatı değişti (%)', v_n;
end if;
if v_ucret is distinct from v_ucret2 + 15000 then
  raise exception 'FAIL 101c: önizleme otopark + yıkama değil (% / %)', v_ucret, v_ucret2;
end if;

perform pg_temp.login(u_personel);
v_n := public.bilet_yikama(v_bilet, false);
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_n is not null or v_ucret is distinct from v_ucret2
   or exists (select 1 from public.biletler
               where id = v_bilet and (yikama_kurus is not null or yikama_at is not null)) then
  raise exception 'FAIL 101d: yıkama kaldırılamadı (% / %)', v_n, v_ucret;
end if;

perform pg_temp.login(u_personel);
v_n := public.bilet_yikama(v_bilet, true);
perform pg_temp.logout();
if v_n is distinct from 20000 then
  raise exception 'FAIL 101e: yeniden eklenen yıkama o anki tarife fiyatını almadı (%)', v_n;
end if;
update public.biletler set indirim_kurus = v_ucret2 + 1 where id = v_bilet;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_yikama(v_bilet, false);
  raise exception 'FAIL 101e: puan ücretten fazlayken yıkama kaldırıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%puan%' then
    raise exception 'FAIL 101e: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();
update public.biletler set indirim_kurus = 0 where id = v_bilet;

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler, null);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ100YK2', gen_random_uuid());
begin
  perform public.bilet_yikama(v_bilet2, true);
  raise exception 'FAIL 101f: tarifede fiyat yokken yıkama eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%tarifede tanımlı değil%' then
    raise exception 'FAIL 101f: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_pending);
begin
  perform public.bilet_yikama(v_bilet2, true);
  raise exception 'FAIL 101g: onaysız kullanıcı yıkama ekledi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler, 15000);
perform pg_temp.logout();

raise notice 'PASS 101: yıkama eklenir/kaldırılır, fiyatı kilitlenir, önizleme ekler; puan, fiyatsız tarife ve onaysız kullanıcı reddedilir';

--  102  Yıkamalı bilet kapanır (078 bilet_ucreti)
perform pg_temp.login(u_personel);
select b.ucret_kurus into v_n from public.bilet_kapat(v_bilet, 'NAKIT') b;
perform pg_temp.logout();
if v_n is distinct from v_ucret2 + 20000
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet) is distinct from v_n then
  raise exception 'FAIL 102a: bilet_kapat yıkamayı almadı (% / %)', v_n, v_ucret2;
end if;

perform pg_temp.login(u_personel);
begin
  perform public.bilet_yikama(v_bilet, true);
  raise exception 'FAIL 102b: kapanmış bilete yıkama eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%açık değil%' then
    raise exception 'FAIL 102b: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();

insert into public.abonmanlar (plaka, baslangic, bitis, ucret_kurus)
values ('ZZ100AB1', (now() at time zone 'Europe/Istanbul')::date - 1,
        (now() at time zone 'Europe/Istanbul')::date + 30, 100000);
perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ100AB1', gen_random_uuid());
perform public.bilet_yikama(v_bilet2, true);
select a.ucret_kurus, a.yikama_kurus into v_n, v_n2
  from public.acik_bilet_ara('ZZ100AB1') a where a.id = v_bilet2;
perform pg_temp.logout();
if (select abonman_id from public.biletler where id = v_bilet2) is null
   or v_n is distinct from 15000 or v_n2 is distinct from 15000 then
  raise exception 'FAIL 102c: abonmanlı yıkamalı araç listede yalnızca yıkama değil (% / %)', v_n, v_n2;
end if;
perform pg_temp.login(u_personel);
select b.ucret_kurus into v_n from public.bilet_kapat(v_bilet2, 'NAKIT') b;
perform pg_temp.logout();
if v_n is distinct from 15000 then
  raise exception 'FAIL 102d: abonmanlı araç yıkama ücretiyle kapanmadı (%)', v_n;
end if;

perform pg_temp.kamera();
v_id := public.bilet_ac('ZZ100KM1', gen_random_uuid(), 'KAMERA', now() - interval '40 minutes');
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.bilet_yikama(v_id, true);
perform pg_temp.logout();
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ100KM1', gen_random_uuid(), now());
perform pg_temp.logout();
if not exists (select 1 from public.biletler b
                where b.id = v_id and b.durum = 'KAPALI' and b.cikis_kaynak::text = 'KAMERA'
                  and b.tahsil_kurus = 0
                  and b.ucret_kurus = public.ucret_hesapla(b.giris_at, b.cikis_at, b.tarife_id) + 15000) then
  raise exception 'FAIL 102e: kamera yıkamalı bileti yıkamasız kapattı';
end if;

raise notice 'PASS 102: yıkama ücreti tahsilata, abonmana ve kamera çıkışının borcuna eklenir; kapanmış bilete eklenmez';

--  103  Ücretsiz çıkış yıkamayı da sıfırlar; yetkiler (078)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ100UC1', gen_random_uuid());
perform public.bilet_yikama(v_bilet, true);
perform public.bilet_ucretsiz_cikis(v_bilet, 'DIGER', 'Deneme yıkama');
perform pg_temp.logout();
if not exists (select 1 from public.biletler where id = v_bilet and durum = 'KAPALI' and ucret_kurus = 0)
   or exists (select 1 from public.tahsilatlar where bilet_id = v_bilet) then
  raise exception 'FAIL 103a: ücretsiz çıkış yıkamayı sıfırlamadı';
end if;
if not exists (select 1 from public.biletler where id = v_bilet and ucret_degistirildi) then
  raise exception 'FAIL 103c: bağışlanan yıkama ücret değişikliği olarak yazılmadı';
end if;

if not has_function_privilege('authenticated', 'public.bilet_yikama(uuid, boolean)', 'execute')
   or has_function_privilege('anon', 'public.bilet_yikama(uuid, boolean)', 'execute')
   or has_function_privilege('service_role', 'public.bilet_yikama(uuid, boolean)', 'execute')
   or not has_function_privilege('authenticated', 'public.bilet_ucret_onizle(uuid)', 'execute')
   or has_function_privilege('anon', 'public.bilet_ucret_onizle(uuid)', 'execute')
   or has_function_privilege('service_role', 'public.bilet_ucret_onizle(uuid)', 'execute')
   or has_function_privilege('authenticated', 'public.bilet_ucreti(public.biletler, timestamptz)', 'execute')
   or has_function_privilege('anon', 'public.bilet_ucreti(public.biletler, timestamptz)', 'execute')
   or has_function_privilege('service_role', 'public.bilet_ucreti(public.biletler, timestamptz)', 'execute') then
  raise exception 'FAIL 103b: yıkama fonksiyonlarının yetkileri yanlış';
end if;

raise notice 'PASS 103: ücretsiz çıkış yıkamayı da sıfırlar; yıkama fonksiyonları yalnızca giriş yapmış kullanıcıya, iç fiyat hiç kimseye açık değil';

--  104  Anlaşmalı fiyat: kur, değiştir, kaldır (080 bilet_anlasma)
--  119: Personel'in anlaşması yine hemen uygulanır (111'deki onay kalktı;
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ104AN1', gen_random_uuid());
perform public.bilet_anlasma(v_bilet, 60000, 72);
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and anlasma_kurus = 60000
                  and anlasma_bitis = giris_at + interval '72 hours'
                  and anlasma_fazla_at is null and anlasma_bildirim_at is null)
   or v_ucret is distinct from 60000 then
  raise exception 'FAIL 104a: anlaşma kurulmadı ya da önizleme anlaşma fiyatı değil (%)', v_ucret;
end if;
if not exists (select 1 from public.notifications
                where profile_id = u_yonetici and tur::text = 'ANLASMA' and govde like 'ZZ104AN1%') then
  raise exception 'FAIL 104b: Yönetici yeni anlaşmadan haberdar edilmedi';
end if;

perform pg_temp.login(u_personel);
v_n2 := public.bilet_yikama(v_bilet, true);
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform public.bilet_yikama(v_bilet, false);
perform pg_temp.logout();
if v_ucret is distinct from 60000 + v_n2 then
  raise exception 'FAIL 104c: yıkama anlaşmanın üstüne eklenmedi (% / %)', v_ucret, v_n2;
end if;

perform pg_temp.login(u_personel);
begin
  perform public.bilet_anlasma(v_bilet, 0, 72);
  raise exception 'FAIL 104d: 0 ₺ anlaşma kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.bilet_anlasma(v_bilet, 60000, 0);
  raise exception 'FAIL 104d: 0 saatlik anlaşma kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.bilet_anlasma(v_bilet, 60000, 2161);
  raise exception 'FAIL 104d: 90 günden uzun anlaşma kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_pending);
begin
  perform public.bilet_anlasma(v_bilet, 50000, 24);
  raise exception 'FAIL 104e: onaysız kullanıcı anlaşma kurdu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

insert into public.abonmanlar (plaka, baslangic, bitis, ucret_kurus)
values ('ZZ104AB1', (now() at time zone 'Europe/Istanbul')::date - 1,
        (now() at time zone 'Europe/Istanbul')::date + 30, 100000);
perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ104AB1', gen_random_uuid());
begin
  perform public.bilet_anlasma(v_bilet2, 50000, 24);
  raise exception 'FAIL 104f: abonmanlı araca anlaşma kuruldu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%bonman%' then
    raise exception 'FAIL 104f: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
perform public.bilet_anlasma(v_bilet, null, null);
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
select public.ucret_hesapla(giris_at, now(), tarife_id) into v_ucret2
  from public.biletler where id = v_bilet;
if v_ucret is distinct from v_ucret2
   or exists (select 1 from public.biletler
               where id = v_bilet and (anlasma_kurus is not null or anlasma_bitis is not null
                                       or anlasma_fazla_at is not null or anlasma_bildirim_at is not null)) then
  raise exception 'FAIL 104g: anlaşma kaldırılamadı (% / %)', v_ucret, v_ucret2;
end if;

raise notice 'PASS 104: anlaşma girişten sayılır, ücret anlaşma fiyatı (+ yıkama), Yönetici haberdar; geçersiz değer, abonman ve onaysız kullanıcı reddedilir; kaldırınca tarife döner';

--  105  Süre dolunca: fazla süre kendiliğinden eklenmez (080)
perform pg_temp.login(u_personel);
perform pg_temp.login(u_yonetici);
perform public.bilet_anlasma(v_bilet, 60000, 1);
perform pg_temp.login(u_personel);
perform pg_temp.logout();
update public.biletler
   set giris_at = now() - interval '3 hours 10 minutes',
       anlasma_bitis = now() - interval '2 hours 10 minutes'
 where id = v_bilet;

perform pg_temp.login(u_personel);
v_ucret := public.bilet_ucret_onizle(v_bilet);
v_n := public.bilet_fazla_onizle(v_bilet);
perform pg_temp.logout();
select public.ucret_hesapla(anlasma_bitis, now(), tarife_id) into v_ucret2
  from public.biletler where id = v_bilet;
if v_ucret is distinct from 60000 or v_n is distinct from v_ucret2 then
  raise exception 'FAIL 105a: süre dolunca fazla süre kendiliğinden eklendi ya da önizleme yanlış (% / % / %)',
    v_ucret, v_n, v_ucret2;
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ104AN2', gen_random_uuid());
perform pg_temp.login(u_yonetici);
perform public.bilet_anlasma(v_bilet2, 60000, 72);
perform pg_temp.login(u_personel);
v_n := public.bilet_fazla_onizle(v_bilet2);
begin
  perform public.bilet_anlasma_fazla(v_bilet2);
  raise exception 'FAIL 105b: süre dolmadan fazla süre eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%dolmadı%' then
    raise exception 'FAIL 105b: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if v_n is distinct from 0 then
  raise exception 'FAIL 105b: süresi dolmamış anlaşmada fazla süre önizlemesi 0 değil (%)', v_n;
end if;

perform pg_temp.login(u_personel);
perform public.bilet_anlasma_fazla(v_bilet);
perform public.bilet_anlasma_fazla(v_bilet);
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_ucret is distinct from 60000 + v_ucret2
   or not exists (select 1 from public.biletler where id = v_bilet and anlasma_fazla_at = now()) then
  raise exception 'FAIL 105c: fazla süre eklenmedi (% / %)', v_ucret, v_ucret2;
end if;

perform pg_temp.login(u_personel);
select b.ucret_kurus into v_n from public.bilet_kapat(v_bilet, 'NAKIT') b;
perform pg_temp.logout();
if v_n is distinct from 60000 + v_ucret2
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet) is distinct from v_n then
  raise exception 'FAIL 105d: bilet_kapat anlaşma + fazla süreyi almadı (% / %)', v_n, v_ucret2;
end if;

perform pg_temp.login(u_personel);
begin
  perform public.bilet_anlasma(v_bilet, 50000, 24);
  raise exception 'FAIL 105e: kapanmış bilete anlaşma kuruldu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%açık değil%' then
    raise exception 'FAIL 105e: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.kamera();
v_id := public.bilet_ac('ZZ104KM1', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform pg_temp.login(u_yonetici);
perform public.bilet_anlasma(v_id, 50000, 1);
perform pg_temp.login(u_personel);
perform pg_temp.logout();
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ104KM1', gen_random_uuid(), now());
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_id and durum = 'KAPALI' and cikis_kaynak::text = 'KAMERA'
                  and tahsil_kurus = 0 and ucret_kurus = 50000) then
  raise exception 'FAIL 105f: kamera eklenmemiş fazla süreyi aldı ya da anlaşmayı yok saydı';
end if;

raise notice 'PASS 105: süre dolunca fazla süre kendiliğinden eklenmez; basınca bitişten sayar, bir kez; süre dolmadan eklenemez; kamera anlaşma fiyatıyla kapatır';

--  106  Süre doldu bildirimi: herkese, bir kez (080 anlasma_bildirim_gonder)
perform pg_temp.login(u_personel);
v_id := public.bilet_ac('ZZ104BD1', gen_random_uuid());
perform pg_temp.login(u_yonetici);
perform public.bilet_anlasma(v_id, 40000, 1);
perform pg_temp.login(u_personel);
perform pg_temp.logout();
update public.biletler
   set giris_at = now() - interval '2 hours', anlasma_bitis = now() - interval '1 hour'
 where id = v_id;

perform public.anlasma_bildirim_gonder();
if not exists (select 1 from public.notifications
                where profile_id = u_personel and tur::text = 'ANLASMA'
                  and govde = 'ZZ104BD1: anlaşma süresi doldu')
   or not exists (select 1 from public.notifications
                   where profile_id = u_yonetici and tur::text = 'ANLASMA'
                     and govde = 'ZZ104BD1: anlaşma süresi doldu')
   or not exists (select 1 from public.biletler where id = v_id and anlasma_bildirim_at is not null) then
  raise exception 'FAIL 106a: süre doldu bildirimi Personel ve Yönetici''ye gitmedi';
end if;
select count(*) into v_n from public.notifications where govde = 'ZZ104BD1: anlaşma süresi doldu';
perform public.anlasma_bildirim_gonder();
select count(*) into v_n2 from public.notifications where govde = 'ZZ104BD1: anlaşma süresi doldu';
if v_n2 <> v_n then
  raise exception 'FAIL 106b: süre doldu bildirimi ikinci kez gitti (% → %)', v_n, v_n2;
end if;
if exists (select 1 from public.notifications where govde = 'ZZ104AN2: anlaşma süresi doldu') then
  raise exception 'FAIL 106c: süresi dolmamış anlaşma için bildirim gitti';
end if;
if public.bildirim_yonetici_turu('ANLASMA') then
  raise exception 'FAIL 106d: ANLASMA Yönetici''ye özel; Personel göremez';
end if;

raise notice 'PASS 106: süre dolunca herkese bir kez bildirim gider; süresi dolmamışa gitmez';

--  107  Puan anlaşma fiyatına göre sınırlı; yetkiler (080)
select kurus_per_puan into v_n2 from public.puan_kurallari where gecerli_bitis is null;
if coalesce(v_n2, 0) = 0 then
  raise exception 'FAIL 107: aktif puan kuralı yok (PASS 25 kuralı bekler)';
end if;
insert into public.hesaplar (ad) values ('ZZ104 Puan') returning id into v_hesap;
insert into public.hesap_araclari (hesap_id, plaka) values (v_hesap, 'ZZ104PN1');
insert into public.puan_hareketleri (hesap_id, tur, puan, kural_id)
select v_hesap, 'DUZELTME', 60000 / v_n2 + 10, k.id from public.puan_kurallari k
 where k.gecerli_bitis is null;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ104PN1', gen_random_uuid());
perform pg_temp.login(u_yonetici);
perform public.bilet_anlasma(v_bilet, 60000, 24);
perform pg_temp.login(u_personel);
begin
  perform public.puan_kullan(v_bilet, 60000 / v_n2 + 1);
  raise exception 'FAIL 107a: puan anlaşma fiyatını aştı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%en fazla%' then
    raise exception 'FAIL 107a: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
v_n := public.puan_kullan(v_bilet, 60000 / v_n2);
perform pg_temp.logout();
if v_n is distinct from (60000 / v_n2) * v_n2 then
  raise exception 'FAIL 107b: anlaşmalı bilette puan kullanılamadı (%)', v_n;
end if;

perform pg_temp.login(u_personel);
begin
  perform public.bilet_anlasma(v_bilet, null, null);
  raise exception 'FAIL 107c: puan ücretten fazlayken anlaşma kaldırıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%puan%' then
    raise exception 'FAIL 107c: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();

foreach v_txt in array array['public.bilet_anlasma(uuid, integer, integer)',
                             'public.bilet_anlasma_fazla(uuid)',
                             'public.bilet_fazla_onizle(uuid)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 107d: % yalnızca giriş yapmış kullanıcıya açık olmalı', v_txt;
  end if;
end loop;
if has_function_privilege('authenticated', 'public.anlasma_bildirim_gonder()', 'execute')
   or has_function_privilege('anon', 'public.anlasma_bildirim_gonder()', 'execute')
   or has_function_privilege('service_role', 'public.anlasma_bildirim_gonder()', 'execute') then
  raise exception 'FAIL 107d: anlasma_bildirim_gonder kimseye açık olmamalı';
end if;

raise notice 'PASS 107: puan anlaşma fiyatına göre sınırlı, kaldırma puanın altına düşüremez; anlaşma fonksiyonları yalnızca giriş yapmış kullanıcıya, bildirim işi kimseye açık değil';

--  108  Süre aşımı yok: normal bilet tarifenin tam fiyatıyla (110)
select * into v_tr from public.tarifeler where gecerli_bitis is null;
if v_tr.tur::text = 'KADEMELI' then
  raise exception 'FAIL 108: fixture — PASS 75''ten sonra etkin tarife kademeli olmamalı';
end if;

perform pg_temp.login(u_personel);
v_id2 := public.bilet_ac('ZZ108SB1', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '10 hours' where id = v_id2;

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(5, 0, 0, 0, 20000, 'KADEMELI', 0,
  '[{"dakika":120,"kurus":20000},{"dakika":360,"kurus":45000},{"dakika":1440,"kurus":70000}]'::jsonb,
  null);
perform pg_temp.logout();

perform pg_temp.login(u_personel);
v_bilet  := public.bilet_ac('ZZ108AS1', gen_random_uuid());
v_bilet2 := public.bilet_ac('ZZ108AS2', gen_random_uuid());
v_id     := public.bilet_ac('ZZ108AS3', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '5 hours' where id in (v_bilet, v_id);
update public.biletler set giris_at = now() - interval '1 hour'  where id = v_bilet2;

perform pg_temp.login(u_personel);
v_ucret := public.bilet_ucret_onizle(v_bilet);
select a.ucret_kurus, a.asim_bekliyor into v_ucret2, v_bool
  from public.acik_bilet_ara('ZZ108AS1') a where a.id = v_bilet;
perform pg_temp.logout();
if v_ucret is distinct from 45000 or v_ucret2 is distinct from 45000 or v_bool is distinct from false then
  raise exception 'FAIL 108a: 5 saatlik bilet tam fiyatı vermedi ya da aşım bekliyor (% / % / %)',
    v_ucret, v_ucret2, v_bool;
end if;

perform pg_temp.login(u_personel);
v_ucret := public.bilet_ucret_onizle(v_bilet2);
perform pg_temp.logout();
if v_ucret is distinct from 20000 then
  raise exception 'FAIL 108b: ilk kademe içindeki bilet yanlış (%)', v_ucret;
end if;

perform pg_temp.login(u_personel);
v_ucret := public.bilet_ucret_onizle(v_id2);
perform pg_temp.logout();
select public.ucret_hesapla(giris_at, now(), tarife_id) into v_ucret2 from public.biletler where id = v_id2;
if v_ucret is distinct from v_ucret2 then
  raise exception 'FAIL 108c: kademeli olmayan tarife yanlış (% / %)', v_ucret, v_ucret2;
end if;

select * into v_bt from public.biletler where id = v_bilet;
if public.bilet_asim_bekliyor(v_bt, now()) then
  raise exception 'FAIL 108d: bilet_asim_bekliyor hâlâ true dönüyor';
end if;

raise notice 'PASS 108: süre aşımı yok — normal bilet kalınan sürenin tam fiyatıyla; ilk kademe içi ve kademesiz tarife değişmez (110)';

--  109  Karar ve önizleme fonksiyonları kapalı (110)
perform pg_temp.login(u_personel);
begin
  perform public.bilet_asim_karar(v_bilet, true);
  raise exception 'FAIL 109a: Personel süre aşımı kararı verdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform * from public.bilet_asim_onizle(v_bilet, null);
  raise exception 'FAIL 109b: Personel süre aşımı önizlemesi aldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
begin
  perform public.bilet_asim_karar(v_bilet, false);
  raise exception 'FAIL 109c: Yönetici süre aşımı kararı verdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.biletler where id in (v_bilet, v_id) and asim_karar is not null) then
  raise exception 'FAIL 109d: kapalı fonksiyon bilete karar yazdı';
end if;

raise notice 'PASS 109: süre aşımı kararı ve önizlemesi hiçbir kullanıcıya açık değil (110)';

--  110  Çıkış karar beklemez (110)
perform pg_temp.login(u_personel);
v_id2 := public.bilet_ac('ZZ108AS4', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '5 hours' where id = v_id2;

perform pg_temp.login(u_personel);
select b.ucret_kurus into v_n  from public.bilet_kapat(v_bilet, 'NAKIT') b;
select b.ucret_kurus into v_n2 from public.bilet_kapat(v_id, 'NAKIT') b;
select b.ucret_kurus into v_ucret from public.bilet_kapat(v_bilet2, 'NAKIT') b;
perform pg_temp.login(u_yonetici);   -- 112
select b.ucret_kurus into v_ucret2 from public.bilet_kapat(v_id2, 'NAKIT', 30000, 'ZZ108 elle') b;
perform pg_temp.logout();
if v_n is distinct from 45000 or v_n2 is distinct from 45000 or v_ucret is distinct from 20000
   or v_ucret2 is distinct from 30000 then
  raise exception 'FAIL 110: çıkış ücretleri yanlış (% / % / % / %)', v_n, v_n2, v_ucret, v_ucret2;
end if;
if exists (select 1 from public.biletler where id in (v_bilet, v_id, v_bilet2, v_id2) and asim_karar is not null) then
  raise exception 'FAIL 110: çıkış süre aşımı kararı yazdı';
end if;

raise notice 'PASS 110: ödemeli çıkış karar beklemez, tam fiyat; elle ücret eskisi gibi (110)';

--  111  Kameranın kapattığı bilet tam fiyatla (110)
perform pg_temp.kamera();
v_id := public.bilet_ac('ZZ108KMA', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
perform public.kamera_cikis_bildir('ZZ108KMA', gen_random_uuid(), now());
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_id and durum = 'KAPALI' and cikis_kaynak::text = 'KAMERA'
                  and tahsil_kurus = 0 and ucret_kurus = 45000 and asim_karar is null) then
  raise exception 'FAIL 111a: kamera bileti tam fiyatla ödemesiz kapatmadı (%)',
    (select ucret_kurus from public.biletler where id = v_id);
end if;

perform pg_temp.login(u_personel);
v_n := public.bilet_tahsil(v_id, 'NAKIT');
perform pg_temp.logout();
if v_n is distinct from 45000
   or not exists (select 1 from public.biletler
                   where id = v_id and durum = 'KAPALI' and asim_karar is null
                     and ucret_kurus = 45000 and tahsil_kurus = 45000
                     and ucret_degistirildi = false) then
  raise exception 'FAIL 111b: kamera biletinin ödemesi karar beklemeden toplanmadı (%)', v_n;
end if;

begin
  update public.biletler set ucret_kurus = 1 where id = v_id;
  raise exception 'FAIL 111c: kapanmış bilet istisnasız değişti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

foreach v_txt in array array['public.bilet_kapat(uuid, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)',
                             'public.bilet_tahsil(uuid, public.odeme_yontemi)',
                             'public.acik_bilet_ara(text)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 111d: % yalnızca giriş yapmış kullanıcıya açık olmalı', v_txt;
  end if;
end loop;
foreach v_txt in array array['public.ilk_kademe_kurus(uuid)',
                             'public.bilet_asim_bekliyor(public.biletler, timestamptz)',
                             'public.bilet_asim_karar(uuid, boolean)',            -- 110
                             'public.bilet_asim_onizle(uuid, timestamptz)',       -- 110
                             'public.sure_asimi_ucret_duzelt()'] loop             -- 110
  if has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 111d: % kimseye açık olmamalı', v_txt;
  end if;
end loop;

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
  v_tr.yikama_kurus, v_tr.ticari_kurus);
perform pg_temp.logout();

raise notice 'PASS 111: kamera tam fiyatla ödemesiz kapatır, ödeme karar beklemeden toplanır; koruma aynı; aşım fonksiyonları kimseye açık değil (110)';

--  112-115  Abonman bitiş bildirimi (083, sahip 27.11)

perform pg_temp.logout();
v_gun := (now() at time zone 'Europe/Istanbul')::date;

if public.bildirim_yonetici_turu('ABONMAN_BITIYOR') then
  raise exception 'FAIL 112a: ABONMAN_BITIYOR hâlâ yalnızca Yönetici türü';
end if;
if to_regprocedure('public.abonman_bitis_bildirimleri(date)') is null then
  raise exception 'FAIL 112b: abonman_bitis_bildirimleri(date) yok';
end if;
if has_function_privilege('authenticated', 'public.abonman_bitis_bildirimleri(date)', 'execute')
   or has_function_privilege('anon', 'public.abonman_bitis_bildirimleri(date)', 'execute')
   or has_function_privilege('service_role', 'public.abonman_bitis_bildirimleri(date)', 'execute') then
  raise exception 'FAIL 112c: abonman_bitis_bildirimleri kimseye açık olmamalı';
end if;
raise notice 'PASS 112: ABONMAN_BITIYOR herkese; bildirim fonksiyonu kapalı';

select p.id into v_id from public.profiles p
 where p.rol = 'YONETICI' and p.durum = 'ACTIVE'
   and coalesce(p.notif_prefs ->> 'ABONMAN_BITIYOR', 'true') <> 'false'
 order by p.id limit 1;
select p.id into v_id2 from public.profiles p
 where p.rol = 'PERSONEL' and p.durum = 'ACTIVE'
   and coalesce(p.notif_prefs ->> 'ABONMAN_BITIYOR', 'true') <> 'false'
 order by p.id limit 1;
if v_id is null or v_id2 is null then
  raise exception 'FAIL 113: etkin bir Yönetici ve bir Personel bulunamadı (% / %)', v_id, v_id2;
end if;

insert into public.abonmanlar (plaka, musteri_ad, baslangic, bitis, ucret_kurus, yenileme_gunu)
values ('ZZ113AB1', 'Bitis Test', v_gun - 27, v_gun + 3, 100000,
        extract(day from v_gun + 3)::int)
returning id into v_abonman;

perform public.abonman_bitis_bildirimleri(v_gun);
select count(*) into v_n from public.notifications n
 where n.tur = 'ABONMAN_BITIYOR' and n.link = '/abonman/' || v_abonman
   and n.baslik = 'Abonman bitiyor' and n.profile_id = v_id;
select count(*) into v_n2 from public.notifications n
 where n.tur = 'ABONMAN_BITIYOR' and n.link = '/abonman/' || v_abonman
   and n.baslik = 'Abonman bitiyor' and n.profile_id = v_id2;
if v_n <> 1 or v_n2 <> 1 then
  raise exception 'FAIL 113a: 3 gün kala Yönetici % / Personel % bildirim (1 / 1 beklenir)', v_n, v_n2;
end if;
select n.govde into v_txt from public.notifications n
 where n.link = '/abonman/' || v_abonman and n.profile_id = v_id;
if v_txt not like 'ZZ113AB1%' || to_char(v_gun + 3, 'DD.MM.YYYY') || '%' then
  raise exception 'FAIL 113b: bildirim metni beklenmedik: %', v_txt;
end if;

perform public.abonman_bitis_bildirimleri(v_gun);
select count(*) into v_n from public.notifications n
 where n.tur = 'ABONMAN_BITIYOR' and n.link = '/abonman/' || v_abonman and n.profile_id = v_id;
if v_n <> 1 then
  raise exception 'FAIL 113c: ikinci çalıştırma bildirimi tekrarladı (%)', v_n;
end if;
raise notice 'PASS 113: bitişe 3 gün kala Yönetici ve Personel bir kez bilgilenir';

update public.abonmanlar set bitis = v_gun where id = v_abonman;
perform public.abonman_bitis_bildirimleri(v_gun);
perform public.abonman_bitis_bildirimleri(v_gun);
select count(*) into v_n from public.notifications n
 where n.tur = 'ABONMAN_BITIYOR' and n.link = '/abonman/' || v_abonman
   and n.baslik = 'Abonman bugün bitiyor' and n.profile_id = v_id2;
if v_n <> 1 then
  raise exception 'FAIL 114a: son gün Personel % bildirim aldı (1 beklenir)', v_n;
end if;

insert into public.abonmanlar (plaka, musteri_ad, baslangic, bitis, ucret_kurus, yenileme_gunu)
values ('ZZ114AB2', 'Bitis Test 2', v_gun - 24, v_gun + 6, 100000,
        extract(day from v_gun + 6)::int)
returning id into v_id;
perform public.abonman_bitis_bildirimleri(v_gun);
if exists (select 1 from public.notifications n where n.link = '/abonman/' || v_id) then
  raise exception 'FAIL 114b: 6 gün kala bildirim gitti (pencere 4 gün)';
end if;
raise notice 'PASS 114: son gün "bugün bitiyor" bir kez; 4 günden uzakta bildirim yok';

update public.abonmanlar set bitis = v_gun + 33 where id = v_abonman;
select count(*) into v_n2 from public.notifications n
 where n.link = '/abonman/' || v_abonman and n.baslik = 'Abonman bitiyor' and n.profile_id = v_id2;
perform public.abonman_bitis_bildirimleri(v_gun + 30);
select count(*) into v_n from public.notifications n
 where n.link = '/abonman/' || v_abonman and n.baslik = 'Abonman bitiyor' and n.profile_id = v_id2;
if v_n <> v_n2 + 1 then
  raise exception 'FAIL 115a: yenilenen abonman için bildirim gelmedi (% → %)', v_n2, v_n;
end if;

v_txt := pg_get_functiondef('public.run_gunluk_bakim()'::regprocedure);
if position('abonman_bitis_bildirimleri' in v_txt) = 0 then
  raise exception 'FAIL 115b: run_gunluk_bakim abonman_bitis_bildirimleri''ni çağırmıyor';
end if;
if position('notify_yonetici(''ABONMAN_BITIYOR''' in v_txt) > 0 then
  raise exception 'FAIL 115c: run_gunluk_bakim eski 7 günlük Yönetici bildirimini hâlâ gönderiyor';
end if;
raise notice 'PASS 115: yenilemeden sonra bildirim yeniden gelir; gece işi yeni fonksiyonu çağırır';

--  116-120  Ortak terminal: isim + PIN ile devir (084, sahip 28.11)

perform pg_temp.logout();
update public.profiles set rol = 'YONETICI', durum = 'ACTIVE' where id = u_yonetici;
update public.profiles set rol = 'PERSONEL', durum = 'ACTIVE' where id = u_personel;

if to_regclass('public.terminaller') is null or to_regclass('public.personel_pin') is null then
  raise exception 'FAIL 116a: terminaller / personel_pin tablosu yok (084 çalıştı mı?)';
end if;
if has_table_privilege('anon', 'public.personel_pin', 'SELECT')
   or has_table_privilege('authenticated', 'public.personel_pin', 'SELECT')
   or has_table_privilege('service_role', 'public.personel_pin', 'SELECT')
   or has_table_privilege('authenticated', 'public.personel_pin', 'UPDATE') then
  raise exception 'FAIL 116b: personel_pin bir istemci rolüne açık';
end if;
if has_table_privilege('anon', 'public.terminaller', 'SELECT')
   or has_column_privilege('authenticated', 'public.terminaller', 'gizli_hash', 'SELECT')
   or has_table_privilege('authenticated', 'public.terminaller', 'INSERT')
   or has_table_privilege('authenticated', 'public.terminaller', 'UPDATE') then
  raise exception 'FAIL 116c: terminaller gizli_hash''i ya da yazmayı istemciye açıyor';
end if;
foreach v_txt in array array[
  'public.terminal_personel_listesi(text)',
  'public.terminal_pin_dogrula(text, uuid, text)',
  'public.personel_pin_olustur(uuid, text, uuid)'
] loop
  if has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('authenticated', v_txt, 'execute')
     or not has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 116d: % yalnızca service_role''e açık olmalı', v_txt;
  end if;
end loop;
foreach v_txt in array array[
  'public.terminal_kaydet(text)', 'public.terminal_kaldir(uuid)',
  'public.pin_ayarla(uuid, text)'
] loop
  if has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute')
     or not has_function_privilege('authenticated', v_txt, 'execute') then
    raise exception 'FAIL 116e: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
end loop;
if has_function_privilege('authenticated', 'public.vardiya_devret(uuid)', 'execute')
   or has_function_privilege('service_role', 'public.vardiya_devret(uuid)', 'execute') then
  raise exception 'FAIL 116f: vardiya_devret istemciye açık';
end if;
raise notice 'PASS 116: terminal ve PIN tabloları kapalı; her fonksiyon yalnızca kendi rolüne açık';

perform pg_temp.login(u_personel);
begin
  perform public.terminal_kaydet('Personel terminali');
  raise exception 'FAIL 117a: Personel terminal kaydetti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

perform pg_temp.login(u_yonetici);
v_json := public.terminal_kaydet('Gişe terminali');
v_txt  := v_json ->> 'gizli';
v_id   := (v_json ->> 'id')::uuid;
if v_txt !~ '^[0-9a-f]{64}$' then
  raise exception 'FAIL 117b: gizli anahtar 64 hex değil: %', v_txt;
end if;
perform pg_temp.logout();
v_txt2 := encode(sha256(convert_to(v_txt, 'UTF8')), 'hex');
if not exists (select 1 from public.terminaller where id = v_id and gizli_hash = v_txt2 and aktif) then
  raise exception 'FAIL 117c: terminal sha256 ile saklanmamış';
end if;
if exists (select 1 from public.terminaller where gizli_hash = v_txt) then
  raise exception 'FAIL 117d: gizli anahtarın kendisi saklanmış';
end if;
raise notice 'PASS 117: terminali yalnızca Yönetici kaydeder; yalnızca sha256 saklanır';

perform pg_temp.login(u_personel);
begin
  perform public.pin_ayarla(u_personel, '1234');
  raise exception 'FAIL 120a: Personel PIN koydu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.login(u_yonetici);
foreach v_txt3 in array array['123', '12345', '12a4', ''] loop
  begin
    perform public.pin_ayarla(u_personel, v_txt3);
    raise exception 'FAIL 120b: geçersiz PIN kabul edildi: "%"', v_txt3;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
  end;
end loop;
begin
  perform public.pin_ayarla(u_yonetici, '1234');
  raise exception 'FAIL 120c: Yönetici hesabına terminal PIN''i kondu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform public.pin_ayarla(u_personel, '4321');
perform pg_temp.logout();
select pin_hash into v_txt3 from public.personel_pin where profile_id = u_personel;
if v_txt3 is null or v_txt3 = '4321' or v_txt3 not like '$2%' then
  raise exception 'FAIL 120d: PIN bcrypt ile saklanmamış';
end if;
raise notice 'PASS 120: PIN''i yalnızca Yönetici koyar; tam 4 rakam; bcrypt ile saklanır';

perform pg_temp.kamera();   -- service_role, JWT yok: Edge Function'ın kendisi
select count(*) into v_n from public.terminal_personel_listesi(v_txt2) l where l.id = u_personel;
if v_n <> 1 then
  raise exception 'FAIL 118a: PIN''li personel terminal listesinde yok';
end if;
begin
  perform * from public.terminal_personel_listesi(repeat('0', 64));
  raise exception 'FAIL 118b: tanınmayan terminal listeyi aldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

v_json := public.terminal_pin_dogrula(v_txt2, u_personel, '0000');
if (v_json ->> 'ok')::boolean then
  raise exception 'FAIL 118c: yanlış PIN kabul edildi';
end if;
perform pg_temp.logout();
if (select hatali from public.personel_pin where profile_id = u_personel) <> 1 then
  raise exception 'FAIL 118d: yanlış PIN sayılmadı (dönüş exception ile geri alınmış olabilir)';
end if;

select count(*) into v_n2 from public.notifications
 where tur = 'PIN_KILIT' and profile_id = u_yonetici;
perform pg_temp.kamera();
for v_n in 1..4 loop
  v_json := public.terminal_pin_dogrula(v_txt2, u_personel, '0000');
end loop;
v_json := public.terminal_pin_dogrula(v_txt2, u_personel, '4321');
if (v_json ->> 'ok')::boolean then
  raise exception 'FAIL 118e: kilitli kişi doğru PIN ile girdi';
end if;
perform pg_temp.logout();
if (select kilit_bitis from public.personel_pin where profile_id = u_personel)
     not between now() + interval '14 minutes' and now() + interval '16 minutes' then
  raise exception 'FAIL 118f: 5 hatalı denemede 15 dakikalık kilit yok';
end if;
select count(*) into v_n from public.notifications
 where tur = 'PIN_KILIT' and profile_id = u_yonetici;
if v_n <> v_n2 + 1 then
  raise exception 'FAIL 118g: kilit Yöneticiye bildirilmedi (% → %)', v_n2, v_n;
end if;

update public.personel_pin set kilit_bitis = now() - interval '1 minute' where profile_id = u_personel;
perform pg_temp.kamera();
v_json := public.terminal_pin_dogrula(v_txt2, u_personel, '4321');
if not coalesce((v_json ->> 'ok')::boolean, false)
   or v_json ->> 'email' <> 'test_personel@otopark.local' then
  raise exception 'FAIL 118h: doğru PIN e-postayı vermedi: %', v_json;
end if;
perform pg_temp.logout();
if (select hatali from public.personel_pin where profile_id = u_personel) <> 0 then
  raise exception 'FAIL 118i: başarılı girişte sayaç sıfırlanmadı';
end if;

perform pg_temp.login(u_yonetici);
v_json2 := public.terminal_kaydet('Geçici terminal');
perform public.terminal_kaldir((v_json2 ->> 'id')::uuid);
perform pg_temp.kamera();
v_json2 := public.terminal_pin_dogrula(
  encode(sha256(convert_to(v_json2 ->> 'gizli', 'UTF8')), 'hex'), u_personel, '4321');
if coalesce((v_json2 ->> 'ok')::boolean, false) then
  raise exception 'FAIL 118j: kaldırılan terminal PIN doğruladı';
end if;
perform pg_temp.logout();
raise notice 'PASS 118: doğru PIN girer; yanlış sayılır; 5 hatada 15 dk kilit + Yönetici uyarısı; kaldırılan terminal ölü';

perform pg_temp.logout();
update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE' where kapanis_at is null;
insert into public.vardiyalar (personel_id, acilis_nakit_kurus, otomatik_acildi)
values (u_yonetici, 5000, false) returning id into v_eski_vardiya;
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id)
values ('BILET', null, 2500, 'NAKIT', v_eski_vardiya);
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id)
values ('BILET', null, 9900, 'KREDI_KARTI', v_eski_vardiya);

perform pg_temp.kamera();
v_json := public.terminal_pin_dogrula(v_txt2, u_personel, '4321');
perform pg_temp.logout();
if not coalesce((v_json ->> 'ok')::boolean, false) then
  raise exception 'FAIL 119a: devir girişi reddedildi: %', v_json;
end if;
select * into v_rec from public.vardiyalar where id = v_eski_vardiya;
if v_rec.kapanis_at is null or v_rec.kapanis_kaynak <> 'DEVIR'
   or v_rec.sayilan_nakit_kurus is not null or v_rec.fark_kurus is not null
   or v_rec.beklenen_nakit_kurus <> 7500 then
  raise exception 'FAIL 119b: eski vardiya DEVIR/sayımsız/7500 ile kapanmadı: % % % %',
    v_rec.kapanis_kaynak, v_rec.sayilan_nakit_kurus, v_rec.fark_kurus, v_rec.beklenen_nakit_kurus;
end if;
select * into v_rec from public.vardiyalar where kapanis_at is null;
if v_rec.personel_id is distinct from u_personel or v_rec.acilis_nakit_kurus <> 7500
   or v_rec.otomatik_acildi then
  raise exception 'FAIL 119c: yeni vardiya personel/7500 ile açılmadı: % %',
    v_rec.personel_id, v_rec.acilis_nakit_kurus;
end if;
v_vardiya := v_rec.id;
if not exists (select 1 from public.audit_log
                where action = 'vardiya_devir' and row_id = v_vardiya and actor = u_personel) then
  raise exception 'FAIL 119d: devir audit satırı kişiyle yazılmadı';
end if;

perform pg_temp.kamera();
v_json := public.terminal_pin_dogrula(v_txt2, u_personel, '4321');
perform pg_temp.logout();
if (select id from public.vardiyalar where kapanis_at is null) <> v_vardiya then
  raise exception 'FAIL 119e: aynı kişinin tekrar girişi vardiyayı değiştirdi';
end if;

perform pg_temp.login(u_personel);
if public.acik_vardiyam() <> v_vardiya then
  raise exception 'FAIL 119f: acik_vardiyam yeni vardiyayı göstermiyor';
end if;
perform pg_temp.logout();
raise notice 'PASS 119: PIN ile devir — eski vardiya DEVIR (sayımsız, beklenen yazılı), yenisi kasadaki nakitle açılır';

--  121-124  Vardiya kendi kendine döner (085, sahip 28.11)

perform pg_temp.logout();
update public.profiles set rol = 'YONETICI', durum = 'ACTIVE' where id = u_yonetici;
update public.profiles set rol = 'PERSONEL', durum = 'ACTIVE' where id = u_personel;

update public.otopark_ayarlari set vardiya_otomatik_saat = null, vardiya_acilis_nakit_kurus = 1111 where id = 1;
update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE' where kapanis_at is null;
insert into public.vardiyalar (personel_id, acilis_nakit_kurus, otomatik_acildi, acilis_at)
values (u_personel, 4000, false, now() - interval '3 hours') returning id into v_eski_vardiya;
update public.vardiyalar
   set kapanis_at = now() + interval '1 second', kapanis_kaynak = 'DEVIR',
       beklenen_nakit_kurus = 4200
 where id = v_eski_vardiya;

perform public.run_vardiya_otomatik_ac();
select count(*) into v_n from public.vardiyalar where kapanis_at is null;
if v_n <> 1 then
  raise exception 'FAIL 121a: açık vardiya yokken otomatik açılmadı (açık: %)', v_n;
end if;
select * into v_rec from public.vardiyalar where kapanis_at is null;
if v_rec.acilis_nakit_kurus <> 4200 or v_rec.personel_id is distinct from u_personel then
  raise exception 'FAIL 121b: devirden sonra açılış 4200 / aynı kişi değil: % %',
    v_rec.acilis_nakit_kurus, v_rec.personel_id;
end if;
perform public.run_vardiya_otomatik_ac();
select count(*) into v_n from public.vardiyalar where kapanis_at is null;
if v_n <> 1 then
  raise exception 'FAIL 121c: ikinci çalıştırma ikinci vardiya açtı';
end if;

update public.vardiyalar set kapanis_at = now() + interval '2 seconds', kapanis_kaynak = 'ELLE',
       sayilan_nakit_kurus = 0, beklenen_nakit_kurus = 0, fark_kurus = 0
 where kapanis_at is null;
perform public.run_vardiya_otomatik_ac();
if (select acilis_nakit_kurus from public.vardiyalar where kapanis_at is null) <> 1111 then
  raise exception 'FAIL 121d: sayılmış kapanıştan sonra ayardaki açılış nakdi kullanılmadı';
end if;
raise notice 'PASS 121: vardiya yoksa hemen açılır; sayımsız kapanışta keseden taşınır, sayılmışta ayardaki tutar';

update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE' where kapanis_at is null;
insert into public.vardiyalar (personel_id, acilis_nakit_kurus, otomatik_acildi)
values (u_personel, 1000, false) returning id into v_vardiya;
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id)
values ('BILET', null, 500, 'NAKIT', v_vardiya);

perform pg_temp.login(u_yonetici);
select v.kapandi, v.fark_kurus into v_bool, v_ucret from public.vardiya_kapat(1500, 'kese boşaltıldı', 300) v;
perform pg_temp.logout();
if not v_bool or v_ucret <> 0 then
  raise exception 'FAIL 122a: Yönetici kapanışı kapanmadı ya da fark 0 değil (% %)', v_bool, v_ucret;
end if;
select * into v_rec from public.vardiyalar where kapanis_at is null;
if not found or v_rec.id = v_vardiya then
  raise exception 'FAIL 122b: Yönetici kapanışından sonra yeni vardiya hemen açılmadı';
end if;
if v_rec.acilis_nakit_kurus <> 300 or v_rec.personel_id is distinct from u_personel then
  raise exception 'FAIL 122c: yeni vardiya bırakılan 300 / aynı kişiyle açılmadı: % %',
    v_rec.acilis_nakit_kurus, v_rec.personel_id;
end if;

perform pg_temp.login(u_yonetici);
perform * from public.vardiya_kapat(300, null);
perform pg_temp.logout();
if (select acilis_nakit_kurus from public.vardiyalar where kapanis_at is null) <> 1111 then
  raise exception 'FAIL 122d: bırakılan tutar yokken ayardaki açılış nakdi kullanılmadı';
end if;
raise notice 'PASS 122: Yönetici sayıp kapatınca sonraki vardiya hemen, kesede bıraktığıyla açılır';

update public.vardiyalar set acilis_at = now() - interval '40 hours' where kapanis_at is null
returning id into v_vardiya;
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id)
values ('BILET', null, 2000, 'NAKIT', v_vardiya);
perform public.run_vardiya_kurtarma();
if (select kapanis_kaynak from public.vardiyalar where id = v_vardiya) is distinct from 'OTOMATIK' then
  raise exception 'FAIL 123a: bayat vardiya OTOMATIK kapanmadı';
end if;
update public.vardiyalar set kapanis_at = now() + interval '3 seconds' where id = v_vardiya;
perform public.run_vardiya_otomatik_ac();
select * into v_rec from public.vardiyalar where kapanis_at is null;
if not found or v_rec.acilis_nakit_kurus <> 1111 + 2000 then
  raise exception 'FAIL 123b: otomatik kapanıştan sonra kese (3111) taşınmadı: %', v_rec.acilis_nakit_kurus;
end if;
raise notice 'PASS 123: bayat vardiya kapanır ve hemen kesedeki tutarla yeniden açılır';

perform pg_temp.login(u_personel);
begin
  perform public.personel_vardiya_saati(u_personel, '09:00', '21:00');
  raise exception 'FAIL 124a: Personel vardiya saatini değiştirdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  update public.profiles set vardiya_bitis = '23:00' where id = u_personel;
  raise exception 'FAIL 124b: Personel vardiya saatini doğrudan yazdı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.login(u_yonetici);
begin
  perform public.personel_vardiya_saati(u_personel, '09:00', null);
  raise exception 'FAIL 124c: yalnızca başlangıç kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform public.personel_vardiya_saati(u_personel, '09:00', '21:00');
perform pg_temp.login(u_personel);
select vardiya_baslangic, vardiya_bitis into v_rec from public.profiles where id = u_personel;
if v_rec.vardiya_baslangic <> '09:00'::time or v_rec.vardiya_bitis <> '21:00'::time then
  raise exception 'FAIL 124d: Personel kendi vardiya saatlerini okuyamıyor';
end if;
perform pg_temp.logout();

update public.profiles
   set vardiya_baslangic = ((now() at time zone 'Europe/Istanbul') - interval '12 hours 20 minutes')::time,
       vardiya_bitis     = ((now() at time zone 'Europe/Istanbul') - interval '20 minutes')::time
 where id = u_personel;
update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE' where kapanis_at is null;
insert into public.vardiyalar (personel_id, acilis_nakit_kurus, otomatik_acildi, acilis_at)
values (u_personel, 0, false, now() - interval '5 hours') returning id into v_vardiya;

select count(*) into v_n2 from public.notifications where tur = 'VARDIYA_DEGISIM' and profile_id = u_personel;
perform public.run_vardiya_degisim_hatirlat();
perform public.run_vardiya_degisim_hatirlat();
select count(*) into v_n from public.notifications where tur = 'VARDIYA_DEGISIM' and profile_id = u_personel;
if v_n <> v_n2 + 1 then
  raise exception 'FAIL 124e: bitişten 20 dk sonra tek hatırlatma beklenirdi (% → %)', v_n2, v_n;
end if;
if exists (select 1 from public.notifications
            where tur = 'VARDIYA_DEGISIM' and profile_id = u_yonetici and created_at >= now()) then
  raise exception 'FAIL 124f: hatırlatma Yöneticiye de gitti';
end if;

update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'DEVIR', beklenen_nakit_kurus = 0
 where id = v_vardiya;
insert into public.vardiyalar (personel_id, acilis_nakit_kurus, otomatik_acildi, acilis_at)
values (u_personel, 0, false, now() - interval '10 minutes');
perform public.run_vardiya_degisim_hatirlat();
select count(*) into v_n2 from public.notifications where tur = 'VARDIYA_DEGISIM' and profile_id = u_personel;
if v_n2 <> v_n then
  raise exception 'FAIL 124g: devirden sonra yine hatırlatma gitti';
end if;

update public.profiles
   set vardiya_bitis = ((now() at time zone 'Europe/Istanbul') - interval '5 minutes')::time
 where id = u_personel;
update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE' where kapanis_at is null;
insert into public.vardiyalar (personel_id, acilis_nakit_kurus, otomatik_acildi, acilis_at)
values (u_personel, 0, false, now() - interval '5 hours');
perform public.run_vardiya_degisim_hatirlat();
select count(*) into v_n from public.notifications where tur = 'VARDIYA_DEGISIM' and profile_id = u_personel;
if v_n <> v_n2 then
  raise exception 'FAIL 124h: 15 dk dolmadan hatırlatma gitti';
end if;

if has_function_privilege('authenticated', 'public.run_vardiya_degisim_hatirlat()', 'execute')
   or has_function_privilege('service_role', 'public.run_vardiya_degisim_hatirlat()', 'execute') then
  raise exception 'FAIL 124i: run_vardiya_degisim_hatirlat istemciye açık';
end if;
raise notice 'PASS 124: vardiya saatlerini yalnızca Yönetici yazar; bitişten 15 dk sonra bir kez, yalnızca o personele hatırlatma';

--  PASS 125-126 (086): Vardiya raporu — Yöneticinin vardiya ekranı.
update public.vardiyalar set kapanis_at = now(), kapanis_kaynak = 'ELLE' where kapanis_at is null;
insert into public.vardiyalar (personel_id, acilis_nakit_kurus, otomatik_acildi, acilis_at)
values (u_personel, 500, false, now() - interval '2 hours') returning id into v_vardiya;
select id into v_id2 from public.tarifeler where gecerli_bitis is null order by id limit 1;

insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi, vardiya_id,
                             kapatan_vardiya_id, giris_kaynak, cikis_kaynak, cikis_by)
values (gen_random_uuid(), 'ZZ125A', now() - interval '90 minutes', now() - interval '30 minutes',
        v_id2, 'KAPALI', 4000, 4000, 'NAKIT', v_vardiya, v_vardiya, 'MOBIL', 'MOBIL', u_personel)
returning id into v_bilet;
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, giris_kaynak)
values (gen_random_uuid(), 'ZZ125B', now() - interval '20 minutes', v_id2, 'ACIK', 'KAMERA')
returning id into v_bilet2;

insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by)
values ('BILET', v_bilet, 4000, 'NAKIT', v_vardiya, u_personel);
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by)
values ('BILET', null, 2500, 'KREDI_KARTI', v_vardiya, u_personel) returning id into v_id;
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, iptal_of, created_by)
values ('BILET', null, -2500, 'KREDI_KARTI', v_vardiya, v_id, u_personel);
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, durum, created_by)
values ('BILET', null, 1000, 'HAVALE', v_vardiya, 'ONAYLANDI', u_personel);
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id)
values ('BILET', null, 7777, 'NAKIT', null);

insert into public.audit_log (actor, action, tablo, row_id, detay, created_at)
values (u_personel, 'bilet_ucretsiz_cikis', 'biletler', v_bilet, null, now() - interval '40 minutes');
insert into public.audit_log (actor, action, tablo, row_id, detay, created_at)
values (u_personel, 'bilet_iptal', 'biletler', v_bilet2, null, now() - interval '3 hours');

perform pg_temp.login(u_personel);
begin
  perform public.vardiya_raporu(v_vardiya);
  raise exception 'FAIL 125a: Personel vardiya raporunu okudu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform * from public.vardiya_toplamlari(array[v_vardiya]);
  raise exception 'FAIL 125b: Personel vardiya toplamlarını okudu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.login(u_yonetici);
v_json := public.vardiya_raporu(v_vardiya);
if (v_json->'vardiya'->>'id')::uuid is distinct from v_vardiya then
  raise exception 'FAIL 125c: rapor başka vardiyayı döndü';
end if;
begin
  perform public.vardiya_raporu(gen_random_uuid());
  raise exception 'FAIL 125d: olmayan vardiya için rapor döndü';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
raise notice 'PASS 125: vardiya raporu ve toplamları yalnızca Yöneticiye açık';

v_json2 := v_json->'toplam';
if (v_json2->>'nakit')::int <> 4000 or (v_json2->>'kart')::int <> 0
   or (v_json2->>'havale')::int <> 1000 or (v_json2->>'toplam')::int <> 5000 then
  raise exception 'FAIL 126a: yönteme göre toplamlar yanlış: %', v_json2;
end if;
if (v_json2->>'toplam')::bigint <>
   (select sum(tutar_kurus) from public.tahsilatlar where vardiya_id = v_vardiya) then
  raise exception 'FAIL 126b: toplam tahsilatlarla tutmuyor';
end if;
if (v_json2->>'arac')::int <> 1 then
  raise exception 'FAIL 126c: kapanan araç sayısı 1 beklenirdi: %', v_json2->>'arac';
end if;
if jsonb_array_length(v_json->'biletler') <> 1
   or (v_json->'biletler'->0->>'id')::uuid <> v_bilet
   or v_json->'biletler'->0->>'plaka' <> 'ZZ125A' then
  raise exception 'FAIL 126d: bilet listesi kapatan_vardiya_id ile tutmuyor: %', v_json->'biletler';
end if;
if (v_json->'giris'->>'toplam')::int <>
   (select count(*) from public.biletler
     where giris_at >= now() - interval '2 hours' and giris_at <= now())
   or (v_json->'giris'->>'kamera')::int < 1 then
  raise exception 'FAIL 126e: pencere içindeki girişler yanlış: %', v_json->'giris';
end if;
if not exists (select 1 from jsonb_array_elements(v_json->'islemler') e
                where e->>'action' = 'bilet_ucretsiz_cikis'
                  and (e->>'row_id')::uuid = v_bilet and e->>'plaka' = 'ZZ125A') then
  raise exception 'FAIL 126f: pencere içindeki ücretsiz çıkış raporda yok';
end if;
if exists (select 1 from jsonb_array_elements(v_json->'islemler') e
            where e->>'action' = 'bilet_iptal' and (e->>'row_id')::uuid = v_bilet2) then
  raise exception 'FAIL 126g: vardiyadan önceki işlem rapora girdi';
end if;
if (v_json->>'iceride')::int <>
   (select count(*) from public.biletler where durum = 'ACIK') then
  raise exception 'FAIL 126h: açık vardiyada içeride kalan sayısı yanlış';
end if;
if (v_json->'onay'->>'adet')::int <>
   (select count(*) from public.tahsilatlar where vardiya_id = v_vardiya and durum = 'BEKLIYOR')
   or (v_json->'onay'->>'adet')::int < 1 then
  raise exception 'FAIL 126i: Onay bekleyen sayısı yanlış: %', v_json->'onay';
end if;
select * into v_rec from public.vardiya_toplamlari(array[v_vardiya]);
if not found or v_rec.toplam_kurus <> 5000 or v_rec.arac_sayisi <> 1 then
  raise exception 'FAIL 126j: liste toplamı raporla tutmuyor';
end if;
perform pg_temp.logout();
raise notice 'PASS 126: rapor toplamları tahsilatlarla, bilet listesi vardiyayla tutuyor';

--  PASS 127-128 (087): Günlük rapor — takvim günü, 00:00-24:00 İstanbul.
v_gun := (now() at time zone 'Europe/Istanbul')::date;
v_ts  := v_gun::timestamp at time zone 'Europe/Istanbul';      -- bugünün 00:00'ı

insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi, vardiya_id,
                             kapatan_vardiya_id, giris_kaynak, cikis_kaynak, cikis_by)
values (gen_random_uuid(), 'ZZ127A', now() - interval '50 minutes', now() - interval '1 minute',
        v_id2, 'KAPALI', 3000, 3000, 'NAKIT', v_vardiya, v_vardiya, 'MOBIL', 'MOBIL', u_personel)
returning id into v_bilet;
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by)
values ('BILET', v_bilet, 3000, 'NAKIT', v_vardiya, u_personel);
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi,
                             giris_kaynak, cikis_kaynak, cikis_by)
values (gen_random_uuid(), 'ZZ127B', v_ts - interval '3 hours', v_ts - interval '30 minutes',
        v_id2, 'KAPALI', 1500, 1500, 'NAKIT', 'MOBIL', 'MOBIL', u_personel)
returning id into v_bilet2;
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by, created_at)
values ('BILET', v_bilet2, 1500, 'NAKIT', null, u_personel, v_ts - interval '30 minutes');
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by, created_at)
values ('BILET', null, 2000, 'KREDI_KARTI', null, u_personel, v_ts - interval '7 days');

perform pg_temp.login(u_personel);
begin
  perform public.gun_raporu(v_gun);
  raise exception 'FAIL 127a: Personel günlük raporu okudu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform * from public.gun_toplamlari(v_gun, v_gun);
  raise exception 'FAIL 127b: Personel gün toplamlarını okudu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.login(u_yonetici);
v_ts2 := (((now() at time zone 'Europe/Istanbul') + interval '3 hours')::date - 1 + time '21:00')
         at time zone 'Europe/Istanbul';
v_json := public.gun_raporu(((now() at time zone 'Europe/Istanbul') + interval '3 hours')::date);
if v_json is null or v_json->'toplam' is null then
  raise exception 'FAIL 127c: Yönetici günlük raporu okuyamadı';
end if;
begin
  perform * from public.gun_toplamlari(v_gun, v_gun - 1);
  raise exception 'FAIL 127d: ters aralık kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform * from public.gun_toplamlari(v_gun - 62, v_gun);
  raise exception 'FAIL 127e: 63 günlük aralık kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
raise notice 'PASS 127: günlük rapor ve gün toplamları yalnızca Yöneticiye açık; aralık sınırlı';

v_json2 := v_json->'toplam';
select coalesce(sum(tutar_kurus), 0) into v_bigint
  from public.tahsilatlar
 where created_at >= v_ts2 and created_at < v_ts2 + interval '1 day'
   and durum <> 'REDDEDILDI';
if (v_json2->>'toplam')::bigint <> v_bigint then
  raise exception 'FAIL 128a: gün toplamı tahsilatlarla tutmuyor: % <> %', v_json2->>'toplam', v_bigint;
end if;
if (v_json2->>'nakit')::bigint + (v_json2->>'kart')::bigint + (v_json2->>'havale')::bigint
   <> (v_json2->>'toplam')::bigint then
  raise exception 'FAIL 128b: yönteme göre toplamlar toplamı vermiyor: %', v_json2;
end if;
if exists (select 1 from jsonb_array_elements(v_json->'biletler') e
            where (e->>'id')::uuid = v_bilet)
   is distinct from
   exists (select 1 from public.biletler
            where id = v_bilet and cikis_at >= v_ts2 and cikis_at < v_ts2 + interval '1 day') then
  raise exception 'FAIL 128c: bugün kapanan bilet 21:00 gününe göre listelenmedi';
end if;
if exists (select 1 from jsonb_array_elements(v_json->'biletler') e
            where (e->>'id')::uuid = v_bilet2)
   is distinct from
   exists (select 1 from public.biletler
            where id = v_bilet2 and cikis_at >= v_ts2 and cikis_at < v_ts2 + interval '1 day') then
  raise exception 'FAIL 128d: dün 23:30''da kapanan bilet 21:00 gününe göre listelenmedi';
end if;
if (v_json2->>'arac')::bigint <>
   (select count(*) from public.biletler
     where durum = 'KAPALI' and cikis_at >= v_ts2 and cikis_at < v_ts2 + interval '1 day') then
  raise exception 'FAIL 128e: günün araç sayısı yanlış: %', v_json2->>'arac';
end if;
if not exists (select 1 from jsonb_array_elements(v_json->'vardiyalar') e
                where (e->>'id')::uuid = v_vardiya
                  and (e->>'toplam')::bigint =
                      (select sum(tutar_kurus) from public.tahsilatlar where vardiya_id = v_vardiya)) then
  raise exception 'FAIL 128f: güne değen vardiya ya da toplamı raporda yok: %', v_json->'vardiyalar';
end if;
if (v_json->'onay'->>'adet')::bigint <>
   (select count(*) from public.tahsilatlar
     where durum = 'BEKLIYOR' and created_at >= v_ts2 and created_at < v_ts2 + interval '1 day') then
  raise exception 'FAIL 128g: Onay bekleyen sayısı yanlış: %', v_json->'onay';
end if;
select coalesce(sum(tutar_kurus), 0) into v_bigint
  from public.tahsilatlar
 where created_at >= v_ts and created_at < v_ts + interval '1 day';
select * into v_rec from public.gun_toplamlari(v_gun, v_gun);
if not found or v_rec.gun <> v_gun or v_rec.toplam_kurus <> v_bigint
   or v_rec.arac_sayisi <>
      (select count(*) from public.biletler
        where durum = 'KAPALI' and cikis_at >= v_ts and cikis_at < v_ts + interval '1 day') then
  raise exception 'FAIL 128h: gün toplamı takvim günüyle tutmuyor';
end if;
select coalesce(sum(tutar_kurus), 0) into v_bigint2
  from public.tahsilatlar
 where created_at >= v_ts - interval '7 days' and created_at < now() - interval '7 days';
if v_rec.onceki_kurus <> v_bigint2 or v_bigint2 < 2000 then
  raise exception 'FAIL 128i: geçen haftanın aynı saate kadarki toplamı yanlış: % <> %',
    v_rec.onceki_kurus, v_bigint2;
end if;
select * into v_rec from public.gun_toplamlari(v_gun - 1, v_gun - 1);
if v_rec.toplam_kurus <>
   (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
     where created_at >= v_ts - interval '1 day' and created_at < v_ts) then
  raise exception 'FAIL 128j: dünün toplamı tam günü kapsamıyor';
end if;
perform pg_temp.logout();
raise notice 'PASS 128: günlük rapor 21:00 günüyle (124), gün toplamları takvim günüyle tutuyor; geçen hafta aynı saate kadar';

--  PASS 129-131 (088): Fiş — giriş ve çıkış fişi basımları.
--  Açık bilet (fişi basılacak), borçlu kapalı bilet, ödenmiş kapalı bilet,
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, giris_kaynak)
values (gen_random_uuid(), 'ZZ129A', now() - interval '25 minutes', v_id2, 'ACIK', 'KAMERA')
returning id into v_bilet;
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, giris_kaynak, cikis_kaynak,
                             kapatan_vardiya_id)
values (gen_random_uuid(), 'ZZ129B', now() - interval '3 hours', now() - interval '10 minutes',
        v_id2, 'KAPALI', 4000, 0, 'KAMERA', 'KAMERA', v_vardiya)
returning id into v_bilet2;
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi, giris_kaynak,
                             cikis_kaynak, cikis_by, kapatan_vardiya_id)
values (gen_random_uuid(), 'ZZ129C', now() - interval '2 hours', now() - interval '5 minutes',
        v_id2, 'KAPALI', 3000, 3000, 'NAKIT', 'MOBIL', 'MOBIL', u_personel, v_vardiya)
returning id into v_id;
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi, giris_kaynak,
                             cikis_kaynak, cikis_by)
values (gen_random_uuid(), 'ZZ129D', now() - interval '5 days 2 hours', now() - interval '5 days',
        v_id2, 'KAPALI', 3000, 3000, 'NAKIT', 'MOBIL', 'MOBIL', u_personel)
returning id into v_islem;

perform pg_temp.login(u_pending);
begin
  perform public.fis_basildi(v_bilet, 'GIRIS', null);
  raise exception 'FAIL 129a: onaysız kullanıcı fiş bastı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
if (select count(*) from public.fis_basimlari) <> 0 then
  raise exception 'FAIL 129b: onaysız kullanıcı fiş kayıtlarını görüyor';
end if;
perform pg_temp.login(u_personel);
begin
  insert into public.fis_basimlari (bilet_id, tur) values (v_bilet, 'GIRIS');
  raise exception 'FAIL 129c: fiş kaydı doğrudan yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.fis_basildi(v_islem, 'CIKIS', null);
  raise exception 'FAIL 129d: Personel göremediği eski biletin fişini bastı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.login(u_yonetici);
if public.fis_basildi(v_islem, 'CIKIS', null) <> 1 then
  raise exception 'FAIL 129e: Yönetici eski biletin çıkış fişini basamadı';
end if;
perform pg_temp.login(u_personel);
if exists (select 1 from public.fis_basimlari where bilet_id = v_islem) then
  raise exception 'FAIL 129f: Personel göremediği biletin fiş kaydını görüyor';
end if;
raise notice 'PASS 129: fişi yalnızca bileti görebilen basar; kayıt yalnızca fonksiyonla yazılır';

if public.fis_basildi(v_bilet, 'GIRIS', 120) <> 1
   or public.fis_basildi(v_bilet, 'GIRIS', null) <> 2 then
  raise exception 'FAIL 130a: giriş fişi sıra numarası 1, 2 olmalıydı';
end if;
if (select count(*) from public.fis_basimlari where bilet_id = v_bilet and tahmin_dk = 120) <> 1
   or (select count(*) from public.fis_basimlari where bilet_id = v_bilet and tahmin_dk is null) <> 1 then
  raise exception 'FAIL 130b: tahmini kalış kaydedilmedi';
end if;
begin
  perform public.fis_basildi(v_bilet, 'CIKIS', null);
  raise exception 'FAIL 130c: açık bilete çıkış fişi basıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.fis_basildi(v_bilet2, 'CIKIS', null);
  raise exception 'FAIL 130d: borçlu bilete çıkış fişi basıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like 'Önce%' then
    raise exception 'FAIL 130e: borçlu çıkış fişinin sebebi yanlış: %', sqlerrm;
  end if;
end;
begin
  perform public.fis_basildi(v_id, 'GIRIS', null);
  raise exception 'FAIL 130f: kapanmış bilete giriş fişi basıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
if public.fis_basildi(v_id, 'CIKIS', null) <> 1 then
  raise exception 'FAIL 130g: ödenmiş biletin çıkış fişi basılamadı';
end if;
begin
  perform public.fis_basildi(v_bilet, 'BASKA', null);
  raise exception 'FAIL 130h: bilinmeyen fiş türü kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
if (select count(*) from public.fis_basimlari where bilet_id = v_bilet and basan = u_personel) <> 2 then
  raise exception 'FAIL 130i: basan kişi kaydedilmedi';
end if;
raise notice 'PASS 130: fiş basımları sıralı; çıkış fişi yalnızca borç kalmamış kapalı bilete';

select count(*), min(t.kurus) filter (where t.dakika = 120) into v_n, v_n2
  from public.fis_tahmini(v_bilet, array[60, 120]) t;
select giris_at into v_ts from public.biletler where id = v_bilet;
if v_n <> 2 or v_n2 is distinct from
   public.ucret_hesapla(v_ts, v_ts + interval '120 minutes', v_id2) then
  raise exception 'FAIL 131a: 2 saatlik tahmin tarifeyle tutmuyor: %', v_n2;
end if;
begin
  perform * from public.fis_tahmini(v_id, array[60]);
  raise exception 'FAIL 131b: kapanmış bilete tahmin verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform * from public.fis_tahmini(v_bilet, array[60, 120, 180, 240, 360, 480, 600]);
  raise exception 'FAIL 131c: 6''dan çok tahmin kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.login(u_pending);
begin
  perform * from public.fis_tahmini(v_bilet, array[60]);
  raise exception 'FAIL 131d: onaysız kullanıcı tahmin aldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
raise notice 'PASS 131: tahmini ücret sunucuda, tam tarifeyle; yalnızca açık bilet ve personel';

--  PASS 132-134 (089): Ödeyip sonra çıkan araç.
select o.tek_kapi_cikis_yoksay_dk, o.odeme_sonrasi_cikis_dk, o.gec_cikis_uyari_dk
  into v_n, v_n2, v_ucret
  from public.otopark_ayarlari o where o.id = 1;
v_ucret2 := greatest(v_n, v_ucret) + 10;
if v_ucret2 >= v_n2 then
  raise exception 'FAIL 132-: ayarlar test edilemez: çıkış %, pencere %, uyarı %', v_n, v_n2, v_ucret;
end if;

insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi, giris_kaynak,
                             cikis_kaynak, cikis_by)
select gen_random_uuid(), x.p, now() - interval '3 hours', now() - make_interval(mins => x.dk),
       v_id2, 'KAPALI', 3000, 3000, 'NAKIT', 'MOBIL', 'MOBIL', u_personel
  from (values ('AA1320', v_ucret2), ('BB1321', 2), ('CC1322', v_ucret2),
               ('DD1323', v_n2 + 10), ('EE1324', v_ucret2), ('FF1330', v_ucret2)) x(p, dk);

perform pg_temp.kamera();
v_json := public.kamera_tek_kapi('AA1320', gen_random_uuid(), now(), null, null, 'CIKTI');
if v_json ->> 'sebep' is distinct from 'ODENMIS_CIKIS'
   or (v_json ->> 'bilet_id')::uuid is distinct from
      (select id from public.biletler where plaka = 'AA1320' and durum = 'KAPALI') then
  raise exception 'FAIL 132a: ödeyip geç çıkan araç bilete bağlanmadı: %', v_json;
end if;
v_json2 := public.kamera_tek_kapi('AA1320', gen_random_uuid(), now() + interval '1 minute', null, null, null);
if v_json2 ->> 'sebep' is distinct from 'ODENMIS_CIKIS' then
  raise exception 'FAIL 132b: aynı çıkışın ikinci karesi yeniden değerlendirildi: %', v_json2;
end if;
v_json := public.kamera_tek_kapi('BB1321', gen_random_uuid(), now(), null, null, null);
if v_json ->> 'sebep' is distinct from 'ODENMIS_CIKIS' then
  raise exception 'FAIL 132c: ödeyip hemen çıkan araç bilete bağlanmadı: %', v_json;
end if;
v_json := public.kamera_tek_kapi('CC1322', gen_random_uuid(), now(), null, null, 'GIRDI');
if v_json ->> 'sebep' = 'ODENMIS_CIKIS'
   or not exists (select 1 from public.biletler where plaka = 'CC1322' and durum = 'ACIK') then
  raise exception 'FAIL 132d: köprü GIRDI dediği halde yeni giriş açılmadı: %', v_json;
end if;
v_json := public.kamera_tek_kapi('DD1323', gen_random_uuid(), now(), null, null, null);
if v_json ->> 'sebep' = 'ODENMIS_CIKIS' then
  raise exception 'FAIL 132e: pencereden sonra görülen araç ödenmiş bilete bağlandı';
end if;
v_json := public.kamera_tek_kapi('EE1324', gen_random_uuid(), now(), null, null, 'ICERIDE');
if v_json ->> 'sebep' is distinct from 'ODENMIS_ICERIDE'
   or exists (select 1 from public.istisnalar where plaka = 'EE1324') then
  raise exception 'FAIL 132f: ödemiş, arabasına giden araç kart açtı: %', v_json;
end if;
perform pg_temp.logout();
if (select count(*) from public.biletler where plaka in ('AA1320', 'BB1321') and durum = 'ACIK') <> 0 then
  raise exception 'FAIL 132g: ödenmiş araca yeni bilet açıldı';
end if;
if (select count(*) from public.audit_log a join public.biletler b on b.id = a.row_id
     where a.action = 'odeme_sonrasi_gec_cikis' and b.plaka = 'AA1320') <> 1
   or exists (select 1 from public.audit_log a join public.biletler b on b.id = a.row_id
               where a.action = 'odeme_sonrasi_gec_cikis' and b.plaka in ('BB1321', 'EE1324')) then
  raise exception 'FAIL 132h: Dikkat satırı yalnızca eşiği aşan çıkışa, bir kez yazılmalı';
end if;
if (select gecikme_dk from public.odenmis_kapi_cikislari k join public.biletler b on b.id = k.bilet_id
     where b.plaka = 'AA1320') is distinct from v_ucret2
   or exists (select 1 from public.odenmis_kapi_cikislari k join public.biletler b on b.id = k.bilet_id
               where b.plaka = 'EE1324') then
  raise exception 'FAIL 132i: çıkış kaydı yanlış (gecikme ya da içeride görülen araç)';
end if;
raise notice 'PASS 132: tek kapı — ödeyip sonra çıkan araç bilete bağlanır; geç çıkış Dikkat''e bir kez; GIRDI yeni giriş';

perform pg_temp.kamera();
v_id := public.kamera_cikis_bildir('FF1330', gen_random_uuid(), now(), null, null);
v_bilet := public.kamera_cikis_bildir('GG1339', gen_random_uuid(), now(), null, null);
perform pg_temp.logout();
if v_id is distinct from (select id from public.biletler where plaka = 'FF1330')
   or exists (select 1 from public.istisnalar where plaka = 'FF1330') then
  raise exception 'FAIL 133a: CIKIS kapısında ödenmiş bilet bulunmadı';
end if;
if (select count(*) from public.audit_log where action = 'odeme_sonrasi_gec_cikis' and row_id = v_id) <> 1 then
  raise exception 'FAIL 133b: CIKIS kapısında geç çıkış Dikkat''e yazılmadı';
end if;
if v_bilet is not null
   or not exists (select 1 from public.istisnalar where plaka = 'GG1339' and tur::text = 'ACIK_BILET_YOK') then
  raise exception 'FAIL 133c: bileti hiç olmayan araç eskisi gibi kayda düşmedi';
end if;
raise notice 'PASS 133: iki kapı — ödeyip sonra çıkan araç bilete bağlanır, biletsiz araç eskisi gibi';

if has_function_privilege('authenticated', 'public.odenmis_cikis(text, timestamptz, uuid, boolean)', 'execute')
   or has_function_privilege('anon', 'public.odenmis_cikis(text, timestamptz, uuid, boolean)', 'execute')
   or has_function_privilege('service_role', 'public.odenmis_cikis(text, timestamptz, uuid, boolean)', 'execute') then
  raise exception 'FAIL 134a: odenmis_cikis istemciye açık';
end if;
perform pg_temp.login(u_personel);
if exists (select 1 from public.odenmis_kapi_cikislari) then
  raise exception 'FAIL 134b: Personel ödenmiş çıkış kayıtlarını görüyor';
end if;
perform pg_temp.login(u_yonetici);
if not exists (select 1 from public.odenmis_kapi_cikislari where bilet_id = v_id) then
  raise exception 'FAIL 134c: Yönetici ödenmiş çıkış kaydını göremiyor';
end if;
perform pg_temp.logout();
raise notice 'PASS 134: ödenmiş çıkış yardımcısı kapalı; kayıtlar yalnızca Yöneticiye';

--  135-145  Köprü 1.4.7 + 090: geç okunan plaka biletlenir (28.11 teşhisi)
perform pg_temp.logout();
if to_regprocedure('public.plaka_harf_karisir(text, text)') is null
   or to_regprocedure('public.kamera_eski_bileti_kapat(uuid, timestamptz)') is null
   or to_regprocedure('public.kamera_giris_karti(text, timestamptz, uuid, jsonb, text)') is null
   or to_regprocedure('public.kamera_yeniden_giris(uuid, text, uuid, timestamptz, text, jsonb)') is null then
  raise exception 'FAIL 135: 090 çalıştırılmadı (yardımcı fonksiyonlar yok)';
end if;
update public.otopark_ayarlari
   set tek_kapi_giris_yoksay_dk = 2, tek_kapi_cikis_yoksay_dk = 5, kamera_gecikme_limiti_dk = 720
 where id = 1;
if exists (select 1 from public.biletler b,
                  unnest(array['ZZ135TA01', 'ZZ136AB01', 'ZZ137CD02', 'ZZ137EF03',
                               'ZZ138CO11', 'ZZ138CD11', 'ZZ138KA22', 'ZZ138XA22',
                               'ZZ138DA33', 'ZZ1380A33', 'ZZ138OA33', 'ZZ138CO44', 'ZZ138CD44',
                               'ZZ139KI01', 'ZZ139LM02', 'ZZ140LA01', 'ZZ140LA07', 'ZZ140NP03',
                               'ZZ140QR04', 'ZZ141GA01', 'ZZ141GB02', 'ZZ141GC03', 'ZZ141GD04',
                               'ZZ141GE05', 'ZZ141GF06', 'ZZ142EA01', 'ZZ143IG11', 'ZZ143JH22',
                               'ZZ144MF01', 'ZZ144NG02', 'ZZ141HK21', 'ZZ141HK27']) as p(plaka)
            where b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka)) then
  raise exception 'FAIL 135: fixture — ZZ135-144 plakalarından birine eşit ya da bir karakter yakın bilet var';
end if;

update public.istisnalar set cozuldu_at = now()
 where tur::text = 'OKUNAMADI' and yon = 'ORTAK' and cozuldu_at is null
   and kaynak_zaman > now() - interval '11 hours';
perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ135TA01', gen_random_uuid(), 'KAMERA', now() - interval '1 hour');
v_id := public.kamera_tahmin_cikis('ZZ135TA01', 1.00, gen_random_uuid(), now(),
                                   jsonb_build_object('hareket', 'CIKTI'));
v_id2 := public.kamera_tahmin_cikis('ZZ135TA01', null, gen_random_uuid(), now(),
                                    jsonb_build_object('hareket', 'CIKTI'));
perform pg_temp.logout();
if v_id is not null or v_id2 is not null
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK')
   or exists (select 1 from public.audit_log
               where action = 'kamera_tahmin_cikis' and row_id = v_bilet) then
  raise exception 'FAIL 135: çıkış tahmini bileti kapattı (% / %)', v_id, v_id2;
end if;
v_txt := 'public.kamera_tahmin_cikis(text, numeric, uuid, timestamptz, jsonb)';
if not has_function_privilege('service_role', v_txt, 'execute')
   or has_function_privilege('authenticated', v_txt, 'execute')
   or has_function_privilege('anon', v_txt, 'execute') then
  raise exception 'FAIL 135: kamera_tahmin_cikis yetkileri değişti (webhook çağırabilmeli)';
end if;

raise notice 'PASS 135: çıkış tahmini hiçbir bileti kapatmaz, güveni ne olursa olsun (090)';

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ136AB01', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
select public.kamera_tek_kapi('ZZ136AB01', gen_random_uuid(), now() - interval '3 hours',
                              null, null, 'ICERIDE') into v_json;
v_islem := gen_random_uuid();
select public.kamera_tek_kapi('ZZ136AB01', v_islem, now(), null, null, 'GIRDI') into v_json2;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ICERIDE_ACIK'
   or v_json2 ->> 'karar' is distinct from 'GIRIS'
   or v_json2 ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI' then
  raise exception 'FAIL 136a: eski bilet kapanıp yeni giriş açılmadı (% / %)', v_json, v_json2;
end if;
if not exists (select 1 from public.biletler b
                where b.id = v_bilet and b.durum = 'KAPALI' and b.cikis_kaynak::text = 'KAMERA'
                  and b.cikis_at = now() - interval '3 hours' and b.tahsil_kurus = 0
                  and b.odeme_yontemi is null
                  and b.ucret_kurus = public.bilet_ucreti(b, b.cikis_at)
                  and b.notlar like '%Kamera: çıkışı görülmedi%') then
  raise exception 'FAIL 136a: eski bilet son içeride görüldüğü saatte, ödemesiz ve notla kapanmadı';
end if;
if not exists (select 1 from public.biletler b
                where b.id = (v_json2 ->> 'bilet_id')::uuid and b.plaka = 'ZZ136AB01'
                  and b.durum = 'ACIK' and b.islem_id = v_islem and b.giris_at = now()
                  and b.notlar = 'Kamera: önceki bilet çıkışı görülmeden kapandı')
   or (select count(*) from public.biletler where plaka = 'ZZ136AB01' and durum = 'ACIK') <> 1 then
  raise exception 'FAIL 136a: yeni bilet açılmadı ya da işaretli değil';
end if;
if (select count(*) from public.audit_log
     where action = 'kamera_cikis_gorulmedi' and tablo = 'biletler' and row_id = v_bilet) <> 1 then
  raise exception 'FAIL 136a: kamera_cikis_gorulmedi denetim kaydı tek değil';
end if;
if not exists (select 1 from public.notifications
                where tur::text = 'KAMERA_HAREKET' and baslik = 'Çıkışı görülmedi'
                  and link = '/gise/bilet/' || v_bilet)
   or exists (select 1 from public.istisnalar where plaka = 'ZZ136AB01') then
  raise exception 'FAIL 136a: Yönetici bilgilenmedi ya da kart açıldı';
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ136AB01', v_islem, now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'TEKRAR'
   or v_json ->> 'bilet_id' is distinct from v_json2 ->> 'bilet_id'
   or (select count(*) from public.audit_log
        where action = 'kamera_cikis_gorulmedi' and row_id = v_bilet) <> 1 then
  raise exception 'FAIL 136b: tekrar gelen giriş aynı bileti döndürmedi (%)', v_json;
end if;

raise notice 'PASS 136: emin girişte eski açık bilet son içeride görüldüğü saatte kapanır, Yönetici bilgilenir, yeni bilet açılır (090)';

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ137CD02', gen_random_uuid(), 'KAMERA', now() - interval '6 hours');
select public.kamera_tek_kapi('ZZ137CD02', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI'
   or not exists (select 1 from public.biletler b
                   where b.id = v_bilet and b.durum = 'KAPALI'
                     and b.giris_at = now() - interval '6 hours' and b.cikis_at = b.giris_at
                     and b.ucret_kurus = public.bilet_ucreti(b, b.cikis_at)) then
  raise exception 'FAIL 137a: görülmeyen eski bilet kendi giriş saatinde kapanmadı (%)', v_json;
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ137EF03', gen_random_uuid(), 'KAMERA', now() - interval '4 hours');
perform pg_temp.logout();
update public.biletler set indirim_kurus = 100000000 where id = v_bilet;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ137EF03', v_islem, now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'ISTISNA' or v_json ->> 'sebep' is distinct from 'GIRIS_ACIK_BILET'
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK')
   or not exists (select 1 from public.istisnalar
                   where islem_id = v_islem and tur::text = 'GIRISTE_ACIK_BILET'
                     and aday_bilet_ids = array[v_bilet])
   or (select count(*) from public.biletler where plaka = 'ZZ137EF03') <> 1 then
  raise exception 'FAIL 137b: kapanamayan eski bilet eskisi gibi karta gitmedi (%)', v_json;
end if;

raise notice 'PASS 137: içeride görülmeyen eski bilet kendi giriş saatinde kapanır; kapanamayan eskisi gibi karta (090)';

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ138CO11', gen_random_uuid(), 'KAMERA', now() - interval '1 hour');
v_islem := gen_random_uuid();
select public.kamera_tek_kapi('ZZ138CD11', v_islem, now(), null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'CIKIS' or v_json ->> 'sebep' is distinct from 'BENZER_HARF'
   or (v_json ->> 'bilet_id')::uuid is distinct from v_bilet
   or not exists (select 1 from public.biletler
                   where id = v_bilet and durum = 'KAPALI' and cikis_kaynak::text = 'KAMERA'
                     and cikis_at = now() and tahsil_kurus = 0)
   or exists (select 1 from public.biletler where plaka = 'ZZ138CD11')
   or exists (select 1 from public.istisnalar where islem_id = v_islem) then
  raise exception 'FAIL 138a: O/D karışan çıkış benzer bileti kapatmadı (%)', v_json;
end if;
if (select count(*) from public.audit_log
     where action = 'kamera_benzer_harf' and row_id = v_bilet
       and detay ->> 'okunan' = 'ZZ138CD11' and detay ->> 'bilet_plaka' = 'ZZ138CO11') <> 1 then
  raise exception 'FAIL 138a: kamera_benzer_harf denetim kaydı yok ya da okunanı taşımıyor';
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ138KA22', gen_random_uuid(), 'KAMERA', now() - interval '1 hour');
select public.kamera_tek_kapi('ZZ138XA22', gen_random_uuid(), now(), null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'BENZER_ACIK'
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK') then
  raise exception 'FAIL 138b: karışmayan harf (K/X) bileti kapattı (%)', v_json;
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ138DA33', gen_random_uuid(), 'KAMERA', now() - interval '1 hour');
v_bilet2 := public.bilet_ac('ZZ1380A33', gen_random_uuid(), 'KAMERA', now() - interval '1 hour');
select public.kamera_tek_kapi('ZZ138OA33', gen_random_uuid(), now(), null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'BENZER_ACIK'
   or (select count(*) from public.biletler where id in (v_bilet, v_bilet2) and durum = 'ACIK') <> 2 then
  raise exception 'FAIL 138c: iki benzerden biri kapatıldı (%)', v_json;
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ138CO44', gen_random_uuid(), 'KAMERA', now() - interval '1 hour');
select public.kamera_tek_kapi('ZZ138CD44', gen_random_uuid(), now()) into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'BENZER_ACIK'
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK') then
  raise exception 'FAIL 138d: ipuçsuz benzer okuma bileti kapattı (%)', v_json;
end if;

if not (public.plaka_harf_karisir('ZZ138CO11', 'ZZ138CD11') and public.plaka_harf_karisir('AB0', 'ABO')
        and public.plaka_harf_karisir('34MA1', '34NA1') and public.plaka_harf_karisir('B1', '81')
        and public.plaka_harf_karisir('AI2', 'A12') and public.plaka_harf_karisir('S9', '59')
        and public.plaka_harf_karisir('Z9', '29') and public.plaka_harf_karisir('G7', '67'))
   or public.plaka_harf_karisir('ABC', 'ABX') is not false
   or public.plaka_harf_karisir('ABC', 'ABC') is not false
   or public.plaka_harf_karisir('ABC', 'ABCD') is not false
   or public.plaka_harf_karisir('OD1', 'DO1') is not false
   or public.plaka_harf_karisir(null, 'ABC') is not false then
  raise exception 'FAIL 138e: plaka_harf_karisir yanlış';
end if;

raise notice 'PASS 138: çıkışta sık karışan tek harf ve tek benzer bilet — bilet kapanır; başka her durum insana (090)';

update public.istisnalar set cozuldu_at = now()
 where tur::text = 'OKUNAMADI' and yon = 'ORTAK' and cozuldu_at is null
   and kaynak_zaman > now() - interval '11 hours';
v_islem := gen_random_uuid();
perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '2 hours', null, null,
                                jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ139KI01', gen_random_uuid(), now(), null,
                              jsonb_build_object('giris_islem_id', v_islem::text), 'ICERIDE') into v_json;
perform pg_temp.logout();
v_bilet := (v_json ->> 'bilet_id')::uuid;
if v_json ->> 'karar' is distinct from 'GIRIS' or v_json ->> 'sebep' is distinct from 'GIRIS_KARTI'
   or not exists (select 1 from public.biletler
                   where id = v_bilet and plaka = 'ZZ139KI01' and durum = 'ACIK'
                     and islem_id = v_islem and giris_at = now() - interval '2 hours'
                     and giris_kaynak::text = 'KAMERA' and notlar = 'Kamera: giriş kartından açıldı') then
  raise exception 'FAIL 139a: giriş kartından bilet açılmadı (%)', v_json;
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_at is not null and cozuldu_by is null
                  and plaka = 'ZZ139KI01' and cozum_notu like 'Kamera: plaka içeride okundu%') then
  raise exception 'FAIL 139a: giriş kartı sistemce çözülmedi';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '115 minutes', null, null,
                                jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ139KI01', gen_random_uuid(), now(), null,
                              jsonb_build_object('giris_islem_id', v_islem::text), 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ICERIDE_ACIK'
   or not exists (select 1 from public.istisnalar
                   where id = v_id and cozuldu_at is not null and cozuldu_by is null
                     and cozum_notu like 'Kamera: aynı araç içeride okundu, bileti var%')
   or (select count(*) from public.biletler where plaka = 'ZZ139KI01') <> 1
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK') then
  raise exception 'FAIL 139b: bileti olan aracın giriş kartı çözülmedi ya da bilet değişti (%)', v_json;
end if;

perform pg_temp.kamera();
v_bilet2 := public.bilet_ac('ZZ139LM02', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
perform public.kamera_tek_kapi('ZZ139LM02', gen_random_uuid(), now() - interval '4 hours',
                               null, null, 'ICERIDE');
v_islem := gen_random_uuid();
v_id := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '1 hour', null, null,
                                jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ139LM02', gen_random_uuid(), now(), null,
                              jsonb_build_object('giris_islem_id', v_islem::text), 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' or v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI'
   or not exists (select 1 from public.biletler b
                   where b.id = v_bilet2 and b.durum = 'KAPALI' and b.cikis_kaynak::text = 'KAMERA'
                     and b.cikis_at = now() - interval '4 hours' and b.tahsil_kurus = 0
                     and b.notlar like 'Kamera: çıkışı görülmedi%')
   or not exists (select 1 from public.biletler b
                   where b.id = (v_json ->> 'bilet_id')::uuid and b.durum = 'ACIK'
                     and b.islem_id = v_islem and b.giris_at = now() - interval '1 hour'
                     and b.iceride_goruldu_at = now()
                     and b.notlar = 'Kamera: önceki bilet çıkışı görülmeden kapandı')
   or not exists (select 1 from public.istisnalar
                   where id = v_id and cozuldu_at is not null and cozuldu_by is null
                     and plaka = 'ZZ139LM02' and cozum_notu like 'Kamera: plaka içeride okundu%')
   or not exists (select 1 from public.notifications
                   where tur::text = 'KAMERA_HAREKET' and baslik = 'Çıkışı görülmedi'
                     and link = '/gise/bilet/' || v_bilet2) then
  raise exception 'FAIL 139c: giriş kartıyla dönen aracın eski bileti kapanıp yenisi açılmadı (%)', v_json;
end if;

raise notice 'PASS 139: giriş kartının kimliğiyle içeride okunan plaka kartın saatinden bilet açar, kart çözülür; eski açık bilet varsa F2 kartın saatiyle (090)';

update public.istisnalar set cozuldu_at = now()
 where tur::text = 'OKUNAMADI' and yon = 'ORTAK' and cozuldu_at is null
   and kaynak_zaman > now() - interval '11 hours';
perform pg_temp.kamera();
v_bilet2 := public.bilet_ac('ZZ140LA01', gen_random_uuid(), 'KAMERA', now() - interval '1 hour');
v_islem := gen_random_uuid();
v_id := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '40 minutes', null, null,
                                jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ140LA07', gen_random_uuid(), now(), null,
                              jsonb_build_object('giris_islem_id', v_islem::text), 'CIKTI') into v_json;
perform pg_temp.logout();
v_bilet := (v_json ->> 'bilet_id')::uuid;
if v_json ->> 'karar' is distinct from 'CIKIS' or v_json ->> 'sebep' is distinct from 'GIRIS_KARTI'
   or not exists (select 1 from public.biletler b
                   where b.id = v_bilet and b.plaka = 'ZZ140LA07' and b.islem_id = v_islem
                     and b.giris_at = now() - interval '40 minutes' and b.durum = 'KAPALI'
                     and b.cikis_kaynak::text = 'KAMERA' and b.cikis_at = now()
                     and b.tahsil_kurus = 0 and b.ucret_kurus = public.bilet_ucreti(b, b.cikis_at)) then
  raise exception 'FAIL 140: giriş kartlı çıkış bileti açıp kapatmadı (%)', v_json;
end if;
if not exists (select 1 from public.biletler where id = v_bilet2 and durum = 'ACIK')
   or not exists (select 1 from public.istisnalar
                   where id = v_id and cozuldu_at is not null and cozuldu_by is null
                     and plaka = 'ZZ140LA07' and cozum_notu like 'Kamera: plaka çıkışta okundu%')
   or exists (select 1 from public.istisnalar where plaka = 'ZZ140LA07' and id <> v_id) then
  raise exception 'FAIL 140: benzer bilet değişti, kart çözülmedi ya da ikinci kart yazıldı';
end if;

perform pg_temp.kamera();
v_bilet2 := public.bilet_ac('ZZ140NP03', gen_random_uuid(), 'KAMERA', now() - interval '8 hours');
v_islem := gen_random_uuid();
v_id := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '50 minutes', null, null,
                                jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ140NP03', gen_random_uuid(), now(), null,
                              jsonb_build_object('giris_islem_id', v_islem::text), 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'CIKIS' or v_json ->> 'sebep' is distinct from 'GIRIS_KARTI'
   or not exists (select 1 from public.biletler b
                   where b.id = v_bilet2 and b.durum = 'KAPALI' and b.cikis_at = b.giris_at
                     and b.notlar like 'Kamera: çıkışı görülmedi%')
   or not exists (select 1 from public.biletler b
                   where b.id = (v_json ->> 'bilet_id')::uuid and b.islem_id = v_islem
                     and b.giris_at = now() - interval '50 minutes' and b.durum = 'KAPALI'
                     and b.cikis_at = now() and b.ucret_kurus = public.bilet_ucreti(b, b.cikis_at))
   or not exists (select 1 from public.istisnalar
                   where id = v_id and cozuldu_at is not null
                     and cozum_notu like 'Kamera: plaka çıkışta okundu%') then
  raise exception 'FAIL 140b: eski bilet kapanıp karttan açılan bilet çıkışta kapanmadı (%)', v_json;
end if;

perform pg_temp.kamera();
v_bilet2 := public.bilet_ac('ZZ140QR04', gen_random_uuid(), 'KAMERA', now() - interval '40 minutes');
v_islem := gen_random_uuid();
v_id := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '35 minutes', null, null,
                                jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ140QR04', gen_random_uuid(), now(), null,
                              jsonb_build_object('giris_islem_id', v_islem::text), 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ACIK_BILET'
   or (v_json ->> 'bilet_id')::uuid is distinct from v_bilet2
   or (select count(*) from public.biletler where plaka = 'ZZ140QR04') <> 1
   or not exists (select 1 from public.istisnalar
                   where id = v_id and cozuldu_at is not null
                     and cozum_notu like 'Kamera: aynı araç çıktı, bileti var%') then
  raise exception 'FAIL 140c: aynı ziyaretin kartı çözülmedi ya da ikinci bilet açıldı (%)', v_json;
end if;

raise notice 'PASS 140: giriş kartının kimliğiyle çıkışta okunan plaka bileti kartın saatinden açıp kapatır; eski açık bilet varsa önce o kapanır (090)';

update public.istisnalar set cozuldu_at = now()
 where tur::text = 'OKUNAMADI' and yon = 'ORTAK' and cozuldu_at is null
   and kaynak_zaman > now() - interval '11 hours';
perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '3 hours', 'ZZ141GA01', 0.62,
                                jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ141GA01', gen_random_uuid(), now(), null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'GIRIS_KARTI'
   or not exists (select 1 from public.biletler
                   where id = (v_json ->> 'bilet_id')::uuid and giris_at = now() - interval '3 hours'
                     and durum = 'KAPALI')
   or not exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 141a: tahmini aynı kart çıkışta bilete dönmedi (%)', v_json;
end if;

perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '1 hour', 'ZZ141GB02', 0.55, null);
select public.kamera_tek_kapi('ZZ141GB02', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'GIRIS_KARTI'
   or not exists (select 1 from public.biletler
                   where id = (v_json ->> 'bilet_id')::uuid and giris_at = now() - interval '1 hour'
                     and durum = 'ACIK')
   or not exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 141b: tahmini aynı kart içeride bilete dönmedi (%)', v_json;
end if;

perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '2 hours', 'ZZ141GC03', 0.5,
                                jsonb_build_object('hareket', 'GIRDI'));
v_id2 := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '1 hour', 'ZZ141GC03', 0.5,
                                 jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ141GC03', gen_random_uuid(), now(), null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'CIKIS_BILETSIZ'
   or exists (select 1 from public.istisnalar where id in (v_id, v_id2) and cozuldu_at is not null)
   or exists (select 1 from public.biletler where plaka = 'ZZ141GC03') then
  raise exception 'FAIL 141c: iki eşleşen karttan biri bağlandı (%)', v_json;
end if;

perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '1 hour', 'ZZ141GD04', 0.5,
                                jsonb_build_object('hareket', 'CIKTI'));
v_id2 := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '11 hours', 'ZZ141GE05', 0.5,
                                 jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ141GD04', gen_random_uuid(), now(), null, null, 'CIKTI') into v_json;
select public.kamera_tek_kapi('ZZ141GE05', gen_random_uuid(), now(), null, null, 'CIKTI') into v_json2;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'CIKIS_BILETSIZ' or v_json2 ->> 'sebep' is distinct from 'CIKIS_BILETSIZ'
   or exists (select 1 from public.istisnalar where id in (v_id, v_id2) and cozuldu_at is not null) then
  raise exception 'FAIL 141d: çıkış kartı ya da 10 saatten eski kart bağlandı (% / %)', v_json, v_json2;
end if;

perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '1 hour', 'ZZ141GF06', 0.5,
                                jsonb_build_object('hareket', 'GIRDI'));
perform pg_temp.logout();
update public.istisnalar set plaka = 'ZZ141XX99' where id = v_id;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ141GF06', gen_random_uuid(), now(), null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'CIKIS_BILETSIZ'
   or exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 141e: başka plakalı kart tahminiyle bağlandı (%)', v_json;
end if;

perform pg_temp.kamera();
v_bilet2 := public.bilet_ac('ZZ141HK27', gen_random_uuid(), 'KAMERA', now() - interval '2 hours');
v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '1 hour', 'ZZ141HK21', 0.5,
                                jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ141HK21', gen_random_uuid(), now(), null, null, 'CIKTI') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'BENZER_ACIK'
   or exists (select 1 from public.biletler where plaka = 'ZZ141HK21')
   or not exists (select 1 from public.biletler where id = v_bilet2 and durum = 'ACIK')
   or exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 141f: tahmin bağı benzer aramasından önce çalıştı (%)', v_json;
end if;

raise notice 'PASS 141: tahmini birebir aynı tek giriş kartı (10 saat) çıkışta ve içeride bilete döner; iki eşleşen, ÇIKTI ipuçlu, eski kart ve benzer açık bilet varken bağlanmaz (090)';

update public.istisnalar set cozuldu_at = now()
 where tur::text = 'OKUNAMADI' and yon = 'ORTAK' and cozuldu_at is null
   and kaynak_zaman > now() - interval '11 hours';
perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '2 minutes', null, null,
                                jsonb_build_object('hareket', 'GIRDI'));
v_islem := gen_random_uuid();
v_id2 := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '10 minutes', 'ZZ142EA0I', 0.4,
                                 jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ142EA01', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'GIRIS_KARTI'
   or not exists (select 1 from public.biletler
                   where id = (v_json ->> 'bilet_id')::uuid and islem_id = v_islem
                     and giris_at = now() - interval '10 minutes')
   or not exists (select 1 from public.istisnalar where id = v_id2 and cozuldu_at is not null)
   or exists (select 1 from public.istisnalar
               where id = v_id and (cozuldu_at is not null or plaka is not null)) then
  raise exception 'FAIL 142: bir karakter uzak tahminli kart, daha yeni boş karttan önce seçilmedi (%)', v_json;
end if;

raise notice 'PASS 142: içeride okunan plaka önce tahmini benzeyen giriş kartını seçer, sonra boşu (090)';

update public.istisnalar set cozuldu_at = now()
 where tur::text = 'OKUNAMADI' and yon = 'ORTAK' and cozuldu_at is null
   and kaynak_zaman > now() - interval '11 hours';
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ143IG11', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
v_bilet := (v_json ->> 'bilet_id')::uuid;
if v_json ->> 'karar' is distinct from 'GIRIS' or v_json ->> 'sebep' is distinct from 'ICERIDE_GORULDU'
   or not exists (select 1 from public.biletler
                   where id = v_bilet and plaka = 'ZZ143IG11' and durum = 'ACIK' and giris_at = now()
                     and notlar = 'Kamera: girişi görülmedi, içeride görüldü')
   or exists (select 1 from public.istisnalar where plaka = 'ZZ143IG11') then
  raise exception 'FAIL 143a: içeride görülen biletsiz araca bilet açılmadı (%)', v_json;
end if;
if not exists (select 1 from public.notifications
                where tur::text = 'KAMERA_HAREKET' and baslik = 'Girişi görülmedi'
                  and link = '/gise/bilet/' || v_bilet) then
  raise exception 'FAIL 143a: Yönetici bilgilenmedi';
end if;

v_id := public.istisna_yaz('ICERIDE_BILETSIZ', 'ORTAK', 'ZZ143JH22', 'KAMERA', gen_random_uuid(),
                           null, null, now() - interval '1 hour');
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ143JH22', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ICERIDE_GORULDU'
   or not exists (select 1 from public.biletler
                   where id = (v_json ->> 'bilet_id')::uuid and plaka = 'ZZ143JH22'
                     and giris_at = now() - interval '1 hour')
   or not exists (select 1 from public.istisnalar
                   where id = v_id and cozuldu_at is not null and cozuldu_by is null
                     and cozum_notu like 'Kamera: içeride yeniden görüldü%') then
  raise exception 'FAIL 143b: eski kartın saatinden bilet açılmadı ya da kart çözülmedi (%)', v_json;
end if;

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ143IG11', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ICERIDE_ACIK'
   or (select count(*) from public.biletler where plaka = 'ZZ143IG11') <> 1 then
  raise exception 'FAIL 143c: bileti olan araç yeniden görülünce ikinci bilet açıldı (%)', v_json;
end if;

raise notice 'PASS 143: içeride görülen biletsiz araca işaretli bilet açılır (eski kart varsa onun saatinden), Yönetici bilgilenir (090)';

update public.istisnalar set cozuldu_at = now()
 where tur::text = 'OKUNAMADI' and yon = 'ORTAK' and cozuldu_at is null
   and kaynak_zaman > now() - interval '11 hours';
v_islem := gen_random_uuid();
perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '20 minutes', null, null,
                                jsonb_build_object('hareket', 'GIRDI'));
v_id2 := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now(), null, null,
                                 jsonb_build_object('hareket', 'CIKTI', 'giris_islem_id', v_islem::text));
perform pg_temp.logout();
if v_id2 is null
   or not exists (select 1 from public.istisnalar
                   where id = v_id and cozuldu_at is not null and cozuldu_by is null
                     and cozum_notu = 'Kamera: aynı araç çıktı, plaka okunamadı')
   or not exists (select 1 from public.istisnalar where id = v_id2 and cozuldu_at is null) then
  raise exception 'FAIL 144a: kısa ziyaretin giriş kartı çözülmedi ya da çıkış kartı yazılmadı';
end if;

perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now(), null, null,
                                jsonb_build_object('hareket', 'CIKTI', 'giris_islem_id', 'bozuk'));
select public.kamera_tek_kapi('ZZ144MF01', gen_random_uuid(), now(), null,
                              jsonb_build_object('giris_islem_id', 'bozuk'), 'ICERIDE') into v_json;
select public.kamera_tek_kapi('ZZ144NG02', gen_random_uuid(), now(), null,
                              jsonb_build_object('giris_islem_id', 42), 'CIKTI') into v_json2;
perform pg_temp.logout();
if v_id is null or v_json ->> 'sebep' is distinct from 'ICERIDE_GORULDU'
   or v_json2 ->> 'sebep' is distinct from 'CIKIS_BILETSIZ' then
  raise exception 'FAIL 144b: bozuk giris_islem_id yanlış işlendi (% / % / %)', v_id, v_json, v_json2;
end if;

raise notice 'PASS 144: kısa ziyaretin çıkış kartı giriş kartını çözer; bozuk kimlik yok sayılır (090)';

foreach v_txt in array array['public.kamera_eski_bileti_kapat(uuid, timestamptz)',
                             'public.plaka_harf_karisir(text, text)',
                             'public.kamera_giris_karti(text, timestamptz, uuid, jsonb, text)',
                             'public.kamera_yeniden_giris(uuid, text, uuid, timestamptz, text, jsonb)'] loop
  if has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 145: % bir role açık', v_txt;
  end if;
end loop;
foreach v_txt in array array['kamera_tek_kapi', 'kamera_okunamadi', 'kamera_tahmin_cikis'] loop
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = v_txt) <> 1 then
    raise exception 'FAIL 145: % tek imzayla durmuyor', v_txt;
  end if;
end loop;

raise notice 'PASS 145: 090 yardımcıları kimseye açık değil; kamera fonksiyonlarının tek imzası var';

update public.profiles set rol = 'YONETICI', durum = 'ACTIVE' where id = u_yonetici;
update public.profiles set rol = 'PERSONEL', durum = 'ACTIVE' where id in (u_personel, u_personel2);
if to_regprocedure('public.personel_ad_degistir(uuid, text)') is null then
  raise exception 'FAIL 146: personel_ad_degistir yok (092 çalıştırılmadı)';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.personel_ad_degistir(u_personel2, 'Personel Değiştirdi');
  raise exception 'FAIL 146a: Personel başkasının ismini değiştirdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.login(u_pending);
begin
  perform public.personel_ad_degistir(u_personel2, 'Bekleyen Değiştirdi');
  raise exception 'FAIL 146a: onay bekleyen kullanıcı isim değiştirdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.profiles where id = u_personel2 and ad_soyad like '%Değiştirdi') then
  raise exception 'FAIL 146a: reddedilen isim yazıldı';
end if;

perform pg_temp.login(u_yonetici);
foreach v_txt3 in array array['', '   ', 'A', repeat('x', 81)] loop
  begin
    perform public.personel_ad_degistir(u_personel2, v_txt3);
    raise exception 'FAIL 146b: geçersiz isim kabul edildi: "%"', v_txt3;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
  end;
end loop;
begin
  perform public.personel_ad_degistir(gen_random_uuid(), 'Kimse Yok');
  raise exception 'FAIL 146c: bilinmeyen kişi için hata yok';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

select ad_soyad into v_txt from public.profiles where id = u_personel2;
perform public.personel_ad_degistir(u_personel2, '  Ali   Veli  ');
perform pg_temp.logout();
if not exists (select 1 from public.profiles where id = u_personel2 and ad_soyad = 'Ali Veli') then
  raise exception 'FAIL 146d: isim kırpılıp yazılmadı (%)',
    (select ad_soyad from public.profiles where id = u_personel2);
end if;
if not exists (select 1 from public.audit_log
                where action = 'personel_ad_degistir' and tablo = 'profiles'
                  and row_id = u_personel2 and actor = u_yonetici
                  and detay ->> 'eski' = v_txt and detay ->> 'yeni' = 'Ali Veli') then
  raise exception 'FAIL 146e: isim değişikliği audit''e yazılmadı';
end if;

if has_function_privilege('anon', 'public.personel_ad_degistir(uuid, text)', 'execute')
   or has_function_privilege('service_role', 'public.personel_ad_degistir(uuid, text)', 'execute')
   or not has_function_privilege('authenticated', 'public.personel_ad_degistir(uuid, text)', 'execute') then
  raise exception 'FAIL 146f: personel_ad_degistir yalnızca authenticated''a açık olmalı';
end if;

raise notice 'PASS 146: ismi yalnızca Yönetici değiştirir; kırpılır, 2–80 karakter; audit''e yazılır (092)';

perform pg_temp.logout();

--  147  Ticari araç ücreti tarifede (093)
select * into v_tr from public.tarifeler where gecerli_bitis is null;
perform pg_temp.login(u_personel);
begin
  perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
    v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
    v_tr.yikama_kurus, 10000);
  raise exception 'FAIL 147a: Personel ticari araç ücretini değiştirebildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yönetici%' then
    raise exception 'FAIL 147a: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
begin
  perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
    v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
    v_tr.yikama_kurus, 0);
  raise exception 'FAIL 147c: sıfır ticari araç ücreti kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Büyük araç ücreti%' then                   -- 107: "Büyük araç"
    raise exception 'FAIL 147c: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
  15000, 10000);
perform pg_temp.logout();
if (select ticari_kurus from public.tarifeler where gecerli_bitis is null) is distinct from 10000
   or (select yikama_kurus from public.tarifeler where gecerli_bitis is null) is distinct from 15000 then
  raise exception 'FAIL 147b: Yönetici ticari araç ücretini kaydedemedi';
end if;

raise notice 'PASS 147: ticari araç ücretini yalnızca Yönetici tarifeye girer; sıfır reddedilir';

--  148  Bilete ticari araç ekle / kaldır (093 bilet_ticari)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ147TC1', gen_random_uuid());
v_ucret2 := public.bilet_ucret_onizle(v_bilet);           -- ticarisiz
v_n := public.bilet_ticari(v_bilet, true);
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_n is distinct from 10000
   or not exists (select 1 from public.biletler
                   where id = v_bilet and ticari_kurus = 10000 and ticari_at is not null) then
  raise exception 'FAIL 148a: ticari araç bilete eklenmedi (%)', v_n;
end if;
if v_ucret is distinct from v_ucret2 + 10000 then
  raise exception 'FAIL 148c: önizleme otopark + ticari değil (% / %)', v_ucret, v_ucret2;
end if;

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
  15000, 12000);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
v_n := public.bilet_ticari(v_bilet, true);
perform pg_temp.logout();
if v_n is distinct from 10000
   or (select ticari_kurus from public.biletler where id = v_bilet) is distinct from 10000 then
  raise exception 'FAIL 148b: tarife değişince biletteki ticari fiyatı değişti (%)', v_n;
end if;

perform pg_temp.login(u_personel);
v_n := public.bilet_ticari(v_bilet, false);
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_n is not null or v_ucret is distinct from v_ucret2
   or exists (select 1 from public.biletler
               where id = v_bilet and (ticari_kurus is not null or ticari_at is not null)) then
  raise exception 'FAIL 148d: ticari araç kaldırılamadı (% / %)', v_n, v_ucret;
end if;

perform pg_temp.login(u_personel);
v_n := public.bilet_ticari(v_bilet, true);
perform pg_temp.logout();
if v_n is distinct from 12000 then
  raise exception 'FAIL 148e: yeniden eklenen ticari o anki tarife fiyatını almadı (%)', v_n;
end if;
update public.biletler set indirim_kurus = v_ucret2 + 1 where id = v_bilet;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_ticari(v_bilet, false);
  raise exception 'FAIL 148e: puan ücretten fazlayken ticari kaldırıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%puan%' then
    raise exception 'FAIL 148e: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();
update public.biletler set indirim_kurus = 0 where id = v_bilet;

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
  15000, null);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ147TC2', gen_random_uuid());
begin
  perform public.bilet_ticari(v_bilet2, true);
  raise exception 'FAIL 148f: tarifede fiyat yokken ticari eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%tarifede tanımlı değil%' then
    raise exception 'FAIL 148f: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_pending);
begin
  perform public.bilet_ticari(v_bilet2, true);
  raise exception 'FAIL 148g: onaysız kullanıcı ticari ekledi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
  15000, 10000);
perform pg_temp.logout();

perform pg_temp.login(u_personel);
select b.ucret_kurus into v_n from public.bilet_kapat(v_bilet, 'NAKIT') b;
begin
  perform public.bilet_ticari(v_bilet, false);
  raise exception 'FAIL 148h: kapanmış biletin ticari ücreti değişti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%açık değil%' then
    raise exception 'FAIL 148h: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();

raise notice 'PASS 148: ticari eklenir/kaldırılır, fiyatı kilitlenir, önizleme ekler; puan, fiyatsız tarife, kapanmış bilet ve onaysız kullanıcı reddedilir';

--  149  Ticari araç ücretinin para yolları (093 bilet_ucreti)
--  (a) bilet_kapat: otopark + ticari + yıkama, tahsilat aynı.
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ149TC1', gen_random_uuid());
v_ucret2 := public.bilet_ucret_onizle(v_bilet);
perform public.bilet_ticari(v_bilet, true);
perform public.bilet_yikama(v_bilet, true);
select b.ucret_kurus into v_n from public.bilet_kapat(v_bilet, 'NAKIT') b;
perform pg_temp.logout();
if v_n is distinct from v_ucret2 + 10000 + 15000
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet) is distinct from v_n then
  raise exception 'FAIL 149a: bilet_kapat ticari + yıkamayı almadı (% / %)', v_n, v_ucret2;
end if;

insert into public.abonmanlar (plaka, baslangic, bitis, ucret_kurus)
values ('ZZ149AB1', (now() at time zone 'Europe/Istanbul')::date - 1,
        (now() at time zone 'Europe/Istanbul')::date + 30, 100000);
perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ149AB1', gen_random_uuid());
begin
  perform public.bilet_ticari(v_bilet2, true);
  raise exception 'FAIL 149b: abonmanlı araca ticari ücret eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Abonman%' then
    raise exception 'FAIL 149b: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform public.bilet_yikama(v_bilet2, true);
v_ucret := public.bilet_ucret_onizle(v_bilet2);
perform pg_temp.logout();
if v_ucret is distinct from 15000 then
  raise exception 'FAIL 149b: abonmanlı aracın ücreti yalnızca yıkama değil (%)', v_ucret;
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ149AN1', gen_random_uuid());
perform public.bilet_ticari(v_bilet, true);
perform pg_temp.login(u_yonetici);
perform public.bilet_anlasma(v_bilet, 60000, 72);
perform pg_temp.login(u_personel);
v_ucret := public.bilet_ucret_onizle(v_bilet);
v_bilet2 := public.bilet_ac('ZZ149AN2', gen_random_uuid());
perform pg_temp.login(u_yonetici);
perform public.bilet_anlasma(v_bilet2, 60000, 72);
perform pg_temp.login(u_personel);
begin
  perform public.bilet_ticari(v_bilet2, true);
  raise exception 'FAIL 149c: anlaşmalı bilete ticari eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Anlaşmalı%' then
    raise exception 'FAIL 149c: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();
if v_ucret is distinct from 60000 then
  raise exception 'FAIL 149c: anlaşma fiyatına ticari eklendi (%)', v_ucret;
end if;

perform pg_temp.kamera();
v_id := public.bilet_ac('ZZ149KM1', gen_random_uuid(), 'KAMERA', now() - interval '40 minutes');
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.bilet_ticari(v_id, true);
perform pg_temp.logout();
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ149KM1', gen_random_uuid(), now());
perform pg_temp.logout();
if not exists (select 1 from public.biletler b
                where b.id = v_id and b.durum = 'KAPALI' and b.tahsil_kurus = 0
                  and b.ucret_kurus = public.ucret_hesapla(b.giris_at, b.cikis_at, b.tarife_id) + 10000) then
  raise exception 'FAIL 149d: kamera ticari bileti ticarisiz kapattı';
end if;

select * into v_bt from public.biletler where id = v_id;
v_bt.asim_karar := 'TAM';
v_bt.ticari_kurus := 10000;
v_bt.yikama_kurus := null;
if public.bilet_ucreti(v_bt, v_bt.giris_at + interval '30 hours')
   is distinct from public.ucret_hesapla(v_bt.giris_at, v_bt.giris_at + interval '30 hours', v_bt.tarife_id) + 10000 then
  raise exception 'FAIL 149e: süre aşımı tam ücretine ticari eklenmedi';
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ149UC1', gen_random_uuid());
perform public.bilet_ticari(v_bilet, true);
perform public.bilet_ucretsiz_cikis(v_bilet, 'DIGER', 'Deneme ticari');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'KAPALI' and ucret_kurus = 0 and ucret_degistirildi)
   or exists (select 1 from public.tahsilatlar where bilet_id = v_bilet) then
  raise exception 'FAIL 149f: ücretsiz çıkış ticariyi sıfırlamadı';
end if;

raise notice 'PASS 149: ticari ücret tahsilata, kamera borcuna ve tam ücrete eklenir; ücretsiz çıkış sıfırlar; abonmanda ve anlaşmada alınmaz';

--  150  bilet_ticari yetkileri (093)
if not has_function_privilege('authenticated', 'public.bilet_ticari(uuid, boolean)', 'execute')
   or has_function_privilege('anon', 'public.bilet_ticari(uuid, boolean)', 'execute')
   or has_function_privilege('service_role', 'public.bilet_ticari(uuid, boolean)', 'execute') then
  raise exception 'FAIL 150: bilet_ticari yalnızca authenticated''a açık olmalı';
end if;
if has_function_privilege('authenticated', 'public.bilet_ucreti(public.biletler, timestamptz)', 'execute') then
  raise exception 'FAIL 150: bilet_ucreti istemciye açılmış';
end if;

raise notice 'PASS 150: bilet_ticari yalnızca giriş yapmış kullanıcıya açık; iç fiyat kapalı';

--  151  Giriş fişi: Belirsiz (094 giris_fisi_bas)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ151GF1', gen_random_uuid());
select * into v_rec from public.giris_fisi_bas(v_bilet, 'BELIRSIZ', null, null, null, true, true, false, null);
perform pg_temp.logout();
if v_rec.basim is distinct from 1 or v_rec.ayni or v_rec.pesin_kurus is not null then
  raise exception 'FAIL 151a: ilk Belirsiz basım yanlış (% / % / %)', v_rec.basim, v_rec.ayni, v_rec.pesin_kurus;
end if;
if not exists (select 1 from public.biletler
                where id = v_bilet and yikama_kurus = 15000 and ticari_kurus = 10000
                  and anlasma_kurus is null and giris_modu = 'BELIRSIZ'
                  and not ticari_fiste and pesin_kurus is null and durum = 'ACIK') then
  raise exception 'FAIL 151b: Belirsiz ayarları bilete uygulanmadı';
end if;
if not exists (select 1 from public.fis_basimlari
                where bilet_id = v_bilet and tur = 'GIRIS' and ayar ->> 'mod' = 'BELIRSIZ')
   or exists (select 1 from public.tahsilatlar where bilet_id = v_bilet) then
  raise exception 'FAIL 151c: basım ayarı saklanmadı ya da para kaydı yazıldı';
end if;

perform pg_temp.login(u_personel);
select * into v_rec from public.giris_fisi_bas(v_bilet, 'BELIRSIZ', null, null, null, true, true, false, null);
perform pg_temp.logout();
if v_rec.basim is distinct from 2 or not v_rec.ayni then
  raise exception 'FAIL 151d: aynı ayarla ikinci basım "ayni" dönmedi (% / %)', v_rec.basim, v_rec.ayni;
end if;

perform pg_temp.login(u_personel);
select * into v_rec from public.giris_fisi_bas(v_bilet, 'BELIRSIZ', null, null, null, false, false, true, null);
perform pg_temp.logout();
if v_rec.ayni
   or exists (select 1 from public.biletler
               where id = v_bilet and (yikama_kurus is not null or ticari_kurus is not null)) then
  raise exception 'FAIL 151e: düğmeler kapatılınca yıkama/ticari kalkmadı ya da ayar farkı görülmedi';
end if;

perform pg_temp.login(u_pending);
begin
  perform public.giris_fisi_bas(v_bilet, 'BELIRSIZ', null, null, null, false, false, true, null);
  raise exception 'FAIL 151f: onaysız kullanıcı giriş fişi bastı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

insert into public.abonmanlar (plaka, baslangic, bitis, ucret_kurus)
values ('ZZ151AB1', (now() at time zone 'Europe/Istanbul')::date - 1,
        (now() at time zone 'Europe/Istanbul')::date + 30, 100000);
perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ151AB1', gen_random_uuid());
begin
  perform public.giris_fisi_bas(v_bilet2, 'PESIN', 240, null, null, false, false, true, 'NAKIT');
  raise exception 'FAIL 151g: abonmanlı araca peşin ödeme alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Abonman%' then
    raise exception 'FAIL 151g: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
select b.ucret_kurus into v_n from public.bilet_kapat(v_bilet, 'NAKIT') b;
begin
  perform public.giris_fisi_bas(v_bilet, 'BELIRSIZ', null, null, null, false, false, true, null);
  raise exception 'FAIL 151h: kapanmış bilete giriş fişi ayarı uygulandı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%içerideki%' then
    raise exception 'FAIL 151h: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();

raise notice 'PASS 151: Belirsiz giriş fişi yıkama/ticariyi bilete uygular, para yazmaz, ayarı saklar; aynı ayar fark edilir; abonman, kapalı bilet, onaysız kullanıcı reddedilir';

--  152  Giriş fişi: Peşin Ödeme (094)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ152PS1', gen_random_uuid());
begin
  perform public.giris_fisi_bas(v_bilet, 'PESIN', 240, null, null, true, true, true, null);
  raise exception 'FAIL 152a: ödeme yöntemi olmadan peşin ödeme alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Ödeme yöntemi%' then
    raise exception 'FAIL 152a: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
select f.kurus into v_ucret2 from public.giris_fisi_fiyatlari(v_bilet, array[240]) f;
select * into v_rec from public.giris_fisi_bas(v_bilet, 'PESIN', 240, null, null, true, true, true, 'NAKIT');
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
v_n := public.ucret_hesapla(v_bt.giris_at, v_bt.giris_at + interval '240 minutes', v_bt.tarife_id);
if v_ucret2 is distinct from v_n then
  raise exception 'FAIL 152b: aralık fiyatı tarifeyle aynı değil (% / %)', v_ucret2, v_n;
end if;
if v_bt.anlasma_kurus is distinct from v_n
   or v_bt.anlasma_bitis is distinct from v_bt.giris_at + interval '240 minutes'
   or v_bt.giris_modu is distinct from 'PESIN'
   or v_bt.pesin_kurus is distinct from v_n + 10000 + 15000
   or v_bt.pesin_yontem is distinct from 'NAKIT'
   or v_bt.durum <> 'ACIK'
   or v_rec.pesin_kurus is distinct from v_bt.pesin_kurus then
  raise exception 'FAIL 152c: peşin ödeme bilete doğru yazılmadı (% / %)', v_bt.anlasma_kurus, v_bt.pesin_kurus;
end if;
if v_ucret is distinct from v_bt.pesin_kurus then
  raise exception 'FAIL 152d: peşin biletin ücreti ödenen tutar değil (% / %)', v_ucret, v_bt.pesin_kurus;
end if;
if (select count(*) from public.tahsilatlar
     where bilet_id = v_bilet and pesin and durum = 'BEKLIYOR' and yontem = 'NAKIT'
       and tutar_kurus = v_bt.pesin_kurus) <> 1
   or (select count(*) from public.tahsilatlar where bilet_id = v_bilet) <> 1 then
  raise exception 'FAIL 152e: peşin tahsilat Onay''a tek kayıt olarak düşmedi';
end if;
perform pg_temp.login(u_yonetici);
if not exists (select 1 from public.onay_listesi() o
                where o.etiket = 'ZZ152PS1' and o.tutar_kurus = v_bt.pesin_kurus) then
  raise exception 'FAIL 152f: peşin tahsilat Onay listesinde yok';
end if;
perform pg_temp.logout();

raise notice 'PASS 152: Peşin Ödeme tarife aralığıyla sunucuda fiyatlanır, bilet içeride kalır, yöntem zorunlu, tahsilat Onay''a düşer';

--  153  Giriş fişi farklı ayarla yeniden basılır (094)
perform pg_temp.login(u_personel);
select * into v_rec from public.giris_fisi_bas(v_bilet, 'PESIN', 240, null, null, true, true, true, 'NAKIT');
perform pg_temp.logout();
if not v_rec.ayni or (select count(*) from public.tahsilatlar where bilet_id = v_bilet) <> 1 then
  raise exception 'FAIL 153a: aynı ayarla basım para kaydı yazdı ya da "ayni" dönmedi';
end if;

perform pg_temp.login(u_personel);
select * into v_rec from public.giris_fisi_bas(v_bilet, 'PESIN', 480, null, null, true, true, true, 'KREDI_KARTI');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_rec.ayni
   or v_bt.pesin_kurus is distinct from
        public.ucret_hesapla(v_bt.giris_at, v_bt.giris_at + interval '480 minutes', v_bt.tarife_id) + 25000
   or v_bt.pesin_yontem is distinct from 'KREDI_KARTI'
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and durum <> 'REDDEDILDI') is distinct from v_bt.pesin_kurus
   or (select count(*) from public.tahsilatlar
        where bilet_id = v_bilet and pesin and iptal_of is null and durum = 'BEKLIYOR') <> 1 then
  raise exception 'FAIL 153b: farklı aralıkta eski ödeme iptal edilip yenisi yazılmadı';
end if;

perform pg_temp.login(u_yonetici);
perform public.tahsilat_onayla(array(select id from public.tahsilatlar
                                      where bilet_id = v_bilet and durum = 'BEKLIYOR'));
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.giris_fisi_bas(v_bilet, 'PESIN', 240, null, null, true, false, true, 'NAKIT');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.pesin_kurus is distinct from v_bt.anlasma_kurus + 15000
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and durum <> 'REDDEDILDI') is distinct from v_bt.pesin_kurus
   or not exists (select 1 from public.tahsilatlar
                   where bilet_id = v_bilet and iptal_of is not null and tutar_kurus < 0
                     and durum = 'ONAYLANDI') then
  raise exception 'FAIL 153c: onaylı peşin ödeme karşı kayıtla düşmedi (peşin %)', v_bt.pesin_kurus;
end if;

perform pg_temp.login(u_personel);
perform public.giris_fisi_bas(v_bilet, 'BELIRSIZ', null, null, null, false, false, true, null);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and pesin_kurus is null and pesin_yontem is null
                  and anlasma_kurus is null and anlasma_bitis is null and giris_modu = 'BELIRSIZ')
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and durum <> 'REDDEDILDI') <> 0 then
  raise exception 'FAIL 153d: Belirsiz''e dönünce peşin ödeme ve süre kalkmadı';
end if;

raise notice 'PASS 153: farklı ayarla basımda eski peşin ödeme (bekleyen ya da onaylı) karşı kayıtla düşer, yenisi yazılır; aynı ayar para yazmaz; Belirsiz ödemeyi kaldırır';

--  154  Giriş fişi: Anlaşmalı (094)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ154AN1', gen_random_uuid());
perform public.giris_fisi_bas(v_bilet, 'ANLASMALI', null, 50000, 48, true, false, true, null);
perform pg_temp.logout();
if not exists (select 1 from public.biletler b
                where b.id = v_bilet and b.anlasma_kurus = 50000
                  and b.anlasma_bitis = b.giris_at + interval '48 hours'
                  and b.yikama_kurus = 15000 and b.giris_modu = 'ANLASMALI' and b.pesin_kurus is null)
   or exists (select 1 from public.tahsilatlar where bilet_id = v_bilet) then
  raise exception 'FAIL 154a: ödemesiz anlaşma bilete doğru yazılmadı';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.giris_fisi_bas(v_bilet, 'ANLASMALI', null, 50000, 48, true, true, true, null);
  raise exception 'FAIL 154b: anlaşmalı fiyata ticari eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Anlaşmalı%' then
    raise exception 'FAIL 154b: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
begin
  perform public.giris_fisi_bas(v_bilet, 'ANLASMALI', null, null, 48, true, false, true, null);
  raise exception 'FAIL 154c: tutarsız anlaşma kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Anlaşma fiyatı%' then
    raise exception 'FAIL 154c: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform public.giris_fisi_bas(v_bilet, 'ANLASMALI', null, 50000, 48, true, false, true, 'HAVALE');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and pesin_kurus = 65000 and pesin_yontem = 'HAVALE')
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and pesin and durum <> 'REDDEDILDI') <> 65000 then
  raise exception 'FAIL 154d: anlaşma + yıkama peşin alınmadı';
end if;

raise notice 'PASS 154: Anlaşmalı giriş fişi tutar/süre/yıkamayı uygular, peşin isteğe bağlı; ticari eklenmez, tutarsız anlaşma reddedilir';

--  155  Peşin ödenmiş biletin para yolları (094)
--  (a) Ücret ödenenden fazla değilse yöntemsiz çıkış; yeni para kaydı yok.
perform pg_temp.login(u_personel);
select * into v_rec from public.bilet_kapat(v_bilet, null);
perform pg_temp.logout();
if v_rec.ucret_kurus is distinct from 65000 or v_rec.tahsil_kurus is distinct from 65000
   or not exists (select 1 from public.biletler
                   where id = v_bilet and durum = 'KAPALI' and tahsil_kurus = 65000
                     and odeme_yontemi = 'HAVALE')
   or (select count(*) from public.tahsilatlar where bilet_id = v_bilet) <> 1 then
  raise exception 'FAIL 155a: peşin ödenmiş bilet yöntemsiz çıkamadı ya da ikinci kayıt yazıldı';
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ155FZ1', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.giris_fisi_bas(v_bilet, 'PESIN', 240, null, null, false, false, true, 'NAKIT');
perform public.bilet_anlasma_fazla(v_bilet);
v_ucret := public.bilet_ucret_onizle(v_bilet);
begin
  perform public.bilet_kapat(v_bilet, null);
  raise exception 'FAIL 155b: kalan borç varken yöntemsiz çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Ödeme yöntemi%' then
    raise exception 'FAIL 155b: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
select * into v_rec from public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_ucret <= v_bt.pesin_kurus
   or v_bt.tahsil_kurus is distinct from v_bt.ucret_kurus
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and not pesin and durum <> 'REDDEDILDI')
        is distinct from v_bt.ucret_kurus - v_bt.pesin_kurus then
  raise exception 'FAIL 155b: çıkışta kalan yerine tüm ücret alındı (ücret % / peşin %)', v_bt.ucret_kurus, v_bt.pesin_kurus;
end if;

perform pg_temp.login(u_yonetici);
perform public.bilet_cikis_geri_al(v_bilet, 'Deneme 155h');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'ACIK' or v_bt.pesin_kurus is null
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and not pesin and durum <> 'REDDEDILDI') <> 0
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and pesin and durum <> 'REDDEDILDI') is distinct from v_bt.pesin_kurus then
  raise exception 'FAIL 155h: Araç çıkmadı peşin ödemeyi de geri aldı';
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ155KM1', gen_random_uuid(), 'KAMERA', now() - interval '40 minutes');
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.giris_fisi_bas(v_bilet, 'PESIN', 240, null, null, false, false, true, 'NAKIT');
perform pg_temp.logout();
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ155KM1', gen_random_uuid(), now());
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'KAPALI' or v_bt.ucret_kurus is distinct from v_bt.pesin_kurus
   or v_bt.tahsil_kurus is distinct from v_bt.pesin_kurus or v_bt.odeme_yontemi is distinct from 'NAKIT' then
  raise exception 'FAIL 155c: kamera peşin bileti ödenmemiş kapattı (tahsil % / peşin %)', v_bt.tahsil_kurus, v_bt.pesin_kurus;
end if;
perform pg_temp.login(u_yonetici);
begin
  perform public.bilet_tahsil(v_bilet, 'NAKIT');
  raise exception 'FAIL 155c: borcu olmayan peşin biletten yeniden tahsilat alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten%' and sqlerrm not like '%ücret yok%' then
    raise exception 'FAIL 155c: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform public.bilet_kamera_geri_ac(v_bilet);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'ACIK' and tahsil_kurus = 0 and pesin_kurus is not null) then
  raise exception 'FAIL 155c: kameranın kapattığı peşin bilet geri açılamadı';
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ155KM2', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.giris_fisi_bas(v_bilet, 'PESIN', 240, null, null, false, false, true, 'NAKIT');
perform public.bilet_anlasma_fazla(v_bilet);
perform pg_temp.logout();
perform pg_temp.kamera();
perform public.kamera_cikis_bildir('ZZ155KM2', gen_random_uuid(), now());
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
begin
  perform public.fis_basildi(v_bilet, 'CIKIS', null);
  raise exception 'FAIL 155i: kalan borç varken çıkış fişi basıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%ödeme%' then
    raise exception 'FAIL 155i: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
v_n := public.bilet_tahsil(v_bilet, 'NAKIT');
perform public.fis_basildi(v_bilet, 'CIKIS', null);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_n is distinct from v_bt.ucret_kurus - v_bt.pesin_kurus or v_bt.tahsil_kurus is distinct from v_bt.ucret_kurus then
  raise exception 'FAIL 155d: kalan borç doğru tahsil edilmedi (% / %)', v_n, v_bt.ucret_kurus;
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ155RF1', gen_random_uuid());
perform public.giris_fisi_bas(v_bilet, 'PESIN', 240, null, null, true, false, true, 'NAKIT');
perform pg_temp.login(u_yonetici);   -- 112
begin
  perform public.bilet_kapat(v_bilet, 'NAKIT', 100, 'Deneme');
  raise exception 'FAIL 155e: peşin tutarın altında elle ücretle çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Peşin%' then raise exception 'FAIL 155e: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_ucretsiz_cikis(v_bilet, 'DIGER', 'Deneme');
  raise exception 'FAIL 155e: peşin ödenmiş bilete ücretsiz çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Peşin%' then raise exception 'FAIL 155e: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.bilet_yikama(v_bilet, false);
  raise exception 'FAIL 155e: peşin ödenen yıkama Tahsilat''tan kaldırıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Peşin%' then raise exception 'FAIL 155e: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.bilet_anlasma(v_bilet, null, null);
  raise exception 'FAIL 155e: peşin ödenen süre Tahsilat''tan kaldırıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Peşin%' then raise exception 'FAIL 155e: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();
begin
  update public.biletler set indirim_kurus = 100 where id = v_bilet;
  raise exception 'FAIL 155e: peşin ödenmiş bilette puan kullanıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%puan%' then raise exception 'FAIL 155e: beklenmeyen hata (%)', sqlerrm; end if;
end;

perform pg_temp.login(u_yonetici);
perform public.tahsilat_reddet(array(select id from public.tahsilatlar
                                      where bilet_id = v_bilet and durum = 'BEKLIYOR'), 'Deneme 155f');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'ACIK' and pesin_kurus is null and pesin_yontem is null) then
  raise exception 'FAIL 155f: reddedilen peşin ödeme bilette kaldı';
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ155IP1', gen_random_uuid());
perform public.giris_fisi_bas(v_bilet, 'PESIN', 240, null, null, false, false, true, 'NAKIT');
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
perform public.bilet_iptal(v_bilet, 'Deneme 155g');
perform pg_temp.logout();
if (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
     where bilet_id = v_bilet and durum <> 'REDDEDILDI') <> 0
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'IPTAL') then
  raise exception 'FAIL 155g: iptal edilen biletin peşin ödemesi düşmedi';
end if;

raise notice 'PASS 155: peşin bilet çıkışta yalnızca kalanı öder; kamera ödeneni korur; kalan sonradan tahsil edilir; ödenenin altına inmek, puan reddedilir; Onay reddi, iptal ve Araç çıkmadı doğru';

--  156  094 yetkileri
foreach v_txt in array array[
  'public.giris_fisi_bas(uuid, text, integer, integer, integer, boolean, boolean, boolean, public.odeme_yontemi)',
  'public.giris_fisi_fiyatlari(uuid, integer[])'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 156: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
end loop;
foreach v_txt in array array['anon', 'authenticated', 'service_role'] loop
  if has_function_privilege(v_txt, 'public.biletler_pesin_guard()', 'execute') then
    raise exception 'FAIL 156: biletler_pesin_guard % rolüne açık', v_txt;
  end if;
end loop;

raise notice 'PASS 156: giriş fişi fonksiyonları yalnızca giriş yapmış kullanıcıya açık; tetik kapalı';

--  157  Çıkışı düzelt: ödeme yöntemi (095 bilet_cikis_duzelt)
perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
v_bilet := public.bilet_ac('ZZ157DZ1', gen_random_uuid());
perform public.bilet_yikama(v_bilet, true);
perform public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'KAPALI' or v_bt.ucret_kurus <= 0 or v_bt.tahsil_kurus <> v_bt.ucret_kurus then
  raise exception 'FAIL 157 kurulum: ödenmiş kapalı bilet hazırlanamadı (% / %)', v_bt.ucret_kurus, v_bt.tahsil_kurus;
end if;

perform pg_temp.login(u_pending);
begin
  perform public.bilet_cikis_duzelt(v_bilet, true, false, false, 'KREDI_KARTI', null, null, 'Deneme');
  raise exception 'FAIL 157a: onaysız kullanıcı çıkışı düzeltti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
begin
  perform public.bilet_cikis_duzelt(v_bilet, true, false, false, 'KREDI_KARTI', null, null, '   ');
  raise exception 'FAIL 157a: sebepsiz düzeltme kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Sebep%' then raise exception 'FAIL 157a: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.bilet_cikis_duzelt(v_bilet, true, false, false, 'NAKIT', null, null, 'Deneme');
  raise exception 'FAIL 157a: hiçbir şey değişmeden düzeltme yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Değişiklik yok%' then raise exception 'FAIL 157a: beklenmeyen hata (%)', sqlerrm; end if;
end;

perform pg_temp.login(u_yonetici);   -- 114: Personel'inki onaya gider
select * into v_rec from public.bilet_cikis_duzelt(v_bilet, true, false, false, 'KREDI_KARTI', null, null, 'Deneme 157b');
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.odeme_yontemi is distinct from 'KREDI_KARTI'
   or v_bt2.cikis_at is distinct from v_bt.cikis_at
   or v_bt2.ucret_kurus is distinct from v_bt.ucret_kurus
   or v_bt2.tahsil_kurus is distinct from v_bt.tahsil_kurus
   or v_rec.ucret_kurus is distinct from v_bt.ucret_kurus then
  raise exception 'FAIL 157b: yöntem düzeltmesi bileti yanlış değiştirdi';
end if;
if not exists (select 1 from public.tahsilatlar t
                where t.bilet_id = v_bilet and t.yontem = 'NAKIT' and t.tutar_kurus > 0
                  and exists (select 1 from public.tahsilatlar r
                               where r.iptal_of = t.id and r.tutar_kurus = -t.tutar_kurus
                                 and r.aciklama = 'Çıkış düzeltildi'))
   or not exists (select 1 from public.tahsilatlar
                   where bilet_id = v_bilet and yontem = 'KREDI_KARTI' and tutar_kurus = v_bt.ucret_kurus
                     and durum = 'BEKLIYOR' and iptal_of is null and aciklama = 'Çıkış düzeltildi')
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and durum <> 'REDDEDILDI') is distinct from v_bt.ucret_kurus then
  raise exception 'FAIL 157b: eski ödeme karşı kayıtla düşmedi ya da doğrusu yazılmadı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_cikis_duzeltildi' and row_id = v_bilet) then
  raise exception 'FAIL 157b: düzeltme denetim kaydına yazılmadı';
end if;

update public.biletler set kapatan_vardiya_id = null where id = v_bilet;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_cikis_duzelt(v_bilet, true, false, false, 'HAVALE', null, null, 'Deneme');
  raise exception 'FAIL 157c: Personel başka vardiyanın biletini düzeltti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%yetki%' then raise exception 'FAIL 157c: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
perform public.bilet_cikis_duzelt(v_bilet, true, false, false, 'HAVALE', null, null, 'Deneme 157c');
perform pg_temp.logout();
if not exists (select 1 from public.biletler where id = v_bilet and odeme_yontemi = 'HAVALE')
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and durum <> 'REDDEDILDI') is distinct from v_bt.ucret_kurus then
  raise exception 'FAIL 157c: Yönetici düzeltmesi yanlış';
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ157DZ2', gen_random_uuid());
perform public.bilet_yikama(v_bilet, true);
begin
  perform public.bilet_cikis_duzelt(v_bilet, false, false, false, 'NAKIT', null, null, 'Deneme');
  raise exception 'FAIL 157d: içerideki bilet düzeltildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%çıkış%' then raise exception 'FAIL 157d: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform public.bilet_kapat(v_bilet, null, null, null, null, 'MOBIL', false);
begin
  perform public.bilet_cikis_duzelt(v_bilet, false, false, false, 'NAKIT', null, null, 'Deneme');
  raise exception 'FAIL 157d: borçlu bilet düzeltildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%ödeme toplayın%' then raise exception 'FAIL 157d: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform public.bilet_ucretsiz_cikis(v_bilet, 'DIGER', 'Deneme');
begin
  perform public.bilet_cikis_duzelt(v_bilet, false, false, false, 'NAKIT', null, null, 'Deneme');
  raise exception 'FAIL 157d: ücretsiz çıkmış bilet düzeltildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Ücretsiz%' then raise exception 'FAIL 157d: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 157: çıkış düzeltmesi yöntemi karşı kayıtla değiştirir, çıkış saati/ücret kalır; sebepsiz, değişiklik olmayan, başka vardiyanın (Personel), içerideki, borçlu ve ücretsiz bilet reddedilir';

--  158  Çıkışı düzelt: oto yıkama / ticari araç
--  (a) Yıkama ekle: ücret tam yıkama kadar artar, önizleme aynı; yöntem gerekir.
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ158YK1', gen_random_uuid());
perform public.bilet_kapat(v_bilet, 'NAKIT');
select * into v_bt from public.biletler where id = v_bilet;
select * into v_rec2 from public.bilet_cikis_duzelt_onizle(v_bilet, true, false, false, null, null);
begin
  perform public.bilet_cikis_duzelt(v_bilet, true, false, false, null, null, null, 'Deneme');
  raise exception 'FAIL 158a: yıkama eklenirken ödeme yöntemi sorulmadı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Ödeme yöntemi%' then raise exception 'FAIL 158a: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.login(u_yonetici);   -- 114: Personel'inki onaya gider
select * into v_rec from public.bilet_cikis_duzelt(v_bilet, true, false, false, 'NAKIT', null, null, 'Deneme 158a');
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.yikama_kurus is null or v_bt2.yikama_kurus <= 0
   or v_bt2.ucret_kurus is distinct from v_bt.ucret_kurus + v_bt2.yikama_kurus
   or v_rec2.ucret_kurus is distinct from v_bt2.ucret_kurus
   or v_rec2.cikista_eski is distinct from v_bt.ucret_kurus
   or v_rec2.cikista_yeni is distinct from v_bt2.ucret_kurus
   or v_bt2.cikis_at is distinct from v_bt.cikis_at
   or v_bt2.tahsil_kurus is distinct from v_bt2.ucret_kurus
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and durum <> 'REDDEDILDI') is distinct from v_bt2.ucret_kurus then
  raise exception 'FAIL 158a: yıkama eklenince ücret/tahsilat yanlış (% → %)', v_bt.ucret_kurus, v_bt2.ucret_kurus;
end if;

perform pg_temp.login(u_personel);
perform pg_temp.login(u_yonetici);   -- 114: Personel'inki onaya gider
perform public.bilet_cikis_duzelt(v_bilet, false, false, false, 'NAKIT', null, null, 'Deneme 158b');
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.yikama_kurus is not null or v_bt2.ucret_kurus is distinct from v_bt.ucret_kurus
   or v_bt2.tahsil_kurus is distinct from v_bt.ucret_kurus
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and durum <> 'REDDEDILDI') is distinct from v_bt.ucret_kurus then
  raise exception 'FAIL 158b: yıkama kaldırılınca ücret/tahsilat eski hâline dönmedi';
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ158EL1', gen_random_uuid());
perform pg_temp.login(u_yonetici);   -- 112
perform public.bilet_ucret_iste(v_bilet, 12345, 'Deneme 158c');
perform pg_temp.login(u_personel);
perform public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.login(u_yonetici);   -- 114: Personel'inki onaya gider
perform public.bilet_cikis_duzelt(v_bilet, true, false, false, 'NAKIT', null, null, 'Deneme 158c');
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.ucret_kurus is distinct from 12345 + v_bt2.yikama_kurus or not v_bt2.ucret_degistirildi then
  raise exception 'FAIL 158c: elle verilen ücret düzeltmede kayboldu (%)', v_bt2.ucret_kurus;
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ158AN1', gen_random_uuid());
perform pg_temp.login(u_yonetici);
perform public.bilet_anlasma(v_bilet, 50000, 24);
perform pg_temp.login(u_personel);
perform public.bilet_kapat(v_bilet, 'NAKIT');
begin
  perform public.bilet_cikis_duzelt(v_bilet, false, false, true, 'NAKIT', null, null, 'Deneme');
  raise exception 'FAIL 158d: anlaşmalı bilete ticari eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Büyük araç%' then raise exception 'FAIL 158d: beklenmeyen hata (%)', sqlerrm; end if;
end;

v_bilet := public.bilet_ac('ZZ158PS1', gen_random_uuid());
perform public.giris_fisi_bas(v_bilet, 'PESIN', 240, null, null, false, false, true, 'NAKIT');
perform public.bilet_kapat(v_bilet, null);
select * into v_bt from public.biletler where id = v_bilet;
perform pg_temp.login(u_yonetici);   -- 114: Personel'inki onaya gider
perform public.bilet_cikis_duzelt(v_bilet, false, false, true, 'KREDI_KARTI', null, null, 'Deneme 158e');
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.ticari_kurus is null
   or v_bt2.ucret_kurus is distinct from v_bt.ucret_kurus + v_bt2.ticari_kurus
   or v_bt2.tahsil_kurus is distinct from v_bt2.ucret_kurus
   or v_bt2.pesin_kurus is distinct from v_bt.pesin_kurus
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and pesin and durum <> 'REDDEDILDI') is distinct from v_bt.pesin_kurus
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and not pesin and durum <> 'REDDEDILDI') is distinct from v_bt2.ticari_kurus then
  raise exception 'FAIL 158e: peşin bilete ticari düzeltmesi yanlış';
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ158PS2', gen_random_uuid());
perform public.giris_fisi_bas(v_bilet, 'PESIN', 240, null, null, true, false, true, 'NAKIT');
perform public.bilet_kapat(v_bilet, null);
begin
  perform public.bilet_cikis_duzelt(v_bilet, false, false, false, 'NAKIT', null, null, 'Deneme');
  raise exception 'FAIL 158f: peşin ödenen yıkama düzeltmede kaldırıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Peşin%' then raise exception 'FAIL 158f: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
perform public.abonman_ekle('ZZ158AB1', 'X', null, 100000, 5, null, null, 100000, 'NAKIT');
perform pg_temp.logout();
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ158AB1', gen_random_uuid());
perform public.bilet_kapat(v_bilet, null);
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.abonman_id is null then
  raise exception 'FAIL 158g kurulum: abonmanlı bilet hazırlanamadı';
end if;
begin
  perform public.bilet_cikis_duzelt(v_bilet, false, false, true, 'NAKIT', null, null, 'Deneme');
  raise exception 'FAIL 158g: abonmanlı bilete ticari eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Büyük araç%' then raise exception 'FAIL 158g: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.login(u_yonetici);   -- 114: Personel'inki onaya gider
perform public.bilet_cikis_duzelt(v_bilet, true, false, false, 'NAKIT', null, null, 'Deneme 158g');
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.ucret_kurus is distinct from v_bt.ucret_kurus + v_bt2.yikama_kurus or v_bt2.tahsil_kurus <> v_bt2.ucret_kurus then
  raise exception 'FAIL 158g: abonmanlı bilete yıkama düzeltmesi yanlış';
end if;

begin
  update public.biletler set yikama_kurus = 1 where id = v_bilet;
  raise exception 'FAIL 158h: kapanmış bilet bayraksız değiştirildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Kapanmış bilet%' then raise exception 'FAIL 158h: beklenmeyen hata (%)', sqlerrm; end if;
end;

raise notice 'PASS 158: düzeltmede yalnızca yıkama/ticari farkı eklenir/düşer; önizleme aynı; elle ücret korunur; anlaşma/abonmanda ticari yok; peşin bilette fark alınır, peşinin altına inilmez; bayraksız güncelleme kapalı';

--  159  095 yetkileri
foreach v_txt in array array[
  'public.bilet_cikis_duzelt(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text)',
  'public.bilet_cikis_duzelt_onizle(uuid, boolean, boolean, boolean, integer, timestamptz)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 159: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
end loop;

raise notice 'PASS 159: çıkış düzeltme fonksiyonları yalnızca giriş yapmış kullanıcıya açık';

--  160  096: giriş modu boş (NULL) anlaşmalı bilette ticari reddedilir
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ160AN1', gen_random_uuid());
perform pg_temp.login(u_yonetici);
perform public.bilet_anlasma(v_bilet, 50000, 24);
perform pg_temp.login(u_personel);
perform public.bilet_kapat(v_bilet, 'NAKIT');
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.giris_modu is not null or v_bt2.anlasma_kurus is null then
  raise exception 'FAIL 160: ön koşul tutmadı (mod %, anlaşma %)', v_bt2.giris_modu, v_bt2.anlasma_kurus;
end if;
begin
  perform public.bilet_cikis_duzelt_onizle(v_bilet, false, false, true, null, null);
  raise exception 'FAIL 160: önizleme anlaşmalı bilete ticari ekledi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Büyük araç%' then raise exception 'FAIL 160: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.bilet_cikis_duzelt(v_bilet, true, false, true, 'NAKIT', null, null, 'Deneme 160');
  raise exception 'FAIL 160: anlaşmalı bilete yıkamayla birlikte ticari eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Büyük araç%' then raise exception 'FAIL 160: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();
if (select ticari_kurus from public.biletler where id = v_bilet) is not null then
  raise exception 'FAIL 160: anlaşmalı bilete ticari tutarı yazıldı';
end if;
v_txt := 'public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean, boolean, integer, timestamptz)';   -- 114
if has_function_privilege('authenticated', v_txt, 'execute')
   or has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('service_role', v_txt, 'execute') then
  raise exception 'FAIL 160: % kimseye açık olmamalı', v_txt;
end if;

raise notice 'PASS 160: giriş modu boş anlaşmalı bilette ticari önizlemede ve düzeltmede reddedilir, yazılmaz';

--  161  097 Misafir listesi: yalnızca Yönetici görür ve yazar
perform pg_temp.login(u_yonetici);
insert into public.misafirler (plaka, musteri_ad, musteri_tel, ucret_kurus, notlar)
values ('ZZ161MS1', 'Misafir Bir', '5321234567', 5000, 'Deneme 161')
returning id into v_id;
perform pg_temp.logout();
if (select olusturan from public.misafirler where id = v_id) is distinct from u_yonetici then
  raise exception 'FAIL 161a: misafiri ekleyen kaydedilmedi';
end if;

perform pg_temp.login(u_personel);
select count(*) into v_n from public.misafirler;
if v_n <> 0 then raise exception 'FAIL 161b: Personel misafir listesini görüyor (%)', v_n; end if;
begin
  insert into public.misafirler (plaka, ucret_kurus) values ('ZZ161PR1', 0);
  raise exception 'FAIL 161b: Personel misafir ekledi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
update public.misafirler set ucret_kurus = 1 where id = v_id;
delete from public.misafirler where id = v_id;
perform pg_temp.logout();
if (select ucret_kurus from public.misafirler where id = v_id) is distinct from 5000 then
  raise exception 'FAIL 161b: Personel misafiri değiştirdi ya da sildi';
end if;

update public.profiles set rol = null, durum = 'PENDING' where id = u_pending;
perform pg_temp.login(u_pending);
select count(*) into v_n from public.misafirler;
if v_n <> 0 then raise exception 'FAIL 161c: PENDING misafir listesini görüyor'; end if;
begin
  insert into public.misafirler (plaka, ucret_kurus) values ('ZZ161PN1', 0);
  raise exception 'FAIL 161c: PENDING misafir ekledi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
begin
  insert into public.misafirler (plaka, ucret_kurus) values ('ZZ161MS1', 100);
  raise exception 'FAIL 161d: aynı plaka iki kez misafir eklendi';
exception when unique_violation then null;
end;
begin
  insert into public.misafirler (plaka, ucret_kurus) values ('zz 161', 100);
  raise exception 'FAIL 161d: geçersiz plaka kabul edildi';
exception when check_violation then null;
end;
begin
  insert into public.misafirler (plaka, ucret_kurus) values ('ZZ161EK1', -1);
  raise exception 'FAIL 161d: eksi ücret kabul edildi';
exception when check_violation then null;
end;

update public.misafirler
   set plaka = 'ZZ161MS2', musteri_ad = 'Misafir İki', musteri_tel = null,
       ucret_kurus = 7500, notlar = null
 where id = v_id;
perform pg_temp.logout();
select * into v_rec from public.misafirler where id = v_id;
if v_rec.plaka <> 'ZZ161MS2' or v_rec.musteri_ad <> 'Misafir İki'
   or v_rec.musteri_tel is not null or v_rec.ucret_kurus <> 7500 then
  raise exception 'FAIL 161e: Yönetici misafiri düzenleyemedi';
end if;
perform pg_temp.login(u_yonetici);
delete from public.misafirler where id = v_id;
perform pg_temp.logout();
if exists (select 1 from public.misafirler where id = v_id) then
  raise exception 'FAIL 161e: Yönetici misafiri silemedi';
end if;
select array_agg(action order by action) into v_liste
  from public.audit_log where tablo = 'misafirler' and row_id = v_id;
if v_liste is distinct from array['misafir_ekle', 'misafir_guncelle', 'misafir_sil'] then
  raise exception 'FAIL 161e: misafir audit kayıtları eksik (%)', v_liste;
end if;

raise notice 'PASS 161: misafir listesini yalnızca Yönetici görür, ekler, düzenler (plaka dahil), siler; Personel/PENDING sıfır satır; plaka benzersiz; audit';

--  162  Misafir plakası girince bilet sabit ücreti alır
perform pg_temp.login(u_yonetici);
insert into public.misafirler (plaka, musteri_ad, musteri_tel, ucret_kurus)
values ('ZZ162MS1', 'Misafir Sabit', '5329876543', 5000)
returning id into v_id;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ162MS1', gen_random_uuid());
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.misafir_kurus is distinct from 5000 or v_bt.abonman_id is not null then
  raise exception 'FAIL 162a: misafir bileti sabit ücreti almadı (%)', v_bt.misafir_kurus;
end if;
if v_bt.musteri_ad is distinct from 'Misafir Sabit' or v_bt.musteri_tel is distinct from '5329876543' then
  raise exception 'FAIL 162a: müşteri bilgisi misafirden gelmedi';
end if;

update public.biletler set giris_at = now() - interval '30 hours' where id = v_bilet;
select * into v_bt from public.biletler where id = v_bilet;
if public.bilet_asim_bekliyor(v_bt, now()) then
  raise exception 'FAIL 162b: misafir biletinde süre aşımı kararı bekleniyor';
end if;
perform pg_temp.login(u_personel);
if public.bilet_ucret_onizle(v_bilet) is distinct from 5000 then
  raise exception 'FAIL 162b: misafir ücreti süreyle değişti (%)', public.bilet_ucret_onizle(v_bilet);
end if;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
update public.misafirler set ucret_kurus = 9000 where id = v_id;
perform pg_temp.logout();
perform pg_temp.login(u_personel);
if public.bilet_ucret_onizle(v_bilet) is distinct from 5000 then
  raise exception 'FAIL 162c: misafir düzenlenince içerideki bilet yeniden fiyatlandı';
end if;

perform public.bilet_yikama(v_bilet, true);
select * into v_rec from public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.yikama_kurus is null or v_bt.ucret_kurus is distinct from 5000 + v_bt.yikama_kurus
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and durum <> 'REDDEDILDI') is distinct from v_bt.ucret_kurus then
  raise exception 'FAIL 162d: misafir + yıkama çıkışı yanlış (ücret %)', v_bt.ucret_kurus;
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ162MS1', gen_random_uuid());
perform pg_temp.logout();
if (select misafir_kurus from public.biletler where id = v_bilet2) is distinct from 9000 then
  raise exception 'FAIL 162e: sonraki giriş misafirin yeni ücretini almadı';
end if;

perform pg_temp.login(u_yonetici);
insert into public.misafirler (plaka, musteri_ad, ucret_kurus) values ('ZZ162MS2', 'Listedeki Ad', 1000);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac(p_plaka => 'ZZ162MS2', p_islem_id => gen_random_uuid(),
                           p_musteri_ad => 'Kapıda Yazılan');
perform pg_temp.logout();
if (select musteri_ad from public.biletler where id = v_bilet) is distinct from 'Kapıda Yazılan' then
  raise exception 'FAIL 162f: kapıda yazılan müşteri adı misafirinkiyle ezildi';
end if;

raise notice 'PASS 162: misafir girişi sabit ücreti bilete yazar; süre ve aşım ücreti değiştirmez; misafir düzenlemesi içerideki bileti etkilemez; yıkama üstüne eklenir';

--  163  0 TL misafir ödemesiz çıkar; kamera girişi de misafir ücretini alır;
perform pg_temp.login(u_yonetici);
insert into public.misafirler (plaka, ucret_kurus) values ('ZZ163MS0', 0);
insert into public.misafirler (plaka, ucret_kurus) values ('ZZ163KM1', 2500);
insert into public.misafirler (plaka, ucret_kurus) values ('ZZ163AB1', 4000);
perform public.abonman_ekle('ZZ163AB1', 'X', null, 100000, 5, null, null, 100000, 'NAKIT');
perform pg_temp.logout();

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ163MS0', gen_random_uuid());
select * into v_rec from public.bilet_kapat(v_bilet, null);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.misafir_kurus is distinct from 0 or v_bt.durum = 'ACIK' or v_bt.ucret_kurus <> 0 then
  raise exception 'FAIL 163a: 0 TL misafir ödemesiz çıkmadı (ücret %)', v_bt.ucret_kurus;
end if;
if exists (select 1 from public.tahsilatlar where bilet_id = v_bilet) then
  raise exception 'FAIL 163a: 0 TL misafir için tahsilat satırı yazıldı';
end if;

perform pg_temp.kamera();
select public.bilet_ac('ZZ163KM1', gen_random_uuid(), 'KAMERA', now()) into v_bilet;
perform pg_temp.logout();
if (select misafir_kurus from public.biletler where id = v_bilet) is distinct from 2500 then
  raise exception 'FAIL 163b: kamera girişinde misafir ücreti yazılmadı';
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ163AB1', gen_random_uuid());
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.abonman_id is null or v_bt.misafir_kurus is not null then
  raise exception 'FAIL 163c: abonmanlı misafirde abonman geçerli olmadı';
end if;

raise notice 'PASS 163: 0 TL misafir yöntemsiz ve tahsilatsız çıkar; kamera girişi misafir ücretini alır; abonman misafirden önce gelir';

--  164  Misafir biletinde anlaşmalı fiyat, ticari araç ve giriş fişi
perform pg_temp.login(u_yonetici);
insert into public.misafirler (plaka, ucret_kurus) values ('ZZ164MS1', 3000);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ164MS1', gen_random_uuid());
begin
  perform public.bilet_anlasma(v_bilet, 50000, 24);
  raise exception 'FAIL 164a: misafir biletine anlaşmalı fiyat yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Misafir%' then raise exception 'FAIL 164a: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.bilet_ticari(v_bilet, true);
  raise exception 'FAIL 164b: misafir biletine ticari araç ücreti yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Misafir%' then raise exception 'FAIL 164b: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.giris_fisi_bas(v_bilet, 'BELIRSIZ', null, null, null, false, false, true, null);
  raise exception 'FAIL 164c: misafir biletinde giriş fişi modu seçildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Misafir%' then raise exception 'FAIL 164c: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

begin
  update public.biletler set misafir_kurus = 0 where id = v_bilet;
  raise exception 'FAIL 164d: misafir ücreti bilette değiştirildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Misafir ücreti%' then raise exception 'FAIL 164d: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ164NM1', gen_random_uuid());
perform pg_temp.logout();
begin
  update public.biletler set misafir_kurus = 0 where id = v_bilet2;
  raise exception 'FAIL 164d: misafir olmayan bilete misafir ücreti verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Misafir ücreti%' then raise exception 'FAIL 164d: beklenmeyen hata (%)', sqlerrm; end if;
end;

perform pg_temp.login(u_personel);
perform public.bilet_kapat(v_bilet, 'NAKIT');
begin
  perform public.bilet_cikis_duzelt(v_bilet, false, false, true, 'NAKIT', null, null, 'Deneme 164');
  raise exception 'FAIL 164e: misafir biletine düzeltmede ticari eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Misafir%' then raise exception 'FAIL 164e: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.login(u_yonetici);   -- 114: Personel'inki onaya gider
perform public.bilet_cikis_duzelt(v_bilet, true, false, false, 'NAKIT', null, null, 'Deneme 164e');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.ticari_kurus is not null or v_bt.yikama_kurus is null
   or v_bt.ucret_kurus is distinct from 3000 + v_bt.yikama_kurus then
  raise exception 'FAIL 164e: misafir düzeltmesi yanlış (ücret %)', v_bt.ucret_kurus;
end if;

raise notice 'PASS 164: misafir biletinde anlaşma, ticari ve giriş fişi modu reddedilir; misafir ücreti bilette değiştirilemez; düzeltmede yalnızca yıkama';

--  165  misafir_bul: kapıdaki personel plakanın misafir ücretini görür
perform pg_temp.login(u_yonetici);
insert into public.misafirler (plaka, musteri_ad, ucret_kurus) values ('ZZ165MS1', 'Kapı Misafiri', 4500);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
select * into v_rec from public.misafir_bul('zz 165 ms1');
if v_rec.ucret_kurus is distinct from 4500 or v_rec.musteri_ad is distinct from 'Kapı Misafiri' then
  raise exception 'FAIL 165a: personel misafir ücretini göremedi';
end if;
select count(*) into v_n from public.misafir_bul('ZZ165YOK');
if v_n <> 0 then raise exception 'FAIL 165a: listede olmayan plaka misafir döndü'; end if;
perform pg_temp.logout();
perform pg_temp.login(u_pending);
begin
  perform public.misafir_bul('ZZ165MS1');
  raise exception 'FAIL 165b: PENDING misafir sorguladı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 165: personel kapıda misafir ücretini görür, listeyi görmez; PENDING göremez';

--  166  097 yetkileri
v_txt := 'public.misafir_bul(text)';
if not has_function_privilege('authenticated', v_txt, 'execute')
   or has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('service_role', v_txt, 'execute') then
  raise exception 'FAIL 166: % yalnızca authenticated''a açık olmalı', v_txt;
end if;
foreach v_txt in array array[
  'public.biletler_misafir_ac()', 'public.biletler_misafir_guard()',
  'public.misafirler_audit()'] loop
  if has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 166: % kimseye açık olmamalı', v_txt;
  end if;
end loop;
if has_table_privilege('anon', 'public.misafirler', 'SELECT') then
  raise exception 'FAIL 166: anon misafir listesini okuyabiliyor';
end if;

raise notice 'PASS 166: misafir_bul yalnızca giriş yapmışa açık; tetik fonksiyonları kimseye açık değil; anon tabloya erişemez';

--  167  Gişe'de misafir etiketi (098, sahip 29.11)
perform pg_temp.login(u_yonetici);
insert into public.misafirler (plaka, ucret_kurus) values ('ZZ167MS1', 4000);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ167MS1', gen_random_uuid());
select a.misafir_kurus into v_n from public.acik_bilet_ara('ZZ167MS1') a where a.id = v_bilet;
if v_n is distinct from 4000 then
  raise exception 'FAIL 167a: acik_bilet_ara misafir ücretini döndürmedi (%)', v_n;
end if;
select a.ucret_kurus into v_n from public.acik_bilet_ara('ZZ167MS1') a where a.id = v_bilet;
if v_n is distinct from 4000 then
  raise exception 'FAIL 167a: listedeki ücret sabit misafir ücreti değil (%)', v_n;
end if;
v_bilet := public.bilet_ac('ZZ167NM1', gen_random_uuid());
select a.misafir_kurus into v_n from public.acik_bilet_ara('ZZ167NM1') a where a.id = v_bilet;
if v_n is not null then
  raise exception 'FAIL 167b: misafir olmayan bilette misafir_kurus dolu (%)', v_n;
end if;
perform pg_temp.logout();
if has_function_privilege('anon', 'public.acik_bilet_ara(text)', 'execute')
   or has_function_privilege('service_role', 'public.acik_bilet_ara(text)', 'execute')
   or not has_function_privilege('authenticated', 'public.acik_bilet_ara(text)', 'execute') then
  raise exception 'FAIL 167c: acik_bilet_ara yetkileri değişti';
end if;

raise notice 'PASS 167: Gişe listesi misafir ücretini döndürür (misafir olmayanda NULL); yetki yalnızca giriş yapmışa';

--  168-171  Köprü 1.4.8 + 099: 1.4.7 saha kontrolü ve 29.11 akşamı
perform pg_temp.logout();
if to_regprocedure('public.kamera_girisi_kapali()') is null
   or not exists (select 1 from information_schema.columns
                   where table_schema = 'public' and table_name = 'otopark_ayarlari'
                     and column_name = 'kamera_kapali_at') then
  raise exception 'FAIL 168: 099 çalıştırılmadı (kamera_girisi_kapali / kamera_kapali_at yok)';
end if;
update public.otopark_ayarlari
   set tek_kapi_giris_yoksay_dk = 2, tek_kapi_cikis_yoksay_dk = 5, kamera_gecikme_limiti_dk = 720
 where id = 1;
if exists (select 1 from public.biletler b,
                  unnest(array['ZZ168KA01', 'ZZ168KB02', 'ZZ169QX81', 'ZZ169LB02', 'ZZ169LB03', 'ZZ169MC05',
                               'ZZ169ND07', 'ZZ169PE09']) as p(plaka)
            where b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka)) then
  raise exception 'FAIL 168: fixture — ZZ168-169 plakalarından birine eşit ya da bir karakter yakın bilet var';
end if;
update public.istisnalar set cozuldu_at = now()
 where tur::text = 'OKUNAMADI' and yon = 'ORTAK' and cozuldu_at is null
   and kaynak_zaman > now() - interval '11 hours';

perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ168KA01', gen_random_uuid(), now() - interval '60 minutes') into v_json;
v_bilet := (v_json ->> 'bilet_id')::uuid;
select public.kamera_tek_kapi('ZZ168KA01', gen_random_uuid(), now() - interval '8 minutes',
                              null, null, 'CIKTI') into v_json;
v_islem := gen_random_uuid();
select public.kamera_tek_kapi('ZZ168KA01', v_islem, now() - interval '4 minutes',
                              null, null, 'ICERIDE') into v_json2;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'CIKIS' or v_json2 ->> 'sebep' is distinct from 'CIKMAMIS_OLABILIR' then
  raise exception 'FAIL 168a: hazırlık — çıkış / Çıkmamış olabilir kartı kurulamadı (% / %)', v_json, v_json2;
end if;
select id into v_id from public.istisnalar where islem_id = v_islem;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ168KA01', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
v_bilet2 := (v_json ->> 'bilet_id')::uuid;
if v_json ->> 'karar' is distinct from 'GIRIS' or v_bilet2 is null then
  raise exception 'FAIL 168b: pencere sonrası içeride görülen araca bilet açılmadı (%)', v_json;
end if;
if (select giris_at from public.biletler where id = v_bilet2) is distinct from now() - interval '4 minutes' then
  raise exception 'FAIL 168b: yeni bilet kartın saatinden açılmadı (%)',
    (select giris_at from public.biletler where id = v_bilet2);
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_at is not null and cozuldu_by is null
                  and cozum_notu like 'Kamera:%bilet açıldı%') then
  raise exception 'FAIL 168b: Çıkmamış olabilir kartı çözülmedi';
end if;
if not exists (select 1 from public.biletler where id = v_bilet and durum = 'KAPALI') then
  raise exception 'FAIL 168b: eski bilet değişti';
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ168KB02', gen_random_uuid(), now() - interval '60 minutes') into v_json;
select public.kamera_tek_kapi('ZZ168KB02', gen_random_uuid(), now() - interval '8 minutes',
                              null, null, 'CIKTI') into v_json;
v_islem := gen_random_uuid();
select public.kamera_tek_kapi('ZZ168KB02', v_islem, now() - interval '4 minutes',
                              null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
update public.istisnalar set cozuldu_at = now(), cozuldu_by = u_yonetici, cozum_notu = 'insan'
 where islem_id = v_islem;
perform pg_temp.kamera();
select public.kamera_tek_kapi('ZZ168KB02', gen_random_uuid(), now(), null, null, 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ICERIDE_GORULDU'
   or (select giris_at from public.biletler where id = (v_json ->> 'bilet_id')::uuid) is distinct from now()
   or not exists (select 1 from public.istisnalar where islem_id = v_islem and cozum_notu = 'insan') then
  raise exception 'FAIL 168c: insanın çözdüğü kart yeniden kullanıldı (%)', v_json;
end if;

raise notice 'PASS 168: Çıkmamış olabilir kartı bekleyen araç pencereden sonra içeride görülünce bilet kartın saatinden açılır, kart çözülür; insanın çözdüğü kart alınmaz (099)';

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ169QX81', gen_random_uuid(), 'KAMERA', now() - interval '1 hour');
v_islem := gen_random_uuid();
v_id := public.kamera_tahmin_cikis('ZZ169QX81', 0.98, v_islem, now(),
                                   jsonb_build_object('hareket', 'CIKTI', 'tek_kare_emin', true));
v_id2 := public.kamera_tahmin_cikis('ZZ169QX81', 0.98, v_islem, now(),
                                    jsonb_build_object('hareket', 'CIKTI', 'tek_kare_emin', true));
perform pg_temp.logout();
if v_id is distinct from v_bilet or v_id2 is distinct from v_bilet
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'KAPALI'
                                                 and cikis_kaynak::text = 'KAMERA' and tahsil_kurus = 0)
   or not exists (select 1 from public.audit_log where action = 'kamera_tahmin_cikis' and row_id = v_bilet) then
  raise exception 'FAIL 169a: tek karede emin okuma birebir bileti kapatmadı (% / %)', v_id, v_id2;
end if;
perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ169LB02', gen_random_uuid(), 'KAMERA', now() - interval '1 hour');
v_bilet2 := public.bilet_ac('ZZ169LB03', gen_random_uuid(), 'KAMERA', now() - interval '1 hour');
v_id := public.kamera_tahmin_cikis('ZZ169LB02', 0.98, gen_random_uuid(), now(),
                                   jsonb_build_object('hareket', 'CIKTI', 'tek_kare_emin', true));
perform pg_temp.logout();
if v_id is not null or not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK') then
  raise exception 'FAIL 169b: benzer açık bilet varken tek kare okuma kapattı';
end if;
perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ169MC05', gen_random_uuid(), 'KAMERA', now() - interval '1 minute');
v_id := public.kamera_tahmin_cikis('ZZ169MC05', 0.98, gen_random_uuid(), now(),
                                   jsonb_build_object('hareket', 'CIKTI', 'tek_kare_emin', true));
v_bilet2 := public.bilet_ac('ZZ169ND07', gen_random_uuid(), 'KAMERA', now() - interval '1 hour');
v_id2 := public.kamera_tahmin_cikis('ZZ169ND07', 0.98, gen_random_uuid(), now(),
                                    jsonb_build_object('hareket', 'CIKTI', 'tek_kare_emin', 'true'));
perform pg_temp.logout();
if v_id is not null or v_id2 is not null then
  raise exception 'FAIL 169c: giriş penceresinde ya da metin işaretle kapattı (% / %)', v_id, v_id2;
end if;
perform pg_temp.kamera();
v_id := public.kamera_tahmin_cikis('ZZ169ND07', 0.98, gen_random_uuid(), now(),
                                   jsonb_build_object('hareket', 'GIRDI', 'tek_kare_emin', true));
v_id2 := public.kamera_tahmin_cikis('ZZ169ND07', 0.85, gen_random_uuid(), now(),
                                    jsonb_build_object('hareket', 'CIKTI', 'tek_kare_emin', true));
v_bilet := public.kamera_tahmin_cikis('ZZ169PE09', 0.98, gen_random_uuid(), now(),
                                      jsonb_build_object('hareket', 'CIKTI', 'tek_kare_emin', true));
perform pg_temp.logout();
if v_id is not null or v_id2 is not null or v_bilet is not null
   or not exists (select 1 from public.biletler where id = v_bilet2 and durum = 'ACIK') then
  raise exception 'FAIL 169d: GIRDI, düşük güven ya da birebir bilet yokken kapattı';
end if;

raise notice 'PASS 169: tek karede emin okunan plaka yalnızca ÇIKTI kartında, birebir tek açık bilete, benzeri yokken ve giriş penceresi geçmişse çıkış olur; tekrar aynı bileti döndürür (099)';

update public.istisnalar set cozuldu_at = now()
 where tur::text = 'OKUNAMADI' and yon = 'ORTAK' and cozuldu_at is null
   and kaynak_zaman > now() - interval '11 hours';
v_islem := gen_random_uuid();
perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '163 seconds', null, null,
                                jsonb_build_object('hareket', 'GIRDI'));
v_id2 := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now(), null, null,
                                 jsonb_build_object('hareket', 'CIKTI', 'giris_islem_id', v_islem::text));
perform pg_temp.logout();
if v_id2 is null
   or not exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null and cozuldu_by is null)
   or not exists (select 1 from public.istisnalar
                   where id = v_id2 and cozuldu_at is not null and cozuldu_by is null
                     and cozum_notu like 'Kamera: kısa ziyaret%') then
  raise exception 'FAIL 170a: 5 dk içindeki plakasız giriş-çıkışın kartları çözülmedi';
end if;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '6 minutes', null, null,
                                jsonb_build_object('hareket', 'GIRDI'));
v_id2 := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now(), null, null,
                                 jsonb_build_object('hareket', 'CIKTI', 'giris_islem_id', v_islem::text));
perform pg_temp.logout();
if not exists (select 1 from public.istisnalar where id = v_id2 and cozuldu_at is null) then
  raise exception 'FAIL 170b: 6 dk sonraki çıkış kartı çözüldü';
end if;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
v_id := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '1 minute', null, null,
                                jsonb_build_object('hareket', 'GIRDI'));
v_id2 := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now(), null, null,
                                 jsonb_build_object('giris_islem_id', v_islem::text));
perform pg_temp.logout();
if not exists (select 1 from public.istisnalar where id = v_id2 and cozuldu_at is null) then
  raise exception 'FAIL 170c: ÇIKTI olmayan olayın kartı çözüldü';
end if;

raise notice 'PASS 170: aynı izin 5 dk içindeki plakasız giriş ve çıkışı iki kartı da çözer; sonrası ve ÇIKTI olmayan olay tek kart (099)';

select kamera_aktif into v_bool from public.otopark_ayarlari where id = 1;
update public.otopark_ayarlari set kamera_aktif = true where id = 1;
if (select kamera_kapali_at from public.otopark_ayarlari where id = 1) is not null then
  raise exception 'FAIL 171a: açık kamerada kapanış anı dolu';
end if;
update public.otopark_ayarlari set kamera_aktif = false where id = 1;
if (select kamera_kapali_at from public.otopark_ayarlari where id = 1) is distinct from now() then
  raise exception 'FAIL 171a: kapatılınca kapanış anı damgalanmadı';
end if;
perform pg_temp.login(u_yonetici);
update public.otopark_ayarlari set kamera_kapali_at = now() - interval '5 hours' where id = 1;
perform pg_temp.logout();
if (select kamera_kapali_at from public.otopark_ayarlari where id = 1) is distinct from now() then
  raise exception 'FAIL 171a: istemci kapanış anını değiştirdi';
end if;

update public.otopark_ayarlari
   set kamera_kalp_atisi = now() - interval '2 minutes', kamera_kalp_esik_dk = 15 where id = 1;
perform pg_temp.login(u_personel);
v_txt := public.kamera_girisi_kapali()::text;
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
v_txt2 := public.kamera_girisi_kapali()::text;
perform pg_temp.logout();
if v_txt is distinct from 'true' or v_txt2 is distinct from 'true' then
  raise exception 'FAIL 171b: kapalı giriş + canlı kamera okunamadı (% / %)', v_txt, v_txt2;
end if;
update public.otopark_ayarlari set kamera_kalp_atisi = now() - interval '1 hour' where id = 1;
update public.kamera_cihazlari set son_gorulme = now() - interval '1 day', durum_at = now() - interval '1 day';
update public.kamera_saglik set zaman = now() - interval '1 day';
perform pg_temp.login(u_personel);
v_txt := public.kamera_girisi_kapali()::text;
perform pg_temp.logout();
update public.otopark_ayarlari set kamera_aktif = true, kamera_kalp_atisi = now() where id = 1;
perform pg_temp.login(u_personel);
v_txt2 := public.kamera_girisi_kapali()::text;
perform pg_temp.logout();
if v_txt is distinct from 'false' or v_txt2 is distinct from 'false' then
  raise exception 'FAIL 171b: susan kamera ya da açık giriş true döndü (% / %)', v_txt, v_txt2;
end if;
perform pg_temp.login(u_pending);
begin
  perform public.kamera_girisi_kapali();
  raise exception 'FAIL 171b: PENDING kamera_girisi_kapali okudu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
v_txt := 'public.kamera_girisi_kapali()';
if has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('service_role', v_txt, 'execute')
   or not has_function_privilege('authenticated', v_txt, 'execute') then
  raise exception 'FAIL 171b: kamera_girisi_kapali yetkileri yanlış';
end if;

delete from public.notifications where tur = 'KAMERA';
update public.otopark_ayarlari set kamera_aktif = false where id = 1;
update public.otopark_ayarlari set kamera_kapali_at = now() - interval '10 minutes' where id = 1;
perform pg_temp.kamera();
perform public.kamera_kalp_bilgi(null, '{"kuyruk": 0}');
perform pg_temp.logout();
if exists (select 1 from public.notifications where tur = 'KAMERA') then
  raise exception 'FAIL 171c: 10 dk kapalı kamera bildirim yazdı';
end if;
update public.otopark_ayarlari set kamera_kapali_at = now() - interval '31 minutes' where id = 1;
perform pg_temp.kamera();
perform public.kamera_kalp_bilgi(null, '{"kuyruk": 0}');
perform public.kamera_kalp_bilgi(null, '{"kuyruk": 0}');
perform pg_temp.logout();
if (select count(*) from public.notifications
     where tur = 'KAMERA' and link = '/yonetim/ayarlar?kamera=kapali' and profile_id = u_yonetici) <> 1
   or exists (select 1 from public.notifications where tur = 'KAMERA' and profile_id = u_personel) then
  raise exception 'FAIL 171c: 30 dk kapalı kamera Yönetici''ye tek bildirim yazmadı';
end if;
update public.otopark_ayarlari set kamera_aktif = v_bool where id = 1;

raise notice 'PASS 171: kamera girişinin kapanış anı damgalanır (istemci yazamaz); personel ve Yönetici "giriş kapalı, kamera canlı"yı okur, PENDING okuyamaz; 30 dk''dan uzun kapalıyken kalp Yönetici''ye saatte bir bildirim yazar (099)';

--  100  Çözülmemiş kayıttan çıkış, KARTIN saatiyle (sahibi 30.11)
perform pg_temp.logout();
if to_regprocedure('public.istisna_cikis(uuid, uuid, text, public.odeme_yontemi, boolean, integer, text, public.ucretsiz_sebep, text)') is null
   or to_regprocedure('public.istisna_cikis_onizle(uuid, text)') is null
   or to_regprocedure('public.bilet_kapat_saatli(uuid, timestamptz, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)') is null then
  raise exception 'FAIL 172: 100 çalıştırılmadı (istisna_cikis / istisna_cikis_onizle / bilet_kapat_saatli yok)';
end if;
if exists (select 1 from public.biletler b,
                  unnest(array['ZZ172CK01', 'ZZ173CK02', 'ZZ173CK06', 'ZZ174CK03', 'ZZ174CK04', 'ZZ175CK05']) as p(plaka)
            where b.durum = 'ACIK' and (b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka))) then
  raise exception 'FAIL 172: fixture — ZZ172-175 plakalarından birine eşit ya da bir karakter yakın açık bilet var';
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ172CK01', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
perform pg_temp.logout();
v_ts := now() - interval '2 hours';
insert into public.istisnalar (tur, yon, kaynak, islem_id, kaynak_zaman)
values ('OKUNAMADI', 'ORTAK', 'KAMERA', gen_random_uuid(), v_ts)
returning id into v_id;
select public.bilet_ucreti(b, v_ts) into v_ucret from public.biletler b where b.id = v_bilet;

perform pg_temp.login(u_personel);
select * into v_rec from public.istisna_cikis_onizle(v_id, 'zz172 ck01');
if v_rec.bilet_id is distinct from v_bilet or v_rec.cikis_at is distinct from v_ts
   or v_rec.giris_at is distinct from now() - interval '3 hours'
   or v_rec.ucret_kurus is distinct from v_ucret or v_rec.plaka is distinct from 'ZZ172CK01' then
  raise exception 'FAIL 172a: önizleme kartın saatini / ücretini vermedi (% / beklenen % %)', v_rec, v_ts, v_ucret;
end if;
select * into v_rec2 from public.istisna_cikis(v_id, v_bilet, 'ZZ172CK01', 'NAKIT');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'KAPALI' or v_bt.cikis_at is distinct from v_ts or v_bt.ucret_kurus is distinct from v_ucret
   or v_rec2.ucret_kurus is distinct from v_ucret or v_bt.cikis_by is distinct from u_personel then
  raise exception 'FAIL 172b: çıkış kartın saatinde / ücretinde yapılmadı (çıkış %, ücret %, beklenen % %)',
    v_bt.cikis_at, v_bt.ucret_kurus, v_ts, v_ucret;
end if;
if (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
     where bilet_id = v_bilet and durum <> 'REDDEDILDI') is distinct from v_ucret - v_bt.indirim_kurus then
  raise exception 'FAIL 172b: tahsilat ücretle tutmuyor';
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_at = now() and cozuldu_by = u_personel
                  and kapatildi is not true and cozum_notu like 'Çıkış %ZZ172CK01%') then
  raise exception 'FAIL 172c: kart Çözülmüş''e geçmedi (%)',
    (select row(cozuldu_at, cozuldu_by, kapatildi, cozum_notu) from public.istisnalar where id = v_id);
end if;
if not exists (select 1 from public.audit_log
                where action = 'istisna_cikis' and row_id = v_bilet and actor = u_personel
                  and detay ->> 'istisna_id' = v_id::text) then
  raise exception 'FAIL 172c: istisna_cikis audit satırı yok';
end if;
perform pg_temp.login(u_personel);
select count(*) into v_n from public.istisna_cikis_onizle(v_id, 'ZZ172CK01');
if v_n <> 0 then raise exception 'FAIL 172d: çözülmüş kart önizleme döndürdü'; end if;
begin
  perform public.istisna_cikis(v_id, v_bilet, 'ZZ172CK01', 'NAKIT');
  raise exception 'FAIL 172d: çözülmüş karttan ikinci çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten%' then raise exception 'FAIL 172d: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 172: karttan çıkış kartın saatinde yapılır, ücret o ana kadar hesaplanır, tahsilat ücretle tutar; kart Çözülmüş''e geçer (Kapatılan değil), audit yazılır; ikinci kez verilmez (100)';

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ173CK02', gen_random_uuid(), 'KAMERA', now() - interval '4 hours');
perform pg_temp.logout();
v_ts := now() - interval '1 hour';
insert into public.istisnalar (tur, yon, kaynak, islem_id, kaynak_zaman)
values ('YON_BELIRSIZ', 'ORTAK', 'KAMERA', gen_random_uuid(), v_ts)
returning id into v_id;
select public.bilet_ucreti(b, v_ts) into v_ucret from public.biletler b where b.id = v_bilet;
if v_ucret <= 0 then
  raise exception 'FAIL 173: fixture — 3 saatlik kalış ücretsiz çıktı, ödemesiz çıkış sınanamıyor';
end if;
perform pg_temp.login(u_personel);
begin
  perform public.istisna_cikis(v_id, v_bilet, 'ZZ173CK02', 'NAKIT', false);
  raise exception 'FAIL 173a: ödemesiz çıkışa yöntem verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Ödemesiz çıkışta ödeme yöntemi olmaz%' then
    raise exception 'FAIL 173a: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
select * into v_rec2 from public.istisna_cikis(v_id, v_bilet, 'ZZ173CK02', null, false);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'KAPALI' or v_bt.cikis_at is distinct from v_ts or v_bt.ucret_kurus is distinct from v_ucret
   or v_bt.tahsil_kurus <> 0 or v_bt.odeme_yontemi is not null
   or exists (select 1 from public.tahsilatlar where bilet_id = v_bilet) then
  raise exception 'FAIL 173b: ödemesiz çıkış yanlış (çıkış %, ücret %, tahsil %)',
    v_bt.cikis_at, v_bt.ucret_kurus, v_bt.tahsil_kurus;
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_odemesiz_cikis' and row_id = v_bilet and actor = u_personel) then
  raise exception 'FAIL 173b: bilet_odemesiz_cikis audit satırı yok';
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_at is not null and kapatildi is not true) then
  raise exception 'FAIL 173c: ödemesiz çıkışta kart Çözülmüş''e geçmedi';
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ173CK06', gen_random_uuid(), 'KAMERA', now() - interval '4 hours');
perform pg_temp.logout();
v_ts := now() - interval '1 hour';
insert into public.istisnalar (tur, yon, kaynak, islem_id, kaynak_zaman)
values ('OKUNAMADI', 'ORTAK', 'KAMERA', gen_random_uuid(), v_ts)
returning id into v_id;
perform pg_temp.login(u_personel);
begin
  perform public.istisna_cikis(v_id, v_bilet, 'ZZ173CK06', null, false, null, null, 'POLIS', '  ');
  raise exception 'FAIL 173d: notsuz ücretsiz çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Not zorunludur%' then raise exception 'FAIL 173d: beklenmeyen hata (%)', sqlerrm; end if;
end;
select * into v_rec2 from public.istisna_cikis(v_id, v_bilet, 'ZZ173CK06', null, false, null, null,
                                               'POLIS', 'Ekip aracı 173');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'KAPALI' or v_bt.cikis_at is distinct from v_ts or v_bt.ucret_kurus <> 0
   or v_bt.ucretsiz_sebep is distinct from 'POLIS' or v_bt.ucretsiz_not is distinct from 'Ekip aracı 173'
   or v_rec2.ucret_kurus <> 0
   or not exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null and kapatildi is not true) then
  raise exception 'FAIL 173d: karttan ücretsiz çıkış yanlış (çıkış %, ücret %, sebep %)',
    v_bt.cikis_at, v_bt.ucret_kurus, v_bt.ucretsiz_sebep;
end if;

raise notice 'PASS 173: "Sadece çıkış ver" ve "Ücretsiz" karttan kartın saatiyle; ödemesizde yöntem reddedilir, tahsilat yazılmaz, audit yazılır; ücretsizde not zorunlu, ücret 0; kart Çözülmüş (100)';

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ174CK03', gen_random_uuid(), 'KAMERA', now() - interval '1 hour');
v_bilet2 := public.bilet_ac('ZZ174CK04', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
perform pg_temp.logout();
insert into public.istisnalar (tur, yon, kaynak, islem_id, kaynak_zaman)
values ('OKUNAMADI', 'ORTAK', 'KAMERA', gen_random_uuid(), now() - interval '2 hours')
returning id into v_id;
insert into public.istisnalar (tur, yon, kaynak, islem_id, kaynak_zaman)
values ('ICERIDE_BILETSIZ', 'ORTAK', 'KAMERA', gen_random_uuid(), now() - interval '30 minutes')
returning id into v_id2;

perform pg_temp.login(u_personel);
select count(*) into v_n from public.istisna_cikis_onizle(v_id, 'ZZ174XX99');
if v_n <> 0 then raise exception 'FAIL 174a: içeride olmayan plakaya önizleme döndü'; end if;
select count(*) into v_n from public.istisna_cikis_onizle(v_id, 'ZZ174CK03');
if v_n <> 0 then raise exception 'FAIL 174b: girişten önceki kart önizleme döndürdü'; end if;
begin
  perform public.istisna_cikis(v_id, v_bilet, 'ZZ174CK03', 'NAKIT');
  raise exception 'FAIL 174b: girişten önceki kartın saatiyle çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%girişinden (%) önce%' then raise exception 'FAIL 174b: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.istisna_cikis(v_id, v_bilet, 'ZZ174CK04', 'NAKIT');
  raise exception 'FAIL 174c: plakası tutmayan bilet kapatıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Doğru yazdığınızdan emin olun%' then
    raise exception 'FAIL 174c: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
select count(*) into v_n from public.istisna_cikis_onizle(v_id2, 'ZZ174CK04');
if v_n <> 0 then raise exception 'FAIL 174d: Çıkış''ı olmayan kart önizleme döndürdü'; end if;
begin
  perform public.istisna_cikis(v_id2, v_bilet2, 'ZZ174CK04', 'NAKIT');
  raise exception 'FAIL 174d: Çıkış''ı olmayan karttan çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Bu kayıttan çıkış verilemez%' then
    raise exception 'FAIL 174d: beklenmeyen hata (%)', sqlerrm;
  end if;
end;
perform pg_temp.logout();
perform pg_temp.login(u_pending);
begin
  perform * from public.istisna_cikis_onizle(v_id, 'ZZ174CK04');
  raise exception 'FAIL 174e: PENDING önizleme okudu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then raise exception 'FAIL 174e: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.istisna_cikis(v_id, v_bilet2, 'ZZ174CK04', 'NAKIT');
  raise exception 'FAIL 174e: PENDING çıkış verdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then raise exception 'FAIL 174e: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.biletler where id in (v_bilet, v_bilet2) and durum <> 'ACIK')
   or exists (select 1 from public.istisnalar where id in (v_id, v_id2) and cozuldu_at is not null) then
  raise exception 'FAIL 174: reddedilen denemeler bileti ya da kartı değiştirdi';
end if;
perform pg_temp.login(u_personel);
select * into v_rec from public.istisna_cikis_onizle(v_id, 'ZZ174CK04');
if v_rec.bilet_id is distinct from v_bilet2 then
  raise exception 'FAIL 174f: doğru plakaya önizleme dönmedi';
end if;
perform pg_temp.logout();

raise notice 'PASS 174: karttan çıkışta içeride olmayan plaka, girişten önceki kart, tutmayan bilet, Çıkış''ı olmayan kart türü ve PENDING hiçbir şey kapatmaz (100)';

foreach v_txt in array array['public.istisna_cikis(uuid, uuid, text, public.odeme_yontemi, boolean, integer, text, public.ucretsiz_sebep, text)',
                             'public.istisna_cikis_onizle(uuid, text)'] loop
  if has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute')
     or not has_function_privilege('authenticated', v_txt, 'execute') then
    raise exception 'FAIL 175a: % yetkileri yanlış', v_txt;
  end if;
end loop;
v_txt := 'public.bilet_kapat_saatli(uuid, timestamptz, public.odeme_yontemi, integer, text, text, public.kaynak, boolean)';
if has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('authenticated', v_txt, 'execute')
   or has_function_privilege('service_role', v_txt, 'execute') then
  raise exception 'FAIL 175a: bilet_kapat_saatli istemciye açık';
end if;
perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ175CK05', gen_random_uuid(), 'KAMERA', now() - interval '2 hours');
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.bilet_kapat(v_bilet, null, null, null, null, 'MOBIL', false);
perform pg_temp.logout();
if (select cikis_at from public.biletler where id = v_bilet) is distinct from now() then
  raise exception 'FAIL 175b: bilet_kapat şimdiki anla kapatmadı';
end if;

raise notice 'PASS 175: istisna_cikis ve önizlemesi yalnızca giriş yapmışa; bilet_kapat_saatli kimseye açık değil; bilet_kapat şimdiki anla kapatır (100)';

if exists (select 1 from public.biletler b, unnest(array['ZZ176CK07', 'ZZ176XX99', 'ZZ176MN55']) as p(plaka)
            where b.durum = 'ACIK' and (b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka))) then
  raise exception 'FAIL 176: fixture — ZZ176 plakalarına eşit ya da bir karakter yakın açık bilet var';
end if;
perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ176CK07', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
v_bilet2 := public.bilet_ac('ZZ176MN55', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
perform pg_temp.logout();
v_ts := now() - interval '1 hour';
insert into public.istisnalar (tur, yon, kaynak, plaka, islem_id, kaynak_zaman)
values ('ACIK_BILET_YOK', 'ORTAK', 'KAMERA', 'ZZ176XX99', gen_random_uuid(), v_ts)
returning id into v_id;
insert into public.istisnalar (tur, yon, kaynak, plaka, islem_id, kaynak_zaman)
values ('ACIK_BILET_YOK', 'GIRIS', 'KAMERA', 'ZZ176XX99', gen_random_uuid(), v_ts)
returning id into v_id2;

perform pg_temp.login(u_personel);
select * into v_rec from public.istisna_cikis_onizle(v_id, 'ZZ176CK07');
if v_rec.bilet_id is distinct from v_bilet or v_rec.cikis_at is distinct from v_ts then
  raise exception 'FAIL 176a: tek kapı bilet-yok kartında doğru plakaya önizleme dönmedi (%)', v_rec;
end if;
select count(*) into v_n from public.istisna_cikis_onizle(v_id2, 'ZZ176MN55');
if v_n <> 0 then raise exception 'FAIL 176b: giriş şeridindeki bilet-yok kartı önizleme döndürdü'; end if;
begin
  perform public.istisna_cikis(v_id2, v_bilet2, 'ZZ176MN55', null, false);
  raise exception 'FAIL 176b: giriş şeridindeki bilet-yok kartından çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Bu kayıttan çıkış verilemez%' then raise exception 'FAIL 176b: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform public.istisna_cikis(v_id, v_bilet, 'ZZ176CK07', null, false);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'KAPALI' or v_bt.cikis_at is distinct from v_ts then
  raise exception 'FAIL 176c: doğru plakalı bilet kartın saatinde kapanmadı (% %)', v_bt.durum, v_bt.cikis_at;
end if;
if not exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null and kapatildi is not true) then
  raise exception 'FAIL 176c: kart Çözülmüş''e geçmedi';
end if;
if (select durum from public.biletler where id = v_bilet2) <> 'ACIK'
   or exists (select 1 from public.istisnalar where id = v_id2 and cozuldu_at is not null) then
  raise exception 'FAIL 176b: reddedilen deneme bileti ya da kartı değiştirdi';
end if;

raise notice 'PASS 176: tek kapı "çıkan aracın açık bileti yok" kartında doğru plakayla kartın saatinde çıkış; kart Çözülmüş; giriş şeridindeki aynı kart çıkış vermez (100)';

--  177  Karttan açılan her bilet kartın yakın planını taşır (101)
perform pg_temp.logout();
if to_regprocedure('public.biletler_yakin_karttan()') is null then
  raise exception 'FAIL 177a: biletler_yakin_karttan yok — 101 koşulmamış';
end if;
if has_function_privilege('anon', 'public.biletler_yakin_karttan()', 'execute')
   or has_function_privilege('authenticated', 'public.biletler_yakin_karttan()', 'execute')
   or has_function_privilege('service_role', 'public.biletler_yakin_karttan()', 'execute') then
  raise exception 'FAIL 177a: biletler_yakin_karttan çağrılabiliyor';
end if;
if exists (select 1 from public.biletler b, unnest(array['ZZ177KA01', 'ZZ177KB02', 'ZZ177TL03']) as p(plaka)
            where b.durum = 'ACIK' and (b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka))) then
  raise exception 'FAIL 177: fixture — ZZ177 plakalarından birine yakın açık bilet var';
end if;
v_islem := gen_random_uuid();
v_id := public.istisna_yaz('ACIK_BILET_YOK', 'ORTAK', 'ZZ177KA01', 'KAMERA', v_islem,
                           null, null, now());
perform pg_temp.kamera();
perform public.kamera_foto_bagla(v_islem, null, null, 'kamera/' || v_islem::text || '.jpg',
                                 'kamera/' || v_islem::text || '-yakin.jpg');
v_bilet := public.bilet_ac('ZZ177KA01', gen_random_uuid(), 'KAMERA', now() - interval '1 hour',
                           'kamera/' || v_islem::text || '.jpg');
perform pg_temp.logout();
if (select giris_yakin from public.biletler where id = v_bilet)
   is distinct from 'kamera/' || v_islem::text || '-yakin.jpg' then
  raise exception 'FAIL 177b: karttan açılan bilet yakın planı taşımıyor';
end if;
v_islem := gen_random_uuid();
v_id2 := public.istisna_yaz('ACIK_BILET_YOK', 'ORTAK', 'ZZ177KB02', 'KAMERA', v_islem,
                            null, null, now());
perform pg_temp.kamera();
perform public.kamera_foto_bagla(v_islem, null, null, 'kamera/' || v_islem::text || '.jpg');
v_bilet2 := public.bilet_ac('ZZ177KB02', gen_random_uuid(), 'KAMERA', now() - interval '1 hour',
                            'kamera/' || v_islem::text || '.jpg');
perform pg_temp.logout();
if (select giris_yakin from public.biletler where id = v_bilet2) is not null then
  raise exception 'FAIL 177c: yakın planı olmayan karttan bilete yakın plan yazıldı';
end if;
perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ177TL03', gen_random_uuid(), 'MOBIL', null,
                            to_char(now(), 'YYYY-MM-DD') || '/giris-ZZ177TL03-abcd1234.jpg');
perform pg_temp.logout();
if (select giris_yakin from public.biletler where id = v_bilet2) is not null then
  raise exception 'FAIL 177c: telefon fotoğraflı bilete yakın plan yazıldı';
end if;

raise notice 'PASS 177: karttan açılan bilet kartın yakın planını taşır (101 tetiği); yakın planı olmayan kart ve telefon fotoğrafı boş kalır; tetik fonksiyonu kapalı';

--  178  Eski açık bilet, çıkış kartının saatinde kapanır (102)
perform pg_temp.logout();
if exists (select 1 from public.biletler b,
                  unnest(array['ZZ178MB01', 'ZZ178CD02', 'ZZ178EF03', 'ZZ178GH04',
                               'ZZ178JK05']) as p(plaka)
            where b.durum = 'ACIK' and (b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka)))
   or exists (select 1 from public.istisnalar i,
                     unnest(array['ZZ178MB01', 'ZZ178CD02', 'ZZ178EF03', 'ZZ178GH04',
                                  'ZZ178JK05']) as p(plaka)
               where i.cozuldu_at is null
                 and (coalesce(i.plaka, public.normalize_plaka(i.ham_yanit ->> 'tahmin')) = p.plaka
                      or public.plaka_yakin(coalesce(i.plaka, public.normalize_plaka(i.ham_yanit ->> 'tahmin')),
                                            p.plaka))) then
  raise exception 'FAIL 178: fixture — ZZ178 plakalarına yakın açık bilet ya da kart var';
end if;
update public.otopark_ayarlari
   set tek_kapi_giris_yoksay_dk = 2, tek_kapi_cikis_yoksay_dk = 5, kamera_gecikme_limiti_dk = 720
 where id = 1;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ178MB01', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
v_islem := gen_random_uuid();
v_ts := now() - interval '2 hours';
v_id := public.kamera_okunamadi('ORTAK', v_islem, v_ts, 'ZZ178HB01', 1.0, '{}'::jsonb);
perform public.kamera_foto_bagla(v_islem, null, null, 'kamera/' || v_islem::text || '.jpg',
                                 'kamera/' || v_islem::text || '-yakin.jpg');
select public.kamera_tek_kapi('ZZ178MB01', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
if v_id is null
   or v_json ->> 'karar' is distinct from 'GIRIS'
   or v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI' then
  raise exception 'FAIL 178a: emin giriş eski bileti kapatıp yeni bilet açmadı (%)', v_json;
end if;
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'KAPALI' or v_bt.cikis_at is distinct from v_ts
   or v_bt.ucret_kurus is distinct from public.bilet_ucreti(v_bt, v_ts)
   or v_bt.tahsil_kurus <> 0 or v_bt.odeme_yontemi is not null
   or v_bt.cikis_foto is distinct from 'kamera/' || v_islem::text || '.jpg'
   or v_bt.cikis_yakin is distinct from 'kamera/' || v_islem::text || '-yakin.jpg'
   or v_bt.notlar not like 'Kamera: çıkışı kartın saatinde (%)%' then
  raise exception 'FAIL 178a: eski bilet kartın saatinde, fotoğrafıyla ve notla kapanmadı (% % % %)',
    v_bt.durum, v_bt.cikis_at, v_bt.cikis_foto, v_bt.notlar;
end if;
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_at is not null
                  and cozum_notu like '%ZZ178MB01 bileti bu kartın saatinde kapandı%') then
  raise exception 'FAIL 178a: kart çözülmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'kamera_cikis_gorulmedi' and row_id = v_bilet
                  and detay ->> 'kart' = v_id::text and detay ->> 'kart_plaka' = 'ZZ178HB01') then
  raise exception 'FAIL 178a: denetim kaydı kartı taşımıyor';
end if;
if not exists (select 1 from public.notifications
                where tur::text = 'KAMERA_HAREKET' and baslik = 'Çıkışı görülmedi'
                  and link = '/gise/bilet/' || v_bilet) then
  raise exception 'FAIL 178a: Yönetici bilgilenmedi';
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ178CD02', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '3 hours',
                                'ZZ178C002', 0.9, '{}'::jsonb);
v_id2 := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '2 hours',
                                 'ZZ178CD02', 0.9, '{}'::jsonb);
select public.kamera_tek_kapi('ZZ178CD02', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI'
   or v_bt.cikis_at is distinct from v_bt.giris_at or v_bt.cikis_foto is not null
   or v_bt.notlar not like 'Kamera: çıkışı görülmedi%'
   or exists (select 1 from public.istisnalar where id in (v_id, v_id2) and cozuldu_at is not null) then
  raise exception 'FAIL 178b: iki kartta biri seçildi (% %)', v_bt.cikis_at, v_json;
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ178EF03', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
v_bilet2 := public.bilet_ac('ZZ178EF09', gen_random_uuid(), 'KAMERA', now() - interval '4 hours');
v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '6 hours',
                                'ZZ178EP03', 0.9, '{}'::jsonb);
v_id2 := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '3 hours',
                                 'ZZ178EP03', 0.9, jsonb_build_object('hareket', 'GIRDI'));
v_islem := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '2 hours',
                                   'ZZ178EF09', 0.9, '{}'::jsonb);
select public.kamera_tek_kapi('ZZ178EF03', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI'
   or v_bt.cikis_at is distinct from v_bt.giris_at
   or exists (select 1 from public.istisnalar
               where id in (v_id, v_id2, v_islem) and cozuldu_at is not null)
   or (select durum from public.biletler where id = v_bilet2) <> 'ACIK' then
  raise exception 'FAIL 178c: sayılmaması gereken bir kart kullanıldı (% %)', v_bt.cikis_at, v_json;
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ178GH04', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '3 hours',
                                'ZZ178GN04', 0.9, '{}'::jsonb);
select public.kamera_tek_kapi('ZZ178GH04', gen_random_uuid(), now() - interval '1 hour',
                              null, null, 'ICERIDE') into v_json2;
select public.kamera_tek_kapi('ZZ178GH04', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
if v_json2 ->> 'sebep' is distinct from 'ICERIDE_ACIK'
   or v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI'
   or (select cikis_at from public.biletler where id = v_bilet) is distinct from now() - interval '1 hour'
   or exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 178d: içeride görülmeden önceki kart kullanıldı (%)', v_json;
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ178JK05', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
v_islem := gen_random_uuid();
v_ts := now() - interval '2 hours';
select public.kamera_tek_kapi('ZZ178JK06', v_islem, v_ts, null, null, 'CIKTI') into v_json2;
perform public.kamera_foto_bagla(v_islem, null, null, 'kamera/' || v_islem::text || '.jpg');
select public.kamera_tek_kapi('ZZ178JK05', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_json2 ->> 'sebep' is distinct from 'BENZER_ACIK'
   or v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI'
   or v_bt.cikis_at is distinct from v_ts
   or v_bt.cikis_foto is distinct from 'kamera/' || v_islem::text || '.jpg'
   or v_bt.cikis_yakin is not null
   or exists (select 1 from public.istisnalar
               where islem_id = v_islem and tur::text = 'YON_BELIRSIZ' and cozuldu_at is null) then
  raise exception 'FAIL 178e: YON_BELIRSIZ kartının saati kullanılmadı (% % %)', v_json2, v_json, v_bt.cikis_at;
end if;

v_txt := 'public.kamera_eski_bileti_kapat(uuid, timestamptz)';
if has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('authenticated', v_txt, 'execute')
   or has_function_privilege('service_role', v_txt, 'execute') then
  raise exception 'FAIL 178f: kamera_eski_bileti_kapat çağrılabiliyor';
end if;

raise notice 'PASS 178: emin girişte eski bilet tek uygun çıkış kartının saatinde, kartın fotoğrafıyla kapanır, kart çözülür; iki kart, girişten önceki, GIRDI yönlü, başka bilete birebir ya da içeride görülmeden önceki kart sayılmaz (102)';

--  179  Çözülmemiş kaydı kapatmak sebep ister (103)
perform pg_temp.logout();
v_id := public.istisna_yaz('OKUNAMADI', 'ORTAK', null, 'KAMERA', gen_random_uuid(),
                           null, null, now() - interval '5 minutes');
foreach v_txt2 in array array['', '   '] loop
  foreach v_id2 in array array[u_personel, u_yonetici] loop
    perform pg_temp.login(v_id2);
    begin
      perform public.istisna_coz(v_id, v_txt2);
      raise exception 'FAIL 179a: sebepsiz kapatma kabul edildi (%)', quote_literal(v_txt2);
    exception when others then
      if sqlerrm like 'FAIL%' then raise; end if;
      if sqlerrm not like '%sebep%' then
        raise exception 'FAIL 179a: beklenmeyen hata (%)', sqlerrm;
      end if;
    end;
    perform pg_temp.logout();
  end loop;
end loop;
perform pg_temp.login(u_personel);
begin
  perform public.istisna_coz(v_id, null);
  raise exception 'FAIL 179a: null sebeple kapatma kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%sebep%' then raise exception 'FAIL 179a: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 179a: reddedilen deneme kartı kapattı';
end if;
perform pg_temp.login(u_yonetici);
perform public.istisna_coz(v_id, '  Polis aracı, park etmedi  ');
perform pg_temp.logout();
if not exists (select 1 from public.istisnalar
                where id = v_id and cozuldu_at is not null and cozuldu_by = u_yonetici
                  and kapatildi is true and cozum_notu = 'Polis aracı, park etmedi') then
  raise exception 'FAIL 179b: sebepli kapatma kaydı kapatmadı ya da sebebi yazmadı';
end if;
if not has_function_privilege('authenticated', 'public.istisna_coz(uuid, text)', 'execute')
   or has_function_privilege('anon', 'public.istisna_coz(uuid, text)', 'execute')
   or has_function_privilege('service_role', 'public.istisna_coz(uuid, text)', 'execute') then
  raise exception 'FAIL 179c: istisna_coz yetkileri değişti';
end if;

raise notice 'PASS 179: çözülmemiş kaydı kapatmak Personel ve Yönetici için sebep ister; boş sebep reddedilir, kart açık kalır (103)';

--  180  "Sadece çıkış ver" tam fiyatı borç yazar (104 → 110)
perform pg_temp.logout();
select * into v_tr from public.tarifeler where gecerli_bitis is null;
perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(5, 0, 0, 0, 20000, 'KADEMELI', 0,
  '[{"dakika":120,"kurus":20000},{"dakika":360,"kurus":45000},{"dakika":1440,"kurus":70000}]'::jsonb,
  null);
perform pg_temp.logout();

perform pg_temp.login(u_personel);
v_bilet  := public.bilet_ac('ZZ180AS1', gen_random_uuid());
v_bilet2 := public.bilet_ac('ZZ180AS2', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '5 hours' where id in (v_bilet, v_bilet2);

perform pg_temp.login(u_personel);
select b.ucret_kurus, b.tahsil_kurus into v_n, v_n2
  from public.bilet_kapat(v_bilet, null, null, null, null, 'MOBIL', false) b;
perform pg_temp.logout();
if v_n is distinct from 45000 or v_n2 is distinct from 0
   or not exists (select 1 from public.biletler
                   where id = v_bilet and durum = 'KAPALI' and ucret_kurus = 45000
                     and tahsil_kurus = 0 and asim_karar is null and ucret_degistirildi = false) then
  raise exception 'FAIL 180a: ödemesiz çıkış tam fiyatla kapanmadı (% / %)', v_n, v_n2;
end if;
perform pg_temp.login(u_personel);
v_n := public.bilet_tahsil(v_bilet, 'NAKIT');
perform pg_temp.logout();
if v_n is distinct from 45000
   or not exists (select 1 from public.biletler
                   where id = v_bilet and ucret_kurus = 45000 and tahsil_kurus = 45000 and asim_karar is null) then
  raise exception 'FAIL 180b: ödeme tam fiyatla toplanmadı (%)', v_n;
end if;
v_islem := gen_random_uuid();
insert into public.istisnalar (tur, yon, kaynak, islem_id, kaynak_zaman)
values ('OKUNAMADI', 'ORTAK', 'KAMERA', v_islem, now() - interval '1 hour')
returning id into v_id;
perform pg_temp.login(u_personel);
select c.ucret_kurus, c.tahsil_kurus into v_n, v_n2
  from public.istisna_cikis(v_id, v_bilet2, 'ZZ180AS2', null, false) c;
perform pg_temp.logout();
if v_n is distinct from 45000 or v_n2 is distinct from 0
   or not exists (select 1 from public.biletler
                   where id = v_bilet2 and durum = 'KAPALI' and cikis_at = now() - interval '1 hour'
                     and ucret_kurus = 45000 and asim_karar is null)
   or not exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 180c: karttan ödemesiz çıkış kartın saatinde tam fiyatla geçmedi (% / %)', v_n, v_n2;
end if;

raise notice 'PASS 180: "Sadece çıkış ver" tam fiyatı borç yazar, ödeme karar beklemeden toplanır; karttan da aynı (110)';

--  181  Kartın çıkış önizlemesi kartın saatindeki tam fiyat (110)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ181AS1', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '8 hours' where id = v_bilet;
v_islem := gen_random_uuid();
insert into public.istisnalar (tur, yon, kaynak, islem_id, kaynak_zaman)
values ('OKUNAMADI', 'ORTAK', 'KAMERA', v_islem, now() - interval '4 hours')
returning id into v_id;
perform pg_temp.login(u_personel);
select o.ucret_kurus, o.asim into v_n, v_bool from public.istisna_cikis_onizle(v_id, 'ZZ181AS1') o;
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_n is distinct from 45000 or v_bool is distinct from false or v_ucret is distinct from 70000 then
  raise exception 'FAIL 181: kart önizlemesi kartın saatinde tam fiyat değil (% / % / %)', v_n, v_bool, v_ucret;
end if;

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
  v_tr.yikama_kurus, v_tr.ticari_kurus);
perform pg_temp.logout();

raise notice 'PASS 181: kartın çıkış önizlemesi kartın saatindeki tam fiyatı verir, aşım beklemez (110)';

--  182  Emin girişte eski bilet her müşteride kendiliğinden kapanır (137)
perform pg_temp.logout();
update public.otopark_ayarlari
   set tek_kapi_giris_yoksay_dk = 2, tek_kapi_cikis_yoksay_dk = 5, kamera_gecikme_limiti_dk = 720
 where id = 1;
insert into public.misafirler (plaka, ucret_kurus) values ('ZZ182MS1', 5000);
insert into public.abonmanlar (plaka, musteri_ad, baslangic, bitis, ucret_kurus)
values ('ZZ182AB1', 'Smoke 182', (now() at time zone 'Europe/Istanbul')::date - 1,
        (now() at time zone 'Europe/Istanbul')::date + 30, 0);

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ182NR1', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
v_islem := gen_random_uuid();
select public.kamera_tek_kapi('ZZ182NR1', v_islem, now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'GIRIS' or v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI'
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'KAPALI'
                   and tahsil_kurus = 0 and cikis_kaynak = 'KAMERA')
   or (select count(*) from public.biletler where plaka = 'ZZ182NR1' and durum = 'ACIK') <> 1
   or exists (select 1 from public.istisnalar where islem_id = v_islem)
   or not exists (select 1 from public.notifications
                   where baslik = 'Çıkışı görülmedi' and link = '/gise/bilet/' || v_bilet) then
  raise exception 'FAIL 182a: normal eski bilet kapanıp yenisi açılmadı (%)', v_json;
end if;

perform pg_temp.kamera();
v_bilet2 := public.bilet_ac('ZZ182MS1', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
v_id2 := public.bilet_ac('ZZ182AB1', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
select public.kamera_tek_kapi('ZZ182MS1', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json;
select public.kamera_tek_kapi('ZZ182AB1', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json2;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI'
   or v_json2 ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI'
   or not exists (select 1 from public.biletler
                   where id = v_bilet2 and durum = 'KAPALI' and misafir_kurus = 5000)
   or not exists (select 1 from public.biletler
                   where id = v_id2 and durum = 'KAPALI' and abonman_id is not null) then
  raise exception 'FAIL 182b: misafir / abone eski bileti kapanmadı (% / %)', v_json, v_json2;
end if;

perform pg_temp.kamera();
v_bilet2 := public.bilet_ac('ZZ182NR2', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
v_islem := gen_random_uuid();
v_id2 := public.kamera_okunamadi('ORTAK', v_islem, now() - interval '1 hour', null, null,
                                 jsonb_build_object('hareket', 'GIRDI'));
select public.kamera_tek_kapi('ZZ182NR2', gen_random_uuid(), now(), null,
                              jsonb_build_object('giris_islem_id', v_islem::text), 'ICERIDE') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI'
   or not exists (select 1 from public.biletler where id = v_bilet2 and durum = 'KAPALI')
   or not exists (select 1 from public.biletler where plaka = 'ZZ182NR2' and durum = 'ACIK' and islem_id = v_islem)
   or not exists (select 1 from public.istisnalar where id = v_id2 and cozuldu_at is not null) then
  raise exception 'FAIL 182c: giriş kartı yolu normal bileti kapatıp yenisini açmadı (%)', v_json;
end if;

raise notice 'PASS 182: emin girişte eski açık bilet normal, abonman ve misafirde kendiliğinden kapanır, yenisi açılır (137)';

--  183  "Giren aracın eski bileti açık" kartında Çıkış yeni bileti de açar
perform pg_temp.logout();
v_bilet := public.bilet_ac('ZZ183NR1', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
v_islem := gen_random_uuid();
perform public.istisna_yaz('GIRISTE_ACIK_BILET', 'ORTAK', 'ZZ183NR1', 'KAMERA', v_islem,
                           null, null, now(), array[v_bilet]);
select id into v_id from public.istisnalar where islem_id = v_islem;
perform pg_temp.login(u_personel);
select c.yeni_bilet_id into v_id2
  from public.istisna_cikis(v_id, v_bilet, 'ZZ183NR1', null, false) c;
perform pg_temp.logout();
select i.islem_id, i.kaynak_zaman into v_islem, v_ts from public.istisnalar i where i.id = v_id;
if v_id2 is null
   or not exists (select 1 from public.biletler
                   where id = v_bilet and durum = 'KAPALI' and cikis_at = v_ts)
   or not exists (select 1 from public.biletler
                   where id = v_id2 and plaka = 'ZZ183NR1' and durum = 'ACIK'
                     and giris_at = v_ts and islem_id = v_islem
                     and notlar = 'Kamera: eski bileti açıkken girdi (kart)')
   or (select count(*) from public.biletler where plaka = 'ZZ183NR1' and durum = 'ACIK') <> 1
   or not exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 183a: kartın Çıkış''ı eski bileti kapatıp yenisini kartın saatinden açmadı (%)', v_id2;
end if;
perform pg_temp.login(u_personel);
begin
  perform public.istisna_cikis(v_id, v_id2, 'ZZ183NR1', null, false);
  raise exception 'FAIL 183b: aynı kartla ikinci çıkış verildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten çözülmüş%' then raise exception 'FAIL 183b: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();
v_islem := gen_random_uuid();
insert into public.istisnalar (tur, yon, kaynak, islem_id, kaynak_zaman)
values ('OKUNAMADI', 'ORTAK', 'KAMERA', v_islem, now())
returning id into v_id;
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ183OK1', gen_random_uuid());
select c.yeni_bilet_id into v_id2 from public.istisna_cikis(v_id, v_bilet, 'ZZ183OK1', null, false) c;
perform pg_temp.logout();
if v_id2 is not null or exists (select 1 from public.biletler where plaka = 'ZZ183OK1' and durum = 'ACIK') then
  raise exception 'FAIL 183c: GIRISTE_ACIK_BILET olmayan kartta yeni bilet açıldı';
end if;

raise notice 'PASS 183: "Giren aracın eski bileti açık" kartında Çıkış eski bileti kartın saatinde kapatır, yeni bileti aynı saatten kartın kimliğiyle açar; ikinci dokunuş reddedilir (104)';

--  184  "Çıkan aracın açık bileti yok" kartından girişi görülmemiş çıkış
v_islem := gen_random_uuid();
v_ts := date_trunc('minute', now()) - interval '1 hour';           -- kartın saati
v_id := public.istisna_yaz('ACIK_BILET_YOK', 'ORTAK', 'ZZ184KP1', 'KAMERA', v_islem,
                           null, null, v_ts);

perform pg_temp.login(u_personel);
v_bilet := public.istisna_girissiz_bilet_ac(v_id, 'ZZ184KP1', v_ts - interval '3 hours',
                                            '  Girişi görülmedi ');
perform pg_temp.logout();
if v_bilet is null
   or not exists (select 1 from public.biletler
                   where id = v_bilet and plaka = 'ZZ184KP1' and durum = 'ACIK'
                     and giris_at = v_ts - interval '3 hours' and islem_id = v_islem) then
  raise exception 'FAIL 184a: yazılan saatle bilet açılmadı (%)', v_bilet;
end if;
if not exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is null) then
  raise exception 'FAIL 184a: kart çıkıştan önce kapandı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_giris_duzeltildi' and row_id = v_bilet
                  and detay ->> 'sebep' = 'Girişi görülmedi') then
  raise exception 'FAIL 184a: giriş saatinin denetim kaydı yok';
end if;

perform pg_temp.login(u_personel);
v_id2 := public.istisna_girissiz_bilet_ac(v_id, 'ZZ184KP1', v_ts - interval '3 hours', 'x');
perform pg_temp.logout();
if v_id2 is distinct from v_bilet
   or (select count(*) from public.biletler where plaka = 'ZZ184KP1') <> 1 then
  raise exception 'FAIL 184b: ikinci dokunuş ikinci bilet açtı (%)', v_id2;
end if;

perform pg_temp.login(u_personel);
perform public.istisna_cikis(v_id, v_bilet, 'ZZ184KP1', null, false);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and durum = 'KAPALI' and cikis_at = v_ts)
   or not exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is not null) then
  raise exception 'FAIL 184c: çıkış kartın saatinde yapılmadı';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.istisna_girissiz_bilet_ac(v_id, 'ZZ184KP1', v_ts - interval '2 hours', 'x');
  raise exception 'FAIL 184d: çözülmüş karttan bilet açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten çözülmüş%' then raise exception 'FAIL 184d: yanlış ret sebebi: %', sqlerrm; end if;
end;
perform pg_temp.logout();

v_islem := gen_random_uuid();
v_id := public.istisna_yaz('ACIK_BILET_YOK', 'ORTAK', 'ZZ184KP2', 'KAMERA', v_islem,
                           null, null, v_ts);
v_id2 := public.istisna_yaz('ICERIDE_BILETSIZ', 'ORTAK', 'ZZ184KP3', 'KAMERA', gen_random_uuid(),
                            null, null, v_ts);
perform pg_temp.login(u_personel);
begin
  perform public.istisna_girissiz_bilet_ac(v_id, 'ZZ184KP2', v_ts + interval '1 minute', 'x');
  raise exception 'FAIL 184e: kartın saatinden sonraki girişle bilet açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%kartın saatinden önce%' then raise exception 'FAIL 184e: yanlış ret sebebi: %', sqlerrm; end if;
end;
begin
  perform public.istisna_girissiz_bilet_ac(v_id, 'ZZ184KP2', v_ts - interval '1 hour', '  ');
  raise exception 'FAIL 184e: sebepsiz bilet açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
v_bilet := public.bilet_ac('ZZ184KP2', gen_random_uuid());
begin
  perform public.istisna_girissiz_bilet_ac(v_id, 'ZZ184KP2', v_ts - interval '1 hour', 'x');
  raise exception 'FAIL 184e: açık bileti olan plakaya ikinci bilet açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%açık bileti var%' then raise exception 'FAIL 184e: yanlış ret sebebi: %', sqlerrm; end if;
end;
begin
  perform public.istisna_girissiz_bilet_ac(v_id2, 'ZZ184KP3', v_ts - interval '1 hour', 'x');
  raise exception 'FAIL 184e: başka türden karttan bilet açıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Bu kayıttan giriş açılamaz%' then raise exception 'FAIL 184e: yanlış ret sebebi: %', sqlerrm; end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.biletler where plaka = 'ZZ184KP3')
   or (select count(*) from public.biletler where plaka = 'ZZ184KP2') <> 1
   or not exists (select 1 from public.istisnalar where id = v_id and cozuldu_at is null) then
  raise exception 'FAIL 184e: reddedilen deneme iz bıraktı';
end if;

perform pg_temp.login(u_pending);
begin
  perform public.istisna_girissiz_bilet_ac(v_id, 'ZZ184KP4', v_ts - interval '1 hour', 'x');
  raise exception 'FAIL 184f: PENDING kullanıcı bilet açtı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
if has_function_privilege('anon', 'public.istisna_girissiz_bilet_ac(uuid, text, timestamptz, text)', 'execute')
   or has_function_privilege('service_role', 'public.istisna_girissiz_bilet_ac(uuid, text, timestamptz, text)', 'execute')
   or not has_function_privilege('authenticated', 'public.istisna_girissiz_bilet_ac(uuid, text, timestamptz, text)', 'execute') then
  raise exception 'FAIL 184f: istisna_girissiz_bilet_ac yetkileri yanlış';
end if;

raise notice 'PASS 184: "Çıkan aracın açık bileti yok" kartında giriş saatiyle Çıkış — bilet o saatten açılır, kart açık kalır, kartın Çıkış''ı kartın saatinde kapatır; ileri saat, sebepsiz, açık bileti olan plaka ve başka kart reddedilir (105)';

--  185  Kartın Çıkış'ı kartın fotoğrafını bilete yazar (106)
if exists (select 1 from public.biletler b,
                  unnest(array['ZZ185FT1', 'ZZ185FT2', 'ZZ185FT3']) as p(plaka)
            where b.durum = 'ACIK' and (b.plaka = p.plaka or public.plaka_yakin(b.plaka, p.plaka))) then
  raise exception 'FAIL 185: fixture — ZZ185 plakalarından birine eşit ya da bir karakter yakın açık bilet var';
end if;
v_ts := date_trunc('minute', now()) - interval '1 hour';           -- kartların saati

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ185FT1', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
perform pg_temp.logout();
v_id := public.istisna_yaz('OKUNAMADI', 'ORTAK', null, 'KAMERA', gen_random_uuid(),
                           '{"hareket":"CIKTI"}'::jsonb, 'kamera/zz185a.jpg', v_ts);
update public.istisnalar set yakin_path = 'kamera/zz185a-yakin.jpg' where id = v_id;
perform pg_temp.login(u_personel);
perform public.istisna_cikis(v_id, v_bilet, 'ZZ185FT1', 'NAKIT');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'KAPALI' or v_bt.cikis_at is distinct from v_ts
   or v_bt.cikis_foto is distinct from 'kamera/zz185a.jpg'
   or v_bt.cikis_yakin is distinct from 'kamera/zz185a-yakin.jpg' then
  raise exception 'FAIL 185a: kartın fotoğrafı bilete yazılmadı (durum %, çıkış %, foto %, yakın %)',
    v_bt.durum, v_bt.cikis_at, v_bt.cikis_foto, v_bt.cikis_yakin;
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ185FT2', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
perform pg_temp.logout();
v_id := public.istisna_yaz('OKUNAMADI', 'ORTAK', null, 'KAMERA', gen_random_uuid(),
                           '{"hareket":"CIKTI"}'::jsonb, 'kamera/zz185b.jpg', v_ts);
perform pg_temp.login(u_personel);
perform public.istisna_cikis(v_id, v_bilet, 'ZZ185FT2', null, false, null, null, 'POLIS', 'Polis aracı');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'KAPALI' or v_bt.ucret_kurus <> 0
   or v_bt.cikis_foto is distinct from 'kamera/zz185b.jpg' or v_bt.cikis_yakin is not null then
  raise exception 'FAIL 185b: Ücretsiz karttan çıkışta fotoğraf yok ya da ücret 0 değil (foto %, yakın %, ücret %)',
    v_bt.cikis_foto, v_bt.cikis_yakin, v_bt.ucret_kurus;
end if;

perform pg_temp.kamera();
v_bilet := public.bilet_ac('ZZ185FT3', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
perform pg_temp.logout();
v_id := public.istisna_yaz('OKUNAMADI', 'ORTAK', null, 'KAMERA', gen_random_uuid(),
                           '{"hareket":"CIKTI"}'::jsonb, null, v_ts);
perform pg_temp.login(u_personel);
perform public.istisna_cikis(v_id, v_bilet, 'ZZ185FT3', null, false);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'KAPALI' or v_bt.cikis_foto is not null or v_bt.cikis_yakin is not null then
  raise exception 'FAIL 185c: fotoğrafsız kartla çıkış yanlış (durum %, foto %, yakın %)',
    v_bt.durum, v_bt.cikis_foto, v_bt.cikis_yakin;
end if;

begin
  update public.biletler set cikis_foto = 'kamera/baska.jpg' where id = v_bilet;
  raise exception 'FAIL 185d: kapanmış bilete sonradan çıkış fotoğrafı yazıldı (bayrak kaldı)';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Kapanmış bilet değiştirilemez%' then
    raise exception 'FAIL 185d: beklenmeyen hata (%)', sqlerrm;
  end if;
end;

select count(*) into v_n
  from public.audit_log a
  join public.istisnalar i on i.id = (a.detay ->> 'istisna_id')::uuid
  join public.biletler b on b.id = a.row_id
 where a.action = 'istisna_cikis'
   and a.created_at < now()
   and b.cikis_at = (a.detay ->> 'cikis_at')::timestamptz
   and i.foto_path is not null
   and b.durum = 'KAPALI' and b.cikis_foto is null
   and b.created_at >= now() - interval '1 day';
if v_n <> 0 then
  raise exception 'FAIL 185e: karttan kapanmış % biletin çıkış fotoğrafı boş', v_n;
end if;
select string_agg(b.plaka || ' (' || b.durum::text || ', kart ' || i.tur::text
                  || case when b.cikis_at is distinct from (a.detay ->> 'cikis_at')::timestamptz
                          then ', çıkış sonra değişti' else '' end || ')', ', ')
  into v_txt
  from public.audit_log a
  join public.istisnalar i on i.id = (a.detay ->> 'istisna_id')::uuid
  join public.biletler b on b.id = a.row_id
 where a.action = 'istisna_cikis' and a.created_at = now()
   and i.foto_path is not null and b.cikis_foto is null;
if v_txt is not null then
  raise notice '185e not: bu koşuda kartı fotoğraflı, bileti fotoğrafsız: %', v_txt;
end if;

raise notice 'PASS 185: kartın Çıkış''ı kartın fotoğrafını ve yakın planını biletin çıkışına yazar (ödemeli, Ücretsiz, Sadece çıkış); fotoğrafsız kart hata vermez; kapanmış bilet sonra yine değişmez; eski karttan çıkışlar dolduruldu (106)';

--  186  Gişe listelerinin sırası: liste_sirasi (107)
if public.liste_sirasi(jsonb_populate_record(null::public.biletler, '{}'::jsonb)) <> 1 then
  raise exception 'FAIL 186a: normal bilet 1 değil';
end if;
if public.liste_sirasi(jsonb_populate_record(null::public.biletler, '{"misafir_kurus": 5000}'::jsonb)) <> 1 then
  raise exception 'FAIL 186b: Sabit ücretli bilet 1 değil (normalle birlikte olmalı)';
end if;
if public.liste_sirasi(jsonb_populate_record(null::public.biletler, '{"misafir_kurus": 0}'::jsonb)) <> 2 then
  raise exception 'FAIL 186c: Misafir bilet 2 değil';
end if;
if public.liste_sirasi(jsonb_populate_record(null::public.biletler,
     jsonb_build_object('abonman_id', gen_random_uuid()))) <> 3 then
  raise exception 'FAIL 186d: Abonman bilet 3 değil';
end if;
if not has_function_privilege('authenticated', 'public.liste_sirasi(public.biletler)', 'execute')
   or has_function_privilege('anon', 'public.liste_sirasi(public.biletler)', 'execute')
   or has_function_privilege('service_role', 'public.liste_sirasi(public.biletler)', 'execute') then
  raise exception 'FAIL 186e: liste_sirasi yalnızca authenticated''a açık olmalı';
end if;
perform pg_temp.login(u_personel);
perform b.id from public.biletler b order by public.liste_sirasi(b), b.cikis_at desc nulls last limit 1;
perform pg_temp.logout();

raise notice 'PASS 186: liste_sirasi — normal ve Sabit ücretli 1, Misafir 2, Abonman 3; yalnızca authenticated (107)';

--  187  "Ticari araç" artık "Büyük araç" (107)
select string_agg(p.proname, ', ') into v_txt
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.prosrc ilike '%ticari araç%';
if v_txt is not null then
  raise exception 'FAIL 187: sunucu mesajında hâlâ "ticari araç" var: %', v_txt;
end if;

raise notice 'PASS 187: sunucu mesajlarında "ticari araç" kalmadı — Büyük araç (107)';

--  188  Otopark ücreti açılır / kapanır (108)
perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(0, 20000, 10000, 0, 50000, 'SURELI', 0, null, 15000, 10000);
perform pg_temp.logout();

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ188OT1', gen_random_uuid());
begin
  perform public.bilet_otopark(v_bilet, false);
  raise exception 'FAIL 188a: yıkamasız bilette otopark ücreti kaldırıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%oto yıkama%' then raise exception 'FAIL 188a: beklenmeyen hata (%)', sqlerrm; end if;
end;

perform public.bilet_yikama(v_bilet, true);
v_txt := public.bilet_otopark(v_bilet, false);
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_txt is distinct from 'KAPALI' or v_bt.otopark_kapali_at is null
   or v_bt.otopark_kapali_by is distinct from u_personel or v_bt.otopark_talebi_at is not null
   or v_ucret is distinct from 15000 then
  raise exception 'FAIL 188b: Personel''in kaldırması hemen uygulanmadı (% / %)', v_txt, v_ucret;
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_otopark' and row_id = v_bilet and actor = u_personel
                  and detay ->> 'acik' = 'false' and detay ? 'once') then
  raise exception 'FAIL 188b: kaldırma önceki hâliyle audit_log''a yazılmadı';
end if;
if not exists (select 1 from public.notifications
                where profile_id = u_yonetici and tur::text = 'UCRET_DEGISIKLIGI'
                  and link = '/sorunlu?bolum=hareketler' and govde like 'ZZ188OT1%') then
  raise exception 'FAIL 188b: Yöneticiye otopark ücreti bildirimi gitmedi';
end if;

perform pg_temp.login(u_personel);
v_txt := public.bilet_otopark(v_bilet, false);
perform pg_temp.logout();
if v_txt is distinct from 'KAPALI'
   or (select count(*) from public.audit_log
        where action = 'bilet_otopark' and row_id = v_bilet and detay ->> 'acik' = 'false') <> 1 then
  raise exception 'FAIL 188c: ikinci kaldırma yeniden yazıldı (%)', v_txt;
end if;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_otopark_onayla(v_bilet);
  raise exception 'FAIL 188d: otopark onayı hâlâ çağrılabiliyor';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;

v_txt := public.bilet_otopark(v_bilet, true);
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
select public.ucret_hesapla(giris_at, now(), tarife_id) into v_ucret2 from public.biletler where id = v_bilet;
if v_txt is distinct from 'ACIK' or v_ucret is distinct from v_ucret2 + 15000 then
  raise exception 'FAIL 188e: açınca tam ücret gelmedi (% / %)', v_txt, v_ucret;
end if;
perform pg_temp.login(u_personel);
perform public.bilet_otopark(v_bilet, false);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;

if public.bilet_asim_bekliyor(v_bt, now() + interval '30 hours') then
  raise exception 'FAIL 188h: otopark ücreti kalkmış bilet süre aşımı kararı bekliyor';
end if;

perform pg_temp.login(u_personel);
perform public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.logout();
if (select ucret_kurus from public.biletler where id = v_bilet) is distinct from 15000 then
  raise exception 'FAIL 188i: otopark ücreti kalkmış bilet yalnızca yıkamayla kapanmadı (%)',
    (select ucret_kurus from public.biletler where id = v_bilet);
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ188OT2', gen_random_uuid());
perform public.bilet_yikama(v_bilet2, true);
perform public.bilet_ticari(v_bilet2, true);
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
v_txt := public.bilet_otopark(v_bilet2, false);
v_ucret := public.bilet_ucret_onizle(v_bilet2);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet2;
if v_txt is distinct from 'KAPALI' or v_bt.otopark_kapali_at is null or v_bt.ticari_kurus is not null
   or v_ucret is distinct from 15000 then
  raise exception 'FAIL 188j: Yönetici otopark ücretini kaldıramadı ya da Büyük araç kaldı (% / %)', v_txt, v_ucret;
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_otopark' and row_id = v_bilet2 and actor = u_yonetici) then
  raise exception 'FAIL 188j: Yöneticinin kaldırması audit_log''a yazılmadı';
end if;

raise notice 'PASS 188: otopark ücreti yalnızca yıkamayla kalkar; Personel''inki de hemen (iz önceki hâliyle, Yöneticiye bildirim), açınca tam ücret döner; Yöneticininki hemen, Büyük araç da gider; süre aşımı beklenmez (108, 119)';

--  189  Otopark ücreti kurallarının bekçisi (108 biletler_otopark_guard)
--  (a) Yıkama kalkınca otopark ücreti kendiliğinden geri gelir.
perform pg_temp.login(u_personel);
perform public.bilet_yikama(v_bilet2, false);
v_ucret := public.bilet_ucret_onizle(v_bilet2);
perform pg_temp.logout();
select public.ucret_hesapla(giris_at, now(), tarife_id) into v_ucret2 from public.biletler where id = v_bilet2;
if exists (select 1 from public.biletler where id = v_bilet2 and otopark_kapali_at is not null)
   or v_ucret is distinct from v_ucret2 then
  raise exception 'FAIL 189a: yıkama kalkınca otopark ücreti geri gelmedi (% / %)', v_ucret, v_ucret2;
end if;

perform pg_temp.login(u_personel);
perform public.bilet_yikama(v_bilet2, true);
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
perform public.bilet_otopark(v_bilet2, false);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
begin
  perform public.bilet_ticari(v_bilet2, true);
  raise exception 'FAIL 189b: otopark ücreti kalkmışken Büyük araç eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Otopark ücreti kaldırılmış%' then raise exception 'FAIL 189b: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.bilet_anlasma(v_bilet2, 50000, 24);
  raise exception 'FAIL 189b: otopark ücreti kalkmışken anlaşma yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Otopark ücreti kaldırılmış%' then raise exception 'FAIL 189b: beklenmeyen hata (anlaşma): %', sqlerrm; end if;
end;

v_bilet := public.bilet_ac('ZZ189OT3', gen_random_uuid());
perform public.bilet_yikama(v_bilet, true);
perform public.bilet_otopark(v_bilet, false);
perform public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.otopark_kapali_at is null or v_bt.otopark_talebi_at is not null
   or v_bt.ucret_kurus is distinct from 15000 then
  raise exception 'FAIL 189c: Personel''in kaldırdığı otopark ücreti çıkışta alındı (%)', v_bt.ucret_kurus;
end if;

perform pg_temp.login(u_yonetici);
insert into public.misafirler (plaka, ucret_kurus) values ('ZZ189MS0', 0), ('ZZ189MS5', 3000);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ189MS0', gen_random_uuid());
perform public.bilet_yikama(v_bilet2, true);
begin
  perform public.bilet_otopark(v_bilet2, false);
  raise exception 'FAIL 189d: misafir biletinde otopark ücreti kaldırıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%otopark ücreti kaldırılamaz%' then raise exception 'FAIL 189d: beklenmeyen hata (%)', sqlerrm; end if;
end;
v_bilet2 := public.bilet_ac('ZZ189AN1', gen_random_uuid());
perform pg_temp.login(u_yonetici);
perform public.bilet_anlasma(v_bilet2, 50000, 24);
perform pg_temp.login(u_personel);
perform public.bilet_yikama(v_bilet2, true);
begin
  perform public.bilet_otopark(v_bilet2, false);
  raise exception 'FAIL 189d: anlaşmalı bilette otopark ücreti kaldırıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%otopark ücreti kaldırılamaz%' then raise exception 'FAIL 189d: beklenmeyen hata (anlaşma): %', sqlerrm; end if;
end;

v_bilet2 := public.bilet_ac('ZZ189MS5', gen_random_uuid());
perform public.bilet_yikama(v_bilet2, true);
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
perform public.bilet_otopark(v_bilet2, false);
v_ucret := public.bilet_ucret_onizle(v_bilet2);
perform pg_temp.logout();
if v_ucret is distinct from 15000 then
  raise exception 'FAIL 189e: Sabit ücretli bilette otopark ücreti kalkmadı (%)', v_ucret;
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ189PN1', gen_random_uuid());
perform public.bilet_yikama(v_bilet2, true);
perform pg_temp.logout();
update public.biletler set indirim_kurus = 1000 where id = v_bilet2;
perform pg_temp.login(u_yonetici);
begin
  perform public.bilet_otopark(v_bilet2, false);
  raise exception 'FAIL 189f: puanlı bilette otopark ücreti kaldırıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%puan%' then raise exception 'FAIL 189f: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ189DZ1', gen_random_uuid());
perform public.bilet_yikama(v_bilet2, true);
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
perform public.bilet_otopark(v_bilet2, false);
perform pg_temp.logout();
perform pg_temp.login(u_personel);
perform public.bilet_kapat(v_bilet2, 'NAKIT');
begin
  perform public.bilet_cikis_duzelt(v_bilet2, false, false, false, 'NAKIT', null, null, 'Deneme 189g');
  raise exception 'FAIL 189g: kapanmış bilette yıkama çıkarıldı, otopark ücreti kayboldu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Otopark ücreti kaldırılmış%' then raise exception 'FAIL 189g: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.bilet_cikis_duzelt(v_bilet2, true, false, true, 'NAKIT', null, null, 'Deneme 189g');
  raise exception 'FAIL 189g: kapanmış, otopark ücreti kalkmış bilete Büyük araç eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Otopark ücreti kaldırılmış%' then raise exception 'FAIL 189g: beklenmeyen hata (büyük araç): %', sqlerrm; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_pending);
begin
  perform public.bilet_otopark(v_bilet2, true);
  raise exception 'FAIL 189h: PENDING kullanıcı bilet_otopark çağırdı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 189: yıkama kalkınca otopark ücreti geri gelir; ücret kalkmışken Büyük araç ve anlaşma reddedilir; Personel''in kaldırması çıkışta geçerli; Misafir ve anlaşmalıda yok, Sabit ücretlide var; puanlıda yok; kapanmış bilette düzeltme ücreti kaybettiremez (108)';

--  190  Otopark ücreti fonksiyonlarının yetkileri (108)
foreach v_txt in array array['public.bilet_otopark(uuid, boolean)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 190: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
end loop;
foreach v_txt in array array['public.biletler_otopark_guard()', 'public.bilet_otopark_talebi_temizle()',
                             'public.bilet_otopark_onayla(uuid)',
                             'public.bilet_otopark_reddet(uuid, text)'] loop
  if has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 190: % kimseye açık olmamalı', v_txt;
  end if;
end loop;

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
  v_tr.yikama_kurus, v_tr.ticari_kurus);
perform pg_temp.logout();

raise notice 'PASS 190: bilet_otopark yalnızca authenticated; onay, ret (119) ve bekçi fonksiyonları kimseye açık değil (108)';

--  191  "Sabit fiyatlı veya misafir" isteği (109)
perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(0, 20000, 10000, 0, 50000, 'SURELI', 0, null, 15000, 10000);
perform pg_temp.logout();
insert into public.misafirler (plaka, ucret_kurus) values ('ZZ191MS0', 0);
insert into public.abonmanlar (plaka, musteri_ad, baslangic, bitis, ucret_kurus)
values ('ZZ191AB1', 'Smoke 191', (now() at time zone 'Europe/Istanbul')::date - 1,
        (now() at time zone 'Europe/Istanbul')::date + 30, 0);

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ191MS1', gen_random_uuid());
perform public.bilet_yikama(v_bilet, true);
perform public.bilet_ticari(v_bilet, true);
v_ucret := public.bilet_ucret_onizle(v_bilet);
v_txt := public.bilet_misafir_iste(v_bilet, 5000, '  Komşu esnaf  ');
v_ucret2 := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_txt is distinct from 'BEKLIYOR'
   or not exists (select 1 from public.biletler
                   where id = v_bilet and misafir_kurus is null
                     and misafir_talebi_at is not null and misafir_talebi_by = u_personel
                     and misafir_talebi_kurus = 5000 and misafir_talebi_sebep = 'Komşu esnaf') then
  raise exception 'FAIL 191a: personelin isteği yazılmadı ya da bilet değişti (%)', v_txt;
end if;
if v_ucret2 is distinct from v_ucret then
  raise exception 'FAIL 191a: onay gelmeden ücret değişti (% / %)', v_ucret, v_ucret2;
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_misafir_talebi' and row_id = v_bilet and actor = u_personel) then
  raise exception 'FAIL 191a: istek audit_log''a yazılmadı';
end if;
if not exists (select 1 from public.notifications
                where profile_id = u_yonetici and tur::text = 'MISAFIR_TALEBI' and link = '/sorunlu') then
  raise exception 'FAIL 191a: Yöneticiye misafir isteği bildirimi gitmedi';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.bilet_misafir_iste(v_bilet, 0, 'tekrar');
  raise exception 'FAIL 191b: ikinci istek kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%onay bekliyor%' then raise exception 'FAIL 191b: beklenmeyen hata (%)', sqlerrm; end if;
end;

v_bilet2 := public.bilet_ac('ZZ191NR1', gen_random_uuid());
begin
  perform public.bilet_misafir_iste(v_bilet2, 5000, '   ');
  raise exception 'FAIL 191c: sebepsiz istek kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Sebep%' then raise exception 'FAIL 191c: beklenmeyen hata (sebep): %', sqlerrm; end if;
end;
begin
  perform public.bilet_misafir_iste(v_bilet2, -1, 'eksi');
  raise exception 'FAIL 191c: eksi ücret kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%ücret%' then raise exception 'FAIL 191c: beklenmeyen hata (eksi): %', sqlerrm; end if;
end;
v_bilet2 := public.bilet_ac('ZZ191AB1', gen_random_uuid());
begin
  perform public.bilet_misafir_iste(v_bilet2, 0, 'abonman');
  raise exception 'FAIL 191c: abonman araç misafir yapıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Abonman%' then raise exception 'FAIL 191c: beklenmeyen hata (abonman): %', sqlerrm; end if;
end;
v_bilet2 := public.bilet_ac('ZZ191MS0', gen_random_uuid());
begin
  perform public.bilet_misafir_iste(v_bilet2, 5000, 'zaten');
  raise exception 'FAIL 191c: zaten misafir olan bilette istek kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten%' then raise exception 'FAIL 191c: beklenmeyen hata (misafir): %', sqlerrm; end if;
end;
v_bilet2 := public.bilet_ac('ZZ191PS1', gen_random_uuid());
perform public.giris_fisi_bas(v_bilet2, 'PESIN', 240, null, null, false, false, true, 'NAKIT');
begin
  perform public.bilet_misafir_iste(v_bilet2, 0, 'peşin');
  raise exception 'FAIL 191c: peşin ödenmiş bilette istek kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Peşin%' then raise exception 'FAIL 191c: beklenmeyen hata (peşin): %', sqlerrm; end if;
end;
v_bilet2 := public.bilet_ac('ZZ191PN1', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set indirim_kurus = 1000 where id = v_bilet2;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_misafir_iste(v_bilet2, 0, 'puan');
  raise exception 'FAIL 191c: puanlı bilette istek kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%puan%' then raise exception 'FAIL 191c: beklenmeyen hata (puan): %', sqlerrm; end if;
end;

begin
  perform public.bilet_misafir_onayla(v_bilet);
  raise exception 'FAIL 191d: Personel misafir isteğini onayladı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yalnızca Yönetici%' then raise exception 'FAIL 191d: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.bilet_misafir_reddet(v_bilet, null);
  raise exception 'FAIL 191d: Personel misafir isteğini reddetti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yalnızca Yönetici%' then raise exception 'FAIL 191d: beklenmeyen hata (ret): %', sqlerrm; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 191: Personel''in Sabit fiyatlı / Misafir isteği bileti değiştirmez, iz ve bildirim bırakır; ikinci istek, sebepsiz, eksi ücret, abonman, zaten misafir, peşin ve puanlı bilet reddedilir; Personel karar veremez (109)';

--  192  Misafir isteğinin kararı ve uygulanışı (109)
--  (a) Ret: istek kalkar, bilet aynı kalır, listeye eklenmez; iz ve bildirim.
perform pg_temp.login(u_yonetici);
perform public.bilet_misafir_reddet(v_bilet, ' Tanımıyoruz ');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and misafir_kurus is null and misafir_talebi_at is null
                  and misafir_talebi_by is null and misafir_talebi_kurus is null and misafir_talebi_sebep is null)
   or exists (select 1 from public.misafirler where plaka = 'ZZ191MS1') then
  raise exception 'FAIL 192a: ret isteği temizlemedi ya da bileti değiştirdi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_misafir_ret' and row_id = v_bilet and actor = u_yonetici
                  and detay->>'ret_sebep' = 'Tanımıyoruz' and (detay->>'kurus')::integer = 5000) then
  raise exception 'FAIL 192a: ret audit_log''a yazılmadı';
end if;
if not exists (select 1 from public.notifications where profile_id = u_personel and tur::text = 'MISAFIR_KARAR') then
  raise exception 'FAIL 192a: isteyene ret bildirimi gitmedi';
end if;

perform pg_temp.login(u_personel);
perform public.bilet_misafir_iste(v_bilet, 0, 'geri çekilecek');
perform public.bilet_misafir_geri_al(v_bilet);
perform pg_temp.logout();
if exists (select 1 from public.biletler where id = v_bilet and misafir_talebi_at is not null) then
  raise exception 'FAIL 192b: geri çekilen istek durdu';
end if;
if not exists (select 1 from public.audit_log where action = 'bilet_misafir_talebi_geri' and row_id = v_bilet) then
  raise exception 'FAIL 192b: geri çekme audit_log''a yazılmadı';
end if;

perform pg_temp.login(u_personel);
perform public.bilet_misafir_iste(v_bilet, 5000, 'Komşu esnaf');
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
perform public.bilet_misafir_onayla(v_bilet);
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.misafir_kurus is distinct from 5000 or v_bt.ticari_kurus is not null
   or v_bt.yikama_kurus is distinct from 15000 or v_bt.misafir_talebi_at is not null then
  raise exception 'FAIL 192c: onay bileti doğru değiştirmedi (misafir %, ticari %, yıkama %)',
    v_bt.misafir_kurus, v_bt.ticari_kurus, v_bt.yikama_kurus;
end if;
if v_ucret is distinct from 20000 then
  raise exception 'FAIL 192c: onaydan sonra ücret sabit + yıkama değil (%)', v_ucret;
end if;
if not exists (select 1 from public.misafirler
                where plaka = 'ZZ191MS1' and ucret_kurus = 5000 and notlar = 'Komşu esnaf') then
  raise exception 'FAIL 192c: plaka Misafirler listesine eklenmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_misafir_onay' and row_id = v_bilet and actor = u_yonetici
                  and (detay->>'talep_eden')::uuid = u_personel and (detay->>'kurus')::integer = 5000) then
  raise exception 'FAIL 192c: onay audit_log''a yazılmadı';
end if;
if (select count(*) from public.notifications where profile_id = u_personel and tur::text = 'MISAFIR_KARAR') < 2 then
  raise exception 'FAIL 192c: isteyene onay bildirimi gitmedi';
end if;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_ticari(v_bilet, true);
  raise exception 'FAIL 192c: misafir bilete Büyük araç eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
v_bilet2 := public.bilet_ac('ZZ192AN1', gen_random_uuid());
perform public.bilet_anlasma(v_bilet2, 50000, 24);
perform public.bilet_yikama(v_bilet2, true);
v_txt := public.bilet_misafir_iste(v_bilet2, 0, 'Belediye aracı');
v_ucret := public.bilet_ucret_onizle(v_bilet2);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet2;
if v_txt is distinct from 'UYGULANDI' or v_bt.misafir_kurus is distinct from 0
   or v_bt.anlasma_kurus is not null or v_bt.anlasma_bitis is not null or v_bt.giris_modu is not null
   or v_ucret is distinct from 15000 then
  raise exception 'FAIL 192d: Yöneticinin uygulaması yanlış (%, misafir %, anlaşma %, ücret %)',
    v_txt, v_bt.misafir_kurus, v_bt.anlasma_kurus, v_ucret;
end if;
if not exists (select 1 from public.misafirler where plaka = 'ZZ192AN1' and ucret_kurus = 0)
   or not exists (select 1 from public.audit_log where action = 'bilet_misafir' and row_id = v_bilet2) then
  raise exception 'FAIL 192d: Yöneticinin uygulaması listeye ya da audit_log''a yazılmadı';
end if;

perform pg_temp.login(u_yonetici);
v_bilet2 := public.bilet_ac('ZZ192OT1', gen_random_uuid());
perform public.bilet_yikama(v_bilet2, true);
perform public.bilet_otopark(v_bilet2, false);
perform public.bilet_misafir_iste(v_bilet2, 3000, 'Komşu');
v_ucret := public.bilet_ucret_onizle(v_bilet2);
perform pg_temp.logout();
if exists (select 1 from public.biletler where id = v_bilet2 and (otopark_kapali_at is not null or misafir_kurus is distinct from 3000))
   or v_ucret is distinct from 18000 then
  raise exception 'FAIL 192e: otopark ücreti kalkmış bilet yanlış (%)', v_ucret;
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ192UP1', gen_random_uuid());
perform pg_temp.logout();
insert into public.misafirler (plaka, musteri_ad, ucret_kurus, notlar) values ('ZZ192UP1', 'Eski Ad', 9000, 'eski not');
perform pg_temp.login(u_yonetici);
perform public.bilet_misafir_iste(v_bilet2, 4000, 'yeni not');
perform pg_temp.logout();
if not exists (select 1 from public.misafirler
                where plaka = 'ZZ192UP1' and ucret_kurus = 4000 and notlar = 'yeni not' and musteri_ad = 'Eski Ad') then
  raise exception 'FAIL 192f: listedeki misafir doğru güncellenmedi';
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ192CK1', gen_random_uuid());
perform public.bilet_misafir_iste(v_bilet2, 0, 'çıkacak');
perform public.bilet_kapat(v_bilet2, 'NAKIT');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet2;
if v_bt.misafir_talebi_at is not null or v_bt.misafir_talebi_by is not null or v_bt.misafir_kurus is not null
   or v_bt.ucret_kurus is distinct from public.ucret_hesapla(v_bt.giris_at, v_bt.cikis_at, v_bt.tarife_id) then
  raise exception 'FAIL 192g: çıkışta istek düşmedi ya da tam ücret alınmadı (%)', v_bt.ucret_kurus;
end if;
if not exists (select 1 from public.audit_log where action = 'bilet_misafir_talebi_dustu' and row_id = v_bilet2) then
  raise exception 'FAIL 192g: düşen istek audit_log''a yazılmadı';
end if;

v_islem := (select id from public.biletler where plaka = 'ZZ191NR1' and durum = 'ACIK');
begin
  update public.biletler set misafir_kurus = 100 where id = v_islem;
  raise exception 'FAIL 192h: misafir ücreti doğrudan yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%değiştirilemez%' then raise exception 'FAIL 192h: beklenmeyen hata (%)', sqlerrm; end if;
end;

raise notice 'PASS 192: ret, geri çekme, onay (sabit fiyat + yıkama, Büyük araç gider, plaka listeye girer); Yönetici hemen uygular (anlaşma ve otopark anahtarı gider); listedeki plaka güncellenir; çıkışta istek düşer; misafir ücreti başka yoldan yazılamaz (109)';

--  193  Misafir isteği yetkileri (109)
foreach v_txt in array array['public.bilet_misafir_iste(uuid, integer, text)',
                             'public.bilet_misafir_geri_al(uuid)',
                             'public.bilet_misafir_onayla(uuid)',
                             'public.bilet_misafir_reddet(uuid, text)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 193: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
end loop;
foreach v_txt in array array['public.bilet_misafir_uygula(uuid, integer, text, uuid)',
                             'public.bilet_misafir_talebi_temizle()'] loop
  if has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 193: % kimseye açık olmamalı', v_txt;
  end if;
end loop;

perform pg_temp.login(u_pending);
begin
  perform public.bilet_misafir_iste(v_bilet, 0, 'pending');
  raise exception 'FAIL 193: PENDING kullanıcı misafir isteği gönderdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
  v_tr.yikama_kurus, v_tr.ticari_kurus);
perform pg_temp.logout();

raise notice 'PASS 193: misafir isteği fonksiyonları yalnızca authenticated, iç fonksiyonlar kimseye açık değil; PENDING gönderemez (109)';

--  194  200 ₺'de takılı kalan biletler düzelir (110)
perform pg_temp.logout();
select * into v_tr from public.tarifeler where gecerli_bitis is null;
perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(5, 0, 0, 0, 20000, 'KADEMELI', 0,
  '[{"dakika":120,"kurus":20000},{"dakika":360,"kurus":45000},{"dakika":1440,"kurus":70000}]'::jsonb,
  null);
perform pg_temp.logout();

perform pg_temp.login(u_personel);
perform public.bilet_ac('ZZ194AA1', gen_random_uuid());
perform public.bilet_ac('ZZ194BB1', gen_random_uuid());
perform public.bilet_ac('ZZ194CC1', gen_random_uuid());
perform public.bilet_ac('ZZ194DD1', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '5 hours'
 where plaka in ('ZZ194AA1', 'ZZ194BB1', 'ZZ194CC1', 'ZZ194DD1') and durum = 'ACIK';
update public.biletler set durum = 'KAPALI', cikis_at = now(), ucret_kurus = 20000, tahsil_kurus = 0
 where plaka = 'ZZ194AA1' and durum = 'ACIK';
update public.biletler set durum = 'KAPALI', cikis_at = now(), ucret_kurus = 20000, tahsil_kurus = 20000,
       odeme_yontemi = 'NAKIT'
 where plaka = 'ZZ194BB1' and durum = 'ACIK';
update public.biletler set durum = 'KAPALI', cikis_at = now(), ucret_kurus = 20000, tahsil_kurus = 0,
       asim_karar = 'ILK', asim_karar_at = now()
 where plaka = 'ZZ194CC1' and durum = 'ACIK';
update public.biletler set durum = 'KAPALI', cikis_at = now(), ucret_kurus = 20000, tahsil_kurus = 0,
       ucret_degistirildi = true, ucret_sebep = 'ZZ194 elle'
 where plaka = 'ZZ194DD1' and durum = 'ACIK';

v_n := public.sure_asimi_ucret_duzelt();
select * into v_bt from public.biletler where plaka = 'ZZ194AA1' order by created_at desc limit 1;
if v_n < 1 or v_bt.ucret_kurus is distinct from 45000 or v_bt.tahsil_kurus <> 0 or v_bt.durum <> 'KAPALI' then
  raise exception 'FAIL 194a: ödemesiz takılı bilet tam fiyata çekilmedi (% / %)', v_n, v_bt.ucret_kurus;
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_sure_asimi_kaldirildi' and row_id = v_bt.id
                  and (detay->>'eski')::integer = 20000 and (detay->>'yeni')::integer = 45000) then
  raise exception 'FAIL 194a: düzeltme audit_log''a yazılmadı';
end if;
if exists (select 1 from public.biletler
            where plaka in ('ZZ194BB1', 'ZZ194CC1', 'ZZ194DD1') and ucret_kurus <> 20000) then
  raise exception 'FAIL 194b: ödemeli, ILK ya da elle ücretli bilet değişti';
end if;
v_n := public.sure_asimi_ucret_duzelt();
if v_n <> 0 then
  raise exception 'FAIL 194c: ikinci çağrı yine % bilet değiştirdi', v_n;
end if;

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
  v_tr.yikama_kurus, v_tr.ticari_kurus);
perform pg_temp.logout();

raise notice 'PASS 194: ilk kademede takılı, ödemesiz biletler tam fiyata çekilir; ödemeli / ILK / elle ücretli olduğu gibi; ikinci çağrı boş (110)';

--  195  Personel'in anlaşmalı fiyatı hemen uygulanır (111 → 119)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ195AN1', gen_random_uuid());
perform public.bilet_anlasma(v_bilet, 60000, 72);
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_ucret is distinct from 60000
   or not exists (select 1 from public.biletler
                   where id = v_bilet and anlasma_kurus = 60000
                     and anlasma_bitis = giris_at + interval '72 hours'
                     and anlasma_talebi_at is null and anlasma_talebi_kurus is null) then
  raise exception 'FAIL 195a: Personel''in anlaşması hemen uygulanmadı (%)', v_ucret;
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_anlasma' and row_id = v_bilet and actor = u_personel
                  and (detay ->> 'kurus')::int = 60000 and detay ? 'once'
                  and detay -> 'once' ->> 'anlasma_kurus' is null) then
  raise exception 'FAIL 195a: anlaşma önceki hâliyle audit_log''a yazılmadı';
end if;
if not exists (select 1 from public.notifications
                where profile_id = u_yonetici and tur::text = 'ANLASMA' and govde like 'ZZ195AN1%') then
  raise exception 'FAIL 195a: Yöneticiye anlaşma bildirimi gitmedi';
end if;

perform pg_temp.login(u_personel);
perform public.bilet_anlasma(v_bilet, 50000, 24);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and anlasma_kurus = 50000 and anlasma_bitis = giris_at + interval '24 hours')
   or not exists (select 1 from public.audit_log
                   where action = 'bilet_anlasma' and row_id = v_bilet and (detay ->> 'kurus')::int = 50000
                     and (detay -> 'once' ->> 'anlasma_kurus')::int = 60000) then
  raise exception 'FAIL 195b: anlaşma değişikliği hemen uygulanmadı ya da önceki hâli yazılmadı';
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ195NR1', gen_random_uuid());
begin
  perform public.bilet_anlasma(v_bilet2, 0, 24);
  raise exception 'FAIL 195c: 0 ₺ anlaşma kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%sıfırdan büyük%' then raise exception 'FAIL 195c: beklenmeyen hata (0 ₺): %', sqlerrm; end if;
end;
begin
  perform public.bilet_anlasma(v_bilet2, 50000, 2161);
  raise exception 'FAIL 195c: 90 günden uzun anlaşma kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%90 gün%' then raise exception 'FAIL 195c: beklenmeyen hata (süre): %', sqlerrm; end if;
end;
perform pg_temp.logout();
insert into public.misafirler (plaka, ucret_kurus) values ('ZZ195MS0', 0);
perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ195MS0', gen_random_uuid());
begin
  perform public.bilet_anlasma(v_bilet2, 50000, 24);
  raise exception 'FAIL 195c: misafir bilette anlaşma kuruldu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Misafir%' then raise exception 'FAIL 195c: beklenmeyen hata (misafir): %', sqlerrm; end if;
end;
if exists (select 1 from public.biletler where id = v_bilet2 and anlasma_kurus is not null) then
  raise exception 'FAIL 195c: reddedilen anlaşma yazıldı';
end if;
v_bilet2 := public.bilet_ac('ZZ195PN1', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set indirim_kurus = 70000 where id = v_bilet2;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_anlasma(v_bilet2, 60000, 24);
  raise exception 'FAIL 195c: puandan düşük anlaşma kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%puan%' then raise exception 'FAIL 195c: beklenmeyen hata (puan): %', sqlerrm; end if;
end;

perform public.bilet_anlasma(v_bilet, null, null);
perform pg_temp.logout();
if exists (select 1 from public.biletler where id = v_bilet and anlasma_kurus is not null) then
  raise exception 'FAIL 195d: Personel anlaşmayı kaldıramadı';
end if;
if exists (select 1 from public.audit_log
            where action = 'bilet_anlasma' and row_id = v_bilet and detay ->> 'kurus' is null and detay ? 'once') then
  raise exception 'FAIL 195d: kaldırma Hareketler''e değişiklik olarak yazıldı';
end if;

raise notice 'PASS 195: Personel''in anlaşmalı fiyatı ve değişikliği hemen uygulanır, önceki hâli ize, Yöneticiye bildirim; 0 ₺, uzun, misafir ve puanlı anlaşma reddedilir; kaldırma Hareketler''e girmez (111, 119)';

--  196  Anlaşma: Yönetici'ninki ve çıkış (111 → 119)
--  (a) Yönetici'nin anlaşmasını Personel değiştirir: hemen.
perform pg_temp.login(u_yonetici);
v_bilet2 := public.bilet_ac('ZZ196AN2', gen_random_uuid());
perform public.bilet_anlasma(v_bilet2, 50000, 24);
perform pg_temp.login(u_personel);
perform public.bilet_anlasma(v_bilet2, 40000, 5);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet2 and anlasma_kurus = 40000
                  and anlasma_bitis = giris_at + interval '5 hours') then
  raise exception 'FAIL 196a: Personel Yönetici''nin anlaşmasını değiştiremedi';
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ196AN4', gen_random_uuid());
perform public.bilet_anlasma(v_bilet2, 60000, 24);
perform public.bilet_kapat(v_bilet2, 'NAKIT');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet2 and durum = 'KAPALI' and ucret_kurus = 60000 and anlasma_kurus = 60000) then
  raise exception 'FAIL 196b: Personel''in anlaşması çıkışta uygulanmadı';
end if;

raise notice 'PASS 196: Personel Yönetici''nin anlaşmasını hemen değiştirir; Personel''in anlaşması çıkışta uygulanır (111, 119)';

--  197  Anlaşma yetkileri (111 → 119)
foreach v_txt in array array['public.bilet_anlasma(uuid, integer, integer)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 197: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
end loop;
foreach v_txt in array array['public.bilet_anlasma_uygula(uuid, integer, integer)',
                             'public.bilet_anlasma_talebi_temizle()',
                             'public.bilet_anlasma_geri_al(uuid)',
                             'public.bilet_anlasma_onayla(uuid)',
                             'public.bilet_anlasma_reddet(uuid, text)'] loop
  if has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 197: % kimseye açık olmamalı', v_txt;
  end if;
end loop;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ197AN1', gen_random_uuid());
perform pg_temp.login(u_pending);
begin
  perform public.bilet_anlasma(v_bilet2, 50000, 24);
  raise exception 'FAIL 197: onaysız kullanıcı anlaşma kurdu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 197: bilet_anlasma yalnızca authenticated; onay, ret, geri çekme (119) ve iç fonksiyonlar kimseye açık değil; PENDING kuramaz (111)';

--  198  Personel'in elle ücreti hemen uygulanır (112 → 119)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ198UC1', gen_random_uuid());
v_txt := public.bilet_ucret_iste(v_bilet, 5000, '  Müşteri itirazı  ');
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_txt is distinct from 'UYGULANDI' or v_ucret is distinct from 5000
   or not exists (select 1 from public.biletler
                   where id = v_bilet and ucret_elle_kurus = 5000 and ucret_elle_sebep = 'Müşteri itirazı'
                     and ucret_talebi_at is null) then
  raise exception 'FAIL 198a: Personel''in ücreti hemen uygulanmadı (% / %)', v_txt, v_ucret;
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_ucret_elle' and row_id = v_bilet and actor = u_personel
                  and (detay ->> 'kurus')::int = 5000 and detay ? 'once'
                  and detay -> 'once' ->> 'ucret_elle_kurus' is null) then
  raise exception 'FAIL 198a: ücret önceki hâliyle audit_log''a yazılmadı';
end if;
if not exists (select 1 from public.notifications
                where profile_id = u_yonetici and tur::text = 'UCRET_DEGISIKLIGI'
                  and link = '/sorunlu?bolum=hareketler' and govde like 'ZZ198UC1 — 50%Müşteri itirazı') then
  raise exception 'FAIL 198a: Yöneticiye ücret bildirimi gitmedi';
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ198NR1', gen_random_uuid());
begin
  perform public.bilet_ucret_iste(v_bilet2, -1, 'Eksi');
  raise exception 'FAIL 198b: negatif ücret kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%negatif%' then raise exception 'FAIL 198b: beklenmeyen hata (negatif): %', sqlerrm; end if;
end;
begin
  perform public.bilet_ucret_iste(v_bilet2, 4000, '   ');
  raise exception 'FAIL 198b: sebepsiz ücret kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%sebep zorunlu%' then raise exception 'FAIL 198b: beklenmeyen hata (sebep): %', sqlerrm; end if;
end;
v_bilet2 := public.bilet_ac('ZZ198PN1', gen_random_uuid());
perform public.giris_fisi_bas(v_bilet2, 'PESIN', 240, null, null, true, false, true, 'NAKIT');
begin
  perform public.bilet_ucret_iste(v_bilet2, 100, 'Peşinden az');
  raise exception 'FAIL 198b: peşinden düşük ücret kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Peşin%' then raise exception 'FAIL 198b: beklenmeyen hata (peşin): %', sqlerrm; end if;
end;
v_bilet2 := public.bilet_ac('ZZ198PU1', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set indirim_kurus = 7000 where id = v_bilet2;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_ucret_iste(v_bilet2, 5000, 'Puandan az');
  raise exception 'FAIL 198b: puandan düşük ücret kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%puan%' then raise exception 'FAIL 198b: beklenmeyen hata (puan): %', sqlerrm; end if;
end;
if exists (select 1 from public.biletler where id = v_bilet2 and ucret_elle_kurus is not null) then
  raise exception 'FAIL 198b: reddedilen ücret yazıldı';
end if;

v_bilet2 := public.bilet_ac('ZZ198KP1', gen_random_uuid());
begin
  perform public.bilet_kapat(v_bilet2, 'NAKIT', 100, 'Elle');
  raise exception 'FAIL 198c: Personel elle ücretle çıkış verdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yönetici onayı%' then raise exception 'FAIL 198c: beklenmeyen hata (%)', sqlerrm; end if;
end;
if not exists (select 1 from public.biletler where id = v_bilet2 and durum = 'ACIK') then
  raise exception 'FAIL 198c: reddedilen elle ücret bileti kapattı';
end if;
perform pg_temp.logout();

perform pg_temp.login(u_pending);
begin
  perform public.bilet_ucret_iste(v_bilet2, 100, 'Rolsüz');
  raise exception 'FAIL 198d: rolsüz kullanıcı ücret yazdı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then raise exception 'FAIL 198d: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 198: Personel''in elle ücreti hemen uygulanır, önceki hâli ize, Yöneticiye bildirim; negatif, sebepsiz, peşin ve puan altı ücret reddedilir; Personel çıkışta elle ücret veremez; rolsüz yazamaz (112, 119)';

--  199  Elle ücret: hizmet değişmez, çıkış elle izli, kaldırma, yetkiler
--  (a) Elle ücret dururken hizmet değişmez (v_bilet: 198'in 5000'i).
perform pg_temp.login(u_yonetici);
begin
  perform public.bilet_anlasma(v_bilet, 60000, 24);
  raise exception 'FAIL 199a: elle ücretli bilete anlaşma kuruldu';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%elle ücreti kaldırın%' then raise exception 'FAIL 199a: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
select b.ucret_kurus into v_n from public.bilet_kapat(v_bilet, 'NAKIT') b;
perform pg_temp.logout();
if v_n is distinct from 5000
   or not exists (select 1 from public.biletler
                   where id = v_bilet and durum = 'KAPALI' and ucret_kurus = 5000
                     and tahsil_kurus = 5000 and ucret_degistirildi and ucret_sebep = 'Müşteri itirazı') then
  raise exception 'FAIL 199b: elle ücretle çıkış doğru yazılmadı (%)', v_n;
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ199YN1', gen_random_uuid());
v_ucret := public.bilet_ucret_onizle(v_bilet2);
perform pg_temp.login(u_yonetici);
v_txt := public.bilet_ucret_iste(v_bilet2, 3000, 'Yönetici');
perform pg_temp.login(u_personel);
perform public.bilet_ucret_kaldir(v_bilet2);
v_ucret2 := public.bilet_ucret_onizle(v_bilet2);
perform pg_temp.logout();
if v_txt is distinct from 'UYGULANDI' then
  raise exception 'FAIL 199c: Yöneticinin ücreti hemen uygulanmadı (%)', v_txt;
end if;
if v_ucret2 is distinct from v_ucret
   or exists (select 1 from public.biletler where id = v_bilet2 and ucret_elle_kurus is not null) then
  raise exception 'FAIL 199c: kaldırınca tarife geri gelmedi (% / %)', v_ucret, v_ucret2;
end if;
if exists (select 1 from public.audit_log
            where action = 'bilet_ucret_elle_kaldir' and row_id = v_bilet2 and detay ? 'once') then
  raise exception 'FAIL 199c: kaldırma Hareketler''e değişiklik olarak yazıldı';
end if;

foreach v_txt in array array['public.bilet_ucret_iste(uuid, integer, text)',
                             'public.bilet_ucret_kaldir(uuid)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 199d: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
end loop;
foreach v_txt in array array['public.bilet_ucret_uygula(uuid, integer, text)',
                             'public.bilet_ucret_talebi_temizle()',
                             'public.biletler_ucret_elle_guard()',
                             'public.bilet_ucret_geri_al(uuid)',
                             'public.bilet_ucret_onayla(uuid)',
                             'public.bilet_ucret_reddet(uuid, text)'] loop
  if has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 199d: % kimseye açık olmamalı', v_txt;
  end if;
end loop;

raise notice 'PASS 199: elle ücret bütün ücrettir, hizmet değişmez, çıkış elle izli; Yönetici''ninki de hemen, kaldırmak onaysız ve Hareketler''e girmez; onay, ret, geri çekme (119) kimseye açık değil (112)';

--  200  Büyük oto yıkama (113)
select * into v_tr from public.tarifeler where gecerli_bitis is null;
perform pg_temp.login(u_yonetici);
begin
  perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
    v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
    15000, v_tr.ticari_kurus, 0);
  raise exception 'FAIL 200a: 0 ₺ büyük yıkama ücreti kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Büyük oto yıkama%' then raise exception 'FAIL 200a: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
  15000, v_tr.ticari_kurus, 25000);
perform pg_temp.login(u_personel);
begin
  perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
    v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
    15000, v_tr.ticari_kurus, 30000);
  raise exception 'FAIL 200a: Personel büyük yıkama ücretini değiştirdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yönetici%' then raise exception 'FAIL 200a: beklenmeyen hata (personel): %', sqlerrm; end if;
end;
perform pg_temp.logout();
if not exists (select 1 from public.tarifeler
                where gecerli_bitis is null and yikama_kurus = 15000 and buyuk_yikama_kurus = 25000) then
  raise exception 'FAIL 200a: büyük yıkama ücreti tarifeye yazılmadı';
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ200BY1', gen_random_uuid());
v_ucret := public.bilet_ucret_onizle(v_bilet);
v_n := public.bilet_buyuk_yikama(v_bilet, true);
v_ucret2 := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_n is distinct from 25000
   or not exists (select 1 from public.biletler
                   where id = v_bilet and yikama_kurus = 25000 and yikama_buyuk and yikama_at is not null) then
  raise exception 'FAIL 200b: büyük yıkama bilete eklenmedi (%)', v_n;
end if;
if v_ucret2 - v_ucret is distinct from 25000 then
  raise exception 'FAIL 200b: büyük yıkama ücrete eklenmedi (% → %)', v_ucret, v_ucret2;
end if;

perform pg_temp.login(u_personel);
v_n := public.bilet_yikama(v_bilet, true);
v_ucret2 := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_n is distinct from 15000 or v_ucret2 - v_ucret is distinct from 15000
   or not exists (select 1 from public.biletler
                   where id = v_bilet and yikama_kurus = 15000 and not yikama_buyuk) then
  raise exception 'FAIL 200c: normal yıkama büyüğün yerine geçmedi (% / %)', v_n, v_ucret2;
end if;
perform pg_temp.login(u_personel);
perform public.bilet_buyuk_yikama(v_bilet, false);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and yikama_kurus = 15000 and not yikama_buyuk) then
  raise exception 'FAIL 200c: büyüğün kapatılması normal yıkamayı bozdu';
end if;
perform pg_temp.login(u_personel);
v_n := public.bilet_buyuk_yikama(v_bilet, true);
perform pg_temp.logout();
if v_n is distinct from 25000
   or not exists (select 1 from public.biletler
                   where id = v_bilet and yikama_kurus = 25000 and yikama_buyuk) then
  raise exception 'FAIL 200c: büyük yıkama normalin yerine geçmedi (%)', v_n;
end if;

perform pg_temp.login(u_personel);
perform public.bilet_buyuk_yikama(v_bilet, false);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and yikama_kurus is null and yikama_at is null and not yikama_buyuk) then
  raise exception 'FAIL 200d: büyük yıkama kaldırılmadı';
end if;
perform pg_temp.login(u_personel);
perform public.bilet_buyuk_yikama(v_bilet, true);
perform public.bilet_yikama(v_bilet, false);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet and yikama_kurus is null and not yikama_buyuk) then
  raise exception 'FAIL 200d: yıkama kapatılınca büyük işareti kaldı';
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ200PS1', gen_random_uuid());
perform public.bilet_buyuk_yikama(v_bilet2, true);
perform public.giris_fisi_bas(v_bilet2, 'PESIN', 240, null, null, true, false, true, 'NAKIT');
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet2 and yikama_kurus = 25000 and yikama_buyuk and pesin_kurus > 25000) then
  raise exception 'FAIL 200e: peşin fiş büyük yıkamayı saymadı';
end if;
perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ200PS2', gen_random_uuid());
perform public.bilet_buyuk_yikama(v_bilet2, true);
perform public.giris_fisi_bas(v_bilet2, 'BELIRSIZ', null, null, null, false, false, false, null);
perform pg_temp.logout();
if not exists (select 1 from public.biletler
                where id = v_bilet2 and yikama_kurus is null and not yikama_buyuk) then
  raise exception 'FAIL 200e: yıkamasız fiş büyük işaretini bıraktı';
end if;

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
  15000, v_tr.ticari_kurus, null);
perform pg_temp.login(u_personel);
begin
  perform public.bilet_buyuk_yikama(v_bilet, true);
  raise exception 'FAIL 200f: tarifede ücret yokken büyük yıkama eklendi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Büyük oto yıkama ücreti tarifede%' then raise exception 'FAIL 200f: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr.ucretsiz_dakika, v_tr.ilk_saat_kurus, v_tr.sonraki_saat_kurus,
  v_tr.gunluk_tavan_kurus, v_tr.kayip_bilet_kurus, v_tr.tur, v_tr.sabit_kurus, v_tr.kademeler,
  15000, v_tr.ticari_kurus, 25000);
perform pg_temp.logout();

perform pg_temp.login(u_pending);
begin
  perform public.bilet_buyuk_yikama(v_bilet, true);
  raise exception 'FAIL 200g: rolsüz kullanıcı büyük yıkama ekledi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then raise exception 'FAIL 200g: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();
v_txt := 'public.bilet_buyuk_yikama(uuid, boolean)';
if not has_function_privilege('authenticated', v_txt, 'execute')
   or has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('service_role', v_txt, 'execute') then
  raise exception 'FAIL 200g: bilet_buyuk_yikama yalnızca authenticated''a açık olmalı';
end if;
v_txt := 'public.biletler_yikama_buyuk_temizle()';
if has_function_privilege('authenticated', v_txt, 'execute')
   or has_function_privilege('anon', v_txt, 'execute')
   or has_function_privilege('service_role', v_txt, 'execute') then
  raise exception 'FAIL 200g: biletler_yikama_buyuk_temizle kimseye açık olmamalı';
end if;

raise notice 'PASS 200: büyük oto yıkama tarifede (yalnızca Yönetici), bilete kilitlenir, ücrete eklenir; iki yıkama birbirinin yerine geçer; peşin fiş sayar; fiyat yoksa ve rolsüzde reddedilir; yetkiler (113)';

--  201  Personel'in çıkış düzeltmesi hemen uygulanır (114 → 119)
perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
v_bilet := public.bilet_ac('ZZ201DZ1', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '5 hours' where id = v_bilet;
perform pg_temp.login(u_personel);
perform public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'KAPALI' or v_bt.tahsil_kurus <> v_bt.ucret_kurus then
  raise exception 'FAIL 201 kurulum: ödenmiş kapalı bilet hazırlanamadı';
end if;

v_ts := v_bt.cikis_at - interval '3 hours';
v_ucret := public.ucret_hesapla(v_bt.giris_at, v_ts, v_bt.tarife_id);
perform pg_temp.login(u_personel);
select * into v_rec from public.bilet_cikis_duzelt(v_bilet, false, false, false, 'NAKIT', null, v_ts, ' Saat yanlış girildi ');
perform pg_temp.logout();
if v_rec.durum is distinct from 'UYGULANDI' or v_rec.ucret_kurus is distinct from v_ucret then
  raise exception 'FAIL 201a: Personel düzeltmesi hemen uygulanmadı (% / % ≠ %)', v_rec.durum, v_rec.ucret_kurus, v_ucret;
end if;
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.cikis_at is distinct from v_ts or v_bt2.ucret_kurus is distinct from v_ucret
   or v_bt2.tahsil_kurus is distinct from v_ucret or v_bt2.giris_at is distinct from v_bt.giris_at
   or v_bt2.ucret_degistirildi then
  raise exception 'FAIL 201a: saat düzeltmesi yanlış (% / %)', v_bt2.cikis_at, v_bt2.ucret_kurus;
end if;
if (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
     where bilet_id = v_bilet and durum <> 'REDDEDILDI') is distinct from v_ucret then
  raise exception 'FAIL 201a: tahsilatlar yeni ücrete eşit değil';
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_cikis_duzeltildi' and row_id = v_bilet and actor = u_personel
                  and (detay -> 'yeni' ->> 'cikis')::timestamptz = v_ts and detay ? 'once') then
  raise exception 'FAIL 201a: düzeltme önceki hâliyle audit_log''a yazılmadı';
end if;
if not exists (select 1 from public.notifications
                where profile_id = u_yonetici and tur::text = 'CIKIS_DUZELTILDI'
                  and govde like 'ZZ201DZ1%Saat yanlış girildi') then
  raise exception 'FAIL 201a: Yöneticiye çıkış düzeltmesi bildirimi gitmedi';
end if;
if exists (select 1 from public.cikis_duzeltme_talepleri where bilet_id = v_bilet) then
  raise exception 'FAIL 201a: Personel düzeltmesi istek yazdı';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.bilet_cikis_duzelt(v_bilet, false, false, false, 'NAKIT', null, v_bt.giris_at - interval '1 minute', 'Deneme');
  raise exception 'FAIL 201b: girişten önce çıkış kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Çıkış girişten önce olamaz%' then raise exception 'FAIL 201b: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.bilet_cikis_duzelt_onizle(v_bilet, false, false, false, null, now() + interval '1 hour');
  raise exception 'FAIL 201b: ileride çıkış kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%ileride olamaz%' then raise exception 'FAIL 201b: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.bilet_cikis_duzelt(v_bilet, false, false, false, 'NAKIT', -1, null, 'Deneme');
  raise exception 'FAIL 201b: negatif ücret kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%negatif%' then raise exception 'FAIL 201b: beklenmeyen hata (%)', sqlerrm; end if;
end;
select * into v_rec2 from public.bilet_cikis_duzelt_onizle(v_bilet, true, false, false, null, null);
if v_rec2.ucret_kurus is distinct from v_ucret + (select yikama_kurus from public.tarifeler where gecerli_bitis is null)
   or (select ucret_kurus from public.biletler where id = v_bilet) is distinct from v_ucret then
  raise exception 'FAIL 201b: önizleme yanlış ya da bileti değiştirdi (%)', v_rec2.ucret_kurus;
end if;

perform public.bilet_cikis_duzelt(v_bilet, false, false, false, 'KREDI_KARTI', 1234, null, 'Müşteriyle anlaşıldı');
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.ucret_kurus <> 1234 or v_bt2.tahsil_kurus <> 1234 or not v_bt2.ucret_degistirildi
   or v_bt2.ucret_sebep is distinct from 'Müşteriyle anlaşıldı'
   or v_bt2.odeme_yontemi is distinct from 'KREDI_KARTI' or v_bt2.cikis_at is distinct from v_ts then
  raise exception 'FAIL 201c: Personel''in elle ücreti yanlış (% / %)', v_bt2.ucret_kurus, v_bt2.odeme_yontemi;
end if;
if (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
     where bilet_id = v_bilet and durum <> 'REDDEDILDI') <> 1234 then
  raise exception 'FAIL 201c: tahsilatlar elle ücrete eşit değil';
end if;

raise notice 'PASS 201: Personel''in çıkış düzeltmesi hemen uygulanır (yeni saat ücreti yeniden hesaplar, elle ücret işaretlenir, para karşı kayıtla, iz önceki hâliyle, Yöneticiye bildirim, istek yok); girişten önce, ileride ve negatif reddedilir (114, 119)';

--  202  Çıkış düzeltmesi: Yönetici ve büyük yıkama (114)
--  (a) Yönetici hemen uygular; büyük yıkama kendi fiyatıyla eklenir.
select buyuk_yikama_kurus into v_n from public.tarifeler where gecerli_bitis is null;
perform pg_temp.login(u_yonetici);
select * into v_rec from public.bilet_cikis_duzelt(v_bilet, true, true, false, 'NAKIT', null, null, 'Büyük yıkamaydı');
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_rec.durum is distinct from 'UYGULANDI' or not v_bt2.yikama_buyuk
   or v_bt2.yikama_kurus is distinct from v_n or v_bt2.ucret_kurus is distinct from 1234 + v_n
   or v_bt2.tahsil_kurus is distinct from 1234 + v_n then
  raise exception 'FAIL 202a: Yönetici düzeltmesi hemen uygulanmadı (% / %)', v_rec.durum, v_bt2.ucret_kurus;
end if;
perform pg_temp.login(u_yonetici);
perform public.bilet_cikis_duzelt(v_bilet, true, false, false, 'NAKIT', null, null, 'Normal yıkamaydı');
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.yikama_buyuk or v_bt2.yikama_kurus is distinct from (select yikama_kurus from public.tarifeler where gecerli_bitis is null)
   or v_bt2.ucret_kurus is distinct from 1234 + v_bt2.yikama_kurus then
  raise exception 'FAIL 202b: büyükten normale geçiş yanlış (%)', v_bt2.ucret_kurus;
end if;
if exists (select 1 from public.cikis_duzeltme_talepleri where bilet_id = v_bilet) then
  raise exception 'FAIL 202b: düzeltme istek yazdı';
end if;

raise notice 'PASS 202: Yönetici''nin çıkış düzeltmesi hemen; büyük yıkama kendi fiyatıyla, normale geçince işaret düşer (114)';

--  203  Çıkış düzeltmesi: yetkiler, RLS, onaysız kullanıcı (114 → 119)
foreach v_txt in array array[
  'public.bilet_cikis_duzelt(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text)',
  'public.bilet_cikis_duzelt_onizle(uuid, boolean, boolean, boolean, integer, timestamptz)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 203: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
end loop;
foreach v_txt in array array[
  'public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean, boolean, integer, timestamptz)',
  'public.bilet_cikis_duzelt_uygula(uuid, boolean, boolean, boolean, public.odeme_yontemi, integer, timestamptz, text)',
  'public.cikis_duzelt_talebi_dusur()',
  'public.cikis_duzelt_geri_al(uuid)',
  'public.cikis_duzelt_onayla(uuid)',
  'public.cikis_duzelt_reddet(uuid, text)'] loop
  if has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 203: % kimseye açık olmamalı', v_txt;
  end if;
end loop;
if to_regprocedure('public.bilet_cikis_duzelt(uuid, boolean, boolean, public.odeme_yontemi, text)') is not null
   or to_regprocedure('public.bilet_cikis_duzelt_onizle(uuid, boolean, boolean)') is not null
   or to_regprocedure('public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean)') is not null then
  raise exception 'FAIL 203: eski çıkış düzelt imzaları kalmış';
end if;
if not (select relrowsecurity from pg_class where oid = 'public.cikis_duzeltme_talepleri'::regclass)
   or has_table_privilege('anon', 'public.cikis_duzeltme_talepleri', 'select')
   or not has_table_privilege('authenticated', 'public.cikis_duzeltme_talepleri', 'select')
   or has_table_privilege('authenticated', 'public.cikis_duzeltme_talepleri', 'insert')
   or has_table_privilege('authenticated', 'public.cikis_duzeltme_talepleri', 'update')
   or has_table_privilege('authenticated', 'public.cikis_duzeltme_talepleri', 'delete') then
  raise exception 'FAIL 203: cikis_duzeltme_talepleri yetkileri ya da RLS yanlış';
end if;
perform pg_temp.login(u_pending);
if (select count(*) from public.cikis_duzeltme_talepleri) <> 0 then
  raise exception 'FAIL 203: rolsüz kullanıcı istek gördü';
end if;
begin
  perform public.bilet_cikis_duzelt(v_bilet, false, false, false, 'NAKIT', null, null, 'Deneme');
  raise exception 'FAIL 203: rolsüz kullanıcı çıkış düzeltti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then raise exception 'FAIL 203: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 203: bilet_cikis_duzelt ve önizleme yalnızca authenticated; onay, ret, geri alma (119) ve iç işlemler kimseye açık değil; eski imzalar yok; istek tablosu RLS''li, yalnızca okunur; rolsüz kullanıcı hiçbir şey göremez ve yapamaz (114)';

--  204  Personel'in yeni abonmanı Yönetici onayı bekler (115)
perform pg_temp.logout();
if to_regprocedure('public.abonman_onayla(uuid)') is null
   or to_regprocedure('public.abonman_reddet(uuid, text)') is null
   or to_regprocedure('public.abonman_plaka_degistir(uuid, text)') is null then
  raise exception 'FAIL 204: 115 çalıştırılmadı (abonman_onayla / abonman_reddet / abonman_plaka_degistir yok)';
end if;
select ad_soyad into v_txt3 from public.profiles where id = u_personel;
perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
v_id2 := public.bilet_ac('ZZ204AB1', gen_random_uuid());
perform public.bilet_kapat(v_id2, 'NAKIT');
v_bilet := public.bilet_ac('ZZ204AB1', gen_random_uuid());
v_abonman := public.abonman_ekle('zz204 ab1', 'Bekleyen Müşteri', null, 120000, 10, null, null,
                                 120000, 'NAKIT');
v_id := public.abonman_ekle('ZZ204AB2', 'Peşinli Müşteri', null, 110000, 11, null, null,
                            110000, 'KREDI_KARTI');
v_bilet2 := public.bilet_ac('ZZ204AB2', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '3 hours' where id in (v_bilet, v_bilet2);
perform pg_temp.login(u_personel);
perform public.giris_fisi_bas(v_bilet2, 'PESIN', 240, null, null, false, false, false, 'NAKIT');
perform pg_temp.logout();

if not exists (select 1 from public.abonmanlar
                where id = v_abonman and plaka = 'ZZ204AB1' and durum::text = 'BEKLIYOR'
                  and olusturan = u_personel and onaylayan is null and onay_at is null) then
  raise exception 'FAIL 204a: Personel''in abonmanı onay bekler hâlde yazılmadı';
end if;
if (select count(*) from public.tahsilatlar
     where abonman_id = v_abonman and tur::text = 'ABONMAN' and tutar_kurus = 120000
       and durum::text = 'BEKLIYOR') <> 1 then
  raise exception 'FAIL 204a: ilk ödeme onay bekler hâlde yazılmadı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'abonman_ekle' and row_id = v_abonman and actor = u_personel) then
  raise exception 'FAIL 204a: ekleme denetime yazılmadı';
end if;
if (select count(*) from public.notifications
     where profile_id = u_yonetici and tur::text = 'YENI_ABONMAN'
       and link = '/finans/onay?bolum=abone'
       and govde like '%' || v_txt3 || '%' and govde like '%ZZ204AB1%') <> 1 then
  raise exception 'FAIL 204a: Yönetici''ye onay bağlantılı tek bildirim gitmedi';
end if;

perform pg_temp.login(u_personel);
v_ucret := public.bilet_ucret_onizle(v_bilet);
select a.gecerli into v_bool from public.abonman_gecerli_mi('ZZ204AB1') a;
perform pg_temp.logout();
if exists (select 1 from public.biletler where id in (v_bilet, v_bilet2) and abonman_id is not null) then
  raise exception 'FAIL 204b: onay bekleyen abonman bilete bağlandı';
end if;
if coalesce(v_ucret, 0) <= 0 then
  raise exception 'FAIL 204b: onay bekleyen abonmanın aracı ücretsiz (%)', v_ucret;
end if;
if v_bool is distinct from false then
  raise exception 'FAIL 204b: onay bekleyen abonman girişte geçerli görünüyor';
end if;

select count(*) into v_bigint from public.tahsilatlar;
perform pg_temp.login(u_personel);
foreach v_bool in array array[true, false] loop
  begin
    perform public.abonman_tahsil(v_abonman, 'NAKIT', 120000, v_bool);
    raise exception 'FAIL 204c: onay bekleyen abonman tahsil edildi (uzat %)', v_bool;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    if sqlerrm not like '%onay bekliyor%' then
      raise exception 'FAIL 204c: beklenmeyen hata: %', sqlerrm;
    end if;
  end;
end loop;
perform pg_temp.logout();
if (select count(*) from public.tahsilatlar) <> v_bigint then
  raise exception 'FAIL 204c: reddedilen tahsilat satır bıraktı';
end if;

perform pg_temp.login(u_personel);
select count(*) into v_n from public.abonmanlar
 where id in (v_abonman, v_id) and durum::text = 'BEKLIYOR';
perform pg_temp.logout();
if v_n <> 2 then
  raise exception 'FAIL 204d: Personel onay bekleyen abonmanları göremiyor (% / 2)', v_n;
end if;

raise notice 'PASS 204: Personel''in yeni abonmanı onay bekler; beklerken araç normal öder, tahsil ve uzatma yok; Yönetici''ye Onay › Abone bildirimi (115)';

--  205  Abonmanın onayı: içerideki bilet abonmana geçer (115)
--  (a) Personel onaylayamaz.
perform pg_temp.login(u_personel);
begin
  perform public.abonman_onayla(v_abonman);
  raise exception 'FAIL 205a: Personel abonman onayladı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yönetici%' then raise exception 'FAIL 205a: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar where id = v_abonman and durum::text = 'BEKLIYOR') then
  raise exception 'FAIL 205a: Personel''in denemesi abonmanı değiştirdi';
end if;

perform pg_temp.login(u_yonetici);
perform public.abonman_onayla(v_abonman);
perform public.abonman_onayla(v_id);
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar
                where id = v_abonman and durum = 'AKTIF' and onaylayan = u_yonetici
                  and onay_at is not null and onay_karar = 'ONAYLANDI') then
  raise exception 'FAIL 205b: onay abonmanı AKTIF yapmadı ya da onaylayanı yazmadı';
end if;
if exists (select 1 from public.tahsilatlar where abonman_id in (v_abonman, v_id) and durum::text = 'BEKLIYOR')
   or (select count(*) from public.tahsilatlar
        where abonman_id = v_abonman and durum::text = 'ONAYLANDI') <> 1 then
  raise exception 'FAIL 205b: abonmanın ilk ödemesi onaylanmadı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'abonman_onay' and row_id = v_abonman and actor = u_yonetici) then
  raise exception 'FAIL 205b: onay denetime yazılmadı';
end if;
if (select count(*) from public.notifications
     where profile_id = u_personel and tur::text = 'ABONMAN_KARAR'
       and link = '/abonman/' || v_abonman and govde like '%ZZ204AB1%') <> 1 then
  raise exception 'FAIL 205b: ekleyene karar bildirimi gitmedi';
end if;

perform pg_temp.login(u_personel);
v_ucret := public.bilet_ucret_onizle(v_bilet);
select a.gecerli into v_bool from public.abonman_gecerli_mi('ZZ204AB1') a;
perform pg_temp.logout();
if not exists (select 1 from public.biletler where id = v_bilet and abonman_id = v_abonman and durum = 'ACIK')
   or v_ucret is distinct from 0 then
  raise exception 'FAIL 205c: içerideki bilet abonmana geçmedi (ücret %)', v_ucret;
end if;
if not exists (select 1 from public.audit_log
                where action = 'bilet_abonmana_baglandi' and row_id = v_bilet) then
  raise exception 'FAIL 205c: bağlama denetime yazılmadı';
end if;
if v_bool is distinct from true then
  raise exception 'FAIL 205c: onaylanan abonman girişte geçerli değil';
end if;
if exists (select 1 from public.biletler where id = v_id2 and abonman_id is not null) then
  raise exception 'FAIL 205c: kapanmış ziyaret abonmana geçti';
end if;
if exists (select 1 from public.biletler where id = v_bilet2 and abonman_id is not null)
   or not exists (select 1 from public.biletler where id = v_bilet2 and pesin_kurus > 0) then
  raise exception 'FAIL 205c: peşin ödenmiş bilet abonmana geçti';
end if;

perform pg_temp.login(u_yonetici);
begin
  perform public.abonman_onayla(v_abonman);
  raise exception 'FAIL 205d: onaylanmış abonman yeniden onaylandı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%onay bekleyen%' then raise exception 'FAIL 205d: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.login(u_pending);
begin
  perform public.abonman_onayla(v_abonman);
  raise exception 'FAIL 205d: rolsüz kullanıcı abonman onayladı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yönetici%' then raise exception 'FAIL 205d: beklenmeyen hata (rolsüz): %', sqlerrm; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 205: onay abonmanı ve ilk ödemesini onaylar; plakanın içerideki bileti abonmana geçer (ücret 0); kapanmış ziyaret ve peşinli bilet değişmez; yalnızca Yönetici (115)';

--  206  Abonmanın reddi; Yönetici'nin eklediği hemen geçerli (115)
perform pg_temp.login(u_personel);
v_id := public.abonman_ekle('ZZ206RD1', 'Ret Müşteri', null, 90000, 6, null, null, 90000, 'NAKIT');
begin
  perform public.abonman_reddet(v_id, 'Deneme');
  raise exception 'FAIL 206a: Personel abonman reddetti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yönetici%' then raise exception 'FAIL 206a: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.login(u_yonetici);
begin
  perform public.abonman_reddet(v_id, repeat('x', 201));
  raise exception 'FAIL 206a: 201 karakter sebep kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%200%' then raise exception 'FAIL 206a: beklenmeyen hata (sebep): %', sqlerrm; end if;
end;
perform public.abonman_reddet(v_id, '  Yanlış plaka  ');
perform pg_temp.logout();

if not exists (select 1 from public.abonmanlar
                where id = v_id and durum = 'IPTAL' and ret_sebep = 'Yanlış plaka'
                  and onaylayan = u_yonetici and onay_at is not null
                  and onay_karar = 'REDDEDILDI') then
  raise exception 'FAIL 206b: ret abonmanı sebebiyle iptal etmedi';
end if;
if exists (select 1 from public.tahsilatlar where abonman_id = v_id and durum::text <> 'REDDEDILDI')
   or not exists (select 1 from public.tahsilatlar where abonman_id = v_id and durum::text = 'REDDEDILDI') then
  raise exception 'FAIL 206b: retle ilk ödeme reddedilmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'abonman_ret' and row_id = v_id and actor = u_yonetici) then
  raise exception 'FAIL 206b: ret denetime yazılmadı';
end if;
if (select count(*) from public.notifications
     where profile_id = u_personel and tur::text = 'ABONMAN_KARAR'
       and govde like '%ZZ206RD1%' and govde like '%Yanlış plaka%') <> 1 then
  raise exception 'FAIL 206b: ekleyene ret bildirimi gitmedi';
end if;

perform pg_temp.login(u_yonetici);
begin
  perform public.abonman_reddet(v_id, null);
  raise exception 'FAIL 206c: reddedilmiş abonman yeniden reddedildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%onay bekleyen%' then raise exception 'FAIL 206c: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.login(u_personel);
v_id2 := public.abonman_ekle('ZZ206RD1', 'Ret Müşteri', null, 90000, 6, null, null, 90000, 'NAKIT');
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar where id = v_id2 and durum::text = 'BEKLIYOR') then
  raise exception 'FAIL 206c: reddedilen plaka yeniden eklenemedi';
end if;

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ206YN1', gen_random_uuid());
perform pg_temp.login(u_yonetici);
v_id := public.abonman_ekle('ZZ206YN1', 'Yönetici Müşteri', null, 100000, 13, null, null, 0, null);
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar
                where id = v_id and durum = 'AKTIF' and olusturan = u_yonetici) then
  raise exception 'FAIL 206d: Yönetici''nin abonmanı hemen geçerli değil';
end if;
if not exists (select 1 from public.biletler where id = v_bilet2 and abonman_id = v_id) then
  raise exception 'FAIL 206d: Yönetici''nin abonmanı içerideki bileti bağlamadı';
end if;

raise notice 'PASS 206: ret abonmanı sebebiyle iptal eder, ilk ödemeyi reddeder, ekleyene bildirir; plaka yeniden eklenebilir; Yönetici''nin eklediği hemen geçerli (115)';

--  207  Abonmanın plakası Düzenle'den değişir (115)
--  v_abonman: ZZ204AB1, AKTIF, içerideki v_bilet bağlı (PASS 205).
perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ207YN2', gen_random_uuid());
begin
  perform public.abonman_plaka_degistir(v_abonman, 'ZZ207YN2');
  raise exception 'FAIL 207a: Personel plakayı değiştirdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yönetici%' then raise exception 'FAIL 207a: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.login(u_yonetici);
foreach v_txt in array array['!', 'ZZ206YN1'] loop
  begin
    perform public.abonman_plaka_degistir(v_abonman, v_txt);
    raise exception 'FAIL 207a: % kabul edildi', v_txt;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    if (v_txt = '!' and sqlerrm not like '%Geçerli bir plaka%')
       or (v_txt <> '!' and sqlerrm not like '%başka bir abonmanı var%') then
      raise exception 'FAIL 207a: % için beklenmeyen hata: %', v_txt, sqlerrm;
    end if;
  end;
end loop;
perform public.abonman_plaka_degistir(v_abonman, ' zz207 yn2 ');
perform pg_temp.logout();

if not exists (select 1 from public.abonmanlar where id = v_abonman and plaka = 'ZZ207YN2') then
  raise exception 'FAIL 207b: plaka değişmedi';
end if;
if exists (select 1 from public.biletler where id = v_bilet and abonman_id is not null) then
  raise exception 'FAIL 207b: eski plakanın bileti abonmanda kaldı';
end if;
if not exists (select 1 from public.biletler where id = v_bilet2 and abonman_id = v_abonman) then
  raise exception 'FAIL 207b: yeni plakanın içerideki bileti abonmana geçmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'abonman_plaka_degistir' and row_id = v_abonman
                  and actor = u_yonetici
                  and detay ->> 'eski' = 'ZZ204AB1' and detay ->> 'yeni' = 'ZZ207YN2') then
  raise exception 'FAIL 207b: plaka değişikliği denetime eski/yeni ile yazılmadı';
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ207BK2', gen_random_uuid());
v_id := public.abonman_ekle('ZZ207BK1', 'Bekleyen', null, 90000, 6, null, null, 90000, 'NAKIT');
perform pg_temp.login(u_yonetici);
perform public.abonman_plaka_degistir(v_id, 'ZZ207BK2');
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar where id = v_id and plaka = 'ZZ207BK2' and durum::text = 'BEKLIYOR')
   or exists (select 1 from public.biletler where id = v_bilet and abonman_id is not null) then
  raise exception 'FAIL 207c: bekleyen abonmanın plakası değişmedi ya da bilet bağlandı';
end if;

foreach v_txt in array array['public.abonman_onayla(uuid)',
                             'public.abonman_reddet(uuid, text)',
                             'public.abonman_plaka_degistir(uuid, text)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 207d: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
end loop;
foreach v_txt2 in array array['anon', 'authenticated', 'service_role'] loop
  if has_function_privilege(v_txt2, 'public.abonman_bilet_bagla()', 'execute') then
    raise exception 'FAIL 207d: abonman_bilet_bagla % rolüne açık', v_txt2;
  end if;
end loop;
if not public.bildirim_yonetici_turu('YENI_ABONMAN')
   or public.bildirim_yonetici_turu('ABONMAN_KARAR') then
  raise exception 'FAIL 207d: bildirim türleri yanlış sınıflandı';
end if;
perform pg_temp.login(u_pending);
if (select count(*) from public.abonmanlar) <> 0 then
  raise exception 'FAIL 207d: rolsüz kullanıcı abonman gördü';
end if;
begin
  perform public.abonman_plaka_degistir(v_id, 'ZZ207XX1');
  raise exception 'FAIL 207d: rolsüz kullanıcı plaka değiştirdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yönetici%' then raise exception 'FAIL 207d: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.abonman_reddet(v_id, null);
  raise exception 'FAIL 207d: rolsüz kullanıcı abonman reddetti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yönetici%' then raise exception 'FAIL 207d: beklenmeyen hata (ret): %', sqlerrm; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 207: plaka değişikliği yalnızca Yönetici''de; içerideki bilet yeni plakaya geçer, eskisi çözülür; çakışma ve geçersiz plaka reddedilir; yetkiler; rolsüz kullanıcı hiçbir şey yapamaz (115)';

--  208  Abonmanlı aracın yıkaması ücretlidir (116)
if public.bilet_ucreti(jsonb_populate_record(null::public.biletler, jsonb_build_object(
     'abonman_id', gen_random_uuid(), 'yikama_kurus', 15000, 'giris_at', now())), now()) is distinct from 15000 then
  raise exception 'FAIL 208a: abonman + yıkama yalnızca yıkama değil';
end if;
if public.bilet_ucreti(jsonb_populate_record(null::public.biletler, jsonb_build_object(
     'abonman_id', gen_random_uuid(), 'giris_at', now())), now()) is distinct from 0 then
  raise exception 'FAIL 208b: yıkamasız abonman 0 değil';
end if;
if public.bilet_ucreti(jsonb_populate_record(null::public.biletler, jsonb_build_object(
     'abonman_id', gen_random_uuid(), 'yikama_kurus', 15000, 'ucret_elle_kurus', 9000,
     'giris_at', now())), now()) is distinct from 15000 then
  raise exception 'FAIL 208c: abonmanda elle ücret abonmanın önüne geçti';
end if;
if public.bilet_ucreti(jsonb_populate_record(null::public.biletler, jsonb_build_object(
     'yikama_kurus', 15000, 'ucret_elle_kurus', 9000, 'giris_at', now())), now()) is distinct from 9000 then
  raise exception 'FAIL 208d: onaylı elle ücret bütün ücret değil (112)';
end if;
if public.bilet_ucreti(jsonb_populate_record(null::public.biletler, jsonb_build_object(
     'misafir_kurus', 5000, 'yikama_kurus', 15000, 'giris_at', now())), now()) is distinct from 20000 then
  raise exception 'FAIL 208e: misafir + yıkama toplanmadı';
end if;
raise notice 'PASS 208: abonmanlı aracın yıkaması ücretli; elle ücret bütün ücret; misafir + yıkama (116)';

--  209  Onay kartında aracın fotoğrafları (117)
perform pg_temp.logout();
if not exists (select 1 from pg_proc p
                where p.proname = 'onay_listesi' and p.pronamespace = 'public'::regnamespace
                  and 'giris_yakin' = any(p.proargnames)) then
  raise exception 'FAIL 209: 117 çalıştırılmadı (onay_listesi fotoğraf döndürmüyor)';
end if;
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi,
                             giris_kaynak, cikis_kaynak, cikis_by,
                             giris_foto, cikis_foto, giris_yakin, cikis_yakin)
values (gen_random_uuid(), 'ZZ209FT1', now() - interval '50 minutes', now() - interval '1 minute',
        (select id from public.tarifeler where gecerli_bitis is null order by gecerli_baslangic desc limit 1),
        'KAPALI', 3000, 3000, 'KREDI_KARTI', 'KAMERA', 'KAMERA', u_personel,
        'kamera/zz209-g.jpg', 'kamera/zz209-c.jpg', 'kamera/zz209-g-yakin.jpg', 'kamera/zz209-c-yakin.jpg')
returning id into v_bilet;
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by)
values ('BILET', v_bilet, 3000, 'KREDI_KARTI', null, u_personel)
returning id into v_islem;
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, created_by)
values ('BILET', null, 2000, 'NAKIT', null, u_personel)
returning id into v_hesap;

perform pg_temp.login(u_yonetici);
select * into v_rec from public.onay_listesi('BEKLIYOR') o where o.id = v_islem;
if not found then
  raise exception 'FAIL 209a: bekleyen bilet ödemesi onay_listesi''nde yok';
end if;
if v_rec.bilet_id is distinct from v_bilet
   or v_rec.giris_foto  is distinct from 'kamera/zz209-g.jpg'
   or v_rec.cikis_foto  is distinct from 'kamera/zz209-c.jpg'
   or v_rec.giris_yakin is distinct from 'kamera/zz209-g-yakin.jpg'
   or v_rec.cikis_yakin is distinct from 'kamera/zz209-c-yakin.jpg'
   or v_rec.yontem is distinct from 'KREDI_KARTI' then
  raise exception 'FAIL 209a: bilet satırı yanlış (bilet %, giriş %, çıkış %, yakın % / %)',
    v_rec.bilet_id, v_rec.giris_foto, v_rec.cikis_foto, v_rec.giris_yakin, v_rec.cikis_yakin;
end if;
select * into v_rec from public.onay_listesi('BEKLIYOR') o where o.id = v_hesap;
if not found then
  raise exception 'FAIL 209b: biletsiz ödeme onay_listesi''nde yok';
end if;
if v_rec.bilet_id is not null or v_rec.giris_foto is not null or v_rec.cikis_foto is not null
   or v_rec.giris_yakin is not null or v_rec.cikis_yakin is not null then
  raise exception 'FAIL 209b: biletsiz satırda fotoğraf var';
end if;
perform pg_temp.logout();

if not has_function_privilege('authenticated', 'public.onay_listesi(public.onay_durum)', 'execute')
   or has_function_privilege('anon', 'public.onay_listesi(public.onay_durum)', 'execute')
   or has_function_privilege('service_role', 'public.onay_listesi(public.onay_durum)', 'execute') then
  raise exception 'FAIL 209c: onay_listesi yetkileri yanlış';
end if;
foreach v_id in array array[u_personel, u_pending] loop
  perform pg_temp.login(v_id);
  begin
    perform * from public.onay_listesi('BEKLIYOR');
    raise exception 'FAIL 209c: Yönetici olmayan onay listesini okudu';
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    if sqlerrm not like '%Yetkiniz yok%' then raise exception 'FAIL 209c: beklenmeyen hata (%)', sqlerrm; end if;
  end;
  perform pg_temp.logout();
end loop;
raise notice 'PASS 209: onay_listesi bileti ve giriş / çıkış fotoğraflarını (yakın plan dahil) döndürür; biletsiz satırda boş; yetkiler aynı (117)';

--  210  Kamera aynı izin daha iyi okumasıyla plakayı düzeltir (118)
perform pg_temp.logout();
if to_regprocedure('public.kamera_plaka_duzelt(uuid, text, uuid)') is null then
  raise exception 'FAIL 210: 118 çalıştırılmadı (kamera_plaka_duzelt yok)';
end if;

foreach v_txt3 in array array['anon', 'authenticated', 'service_role'] loop
  if has_function_privilege(v_txt3, 'public.kamera_plaka_duzelt(uuid, text, uuid)', 'execute') then
    raise exception 'FAIL 210a: kamera_plaka_duzelt % rolüne açık', v_txt3;
  end if;
  if has_function_privilege(v_txt3,
       'public.kamera_tek_kapi_099(text, uuid, timestamptz, text, jsonb, text)', 'execute') then
    raise exception 'FAIL 210a: kamera_tek_kapi_099 % rolüne açık', v_txt3;
  end if;
end loop;
if not has_function_privilege('service_role',
     'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)', 'execute')
   or has_function_privilege('authenticated',
     'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)', 'execute')
   or has_function_privilege('anon',
     'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)', 'execute') then
  raise exception 'FAIL 210a: kamera_tek_kapi yetkileri yanlış';
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.bilet_ac('ZZ210AB1', v_islem, 'KAMERA', now() - interval '1 minute') into v_bilet;
v_hesap := gen_random_uuid();
v_json := public.kamera_tek_kapi('ZZ210AB7', v_hesap, now(), null,
            jsonb_build_object('duzelt_islem_id', v_islem), 'CIKTI');
perform pg_temp.logout();
if v_json ->> 'karar' is distinct from 'YOKSAY'
   or v_json ->> 'sebep' is distinct from 'PLAKA_DUZELTILDI'
   or (v_json ->> 'bilet_id')::uuid is distinct from v_bilet then
  raise exception 'FAIL 210b: düzeltme cevabı yanlış (%)', v_json;
end if;
if not exists (select 1 from public.biletler
                where id = v_bilet and plaka = 'ZZ210AB7' and durum = 'ACIK') then
  raise exception 'FAIL 210b: plaka düzeltilmedi ya da bilet kapandı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'kamera_plaka_duzeltildi' and row_id = v_bilet and actor is null
                  and detay ->> 'eski' = 'ZZ210AB1' and detay ->> 'yeni' = 'ZZ210AB7'
                  and detay ->> 'islem' = v_hesap::text) then
  raise exception 'FAIL 210b: düzeltme denetime yazılmadı';
end if;
if (select count(*) from public.notifications
     where profile_id = u_yonetici and tur::text = 'KAMERA_HAREKET'
       and govde like '%ZZ210AB1%' and govde like '%ZZ210AB7%'
       and link = '/gise/bilet/' || v_bilet) <> 1 then
  raise exception 'FAIL 210b: Yönetici''ye düzeltme bildirimi gitmedi';
end if;

perform pg_temp.kamera();
v_json := public.kamera_tek_kapi('ZZ210AB7', v_hesap, now(), null,
            jsonb_build_object('duzelt_islem_id', v_islem), 'CIKTI');
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'PLAKA_DUZELTILDI'
   or not exists (select 1 from public.biletler where id = v_bilet and durum = 'ACIK')
   or (select count(*) from public.audit_log
        where action = 'kamera_plaka_duzeltildi' and row_id = v_bilet) <> 1 then
  raise exception 'FAIL 210c: tekrar gelen düzeltme yanlış işlendi (%)', v_json;
end if;

v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.bilet_ac('ZZ210YK1', v_islem, 'KAMERA', now() - interval '1 minute') into v_bilet2;
v_json := public.kamera_tek_kapi('ZZ210YK7', gen_random_uuid(), now(), null, null, 'CIKTI');
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'YENI_GIRIS_BENZER'
   or not exists (select 1 from public.biletler where id = v_bilet2 and plaka = 'ZZ210YK1') then
  raise exception 'FAIL 210d: anahtarsız gönderimin davranışı değişti (%)', v_json;
end if;

perform pg_temp.audit_kisi_yaz(u_personel, v_bilet2);
perform pg_temp.kamera();
v_json := public.kamera_tek_kapi('ZZ210YK7', gen_random_uuid(), now(), null,
            jsonb_build_object('duzelt_islem_id', v_islem), 'CIKTI');
perform pg_temp.logout();
if v_json ->> 'sebep' = 'PLAKA_DUZELTILDI'
   or not exists (select 1 from public.biletler where id = v_bilet2 and plaka = 'ZZ210YK1') then
  raise exception 'FAIL 210e1: kişinin dokunduğu bilet düzeltildi (%)', v_json;
end if;
v_islem := gen_random_uuid();
perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then perform public.vardiya_ac(0); end if;
select public.bilet_ac('ZZ210MB1', v_islem) into v_bilet2;
perform pg_temp.logout();
perform pg_temp.kamera();
v_json := public.kamera_tek_kapi('ZZ210MB7', gen_random_uuid(), now(), null,
            jsonb_build_object('duzelt_islem_id', v_islem), 'CIKTI');
perform pg_temp.logout();
if v_json ->> 'sebep' = 'PLAKA_DUZELTILDI'
   or not exists (select 1 from public.biletler where id = v_bilet2 and plaka = 'ZZ210MB1') then
  raise exception 'FAIL 210e2: elle açılmış bilet düzeltildi (%)', v_json;
end if;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.bilet_ac('ZZ210FK1', v_islem, 'KAMERA', now() - interval '1 minute') into v_bilet2;
v_json := public.kamera_tek_kapi('ZZ219XY9', gen_random_uuid(), now(), null,
            jsonb_build_object('duzelt_islem_id', v_islem), 'CIKTI');
perform pg_temp.logout();
if v_json ->> 'sebep' = 'PLAKA_DUZELTILDI'
   or not exists (select 1 from public.biletler where id = v_bilet2 and plaka = 'ZZ210FK1') then
  raise exception 'FAIL 210e3: çok farklı plaka düzeltmede kullanıldı (%)', v_json;
end if;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.bilet_ac('ZZ210CK1', v_islem, 'KAMERA', now() - interval '1 minute') into v_bilet2;
perform public.bilet_ac('ZZ210CK2', gen_random_uuid(), 'KAMERA', now() - interval '2 minutes');
v_json := public.kamera_tek_kapi('ZZ210CK2', gen_random_uuid(), now(), null,
            jsonb_build_object('duzelt_islem_id', v_islem), 'CIKTI');
perform pg_temp.logout();
if v_json ->> 'sebep' = 'PLAKA_DUZELTILDI'
   or not exists (select 1 from public.biletler where id = v_bilet2 and plaka = 'ZZ210CK1') then
  raise exception 'FAIL 210e4: içerideki başka bilete çakışan düzeltme (%)', v_json;
end if;
v_islem := gen_random_uuid();
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, giris_kaynak, pesin_kurus)
values (v_islem, 'ZZ210PS1', now() - interval '1 minute',
        (select id from public.tarifeler where gecerli_bitis is null order by gecerli_baslangic desc limit 1),
        'ACIK', 'KAMERA', 5000)
returning id into v_bilet2;
perform pg_temp.kamera();
v_json := public.kamera_tek_kapi('ZZ210PS7', gen_random_uuid(), now(), null,
            jsonb_build_object('duzelt_islem_id', v_islem), 'CIKTI');
perform pg_temp.logout();
if v_json ->> 'sebep' = 'PLAKA_DUZELTILDI'
   or not exists (select 1 from public.biletler where id = v_bilet2 and plaka = 'ZZ210PS1') then
  raise exception 'FAIL 210e5: peşin ödenmiş bilet düzeltildi (%)', v_json;
end if;
v_islem := gen_random_uuid();
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, giris_kaynak, cikis_kaynak)
values (v_islem, 'ZZ210KP1', now() - interval '3 minutes', now() - interval '1 minute',
        (select id from public.tarifeler where gecerli_bitis is null order by gecerli_baslangic desc limit 1),
        'KAPALI', 0, 'KAMERA', 'KAMERA')
returning id into v_bilet2;
perform pg_temp.kamera();
v_json := public.kamera_tek_kapi('ZZ210KP7', gen_random_uuid(), now(), null,
            jsonb_build_object('duzelt_islem_id', v_islem), 'CIKTI');
perform pg_temp.logout();
if v_json ->> 'sebep' = 'PLAKA_DUZELTILDI'
   or not exists (select 1 from public.biletler where id = v_bilet2 and plaka = 'ZZ210KP1') then
  raise exception 'FAIL 210e6: kapanmış bilet düzeltildi (%)', v_json;
end if;
raise notice 'PASS 210: kamera aynı izin daha iyi okumasıyla açık kamera biletinin plakasını düzeltir; tekrar gelen gönderim bileti kapatmaz; dokunulmuş, elle açılmış, çok farklı, çakışan, peşin ve kapanmış bilette düzeltme yok; anahtarsız davranış aynı; yetkiler (118)';

--  211  Hareketler: liste ve otopark ücretinin geri alınması (119)
select * into v_tr2 from public.tarifeler where gecerli_bitis is null order by gecerli_baslangic desc limit 1;
perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(0, 20000, 10000, 0, 50000, 'SURELI', 0, null, 15000, 10000, 25000);
perform pg_temp.logout();

perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
v_bilet := public.bilet_ac('ZZ211OT1', gen_random_uuid());
perform public.bilet_yikama(v_bilet, true);
perform public.bilet_ticari(v_bilet, true);
perform public.bilet_otopark(v_bilet, false);
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
select * into v_rec from public.hareketler_listesi(7) h where h.bilet_id = v_bilet;
perform pg_temp.logout();
if v_rec.hareket_id is null or v_rec.tur is distinct from 'OTOPARK' or v_rec.plaka is distinct from 'ZZ211OT1'
   or v_rec.engel is not null or v_rec.geri_alindi or v_rec.fis_var or v_rec.tahsilat_var
   or v_rec.yapan_id is distinct from u_personel or v_rec.bilet_durum is distinct from 'ACIK' then
  raise exception 'FAIL 211a: Hareketler satırı yanlış (%)', row_to_json(v_rec);
end if;
v_bigint := v_rec.hareket_id;

perform pg_temp.login(u_personel);
begin
  perform public.hareketler_listesi(7);
  raise exception 'FAIL 211b: Personel Hareketler''i gördü';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then raise exception 'FAIL 211b: beklenmeyen hata (%)', sqlerrm; end if;
end;
begin
  perform public.hareket_geri_al(v_bigint, null);
  raise exception 'FAIL 211b: Personel değişikliği geri aldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yalnızca Yönetici%' then raise exception 'FAIL 211b: beklenmeyen hata (geri al): %', sqlerrm; end if;
end;
perform pg_temp.login(u_pending);
begin
  perform public.hareketler_listesi(7);
  raise exception 'FAIL 211b: rolsüz kullanıcı Hareketler''i gördü';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_yonetici);
select * into v_rec2 from public.hareket_geri_al(v_bigint, '  Yıkama yapılmadı  ');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
v_ucret := public.ucret_hesapla(v_bt.giris_at, now(), v_bt.tarife_id);
if v_bt.otopark_kapali_at is not null or v_bt.otopark_kapali_by is not null
   or v_bt.ticari_kurus is distinct from 10000 or v_bt.yikama_kurus is distinct from 15000 then
  raise exception 'FAIL 211c: otopark ücreti geri gelmedi (kapalı %, büyük araç %)', v_bt.otopark_kapali_at, v_bt.ticari_kurus;
end if;
perform pg_temp.login(u_personel);
v_ucret2 := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_ucret2 is distinct from v_ucret + 25000 then
  raise exception 'FAIL 211c: geri alınan biletin ücreti tam değil (% ≠ %)', v_ucret2, v_ucret + 25000;
end if;
if not exists (select 1 from public.audit_log
                where action = 'hareket_geri_alindi' and row_id = v_bilet and actor = u_yonetici
                  and (detay ->> 'hareket_id')::bigint = v_bigint and detay ->> 'tur' = 'OTOPARK'
                  and detay ->> 'sebep' = 'Yıkama yapılmadı') then
  raise exception 'FAIL 211c: geri alma audit_log''a yazılmadı';
end if;
if not exists (select 1 from public.notifications
                where profile_id = u_personel and tur::text = 'HAREKET_GERI' and govde like 'ZZ211OT1%') then
  raise exception 'FAIL 211c: değişikliği yapana bildirim gitmedi';
end if;

perform pg_temp.login(u_yonetici);
select * into v_rec from public.hareketler_listesi(7) h where h.hareket_id = v_bigint;
if not v_rec.geri_alindi or v_rec.engel is null or v_rec.geri_alan is null or v_rec.geri_at is null then
  raise exception 'FAIL 211d: geri alınan satır işaretlenmedi (%)', row_to_json(v_rec);
end if;
begin
  perform public.hareket_geri_al(v_bigint, null);
  raise exception 'FAIL 211d: aynı değişiklik ikinci kez geri alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten geri alındı%' then raise exception 'FAIL 211d: beklenmeyen hata (%)', sqlerrm; end if;
end;
if exists (select 1 from public.hareketler_listesi(7) h where h.bilet_id = v_bilet and h.hareket_id <> v_bigint) then
  raise exception 'FAIL 211d: geri alma yeni bir hareket gibi listelendi';
end if;

v_bilet2 := public.bilet_ac('ZZ211OT2', gen_random_uuid());
perform public.bilet_yikama(v_bilet2, true);
perform public.bilet_otopark(v_bilet2, false);
if not exists (select 1 from public.hareketler_listesi(7) h
                where h.bilet_id = v_bilet2 and h.tur = 'OTOPARK' and h.yapan_id = u_yonetici and h.engel is null) then
  raise exception 'FAIL 211e: Yönetici''nin değişikliği listede yok';
end if;
perform public.bilet_yikama(v_bilet2, false);
select * into v_rec from public.hareketler_listesi(7) h where h.bilet_id = v_bilet2;
if v_rec.engel is null then
  raise exception 'FAIL 211e: artık geçerli olmayan değişiklik geri alınabilir görünüyor';
end if;
perform pg_temp.logout();

raise notice 'PASS 211: Hareketler herkesin değişikliğini gösterir; yalnızca Yönetici görür ve geri alır; otopark ücretinin geri alınması ücreti ve Büyük araç''ı getirir, iz ve bildirim bırakır; ikinci kez ve geçersizleşmiş değişiklik geri alınmaz (119)';

--  212  Anlaşmalı fiyatın geri alınması: açık ve kapanmış bilet (119)
--  (a) İki değişiklik: eskisi geri alınamaz; önce yenisi, sonra eskisi.
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ212AN1', gen_random_uuid());
perform public.bilet_anlasma(v_bilet, 60000, 72);
perform public.bilet_anlasma(v_bilet, 50000, 24);
perform pg_temp.login(u_yonetici);
select min(h.hareket_id), max(h.hareket_id) into v_bigint, v_bigint2
  from public.hareketler_listesi(7) h where h.bilet_id = v_bilet and h.tur = 'ANLASMA';
if v_bigint is null or v_bigint = v_bigint2 then
  raise exception 'FAIL 212a: iki anlaşma değişikliği listede değil';
end if;
begin
  perform public.hareket_geri_al(v_bigint, null);
  raise exception 'FAIL 212a: daha yeni değişiklik varken eskisi geri alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%daha yeni%' then raise exception 'FAIL 212a: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform public.hareket_geri_al(v_bigint2, null);
if not exists (select 1 from public.biletler where id = v_bilet and anlasma_kurus = 60000
                and anlasma_bitis = giris_at + interval '72 hours') then
  raise exception 'FAIL 212a: yenisi geri alınınca önceki anlaşma gelmedi';
end if;
perform public.hareket_geri_al(v_bigint, null);
perform pg_temp.logout();
if exists (select 1 from public.biletler where id = v_bilet and (anlasma_kurus is not null or anlasma_bitis is not null)) then
  raise exception 'FAIL 212a: ilki geri alınınca anlaşma kalkmadı';
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ212AN2', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '5 hours' where id = v_bilet;
perform pg_temp.login(u_personel);
perform public.bilet_anlasma(v_bilet, 1000, 24);
perform public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.logout();
insert into public.fis_basimlari (bilet_id, tur) values (v_bilet, 'CIKIS');
select count(*) into v_n2 from public.tahsilatlar where bilet_id = v_bilet;
perform pg_temp.login(u_yonetici);
select * into v_rec from public.hareketler_listesi(7) h where h.bilet_id = v_bilet;
if v_rec.engel is not null or not v_rec.fis_var or not v_rec.tahsilat_var or v_rec.bilet_durum is distinct from 'KAPALI' then
  raise exception 'FAIL 212b: kapanmış biletin satırı yanlış (%)', row_to_json(v_rec);
end if;
select * into v_rec2 from public.hareket_geri_al(v_rec.hareket_id, null);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
v_ucret := public.ucret_hesapla(v_bt.giris_at, v_bt.cikis_at, v_bt.tarife_id);
if v_bt.anlasma_kurus is not null or v_bt.ucret_kurus is distinct from v_ucret or v_bt.tahsil_kurus is distinct from 1000
   or v_bt.durum <> 'KAPALI' or v_rec2.ucret_kurus is distinct from v_ucret or v_rec2.iade_kurus is distinct from 0
   or v_rec2.tahsil_kurus is distinct from 1000 then
  raise exception 'FAIL 212b: kapanmış bilette anlaşmanın geri alınması yanlış (ücret % ≠ %, tahsil %)',
    v_bt.ucret_kurus, v_ucret, v_bt.tahsil_kurus;
end if;
if (select count(*) from public.tahsilatlar where bilet_id = v_bilet) <> v_n2 then
  raise exception 'FAIL 212b: borç kalacakken para kaydı yazıldı';
end if;
if not v_bt.fark_borcu then
  raise exception 'FAIL 212b: fark borcu biletin üstünde işaretlenmedi';
end if;
perform pg_temp.login(u_yonetici);
v_n := public.bilet_tahsil(v_bilet, 'KREDI_KARTI');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_n is distinct from v_ucret - 1000 or v_bt.tahsil_kurus is distinct from v_ucret
   or v_bt.odeme_yontemi is distinct from 'KREDI_KARTI'
   or not exists (select 1 from public.tahsilatlar where bilet_id = v_bilet and tutar_kurus = v_ucret - 1000
                   and yontem = 'KREDI_KARTI' and iptal_of is null) then
  raise exception 'FAIL 212b2: kalan borç Ödeme topla ile alınmadı (alınan %, tahsil % / %)', v_n, v_bt.tahsil_kurus, v_ucret;
end if;
perform pg_temp.login(u_yonetici);
begin
  perform public.bilet_tahsil(v_bilet, 'NAKIT');
  raise exception 'FAIL 212b2: ödenmiş bilet yeniden tahsil edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten alınmış%' then raise exception 'FAIL 212b2: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ212AN3', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '30 minutes' where id = v_bilet;
perform pg_temp.login(u_personel);
perform public.bilet_anlasma(v_bilet, 90000, 24);
perform public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.login(u_yonetici);
select h.hareket_id into v_bigint from public.hareketler_listesi(7) h where h.bilet_id = v_bilet;
select * into v_rec2 from public.hareket_geri_al(v_bigint, null);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
v_ucret := public.ucret_hesapla(v_bt.giris_at, v_bt.cikis_at, v_bt.tarife_id);
if v_bt.ucret_kurus is distinct from v_ucret or v_bt.tahsil_kurus is distinct from v_ucret
   or v_rec2.iade_kurus is distinct from 90000 - v_ucret or v_ucret >= 90000 then
  raise exception 'FAIL 212c: fazla alınan para iade edilmedi (ücret %, tahsil %, iade %)',
    v_bt.ucret_kurus, v_bt.tahsil_kurus, v_rec2.iade_kurus;
end if;
if v_bt.fark_borcu then
  raise exception 'FAIL 212c: borç yokken fark borcu işaretlendi';
end if;
if (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
     where bilet_id = v_bilet and durum <> 'REDDEDILDI') is distinct from v_ucret
   or not exists (select 1 from public.tahsilatlar where bilet_id = v_bilet and tutar_kurus = -90000
                   and iptal_of is not null and aciklama = 'Değişiklik geri alındı')
   or not exists (select 1 from public.tahsilatlar where bilet_id = v_bilet and tutar_kurus = v_ucret
                   and iptal_of is null and yontem = 'NAKIT' and aciklama = 'Değişiklik geri alındı') then
  raise exception 'FAIL 212c: iade karşı kayıt + yeni satırla yazılmadı';
end if;

raise notice 'PASS 212: anlaşmanın geri alınması önceki anlaşmayı getirir, önce yenisi; kapanmış bilette ücret yeniden hesaplanır, alınan para kalır (fark borç, Ödeme topla ile alınır — 120), fazlası karşı kayıtla iade; fiş ve tahsilat uyarısı listede (119)';

--  213  Ücret değişikliğinin geri alınması (119)
--  (a) Açık bilet: elle ücret kalkar, tarife döner.
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ213UC1', gen_random_uuid());
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform public.bilet_ucret_iste(v_bilet, 5000, 'İtiraz');
perform pg_temp.login(u_yonetici);
select h.hareket_id into v_bigint from public.hareketler_listesi(7) h where h.bilet_id = v_bilet and h.tur = 'UCRET';
perform public.hareket_geri_al(v_bigint, null);
perform pg_temp.login(u_personel);
v_ucret2 := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_bigint is null or v_ucret2 is distinct from v_ucret
   or exists (select 1 from public.biletler where id = v_bilet and (ucret_elle_kurus is not null or ucret_elle_sebep is not null)) then
  raise exception 'FAIL 213a: açık bilette elle ücret geri alınmadı (% ≠ %)', v_ucret2, v_ucret;
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ213UC2', gen_random_uuid());
perform public.bilet_ucret_iste(v_bilet, 100000, 'Hasar');
perform public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.login(u_yonetici);
select h.hareket_id into v_bigint from public.hareketler_listesi(7) h where h.bilet_id = v_bilet;
select * into v_rec2 from public.hareket_geri_al(v_bigint, null);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
v_ucret := public.ucret_hesapla(v_bt.giris_at, v_bt.cikis_at, v_bt.tarife_id);
if v_bt.ucret_kurus is distinct from v_ucret or v_bt.ucret_degistirildi or v_bt.ucret_sebep is not null
   or v_bt.ucret_elle_kurus is not null or v_bt.tahsil_kurus is distinct from v_ucret
   or v_rec2.iade_kurus is distinct from 100000 - v_ucret then
  raise exception 'FAIL 213b: kapanmış bilette elle ücretin geri alınması yanlış (ücret %, tahsil %, iade %)',
    v_bt.ucret_kurus, v_bt.tahsil_kurus, v_rec2.iade_kurus;
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ213UC3', gen_random_uuid());
perform public.bilet_ucret_iste(v_bilet, 5000, 'İtiraz');
perform pg_temp.login(u_yonetici);
perform public.bilet_kapat(v_bilet, 'NAKIT', 7000, 'Çıkışta pazarlık');
select * into v_rec from public.hareketler_listesi(7) h where h.bilet_id = v_bilet;
if v_rec.engel is null then
  raise exception 'FAIL 213c: çıkışta değişen ücret listede geri alınabilir görünüyor';
end if;
begin
  perform public.hareket_geri_al(v_rec.hareket_id, null);
  raise exception 'FAIL 213c: çıkışta elle değişen ücretin altındaki değişiklik geri alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Çıkışta ücret elle%' then raise exception 'FAIL 213c: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 213: ücret değişikliğinin geri alınması açık bilette tarifeyi, kapanmışta yeniden hesaplanan ücreti getirir (elle izi kalkar, fazlası iade); çıkışta ayrıca değişen ücrette geri alınmaz (119)';

--  214  Çıkış düzeltmesinin geri alınması (119)
--  (a) Saat geri alınmıştı (ücret düşmüş, para iade edilmişti): saat ve
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ214DZ1', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '5 hours' where id = v_bilet;
perform pg_temp.login(u_personel);
perform public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
perform pg_temp.login(u_personel);
perform public.bilet_cikis_duzelt(v_bilet, false, false, false, 'NAKIT', null, v_bt.cikis_at - interval '3 hours', 'Saat yanlış');
perform pg_temp.logout();
select tahsil_kurus into v_n from public.biletler where id = v_bilet;
select count(*) into v_n2 from public.tahsilatlar where bilet_id = v_bilet;
perform pg_temp.login(u_yonetici);
select * into v_rec from public.hareketler_listesi(7) h where h.bilet_id = v_bilet and h.tur = 'CIKIS';
if v_rec.hareket_id is null or v_rec.engel is not null or not v_rec.tahsilat_var then
  raise exception 'FAIL 214a: çıkış düzeltmesi listede yanlış (%)', row_to_json(v_rec);
end if;
select * into v_rec2 from public.hareket_geri_al(v_rec.hareket_id, null);
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.cikis_at is distinct from v_bt.cikis_at or v_bt2.ucret_kurus is distinct from v_bt.ucret_kurus
   or v_bt2.tahsil_kurus is distinct from v_n or v_n >= v_bt.ucret_kurus or v_bt2.ucret_degistirildi
   or v_rec2.iade_kurus is distinct from 0 then
  raise exception 'FAIL 214a: saat düzeltmesinin geri alınması yanlış (çıkış %, ücret %, tahsil %)',
    v_bt2.cikis_at, v_bt2.ucret_kurus, v_bt2.tahsil_kurus;
end if;
if (select count(*) from public.tahsilatlar where bilet_id = v_bilet) <> v_n2 then
  raise exception 'FAIL 214a: borç kalacakken para kaydı yazıldı';
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ214DZ2', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '30 minutes' where id = v_bilet;
perform pg_temp.login(u_personel);
perform public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
perform pg_temp.login(u_personel);
perform public.bilet_cikis_duzelt(v_bilet, true, false, false, 'NAKIT', null, null, 'Yıkama unutuldu');
perform pg_temp.login(u_yonetici);
select h.hareket_id into v_bigint from public.hareketler_listesi(7) h where h.bilet_id = v_bilet;
select * into v_rec2 from public.hareket_geri_al(v_bigint, null);
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.yikama_kurus is not null or v_bt2.yikama_at is not null or v_bt2.ucret_kurus is distinct from v_bt.ucret_kurus
   or v_bt2.tahsil_kurus is distinct from v_bt.ucret_kurus or v_rec2.iade_kurus is distinct from 15000
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and durum <> 'REDDEDILDI') is distinct from v_bt.ucret_kurus then
  raise exception 'FAIL 214b: yıkama düzeltmesinin geri alınması yanlış (ücret %, tahsil %, iade %)',
    v_bt2.ucret_kurus, v_bt2.tahsil_kurus, v_rec2.iade_kurus;
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ214DZ3', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '30 minutes' where id = v_bilet;
perform pg_temp.login(u_personel);
perform public.bilet_kapat(v_bilet, 'NAKIT');
perform public.bilet_cikis_duzelt(v_bilet, false, false, false, 'KREDI_KARTI', null, null, 'Kartla ödedi');
perform pg_temp.login(u_yonetici);
select h.hareket_id into v_bigint from public.hareketler_listesi(7) h where h.bilet_id = v_bilet;
perform public.hareket_geri_al(v_bigint, null);
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.odeme_yontemi is distinct from 'NAKIT' or v_bt2.ucret_kurus <= 0
   or not exists (select 1 from public.tahsilatlar t where t.bilet_id = v_bilet and t.yontem = 'NAKIT'
                   and t.tutar_kurus = v_bt2.ucret_kurus and t.iptal_of is null
                   and t.aciklama = 'Değişiklik geri alındı')
   or (select coalesce(sum(tutar_kurus), 0) from public.tahsilatlar
        where bilet_id = v_bilet and durum <> 'REDDEDILDI') is distinct from v_bt2.ucret_kurus then
  raise exception 'FAIL 214c: yöntem düzeltmesinin geri alınması yanlış (%)', v_bt2.odeme_yontemi;
end if;

raise notice 'PASS 214: çıkış düzeltmesinin geri alınması saati, yıkamayı ve yöntemi getirir; ücret artarsa alınan para kalır (fark borç), düşerse fazlası iade; para eski yöntemle (119)';

--  215  Geri alınmayan değişiklikler (119)
--  (a) İptal edilmiş bilet.
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ215IP1', gen_random_uuid());
perform public.bilet_ucret_iste(v_bilet, 5000, 'İtiraz');
perform pg_temp.login(u_yonetici);
perform public.bilet_iptal(v_bilet, 'Deneme 215a');
select * into v_rec from public.hareketler_listesi(7) h where h.bilet_id = v_bilet;
begin
  perform public.hareket_geri_al(v_rec.hareket_id, null);
  raise exception 'FAIL 215a: iptal edilmiş bilette değişiklik geri alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%İptal edilmiş%' then raise exception 'FAIL 215a: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ215AN1', gen_random_uuid());
perform public.bilet_anlasma(v_bilet, 60000, 24);
perform public.bilet_anlasma(v_bilet, null, null);
perform pg_temp.login(u_yonetici);
select * into v_rec from public.hareketler_listesi(7) h where h.bilet_id = v_bilet;
begin
  perform public.hareket_geri_al(v_rec.hareket_id, null);
  raise exception 'FAIL 215b: kaldırılmış anlaşmanın değişikliği geri alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%değişti%' then raise exception 'FAIL 215b: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ215UC1', gen_random_uuid());
perform public.bilet_ucret_iste(v_bilet, 5000, 'İtiraz');
perform public.bilet_kapat(v_bilet, null, null, null, null, 'MOBIL', false);
perform public.bilet_ucretsiz_cikis(v_bilet, 'DIGER', 'Deneme');
perform pg_temp.login(u_yonetici);
select * into v_rec from public.hareketler_listesi(7) h where h.bilet_id = v_bilet;
begin
  perform public.hareket_geri_al(v_rec.hareket_id, null);
  raise exception 'FAIL 215c: ücretsiz çıkmış bilette değişiklik geri alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Ücretsiz çıkış%' then raise exception 'FAIL 215c: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ215DZ1', gen_random_uuid());
perform public.bilet_ucret_iste(v_bilet, 5000, 'İtiraz');
perform public.bilet_kapat(v_bilet, 'NAKIT');
perform public.bilet_cikis_duzelt(v_bilet, true, false, false, 'NAKIT', null, null, 'Yıkama unutuldu');
perform pg_temp.login(u_yonetici);
select h.hareket_id into v_bigint from public.hareketler_listesi(7) h where h.bilet_id = v_bilet and h.tur = 'UCRET';
select h.hareket_id into v_bigint2 from public.hareketler_listesi(7) h where h.bilet_id = v_bilet and h.tur = 'CIKIS';
begin
  perform public.hareket_geri_al(v_bigint, null);
  raise exception 'FAIL 215d: çıkışı sonradan düzeltilmiş bilette ücret değişikliği geri alındı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Çıkış düzeltilmiş%' then raise exception 'FAIL 215d: beklenmeyen hata (%)', sqlerrm; end if;
end;
perform public.hareket_geri_al(v_bigint2, null);
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.yikama_kurus is not null or v_bt.ucret_kurus <> 5000 or v_bt.tahsil_kurus <> 5000
   or not v_bt.ucret_degistirildi or v_bt.ucret_sebep is distinct from 'İtiraz' then
  raise exception 'FAIL 215d: düzeltmenin geri alınması elle ücreti bozmuş (ücret %, tahsil %)', v_bt.ucret_kurus, v_bt.tahsil_kurus;
end if;
perform public.hareket_geri_al(v_bigint, null);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.ucret_elle_kurus is not null or v_bt.ucret_degistirildi
   or v_bt.ucret_kurus is distinct from public.ucret_hesapla(v_bt.giris_at, v_bt.cikis_at, v_bt.tarife_id)
   or v_bt.tahsil_kurus is distinct from least(5000, v_bt.ucret_kurus) then
  raise exception 'FAIL 215d: ücret değişikliğinin geri alınması yanlış (ücret %, tahsil %)', v_bt.ucret_kurus, v_bt.tahsil_kurus;
end if;

raise notice 'PASS 215: iptal edilmiş, sonradan değişmiş, ücretsiz çıkmış bilette geri alma yok; çıkışı sonradan düzeltilmişse önce düzeltme geri alınır (119)';

--  216  Hareketler yetkileri; dört türün onay işlemleri kapalı (119)
foreach v_txt in array array['public.hareketler_listesi(integer)',
                             'public.hareket_geri_al(bigint, text)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 216: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
end loop;
foreach v_txt in array array['public.hareket_engel(public.audit_log, public.biletler)', 'public.hareket_turu(text)',
                             'public.bilet_otopark_onayla(uuid)', 'public.bilet_otopark_reddet(uuid, text)',
                             'public.bilet_anlasma_onayla(uuid)', 'public.bilet_anlasma_reddet(uuid, text)',
                             'public.bilet_anlasma_geri_al(uuid)',
                             'public.bilet_ucret_onayla(uuid)', 'public.bilet_ucret_reddet(uuid, text)',
                             'public.bilet_ucret_geri_al(uuid)',
                             'public.cikis_duzelt_onayla(uuid)', 'public.cikis_duzelt_reddet(uuid, text)',
                             'public.cikis_duzelt_geri_al(uuid)'] loop
  if has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 216: % kimseye açık olmamalı', v_txt;
  end if;
end loop;
if public.bildirim_yonetici_turu('HAREKET_GERI') then
  raise exception 'FAIL 216: HAREKET_GERI değişikliği yapana gider, Yönetici türü değil';
end if;

raise notice 'PASS 216: hareketler_listesi ve hareket_geri_al yalnızca authenticated, iç denetim kimseye açık değil; otopark, anlaşma, ücret ve çıkış düzeltmesinin onay, ret ve geri çekme işlemleri kimseye açık değil; HAREKET_GERI kişiye gider (119)';

--  PASS 217  Gişe İçeride listesi: değişiklik işareti (119)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ217DG1', gen_random_uuid());
perform public.bilet_yikama(v_bilet, true);
select a.degisim into v_bool from public.acik_bilet_ara('ZZ217DG1') a where a.id = v_bilet;
if v_bool is distinct from false then
  raise exception 'FAIL 217a: değişmemiş bilette degisim % (false olmalı)', v_bool;
end if;
perform public.bilet_otopark(v_bilet, false);
select a.degisim into v_bool from public.acik_bilet_ara('ZZ217DG1') a where a.id = v_bilet;
if v_bool is distinct from true then
  raise exception 'FAIL 217a: otopark ücreti kaldırılınca degisim % (true olmalı)', v_bool;
end if;

v_bilet2 := public.bilet_ac('ZZ217DG2', gen_random_uuid());
perform public.bilet_anlasma(v_bilet2, 60000, 24);
select a.degisim into v_bool from public.acik_bilet_ara('ZZ217DG2') a where a.id = v_bilet2;
if v_bool is distinct from true then
  raise exception 'FAIL 217b: anlaşmalı fiyatta degisim % (true olmalı)', v_bool;
end if;
perform public.bilet_anlasma(v_bilet2, null, null);
perform public.bilet_ucret_iste(v_bilet2, 5000, 'İtiraz');
select a.degisim into v_bool from public.acik_bilet_ara('ZZ217DG2') a where a.id = v_bilet2;
if v_bool is distinct from true then
  raise exception 'FAIL 217b: elle ücrette degisim % (true olmalı)', v_bool;
end if;
perform public.bilet_ucret_kaldir(v_bilet2);
select a.degisim into v_bool from public.acik_bilet_ara('ZZ217DG2') a where a.id = v_bilet2;
if v_bool is distinct from false then
  raise exception 'FAIL 217b: değişiklik kalkınca degisim % (false olmalı)', v_bool;
end if;
perform pg_temp.logout();

if not has_function_privilege('authenticated', 'public.acik_bilet_ara(text)', 'execute')
   or has_function_privilege('anon', 'public.acik_bilet_ara(text)', 'execute')
   or has_function_privilege('service_role', 'public.acik_bilet_ara(text)', 'execute') then
  raise exception 'FAIL 217c: acik_bilet_ara yalnızca authenticated''a açık olmalı';
end if;

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr2.ucretsiz_dakika, v_tr2.ilk_saat_kurus, v_tr2.sonraki_saat_kurus,
  v_tr2.gunluk_tavan_kurus, v_tr2.kayip_bilet_kurus, v_tr2.tur, v_tr2.sabit_kurus, v_tr2.kademeler,
  v_tr2.yikama_kurus, v_tr2.ticari_kurus, v_tr2.buyuk_yikama_kurus);
perform pg_temp.logout();

raise notice 'PASS 217: İçeride listesi değişikliği gösterir (acik_bilet_ara.degisim: otopark ücreti kaldırıldı, anlaşma, elle ücret) (119)';

--  PASS 218  Tahsilat al: aralıkla peşin, son ücret (122)
perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(0, 20000, 10000, 0, 50000, 'SURELI', 0, null, 15000, 10000, 25000);
perform pg_temp.logout();

perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then
  perform public.vardiya_ac(0);
end if;
v_bilet := public.bilet_ac('ZZ218TA1', gen_random_uuid());
perform public.bilet_yikama(v_bilet, true);
perform public.bilet_ticari(v_bilet, true);
select a.on_tahsil into v_bool from public.acik_bilet_ara('ZZ218TA1') a where a.id = v_bilet;
if v_bool is distinct from false then
  raise exception 'FAIL 218a: yeni bilette on_tahsil % (false olmalı)', v_bool;
end if;
select f.kurus into v_ucret2 from public.giris_fisi_fiyatlari(v_bilet, array[120]) f;
select v_ucret2 + b.yikama_kurus + b.ticari_kurus into v_ucret2 from public.biletler b where b.id = v_bilet;
select f.kurus into v_ucret from public.on_tahsil_fiyatlari(v_bilet, array[120]) f;
if v_ucret is distinct from v_ucret2 then
  raise exception 'FAIL 218a: aralık fiyatı % (Giriş fişi + yıkama + Büyük araç % olmalı)', v_ucret, v_ucret2;
end if;
v_n := public.bilet_on_tahsil(v_bilet, 120, null, 'KREDI_KARTI');
if v_n is distinct from v_ucret or v_ucret is null or v_ucret <= 25000 then
  raise exception 'FAIL 218a: alınan tutar % (ekranda %)', v_n, v_ucret;
end if;
if public.bilet_ucret_onizle(v_bilet) is distinct from v_ucret then
  raise exception 'FAIL 218a: bilet ücreti % (alınan % olmalı)', public.bilet_ucret_onizle(v_bilet), v_ucret;
end if;
select a.on_tahsil, a.degisim into v_rec from public.acik_bilet_ara('ZZ218TA1') a where a.id = v_bilet;
if v_rec.on_tahsil is distinct from true or v_rec.degisim is distinct from false then
  raise exception 'FAIL 218a: İçeride listesi on_tahsil %, degisim % (true / false olmalı)', v_rec.on_tahsil, v_rec.degisim;
end if;
perform pg_temp.logout();

select * into v_bt from public.biletler where id = v_bilet;
if not v_bt.on_tahsil or v_bt.pesin_kurus is distinct from v_ucret or v_bt.pesin_yontem is distinct from 'KREDI_KARTI'
   or v_bt.ucret_elle_kurus is distinct from v_ucret or v_bt.ucret_elle_sebep is distinct from 'Tahsilat alındı'
   or v_bt.durum <> 'ACIK' then
  raise exception 'FAIL 218b: bilet yanlış (%)', row_to_json(v_bt);
end if;
if (select count(*) from public.tahsilatlar t where t.bilet_id = v_bilet) <> 1
   or not exists (select 1 from public.tahsilatlar t
                   where t.bilet_id = v_bilet and t.pesin and t.durum = 'BEKLIYOR'
                     and t.aciklama = 'Tahsilat alındı' and t.tutar_kurus = v_ucret
                     and t.yontem = 'KREDI_KARTI' and t.created_by = u_personel
                     and t.iptal_of is null) then
  raise exception 'FAIL 218b: tahsilat kaydı yanlış';
end if;
if (select count(*) from public.audit_log where action = 'bilet_on_tahsil' and row_id = v_bilet) <> 1 then
  raise exception 'FAIL 218b: bilet_on_tahsil izi yok';
end if;
if exists (select 1 from public.fis_basimlari f where f.bilet_id = v_bilet) then
  raise exception 'FAIL 218b: Tahsilat al fiş basımı yazdı (fiş yok olmalı)';
end if;

perform pg_temp.login(u_yonetici);
if not exists (select 1 from public.onay_listesi('BEKLIYOR') o
                where o.bilet_id = v_bilet and o.aciklama = 'Tahsilat alındı' and o.tutar_kurus = v_ucret) then
  raise exception 'FAIL 218c: Onay listesinde "Tahsilat alındı" yok';
end if;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
begin
  perform public.bilet_yikama(v_bilet, false);
  raise exception 'FAIL 218d: tahsilatı alınmış bilette yıkama kalktı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.bilet_ucret_kaldir(v_bilet);
  raise exception 'FAIL 218d: tahsilatı alınmış bilette ücret kaldırıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Tahsilatı alınmış%' then raise exception 'FAIL 218d: beklenmeyen hata (kaldır): %', sqlerrm; end if;
end;
begin
  perform public.giris_fisi_bas(v_bilet, 'BELIRSIZ', null, null, null, true, true, false, null);
  raise exception 'FAIL 218d: Giriş fişi tahsilatı alınmış biletin ödemesini kaldırdı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Tahsilatı alınmış%' then raise exception 'FAIL 218d: beklenmeyen hata (fiş): %', sqlerrm; end if;
end;
perform pg_temp.logout();
if (select count(*) from public.tahsilatlar t where t.bilet_id = v_bilet) <> 1
   or not (select on_tahsil from public.biletler where id = v_bilet) then
  raise exception 'FAIL 218d: reddedilen işlem ödemeyi değiştirdi';
end if;

update public.biletler set giris_at = now() - interval '10 hours' where id = v_bilet;
perform pg_temp.login(u_personel);
select * into v_rec from public.bilet_kapat(v_bilet);
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_rec.ucret_kurus is distinct from v_ucret or v_rec.tahsil_kurus is distinct from v_ucret
   or v_bt.durum <> 'KAPALI' or v_bt.tahsil_kurus is distinct from v_ucret
   or v_bt.ucret_kurus is distinct from v_ucret or v_bt.odeme_yontemi is distinct from 'KREDI_KARTI' then
  raise exception 'FAIL 218e: çıkış yanlış (ücret %, tahsil %, yöntem %)', v_bt.ucret_kurus, v_bt.tahsil_kurus, v_bt.odeme_yontemi;
end if;
if (select count(*) from public.tahsilatlar t where t.bilet_id = v_bilet) <> 1 then
  raise exception 'FAIL 218e: çıkışta ikinci tahsilat yazıldı';
end if;

raise notice 'PASS 218: Tahsilat al aralığın fiyatını (yıkama, Büyük araç dahil) son ücret yapar; ödeme Onay''a "Tahsilat alındı" düşer, fiş yok; hizmet, ücretin kaldırılması ve Giriş fişi ödemeyi bozamaz; 10 saat sonra çıkışta başka bir şey alınmaz (122)';

--  PASS 219  Tahsilat al: yazılan fiyat (122)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ219TA1', gen_random_uuid());
perform public.bilet_yikama(v_bilet, true);
v_n := public.bilet_on_tahsil(v_bilet, null, 12345, 'NAKIT');
if v_n is distinct from 12345 or public.bilet_ucret_onizle(v_bilet) is distinct from 12345 then
  raise exception 'FAIL 219a: yazılan fiyat son ücret değil (% / %)', v_n, public.bilet_ucret_onizle(v_bilet);
end if;
perform pg_temp.logout();
update public.biletler set giris_at = now() - interval '6 hours' where id = v_bilet;
perform pg_temp.login(u_personel);
select * into v_rec from public.bilet_kapat(v_bilet);
perform pg_temp.logout();
if v_rec.ucret_kurus is distinct from 12345 or v_rec.tahsil_kurus is distinct from 12345
   or not exists (select 1 from public.tahsilatlar t
                   where t.bilet_id = v_bilet and t.pesin and t.aciklama = 'Tahsilat alındı'
                     and t.tutar_kurus = 12345 and t.yontem = 'NAKIT') then
  raise exception 'FAIL 219b: yazılan fiyatla çıkış yanlış (%)', row_to_json(v_rec);
end if;

raise notice 'PASS 219: Tahsilat al yazılan fiyatı bütün ücret yapar (yıkama eklenmez); çıkışta başka bir şey alınmaz (122)';

--  PASS 220  Tahsilat al: içerideki bilet; Abonman ve Misafir yok (122)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ220RT1', gen_random_uuid());

foreach v_txt in array array['ikisi', 'hicbiri', 'sifir', 'yontem', 'sure'] loop
  begin
    case v_txt
      when 'ikisi'   then perform public.bilet_on_tahsil(v_bilet, 120, 5000, 'NAKIT');
      when 'hicbiri' then perform public.bilet_on_tahsil(v_bilet, null, null, 'NAKIT');
      when 'sifir'   then perform public.bilet_on_tahsil(v_bilet, null, 0, 'NAKIT');
      when 'yontem'  then perform public.bilet_on_tahsil(v_bilet, 120, null, null);
      else                perform public.bilet_on_tahsil(v_bilet, 1441, null, 'NAKIT');
    end case;
    raise exception 'FAIL 220a: % kabul edildi', v_txt;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
  end;
end loop;
if exists (select 1 from public.tahsilatlar t where t.bilet_id = v_bilet)
   or (select on_tahsil from public.biletler where id = v_bilet) then
  raise exception 'FAIL 220a: reddedilen çağrı iz bıraktı';
end if;

perform public.bilet_on_tahsil(v_bilet, 60, null, 'NAKIT');
begin
  perform public.bilet_on_tahsil(v_bilet, null, 9000, 'NAKIT');
  raise exception 'FAIL 220b: ikinci Tahsilat al kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten alınmış%' then raise exception 'FAIL 220b: beklenmeyen hata: %', sqlerrm; end if;
end;

v_bilet2 := public.bilet_ac('ZZ220RT2', gen_random_uuid());
perform public.bilet_kapat(v_bilet2, 'NAKIT');
begin
  perform public.bilet_on_tahsil(v_bilet2, 60, null, 'NAKIT');
  raise exception 'FAIL 220c: kapanmış bilette Tahsilat al kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%içerideki%' then raise exception 'FAIL 220c: beklenmeyen hata: %', sqlerrm; end if;
end;

foreach v_txt in array array['iptal', 'misafir'] loop
  v_bilet2 := public.bilet_ac('ZZ220' || upper(left(v_txt, 3)), gen_random_uuid());
  case v_txt
    when 'iptal' then perform public.bilet_iptal(v_bilet2, 'Yanlış giriş');
    else              perform public.bilet_misafir_iste(v_bilet2, 5000, 'Firma');
  end case;
  begin
    perform public.bilet_on_tahsil(v_bilet2, 60, null, 'NAKIT');
    raise exception 'FAIL 220d: % isteği bekleyen bilette Tahsilat al kabul edildi', v_txt;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    if sqlerrm not like '%bekleyen bir istek%' then
      raise exception 'FAIL 220d: beklenmeyen hata (%): %', v_txt, sqlerrm;
    end if;
  end;
end loop;
perform pg_temp.logout();

perform pg_temp.login(u_personel);
v_bilet2 := public.bilet_ac('ZZ220MSF', gen_random_uuid());
v_id2 := public.bilet_ac('ZZ220ABN', gen_random_uuid());
perform pg_temp.login(u_yonetici);
perform public.bilet_misafir_iste(v_bilet2, 0, 'Komşu');
perform public.abonman_ekle('ZZ220ABN', 'Tahsilat Müşteri', null, 100000, 13, null, null, 0, null);
perform pg_temp.login(u_personel);
foreach v_id in array array[v_bilet2, v_id2] loop
  begin
    perform public.bilet_on_tahsil(v_id, 60, null, 'NAKIT');
    raise exception 'FAIL 220e: misafir / abonman bilette Tahsilat al kabul edildi (%)', v_id;
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    if sqlerrm not like '%Abonman ve Misafir%' then raise exception 'FAIL 220e: beklenmeyen hata: %', sqlerrm; end if;
  end;
end loop;

perform pg_temp.login(u_pending);
begin
  perform public.bilet_on_tahsil(v_bilet, 60, null, 'NAKIT');
  raise exception 'FAIL 220f: rolsüz kullanıcı Tahsilat al yaptı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 220: Tahsilat al ya süre ya fiyat ister, yöntem zorunlu; ikinci kez, kapanmış, istek bekleyen, Misafir ve abonman bilette yok; rolsüz kullanıcıya kapalı (122)';

--  PASS 221  Onay'da ret: bilet normal tarifeye döner (122)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ221RD1', gen_random_uuid());
perform public.bilet_on_tahsil(v_bilet, 120, null, 'NAKIT');
perform pg_temp.logout();
select t.id into v_id from public.tahsilatlar t where t.bilet_id = v_bilet and t.pesin;
perform pg_temp.login(u_yonetici);
if public.tahsilat_reddet(array[v_id], 'Para alınmadı') <> 1 then
  raise exception 'FAIL 221a: ret sayısı yanlış';
end if;
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.on_tahsil or v_bt.pesin_kurus is not null or v_bt.pesin_yontem is not null
   or v_bt.ucret_elle_kurus is not null or v_bt.ucret_elle_sebep is not null then
  raise exception 'FAIL 221a: ret bileti normale döndürmedi (%)', row_to_json(v_bt);
end if;
perform pg_temp.login(u_personel);
if public.bilet_ucret_onizle(v_bilet) is distinct from public.ucret_hesapla(v_bt.giris_at, now(), v_bt.tarife_id) then
  raise exception 'FAIL 221b: retten sonra ücret tarife değil';
end if;
if public.bilet_on_tahsil(v_bilet, null, 7000, 'HAVALE') is distinct from 7000 then
  raise exception 'FAIL 221c: retten sonra Tahsilat al yeniden yapılamadı';
end if;
perform pg_temp.logout();

raise notice 'PASS 221: Onay''da reddedilen "Tahsilat alındı" bileti normal tarifeye döndürür (elle ücret, peşin ve işaret kalkar); yeniden alınabilir (122)';

--  PASS 222  Tahsilat al her bilette: Abonman ve Misafir dışında (122)
perform pg_temp.login(u_personel);

v_bilet := public.bilet_ac('ZZ222ANL', gen_random_uuid());
perform public.bilet_anlasma(v_bilet, 60000, 24);
v_n := public.bilet_on_tahsil(v_bilet, null, 30000, 'NAKIT');
if v_n is distinct from 30000
   or public.bilet_ucret_onizle(v_bilet) is distinct from 30000 then
  raise exception 'FAIL 222a: anlaşmalı bilette ücret % (30000 olmalı) (alınan %)', public.bilet_ucret_onizle(v_bilet), v_n;
end if;
select * into v_rec from public.bilet_kapat(v_bilet);
if v_rec.ucret_kurus is distinct from 30000 or v_rec.tahsil_kurus is distinct from 30000
   or (select count(*) from public.tahsilatlar t where t.bilet_id = v_bilet) <> 1 then
  raise exception 'FAIL 222a: anlaşmalı bilette çıkış yanlış (%)', row_to_json(v_rec);
end if;

v_bilet := public.bilet_ac('ZZ222OTO', gen_random_uuid());
perform public.bilet_yikama(v_bilet, true);
perform public.bilet_otopark(v_bilet, false);
select f.kurus into v_ucret from public.on_tahsil_fiyatlari(v_bilet, array[120]) f;
select b.yikama_kurus + public.ucret_hesapla(b.giris_at, b.giris_at + interval '120 minutes', b.tarife_id)
  into v_ucret2 from public.biletler b where b.id = v_bilet;
if v_ucret is distinct from v_ucret2 then
  raise exception 'FAIL 222b: otopark ücreti kapalı bilette aralık % (tarife + yıkama % olmalı)', v_ucret, v_ucret2;
end if;
v_n := public.bilet_on_tahsil(v_bilet, 120, null, 'NAKIT');
if v_n is distinct from v_ucret
   or public.bilet_ucret_onizle(v_bilet) is distinct from v_ucret then
  raise exception 'FAIL 222b: otopark ücreti kapalı bilette ücret % (alınan %)', public.bilet_ucret_onizle(v_bilet), v_n;
end if;

v_bilet := public.bilet_ac('ZZ222ELL', gen_random_uuid());
perform public.bilet_ucret_iste(v_bilet, 5000, 'İtiraz');
v_n := public.bilet_on_tahsil(v_bilet, null, 8000, 'NAKIT');
if v_n is distinct from 8000
   or public.bilet_ucret_onizle(v_bilet) is distinct from 8000 then
  raise exception 'FAIL 222c: elle ücretli bilette ücret % (8000 olmalı) (alınan %)', public.bilet_ucret_onizle(v_bilet), v_n;
end if;
perform pg_temp.logout();
select t.id into v_id from public.tahsilatlar t where t.bilet_id = v_bilet and t.aciklama = 'Tahsilat alındı';
perform pg_temp.login(u_yonetici);
perform public.tahsilat_reddet(array[v_id], 'Para alınmadı');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.on_tahsil or v_bt.pesin_kurus is not null
   or v_bt.ucret_elle_kurus is distinct from 5000 or v_bt.ucret_elle_sebep is distinct from 'İtiraz' then
  raise exception 'FAIL 222c: ret eski elle ücreti geri koymadı (%)', row_to_json(v_bt);
end if;

perform pg_temp.login(u_yonetici);
v_bilet := public.bilet_ac('ZZ222SBT', gen_random_uuid());
perform public.bilet_misafir_iste(v_bilet, 5000, 'Firma');
perform pg_temp.login(u_personel);
if (select misafir_kurus from public.biletler where id = v_bilet) is distinct from 5000 then
  raise exception 'FAIL 222d: Sabit ücretli bilet kurulamadı';
end if;
v_n := public.bilet_on_tahsil(v_bilet, null, 9000, 'KREDI_KARTI');
if v_n is distinct from 9000
   or public.bilet_ucret_onizle(v_bilet) is distinct from 9000 then
  raise exception 'FAIL 222d: Sabit ücretli bilette ücret % (9000 olmalı) (alınan %)', public.bilet_ucret_onizle(v_bilet), v_n;
end if;

v_bilet := public.bilet_ac('ZZ222PSN', gen_random_uuid());
perform public.giris_fisi_bas(v_bilet, 'PESIN', 120, null, null, false, false, true, 'NAKIT');
select b.pesin_kurus into v_ucret2 from public.biletler b where b.id = v_bilet;
begin
  perform public.bilet_on_tahsil(v_bilet, null, v_ucret2, 'KREDI_KARTI');
  raise exception 'FAIL 222e: ödenenden yüksek olmayan fiyat kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%peşin ödenen%' then raise exception 'FAIL 222e: beklenmeyen hata: %', sqlerrm; end if;
end;
if public.bilet_on_tahsil(v_bilet, null, v_ucret2 + 3000, 'KREDI_KARTI') is distinct from 3000 then
  raise exception 'FAIL 222e: Peşin bilette alınan fark yanlış';
end if;
select * into v_bt from public.biletler where id = v_bilet;
if not v_bt.on_tahsil or v_bt.pesin_kurus is distinct from v_ucret2 + 3000
   or v_bt.pesin_yontem is distinct from 'NAKIT' or v_bt.giris_modu is distinct from 'PESIN'
   or v_bt.ucret_elle_kurus is distinct from v_ucret2 + 3000 then
  raise exception 'FAIL 222e: Peşin bilet yanlış (%)', row_to_json(v_bt);
end if;
if not exists (select 1 from public.tahsilatlar t
                where t.bilet_id = v_bilet and t.pesin and t.durum = 'BEKLIYOR'
                  and t.aciklama = 'Tahsilat alındı' and t.tutar_kurus = 3000
                  and t.yontem = 'KREDI_KARTI') then
  raise exception 'FAIL 222e: farkın tahsilat kaydı yok';
end if;
perform pg_temp.logout();
select t.id into v_id from public.tahsilatlar t where t.bilet_id = v_bilet and t.aciklama = 'Tahsilat alındı';
perform pg_temp.login(u_yonetici);
perform public.tahsilat_reddet(array[v_id], 'Para alınmadı');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.on_tahsil or v_bt.pesin_kurus is distinct from v_ucret2 or v_bt.pesin_yontem is distinct from 'NAKIT'
   or v_bt.ucret_elle_kurus is not null or v_bt.giris_modu is distinct from 'PESIN' then
  raise exception 'FAIL 222e: ret bileti Peşin''e döndürmedi (%)', row_to_json(v_bt);
end if;
perform pg_temp.login(u_personel);
perform public.bilet_on_tahsil(v_bilet, null, v_ucret2 + 3000, 'KREDI_KARTI');
perform pg_temp.logout();
select t.id into v_id from public.tahsilatlar t
 where t.bilet_id = v_bilet and t.pesin and t.durum = 'BEKLIYOR' and t.iptal_of is null
   and t.aciklama is distinct from 'Tahsilat alındı';
perform pg_temp.login(u_yonetici);
perform public.tahsilat_reddet(array[v_id], 'Para alınmadı');
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if not v_bt.on_tahsil or v_bt.pesin_kurus is distinct from 3000
   or v_bt.ucret_elle_kurus is distinct from v_ucret2 + 3000 then
  raise exception 'FAIL 222e: Giriş fişi Peşin''inin reddi yanlış (%)', row_to_json(v_bt);
end if;
perform pg_temp.login(u_personel);
select * into v_rec from public.bilet_kapat(v_bilet, 'NAKIT');
perform pg_temp.logout();
if v_rec.ucret_kurus is distinct from v_ucret2 + 3000 or v_rec.tahsil_kurus is distinct from v_ucret2 + 3000
   or not exists (select 1 from public.tahsilatlar t
                   where t.bilet_id = v_bilet and not t.pesin and t.tutar_kurus = v_ucret2
                     and t.yontem = 'NAKIT') then
  raise exception 'FAIL 222e: reddedilen Peşin çıkışta alınmadı (%)', row_to_json(v_rec);
end if;

perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ222PUA', gen_random_uuid());
perform pg_temp.logout();
update public.biletler set indirim_kurus = 2000 where id = v_bilet;
perform pg_temp.login(u_personel);
begin
  perform public.bilet_on_tahsil(v_bilet, null, 2000, 'NAKIT');
  raise exception 'FAIL 222f: puandan yüksek olmayan fiyat kabul edildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%puan%' then raise exception 'FAIL 222f: beklenmeyen hata: %', sqlerrm; end if;
end;
if public.bilet_on_tahsil(v_bilet, null, 10000, 'NAKIT') is distinct from 8000 then
  raise exception 'FAIL 222f: puanlı bilette alınan yanlış';
end if;
select * into v_rec from public.bilet_kapat(v_bilet);
perform pg_temp.logout();
if v_rec.ucret_kurus is distinct from 10000 or v_rec.indirim_kurus is distinct from 2000
   or v_rec.tahsil_kurus is distinct from 8000
   or (select count(*) from public.tahsilatlar t where t.bilet_id = v_bilet) <> 1 then
  raise exception 'FAIL 222f: puanlı bilette çıkış yanlış (%)', row_to_json(v_rec);
end if;

raise notice 'PASS 222: Tahsilat al anlaşmalı, otopark ücreti kapalı, elle ücretli, Sabit ücretli, Peşin ve puanlı bilette de; ödenen ve puan düşülür, yalnızca fark alınır; ret eski elle ücreti ve Peşin''i geri koyar; reddedilen Peşin çıkışta alınır (122)';

--  PASS 223  Tahsilat al yetkileri (122)
foreach v_txt in array array[
  'public.on_tahsil_fiyatlari(uuid, integer[])',
  'public.bilet_on_tahsil(uuid, integer, integer, public.odeme_yontemi)',
  'public.tahsilat_reddet(uuid[], text)',
  'public.acik_bilet_ara(text)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 223: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
  if not exists (select 1 from pg_proc where oid = v_txt::regprocedure
                  and prosecdef and proconfig @> array['search_path=public']) then
    raise exception 'FAIL 223: % SECURITY DEFINER + search_path=public değil', v_txt;
  end if;
end loop;
if has_function_privilege('authenticated', 'public.biletler_pesin_guard()', 'execute')
   or has_function_privilege('anon', 'public.biletler_pesin_guard()', 'execute')
   or has_function_privilege('service_role', 'public.biletler_pesin_guard()', 'execute') then
  raise exception 'FAIL 223: biletler_pesin_guard kimseye açık olmamalı';
end if;
if has_function_privilege('authenticated', 'public.on_tahsil_aralik(public.biletler, integer)', 'execute')
   or has_function_privilege('anon', 'public.on_tahsil_aralik(public.biletler, integer)', 'execute')
   or has_function_privilege('service_role', 'public.on_tahsil_aralik(public.biletler, integer)', 'execute') then
  raise exception 'FAIL 223: on_tahsil_aralik kimseye açık olmamalı';
end if;

perform pg_temp.login(u_yonetici);
perform public.tarife_guncelle(v_tr2.ucretsiz_dakika, v_tr2.ilk_saat_kurus, v_tr2.sonraki_saat_kurus,
  v_tr2.gunluk_tavan_kurus, v_tr2.kayip_bilet_kurus, v_tr2.tur, v_tr2.sabit_kurus, v_tr2.kademeler,
  v_tr2.yikama_kurus, v_tr2.ticari_kurus, v_tr2.buyuk_yikama_kurus);
perform pg_temp.logout();

raise notice 'PASS 223: on_tahsil_fiyatlari, bilet_on_tahsil, tahsilat_reddet ve acik_bilet_ara yalnızca authenticated; peşin bekçisi ve on_tahsil_aralik kimseye açık değil (122)';

--  PASS 224  Kasa sayımı penceresi (123)
perform pg_temp.logout();
update public.profiles set rol = 'YONETICI', durum = 'ACTIVE' where id = u_yonetici;
update public.profiles set rol = 'PERSONEL', durum = 'ACTIVE' where id in (u_personel, u_personel2);
update public.profiles set rol = null, durum = 'PENDING' where id = u_pending;

if public.kasa_sayimi_gunu('2026-01-05 20:29+03') is not null then
  raise exception 'FAIL 224: 20:29 sayım penceresinde sayıldı';
end if;
if public.kasa_sayimi_gunu('2026-01-05 20:30+03') is distinct from date '2026-01-05' then
  raise exception 'FAIL 224: 20:30 → % (2026-01-05 olmalı)', public.kasa_sayimi_gunu('2026-01-05 20:30+03');
end if;
if public.kasa_sayimi_gunu('2026-01-05 23:59+03') is distinct from date '2026-01-05' then
  raise exception 'FAIL 224: 23:59 → % (2026-01-05 olmalı)', public.kasa_sayimi_gunu('2026-01-05 23:59+03');
end if;
if public.kasa_sayimi_gunu('2026-01-06 00:00+03') is not null then
  raise exception 'FAIL 224: 00:00 sayım penceresinde sayıldı';
end if;
if public.kasa_sayimi_gunu('2026-01-05 17:30+00') is distinct from date '2026-01-05' then
  raise exception 'FAIL 224: 17:30 UTC İstanbul saatiyle okunmadı';
end if;

raise notice 'PASS 224: kasa sayımı penceresi 20:30–23:59 İstanbul; günü o anın takvim günü (123)';

--  PASS 225  Personel'in sayımı onay bekler, vardiyaya dokunmaz (123)
select v.id, v.acilis_nakit_kurus into v_rec from public.vardiyalar v where v.kapanis_at is null;
if not found then
  perform pg_temp.login(u_personel);
  perform public.vardiya_ac(0);
  perform pg_temp.logout();
  select v.id, v.acilis_nakit_kurus into v_rec from public.vardiyalar v where v.kapanis_at is null;
end if;
v_vardiya := v_rec.id;
v_n2 := v_rec.acilis_nakit_kurus;

select count(*) into v_n from public.notifications
 where profile_id = u_yonetici and tur::text = 'KASA_SAYIM';
perform pg_temp.kimlik(u_personel);
v_sayim := public.kasa_say_an('2026-01-05 21:30+03', 735000, null);
perform pg_temp.logout();

select * into v_rec from public.kasa_sayimlari where id = v_sayim;
if not found or v_rec.durum::text is distinct from 'BEKLIYOR' or v_rec.gun is distinct from date '2026-01-05'
   or v_rec.sayilan_kurus is distinct from 735000 or v_rec.sayan_id is distinct from u_personel
   or v_rec.vardiya_id is distinct from v_vardiya
   or v_rec.beklenen_kurus is distinct from public.kasa_beklenen()
   or v_rec.fark_kurus is distinct from 735000 - v_rec.beklenen_kurus
   or v_rec.sayim_at is distinct from '2026-01-05 21:30+03'::timestamptz then
  raise exception 'FAIL 225a: sayım satırı yanlış (%)', row_to_json(v_rec);
end if;
if (select count(*) from public.notifications
     where profile_id = u_yonetici and tur::text = 'KASA_SAYIM') <> v_n + 1
   or not exists (select 1 from public.notifications
                   where profile_id = u_yonetici and tur::text = 'KASA_SAYIM'
                     and link = '/sorunlu' and govde like '%7350.00%') then
  raise exception 'FAIL 225a: Yönetici''ye /sorunlu bağlantılı tek KASA_SAYIM bildirimi gitmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'kasa_sayim_talebi' and row_id = v_sayim and actor = u_personel
                  and detay ->> 'tur' = 'SAYIM' and (detay ->> 'sayilan')::integer = 735000) then
  raise exception 'FAIL 225a: sayım denetime yazılmadı';
end if;

select v.id, v.kapanis_at, v.acilis_nakit_kurus into v_rec from public.vardiyalar v where v.id = v_vardiya;
if v_rec.kapanis_at is not null or v_rec.acilis_nakit_kurus is distinct from v_n2
   or (select v.id from public.vardiyalar v where v.kapanis_at is null) is distinct from v_vardiya then
  raise exception 'FAIL 225b: Personel''in sayımı açık vardiyayı değiştirdi';
end if;

perform pg_temp.kimlik(u_personel);
begin
  perform public.kasa_say_an('2026-01-05 22:15+03', 740000, null);
  raise exception 'FAIL 225c: aynı güne ikinci sayım yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%zaten%' then raise exception 'FAIL 225c: beklenmeyen hata: %', sqlerrm; end if;
end;
begin
  perform public.kasa_say_an('2026-01-07 20:29+03', 740000, null);
  raise exception 'FAIL 225d: pencere dışında sayım yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%20:30%' then raise exception 'FAIL 225d: beklenmeyen hata: %', sqlerrm; end if;
end;
begin
  perform public.kasa_say_an('2026-01-07 21:00+03', -1, null);
  raise exception 'FAIL 225d: negatif sayım yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.kimlik(u_yonetici);
begin
  perform public.kasa_say_an('2026-01-07 21:00+03', 1000, null);
  raise exception 'FAIL 225e: Yönetici kasa_say yolundan saydı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.kasa_sayimlari where gun = date '2026-01-07') then
  raise exception 'FAIL 225e: reddedilen sayım satır bıraktı';
end if;

perform pg_temp.login(u_personel);
select count(*) into v_n from public.kasa_sayimlari;
if v_n <> 0 then raise exception 'FAIL 225f: Personel kasa_sayimlari''nda % satır görüyor', v_n; end if;
select count(*) into v_n from public.kasa_sayim_duzeltmeleri;
if v_n <> 0 then raise exception 'FAIL 225f: Personel kasa_sayim_duzeltmeleri''nde % satır görüyor', v_n; end if;
perform pg_temp.logout();

select array_agg(u.n order by u.i) into v_liste
  from pg_proc p, unnest(p.proargnames, p.proargmodes) with ordinality as u(n, m, i)
 where p.oid = 'public.kasa_say(integer, text)'::regprocedure and u.m = 't';
if v_liste is distinct from array['id', 'gun', 'durum'] then
  raise exception 'FAIL 225g: kasa_say sütunları % (id, gun, durum olmalı)', v_liste;
end if;
if pg_get_function_result('public.kasa_say(integer, text)'::regprocedure) ~* '(beklenen|fark)' then
  raise exception 'FAIL 225g: kasa_say beklenen / fark döndürüyor';
end if;

raise notice 'PASS 225: Personel''in sayımı BEKLIYOR, o günün; Yönetici''ye bildirim ve iz; açık vardiya değişmez; aynı güne ikinci, pencere dışı ve Yönetici sayımı yok; Personel tabloları görmez; kasa_say yalnızca id, gun, durum döndürür (123)';

--  PASS 226  Yönetici sayımı onaylar ya da reddeder (123)
--  (a) Personel karar veremez.
perform pg_temp.login(u_personel);
begin
  perform public.kasa_sayim_onayla(v_sayim);
  raise exception 'FAIL 226a: Personel kasa sayımını onayladı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.kasa_sayim_reddet(v_sayim, null);
  raise exception 'FAIL 226a: Personel kasa sayımını reddetti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
if (select durum::text from public.kasa_sayimlari where id = v_sayim) is distinct from 'BEKLIYOR' then
  raise exception 'FAIL 226a: Personel''in kararı sayımı değiştirdi';
end if;

select count(*) into v_n from public.notifications
 where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR';
perform pg_temp.login(u_yonetici);
perform public.kasa_sayim_onayla(v_sayim);
perform pg_temp.logout();
select * into v_rec from public.kasa_sayimlari where id = v_sayim;
if v_rec.durum::text is distinct from 'ONAYLANDI' or v_rec.karar_by is distinct from u_yonetici
   or v_rec.karar_at is null or v_rec.sayilan_kurus is distinct from 735000 then
  raise exception 'FAIL 226b: onay yanlış (%)', row_to_json(v_rec);
end if;
if (select count(*) from public.notifications
     where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR') <> v_n + 1
   or not exists (select 1 from public.notifications
                   where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR'
                     and link = '/vardiya?gun=2026-01-05' and govde like '%onaylandı%')
   or exists (select 1 from public.notifications
               where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR'
                 and (lower(govde) like '%fark%' or lower(govde) like '%gereken%')) then
  raise exception 'FAIL 226b: sayana farksız, sayılan günün Rapor''una (/vardiya?gun=2026-01-05) giden bildirim gitmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'kasa_sayim_onay' and row_id = v_sayim and actor = u_yonetici
                  and detay ->> 'tur' = 'SAYIM' and (detay ->> 'talep_eden')::uuid = u_personel) then
  raise exception 'FAIL 226b: onay denetime yazılmadı';
end if;
perform pg_temp.login(u_yonetici);
begin
  perform public.kasa_sayim_reddet(v_sayim, null);
  raise exception 'FAIL 226b: onaylanmış sayım reddedildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%onay bekleyen%' then raise exception 'FAIL 226b: beklenmeyen hata: %', sqlerrm; end if;
end;
perform pg_temp.logout();

perform pg_temp.kimlik(u_personel);
v_id := public.kasa_say_an('2026-01-06 21:10+03', 500000, 'Bozuk para ayrı');
perform pg_temp.logout();
insert into public.kasa_sayim_duzeltmeleri (sayim_id, onceki_kurus, yeni_kurus, sebep, isteyen_id)
values (v_id, 500000, 502000, 'Smoke 226c', u_personel2)
returning id into v_duz;
select count(*) into v_n from public.notifications
 where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR';
perform pg_temp.login(u_yonetici);
perform public.kasa_sayim_reddet(v_id, 'Yeniden say');
perform pg_temp.logout();
select * into v_rec from public.kasa_sayimlari where id = v_id;
if v_rec.durum::text is distinct from 'REDDEDILDI' or v_rec.ret_sebep is distinct from 'Yeniden say'
   or v_rec.karar_by is distinct from u_yonetici then
  raise exception 'FAIL 226c: ret yanlış (%)', row_to_json(v_rec);
end if;
if (select count(*) from public.notifications
     where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR') <> v_n + 1
   or not exists (select 1 from public.notifications
                   where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR'
                     and link = '/vardiya?gun=2026-01-06' and govde like '%Yeniden say%') then
  raise exception 'FAIL 226c: sayana ret bildirimi gitmedi';
end if;
if (select durum::text from public.kasa_sayim_duzeltmeleri where id = v_duz) is distinct from 'REDDEDILDI'
   or not exists (select 1 from public.audit_log
                   where action = 'kasa_sayim_ret' and tablo = 'kasa_sayim_duzeltmeleri'
                     and row_id = v_duz and actor = u_yonetici
                     and detay ->> 'tur' = 'DUZELTME' and detay ->> 'gun' = '2026-01-06'
                     and (detay ->> 'talep_eden')::uuid = u_personel2
                     and (detay ->> 'yeni')::integer = 502000
                     and detay ->> 'ret_sebep' = 'Sayım reddedildi.') then
  raise exception 'FAIL 226c: sayımla düşen düzeltme denetime (Reddedilen) yazılmadı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'kasa_sayim_ret' and row_id = v_id and actor = u_yonetici
                  and detay ->> 'tur' = 'SAYIM' and detay ->> 'ret_sebep' = 'Yeniden say') then
  raise exception 'FAIL 226c: ret denetime yazılmadı';
end if;
perform pg_temp.kimlik(u_personel);
v_id2 := public.kasa_say_an('2026-01-06 22:00+03', 510000, null);
perform pg_temp.logout();
if (select count(*) from public.kasa_sayimlari
     where gun = date '2026-01-06' and durum::text <> 'REDDEDILDI') <> 1
   or (select durum::text from public.kasa_sayimlari where id = v_id2) is distinct from 'BEKLIYOR' then
  raise exception 'FAIL 226c: reddedilen günün yeniden sayımı yazılmadı';
end if;

perform pg_temp.login(u_yonetici);
v_json := public.kasa_sayim_talepleri();
perform pg_temp.logout();
if not exists (select 1 from jsonb_array_elements(v_json) e
                where e ->> 'tur' = 'SAYIM' and e ->> 'id' = v_id2::text
                  and e ->> 'sayim_id' = v_id2::text and e ->> 'gun' = '2026-01-06'
                  and (e ->> 'sayilan_kurus')::integer = 510000
                  and (e ->> 'beklenen_kurus') is not null
                  and (e ->> 'fark_kurus')::integer = 510000 - (e ->> 'beklenen_kurus')::integer
                  and e ->> 'isteyen_id' = u_personel::text)
   or exists (select 1 from jsonb_array_elements(v_json) e
               where e ->> 'id' in (v_id::text, v_sayim::text)) then
  raise exception 'FAIL 226d: kasa_sayim_talepleri yanlış (%)', v_json;
end if;

raise notice 'PASS 226: Yönetici sayımı onaylar (sayana farksız bildirim) ya da sebeple reddeder; ret günü boşaltır, yeniden sayılır; Personel karar veremez; Onaylar listesi bekleyeni gösterir (123)';

--  PASS 227  Sayım düzeltmesi (123)
v_gun := ((now() at time zone 'Europe/Istanbul') + interval '3 hours')::date - 3;
update public.kasa_sayimlari set durum = 'REDDEDILDI'
 where gun in (v_gun, v_gun - 4) and durum <> 'REDDEDILDI';
insert into public.kasa_sayimlari (gun, sayilan_kurus, beklenen_kurus, sayan_id, sayim_at, durum, karar_by, karar_at)
values (v_gun, 500000, 520000, u_personel, now() - interval '3 days', 'ONAYLANDI', u_yonetici, now())
returning id into v_sayim;

perform pg_temp.login(u_personel);
foreach v_txt in array array['', '   ', null] loop
  begin
    perform public.kasa_sayim_duzelt(v_sayim, 510000, v_txt);
    raise exception 'FAIL 227a: sebepsiz düzeltme kabul edildi (%)', coalesce(v_txt, 'null');
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    if sqlerrm not like '%Sebep%' then raise exception 'FAIL 227a: beklenmeyen hata: %', sqlerrm; end if;
  end;
end loop;
perform pg_temp.logout();
if exists (select 1 from public.kasa_sayim_duzeltmeleri where sayim_id = v_sayim) then
  raise exception 'FAIL 227a: reddedilen düzeltme satır bıraktı';
end if;

select count(*) into v_n from public.notifications
 where profile_id = u_yonetici and tur::text = 'KASA_SAYIM';
perform pg_temp.login(u_personel);
select * into v_rec from public.kasa_sayim_duzelt(v_sayim, 510000, 'Yanlış saydım');
perform pg_temp.logout();
v_duz := v_rec.id;
if v_rec.durum is distinct from 'BEKLIYOR' then
  raise exception 'FAIL 227b: Personel''in düzeltmesi % (BEKLIYOR olmalı)', v_rec.durum;
end if;
select * into v_rec from public.kasa_sayim_duzeltmeleri where id = v_duz;
if not found or v_rec.durum::text is distinct from 'BEKLIYOR' or v_rec.sayim_id is distinct from v_sayim
   or v_rec.onceki_kurus is distinct from 500000 or v_rec.yeni_kurus is distinct from 510000
   or v_rec.isteyen_id is distinct from u_personel or v_rec.sebep is distinct from 'Yanlış saydım' then
  raise exception 'FAIL 227b: düzeltme satırı yanlış (%)', row_to_json(v_rec);
end if;
if (select sayilan_kurus from public.kasa_sayimlari where id = v_sayim) is distinct from 500000 then
  raise exception 'FAIL 227b: bekleyen düzeltme sayımı değiştirdi';
end if;
if (select count(*) from public.notifications
     where profile_id = u_yonetici and tur::text = 'KASA_SAYIM') <> v_n + 1 then
  raise exception 'FAIL 227b: Yönetici''ye düzeltme bildirimi gitmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'kasa_sayim_talebi' and row_id = v_duz and actor = u_personel
                  and detay ->> 'tur' = 'DUZELTME' and (detay ->> 'onceki')::integer = 500000
                  and (detay ->> 'yeni')::integer = 510000) then
  raise exception 'FAIL 227b: düzeltme isteği denetime yazılmadı';
end if;

perform pg_temp.login(u_personel);
select * into v_rec from public.kasa_sayim_duzelt(v_sayim, 512000, 'Tekrar saydım');
perform pg_temp.logout();
v_duz2 := v_rec.id;
if (select count(*) from public.kasa_sayim_duzeltmeleri
     where sayim_id = v_sayim and durum::text = 'BEKLIYOR') <> 1
   or (select durum::text from public.kasa_sayim_duzeltmeleri where id = v_duz2) is distinct from 'BEKLIYOR'
   or exists (select 1 from public.kasa_sayim_duzeltmeleri where id = v_duz and durum::text = 'BEKLIYOR')
   or (select onceki_kurus from public.kasa_sayim_duzeltmeleri where id = v_duz2) is distinct from 500000 then
  raise exception 'FAIL 227c: ikinci istek birincinin yerini almadı';
end if;
if not exists (select 1 from public.audit_log
                where action = 'kasa_sayim_ret' and tablo = 'kasa_sayim_duzeltmeleri'
                  and row_id = v_duz and actor = u_personel
                  and detay ->> 'tur' = 'DUZELTME' and detay ->> 'gun' = to_char(v_gun, 'YYYY-MM-DD')
                  and (detay ->> 'talep_eden')::uuid = u_personel
                  and (detay ->> 'onceki')::integer = 500000 and (detay ->> 'yeni')::integer = 510000
                  and detay ->> 'sebep' = 'Yanlış saydım'
                  and detay ->> 'ret_sebep' = 'Yeni düzeltme isteği geldi.') then
  raise exception 'FAIL 227c: yerini kaybeden düzeltme denetime yazılmadı';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.kasa_duzeltme_onayla(v_duz2);
  raise exception 'FAIL 227d: Personel düzeltmeyi onayladı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
v_json := public.kasa_sayim_talepleri();
perform pg_temp.logout();
if not exists (select 1 from jsonb_array_elements(v_json) e
                where e ->> 'tur' = 'DUZELTME' and e ->> 'id' = v_duz2::text
                  and e ->> 'sayim_id' = v_sayim::text
                  and (e ->> 'onceki_kurus')::integer = 500000 and (e ->> 'yeni_kurus')::integer = 512000
                  and (e ->> 'beklenen_kurus')::integer = 520000 and e ->> 'sebep' = 'Tekrar saydım') then
  raise exception 'FAIL 227d: Onaylar listesinde düzeltme yok (%)', v_json;
end if;
select count(*) into v_n from public.notifications
 where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR';
perform pg_temp.login(u_yonetici);
perform public.kasa_duzeltme_onayla(v_duz2);
perform pg_temp.logout();
select * into v_rec from public.kasa_sayimlari where id = v_sayim;
if v_rec.sayilan_kurus is distinct from 512000 or v_rec.beklenen_kurus is distinct from 520000
   or v_rec.fark_kurus is distinct from -8000 or v_rec.durum::text is distinct from 'ONAYLANDI' then
  raise exception 'FAIL 227d: onaylanan düzeltme yanlış (%)', row_to_json(v_rec);
end if;
if (select durum::text from public.kasa_sayim_duzeltmeleri where id = v_duz2) is distinct from 'ONAYLANDI' then
  raise exception 'FAIL 227d: düzeltme ONAYLANDI olmadı';
end if;
if (select count(*) from public.notifications
     where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR') <> v_n + 1
   or not exists (select 1 from public.notifications
                   where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR'
                     and link = '/vardiya?gun=' || to_char(v_gun, 'YYYY-MM-DD')
                     and govde like '%onaylandı%') then
  raise exception 'FAIL 227d: isteyene sayılan günün Rapor''una giden karar bildirimi gitmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'kasa_sayim_onay' and row_id = v_duz2 and actor = u_yonetici
                  and detay ->> 'tur' = 'DUZELTME' and (detay ->> 'onceki')::integer = 500000
                  and (detay ->> 'yeni')::integer = 512000 and (detay ->> 'beklenen')::integer = 520000) then
  raise exception 'FAIL 227d: düzeltme onayı denetime yazılmadı';
end if;

perform pg_temp.login(u_personel);
select * into v_rec from public.kasa_sayim_duzelt(v_sayim, 400000, 'Deneme');
v_duz := v_rec.id;
begin
  perform public.kasa_duzeltme_reddet(v_duz, null);
  raise exception 'FAIL 227e: Personel düzeltmeyi reddetti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.login(u_yonetici);
perform public.kasa_duzeltme_reddet(v_duz, 'Yanlış');
perform pg_temp.logout();
if (select sayilan_kurus from public.kasa_sayimlari where id = v_sayim) is distinct from 512000 then
  raise exception 'FAIL 227e: reddedilen düzeltme tutarı değiştirdi';
end if;
select * into v_rec from public.kasa_sayim_duzeltmeleri where id = v_duz;
if v_rec.durum::text is distinct from 'REDDEDILDI' or v_rec.ret_sebep is distinct from 'Yanlış'
   or v_rec.karar_by is distinct from u_yonetici then
  raise exception 'FAIL 227e: ret yanlış (%)', row_to_json(v_rec);
end if;
if not exists (select 1 from public.audit_log
                where action = 'kasa_sayim_ret' and row_id = v_duz and actor = u_yonetici
                  and detay ->> 'tur' = 'DUZELTME' and detay ->> 'ret_sebep' = 'Yanlış') then
  raise exception 'FAIL 227e: düzeltme reddi denetime yazılmadı';
end if;

perform pg_temp.login(u_yonetici);
select * into v_rec from public.kasa_sayim_duzelt(v_sayim, 515000, 'Sayım hatası');
perform pg_temp.logout();
v_duz := v_rec.id;
if v_rec.durum is distinct from 'ONAYLANDI' then
  raise exception 'FAIL 227f: Yönetici''nin düzeltmesi % (ONAYLANDI olmalı)', v_rec.durum;
end if;
select * into v_rec from public.kasa_sayimlari where id = v_sayim;
if v_rec.sayilan_kurus is distinct from 515000 or v_rec.beklenen_kurus is distinct from 520000 then
  raise exception 'FAIL 227f: Yönetici''nin düzeltmesi uygulanmadı (%)', row_to_json(v_rec);
end if;
if not exists (select 1 from public.kasa_sayim_duzeltmeleri
                where id = v_duz and durum::text = 'ONAYLANDI' and onceki_kurus = 512000
                  and yeni_kurus = 515000 and karar_by = u_yonetici) then
  raise exception 'FAIL 227f: Yönetici''nin düzeltmesi geçmişe yazılmadı';
end if;

insert into public.kasa_sayimlari (gun, sayilan_kurus, beklenen_kurus, sayan_id, sayim_at, durum)
values (v_gun - 4, 300000, 300000, u_personel, now() - interval '7 days', 'ONAYLANDI')
returning id into v_id;
insert into public.kasa_sayimlari (gun, sayilan_kurus, beklenen_kurus, sayan_id, sayim_at, durum)
values (v_gun - 1, 300000, 300000, u_personel, now() - interval '1 day', 'REDDEDILDI')
returning id into v_id2;
perform pg_temp.login(u_personel);
begin
  perform public.kasa_sayim_duzelt(v_id, 310000, 'Geç fark ettim');
  raise exception 'FAIL 227g: Personel 7 günden eski sayımı düzeltti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%7 gün%' then raise exception 'FAIL 227g: beklenmeyen hata: %', sqlerrm; end if;
end;
begin
  perform public.kasa_sayim_duzelt(v_id2, 310000, 'Reddedilene düzeltme');
  raise exception 'FAIL 227g: reddedilmiş sayım düzeltildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
if exists (select 1 from public.kasa_sayim_duzeltmeleri where sayim_id in (v_id, v_id2)) then
  raise exception 'FAIL 227g: reddedilen düzeltme satır bıraktı';
end if;

raise notice 'PASS 227: düzeltme sebep ister; Personel''inki onay bekler (yenisi bekleyenin yerini alır), son 7 gün; onay yalnızca sayılanı değiştirir, ret eskiyi bırakır; Yönetici''ninki hemen; reddedilmiş sayım düzeltilmez (123)';

--  PASS 228  Yönetici'nin kapanışı günün sayımını yazar (123)
--  (a) Pencere dışı: satır yok. Pencere içi: hemen ONAYLANDI.
perform pg_temp.kimlik(u_yonetici);
v_id := public.kasa_gun_sayimi_yaz('2026-01-08 15:00+03', 600000, 610000, v_vardiya);
perform pg_temp.logout();
if v_id is not null or exists (select 1 from public.kasa_sayimlari where gun = date '2026-01-08') then
  raise exception 'FAIL 228a: 15:00 kapanışı günün sayımını yazdı';
end if;
perform pg_temp.kimlik(u_yonetici);
v_id := public.kasa_gun_sayimi_yaz('2026-01-08 21:05+03', 600000, 610000, v_vardiya);
perform pg_temp.logout();
select * into v_rec from public.kasa_sayimlari where id = v_id;
if not found or v_rec.durum::text is distinct from 'ONAYLANDI' or v_rec.gun is distinct from date '2026-01-08'
   or v_rec.sayilan_kurus is distinct from 600000 or v_rec.beklenen_kurus is distinct from 610000
   or v_rec.fark_kurus is distinct from -10000 or v_rec.sayan_id is distinct from u_yonetici
   or v_rec.karar_by is distinct from u_yonetici or v_rec.vardiya_id is distinct from v_vardiya then
  raise exception 'FAIL 228a: kapanış sayımı yanlış (%)', row_to_json(v_rec);
end if;
if not exists (select 1 from public.audit_log
                where action = 'kasa_sayim_onay' and row_id = v_id and actor = u_yonetici
                  and detay ->> 'tur' = 'SAYIM') then
  raise exception 'FAIL 228a: kapanış sayımı denetime yazılmadı';
end if;

perform pg_temp.kimlik(u_personel);
v_sayim := public.kasa_say_an('2026-01-09 20:45+03', 300000, null);
perform pg_temp.logout();
insert into public.kasa_sayim_duzeltmeleri (sayim_id, onceki_kurus, yeni_kurus, sebep, isteyen_id)
values (v_sayim, 300000, 301000, 'Smoke 228', u_personel2)
returning id into v_duz;
select count(*) into v_n from public.notifications
 where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR';
perform pg_temp.kimlik(u_yonetici);
v_id := public.kasa_gun_sayimi_yaz('2026-01-09 21:05+03', 305000, 306000, v_vardiya);
perform pg_temp.logout();
select * into v_rec from public.kasa_sayimlari where id = v_sayim;
if v_rec.durum::text is distinct from 'REDDEDILDI' or v_rec.ret_sebep is null
   or v_rec.karar_by is distinct from u_yonetici then
  raise exception 'FAIL 228b: bekleyen Personel sayımı reddedilmedi (%)', row_to_json(v_rec);
end if;
if (select durum::text from public.kasa_sayim_duzeltmeleri where id = v_duz) is distinct from 'REDDEDILDI' then
  raise exception 'FAIL 228b: reddedilen sayımın bekleyen düzeltmesi kaldı';
end if;
if (select count(*) from public.notifications
     where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR') <> v_n + 1
   or not exists (select 1 from public.notifications
                   where profile_id = u_personel and tur::text = 'KASA_SAYIM_KARAR'
                     and link = '/vardiya?gun=2026-01-09' and govde like '%09.01.2026%') then
  raise exception 'FAIL 228b: Personel''e ret bildirimi gitmedi';
end if;
if not exists (select 1 from public.audit_log
                where action = 'kasa_sayim_ret' and tablo = 'kasa_sayim_duzeltmeleri'
                  and row_id = v_duz and actor = u_yonetici
                  and detay ->> 'tur' = 'DUZELTME' and detay ->> 'gun' = '2026-01-09'
                  and (detay ->> 'talep_eden')::uuid = u_personel2
                  and detay ->> 'ret_sebep' = 'Sayım reddedildi.') then
  raise exception 'FAIL 228b: reddedilen sayımla düşen düzeltme denetime yazılmadı';
end if;
if (select count(*) from public.kasa_sayimlari
     where gun = date '2026-01-09' and durum::text <> 'REDDEDILDI') <> 1
   or not exists (select 1 from public.kasa_sayimlari
                   where id = v_id and durum::text = 'ONAYLANDI' and sayilan_kurus = 305000
                     and beklenen_kurus = 306000) then
  raise exception 'FAIL 228b: kapanış sayımı yazılmadı';
end if;

insert into public.kasa_sayim_duzeltmeleri (sayim_id, onceki_kurus, yeni_kurus, sebep, isteyen_id)
values (v_id, 305000, 306000, 'Smoke 228c', u_personel2)
returning id into v_duz;
perform pg_temp.kimlik(u_yonetici);
v_id2 := public.kasa_gun_sayimi_yaz('2026-01-09 23:40+03', 320000, 321000, v_vardiya);
perform pg_temp.logout();
if v_id2 is distinct from v_id then
  raise exception 'FAIL 228c: ikinci kapanış yeni satır açtı';
end if;
select * into v_rec from public.kasa_sayimlari where id = v_id;
if v_rec.durum::text is distinct from 'ONAYLANDI' or v_rec.sayilan_kurus is distinct from 320000
   or v_rec.beklenen_kurus is distinct from 321000
   or v_rec.sayim_at is distinct from '2026-01-09 23:40+03'::timestamptz then
  raise exception 'FAIL 228c: ikinci kapanış sayımı değiştirmedi (%)', row_to_json(v_rec);
end if;
if not exists (select 1 from public.kasa_sayim_duzeltmeleri
                where sayim_id = v_id and onceki_kurus = 305000 and yeni_kurus = 320000
                  and durum::text = 'ONAYLANDI' and isteyen_id = u_yonetici and karar_by = u_yonetici) then
  raise exception 'FAIL 228c: eski tutar geçmişe yazılmadı';
end if;
if (select count(*) from public.kasa_sayimlari
     where gun = date '2026-01-09' and durum::text <> 'REDDEDILDI') <> 1 then
  raise exception 'FAIL 228c: günde birden çok canlı sayım';
end if;
if (select durum::text from public.kasa_sayim_duzeltmeleri where id = v_duz) is distinct from 'REDDEDILDI'
   or not exists (select 1 from public.audit_log
                   where action = 'kasa_sayim_ret' and tablo = 'kasa_sayim_duzeltmeleri'
                     and row_id = v_duz and actor = u_yonetici
                     and detay ->> 'tur' = 'DUZELTME' and detay ->> 'gun' = '2026-01-09'
                     and (detay ->> 'talep_eden')::uuid = u_personel2
                     and (detay ->> 'yeni')::integer = 306000
                     and detay ->> 'ret_sebep' = 'Vardiya kapanışında yeniden sayıldı.')
   or not exists (select 1 from public.notifications
                   where profile_id = u_personel2 and tur::text = 'KASA_SAYIM_KARAR'
                     and link = '/vardiya?gun=2026-01-09' and govde like '%09.01.2026%') then
  raise exception 'FAIL 228c: kapanışın düşürdüğü düzeltme denetime / bildirime yazılmadı';
end if;

select count(*) into v_n from public.kasa_sayim_duzeltmeleri where sayim_id = v_id;
select count(*) into v_n2 from public.audit_log
 where action = 'kasa_sayim_onay' and detay ->> 'gun' = '2026-01-09';
perform pg_temp.kimlik(u_yonetici);
v_id2 := public.kasa_gun_sayimi_yaz('2026-01-09 23:50+03', 320000, 321000, v_vardiya);
perform pg_temp.logout();
if v_id2 is distinct from v_id
   or (select count(*) from public.kasa_sayim_duzeltmeleri where sayim_id = v_id) <> v_n
   or (select count(*) from public.audit_log
        where action = 'kasa_sayim_onay' and detay ->> 'gun' = '2026-01-09') <> v_n2 then
  raise exception 'FAIL 228d: aynı tutarlı yeniden kapanış düzeltme / denetim yazdı';
end if;
select * into v_rec from public.kasa_sayimlari where id = v_id;
if v_rec.sayilan_kurus is distinct from 320000 or v_rec.beklenen_kurus is distinct from 321000
   or v_rec.sayim_at is distinct from '2026-01-09 23:40+03'::timestamptz then
  raise exception 'FAIL 228d: aynı tutarlı yeniden kapanış sayımı değiştirdi (%)', row_to_json(v_rec);
end if;

raise notice 'PASS 228: Yönetici''nin kapanışı 20:30–23:59''da günün sayımını ONAYLANDI yazar, dışında yazmaz; bekleyen Personel sayımını reddedip bildirir; ikinci kapanış sayımı değiştirir, eski tutar geçmişte; düşen düzeltmeler denetimde (Reddedilen) ve bildirimde; aynı tutarlı kapanış iz bırakmaz (123)';

--  PASS 229  vardiya_kapat hâlâ kapatır, sonrakini açar (123)
select v.id into v_vardiya from public.vardiyalar v where v.kapanis_at is null;
if v_vardiya is null then
  perform pg_temp.login(u_personel);
  perform public.vardiya_ac(0);
  perform pg_temp.logout();
  select v.id into v_vardiya from public.vardiyalar v where v.kapanis_at is null;
end if;
perform pg_temp.login(u_yonetici);
select * into v_rec from public.vardiya_kapat(12345, 'Smoke 229', 1000);
perform pg_temp.logout();
if v_rec.kapandi is distinct from true then
  raise exception 'FAIL 229: Yönetici kapanışı kapanmadı';
end if;
select * into v_rec2 from public.vardiyalar where id = v_vardiya;
if v_rec2.kapanis_at is null or v_rec2.kapanis_kaynak is distinct from 'ELLE'
   or v_rec2.sayilan_nakit_kurus is distinct from 12345
   or v_rec2.beklenen_nakit_kurus is distinct from v_rec.beklenen_kurus then
  raise exception 'FAIL 229: vardiya yanlış kapandı (%)', row_to_json(v_rec2);
end if;
if (select count(*) from public.vardiyalar where kapanis_at is null) <> 1
   or (select acilis_nakit_kurus from public.vardiyalar where kapanis_at is null) is distinct from 1000 then
  raise exception 'FAIL 229: sonraki vardiya bırakılan 1000 ile açılmadı';
end if;
if position('kasa_gun_sayimi_yaz(now(), p_sayilan_nakit_kurus, v_beklenen, v_v.id)' in
            pg_get_functiondef('public.vardiya_kapat(integer, text, integer)'::regprocedure)) = 0 then
  raise exception 'FAIL 229: vardiya_kapat günün sayımını (now, sayılan, beklenen, vardiya) yazmıyor';
end if;
update public.kasa_sayimlari set durum = 'REDDEDILDI'
 where gun = date '2026-01-10' and durum <> 'REDDEDILDI';
perform pg_temp.kimlik(u_yonetici);
v_id := public.kasa_gun_sayimi_yaz('2026-01-10 21:05+03', v_rec.sayilan_kurus, v_rec.beklenen_kurus, v_vardiya);
perform pg_temp.logout();
select * into v_rec2 from public.kasa_sayimlari where id = v_id;
if not found or v_rec2.gun is distinct from date '2026-01-10'
   or v_rec2.durum::text is distinct from 'ONAYLANDI'
   or v_rec2.sayilan_kurus is distinct from 12345
   or v_rec2.beklenen_kurus is distinct from (select beklenen_nakit_kurus from public.vardiyalar where id = v_vardiya)
   or v_rec2.fark_kurus is distinct from (select fark_kurus from public.vardiyalar where id = v_vardiya)
   or v_rec2.vardiya_id is distinct from v_vardiya or v_rec2.sayan_id is distinct from u_yonetici then
  raise exception 'FAIL 229: kapanışın rakamlarıyla günün sayımı yazılmadı (%)', row_to_json(v_rec2);
end if;

raise notice 'PASS 229: vardiya_kapat Yönetici''de kapatır ve sonrakini bırakılanla açar; günün sayımını kapanışın sayılan / beklenen / vardiyasıyla yazar (sabit an, saatten bağımsız) (123)';

--  PASS 230  Kasa sayımı yetkileri (123)
foreach v_txt in array array[
  'public.kasa_say(integer, text)',
  'public.kasa_sayim_duzelt(uuid, integer, text)',
  'public.kasa_sayim_onayla(uuid)', 'public.kasa_sayim_reddet(uuid, text)',
  'public.kasa_duzeltme_onayla(uuid)', 'public.kasa_duzeltme_reddet(uuid, text)',
  'public.kasa_sayim_talepleri()',
  'public.vardiya_kapat(integer, text, integer)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 230: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
  if not exists (select 1 from pg_proc where oid = v_txt::regprocedure
                  and prosecdef and proconfig @> array['search_path=public']) then
    raise exception 'FAIL 230: % SECURITY DEFINER + search_path=public değil', v_txt;
  end if;
end loop;
foreach v_txt in array array[
  'public.kasa_beklenen()',
  'public.kasa_sayimi_gunu(timestamptz)',
  'public.kasa_say_an(timestamptz, integer, text)',
  'public.kasa_gun_sayimi_yaz(timestamptz, integer, integer, uuid)'] loop
  if has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 230: % kimseye açık olmamalı', v_txt;
  end if;
  if not exists (select 1 from pg_proc where oid = v_txt::regprocedure
                  and prosecdef and proconfig @> array['search_path=public']) then
    raise exception 'FAIL 230: % SECURITY DEFINER + search_path=public değil', v_txt;
  end if;
end loop;
foreach v_txt in array array['public.kasa_sayimlari', 'public.kasa_sayim_duzeltmeleri'] loop
  if not (select relrowsecurity from pg_class where oid = v_txt::regclass)
     or has_table_privilege('anon', v_txt, 'select')
     or not has_table_privilege('authenticated', v_txt, 'select')
     or has_table_privilege('authenticated', v_txt, 'insert')
     or has_table_privilege('authenticated', v_txt, 'update')
     or has_table_privilege('authenticated', v_txt, 'delete') then
    raise exception 'FAIL 230: % yetkileri yanlış (yalnızca okuma, RLS açık)', v_txt;
  end if;
end loop;
if not public.bildirim_yonetici_turu('KASA_SAYIM') then
  raise exception 'FAIL 230: KASA_SAYIM Yönetici türü olmalı';
end if;
if public.bildirim_yonetici_turu('KASA_SAYIM_KARAR') then
  raise exception 'FAIL 230: KASA_SAYIM_KARAR sayana gider, Yönetici türü değil';
end if;

perform pg_temp.login(u_personel);
begin
  perform public.kasa_sayim_talepleri();
  raise exception 'FAIL 230: Personel kasa_sayim_talepleri aldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.login(u_yonetici);
begin
  perform public.kasa_say(1000, null);
  raise exception 'FAIL 230: Yönetici kasa_say çağırabildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yönetici%' then raise exception 'FAIL 230: beklenmeyen hata: %', sqlerrm; end if;
end;
perform pg_temp.login(u_pending);
begin
  perform public.kasa_say(1000, null);
  raise exception 'FAIL 230: rolsüz kullanıcı kasa saydı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.kasa_sayim_duzelt(v_sayim, 1000, 'Rolsüz');
  raise exception 'FAIL 230: rolsüz kullanıcı sayım düzeltti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
select count(*) into v_n from public.kasa_sayimlari;
if v_n <> 0 then raise exception 'FAIL 230: rolsüz kullanıcı kasa_sayimlari''nda % satır görüyor', v_n; end if;
select count(*) into v_n from public.kasa_sayim_duzeltmeleri;
if v_n <> 0 then raise exception 'FAIL 230: rolsüz kullanıcı kasa_sayim_duzeltmeleri''nde % satır görüyor', v_n; end if;
perform pg_temp.logout();

raise notice 'PASS 230: kasa sayımı işlemleri yalnızca authenticated, iç işlevler kimseye açık değil; tablolar yalnızca okunur, RLS açık; KASA_SAYIM Yönetici''nin, KASA_SAYIM_KARAR sayanın; Personel listeyi, Yönetici kasa_say''ı, rolsüz kullanıcı hiçbirini kullanamaz (123)';

--  PASS 231  Rapor günü: 21:00 penceresi, toplam ve yöntemler (124)
perform pg_temp.logout();
update public.profiles set rol = 'YONETICI', durum = 'ACTIVE' where id = u_yonetici;
update public.profiles set rol = 'PERSONEL', durum = 'ACTIVE' where id in (u_personel, u_personel2);
update public.profiles set rol = 'PERSONEL', durum = 'DISABLED' where id = u_disabled;
update public.profiles set rol = null, durum = 'PENDING' where id = u_pending;
v_ts := '2026-01-20 12:00+03';

perform pg_temp.kimlik(u_yonetici);
v_json  := public.rapor_gunu_an('2026-01-15', v_ts);
v_json2 := public.rapor_gunu_an('2026-01-16', v_ts);
perform pg_temp.logout();

if v_json ->> 'gun' is distinct from '2026-01-15'
   or (v_json ->> 'bas')::timestamptz is distinct from '2026-01-14 21:00+03'::timestamptz
   or (v_json ->> 'bit')::timestamptz is distinct from '2026-01-15 21:00+03'::timestamptz
   or v_json -> 'kapandi' is distinct from 'true'::jsonb
   or not (v_json ?& array['toplam', 'nakit', 'kart', 'havale', 'onceki_toplam', 'sayim', 'onay'])
   or not (v_json -> 'nakit'  ?& array['kurus', 'adet'])
   or not (v_json -> 'kart'   ?& array['kurus', 'adet'])
   or not (v_json -> 'havale' ?& array['kurus', 'adet'])
   or not (v_json -> 'onay'   ?& array['adet', 'tutar']) then
  raise exception 'FAIL 231a: rapor günü biçimi yanlış (%)', v_json;
end if;
perform pg_temp.kimlik(u_yonetici);
v_json3 := public.rapor_gunu_an('2026-01-15', '2026-01-15 20:59:59+03');
v_json4 := public.rapor_gunu_an('2026-01-15', '2026-01-15 21:00+03');
perform pg_temp.logout();
if v_json3 -> 'kapandi' is distinct from 'false'::jsonb
   or v_json4 -> 'kapandi' is distinct from 'true'::jsonb then
  raise exception 'FAIL 231a: kapandi 21:00''de dönmüyor (20:59:59 %, 21:00 %)',
    v_json3 -> 'kapandi', v_json4 -> 'kapandi';
end if;

insert into public.tahsilatlar (tur, tutar_kurus, yontem, durum, created_by, created_at) values
  ('BILET',  1000, 'NAKIT',       'BEKLIYOR',   u_personel, '2026-01-15 10:00+03'),
  ('BILET',  2000, 'NAKIT',       'ONAYLANDI',  u_personel, '2026-01-15 20:59+03'),
  ('BILET',  4000, 'NAKIT',       'REDDEDILDI', u_personel, '2026-01-15 12:00+03'),
  ('BILET', 16000, 'HAVALE',      'ONAYLANDI',  u_personel, '2026-01-14 21:00+03'),
  ('BILET', 32000, 'HAVALE',      'ONAYLANDI',  u_personel, '2026-01-14 20:59+03'),
  ('BILET',  8000, 'KREDI_KARTI', 'ONAYLANDI',  u_personel, '2026-01-15 21:00+03');

perform pg_temp.kimlik(u_yonetici);
v_json3 := public.rapor_gunu_an('2026-01-15', v_ts);
v_json4 := public.rapor_gunu_an('2026-01-16', v_ts);
perform pg_temp.logout();

if (v_json3 ->> 'toplam')::bigint - (v_json ->> 'toplam')::bigint <> 19000 then
  raise exception 'FAIL 231b: toplam farkı % (19000 olmalı: 1000 bekleyen + 2000 onaylı nakit + 16000 havale; red, 14.01 20:59 ve 15.01 21:00 dışarıda)',
    (v_json3 ->> 'toplam')::bigint - (v_json ->> 'toplam')::bigint;
end if;
if (v_json3 -> 'nakit' ->> 'kurus')::bigint + (v_json3 -> 'kart' ->> 'kurus')::bigint
   + (v_json3 -> 'havale' ->> 'kurus')::bigint <> (v_json3 ->> 'toplam')::bigint then
  raise exception 'FAIL 231b: yöntemler toplamı vermiyor (%)', v_json3;
end if;
if (v_json3 -> 'nakit' ->> 'kurus')::bigint - (v_json -> 'nakit' ->> 'kurus')::bigint <> 3000
   or (v_json3 -> 'nakit' ->> 'adet')::bigint - (v_json -> 'nakit' ->> 'adet')::bigint <> 2 then
  raise exception 'FAIL 231c: nakit farkı yanlış (önce %, sonra %)', v_json -> 'nakit', v_json3 -> 'nakit';
end if;
if (v_json3 -> 'havale' ->> 'kurus')::bigint - (v_json -> 'havale' ->> 'kurus')::bigint <> 16000
   or (v_json3 -> 'havale' ->> 'adet')::bigint - (v_json -> 'havale' ->> 'adet')::bigint <> 1 then
  raise exception 'FAIL 231c: havale farkı yanlış (önce %, sonra %)', v_json -> 'havale', v_json3 -> 'havale';
end if;
if (v_json3 -> 'kart' ->> 'kurus')::bigint <> (v_json -> 'kart' ->> 'kurus')::bigint
   or (v_json3 -> 'kart' ->> 'adet')::bigint <> (v_json -> 'kart' ->> 'adet')::bigint then
  raise exception 'FAIL 231d: 21:00''deki ödeme biten güne yazıldı (önce %, sonra %)', v_json -> 'kart', v_json3 -> 'kart';
end if;
if (v_json4 -> 'kart' ->> 'kurus')::bigint - (v_json2 -> 'kart' ->> 'kurus')::bigint <> 8000
   or (v_json4 -> 'kart' ->> 'adet')::bigint - (v_json2 -> 'kart' ->> 'adet')::bigint <> 1
   or (v_json4 ->> 'toplam')::bigint - (v_json2 ->> 'toplam')::bigint <> 8000 then
  raise exception 'FAIL 231d: 21:00''deki ödeme ertesi güne yazılmadı (önce %, sonra %)', v_json2, v_json4;
end if;
if (v_json3 -> 'onay' ->> 'adet')::bigint - (v_json -> 'onay' ->> 'adet')::bigint <> 1
   or (v_json3 -> 'onay' ->> 'tutar')::bigint - (v_json -> 'onay' ->> 'tutar')::bigint <> 1000
   or (v_json4 -> 'onay' ->> 'adet')::bigint <> (v_json2 -> 'onay' ->> 'adet')::bigint then
  raise exception 'FAIL 231e: onay bekleyen yanlış (önce %, sonra %)', v_json -> 'onay', v_json3 -> 'onay';
end if;

update public.kasa_sayimlari set durum = 'REDDEDILDI'
 where gun = date '2026-01-15' and durum <> 'REDDEDILDI';
insert into public.kasa_sayimlari (gun, sayilan_kurus, beklenen_kurus, sayan_id, sayim_at, durum, ret_sebep)
values ('2026-01-15', 111100, 111100, u_personel2, '2026-01-15 20:40+03', 'REDDEDILDI', 'Smoke 231');
perform pg_temp.kimlik(u_yonetici);
v_json := public.rapor_gunu_an('2026-01-15', v_ts);
perform pg_temp.logout();
if v_json -> 'sayim' is distinct from 'null'::jsonb then
  raise exception 'FAIL 231f: yalnızca reddedilmiş sayımı olan gün sayılmış görünüyor (%)', v_json -> 'sayim';
end if;

insert into public.kasa_sayimlari (gun, sayilan_kurus, beklenen_kurus, sayan_id, sayim_at, durum)
values ('2026-01-15', 500000, 520000, u_personel, '2026-01-15 21:30+03', 'BEKLIYOR')
returning id into v_sayim;
insert into public.kasa_sayim_duzeltmeleri (sayim_id, onceki_kurus, yeni_kurus, sebep, isteyen_id, istek_at, durum, ret_sebep)
values (v_sayim, 500000, 501000, 'Smoke 231 eski', u_personel, '2026-01-15 21:40+03', 'REDDEDILDI', 'Smoke 231');
insert into public.kasa_sayim_duzeltmeleri (sayim_id, onceki_kurus, yeni_kurus, sebep, isteyen_id, istek_at)
values (v_sayim, 500000, 505000, 'Smoke 231', u_personel, '2026-01-15 21:50+03')
returning id into v_duz;

perform pg_temp.kimlik(u_yonetici);
v_json := public.rapor_gunu_an('2026-01-15', v_ts);
perform pg_temp.logout();
v_json2 := v_json -> 'sayim';
if jsonb_typeof(v_json2) is distinct from 'object'
   or v_json2 ->> 'id' is distinct from v_sayim::text
   or (v_json2 ->> 'sayilan_kurus')::integer is distinct from 500000
   or v_json2 ->> 'durum' is distinct from 'BEKLIYOR'
   or v_json2 ->> 'sayan_ad' is distinct from (select ad_soyad from public.profiles where id = u_personel)
   or (v_json2 ->> 'sayim_at')::timestamptz is distinct from '2026-01-15 21:30+03'::timestamptz
   or (v_json2 ->> 'beklenen_kurus')::integer is distinct from 520000
   or (v_json2 ->> 'fark_kurus')::integer is distinct from -20000
   or v_json2 -> 'duzeltme' ->> 'id' is distinct from v_duz::text
   or (v_json2 -> 'duzeltme' ->> 'yeni_kurus')::integer is distinct from 505000
   or v_json2 -> 'duzeltme' ->> 'durum' is distinct from 'BEKLIYOR' then
  raise exception 'FAIL 231f: Yönetici''nin sayım satırı yanlış (%)', v_json2;
end if;
if v_json - 'sayim' is distinct from v_json3 - 'sayim' then
  raise exception 'FAIL 231f: sayım günün rakamlarını değiştirdi (önce %, sonra %)', v_json3, v_json;
end if;

raise notice 'PASS 231: rapor günü 21:00 → 21:00; toplam onaylı + bekleyen, red dışarıda; 20:59 o günün, 21:00 ertesi günün; yöntem başına tutar ve ödeme sayısı; Yönetici''de onay bekleyen ve sayımın beklenen / farkı; yalnızca reddedilmiş sayım = sayılmadı (124)';

--  PASS 232  Rapor günü: Personel'in görebildiği (124)
--  (a) Bugün−6 (14.01) görünür; bugün−7 (13.01) ve yarın (21.01) yok.
perform pg_temp.kimlik(u_personel);
v_json2 := public.rapor_gunu_an('2026-01-14', v_ts);
v_json4 := public.rapor_gunu_an('2026-01-15', v_ts);
v_json3 := public.rapor_gunu_an('2026-01-20', v_ts);
begin
  perform public.rapor_gunu_an('2026-01-13', v_ts);
  raise exception 'FAIL 232a: Personel bugün−7''yi gördü';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm is distinct from 'Personel son 7 günü görebilir.' then
    raise exception 'FAIL 232a: beklenmeyen hata: %', sqlerrm;
  end if;
end;
begin
  perform public.rapor_gunu_an('2026-01-21', v_ts);
  raise exception 'FAIL 232a: Personel gelecek günü gördü';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Gelecek%' then raise exception 'FAIL 232a: beklenmeyen hata: %', sqlerrm; end if;
end;

perform public.rapor_gunu_an('2026-01-21', '2026-01-20 21:00+03');
begin
  perform public.rapor_gunu_an('2026-01-14', '2026-01-20 21:00+03');
  raise exception 'FAIL 232b: 21:00''den sonra bugün−7 göründü';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm is distinct from 'Personel son 7 günü görebilir.' then
    raise exception 'FAIL 232b: beklenmeyen hata: %', sqlerrm;
  end if;
end;
begin
  perform public.rapor_gunu_an('2026-01-21', '2026-01-20 20:59+03');
  raise exception 'FAIL 232b: 20:59''da yarının günü göründü';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Gelecek%' then raise exception 'FAIL 232b: beklenmeyen hata: %', sqlerrm; end if;
end;
perform pg_temp.logout();

perform pg_temp.kimlik(u_yonetici);
begin
  perform public.rapor_gunu_an('2026-01-21', v_ts);
  raise exception 'FAIL 232c: Yönetici gelecek günü gördü';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Gelecek%' then raise exception 'FAIL 232c: beklenmeyen hata: %', sqlerrm; end if;
end;
perform public.rapor_gunu_an('2026-01-01', v_ts);
perform pg_temp.logout();

if v_json4 is distinct from
   ((v_json - 'onay') || jsonb_build_object('sayim', (v_json -> 'sayim') - 'beklenen_kurus' - 'fark_kurus',
                                            'onceki_toplam', null)) then
  raise exception 'FAIL 232d: Personel''in cevabı Yönetici''ninkinden yalnızca onay, beklenen, fark ve karşılaştırma eksik olmalı (P: %, Y: %)',
    v_json4, v_json;
end if;
if v_json4 ? 'onay' or v_json2 ? 'onay' or v_json3 ? 'onay'
   or jsonb_typeof(v_json4 -> 'sayim') is distinct from 'object'
   or (v_json4 -> 'sayim') ? 'beklenen_kurus' or (v_json4 -> 'sayim') ? 'fark_kurus'
   or v_json4::text ~ '"(onay|beklenen_kurus|fark_kurus)"'
   or v_json2::text ~ '"(onay|beklenen_kurus|fark_kurus)"'
   or v_json3::text ~ '"(onay|beklenen_kurus|fark_kurus)"' then
  raise exception 'FAIL 232d: Personel onay / beklenen / fark görüyor (%)', v_json4;
end if;
if (v_json4 -> 'sayim' ->> 'sayilan_kurus')::integer is distinct from 500000
   or v_json4 -> 'sayim' ->> 'durum' is distinct from 'BEKLIYOR'
   or v_json4 -> 'sayim' ->> 'sayan_ad' is distinct from (select ad_soyad from public.profiles where id = u_personel)
   or (v_json4 -> 'sayim' -> 'duzeltme' ->> 'yeni_kurus')::integer is distinct from 505000 then
  raise exception 'FAIL 232d: Personel''in sayım satırı yanlış (%)', v_json4 -> 'sayim';
end if;

update public.kasa_sayim_duzeltmeleri set durum = 'REDDEDILDI', ret_sebep = 'Smoke 232' where id = v_duz;
perform pg_temp.kimlik(u_personel);
v_json4 := public.rapor_gunu_an('2026-01-15', v_ts);
perform pg_temp.logout();
if v_json4 -> 'sayim' -> 'duzeltme' is distinct from 'null'::jsonb then
  raise exception 'FAIL 232e: bekleyen düzeltme yokken duzeltme dolu (%)', v_json4 -> 'sayim';
end if;

raise notice 'PASS 232: Personel bugün ve önceki 6 günü görür (sınır 21:00''de kayar), bugün−7 "Personel son 7 günü görebilir."; gelecek gün iki role de yok; Personel''in cevabı Yönetici''ninkinden yalnızca onay, beklenen_kurus, fark_kurus eksik, geçmiş günde onceki_toplam null (124)';

--  PASS 233  Rapor günü: geçen haftanın aynı günü (124)
v_ts  := '2026-01-29 14:48+03';   -- gün açık
v_ts2 := '2026-02-05 12:00+03';   -- gün kapanmış
perform pg_temp.kimlik(u_yonetici);
v_json  := public.rapor_gunu_an('2026-01-29', v_ts);
v_json2 := public.rapor_gunu_an('2026-01-29', v_ts2);
perform pg_temp.logout();
if v_json -> 'kapandi' is distinct from 'false'::jsonb
   or v_json2 -> 'kapandi' is distinct from 'true'::jsonb then
  raise exception 'FAIL 233a: kapandi yanlış (açık %, kapanmış %)', v_json -> 'kapandi', v_json2 -> 'kapandi';
end if;

insert into public.tahsilatlar (tur, tutar_kurus, yontem, durum, created_by, created_at) values
  ('BILET',  100, 'KREDI_KARTI', 'ONAYLANDI',  u_personel, '2026-01-22 14:00+03'),
  ('BILET',  200, 'NAKIT',       'ONAYLANDI',  u_personel, '2026-01-22 15:00+03'),
  ('BILET',  400, 'NAKIT',       'REDDEDILDI', u_personel, '2026-01-22 13:00+03'),
  ('BILET',  800, 'NAKIT',       'ONAYLANDI',  u_personel, '2026-01-21 20:59+03'),
  ('BILET', 1600, 'HAVALE',      'BEKLIYOR',   u_personel, '2026-01-21 21:00+03');

perform pg_temp.kimlik(u_yonetici);
v_json3 := public.rapor_gunu_an('2026-01-29', v_ts);
v_json4 := public.rapor_gunu_an('2026-01-29', v_ts2);
perform pg_temp.logout();
if (v_json3 ->> 'onceki_toplam')::bigint - (v_json ->> 'onceki_toplam')::bigint <> 1700 then
  raise exception 'FAIL 233b: açık günün karşılaştırma farkı % (1700 olmalı)',
    (v_json3 ->> 'onceki_toplam')::bigint - (v_json ->> 'onceki_toplam')::bigint;
end if;
if (v_json4 ->> 'onceki_toplam')::bigint - (v_json2 ->> 'onceki_toplam')::bigint <> 1900 then
  raise exception 'FAIL 233c: kapanmış günün karşılaştırma farkı % (1900 olmalı)',
    (v_json4 ->> 'onceki_toplam')::bigint - (v_json2 ->> 'onceki_toplam')::bigint;
end if;
if v_json3 - 'onceki_toplam' is distinct from v_json - 'onceki_toplam' then
  raise exception 'FAIL 233d: geçen haftanın ödemeleri bu güne yazıldı (önce %, sonra %)', v_json, v_json3;
end if;
perform pg_temp.kimlik(u_personel);
v_json  := public.rapor_gunu_an('2026-01-29', v_ts);    -- bugün
v_json2 := public.rapor_gunu_an('2026-01-23', v_ts);    -- bugün−6
perform pg_temp.logout();
if jsonb_typeof(v_json -> 'onceki_toplam') is distinct from 'number'
   or v_json -> 'onceki_toplam' is distinct from v_json3 -> 'onceki_toplam' then
  raise exception 'FAIL 233e: Personel''in Bugün karşılaştırması yok ya da Yönetici''ninkinden farklı (P %, Y %)',
    v_json -> 'onceki_toplam', v_json3 -> 'onceki_toplam';
end if;
if v_json2 -> 'onceki_toplam' is distinct from 'null'::jsonb
   or not (v_json2 ? 'onceki_toplam') then
  raise exception 'FAIL 233e: Personel bugün−6''nın karşılaştırmasını (bugün−13) görüyor (%)',
    v_json2 -> 'onceki_toplam';
end if;
if jsonb_typeof(v_json3 -> 'onceki_toplam') is distinct from 'number' then
  raise exception 'FAIL 233e: Yönetici''nin karşılaştırması sayı değil (%)', v_json3 -> 'onceki_toplam';
end if;

raise notice 'PASS 233: geçen haftanın aynı günü — açık günde aynı saate kadar (14:00 dahil, 15:00 değil), kapanmış günde bütün gün; red dışarıda; Personel''e bugün−6''dan eski gün yok; Personel''in karşılaştırması Bugün''de var (Yönetici''ninkiyle aynı), daha eski günde null (124)';

--  PASS 234  gun_raporu 21:00 gününde; yetkiler; rolsüz kullanıcı (124)
perform pg_temp.login(u_yonetici);
v_json  := public.gun_raporu('2026-02-10');
v_json2 := public.gun_raporu('2026-02-11');
perform pg_temp.logout();

insert into public.tahsilatlar (tur, tutar_kurus, yontem, durum, created_by, created_at) values
  ('BILET',  1000, 'NAKIT',       'ONAYLANDI',  u_personel, '2026-02-09 21:00+03'),
  ('BILET',  2000, 'NAKIT',       'BEKLIYOR',   u_personel, '2026-02-10 20:59+03'),
  ('BILET',  4000, 'NAKIT',       'REDDEDILDI', u_personel, '2026-02-10 12:00+03'),
  ('BILET',  8000, 'KREDI_KARTI', 'ONAYLANDI',  u_personel, '2026-02-10 21:00+03'),
  ('BILET', 16000, 'HAVALE',      'ONAYLANDI',  u_personel, '2026-02-09 20:59+03');
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi,
                             giris_kaynak, cikis_kaynak, cikis_by)
values (gen_random_uuid(), 'ZZ234A', '2026-02-10 18:00+03', '2026-02-10 20:59+03',
        v_tarife_eski, 'KAPALI', 2000, 2000, 'NAKIT', 'MOBIL', 'MOBIL', u_personel)
returning id into v_bilet;
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi,
                             giris_kaynak, cikis_kaynak, cikis_by)
values (gen_random_uuid(), 'ZZ234B', '2026-02-10 19:00+03', '2026-02-10 21:00+03',
        v_tarife_eski, 'KAPALI', 8000, 8000, 'KREDI_KARTI', 'MOBIL', 'MOBIL', u_personel)
returning id into v_bilet2;

perform pg_temp.login(u_yonetici);
v_json3 := public.gun_raporu('2026-02-10');
v_json4 := public.gun_raporu('2026-02-11');
perform pg_temp.logout();

if v_json3 ->> 'gun' is distinct from '2026-02-10'
   or not (v_json3 ?& array['gun', 'toplam', 'biletler', 'giris', 'islemler', 'iceride', 'onay', 'vardiyalar'])
   or not (v_json3 -> 'toplam' ?& array['nakit', 'kart', 'havale', 'toplam', 'arac']) then
  raise exception 'FAIL 234a: gun_raporu biçimi değişti (%)', v_json3;
end if;
if (v_json3 -> 'toplam' ->> 'toplam')::bigint - (v_json -> 'toplam' ->> 'toplam')::bigint <> 3000
   or (v_json3 -> 'toplam' ->> 'nakit')::bigint - (v_json -> 'toplam' ->> 'nakit')::bigint <> 3000
   or (v_json3 -> 'toplam' ->> 'kart')::bigint <> (v_json -> 'toplam' ->> 'kart')::bigint
   or (v_json3 -> 'toplam' ->> 'havale')::bigint <> (v_json -> 'toplam' ->> 'havale')::bigint then
  raise exception 'FAIL 234b: gun_raporu toplamı 21:00 günüyle / redsiz değil (önce %, sonra %)',
    v_json -> 'toplam', v_json3 -> 'toplam';
end if;
if (v_json3 -> 'toplam' ->> 'nakit')::bigint + (v_json3 -> 'toplam' ->> 'kart')::bigint
   + (v_json3 -> 'toplam' ->> 'havale')::bigint <> (v_json3 -> 'toplam' ->> 'toplam')::bigint then
  raise exception 'FAIL 234b: yöntemler toplamı vermiyor (%)', v_json3 -> 'toplam';
end if;
if (v_json3 -> 'toplam' ->> 'arac')::bigint - (v_json -> 'toplam' ->> 'arac')::bigint <> 1
   or not exists (select 1 from jsonb_array_elements(v_json3 -> 'biletler') e where (e ->> 'id')::uuid = v_bilet)
   or exists (select 1 from jsonb_array_elements(v_json3 -> 'biletler') e where (e ->> 'id')::uuid = v_bilet2)
   or (v_json3 -> 'giris' ->> 'toplam')::bigint - (v_json -> 'giris' ->> 'toplam')::bigint <> 2 then
  raise exception 'FAIL 234c: gun_raporu biletleri 21:00 günüyle değil (%)', v_json3 -> 'toplam';
end if;
if (v_json3 -> 'onay' ->> 'adet')::bigint - (v_json -> 'onay' ->> 'adet')::bigint <> 1
   or (v_json3 -> 'onay' ->> 'tutar')::bigint - (v_json -> 'onay' ->> 'tutar')::bigint <> 2000 then
  raise exception 'FAIL 234d: gun_raporu onay bekleyeni yanlış (önce %, sonra %)', v_json -> 'onay', v_json3 -> 'onay';
end if;
if (v_json4 -> 'toplam' ->> 'kart')::bigint - (v_json2 -> 'toplam' ->> 'kart')::bigint <> 8000
   or (v_json4 -> 'toplam' ->> 'toplam')::bigint - (v_json2 -> 'toplam' ->> 'toplam')::bigint <> 8000
   or (v_json4 -> 'toplam' ->> 'arac')::bigint - (v_json2 -> 'toplam' ->> 'arac')::bigint <> 1
   or not exists (select 1 from jsonb_array_elements(v_json4 -> 'biletler') e where (e ->> 'id')::uuid = v_bilet2) then
  raise exception 'FAIL 234e: 21:00''deki ödeme / çıkış ertesi güne yazılmadı (önce %, sonra %)',
    v_json2 -> 'toplam', v_json4 -> 'toplam';
end if;

foreach v_txt in array array['public.rapor_gunu(date)', 'public.gun_raporu(date)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 234f: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
  if not exists (select 1 from pg_proc where oid = v_txt::regprocedure
                  and prosecdef and proconfig @> array['search_path=public']) then
    raise exception 'FAIL 234f: % SECURITY DEFINER + search_path=public değil', v_txt;
  end if;
end loop;
if has_function_privilege('authenticated', 'public.rapor_gunu_an(date, timestamptz)', 'execute')
   or has_function_privilege('anon', 'public.rapor_gunu_an(date, timestamptz)', 'execute')
   or has_function_privilege('service_role', 'public.rapor_gunu_an(date, timestamptz)', 'execute') then
  raise exception 'FAIL 234f: rapor_gunu_an kimseye açık olmamalı';
end if;
if not exists (select 1 from pg_proc where oid = 'public.rapor_gunu_an(date, timestamptz)'::regprocedure
                and prosecdef and proconfig @> array['search_path=public']) then
  raise exception 'FAIL 234f: rapor_gunu_an SECURITY DEFINER + search_path=public değil';
end if;

v_gun := ((now() at time zone 'Europe/Istanbul') + interval '3 hours')::date;
perform pg_temp.login(u_yonetici);
v_json := public.rapor_gunu(v_gun);
if (v_json ->> 'gun')::date is distinct from v_gun or not (v_json ? 'onay')
   or v_json -> 'kapandi' is distinct from 'false'::jsonb
   or not (now() >= (v_json ->> 'bas')::timestamptz and now() < (v_json ->> 'bit')::timestamptz) then
  raise exception 'FAIL 234g: Yönetici''nin bugünü yanlış (%)', v_json;
end if;
begin
  perform public.rapor_gunu(v_gun + 1);
  raise exception 'FAIL 234g: Yönetici yarını gördü';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Gelecek%' then raise exception 'FAIL 234g: beklenmeyen hata: %', sqlerrm; end if;
end;
begin
  perform public.rapor_gunu_an(v_gun, now());
  raise exception 'FAIL 234g: rapor_gunu_an Yönetici''ye açık';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlstate <> '42501' then raise exception 'FAIL 234g: beklenmeyen hata: %', sqlerrm; end if;
end;

perform pg_temp.login(u_personel);
v_json := public.rapor_gunu(v_gun);
if (v_json ->> 'gun')::date is distinct from v_gun or v_json ? 'onay'
   or v_json::text ~ '"(onay|beklenen_kurus|fark_kurus)"'
   or jsonb_typeof(v_json -> 'onceki_toplam') is distinct from 'number' then
  raise exception 'FAIL 234g: Personel''in bugünü yanlış, onay / beklenen / fark içeriyor ya da Bugün karşılaştırması yok (%)', v_json;
end if;
v_json := public.rapor_gunu(v_gun - 6);
if v_json -> 'onceki_toplam' is distinct from 'null'::jsonb then
  raise exception 'FAIL 234g: Personel bugün−6''nın karşılaştırmasını görüyor (%)', v_json -> 'onceki_toplam';
end if;
begin
  perform public.rapor_gunu(v_gun - 7);
  raise exception 'FAIL 234g: Personel bugün−7''yi gördü';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm is distinct from 'Personel son 7 günü görebilir.' then
    raise exception 'FAIL 234g: beklenmeyen hata: %', sqlerrm;
  end if;
end;
begin
  perform public.rapor_gunu(v_gun + 1);
  raise exception 'FAIL 234g: Personel yarını gördü';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Gelecek%' then raise exception 'FAIL 234g: beklenmeyen hata: %', sqlerrm; end if;
end;
begin
  perform public.rapor_gunu_an(v_gun, now());
  raise exception 'FAIL 234g: rapor_gunu_an Personel''e açık';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlstate <> '42501' then raise exception 'FAIL 234g: beklenmeyen hata: %', sqlerrm; end if;
end;

perform pg_temp.login(u_pending);
begin
  perform public.rapor_gunu(v_gun);
  raise exception 'FAIL 234h: rolsüz kullanıcı rapor_gunu aldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
begin
  perform public.gun_raporu(v_gun);
  raise exception 'FAIL 234h: rolsüz kullanıcı gun_raporu aldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.login(u_disabled);
begin
  perform public.rapor_gunu(v_gun);
  raise exception 'FAIL 234h: kapalı kullanıcı rapor_gunu aldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform pg_temp.logout();
perform pg_temp.kimlik(u_pending);
begin
  perform public.rapor_gunu_an('2026-01-15', '2026-01-20 12:00+03');
  raise exception 'FAIL 234h: rolsüz kullanıcı rapor_gunu_an aldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then raise exception 'FAIL 234h: beklenmeyen hata: %', sqlerrm; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 234: gun_raporu aynı biçimle 21:00 gününde, toplamı redsiz; rapor_gunu ve gun_raporu yalnızca authenticated, rapor_gunu_an kimseye açık değil; rapor_gunu now() ile bugünün 21:00 günü, Personel''de 7 gün ve onaysız, karşılaştırma yalnızca Bugün''de; rolsüz / kapalı kullanıcı hiçbirini alamaz (124)';

--  PASS 235  Giriş fişi QR kodu: her basımda yeni, eskisi ölür; yalnızca içerideki bilete (125)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ235QR', gen_random_uuid());
v_txt := public.giris_fisi_qr(v_bilet);
if v_txt is null or v_txt !~ '^OT1:[0-9A-F]{32}$' then
  raise exception 'FAIL 235a: QR kodu biçimi yanlış (%)', v_txt;
end if;
v_txt2 := public.giris_fisi_qr(v_bilet);
if v_txt2 is null or v_txt2 = v_txt then
  raise exception 'FAIL 235b: tekrar basımda yeni kod üretilmedi (% / %)', v_txt, v_txt2;
end if;
if public.bilet_qr_ac(v_txt) is not null or public.bilet_qr_ac(v_txt2) is distinct from v_bilet then
  raise exception 'FAIL 235b: eski kod hâlâ açıyor ya da yenisi açmıyor';
end if;
begin
  select count(*) into v_n from public.bilet_qr;
  raise exception 'FAIL 235e: Personel bilet_qr tablosunu doğrudan okudu (%)', v_n;
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlstate <> '42501' then raise exception 'FAIL 235e: beklenmeyen hata: %', sqlerrm; end if;
end;
perform pg_temp.logout();

insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum, cikis_kaynak)
values (gen_random_uuid(), 'ZZ235KPL', now() - interval '2 hours', now() - interval '1 hour', v_tarife_yeni, 'KAPALI', 'KAMERA')
returning id into v_bilet2;
perform pg_temp.login(u_personel);
begin
  perform public.giris_fisi_qr(v_bilet2);
  raise exception 'FAIL 235d: çıkmış bilete QR kodu üretildi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%içerideki araca%' then raise exception 'FAIL 235d: beklenmeyen hata: %', sqlerrm; end if;
end;
perform pg_temp.logout();

perform pg_temp.login(u_pending);
begin
  perform public.giris_fisi_qr(v_bilet);
  raise exception 'FAIL 235c: rolsüz kullanıcı QR kodu üretti';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then raise exception 'FAIL 235c: beklenmeyen hata: %', sqlerrm; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 235: giris_fisi_qr her basımda OT1: + 32 onaltılık yeni kod verir, eskisi açmaz; çıkmış bilete vermez; rolsüz kullanıcıya kapalı; bilet_qr tablosu doğrudan okunmaz (125)';

--  PASS 236  QR ile bilet açma: biçim, görünürlük (067), çıkıştan sonra, her okuma kayıtlı (125)
select count(*) into v_n from public.audit_log where actor = u_personel and action = 'bilet_qr_okundu';
perform pg_temp.login(u_personel);
if public.bilet_qr_ac('https://ornek.com/' || v_txt2) is not null
   or public.bilet_qr_ac('') is not null
   or public.bilet_qr_ac(null) is not null
   or public.bilet_qr_ac(left(v_txt2, 35)) is not null
   or public.bilet_qr_ac('OT1:' || repeat('0', 32)) is not null then
  raise exception 'FAIL 236a: biçimsiz ya da bilinmeyen kod bilet açtı';
end if;
if public.bilet_qr_ac(lower(v_txt2)) is distinct from v_bilet
   or public.bilet_qr_ac('  ' || v_txt2 || ' ') is distinct from v_bilet then
  raise exception 'FAIL 236a: küçük harf ya da boşluklu geçerli kod açmadı';
end if;
perform pg_temp.logout();
select count(*) into v_n2 from public.audit_log where actor = u_personel and action = 'bilet_qr_okundu';
if v_n2 - v_n <> 7 then
  raise exception 'FAIL 236d: her okuma kayıt yazmadı (% / 7)', v_n2 - v_n;
end if;
select * into v_rec from public.audit_log where actor = u_personel and action = 'bilet_qr_okundu' order by id desc limit 1;
if v_rec.tablo is distinct from 'bilet_qr' or v_rec.row_id is distinct from v_bilet
   or (v_rec.detay ->> 'bulundu') is distinct from 'true' then
  raise exception 'FAIL 236d: okuma kaydı yanlış (%)', row_to_json(v_rec);
end if;
perform pg_temp.login(u_personel);
perform * from public.bilet_kapat(v_bilet, null, null, null, null, 'MOBIL', false);
if public.bilet_qr_ac(v_txt2) is distinct from v_bilet then
  raise exception 'FAIL 236e: çıkıştan sonra Personel kendi biletini QR ile açamıyor';
end if;
perform pg_temp.logout();

insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum, cikis_kaynak)
values (gen_random_uuid(), 'ZZ236ESK', now() - interval '10 days 1 hour', now() - interval '10 days', v_tarife_yeni, 'KAPALI', 'KAMERA')
returning id into v_bilet2;
v_txt := 'OT1:' || upper(replace(gen_random_uuid()::text, '-', ''));
insert into public.bilet_qr (bilet_id, kod) values (v_bilet2, v_txt);
perform pg_temp.login(u_personel);
if public.bilet_qr_ac(v_txt) is not null then
  raise exception 'FAIL 236b: Personel 3 günden eski başka vardiya biletini QR ile açtı';
end if;
perform pg_temp.logout();
select * into v_rec from public.audit_log where actor = u_personel and action = 'bilet_qr_okundu' order by id desc limit 1;
if v_rec.row_id is not null or (v_rec.detay ->> 'bulundu') is distinct from 'false' then
  raise exception 'FAIL 236b: görünmeyen bilet kayda yazıldı (%)', row_to_json(v_rec);
end if;
perform pg_temp.login(u_yonetici);
if public.bilet_qr_ac(v_txt) is distinct from v_bilet2 then
  raise exception 'FAIL 236b: Yönetici eski bileti QR ile açamıyor';
end if;
perform pg_temp.login(u_pending);
begin
  perform public.bilet_qr_ac(v_txt);
  raise exception 'FAIL 236c: rolsüz kullanıcı QR ile bilet aradı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%Yetkiniz yok%' then raise exception 'FAIL 236c: beklenmeyen hata: %', sqlerrm; end if;
end;
perform pg_temp.logout();

raise notice 'PASS 236: bilet_qr_ac yalnızca OT1: + 32 onaltılık kodu kabul eder (küçük harf ve boşluk olur), bulunmayan ile görünmeyene aynı boş cevap; Personel 067 penceresinde açar, çıkıştan sonra da; Yönetici hepsini; her okuma bilet_qr kaydı yazar; rolsüz kullanıcıya kapalı (125)';

--  PASS 237  QR fonksiyonları ve tablosu: yalnızca authenticated, tablo kimseye açık değil (125)
foreach v_txt in array array['public.giris_fisi_qr(uuid)', 'public.bilet_qr_ac(text)'] loop
  if not has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 237a: % yalnızca authenticated''a açık olmalı', v_txt;
  end if;
end loop;
foreach v_txt in array array['anon', 'authenticated', 'service_role'] loop
  if has_table_privilege(v_txt, 'public.bilet_qr', 'select, insert, update, delete') then
    raise exception 'FAIL 237b: bilet_qr % rolüne açık', v_txt;
  end if;
end loop;
if not (select relrowsecurity from pg_class where oid = 'public.bilet_qr'::regclass) then
  raise exception 'FAIL 237b: bilet_qr RLS kapalı';
end if;

raise notice 'PASS 237: giris_fisi_qr ve bilet_qr_ac yalnızca authenticated''a açık; bilet_qr tablosu anon, authenticated ve service_role''a kapalı, RLS açık (125)';

--  PASS 238  gun_raporu ve vardiya_raporu çıkan biletleri Gişe biçiminde: bütün sütunlar + tahsilat (126)
insert into public.misafirler (plaka, ucret_kurus) values ('ZZ238S', 7500), ('ZZ238M', 0);
insert into public.abonmanlar (plaka, musteri_ad, baslangic, bitis, ucret_kurus)
values ('ZZ238A', 'Smoke 238', '2026-02-01', '2026-03-01', 0) returning id into v_abonman;
insert into public.vardiyalar (personel_id, acilis_at, kapanis_at, acilis_nakit_kurus,
                               beklenen_nakit_kurus, sayilan_nakit_kurus, fark_kurus, kapanis_kaynak)
values (u_personel, '2026-02-14 08:00+03', '2026-02-14 20:30+03', 0, 0, 0, 0, 'ELLE')
returning id into v_vardiya;
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi,
                             giris_kaynak, cikis_kaynak, cikis_by, kapatan_vardiya_id)
values (gen_random_uuid(), 'ZZ238N', '2026-02-14 09:00+03', '2026-02-14 10:00+03',
        v_tarife_eski, 'KAPALI', 5000, 5000, 'NAKIT', 'MOBIL', 'MOBIL', u_personel, v_vardiya)
returning id into v_bilet;
insert into public.tahsilatlar (tur, bilet_id, tutar_kurus, yontem, vardiya_id, durum, created_by, created_at)
values ('BILET', v_bilet, 5000, 'NAKIT', v_vardiya, 'ONAYLANDI', u_personel, '2026-02-14 10:00+03');
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi,
                             giris_kaynak, cikis_kaynak, cikis_by, kapatan_vardiya_id)
values (gen_random_uuid(), 'ZZ238S', '2026-02-14 09:00+03', '2026-02-14 11:00+03',
        v_tarife_eski, 'KAPALI', 7500, 0, null, 'MOBIL', 'MOBIL', u_personel, v_vardiya),
       (gen_random_uuid(), 'ZZ238M', '2026-02-14 09:00+03', '2026-02-14 12:00+03',
        v_tarife_eski, 'KAPALI', 0, 0, null, 'MOBIL', 'MOBIL', u_personel, v_vardiya);
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum,
                             ucret_kurus, tahsil_kurus, odeme_yontemi, abonman_id,
                             giris_kaynak, cikis_kaynak, cikis_by, kapatan_vardiya_id)
values (gen_random_uuid(), 'ZZ238A', '2026-02-14 09:00+03', '2026-02-14 13:00+03',
        v_tarife_eski, 'KAPALI', 0, 0, null, v_abonman, 'MOBIL', 'MOBIL', u_personel, v_vardiya);

perform pg_temp.login(u_yonetici);
v_json  := public.gun_raporu('2026-02-14');
v_json2 := public.vardiya_raporu(v_vardiya);
perform pg_temp.logout();

foreach v_json3 in array array[v_json, v_json2] loop
  select jsonb_object_agg(e ->> 'plaka', e) into v_json4
    from jsonb_array_elements(v_json3 -> 'biletler') e
   where e ->> 'plaka' like 'ZZ238_';
  if v_json4 is null or (select count(*) from jsonb_object_keys(v_json4)) <> 4 then
    raise exception 'FAIL 238a: raporda 4 test bileti yok (%)', v_json4;
  end if;
  if exists (select 1 from jsonb_each(v_json4) x
              where not (x.value ?& array['id', 'plaka', 'giris_at', 'cikis_at', 'durum', 'ucret_kurus',
                                          'indirim_kurus', 'tahsil_kurus', 'odeme_yontemi', 'abonman_id',
                                          'misafir_kurus', 'giris_kaynak', 'cikis_kaynak', 'cikis_by',
                                          'ucretsiz_sebep', 'kapatan_vardiya_id', 'anlasma_kurus',
                                          'ucret_elle_kurus', 'otopark_kapali_at', 'tahsilat'])) then
    raise exception 'FAIL 238a: rapor bileti Gişe biçiminde değil (%)', v_json4 -> 'ZZ238N';
  end if;
  if (v_json4 -> 'ZZ238S' ->> 'misafir_kurus')::int is distinct from 7500
     or (v_json4 -> 'ZZ238M' ->> 'misafir_kurus')::int is distinct from 0
     or v_json4 -> 'ZZ238N' -> 'misafir_kurus' <> 'null'::jsonb
     or (v_json4 -> 'ZZ238A' ->> 'abonman_id')::uuid is distinct from v_abonman
     or v_json4 -> 'ZZ238N' -> 'abonman_id' <> 'null'::jsonb then
    raise exception 'FAIL 238b: Sabit ücretli / Misafir / Abonman ayrılamıyor (%)', v_json4;
  end if;
  if v_json4 -> 'ZZ238N' -> 'tahsilat' <> '[{"durum": "ONAYLANDI", "iptal_of": null}]'::jsonb
     or v_json4 -> 'ZZ238A' -> 'tahsilat' <> '[]'::jsonb then
    raise exception 'FAIL 238c: tahsilat onay durumu yanlış (%, %)',
      v_json4 -> 'ZZ238N' -> 'tahsilat', v_json4 -> 'ZZ238A' -> 'tahsilat';
  end if;
end loop;
if not (v_json ?& array['gun', 'toplam', 'biletler', 'giris', 'islemler', 'iceride', 'onay', 'vardiyalar'])
   or not (v_json2 ?& array['vardiya', 'toplam', 'biletler', 'giris', 'islemler', 'iceride', 'onay'])
   or (v_json2 -> 'toplam' ->> 'arac')::int <> 4
   or jsonb_array_length(v_json2 -> 'biletler') <> 4 then
  raise exception 'FAIL 238d: rapor biçimi değişti (%)', v_json2 -> 'toplam';
end if;

raise notice 'PASS 238: gun_raporu ve vardiya_raporu çıkan biletleri Gişe''nin Çıkanlar sorgusu gibi döndürür (bütün sütunlar + tahsilat onay durumu): Sabit ücretli, Misafir ve Abonman ayrılır; raporların geri kalanı aynı (126)';

--  PASS 239  Onay kapalı: tahsilat hemen onaylı, Personel'in abonmanı hemen geçerli (127)
update public.otopark_ayarlari set onay_acik = false where id = 1;
perform pg_temp.login(u_personel);
if public.acik_vardiyam() is null then perform public.vardiya_ac(0); end if;
v_bilet := public.bilet_ac('ZZ239TH1', gen_random_uuid());
perform public.bilet_on_tahsil(v_bilet, null, 7000, 'NAKIT');
v_id := public.abonman_ekle('ZZ239AB1', 'Onaysız Müşteri', null, 90000, 6, null, null, 90000, 'KREDI_KARTI');
perform pg_temp.logout();
if exists (select 1 from public.tahsilatlar t
            where (t.bilet_id = v_bilet or t.abonman_id = v_id)
              and (t.durum <> 'ONAYLANDI' or t.onay_at is null or t.onaylayan is not null)) then
  raise exception 'FAIL 239a: onay kapalıyken tahsilat onay bekliyor';
end if;
if (select count(*) from public.tahsilatlar t where t.bilet_id = v_bilet or t.abonman_id = v_id) <> 2 then
  raise exception 'FAIL 239a: iki tahsilat yazılmadı';
end if;
if not exists (select 1 from public.abonmanlar a where a.id = v_id and a.durum = 'AKTIF' and a.olusturan = u_personel) then
  raise exception 'FAIL 239b: onay kapalıyken Personel''in abonmanı hemen geçerli değil';
end if;
perform pg_temp.login(u_yonetici);
select o.adet into v_bigint from public.onay_ozet() o;
perform pg_temp.logout();
if v_bigint <> 0 then
  raise exception 'FAIL 239c: onay kapalıyken onay bekleyen var (%)', v_bigint;
end if;
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ239AB1', gen_random_uuid());
perform pg_temp.logout();
if not exists (select 1 from public.biletler where id = v_bilet and abonman_id = v_id) then
  raise exception 'FAIL 239d: hemen geçerli abonman yeni bileti bağlamadı';
end if;
update public.otopark_ayarlari set onay_acik = true where id = 1;
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ239TH2', gen_random_uuid());
perform public.bilet_on_tahsil(v_bilet, null, 6000, 'HAVALE');
v_id := public.abonman_ekle('ZZ239AB2', 'Onaylı Müşteri', null, 90000, 6, null, null, 90000, 'NAKIT');
perform pg_temp.logout();
if exists (select 1 from public.tahsilatlar t where (t.bilet_id = v_bilet or t.abonman_id = v_id) and t.durum <> 'BEKLIYOR')
   or not exists (select 1 from public.abonmanlar a where a.id = v_id and a.durum::text = 'BEKLIYOR') then
  raise exception 'FAIL 239e: onay açıkken eski davranış kalmadı (tahsilat ve abonman beklemeli)';
end if;

raise notice 'PASS 239: onay kapalıyken bilet ve abonman tahsilatı hemen onaylı (onaylayan yok), Personel''in abonmanı hemen AKTIF ve içerideki bileti bağlar, onay_ozet boş; onay açıkken eskisi gibi bekler (127)';

--  PASS 240  Onayı kapatmak bekleyenleri kasaya alır; reddedilen kalır (127)
perform pg_temp.login(u_yonetici);
v_id2 := (select t.id from public.tahsilatlar t where t.bilet_id = v_bilet);
perform public.tahsilat_reddet(array[v_id2], 'Smoke 240');
perform pg_temp.logout();
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('ZZ240TH1', gen_random_uuid());
perform public.bilet_on_tahsil(v_bilet, null, 5000, 'NAKIT');
perform pg_temp.logout();
select count(*) into v_n from public.audit_log l where l.action = 'tahsilat_otomatik_onay';
update public.otopark_ayarlari set onay_acik = false where id = 1;
if exists (select 1 from public.tahsilatlar t where t.durum = 'BEKLIYOR') then
  raise exception 'FAIL 240a: onay kapanınca bekleyen tahsilat kaldı';
end if;
if not exists (select 1 from public.tahsilatlar t where t.bilet_id = v_bilet and t.durum = 'ONAYLANDI' and t.onay_at is not null)
   or not exists (select 1 from public.tahsilatlar t where t.abonman_id = v_id and t.durum = 'ONAYLANDI') then
  raise exception 'FAIL 240a: bekleyen tahsilat kasaya geçmedi';
end if;
if not exists (select 1 from public.tahsilatlar t where t.id = v_id2 and t.durum = 'REDDEDILDI') then
  raise exception 'FAIL 240b: reddedilen tahsilat değişti';
end if;
if exists (select 1 from public.abonmanlar a where a.durum::text = 'BEKLIYOR')
   or not exists (select 1 from public.abonmanlar a where a.id = v_id and a.durum = 'AKTIF' and a.onay_karar = 'ONAYLANDI' and a.onay_at is not null) then
  raise exception 'FAIL 240c: onay kapanınca bekleyen abonman geçerli olmadı';
end if;
if (select count(*) from public.audit_log l where l.action = 'tahsilat_otomatik_onay') <= v_n then
  raise exception 'FAIL 240d: otomatik onay audit''e yazılmadı';
end if;

raise notice 'PASS 240: onay kapanınca bekleyen bütün tahsilatlar onaylanır (audit tahsilat_otomatik_onay), bekleyen abonmanlar AKTIF olur; reddedilen tahsilat reddedilmiş kalır (127)';

--  PASS 241  Onay ayarı: yalnızca Yönetici değiştirir; iç işlevler kimseye açık değil (127)
perform pg_temp.login(u_personel);
update public.otopark_ayarlari set onay_acik = true where id = 1;
perform pg_temp.logout();
if (select o.onay_acik from public.otopark_ayarlari o where o.id = 1) then
  raise exception 'FAIL 241a: Personel onay ayarını açtı';
end if;
perform pg_temp.login(u_yonetici);
update public.otopark_ayarlari set onay_acik = true where id = 1;
perform pg_temp.logout();
if not (select o.onay_acik from public.otopark_ayarlari o where o.id = 1) then
  raise exception 'FAIL 241a: Yönetici onay ayarını açamadı';
end if;
foreach v_txt in array array['public.onay_acik()', 'public.onay_bekleyenleri_onayla()', 'public.onay_ayari_degisti()'] loop
  if has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 241b: % kimseye açık olmamalı', v_txt;
  end if;
end loop;
if (select column_default from information_schema.columns
     where table_schema = 'public' and table_name = 'otopark_ayarlari' and column_name = 'onay_acik') <> 'false' then
  raise exception 'FAIL 241c: onay_acik varsayılanı kapalı değil';
end if;

raise notice 'PASS 241: onay_acik''ı yalnızca Yönetici değiştirir (Personel''in güncellemesi etkisiz); onay_acik, onay_bekleyenleri_onayla ve tetik işlevi kimseye açık değil; varsayılan kapalı (127)';

--  PASS 242  Günlük rapor metni: tutar biçimi, simgeli satırlar, ayraç, dört kasa satırı, boş satırlar düşer (128, 129)
if public.tl_metin(742900) is distinct from '7.429 ₺' or public.tl_metin(742950) is distinct from '7.429,50 ₺'
   or public.tl_metin(-1700) is distinct from '-17 ₺' or public.tl_metin(0) is distinct from '0 ₺'
   or public.tl_metin(123456789) is distinct from '1.234.567,89 ₺' or public.tl_metin(5) is distinct from '0,05 ₺'
   or public.tutar_metin(34000) is distinct from '340' or public.tutar_metin(100000) is distinct from '1.000' then
  raise exception 'FAIL 242a: tutar biçimi yanlış (%, %, %, %)', public.tl_metin(742900), public.tl_metin(742950),
    public.tl_metin(123456789), public.tutar_metin(100000);
end if;
select b.baslik, b.govde into v_txt, v_txt2 from public.gunluk_rapor_bicim(jsonb_build_object(
  'gun', '2025-06-12', 'toplam', 742900, 'nakit', 436700, 'kart', 272200, 'havale', 34000,
  'sayim', jsonb_build_object('sayilan', 435000, 'fark', -1700),
  'giris', 60, 'cikis', 52, 'iceride', 12, 'ucretsiz', 3, 'odemesiz', 2, 'iptal', 1)) b;
if v_txt is distinct from 'Günlük rapor · Perşembe'
   or v_txt2 is distinct from E'💰 Ciro 7.429 ₺\n🧮 Kasa 17 ₺ eksik (sayılan 4.350 ₺)\n💵 Nakit 4.367 · Kart 2.722 · Havale 340\n──────────\n🚗 60 giriş · 52 çıkış · 12 içeride\n⚠️ 3 ücretsiz · 2 ödemesiz · 1 iptal' then
  raise exception 'FAIL 242b: eksik kasa metni yanlış (% / %)', v_txt, v_txt2;
end if;
select b.baslik, b.govde into v_txt, v_txt2 from public.gunluk_rapor_bicim(jsonb_build_object(
  'gun', '2025-06-15', 'toplam', 470700, 'nakit', 436700, 'kart', 0, 'havale', 34000,
  'sayim', jsonb_build_object('sayilan', 439000, 'fark', 2000),
  'giris', 5, 'cikis', 4, 'iceride', 1, 'ucretsiz', 0, 'odemesiz', 2, 'iptal', 0)) b;
if v_txt is distinct from 'Günlük rapor · Pazar'
   or v_txt2 is distinct from E'💰 Ciro 4.707 ₺\n🧮 Kasa 20 ₺ fazla (sayılan 4.390 ₺)\n💵 Nakit 4.367 · Havale 340\n──────────\n🚗 5 giriş · 4 çıkış · 1 içeride\n⚠️ 2 ödemesiz' then
  raise exception 'FAIL 242c: fazla kasa / sıfır yöntem metni yanlış (% / %)', v_txt, v_txt2;
end if;
select b.baslik, b.govde into v_txt, v_txt2 from public.gunluk_rapor_bicim(jsonb_build_object(
  'gun', '2025-06-10', 'toplam', 742950, 'nakit', 0, 'kart', 742950, 'havale', 0,
  'sayim', jsonb_build_object('sayilan', 435000, 'fark', 0),
  'giris', 1, 'cikis', 0, 'iceride', 1, 'ucretsiz', 0, 'odemesiz', 0, 'iptal', 0)) b;
if v_txt is distinct from 'Günlük rapor · Salı'
   or v_txt2 is distinct from E'💰 Ciro 7.429,50 ₺\n✅ Kasa tuttu (4.350 ₺)\n💵 Kart 7.429,50\n──────────\n🚗 1 giriş · 0 çıkış · 1 içeride' then
  raise exception 'FAIL 242d: tutan kasa metni yanlış (% / %)', v_txt, v_txt2;
end if;
select b.baslik, b.govde into v_txt, v_txt2 from public.gunluk_rapor_bicim(jsonb_build_object(
  'gun', '2025-06-11', 'toplam', 0, 'nakit', 0, 'kart', 0, 'havale', 0, 'sayim', null,
  'giris', 0, 'cikis', 0, 'iceride', 0, 'ucretsiz', 0, 'odemesiz', 0, 'iptal', 0)) b;
if v_txt is distinct from 'Günlük rapor · Çarşamba'
   or v_txt2 is distinct from E'💰 Ciro 0 ₺\n❓ Kasa sayılmadı\n──────────\n🚗 0 giriş · 0 çıkış · 0 içeride' then
  raise exception 'FAIL 242e: sayılmamış gün metni yanlış (% / %)', v_txt, v_txt2;
end if;

raise notice 'PASS 242: günlük rapor metni: başlık gün adı, ilk satır ciro, simgeli satırlar ve ödemeler ile araçlar arasında ayraç; kasa eksik / fazla / tuttu / sayılmadı, 0 ₺ yöntem ve sıfır kalemler düşer, kuruş yalnızca varsa (128, 129)';

--  PASS 243  Günlük rapor verisi ve gönderimi: sayımla ya da gece 00:00'da, günde bir kez, yalnızca Yönetici'ye (128)
update public.profiles set rol = 'YONETICI', durum = 'ACTIVE' where id = u_yonetici;
update public.profiles set rol = 'PERSONEL', durum = 'ACTIVE' where id in (u_personel, u_personel2);
if not exists (select 1 from public.vardiyalar v where v.kapanis_at is null) then
  perform pg_temp.login(u_personel);
  perform public.vardiya_ac(0);
  perform pg_temp.logout();
end if;
select v.id into v_vardiya from public.vardiyalar v where v.kapanis_at is null limit 1;

v_json := public.gunluk_rapor_verisi('2025-06-12');
insert into public.tahsilatlar (tur, tutar_kurus, yontem, durum, created_by, created_at) values
  ('BILET', 5000, 'NAKIT',       'ONAYLANDI',  u_personel, '2025-06-12 10:00+03'),
  ('BILET', 2550, 'KREDI_KARTI', 'BEKLIYOR',   u_personel, '2025-06-11 21:00+03'),
  ('BILET', 9000, 'HAVALE',      'REDDEDILDI', u_personel, '2025-06-12 11:00+03'),
  ('BILET', 7000, 'NAKIT',       'ONAYLANDI',  u_personel, '2025-06-12 21:00+03'),
  ('BILET', 6000, 'HAVALE',      'ONAYLANDI',  u_personel, '2025-06-11 20:59+03');
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum, ucret_kurus, tahsil_kurus,
                             odeme_yontemi, giris_kaynak, cikis_kaynak, cikis_by, kapatan_vardiya_id)
values (gen_random_uuid(), 'ZZ242A', '2025-06-12 09:00+03', '2025-06-12 11:00+03', v_tarife_eski, 'KAPALI',
        5000, 5000, 'NAKIT', 'MOBIL', 'MOBIL', u_personel, v_vardiya),
       (gen_random_uuid(), 'ZZ242C', '2025-06-12 08:00+03', '2025-06-12 12:00+03', v_tarife_eski, 'KAPALI',
        10000, 0, null, 'MOBIL', 'MOBIL', u_personel, v_vardiya),
       (gen_random_uuid(), 'ZZ242F', '2025-06-11 10:00+03', '2025-06-12 22:00+03', v_tarife_eski, 'KAPALI',
        0, 0, null, 'MOBIL', 'MOBIL', u_personel, v_vardiya);
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum, ucret_kurus, tahsil_kurus,
                             ucretsiz_sebep, ucretsiz_not, giris_kaynak, cikis_kaynak, cikis_by, kapatan_vardiya_id)
values (gen_random_uuid(), 'ZZ242D', '2025-06-12 08:00+03', '2025-06-12 13:00+03', v_tarife_eski, 'KAPALI',
        0, 0, 'DIGER', 'test', 'MOBIL', 'MOBIL', u_personel, v_vardiya);
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, giris_kaynak, iptal_sebep, iptal_by, iptal_at)
values (gen_random_uuid(), 'ZZ242E', '2025-06-12 14:00+03', v_tarife_eski, 'IPTAL', 'MOBIL', 'test', u_yonetici,
        '2025-06-12 14:10+03');
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, giris_kaynak)
values (gen_random_uuid(), 'ZZ242B', '2025-06-12 20:30+03', v_tarife_eski, 'ACIK', 'MOBIL'),
       (gen_random_uuid(), 'ZZ242G', '2025-06-12 21:30+03', v_tarife_eski, 'ACIK', 'MOBIL');
v_json2 := public.gunluk_rapor_verisi('2025-06-12');

if (v_json2 ->> 'nakit')::bigint - (v_json ->> 'nakit')::bigint <> 5000
   or (v_json2 ->> 'kart')::bigint - (v_json ->> 'kart')::bigint <> 2550
   or (v_json2 ->> 'havale')::bigint - (v_json ->> 'havale')::bigint <> 0
   or (v_json2 ->> 'toplam')::bigint - (v_json ->> 'toplam')::bigint <> 7550
   or (v_json2 ->> 'giris')::int - (v_json ->> 'giris')::int <> 5
   or (v_json2 ->> 'cikis')::int - (v_json ->> 'cikis')::int <> 3
   or (v_json2 ->> 'iceride')::int - (v_json ->> 'iceride')::int <> 2
   or (v_json2 ->> 'ucretsiz')::int - (v_json ->> 'ucretsiz')::int <> 1
   or (v_json2 ->> 'odemesiz')::int - (v_json ->> 'odemesiz')::int <> 1
   or (v_json2 ->> 'iptal')::int - (v_json ->> 'iptal')::int <> 1
   or v_json2 ->> 'gun' is distinct from '2025-06-12'
   or v_json2 -> 'sayim' is distinct from 'null'::jsonb then
  raise exception 'FAIL 243a: günlük rapor verisi yanlış (önce %, sonra %)', v_json, v_json2;
end if;

select count(*) into v_n from public.profiles p
 where p.rol = 'YONETICI' and p.durum = 'ACTIVE'
   and coalesce(p.notif_prefs ->> 'GUNLUK_RAPOR', 'true') <> 'false';
if v_n < 1 then raise exception 'FAIL 243b: bildirim alacak Yönetici yok'; end if;

if public.gunluk_rapor_gonder_an('2025-06-12', false, '2025-06-12 21:00+03')
   or public.gunluk_rapor_gonder_an('2025-06-12', true, '2025-06-12 20:59+03')
   or exists (select 1 from public.notifications where tur::text = 'GUNLUK_RAPOR' and link = '/vardiya?gun=2025-06-12') then
  raise exception 'FAIL 243c: sayım beklenen gönderim sayımsız ya da gün bitmeden gitti';
end if;

perform pg_temp.kimlik(u_personel);
v_id := public.kasa_say_an('2025-06-12 20:45+03', 435000, null);
perform pg_temp.logout();
if exists (select 1 from public.notifications where tur::text = 'GUNLUK_RAPOR' and link = '/vardiya?gun=2025-06-12') then
  raise exception 'FAIL 243d: 21:00''den önceki sayım raporu gün bitmeden gönderdi';
end if;
if not public.gunluk_rapor_cron_an('2025-06-12 21:00+03') then
  raise exception 'FAIL 243e: sayılmış gün 21:00''de gönderilmedi';
end if;
select b.baslik, b.govde into v_txt, v_txt2 from public.gunluk_rapor_metni('2025-06-12') b;
if (select count(*) from public.notifications
     where tur::text = 'GUNLUK_RAPOR' and link = '/vardiya?gun=2025-06-12') <> v_n
   or not exists (select 1 from public.notifications
                   where tur::text = 'GUNLUK_RAPOR' and link = '/vardiya?gun=2025-06-12'
                     and profile_id = u_yonetici and baslik = v_txt and govde = v_txt2)
   or exists (select 1 from public.notifications
               where tur::text = 'GUNLUK_RAPOR' and link = '/vardiya?gun=2025-06-12'
                 and profile_id in (u_personel, u_personel2))
   or (v_txt2 not like '%Kasa % (sayılan 4.350 ₺)%' and v_txt2 not like '%Kasa tuttu (4.350 ₺)%') then
  raise exception 'FAIL 243e: rapor her Yönetici''ye birer kez, sayımın metniyle gitmedi (% / %)', v_txt, v_txt2;
end if;
if public.gunluk_rapor_gonder_an('2025-06-12', true, '2025-06-13 00:00+03')
   or public.gunluk_rapor_cron_an('2025-06-13 00:00+03')
   or (select count(*) from public.notifications
        where tur::text = 'GUNLUK_RAPOR' and link = '/vardiya?gun=2025-06-12') <> v_n then
  raise exception 'FAIL 243f: aynı günün raporu ikinci kez gitti';
end if;

perform pg_temp.kimlik(u_personel);
perform public.kasa_say_an('2025-06-13 21:30+03', 100000, null);
perform pg_temp.logout();
if (select count(*) from public.notifications
     where tur::text = 'GUNLUK_RAPOR' and link = '/vardiya?gun=2025-06-13') <> v_n then
  raise exception 'FAIL 243g: 21:00''den sonraki sayım raporu hemen göndermedi';
end if;

v_bool := public.gunluk_rapor_cron_an('2025-06-15 00:00+03');
select string_agg(n.profile_id::text || ' | ' || n.baslik || ' | ' || replace(n.govde, E'\n', ' / '), ' ;; ') into v_txt
  from public.notifications n where n.tur::text = 'GUNLUK_RAPOR' and n.link = '/vardiya?gun=2025-06-14';
select string_agg(s.gun::text || ' ' || s.durum::text || ' ' || s.sayim_at::text, ', ') into v_txt2
  from public.kasa_sayimlari s where s.gun between '2025-06-12' and '2025-06-15';
if not v_bool
   or not exists (select 1 from public.notifications
                   where tur::text = 'GUNLUK_RAPOR' and link = '/vardiya?gun=2025-06-14'
                     and profile_id = u_yonetici and baslik = 'Günlük rapor · Cumartesi'
                     and govde like E'💰 Ciro % ₺\n❓ Kasa sayılmadı\n%') then
  raise exception 'FAIL 243h: sayılmamış gün 00:00''da "Kasa sayılmadı" ile gitmedi (döndü %, satırlar %, sayımlar %, u_yonetici %)',
    v_bool, v_txt, v_txt2, u_yonetici;
end if;

if to_regclass('cron.job') is not null and not exists (
     select 1 from cron.job
      where jobname = 'otopark-gunluk-rapor' and schedule = '0 18,21 * * *'
        and command like '%gunluk_rapor_cron_an%') then
  raise exception 'FAIL 243i: otopark-gunluk-rapor işi kurulu değil';
end if;

raise notice 'PASS 243: günlük rapor verisi 21:00 penceresinde (ret ve pencere dışı yok; ödemesiz, ücretsiz, iptal sayılır); sayım varsa 21:00''de ya da 21:00 sonrası sayımla hemen, yoksa 00:00''da "Kasa sayılmadı" ile; günde bir kez, her Yönetici''ye, Personel''e değil (128)';

--  PASS 244  Günlük rapor işlevleri kimseye açık değil (128)
foreach v_txt in array array['public.tl_metin(bigint)', 'public.tutar_metin(bigint)',
    'public.gunluk_rapor_bicim(jsonb)', 'public.gunluk_rapor_verisi(date)', 'public.gunluk_rapor_metni(date)',
    'public.gunluk_rapor_gonder_an(date, boolean, timestamp with time zone)', 'public.gunluk_rapor_gonder(date)',
    'public.gunluk_rapor_cron_an(timestamp with time zone)', 'public.kasa_sayimi_gunluk_rapor()'] loop
  if has_function_privilege('authenticated', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute')
     or has_function_privilege('service_role', v_txt, 'execute') then
    raise exception 'FAIL 244a: % kimseye açık olmamalı', v_txt;
  end if;
end loop;
if not public.bildirim_yonetici_turu('GUNLUK_RAPOR')
   or not exists (select 1 from pg_trigger t where t.tgrelid = 'public.kasa_sayimlari'::regclass
                   and t.tgname = 'kasa_sayimlari_gunluk_rapor' and not t.tgisinternal) then
  raise exception 'FAIL 244b: GUNLUK_RAPOR Yönetici türü değil ya da sayım tetiği yok';
end if;

raise notice 'PASS 244: günlük rapor işlevleri ve tetiği kimseye açık değil; GUNLUK_RAPOR yalnızca Yönetici türü (128)';

--  PASS 245  Kasayı say: rapor_gunu'nda günün gideri yalnızca Yönetici'ye (130)
v_gun := ((now() at time zone 'Europe/Istanbul') + interval '3 hours')::date;
perform pg_temp.login(u_yonetici);
v_json := public.rapor_gunu(v_gun);
if jsonb_typeof(v_json -> 'gider' -> 'kurus') is distinct from 'number'
   or jsonb_typeof(v_json -> 'gider' -> 'adet') is distinct from 'number' then
  raise exception 'FAIL 245a: Yönetici''nin rapor_gunu cevabında gider yok (%)', v_json -> 'gider';
end if;
v_bigint := (v_json -> 'gider' ->> 'kurus')::bigint;
v_n := (v_json -> 'gider' ->> 'adet')::integer;
v_bigint2 := (v_json ->> 'toplam')::bigint;
insert into public.kasa_hareketleri (tur, tutar_kurus, aciklama, tarih) values
  ('GIDER', 25000, 'test 245 gider', v_gun),
  ('GIDER', 100, 'test 245 gider', v_gun),
  ('GELIR', 99900, 'test 245 gelir', v_gun),
  ('GIDER', 70000, 'test 245 dünkü gider', v_gun - 1);
v_json := public.rapor_gunu(v_gun);
if (v_json -> 'gider' ->> 'kurus')::bigint is distinct from v_bigint + 25100
   or (v_json -> 'gider' ->> 'adet')::integer is distinct from v_n + 2 then
  raise exception 'FAIL 245b: gider yalnızca o günün GIDER satırlarını toplamalı (önce % / %, sonra %)',
    v_bigint, v_n, v_json -> 'gider';
end if;
if (v_json ->> 'toplam')::bigint is distinct from v_bigint2 then
  raise exception 'FAIL 245c: gider tahsilat toplamını değiştirmemeli (%)', v_json ->> 'toplam';
end if;
perform pg_temp.login(u_personel);
v_json := public.rapor_gunu(v_gun);
if v_json ? 'gider' or v_json::text ~ '"gider"' then
  raise exception 'FAIL 245d: Personel gideri görüyor (%)', v_json -> 'gider';
end if;

raise notice 'PASS 245: rapor_gunu Yönetici''ye günün giderini verir (o tarihli GIDER satırları, gelir ve başka gün yok; tahsilat toplamı aynı), Personel''e vermez (130)';

--  PASS 246  Günlük rapor her gün 21:00'de gider, sayılmadıysa "Kasa sayılmadı" ile; sonraki sayım ikinci rapor göndermez (131)
perform pg_temp.logout();
select count(*) into v_n from public.profiles p
 where p.rol = 'YONETICI' and p.durum = 'ACTIVE'
   and coalesce(p.notif_prefs ->> 'GUNLUK_RAPOR', 'true') <> 'false';
if exists (select 1 from public.kasa_sayimlari where gun = '2025-06-16')
   or exists (select 1 from public.notifications where tur::text = 'GUNLUK_RAPOR' and link = '/vardiya?gun=2025-06-16') then
  raise exception 'FAIL 246a: 2025-06-16 boş değil, test günü seçilemez';
end if;
if public.gunluk_rapor_gonder_an('2025-06-16', true, '2025-06-16 20:59+03') then
  raise exception 'FAIL 246b: rapor 21:00''den önce gitti';
end if;
v_bool := public.gunluk_rapor_cron_an('2025-06-16 21:00+03');
if not v_bool
   or (select count(*) from public.notifications
        where tur::text = 'GUNLUK_RAPOR' and link = '/vardiya?gun=2025-06-16') <> v_n
   or not exists (select 1 from public.notifications
                   where tur::text = 'GUNLUK_RAPOR' and link = '/vardiya?gun=2025-06-16'
                     and profile_id = u_yonetici and baslik = 'Günlük rapor · Pazartesi'
                     and govde like E'💰 Ciro % ₺\n❓ Kasa sayılmadı\n%') then
  raise exception 'FAIL 246c: sayılmamış gün 21:00''de "Kasa sayılmadı" ile her Yönetici''ye gitmedi (döndü %)', v_bool;
end if;
perform pg_temp.kimlik(u_personel);
perform public.kasa_say_an('2025-06-16 21:30+03', 100000, null);
perform pg_temp.logout();
if public.gunluk_rapor_cron_an('2025-06-17 00:00+03')
   or (select count(*) from public.notifications
        where tur::text = 'GUNLUK_RAPOR' and link = '/vardiya?gun=2025-06-16') <> v_n then
  raise exception 'FAIL 246d: 21:00 sonrası sayım ya da 00:00 ikinci rapor gönderdi';
end if;
if has_function_privilege('authenticated', 'public.gunluk_rapor_cron_an(timestamp with time zone)', 'execute')
   or has_function_privilege('anon', 'public.gunluk_rapor_cron_an(timestamp with time zone)', 'execute')
   or has_function_privilege('service_role', 'public.gunluk_rapor_cron_an(timestamp with time zone)', 'execute') then
  raise exception 'FAIL 246e: gunluk_rapor_cron_an kimseye açık olmamalı';
end if;

raise notice 'PASS 246: günlük rapor her gün 21:00''de gider (sayılmadıysa "Kasa sayılmadı"), 21:00 sonrası sayım ve 00:00 ikinci rapor göndermez (131)';

--  PASS 247  Yönetici başka bir Yönetici'nin ismini değiştiremez; isim + PIN personeli Yönetici yapılamaz (132)
perform pg_temp.logout();
v_id := gen_random_uuid();
insert into auth.users (instance_id, id, aud, role, email, encrypted_password,
                        email_confirmed_at, created_at, updated_at,
                        raw_app_meta_data, raw_user_meta_data)
values ('00000000-0000-0000-0000-000000000000'::uuid, v_id, 'authenticated', 'authenticated',
        'p-test247@personel.otopark.invalid', '', now(), now(), now(),
        '{"pin_personel": true}'::jsonb, '{"ad_soyad": "Test Pin Personel"}'::jsonb);
update public.profiles set rol = 'YONETICI', durum = 'ACTIVE' where id = u_pending;

perform pg_temp.login(u_yonetici);
begin
  perform public.approve_signup(v_id, 'YONETICI');
  raise exception 'FAIL 247a: isim + PIN personeli Yönetici olarak onaylandı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform public.approve_signup(v_id, 'PERSONEL');
begin
  perform public.set_role(v_id, 'YONETICI');
  raise exception 'FAIL 247b: isim + PIN personeli Yönetici yapıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform public.set_role(u_personel2, 'YONETICI');
perform public.set_role(u_personel2, 'PERSONEL');
begin
  perform public.personel_ad_degistir(u_pending, 'Başka Yönetici Değişti');
  raise exception 'FAIL 247c: Yönetici başka bir Yönetici''nin ismini değiştirdi';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
end;
perform public.personel_ad_degistir(u_yonetici, 'Test Yönetici');
perform public.personel_ad_degistir(v_id, 'Pin Personel Yeni');
if not exists (select 1 from public.personel_listesi() l where l.id = v_id and l.pin_personeli)
   or not exists (select 1 from public.personel_listesi() l where l.id = u_personel2 and not l.pin_personeli) then
  raise exception 'FAIL 247f: personel_listesi isim + PIN personelini doğru işaretlemiyor';
end if;
perform pg_temp.logout();

if (select rol from public.profiles where id = v_id) is distinct from 'PERSONEL'
   or (select durum from public.profiles where id = v_id) is distinct from 'ACTIVE'
   or (select rol from public.profiles where id = u_personel2) is distinct from 'PERSONEL'
   or exists (select 1 from public.profiles where id = u_pending and ad_soyad = 'Başka Yönetici Değişti')
   or not exists (select 1 from public.profiles where id = v_id and ad_soyad = 'Pin Personel Yeni')
   or not exists (select 1 from public.profiles where id = u_yonetici and ad_soyad = 'Test Yönetici') then
  raise exception 'FAIL 247d: roller ya da isimler beklenen gibi değil';
end if;
if to_regprocedure('public.pin_personeli(uuid)') is null
   or has_function_privilege('authenticated', 'public.pin_personeli(uuid)', 'execute')
   or has_function_privilege('anon', 'public.pin_personeli(uuid)', 'execute')
   or has_function_privilege('service_role', 'public.pin_personeli(uuid)', 'execute') then
  raise exception 'FAIL 247e: pin_personeli yok ya da birine açık';
end if;
update public.profiles set rol = null, durum = 'PENDING' where id = u_pending;

raise notice 'PASS 247: Yönetici başka Yönetici''nin ismini değiştiremez (kendi ve Personel''inkini değiştirir); isim + PIN personeli Yönetici olarak onaylanamaz ya da yapılamaz (132)';

--  PASS 248  Gişe kartı: gunluk_ozet giriş ve çıkışı 21:00 gününde sayar, Günlük rapor'la aynı (134)
perform pg_temp.logout();
v_gun := ((now() at time zone 'Europe/Istanbul') + interval '3 hours')::date;
v_ts := ((v_gun - 1) + time '21:00') at time zone 'Europe/Istanbul';
select v.id into v_vardiya from public.vardiyalar v where v.kapanis_at is null limit 1;
perform pg_temp.login(u_personel);
select to_jsonb(o) into v_json from public.gunluk_ozet() o;
perform pg_temp.logout();
if not (v_json ? 'giris') or not (v_json ? 'cikis') then
  raise exception 'FAIL 248a: gunluk_ozet giris / cikis döndürmüyor (%)', v_json;
end if;
insert into public.biletler (islem_id, plaka, giris_at, cikis_at, tarife_id, durum, ucret_kurus, tahsil_kurus,
                             odeme_yontemi, giris_kaynak, cikis_kaynak, cikis_by, kapatan_vardiya_id)
values (gen_random_uuid(), 'ZZ248A', v_ts - interval '1 minute', v_ts, v_tarife_eski, 'KAPALI',
        0, 0, null, 'MOBIL', 'MOBIL', u_personel, v_vardiya),
       (gen_random_uuid(), 'ZZ248B', v_ts - interval '2 hours', v_ts - interval '1 minute', v_tarife_eski, 'KAPALI',
        0, 0, null, 'MOBIL', 'MOBIL', u_personel, v_vardiya);
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, giris_kaynak)
values (gen_random_uuid(), 'ZZ248C', v_ts, v_tarife_eski, 'ACIK', 'MOBIL'),
       (gen_random_uuid(), 'ZZ248D', v_ts - interval '1 minute', v_tarife_eski, 'ACIK', 'MOBIL');
perform pg_temp.login(u_personel);
select to_jsonb(o) into v_json2 from public.gunluk_ozet() o;
perform pg_temp.logout();
if (v_json2 ->> 'giris')::int - (v_json ->> 'giris')::int <> 1
   or (v_json2 ->> 'cikis')::int - (v_json ->> 'cikis')::int <> 1
   or (v_json2 ->> 'doluluk')::int - (v_json ->> 'doluluk')::int <> 2 then
  raise exception 'FAIL 248b: 21:00 penceresi yanlış (önce %, sonra %)', v_json, v_json2;
end if;
v_json := public.gunluk_rapor_verisi(v_gun);
if (v_json ->> 'giris')::int is distinct from (v_json2 ->> 'giris')::int
   or (v_json ->> 'cikis')::int is distinct from (v_json2 ->> 'cikis')::int then
  raise exception 'FAIL 248c: Gişe kartı ile Günlük rapor farklı sayıyor (kart %, rapor %)', v_json2, v_json;
end if;
if not (v_json2 ? 'toplam_kurus') or not (v_json2 ? 'arac_sayisi') or not (v_json2 ? 'kapasite') then
  raise exception 'FAIL 248d: eski uygulamanın alanları kayboldu (%)', v_json2;
end if;
if not has_function_privilege('authenticated', 'public.gunluk_ozet()', 'execute')
   or has_function_privilege('anon', 'public.gunluk_ozet()', 'execute')
   or has_function_privilege('service_role', 'public.gunluk_ozet()', 'execute') then
  raise exception 'FAIL 248e: gunluk_ozet yetkileri yanlış';
end if;

raise notice 'PASS 248: gunluk_ozet giriş ve çıkışı 21:00''den beri sayar (önceki günün giriş / çıkışı yok), Günlük rapor ile aynı; eski alanlar ve yetkiler duruyor (134)';

--  PASS 249  Kasa sayımının başlangıç saati ayardan; yalnızca Yönetici değiştirir, en geç 21:00 (135)
perform pg_temp.login(u_personel);
update public.otopark_ayarlari set sayim_baslangic = '10:00' where id = 1;
perform pg_temp.logout();
if (select o.sayim_baslangic from public.otopark_ayarlari o where o.id = 1) is distinct from time '20:30' then
  raise exception 'FAIL 249a: Personel sayım saatini değiştirdi';
end if;
perform pg_temp.login(u_yonetici);
update public.otopark_ayarlari set sayim_baslangic = '19:00' where id = 1;
perform pg_temp.logout();
if public.kasa_sayimi_gunu('2025-06-20 18:59+03') is not null
   or public.kasa_sayimi_gunu('2025-06-20 19:00+03') is distinct from date '2025-06-20'
   or public.kasa_sayimi_gunu('2025-06-20 23:59+03') is distinct from date '2025-06-20'
   or public.kasa_sayimi_gunu('2025-06-21 00:00+03') is not null then
  raise exception 'FAIL 249b: pencere ayarı izlemiyor';
end if;
perform pg_temp.kimlik(u_personel);
begin
  perform public.kasa_say_an('2025-06-20 18:59+03', 1000, null);
  raise exception 'FAIL 249c: ayardan önce sayım yazıldı';
exception when others then
  if sqlerrm like 'FAIL%' then raise; end if;
  if sqlerrm not like '%19:00 ile 23:59%' then raise exception 'FAIL 249c: beklenmeyen hata: %', sqlerrm; end if;
end;
v_id := public.kasa_say_an('2025-06-20 19:42+03', 1000, null);
perform pg_temp.logout();
if not exists (select 1 from public.kasa_sayimlari s
                where s.id = v_id and s.gun = date '2025-06-20' and s.durum = 'BEKLIYOR'
                  and s.sayim_at = '2025-06-20 19:42+03'::timestamptz) then
  raise exception 'FAIL 249d: 19:42 sayımı kendi günü ve saatiyle yazılmadı';
end if;
begin
  update public.otopark_ayarlari set sayim_baslangic = '21:01' where id = 1;
  raise exception 'FAIL 249e: 21:00 sonrası başlangıç kabul edildi';
exception when check_violation then null;
end;
update public.otopark_ayarlari set sayim_baslangic = '20:30' where id = 1;

raise notice 'PASS 249: Personel''in kasa sayımı otopark_ayarlari.sayim_baslangic''tan 23:59''a kadar; ayarı yalnızca Yönetici değiştirir, en geç 21:00; erken sayım kendi gününe ve saatine yazılır (135)';

--  PASS 250  Kamera girişi etkin her Personel'e ARAC_GIRISI olarak gider; anahtar, elle giriş, işi yapan (135)
update public.profiles set notif_prefs = coalesce(notif_prefs, '{}'::jsonb) - 'ARAC_GIRISI'
 where id in (u_personel, u_personel2);
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, giris_kaynak)
values (gen_random_uuid(), 'ZZ250A', now(), v_tarife_eski, 'ACIK', 'KAMERA') returning id into v_id;
if (select count(*) from public.notifications where tur::text = 'ARAC_GIRISI' and link = '/gise/bilet/' || v_id
      and baslik = 'Araç girdi' and govde like 'ZZ250A —%' and profile_id in (u_personel, u_personel2)) <> 2 then
  raise exception 'FAIL 250a: kamera girişi iki Personel''e bildirilmedi';
end if;
if exists (select 1 from public.notifications n join public.profiles p on p.id = n.profile_id
            where n.tur::text = 'ARAC_GIRISI' and n.link = '/gise/bilet/' || v_id
              and (p.rol is distinct from 'PERSONEL' or p.durum <> 'ACTIVE'))
   or (select count(*) from public.notifications where tur::text = 'KAMERA_HAREKET'
        and profile_id = u_yonetici and link = '/gise/bilet/' || v_id) <> 1 then
  raise exception 'FAIL 250b: ARAC_GIRISI Personel dışına gitti ya da Yönetici''nin satırı bozuldu';
end if;
perform pg_temp.login(u_personel);
select count(*) into v_n from public.notifications where tur::text = 'ARAC_GIRISI' and link = '/gise/bilet/' || v_id;
perform pg_temp.logout();
if v_n <> 1 or public.bildirim_yonetici_turu('ARAC_GIRISI') then
  raise exception 'FAIL 250c: Personel kendi bildirimini göremiyor ya da tür Yönetici''ye özel (%)', v_n;
end if;
update public.profiles set notif_prefs = coalesce(notif_prefs, '{}'::jsonb) || '{"ARAC_GIRISI": false}'::jsonb
 where id = u_personel;
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, giris_kaynak)
values (gen_random_uuid(), 'ZZ250B', now(), v_tarife_eski, 'ACIK', 'KAMERA') returning id into v_id;
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, giris_kaynak)
values (gen_random_uuid(), 'ZZ250C', now(), v_tarife_eski, 'ACIK', 'MOBIL') returning id into v_id2;
if exists (select 1 from public.notifications where tur::text = 'ARAC_GIRISI' and profile_id = u_personel and link = '/gise/bilet/' || v_id)
   or not exists (select 1 from public.notifications where tur::text = 'ARAC_GIRISI' and profile_id = u_personel2 and link = '/gise/bilet/' || v_id) then
  raise exception 'FAIL 250d: Profil anahtarı izlenmiyor';
end if;
if exists (select 1 from public.notifications where tur::text = 'ARAC_GIRISI' and link = '/gise/bilet/' || v_id2) then
  raise exception 'FAIL 250e: elle açılan bilet bildirildi';
end if;
update public.profiles set notif_prefs = notif_prefs - 'ARAC_GIRISI' where id = u_personel;
perform pg_temp.kimlik(u_personel);
insert into public.biletler (islem_id, plaka, giris_at, tarife_id, durum, giris_kaynak)
values (gen_random_uuid(), 'ZZ250D', now(), v_tarife_eski, 'ACIK', 'KAMERA') returning id into v_id;
perform pg_temp.logout();
if exists (select 1 from public.notifications where tur::text = 'ARAC_GIRISI' and profile_id = u_personel and link = '/gise/bilet/' || v_id)
   or not exists (select 1 from public.notifications where tur::text = 'ARAC_GIRISI' and profile_id = u_personel2 and link = '/gise/bilet/' || v_id) then
  raise exception 'FAIL 250f: işi yapan Personel kendine bildirim aldı ya da diğeri almadı';
end if;

raise notice 'PASS 250: kameranın açtığı bilet etkin her Personel''e ARAC_GIRISI olarak gider (Yönetici''de KAMERA_HAREKET aynı); kapalı anahtar, elle giriş ve işi yapanın kendisi hariç (135)';

--  PASS 251  Geç ödenen abonman: her ödeme eski bitişten bir ay; 136'nın ayarı artık değiştirmez (139)
v_gun := (now() at time zone 'Europe/Istanbul')::date;
v_n := case when extract(day from v_gun) = 1 then 15 else 1 end;
update public.otopark_ayarlari set abonman_tam_ay = true where id = 1;
insert into public.abonmanlar (plaka, musteri_ad, baslangic, bitis, ucret_kurus, yenileme_gunu)
values ('ZZ251AB', 'Test 251', v_gun - 100, v_gun - 70, 100000, v_n) returning id into v_id;
perform pg_temp.login(u_personel);
perform public.abonman_tahsil(v_id, 'NAKIT', 100000, true);
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar where id = v_id and durum = 'AKTIF' and baslangic = v_gun - 100
                and yenileme_gunu = v_n and bitis = public.abonman_sonraki_yenileme(v_n, v_gun - 70) and bitis < v_gun) then
  raise exception 'FAIL 251a: iki ay geciken abonmanın ilk ödemesi eski bitişten bir ay sürmedi';
end if;
perform pg_temp.login(u_personel);
perform public.abonman_tahsil(v_id, 'NAKIT', 100000, false);
perform public.abonman_tahsil(v_id, 'NAKIT', 100000, true);
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar where id = v_id and yenileme_gunu = v_n and bitis =
                public.abonman_sonraki_yenileme(v_n, public.abonman_sonraki_yenileme(v_n, v_gun - 70))) then
  raise exception 'FAIL 251b: ikinci ödeme bir ay daha eklemedi ya da uzatmasız tahsilat dönemi değiştirdi';
end if;
update public.abonmanlar set baslangic = v_gun - 20, bitis = v_gun + 3 where id = v_id;
perform pg_temp.login(u_personel);
perform public.abonman_tahsil(v_id, 'NAKIT', 100000, true);
perform pg_temp.logout();
if not exists (select 1 from public.abonmanlar where id = v_id and baslangic = v_gun - 20 and yenileme_gunu = v_n
                and bitis = public.abonman_sonraki_yenileme(v_n, v_gun + 3)) then
  raise exception 'FAIL 251c: süren abonmanın uzatması değişti';
end if;
update public.otopark_ayarlari set abonman_tam_ay = false where id = 1;

raise notice 'PASS 251: geç ödenen abonmanda her ödeme eski bitişten bir ay ekler, iki ay geciken iki ödemede kapanır; ödeme günü, uzatmasız tahsilat ve süren abonman aynı; abonman_tam_ay etkisiz (139)';

--  252  Emin giriş, içeride benzer plaka varken de bilet açar; çıkış sık karışan tek benzeri kapatır (137)
perform pg_temp.logout();
update public.otopark_ayarlari
   set tek_kapi_giris_yoksay_dk = 3, tek_kapi_cikis_yoksay_dk = 5, kamera_gecikme_limiti_dk = 720
 where id = 1;
v_bilet  := public.bilet_ac('34ZYA2521', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
v_bilet2 := public.bilet_ac('34ZKT2524', gen_random_uuid(), 'KAMERA', now() - interval '5 hours');
perform pg_temp.kamera();
select public.kamera_tek_kapi('34ZVA2521', gen_random_uuid(), now() - interval '2 hours', null, null, 'GIRDI') into v_json;
select public.kamera_tek_kapi('34ZVA2521', gen_random_uuid(), now() - interval '1 hour', null, null, 'CIKTI') into v_json2;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'YENI_ARAC' or v_json2 ->> 'sebep' is distinct from 'ACIK_BILET'
   or exists (select 1 from public.istisnalar where plaka = '34ZVA2521')
   or (select durum from public.biletler where id = v_bilet) <> 'ACIK' then
  raise exception 'FAIL 252a: benzeri içerideyken giren araca bilet açılmadı (% / %)', v_json, v_json2;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('34ZVA2521', gen_random_uuid(), now(), null, null, 'CIKTI') into v_json;
v_islem := gen_random_uuid();
select public.kamera_tek_kapi('34ZKT2521', v_islem, now(), null, null, 'CIKTI') into v_json2;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'BENZER_HARF'
   or (select durum from public.biletler where id = v_bilet) <> 'KAPALI' then
  raise exception 'FAIL 252b: V/Y farkıyla çıkan aracın bileti kapanmadı (%)', v_json;
end if;
if v_json2 ->> 'sebep' is distinct from 'BENZER_ACIK'
   or (select durum from public.biletler where id = v_bilet2) <> 'ACIK' then
  raise exception 'FAIL 252c: karışmayan rakamla (4 / 1) başka aracın bileti kapandı (%)', v_json2;
end if;
v_bilet := public.bilet_ac('34ZQA2526', gen_random_uuid(), 'KAMERA', now() - interval '1 minute');
perform pg_temp.kamera();
select public.kamera_tek_kapi('34ZQB2526', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json;
select public.kamera_tek_kapi('34ZKT2525', gen_random_uuid(), now()) into v_json2;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'YENI_GIRIS_BENZER' then
  raise exception 'FAIL 252d: az önce giren aracın ikinci okuması yeni bilet açtı (%)', v_json;
end if;
if v_json2 ->> 'sebep' is distinct from 'BENZER_ACIK' then
  raise exception 'FAIL 252e: yönü bilinmeyen benzer okuma insana gitmedi (%)', v_json2;
end if;
if not (public.plaka_harf_karisir('35V1', '35Y1') and public.plaka_harf_karisir('CHJ', 'CNJ')
        and public.plaka_harf_karisir('H1', 'M1') and public.plaka_harf_karisir('M1', 'N1'))
   or public.plaka_harf_karisir('35KT0484', '35KT0184') or public.plaka_harf_karisir('V1', 'U1') then
  raise exception 'FAIL 252f: plaka_harf_karisir harf çiftleri yanlış';
end if;
raise notice 'PASS 252: emin giriş içeride bir harf uzak plaka varken de bilet açar, çıkış sık karışan (V/Y, H/N, H/M) tek benzeri kapatır; karışmayan fark, yönsüz okuma ve az önceki giriş eskisi gibi (137)';

--  253  Bir dakikadan uzun gerçek giriş-çıkış ve çıkış-giriş sayılır (137)
v_ts := now() - interval '30 minutes';
v_bilet := public.bilet_ac('34ZHZ2531', gen_random_uuid(), 'KAMERA', v_ts);
update public.biletler set created_at = v_ts where id = v_bilet;
perform pg_temp.kamera();
select public.kamera_tek_kapi('34ZHZ2531', gen_random_uuid(), v_ts + interval '60 seconds', null, null, 'CIKTI') into v_json;
select public.kamera_tek_kapi('34ZHZ2531', gen_random_uuid(), v_ts + interval '74 seconds') into v_json2;
select public.kamera_tek_kapi('34ZHZ2531', gen_random_uuid(), v_ts + interval '74 seconds', null, null, 'GIRDI') into v_json3;
select public.kamera_tek_kapi('34ZHZ2531', gen_random_uuid(), v_ts + interval '74 seconds', null, null, 'CIKTI') into v_json4;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'YENI_GIRIS' or v_json2 ->> 'sebep' is distinct from 'YENI_GIRIS'
   or v_json3 ->> 'sebep' is distinct from 'YENI_GIRIS' then
  raise exception 'FAIL 253a: bir dakika dolmadan ya da çıkış yönü olmadan sayıldı (% / % / %)', v_json, v_json2, v_json3;
end if;
if v_json4 ->> 'karar' is distinct from 'CIKIS' or v_json4 ->> 'sebep' is distinct from 'HIZLI_CIKIS'
   or (select cikis_at from public.biletler where id = v_bilet) is distinct from v_ts + interval '74 seconds' then
  raise exception 'FAIL 253b: 74 saniyelik ziyaretin çıkışı atıldı (%)', v_json4;
end if;
v_ts := v_ts + interval '74 seconds';
perform pg_temp.kamera();
select public.kamera_tek_kapi('34ZHZ2531', gen_random_uuid(), v_ts + interval '60 seconds', null, null, 'GIRDI') into v_json;
select public.kamera_tek_kapi('34ZHZ2531', gen_random_uuid(), v_ts + interval '76 seconds') into v_json2;
select public.kamera_tek_kapi('34ZHZ2531', gen_random_uuid(), v_ts + interval '76 seconds', null, null, 'CIKTI') into v_json3;
v_islem := gen_random_uuid();
select public.kamera_tek_kapi('34ZHZ2531', v_islem, v_ts + interval '76 seconds', null, null, 'GIRDI') into v_json4;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'YENI_CIKIS' or v_json2 ->> 'sebep' is distinct from 'YENI_CIKIS'
   or v_json3 ->> 'sebep' is distinct from 'YENI_CIKIS' then
  raise exception 'FAIL 253c: bir dakika dolmadan ya da giriş yönü olmadan sayıldı (% / % / %)', v_json, v_json2, v_json3;
end if;
if v_json4 ->> 'sebep' is distinct from 'YENI_ARAC'
   or not exists (select 1 from public.biletler where islem_id = v_islem and durum = 'ACIK'
                   and giris_at = v_ts + interval '76 seconds') then
  raise exception 'FAIL 253d: 76 saniye sonra dönen aracın girişi atıldı (%)', v_json4;
end if;
perform pg_temp.kamera();
select public.kamera_tek_kapi('34ZHZ2532', gen_random_uuid(), v_ts + interval '4 minutes 30 seconds', null, null, 'GIRDI') into v_json;
select public.kamera_tek_kapi('34ZHZ2531', v_islem, v_ts + interval '76 seconds', null, null, 'GIRDI') into v_json2;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'YENI_ARAC' then
  raise exception 'FAIL 253e: benzeri az önce çıkan aracın girişi atıldı (%)', v_json;
end if;
if v_json2 ->> 'sebep' is distinct from 'TEKRAR' then
  raise exception 'FAIL 253f: aynı giriş yeniden gelince ikinci kez işlendi (%)', v_json2;
end if;
raise notice 'PASS 253: girişten 60 sn sonraki emin çıkış ve çıkıştan 60 sn sonraki emin giriş sayılır; daha kısa aralık, yönsüz okuma ve tekrar eskisi gibi (137)';

--  254  Eski bilet borç olarak kapanır; saniyeler önceki içeride görülme saat sayılmaz (137)
v_ts := now() - interval '9 hours';
v_bilet  := public.bilet_ac('34ZBR2541', gen_random_uuid(), 'KAMERA', v_ts);
v_bilet2 := public.bilet_ac('34ZBR2572', gen_random_uuid(), 'KAMERA', v_ts);
perform pg_temp.kamera();
perform public.kamera_tek_kapi('34ZBR2541', gen_random_uuid(), now() - interval '4 hours', null, null, 'ICERIDE');
perform public.kamera_tek_kapi('34ZBR2572', gen_random_uuid(), now() - interval '20 seconds', null, null, 'ICERIDE');
select public.kamera_tek_kapi('34ZBR2541', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json;
select public.kamera_tek_kapi('34ZBR2572', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json2;
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
select * into v_bt2 from public.biletler where id = v_bilet2;
if v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI' or v_bt.durum <> 'KAPALI'
   or v_bt.cikis_at is distinct from now() - interval '4 hours'
   or v_bt.ucret_kurus is distinct from public.bilet_ucreti(v_bt, now() - interval '4 hours')
   or v_bt.ucret_kurus <= 0 or v_bt.tahsil_kurus <> 0 then
  raise exception 'FAIL 254a: normal eski bilet son görüldüğü saatte borç olarak kapanmadı (% % %)', v_json, v_bt.cikis_at, v_bt.ucret_kurus;
end if;
if v_json2 ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI' or v_bt2.durum <> 'KAPALI'
   or v_bt2.cikis_at is distinct from v_bt2.giris_at then
  raise exception 'FAIL 254b: girişten 20 saniye önceki görülme eski biletin çıkışı sayıldı (% %)', v_json2, v_bt2.cikis_at;
end if;
select min(x.u) into v_n from generate_series(1, 1500) d,
       lateral (select public.ucret_hesapla(v_ts, v_ts + make_interval(mins => d), v_bt2.tarife_id) as u) x where x.u > 0;
if v_n is null or v_bt2.ucret_kurus is distinct from v_n or v_bt2.tahsil_kurus <> 0
   or v_bt2.notlar not like '%, en düşük tarife%' or v_bt.notlar like '%en düşük%' then
  raise exception 'FAIL 254e: içeride hiç görülmeyen eski bilet en düşük tarifeyi borçlanmadı (% / %)', v_bt2.ucret_kurus, v_n;
end if;
insert into public.misafirler (plaka, ucret_kurus) values ('34ZBR2615', 0);
v_bilet := public.bilet_ac('34ZBR2615', gen_random_uuid(), 'KAMERA', v_ts);
perform pg_temp.kamera();
perform public.kamera_tek_kapi('34ZBR2615', gen_random_uuid(), now(), null, null, 'GIRDI');
perform pg_temp.logout();
select * into v_bt2 from public.biletler where id = v_bilet;
if v_bt2.durum <> 'KAPALI' or v_bt2.ucret_kurus <> 0 or v_bt2.notlar like '%en düşük%' then
  raise exception 'FAIL 254f: görülmeyen Misafir biletine ücret yazıldı (% %)', v_bt2.durum, v_bt2.ucret_kurus;
end if;
select min(d) into v_n from generate_series(11, 500) d, public.tarifeler t
 where t.id = v_bt.tarife_id
   and public.ucret_hesapla(v_ts, v_ts + make_interval(mins => d), t.id)
       < public.ucret_hesapla(v_ts, v_ts + make_interval(mins => d + 1 + t.ucretsiz_dakika), t.id);
v_n := coalesce(v_n, 60);
v_bilet  := public.bilet_ac('34ZBR2636', gen_random_uuid(), 'KAMERA', v_ts);
v_bilet2 := public.bilet_ac('34ZBR2657', gen_random_uuid(), 'KAMERA', v_ts);
perform pg_temp.kamera();
perform public.kamera_tek_kapi('34ZBR2636', gen_random_uuid(), v_ts + make_interval(mins => v_n), null, null, 'ICERIDE');
perform public.kamera_okunamadi('ORTAK', gen_random_uuid(), v_ts + make_interval(mins => v_n), '34ZBR2657', 1.0, '{}'::jsonb);
perform public.kamera_tek_kapi('34ZBR2636', gen_random_uuid(), now(), null, null, 'GIRDI');
perform public.kamera_tek_kapi('34ZBR2657', gen_random_uuid(), now(), null, null, 'GIRDI');
perform pg_temp.logout();
if (select count(*) from public.biletler b
     where b.id in (v_bilet, v_bilet2) and b.durum = 'KAPALI'
       and b.cikis_at = v_ts + make_interval(mins => v_n)
       and b.ucret_kurus = public.bilet_ucreti(b, b.cikis_at)
       and b.notlar not like '%en düşük%') <> 2 then
  raise exception 'FAIL 254g: saati bilinen eski bilete en düşük tarife eklendi (%)',
    (select jsonb_agg(jsonb_build_object('p', b.plaka, 'd', b.durum, 'c', b.cikis_at, 'u', b.ucret_kurus, 'n', b.notlar))
       from public.biletler b where b.id in (v_bilet, v_bilet2));
end if;
v_bilet := public.bilet_ac('34ZBR2543', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
update public.biletler set indirim_kurus = 1000000 where id = v_bilet;
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_tek_kapi('34ZBR2543', v_islem, now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
if v_json ->> 'sebep' is distinct from 'GIRIS_ACIK_BILET'
   or not exists (select 1 from public.istisnalar where islem_id = v_islem and tur::text = 'GIRISTE_ACIK_BILET'
                   and aday_bilet_ids = array[v_bilet] and cozuldu_at is null) then
  raise exception 'FAIL 254c: kapatılamayan eski bilet insana gitmedi (%)', v_json;
end if;
v_bilet := public.bilet_ac('34ZBR2594', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
perform pg_temp.login(u_yonetici);
v_n := public.bilet_on_tahsil(v_bilet, null, 30000, 'NAKIT');
perform pg_temp.kamera();
select public.kamera_tek_kapi('34ZBR2594', gen_random_uuid(), now(), null, null, 'GIRDI') into v_json;
perform pg_temp.logout();
select * into v_bt from public.biletler where id = v_bilet;
if v_json ->> 'sebep' is distinct from 'ESKI_BILET_KAPANDI' or v_bt.durum <> 'KAPALI'
   or v_bt.ucret_kurus is distinct from 30000 or v_bt.tahsil_kurus is distinct from 30000 then
  raise exception 'FAIL 254d: ödemesi alınmış eski bilet borçlu kapandı (% % %)', v_json, v_bt.ucret_kurus, v_bt.tahsil_kurus;
end if;
raise notice 'PASS 254: yeniden giren normal aracın eski bileti içeride son görüldüğü saatte ödenmemiş kapanır; son 2 dakikadaki görülme bu girişindir, sayılmaz; hiç görülmeyen en düşük tarifeyi borçlanır, Misafir borçlanmaz; kapatılamayan bilet kart olur (137)';

--  255  Saniyeler sonra gelen giriş "girişi görülmedi" biletini düzeltir (137)
v_ts := now() - interval '20 minutes';
perform pg_temp.kamera();
select public.kamera_tek_kapi('34ZHG2551', gen_random_uuid(), v_ts, null, null, 'ICERIDE') into v_json;
select public.kamera_tek_kapi('34ZHG2551', gen_random_uuid(), v_ts - interval '3 seconds', null, null, 'GIRDI') into v_json2;
select public.kamera_tek_kapi('34ZHG2551', gen_random_uuid(), v_ts + interval '30 seconds', null, null, 'GIRDI') into v_json4;
perform pg_temp.logout();
v_bilet := (v_json ->> 'bilet_id')::uuid;
select * into v_bt from public.biletler where id = v_bilet;
if v_json ->> 'sebep' is distinct from 'ICERIDE_GORULDU' or v_json2 ->> 'sebep' is distinct from 'GIRIS_DUZELTILDI'
   or v_bt.durum <> 'ACIK' or v_bt.giris_at is distinct from v_ts - interval '3 seconds' or v_bt.notlar is not null
   or exists (select 1 from public.notifications where baslik = 'Girişi görülmedi' and link = '/gise/bilet/' || v_bilet)
   or not exists (select 1 from public.audit_log where action = 'kamera_giris_duzeltildi' and row_id = v_bilet)
   or (select count(*) from public.biletler where plaka = '34ZHG2551') <> 1 then
  raise exception 'FAIL 255a: girişi sonradan görülen aracın bileti düzelmedi (% % %)', v_json2, v_bt.giris_at, v_bt.notlar;
end if;
if v_json4 ->> 'sebep' is distinct from 'YENI_GIRIS' then
  raise exception 'FAIL 255b: düzeltilmiş bilet ikinci kez düzeltildi (%)', v_json4;
end if;
raise notice 'PASS 255: içeride görülüp bilet açılan aracın giriş kaydı saniyeler sonra gelirse bilet onun saatini alır, "girişi görülmedi" notu ve bildirimi kalkar (137)';

--  256  İkinci okuma: hangi kart, günde kaç, hangi kipte (138)
perform pg_temp.logout();
foreach v_txt in array array['public.ikinci_okuma_sirasi(integer)', 'public.ikinci_okuma_yaz(uuid, text, text, numeric, jsonb)'] loop
  if not has_function_privilege('service_role', v_txt, 'execute')
     or has_function_privilege('anon', v_txt, 'execute') or has_function_privilege('authenticated', v_txt, 'execute') then
    raise exception 'FAIL 256a: % yalnızca service_role için olmalı', v_txt;
  end if;
end loop;
if has_function_privilege('service_role', 'public.ikinci_okuma_tetikle()', 'execute')
   or has_function_privilege('authenticated', 'public.ikinci_okuma_tetikle()', 'execute')
   or has_function_privilege('authenticated', 'public.ikinci_okuma_adaylari()', 'execute') then
  raise exception 'FAIL 256a: iç fonksiyon dışarı açık';
end if;
update public.istisnalar set ikinci_okuma = null where ikinci_okuma is not null;
update public.istisnalar set kaynak_zaman = kaynak_zaman - interval '1 day', created_at = created_at - interval '1 day'
 where tur::text = 'OKUNAMADI';
update public.otopark_ayarlari set kamera_ikinci_okuma = 'KAPALI' where id = 1;
v_id  := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '5 minutes', null, null, '{"hareket": "GIRDI"}');
v_id2 := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '1 minute', null, null, '{"hareket": "GIRDI"}');
v_bilet := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '20 minutes', null, null, '{"hareket": "GIRDI"}');
v_bilet2 := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '5 minutes', null, null, '{"hareket": "GIRDI"}');
update public.istisnalar set foto_path = 'kamera/' || islem_id || '.jpg', yakin_path = 'kamera/' || islem_id || '-yakin.jpg'
 where id in (v_id, v_id2, v_bilet);
update public.istisnalar set created_at = now() - interval '2 minutes' where id in (v_id, v_bilet2);
update public.istisnalar set created_at = now() - interval '20 minutes' where id = v_bilet;
perform pg_temp.kamera();
if (select count(*) from public.ikinci_okuma_sirasi(50)) <> 0 then
  raise exception 'FAIL 256b: kapalıyken okuma istendi';
end if;
perform pg_temp.logout();
update public.otopark_ayarlari set kamera_ikinci_okuma = 'ACIK' where id = 1;
perform pg_temp.kamera();
select array_agg(s.kart_id::text || ' ' || s.foto) into v_liste from public.ikinci_okuma_sirasi(50) s;
select count(*) into v_n from public.ikinci_okuma_sirasi(50) s where s.kart_id = v_id;
perform pg_temp.logout();
if v_liste is distinct from array[v_id::text || ' ' || (select yakin_path from public.istisnalar where id = v_id)] or v_n <> 0 then
  raise exception 'FAIL 256c: açıkken yalnızca 90 sn - 10 dk arası, fotoğraflı kart bir kez istenmeli (% / %)', v_liste, v_n;
end if;
update public.otopark_ayarlari set kamera_ikinci_okuma = 'DENEME' where id = 1;
perform pg_temp.kamera();
if not exists (select 1 from public.ikinci_okuma_sirasi(50) s where s.kart_id = v_bilet) then
  raise exception 'FAIL 256d: denemede eski kart okunmadı';
end if;
select public.ikinci_okuma_yaz(v_id, null, null, null, '{"hata": "x"}') into v_json;
select count(*) into v_n from public.ikinci_okuma_sirasi(50) s where s.kart_id = v_id;
select public.ikinci_okuma_yaz(v_id, null, null, null, '{"hata": "x"}') into v_json;
select count(*) into v_n2 from public.ikinci_okuma_sirasi(50) s where s.kart_id = v_id;
perform pg_temp.logout();
if v_n <> 1 or v_n2 <> 0 then
  raise exception 'FAIL 256e: hata alan kart bir kez daha denenmeli (% / %)', v_n, v_n2;
end if;
update public.istisnalar set created_at = now() - interval '2 minutes' where id = v_id2;
update public.otopark_ayarlari set kamera_ikinci_okuma = 'ACIK' where id = 1;
update public.istisnalar set ikinci_okuma = jsonb_build_object('at', now(), 'deneme', 57, 'durum', 'TAMAM') where id = v_bilet2;
perform pg_temp.kamera();
select count(*) into v_n from public.ikinci_okuma_sirasi(50);
perform pg_temp.logout();
if v_n <> 0 then raise exception 'FAIL 256f: günde 60 okuma sınırı tutmadı (%)', v_n; end if;
update public.istisnalar set ikinci_okuma = null where id = v_bilet2;
insert into public.foto_temizlik_ayar (id, url, gizli) values (1, 'https://ornek.supabase.co/functions/v1/foto-temizle', repeat('x', 32))
on conflict (id) do nothing;
perform public.ikinci_okuma_tetikle();
if to_regclass('net.http_request_queue') is not null then
  execute 'select count(*) from net.http_request_queue where url like ''%/kart-oku''' into v_n;
  if v_n < 1 then raise exception 'FAIL 256g: bekleyen kart varken kart-oku çağrılmadı'; end if;
end if;
perform pg_temp.login(u_personel);
update public.otopark_ayarlari set kamera_ikinci_okuma = 'KAPALI' where id = 1;
perform pg_temp.logout();
if (select kamera_ikinci_okuma from public.otopark_ayarlari where id = 1) <> 'ACIK' then
  raise exception 'FAIL 256h: ayarı Personel değiştirdi';
end if;
raise notice 'PASS 256: ikinci okuma kapalıyken hiç, açıkken 90 sn - 10 dk arası fotoğraflı plakasız kartı bir kez, denemede eskileri de ister; hata bir kez yinelenir, günde 60 okuma (138)';

--  257  İkinci okumanın kararı: deneme yalnızca yazar, açık kip güvenli olanı işler (138)
update public.istisnalar set kaynak_zaman = kaynak_zaman - interval '1 day', created_at = created_at - interval '1 day'
 where tur::text = 'OKUNAMADI';
v_bilet  := public.bilet_ac('34ZTC257', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
v_bilet2 := public.bilet_ac('34ZTC692', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
create temp table ko257 (ad text primary key, id uuid, islem uuid, dk integer, ham jsonb, tahmin text,
                         tur text, okunan text, guven numeric, karar text, cozuldu boolean, sonuc jsonb) on commit drop;
insert into ko257 (ad, islem, dk, ham, tahmin, tur, okunan, guven, karar, cozuldu) values
  ('acik',   gen_random_uuid(), 8, '{"hareket": "CIKTI"}', null,        'ARAC',  '34ZTC257', 0.6,  'ACIK_BILET', true),
  ('yonsuz', gen_random_uuid(), 8, '{}',                   null,        'ARAC',  '34ZTC692', 0.99, 'YON_YOK',    false),
  ('ayni',   gen_random_uuid(), 9, '{"hareket": "GIRDI"}', '34ZTD573', 'ARAC',  '34ZTD573', 0.7,  'TAHMIN_AYNI', true),
  ('emin',   gen_random_uuid(), 4, '{"hareket": "GIRDI"}', null,        'ARAC',  '34 ZTE 574', 0.97, 'GUVEN',   true),
  ('donen',  gen_random_uuid(), 12, '{"hareket": "GIRDI"}', null,       'ARAC',  '34ZTC692', 0.9,   'ONERI',     false),
  ('zayif',  gen_random_uuid(), 4, '{"hareket": "GIRDI"}', null,        'ARAC',  '34ZTF575', 0.94, 'ONERI',     false),
  ('insan',  gen_random_uuid(), 1, '{"hareket": "GIRDI"}', '10BOR66',   'INSAN', null,        0,    'ARAC_DEGIL', true),
  ('bicim',  gen_random_uuid(), 1, '{"hareket": "GIRDI"}', null,        'ARAC',  'TUBORG',    0.99, 'OKUNAMADI', false),
  ('biletsiz', gen_random_uuid(), 1, '{"hareket": "CIKTI"}', null,      'ARAC',  '34ZTG578', 0.99, 'GUVEN',     false);
update ko257 set id = public.kamera_okunamadi('ORTAK', islem, now() - make_interval(mins => dk), tahmin, 0.7, ham);
update public.istisnalar i set foto_path = 'kamera/' || i.islem_id || '.jpg', yakin_path = 'kamera/' || i.islem_id || '-yakin.jpg',
       created_at = now() - interval '2 minutes' from ko257 k where k.id = i.id;
update public.otopark_ayarlari set kamera_ikinci_okuma = 'DENEME' where id = 1;
update ko257 set sonuc = public.ikinci_okuma_yaz(id, tur, okunan, guven, '{"model": "claude-haiku-5-5"}');
select string_agg(k.ad || '=' || (k.sonuc ->> 'karar'), ' ') into v_txt from ko257 k where k.sonuc ->> 'karar' is distinct from k.karar;
if v_txt is not null then raise exception 'FAIL 257a: yanlış karar (%)', v_txt; end if;
if exists (select 1 from public.istisnalar i join ko257 k on k.id = i.id where i.cozuldu_at is not null or i.plaka is not null
            or (k.tahmin is null and i.ham_yanit ->> 'tahmin' is not null))
   or (select durum from public.biletler where id = v_bilet) <> 'ACIK'
   or exists (select 1 from public.biletler where plaka in ('34ZTD573', '34ZTE574')) then
  raise exception 'FAIL 257b: deneme kipi bir şeyi değiştirdi';
end if;
if (select count(*) from public.plaka_okuma_log where ham_yanit ->> 'model' = 'claude-haiku-5-5' and created_at = now() and kaynak = 'KAMERA') < 9 then
  raise exception 'FAIL 257c: okumalar kayda geçmedi';
end if;
update public.istisnalar i set ikinci_okuma = null from ko257 k where k.id = i.id;
update public.otopark_ayarlari set kamera_ikinci_okuma = 'ACIK' where id = 1;
perform set_config('role', 'service_role', true);
perform pg_temp.logout();
update ko257 set sonuc = public.ikinci_okuma_yaz(id, tur, okunan, guven, '{"model": "claude-haiku-5-5"}');
select string_agg(k.ad, ' ') into v_txt from ko257 k join public.istisnalar i on i.id = k.id
 where k.sonuc ->> 'karar' is distinct from k.karar or (i.cozuldu_at is not null) is distinct from k.cozuldu;
if v_txt is not null then raise exception 'FAIL 257d: açık kipte yanlış sonuç (%)', v_txt; end if;
select * into v_bt from public.biletler where id = v_bilet;
if v_bt.durum <> 'KAPALI' or v_bt.cikis_at is distinct from now() - interval '8 minutes' or v_bt.cikis_kaynak::text <> 'KAMERA'
   or v_bt.cikis_foto is null or v_bt.cikis_yakin is null then
  raise exception 'FAIL 257e: okunan çıkış bileti kartın saatinde, fotoğrafıyla kapatmadı (% %)', v_bt.cikis_at, v_bt.cikis_yakin;
end if;
if (select count(*) from public.biletler b join ko257 k on k.islem = b.islem_id
     where k.ad in ('ayni', 'emin') and b.durum = 'ACIK' and b.giris_at = now() - make_interval(mins => k.dk)
       and b.giris_foto is not null and b.giris_yakin is not null) <> 2
   or exists (select 1 from public.biletler where plaka in ('34ZTF575', 'TUBORG', '34ZTG578'))
   or (select durum from public.biletler where id = v_bilet2) <> 'ACIK' then
  raise exception 'FAIL 257f: girişler yanlış açıldı';
end if;
if (select i.cozum_notu from public.istisnalar i join ko257 k on k.id = i.id where k.ad = 'insan') is distinct from 'İkinci okuma: araç değil (insan)'
   or (select i.ham_yanit ->> 'tahmin' from public.istisnalar i join ko257 k on k.id = i.id where k.ad = 'zayif') is distinct from '34ZTF575'
   or (select i.plaka from public.istisnalar i join ko257 k on k.id = i.id where k.ad = 'biletsiz') is distinct from '34ZTG578' then
  raise exception 'FAIL 257g: kart notu ya da önerilen plaka yanlış';
end if;
select public.ikinci_okuma_yaz(id, 'ARAC', '34ZTC692', 0.99, '{}') into v_json from ko257 where ad = 'acik';
if v_json ->> 'karar' is distinct from 'GEC' then raise exception 'FAIL 257h: çözülmüş kart yeniden işlendi (%)', v_json; end if;
raise notice 'PASS 257: ikinci okuma denemede yalnızca yazar; açık kipte kameranın tahminiyle aynı, çıkışta açık bilete birebir ya da çok emin plakayı işler, araç olmayanı kapatır; yönsüz, zayıf ve biçimsiz okuma karta öneri kalır (138)';

--  258  İkinci okuma: art arda gelen kart yığınında araba işlenmez (138)
for v_n in 1..3 loop
  v_id := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '6 minutes' + make_interval(secs => v_n * 30), null, null, '{"hareket": "CIKTI"}');
  update public.istisnalar set created_at = now() - interval '2 minutes' where id = v_id;
end loop;
delete from public.istisnalar i using ko257 k where k.id = i.id;
select public.ikinci_okuma_yaz(v_id, 'ARAC', '34ZTC692', 0.99, '{}') into v_json;
if v_json ->> 'karar' is distinct from 'ACIK_BILET' then raise exception 'FAIL 258a: iki komşu kart yığın sayıldı (%)', v_json; end if;
v_bilet := public.bilet_ac('34ZTH583', gen_random_uuid(), 'KAMERA', now() - interval '3 hours');
v_id2 := public.kamera_okunamadi('ORTAK', gen_random_uuid(), now() - interval '5 minutes', null, null, '{"hareket": "CIKTI"}');
update public.istisnalar set created_at = now() - interval '2 minutes' where id = v_id2;
select public.ikinci_okuma_yaz(v_id2, 'ARAC', '34ZTH583', 0.99, '{}') into v_json;
if v_json ->> 'karar' is distinct from 'KUME' or (select durum from public.biletler where id = v_bilet) <> 'ACIK'
   or (select cozuldu_at from public.istisnalar where id = v_id2) is not null then
  raise exception 'FAIL 258b: yığın içindeki okuma bileti kapattı (%)', v_json;
end if;
raise notice 'PASS 258: 3 dakika çevresinde üç başka plakasız kart varsa (ışık geçişi, insan kalabalığı) okunan plaka işlenmez, karta öneri kalır (138)';

--  PASS 259  Süresi dolan abonman abonman kalır: gece işi, gişe, kamera, ücret, tek plaka (139)
v_gun := (now() at time zone 'Europe/Istanbul')::date;
insert into public.abonmanlar (plaka, baslangic, bitis, ucret_kurus, durum)
values ('34ZTA259', v_gun - 40, v_gun - 1, 100000, 'DOLDU') returning id into v_abonman;
insert into public.abonmanlar (plaka, baslangic, bitis, ucret_kurus)
values ('34ZKC259', v_gun - 90, v_gun - 45, 100000) returning id into v_id;
insert into public.abonmanlar (plaka, baslangic, bitis, ucret_kurus, durum)
values ('34ZLB259', v_gun - 40, v_gun - 1, 100000, 'BEKLIYOR'), ('34ZLI259', v_gun - 40, v_gun - 1, 100000, 'IPTAL'),
       ('34ZLY259', v_gun + 1, v_gun + 30, 100000, 'AKTIF');
perform public.run_gunluk_bakim();
if (select count(*) from public.abonmanlar where id in (v_abonman, v_id) and durum = 'AKTIF') <> 2
   or exists (select 1 from public.abonmanlar where durum = 'DOLDU')
   or pg_get_functiondef('public.run_gunluk_bakim()'::regprocedure) like '%DOLDU%' then
  raise exception 'FAIL 259a: süresi dolan abonman Aktif kalmadı';
end if;
perform pg_temp.login(u_personel);
select a.gecerli, a.bitis_tarihi::timestamptz into v_bool, v_ts from public.abonman_gecerli_mi('34ZTA259') a;
v_bilet := public.bilet_ac('34ZTA259', gen_random_uuid());
v_ucret := public.bilet_ucret_onizle(v_bilet);
perform public.bilet_yikama(v_bilet, true);
v_ucret2 := public.bilet_ucret_onizle(v_bilet);
perform pg_temp.logout();
if v_bool is not true or v_ts::date <> v_gun - 1
   or (select abonman_id from public.biletler where id = v_bilet) is distinct from v_abonman
   or v_ucret <> 0 or v_ucret2 is distinct from (select yikama_kurus from public.biletler where id = v_bilet) or v_ucret2 = 0 then
  raise exception 'FAIL 259b: dolan abonman gişede ücretsiz girmedi ya da yıkaması alınmadı (% / % / %)', v_bool, v_ucret, v_ucret2;
end if;
perform pg_temp.kamera();
perform public.kamera_tek_kapi('34ZKC259', gen_random_uuid(), now(), null, null, 'GIRDI');
perform pg_temp.logout();
if not exists (select 1 from public.biletler where plaka = '34ZKC259' and durum = 'ACIK' and abonman_id = v_id) then
  raise exception 'FAIL 259c: kameradan giren dolmuş abonmana abonman bileti açılmadı';
end if;
foreach v_txt in array array['34ZLB259', '34ZLI259', '34ZLY259'] loop
  perform pg_temp.login(u_personel);
  select a.gecerli into v_bool from public.abonman_gecerli_mi(v_txt) a;
  v_bilet2 := public.bilet_ac(v_txt, gen_random_uuid());
  perform pg_temp.logout();
  if v_bool or (select abonman_id from public.biletler where id = v_bilet2) is not null then
    raise exception 'FAIL 259d: onay bekleyen, iptal ya da başlamamış abonman ücretsiz girdi (%)', v_txt;
  end if;
end loop;
perform pg_temp.login(u_yonetici);
perform public.abonman_plaka_degistir(v_abonman, '34ZLI259');
if (select abonman_id from public.biletler where id = v_bilet) is not null
   or not exists (select 1 from public.biletler where plaka = '34ZLI259' and durum = 'ACIK' and abonman_id = v_abonman) then
  raise exception 'FAIL 259e: dolmuş abonmanın yeni plakasındaki araç abonmana geçmedi';
end if;
begin
  perform public.abonman_ekle('34ZLI259', 'İkinci', null, 100000, 5, null, null, 100000, 'NAKIT');
  raise exception 'FAIL 259e: süresi dolmuş abonmanı olan plakaya ikinci abonman eklendi';
exception when others then
  if sqlerrm not like '%başka bir abonmanı var%' then raise; end if;
end;
update public.abonmanlar set durum = 'IPTAL' where id = v_abonman;
v_id2 := public.abonman_ekle('34ZLI259', 'İkinci', null, 100000, 5, null, null, 100000, 'NAKIT');
perform pg_temp.logout();
if v_id2 is null then raise exception 'FAIL 259f: iptalden sonra yeni abonman eklenemedi'; end if;
raise notice 'PASS 259: süresi dolan abonman Aktif kalır; gişeden ve kameradan ücretsiz girer, yıkaması alınır; bekleyen, iptal ve başlamamış olan yararlanmaz; plaka başına tek abonman, iptalden sonra yenisi eklenir (139)';

--  PASS 260  İçeride listesi rozetin adını söyletir: anlaşmalı, peşin, yalnız yıkama, elle ücret (140)
perform pg_temp.login(u_personel);
v_bilet := public.bilet_ac('34ZRA260', gen_random_uuid());
perform public.bilet_yikama(v_bilet, true);
select a.anlasma_kurus, a.giris_modu, a.otopark_kapali_at, a.ucret_elle_kurus, a.ucret_elle_sebep
  into v_rec from public.acik_bilet_ara('34ZRA260') a where a.id = v_bilet;
if num_nonnulls(v_rec.anlasma_kurus, v_rec.giris_modu, v_rec.otopark_kapali_at, v_rec.ucret_elle_kurus, v_rec.ucret_elle_sebep) <> 0 then
  raise exception 'FAIL 260a: değişmemiş bilet listede değişmiş görünüyor (%)', v_rec;
end if;
perform public.bilet_otopark(v_bilet, false);
v_bilet2 := public.bilet_ac('34ZRB260', gen_random_uuid());
perform public.bilet_anlasma(v_bilet2, 60000, 24);
v_id := public.bilet_ac('34ZRC260', gen_random_uuid());
perform public.bilet_ucret_iste(v_id, 5000, 'İtiraz');
v_id2 := public.bilet_ac('34ZRD260', gen_random_uuid());
perform public.giris_fisi_bas(v_id2, 'PESIN', 240, null, null, false, false, true, 'NAKIT');
if (select count(*) from public.acik_bilet_ara(null) a where a.id in (v_bilet, v_bilet2, v_id, v_id2)
     and case a.id
         when v_bilet  then a.otopark_kapali_at is not null and a.anlasma_kurus is null and a.ucret_elle_kurus is null
         when v_bilet2 then a.anlasma_kurus = 60000 and a.giris_modu is distinct from 'PESIN' and a.otopark_kapali_at is null
         when v_id     then a.ucret_elle_kurus = 5000 and a.ucret_elle_sebep = 'İtiraz' and a.anlasma_kurus is null
         else               a.anlasma_kurus is not null and a.giris_modu = 'PESIN' and a.ucret_elle_kurus is null end) <> 4 then
  raise exception 'FAIL 260b: İçeride listesi neyin değiştiğini doğru söylemiyor';
end if;
perform pg_temp.logout();
if has_function_privilege('anon', 'public.acik_bilet_ara(text)', 'execute')
   or has_function_privilege('service_role', 'public.acik_bilet_ara(text)', 'execute') then
  raise exception 'FAIL 260c: acik_bilet_ara authenticated dışına açık';
end if;
raise notice 'PASS 260: İçeride listesi anlaşmalı, peşin, yalnız yıkama ve elle ücreti ayrı ayrı bildirir; değişmemiş bilette hepsi boştur (140)';

--  261  Personel çözülmüş ve kapatılan kayıtları da görür (141)
perform pg_temp.logout();
v_islem := gen_random_uuid();
perform pg_temp.kamera();
select public.kamera_okunamadi('GIRIS', v_islem, now() - interval '5 minutes', null, null, null) into v_id;
select public.kamera_okunamadi('GIRIS', gen_random_uuid(), now() - interval '6 minutes', null, null, null) into v_id2;
perform pg_temp.logout();
perform pg_temp.login(u_yonetici);
perform public.istisna_coz(v_id, 'Test 261');
perform pg_temp.logout();
update public.istisnalar set cozuldu_at = now(), cozum_notu = 'Kamera yeniden denedi' where id = v_id2;
perform pg_temp.login(u_personel);
select count(*) into v_n from public.istisnalar
 where (id = v_id and kapatildi is true and cozuldu_by = u_yonetici and cozum_notu = 'Test 261')
    or (id = v_id2 and cozuldu_at is not null and kapatildi is not true);
begin
  update public.istisnalar set cozum_notu = 'x' where id = v_id;
  raise exception 'FAIL 261b: personel kapatılan kaydı değiştirebiliyor';
exception when insufficient_privilege then null; end;
begin
  delete from public.istisnalar where id = v_id;
  raise exception 'FAIL 261b: personel kapatılan kaydı silebiliyor';
exception when insufficient_privilege then null; end;
perform pg_temp.logout();
if v_n <> 2 then
  raise exception 'FAIL 261a: personel çözülmüş / kapatılan kaydı görmüyor (% / 2)', v_n;
end if;
perform pg_temp.login(u_pending);
select count(*) into v_n from public.istisnalar where id in (v_id, v_id2);
perform pg_temp.logout();
if v_n <> 0 then raise exception 'FAIL 261c: onaysız kullanıcı kapatılan kaydı görüyor'; end if;
raise notice 'PASS 261: personel çözülmüş ve kapatılan kayıtları kimin, neden kapattığıyla okur ama değiştiremez, silemez; onaysız hiçbirini görmez (141)';

raise notice '';
raise notice 'ALL TESTS PASSED (rolled back)';

end $$;

rollback;
