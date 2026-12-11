import { useState } from 'react'
import { useNavigate, useParams } from 'react-router'
import { LoadError, ScreenHeader } from '../../components/ui/primitives'
import { Spinner } from '../../components/ui/Spinner'
import { AltSayfa } from '../../components/ui/AltSayfa'
import {
  IconAraba,
  IconAy,
  IconCikis,
  IconGiris,
  IconGunes,
  IconIleri,
  IconOnay,
  IconUyari,
} from '../../components/ui/icons'
import { HalkaGrafik } from './charts'
import { useGunRaporu, type GunRaporuVardiya } from './api'
import { useOnayAcik } from '../gise/api'
import { useRaporGunu } from '../rapor/api'
import { useProfiller } from '../yonetim/api'
import { gecenGunMetni, gunEtiketi, vardiyaEtiketi, vardiyaTuru, yuzdeFark } from './vardiyaEtiket'
import {
  AraclarListesi,
  Chip,
  Deger,
  IslemlerListesi,
  KarsilastirmaChip,
  SATIR_RENK,
  Satir,
  kisaTL,
} from './raporParcalari'
import { raporGunu } from '../rapor/gun'
import { gunAdi, gunKaydir } from '../rapor/takvim'

const GUN_RE = /^\d{4}-\d{2}-\d{2}$/

type Sayfa = 'araclar' | 'dikkat' | null

/**
 * One day (087; owner 28.11: "how the whole day went"). Since 124 the day is
 * the Rapor's 21:00 day, D−1 21:00 → D 21:00 Istanbul; the heading says so. The same Rocket Money shape as the shift report: one number
 * with a comparison, one chart, short rows, and the day's shifts — each
 * opening its own report, where the cash count lives.
 */
export default function GunRaporu() {
  const { gun: param } = useParams()
  const gun = param && GUN_RE.test(param) ? param : undefined
  const navigate = useNavigate()
  const onayAcik = useOnayAcik() // 127
  const { data: r, isPending, error, refetch } = useGunRaporu(gun)
  // The week-ago figure comes from rapor_gunu: the same 21:00 window as
  // gun_raporu's total (gun_toplamlari is a calendar day — mixing the two
  // compared different windows).
  const { data: rapor } = useRaporGunu(gun)
  const { data: profiller = [] } = useProfiller()
  const [sayfa, setSayfa] = useState<Sayfa>(null)

  // The Rapor's today: after 21:00 it is already tomorrow's date.
  const bugun = raporGunu(new Date())
  const ad = (pid: string | null) =>
    pid === null ? 'Sistem' : profiller.find((p) => p.id === pid)?.ad_soyad || 'Bilinmiyor'

  if (!gun) {
    return (
      <div className="px-5">
        <ScreenHeader title="Günlük rapor" back="/vardiya" />
        <LoadError error={new Error('Geçersiz tarih.')} onRetry={() => navigate('/vardiya')} />
      </div>
    )
  }
  if (isPending) {
    return (
      <div className="py-20">
        <Spinner label="Rapor yükleniyor" />
      </div>
    )
  }
  if (error || !r) {
    return (
      <div className="px-5">
        <ScreenHeader title="Günlük rapor" back="/vardiya" />
        <LoadError error={error} onRetry={() => void refetch()} />
      </div>
    )
  }

  const buGun = gun === bugun
  const kars = rapor ? yuzdeFark(r.toplam.toplam, rapor.onceki_toplam) : null
  // Back to the Rapor on this same day (no param = today, which rolls over).
  const geri = buGun ? '/vardiya' : `/vardiya?gun=${gun}`

  return (
    <div className="pb-8">
      <ScreenHeader
        title={gunEtiketi(gun, bugun)}
        subtitle={`${gunAdi(gunKaydir(gun, -1))} 21:00 → ${gunAdi(gun)} 21:00`}
        back={geri}
      />

      <div className="space-y-4 px-5">
        {/* ---- hero: the day's number and the week-ago comparison */}
        <div className="pt-1 pb-2">
          <p className="text-hero font-semibold text-ink tnum">{kisaTL(r.toplam.toplam)}</p>
          <p className="mt-1.5 text-body text-soft">
            {r.vardiyalar.length} vardiya{buGun ? ' · devam ediyor' : ''}
          </p>
          {kars && (
            <KarsilastirmaChip
              className="mt-2.5"
              kars={kars}
              metin={buGun ? `${gecenGunMetni(gun)}, bu saate kadar` : gecenGunMetni(gun)}
            />
          )}
        </div>

        {/* ---- the chart: how it was paid */}
        <div className="rounded-card border border-border bg-surface p-4 shadow-card">
          <HalkaGrafik
            buyuk
            dilimler={[
              { etiket: 'Nakit', deger: r.toplam.nakit, renk: 'text-nakit', gosterim: kisaTL(r.toplam.nakit) },
              { etiket: 'Kart', deger: r.toplam.kart, renk: 'text-kart', gosterim: kisaTL(r.toplam.kart) },
              { etiket: 'Havale', deger: r.toplam.havale, renk: 'text-havale', gosterim: kisaTL(r.toplam.havale) },
            ]}
          />
        </div>

        {/* ---- the rows; details one tap deeper */}
        <div className="divide-y divide-divider overflow-hidden rounded-card border border-border bg-surface shadow-card">
          <Satir
            ikon={<IconGiris size={20} />}
            renk={SATIR_RENK.giren}
            etiket={
              <>
                Giren araçlar
                {r.giris.kamera > 0 && (
                  <span className="text-label text-faint"> · {r.giris.kamera} kamera</span>
                )}
              </>
            }
            deger={<Deger>{r.giris.toplam}</Deger>}
          />
          <Satir
            ikon={<IconCikis size={20} />}
            renk={SATIR_RENK.cikan}
            etiket="Çıkan araçlar"
            deger={<Deger>{r.biletler.length}</Deger>}
            onClick={r.biletler.length > 0 ? () => setSayfa('araclar') : undefined}
          />
          <Satir
            ikon={<IconAraba size={20} />}
            renk={SATIR_RENK.iceride}
            etiket={buGun ? 'İçeride' : 'Gün sonunda içeride'}
            deger={<Deger>{r.iceride} araç</Deger>}
          />
          {/* 127: only while Tahsilat onayı is on — off, nothing ever waits. */}
          {onayAcik && (
            <Satir
              ikon={<IconOnay size={20} />}
              renk={SATIR_RENK.onay}
              etiket="Onay bekleyen"
              deger={<Deger>{r.onay.adet > 0 ? `${r.onay.adet} · ${kisaTL(r.onay.tutar)}` : 'Yok'}</Deger>}
              onClick={() => navigate('/finans/onay')}
            />
          )}
          {r.islemler.length > 0 && (
            <Satir
              ikon={<IconUyari size={20} />}
              renk={SATIR_RENK.dikkat}
              etiket="Dikkat"
              deger={<Chip sinif="bg-sari-soft text-sari">{r.islemler.length}</Chip>}
              onClick={() => setSayfa('dikkat')}
            />
          )}
        </div>

        {/* ---- the day's shifts; each opens its own report */}
        {r.vardiyalar.length > 0 && (
          <section>
            <h2 className="mb-2 px-1 text-label font-medium text-soft">Vardiyalar</h2>
            <div className="divide-y divide-divider overflow-hidden rounded-card border border-border bg-surface shadow-card">
              {r.vardiyalar.map((v) => (
                <VardiyaSatiri key={v.id} v={v} onClick={() => navigate(`/vardiya/${v.id}`)} />
              ))}
            </div>
          </section>
        )}
      </div>

      <AltSayfa
        open={sayfa === 'araclar'}
        onOpenChange={(o) => !o && setSayfa(null)}
        baslik={`Çıkan araçlar (${r.biletler.length})`}
        zemin="sayfa"
      >
        <AraclarListesi biletler={r.biletler} onAc={(id) => navigate(`/gise/bilet/${id}`)} />
      </AltSayfa>

      <AltSayfa
        open={sayfa === 'dikkat'}
        onOpenChange={(o) => !o && setSayfa(null)}
        baslik="Dikkat"
        aciklama="Bu gündeki olağan dışı işlemler ve kimin yaptığı."
      >
        <IslemlerListesi islemler={r.islemler} ad={ad} />
      </AltSayfa>
    </div>
  )
}

