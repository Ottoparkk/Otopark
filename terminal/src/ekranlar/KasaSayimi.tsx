import { useEffect, useRef, useState } from 'preact/hooks'
import { formatTL } from '../../../src/lib/money'
import { gunBasligi } from '../../../src/features/rapor/takvim'
import { tahsilatKarti, type TahsilatKarti } from '../../../src/features/rapor/tahsilatKarti'
import { Dugme, Hata, useTekSefer, useYukle } from '../parcalar'
import { kasaSay, raporGunuAl, sayimGirdisi } from '../sayimIslem'
import type { Sunucu } from '../sunucu'

/**
 * Kasayı say as a sheet over Rapor's day page (owner 16.12, "A"; the main
 * app's KasaSayimPenceresi, Personel side: blind, no expected amount, no
 * difference). Saved: the sheet closes and Rapor shows the count at the
 * bottom of that day. The server refuses before the set start (135) and after 23:59.
 */
export function KasaSayimPenceresi({
  s,
  gun,
  kapat,
  kaydedildi,
  yenile,
}: {
  s: Sunucu
  /** The count day (sayimGunu). */
  gun: string
  kapat: () => void
  kaydedildi: () => void
  /** After an error: the save may have gone through before a timeout. */
  yenile: () => void
}) {
  const rapor = useYukle(() => raporGunuAl(s, gun), [gun], 0)
  const [tutar, setTutar] = useState('')
  const [not, setNot] = useState('')
  const [hata, setHata] = useState<string | null>(null)
  const [mesgul, calistir] = useTekSefer()
  const odak = useRef<HTMLInputElement>(null)

  useEffect(() => {
    if (odak.current) odak.current.focus()
  }, [])

  function gonder() {
    const g = sayimGirdisi(tutar)
    if ('hata' in g) {
      setHata(g.hata)
      return
    }
    setHata(null)
    calistir(
      () => kasaSay(s, g.kurus, not),
      kaydedildi,
      (m) => {
        setHata(m)
        yenile()
      },
    )
  }

  return (
    <div
      class="onay-ortu"
      onClick={(e) => {
        if (e.target === e.currentTarget && !mesgul) kapat()
      }}
    >
      <div class="alt-sayfa sayim-pencere" role="dialog" aria-label="Kasa sayımı">
        <div class="alt-sayfa-ust">
          <div>
            <p class="onay-baslik">Kasa sayımı</p>
            <p class="sayim-pencere-gun">{gunBasligi(gun, gun).alt}</p>
          </div>
          <button type="button" class="sayim-pencere-kapat" aria-label="Kapat" disabled={mesgul} onClick={kapat}>
            ✕
          </button>
        </div>
        {rapor.veri && <TahsilatKutusu k={tahsilatKarti(rapor.veri)} />}
        <label class="alan">
          <span class="alan-etiket">Kasadaki nakit</span>
          <span class="sayim-tutar">
            <input
              ref={odak}
              class="sayim-tutar-girdi"
              value={tutar}
              inputMode="decimal"
              autoComplete="off"
              aria-label="Kasadaki nakit"
              onInput={(e) => {
                setTutar(e.currentTarget.value)
                setHata(null)
              }}
            />
            <span class="sayim-tl">₺</span>
          </span>
          <span class="alan-ipucu">Kasada ne varsa, açılış nakdi dahil.</span>
        </label>
        <label class="alan">
          <span class="alan-etiket">
            Not <span class="sayim-soluk">(isteğe bağlı)</span>
          </span>
          <textarea
            class="alan-girdi alan-not"
            rows={2}
            maxLength={200}
            value={not}
            onInput={(e) => setNot(e.currentTarget.value)}
          />
        </label>
        <Hata metin={hata} />
        <Dugme metin="Sayımı kaydet" buyuk mesgul={mesgul} onBas={gonder} />
        <p class="sayim-alt">Yönetici onaylayınca kesinleşir.</p>
      </div>
    </div>
  )
}

/**
 * The main app's TahsilatKarti (owner 16.12, design A): the day's takings
 * at the top of the count sheet. The terminal does not know the role; rapor_gunu sends a
 * gider only to a Yönetici, so Personel always sees the plain card.
 */
function TahsilatKutusu({ k }: { k: TahsilatKarti }) {
  return (
    <section class="kart tahsilat-kart">
      {k.gider ? (
        <>
          <p class="tk-et">Bugün net</p>
          <p class="tk-buyuk">{formatTL(k.gider.net)}</p>
          <p class="tk-iki">
            <span class="tk-parca">
              <span class="tk-soluk">Tahsilat</span> <b>{formatTL(k.toplam)}</b>
            </span>
            <span class="tk-parca">
              <span class="tk-soluk">Gider</span> <b class="tk-gider">{formatTL(k.gider.kurus)}</b>
            </span>
          </p>
        </>
      ) : (
        <>
          <p class="tk-et">Bugünkü tahsilat</p>
          <p class="tk-buyuk">{formatTL(k.toplam)}</p>
          <p class="tk-alt">{k.alt}</p>
        </>
      )}
      <div class="tk-uc">
        <p class="tk-yontem">
          Nakit<b class="tk-nakit">{formatTL(k.nakit)}</b>
        </p>
        <p class="tk-yontem">
          Kart<b class="tk-kart">{formatTL(k.kart)}</b>
        </p>
        <p class="tk-yontem">
          Havale<b class="tk-havale">{formatTL(k.havale)}</b>
        </p>
      </div>
    </section>
  )
}
