import { useEffect, useState } from 'preact/hooks'
import { Dugme, Kart, useYukle } from '../parcalar'
import { giseKartiGorunur, sayimGunu } from '../../../src/features/rapor/gun'
import { canliSayim, raporGunuAl } from '../sayimIslem'
import { sayimBaslangici } from '../giseIslem'
import type { Sunucu } from '../sunucu'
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

/** 135: when the count opens (Otopark ayarları); read as 20:30 until known. */
export function useSayimBaslangici(s: Sunucu): string | null {
  return useYukle(() => sayimBaslangici(s), [], 600000, 'sayimBas').veri
}

/**
 * Gişe reminder (the main app's SayimKarti): from 15 minutes after the set
 * start (135; 20:45) until that day's count is saved (waiting or approved). The day is only asked about inside the
 * window; not drawn until the answer is in.
 */
export function SayimKarti({ s, git }: Pick<EkranOzellik, 's' | 'git'>) {
  const simdi = useSimdi(60000)
  const sayimBas = useSayimBaslangici(s)
  const pencere = giseKartiGorunur(simdi, false, sayimBas)
  const gun = pencere ? sayimGunu(simdi, sayimBas) : null
  const rapor = useYukle(() => (gun ? raporGunuAl(s, gun) : Promise.resolve(null)), [gun], gun ? 60000 : 0, 'sayim:' + gun)
  const v = rapor.veri
  if (!pencere || !v || v.gun !== gun || !giseKartiGorunur(simdi, canliSayim(v.sayim) !== null, sayimBas)) return null
  return (
    <Kart ton="uyari">
      <p class="sayim-kart-baslik">Kasa sayımı zamanı</p>
      <div class="sayim-kart-dugme">
        <Dugme metin="Kasayı say" buyuk onBas={() => git({ ekran: 'kasaSayimi' })} />
      </div>
    </Kart>
  )
}
