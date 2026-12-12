-- ============================================================================
-- 129  Günlük rapor: simgeli satırlar, ciro gövdede, ödemeler ile araçlar arasında ayraç
-- ============================================================================

begin;

-- Sahip 12.12, telefonda gördükten sonra: satırlar birbirinden zor ayrılıyor.
-- Seçtiği biçim (simge satır başında, ciro gövdenin ilk satırı, ödeme
-- satırı ile araç satırı arasında ayraç):
--
--   Günlük rapor · Perşembe
--   (iPhone burada her zaman "from Otopark" yazar; kaldırılamaz. Başlık
--    artık para değil, bu satır başlığın göndereni gibi okunur.)
--   💰 Ciro 7.429 ₺
--   🧮 Kasa 17 ₺ eksik (sayılan 4.350 ₺)      ← ✅ Kasa tuttu (…) / ❓ Kasa sayılmadı
--   💵 Nakit 4.367 · Kart 2.722 · Havale 340  ← 0 ₺ yöntem düşer; hepsi 0 ise satır yok
--   ──────────
--   🚗 60 giriş · 52 çıkış · 12 içeride
--   ⚠️ 3 ücretsiz · 2 ödemesiz · 1 iptal      ← 0 olan düşer; hepsi 0 ise satır yok
--
-- Yalnızca gunluk_rapor_bicim değişir; veri, gönderim zamanı, tetik ve cron
-- 128'deki gibi kalır.

do $$
begin
  if to_regprocedure('public.gunluk_rapor_bicim(jsonb)') is null then
    raise exception '129: 128 koşulmamış — gunluk_rapor_bicim yok';
  end if;
end $$;

create or replace function public.gunluk_rapor_bicim(p jsonb)
returns table (baslik text, govde text)
language plpgsql immutable set search_path = public as $fn$
declare
  v_gun      date := (p ->> 'gun')::date;
  v_gunler   text[] := array['Pazar', 'Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi'];
  v_sayim    jsonb := p -> 'sayim';
  v_sayilan  bigint;
  v_fark     bigint;
  v_satirlar text[] := '{}';
  v_parca    text[] := '{}';
  v_n        bigint;
begin
  baslik := 'Günlük rapor · ' || v_gunler[extract(dow from v_gun)::int + 1];

  v_satirlar := v_satirlar || ('💰 Ciro ' || public.tl_metin(coalesce((p ->> 'toplam')::bigint, 0)));

  if v_sayim is null or jsonb_typeof(v_sayim) = 'null' then
    v_satirlar := v_satirlar || '❓ Kasa sayılmadı'::text;
  else
    v_sayilan := (v_sayim ->> 'sayilan')::bigint;
    v_fark    := (v_sayim ->> 'fark')::bigint;
    v_satirlar := v_satirlar || (case
      when v_fark < 0 then '🧮 Kasa ' || public.tl_metin(-v_fark) || ' eksik (sayılan ' || public.tl_metin(v_sayilan) || ')'
      when v_fark > 0 then '🧮 Kasa ' || public.tl_metin(v_fark)  || ' fazla (sayılan ' || public.tl_metin(v_sayilan) || ')'
      else '✅ Kasa tuttu (' || public.tl_metin(v_sayilan) || ')'
    end);
  end if;

  v_n := coalesce((p ->> 'nakit')::bigint, 0);
  if v_n <> 0 then v_parca := v_parca || ('Nakit ' || public.tutar_metin(v_n)); end if;
  v_n := coalesce((p ->> 'kart')::bigint, 0);
  if v_n <> 0 then v_parca := v_parca || ('Kart ' || public.tutar_metin(v_n)); end if;
  v_n := coalesce((p ->> 'havale')::bigint, 0);
  if v_n <> 0 then v_parca := v_parca || ('Havale ' || public.tutar_metin(v_n)); end if;
  if cardinality(v_parca) > 0 then
    v_satirlar := v_satirlar || ('💵 ' || array_to_string(v_parca, ' · '));
  end if;

  -- Ayraç: para satırları ile araç satırları arasında (sahip).
  v_satirlar := v_satirlar || repeat('─', 10);

  v_satirlar := v_satirlar || (
       '🚗 '
    || coalesce((p ->> 'giris')::bigint, 0)   || ' giriş · '
    || coalesce((p ->> 'cikis')::bigint, 0)   || ' çıkış · '
    || coalesce((p ->> 'iceride')::bigint, 0) || ' içeride');

  v_parca := '{}';
  v_n := coalesce((p ->> 'ucretsiz')::bigint, 0);
  if v_n <> 0 then v_parca := v_parca || (v_n || ' ücretsiz'); end if;
  v_n := coalesce((p ->> 'odemesiz')::bigint, 0);
  if v_n <> 0 then v_parca := v_parca || (v_n || ' ödemesiz'); end if;
  v_n := coalesce((p ->> 'iptal')::bigint, 0);
  if v_n <> 0 then v_parca := v_parca || (v_n || ' iptal'); end if;
  if cardinality(v_parca) > 0 then
    v_satirlar := v_satirlar || ('⚠️ ' || array_to_string(v_parca, ' · '));
  end if;

  govde := array_to_string(v_satirlar, E'\n');
  return next;
end
$fn$;

revoke all on function public.gunluk_rapor_bicim(jsonb) from public;
revoke all on function public.gunluk_rapor_bicim(jsonb) from anon, authenticated, service_role;

do $do$
declare
  v_r text;
  v_b text;
  v_g text;
begin
  foreach v_r in array array['anon', 'authenticated', 'service_role'] loop
    if has_function_privilege(v_r, 'public.gunluk_rapor_bicim(jsonb)', 'execute') then
      raise exception '129: % rolü gunluk_rapor_bicim çağırabiliyor', v_r;
    end if;
  end loop;

  select b.baslik, b.govde into v_b, v_g from public.gunluk_rapor_bicim(jsonb_build_object(
    'gun', '2025-06-14', 'toplam', 0, 'sayim', null, 'giris', 0, 'cikis', 0, 'iceride', 0)) b;
  if v_b <> 'Günlük rapor · Cumartesi'
     or v_g <> E'💰 Ciro 0 ₺\n❓ Kasa sayılmadı\n──────────\n🚗 0 giriş · 0 çıkış · 0 içeride' then
    raise exception '129: biçim yanlış (% / %)', v_b, v_g;
  end if;
end
$do$;

commit;
