import { useEffect, useState } from 'react'
import { Button, Card, Input, ScreenHeader } from '../../components/ui/primitives'
import { Toggle } from '../../components/ui/Toggle'
import { useProfilGuncelle } from './api'
import { useOnayAcik } from '../gise/api'
import { useAuth } from '../../app/providers/AuthProvider'
import { isDarkMode, setDarkMode } from '../../lib/theme'
import { disablePush, enablePush, getPushSubscription, pushSupported } from '../../lib/push'
import { isYonetici } from '../../lib/rbac'
import { rpcErrorText } from '../../lib/errors'
import { BildirimAyarlari } from './BildirimAyarlari'
import { IconAy, IconGunes, IconZil, IconZilKapali } from '../../components/ui/icons'

export default function Ayarlar() {
  const { profile, refreshProfile, signOut } = useAuth()
  const guncelle = useProfilGuncelle()
  const yonetici = isYonetici(profile)
  const onayAcik = useOnayAcik() // 127: no Onay, no "Onay bekleyen" toggle

  const [ad, setAd] = useState(profile?.ad_soyad ?? '')
  const [karanlik, setKaranlik] = useState(isDarkMode())
  const [pushAcik, setPushAcik] = useState(false)
  const [pushMesaj, setPushMesaj] = useState<string | null>(null)
  const [hata, setHata] = useState<string | null>(null)
  const [kaydedildi, setKaydedildi] = useState(false)

  useEffect(() => {
    setAd(profile?.ad_soyad ?? '')
  }, [profile?.ad_soyad])

  useEffect(() => {
    void getPushSubscription().then((s) => setPushAcik(Boolean(s)))
  }, [])

  const prefs = (profile?.notif_prefs ?? {}) as Record<string, boolean>

  async function adKaydet() {
    setHata(null)
    try {
      await guncelle.mutateAsync({ ad_soyad: ad.trim() })
      await refreshProfile()
      setKaydedildi(true)
      setTimeout(() => setKaydedildi(false), 2500)
    } catch (err) {
      setHata(rpcErrorText(err, 'Kaydedilemedi.'))
    }
  }

  async function pushDegistir(acik: boolean) {
    setPushMesaj(null)
    if (!acik) {
      await disablePush()
      setPushAcik(false)
      return
    }
    const sonuc = await enablePush()
    if (sonuc === 'ok') {
      setPushAcik(true)
    } else if (sonuc === 'denied') {
      setPushMesaj('İzin verilmedi. Tarayıcı ayarlarından açın.')
    } else {
      setPushMesaj('Bu telefon desteklemiyor. iPhone’da önce Ana Ekrana ekleyin.')
    }
  }

  return (
    <div>
      {/* "Profil", not "Ayarlar": the car park's own settings are a
          different screen (/yonetim/ayarlar), and two things called Ayarlar
          is how someone ends up changing capacity when they meant to change
          their name. Back goes where the screen was entered from — a
          Yönetici arrives from the Yönetim menu, a Personel from Gişe. */}
      <ScreenHeader title="Profil" back={yonetici ? '/yonetim' : '/gise'} />

      <div className="space-y-4 px-5">
        {/* ---- profile ------------------------------------------------ */}
        <Card>
          <p className="mb-3 text-label font-medium tracking-wide text-faint uppercase">Profil</p>
          <Input label="Ad Soyad" value={ad} onChange={(e) => setAd(e.target.value)} maxLength={80} />
          <div className="mt-3 flex items-center gap-3">
            <Button
              variant="secondary"
              onClick={() => void adKaydet()}
              loading={guncelle.isPending}
              disabled={ad.trim() === (profile?.ad_soyad ?? '')}
            >
              Kaydet
            </Button>
            {kaydedildi && <span className="text-label text-success">Kaydedildi</span>}
          </div>
          <p className="mt-3 text-label text-faint">
            Rolünüz: {profile?.rol === 'YONETICI' ? 'Yönetici' : 'Personel'}
          </p>
        </Card>

        {/* ---- appearance --------------------------------------------- */}
        <Card>
          <p className="mb-1 text-label font-medium tracking-wide text-faint uppercase">Görünüm</p>
          <Toggle
            checked={karanlik}
            onChange={(v) => {
              setDarkMode(v)
              setKaranlik(v)
            }}
            label="Koyu mod"
          />
          <p className="mt-1 flex items-center gap-1.5 text-label text-faint">
            {karanlik ? <IconAy size={14} /> : <IconGunes size={14} />}
            {karanlik ? 'Koyu tema açık' : 'Açık tema'}
          </p>
        </Card>

        {/* ---- push ---------------------------------------------------- */}
        {/* Owner 17.12: no push card and no link to the feed (the bell on
            every screen opens it). This phone's push is a status with one
            button, not a switch (owner 17.12, design "A"): Açık + Kapat, or a
            yellow Kapalı + Aç. */}
        <div className={`rounded-card px-4 py-3 ${pushAcik ? 'border border-border bg-surface' : 'bg-warn-soft'}`}>
          <div className="flex items-center gap-3">
            {pushAcik ? (
              <IconZil size={22} className="shrink-0 text-success" />
            ) : (
              <IconZilKapali size={22} className="shrink-0 text-warn" />
            )}
            <div className="min-w-0 flex-1">
              <p className="text-body font-semibold text-ink">Anlık bildirim</p>
              <p className={`text-label font-semibold ${pushAcik ? 'text-success' : 'text-warn'}`}>
                {!pushSupported() ? 'Bu telefon desteklemiyor' : pushAcik ? 'Açık' : 'Kapalı'}
              </p>
            </div>
            {pushSupported() && (
              <Button variant={pushAcik ? 'secondary' : 'primary'} onClick={() => void pushDegistir(!pushAcik)}>
                {pushAcik ? 'Kapat' : 'Aç'}
              </Button>
            )}
          </div>
          {pushMesaj && <p className="mt-2 text-label text-warn">{pushMesaj}</p>}
        </div>

        <BildirimAyarlari
          prefs={prefs}
          yonetici={yonetici}
          onayAcik={onayAcik}
          onKaydedildi={refreshProfile}
          onHata={setHata}
        />

        {hata && (
          <p role="alert" className="rounded-card bg-danger-soft px-4 py-3 text-body text-danger">
            {hata}
          </p>
        )}

        <div className="safe-bottom pt-2">
          <Button variant="secondary" size="lg" block onClick={() => void signOut()}>
            Çıkış Yap
          </Button>
        </div>
      </div>
    </div>
  )
}
