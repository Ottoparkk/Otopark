import { useState } from 'react'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { formatTL } from '../../lib/money'
import { rpcErrorText } from '../../lib/errors'
import type { Bilet } from '../../lib/types'
import { useUcretGeriAl } from './api'
import { elleUcret } from './degistir'

/**
 * 112 (owner 03.12): Değiştir's fee is the whole fee — "Elle ücret X ₺"
 * with Kaldır (no approval needed). 119: it applies at once for everyone;
 * the Yönetici can undo it in Sorunlu olaylar › Hareketler.
 */
export function UcretIstegi({ bilet }: { bilet: Bilet }) {
  const elle = elleUcret(bilet)
  const kaldir = useUcretGeriAl('bilet_ucret_kaldir')
  const [kaldirSor, setKaldirSor] = useState(false)
  const [hata, setHata] = useState<string | null>(null)

  if (!elle) return null

  return (
    <>
      {elle && (
        <div className="rounded-field bg-accent-soft px-4 py-3 text-accent">
          <p className="text-body font-semibold tnum">Elle ücret {formatTL(elle.kurus)}</p>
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
