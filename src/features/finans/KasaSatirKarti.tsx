import { useState, type ReactNode } from 'react'
import { AltSayfa } from '../../components/ui/AltSayfa'
import { Button } from '../../components/ui/primitives'
import { KimSatirlari } from '../../components/ui/KimSatirlari'
import { IconAbonman, IconCop, IconFis, IconKasa, IconTekrar } from '../../components/ui/icons'
import { formatTL } from '../../lib/money'
import { formatGunSaat, formatTarih, istanbulGun } from '../../lib/dates'
import { ODEME_ETIKET, type OdemeYontemi } from '../../lib/types'
import { gunBasligi, gunGruplari, type KasaSatiri } from './kasaDefteri'

/** The method under the amount, in its own colour (owner 10.12). */
const YONTEM_RENK: Record<OdemeYontemi, string> = {
  NAKIT: 'text-nakit',
  KREDI_KARTI: 'text-kart',
  HAVALE: 'text-havale',
}

/** What a row is, at a glance: tickets in the accent, abonman in mor,
 *  hand-made entries neutral (a repeat arrow when Düzenli). */
function SatirIkonu({ r }: { r: KasaSatiri }) {
  const [ton, ikon]: [string, ReactNode] =
    r.tur === 'BILET'
      ? ['bg-accent-soft text-accent', <IconFis size={18} />]
      : r.tur === 'ABONMAN'
        ? ['bg-mor-soft text-mor', <IconAbonman size={18} />]
        : r.duzenli
          ? ['bg-field text-soft', <IconTekrar size={18} />]
          : ['bg-field text-soft', <IconKasa size={18} />]
  return (
    <span className={`flex size-9 shrink-0 items-center justify-center rounded-full ${ton}`}>
      {ikon}
    </span>
  )
}

/** Income green with +; an expense stays ink with − (as Rocket Money /
 *  Monarch do: red on every bill reads as an alarm). A planned row is
 *  dimmed: no money moved. */
function Tutar({ r, className = '' }: { r: KasaSatiri; className?: string }) {
  const renk = r.planlanan ? 'text-soft' : r.tutar >= 0 ? 'text-success' : 'text-ink'
  return (
    <span className={`font-semibold tnum ${renk} ${className}`}>
      {r.tutar >= 0 ? '+' : '−'}
      {formatTL(Math.abs(r.tutar))}
    </span>
  )
}

/**
 * The Kasa ledger as day groups (owner 10.12, "A2"): one header per day with
 * its net, the day's rows in one card. Used by Kasa (all rows) and Finans'
 * Son işlemler (last five). A row opens its details; `onSil` (Kasa only)
 * adds Sil there for hand-made entries.
 */
export function KasaDefterListesi({
  satirlar,
  onSil,
}: {
  satirlar: KasaSatiri[]
  onSil?: (kasaId: string) => void
}) {
  const [acik, setAcik] = useState<KasaSatiri | null>(null)
  const bugun = istanbulGun()
  return (
    <>
      <div className="space-y-4">
        {gunGruplari(satirlar).map((g) => (
          <section key={g.gun}>
            <h3 className="mb-1.5 flex items-baseline justify-between px-1 text-label font-medium text-soft">
              <span>{gunBasligi(g.gun, bugun)}</span>
              <span className="tnum">
                {g.net < 0 ? '−' : g.net > 0 ? '+' : ''}
                {formatTL(Math.abs(g.net))}
              </span>
            </h3>
            <ul className="divide-y divide-divider overflow-hidden rounded-card border border-border bg-surface shadow-card">
              {g.satirlar.map((r) => (
                <li key={r.id}>
                  <button
                    type="button"
                    onClick={() => setAcik(r)}
                    className="flex min-h-16 w-full items-center gap-3 px-4 py-2.5 text-left active:bg-field"
                  >
                    <SatirIkonu r={r} />
                    <div className="min-w-0 flex-1">
                      <p
                        className={`truncate text-body font-medium ${r.planlanan ? 'text-soft' : 'text-ink'}`}
                      >
                        {r.baslik}
                      </p>
                      {r.ikinci && (
                        <p className="truncate text-label text-faint">
                          {r.planlanan ? `Planlanan · ${r.ikinci}` : r.ikinci}
                        </p>
                      )}
                    </div>
                    <div className="shrink-0 text-right">
                      <Tutar r={r} className="block text-body" />
                      {r.yontem && (
                        <span className={`block text-label font-medium ${YONTEM_RENK[r.yontem]}`}>
                          {ODEME_ETIKET[r.yontem]}
                        </span>
                      )}
                    </div>
                  </button>
                </li>
              ))}
            </ul>
          </section>
        ))}
      </div>

      <AltSayfa
        open={acik !== null}
        onOpenChange={(o) => !o && setAcik(null)}
        baslik={acik?.baslik ?? ''}
        aciklama="İşlem ayrıntısı"
      >
        {acik && (
          <div className="space-y-4">
            <div className="flex items-center gap-3">
              <SatirIkonu r={acik} />
              <Tutar r={acik} className="text-lead" />
            </div>
            <dl className="space-y-2 text-body">
              <Bilgi ad="Tarih">
                {acik.zaman ? formatGunSaat(acik.zaman) : formatTarih(acik.gun)}
              </Bilgi>
              {acik.yontem && (
                <Bilgi ad="Ödeme">
                  <span className={`font-medium ${YONTEM_RENK[acik.yontem]}`}>
                    {ODEME_ETIKET[acik.yontem]}
                  </span>
                </Bilgi>
              )}
              {/* On a collection the grey line is the person, already in the
                  who-lines below; only İade adds something. */}
              {acik.ikinci &&
                (acik.tur === 'GIDER' || acik.tur === 'GELIR' || acik.ikinci === 'İade') && (
                  <Bilgi ad="Ayrıntı">{acik.ikinci}</Bilgi>
                )}
              {acik.not && <Bilgi ad="Not">{acik.not}</Bilgi>}
            </dl>
            <KimSatirlari satirlar={acik.kisiler} />
            {/* Only hand-made entries can be deleted. A collection is undone
                by cancelling its ticket, which writes the counter-entry. */}
            {onSil && acik.kasaId && (
              <Button
                variant="danger"
                block
                onClick={() => {
                  const id = acik.kasaId as string
                  setAcik(null)
                  onSil(id)
                }}
              >
                <IconCop size={18} />
                Sil
              </Button>
            )}
          </div>
        )}
      </AltSayfa>
    </>
  )
}

function Bilgi({ ad, children }: { ad: string; children: ReactNode }) {
  return (
    <div className="flex justify-between gap-4">
      <dt className="text-faint">{ad}</dt>
      <dd className="text-right text-ink">{children}</dd>
    </div>
  )
}
