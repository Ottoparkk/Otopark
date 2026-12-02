import { useState, type ReactNode } from 'react'
import { useEkranDurumu } from '../../lib/useEkranDurumu'
import {
  Button,
  Card,
  Chip,
  EmptyState,
  Input,
  ListeDurumu,
  ScreenHeader,
  SegmentedControl,
} from '../../components/ui/primitives'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { KimSatirlari } from '../../components/ui/KimSatirlari'
import { IconAraba, IconCarpi, IconMisafir } from '../../components/ui/icons'
import {
  useBiletIptalOnayla,
  useBiletIptalReddet,
  useIptalTalepleri,
  useKararlar,
} from '../finans/api'
import { type Karar, type KararTur } from '../finans/kararlar'
import { BiletFoto } from '../gise/components'
import { useUcretOnizleme } from '../gise/api'
import { otoparkKurus, ticariUygulanan } from '../gise/yikama'
import { useAdlar } from '../yonetim/api'
import { formatTL } from '../../lib/money'
import { formatTam } from '../../lib/dates'
import { formatPlaka } from '../../lib/plaka'
import { kararKisileri } from '../../lib/kimYapti'
import { rpcErrorText } from '../../lib/errors'
import type { Bilet, OnayDurum } from '../../lib/types'
import { gunlereBol } from './gunler'
import {
  useKararBiletleri,
  useMisafirOnayla,
  useMisafirReddet,
  useMisafirTalepleri,
  useOtoparkOnayla,
  useOtoparkReddet,
  useOtoparkTalepleri,
  type KararBileti,
} from './api'

/**
 * Sorunlu olaylar (owner 02.12): everything that waits for the Yönetici's
 * decision, one tab per kind, opened from the button left of Gişe's
 * "Giriş". More kinds will come (owner), so the tabs are a grid of cards —
 * the Onay screen's design — that wraps.
 *
 *  - Bilet iptali — Personel's cancel requests on open tickets (050), moved
 *    here from Finans › Onay.
 *  - Otopark ücreti — Personel's requests to drop the parking fee while a
 *    wash is on (108). Until approved, the full fee stands.
 *  - Misafir & Sabit fiyatlı — Personel's requests to make the car a Misafir
 *    (free) or Sabit fiyatlı (109). Approval prices the ticket and adds the
 *    plate to Misafirler; until then the full fee stands.
 *
 * Each request shows the ticket's photo and who asked; lists are grouped by
 * Istanbul day, newest first. Yönetici only — the route guard says so and
 * every RPC behind it re-checks.
 */
type SorunluTur = KararTur

const TURLER: SorunluTur[] = ['BILET_IPTAL', 'OTOPARK', 'MISAFIR']

