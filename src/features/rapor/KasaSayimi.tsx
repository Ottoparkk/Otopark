import { useEffect, useState } from 'react'
import { Link, Navigate } from 'react-router'
import { useAuth } from '../../app/providers/AuthProvider'
import { isYonetici } from '../../lib/rbac'
import { formatTL, parseTLToKurus } from '../../lib/money'
import { formatSaat } from '../../lib/dates'
import { rpcErrorText } from '../../lib/errors'
import { Button, Chip, LoadError, ScreenHeader } from '../../components/ui/primitives'
import { Spinner } from '../../components/ui/Spinner'
import { IconTik } from '../../components/ui/icons'
import { sayimGunu } from './gun'
import { gunBasligi } from './takvim'
import { useKasaSay, useRaporGunu } from './api'
import { sayimGirdisi } from './sayimForm'
import { NotAlani, SayimKutusu, TutarAlani } from './SayimParcalari'

/**
 * Personel's 21:00 till count (boards Personel-sayim / Personel-kaydedildi).
 * Blind on purpose: no expected amount, no difference — the server never sends
 * them to Personel. Open 20:30–23:59 Istanbul (kasa_say refuses outside); a
 * Yönetici counts through /vardiya/kasa instead.
 */
export default function KasaSayimi() {
  const { profile } = useAuth()
  if (isYonetici(profile)) return <Navigate to="/vardiya/kasa" replace />
  return <PersonelSayimi />
}

function PersonelSayimi() {
  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    const t = window.setInterval(() => setNow(new Date()), 30_000)
    return () => window.clearInterval(t)
  }, [])

  const gun = sayimGunu(now)
  const { data: v, isPending, error, refetch, dataUpdatedAt } = useRaporGunu(gun ?? undefined)
  const say = useKasaSay()

  const [tutar, setTutar] = useState('')
  const [not, setNot] = useState('')
  const [hata, setHata] = useState<string | null>(null)
  // What this screen just saved; a later visit reads the same from the server.
  const [yerel, setYerel] = useState<{ kurus: number; saat: string; at: number } | null>(null)

  // A rejected count is not live on the server (rapor_gunu leaves it out). The
  // local copy only stands in until the server has been read after the save;
  // from then on the server wins, so a rejection lets Personel count again.
  const sunucu = v?.sayim && v.sayim.durum !== 'REDDEDILDI' ? v.sayim : null
  const yerelGecerli = yerel !== null && dataUpdatedAt < yerel.at
  const kayit = yerel && yerelGecerli
    ? { kurus: yerel.kurus, saat: yerel.saat, bekliyor: true }
    : sunucu
      ? {
          kurus: sunucu.sayilan_kurus,
          saat: formatSaat(sunucu.sayim_at),
          bekliyor: sunucu.durum === 'BEKLIYOR',
        }
      : null

  if (kayit) {
    return (
      <div className="flex min-h-dvh flex-col justify-center px-7 pb-28">
        <div className="flex size-16 items-center justify-center rounded-full bg-success-soft text-success">
          <IconTik size={32} />
        </div>
        <h1 className="mt-5 text-[1.625rem] leading-tight font-bold text-ink">Sayım kaydedildi</h1>
        <p className="mt-2 text-lead text-soft tnum">
          {formatTL(kayit.kurus)}, {kayit.saat}.
        </p>
        {kayit.bekliyor && (
          <div className="mt-3">
            <Chip tone="warn" className="font-semibold">
              Onay bekliyor
            </Chip>
          </div>
        )}
        <Link
          to="/gise"
          className="mt-7 flex min-h-[52px] items-center justify-center rounded-field border border-border bg-surface text-lead font-semibold text-accent active:bg-field"
        >
          Gişe'ye dön
        </Link>
      </div>
    )
  }

  const baslik = gun ? `${gunBasligi(gun, gun).alt}, 21:00` : undefined

  if (gun === null) {
    return (
      <div>
        <ScreenHeader title="Kasa sayımı" back="/gise" />
        <p className="px-5 text-body text-soft">Sayım 20:30'dan sonra yapılır.</p>
      </div>
    )
  }

  const gonder = () => {
    const g = sayimGirdisi(tutar, parseTLToKurus)
    if ('hata' in g) {
      setHata(g.hata)
      return
    }
    setHata(null)
    say.mutate(
      { sayilanKurus: g.kurus, not },
      {
        onSuccess: () => setYerel({ kurus: g.kurus, saat: formatSaat(new Date()), at: Date.now() }),
        onError: (e) => setHata(rpcErrorText(e, 'Sayım kaydedilemedi.')),
      },
    )
  }

  return (
    <div>
      <ScreenHeader title="Kasa sayımı" subtitle={baslik} back="/gise" />
      <div className="flex flex-col gap-4 px-5">
        {error ? (
          <LoadError error={error} onRetry={() => void refetch()} />
        ) : isPending ? (
          <div className="py-10">
            <Spinner label="Yükleniyor" />
          </div>
        ) : (
          <>
            <SayimKutusu>
              <TutarAlani
                label="Kasadaki nakit"
                value={tutar}
                onChange={setTutar}
                hint="Kasada ne varsa, açılış nakdi dahil."
                autoFocus
              />
              <NotAlani label="Not" soluk="isteğe bağlı" value={not} onChange={setNot} />
            </SayimKutusu>
            {hata && <p className="text-body text-danger">{hata}</p>}
            <Button size="lg" block loading={say.isPending} onClick={gonder}>
              Sayımı kaydet
            </Button>
            <p className="text-center text-label text-faint">Yönetici onaylayınca kesinleşir.</p>
          </>
        )}
      </div>
    </div>
  )
}
