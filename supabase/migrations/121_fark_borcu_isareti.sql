-- ============================================================================
-- 121  Fark borcu yalnızca işaretli bilette: 027'nin kuralı geri gelir
-- ============================================================================

begin;

-- 120 kapalı bilette kısmen ödenmiş hâli HER bilete açtı; smoke PASS 51e
-- (027'nin kuralı: "ya hiç ya tamamı") buna takıldı. Kural haklı: başka
-- bir yolda yarım kalan para bir hatadır ve kısıt onu yakalamalı.
-- Bu göç kısıtı 094'teki üç hâline döndürür ve dördüncüyü yalnızca
-- `fark_borcu` işaretli bilete tanır:
--   · fark_borcu: hareket_geri_al (119) kapanmış bilette ücreti eski hâline
--     getirip alınan parayı bıraktığında (fark borç, sahip 05.12) işaretlenir.
--     İşareti yalnızca aşağıdaki tetik koyar, yalnızca app.hareket_geri
--     bayrağı altında ve yalnızca yarım ödenmiş bir hâl doğduğunda; bir kez
--     konan işaret kalır (sonra reddedilen bir Ödeme topla da aynı hâle döner).
--   · Tetik bilet tetiklerinin EN SONUNDA çalışır (ad sırası: biletler_zz_…),
--     değişmezlik bekçisinden sonra: bekçi sütunu değişmemiş görür. Başka her
--     yolda sütun değişmez bilette bekçiye takılır.
--   · bilet_tahsil 120'deki hâliyle kalır: kısmen ödenmiş bilette kalanı alır.

do $$
begin
  if to_regprocedure('public.hareket_geri_al(bigint, text)') is null then
    raise exception '121: 119 koşulmamış — hareket_geri_al yok';
  end if;
  if exists (select 1 from public.biletler
              where durum = 'KAPALI' and tahsil_kurus > 0
                and tahsil_kurus < ucret_kurus - indirim_kurus
                and not (pesin_kurus is not null and tahsil_kurus = pesin_kurus)) then
    raise exception '121: kısmen ödenmiş kapalı bilet var (120''den sonra); önce bakılmalı.';
  end if;
end $$;

alter table public.biletler
  add column if not exists fark_borcu boolean not null default false;

create or replace function public.biletler_fark_borcu()
returns trigger
language plpgsql security definer set search_path = public as $fn$
begin
  if coalesce(current_setting('app.hareket_geri', true), '') = new.id::text
     and new.durum = 'KAPALI'
     and new.tahsil_kurus > 0
     and new.tahsil_kurus < new.ucret_kurus - new.indirim_kurus
     and not (new.pesin_kurus is not null and new.tahsil_kurus = new.pesin_kurus) then
    new.fark_borcu := true;
  end if;
  return new;
end
$fn$;

drop trigger if exists biletler_zz_fark_borcu_tg on public.biletler;
create trigger biletler_zz_fark_borcu_tg
  before update on public.biletler
  for each row execute function public.biletler_fark_borcu();

alter table public.biletler drop constraint if exists biletler_tahsil_ck;
alter table public.biletler add constraint biletler_tahsil_ck
  check (durum <> 'KAPALI'
         or tahsil_kurus = 0
         or tahsil_kurus = ucret_kurus - indirim_kurus
         or (pesin_kurus is not null and tahsil_kurus = pesin_kurus)
         or (fark_borcu and tahsil_kurus > 0 and tahsil_kurus < ucret_kurus - indirim_kurus));

revoke all on function public.biletler_fark_borcu() from public;
revoke all on function public.biletler_fark_borcu() from anon, authenticated, service_role;

do $do$
begin
  if has_function_privilege('authenticated', 'public.biletler_fark_borcu()', 'execute')
     or has_function_privilege('anon', 'public.biletler_fark_borcu()', 'execute')
     or has_function_privilege('service_role', 'public.biletler_fark_borcu()', 'execute') then
    raise exception 'DOĞRULAMA: biletler_fark_borcu kimseye açık olmamalı.';
  end if;
  if not exists (select 1 from pg_trigger
                  where tgname = 'biletler_zz_fark_borcu_tg' and tgrelid = 'public.biletler'::regclass) then
    raise exception 'DOĞRULAMA: biletler_zz_fark_borcu_tg kurulmadı.';
  end if;
  -- Ad sırası: bu tetik biletler'in BEFORE UPDATE tetiklerinin sonuncusu olmalı.
  if exists (select 1 from pg_trigger t
              where t.tgrelid = 'public.biletler'::regclass and not t.tgisinternal
                and (t.tgtype & 2) <> 0 and (t.tgtype & 16) <> 0
                and t.tgname > 'biletler_zz_fark_borcu_tg') then
    raise exception 'DOĞRULAMA: biletler_zz_fark_borcu_tg son BEFORE UPDATE tetiği değil.';
  end if;
end
$do$;

commit;