export default function SorunluOlaylar() {
  const iptaller = useIptalTalepleri()
  const otoparklar = useOtoparkTalepleri()
  const misafirler = useMisafirTalepleri()
  const adlar = useAdlar()
  const ad = (id: string | null | undefined) => (id ? (adlar.get(id) ?? 'Bilinmiyor') : 'Bilinmiyor')

  const [tur, setTur] = useEkranDurumu<SorunluTur>('sorunlu.tur', 'BILET_IPTAL', TURLER)
  const [sekme, setSekme] = useEkranDurumu<OnayDurum>('sorunlu.sekme', 'BEKLIYOR', [
    'BEKLIYOR',
    'ONAYLANDI',
    'REDDEDILDI',
  ])
  const bekleyen = sekme === 'BEKLIYOR'
  const [sonuc, setSonuc] = useState<string | null>(null)

  // ---- one dialog for both kinds -----------------------------------------
  const iptalOnayla = useBiletIptalOnayla()
  const iptalReddet = useBiletIptalReddet()
  const otoparkOnayla = useOtoparkOnayla()
  const otoparkReddet = useOtoparkReddet()
  const misafirOnayla = useMisafirOnayla()
  const misafirReddet = useMisafirReddet()
  const [soru, setSoru] = useState<{ b: Bilet; tur: SorunluTur; karar: 'ONAY' | 'RET' } | null>(null)
  const [sebep, setSebep] = useState('')
  const [hata, setHata] = useState<string | null>(null)

  function kapat() {
    setSoru(null)
    setSebep('')
    setHata(null)
  }

  function sor(b: Bilet, karar: 'ONAY' | 'RET') {
    setSebep('')
    setHata(null)
    setSonuc(null)
    setSoru({ b, tur, karar })
  }

  const sorgu = tur === 'BILET_IPTAL' ? iptaller : tur === 'OTOPARK' ? otoparklar : misafirler
  const tarih = (b: Bilet) =>
    tur === 'BILET_IPTAL' ? b.iptal_talebi_at : tur === 'OTOPARK' ? b.otopark_talebi_at : b.misafir_talebi_at
  const gunler = gunlereBol(sorgu.data ?? [], tarih)

  const sayi = (q: { error: unknown; isPending: boolean; data?: unknown[] }) =>
    q.error ? null : q.isPending ? undefined : (q.data?.length ?? 0)

  const islem = {
    BILET_IPTAL: { onay: iptalOnayla, ret: iptalReddet },
    OTOPARK: { onay: otoparkOnayla, ret: otoparkReddet },
    MISAFIR: { onay: misafirOnayla, ret: misafirReddet },
  }
  const yukleniyor = soru ? islem[soru.tur][soru.karar === 'ONAY' ? 'onay' : 'ret'].isPending : false

  function karar() {
    if (!soru) return
    setHata(null)
    const { b } = soru
    const { onay, ret } = islem[soru.tur]
    const is =
      soru.karar === 'ONAY'
        ? onay.mutateAsync(b.id).then(() => ONAY_SONUCU[soru.tur])
        : ret.mutateAsync({ id: b.id, sebep }).then(() => RET_SONUCU[soru.tur])
    void is
      .then((m) => {
        kapat()
        setSonuc(m)
      })
      .catch((e) => setHata(rpcErrorText(e, soru.karar === 'ONAY' ? 'Onaylanamadı.' : 'Reddedilemedi.')))
  }

  return (
    <div className="md:mx-auto md:max-w-[760px]">
      <ScreenHeader title="Sorunlu olaylar" back="/gise" />

      <div className="space-y-4 px-5">
        <div className="grid grid-cols-3 gap-2" role="group" aria-label="Olay türü">
          <KategoriKarti
            etiket="Bilet iptali"
            icon={<IconCarpi size={18} />}
            sayi={sayi(iptaller)}
            secili={tur === 'BILET_IPTAL'}
            onClick={() => {
              setTur('BILET_IPTAL')
              setSonuc(null)
            }}
          />
          <KategoriKarti
            etiket="Otopark ücreti kaldırma"
            icon={<IconAraba size={18} />}
            sayi={sayi(otoparklar)}
            secili={tur === 'OTOPARK'}
            onClick={() => {
              setTur('OTOPARK')
              setSonuc(null)
            }}
          />
          <KategoriKarti
            etiket="Misafir & Sabit fiyatlı"
            icon={<IconMisafir size={18} />}
            sayi={sayi(misafirler)}
            secili={tur === 'MISAFIR'}
            onClick={() => {
              setTur('MISAFIR')
              setSonuc(null)
            }}
          />
        </div>

        <SegmentedControl<OnayDurum>
          value={sekme}
          onChange={(v) => {
            setSekme(v)
            setSonuc(null)
          }}
          options={[
            { value: 'BEKLIYOR', label: 'Bekleyen' },
            { value: 'ONAYLANDI', label: 'Onaylanan' },
            { value: 'REDDEDILDI', label: 'Reddedilen' },
          ]}
        />

        {sonuc && <p className="text-body text-success">{sonuc}</p>}

        {!bekleyen ? (
          <KararListesi tur={tur} sonuc={sekme === 'ONAYLANDI' ? 'ONAY' : 'RET'} ad={ad} />
        ) : (
          <ListeDurumu
            pending={sorgu.isPending}
            error={sorgu.error}
            onRetry={() => void sorgu.refetch()}
            empty={gunler.length === 0}
            bos={
              <EmptyState
                icon={TUR_IKONU[tur]}
                title={BOS_BASLIK[tur]}
              />
            }
          >
            <GunluListe
              gunler={gunler}
              anahtar={(b) => b.id}
              satir={(b) =>
                tur === 'BILET_IPTAL' ? (
                  <IptalKarti b={b} ad={ad(b.iptal_talebi_by)} onOnay={() => sor(b, 'ONAY')} onRet={() => sor(b, 'RET')} />
                ) : tur === 'OTOPARK' ? (
                  <OtoparkKarti b={b} ad={ad(b.otopark_talebi_by)} onOnay={() => sor(b, 'ONAY')} onRet={() => sor(b, 'RET')} />
                ) : (
                  <MisafirKarti b={b} ad={ad(b.misafir_talebi_by)} onOnay={() => sor(b, 'ONAY')} onRet={() => sor(b, 'RET')} />
                )
              }
            />
          </ListeDurumu>
        )}
      </div>

      <ConfirmDialog
        open={soru?.karar === 'ONAY'}
        onOpenChange={kapat}
        title={
          soru?.tur === 'BILET_IPTAL'
            ? 'Bileti iptal et'
            : soru?.tur === 'MISAFIR'
              ? misafirBasligi(soru.b.misafir_talebi_kurus) + ' onaylansın mı?'
              : 'Otopark ücreti kaldırılsın mı?'
        }
        description={
          (soru ? formatPlaka(soru.b.plaka) : '') +
          (soru?.tur === 'BILET_IPTAL'
            ? ' bileti, personelin yazdığı sebeple iptal edilecek. Personele bildirilir.'
            : soru?.tur === 'MISAFIR'
              ? ' Misafirler listesine de eklenir. Personele bildirilir.'
              : ' — yalnızca oto yıkama alınır. Personele bildirilir.')
        }
        confirmLabel={soru?.tur === 'BILET_IPTAL' ? 'Onayla ve iptal et' : 'Onayla'}
        tone={soru?.tur === 'BILET_IPTAL' ? 'danger' : undefined}
        loading={yukleniyor}
        error={hata}
        onConfirm={karar}
      />

      <ConfirmDialog
        open={soru?.karar === 'RET'}
        onOpenChange={kapat}
        title={soru?.tur === 'BILET_IPTAL' ? 'İptal isteğini reddet' : 'İsteği reddet'}
        description={
          soru?.tur === 'BILET_IPTAL'
            ? 'Bilet açık kalacak; personele bildirilir.'
            : soru?.tur === 'MISAFIR'
              ? 'Tam ücret alınacak; personele bildirilir.'
              : 'Otopark ücreti alınacak; personele bildirilir.'
        }
        confirmLabel="Reddet"
        tone="danger"
        loading={yukleniyor}
        error={hata}
        onConfirm={karar}
      >
        <Input
          label="Sebep (isteğe bağlı)"
          value={sebep}
          onChange={(e) => setSebep(e.target.value)}
          placeholder="Personele bildirilir"
          maxLength={200}
        />
      </ConfirmDialog>
    </div>
  )
}

