import { useEffect, useState } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router'
import { useAuth } from '../../app/providers/AuthProvider'
import { isYonetici } from '../../lib/rbac'
import { formatTL, formatTutar } from '../../lib/money'
import { formatSaat } from '../../lib/dates'
import type { OdemeYontemi } from '../../lib/types'
import { Chip, LoadError } from '../../components/ui/primitives'
import { Spinner } from '../../components/ui/Spinner'
import { IconKalem } from '../../components/ui/icons'
import { useGunRaporu } from '../finans/api'
import { useOnayAcik, useSayimBaslangici } from '../gise/api'
import { gunIlerlemesi, personelEnEskiGun, raporGunu, sayimGunu, sayimKimMetni, sayimSaati, takvimGunu } from './gun'
import { raporGorunumu } from './gorunum'
import { gecenMetni, gunAdi, gunBasligi, gunKaydir, gunSecilir, izKonumu } from './takvim'
import { useRaporGunu } from './api'
import { farkRengi } from './SayimParcalari'
import { GunSecici } from './GunSecici'
import type { KasaGorunumu, RaporGorunumu, RaporGunu } from './types'
import { KasaSayimPenceresi } from './KasaSayimPenceresi'

const GUN_RE = /^\d{4}-\d{2}-\d{2}$/

/** The mockups say "Kart" here, not ODEME_ETIKET's "Kredi Kartı". */
const YONTEM: Record<OdemeYontemi, { ad: string; renk: string }> = {
  NAKIT: { ad: 'Nakit', renk: 'bg-nakit' },
  KREDI_KARTI: { ad: 'Kart', renk: 'bg-kart' },
  HAVALE: { ad: 'Havale', renk: 'bg-havale' },
}

/** "−50 ₺" / "+50 ₺" / "0 ₺" — a real minus sign, like the mockup. */
function farkMetni(f: number): string {
  if (f < 0) return `−${formatTL(-f)}`
  if (f > 0) return `+${formatTL(f)}`
  return formatTL(0)
}

/**
 * Rapor (owner 05.12, board A+): one 21:00 day — D−1 21:00 → D 21:00
 * Istanbul — money first: the total, its split by method, then the 21:00
 * kasa sayımı at the bottom of the same box. Both roles; what each sees comes
 * from `raporGorunumu` and, underneath it, from what rapor_gunu returns to
 * that role (Personel: 7 days, no onay / beklenen / fark — server-enforced).
 *
 * `?gun=YYYY-MM-DD` picks a day; none = today, which rolls over at 21:00.
 */
