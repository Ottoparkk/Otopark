import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router'
import { Button } from '../../components/ui/primitives'
import { giseKartiGorunur, raporGunu, sayimGunu } from './gun'
import { useRaporGunu } from './api'
import { useSayimBaslangici } from '../gise/api'

/**
 * Gişe reminder for Personel (board Personel-gise): from 15 minutes
 * after the set start (135; 20:45) until that
 * day's count is saved (waiting or approved). The day is only asked about
 * inside the window; the minute tick moves the window and re-reads the day.
 */
export function SayimKarti() {
  const navigate = useNavigate()
  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    const t = window.setInterval(() => setNow(new Date()), 60_000)
    return () => window.clearInterval(t)
  }, [])

  const sayimBas = useSayimBaslangici()
  const pencere = giseKartiGorunur(now, false, sayimBas)
  const gun = sayimGunu(now, sayimBas)
  const { data } = useRaporGunu(pencere ? (gun ?? undefined) : undefined)
  // Not drawn until the answer is in: no flash for someone who already counted.
  if (!pencere || !data || !giseKartiGorunur(now, data.sayim != null, sayimBas)) return null

  return (
    <div className="rounded-card bg-warn-soft p-4">
      <p className="text-lead font-bold text-ink">Kasa sayımı zamanı</p>
      <Button size="lg" block className="mt-3 min-h-[48px]" onClick={() => navigate(`/vardiya?${raporGunu(now) === gun ? '' : `gun=${gun}&`}say=1`)}>
        Kasayı say
      </Button>
    </div>
  )
}
