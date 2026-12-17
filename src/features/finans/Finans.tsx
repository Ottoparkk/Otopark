import { useMemo, type ReactNode } from 'react'
import { Link, useNavigate } from 'react-router'
import { Card, IconTile, LoadError, ScreenHeader } from '../../components/ui/primitives'
import { Spinner } from '../../components/ui/Spinner'
import {
  MenuKart,
  DonemSecici,
  useDonem,
  FINANS_DONEMLERI,
  FINANS_SECENEKLERI,
} from '../yonetim/components'
import {
  useDonemAralik,
  useKasaHareketleri,
  useOnayliTahsilatlar,
  useOnayOzet,
  useYeniAboneler,
  useRaporOzet,
  useTumVardiyalar,
  useYontemOzet,
} from './api'
import { useOnayAcik } from '../gise/api'
import { useAdlar } from '../yonetim/api'
import { defter, sonIslemler, type DefterAraclari } from './kasaDefteri'
import { KasaDefterListesi } from './KasaSatirKarti'
import { adCoz, kaydedenSatiri, tahsilatKisileri } from '../../lib/kimYapti'
import { onayAltYazisi } from './kararlar'
import { formatTL } from '../../lib/money'
import { ODEME_ETIKET, type OdemeYontemi } from '../../lib/types'
import { istanbulGun } from '../../lib/dates'
import { IconEtiket, IconIleri, IconOnay, IconUyari } from '../../components/ui/icons'

const kisaTL = (kurus: number) => formatTL(kurus, { decimals: 0 })

const ARACLAR: DefterAraclari = { adCoz, kaydedenSatiri, tahsilatKisileri, istanbulGun }

/** Method names in the payment-chip colours (owner 11.12, header "C3"). */
const YONTEM_RENK: Record<OdemeYontemi, string> = {
  NAKIT: 'text-nakit',
  KREDI_KARTI: 'text-kart',
  HAVALE: 'text-havale',
}

/**
 * The Finans home.
 *
 * Money lives in TWO separate ledgers and this is the only screen that adds
 * them together, so the arithmetic is stated once, here:
 *
 *   ciro     = SUM(tahsilatlar)            collected at the barrier, via
 *                                          rapor_ozet. Already net of
 *                                          cancellations, which are stored as
 *                                          negative counter-entries.
 *   ek gelir = SUM(kasa_hareketleri GELIR) anything not taken at the barrier
 *   gider    = SUM(kasa_hareketleri GIDER)
 *   net      = ciro + ek gelir - gider
 *
 * Adding the two is only safe because nothing writes to both: `tahsilatlar` is
 * written solely by the ticket and subscription RPCs, `kasa_hareketleri`
 * solely by hand. Both are filtered on Istanbul calendar dates, so the two
 * windows line up exactly.
 *
 * The Kasa SCREEN shows both tables as one ledger, so its net for a period is
 * this same `net` by construction — approval does not copy a collection into
 * `kasa_hareketleri`, it just lets it count.
 *
 * Owner 10.12: no Kasa or Bilet card any more. Under the period chips the
 * screen lists the Kasa ledger's last five rows (Son işlemler, same rows as
 * Kasa via kasaDefteri) with "Tümünü gör" into Kasa; below, only Tarifeler.
 */