export default function Rapor() {
  const { profile } = useAuth()
  const yonetici = isYonetici(profile)
  const rol = yonetici ? 'YONETICI' : 'PERSONEL'
  const onayAcik = useOnayAcik() // 127
  const [params, setParams] = useSearchParams()
  const [secici, setSecici] = useState(false)

  // The clock the day, the track and the count window run on.
  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    const t = window.setInterval(() => setNow(new Date()), 30_000)
    return () => window.clearInterval(t)
  }, [])

  const bugun = raporGunu(now)
  const enEski = yonetici ? null : personelEnEskiGun(now)
  const param = params.get('gun')
  // A well-formed day goes to the server as is — an out-of-range one comes
  // back as the server's refusal, never as data.
  const gun = param && GUN_RE.test(param) ? param : bugun
  const acikGun = gun === bugun

  const sec = (g: string) => {
    const p = new URLSearchParams(params)
    if (g === bugun) p.delete('gun')
    else p.set('gun', g)
    setParams(p, { replace: true })
  }

  const { data: v, isPending, error, refetch } = useRaporGunu(gun)
  // Only for the "66 çıkış, 2 vardiya" line under Günün ayrıntıları.
  const { data: ayrinti } = useGunRaporu(yonetici ? gun : undefined)
  // 21:00–23:59 a count lands on Dün. The Yönetici's Bugün keeps "Kasayı
  // say" only while Dün has no live count, so Dün's answer is read too
  // (the same query Dün's page uses; a close refreshes it).
  const sayimBas = useSayimBaslangici() // 135
  const sg = sayimGunu(now, sayimBas)
  const dunGerekli = yonetici && acikGun && sg !== null && sg !== gun
  const { data: dun } = useRaporGunu(dunGerekli ? (sg ?? undefined) : undefined)
  const sayimGunuSayildi = dunGerekli && dun ? dun.sayim !== null : undefined

  const baslik = gunBasligi(gun, bugun)
  const onceki = gunKaydir(gun, -1)
  const sonraki = gunKaydir(gun, 1)
  const sinir = { bugun, enEski }

  const g = v
    ? raporGorunumu(v, rol, now, { raporGunu, sayimGunu: (d) => sayimGunu(d, sayimBas), takvimGunu, formatSaat }, sayimGunuSayildi, onayAcik)
    : null
  // Kasayı say (owner 16.12, "A"): a pop-up over this page, never another
  // screen. The count lands on the Istanbul calendar day (from the set
  // start, 135, to 23:59 the count day; a Yönetici's close at another hour, the calendar day). Saved:
  // the day it landed on is shown, its count row outlined for a moment.
  const sayimGun = sg ?? takvimGunu(now)
  const [pencere, setPencere] = useState(false)
  const [vurgu, setVurgu] = useState<string | null>(null)
  const kasayiSay = () => setPencere(true)
  useEffect(() => {
    if (params.get('say') !== '1') return
    const p = new URLSearchParams(params)
    p.delete('say')
    setParams(p, { replace: true })
    // Gişe's "Kasayı say" and old links: open it here (Personel only in the window).
    if (yonetici || sg !== null) setPencere(true)
  }, [params])
  useEffect(() => {
    if (!vurgu) return
    const t = window.setTimeout(() => setVurgu(null), 3000)
    return () => window.clearTimeout(t)
  }, [vurgu])
  const kaydedildi = () => {
    if (sayimGun !== gun) sec(sayimGun)
    setVurgu(sayimGun)
  }
  // Mockup Aplus-2105: right after 21:00 today is just "0 ₺" and a sentence.
  const bos =
    v !== undefined &&
    g !== null &&
    acikGun &&
    // Only early in the new day (before 22:00); later a quiet day is a plain 0 ₺.
    gunIlerlemesi(now) < 1 / 24 &&
    v.toplam === 0 &&
    g.satirlar.every((s) => s.adet === 0) &&
    !g.onaySatiri &&
    g.kasa.tur === 'SAYILMADI'

  return (
    <div className="safe-top mx-auto w-full max-w-[560px] px-5 pt-3.5 pb-6">
      <h1 className="sr-only">Rapor</h1>
      <div className="flex flex-col gap-4">
        {/* ---- pager: the day's name, arrows either side */}
        <div className="flex items-center gap-2">
          <button
            type="button"
            aria-label="Önceki gün"
            disabled={!gunSecilir(onceki, sinir)}
            onClick={() => sec(onceki)}
            className="flex size-11 shrink-0 items-center justify-center rounded-field text-[24px] text-soft active:bg-field disabled:opacity-35"
          >
            ‹
          </button>
          <button
            type="button"
            aria-label="Gün seç"
            onClick={() => setSecici(true)}
            className="min-h-[44px] min-w-0 flex-1 rounded-field text-center active:bg-field"
          >
            <span className="block truncate text-title font-bold text-ink">{baslik.baslik} ▾</span>
            <span className="block truncate text-label text-faint">{baslik.alt}</span>
          </button>
          <button
            type="button"
            aria-label="Sonraki gün"
            disabled={!gunSecilir(sonraki, sinir)}
            onClick={() => sec(sonraki)}
            className="flex size-11 shrink-0 items-center justify-center rounded-field text-[24px] text-soft active:bg-field disabled:opacity-35"
          >
            ›
          </button>
          {/* No bell here (owner 17.12), though Rapor is a main screen. */}
        </div>

        {/* ---- day track: 21:00 to 21:00, how far in */}
        {!error && <GunIzi gun={gun} acik={acikGun && !(v?.kapandi ?? false)} now={now} />}

        {/* ---- the money box */}
        {error ? (
          <LoadError error={error} onRetry={() => void refetch()} />
        ) : isPending || !v || !g ? (
          <div className="py-10">
            <Spinner label="Yükleniyor" />
          </div>
        ) : bos ? (
          <>
            <div className="rounded-card border border-border bg-surface px-5 pt-[22px] pb-5 shadow-card">
              <div className="inline-flex flex-col gap-2.5">
                <Tutar kurus={0} soluk />
                <div className="h-2 rounded-chip bg-field" />
              </div>
              <p className="mt-3.5 text-body text-soft">Yeni gün 21:00'de başladı.</p>
            </div>
            {g.kasa.tur === 'SAYILMADI' && g.kasa.saydir && (
              <KasayiSayDugmesi onClick={kasayiSay} buyuk />
            )}
          </>
        ) : (
          <>
            <ParaKutusu v={v} g={g} yonetici={yonetici} kasayiSay={kasayiSay} vurgu={vurgu === v.gun} />
            {g.ayrintilar && (
              <Link
                to={`/vardiya/gun/${gun}`}
                className="flex min-h-[48px] items-center gap-3 rounded-field px-1 text-body text-soft active:bg-field"
              >
                <span className="flex-1">Günün ayrıntıları</span>
                <span className="text-label text-faint tnum">
                  {ayrinti
                    ? `${ayrinti.biletler.length} çıkış, ${ayrinti.vardiyalar.length} vardiya ›`
                    : '›'}
                </span>
              </Link>
            )}
          </>
        )}
      </div>

      <GunSecici
        open={secici}
        onOpenChange={setSecici}
        secili={gun}
        bugun={bugun}
        enEski={enEski}
        onSec={sec}
      />
      <KasaSayimPenceresi
        open={pencere}
        onOpenChange={setPencere}
        gun={sayimGun}
        yonetici={yonetici}
        onKaydedildi={kaydedildi}
      />
    </div>
  )
}

