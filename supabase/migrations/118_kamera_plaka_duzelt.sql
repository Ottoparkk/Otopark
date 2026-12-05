-- ============================================================================
-- 118  Kamera aynı izin daha iyi okumasıyla plakayı düzeltir
-- ============================================================================

begin;

-- 55TA530 (03.12 11:51, sahibin kararı 04.12): giriş tek görünümle (köprü
-- 1.4.8 F3c) 55TA530 diye açıldı. 30 sn sonra AYNI iz 25 emin karede gerçek
-- plakayı (bir karakter farklı) okudu; 099'un 3a adımı onu "az önce girenin
-- ikinci karesi" sayıp attı (YENI_GIRIS_BENZER), bilet yanlış plakada kaldı.
--
-- Köprü 1.4.9 böyle bir gönderime girişin islem_id'sini `duzelt_islem_id`
-- diye ekler (ham gövdede). Burada:
--   · 099'un kamera_tek_kapi'si kamera_tek_kapi_099 olur (gövdesi aynen
--     kalır, yeniden yazılmaz);
--   · aynı adla ince bir sarmalayıcı: anahtar varsa ve düzeltme olduysa
--     YOKSAY / PLAKA_DUZELTILDI döner; yoksa eski fonksiyona gider.
-- Düzeltme yalnızca (kamera_plaka_duzelt):
--   · bilet ACIK ve kamerayla açılmış (giris_kaynak KAMERA);
--   · yeni plaka bir karakter farklı (plaka_yakin), aynı değil;
--   · para alınmamış (tahsil_kurus 0, pesin_kurus 0);
--   · hiçbir kişi bilete dokunmamış (denetimde kişili satır yok);
--   · içeride yeni plakayla başka açık bilet yok (biletler_acik_plaka_ux).
-- Elle düzeltme (029 bilet_plaka_duzelt) gibi yalnızca plaka değişir;
-- abonman / misafir bağı yeniden kurulmaz. Denetim + Yönetici bildirimi.
-- Aynı gönderim tekrar gelirse (köprü yeniden dener) yine YOKSAY döner;
-- bilet artık tam eşleştiği için eski yola düşüp kapanmasın.
-- PASS 210 sınar.

do $do$
begin
  if to_regprocedure('public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)') is null then
    raise exception '118 için kamera_tek_kapi (099) gerekli.';
  end if;
  if to_regprocedure('public.kamera_tek_kapi_099(text, uuid, timestamptz, text, jsonb, text)') is not null then
    raise exception '118 zaten çalıştırılmış.';
  end if;
end
$do$;

-- 099'un gövdesi yeni adıyla; yalnızca sarmalayıcı çağırır.
alter function public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)
  rename to kamera_tek_kapi_099;
revoke all on function public.kamera_tek_kapi_099(text, uuid, timestamptz, text, jsonb, text)
  from public, anon, authenticated, service_role;

-- ------------------------------------------------------ kamera_plaka_duzelt --
-- p_hedef: girişin islem_id'si (köprünün duzelt_islem_id'si); p_islem: bu
-- gönderimin islem_id'si (denetimde; tekrar gelen gönderimi tanır).
-- Düzeltilen (ya da bu gönderimle önceden düzeltilmiş) biletin kimliği,
-- yoksa null.
create function public.kamera_plaka_duzelt(p_hedef uuid, p_plaka text, p_islem uuid)
returns uuid
language plpgsql security definer set search_path = public as $fn$
declare
  v_b    public.biletler;
  v_yeni text := public.normalize_plaka(p_plaka);
