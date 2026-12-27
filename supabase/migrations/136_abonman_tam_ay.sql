-- ============================================================================
-- 136  Süresi dolan abonmana tam ay (Otopark ayarları'nda anahtar)
-- ============================================================================

begin;

-- Sahip 27.12: süresi dolmuş abonman ödeyince dönem, 062'den beri olduğu gibi,
-- bir sonraki ÖDEME GÜNÜNE kadar sürer (ödeme günü 1, ödeme 27 Aralık → 1 Ocak).
-- Bu kural kalır; yanına bir anahtar gelir: otopark_ayarlari.abonman_tam_ay,
-- varsayılan KAPALI. Açıkken dolan abonman ödediği günden bir ay sürer
-- (27 Aralık → 27 Ocak) ve ödeme günü o güne taşınır; taşınmasa bir sonraki
-- uzatma yine birkaç günlük olurdu. Süren abonmanın uzatması iki durumda da
-- aynıdır. İstemcide aynısı: src/lib/abonman.ts (yenilemeDonemi).

alter table public.otopark_ayarlari
  add column if not exists abonman_tam_ay boolean not null default false;
comment on column public.otopark_ayarlari.abonman_tam_ay is
  '136: açıkken süresi dolan abonman ödediği günden bir ay sürer; kapalıyken ödeme gününe kadar.';

-- Gövde 115'ten BİREBİR; tek fark dolan abonmanın dalı.
create or replace function public.abonman_tahsil(
  p_abonman_id  uuid,
  p_yontem      public.odeme_yontemi,
  p_tutar_kurus integer default null,
  p_yenile      boolean default false
) returns uuid
language plpgsql security definer set search_path = public as $fn$
declare
  v_a       public.abonmanlar;
  v_tutar   integer;
  v_vardiya uuid;
  v_id      uuid;
  v_bugun   date := (now() at time zone 'Europe/Istanbul')::date;
  v_gun     integer;
  v_bas     date;
  v_bit     date;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;

  v_vardiya := public.acik_vardiyam();
  if not public.is_yonetici() and v_vardiya is null then
    raise exception 'Önce vardiya açın — ödeme kasaya yazılır.';
  end if;

  select * into v_a from public.abonmanlar where id = p_abonman_id for update;
  if not found then
    raise exception 'Abonman bulunamadı.';
  end if;
  if v_a.durum = 'IPTAL' then
    raise exception 'İptal edilmiş abonman tahsil edilemez.';
  end if;
  if v_a.durum::text = 'BEKLIYOR' then   -- 115
    raise exception 'Abonman onay bekliyor; Yönetici onaylayınca tahsil edilir.';
  end if;

  v_tutar := coalesce(p_tutar_kurus, v_a.ucret_kurus);
  if v_tutar is null or v_tutar <= 0 then
    raise exception 'Tahsilat tutarı sıfırdan büyük olmalı.';
  end if;
  if p_yontem is null then
    raise exception 'Ödeme yöntemi zorunludur.';
  end if;

  insert into public.tahsilatlar (tur, abonman_id, tutar_kurus, yontem, vardiya_id, created_by, aciklama)
  values ('ABONMAN', p_abonman_id, v_tutar, p_yontem, v_vardiya, auth.uid(), v_a.plaka)
  returning id into v_id;

  if p_yenile then
    v_gun := coalesce(v_a.yenileme_gunu, extract(day from v_a.bitis)::integer);
    if v_a.durum = 'AKTIF' and v_a.bitis >= v_bugun then
      v_bas := v_a.baslangic;
      v_bit := public.abonman_sonraki_yenileme(v_gun, v_a.bitis);
    else
      -- 136: tam ay açıksa ödeme günü bugünün günü olur.
      if coalesce((select o.abonman_tam_ay from public.otopark_ayarlari o where o.id = 1), false) then
        v_gun := extract(day from v_bugun)::integer;
      end if;
      v_bas := v_bugun;
      v_bit := public.abonman_sonraki_yenileme(v_gun, v_bugun);
    end if;
    begin
      update public.abonmanlar
         set baslangic = v_bas, bitis = v_bit, durum = 'AKTIF', yenileme_gunu = v_gun
       where id = p_abonman_id;
    exception when exclusion_violation then
      raise exception 'Bu plakanın bu dönemde başka bir abonmanı var.';
    end;
  end if;

  perform public.audit('abonman_tahsil', 'abonmanlar', p_abonman_id,
    jsonb_build_object('tutar', v_tutar, 'yontem', p_yontem, 'vardiya', v_vardiya,
                       'yenile', p_yenile, 'eski_bitis', v_a.bitis,
                       'yeni_bitis', coalesce(v_bit, v_a.bitis)));
  return v_id;
end
$fn$;

revoke all on function public.abonman_tahsil(uuid, public.odeme_yontemi, integer, boolean)
  from public, anon, authenticated, service_role;
grant execute on function public.abonman_tahsil(uuid, public.odeme_yontemi, integer, boolean)
  to authenticated;

do $do$
declare
  v_fn text := 'public.abonman_tahsil(uuid, public.odeme_yontemi, integer, boolean)';
begin
  if not has_function_privilege('authenticated', v_fn, 'execute')
     or has_function_privilege('anon', v_fn, 'execute')
     or has_function_privilege('service_role', v_fn, 'execute') then
    raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
  end if;
  if not has_column_privilege('authenticated', 'public.otopark_ayarlari', 'abonman_tam_ay', 'select')
     or not has_column_privilege('authenticated', 'public.otopark_ayarlari', 'abonman_tam_ay', 'update') then
    raise exception 'DOĞRULAMA: abonman_tam_ay uygulamadan okunamıyor ya da yazılamıyor.';
  end if;
end
$do$;

commit;
