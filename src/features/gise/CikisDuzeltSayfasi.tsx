import { useState } from 'react'
import { AltSayfa } from '../../components/ui/AltSayfa'
import { Button, Input } from '../../components/ui/primitives'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { YontemSecici } from '../../components/ui/YontemSecici'
import { formatTL } from '../../lib/money'
import { formatPlaka } from '../../lib/plaka'
import { rpcErrorText } from '../../lib/errors'
import { ODEME_ETIKET, type Bilet } from '../../lib/types'
import { useCikisDuzelt, useCikisDuzeltOnizle, useTicariUcreti, useYikamaUcreti } from './api'
import { TicariAnahtari, YikamaAnahtari } from './components'
import { baslangicDuzeltme, duzeltmeEksigi, duzeltmeOzeti, ticariSecilebilir, type DuzeltSecimi } from './duzelt'

/**
 * "Çıkışı düzelt" (095, owner 29.11): the exit fiş was printed with the wrong
 * payment method, or a wash / Ticari araç was forgotten or added by mistake.
 * The exit itself stays (time, who, the parking fee); the server prices the
 * difference, reverses the old exit payment with a counter-entry and writes
 * the new one — both wait in Onay. Afterwards the exit fiş is printed again.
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
  const [s, setS] = useState<DuzeltSecimi>(() => baslangicDuzeltme(bilet))
  const [onay, setOnay] = useState(false)
  const [hata, setHata] = useState<string | null>(null)
  const yikamaTarife = useYikamaUcreti()
  const ticariTarife = useTicariUcreti()
  const onizleme = useCikisDuzeltOnizle(bilet.id, s.yikama, s.ticari, open)
  const duzelt = useCikisDuzelt()

  const degis = (x: Partial<DuzeltSecimi>) => {
    setHata(null)
    setS((o) => ({ ...o, ...x }))
  }

  const on = onizleme.data ?? null
  const onizlemeHatasi = onizleme.error ? rpcErrorText(onizleme.error, 'Tutar hesaplanamadı.') : null
  const eksik = onizlemeHatasi ? null : duzeltmeEksigi(bilet, s, on)
  const paraVar = (on?.cikista_yeni ?? 0) > 0
  const yikamaVar = yikamaTarife !== null || bilet.yikama_kurus != null
  const ticariVar = ticariSecilebilir(bilet) && (ticariTarife !== null || bilet.ticari_kurus != null)

  return (
    <AltSayfa
      open={open}
      onOpenChange={duzelt.isPending ? () => {} : onOpenChange}
      baslik="Çıkışı düzelt"
      aciklama="Yanlış ödeme yöntemi ya da hizmet; çıkış saati aynı kalır."
    >
      <div className="space-y-4">
        <p className="text-body text-soft">
          <span className="font-semibold tracking-wide text-ink tnum">{formatPlaka(bilet.plaka)}</span> · Çıkış
          saati ve otopark ücreti değişmez. Eski ödeme karşı kayıtla düşer, yenisi Yönetici onayına gider.
        </p>

        {(yikamaVar || ticariVar) && (
          <div className="space-y-2">
            {yikamaVar && (
              <YikamaAnahtari
                acik={s.yikama}
                kurus={bilet.yikama_kurus ?? yikamaTarife}
                onDegis={(v) => degis({ yikama: v })}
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
          disabled={Boolean(eksik) || Boolean(onizlemeHatasi) || onizleme.isFetching}
          onClick={() => {
            setHata(null)
            setOnay(true)
          }}
        >
          Düzelt
        </Button>
      </div>

      <ConfirmDialog
        open={onay}
        onOpenChange={setOnay}
        title="Çıkış düzeltilsin mi?"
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
              Eski ödeme karşı kayıtla düşer; yenisi Yönetici onayına gider. Yönetici bilgilendirilir.
            </span>
          </>
        }
        confirmLabel="Düzelt"
        loading={duzelt.isPending}
        error={hata}
        onConfirm={() => {
          if (duzelt.isPending) return
          setHata(null)
          duzelt.mutate(
            {
              bilet_id: bilet.id,
              yikama: s.yikama,
              ticari: s.ticari,
              odeme_yontemi: paraVar ? s.yontem : null,
              sebep: s.sebep.trim(),
            },
            {
              onSuccess: () => {
                setOnay(false)
                onDuzeltildi()
              },
              onError: (e) => setHata(rpcErrorText(e, 'Çıkış düzeltilemedi.')),
            },
          )
        }}
      />
    </AltSayfa>
  )
}