/** The hero number: "12.450" with a smaller "₺" beside it. */
function Tutar({ kurus, soluk = false }: { kurus: number; soluk?: boolean }) {
  return (
    <div
      className={`text-[clamp(2.75rem,13vw,3.625rem)] leading-none [overflow-wrap:anywhere] font-bold tracking-[-0.03em] tnum ${
        soluk ? 'text-faint' : 'text-ink'
      }`}
    >
      {formatTutar(kurus)}
      <span className={`ml-1 text-[1.75rem] font-semibold tracking-normal ${soluk ? '' : 'text-soft'}`}>₺</span>
    </div>
  )
}

/**
 * Today: a filled part up to now, a dot and the time. A closed day: the whole
 * track, "Kapandı" between its two 21:00s.
 */
function GunIzi({ gun, acik, now }: { gun: string; acik: boolean; now: Date }) {
  if (!acik) {
    return (
      <div>
        <div className="h-1 rounded-chip bg-accent" />
        <div className="mt-2 flex justify-between gap-2 text-label text-faint tnum">
          <span>{gunAdi(gunKaydir(gun, -1))} 21:00</span>
          <span className="font-semibold text-ink">Kapandı</span>
          <span>{gunAdi(gun)} 21:00</span>
        </div>
      </div>
    )
  }
  const iz = izKonumu(gunIlerlemesi(now))
  // The 14 px dot stays inside the track at both ends.
  const nokta = `calc(${iz.yuzde}% - ${(iz.yuzde * 14) / 100}px)`
  return (
    <div>
      <div className="relative h-1 rounded-chip bg-border">
        <div className="h-1 rounded-chip bg-accent" style={{ width: `${iz.yuzde}%` }} />
        <span
          aria-hidden="true"
          className="absolute -top-[5px] size-3.5 rounded-full border-[3px] border-bg bg-accent"
          style={{ left: nokta }}
        />
      </div>
      <div className="relative mt-2 flex justify-between text-label text-faint tnum">
        <span className={iz.bas ? '' : 'invisible'}>Dün 21:00</span>
        <span
          className={`absolute top-0 font-bold text-accent ${
            iz.hiza === 'orta' ? '-translate-x-1/2' : ''
          }`}
          style={
            iz.hiza === 'sol' ? { left: 0 } : iz.hiza === 'sag' ? { right: 0 } : { left: `${iz.yuzde}%` }
          }
        >
          {formatSaat(now)}
        </span>
        <span className={iz.bit ? '' : 'invisible'}>21:00</span>
      </div>
    </div>
  )
}