export default function Finans() {
  const navigate = useNavigate()
  // Opens on TÜMÜ: the first question anyone brings to this screen is "how
  // much has this car park made", not "how much this week". Narrowing is one
  // tap away; a default window silently hides the rest of the money.
  const { donem, ozel, secim } = useDonem('TUMU', 'finans', FINANS_DONEMLERI)
  const { bas, bit, hazir, ilkGunHatasi } = useDonemAralik(donem, ozel)

  const ozet = useRaporOzet(bas, bit, hazir)
  const yontemler = useYontemOzet(bas, bit, hazir)
  /**
   * All three channels, always, in a fixed order.
   *
   * An earlier version hid a channel whose net was zero, on the theory that
   * three zeroes are furniture. That was wrong for this screen: it made the
   * whole row invisible on a lot that has not taken money yet, so there was
   * no way to tell "nothing came in through Havale" from "this feature is not
   * working". A zero here is an answer, and an operator who has just switched
   * period needs the channels to stay in the same places.
   */
  const yontemNet = useMemo(() => {
    const sira: OdemeYontemi[] = ['NAKIT', 'KREDI_KARTI', 'HAVALE']
    return sira.map((yontem) => {
      const r = (yontemler.data ?? []).find((x) => x.yontem === yontem)
      return { yontem, net: (r?.gelir_kurus ?? 0) - (r?.gider_kurus ?? 0) }
    })
  }, [yontemler.data])
  const kasa = useKasaHareketleri(bas, bit, hazir)
  // Not period-scoped, unlike everything else on this screen: a collection
  // still waiting for a decision is outstanding today whichever window is
  // selected, and hiding it behind "Bugün" is how it would be forgotten.
  const onay = useOnayOzet()
  const onayAcik = useOnayAcik() // 127
  // 115: new abones wait in Onay › Abone too.
  const yeniAbone = useYeniAboneler('BEKLIYOR')

  const { data: vardiyalar = [] } = useTumVardiyalar()

  const ciro = ozet.data?.ciro_kurus ?? 0

  // Owner 10.12: the Kasa card went ("we are in the kasa"); its list is here
  // instead — the last five rows of the period, then Tümünü gör.
  const adlar = useAdlar()
  const tahsilatlar = useOnayliTahsilatlar(bas, bit, hazir)
  const sonlar = useMemo(
    () => sonIslemler(defter(kasa.data ?? [], tahsilatlar.data ?? [], adlar, ARACLAR)),
    [kasa.data, tahsilatlar.data, adlar],
  )

  // Collections only: Bilet iptali moved to Sorunlu olaylar (owner 02.12).
  const tahsilatAdet = onay.data?.adet ?? 0
  const aboneAdet = yeniAbone.data?.length ?? 0
  const onayBekleyen = tahsilatAdet > 0 || aboneAdet > 0
  const onayAlt = onayAltYazisi({ tahsilat: tahsilatAdet, abone: aboneAdet })

  const kasaToplam = useMemo(() => {
    const h = kasa.data ?? []
    return {
      gelir: h.filter((x) => x.tur === 'GELIR').reduce((a, x) => a + x.tutar_kurus, 0),
      gider: h.filter((x) => x.tur === 'GIDER').reduce((a, x) => a + x.tutar_kurus, 0),
    }
  }, [kasa.data])

  const toplamGelir = ciro + kasaToplam.gelir
  const net = toplamGelir - kasaToplam.gider

  // Cash that did not reconcile is the number that matters most in a cash
  // business, and it stays invisible unless a screen goes looking for it.
  const farkli = useMemo(
    () => vardiyalar.filter((v) => v.fark_kurus !== null && v.fark_kurus !== 0),
    [vardiyalar],
  )

  const yukleniyor = !hazir || ozet.isPending || kasa.isPending
  const hata = ilkGunHatasi ?? ozet.error ?? kasa.error

  return (
    // The HEADER is inside the centred wrapper, not above it. ScreenHeader
    // carries its own horizontal padding and is shared by every screen, so
    // centring only the body left "Finans" hanging ~120px to the left of the
    // cards it belongs to — this screen is the only one that centres its body,
    // which is why it was the only one with an orphaned title.
    <div className="md:mx-auto md:max-w-[900px]">
      <ScreenHeader title="Finans" />

      {/* ONE column at every width, in the order the screen is read: the
          money, then how it was made, then the audit numbers and the way out.
          A side column put Denetim level with the headline figure, which gave
          two unrelated things equal billing and left the eye choosing between
          them. Capped rather than run out to the shell's full 1052 — a row of
          plain text a metre wide is not a dashboard, it is a stretched phone. */}
      <div className="px-5">
        {/* ---------------------------------------- money and its sources --- */}
        <div className="space-y-4">
          {hata ? (
            <LoadError
              error={hata}
              onRetry={() => {
                void ozet.refetch()
                void kasa.refetch()
              }}
            />
          ) : yukleniyor ? (
            <div className="py-14">
              <Spinner label="Finans hazırlanıyor" />
            </div>
          ) : (
            /* ---- net: the number this whole section exists for ----------
                Owner 11.12 ("C3", after Rocket Money / Monarch): a plain card,
                the Net, then gelir and gider side by side (owner 17.12: each
                on its own grey box again), then the three methods as columns. The
                teal panel, its % chip and sparkline went with it.

                The methods are a net per channel (gelir − gider), which is
                what "how much is in the drawer" means. They CAN total less
                than Net: `yontem` is optional, and an entry without one is in
                no bucket. Shown only once the query has answered — before
                015 the RPC is missing, and three zeroes would then read as
                "no cash taken" rather than "nobody asked the server yet". */
            <Card>
              <p className="text-label text-soft">Net</p>
              <p className="mt-0.5 text-hero font-semibold tnum">{kisaTL(net)}</p>

              <div className="mt-3 grid grid-cols-2 gap-3">
                <div className="rounded-field bg-field px-3 py-2.5">
                  <p className="text-label text-soft">Gelir</p>
                  <p className="text-lead font-semibold text-success tnum">{kisaTL(toplamGelir)}</p>
                </div>
                <div className="rounded-field bg-field px-3 py-2.5">
                  <p className="text-label text-soft">Gider</p>
                  <p className="text-lead font-semibold text-danger tnum">
                    {kisaTL(kasaToplam.gider)}
                  </p>
                </div>
              </div>

              {yontemler.data !== undefined && (
                <div className="mt-4 grid grid-cols-3 border-t border-border pt-3.5">
                  {yontemNet.map((y, i) => (
                    <div key={y.yontem} className={i > 0 ? 'border-l border-border pl-3' : ''}>
                      <p className={`text-label font-medium ${YONTEM_RENK[y.yontem]}`}>
                        {ODEME_ETIKET[y.yontem]}
                      </p>
                      <p className="text-body font-semibold tnum">{kisaTL(y.net)}</p>
                    </div>
                  ))}
                </div>
              )}
            </Card>
          )}

          {/* Under the headline figure, not above it. The first thing anyone
              wants off this screen is the number; the period is the follow-up
              question, and putting the control first made the screen open on a
              filter rather than on an answer. Outside the loading branch on
              purpose — the period must stay switchable while figures load and
              after one fails, which is exactly when it gets narrowed. */}
          <DonemSecici
            value={donem}
            ozel={ozel}
            onChange={secim}
            secenekler={FINANS_SECENEKLERI}
            takvimSatirda
          />

          {/* Onay, only while Tahsilat onayı is on (127). Kasa and Bilet
              cards went on 10.12 (owner); /finans/biletler stays in code. */}
          {!hata && !yukleniyor && onayAcik && (
            <ToplamKart
              baslik="Onay"
              deger={kisaTL(onay.data?.toplam_kurus ?? 0)}
              alt={onayAlt}
              tone={onayBekleyen ? 'mor' : 'neutral'}
              icon={<IconOnay size={20} />}
              onClick={() => navigate('/finans/onay')}
            />
          )}

          {/* ---- Son işlemler (owner 10.12): the Kasa ledger's newest five,
              same rows as Kasa (KasaDefterListesi), then the whole list. ---- */}
          {!hata && !yukleniyor && (
            <section>
              <h2 className="mb-2 text-label font-medium tracking-wide text-faint uppercase">
                Son işlemler
              </h2>
              {tahsilatlar.error ? (
                <LoadError error={tahsilatlar.error} onRetry={() => void tahsilatlar.refetch()} />
              ) : tahsilatlar.isPending ? (
                <div className="py-6">
                  <Spinner label="İşlemler yükleniyor" />
                </div>
              ) : sonlar.length === 0 ? (
                <p className="rounded-card bg-surface px-4 py-5 text-center text-body text-faint shadow-card">
                  Bu dönemde işlem yok.
                </p>
              ) : (
                <KasaDefterListesi satirlar={sonlar} />
              )}
              <Link
                to="/finans/kasa"
                className="mt-3 flex min-h-11 items-center justify-center gap-1.5 rounded-field bg-accent-soft text-body font-semibold text-accent active:brightness-[0.97]"
              >
                Tümünü gör
                <IconIleri size={17} />
              </Link>
            </section>
          )}
        </div>

        {/* ------------------------------------- audit, then the exits --- */}
        <div className="mt-4 space-y-4">
          {!hata && !yukleniyor && (
            <>
              {/* ---- cash that did not add up -------------------------- */}
              {farkli.length > 0 && (
                <button
                  type="button"
                  onClick={() => navigate('/vardiya')}
                  className="flex w-full items-center gap-3 rounded-card bg-warn-soft px-4 py-3 text-left"
                >
                  <IconUyari size={20} className="shrink-0 text-warn" />
                  <span className="flex-1 text-body font-medium text-warn">
                    {farkli.length} vardiyada kasa farkı var
                  </span>
                  <IconIleri size={17} className="shrink-0 text-warn" />
                </button>
              )}

            </>
          )}

          {/* Owner 10.12: Raporlar and Günlük rapor went (Rapor is its own
              tab); only Tarifeler stays here. */}
          <MenuKart
            satir
            to="/finans/tarifeler"
            tone="accent"
            icon={<IconEtiket size={22} />}
            baslik="Tarifeler"
            aciklama="Ücretler — değişiklik sürümlenir"
          />
        </div>
      </div>
    </div>
  )
}

