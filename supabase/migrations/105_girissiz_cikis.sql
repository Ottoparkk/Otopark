-- ============================================================================
-- 105  "Çıkan aracın açık bileti yok" kartından girişi görülmemiş çıkış
-- ============================================================================
begin;

-- Sahip 02.12 (34KPC491, kart 30.11 23:18): araç çıktı, girişi hiç
-- sayılmamıştı. Personel kartta giriş saatini yazıp Giriş aç'a bastı;
-- 072'nin Giriş aç'ı araç GİRDİYSE içindir — bileti açtı, kartı çözdü,
-- çıkış hiç olmadı ve bilet açık kaldı.
--
-- Yeni yol: aynı kartta giriş saati yazılıp Çıkış'a basılır ve yazılan
-- plakanın açık bileti yoksa
--   1. istisna_girissiz_bilet_ac bileti yazılan saatten açar (072'nin
--      korumaları: yalnızca tek kapı KAMERA ACIK_BILET_YOK kartı, kartın
--      kimliği, ilk boş yer; saat bilet_giris_duzelt (046) ile — ileri
--      saat ve bir yıldan eski yok, sebep zorunlu, denetim kaydı, Yönetici
--      bildirimi). Giriş kartın saatinden ÖNCE olmalı. Kart AÇIK kalır.
--   2. Uygulama kartın Çıkış'ını (100 istisna_cikis) açar: bilet kartın
--      saatinde kapanır, ücret o ana kadar, kart Çözülmüş'e geçer.
-- Sayfa kapatılıp yeniden Çıkış'a basılırsa aynı bilet döner (kartın
-- islem_id'si); plakanın başka açık bileti varsa açılmaz (Çıkış onu bulur).
-- Giriş aç (072) değişmez. Yalnızca authenticated: PASS 41 listesi
-- değişmez. Smoke PASS 184.

do $$
begin
  if to_regprocedure('public.istisna_bilet_ac_saatli(uuid, text, timestamptz, text)') is null
     or to_regprocedure('public.istisna_cikis(uuid, uuid, text, public.odeme_yontemi, boolean, integer, text, public.ucretsiz_sebep, text)') is null then
    raise exception '105: önce 072 ve 104 çalıştırılmalı.';
  end if;
end $$;

create or replace function public.istisna_girissiz_bilet_ac(
  p_id       uuid,
  p_plaka    text,
  p_giris_at timestamptz,
  p_sebep    text
) returns uuid
language plpgsql security definer set search_path = public as $fn$
declare
  v_ist   public.istisnalar%rowtype;
  v_plaka text := public.normalize_plaka(p_plaka);
  v_kart  timestamptz;
  v_bilet uuid;
  v_b     record;
  v_yer   uuid;
  v_sebep text := left(btrim(coalesce(p_sebep, '')), 200);
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;

  -- Kart kilidi: aynı karta iki dokunuş sıraya girer; ikincisi bileti bulur.
  select * into v_ist from public.istisnalar where id = p_id for update;
  if not found then
    raise exception 'Kayıt bulunamadı.';
  end if;
  if v_ist.tur::text <> 'ACIK_BILET_YOK' or v_ist.yon <> 'ORTAK'
     or v_ist.kaynak::text <> 'KAMERA' or v_ist.islem_id is null then
    raise exception 'Bu kayıttan giriş açılamaz.';
  end if;
  if v_ist.cozuldu_at is not null then
    raise exception 'Bu kayıt zaten çözülmüş.';
  end if;

  -- Bu kartın bileti zaten açık (sayfa kapatılıp yeniden Çıkış): o döner.
  select b.id into v_bilet from public.biletler b
   where b.islem_id = v_ist.islem_id and b.durum = 'ACIK';
  if found then
    return v_bilet;
  end if;

  v_kart := least(coalesce(v_ist.kaynak_zaman, v_ist.alindi_zaman), now());
  if p_giris_at is null then
    raise exception 'Giriş saati boş olamaz.';
  end if;
  if p_giris_at >= v_kart then
    raise exception 'Giriş saati kartın saatinden önce olmalı (%).',
      to_char(v_kart at time zone 'Europe/Istanbul', 'DD.MM HH24:MI');
  end if;
  if v_sebep = '' then
    raise exception 'Sebep zorunludur — giriş saati değişikliği denetim kaydına yazılır.';
  end if;
  if v_plaka = '' then
    raise exception 'Plaka boş olamaz.';
  end if;
  if exists (select 1 from public.biletler b where b.plaka = v_plaka and b.durum = 'ACIK') then
    raise exception 'Bu plakanın açık bileti var. Giriş saati yazmadan Çıkış''a basın.';
  end if;

  -- Yer: 072 ile aynı kilit ve ilk boş yer.
  perform pg_advisory_xact_lock(hashtext('bilet_ac_yer'));
  v_yer := public.bos_park_yeri();

  v_bilet := public.bilet_ac(v_plaka, v_ist.islem_id, 'MOBIL', null, v_ist.foto_path, v_yer);
  if v_bilet is null then
    raise exception 'Bilet açılamadı.';
  end if;
  select b.giris_by, b.alindi_zaman, b.durum into v_b from public.biletler b where b.id = v_bilet;
  if v_b.giris_by is distinct from auth.uid() or v_b.alindi_zaman <> now()
     or v_b.durum::text <> 'ACIK' then
    raise exception 'Bilet açılamadı.';
  end if;

  -- Yazılan saat: denetim kaydı ve Yönetici bildirimiyle (046).
  perform public.bilet_giris_duzelt(v_bilet, p_giris_at, v_sebep);

  perform public.audit('istisna_girissiz_bilet_acildi', 'biletler', v_bilet,
    jsonb_build_object('istisna_id', p_id, 'plaka', v_plaka,
                       'giris_at', p_giris_at, 'sebep', v_sebep));
  return v_bilet;
end
$fn$;

revoke all on function public.istisna_girissiz_bilet_ac(uuid, text, timestamptz, text)
  from public, anon, authenticated, service_role;
grant execute on function public.istisna_girissiz_bilet_ac(uuid, text, timestamptz, text)
  to authenticated;

-- ------------------------------------------------------------ doğrulama ---
do $$
declare
  f constant text := 'public.istisna_girissiz_bilet_ac(uuid, text, timestamptz, text)';
begin
  if not exists (select 1 from pg_proc where oid = f::regprocedure
                  and prosecdef and proconfig @> array['search_path=public']) then
    raise exception '105: % SECURITY DEFINER + search_path=public değil', f;
  end if;
  if not has_function_privilege('authenticated', f, 'execute') then
    raise exception '105: % authenticated rolüne kapalı', f;
  end if;
  if has_function_privilege('anon', f, 'execute')
     or has_function_privilege('service_role', f, 'execute') then
    raise exception '105: % anon / service_role rolüne açık', f;
  end if;
end $$;

commit;
