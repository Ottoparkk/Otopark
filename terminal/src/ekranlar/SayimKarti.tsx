import { useEffect, useState } from 'preact/hooks'
import { Dugme, Kart, useYukle } from '../parcalar'
import { giseKartiGorunur, sayimGunu } from '../../../src/features/rapor/gun'
import { canliSayim, raporGunuAl } from '../sayimIslem'
import type { EkranOzellik } from '../main'

// Gişe's reminder card and the minute clock stay in the start files; the
// count sheet (KasaSayimi.tsx) loads with Rapor (owner 18.12).

/** The minute clock both pieces run on (the main app ticks the same way). */
export function useSimdi(ms: number): Date {
  const [simdi, setSimdi] = useState(() => new Date())
  useEffect(() => {
    const t = window.setInterval(() => setSimdi(new Date()), ms)
    return () => window.clearInterval(t)
  }, [])
  return simdi
}

/**
 * Gişe reminder (the main app's SayimKarti): from 20:45 until that day's count
 * is saved (waiting or approved). The day is only asked about inside the
 * window; not drawn until the answer is in.
 */
export function SayimKarti({ s, git }: Pick<EkranOzellik, 's' | 'git'>) {
  const simdi = useSimdi(60000)
  const pencere = giseKartiGorunur(simdi, false)
  const gun = pencere ? sayimGunu(simdi) : null
  const rapor = useYukle(() => (gun ? raporGunuAl(s, gun) : Promise.resolve(null)), [gun], gun ? 60000 : 0, 'sayim:' + gun)
  const v = rapor.veri
  if (!pencere || !v || v.gun !== gun || !giseKartiGorunur(simdi, canliSayim(v.sayim) !== null)) return null
  return (
    <Kart ton="uyari">
      <p class="sayim-kart-baslik">Kasa sayımı zamanı</p>
      <p class="sayim-kart-alt">Günün sayımı 21:00'de.</p>
      <div class="sayim-kart-dugme">
        <Dugme metin="Kasayı say" buyuk onBas={() => git({ ekran: 'kasaSayimi' })} />
      </div>
    </Kart>
  )
}
