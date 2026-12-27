import { useEffect, useState } from 'preact/hooks'
import { formatTL, formatTutar, kurusToInput } from '../../../src/lib/money'
import { formatSaat } from '../../../src/lib/dates'
import type { OdemeYontemi } from '../../../src/lib/types'
import { gunIlerlemesi, personelEnEskiGun, raporGunu, sayimGunu, sayimKimMetni, sayimSaati, takvimGunu } from '../../../src/features/rapor/gun'
import { raporGorunumu } from '../../../src/features/rapor/gorunum'
import {
  ayBasligi,
  ayHucreleri,
  ayKaydir,
  gecenMetni,
  gunAdi,
  gunBasligi,
  gunKaydir,
  gunSecilir,
  izKonumu,
} from '../../../src/features/rapor/takvim'
import type { KasaGorunumu, RaporGorunumu, RaporGunu, RaporSayim } from '../../../src/features/rapor/types'
import { Dugme, Ekran, Geri, Hata, Iskelet, useTekSefer, useYukle } from '../parcalar'
import { SimgeGeri, SimgeIleri, SimgeKalem } from '../simgeler'
import { duzeltmeGirdisi, kasaSayimDuzelt } from '../sayimIslem'
import { KasaSayimPenceresi } from './KasaSayimi'
import { useSayimBaslangici, useSimdi } from './SayimKarti'
import type { EkranOzellik } from '../main'

/** The mockups say "Kart" here, not "Kredi Kartı" (the main app's YONTEM). */
const YONTEM: Record<OdemeYontemi, string> = { NAKIT: 'Nakit', KREDI_KARTI: 'Kart', HAVALE: 'Havale' }

function raporAl(s: EkranOzellik['s'], gun: string): Promise<RaporGunu> {
  return s.rpc<RaporGunu>('rapor_gunu', { p_gun: gun })
}

/**
 * Rapor (owner 06.12): the main app's Personel Rapor, copied — one 21:00 day
 * (D−1 21:00 → D 21:00 Istanbul), the total, its split by method, the 21:00
 * kasa sayımı with its pen. The terminal is the Personel app: the server
 * answers as Personel (7 days, no onay / beklenen / fark), and the screen
 * draws the Personel view (`raporGorunumu`, rol PERSONEL).
 * No gun = today, which rolls over at 21:00.
 */
