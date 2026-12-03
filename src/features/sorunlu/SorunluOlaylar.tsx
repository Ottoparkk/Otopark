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
import { IconAraba, IconCarpi, IconCikis, IconKalem, IconMisafir, IconTakvim } from '../../components/ui/icons'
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
import { anlasmaBitis, anlasmaSureEtiketi, bitisMetni } from '../gise/anlasma'
import { ticariSecilebilir } from '../gise/duzelt'
import { useAdlar } from '../yonetim/api'
import { formatTL } from '../../lib/money'
import { formatTam } from '../../lib/dates'
import { formatPlaka } from '../../lib/plaka'
import { kararKisileri } from '../../lib/kimYapti'
import { rpcErrorText } from '../../lib/errors'
import { ODEME_ETIKET, type Bilet, type OnayDurum } from '../../lib/types'
import { gunlereBol } from './gunler'
import {
  useAnlasmaOnayla,
  useAnlasmaReddet,
  useAnlasmaTalepleri,
  useCikisDuzeltOnayla,
  useCikisDuzeltReddet,
  useCikisDuzeltTalepleri,
  useKararBiletleri,
  useMisafirOnayla,
  useMisafirReddet,
  useMisafirTalepleri,
  useOtoparkOnayla,
  useOtoparkReddet,
  useOtoparkTalepleri,
  useUcretOnayla,
  useUcretReddet,
  useUcretTalepleri,
  type CikisDuzeltBileti,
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
 *  - Anlaşmalı fiyat — Personel's deals (111). Approval sets the deal from
 *    the car's entry; until then the ticket's fee is unchanged.
 *  - Ücret değişikliği — Personel's hand-set fee on an open ticket (112).
 *    Approval makes it the whole fee; until then the tariff stands.
 *  - Çıkış düzenlemesi — Personel's Çıkışı düzelt on a closed ticket (114):
 *    services, payment, fee, exit time. Approval applies it as it stands
 *    then; until then the ticket and the money are unchanged.
 *
 * Each request shows the ticket's photo and who asked; lists are grouped by
 * Istanbul day, newest first. Yönetici only — the route guard says so and
 * every RPC behind it re-checks.
 */
type SorunluTur = KararTur

const TURLER: SorunluTur[] = ['BILET_IPTAL', 'OTOPARK', 'MISAFIR', 'ANLASMA', 'UCRET', 'CIKIS_DUZELT']

/** 114: the request riding on a row of the Çıkış düzenlemesi list. */
function duzeltTalebi(b: Bilet) {
  return (b as Partial<CikisDuzeltBileti>).duzelt_talebi ?? null
}

export default function SorunluOlaylar() {
  const iptaller = useIptalTalepleri()
  const otoparklar = useOtoparkTalepleri()
  const misafirler = useMisafirTalepleri()
  const anlasmalar = useAnlasmaTalepleri()
  const ucretler = useUcretTalepleri()
  const duzeltmeler = useCikisDuzeltTalepleri()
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
  const anlasmaOnayla = useAnlasmaOnayla()
  const anlasmaReddet = useAnlasmaReddet()
  const ucretOnayla = useUcretOnayla()
  const ucretReddet = useUcretReddet()
  const duzeltOnayla = useCikisDuzeltOnayla()
  const duzeltReddet = useCikisDuzeltReddet()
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

  const sorgu = {
    BILET_IPTAL: iptaller,
    OTOPARK: otoparklar,
    MISAFIR: misafirler,
    ANLASMA: anlasmalar,
    UCRET: ucretler,
    CIKIS_DUZELT: duzeltmeler,
  }[tur]
  const tarih = (b: Bilet) =>
    ({
      BILET_IPTAL: b.iptal_talebi_at,
      OTOPARK: b.otopark_talebi_at,
      MISAFIR: b.misafir_talebi_at,
      ANLASMA: b.anlasma_talebi_at,
      UCRET: b.ucret_talebi_at,
      CIKIS_DUZELT: duzeltTalebi(b)?.talep_at,
    })[tur]
  const gunler = gunlereBol<Bilet>(sorgu.data ?? [], tarih)

  const sayi = (q: { error: unknown; isPending: boolean; data?: unknown[] }) =>
    q.error ? null : q.isPending ? undefined : (q.data?.length ?? 0)

  const islem = {
    BILET_IPTAL: { onay: iptalOnayla, ret: iptalReddet },
    OTOPARK: { onay: otoparkOnayla, ret: otoparkReddet },
    MISAFIR: { onay: misafirOnayla, ret: misafirReddet },
    ANLASMA: { onay: anlasmaOnayla, ret: anlasmaReddet },
    UCRET: { onay: ucretOnayla, ret: ucretReddet },
    CIKIS_DUZELT: { onay: duzeltOnayla, ret: duzeltReddet },
  }
  const yukleniyor = soru ? islem[soru.tur][soru.karar === 'ONAY' ? 'onay' : 'ret'].isPending : false

  function karar() {
    if (!soru) return
    setHata(null)
    const { b } = soru
    const { onay, ret } = islem[soru.tur]
    // 114 decides the request (its own row); every other kind the ticket.
    const id = soru.tur === 'CIKIS_DUZELT' ? (duzeltTalebi(b)?.id ?? '') : b.id
    const is =
      soru.karar === 'ONAY'
        ? onay.mutateAsync(id).then(() => ONAY_SONUCU[soru.tur])
        : ret.mutateAsync({ id, sebep }).then(() => RET_SONUCU[soru.tur])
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
        {/* 111: two in a row, three is too narrow at 360 px; 114: six kinds, 2 × 3. */}
        <div className="grid grid-cols-2 gap-2" role="group" aria-label="Olay türü">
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
          <KategoriKarti
            etiket="Anlaşmalı fiyat"
            icon={<IconTakvim size={18} />}
            sayi={sayi(anlasmalar)}
            secili={tur === 'ANLASMA'}
            onClick={() => {
              setTur('ANLASMA')
              setSonuc(null)
            }}
          />
          <KategoriKarti
            etiket="Ücret değişikliği"
            icon={<IconKalem size={18} />}
            sayi={sayi(ucretler)}
            secili={tur === 'UCRET'}
            onClick={() => {
              setTur('UCRET')
              setSonuc(null)
            }}
          />
          <KategoriKarti
            etiket="Çıkış düzenlemesi"
            icon={<IconCikis size={18} />}
            sayi={sayi(duzeltmeler)}
            secili={tur === 'CIKIS_DUZELT'}
            onClick={() => {
              setTur('CIKIS_DUZELT')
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
                ) : tur === 'MISAFIR' ? (
                  <MisafirKarti b={b} ad={ad(b.misafir_talebi_by)} onOnay={() => sor(b, 'ONAY')} onRet={() => sor(b, 'RET')} />
                ) : tur === 'ANLASMA' ? (
                  <AnlasmaKarti b={b} ad={ad(b.anlasma_talebi_by)} onOnay={() => sor(b, 'ONAY')} onRet={() => sor(b, 'RET')} />
                ) : tur === 'UCRET' ? (
                  <UcretKarti b={b} ad={ad(b.ucret_talebi_by)} onOnay={() => sor(b, 'ONAY')} onRet={() => sor(b, 'RET')} />
                ) : (
                  <CikisDuzeltKarti
                    b={b}
                    ad={ad(duzeltTalebi(b)?.talep_eden)}
                    onOnay={() => sor(b, 'ONAY')}
                    onRet={() => sor(b, 'RET')}
                  />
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
              : soru?.tur === 'ANLASMA'
                ? 'Anlaşmalı fiyat onaylansın mı?'
                : soru?.tur === 'UCRET'
                  ? 'Ücret değişikliği onaylansın mı?'
                  : soru?.tur === 'CIKIS_DUZELT'
                    ? 'Çıkış düzenlemesi onaylansın mı?'
                    : 'Otopark ücreti kaldırılsın mı?'
        }
        description={
          (soru ? formatPlaka(soru.b.plaka) : '') +
          (soru?.tur === 'BILET_IPTAL'
            ? ' bileti, personelin yazdığı sebeple iptal edilecek. Personele bildirilir.'
            : soru?.tur === 'MISAFIR'
              ? ' Misafirler listesine de eklenir. Personele bildirilir.'
              : soru?.tur === 'ANLASMA'
                ? anlasmaOzeti(soru.b) + ' Personele bildirilir.'
                : soru?.tur === 'UCRET'
                  ? ` — ücret ${formatTL(soru.b.ucret_talebi_kurus ?? 0)} olur. Personele bildirilir.`
                  : soru?.tur === 'CIKIS_DUZELT'
                    ? ' bileti düzeltilir; ücret şimdiki duruma göre yeniden hesaplanır. Personele bildirilir.'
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
              : soru?.tur === 'ANLASMA'
                ? 'Anlaşma kurulmaz; personele bildirilir.'
                : soru?.tur === 'UCRET'
                  ? 'Tarife ücreti alınacak; personele bildirilir.'
                  : soru?.tur === 'CIKIS_DUZELT'
                    ? 'Bilet olduğu gibi kalır; personele bildirilir.'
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
  ANLASMA: 'Anlaşmalı fiyat',
  UCRET: 'Ücret değişikliği',
  CIKIS_DUZELT: 'Çıkış düzenlemesi',
}

const TUR_IKONU: Record<KararTur, ReactNode> = {
  BILET_IPTAL: <IconCarpi size={22} />,
  OTOPARK: <IconAraba size={22} />,
  MISAFIR: <IconMisafir size={22} />,
  ANLASMA: <IconTakvim size={22} />,
  UCRET: <IconKalem size={22} />,
  CIKIS_DUZELT: <IconCikis size={22} />,
}

const BOS_BASLIK: Record<KararTur, string> = {
  BILET_IPTAL: 'İptal isteği yok',
  OTOPARK: 'Otopark ücreti kaldırma isteği yok',
  MISAFIR: 'Misafir isteği yok',
  ANLASMA: 'Anlaşmalı fiyat isteği yok',
  UCRET: 'Ücret değişikliği isteği yok',
  CIKIS_DUZELT: 'Çıkış düzenlemesi isteği yok',
}

const ONAY_SONUCU: Record<KararTur, string> = {
  BILET_IPTAL: 'Bilet iptal edildi.',
  OTOPARK: 'Otopark ücreti kaldırıldı.',
  MISAFIR: 'Onaylandı, plaka Misafirler listesine eklendi.',
  ANLASMA: 'Anlaşmalı fiyat kuruldu.',
  UCRET: 'Ücret değiştirildi.',
  CIKIS_DUZELT: 'Çıkış düzeltildi.',
}

const RET_SONUCU: Record<KararTur, string> = {
  BILET_IPTAL: 'İptal isteği reddedildi, bilet açık kaldı.',
  OTOPARK: 'İstek reddedildi, otopark ücreti alınacak.',
  MISAFIR: 'İstek reddedildi, tam ücret alınacak.',
  ANLASMA: 'İstek reddedildi, anlaşma kurulmadı.',
  UCRET: 'İstek reddedildi, tarife ücreti alınacak.',
  CIKIS_DUZELT: 'İstek reddedildi, bilet aynı kaldı.',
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
      {k.tur === 'ANLASMA' && k.kurus ? (
        <div className="mt-2">
          <AnlasmaCipi kurus={k.kurus} saat={k.saat} />
        </div>
      ) : null}
      {(k.tur === 'UCRET' || k.tur === 'CIKIS_DUZELT') && (k.kurus !== null || k.cikis) ? (
        <div className="mt-2 space-y-1.5">
          {k.cikis ? <Satir k="Çıkış" v={formatTam(k.cikis)} /> : null}
          {k.kurus !== null ? <Satir k={k.tur === 'UCRET' ? 'İstenen ücret' : 'Ücret'} v={formatTL(k.kurus)} /> : null}
        </div>
      ) : null}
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

/** 111: "Anlaşma · 600,00 ₺ · 3 gün". */
function AnlasmaCipi({ kurus, saat }: { kurus: number; saat: number | null }) {
  return (
    <Chip tone="accent" size="sm">
      Anlaşma · {formatTL(kurus)}
      {saat ? ` · ${anlasmaSureEtiketi(saat)}` : ''}
    </Chip>
  )
}

/** " — 600,00 ₺, 05.12 13:03'e kadar." for the confirm dialog. */
function anlasmaOzeti(b: Bilet): string {
  if (!b.anlasma_talebi_kurus || !b.anlasma_talebi_saat) return ''
  return ` — ${formatTL(b.anlasma_talebi_kurus)}, ${bitisMetni(anlasmaBitis(b.giris_at, b.anlasma_talebi_saat))}’e kadar.`
}

/** 111: the requested price and length, its end, and what is owed now. */
function AnlasmaKarti({ b, ad, onOnay, onRet }: { b: Bilet; ad: string; onOnay: () => void; onRet: () => void }) {
  const canli = useUcretOnizleme(b)
  const saat = b.anlasma_talebi_saat ?? null
  return (
    <IstekKarti b={b} tur="ANLASMA" zaman={b.anlasma_talebi_at} ad={ad} onayEtiketi="Onayla" onOnay={onOnay} onRet={onRet}>
      {b.anlasma_talebi_kurus ? (
        <div className="mt-2">
          <AnlasmaCipi kurus={b.anlasma_talebi_kurus} saat={saat} />
        </div>
      ) : null}
      <div className="mt-3 space-y-1.5 border-t border-divider pt-3">
        <Satir k="Giriş" v={formatTam(b.giris_at)} />
        {saat ? <Satir k="Bitiş" v={bitisMetni(anlasmaBitis(b.giris_at, saat))} /> : null}
        <Satir k="Şu anki ücret" v={canli.data === undefined ? '—' : formatTL(canli.data)} />
        {b.anlasma_kurus ? <Satir k="Şimdiki anlaşma" v={formatTL(b.anlasma_kurus)} /> : null}
      </div>
    </IstekKarti>
  )
}

/** 112: the asked fee against what the tariff gives now. */
function UcretKarti({ b, ad, onOnay, onRet }: { b: Bilet; ad: string; onOnay: () => void; onRet: () => void }) {
  const canli = useUcretOnizleme(b)
  return (
    <IstekKarti b={b} tur="UCRET" zaman={b.ucret_talebi_at} ad={ad} onayEtiketi="Onayla" onOnay={onOnay} onRet={onRet}>
      <div className="mt-3 space-y-1.5 border-t border-divider pt-3">
        <Satir k="Giriş" v={formatTam(b.giris_at)} />
        <Satir k="Şu anki ücret" v={canli.data === undefined ? '—' : formatTL(canli.data)} />
        <Satir k="İstenen ücret" v={formatTL(b.ucret_talebi_kurus ?? 0)} />
      </div>
      {b.ucret_talebi_sebep && (
        <p className="mt-3 rounded-field bg-field px-3 py-2 text-label text-soft">{b.ucret_talebi_sebep}</p>
      )}
    </IstekKarti>
  )
}

/** 114: wash as a word — Yok / Var / Büyük. */
function yikamaMetni(var_: boolean, buyuk: boolean): string {
  return !var_ ? 'Yok' : buyuk ? 'Büyük' : 'Var'
}

/** 114: each asked change as "old → new"; unchanged parts are left out. */
function CikisDuzeltKarti({ b, ad, onOnay, onRet }: { b: Bilet; ad: string; onOnay: () => void; onRet: () => void }) {
  const t = duzeltTalebi(b)
  if (!t) return null
  const eskiYikama = yikamaMetni(b.yikama_kurus != null, Boolean(b.yikama_buyuk))
  const yeniYikama = yikamaMetni(t.yikama, t.yikama_buyuk)
  const eskiTicari = ticariSecilebilir(b) && b.ticari_kurus != null
  const eskiYontem = b.odeme_yontemi ? ODEME_ETIKET[b.odeme_yontemi] : '—'
  const yeniYontem = t.odeme_yontemi ? ODEME_ETIKET[t.odeme_yontemi] : eskiYontem
  const fark = t.yeni_ucret_kurus === null ? null : t.yeni_ucret_kurus - b.ucret_kurus
  return (
    <IstekKarti b={b} tur="CIKIS_DUZELT" zaman={t.talep_at} ad={ad} onayEtiketi="Onayla" onOnay={onOnay} onRet={onRet}>
      <div className="mt-3 space-y-1.5 border-t border-divider pt-3">
        <Satir k="Giriş" v={formatTam(b.giris_at)} />
        {t.cikis_at ? (
          <Satir k="Çıkış" v={`${b.cikis_at ? formatTam(b.cikis_at) : '—'} → ${formatTam(t.cikis_at)}`} />
        ) : b.cikis_at ? (
          <Satir k="Çıkış" v={formatTam(b.cikis_at)} />
        ) : null}
        {t.yeni_ucret_kurus !== null ? (
          <Satir
            k={t.ucret_kurus !== null ? 'Ücret (elle)' : 'Ücret'}
            v={`${formatTL(b.ucret_kurus)} → ${formatTL(t.yeni_ucret_kurus)}`}
          />
        ) : null}
        {fark ? <Satir k="Fark" v={(fark > 0 ? '+' : '') + formatTL(fark)} /> : null}
        {eskiYikama !== yeniYikama ? <Satir k="Oto yıkama" v={`${eskiYikama} → ${yeniYikama}`} /> : null}
        {eskiTicari !== t.ticari ? (
          <Satir k="Büyük araç" v={`${eskiTicari ? 'Var' : 'Yok'} → ${t.ticari ? 'Var' : 'Yok'}`} />
        ) : null}
        {eskiYontem !== yeniYontem ? <Satir k="Ödeme" v={`${eskiYontem} → ${yeniYontem}`} /> : null}
      </div>
      <p className="mt-3 rounded-field bg-field px-3 py-2 text-label text-soft">{t.sebep}</p>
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
