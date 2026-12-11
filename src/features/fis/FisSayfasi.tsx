import { useState } from 'react'
import { flushSync } from 'react-dom'
import { AltSayfa } from '../../components/ui/AltSayfa'
import { Button, Input, Label, SegmentedControl } from '../../components/ui/primitives'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { Toggle } from '../../components/ui/Toggle'
import { YontemSecici } from '../../components/ui/YontemSecici'
import { IconAsagi, IconTik } from '../../components/ui/icons'
import { Spinner } from '../../components/ui/Spinner'
import { digitsOnly, formatTL, formatTLFis, kurusToInput, parseTLToKurus } from '../../lib/money'
import { formatSaat, formatTam } from '../../lib/dates'
import { ucretsizEtiket } from '../../lib/ucretsiz'
import { rpcErrorText } from '../../lib/errors'
import { formatPlaka } from '../../lib/plaka'
import { ODEME_ETIKET, type GirisModu } from '../../lib/types'
import { useAyarlar, useBilet, useBuyukYikamaUcreti, useTicariUcreti, useYikamaUcreti } from '../gise/api'
import { BuyukYikamaAnahtari, TicariAnahtari, YikamaAnahtari } from '../gise/components'
import { anlasmaFormBaslangic, anlasmaSaat, type AnlasmaBirim } from '../gise/anlasma'
import {
  girisQrAl,
  useBiletTarifesi,
  useFisBasildi,
  useFisBasimlari,
  useGirisFisiBas,
  useGirisFisiFiyatlari,
  type FisTur,
} from './api'
import { cikisFisi, girisFisi, sureMetni, type FisAraclari, type FisSatiri } from './fisIcerik'
import { fisTahminSecenekleri } from './fisSecenek'
import {
  MOD_ADI,
  ayarFarki,
  ayniAyar,
  baslangicSecimi,
  fisAyari,
  onizlemeBileti,
  pesinDegisir,
  secimEksigi,
  type GirisSecimi,
} from './girisModu'
import { kademeAraliklari } from '../finans/kademe'
import { FisBaskiPortal, FisKagidi } from './FisBaski'

const ARACLAR: FisAraclari = { tl: formatTLFis, saat: formatSaat, tam: formatTam, ucretsizEtiket, plaka: formatPlaka }

