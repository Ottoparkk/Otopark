import { useState } from 'react'
import { AltSayfa } from '../../components/ui/AltSayfa'
import { Button, Input } from '../../components/ui/primitives'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { YontemSecici } from '../../components/ui/YontemSecici'
import { formatTL, parseTLToKurus } from '../../lib/money'
import { formatPlaka } from '../../lib/plaka'
import { rpcErrorText } from '../../lib/errors'
import { isYonetici } from '../../lib/rbac'
import { useGecikmeli } from '../../lib/useGecikmeli'
import { useAuth } from '../../app/providers/AuthProvider'
import { ODEME_ETIKET, type Bilet } from '../../lib/types'
import {
  useBuyukYikamaUcreti,
  useCikisDuzelt,
  useCikisDuzeltOnizle,
  useTicariUcreti,
  useYikamaUcreti,
} from './api'
import { BuyukYikamaAnahtari, TicariAnahtari, YikamaAnahtari } from './components'
import { istanbulYerel, yereldenISO } from './degistir'
import {
  baslangicDuzeltme,
  duzeltmeEksigi,
  duzeltmeGirdisi,
  duzeltmeOzeti,
  ticariSecilebilir,
  type DuzeltSecimi,
} from './duzelt'

const ARACLAR = { istanbulYerel, yereldenISO, parseTLToKurus }

/**
 * "Çıkışı düzelt" (095, owner 29.11): the exit fiş was printed with the wrong
 * payment method, or a wash / Ticari araç was forgotten or added by mistake.
 * The exit itself stays (time, who, the parking fee); the server prices the
 * difference, reverses the old exit payment with a counter-entry and writes
 * the new one — both wait in Onay. Afterwards the exit fiş is printed again.
 *
 * 114 (owner 03.12): also the exit time and a hand-typed fee. A Yönetici's
 * correction applies at once ("Düzelt"); a Personel's goes to the Yönetici
 * ("Onaya gönder") and the ticket stays as it is until approved.
 */
