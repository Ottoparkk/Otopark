import { useState } from 'react'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { formatTL } from '../../lib/money'
import { rpcErrorText } from '../../lib/errors'
import type { Bilet } from '../../lib/types'
import { useUcretGeriAl } from './api'
import { elleUcret, ucretIstegi } from './degistir'

/**
 * 112 (owner 03.12): Değiştir's fee from a Personel waits for the Yönetici
 * in Sorunlu olaylar — "Ücret X ₺ istendi · Onay bekliyor" with "İsteği geri
 * al" (the full fee stands until then). Once approved it is the whole fee:
 * "Elle ücret X ₺ · Yönetici onayladı" with Kaldır (no approval needed).
 */
export function UcretIstegi({ bilet }: { bilet: Bilet }) {
  const istek = ucretIstegi(bilet)
  const elle = elleUcret(bilet)
  const geriAl = useUcretGeriAl('bilet_ucret_geri_al')
  const kaldir = useUcretGeriAl('bilet_ucret_kaldir')
  const [kaldirSor, setKaldirSor] = useState(false)
  const [hata, setHata] = useState<string | null>(null)

  if (!istek && !elle) return null

  return (
    <>
      {istek && (
        <div role="status" className="rounded-field bg-warn-soft px-4 py-3 text-warn">
          <p className="text-body font-semibold tnum">Ücret {formatTL(istek.kurus)} istendi · Onay bekliyor</p>
          {istek.sebep && <p className="mt-0.5 text-label">{istek.sebep}</p>}
          <button
            type="button"
            disabled={geriAl.isPending}
            onClick={() => {
              setHata(null)
              geriAl.mutate(bilet.id, { onError: (e) => setHata(rpcErrorText(e, 'İstek geri alınamadı.')) })
            }}
            className="mt-1 min-h-[44px] text-body font-medium underline"
          >
            İsteği geri al
          </button>
        </div>
      )}
      {elle && (
        <div className="rounded-field bg-accent-soft px-4 py-3 text-accent">
          <p className="text-body font-semibold tnum">Elle ücret {formatTL(elle.kurus)} · Yönetici onayladı</p>
          {elle.sebep && <p className="mt-0.5 text-label">{elle.sebep}</p>}
          <button
            type="button"
            disabled={kaldir.isPending}
            onClick={() => {
              setHata(null)
              setKaldirSor(true)
            }}
            className="mt-1 min-h-[44px] text-body font-medium underline"
          >
            Kaldır
          </button>
        </div>
      )}
      {hata && (
        <p role="alert" className="text-label text-danger">
          {hata}
        </p>
      )}
      <ConfirmDialog
        open={kaldirSor}
        onOpenChange={setKaldirSor}
        title="Elle ücret kaldırılsın mı?"
        description="Tarife geri gelir."
        confirmLabel="Kaldır"
        tone="danger"
        loading={kaldir.isPending}
        onConfirm={() =>
          kaldir.mutate(bilet.id, {
            onSuccess: () => setKaldirSor(false),
            onError: (e) => {
              setKaldirSor(false)
              setHata(rpcErrorText(e, 'Elle ücret kaldırılamadı.'))
            },
          })
        }
      />
    </>
  )
}