export function Rapor({ s, git, gun: istenen, say = false }: EkranOzellik & { gun?: string; say?: boolean }) {
  const now = useSimdi(30000)
  const [secici, setSecici] = useState(false)
  const bugun = raporGunu(now)
  const enEski = personelEnEskiGun(now)
  const gun = istenen || bugun
  const acikGun = gun === bugun
  const sec = (g: string) => git(g === bugun ? { ekran: 'rapor' } : { ekran: 'rapor', gun: g })

  const rapor = useYukle(() => raporAl(s, gun), [gun], 60000, 'rapor:' + gun)
  // useYukle keeps the last day's answer while the next one loads.
  const v = rapor.veri && rapor.veri.gun === gun ? rapor.veri : null
  const hata = v ? null : rapor.hata
  const sayimBas = useSayimBaslangici(s) // 135
  const g = v
    ? raporGorunumu(v, 'PERSONEL', now, { raporGunu, sayimGunu: (d) => sayimGunu(d, sayimBas), takvimGunu, formatSaat })
    : null

  const baslik = gunBasligi(gun, bugun)
  const onceki = gunKaydir(gun, -1)
  const sonraki = gunKaydir(gun, 1)
  const sinir = { bugun, enEski }
  // Kasayı say (owner 16.12, "A"): a sheet over this page, never another
  // screen. #/kasaSayimi (Gişe's card) opens this page on the count day with
  // the sheet up. Saved: the count day is shown, its count row outlined.
  const sg = sayimGunu(now, sayimBas)
  const [pencere, setPencere] = useState(say && sg !== null)
  const [vurgu, setVurgu] = useState<string | null>(null)
  const kasayiSay = () => setPencere(true)
  const pencereKapat = () => {
    setPencere(false)
    if (say) sec(gun)
  }
  const kaydedildi = () => {
    setPencere(false)
    if (sg && (say || sg !== gun)) sec(sg)
    // The count day is already on screen (before 21:00): read it again.
    if (!sg || sg === gun) rapor.yenile()
    setVurgu(sg)
  }
  useEffect(() => {
    if (say && sg) setPencere(true)
    // sg: the setting may arrive after the page (135).
  }, [say, sg])
  useEffect(() => {
    if (!vurgu) return
    const t = window.setTimeout(() => setVurgu(null), 3000)
    return () => window.clearTimeout(t)
  }, [vurgu])
  // Right after 21:00 today is just "0 ₺" and a sentence (main app, Aplus-2105).
  const bos =
    v !== null &&
    g !== null &&
    acikGun &&
    gunIlerlemesi(now) < 1 / 24 &&
    v.toplam === 0 &&
    g.satirlar.every((x) => x.adet === 0) &&
    g.kasa.tur === 'SAYILMADI'

  return (
    <Ekran baslik="Rapor">
      <div class="rapor-sayfa">
        <div class="rapor-sayfalayici">
          <button
            type="button"
            class="rapor-ok"
            aria-label="Önceki gün"
            disabled={!gunSecilir(onceki, sinir)}
            onClick={() => sec(onceki)}
          >
            <SimgeGeri boyut={22} />
          </button>
          <button type="button" class="rapor-gun" aria-label="Gün seç" onClick={() => setSecici(true)}>
            <span class="rapor-gun-ad">{baslik.baslik} ▾</span>
            <span class="rapor-gun-alt">{baslik.alt}</span>
          </button>
          <button
            type="button"
            class="rapor-ok"
            aria-label="Sonraki gün"
            disabled={!gunSecilir(sonraki, sinir)}
            onClick={() => sec(sonraki)}
          >
            <SimgeIleri boyut={22} />
          </button>
        </div>

        {!hata && <GunIzi gun={gun} acik={acikGun && !(v ? v.kapandi : false)} now={now} />}

        {hata ? (
          <div class="rapor-hata">
            <p class="rapor-hata-baslik">Yüklenemedi.</p>
            <p class="rapor-hata-detay">{hata}</p>
            <button type="button" class="rapor-hata-dugme" onClick={rapor.yenile}>
              Tekrar dene
            </button>
          </div>
        ) : !v || !g ? (
          <Iskelet adet={1} sayfa />
        ) : bos ? (
          <div>
            <div class="rapor-kutu">
              <div class="rapor-hero">
                <Tutar kurus={0} soluk />
                <div class="rapor-serit-bos" />
              </div>
              <p class="rapor-bos-metin">Yeni gün 21:00'de başladı.</p>
            </div>
            {g.kasa.tur === 'SAYILMADI' && g.kasa.saydir && (
              <button type="button" class="rapor-say rapor-say-buyuk" onClick={kasayiSay}>
                Kasayı say
              </button>
            )}
          </div>
        ) : (
          <ParaKutusu v={v} g={g} git={git} kasayiSay={kasayiSay} vurgu={vurgu === v.gun} />
        )}
      </div>

      {secici && (
        <GunSecici
          secili={gun}
          bugun={bugun}
          enEski={enEski}
          kapat={() => setSecici(false)}
          onSec={(x) => {
            setSecici(false)
            sec(x)
          }}
        />
      )}
      {pencere && sg && (
        <KasaSayimPenceresi s={s} gun={sg} kapat={pencereKapat} kaydedildi={kaydedildi} yenile={rapor.yenile} />
      )}
    </Ekran>
  )
}

/** The hero number: "12.450" with a smaller "₺" beside it. */
function Tutar({ kurus, soluk = false }: { kurus: number; soluk?: boolean }) {
  return (
    <div class={soluk ? 'rapor-tutar soluk' : 'rapor-tutar'}>
      {formatTutar(kurus)}
      <span class="rapor-tutar-tl">₺</span>
    </div>
  )
}

