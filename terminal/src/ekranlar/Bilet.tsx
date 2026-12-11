import { useEffect, useState } from 'preact/hooks'
import type { ComponentChildren } from 'preact'
import { formatPlaka, normalizePlaka, plakaGecerli } from '../../../src/lib/plaka'
import { formatTL, kurusToInput, parseTLToKurus } from '../../../src/lib/money'
import { formatGoreceli, formatGunSaat, formatSaat, formatTam, istanbulGun } from '../../../src/lib/dates'
import { formatSure, sureMetni } from '../../../src/lib/sure'
import { formatTel, normalizeTel, telGonderilebilir } from '../../../src/lib/telefon'
import {
  biletBorcu,
  cikisDuzeltilebilir,
  cikisGeriAlma,
  kalanBorc,
  kapaliBiletIslemYapabilir,
  misafirIstegiDurumu,
  hizmetDegisir,
  onTahsilOlur,
  onTahsilOnceden,
  otoparkDurumu,
  pesinEtiketi,
  sureBitisi,
} from '../../../src/lib/bilet'
import { onTahsilSecenekleri } from '../../../src/features/fis/fisSecenek'
import { Y as FIS_Y } from './Fis'
import { UCRETSIZ_SEBEPLER, sonradanUcretsizMi, ucretsizEtiket, ucretsizHatasi } from '../../../src/lib/ucretsiz'
import { otoparkKurus, ticariUygulanan } from '../../../src/features/gise/yikama'
import {
  baslangicDuzeltme,
  duzeltmeEksigi,
  duzeltmeGirdisi,
  duzeltmeOzeti,
  ticariSecilebilir,
  type DuzeltOnizleme,
  type DuzeltSecimi,
} from '../../../src/features/gise/duzelt'
import {
  anlasmaDurumu,
  anlasmaFormBaslangic,
  anlasmaKaldirilabilir,
  anlasmaSaat,
  anlasmaSaatGecerli,
  anlasmaSureEtiketi,
  bitisMetni,
  kalanMetni,
  type AnlasmaBirim,
} from '../../../src/features/gise/anlasma'
import {
  degisiklikler,
  degistirBaslangic,
  type DegistirAlan,
  type DegistirBaslangic,
  type DegistirTaslak,
  elleUcret,
  istanbulYerel,
  yereldenISO,
} from '../../../src/features/gise/degistir'
import { ODEME_ETIKET, type Bilet as BiletTipi, type OdemeYontemi, type UcretsizSebep } from '../../../src/lib/types'
import { kartCikisUyarisi, yeniBiletNotu, type KartCikisi, type KartCikisOnizleme } from '../../../src/features/istisna/cikisSaati'
import type { BiletKapatSonuc } from '../../../src/lib/types'
import {
  AltBar,
  AltSayfa,
  Alan,
  Bilgi,
  Cip,
  Dugme,
  Ekran,
  Foto,
  Geri,
  Hata,
  Ikili,
  Kart,
  OdemeCip,
  Onay,
  PlakaBasligi,
  Satir,
  YontemSecici,
  useTekSefer,
  useYukle,
  PlakaNotu,
} from '../parcalar'
import * as G from '../giseIslem'
import * as I from '../istisnaIslem'
import { Yapan } from './Gise'
import { yapanGoster } from '../../../src/lib/olusturan'
import { MusteriAlanlari } from './Giris'
import { SimgeAraba, SimgeCikis, SimgeEtiket, SimgeKasa } from '../simgeler'
import type { EkranOzellik } from '../main'

const PLAKA = { normalizePlaka, plakaGecerli }
const DEGISTIR_ARACLARI = { normalizePlaka, plakaGecerli, parseTLToKurus, kurusToInput }
const DUZELT_ARACLARI = { istanbulYerel, yereldenISO, parseTLToKurus } // 114

interface Yuk {
  bilet: BiletTipi
  ucret: number | null
  yikamaTarife: number | null
  /** 113: Büyük oto yıkama price; null = not offered. */
  buyukYikamaTarife: number | null
  ticariTarife: number | null
  vardiyam: string | null
  fisler: { tur: 'GIRIS' | 'CIKIS'; created_at: string }[]
  adlar: Map<string, string>
  /** 100: the card's row (card time + fee then); null = no longer valid. */
  kartSatir: KartCikisOnizleme | null
  /** 114: this Personel's Çıkış düzenlemesi waiting for the Yönetici. */
}

// The extras never block the ticket: a failed name or bay lookup shows less, not nothing.
function sessiz<T>(p: Promise<T>, yedek: T): Promise<T> {
  return p.then(
    (v) => v,
    () => yedek,
  )
}

async function yukle(s: EkranOzellik['s'], id: string, kart: KartCikisi | null): Promise<Yuk> {
  const bilet = await G.biletAl(s, id)
  const acik = bilet.durum === 'ACIK'
  // 100: in the card's sheet the fee is the card's (card time), re-checked each load.
  const kartSatir =
    acik && kart
      ? await I.kartCikisOnizle(s, kart.istisnaId, kart.plaka, PLAKA).then((r) =>
          r.length === 1 && r[0] && r[0].bilet_id === id ? r[0] : null,
        )
      : null
  // 114: a closed ticket's Çıkışı düzelt offers the same switches as the main
  // app (the tarife's prices), so the prices load for it too — quietly.
  const kapali = bilet.durum === 'KAPALI'
  const [ucret, yikamaTarife, buyukYikamaTarife, ticariTarife, vardiyam, fisler, adlar] = await Promise.all([
    acik ? (kart ? Promise.resolve(kartSatir ? kartSatir.ucret_kurus : null) : G.ucretOnizle(s, id)) : Promise.resolve(null),
    acik ? G.yikamaUcreti(s) : kapali ? sessiz(G.yikamaUcreti(s), null) : Promise.resolve(null),
    // 113: a failed lookup only hides the Büyük oto yıkama switch.
    acik || kapali ? sessiz(G.buyukYikamaUcreti(s), null) : Promise.resolve(null),
    // 093: a failed lookup only hides the Ticari button.
    acik || kapali ? sessiz(G.ticariUcreti(s), null) : Promise.resolve(null),
    acik ? Promise.resolve(null) : G.vardiyamId(s),
    sessiz(G.fisBasimlari(s, id), []),
    sessiz(G.adlar(s), new Map<string, string>()),
  ])
  return { bilet, ucret, yikamaTarife, buyukYikamaTarife, ticariTarife, vardiyam, fisler, adlar, kartSatir }
}

type Acik =
  | null
  | 'tahsil'
  | 'sadece'
  | 'ucretsiz'
  | 'iptal'
  | 'anlasma'
  | 'anlasmaKaldir'
  | 'ucretKaldir'
  | 'geriAl'
  | 'degistir'
  | 'musteri'
  | 'duzelt'
  | 'misafir'
  | 'onTahsil'

/**
 * One ticket. Open: the main app's Tahsilat page (fee, Hizmetler,
 * Bilet + Müşteri, entry fiş, Değiştir, İptal İste; Tahsil Et and Ücretsiz in
 * the bar). Closed: Ödeme topla, Ücretsiz çıkış, Araç çıkmadı and the exit
 * fiş — own shift only (067); the server re-checks every one.
 *
 * `kart` (100, owner 30.11): the same open-ticket page in the sheet a
 * Çözülmemiş card's Çıkış opens — the exit at the CARD's time, a warning
 * card on top, no Giriş fişi and no İptal İste (main app Cikis.tsx `kart`).
 */
