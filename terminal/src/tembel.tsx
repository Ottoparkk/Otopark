import { useEffect, useState } from 'preact/hooks'
import type { FunctionComponent } from 'preact'
import { Ekran, Hata, Iskelet } from './parcalar'

/**
 * A screen in its own chunk, loaded when first opened and kept for the page,
 * so the start files stay inside their 100 KB budget
 * (tests/terminalDerleme.check.mjs). Bildirimler (15.12), Rapor and Sayımı
 * düzelt (owner 18.12).
 */
export function tembelEkran<P>(baslik: string, yukle: () => Promise<FunctionComponent<P>>): FunctionComponent<P> {
  let ekran: FunctionComponent<P> | null = null
  return function Tembel(o: P) {
    // A function initial value would be called by useState, so wrap it.
    const [hazir, setHazir] = useState<FunctionComponent<P> | null>(() => ekran)
    const [hata, setHata] = useState<string | null>(null)
    useEffect(() => {
      if (ekran) return
      yukle().then(
        (e) => {
          ekran = e
          setHazir(() => e)
        },
        () => setHata(`${baslik} açılamadı. İnternet bağlantısını kontrol edin.`),
      )
    }, [])
    if (hazir) {
      const E = hazir as FunctionComponent<any>
      return <E {...(o as any)} />
    }
    return (
      <Ekran baslik={baslik}>
        <Hata metin={hata} />
        {!hata && <Iskelet adet={2} sayfa />}
      </Ekran>
    )
  }
}