/** Today: a filled part up to now, a dot and the time. A closed day: "Kapandı" between its two 21:00s. */
function GunIzi({ gun, acik, now }: { gun: string; acik: boolean; now: Date }) {
  if (!acik) {
    return (
      <div class="rapor-iz">
        <div class="rapor-iz-cizgi dolu" />
        <div class="rapor-iz-etiketler">
          <span>{gunAdi(gunKaydir(gun, -1))} 21:00</span>
          <span class="rapor-iz-kapandi">Kapandı</span>
          <span>{gunAdi(gun)} 21:00</span>
        </div>
      </div>
    )
  }
  const iz = izKonumu(gunIlerlemesi(now))
  // The 14 px dot stays inside the track at both ends.
  const nokta = `calc(${iz.yuzde}% - ${(iz.yuzde * 14) / 100}px)`
  const saatYeri =
    iz.hiza === 'sol' ? { left: '0' } : iz.hiza === 'sag' ? { right: '0' } : { left: `${iz.yuzde}%` }
  return (
    <div class="rapor-iz">
      <div class="rapor-iz-cizgi">
        <div class="rapor-iz-dolu" style={{ width: `${iz.yuzde}%` }} />
        <span class="rapor-iz-nokta" aria-hidden="true" style={{ left: nokta }} />
      </div>
      <div class="rapor-iz-etiketler">
        <span class={iz.bas ? '' : 'gizli'}>Dün 21:00</span>
        <span class={iz.hiza === 'orta' ? 'rapor-iz-saat orta' : 'rapor-iz-saat'} style={saatYeri}>
          {formatSaat(now)}
        </span>
        <span class={iz.bit ? '' : 'gizli'}>21:00</span>
      </div>
    </div>
  )
}

function ParaKutusu({
  v,
  g,
  git,
  kasayiSay,
  vurgu,
}: {
  v: RaporGunu
  g: RaporGorunumu
  git: EkranOzellik['git']
  kasayiSay: () => void
  /** Just saved: outline the count row for a moment. */
  vurgu: boolean
}) {
  const dolu = g.satirlar.filter((x) => x.yuzde > 0)
  return (
    <div class="rapor-kutu">
      <div class="rapor-hero">
        <Tutar kurus={v.toplam} />
        {dolu.length > 0 ? (
          <div
            class="rapor-serit"
            role="img"
            aria-label={g.satirlar.map((x) => `${YONTEM[x.yontem]} yüzde ${x.yuzde}`).join(', ')}
          >
            {dolu.map((x) => (
              <div key={x.yontem} class={`rapor-serit-parca renk-${x.yontem}`} style={{ flex: `${x.yuzde} 1 0` }} />
            ))}
          </div>
        ) : (
          <div class="rapor-serit-bos" />
        )}
      </div>
      {g.karsilastirma && v.onceki_toplam !== null && (
        <p class="rapor-gecen">
          {gecenMetni(v.gun, v.kapandi)} <b>{formatTL(v.onceki_toplam)}</b>
          {g.karsilastirma.yon !== 'ayni' && (
            <span class={g.karsilastirma.yon === 'artti' ? 'rapor-ok-yon artti' : 'rapor-ok-yon azaldi'}>
              {g.karsilastirma.yon === 'artti' ? '▲' : '▼'} %{g.karsilastirma.yuzde}
            </span>
          )}
        </p>
      )}

      <div class="rapor-satirlar">
        {g.satirlar.map((x) => (
          <div key={x.yontem} class="rapor-satir">
            <span class={`rapor-satir-renk renk-${x.yontem}`} aria-hidden="true" />
            <span class="rapor-satir-sol">
              <span class="rapor-satir-ad">{YONTEM[x.yontem]}</span>
              <span class="rapor-satir-alt">{x.adet} ödeme</span>
            </span>
            <span class="rapor-satir-sag">
              <span class="rapor-satir-tutar">{formatTL(x.kurus)}</span>
              <span class="rapor-satir-alt">%{x.yuzde}</span>
            </span>
          </div>
        ))}
      </div>

      <div class={vurgu ? 'rapor-kasa-vurgu acik' : 'rapor-kasa-vurgu'}>
        <KasaBolumu kasa={g.kasa} gun={v.gun} sayimId={v.sayim ? v.sayim.id : null} git={git} kasayiSay={kasayiSay} />
      </div>
    </div>
  )
}