/* ------------------------------------------------------------ components */

function ToplamKart({
  baslik,
  deger,
  alt,
  tone,
  icon,
  onClick,
  className = '',
}: {
  baslik: string
  deger: string
  alt: string
  tone: 'success' | 'accent' | 'warn' | 'danger' | 'neutral' | 'mor'
  icon: ReactNode
  onClick: () => void
  /** Grid span. The caller owns the width; the card owns everything else. */
  className?: string
}) {
  return (
    // One row: what it is on the left, what it comes to on the right. The
    // figure is pushed to the edge rather than following the label, so the two
    // cards' numbers land on the same right margin and can be read against
    // each other — the whole reason they sit one above the other.
    <button
      type="button"
      onClick={onClick}
      className={[
        'flex items-center gap-3 rounded-card border border-border bg-surface p-4 text-left shadow-card',
        'transition-transform duration-100 active:scale-[0.99]',
        className,
      ].join(' ')}
    >
      <IconTile tone={tone}>{icon}</IconTile>
      <div className="min-w-0">
        <p className="text-body font-semibold text-ink">{baslik}</p>
        <p className="text-label text-faint tnum">{alt}</p>
      </div>
      {/* pl-3 is a floor on the gap, not decoration: ml-auto collapses to
          nothing once the label and the figure fill the row, and a long total
          would otherwise touch the word beside it. */}
      <p className="ml-auto shrink-0 pl-3 text-title font-semibold text-ink tnum">{deger}</p>
    </button>
  )
}
