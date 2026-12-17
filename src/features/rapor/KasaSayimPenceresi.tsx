import { useEffect, useState } from 'react'
import { FormModal } from '../../components/ui/FormModal'
import { formatTL, parseTLToKurus } from '../../lib/money'
import { rpcErrorText } from '../../lib/errors'
import { useVardiyaKapat, useVardiyaOzetim } from '../vardiya/api'
import { useKasaSay, useRaporGunu } from './api'
import { gunBasligi } from './takvim'
import { sayimGirdisi } from './sayimForm'
import { NotAlani, TutarAlani, farkRengi } from './SayimParcalari'
import { TahsilatKarti } from './TahsilatKartiKutusu'
import { farkCumlesi } from './tahsilatKarti'

/**
 * Kasayı say as a pop-up over that day's Rapor page (owner 16.12, "A"): the
 * day's tahsilat card, then the amount and a note. When it saves it closes
 * and the count shows at the bottom of the day's page (Rapor). No Kasa /
 * Vardiya screen on the way.
 *
 * Personel: `kasa_say`, blind (no expected amount, no difference; 123).
 * Yönetici: still `vardiya_kapat` underneath (the shift is plumbing, always
 * open since 085): "olması gereken" and the live difference come from the
 * open shift. The next shift opens with the Açılış nakdi setting (Otopark
 * ayarları); the "what stays in the drawer" field is gone (owner 16.12).
 */
export function KasaSayimPenceresi({
  open,
  onOpenChange,
  gun,
  yonetici,
  onKaydedildi,
}: {
  open: boolean
  onOpenChange: (open: boolean) => void
  /** The day this count lands on (the Istanbul calendar date). */
  gun: string
  yonetici: boolean
  onKaydedildi: () => void
}) {
  const { data: v } = useRaporGunu(open ? gun : undefined)
  const { data: ozet } = useVardiyaOzetim()
  const say = useKasaSay()
  const kapat = useVardiyaKapat()
  const [tutar, setTutar] = useState('')
  const [not, setNot] = useState('')
  const [hata, setHata] = useState<string | null>(null)

  // A fresh form each time it opens.
  useEffect(() => {
    if (open) {
      setTutar('')
      setNot('')
      setHata(null)
    }
  }, [open])

  const beklenen = ozet ? ozet.acilis_nakit_kurus + ozet.nakit_kurus : null
  const sayilan = parseTLToKurus(tutar)
  const fark = yonetici && beklenen !== null && sayilan !== null && tutar.trim() !== '' ? sayilan - beklenen : null

  const gonder = () => {
    const g = sayimGirdisi(tutar, parseTLToKurus)
    if ('hata' in g) {
      setHata(g.hata)
      return
    }
    setHata(null)
    const bitti = () => {
      onOpenChange(false)
      onKaydedildi()
    }
    if (yonetici) {
      if (!ozet) {
        setHata('Kasa şu an sayılamıyor. Birazdan tekrar deneyin.')
        return
      }
      void kapat
        .mutateAsync({ sayilan: g.kurus, notlar: not.trim() || null })
        .then(bitti)
        .catch((e) => setHata(rpcErrorText(e, 'Sayım kaydedilemedi.')))
    } else {
      say.mutate(
        { sayilanKurus: g.kurus, not },
        { onSuccess: bitti, onError: (e) => setHata(rpcErrorText(e, 'Sayım kaydedilemedi.')) },
      )
    }
  }

  return (
    <FormModal
      open={open}
      onOpenChange={onOpenChange}
      title="Kasa sayımı"
      submitLabel={yonetici ? 'Kasayı say' : 'Sayımı kaydet'}
      onSubmit={gonder}
      loading={say.isPending || kapat.isPending}
      error={hata}
    >
      <p className="text-label text-faint">{gunBasligi(gun, gun).alt}, 21:00</p>
      {v && <TahsilatKarti v={v} kucuk />}
      {yonetici && beklenen !== null && (
        <div className="flex items-baseline justify-between gap-3 rounded-field bg-field px-3.5 py-2.5">
          <span className="text-body text-faint">Olması gereken nakit</span>
          <span className="text-lead font-semibold text-ink tnum">{formatTL(beklenen)}</span>
        </div>
      )}
      <div>
        <TutarAlani
          label={yonetici ? 'Sayılan nakit' : 'Kasadaki nakit'}
          value={tutar}
          onChange={(t) => {
            setTutar(t)
            setHata(null)
          }}
          hint={yonetici ? undefined : 'Kasada ne varsa, açılış nakdi dahil.'}
        />
        {fark !== null && (
          <p className={`mt-1.5 text-label font-semibold tnum ${farkRengi(fark)}`}>{farkCumlesi(fark, formatTL)}</p>
        )}
      </div>
      <NotAlani label="Not" soluk="isteğe bağlı" value={not} onChange={setNot} />
      {!yonetici && <p className="text-center text-label text-faint">Yönetici onaylayınca kesinleşir.</p>}
    </FormModal>
  )
}