/** Personel's side of the main app's KasaBolumu: no expected amount, no difference. */
function KasaBolumu({
  kasa,
  gun,
  sayimId,
  git,
  kasayiSay,
}: {
  kasa: KasaGorunumu
  gun: string
  sayimId: string | null
  git: EkranOzellik['git']
  kasayiSay: () => void
}) {
  if (kasa.tur === 'SAYILMADI') {
    return (
      <div class="rapor-kasa">
        <div class="rapor-kasa-ust">
          <span class="rapor-kasa-ad">Kasa sayımı, 21:00</span>
          <span class="rapor-kasa-soluk">Sayılmadı</span>
        </div>
        {kasa.saydir && (
          <button type="button" class="rapor-say" onClick={kasayiSay}>
            Kasayı say
          </button>
        )}
      </div>
    )
  }
  return (
    <div class="rapor-kasa">
      <div class="rapor-kasa-ust">
        <span class="rapor-kasa-ad">Kasa sayımı, {sayimSaati(kasa.saat)}</span>
        <span class="rapor-kasa-tutar">
          {kasa.duzeltme ? (
            <span>
              <s class="rapor-kasa-eski">{formatTutar(kasa.sayilan)}</s> {formatTL(kasa.duzeltme.yeni)}
            </span>
          ) : (
            formatTL(kasa.sayilan)
          )}
        </span>
        {kasa.kalem && sayimId && (
          <button
            type="button"
            class="rapor-kalem"
            aria-label="Sayımı düzelt"
            title="Sayımı düzelt"
            onClick={() => git({ ekran: 'sayimDuzelt', id: sayimId, gun })}
          >
            <SimgeKalem boyut={20} />
          </button>
        )}
      </div>
      <div class="rapor-kasa-kim">
        {kasa.onayBekliyor && <span class="cip-durum ton-uyari">Onay bekliyor</span>}
        {kasa.duzeltme && <span class="cip-durum ton-uyari">Düzeltme onay bekliyor</span>}
        <span class="rapor-kasa-kisi">
          {sayimKimMetni(kasa.kim, kasa.saat)}
        </span>
      </div>
    </div>
  )
}

const HAFTA = ['Pt', 'Sa', 'Ça', 'Pe', 'Cu', 'Ct', 'Pz']

/**
 * "Gün seç" (the main app's GunSecici): the month, days after today and before
 * Personel's oldest day grey; "Bugüne dön" where Kapat sits on AltSayfa.
 * Rows of flex, no grid (Chrome 56).
 */
function GunSecici({
  secili,
  bugun,
  enEski,
  kapat,
  onSec,
}: {
  secili: string
  bugun: string
  enEski: string
  kapat: () => void
  onSec: (gun: string) => void
}) {
  const [ay, setAy] = useState(secili.slice(0, 7))
  const sinir = { bugun, enEski }
  const oncekiVar = enEski.slice(0, 7) < ay
  const sonrakiVar = ay < bugun.slice(0, 7)
  const hucreler = ayHucreleri(ay)
  while (hucreler.length % 7 !== 0) hucreler.push(null)
  const haftalar: (string | null)[][] = []
  for (let i = 0; i < hucreler.length; i += 7) haftalar.push(hucreler.slice(i, i + 7))

  return (
    <div
      class="onay-ortu"
      onClick={(e) => {
        if (e.target === e.currentTarget) kapat()
      }}
    >
      <div class="alt-sayfa takvim" role="dialog" aria-label="Gün seç">
        <div class="alt-sayfa-ust">
          <p class="onay-baslik">Gün seç</p>
          <button type="button" class="dugme dugme-yumusak alt-sayfa-kapat" onClick={() => onSec(bugun)}>
            Bugüne dön
          </button>
        </div>
        <div class="takvim-ay">
          <button
            type="button"
            class="rapor-ok"
            aria-label="Önceki ay"
            disabled={!oncekiVar}
            onClick={() => setAy(ayKaydir(ay, -1))}
          >
            ‹
          </button>
          <p class="takvim-ay-ad">{ayBasligi(ay)}</p>
          <button
            type="button"
            class="rapor-ok"
            aria-label="Sonraki ay"
            disabled={!sonrakiVar}
            onClick={() => setAy(ayKaydir(ay, 1))}
          >
            ›
          </button>
        </div>
        <div class="takvim-satir takvim-hafta">
          {HAFTA.map((h) => (
            <span key={h} class="takvim-hucre">
              {h}
            </span>
          ))}
        </div>
        {haftalar.map((h, i) => (
          <div key={i} class="takvim-satir">
            {h.map((x, j) => {
              if (x === null) return <span key={`b${j}`} class="takvim-hucre" />
              const sinif = x === secili ? 'takvim-gun secili' : x === bugun ? 'takvim-gun bugun' : 'takvim-gun'
              return (
                <span key={x} class="takvim-hucre">
                  <button
                    type="button"
                    class={sinif}
                    disabled={!gunSecilir(x, sinir)}
                    aria-pressed={x === secili}
                    onClick={() => onSec(x)}
                  >
                    {Number(x.slice(8, 10))}
                  </button>
                </span>
              )
            })}
          </div>
        ))}
        <p class="takvim-not">Son 7 gün görünür.</p>
      </div>
    </div>
  )
}