/** Day headings (Bugün / Dün / dd.mm.yyyy), then that day's cards. */
function GunluListe<T>({
  gunler,
  anahtar,
  satir,
}: {
  gunler: { gun: string; baslik: string; liste: T[] }[]
  anahtar: (x: T) => string
  satir: (x: T) => ReactNode
}) {
  return (
    <div className="space-y-5">
      {gunler.map((g) => (
        <section key={g.gun || 'tarihsiz'} aria-label={g.baslik}>
          <h2 className="mb-2 text-label font-semibold tracking-wide text-faint uppercase">{g.baslik}</h2>
          <ul className="space-y-3">
            {g.liste.map((x) => (
              <li key={anahtar(x)}>{satir(x)}</li>
            ))}
          </ul>
        </section>
      ))}
    </div>
  )
}

/**
 * One kind at the top of the screen.
 * `sayi`: a number, `undefined` while loading, `null` if the count failed.
 */
function KategoriKarti({
  etiket,
  icon,
  sayi,
  secili,
  onClick,
}: {
  etiket: string
  icon: ReactNode
  sayi: number | null | undefined
  secili: boolean
  onClick: () => void
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      aria-pressed={secili}
      className={[
        'flex min-h-[96px] flex-col items-start rounded-card border bg-surface p-3 text-left shadow-card',
        'transition-transform duration-100 active:scale-[0.98]',
        secili ? 'border-accent inset-ring-1 inset-ring-accent' : 'border-border',
      ].join(' ')}
    >
      <span className={secili ? 'text-accent' : 'text-faint'}>{icon}</span>
      <span className="mt-1.5 text-label leading-snug font-semibold text-ink">{etiket}</span>
      <span
        className={[
          'mt-auto pt-1 text-label tnum',
          sayi !== undefined && sayi !== null && sayi > 0 ? 'font-semibold text-warn' : 'text-faint',
        ].join(' ')}
      >
        {sayi === undefined ? '…' : sayi === null ? 'Yüklenemedi' : sayi + ' bekliyor'}
      </span>
    </button>
  )
}

