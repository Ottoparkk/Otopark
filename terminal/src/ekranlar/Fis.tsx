import { useEffect, useState } from 'preact/hooks'
import { cikisFisi, girisFisi, sureMetni, type FisSatiri } from '../../../src/features/fis/fisIcerik'
import { fisTahminSecenekleri, parcala } from '../../../src/features/fis/fisSecenek'
import {
  MOD_ADI,
  ayarFarki,
  ayniAyar,
  baslangicSecimi,
  fisAyari,
  onizlemeBileti,
  pesinDegisir,
  rpcGirdisi,
  secimEksigi,
  yikamaTuruCagrisi,
  type GirisSecimi,
} from '../../../src/features/fis/girisModu'
import { anlasmaFormBaslangic, anlasmaSaat, type AnlasmaBirim } from '../../../src/features/gise/anlasma'
import { kademeAraliklari } from '../../../src/features/finans/kademe'
import { formatTL, formatTLFis, kurusToInput, parseTLToKurus } from '../../../src/lib/money'
import { formatSaat, formatTam } from '../../../src/lib/dates'
import { ucretsizEtiket } from '../../../src/lib/ucretsiz'
import { formatPlaka } from '../../../src/lib/plaka'
import { ODEME_ETIKET, type GirisModu } from '../../../src/lib/types'
import { Alan, AltBar, Bilgi, Dugme, Ekran, Hata, Iskelet, Onay, useYukle, YontemSecici } from '../parcalar'
import { onayAcik as onayAcikOku } from '../giseIslem'
import { cikisFisiBas, fisVerisi, girisFisiBas, girisFisiYalin, type FisVerisi, type FisYardimcilari } from '../fisIslem'
import { qrKodu } from '../../../src/features/fis/qrKod'
import { FisQr, qrCiziciYukle } from '../fisQr'
import { uyariAl } from './Giris'
import { yeniBiletNotuAl } from '../istisnaIslem'
import type { EkranOzellik } from '../main'

/** Also used by Bilet's Tahsilat al (122) to load the same ranges. */
export const Y: FisYardimcilari = {
  fis: { tl: formatTLFis, saat: formatSaat, tam: formatTam, ucretsizEtiket, plaka: formatPlaka },
  girisFisi,
  cikisFisi,
  sureMetni,
  fisTahminSecenekleri,
  parcala,
  kademeAraliklari,
  rpcGirdisi,
  yikamaTuruCagrisi,
  qrKodu,
}

const MODLAR: { mod: GirisModu; ad: string }[] = [
  { mod: 'BELIRSIZ', ad: MOD_ADI.BELIRSIZ },
  { mod: 'PESIN', ad: 'Peşin' },
  { mod: 'ANLASMALI', ad: MOD_ADI.ANLASMALI },
]

interface AnlasmaMetni {
  fiyat: string
  sayi: string
  birim: AnlasmaBirim
}

// A new deal opens on Saat; a saved one in its own unit (owner 03.12, 10.12).
function anlasmaMetniOf(s: GirisSecimi): AnlasmaMetni {
  return {
    fiyat: s.anlasmaKurus ? kurusToInput(s.anlasmaKurus) : '',
    ...anlasmaFormBaslangic(s.anlasmaSaat),
  }
}

type OnaySoru = 'ayni' | 'farkli' | 'pesin'

/** The fiş's lines; the same markup is the preview and the paper. */
function FisKagidi({ satirlar }: { satirlar: FisSatiri[] }) {
  return (
    <div class="fis-kagit">
      {satirlar.map((s, i) => {
        switch (s.t) {
          case 'baslik':
            return <p key={i} class="fis-baslik">{s.metin}</p>
          case 'alt':
            return <p key={i} class="fis-alt">{s.metin}</p>
          case 'buyuk':
            return <p key={i} class="fis-buyuk">{s.metin}</p>
          case 'satir':
            return (
              <p key={i} class={s.kalin ? 'fis-satir fis-kalin' : 'fis-satir'}>
                <span>{s.sol}</span>
                <span class="fis-sag">{s.sag}</span>
              </p>
            )
          case 'cizgi':
            return <hr key={i} class="fis-cizgi" />
          case 'not':
            return <p key={i} class="fis-not">{s.metin}</p>
          case 'qr':
            return <FisQr key={i} veri={s.veri} />
        }
      })}
    </div>
  )
}

