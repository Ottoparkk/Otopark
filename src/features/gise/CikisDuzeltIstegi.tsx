import { useState } from 'react'
import { formatTL } from '../../lib/money'
import { formatTam } from '../../lib/dates'
import { rpcErrorText } from '../../lib/errors'
import type { Bilet } from '../../lib/types'
import { useCikisDuzeltGeriAl, useCikisDuzeltTalebi } from './api'

/**
 * 114 (owner 03.12): a Personel's Çıkışı düzelt waits for the Yönetici in
 * Sorunlu olaylar — "Çıkış düzenlemesi istendi · Onay bekliyor" with
 * "İsteği geri al". The ticket and the money stay as they are until then.
 */
export function CikisDuzeltIstegi({ bilet }: { bilet: Bilet }) {
  const { data: talep } = useCikisDuzeltTalebi(bilet.id, bilet.durum === 'KAPALI')
  const geriAl = useCikisDuzeltGeriAl()
  const [hata, setHata] = useState<string | null>(null)
  if (!talep) return null

  const parcalar = [
    talep.cikis_at ? `Çıkış ${formatTam(talep.cikis_at)}` : null,
    talep.yeni_ucret_kurus != null ? `Ücret ${formatTL(talep.yeni_ucret_kurus)}` : null,
  ].filter(Boolean)

  return (
    <div role="status" className="rounded-field bg-warn-soft px-4 py-3 text-warn">
      <p className="text-body font-semibold">Çıkış düzenlemesi istendi · Onay bekliyor</p>
      {parcalar.length > 0 && <p className="mt-0.5 text-label tnum">{parcalar.join(' · ')}</p>}
      <p className="mt-0.5 text-label">{talep.sebep}</p>
      <button
        type="button"
        disabled={geriAl.isPending}
        onClick={() => {
          setHata(null)
          geriAl.mutate(
            { talep_id: talep.id, bilet_id: bilet.id },
            { onError: (e) => setHata(rpcErrorText(e, 'İstek geri alınamadı.')) },
          )
        }}
        className="mt-1 min-h-[44px] text-body font-medium underline"
      >
        İsteği geri al
      </button>
      {hata && (
        <p role="alert" className="text-label text-danger">
          {hata}
        </p>
      )}
    </div>
  )
}
