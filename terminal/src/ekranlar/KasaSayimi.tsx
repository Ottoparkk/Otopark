import { useEffect, useRef, useState } from 'preact/hooks'
import { formatTL } from '../../../src/lib/money'
import { formatSaat } from '../../../src/lib/dates'
import { gunBasligi } from '../../../src/features/rapor/takvim'
import { Dugme, Ekran, Geri, Hata, Kart, useTekSefer, useYukle } from '../parcalar'
import { SimgeTik } from '../simgeler'
import { canliSayim, giseKartiGorunur, kasaSay, raporGunuAl, sayimGirdisi, sayimGunu, type RaporGunuOzeti } from '../sayimIslem'
import type { Sunucu } from '../sunucu'
import type { EkranOzellik } from '../main'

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
  const rapor = useYukle(() => (gun ? raporGunuAl(s, gun) : Promise.resolve(null)), [gun], gun ? 60000 : 0)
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

interface Okuma {
  v: RaporGunuOzeti
  /** When the read began: later than the save means it saw the save. */
  basla: number
}

function okuma(s: Sunucu, gun: string): Promise<Okuma> {
  const basla = Date.now()
  return raporGunuAl(s, gun).then((v) => ({ v, basla }))
}

/**
 * Personel's 21:00 till count (the main app's KasaSayimi, Personel side;
 * blind: no expected amount, no difference). Open 20:30–23:59 Istanbul, the
 * server refuses outside. A correction is made from Rapor's pen (Rapor.tsx).
 */
export function KasaSayimi({ s, git }: EkranOzellik) {
  const simdi = useSimdi(30000)
  const gun = sayimGunu(simdi)
  const rapor = useYukle(() => (gun ? okuma(s, gun) : Promise.resolve(null)), [gun], 0)
  const [tutar, setTutar] = useState('')
  const [not, setNot] = useState('')
  const [hata, setHata] = useState<string | null>(null)
  // What this screen just saved; a later visit reads the same from the server.
  const [yerel, setYerel] = useState<{ kurus: number; saat: string; at: number } | null>(null)
  const [mesgul, calistir] = useTekSefer()
  const odak = useRef<HTMLInputElement>(null)

  const o = rapor.veri
  // A rejected count is not live on the server (rapor_gunu leaves it out). The
  // local copy only stands in until the server has been read after the save;
  // from then on the server wins, so a rejection lets Personel count again.
  const sunucu = o ? canliSayim(o.v.sayim) : null
  const yerelGecerli = yerel !== null && (o === null || o.basla < yerel.at)
  const kayit =
    yerel && yerelGecerli
      ? { kurus: yerel.kurus, saat: yerel.saat, bekliyor: true }
      : sunucu && { kurus: sunucu.kurus, saat: formatSaat(sunucu.saat), bekliyor: sunucu.bekliyor }

  useEffect(() => {
    if (odak.current && !kayit && o) odak.current.focus()
  }, [!!o, !!kayit])

  if (kayit) {
    return (
      <div class="ekran">
        <main class="icerik sayim-bitti">
          <span class="sayim-tik">
            <SimgeTik boyut={32} />
          </span>
          <h1 class="sayim-bitti-baslik">Sayım kaydedildi</h1>
          <p class="sayim-bitti-tutar">
            {formatTL(kayit.kurus)}, {kayit.saat}.
          </p>
          {kayit.bekliyor && (
            <p>
              <span class="cip-durum ton-uyari">Onay bekliyor</span>
            </p>
          )}
          <button type="button" class="dugme dugme-ikincil sayim-don" onClick={() => git({ ekran: 'gise' })}>
            Gişe'ye dön
          </button>
        </main>
      </div>
    )
  }

  const geri = <Geri metin="Gişe" onBas={() => git({ ekran: 'gise' })} />
  if (gun === null) {
    return (
      <Ekran baslik="Kasa sayımı" ust={geri}>
        <p class="bilgi">Sayım 20:30'dan sonra yapılır.</p>
      </Ekran>
    )
  }

  function gonder() {
    const g = sayimGirdisi(tutar)
    if ('hata' in g) {
      setHata(g.hata)
      return
    }
    setHata(null)
    calistir(
      () => kasaSay(s, g.kurus, not),
      () => {
        setYerel({ kurus: g.kurus, saat: formatSaat(new Date()), at: Date.now() })
        rapor.yenile()
      },
      (m) => {
        setHata(m)
        // The save may have gone through before a timeout: ask the server.
        rapor.yenile()
      },
    )
  }

  return (
    <Ekran baslik="Kasa sayımı" ust={geri}>
      <p class="sayim-gun">{gunBasligi(gun, gun).alt}, 21:00</p>
      <Hata metin={rapor.hata} />
      {rapor.hata && <Dugme metin="Tekrar dene" onBas={rapor.yenile} ikincil />}
      {!o && !rapor.hata && <p class="bilgi">Yükleniyor…</p>}
      {o && (
        <>
          <section class="kart sayim-kutu">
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
          </section>
          <Hata metin={hata} />
          <Dugme metin="Sayımı kaydet" buyuk mesgul={mesgul} onBas={gonder} />
          <p class="sayim-alt">Yönetici onaylayınca kesinleşir.</p>
        </>
      )}
    </Ekran>
  )
}
