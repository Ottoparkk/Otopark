import { Link } from 'react-router'
import { IconZil } from '../../components/ui/icons'
import { useOkunmamisSayisi } from './api'

/**
 * The bell at the right of every screen header (owner 15.12; on Gişe it
 * replaces the 82/50 chip). Phone only: from `md` up the top bar has its own.
 */
export function BildirimZili() {
  const { data: okunmamis = 0 } = useOkunmamisSayisi(true)
  return (
    <Link
      to="/bildirimler"
      aria-label={okunmamis > 0 ? `Bildirimler, ${okunmamis} okunmamış` : 'Bildirimler'}
      className="relative -mr-2 flex size-11 shrink-0 items-center justify-center rounded-chip text-soft active:bg-field md:hidden"
    >
      <IconZil size={23} />
      {okunmamis > 0 && (
        <span className="absolute top-1 right-0.5 min-w-[19px] rounded-full bg-danger px-1 text-center text-[11px] leading-[19px] font-bold text-surface ring-2 ring-bg tnum">
          {okunmamis > 99 ? '99+' : okunmamis}
        </span>
      )}
    </Link>
  )
}
