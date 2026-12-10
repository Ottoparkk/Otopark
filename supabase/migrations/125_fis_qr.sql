-- ============================================================================
-- 125  Giriş fişi QR kodu: terminalde okutunca bilet açılır
-- ============================================================================

begin;

-- Sahip 10.12: Giriş fişine QR. Personel terminalde okutunca o bilet açılır;
-- başka bir uygulamayla okutan hiçbir şey görmez. Fiş boyu sorun değil
-- (28.11'in "QR yok, kağıdın üçte biri" kararı kalktı). Tasarım:
-- docs/superpowers/specs/2026-12-10-fis-qr-design.md.
--
--   · QR'da yalnızca düz metin: 'OT1:' + 32 büyük onaltılık (gen_random_uuid,
--     122 rastgele bit). Adres değil: yabancı telefon metni gösterir, hiçbir
--     sayfa açılmaz, sunucuya istek gitmez. Plaka, saat, bilet no YOK.
--   · bilet_qr: bilet başına tek satır. Her Giriş fişi basımında (Tekrar
--     yazdır dahil) giris_fisi_qr yeni kod yazar; eski kağıt ölür. Biletler
--     tablosuna yazılmaz: kapanmış bilete dokunmak biletler_immutable_guard'a
--     takılırdı, ayrı tablo hiçbir bilet kuralına dokunmaz.
--   · Kod çıkıştan sonra da geçerli (benim kararım, tasarımda): kapanmış
--     bilet 067'nin penceresinde açılır, dışındaysa açılmaz.
--   · bilet_qr_ac: biçim dışı, bulunmayan ve görünmeyen kod için AYNI boş
--     cevap (var olup olmadığı sızmaz). Görünürlük biletler_select (067) ile
--     birebir. Her çağrı audit_log'a 'bilet_qr_okundu' yazar; tablo
--     'bilet_qr' — 'biletler' değil, ki Hareketler (119) ve "en yeni
--     değişiklik" kuralı (hareket_engel) bunu bir değişiklik sanmasın.
--   · Tabloya kimse doğrudan erişemez (grant yok, RLS açık, politika yok);
--     yalnızca bu iki SECURITY DEFINER fonksiyon. 2026-10-30'dan beri
--     Supabase yeni tabloya otomatik yetki vermiyor; revoke yine de açıkça.
--   · Smoke: PASS 235–237.

create table if not exists public.bilet_qr (
  bilet_id   uuid primary key references public.biletler(id) on delete cascade,
  kod        text not null unique check (kod ~ '^OT1:[0-9A-F]{32}$'),
  olusturan  uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

alter table public.bilet_qr enable row level security;
revoke all on public.bilet_qr from public, anon, authenticated, service_role;

-- Giriş fişi basılırken (giris_fisi_bas / fis_basildi'den sonra) çağrılır.
create or replace function public.giris_fisi_qr(p_bilet_id uuid)
returns text
language plpgsql security definer set search_path = public as $fn$
declare
  v_b   public.biletler;
  v_kod text;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;
  select * into v_b from public.biletler where id = p_bilet_id;
  if not found then
    raise exception 'Bilet bulunamadı.';
  end if;
  if v_b.durum <> 'ACIK' then
    raise exception 'Giriş fişi yalnızca içerideki araca basılır.';
  end if;

  v_kod := 'OT1:' || upper(replace(gen_random_uuid()::text, '-', ''));
  insert into public.bilet_qr (bilet_id, kod, olusturan)
  values (v_b.id, v_kod, auth.uid())
  on conflict (bilet_id) do update
     set kod = excluded.kod, olusturan = excluded.olusturan, created_at = now();
  return v_kod;
end $fn$;

-- Terminalin QR ekranı: okunan metin → bilet id ya da null.
create or replace function public.bilet_qr_ac(p_kod text)
returns uuid
language plpgsql security definer set search_path = public as $fn$
declare
  v_kod   text := upper(btrim(coalesce(p_kod, '')));
  v_id    uuid;
  v_gorur boolean := false;
begin
  if not public.is_staff() then
    raise exception 'Yetkiniz yok.';
  end if;

  if v_kod ~ '^OT1:[0-9A-F]{32}$' then
    select b.id,
           coalesce(public.is_yonetici()
                    or b.durum = 'ACIK'
                    or b.kapatan_vardiya_id = public.acik_vardiyam()
                    or (b.durum = 'KAPALI'
                        and b.cikis_at >= (((now() at time zone 'Europe/Istanbul')::date - 2)::timestamp
                                           at time zone 'Europe/Istanbul')),
                    false)
      into v_id, v_gorur
      from public.bilet_qr q
      join public.biletler b on b.id = q.bilet_id
     where q.kod = v_kod;
  end if;
  v_gorur := coalesce(v_gorur, false);

  insert into public.audit_log (actor, action, tablo, row_id, detay)
  values (auth.uid(), 'bilet_qr_okundu', 'bilet_qr',
          case when v_gorur then v_id end,
          jsonb_build_object('bulundu', v_gorur));

  return case when v_gorur then v_id end;
end $fn$;

revoke all on function public.giris_fisi_qr(uuid) from public, anon, authenticated, service_role;
revoke all on function public.bilet_qr_ac(text)   from public, anon, authenticated, service_role;
grant execute on function public.giris_fisi_qr(uuid) to authenticated;
grant execute on function public.bilet_qr_ac(text)   to authenticated;

-- ---------------------------------------------------------- doğrulama -----

do $do$
declare
  v_fn text;
begin
  foreach v_fn in array array['public.giris_fisi_qr(uuid)', 'public.bilet_qr_ac(text)'] loop
    if not has_function_privilege('authenticated', v_fn, 'execute')
       or has_function_privilege('anon', v_fn, 'execute')
       or has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'DOĞRULAMA: % yalnızca authenticated''a açık olmalı.', v_fn;
    end if;
    if not exists (select 1 from pg_proc where oid = v_fn::regprocedure
                    and prosecdef and proconfig @> array['search_path=public']) then
      raise exception 'DOĞRULAMA: % SECURITY DEFINER + search_path=public değil.', v_fn;
    end if;
  end loop;
  if has_table_privilege('anon', 'public.bilet_qr', 'select, insert, update, delete')
     or has_table_privilege('authenticated', 'public.bilet_qr', 'select, insert, update, delete')
     or has_table_privilege('service_role', 'public.bilet_qr', 'select, insert, update, delete') then
    raise exception 'DOĞRULAMA: bilet_qr kimseye açık olmamalı.';
  end if;
end
$do$;

commit;