/** A shift of the day: when, who, its own total, and the cash difference if counted. */
function VardiyaSatiri({ v, onClick }: { v: GunRaporuVardiya; onClick: () => void }) {
  const gunduz = vardiyaTuru(v.acilis_at) === 'Gündüz'
  const fark = v.sayilan_nakit_kurus === null ? null : v.fark_kurus
  return (
    <button
      type="button"
      onClick={onClick}
      className="flex min-h-[64px] w-full items-center gap-3 px-4 py-3 text-left active:bg-field"
    >
      <span
        className={`flex size-9 shrink-0 items-center justify-center rounded-field ${
          gunduz ? 'bg-warn-dolu/90 text-on-brand' : 'bg-kart-dolu/90 text-on-brand'
        }`}
      >
        {gunduz ? <IconGunes size={19} /> : <IconAy size={19} />}
      </span>
      <div className="min-w-0 flex-1">
        <p className="truncate text-body font-semibold text-ink">
          {vardiyaEtiketi(v.acilis_at, v.kapanis_at, { kisa: true })}
        </p>
        <p className="truncate text-label text-faint">
          {v.personel_ad || (v.personel_id ? 'Bilinmiyor' : 'Otomatik')}
          {v.kapanis_at === null ? ' · devam ediyor' : ''}
        </p>
      </div>
      <div className="shrink-0 text-right">
        <p className="text-body font-semibold text-ink tnum">{kisaTL(v.toplam)}</p>
        {fark !== null && (
          <p
            className={`text-label font-medium tnum ${
              fark === 0 ? 'text-success' : fark < 0 ? 'text-danger' : 'text-warn'
            }`}
          >
            {fark === 0 ? 'Tutuyor' : `${fark > 0 ? '+' : ''}${kisaTL(fark)}`}
          </p>
        )}
      </div>
      <IconIleri size={17} className="shrink-0 text-faint" />
    </button>
  )
}
