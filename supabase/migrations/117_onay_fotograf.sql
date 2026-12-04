-- ============================================================================
-- 117  Onay kartında aracın giriş / çıkış fotoğrafları
-- ============================================================================

begin;

-- Sahip 03.12: Onay'da ödeme yöntemi çip olarak, aracın fotoğrafları Kayıt
-- detay'daki gibi görünür. onay_listesi bileti ve dört fotoğraf yolunu
-- döndürmüyordu. Dönüş tipi değiştiği için düşürülüp yeniden kurulur; gövde
-- 063'ünkiyle AYNI, sona beş sütun eklenir. PASS 209 sınar.
do $do$
begin
  if to_regprocedure('public.kasa_hareketi_kaydeden()') is null then
    raise exception '117 için önce 063 çalıştırılmalı.';
  end if;
end
$do$;

drop function if exists public.onay_listesi(public.onay_durum);

create function public.onay_listesi(
  p_durum public.onay_durum default 'BEKLIYOR'
)
returns table (
  id uuid, tur public.tahsilat_tur, tutar_kurus integer,
  yontem public.odeme_yontemi, aciklama text, created_at timestamptz,
  durum public.onay_durum, etiket text, personel text, onay_notu text,
  onaylayan text, onay_at timestamptz,
  bilet_id uuid, giris_foto text, cikis_foto text, giris_yakin text, cikis_yakin text  -- 117
)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_yonetici() then
    raise exception 'Yetkiniz yok.';
  end if;
  return query
  select t.id, t.tur, t.tutar_kurus, t.yontem, t.aciklama, t.created_at, t.durum,
         coalesce(b.plaka, a.plaka, '')   as etiket,
         coalesce(p.ad_soyad, 'Otomatik') as personel,
         t.onay_notu,
         o.ad_soyad                       as onaylayan,
         t.onay_at,
         b.id, b.giris_foto, b.cikis_foto, b.giris_yakin, b.cikis_yakin
    from public.tahsilatlar t
    left join public.biletler   b on b.id = t.bilet_id
    left join public.abonmanlar a on a.id = t.abonman_id
    left join public.profiles   p on p.id = t.created_by
    left join public.profiles   o on o.id = t.onaylayan
   where t.durum = p_durum
   order by t.created_at desc
   limit 300;
end $$;

revoke all on function public.onay_listesi(public.onay_durum)
  from public, anon, authenticated, service_role;
grant execute on function public.onay_listesi(public.onay_durum) to authenticated;

-- ------------------------------------------------------------ doğrulama --
do $do$
begin
  if not has_function_privilege('authenticated', 'public.onay_listesi(public.onay_durum)', 'execute')
     or has_function_privilege('anon', 'public.onay_listesi(public.onay_durum)', 'execute')
     or has_function_privilege('service_role', 'public.onay_listesi(public.onay_durum)', 'execute') then
    raise exception 'DOĞRULAMA: onay_listesi yetkileri yanlış.';
  end if;
end
$do$;

commit;