function KararListesi({
  tur,
  sonuc,
  ad,
}: {
  tur: KararTur
  sonuc: 'ONAY' | 'RET'
  ad: (id: string | null) => string
}) {
  const q = useKararlar(tur, sonuc)
  const kararlar = q.data ?? []
  const biletler = useKararBiletleri(kararlar.map((k) => k.satir_id).filter((x): x is string => Boolean(x)))
  const gunler = gunlereBol(kararlar, (k) => k.karar_at)
  return (
    <ListeDurumu
      pending={q.isPending}
      error={q.error}
      onRetry={() => void q.refetch()}
      empty={kararlar.length === 0}
      bos={
        <EmptyState
          icon={TUR_IKONU[tur]}
          title={sonuc === 'ONAY' ? 'Onaylanan istek yok' : 'Reddedilen istek yok'}
        />
      }
    >
      <GunluListe
        gunler={gunler}
        anahtar={(k) => k.id}
        satir={(k) => (
          <KararKarti k={k} ad={ad} bilet={k.satir_id ? biletler.data?.get(k.satir_id) : undefined} />
        )}
      />
      {kararlar.length >= 50 && (
        <p className="pt-3 text-center text-label text-faint">Son 50 karar gösteriliyor.</p>
      )}
    </ListeDurumu>
  )
}

const TUR_ADI: Record<KararTur, string> = {
  BILET_IPTAL: 'Bilet iptali',
  OTOPARK: 'Otopark ücreti kaldırma',
  MISAFIR: 'Misafir & Sabit fiyatlı',
}

const TUR_IKONU: Record<KararTur, ReactNode> = {
  BILET_IPTAL: <IconCarpi size={22} />,
  OTOPARK: <IconAraba size={22} />,
  MISAFIR: <IconMisafir size={22} />,
}

const BOS_BASLIK: Record<KararTur, string> = {
  BILET_IPTAL: 'İptal isteği yok',
  OTOPARK: 'Otopark ücreti kaldırma isteği yok',
  MISAFIR: 'Misafir isteği yok',
}

const ONAY_SONUCU: Record<KararTur, string> = {
  BILET_IPTAL: 'Bilet iptal edildi.',
  OTOPARK: 'Otopark ücreti kaldırıldı.',
  MISAFIR: 'Onaylandı, plaka Misafirler listesine eklendi.',
}

const RET_SONUCU: Record<KararTur, string> = {
  BILET_IPTAL: 'İptal isteği reddedildi, bilet açık kaldı.',
  OTOPARK: 'İstek reddedildi, otopark ücreti alınacak.',
  MISAFIR: 'İstek reddedildi, tam ücret alınacak.',
}

/** 109: the kind is told by the price (097): 0 = Misafir, > 0 = Sabit fiyatlı. */
function misafirBasligi(kurus: number | null | undefined): string {
  return kurus ? 'Sabit fiyatlı' : 'Misafir'
}

/** 109: red Sabit fiyatlı with its price, yellow Misafir (097's colours). */
function MisafirCipi({ kurus }: { kurus: number | null | undefined }) {
  return kurus ? (
    <Chip tone="danger" size="sm">
      Sabit fiyatlı · {formatTL(kurus)}
    </Chip>
  ) : (
    <Chip tone="sari" size="sm">
      Misafir
    </Chip>
  )
}

function KararKarti({ k, ad, bilet }: { k: Karar; ad: (id: string | null) => string; bilet?: KararBileti }) {
  return (
    <Card>
      {bilet && (
        <div className="mb-3">
          <BiletFoto bilet={bilet} />
        </div>
      )}
      <p className="truncate text-body font-semibold text-ink">
        {k.plaka ? formatPlaka(k.plaka) : 'Plaka yok'}
        <span className="ml-2 text-label font-medium text-faint">{TUR_ADI[k.tur]}</span>
      </p>
      {/* 063: "İsteyen" and "Onaylayan"/"Reddeden", the decision's time on
          the latter. An id that no longer resolves reads "Bilinmiyor". */}
      <KimSatirlari
        className="mt-1"
        satirlar={kararKisileri({
          sonuc: k.sonuc,
          karar_at: k.karar_at,
          isteyen: k.talep_eden ? ad(k.talep_eden) : null,
          karar_veren: k.karar_veren ? ad(k.karar_veren) : null,
        })}
      />
      {k.tur === 'MISAFIR' && (
        <div className="mt-2">
          <MisafirCipi kurus={k.kurus} />
        </div>
      )}
      {k.sebep && <p className="mt-2 text-label text-faint">Sebep: {k.sebep}</p>}
      {k.ret_sebep && <p className="mt-2 text-label text-danger">Ret sebebi: {k.ret_sebep}</p>}
    </Card>
  )
}