function ParaKutusu({
  v,
  g,
  yonetici,
  kasayiSay,
  vurgu,
}: {
  v: RaporGunu
  g: RaporGorunumu
  yonetici: boolean
  kasayiSay: () => void
  /** Just saved: outline the count row for a moment. */
  vurgu: boolean
}) {
  const navigate = useNavigate()
  const dolu = g.satirlar.filter((s) => s.yuzde > 0)
  return (
    <div className="rounded-card border border-border bg-surface px-5 pt-[22px] pb-2 shadow-card">
      {/* ---- hero: the number, underlined by what it is made of */}
      <div className="inline-flex max-w-full flex-col gap-2.5">
        <Tutar kurus={v.toplam} />
        {dolu.length > 0 ? (
          <div
            className="flex h-2 gap-[3px]"
            role="img"
            aria-label={g.satirlar
              .map((s) => `${YONTEM[s.yontem].ad} yüzde ${s.yuzde}`)
              .join(', ')}
          >
            {dolu.map((s) => (
              <div key={s.yontem} className={`rounded-chip ${YONTEM[s.yontem].renk}`} style={{ flex: s.yuzde }} />
            ))}
          </div>
        ) : (
          <div className="h-2 rounded-chip bg-field" />
        )}
      </div>
      {g.karsilastirma && v.onceki_toplam !== null && (
        <p className="mt-3.5 text-label text-soft">
          {gecenMetni(v.gun, v.kapandi)}{' '}
          <b className="font-semibold text-ink tnum">{formatTL(v.onceki_toplam)}</b>
          {g.karsilastirma.yon !== 'ayni' && (
            <span
              className={`ml-1 font-bold ${g.karsilastirma.yon === 'artti' ? 'text-success' : 'text-danger'}`}
            >
              {g.karsilastirma.yon === 'artti' ? '▲' : '▼'} %{g.karsilastirma.yuzde}
            </span>
          )}
        </p>
      )}

      {/* ---- methods, biggest first. Not tappable: no Finans list filters
          by method AND time range (Task 5 ruling 3), and Personel's never are. */}
      <div className="mt-3.5">
        {g.satirlar.map((s) => (
          <div key={s.yontem} className="flex min-h-[56px] items-center gap-3 border-t border-divider">
            <span aria-hidden="true" className={`h-7 w-2.5 shrink-0 rounded-[3px] ${YONTEM[s.yontem].renk}`} />
            <span className="min-w-0 flex-1">
              <span className="block text-body font-semibold text-ink">{YONTEM[s.yontem].ad}</span>
              <span className="block text-label text-faint tnum">{s.adet} ödeme</span>
            </span>
            <span className="shrink-0 text-right">
              <span className="block text-lead font-bold text-ink tnum">{formatTL(s.kurus)}</span>
              <span className="block text-label text-faint tnum">%{s.yuzde}</span>
            </span>
          </div>
        ))}

        {g.onaySatiri && (
          <button
            type="button"
            onClick={() => navigate('/finans/onay')}
            className="flex min-h-[52px] w-full items-center gap-3 border-t border-divider text-left text-warn active:bg-field"
          >
            <span aria-hidden="true" className="size-2.5 shrink-0 rounded-full border-2 border-warn" />
            <span className="min-w-0 flex-1 text-body font-semibold tnum">
              {formatTL(g.onaySatiri.tutar)} onay bekliyor
            </span>
            <span className="shrink-0 text-label tnum">{g.onaySatiri.adet} ödeme ›</span>
          </button>
        )}
      </div>

      {/* ---- cash count, at the bottom of the same box */}
      <div className={`rounded-field transition-shadow ${vurgu ? 'ring-2 ring-accent ring-offset-4 ring-offset-surface' : ''}`}>
        <KasaBolumu kasa={g.kasa} gun={v.gun} sayimId={v.sayim?.id ?? null} yonetici={yonetici} kasayiSay={kasayiSay} />
      </div>
    </div>
  )
}