/** "5 Aralık Cumartesi, 21:00" for today / yesterday, "26 Kasım, Perşembe, 21:00" before; counted earlier: that time (main app). */
function gunMetni(gun: string, sayim: RaporSayim | null): string {
  const b = gunBasligi(gun, raporGunu(new Date()))
  const ad = b.baslik === 'Bugün' || b.baslik === 'Dün' ? b.alt : `${b.baslik}, ${b.alt}`
  return `${ad}, ${sayimSaati(sayim ? formatSaat(sayim.sayim_at) : undefined)}`
}

/**
 * Sayımı düzelt (the main app's SayimDuzelt, Personel side; still blind). The
 * route carries the count's id and its day; the count comes from that day's
 * rapor_gunu. A Personel's correction waits for the Yönetici.
 */
export function SayimDuzelt({ s, git, id, gun }: EkranOzellik & { id: string; gun: string }) {
  const rapor = useYukle(() => raporAl(s, gun), [gun], 0)
  const v = rapor.veri
  const sayim = v && v.sayim && v.sayim.id === id ? v.sayim : null
  const geri = () => git(gun === raporGunu(new Date()) ? { ekran: 'rapor' } : { ekran: 'rapor', gun })

  return (
    <Ekran baslik="Sayımı düzelt" ust={<Geri metin="Rapor" onBas={geri} />}>
      {v && <p class="sayim-gun">{gunMetni(gun, sayim)}</p>}
      {rapor.hata && !v ? (
        <div>
          <Hata metin={rapor.hata} />
          <Dugme metin="Tekrar dene" onBas={rapor.yenile} ikincil />
        </div>
      ) : !v ? (
        <Iskelet adet={1} sayfa />
      ) : !sayim ? (
        <p class="bilgi">Sayım bulunamadı.</p>
      ) : (
        <DuzeltForm s={s} sayimId={sayim.id} onceki={sayim.sayilan_kurus} bitti={geri} />
      )}
    </Ekran>
  )
}

function DuzeltForm({
  s,
  sayimId,
  onceki,
  bitti,
}: {
  s: EkranOzellik['s']
  sayimId: string
  onceki: number
  bitti: () => void
}) {
  const [tutar, setTutar] = useState(() => kurusToInput(onceki))
  const [sebep, setSebep] = useState('')
  const [hata, setHata] = useState<string | null>(null)
  const [mesgul, calistir] = useTekSefer()

  function gonder() {
    const d = duzeltmeGirdisi(tutar, sebep, onceki)
    if ('hata' in d) {
      setHata(d.hata)
      return
    }
    setHata(null)
    // Back to Rapor for that day: the waiting correction shows its chip there.
    calistir(() => kasaSayimDuzelt(s, sayimId, d.kurus, d.sebep), bitti, (m) => setHata(m))
  }

  return (
    <div>
      <section class="kart sayim-kutu">
        <div class="duzelt-kaydedilen">
          <span>Kaydedilen</span>
          <b>{formatTL(onceki)}</b>
        </div>
        <label class="alan">
          <span class="alan-etiket">Doğru tutar</span>
          <span class="sayim-tutar">
            <input
              class="sayim-tutar-girdi"
              value={tutar}
              inputMode="decimal"
              autoComplete="off"
              aria-label="Doğru tutar"
              autoFocus
              onInput={(e) => {
                setTutar(e.currentTarget.value)
                setHata(null)
              }}
            />
            <span class="sayim-tl">₺</span>
          </span>
        </label>
        <label class="alan">
          <span class="alan-etiket">Sebep</span>
          <textarea
            class="alan-girdi alan-not"
            rows={2}
            maxLength={200}
            value={sebep}
            onInput={(e) => {
              setSebep(e.currentTarget.value)
              setHata(null)
            }}
          />
        </label>
      </section>
      <Hata metin={hata} />
      <Dugme metin="Düzeltmeyi gönder" buyuk mesgul={mesgul} onBas={gonder} />
      <p class="sayim-alt">Yönetici onaylayınca geçerli olur.</p>
    </div>
  )
}
