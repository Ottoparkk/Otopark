import { useEffect, useState } from 'preact/hooks'
import type { FunctionComponent } from 'preact'
import { Bilgi, Ekran, Geri, Hata } from './parcalar'
import type { EkranOzellik } from './main'

/**
 * 15.12: Bildirimler (tabs, filters, icon cards) is its own chunk, loaded when
 * the screen opens, so Gişe's start files stay inside their 100 KB budget
 * (tests/terminalDerleme.check.mjs). Loaded once per page.
 */
let ekran: FunctionComponent<EkranOzellik> | null = null

export function BildirimlerTembel(o: EkranOzellik) {
  // A function initial value would be called by useState, so wrap it.
  const [hazir, setHazir] = useState<FunctionComponent<EkranOzellik> | null>(() => ekran)
  const [hata, setHata] = useState<string | null>(null)
  useEffect(() => {
    if (ekran) return
    import('./ekranlar/Bildirimler').then(
      (m) => {
        ekran = m.Bildirimler
        setHazir(() => m.Bildirimler)
      },
      () => setHata('Bildirimler açılamadı. İnternet bağlantısını kontrol edin.'),
    )
  }, [])
  if (hazir) {
    const E = hazir
    return <E {...o} />
  }
  return (
    <Ekran baslik="Bildirimler" ust={<Geri onBas={() => o.git({ ekran: 'gise' })} />}>
      <Hata metin={hata} />
      {!hata && <Bilgi metin="Yükleniyor…" />}
    </Ekran>
  )
}
