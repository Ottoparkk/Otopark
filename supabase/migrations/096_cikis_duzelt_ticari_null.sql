-- ============================================================================
-- 096  Çıkışı düzelt: giriş modu boş anlaşmalı bilette ticari reddi
-- ============================================================================

begin;

-- Hata (095, smoke 158d, 29.11): `bilet_cikis_duzelt_hesap` ticarinin
-- sayılıp sayılmadığını şöyle hesaplıyordu:
--   abonman_id is null and (anlasma_kurus is null or giris_modu = 'PESIN')
-- Tahsilat'tan girilen anlaşmada (080) giris_modu NULL'dır: `false or NULL`
-- NULL verir, `if p_ticari and not NULL` hiç çalışmaz. Sonuç: ret yok,
-- ticari tutarı bilete yazılır ama ücrete eklenmez.
-- Düzeltme: `giris_modu is not distinct from 'PESIN'` (NULL → false).
-- Fonksiyonun geri kalanı 095 ile birebir aynıdır. Önizleme ve düzeltme
-- bu fonksiyonu çağırdığı için ikisi de düzelir; onlara dokunulmaz.
-- Smoke test: PASS 158d, PASS 160.

do $$
begin
  if to_regprocedure('public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean)') is null then
    raise exception '096: önce 095 çalıştırılmalı.';
  end if;
end $$;

create or replace function public.bilet_cikis_duzelt_hesap(
  p_b       public.biletler,
  p_yikama  boolean,
  p_ticari  boolean,
  out o_ucret  integer,
  out o_yikama integer,
  out o_ticari integer,
  out o_eski   integer,
  out o_yeni   integer
)
language plpgsql stable set search_path = public as $fn$
declare
  v_ticari_sayilir boolean;   -- bu bilette ticari ücret ücrete giriyor mu
  v_eski_ticari    integer;   -- ücrete girmiş ticari tutarı
  v_tarife         integer;
  v_pesin          integer := coalesce(p_b.pesin_kurus, 0);
begin
  if p_b.durum <> 'KAPALI' then
    raise exception 'Yalnızca çıkışı yapılmış bilet düzeltilir.';
  end if;
  if p_b.ucretsiz_sebep is not null then
    raise exception 'Ücretsiz çıkış verilmiş bilet düzeltilmez.';
  end if;
  if p_b.ucret_kurus - p_b.indirim_kurus - p_b.tahsil_kurus > 0 then
    raise exception 'Bu biletin ödemesi alınmamış; önce ödeme toplayın.';
  end if;
  if not (public.is_yonetici()
          or coalesce(p_b.kapatan_vardiya_id = public.acik_vardiyam(), false)) then
    raise exception 'Bu biletin çıkışını düzeltme yetkiniz yok.';
  end if;
  if p_b.iptal_talebi_at is not null then
    raise exception 'Bu bilet için iptal isteği onay bekliyor.';
  end if;

  -- 093 / 094: ticari ücret abonmanda hiç, elle yazılan anlaşmada ayrıca
  -- alınmaz; Peşin modunda alınır (bilet_ucreti ile aynı kural).
  -- 096: giris_modu NULL olabilir → `is not distinct from` (asla NULL dönmez).
  v_ticari_sayilir := p_b.abonman_id is null
                      and (p_b.anlasma_kurus is null
                           or p_b.giris_modu is not distinct from 'PESIN');
  v_eski_ticari := case when v_ticari_sayilir then coalesce(p_b.ticari_kurus, 0) else 0 end;

  if p_ticari and not v_ticari_sayilir then
    raise exception '%', case when p_b.abonman_id is not null
      then 'Ticari araç ücreti abonmanlı bilete eklenmez.'
      else 'Ticari araç ücreti elle yazılan anlaşmaya ayrıca eklenmez.' end;
  end if;

  -- Yıkama: bilette olan fiyat korunur; yeni eklenen bugünün tarifesinden.
  if not p_yikama then
    o_yikama := null;
  elsif p_b.yikama_kurus is not null then
    o_yikama := p_b.yikama_kurus;
  else
    select t.yikama_kurus into v_tarife
      from public.tarifeler t where t.gecerli_bitis is null
     order by t.gecerli_baslangic desc limit 1;
    if v_tarife is null then
      raise exception 'Tarifede oto yıkama ücreti yok.';
    end if;
    o_yikama := v_tarife;
  end if;

  -- Ticari: aynı. Sayılmayan (eski) ticari tutarına dokunulmaz.
  if not v_ticari_sayilir then
    o_ticari := p_b.ticari_kurus;
  elsif not p_ticari then
    o_ticari := null;
  elsif p_b.ticari_kurus is not null then
    o_ticari := p_b.ticari_kurus;
  else
    v_tarife := null;
    select t.ticari_kurus into v_tarife
      from public.tarifeler t where t.gecerli_bitis is null
     order by t.gecerli_baslangic desc limit 1;
    if v_tarife is null then
      raise exception 'Tarifede ticari araç ücreti yok.';
    end if;
    o_ticari := v_tarife;
  end if;

  o_ucret := p_b.ucret_kurus
             - coalesce(p_b.yikama_kurus, 0) - v_eski_ticari
             + coalesce(o_yikama, 0)
             + case when v_ticari_sayilir then coalesce(o_ticari, 0) else 0 end;

  if o_ucret < v_pesin then
    raise exception 'Peşin ödenen tutarın (% ₺) altına inilemez.',
      (v_pesin / 100.0)::numeric(12,2);
  end if;
  if o_ucret < p_b.indirim_kurus then
    raise exception 'Puanla ödenen tutarın altına inilemez.';
  end if;

  o_eski := p_b.tahsil_kurus - v_pesin;
  o_yeni := o_ucret - p_b.indirim_kurus - v_pesin;
end
$fn$;

-- ---------------------------------------------------------------- yetki ---
-- İç fonksiyon: kimseye açık değil (095 ile aynı).

revoke all on function public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean) from public;
revoke all on function public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean)
  from anon, authenticated, service_role;

-- ------------------------------------------------------------ doğrulama ---

do $do$
declare
  r text;
begin
  foreach r in array array['anon', 'authenticated', 'service_role'] loop
    if has_function_privilege(r, 'public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean)', 'execute') then
      raise exception '096: iç hesap fonksiyonu % rolüne açık kaldı', r;
    end if;
  end loop;

  if position('is not distinct from ''PESIN''' in
       pg_get_functiondef('public.bilet_cikis_duzelt_hesap(public.biletler, boolean, boolean)'::regprocedure)) = 0 then
    raise exception '096: düzeltme fonksiyona girmedi';
  end if;
end
$do$;

commit;
