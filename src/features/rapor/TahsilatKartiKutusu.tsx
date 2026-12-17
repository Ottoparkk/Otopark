import { formatTL } from '../../lib/money'
import { tahsilatKarti, type TahsilatKartiGirdisi } from './tahsilatKarti'

/**
 * "Bugünkü tahsilat" on top of Kasayı say (owner 16.12, design A, the
 * Finans Net card's shape). Personel: the day's total and the three methods.
 * Yönetici with an expense that day: Net as the big number, Tahsilat and
 * Gider (red) under it. The terminal draws the same card (KasaSayimi.tsx).
 */
export function TahsilatKarti({ v, kucuk = false }: { v: TahsilatKartiGirdisi; kucuk?: boolean }) {
  const k = tahsilatKarti(v)
  // kucuk: inside the Kasayı say pop-up (a well on the sheet, smaller number).
  const buyuk = kucuk ? 'text-[1.75rem]' : 'text-[2.125rem]'
  return (
    <section
      className={kucuk ? 'rounded-field bg-bg px-4 py-3.5' : 'rounded-card border border-border bg-surface p-5 shadow-card'}
    >
      {k.gider ? (
        <>
          <p className="text-body text-faint">Bugün net</p>
          <p className={`mt-1 ${buyuk} leading-tight font-bold tnum`}>{formatTL(k.gider.net)}</p>
          <div className="mt-2 flex flex-wrap gap-x-5 gap-y-1 text-[0.9375rem]">
            <p>
              <span className="text-faint">Tahsilat</span>{' '}
              <span className="font-semibold tnum">{formatTL(k.toplam)}</span>
            </p>
            <p>
              <span className="text-faint">Gider</span>{' '}
              <span className="font-semibold text-danger tnum">{formatTL(k.gider.kurus)}</span>
            </p>
          </div>
        </>
      ) : (
        <>
          <p className="text-body text-faint">Bugünkü tahsilat</p>
          <p className={`mt-1 ${buyuk} leading-tight font-bold tnum`}>{formatTL(k.toplam)}</p>
          <p className="mt-0.5 text-label text-faint">{k.alt}</p>
        </>
      )}
      <div className="mt-3.5 grid grid-cols-3 gap-2 border-t border-divider pt-3">
        <Yontem ad="Nakit" kurus={k.nakit} renk="text-nakit" />
        <Yontem ad="Kart" kurus={k.kart} renk="text-kart" />
        <Yontem ad="Havale" kurus={k.havale} renk="text-havale" />
      </div>
    </section>
  )
}

function Yontem({ ad, kurus, renk }: { ad: string; kurus: number; renk: string }) {
  return (
    <div>
      <p className="text-label text-faint">{ad}</p>
      <p className={`mt-0.5 text-body font-semibold tnum ${renk}`}>{formatTL(kurus)}</p>
    </div>
  )
}