/**
 * The entry fiş (spec 2026-11-28; modes 094, owner 29.11) — the main app's
 * FisSayfasi: Belirsiz / Peşin / Anlaşmalı, the wash and ticari switches, the
 * method when money is taken, the live preview. Yazdır asks first when it
 * matters, the server applies the choices, the paper is drawn from the ticket
 * it wrote, then Chrome's print screen opens.
 */
export function Fis({ s, git, biletId, tur = 'GIRIS' }: EkranOzellik & { biletId: string; tur?: 'GIRIS' | 'CIKIS' }) {
  const cikis = tur === 'CIKIS'
  // 104: after a card's exit, the new visit's ticket (GIRISTE_ACIK_BILET).
  const [uyari] = useState(() => (cikis ? yeniBiletNotuAl() : uyariAl()))
  const [veri, setVeri] = useState<FisVerisi | null>(null)
  const [yukHata, setYukHata] = useState<string | null>(null)
  const [secim, setSecim] = useState<GirisSecimi | null>(null)
  const [anlasmaMetin, setAnlasmaMetin] = useState<AnlasmaMetni | null>(null)
  const [soru, setSoru] = useState<OnaySoru | null>(null)
  const onayAcik = useYukle(() => onayAcikOku(s), [], 600000).veri === true // 127
  const [kagit, setKagit] = useState<FisSatiri[] | null>(null)
  const [yazdir, setYazdir] = useState(false)
  const [basildi, setBasildi] = useState(false)
  const [mesgul, setMesgul] = useState(false)
  const [hata, setHata] = useState<string | null>(null)

  function yukle() {
    setYukHata(null)
    fisVerisi(s, biletId, Y).then(setVeri, (e: Error) => setYukHata(e.message))
  }
  useEffect(yukle, [biletId])
  // 125: the QR drawer is its own chunk; fetch it while the Personel chooses.
  useEffect(() => {
    if (!cikis) qrCiziciYukle()
  }, [cikis])

  // Print only after the paper drawn from the server's ticket is on the page.
  useEffect(() => {
    if (!yazdir) return
    setYazdir(false)
    window.print()
    setBasildi(true)
  }, [yazdir])

  // 097: a guest pays its fixed price at exit — no modes, as FisSayfasi.
  const secenekli =
    !cikis &&
    veri !== null &&
    veri.bilet.durum === 'ACIK' &&
    !veri.bilet.abonman_id &&
    veri.bilet.misafir_kurus == null
  const sec: GirisSecimi | null = secim || (veri && secenekli ? baslangicSecimi(veri.bilet) : null)
  const am = anlasmaMetin || (sec ? anlasmaMetniOf(sec) : null)

  function degis(yama: Partial<GirisSecimi>) {
    if (!sec) return
    setSecim({ ...sec, ...yama })
    setKagit(null)
    setBasildi(false)
    setHata(null)
  }
  function anlasmaDegis(yama: Partial<AnlasmaMetni>) {
    if (!am) return
    const yeni = { ...am, ...yama }
    setAnlasmaMetin(yeni)
    degis({
      anlasmaKurus: parseTLToKurus(yeni.fiyat),
      anlasmaSaat: yeni.sayi === '' ? null : anlasmaSaat(Number(yeni.sayi), yeni.birim),
    })
  }

  const parkKurus =
    veri && sec && sec.mod === 'PESIN' && sec.dakika !== null ? (veri.fiyatlar.has(sec.dakika) ? veri.fiyatlar.get(sec.dakika)! : null) : null
  const bilet =
    veri && sec
      ? onizlemeBileti(veri.bilet, sec, { parkKurus, yikamaKurus: veri.tarife.yikama, ticariKurus: veri.tarife.ticari, buyukYikamaKurus: veri.tarife.buyukYikama })
      : veri && veri.bilet
  const yeniAyar = sec ? fisAyari(sec) : null
  const sonAyar = veri ? veri.sonAyar : null
  const oncedenBasildi = Boolean(veri && veri.sonAyar) || basildi
  const fiyatBekliyor = Boolean(sec && sec.mod === 'PESIN' && sec.dakika !== null && parkKurus === null)
  const pesinKurus = bilet && yeniAyar && yeniAyar.pesin_yontem ? (bilet.pesin_kurus === undefined ? null : bilet.pesin_kurus) : null

  function bas() {
    if (!veri) return
    setMesgul(true)
    setHata(null)
    setSoru(null)
    const simdi = () => new Date().toISOString()
    const p: Promise<FisSatiri[]> =
      cikis || !secenekli || !sec
        ? cikis
          ? cikisFisiBas(s, { bilet: veri.bilet, otopark: veri.otopark }, simdi, Y)
          : girisFisiYalin(s, { bilet: veri.bilet, otopark: veri.otopark }, simdi, Y)
        : girisFisiBas(s, { bilet: veri.bilet, otopark: veri.otopark, secim: sec }, simdi, Y).then((r) => {
            // The ticket now carries these settings; the next print compares with them.
            setVeri({ ...veri, bilet: r.bilet, sonAyar: fisAyari(sec) })
            setSecim(null)
            setAnlasmaMetin(null)
            return r.satirlar
          })
    // The QR drawer must be loaded before the paper goes on the page.
    const hazir = cikis ? p : Promise.all([p, qrCiziciYukle()]).then((r) => r[0])
    hazir.then(
      (satirlar) => {
        setMesgul(false)
        setKagit(satirlar)
        setYazdir(true)
      },
      (e: Error) => {
        setMesgul(false)
        setHata(e.message)
      },
    )
  }

  function yazdirSor() {
    setHata(null)
    if (!secenekli || !sec || !yeniAyar) return bas()
    const eksik = secimEksigi(sec)
    if (eksik) return setHata(eksik)
    if (oncedenBasildi) return setSoru(ayniAyar(sonAyar, yeniAyar) ? 'ayni' : 'farkli')
    if (pesinKurus !== null) return setSoru('pesin')
    bas()
  }

  // The exit fiş refuses itself while money is owed; say so instead of a preview.
  let onizleme: FisSatiri[] | null = null
  let onizlemeHata: string | null = null
  if (veri && bilet) {
    const basimAt = new Date().toISOString()
    try {
      onizleme = cikis
        ? Y.cikisFisi({ otopark: veri.otopark, bilet, basimAt }, Y.fis)
        : Y.girisFisi({ otopark: veri.otopark, bilet, basimAt }, Y.fis)
    } catch (e) {
      onizlemeHata = (e as Error).message
    }
  }
  const ust = (
    <button type="button" class="ust-dugme" onClick={() => git({ ekran: 'gise' })}>
      Gişe
    </button>
  )
  const yikamaVar = Boolean(veri && (veri.tarife.yikama !== null || veri.bilet.yikama_kurus))
  const ticariVar = Boolean(veri && sec && sec.mod !== 'ANLASMALI' && (veri.tarife.ticari !== null || veri.bilet.ticari_kurus))
  // 113: two wash switches (one at a time); a locked price shows on its own kind.
  const biletBuyuk = Boolean(veri && veri.bilet.yikama_kurus && veri.bilet.yikama_buyuk)
  const yikamaFiyat = veri ? (veri.bilet.yikama_kurus && !biletBuyuk ? veri.bilet.yikama_kurus : veri.tarife.yikama) : null
  const buyukVar = Boolean(veri && (veri.tarife.buyukYikama !== null || biletBuyuk))
  const buyukFiyat = veri ? (biletBuyuk ? veri.bilet.yikama_kurus : veri.tarife.buyukYikama) : null
  const ticariFiyat = veri ? veri.bilet.ticari_kurus || veri.tarife.ticari : null
  const yontemGerek = Boolean(sec && (sec.mod === 'PESIN' || (sec.mod === 'ANLASMALI' && sec.pesin)))

  let soruMetni = ''
  if (soru === 'ayni') soruMetni = 'Bu fiş aynı ayarlarla zaten basıldı. Yine de yazdırılsın mı?'
  else if (soru === 'farkli')
    soruMetni =
      sonAyar && yeniAyar
        ? `Önceki fiş farklıydı: ${ayarFarki(sonAyar, yeniAyar, { sure: sureMetni, tl: formatTL })}. Bilet güncellenecek.`
        : 'Bu bilete daha önce farklı bir giriş fişi basıldı. Bilet bu ayarlarla güncellenecek.'

  return (
    <>
      <Ekran baslik={cikis ? 'Çıkış fişi' : 'Giriş fişi'} ust={ust}>
        {cikis && veri && veri.bilet.cikis_at && <Bilgi metin={`${formatPlaka(veri.bilet.plaka)} çıkışı kaydedildi.`} />}
        <Bilgi metin={uyari} />
        <Hata metin={yukHata} />
        {yukHata && <Dugme metin="Tekrar dene" onBas={yukle} ikincil />}
        {!veri && !yukHata && <Iskelet adet={1} sayfa />}

        {veri && sec && (
          <>
            <div class="cipler">
              {MODLAR.map((m) => (
                <button key={m.mod} type="button" class={sec.mod === m.mod ? 'cip secili' : 'cip'} onClick={() => degis({ mod: m.mod })}>
                  {m.ad}
                </button>
              ))}
            </div>

            {sec.mod === 'PESIN' && (
              <div class="secenekler">
                <p class="alan-etiket">Süre</p>
                {veri.secenekler.map((x) => {
                  const f = veri.fiyatlar.get(x.dakika)
                  return (
                    <button
                      key={x.dakika}
                      type="button"
                      class={sec.dakika === x.dakika ? 'secenek secili' : 'secenek'}
                      disabled={f === undefined}
                      onClick={() => degis({ dakika: x.dakika })}
                    >
                      <span>{x.etiket}</span>
                      <span class="secenek-fiyat">{f === undefined ? '—' : formatTL(f)}</span>
                    </button>
                  )
                })}
              </div>
            )}

            {sec.mod === 'ANLASMALI' && am && (
              <div class="panel">
                <Alan etiket="Anlaşma fiyatı (₺)" inputMode="decimal" value={am.fiyat} onInput={(e) => anlasmaDegis({ fiyat: e.currentTarget.value })} />
                <Alan
                  etiket="Süre"
                  inputMode="numeric"
                  value={am.sayi}
                  onInput={(e) => anlasmaDegis({ sayi: e.currentTarget.value.replace(/\D/g, '').slice(0, 4) })}
                />
                <div class="cipler">
                  <button type="button" class={am.birim === 'saat' ? 'cip secili' : 'cip'} onClick={() => anlasmaDegis({ birim: 'saat' })}>
                    Saat
                  </button>
                  <button type="button" class={am.birim === 'gun' ? 'cip secili' : 'cip'} onClick={() => anlasmaDegis({ birim: 'gun' })}>
                    Gün
                  </button>
                </div>
              </div>
            )}

            {yikamaVar && (
              <label class="kart anahtar-satir">
                <span class="esnek">
                  <b>Oto yıkama</b>
                  {yikamaFiyat ? <span class="kucuk-not">{formatTL(yikamaFiyat)}</span> : null}
                </span>
                <input
                  type="checkbox"
                  class="anahtar-kutu"
                  checked={sec.yikama && !sec.buyukYikama}
                  onChange={(e) => degis({ yikama: e.currentTarget.checked, buyukYikama: false })}
                />
              </label>
            )}
            {buyukVar && (
              <label class="kart anahtar-satir">
                <span class="esnek">
                  <b>Büyük oto yıkama</b>
                  {buyukFiyat ? <span class="kucuk-not">{formatTL(buyukFiyat)}</span> : null}
                </span>
                <input
                  type="checkbox"
                  class="anahtar-kutu"
                  checked={sec.yikama && sec.buyukYikama}
                  onChange={(e) => degis({ yikama: e.currentTarget.checked, buyukYikama: e.currentTarget.checked })}
                />
              </label>
            )}
            {ticariVar && (
              <label class="kart anahtar-satir">
                <span class="esnek">
                  <b>Büyük araç</b>
                  {ticariFiyat ? <span class="kucuk-not">{formatTL(ticariFiyat)}</span> : null}
                </span>
                <input type="checkbox" class="anahtar-kutu" checked={sec.ticari} onChange={(e) => degis({ ticari: e.currentTarget.checked })} />
              </label>
            )}
            {/* Owner 29.11: the ticari line on the paper is optional; the price counts either way. */}
            {ticariVar && sec.ticari && (
              <label class="kart anahtar-satir alt-anahtar">
                <span class="esnek">
                  <b>Fişte göster</b>
                  <span class="kucuk-not">Kapalıysa büyük araç ücreti fişte ayrı satır olmaz; tutar değişmez.</span>
                </span>
                <input
                  type="checkbox"
                  class="anahtar-kutu"
                  checked={sec.ticariFiste}
                  onChange={(e) => degis({ ticariFiste: e.currentTarget.checked })}
                />
              </label>
            )}
            {sec.mod === 'ANLASMALI' && (
              <label class="kart anahtar-satir">
                <span class="esnek">
                  <b>Peşin ödendi</b>
                </span>
                <input type="checkbox" class="anahtar-kutu" checked={sec.pesin} onChange={(e) => degis({ pesin: e.currentTarget.checked })} />
              </label>
            )}
            {yontemGerek && (
              <>
                <p class="alan-etiket">Ödeme yöntemi</p>
                <YontemSecici deger={sec.yontem} sec={(yontem) => degis({ yontem })} />
              </>
            )}
          </>
        )}

        {onizleme && (
          <div class="onizleme">
            <FisKagidi satirlar={kagit || onizleme} />
          </div>
        )}
        <Hata metin={onizlemeHata} />
        <Hata metin={hata} />
        {fiyatBekliyor && <Bilgi metin="Ücret hesaplanıyor…" />}
        {basildi && <Bilgi metin="Fiş yazdırıldı. Kâğıt çıkmadıysa tekrar yazdırın." />}
        {/* Owner 09.12 (terminal): Yazdır stays in reach at the bottom, so
            Belirsiz is one tap; after printing, Tekrar yazdır and Gişe. */}
        {veri && (
          <AltBar>
            {!basildi && !onizlemeHata && <Dugme metin="Yazdır" onBas={yazdirSor} mesgul={mesgul} devreDisi={fiyatBekliyor} buyuk />}
            {(basildi || onizlemeHata) && (
              <div class="dugme-cifti">
                {!onizlemeHata && <Dugme metin="Tekrar yazdır" onBas={yazdirSor} mesgul={mesgul} devreDisi={fiyatBekliyor} ikincil />}
                <Dugme metin="Gişe'ye dön" onBas={() => git({ ekran: 'gise' })} />
              </div>
            )}
          </AltBar>
        )}
      </Ekran>
      {soru && (
        <Onay
          baslik={soru === 'ayni' ? 'Aynı fiş yeniden basılsın mı?' : soru === 'farkli' ? 'Fiş değişti' : 'Peşin ödeme alınsın mı?'}
          onayMetni={soru === 'ayni' ? 'Yine de yazdır' : soru === 'farkli' ? 'Güncelle ve yazdır' : 'Peşin al ve yazdır'}
          hata={hata}
          mesgul={mesgul}
          onVazgec={() => setSoru(null)}
          onOnay={bas}
        >
          {soruMetni && <p>{soruMetni}</p>}
          {soru === 'farkli' && yeniAyar && pesinDegisir(sonAyar, yeniAyar) && (
            <p class="yazi-uyari">Önceki peşin ödeme iptal edilip {pesinKurus !== null ? 'yenisi kaydedilecek' : 'kaldırılacak'}.</p>
          )}
          {soru !== 'ayni' && pesinKurus !== null && yeniAyar && yeniAyar.pesin_yontem && (
            <p>
              <b class="koyu">{formatTL(pesinKurus)}</b> · {ODEME_ETIKET[yeniAyar.pesin_yontem]} peşin alınır{onayAcik ? '; ödeme Yönetici onayına gider.' : '.'}
            </p>
          )}
        </Onay>
      )}
      {kagit && (
        <div class="fis-baski" aria-hidden="true">
          <FisKagidi satirlar={kagit} />
        </div>
      )}
    </>
  )
}