const MODLAR: { value: GirisModu; label: string }[] = [
  { value: 'BELIRSIZ', label: MOD_ADI.BELIRSIZ },
  { value: 'PESIN', label: 'Peşin' },
  { value: 'ANLASMALI', label: MOD_ADI.ANLASMALI },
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

type Onay = 'ayni' | 'farkli' | 'pesin'

/**
 * Preview, then print (088; modes 094, owner 29.11). The entry fiş offers
 * Belirsiz / Peşin Ödeme / Anlaşmalı with the wash and ticari switches; the
 * preview redraws on every choice. "Yazdır" asks first when it matters (same
 * settings again, different settings, money taken), then the server applies
 * the choices and records the print (`giris_fisi_bas`) and the paper is drawn
 * from the ticket it wrote. The exit fiş is recorded by `fis_basildi`, which
 * refuses it while money is owed.
 */
export function FisSayfasi({
  biletId,
  tur,
  open,
  onOpenChange,
}: {
  biletId: string
  tur: FisTur
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { data: bilet } = useBilet(open ? biletId : undefined)
  const { data: ayar } = useAyarlar()
  const giris = tur === 'GIRIS'
  // The modes are for an open ticket that pays the tariff; an abonman's and a
  // guest's (097: fixed price, paid at exit) entry fiş is plain.
  const secenekli =
    giris && bilet?.durum === 'ACIK' && !bilet.abonman_id && bilet.misafir_kurus == null
  const { data: basimlar } = useFisBasimlari(biletId, open)
  // Owner 28.11: the bands are the ticket's own tariff's (0–2, 2–4…).
  const { data: tarife } = useBiletTarifesi(open && secenekli ? bilet?.tarife_id : undefined)
  const secenekler = fisTahminSecenekleri(tarife, { araliklar: kademeAraliklari, sure: sureMetni })
  const { data: fiyatlar } = useGirisFisiFiyatlari(
    biletId,
    secenekler.map((s) => s.dakika),
    open && secenekli,
  )
  const yikamaTarife = useYikamaUcreti()
  const buyukYikamaTarife = useBuyukYikamaUcreti()
  const ticariTarife = useTicariUcreti()
  const girisBas = useGirisFisiBas()
  const cikisBas = useFisBasildi()

  // null = as the ticket is now (so printing at once is "the same").
  const [secim, setSecim] = useState<GirisSecimi | null>(null)
  const [anlasmaMetin, setAnlasmaMetin] = useState<AnlasmaMetni | null>(null)
  const [sureAcik, setSureAcik] = useState(false)
  const [onay, setOnay] = useState<Onay | null>(null)
  // After printing: the server's lines and number (the paper Chrome prints).
  const [basilan, setBasilan] = useState<FisSatiri[] | null>(null)
  const [basim, setBasim] = useState<number | null>(null)
  const [hata, setHata] = useState<string | null>(null)

  function kapat(o: boolean) {
    if (!o) {
      setSecim(null)
      setAnlasmaMetin(null)
      setSureAcik(false)
      setOnay(null)
      setBasilan(null)
      setBasim(null)
      setHata(null)
    }
    onOpenChange(o)
  }

  const s: GirisSecimi | null = secim ?? (bilet && secenekli ? baslangicSecimi(bilet) : null)
  const am = anlasmaMetin ?? (s ? anlasmaMetniOf(s) : null)

  function degis(yama: Partial<GirisSecimi>) {
    if (!s) return
    setSecim({ ...s, ...yama })
    setBasilan(null)
    setBasim(null)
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

  const parkKurus = s?.mod === 'PESIN' && s.dakika !== null ? (fiyatlar?.get(s.dakika) ?? null) : null
  const onizleme =
    bilet && s ? onizlemeBileti(bilet, s, {
          parkKurus,
          yikamaKurus: yikamaTarife,
          ticariKurus: ticariTarife,
          buyukYikamaKurus: buyukYikamaTarife,
        }) : bilet

  let satirlar: FisSatiri[] | null = basilan
  let icerikHatasi: string | null = null
  if (!satirlar && onizleme && ayar) {
    const basimAt = new Date().toISOString()
    try {
      satirlar = giris
        ? girisFisi({ otopark: ayar, bilet: onizleme, basimAt }, ARACLAR)
        : cikisFisi({ otopark: ayar, bilet: onizleme, basimAt }, ARACLAR)
    } catch (e) {
      icerikHatasi = (e as Error).message
    }
  }

  const girisBasimlari = (basimlar ?? []).filter((b) => b.tur === 'GIRIS')
  const sonAyar = girisBasimlari[girisBasimlari.length - 1]?.ayar ?? null
  const yeniAyar = s ? fisAyari(s) : null
  const eksik = s ? secimEksigi(s) : null
  const fiyatBekliyor = s?.mod === 'PESIN' && s.dakika !== null && parkKurus === null
  const pesinKurus = onizleme && s && yeniAyar?.pesin_yontem ? (onizleme.pesin_kurus ?? null) : null
  const bekliyor = girisBas.isPending || cikisBas.isPending

  function yazdirSor() {
    setHata(null)
    if (!giris || !secenekli || !s || !yeniAyar) {
      void basVeYazdir()
      return
    }
    if (eksik) {
      setHata(eksik)
      return
    }
    if (girisBasimlari.length > 0) setOnay(ayniAyar(sonAyar, yeniAyar) ? 'ayni' : 'farkli')
    else if (pesinKurus !== null) setOnay('pesin')
    else void basVeYazdir()
  }

  async function basVeYazdir() {
    setHata(null)
    try {
      if (giris && secenekli && s && ayar && bilet) {
        const r = await girisBas.mutateAsync({ biletId, bilet, secim: s })
        const qr = await girisQrAl(biletId)
        const cizgi = girisFisi({ otopark: ayar, bilet: r.bilet, basimAt: new Date().toISOString(), qr }, ARACLAR)
        // The paper must carry the server's ticket before Chrome snapshots it.
        flushSync(() => {
          setBasilan(cizgi)
          setBasim(r.basim)
          setSecim(null)
          setAnlasmaMetin(null)
          setOnay(null)
        })
      } else {
        const n = await cikisBas.mutateAsync({ biletId, tur, tahminDk: null })
        // 125: an entry fiş without choices (Abonman, Misafir) gets its QR too.
        const qr = giris ? await girisQrAl(biletId) : null
        const cizgi = qr && onizleme && ayar ? girisFisi({ otopark: ayar, bilet: onizleme, basimAt: new Date().toISOString(), qr }, ARACLAR) : null
        flushSync(() => {
          if (cizgi) setBasilan(cizgi)
          setBasim(n)
          setOnay(null)
        })
      }
      window.print()
    } catch (e) {
      setHata(rpcErrorText(e, 'Fiş kaydedilemedi.'))
    }
  }

  const sureEtiketi =
    s?.dakika != null ? (secenekler.find((x) => x.dakika === s.dakika)?.etiket ?? sureMetni(s.dakika)) : 'Seçin'
  const biletBuyuk = Boolean(bilet?.yikama_kurus && bilet.yikama_buyuk)
  const yikamaVar = yikamaTarife !== null || Boolean(bilet?.yikama_kurus && !biletBuyuk)
  const buyukVar = buyukYikamaTarife !== null || biletBuyuk
  const ticariVar = s?.mod !== 'ANLASMALI' && (ticariTarife !== null || Boolean(bilet?.ticari_kurus))
  const yontemGerek = s?.mod === 'PESIN' || (s?.mod === 'ANLASMALI' && s.pesin)

  const onayMetni =
    onay === 'ayni'
      ? 'Bu fiş aynı ayarlarla zaten basıldı. Yine de yazdırılsın mı?'
      : onay === 'farkli'
        ? sonAyar && yeniAyar
          ? `Önceki fiş farklıydı: ${ayarFarki(sonAyar, yeniAyar, { sure: sureMetni, tl: formatTL })}. Bilet güncellenecek.`
          : 'Bu bilete daha önce farklı bir giriş fişi basıldı. Bilet bu ayarlarla güncellenecek.'
        : null

  return (
    <AltSayfa
      open={open}
      onOpenChange={kapat}
      baslik={giris ? 'Giriş fişi' : 'Çıkış fişi'}
      aciklama="Fişin önizlemesi ve yazdırma."
    >
      {!satirlar && !icerikHatasi ? (
        <div className="py-10">
          <Spinner label="Fiş hazırlanıyor" />
        </div>
      ) : (
        <div className="space-y-4">
          {secenekli && s && (
            <>
              <SegmentedControl value={s.mod} options={MODLAR} onChange={(mod) => degis({ mod })} />

              {s.mod === 'PESIN' && (
                <div className="overflow-hidden rounded-card border border-border bg-surface">
                  <button
                    type="button"
                    aria-expanded={sureAcik}
                    onClick={() => setSureAcik((v) => !v)}
                    className="flex min-h-[52px] w-full items-center gap-3 px-4 text-left active:bg-field"
                  >
                    <span className="flex-1 text-body text-soft">Süre</span>
                    <span className="text-body font-semibold text-ink tnum">{sureEtiketi}</span>
                    {parkKurus !== null && <span className="text-body text-faint tnum">{formatTL(parkKurus)}</span>}
                    <IconAsagi
                      size={18}
                      className={`shrink-0 text-faint transition-transform ${sureAcik ? 'rotate-180' : ''}`}
                    />
                  </button>
                  {sureAcik && (
                    <ul className="divide-y divide-divider border-t border-divider">
                      {secenekler.map((x) => {
                        const secili = s.dakika === x.dakika
                        const kurus = fiyatlar?.get(x.dakika)
                        return (
                          <li key={x.dakika}>
                            <button
                              type="button"
                              aria-pressed={secili}
                              onClick={() => {
                                degis({ dakika: x.dakika })
                                setSureAcik(false)
                              }}
                              className="flex min-h-[48px] w-full items-center gap-3 px-4 text-left active:bg-field"
                            >
                              <span className={`flex-1 text-body ${secili ? 'font-semibold text-ink' : 'text-soft'}`}>
                                {x.etiket}
                              </span>
                              {kurus !== undefined && <span className="text-body text-faint tnum">{formatTL(kurus)}</span>}
                              <span className="flex w-5 shrink-0 justify-center text-accent">
                                {secili && <IconTik size={18} />}
                              </span>
                            </button>
                          </li>
                        )
                      })}
                    </ul>
                  )}
                  {fiyatBekliyor && (
                    <p className="border-t border-divider px-4 py-2 text-label text-faint">Ücret hesaplanıyor…</p>
                  )}
                </div>
              )}

              {s.mod === 'ANLASMALI' && am && (
                <div className="space-y-3 rounded-card border border-border bg-surface p-4">
                  <Input
                    label="Anlaşma fiyatı (₺)"
                    inputMode="decimal"
                    autoComplete="off"
                    value={am.fiyat}
                    onChange={(e) => anlasmaDegis({ fiyat: e.target.value })}
                  />
                  <div>
                    <Label htmlFor="fis-anlasma-sure">Süre</Label>
                    <div className="flex gap-2.5">
                      <div className="flex-1">
                        <Input
                          id="fis-anlasma-sure"
                          label="Süre"
                          hideLabel
                          inputMode="numeric"
                          autoComplete="off"
                          value={am.sayi}
                          onChange={(e) => anlasmaDegis({ sayi: digitsOnly(e.target.value, 4) })}
                        />
                      </div>
                      <div className="flex-[1.2]">
                        <SegmentedControl
                          value={am.birim}
                          options={[
                            { value: 'saat', label: 'Saat' },
                            { value: 'gun', label: 'Gün' },
                          ]}
                          onChange={(birim) => anlasmaDegis({ birim })}
                        />
                      </div>
                    </div>
                  </div>
                </div>
              )}

              {(yikamaVar || buyukVar || ticariVar) && (
                <div className="space-y-2">
                  {yikamaVar && (
                    <YikamaAnahtari
                      acik={s.yikama && !s.buyukYikama}
                      kurus={bilet?.yikama_kurus && !biletBuyuk ? bilet.yikama_kurus : yikamaTarife}
                      zemin="surface"
                      onDegis={(v) => degis({ yikama: v, buyukYikama: false })}
                    />
                  )}
                  {/* 113: one wash at a time — turning one on turns the other off. */}
                  {buyukVar && (
                    <BuyukYikamaAnahtari
                      acik={s.yikama && s.buyukYikama}
                      kurus={biletBuyuk ? (bilet?.yikama_kurus ?? null) : buyukYikamaTarife}
                      zemin="surface"
                      onDegis={(v) => degis({ yikama: v, buyukYikama: v })}
                    />
                  )}
                  {ticariVar && (
                    <TicariAnahtari
                      acik={s.ticari}
                      kurus={bilet?.ticari_kurus ?? ticariTarife}
                      zemin="surface"
                      onDegis={(v) => degis({ ticari: v })}
                    />
                  )}
                  {/* Owner 29.11: the ticari line on the paper is optional; the price counts either way. */}
                  {ticariVar && s.ticari && (
                    <div className="ml-6 rounded-card border border-border bg-surface px-4">
                      <Toggle
                        checked={s.ticariFiste}
                        onChange={(v) => degis({ ticariFiste: v })}
                        label="Fişte göster"
                        hint="Kapalıysa büyük araç ücreti fişte ayrı satır olmaz; tutar değişmez."
                      />
                    </div>
                  )}
                </div>
              )}

              {s.mod === 'ANLASMALI' && (
                <div className="rounded-card border border-border bg-surface px-4">
                  <Toggle checked={s.pesin} onChange={(v) => degis({ pesin: v })} label="Peşin ödendi" />
                </div>
              )}

              {yontemGerek && <YontemSecici value={s.yontem} onChange={(yontem) => degis({ yontem })} />}
            </>
          )}

          {satirlar && (
            <div className="mx-auto w-full max-w-[280px] rounded-field border border-border bg-surface px-4 py-3 shadow-card">
              <FisKagidi satirlar={satirlar} />
            </div>
          )}

          {(hata || icerikHatasi) && (
            <p role="alert" className="rounded-card bg-danger-soft px-4 py-3 text-body text-danger">
              {hata || icerikHatasi}
            </p>
          )}
          {basim !== null && !hata && (
            <p role="status" className="text-center text-label text-success">
              {basim === 1 ? 'Fiş yazdırıldı.' : `Yazdırıldı (${basim}. basım).`}
            </p>
          )}

          <Button
            size="lg"
            block
            loading={bekliyor}
            disabled={!satirlar || Boolean(icerikHatasi) || fiyatBekliyor}
            onClick={yazdirSor}
          >
            {basim === null ? 'Yazdır' : 'Tekrar yazdır'}
          </Button>
        </div>
      )}

      <ConfirmDialog
        open={onay !== null}
        onOpenChange={(o) => !o && setOnay(null)}
        title={
          onay === 'ayni' ? 'Aynı fiş yeniden basılsın mı?' : onay === 'farkli' ? 'Fiş değişti' : 'Peşin ödeme alınsın mı?'
        }
        description={
          <>
            {onayMetni && <span className="block">{onayMetni}</span>}
            {onay === 'farkli' && pesinDegisir(sonAyar, yeniAyar!) && (
              <span className="mt-1 block font-semibold text-warn">
                Önceki peşin ödeme iptal edilip {pesinKurus !== null ? 'yenisi kaydedilecek' : 'kaldırılacak'}.
              </span>
            )}
            {onay !== 'ayni' && pesinKurus !== null && yeniAyar?.pesin_yontem && (
              <span className="mt-1 block tnum">
                <strong className="font-semibold text-ink">{formatTL(pesinKurus)}</strong> ·{' '}
                {ODEME_ETIKET[yeniAyar.pesin_yontem]} peşin alınır{ayar?.onay_acik === true ? '; ödeme Yönetici onayına gider.' : '.'}
              </span>
            )}
          </>
        }
        confirmLabel={onay === 'ayni' ? 'Yine de yazdır' : onay === 'farkli' ? 'Güncelle ve yazdır' : 'Peşin al ve yazdır'}
        loading={bekliyor}
        error={hata}
        onConfirm={() => void basVeYazdir()}
      />

      {open && satirlar && <FisBaskiPortal satirlar={satirlar} />}
    </AltSayfa>
  )
}
