import { useEffect, useState } from 'react'
import { BrandPanel } from '../../components/ui/primitives'
import { IconOkAsagi, IconOkYukari } from '../../components/ui/icons'
import type { GunlukOzet } from '../../lib/types'
import { gunIlerlemesi, gunUclari } from '../rapor/gun'
import { dolulukYuzde } from './components'

/**
 * Gişe's top card (owner 17.12, "K1"): the cars inside now, then giriş and
 * çıkış since 21:00 (134), then how far the 21:00 day has gone. No money.
 * The terminal draws the same card (`DolulukKarti` in its Gise.tsx).
 */
export function DolulukKarti({ ozet }: { ozet: GunlukOzet }) {
  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    const t = window.setInterval(() => setNow(new Date()), 30_000)
    return () => window.clearInterval(t)
  }, [])
  const uclar = gunUclari(now)
  const yol = gunIlerlemesi(now) * 100

  return (
    <BrandPanel dar>
      <div className="flex justify-between gap-3 text-label font-medium text-on-brand-soft tnum">
        <p>İçeride</p>
        <p>%{dolulukYuzde(ozet.doluluk, ozet.kapasite)} dolu</p>
      </div>
      <p className="text-[28px] leading-[1.2] font-bold tnum">
        {ozet.doluluk}
        <span className="ml-1.5 text-lead font-medium text-on-brand-soft">/ {ozet.kapasite}</span>
      </p>

      <div className="mt-2.5 flex gap-7 border-t border-white/20 pt-2.5 tnum">
        <p className="flex items-center gap-2 text-body">
          <span className="isaret-giris flex size-6 shrink-0 items-center justify-center rounded-full">
            <IconOkAsagi size={14} />
          </span>
          <span className="text-[20px] leading-6 font-bold">{ozet.giris}</span> giriş
        </p>
        <p className="flex items-center gap-2 text-body">
          <span className="isaret-cikis flex size-6 shrink-0 items-center justify-center rounded-full">
            <IconOkYukari size={14} />
          </span>
          <span className="text-[20px] leading-6 font-bold">{ozet.cikis}</span> çıkış
        </p>
      </div>

      <div className="relative mt-3 h-1 rounded-full bg-white/25">
        <div className="gun-izi h-1 rounded-full" style={{ width: `${yol}%` }} />
        {/* The 10 px dot stays inside the track at both ends. */}
        <span
          aria-hidden="true"
          className="absolute -top-[3px] size-2.5 rounded-full bg-white"
          style={{ left: `calc(${yol}% - ${yol / 10}px)` }}
        />
      </div>
      <div className="mt-1.5 flex justify-between text-label text-on-brand-soft tnum">
        <span>{uclar.bas}</span>
        <span>{uclar.bit}</span>
      </div>
    </BrandPanel>
  )
}