function KasayiSayDugmesi({ onClick, buyuk = false }: { onClick: () => void; buyuk?: boolean }) {
  return (
    <button
      type="button"
      onClick={onClick}
      className={`${
        buyuk ? 'min-h-[48px]' : 'min-h-[44px]'
      } w-full rounded-field border border-border bg-surface text-body font-semibold text-accent active:bg-field`}
    >
      Kasayı say
    </button>
  )
}

function KasaBolumu({
  kasa,
  gun,
  sayimId,
  yonetici,
  kasayiSay,
}: {
  kasa: KasaGorunumu
  gun: string
  sayimId: string | null
  yonetici: boolean
  kasayiSay: () => void
}) {
  if (kasa.tur === 'SAYILMADI') {
    return (
      <div className="flex flex-col gap-2 border-t border-divider pt-2.5 pb-3 text-[0.875rem]">
        <div className="flex justify-between gap-3">
          <span className="font-semibold text-ink">Kasa sayımı, 21:00</span>
          <span className="text-faint">Sayılmadı</span>
        </div>
        {kasa.saydir && <KasayiSayDugmesi onClick={kasayiSay} />}
      </div>
    )
  }

  const kalem =
    kasa.kalem && sayimId ? (
      <Link
        to={`/kasa-sayimi/duzelt/${sayimId}?gun=${gun}`}
        aria-label="Sayımı düzelt"
        title="Sayımı düzelt"
        className="-my-3 flex size-11 shrink-0 items-center justify-center rounded-field text-accent active:bg-field"
      >
        <IconKalem size={20} />
      </Link>
    ) : null

  // The amount; a waiting correction strikes the old one through.
  const sayilan = kasa.duzeltme ? (
    <>
      <s className="font-normal text-faint">{formatTutar(kasa.sayilan)}</s> {formatTL(kasa.duzeltme.yeni)}
    </>
  ) : (
    formatTL(kasa.sayilan)
  )

  const cipler = (
    <>
      {kasa.onayBekliyor && (
        <Chip tone="warn" className="font-semibold">
          Onay bekliyor
        </Chip>
      )}
      {kasa.duzeltme && (
        <Chip tone="warn" className="font-semibold">
          Düzeltme onay bekliyor
        </Chip>
      )}
    </>
  )
  const kim = (
    <div className="flex flex-wrap items-center gap-2 text-label text-faint tnum">
      {cipler}
      <span>
        {sayimKimMetni(kasa.kim, kasa.saat)}
      </span>
    </div>
  )

  if (yonetici && kasa.fark !== null) {
    return (
      <div className="flex flex-col gap-2 border-t border-divider pt-2.5 pb-3 text-[0.875rem]">
        <div className="-mr-2.5 flex items-center gap-2">
          <span className="flex-1 font-semibold text-ink tnum">Kasa sayımı, {sayimSaati(kasa.saat)}</span>
          <span
            className={`font-bold tnum ${farkRengi(kasa.fark)}`}
          >
            {farkMetni(kasa.fark)}
          </span>
          {kalem}
        </div>
        {kasa.beklenen !== null && (
          <div className="text-label text-soft tnum">
            Sayılan {sayilan}, olması gereken {formatTL(kasa.beklenen)}
          </div>
        )}
        {kim}
      </div>
    )
  }

  return (
    <div className="flex flex-col gap-2 border-t border-divider pt-2.5 pb-3 text-[0.875rem]">
      <div className="-mr-2.5 flex items-center gap-2">
        <span className="flex-1 font-semibold text-ink tnum">Kasa sayımı, {sayimSaati(kasa.saat)}</span>
        <span className="font-bold text-ink tnum">{sayilan}</span>
        {kalem}
      </div>
      {kim}
    </div>
  )
}