export function CikisDuzeltSayfasi({
  bilet,
  open,
  onOpenChange,
  onDuzeltildi,
}: {
  bilet: Bilet
  open: boolean
  onOpenChange: (open: boolean) => void
  onDuzeltildi: () => void
}) {
  const yonetici = isYonetici(useAuth().profile)
  const [s, setS] = useState<DuzeltSecimi>(() => baslangicDuzeltme(bilet))
  const [onay, setOnay] = useState(false)
  const [hata, setHata] = useState<string | null>(null)
  const yikamaTarife = useYikamaUcreti()
  const buyukTarife = useBuyukYikamaUcreti()
  const ticariTarife = useTicariUcreti()
  // 114: the typed fee and time are priced once the operator pauses.
  const girdi = duzeltmeGirdisi(bilet, { ucret: useGecikmeli(s.ucret, 400), cikis: useGecikmeli(s.cikis, 400) }, ARACLAR, new Date())
  const girdiAnlik = duzeltmeGirdisi(bilet, s, ARACLAR, new Date())
  const onizleme = useCikisDuzeltOnizle(
    bilet.id,
    {
      yikama: s.yikama,
      buyukYikama: s.buyukYikama,
      ticari: s.ticari,
      ucretKurus: girdi.hata === null ? girdi.ucretKurus : null,
      cikisISO: girdi.hata === null ? girdi.cikisISO : null,
    },
    open && girdi.hata === null,
  )
  const duzelt = useCikisDuzelt()
  const bekliyorGirdi =
    girdiAnlik.hata === null &&
    girdi.hata === null &&
    (girdiAnlik.ucretKurus !== girdi.ucretKurus || girdiAnlik.cikisISO !== girdi.cikisISO)

  const degis = (x: Partial<DuzeltSecimi>) => {
    setHata(null)
    setS((o) => ({ ...o, ...x }))
  }

  const on = onizleme.data ?? null
  const onizlemeHatasi = onizleme.error ? rpcErrorText(onizleme.error, 'Tutar hesaplanamadı.') : null
  const eksik = girdiAnlik.hata ?? (onizlemeHatasi ? null : duzeltmeEksigi(bilet, s, on, girdi))
  const paraVar = (on?.cikista_yeni ?? 0) > 0
  const biletBuyuk = bilet.yikama_kurus != null && Boolean(bilet.yikama_buyuk)
  const yikamaVar = yikamaTarife !== null || (bilet.yikama_kurus != null && !biletBuyuk)
  const buyukVar = buyukTarife !== null || biletBuyuk
  const gonderLabel = yonetici ? 'Düzelt' : 'Onaya gönder'
  const ticariVar = ticariSecilebilir(bilet) && (ticariTarife !== null || bilet.ticari_kurus != null)

  return (
    <AltSayfa
      open={open}
      onOpenChange={duzelt.isPending ? () => {} : onOpenChange}
      baslik="Çıkışı düzelt"
      aciklama={yonetici ? 'Hizmet, ödeme, ücret ya da çıkış saati.' : 'Değişiklik Yönetici onayına gider.'}
    >
      <div className="space-y-4">
        <p className="text-body text-soft">
          <span className="font-semibold tracking-wide text-ink tnum">{formatPlaka(bilet.plaka)}</span>
          {yonetici ? ' · Eski ödeme karşı kayıtla düşer.' : ' · Onaylanana kadar bilet aynı kalır.'}
        </p>

        {(yikamaVar || buyukVar || ticariVar) && (
          <div className="space-y-2">
            {yikamaVar && (
              <YikamaAnahtari
                acik={s.yikama && !s.buyukYikama}
                kurus={bilet.yikama_kurus != null && !biletBuyuk ? bilet.yikama_kurus : yikamaTarife}
                onDegis={(v) => degis({ yikama: v, buyukYikama: false })}
              />
            )}
            {/* 113: one wash at a time — turning one on turns the other off. */}
            {buyukVar && (
              <BuyukYikamaAnahtari
                acik={s.yikama && s.buyukYikama}
                kurus={biletBuyuk ? (bilet.yikama_kurus ?? null) : buyukTarife}
                onDegis={(v) => degis({ yikama: v, buyukYikama: v })}
              />
            )}
            {ticariVar && (
              <TicariAnahtari
                acik={s.ticari}
                kurus={bilet.ticari_kurus ?? ticariTarife}
                onDegis={(v) => degis({ ticari: v })}
              />
            )}
          </div>
        )}

        {/* Chosen from nothing every time (owner 23.11); not asked when the
            exit takes no money (abonman, or the prepayment covers it). */}
        {paraVar && <YontemSecici value={s.yontem} onChange={(yontem) => degis({ yontem })} />}

        {/* 114: Istanbul time, pre-filled with the exit; a new time re-prices the fee. */}
        {bilet.cikis_at && (
          <Input
            label="Çıkış saati"
            type="datetime-local"
            className="tnum dark:[color-scheme:dark]"
            value={s.cikis ?? istanbulYerel(bilet.cikis_at)}
            onChange={(e) => degis({ cikis: e.target.value })}
            hint="İstanbul saati. Değişirse ücret yeniden hesaplanır."
          />
        )}
        <Input
          label="Ücret (₺)"
          inputMode="decimal"
          placeholder={formatTL(bilet.ucret_kurus)}
          value={s.ucret}
          onChange={(e) => degis({ ucret: e.target.value })}
          hint="Boş bırakılırsa hesaplanır. Yazılırsa bütün ücret budur."
        />

        <Input
          label="Sebep"
          maxLength={200}
          placeholder="Kartla ödedi, fişe nakit yazıldı"
          value={s.sebep}
          onChange={(e) => degis({ sebep: e.target.value })}
        />

        {on && !onizlemeHatasi && (
          <dl className="space-y-1.5 rounded-card bg-field px-4 py-3">
            {duzeltmeOzeti(bilet, on, formatTL).map((r) => (
              <div key={r.etiket} className="flex items-baseline justify-between gap-3">
                <dt className="text-body text-soft">{r.etiket}</dt>
                <dd
                  className={`text-body tnum ${r.etiket === 'Yeni toplam' ? 'font-semibold text-ink' : 'text-ink'}`}
                >
                  {r.deger}
                </dd>
              </div>
            ))}
            {bilet.pesin_kurus ? (
              <p className="pt-1 text-label text-faint tnum">
                Peşin ödeme ({formatTL(bilet.pesin_kurus)}) bilette kalır.
              </p>
            ) : null}
          </dl>
        )}

        {(onizlemeHatasi || hata) && (
          <p role="alert" className="rounded-card bg-danger-soft px-4 py-3 text-body text-danger">
            {onizlemeHatasi || hata}
          </p>
        )}
        {eksik && eksik !== 'Tutar hesaplanıyor.' && !hata && (
          <p className="text-center text-label text-faint">{eksik}</p>
        )}

        <Button
          size="lg"
          block
          loading={onizleme.isFetching && !on}
          disabled={Boolean(eksik) || Boolean(onizlemeHatasi) || onizleme.isFetching || bekliyorGirdi}
          onClick={() => {
            setHata(null)
            setOnay(true)
          }}
        >
          {gonderLabel}
        </Button>
      </div>

      <ConfirmDialog
        open={onay}
        onOpenChange={setOnay}
        title={yonetici ? 'Çıkış düzeltilsin mi?' : 'Yönetici onayına gönderilsin mi?'}
        description={
          <>
            <span className="block text-title font-semibold tracking-wide text-ink tnum">
              {formatPlaka(bilet.plaka)}
            </span>
            {on && (
              <span className="mt-1 block tnum">
                Yeni toplam <strong className="font-semibold text-ink">{formatTL(on.ucret_kurus)}</strong>
                {paraVar && s.yontem ? ` · ${ODEME_ETIKET[s.yontem]}` : ''}
              </span>
            )}
            <span className="mt-1 block">
              {yonetici ? 'Eski ödeme karşı kayıtla düşer.' : 'Onaylanana kadar bilet aynı kalır.'}
            </span>
          </>
        }
        confirmLabel={gonderLabel}
        loading={duzelt.isPending}
        error={hata}
        onConfirm={() => {
          if (duzelt.isPending || girdi.hata !== null) return
          setHata(null)
          duzelt.mutate(
            {
              bilet_id: bilet.id,
              yikama: s.yikama,
              yikama_buyuk: s.buyukYikama,
              ticari: s.ticari,
              odeme_yontemi: paraVar ? s.yontem : null,
              ucret_kurus: girdi.ucretKurus,
              cikis_at: girdi.cikisISO,
              sebep: s.sebep.trim(),
            },
            {
              onSuccess: (durum) => {
                setOnay(false)
                // A request changes nothing yet: no fiş to reprint.
                if (durum === 'BEKLIYOR') onOpenChange(false)
                else onDuzeltildi()
              },
              onError: (e) => setHata(rpcErrorText(e, 'Çıkış düzeltilemedi.')),
            },
          )
        }}
      />
    </AltSayfa>
  )
}