/** The frame both request cards share: photo, plate + kind, time, who asked. */
function IstekKarti({
  b,
  tur,
  zaman,
  ad,
  children,
  onayEtiketi,
  onOnay,
  onRet,
}: {
  b: Bilet
  tur: KararTur
  zaman: string | null | undefined
  ad: string
  children: ReactNode
  onayEtiketi: string
  onOnay: () => void
  onRet: () => void
}) {
  return (
    <Card>
      <div className="mb-3">
        <BiletFoto bilet={b} />
      </div>
      <p className="truncate text-body font-semibold text-ink">
        {formatPlaka(b.plaka)}
        <span className="ml-2 text-label font-medium text-faint">{TUR_ADI[tur]}</span>
      </p>
      {zaman && <p className="mt-0.5 text-label text-faint tnum">{formatTam(zaman)}</p>}
      <KimSatirlari className="mt-1" satirlar={[{ etiket: 'İsteyen', ad, zaman: null }]} />

      {children}

      {/* Its own verbs: one ticket, one decision. */}
      <div className="mt-4 flex items-center gap-2">
        <Button className="flex-1" onClick={onOnay}>
          {onayEtiketi}
        </Button>
        <Button variant="secondary" onClick={onRet}>
          Reddet
        </Button>
      </div>
    </Card>
  )
}

function IptalKarti({ b, ad, onOnay, onRet }: { b: Bilet; ad: string; onOnay: () => void; onRet: () => void }) {
  return (
    <IstekKarti b={b} tur="BILET_IPTAL" zaman={b.iptal_talebi_at} ad={ad} onayEtiketi="Onayla ve iptal et" onOnay={onOnay} onRet={onRet}>
      <div className="mt-3 space-y-1.5 border-t border-divider pt-3">
        <Satir k="Giriş" v={formatTam(b.giris_at)} />
      </div>
      {b.iptal_talebi_sebep && (
        <p className="mt-3 rounded-field bg-field px-3 py-2 text-label text-soft">{b.iptal_talebi_sebep}</p>
      )}
    </IstekKarti>
  )
}

/** 108: what the drop would save — the live parking part — and the wash that stays. */
function OtoparkKarti({ b, ad, onOnay, onRet }: { b: Bilet; ad: string; onOnay: () => void; onRet: () => void }) {
  const canli = useUcretOnizleme(b)
  const otopark =
    canli.data === undefined
      ? '—'
      : formatTL(
          otoparkKurus(
            canli.data,
            b.yikama_kurus ?? null,
            ticariUygulanan({
              abonman_id: b.abonman_id,
              misafir_kurus: b.misafir_kurus ?? null,
              anlasma_kurus: b.anlasma_kurus ?? null,
              ticari_kurus: b.ticari_kurus ?? null,
              giris_modu: b.giris_modu ?? null,
            }),
          ),
        )
  return (
    <IstekKarti b={b} tur="OTOPARK" zaman={b.otopark_talebi_at} ad={ad} onayEtiketi="Onayla" onOnay={onOnay} onRet={onRet}>
      <div className="mt-3 space-y-1.5 border-t border-divider pt-3">
        <Satir k="Giriş" v={formatTam(b.giris_at)} />
        <Satir k="Otopark (kalkacak)" v={otopark} />
        <Satir k="Oto yıkama" v={b.yikama_kurus ? formatTL(b.yikama_kurus) : '—'} />
      </div>
    </IstekKarti>
  )
}

/** 109: the requested kind and price, the reason, and what is owed now. */
function MisafirKarti({ b, ad, onOnay, onRet }: { b: Bilet; ad: string; onOnay: () => void; onRet: () => void }) {
  const canli = useUcretOnizleme(b)
  return (
    <IstekKarti b={b} tur="MISAFIR" zaman={b.misafir_talebi_at} ad={ad} onayEtiketi="Onayla" onOnay={onOnay} onRet={onRet}>
      <div className="mt-2">
        <MisafirCipi kurus={b.misafir_talebi_kurus} />
      </div>
      <div className="mt-3 space-y-1.5 border-t border-divider pt-3">
        <Satir k="Giriş" v={formatTam(b.giris_at)} />
        <Satir k="Şu anki ücret" v={canli.data === undefined ? '—' : formatTL(canli.data)} />
        {b.yikama_kurus ? <Satir k="Oto yıkama (kalır)" v={formatTL(b.yikama_kurus)} /> : null}
      </div>
      {b.misafir_talebi_sebep && (
        <p className="mt-3 rounded-field bg-field px-3 py-2 text-label text-soft">{b.misafir_talebi_sebep}</p>
      )}
    </IstekKarti>
  )
}

function Satir({ k, v }: { k: string; v: string }) {
  return (
    <div className="flex items-baseline justify-between gap-3">
      <span className="text-label text-faint">{k}</span>
      <span className="text-body font-medium text-ink tnum">{v}</span>
    </div>
  )
}