export function Bilet({
  s,
  git,
  biletId,
  kart = null,
  kapat,
}: EkranOzellik & {
  biletId: string
  kart?: KartCikisi | null
  /** Closes the sheet; `sonuc` = what the card's list should say. */
  kapat?: (sonuc: { plaka: string; biletId: string; metin: string } | null) => void
}) {
  const y = useYukle(() => yukle(s, biletId, kart), [biletId], 30000)
  // 127: the "Yönetici onayına gider" lines only while Tahsilat onayı is on.
  const onayAcik = useYukle(() => G.onayAcik(s), [], 600000).veri === true
  const [acik, setAcik] = useState<Acik>(null)
  const [mesgul, calistir] = useTekSefer()
  const [hata, setHata] = useState<string | null>(null)
  const [yontem, setYontem] = useState<OdemeYontemi | null>(null)
  const [sebep, setSebep] = useState<UcretsizSebep | null>(null)
  const [metin, setMetin] = useState('')
  const [anlasmaTutar, setAnlasmaTutar] = useState('')
  // Owner 03.12: a new deal opens on Saat (anlasmaFormBaslangic, main app too).
  const [anlasmaSayi, setAnlasmaSayi] = useState('')
  const [anlasmaBirim, setAnlasmaBirim] = useState<AnlasmaBirim>('saat')
  // Değiştir's fee: LOCAL, applied by bilet_kapat at exit with its reason (main app).
  const [override, setOverride] = useState<{ kurus: number; sebep: string } | null>(null)
  const [bas, setBas] = useState<DegistirBaslangic | null>(null)
  const [taslak, setTaslak] = useState<DegistirTaslak>({ plaka: '', girisYerel: '', ucretMetni: '', sebep: '' })
  const [alanHata, setAlanHata] = useState<{ alan: DegistirAlan; metin: string } | null>(null)
  const [musteri, setMusteri] = useState({ arac: '', ad: '', tel: '', not: '' })
  const [telHata, setTelHata] = useState<string | null>(null)
  // 109: "Sabit fiyatlı veya misafir" — the kind and the price typed (TL).
  const [misafirTur, setMisafirTur] = useState<'SABIT' | 'MISAFIR'>('SABIT')
  const [misafirUcret, setMisafirUcret] = useState('')
  // 122 Tahsilat al: the ranges (null = loading), the choice, the typed price.
  const [otListe, setOtListe] = useState<{ dakika: number; etiket: string; kurus: number }[] | null>(null)
  const [otHata, setOtHata] = useState<string | null>(null)
  const [otSecim, setOtSecim] = useState<number | 'OZEL' | null>(null)
  const [otOzel, setOtOzel] = useState('')

  // A panel opened from the bottom bar may be off-screen: bring it into view.
  useEffect(() => {
    const p = acik ? document.querySelector('.panel') : null
    if (p) p.scrollIntoView(true)
  }, [acik])

  // 095 "Çıkışı düzelt": the switches, method and reason; the server prices
  // the new total each time a switch moves (bilet_cikis_duzelt_onizle).
  // 114: also the exit time and a typed fee, priced once typing pauses.
  const [dz, setDz] = useState<DuzeltSecimi>({
    yikama: false,
    buyukYikama: false,
    ticari: false,
    yontem: null,
    sebep: '',
    ucret: '',
    cikis: null,
  })
  const [dzOn, setDzOn] = useState<DuzeltOnizleme | null>(null)
  const [dzOnHata, setDzOnHata] = useState<string | null>(null)
  const [dzOnay, setDzOnay] = useState(false)
  const dzBilet = y.veri ? y.veri.bilet : null
  const dzGirdi = dzBilet ? duzeltmeGirdisi(dzBilet, dz, DUZELT_ARACLARI, new Date()) : null
  const dzUcret = dzGirdi && dzGirdi.hata === null ? dzGirdi.ucretKurus : null
  const dzCikis = dzGirdi && dzGirdi.hata === null ? dzGirdi.cikisISO : null
  const dzGirdiHata = dzGirdi ? dzGirdi.hata : null
  useEffect(() => {
    if (acik !== 'duzelt') return
    let bitti = false
    setDzOn(null)
    setDzOnHata(null)
    if (dzGirdiHata) return
    const t = window.setTimeout(() => {
      G.cikisDuzeltOnizle(s, biletId, {
        yikama: dz.yikama,
        buyukYikama: dz.buyukYikama,
        ticari: dz.ticari,
        ucretKurus: dzUcret,
        cikisISO: dzCikis,
      }).then(
        (r) => {
          if (!bitti) setDzOn(r)
        },
        (e: Error) => {
          if (!bitti) setDzOnHata(e.message)
        },
      )
    }, 400)
    return () => {
      bitti = true
      window.clearTimeout(t)
    }
  }, [acik, dz.yikama, dz.buyukYikama, dz.ticari, dzUcret, dzCikis, dzGirdiHata])

  const geri = <Geri metin="Gişe" onBas={() => git({ ekran: 'gise' })} />
  // A function, not a component: a component made here would remount the
  // page (and its inputs) on every render.
  const kabuk = (baslik: string, icerik: ComponentChildren) =>
    kart ? (
      <AltSayfa baslik="Çıkış" kapat={() => kapat && kapat(null)}>
        {icerik}
      </AltSayfa>
    ) : (
      <Ekran baslik={baslik} ust={geri}>
        {icerik}
      </Ekran>
    )
  if (!y.veri) {
    return kabuk(
      'Bilet',
      <>
        <Hata metin={y.hata} />
        {y.hata ? <Dugme metin="Tekrar dene" onBas={y.yenile} ikincil /> : <Bilgi metin="Yükleniyor…" />}
      </>,
    )
  }
  const { bilet: b, ucret, yikamaTarife, buyukYikamaTarife, ticariTarife, vardiyam, fisler, adlar, kartSatir } = y.veri
  const kartUyari = kartSatir
    ? kartCikisUyarisi(kartSatir, {
        saat: formatSaat,
        tam: formatTam,
        gunSaat: formatGunSaat,
        gun: (iso) => istanbulGun(new Date(iso)),
        tl: (k) => formatTL(k),
        sure: (g, c) => sureMetni(g, c),
      })
    : null
  // 104: a GIRISTE_ACIK_BILET card's Çıkış also opens the new visit's ticket.
  function yeniNotu(r: BiletKapatSonuc): string | null {
    return kartSatir ? yeniBiletNotu(r.yeni_bilet_id, formatPlaka(b.plaka), kartSatir.cikis_at, formatGunSaat) : null
  }
  const acikBilet = b.durum === 'ACIK'
  const brut = override ? override.kurus : ucret || 0
  const toplam = acikBilet ? (b.abonman_id ? b.yikama_kurus || 0 : Math.max(0, brut - b.indirim_kurus)) : biletBorcu(b)
  // 094: money taken on the entry fiş; only the rest is collected (bilet_kapat / bilet_tahsil).
  const pesin = b.pesin_kurus || 0
  const net = acikBilet ? Math.max(0, toplam - pesin) : kalanBorc(b)
  const odemeGerekli = net > 0

  function ac(a: Acik) {
    setAcik(a)
    setHata(null)
    setYontem(null)
    setSebep(null)
    setMetin('')
  }
  function bitir() {
    ac(null)
    y.yenile()
  }
  function is(f: () => Promise<unknown>, sonra: () => void = bitir) {
    setHata(null)
    calistir(f, sonra, setHata)
  }

  function degistirAc() {
    const ilk = degistirBaslangic(b, b.abonman_id ? null : brut, DEGISTIR_ARACLARI)
    setBas(ilk)
    setTaslak({ plaka: ilk.plaka, girisYerel: ilk.girisYerel, ucretMetni: ilk.ucretMetni || '', sebep: '' })
    setAlanHata(null)
    ac('degistir')
  }
  function degistirKaydet() {
    if (!bas) return
    setHata(null)
    setAlanHata(null)
    const d = degisiklikler(bas, taslak, new Date(), DEGISTIR_ARACLARI)
    if (d.hata !== null) return setAlanHata({ alan: d.alan, metin: d.hata })
    if (d.bos) return ac(null)
    // Plate → time → fee; the fee is local and only after the server steps landed.
    is(async () => {
      if (d.plaka !== null) {
        await G.plakaDuzelt(s, b.id, d.plaka, PLAKA)
        const p = d.plaka
        setBas((x) => (x ? { ...x, plaka: p } : x))
      }
      if (d.girisISO !== null) {
        await G.girisDuzelt(s, b.id, d.girisISO, d.sebep || '')
        const g = taslak.girisYerel
        setBas((x) => (x ? { ...x, girisYerel: g } : x))
      }
      // 112 / 119: the server applies the fee at once (the Yönetici can undo
      // it in Hareketler) — never a local override here.
      if (d.ucretKurus !== null) await G.ucretIste(s, b.id, d.ucretKurus, d.sebep || '')
    })
  }
  const alanHatasi = (a: DegistirAlan) => (alanHata && alanHata.alan === a ? <span class="alan-hata">{alanHata.metin}</span> : null)
  const setT = (yama: Partial<DegistirTaslak>) => {
    setTaslak((t) => ({ ...t, ...yama }))
    setAlanHata(null)
  }

  function duzeltAc() {
    setDz(baslangicDuzeltme(b))
    setDzOnay(false)
    ac('duzelt')
  }

  function musteriAc() {
    setMusteri({ arac: b.arac_bilgi || '', ad: b.musteri_ad || '', tel: b.musteri_tel || '', not: b.notlar || '' })
    setTelHata(null)
    ac('musteri')
  }

  // --- the panels and sheets a button opens -------------------------------------------
  /**
   * 122 Tahsilat al (main app OnTahsilPenceresi): a Giriş fişi range
   * (tariff + the ticket's wash and Büyük araç, priced by the server) or a
   * typed price, then the method. Peşin already paid and points used are
   * taken off. No fiş; the payment waits in Onay.
   */
  function onTahsilAc() {
    ac('onTahsil')
    setOtListe(null)
    setOtHata(null)
    setOtSecim(null)
    setOtOzel('')
    G.onTahsilAraliklari(s, b, {
      fisTahminSecenekleri: FIS_Y.fisTahminSecenekleri,
      kademeAraliklari: FIS_Y.kademeAraliklari,
      sureMetni: FIS_Y.sureMetni,
      parcala: FIS_Y.parcala,
      onTahsilSecenekleri,
      onTahsilOnceden,
    }).then(
      (liste) => setOtListe(liste),
      () => {
        setOtListe([])
        setOtHata('Aralık fiyatları alınamadı.')
      },
    )
  }
  function onTahsilSayfasi() {
    const ozelKurus = parseTLToKurus(otOzel)
    const secili = otSecim !== null && otSecim !== 'OZEL' ? (otListe || []).filter((x) => x.dakika === otSecim)[0] : undefined
    const tutar =
      otSecim === 'OZEL' ? (ozelKurus !== null && ozelKurus > 0 ? ozelKurus : null) : secili ? secili.kurus : null
    // Collected now: the price minus Peşin already paid and points used.
    const onceden = onTahsilOnceden(b)
    const alinan = tutar !== null && tutar > onceden ? tutar - onceden : null
    const satir = (anahtar: number | 'OZEL', etiket: string, kurus: number | null) => (
      <button
        key={anahtar}
        type="button"
        class={otSecim === anahtar ? 'secenek secili' : 'secenek'}
        onClick={() => {
          setOtSecim(anahtar)
          setHata(null)
        }}
      >
        <span>{etiket}</span>
        {kurus !== null && <span class="secenek-fiyat">{formatTL(kurus)}</span>}
      </button>
    )
    return (
      <Onay
        baslik="Tahsilat alınsın mı?"
        onayMetni={alinan !== null ? `${formatTL(alinan)} Tahsil Et` : 'Tahsil Et'}
        hata={hata}
        mesgul={mesgul}
        onayKapali={tutar === null || !yontem}
        onVazgec={() => ac(null)}
        onOnay={() => {
          if (tutar === null || !yontem) return
          if (alinan === null) {
            setHata(`Fiyat ${formatTL(onceden)} üstünde olmalı.`)
            return
          }
          const ozel = otSecim === 'OZEL'
          const yt = yontem
          is(() => G.onTahsil(s, b.id, ozel ? null : (otSecim as number), ozel ? tutar : null, yt))
        }}
      >
        <p class="buyuk-plaka">{formatPlaka(b.plaka)}</p>
        <p>{onayAcik ? 'Bu tutar son ücret olur; Yönetici onayına gider.' : 'Bu tutar son ücret olur.'}</p>
        {(b.pesin_kurus || 0) > 0 && <p>Peşin ödenen {formatTL(b.pesin_kurus || 0)} düşülür.</p>}
        {(b.indirim_kurus || 0) > 0 && <p>Kullanılan puan {formatTL(b.indirim_kurus || 0)} düşülür.</p>}
        <div class="onay-liste">
          <div class="secenekler">
            {(otListe || []).map((x) => satir(x.dakika, x.etiket, x.kurus))}
            {satir('OZEL', 'Özel fiyat', null)}
          </div>
          {otListe === null && <p class="kucuk">Ücret hesaplanıyor…</p>}
          <Hata metin={otHata} />
          {otSecim === 'OZEL' && (
            <Alan
              etiket="Fiyat (₺)"
              inputMode="decimal"
              autoComplete="off"
              value={otOzel}
              onInput={(e) => {
                setOtOzel(e.currentTarget.value)
                setHata(null)
              }}
            />
          )}
          <YontemSecici deger={yontem} sec={setYontem} />
        </div>
      </Onay>
    )
  }
  function tahsilSayfasi(kapali: boolean) {
    return (
      <Onay
        baslik={odemeGerekli ? 'Tahsilat onaylansın mı?' : 'Çıkış kaydedilsin mi?'}
        onayMetni={odemeGerekli ? `${formatTL(net)} Tahsil Et` : pesin ? 'Çıkış Ver' : 'Çıkışı Kaydet'}
        hata={hata}
        mesgul={mesgul}
        onayKapali={odemeGerekli && !yontem}
        onVazgec={() => ac(null)}
        onOnay={() =>
          kapali
            ? is(() => G.biletTahsil(s, b.id, yontem as OdemeYontemi))
            : is(
                () =>
                  kart
                    ? I.kartCikis(s, {
                        istisnaId: kart.istisnaId,
                        biletId: b.id,
                        plaka: kart.plaka,
                        yontem: odemeGerekli ? yontem : null,
                        tahsil: true,
                        elle: override,
                      }).then((r) => I.yeniBiletNotuKoy(yeniNotu(r)))
                    : G.biletKapat(s, b.id, odemeGerekli ? yontem : null, override),
                () => git({ ekran: 'cfis', biletId: b.id }),
              )
        }
      >
        <p class="buyuk-plaka">{formatPlaka(b.plaka)}</p>
        {odemeGerekli ? (
          <>
            <p>
              <b class="koyu">{formatTL(net)}</b>
              {yontem ? ` · ${ODEME_ETIKET[yontem]}` : ''} — {kapali ? 'tahsil edilecek.' : 'tahsil edilip çıkış verilecek.'}
            </p>
            {pesin > 0 && !kapali && <p>Peşin ödenen {formatTL(pesin)} düşüldü.</p>}
            {override && !kapali && <p class="yazi-uyari">Ücret elle değiştirildi.</p>}
            <p>{kapali && onayAcik ? 'Toplanan ödeme Yönetici onayına gider.' : 'Tahsilat sonradan değiştirilemez.'}</p>
            <div style={{ marginTop: '12px' }}>
              <YontemSecici deger={yontem} sec={setYontem} />
            </div>
          </>
        ) : (
          <p>
            {b.abonman_id
              ? 'Abonman — ücretsiz çıkış.'
              : b.misafir_kurus === 0
                ? 'Misafir — ücretsiz çıkış.'
                : pesin
                ? `${pesinEtiketi(b)} (${formatTL(pesin)}) — çıkış verilecek.`
                : 'Ödenecek ücret yok — çıkış verilecek.'}
          </p>
        )}
      </Onay>
    )
  }
  // "Sadece çıkış ver": the car leaves, the fee stays owed (main app's box).
  function sadeceSayfasi() {
    // 104: the card's Çıkış may also open the new visit's ticket.
    let yeni: string | null = null
    return (
      <Onay
        baslik="Ödemesiz çıkış verilsin mi?"
        onayMetni="Sadece çıkış ver"
        hata={hata}
        mesgul={mesgul}
        onVazgec={() => ac(null)}
        onOnay={() =>
          is(
            () =>
              kart
                ? I.kartCikis(s, { istisnaId: kart.istisnaId, biletId: b.id, plaka: kart.plaka, yontem: null, tahsil: false }).then(
                    (r) => {
                      yeni = yeniNotu(r)
                    },
                  )
                : G.biletKapat(s, b.id, null, null, false),
            () => {
              // The sheet closes and the list says it; the ticket page shows the debt.
              if (kart && kapat)
                kapat({
                  plaka: b.plaka,
                  biletId: b.id,
                  metin: `ödemesiz çıkış · ${formatTL(net)} borç kaldı` + (yeni ? `. ${yeni}` : ''),
                })
              else bitir()
            },
          )
        }
      >
        <p class="buyuk-plaka">{formatPlaka(b.plaka)}</p>
        <p>
          <b class="koyu">{formatTL(net)}</b> borç kalır.
        </p>
        {kartSatir && <p>Çıkış: {formatGunSaat(kartSatir.cikis_at)}</p>}
      </Onay>
    )
  }
  function ucretsizPaneli() {
    return (
      <div class="panel">
        <p class="panel-baslik">Ücretsiz çıkış</p>
        <p class="alan-etiket">Sebep</p>
        <div class="cipler">
          {UCRETSIZ_SEBEPLER.map((x) => (
            <button key={x.value} type="button" class={sebep === x.value ? 'cip secili' : 'cip'} onClick={() => setSebep(x.value)}>
              {x.label}
            </button>
          ))}
        </div>
        <Alan etiket="Not" value={metin} maxLength={200} onInput={(e) => setMetin(e.currentTarget.value)} />
        <p class="bilgi">Ücret sıfırlanır; Yönetici bilgilendirilir.</p>
        <Hata metin={hata} />
        <Dugme
          metin="Ücretsiz çıkış ver"
          mesgul={mesgul}
          buyuk
          onBas={() => {
            const h = ucretsizHatasi(sebep, metin)
            if (h) return setHata(h)
            is(
              () =>
                kart && acikBilet
                  ? I.kartCikis(s, {
                      istisnaId: kart.istisnaId,
                      biletId: b.id,
                      plaka: kart.plaka,
                      yontem: null,
                      tahsil: false,
                      ucretsiz: { sebep: sebep as UcretsizSebep, not: metin },
                    }).then((r) => I.yeniBiletNotuKoy(yeniNotu(r)))
                  : G.ucretsizCikis(s, b.id, sebep as UcretsizSebep, metin),
              acikBilet ? () => git({ ekran: 'cfis', biletId: b.id }) : bitir,
            )
          }}
        />
        <Dugme metin="Vazgeç" ikincil onBas={() => ac(null)} />
      </div>
    )
  }
  function duzeltPaneli() {
    const paraVar = (dzOn ? dzOn.cikista_yeni : 0) > 0
    const girdi = duzeltmeGirdisi(b, dz, DUZELT_ARACLARI, new Date())
    const eksik = girdi.hata || (dzOnHata ? null : duzeltmeEksigi(b, dz, dzOn, girdi))
    // 113: one wash at a time — normal or büyük.
    const biletBuyuk = b.yikama_kurus != null && Boolean(b.yikama_buyuk)
    const yVar = yikamaTarife !== null || (b.yikama_kurus != null && !biletBuyuk)
    const bVar = buyukYikamaTarife !== null || biletBuyuk
    const yFiyat = b.yikama_kurus != null && !biletBuyuk ? b.yikama_kurus : yikamaTarife
    const bFiyat = biletBuyuk ? b.yikama_kurus : buyukYikamaTarife
    const tVar = ticariSecilebilir(b) && (ticariTarife !== null || b.ticari_kurus != null)
    const yaz = (x: Partial<DuzeltSecimi>) => {
      setHata(null)
      setDz((o) => ({ ...o, ...x }))
    }
    if (dzOnay && dzOn) {
      return (
        <Onay
          baslik="Çıkış düzeltilsin mi?"
          onayMetni="Düzelt"
          hata={hata}
          mesgul={mesgul}
          onVazgec={() => {
            setHata(null)
            setDzOnay(false)
          }}
          onOnay={() => {
            if (girdi.hata !== null) return
            const g = { ucretKurus: girdi.ucretKurus, cikisISO: girdi.cikisISO }
            // 119: applies at once for everyone — then the exit fiş, as before.
            is(
              () => G.cikisDuzelt(s, b.id, { ...dz, yontem: paraVar ? dz.yontem : null }, g),
              () => git({ ekran: 'cfis', biletId: b.id }),
            )
          }}
        >
          <p class="buyuk-plaka">{formatPlaka(b.plaka)}</p>
          <p>
            Yeni toplam <b class="koyu">{formatTL(dzOn.ucret_kurus)}</b>
            {paraVar && dz.yontem ? ` · ${ODEME_ETIKET[dz.yontem]}` : ''}
          </p>
          {girdi.hata === null && girdi.cikisISO && <p>Çıkış {formatTam(girdi.cikisISO)}</p>}
          <p>Eski ödeme karşı kayıtla düşer.</p>
        </Onay>
      )
    }
    return (
      <div class="panel">
        <p class="panel-baslik">Çıkışı düzelt</p>
        <p class="bilgi">Hizmet, ödeme, ücret ya da çıkış saati.</p>
        {yVar && (
          <label class="kart anahtar-satir">
            <span class="esnek">
              <b>Oto yıkama</b>
              {yFiyat ? <span class="kucuk-not">{formatTL(yFiyat)}</span> : null}
            </span>
            <input
              type="checkbox"
              class="anahtar-kutu"
              checked={dz.yikama && !dz.buyukYikama}
              onChange={(e) => yaz({ yikama: e.currentTarget.checked, buyukYikama: false })}
            />
          </label>
        )}
        {bVar && (
          <label class="kart anahtar-satir">
            <span class="esnek">
              <b>Büyük oto yıkama</b>
              {bFiyat ? <span class="kucuk-not">{formatTL(bFiyat)}</span> : null}
            </span>
            <input
              type="checkbox"
              class="anahtar-kutu"
              checked={dz.yikama && dz.buyukYikama}
              onChange={(e) => yaz({ yikama: e.currentTarget.checked, buyukYikama: e.currentTarget.checked })}
            />
          </label>
        )}
        {tVar && (
          <label class="kart anahtar-satir">
            <span class="esnek">
              <b>Büyük araç</b>
              {b.ticari_kurus || ticariTarife ? <span class="kucuk-not">{formatTL((b.ticari_kurus || ticariTarife) as number)}</span> : null}
            </span>
            <input type="checkbox" class="anahtar-kutu" checked={dz.ticari} onChange={(e) => yaz({ ticari: e.currentTarget.checked })} />
          </label>
        )}
        {paraVar && <YontemSecici deger={dz.yontem} sec={(yontem) => yaz({ yontem })} />}
        {b.cikis_at && (
          <label class="alan">
            <span class="alan-etiket">Çıkış saati</span>
            <input
              class="alan-girdi"
              type="datetime-local"
              value={dz.cikis !== null ? dz.cikis : istanbulYerel(b.cikis_at)}
              onInput={(e) => yaz({ cikis: e.currentTarget.value })}
            />
            <span class="alan-ipucu">İstanbul saati. Değişirse ücret yeniden hesaplanır.</span>
          </label>
        )}
        <label class="alan">
          <span class="alan-etiket">Ücret (₺)</span>
          <input
            class="alan-girdi"
            inputMode="decimal"
            placeholder={formatTL(b.ucret_kurus)}
            value={dz.ucret}
            onInput={(e) => yaz({ ucret: e.currentTarget.value })}
          />
          <span class="alan-ipucu">Boş bırakılırsa hesaplanır.</span>
        </label>
        <Alan
          etiket="Sebep"
          value={dz.sebep}
          maxLength={200}
          placeholder="Kartla ödedi, fişe nakit yazıldı"
          onInput={(e) => yaz({ sebep: e.currentTarget.value })}
        />
        {dzOn && !dzOnHata && (
          <Kart>
            {duzeltmeOzeti(b, dzOn, formatTL).map((r) => (
              <Satir key={r.etiket} k={r.etiket} v={r.deger} />
            ))}
            {pesin ? <p class="kucuk">Peşin ödeme ({formatTL(pesin)}) bilette kalır.</p> : null}
          </Kart>
        )}
        <Hata metin={dzOnHata || hata} />
        {eksik && eksik !== 'Tutar hesaplanıyor.' && !hata && <p class="kucuk">{eksik}</p>}
        <Dugme
          metin="Düzelt"
          buyuk
          devreDisi={Boolean(eksik) || Boolean(dzOnHata) || !dzOn}
          onBas={() => {
            setHata(null)
            setDzOnay(true)
          }}
        />
        <Dugme metin="Vazgeç" ikincil onBas={() => ac(null)} />
      </div>
    )
  }
  function metinPaneli(baslik: string, etiket: string, aciklama: string, dugme: string, f: () => Promise<unknown>) {
    return (
      <div class="panel">
        <p class="panel-baslik">{baslik}</p>
        <Alan etiket={etiket} value={metin} maxLength={200} onInput={(e) => setMetin(e.currentTarget.value)} />
        <p class="bilgi">{aciklama}</p>
        <Hata metin={hata} />
        <Dugme metin={dugme} mesgul={mesgul} buyuk onBas={() => is(f)} />
        <Dugme metin="Vazgeç" ikincil onBas={() => ac(null)} />
      </div>
    )
  }
  // 109 (owner 02.12): Sabit fiyatlı = price + reason, Misafir = reason; the
  // request waits for the Yönetici in Sorunlu olaylar (main app MisafirIstegi).
  function misafirPaneli() {
    return (
      <div class="panel">
        <p class="panel-baslik">Sabit fiyatlı veya misafir</p>
        <div class="cipler">
          <button type="button" class={misafirTur === 'SABIT' ? 'cip secili' : 'cip'} onClick={() => setMisafirTur('SABIT')}>
            Sabit fiyatlı
          </button>
          <button type="button" class={misafirTur === 'MISAFIR' ? 'cip secili' : 'cip'} onClick={() => setMisafirTur('MISAFIR')}>
            Misafir
          </button>
        </div>
        {misafirTur === 'SABIT' && (
          <Alan etiket="Ücret (TL)" inputMode="decimal" value={misafirUcret} onInput={(e) => setMisafirUcret(e.currentTarget.value)} />
        )}
        <Alan etiket="Sebep" value={metin} maxLength={200} onInput={(e) => setMetin(e.currentTarget.value)} />
        <p class="bilgi">Onaylanana kadar tam ücret geçerli.</p>
        <Hata metin={hata} />
        <Dugme
          metin="Onaya gönder"
          mesgul={mesgul}
          buyuk
          onBas={() => {
            let kurus = 0
            if (misafirTur === 'SABIT') {
              const k = parseTLToKurus(misafirUcret)
              if (k === null || k <= 0) return setHata('Ücret yazın.')
              kurus = k
            }
            if (!metin.trim()) return setHata('Sebep yazın.')
            is(() => G.misafirIste(s, b.id, kurus, metin))
          }}
        />
        <Dugme metin="Vazgeç" ikincil onBas={() => ac(null)} />
      </div>
    )
  }
  function degistirPaneli() {
    return (
      <div class="panel">
        <p class="panel-baslik">Bileti değiştir</p>
        <label class="alan">
          <span class="alan-etiket">Plaka</span>
          <input
            class="alan-girdi plaka-girdi"
            value={taslak.plaka}
            placeholder="Plakayı yazın"
            maxLength={15}
            autoCapitalize="characters"
            autoComplete="off"
            spellcheck={false}
            onInput={(e) => setT({ plaka: normalizePlaka(e.currentTarget.value) })}
          />
          {alanHatasi('plaka')}
        </label>
        <PlakaNotu plaka={taslak.plaka} />
        <label class="alan">
          <span class="alan-etiket">Giriş tarihi ve saati</span>
          <input
            class="alan-girdi"
            type="datetime-local"
            value={taslak.girisYerel}
            onInput={(e) => setT({ girisYerel: e.currentTarget.value })}
          />
          {alanHatasi('giris') || <span class="alan-ipucu">İstanbul saati. Değişirse ücret yeniden hesaplanır.</span>}
        </label>
        {bas && bas.ucretKurus !== null && (
          <label class="alan">
            <span class="alan-etiket">Ücret (₺)</span>
            <input
              class="alan-girdi"
              inputMode="decimal"
              value={taslak.ucretMetni}
              onInput={(e) => setT({ ucretMetni: e.currentTarget.value })}
            />
            {alanHatasi('ucret') || (
              <span class="alan-ipucu">
                Hesaplanan ücret {formatTL(ucret || 0)}.
                {b.indirim_kurus > 0 ? ` Kullanılan puan (−${formatTL(b.indirim_kurus)}) bundan ayrıca düşülür.` : ''}
              </span>
            )}
          </label>
        )}
        <label class="alan">
          <span class="alan-etiket">Sebep</span>
          <input
            class="alan-girdi"
            value={taslak.sebep}
            maxLength={200}
            placeholder="Örn. kamera geç okudu, müşteri itirazı"
            onInput={(e) => setT({ sebep: e.currentTarget.value })}
          />
          {alanHatasi('sebep') || <span class="alan-ipucu">Saat ya da ücret değişirse zorunlu — Yöneticiye gider.</span>}
        </label>
        <Hata metin={hata} />
        <Dugme metin="Kaydet" mesgul={mesgul} buyuk onBas={degistirKaydet} />
        <Dugme metin="Vazgeç" ikincil onBas={() => ac(null)} />
      </div>
    )
  }
  function musteriPaneli() {
    return (
      <div class="panel">
        <p class="panel-baslik">Müşteri bilgileri</p>
        <MusteriAlanlari
          deger={musteri}
          set={(m) => {
            setMusteri((x) => ({ ...x, ...m }))
            setTelHata(null)
          }}
          telHata={telHata}
        />
        <Hata metin={hata} />
        <Dugme
          metin="Kaydet"
          mesgul={mesgul}
          buyuk
          onBas={() => {
            if (!telGonderilebilir(musteri.tel)) return setTelHata('10 hane girin ya da alanı boş bırakın.')
            is(() => G.musteriGuncelle(s, b.id, musteri, normalizeTel))
          }}
        />
        <Dugme metin="Vazgeç" ikincil onBas={() => ac(null)} />
      </div>
    )
  }

  // The main app's BiletDetayKarti: the facts, who, then Müşteri (✎ while inside).
  function biletKarti() {
    const ucretsiz = ucretsizEtiket(b.ucretsiz_sebep)
    const bos = !b.arac_bilgi && !b.musteri_ad && !b.musteri_tel && !b.notlar
    return (
      <Kart>
        <p class="kart-baslik">BİLET</p>
        <Satir k="Giriş" v={formatTam(b.giris_at)} />
        {b.cikis_at && <Satir k="Çıkış" v={formatTam(b.cikis_at)} />}
        {b.ucret_kurus > 0 && <Satir k="Ücret" v={formatTL(b.ucret_kurus)} />}
        {!acikBilet && b.yikama_kurus ? <Satir k="Oto yıkama" v={formatTL(b.yikama_kurus)} /> : null}
        {!acikBilet && ticariUygulanan(b) ? <Satir k="Büyük araç" v={formatTL(ticariUygulanan(b))} /> : null}
        {b.odeme_yontemi && <Satir k="Ödeme" v={<OdemeCip yontem={b.odeme_yontemi} etiket={ODEME_ETIKET[b.odeme_yontemi]} />} />}
        {/* 094: paid on the entry fiş (the car may still be inside). */}
        {pesin ? <Satir k={b.on_tahsil ? 'Tahsilat alındı' : 'Peşin ödeme'} v={`${formatTL(pesin)}${b.pesin_yontem ? ` · ${ODEME_ETIKET[b.pesin_yontem]}` : ''}`} /> : null}
        {yapanGoster(b.giris_by, b.giris_kaynak) && <Satir k="Girişi yapan" v={<Yapan id={b.giris_by} kaynak={b.giris_kaynak} adlar={adlar} />} />}
        {b.cikis_at && yapanGoster(b.cikis_by, b.cikis_kaynak) && <Satir k="Çıkışı yapan" v={<Yapan id={b.cikis_by} kaynak={b.cikis_kaynak} adlar={adlar} />} />}
        {ucretsiz && <Satir k="Ücretsiz çıkış" v={`${ucretsiz}${b.ucretsiz_not ? ' — ' + b.ucretsiz_not : ''}`} />}
        {b.gecikmeli_kayit && b.kaynak_zaman && (
          <Satir k="Kameradan gelme" v={`${formatGoreceli(b.kaynak_zaman)} olayı, sonradan işlendi`} />
        )}
        {b.abonman_id && <Satir k="Abonman" v="Ücretsiz giriş" />}
        {/* 097: the guest's fixed price, locked at entry (02.12: Misafir or
            Sabit ücretli, by that price). */}
        {b.misafir_kurus != null && (
          <Satir
            k={b.misafir_kurus === 0 ? 'Misafir' : 'Sabit ücretli'}
            v={b.misafir_kurus === 0 ? 'Ücret alınmaz' : formatTL(b.misafir_kurus)}
          />
        )}
        {b.kayip_bilet && <Satir k="Kayıp bilet" v="Evet" />}
        <div class="kart-ayrac" />
        <div class="satir-ust bolum-kalem">
          <p class="kart-baslik esnek">MÜŞTERİ</p>
          {acikBilet && (
            <button
              type="button"
              class="kalem"
              aria-label="Müşteri bilgilerini düzenle"
              title="Müşteri bilgilerini düzenle"
              onClick={musteriAc}
            >
              ✎
            </button>
          )}
        </div>
        {bos ? (
          <p class="kucuk" style={{ margin: 0 }}>
            Bilgi eklenmemiş
          </p>
        ) : (
          <>
            {b.musteri_ad && <Satir k="Ad" v={b.musteri_ad} />}
            {b.musteri_tel && (
              <Satir
                k="Telefon"
                v={
                  <a class="tel-bag" href={`tel:+90${b.musteri_tel}`}>
                    {formatTel(b.musteri_tel)}
                  </a>
                }
              />
            )}
            {b.arac_bilgi && <Satir k="Araç" v={b.arac_bilgi} />}
            {b.notlar && <Satir k="Not" v={<span class="satir-not">{b.notlar}</span>} />}
          </>
        )}
      </Kart>
    )
  }
  function fisDugmesi(tur: 'GIRIS' | 'CIKIS') {
    const satir = G.fisSatiri(fisler, tur, formatSaat)
    return (
      <>
        <Dugme
          metin={tur === 'GIRIS' ? 'Giriş fişi yazdır' : 'Çıkış fişi yazdır'}
          ikincil
          onBas={() => git({ ekran: tur === 'GIRIS' ? 'fis' : 'cfis', biletId: b.id })}
        />
        {satir && <p class="fis-satiri">{satir}</p>}
      </>
    )
  }

  // --- closed ticket: the main app's Bilet page --------------------------------------------
  if (!acikBilet) {
    const borc = biletBorcu(b)
    const islem = kapaliBiletIslemYapabilir(b, false, vardiyam)
    // 094: what is still owed — a prepaid ticket can owe its extra time.
    const kalan = kalanBorc(b)
    const borclu = kalan > 0
    const geriAlma = islem ? cikisGeriAlma(b) : null
    // 095: closed, paid, not free, no İptal waiting, own shift (Personel only here).
    const duzeltilebilir = cikisDuzeltilebilir(b, false, vardiyam)
    return kabuk(
      'Bilet',
      <>
        <div class="fotolar">
          <Foto s={s} yol={b.giris_foto} yakin={b.giris_yakin} etiket="Giriş" />
          <Foto s={s} yol={b.cikis_foto} yakin={b.cikis_yakin} etiket="Çıkış" />
        </div>
        <PlakaBasligi
          plaka={formatPlaka(b.plaka)}
          cip={b.durum === 'IPTAL' ? <Cip metin="İptal" ton="tehlike" /> : <Cip metin="Çıktı" ton="basari" />}
        />
        <Ikili
          a={{ k: 'Ücret', v: b.durum === 'IPTAL' ? '—' : formatTL(borc) }}
          b={{ k: 'Süre', v: sureMetni(b.giris_at, sureBitisi(b)) }}
        />
        {b.durum === 'KAPALI' && !islem && (
          <p class="kucuk">
            {borclu ? `${formatTL(kalan)} ödeme alınmadı. ` : ''}Bu bilet başka bir vardiyada kapandı; işlem için Yönetici'ye başvurun.
          </p>
        )}
        {acik === 'tahsil' && tahsilSayfasi(true)}
        {acik === 'ucretsiz' && ucretsizPaneli()}
        {acik === 'geriAl' &&
          (geriAlma === 'KAMERA'
            ? metinPaneli(
                'Araç çıkmadı mı?',
                'Not (isteğe bağlı)',
                `${formatPlaka(b.plaka)} yeniden içeride görünecek.`,
                'Bileti yeniden aç',
                () => G.kameraGeriAc(s, b.id),
              )
            : metinPaneli(
                'Araç çıkmadı mı?',
                'Sebep',
                pesin
                  ? `Çıkışta alınan ödeme ters kayıtla geri alınır. Peşin ödeme (${formatTL(pesin)}) bilette kalır.`
                  : 'Alınan ödeme ters kayıtla geri alınır.',
                'Bileti yeniden aç',
                () => G.cikisGeriAl(s, b.id, metin),
              ))}
        {acik === 'duzelt' && duzeltPaneli()}
        {borclu && islem && (acik === null || acik === 'tahsil') && (
          <Kart>
            <p class="kart-baslik" style={{ color: 'var(--warn)' }}>
              ÖDEME TOPLA
            </p>
            <p class="kucuk">
              {b.cikis_kaynak === 'KAMERA' ? 'Kamera aracın çıkışını gördü. ' : 'Araç borçlu çıktı. '}
              <strong>{formatTL(kalan)}</strong> ödeme bekliyor.
            </p>
            {acik === null && <Hata metin={hata} />}
            <Dugme
              metin={`${formatTL(kalan)} Ödeme topla`}
              buyuk
              onBas={() => ac('tahsil')}
            />
            {!pesin && sonradanUcretsizMi(b, borc) && <Dugme metin="Ücretsiz çıkış" ikincil buyuk onBas={() => ac('ucretsiz')} />}
          </Kart>
        )}
        {acik === null && !(borclu && islem) && <Hata metin={hata} />}
        {acik === null && b.durum === 'KAPALI' && !borclu && fisDugmesi('CIKIS')}
        {biletKarti()}
        {/* Owner 29.11: at the bottom, under the card — beside the fiş button it was easy to tap by mistake. */}
        {/* 095: "Çıkışı düzelt" above it — the main app's order. */}
        {acik === null && (duzeltilebilir || geriAlma) && (
          <div class="alt-bolum">
            {duzeltilebilir && <Dugme metin="Çıkışı düzelt" yumusak onBas={duzeltAc} />}
            {geriAlma && <Dugme metin="Araç çıkmadı" yumusak onBas={() => ac('geriAl')} />}
          </div>
        )}
      </>,
    )
  }

  // --- open ticket: the main app's Tahsilat page -------------------------------------------
  const yikamaVar = !b.abonman_id || yikamaTarife !== null || buyukYikamaTarife !== null || Boolean(b.yikama_kurus)
  // 113: the ticket's wash is normal or büyük; both lock their price into yikama_kurus.
  const buyukYikama = Boolean(b.yikama_kurus) && Boolean(b.yikama_buyuk)
  const normalYikama = Boolean(b.yikama_kurus) && !buyukYikama
  // 093: Ticari araç — never for an abonman, never on top of a deal (owner 29.11).
  // 094: Peşin Ödeme is a deal priced from the tariff — ticari counts there.
  // 097: a guest pays one fixed price — no deal, no ticari, only the wash.
  const misafir = b.misafir_kurus != null
  // 108: the Otopark switch — YOK on Abonman / Misafir (0 ₺) / anlaşma.
  const otoparkD = otoparkDurumu(b)
  const otoparkKapali = otoparkD === 'KAPALI'
  const misafirD = misafirIstegiDurumu(b)
  const ticariVar =
    !b.abonman_id &&
    !misafir &&
    !otoparkKapali &&
    (b.anlasma_kurus == null || b.giris_modu === 'PESIN') &&
    (Boolean(b.ticari_kurus) || ticariTarife !== null)
  const anlasmaSaati = anlasmaSaat(Number(anlasmaSayi) || 0, anlasmaBirim)
  const otopark = ucret === null ? null : otoparkKurus(ucret, b.yikama_kurus, ticariUygulanan(b))
  const panelAcik = acik !== null && acik !== 'tahsil' && acik !== 'onTahsil'
  const iptalBekliyor = Boolean(b.iptal_talebi_at)
  const kartGecersiz = kart !== null && !kartSatir
  const elle = elleUcret(b)
  const anlasmaSuresi =
    b.anlasma_kurus != null && b.anlasma_bitis
      ? Math.round((Date.parse(b.anlasma_bitis) - Date.parse(b.giris_at)) / 3_600_000)
      : null
  function anlasmaAc() {
    const ilk = anlasmaFormBaslangic(anlasmaSuresi)
    setAnlasmaTutar(b.anlasma_kurus ? kurusToInput(b.anlasma_kurus) : '')
    setAnlasmaSayi(ilk.sayi)
    setAnlasmaBirim(ilk.birim)
    ac('anlasma')
  }
  /**
   * 080/111: the main app's deal block — price · length, the bar (green,
   * orange once over), time left and the end; tap to change. Kaldır below
   * it (not on Peşin süre).
   */
  function anlasmaBlogu() {
    if (b.anlasma_kurus == null || !b.anlasma_bitis) return null
    const d = anlasmaDurumu(b.giris_at, b.anlasma_bitis, Date.now())
    return (
      <>
        <button
          type="button"
          class={d.doldu ? 'anlasma-blok doldu' : 'anlasma-blok'}
          onClick={anlasmaAc}
        >
          <span class="anlasma-baslik">
            <b>
              {b.giris_modu === 'PESIN' ? 'Peşin süre' : 'Anlaşma'} {formatTL(b.anlasma_kurus)}
            </b>
            {anlasmaSuresi ? ` · ${anlasmaSureEtiketi(anlasmaSuresi)}` : ''}
          </span>
          <span class="cubuk">
            <span class="cubuk-dolu" style={{ width: `${d.yuzde}%` }} />
          </span>
          <span class="anlasma-kalan">
            {d.doldu
              ? `Süre doldu · ${kalanMetni(d, formatSure)}`
              : `${kalanMetni(d, formatSure)} · ${bitisMetni(b.anlasma_bitis)}’e kadar`}
          </span>
        </button>
        {anlasmaKaldirilabilir(b) && <Dugme metin="Anlaşmayı kaldır" ikincil onBas={() => ac('anlasmaKaldir')} />}
      </>
    )
  }
  function cikisSor(sadece: boolean) {
    if (kartGecersiz) return setHata('Bu kayıttan çıkış artık verilemiyor. Sayfayı kapatıp kartı yeniden açın.')
    // 110 (owner 02.12): no over-time decision — the fee is the full tariff.
    ac(sadece ? 'sadece' : 'tahsil')
  }
  return kabuk(
    'Tahsilat',
    <>
      {/* 100: the one thing the sheet adds — the exit at the card's time. */}
      {kart && (
        <Kart ton="uyari">
          <div class="kart-cikis-uyari">
            {kartUyari ? (
              <>
                <p class="baslik">{kartUyari.baslik}</p>
                <p>Çözülmemiş kayıttaki saat.</p>
                <p>
                  <b>{kartUyari.aralik}</b>
                </p>
                <p>
                  {kartUyari.sure} · <b>{kartUyari.ucret}</b>
                </p>
              </>
            ) : (
              <p>Bu kayıttan çıkış artık verilemiyor. Sayfayı kapatıp kartı yeniden açın.</p>
            )}
          </div>
        </Kart>
      )}
      <Foto s={s} yol={b.giris_foto} yakin={b.giris_yakin} etiket="Giriş" />
      <PlakaBasligi plaka={formatPlaka(b.plaka)} cip={<Cip metin="İçeride" ton="marka" />} />
      {iptalBekliyor && (
        <Kart ton="uyari">
          <p>İptal istendi{b.iptal_talebi_sebep ? `: ${b.iptal_talebi_sebep}` : ''}.</p>
        </Kart>
      )}
      <div class="ucret-panel">
        <p class="tutar">{formatTL(net)}</p>
        <p class="alt">
          {sureMetni(b.giris_at, kartSatir ? kartSatir.cikis_at : null)} · {formatGoreceli(b.giris_at)}
        </p>
        {b.abonman_id && <p class="not">{b.yikama_kurus ? 'Abonman — otopark ücretsiz, oto yıkama alınır' : 'Abonman — ücretsiz çıkış'}</p>}
        {misafir && (
          <p class={`not not-${b.misafir_kurus === 0 ? 'sari' : 'tehlike'}`}>
            {b.misafir_kurus === 0
              ? b.yikama_kurus
                ? 'Misafir — otopark ücretsiz, oto yıkama alınır'
                : 'Misafir — ücretsiz çıkış'
              : `Sabit ücretli — ${formatTL(b.misafir_kurus || 0)}`}
          </p>
        )}
        {/* 094: prepaid on the entry fiş; the amount above is what is left. */}
        {pesin > 0 && (
          <p class="not">
            {pesinEtiketi(b)} · {b.pesin_yontem ? `${ODEME_ETIKET[b.pesin_yontem]} · ` : ''}
            {formatTL(pesin)}
            {net > 0 ? ` · Toplam ${formatTL(toplam)}` : ''}
          </p>
        )}
        {override && (
          <p class="not not-uyari">
            Ücret elle değiştirildi ({formatTL(ucret || 0)} → {formatTL(override.kurus)}). Çıkışta uygulanır, Yönetici bilgilendirilir.
          </p>
        )}
      </div>
      {/* 112: an elle fee is the whole fee, with Kaldır — as on the main
          app's Tahsilat. */}
      {elle && !panelAcik && (
        <Kart ton="marka">
          <p>
            <b>Elle ücret {formatTL(elle.kurus)}</b>
          </p>
          {elle.sebep && <p>{elle.sebep}</p>}
          <Dugme metin="Kaldır" ikincil onBas={() => ac('ucretKaldir')} />
        </Kart>
      )}
      {acik === 'ucretKaldir' && (
        <div class="panel">
          <p class="panel-baslik">Elle ücret kaldırılsın mı?</p>
          <p class="bilgi">Tarife geri gelir.</p>
          <Hata metin={hata} />
          <Dugme metin="Kaldır" mesgul={mesgul} buyuk onBas={() => is(() => G.ucretKaldir(s, b.id))} />
          <Dugme metin="Vazgeç" ikincil onBas={() => ac(null)} />
        </div>
      )}
      {/* 109: right under the amount, as on the main app's Tahsilat. */}
      {!panelAcik && !kart && misafirD === 'ACIK' && (
        <Dugme
          metin="Sabit fiyatlı veya misafir"
          sari
          onBas={() => {
            setMisafirTur('SABIT')
            setMisafirUcret('')
            ac('misafir')
          }}
        />
      )}
      {!kart && misafirD === 'BEKLIYOR' && (
        <Kart ton="uyari">
          <p>
            <b>
              {(b.misafir_talebi_kurus || 0) > 0
                ? `Sabit fiyatlı ${formatTL(b.misafir_talebi_kurus || 0)} istendi`
                : 'Misafir istendi'}{' '}
              · Onay bekliyor
            </b>
          </p>
          {b.misafir_talebi_sebep && <p>{b.misafir_talebi_sebep}</p>}
          <Dugme metin="İsteği geri al" ikincil mesgul={mesgul} onBas={() => is(() => G.misafirGeriAl(s, b.id))} />
        </Kart>
      )}
      {acik === 'misafir' && misafirPaneli()}
      {/* Owner 29.11: the entry fiş right under the amount. */}
      {/* 122: Tahsilat al prints no fiş, and a Giriş fişi would reprice it. */}
      {!panelAcik && !kart && !b.on_tahsil && fisDugmesi('GIRIS')}

      {acik === 'tahsil' && tahsilSayfasi(false)}
      {acik === 'sadece' && sadeceSayfasi()}
      {acik === 'onTahsil' && onTahsilSayfasi()}
      {acik === 'ucretsiz' && ucretsizPaneli()}
      {acik === 'iptal' &&
        metinPaneli('İptal İste', 'İptal sebebi', 'Yönetici onayına gönderilir.', 'İsteği gönder', () => G.iptalIste(s, b.id, metin))}
      {acik === 'degistir' && degistirPaneli()}
      {acik === 'musteri' && musteriPaneli()}
      {acik === 'anlasma' && (
        <div class="panel">
          <p class="panel-baslik">Anlaşmalı fiyat</p>
          <Alan etiket="Tutar (₺)" inputMode="decimal" value={anlasmaTutar} onInput={(e) => setAnlasmaTutar(e.currentTarget.value)} />
          <Alan
            etiket="Süre"
            inputMode="numeric"
            value={anlasmaSayi}
            onInput={(e) => setAnlasmaSayi(e.currentTarget.value.replace(/\D/g, ''))}
          />
          <div class="cipler">
            <button type="button" class={anlasmaBirim === 'saat' ? 'cip secili' : 'cip'} onClick={() => setAnlasmaBirim('saat')}>
              Saat
            </button>
            <button type="button" class={anlasmaBirim === 'gun' ? 'cip secili' : 'cip'} onClick={() => setAnlasmaBirim('gun')}>
              Gün
            </button>
          </div>
          {anlasmaSaatGecerli(anlasmaSaati) && (
            <p class="bilgi">Girişten sayılır · Bitiş: {bitisMetni(new Date(Date.parse(b.giris_at) + anlasmaSaati * 3_600_000))}</p>
          )}
          <Hata metin={hata} />
          <Dugme
            metin="Kaydet"
            mesgul={mesgul}
            buyuk
            onBas={() => {
              const k = parseTLToKurus(anlasmaTutar)
              if (k === null || k <= 0) return setHata('Tutarı yazın.')
              if (!anlasmaSaatGecerli(anlasmaSaati)) return setHata('Süreyi kontrol edin.')
              setOverride(null)
              is(() => G.anlasma(s, b.id, k, anlasmaSaati))
            }}
          />
          <Dugme metin="Vazgeç" ikincil onBas={() => ac(null)} />
        </div>
      )}
      {acik === 'anlasmaKaldir' && (
        <div class="panel">
          <p class="panel-baslik">Anlaşma kaldırılsın mı?</p>
          <p class="bilgi">Tarife geri gelir.</p>
          <Hata metin={hata} />
          <Dugme metin="Kaldır" mesgul={mesgul} buyuk onBas={() => is(() => G.anlasmaKaldir(s, b.id))} />
          <Dugme metin="Vazgeç" ikincil onBas={() => ac(null)} />
        </div>
      )}

      {/* 122: not once Tahsilat al was taken (Çıkışı düzelt after the exit). */}
      {!panelAcik && yikamaVar && hizmetDegisir(b) && (
        <Kart>
          <p class="kart-baslik">HİZMETLER</p>
          {/* 02.12 (owner): Anlaşmalı fiyat first, as in the main app. 108: none
              while the parking fee is dropped. */}
          {!b.abonman_id &&
            !misafir &&
            !otoparkKapali &&
            (b.anlasma_kurus != null ? (
              anlasmaBlogu()
            ) : (
              <button type="button" class="anahtar" onClick={anlasmaAc}>
                <span>Anlaşmalı fiyat</span>
                <strong>Ekle</strong>
              </button>
            ))}
          {/* 108 (owner 02.12): Otopark is a switch on Normal and Sabit ücretli
              tickets; it turns off only while a wash is on. 119: off applies
              at once; the Yönetici can undo it in Sorunlu olaylar. */}
          {b.anlasma_kurus == null && otoparkD !== 'YOK' && (
            <>
              <HizmetAnahtari
                ad="Otopark"
                acik={otoparkD === 'ACIK' || otoparkD === 'KILITLI'}
                deger={
                  otoparkKapali
                    ? 'Ücretsiz'
                    : misafir
                      ? formatTL(b.misafir_kurus || 0)
                      : otopark === null
                        ? '—'
                        : formatTL(otopark)
                }
                devreDisi={mesgul || otoparkD === 'KILITLI'}
                onBas={() => {
                  setOverride(null)
                  is(() => G.otopark(s, b.id, otoparkD !== 'ACIK'))
                }}
              />
              {otoparkD === 'KILITLI' && <p class="kucuk hizmet-not">Oto yıkama ekleyince kaldırılabilir.</p>}
            </>
          )}
          {b.anlasma_kurus == null && otoparkD === 'YOK' && (
            <Satir
              k="Otopark"
              v={
                b.abonman_id
                  ? 'Ücretsiz (abonman)'
                  : b.misafir_kurus === 0
                    ? 'Ücretsiz (misafir)'
                    : misafir
                      ? `${formatTL(b.misafir_kurus || 0)} (sabit ücretli)`
                      : otopark === null
                        ? '—'
                        : formatTL(otopark)
              }
            />
          )}
          {/* 02.12 (owner): on/off switches like the main app's, not text rows. */}
          <HizmetAnahtari
            ad="Oto yıkama"
            acik={normalYikama}
            deger={normalYikama ? `+${formatTL(b.yikama_kurus as number)}` : yikamaTarife ? `+${formatTL(yikamaTarife)}` : null}
            devreDisi={mesgul}
            onBas={() => {
              // A hand-set fee was for the old total; the wash must not leave it in place.
              setOverride(null)
              is(() => G.yikama(s, b.id, !normalYikama))
            }}
          />
          {/* 113 (owner 03.12): one wash at a time — turning one on turns the other off. */}
          {(buyukYikama || buyukYikamaTarife !== null) && (
            <HizmetAnahtari
              ad="Büyük oto yıkama"
              acik={buyukYikama}
              deger={buyukYikama ? `+${formatTL(b.yikama_kurus as number)}` : buyukYikamaTarife ? `+${formatTL(buyukYikamaTarife)}` : null}
              devreDisi={mesgul}
              onBas={() => {
                setOverride(null)
                is(() => G.buyukYikama(s, b.id, !buyukYikama))
              }}
            />
          )}
          {ticariVar && (
            <HizmetAnahtari
              ad="Büyük araç"
              acik={Boolean(b.ticari_kurus)}
              deger={b.ticari_kurus ? `+${formatTL(b.ticari_kurus)}` : ticariTarife ? `+${formatTL(ticariTarife)}` : null}
              devreDisi={mesgul}
              onBas={() => {
                setOverride(null)
                is(() => G.ticari(s, b.id, !b.ticari_kurus))
              }}
            />
          )}
        </Kart>
      )}

      {!panelAcik && (
        <>
          {biletKarti()}
          <Dugme metin="Değiştir" yumusak devreDisi={!b.abonman_id && ucret === null && !override} onBas={degistirAc} />
          {!kart && (
            <div class="iptal-bolumu">
              <button type="button" class="dugme dugme-tehlike" disabled={iptalBekliyor} onClick={() => ac('iptal')}>
                {iptalBekliyor ? 'İptal onayı bekliyor' : 'İptal İste'}
              </button>
            </div>
          )}
          {acik === null && <Hata metin={hata} />}
          <AltBar>
            <Dugme
              metin={odemeGerekli ? `${formatTL(net)} Tahsil Et ve Çıkış Ver` : pesin ? 'Çıkış Ver' : 'Çıkışı Kaydet'}
              buyuk
              simge={<SimgeCikis boyut={24} />}
              devreDisi={kartGecersiz}
              onBas={() => cikisSor(false)}
            />
            {/* 122 (owner 05.12): right under it, as in the main app. */}
            {!kart && override === null && onTahsilOlur(b) && (
              <Dugme metin="Tahsilat al" ikincil simge={<SimgeKasa boyut={20} />} devreDisi={mesgul} onBas={onTahsilAc} />
            )}
            {/* "Sadece çıkış ver" (027; back, owner 30.11) and "Ücretsiz" (065), side by side. */}
            {/* 094: a prepaid fee cannot be waived (bilet_kapat / the guard refuse it). */}
            {odemeGerekli && (
              <div class="dugme-cifti">
                <Dugme metin="Sadece çıkış ver" ikincil simge={<SimgeAraba boyut={18} />} devreDisi={kartGecersiz} onBas={() => cikisSor(true)} />
                {!pesin && (
                  <Dugme
                    metin="Ücretsiz"
                    ikincil
                    simge={<SimgeEtiket boyut={18} />}
                    devreDisi={kartGecersiz}
                    onBas={() => (b.indirim_kurus > 0 ? setHata('Önce kullanılan puanı geri alın.') : ac('ucretsiz'))}
                  />
                )}
              </div>
            )}
          </AltBar>
        </>
      )}
    </>,
  )
}

/**
 * 02.12 (owner): the main app's HizmetAnahtari on Chrome 56 — switch first,
 * then the label (and a chip), then the price. The whole row is the target.
 */
function HizmetAnahtari(p: {
  ad: string
  acik: boolean
  deger: string | null
  rozet?: ComponentChildren
  devreDisi?: boolean
  onBas: () => void
}) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={p.acik}
      class={p.acik ? 'hizmet-anahtar acik' : 'hizmet-anahtar'}
      disabled={p.devreDisi}
      onClick={p.onBas}
    >
      <span class="dugmecik" aria-hidden="true" />
      <span class="ad">
        <b>{p.ad}</b>
        {/* A space, so the chip can wrap under the label. */}
        {p.rozet ? ' ' : null}
        {p.rozet}
      </span>
      {p.deger ? <span class="deger">{p.deger}</span> : null}
    </button>
  )
}
