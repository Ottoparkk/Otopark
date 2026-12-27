import { useState } from 'react'
import { Navigate, useNavigate, useParams, useSearchParams } from 'react-router'
import { useAuth } from '../../app/providers/AuthProvider'
import { isYonetici } from '../../lib/rbac'
import { formatTL, kurusToInput, parseTLToKurus } from '../../lib/money'
import { rpcErrorText } from '../../lib/errors'
import { Button, LoadError, ScreenHeader } from '../../components/ui/primitives'
import { Spinner } from '../../components/ui/Spinner'
import { formatSaat } from '../../lib/dates'
import { raporGunu, sayimSaati } from './gun'
import { gunBasligi } from './takvim'
import { useKasaSayimDuzelt, useRaporGunu } from './api'
import { duzeltmeGirdisi } from './sayimForm'
import { NotAlani, SayimKutusu, TutarAlani } from './SayimParcalari'
import type { RaporSayim } from './types'

const GUN_RE = /^\d{4}-\d{2}-\d{2}$/

/**
 * Sayımı düzelt (board Personel-duzelt), both roles. The route carries only
 * the count's id, so the day rides in `?gun=` (Rapor's pen link adds it); the
 * count itself comes from rapor_gunu for that day. Still blind for Personel.
 * A Personel's correction waits for approval; a Yönetici's applies at once —
 * the server decides, the screen only words it.
 */
export default function SayimDuzelt() {
  const { id } = useParams()
  const [params] = useSearchParams()
  const param = params.get('gun')
  const gun = param && GUN_RE.test(param) ? param : undefined
  const { data: v, isPending, error, refetch } = useRaporGunu(gun)
  const geri = gun ? `/vardiya?gun=${gun}` : '/vardiya'

  // A bare link (no ?gun=) cannot find its count: go to Rapor instead of
  // showing "Yüklenemedi".
  if (!gun) return <Navigate to="/vardiya" replace />
  const sayim = v?.sayim && v.sayim.id === id ? v.sayim : null

  return (
    <div>
      <ScreenHeader
        title="Sayımı düzelt"
        subtitle={v ? gunMetni(gun, sayim) : undefined}
        back={geri}
      />
      <div className="px-5">
        {error ? (
          <LoadError error={error} onRetry={() => void refetch()} />
        ) : isPending ? (
          <div className="py-10">
            <Spinner label="Yükleniyor" />
          </div>
        ) : !sayim ? (
          <p className="text-body text-soft">Sayım bulunamadı.</p>
        ) : (
          <Form sayim={sayim} geri={geri} />
        )}
      </div>
    </div>
  )
}

/** "5 Aralık Cumartesi, 21:00" for today / yesterday, "26 Kasım, Perşembe, 21:00" before; counted earlier: that time. */
function gunMetni(gun: string, sayim: RaporSayim | null): string {
  const b = gunBasligi(gun, raporGunu(new Date()))
  const ad = b.baslik === 'Bugün' || b.baslik === 'Dün' ? b.alt : `${b.baslik}, ${b.alt}`
  return `${ad}, ${sayimSaati(sayim ? formatSaat(sayim.sayim_at) : undefined)}`
}

function Form({ sayim, geri }: { sayim: RaporSayim; geri: string }) {
  const navigate = useNavigate()
  const { profile } = useAuth()
  const yonetici = isYonetici(profile)
  const duzelt = useKasaSayimDuzelt()
  const [tutar, setTutar] = useState(() => kurusToInput(sayim.sayilan_kurus))
  const [sebep, setSebep] = useState('')
  const [hata, setHata] = useState<string | null>(null)

  const gonder = () => {
    const g = duzeltmeGirdisi(tutar, sebep, sayim.sayilan_kurus, parseTLToKurus)
    if ('hata' in g) {
      setHata(g.hata)
      return
    }
    setHata(null)
    duzelt.mutate(
      { sayimId: sayim.id, yeniKurus: g.kurus, sebep: g.sebep },
      {
        // Back to Rapor for that day: a waiting correction shows its chip
        // there, a Yönetici's applied one shows the new amount and no chip.
        onSuccess: () => navigate(geri, { replace: true }),
        onError: (e) => setHata(rpcErrorText(e, 'Düzeltme kaydedilemedi.')),
      },
    )
  }

  return (
    <div className="flex flex-col gap-4">
      <SayimKutusu>
        <div className="flex justify-between gap-3 text-body text-soft tnum">
          <span>Kaydedilen</span>
          <span className="font-semibold">{formatTL(sayim.sayilan_kurus)}</span>
        </div>
        <TutarAlani label="Doğru tutar" value={tutar} onChange={setTutar} autoFocus />
        <NotAlani label="Sebep" value={sebep} onChange={setSebep} />
      </SayimKutusu>
      {hata && <p className="text-body text-danger">{hata}</p>}
      <Button size="lg" block loading={duzelt.isPending} onClick={gonder}>
        Düzeltmeyi gönder
      </Button>
      {!yonetici && (
        <p className="text-center text-label text-faint">Yönetici onaylayınca geçerli olur.</p>
      )}
    </div>
  )
}