begin
  if p_hedef is null or coalesce(v_yeni, '') = '' then
    return null;
  end if;
  select * into v_b from public.biletler where islem_id = p_hedef for update;
  if not found then
    return null;
  end if;

  -- Tekrar gelen gönderim: bu islem ile zaten düzeltildi.
  if exists (select 1 from public.audit_log
              where action = 'kamera_plaka_duzeltildi' and row_id = v_b.id
                and detay ->> 'islem' = p_islem::text) then
    return v_b.id;
  end if;

  if v_b.durum <> 'ACIK'
     or v_b.giris_kaynak is distinct from 'KAMERA'
     or v_b.plaka = v_yeni
     or not public.plaka_yakin(v_b.plaka, v_yeni)
     or coalesce(v_b.tahsil_kurus, 0) <> 0
     or coalesce(v_b.pesin_kurus, 0) <> 0
     or exists (select 1 from public.audit_log
                 where row_id = v_b.id and actor is not null) then
    return null;
  end if;

  begin
    update public.biletler set plaka = v_yeni where id = v_b.id;
  exception when unique_violation then
    return null;        -- içeride bu plakayla başka açık bilet var
  end;

  perform public.audit('kamera_plaka_duzeltildi', 'biletler', v_b.id,
    jsonb_build_object('eski', v_b.plaka, 'yeni', v_yeni,
                       'giris_islem', p_hedef, 'islem', p_islem));
  perform public.notify_yonetici('KAMERA_HAREKET', 'Kamera plakayı düzeltti',
    v_b.plaka || ' → ' || v_yeni || ' (aynı aracın daha iyi okuması)',
    '/gise/bilet/' || v_b.id);
  return v_b.id;
end
$fn$;

revoke all on function public.kamera_plaka_duzelt(uuid, text, uuid)
  from public, anon, authenticated, service_role;

-- ---------------------------------------------------------- kamera_tek_kapi --
create function public.kamera_tek_kapi(
  p_plaka    text,
  p_islem_id uuid,
  p_zaman    timestamptz,
  p_foto     text default null,
  p_ham      jsonb default null,
  p_hareket  text default null
) returns jsonb
language plpgsql security definer set search_path = public as $fn$
declare
  v_hedef uuid;
  v_bilet uuid;
begin
  -- 063'ün tek kapı kilidi (PASS 63g): düzeltme de öteki kapı kararlarıyla
  -- sıraya girer. İşlem içi kilit yeniden alınabilir; 099 gövdesi de alır.
  perform pg_advisory_xact_lock(hashtext('kamera_tek_kapi'));
  if p_ham ? 'duzelt_islem_id' then
    begin
      v_hedef := (p_ham ->> 'duzelt_islem_id')::uuid;
    exception when invalid_text_representation then
      v_hedef := null;
    end;
    v_bilet := public.kamera_plaka_duzelt(v_hedef, p_plaka, p_islem_id);
    if v_bilet is not null then
      return jsonb_build_object('karar', 'YOKSAY', 'bilet_id', v_bilet,
                                'sebep', 'PLAKA_DUZELTILDI');
    end if;
  end if;
  return public.kamera_tek_kapi_099(p_plaka, p_islem_id, p_zaman, p_foto, p_ham, p_hareket);
end
$fn$;

revoke all on function public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)
  from public, anon, authenticated, service_role;
grant execute on function public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)
  to service_role;

-- ------------------------------------------------------------ doğrulama --
do $do$
declare
  r text;
begin
  foreach r in array array['anon', 'authenticated', 'service_role'] loop
    if has_function_privilege(r, 'public.kamera_plaka_duzelt(uuid, text, uuid)', 'execute')
       or has_function_privilege(r,
            'public.kamera_tek_kapi_099(text, uuid, timestamptz, text, jsonb, text)', 'execute') then
      raise exception 'DOĞRULAMA: 118 yardımcıları % rolüne açık.', r;
    end if;
  end loop;
  if not has_function_privilege('service_role',
       'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)', 'execute')
     or has_function_privilege('authenticated',
       'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)', 'execute')
     or has_function_privilege('anon',
       'public.kamera_tek_kapi(text, uuid, timestamptz, text, jsonb, text)', 'execute') then
    raise exception 'DOĞRULAMA: kamera_tek_kapi yetkileri yanlış.';
  end if;
end
$do$;

commit;
