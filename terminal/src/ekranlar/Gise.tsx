import { useEffect, useRef, useState } from 'preact/hooks'
import { formatPlaka, normalizePlaka } from '../../../src/lib/plaka'
import { formatTL } from '../../../src/lib/money'
import { formatGoreceli, gunEkle, istanbulGun } from '../../../src/lib/dates'
import { sureMetni } from '../../../src/lib/sure'
import { kapaliBiletIslemYapabilir, odemeCipiGoster, uzunKalan } from '../../../src/lib/bilet'
import { cikisAraligi } from '../../../src/lib/cikisAraligi'
import { olusturanAdi, yapanGoster } from '../../../src/lib/olusturan'
import { listeUcretMetni } from '../../../src/features/gise/yikama'
import { anlasmaBittiUyarisi } from '../../../src/features/gise/anlasma'
import { ICERIDE_SAYFA, grupluSirala, icerideGorunen } from '../../../src/features/gise/iceride'
import {
  MUSTERI_FILTRELERI,
  musteriParametreleri,
  musteriSuz,
  type MusteriFiltre,
} from '../../../src/features/gise/musteriTuru'
import { biletDoldu, dolanHaritasi, DOLDU_ETIKET } from '../../../src/features/abonman/doldu'
import { fisAdaylari } from '../../../src/features/fis/fisIste'
import { girisKapaliSeridi } from '../../../src/features/gise/kameraSeridi'
import { ODEME_DURUM_ETIKET, ODEME_ETIKET, type AcikBilet, type GunlukOzet, type Kaynak } from '../../../src/lib/types'
import { gunIlerlemesi, gunUclari } from '../../../src/features/rapor/gun'
import { SimgeAra, SimgeAraba, SimgeCikis, SimgeFotoKamera, SimgeKamera, SimgeKasa, SimgeOk, SimgeQr, SimgeUyari, SimgeYikama } from '../simgeler'
import { Ekran, Geri, Hata, Iskelet, Kart, misafirRozeti, useYukle, UstZil } from '../parcalar'
import { benKimim, type Ben } from '../oturumIslem'
import { giseDurumu, giseDurumunuSifirla, type GiseDonem, type GiseFiltre } from '../giseDurum'
import {
  acikBiletler,
  acikIstisnaSayisi,
  adlar as adlarAl,
  cikanlar,
  dolanAbonmanlar,
  CIKAN_SAYFA,
  girisFisleri,
  icerideAra,
  gunlukOzet,
  kameraGirisiKapali,
  terkEsikSaat,
  vardiyamId,
  type CikanBilet,
  type OdemeFiltre,
} from '../giseIslem'
import { SayimKarti } from './SayimKarti'
import { okutDosyaKoy } from './Okut'
import type { EkranOzellik } from '../main'
import { onbellek } from '../onbellek'
import { biletOnYukle } from '../biletVeri'

// Çözülmemiş kayıtlar → "Çıkış" opens Gişe with the plate already searched.
let bekleyenArama = ''
export function aramaKoy(q: string) {
  bekleyenArama = q
}

// Remembered while the terminal runs; a PIN sign-in starts it over
// (giseDurum.ts, owner 03.12: Çıkanlar opens on "3 gün").
type Filtre = GiseFiltre
type Donem = GiseDonem
const durum = giseDurumu
giseDurumunuSifirla(ICERIDE_SAYFA)

const ODEME_FILTRELERI: { deger: OdemeFiltre; etiket: string }[] = [
  { deger: 'TUMU', etiket: 'Tümü' },
  { deger: 'ALINDI', etiket: ODEME_DURUM_ETIKET.ALINDI },
  { deger: 'ALINMADI', etiket: ODEME_DURUM_ETIKET.ALINMADI },
]

/** Who did it, as the main app's OlusturanEtiketi: the camera as its icon. */
export function Yapan({ id, kaynak, adlar }: { id: string | null; kaynak: Kaynak | null; adlar: Map<string, string> }) {
  if (kaynak === 'KAMERA') {
    return (
      <span class="simge-satir" aria-label="Kamera" title="Kamera">
        <SimgeKamera />
      </span>
    )
  }
  return <>{olusturanAdi(id, kaynak, adlar)}</>
}

/**
 * Gişe, laid out like the main app's for a Personel (owner 28.11): who holds
 * the shift + Devral, occupancy, Çözülmemiş kayıtlar,
 * Bugün / 3 gün, search, İçeride / Çıkanlar (+ Ödeme), the two lists with
 * "Daha fazla göster", and Giriş bottom right. Lists poll (spec).
 */
export function Gise({ s, git }: EkranOzellik) {
  const [ben, setBen] = useState<Ben | null>(() => onbellek.oku<Ben>('gise:ben') || null)
  const [benHata, setBenHata] = useState<string | null>(null)
  const [sorgu, setSorgu] = useState(() => {
    const q = bekleyenArama
    bekleyenArama = ''
    return q
  })
  // Arrived as "Çıkış" from Çözülmemiş kayıtlar: say what to do here.
  const aramaOdak = useRef(sorgu !== '')
  const [aranan, setAranan] = useState(sorgu)
  const [filtre, setFiltreD] = useState<Filtre>(sorgu ? 'ICERIDE' : durum.filtre)
  const [donem, setDonemD] = useState<Donem>(durum.donem)
  const [odeme, setOdemeD] = useState<OdemeFiltre>(durum.odeme)
  const [musteri, setMusteriD] = useState<MusteriFiltre>(durum.musteri)
  const [icerdeAdet, setIcerdeAdetD] = useState(durum.icerdeAdet)
  const [cikanSayfa, setCikanSayfaD] = useState(durum.cikanSayfa)
  function setFiltre(f: Filtre) {
    durum.filtre = f
    setFiltreD(f)
  }
  function setCikanSayfa(n: number) {
    durum.cikanSayfa = n
    setCikanSayfaD(n)
  }
  function setDonem(d: Donem) {
    durum.donem = d
    setDonemD(d)
    setCikanSayfa(1)
  }
  function setOdeme(o: OdemeFiltre) {
    durum.odeme = o
    setOdemeD(o)
    setCikanSayfa(1)
  }
  // Owner 11.12: customer type, on both lists (the main app's menu chip).
  function setMusteri(m: MusteriFiltre) {
    durum.musteri = m
    setMusteriD(m)
    setCikanSayfa(1)
  }
  function setIcerdeAdet(n: number) {
    durum.icerdeAdet = n
    setIcerdeAdetD(n)
  }
  const zaman = useRef(0)

  useEffect(() => {
    benKimim(s).then(
      (b) => {
        onbellek.yaz('gise:ben', b)
        setBen(b)
      },
      (e: Error) => {
        setBenHata(e.message)
        if (!s.oturum()) git({ ekran: 'pin' })
      },
    )
  }, [])

  // Owner 29.11 (search was slow): İçeride filters on every key from the
  // list already here (icerideAra, the server's own rule); the first letter
  // refreshes that list once so a car that just came in is found too.
  // Çıkanlar still asks the server, 300 ms after typing stops.
  function aramaYaz(q: string) {
    if (!sorgu.trim() && q.trim()) iceride.yenile()
    setSorgu(q)
    setIcerdeAdet(ICERIDE_SAYFA)
    window.clearTimeout(zaman.current)
    zaman.current = window.setTimeout(() => {
      setAranan(q.trim())
      setCikanSayfa(1)
    }, 300)
  }

  // Owner 18.12: every Gişe answer is remembered, so coming back draws at once.
  const ozet = useYukle(() => gunlukOzet(s), [], 30000, 'gise:ozet')
  // 099 N3 (owner 30.11): camera input off → the main app's Personel strip.
  const kameraKapali = useYukle(() => kameraGirisiKapali(s), [], 60000, 'gise:kamera')
  const istisna = useYukle(() => acikIstisnaSayisi(s), [], 60000, 'gise:istisna')
  const iceride = useYukle(() => acikBiletler(s, ''), [], 15000, 'gise:iceride')
  const esik = useYukle(() => terkEsikSaat(s), [], 600000, 'gise:esik')
  const vardiyam = useYukle(() => vardiyamId(s), [], 60000, 'gise:vardiyam')
  const adlar = useYukle(() => adlarAl(s), [], 300000, 'gise:adlar')

  // Çıkanlar: Bugün, or today and the two days before (067). Every page shown
  // so far is fetched again on each poll, so the list never jumps.
  const bugun = istanbulGun()
  const dolan = useYukle(() => dolanAbonmanlar(s, bugun, dolanHaritasi), [bugun], 60000, 'gise:dolan').veri // 139
  const aralik = cikisAraligi(donem === 'UC_GUN' ? gunEkle(-2, bugun) : bugun, bugun)
  const cikanQ = normalizePlaka(aranan)
  const cikan = useYukle(
    () => {
      if (filtre !== 'CIKAN') return Promise.resolve(null)
      const sayfalar: Promise<CikanBilet[]>[] = []
      for (let i = 0; i < cikanSayfa; i++) sayfalar.push(cikanlar(s, { gte: aralik.gte, lt: aralik.lt, odeme, q: cikanQ, sayfa: i, musteri: musteriParametreleri(musteri) }))
      return Promise.all(sayfalar).then((p) => ({
        satirlar: ([] as CikanBilet[]).concat(...p),
        devam: (p[p.length - 1] || []).length === CIKAN_SAYFA,
      }))
    },
    [filtre, aralik.gte, odeme, musteri, cikanQ, cikanSayfa],
    30000,
    ['gise:cikan', filtre, aralik.gte, odeme, musteri, cikanQ, cikanSayfa].join('|'),
  )

  // 088: camera entries of the last hour with no entry fiş yet → "Fiş ver".
  // From the whole list, so typing never re-asks which have a fiş.
  const tumIceride = iceride.veri || []
  // Owner 02.12: normal and Sabit ücretli first, then Misafir, then Abonman,
  // newest entry first in each — as in the main app.
  const icerideListe = grupluSirala(musteriSuz(icerideAra(tumIceride, sorgu, normalizePlaka), musteri), (b) => b.giris_at)
  const adaylar = fisAdaylari(tumIceride, Date.now())
  const fisli = useYukle(() => girisFisleri(s, adaylar), [adaylar.join(',')], 30000, 'gise:fisli:' + adaylar.join(','))
  const fisliler = fisli.veri
  const fisIste = fisliler ? adaylar.filter((id) => fisliler.indexOf(id) < 0) : []

  const esikSaat = esik.veri === undefined ? null : esik.veri
  const icerde = icerideGorunen(icerideListe, icerdeAdet, sorgu.trim() !== '', (b) => uzunKalan(b, esikSaat))
  const ad = adlar.veri || new Map<string, string>()
  const o = ozet.veri
  const acikSayi = istisna.veri || 0
  const cikanSatir = cikan.veri ? cikan.veri.satirlar : []
  const odemeF = ODEME_FILTRELERI.find((f) => f.deger === odeme)
  const odemeEtiket = odemeF ? odemeF.etiket : 'Tümü'
  const musteriF = MUSTERI_FILTRELERI.find((f) => f.deger === musteri)
  const musteriEtiket = musteriF ? musteriF.etiket : 'Tümü'
  const musteriKisa = musteriF ? musteriF.kisa : 'Tümü'

  return (
    <Ekran
      baslik="Gişe"
      // Owner 29.11: no occupancy badge in the top bar; the Doluluk card says it.
      // Owner 15.12: the notifications bell sits left of Devral.
      ust={
        <span class="ust-sag">
          <UstZil s={s} git={git} />
          <Geri metin="Devral" onBas={() => git({ ekran: 'pin' })} />
        </span>
      }
    >
      {/* Owner 18.12: no "Vardiya" without a name while loading; the strip keeps its height. */}
      <p class="serit">{ben ? `Vardiyada: ${ben.ad_soyad}` : '\u00a0'}</p>
      <Hata metin={benHata} />
      <KameraSeridi serit={girisKapaliSeridi(kameraKapali.veri)} />
      {/* 123/124: the 21:00 count reminder, 20:45–23:59, until that day is counted. */}
      <SayimKarti s={s} git={git} />
      {o && <DolulukKarti ozet={o} />}

      {/* Owner 18.12: the main app's card (MenuKart): a camera tile, orange
          while something waits, and no count badge. */}
      <button type="button" class="arac" onClick={() => git({ ekran: 'istisnalar' })}>
        <span class={acikSayi > 0 ? 'tile tile-kucuk ton-uyari' : 'tile tile-kucuk ton-notr'}>
          <SimgeFotoKamera boyut={18} />
        </span>
        <span class="esnek">
          <span class="arac-plaka" style={{ fontSize: '16px' }}>
            Çözülmemiş kayıtlar
          </span>
          <span class="arac-alt" style={{ display: 'block' }}>
            {istisna.veri == null
              ? '\u00a0'
              : acikSayi > 0
                ? `${acikSayi} eşleşmeyen giriş/çıkış olayı`
                : 'Eşleşmeyen giriş/çıkış olayı yok'}
          </span>
        </span>
      </button>

      {aramaOdak.current && <p class="serit-vurgu">Çıkan aracı listeden seçin.</p>}
      <div class="arama-qr">
      <label class="arama">
        <span class="arama-simge">
          <SimgeAra boyut={20} />
        </span>
        <input
          class="alan-girdi arama-girdi arama-girdi-qr"
          value={sorgu}
          aria-label="Plaka ara"
          placeholder="Plaka ara"
          autoComplete="off"
          autoCapitalize="characters"
          spellcheck={false}
          maxLength={15}
          onInput={(e) => aramaYaz(e.currentTarget.value.toUpperCase())}
        />
      </label>
      {/* 125 (owner 10.12): one tap from Gişe to the fiş's QR. */}
      <button type="button" class="arama-qr-dugme" aria-label="Fiş okut" onClick={() => git({ ekran: 'fisOkut' })}>
        <SimgeQr boyut={24} />
      </button>
      </div>

      <div class="cipler">
        <button type="button" class={filtre === 'ICERIDE' ? 'cip cip-simge secili' : 'cip cip-simge'} onClick={() => setFiltre('ICERIDE')}>
          <SimgeAraba boyut={18} />
          <span>İçeride</span>
        </button>
        <button type="button" class={filtre === 'CIKAN' ? 'cip cip-simge secili' : 'cip cip-simge'} onClick={() => setFiltre('CIKAN')}>
          <SimgeCikis boyut={18} />
          <span>Çıkanlar</span>
        </button>
        {/* Owner 17.12, design "A" (as the main app's MusteriMenusu): the
            customer type ends this row as text after a thin line, the short
            name on the trigger ("Sabit"), the full one in the menu. */}
        <div class="musteri-kutu">
          <span class="musteri-ayrac" aria-hidden="true" />
          <label class="musteri-metin">
            <span class={musteri === 'TUMU' ? '' : 'musteri-cizgi musteri-' + musteri}>{musteriKisa}</span> ▾
            <select aria-label="Müşteri türü" value={musteri} onChange={(e) => setMusteri(e.currentTarget.value as MusteriFiltre)}>
              {MUSTERI_FILTRELERI.map((f) => (
                <option key={f.deger} value={f.deger}>
                  {f.etiket}
                </option>
              ))}
            </select>
          </label>
        </div>
      </div>
      {/* 067: Personel see exits from today or the last 3 days — two chips,
          no calendar; with Ödeme they are on Çıkanlar only (owner 29.11). */}
      {filtre === 'CIKAN' && (
      <div class="cipler">
        {filtre === 'CIKAN' && (
          <button type="button" class={donem === 'BUGUN' ? 'cip secili' : 'cip'} onClick={() => setDonem('BUGUN')}>
            Bugün
          </button>
        )}
        {filtre === 'CIKAN' && (
          <button type="button" class={donem === 'UC_GUN' ? 'cip secili' : 'cip'} onClick={() => setDonem('UC_GUN')}>
            3 gün
          </button>
        )}
        {filtre === 'CIKAN' && (
          <label class={odeme === 'TUMU' ? 'cip cip-menu' : 'cip cip-menu secili'}>
            <span>{odeme === 'TUMU' ? 'Ödeme' : odemeEtiket} ▾</span>
            <select aria-label="Ödeme" value={odeme} onChange={(e) => setOdeme(e.currentTarget.value as OdemeFiltre)}>
              {ODEME_FILTRELERI.map((f) => (
                <option key={f.deger} value={f.deger}>
                  {f.etiket}
                </option>
              ))}
            </select>
          </label>
        )}
      </div>
      )}

      {filtre === 'ICERIDE' ? (
        <section>
          <h3 class="bolum-baslik">
            İçeride {iceride.veri && <span class="soluk">{icerideListe.length}</span>}
          </h3>
          <Hata metin={iceride.hata} />
          {!iceride.veri && !iceride.hata && <Iskelet />}
          {iceride.veri && icerideListe.length === 0 && (
            <div class="bos">
              <p class="bos-baslik">{sorgu || musteri !== 'TUMU' ? 'Eşleşen araç yok' : 'İçeride araç yok'}</p>
              <p class="kucuk">
                {sorgu
                  ? 'Plakanın tamamını değil, son rakamlarını da arayabilirsiniz. Kaydı hiç yoksa kayıp bilet ücreti alın.'
                  : 'Giriş yapılan araçlar burada listelenir.'}
              </p>
            </div>
          )}
          {icerde.gorunen.map((b) => (
            <IcerideSatir key={b.id} s={s} b={b} esik={esikSaat} adlar={ad} fisIste={fisIste.indexOf(b.id) >= 0} doldu={biletDoldu(b, dolan, istanbulGun) !== null} git={git} />
          ))}
          {icerde.kalan > 0 && (
            <button type="button" class="dugme dugme-ikincil" onClick={() => setIcerdeAdet(icerdeAdet + ICERIDE_SAYFA)}>
              Daha fazla göster ({icerde.kalan} araç daha{icerde.kalanUzun > 0 ? ` · ${icerde.kalanUzun} uzun kalan` : ''})
            </button>
          )}
        </section>
      ) : (
        <section>
          <h3 class="bolum-baslik">Son çıkanlar</h3>
          <Hata metin={cikan.hata} />
          {!cikan.veri && !cikan.hata && <Iskelet />}
          {cikan.veri && cikanSatir.length === 0 && (
            <p class="kucuk">
              {odeme !== 'TUMU' || musteri !== 'TUMU'
                ? `Bu filtreye uyan çıkış yok (${[odeme !== 'TUMU' ? odemeEtiket : '', musteri !== 'TUMU' ? musteriEtiket : ''].filter(Boolean).join(', ')}).`
                : sorgu
                  ? 'Bu plakayla eşleşen çıkış yok.'
                  : 'Bu tarihlerde çıkış yok.'}
            </p>
          )}
          {cikanSatir.map((b) => (
            <CikanSatir key={b.id} s={s} b={b} vardiyam={vardiyam.veri || null} adlar={ad} doldu={biletDoldu(b, dolan, istanbulGun) !== null} git={git} />
          ))}
          {cikan.veri && cikan.veri.devam && (
            <button type="button" class="dugme dugme-ikincil" onClick={() => setCikanSayfa(cikanSayfa + 1)}>
              Daha fazla göster
            </button>
          )}
        </section>
      )}

      <button type="button" class="bag" onClick={() => git({ ekran: 'kayip' })}>
        Kaydı olmayan araç — kayıp bilet ücreti al
      </button>
      {/* Okut (owner 09.12, terminal only): the camera opens at once. */}
      <label class="fab fab-okut">
        <SimgeKamera boyut={20} />
        <span class="fab-okut-metin">Okut</span>
        <input
          type="file"
          accept="image/*"
          capture="environment"
          class="gizli-dosya"
          onChange={(e) => {
            const girdi = e.currentTarget
            const d = girdi.files && girdi.files[0]
            girdi.value = ''
            if (!d) return
            okutDosyaKoy(d)
            git({ ekran: 'okut' })
          }}
        />
      </label>
      <button type="button" class="fab" onClick={() => git({ ekran: 'giris' })}>
        + Giriş
      </button>
    </Ekran>
  )
}

// The main app's BiletKart: tile, plate, then time · who (no bays on the
// terminal, owner 29.11), and on the
// right the stay with the fee under it (priced by acik_bilet_ara, the same
// figure Tahsilat shows).
function IcerideSatir({
  s,
  b,
  esik,
  adlar,
  fisIste,
  doldu,
  git,
}: {
  s: EkranOzellik['s']
  b: AcikBilet
  esik: number | null
  adlar: Map<string, string>
  fisIste: boolean
  doldu: boolean
  git: EkranOzellik['git']
}) {
  const mr = misafirRozeti(b.misafir_kurus)
  return (
    <button type="button" class="arac" onTouchStart={() => biletOnYukle(s, b.id)} onClick={() => git({ ekran: 'bilet', biletId: b.id })}>
      <span class={`tile ton-${b.abonman_id ? 'basari' : mr ? mr.ton : 'notr'}`}>
        <SimgeAraba />
        {b.yikama_kurus ? (
          <span class="tile-rozet">
            <SimgeYikama />
          </span>
        ) : null}
      </span>
      <span class="esnek" style={{ minWidth: 0 }}>
        <span class="satir-ust">
          <span class="esnek" style={{ minWidth: 0 }}>
            <span class="arac-plaka">{formatPlaka(b.plaka)}</span>
            {b.plaka_supheli && <span class="supheli">!</span>}
            <span class="arac-alt" style={{ display: 'block' }}>
              {formatGoreceli(b.giris_at)}
              {b.gecikmeli_kayit ? ' · gecikmeli' : ''}
              {yapanGoster(b.giris_by, b.giris_kaynak) ? ' · ' : ''}
              {yapanGoster(b.giris_by, b.giris_kaynak) && <Yapan id={b.giris_by} kaynak={b.giris_kaynak} adlar={adlar} />}
            </span>
          </span>
          <span class="satir-sag">
            <b>{sureMetni(b.giris_at)}</b>
            <b class={b.abonman_id ? 'yazi-basari' : ''}>{listeUcretMetni({ ...b, yikama_kurus: b.yikama_kurus || null }, formatTL)}</b>
          </span>
        </span>
        <span class="kucuk-cipler" style={{ display: 'block' }}>
          {/* 122: the final fee was paid up front (Tahsilat al). */}
          {b.on_tahsil && <span class="kucuk-cip ton-basari">Tahsilat alındı</span>}
          {fisIste && <span class="kucuk-cip ton-marka">Fiş ver</span>}
          {uzunKalan(b, esik) && <span class="kucuk-cip ton-uyari">Uzun kalış</span>}
          {anlasmaBittiUyarisi(b, Date.now()) && <span class="kucuk-cip ton-uyari">Anlaşma bitti</span>}
          {b.iptal_talebi && <span class="kucuk-cip ton-uyari">İptal bekliyor</span>}
          {b.abonman_id && <AbonmanCipi doldu={doldu} />}
          {mr && <span class={`kucuk-cip ton-${mr.ton}`}>{mr.ad}</span>}
        </span>
      </span>
    </button>
  )
}

/** 139 (owner 30.12): amber with a warning icon once it has lapsed. */
function AbonmanCipi({ doldu }: { doldu: boolean }) {
  return (
    <span class={doldu ? 'kucuk-cip ton-uyari cip-simge' : 'kucuk-cip ton-basari'}>
      {doldu && <SimgeUyari boyut={13} />}
      {doldu ? DOLDU_ETIKET : 'Abonman'}
    </span>
  )
}

// The main app's CikanKart: an owed exit is a to-do ("Ödeme topla", till icon
// in amber) only for this shift; the amount is always the fee; the second
// line names who let the car out.
function CikanSatir({
  s,
  b,
  vardiyam,
  adlar,
  doldu,
  git,
}: {
  s: EkranOzellik['s']
  b: CikanBilet
  vardiyam: string | null
  adlar: Map<string, string>
  doldu: boolean
  git: EkranOzellik['git']
}) {
  const borc = b.ucret_kurus - b.indirim_kurus
  // 094: "taken" = all of it; a prepaid ticket can still owe its extra time.
  const alindi = b.tahsil_kurus > 0 && b.tahsil_kurus >= borc
  const bedava = borc === 0
  const toplanacak = !bedava && !alindi && kapaliBiletIslemYapabilir(b, false, vardiyam)
  const mr = misafirRozeti(b.misafir_kurus)
  return (
    <button type="button" class="arac" onTouchStart={() => biletOnYukle(s, b.id)} onClick={() => git({ ekran: 'bilet', biletId: b.id })}>
      <span class={`tile ton-${mr ? mr.ton : toplanacak ? 'uyari' : 'notr'}`}>{toplanacak ? <SimgeKasa /> : <SimgeCikis />}</span>
      <span class="esnek" style={{ minWidth: 0 }}>
        <span class="satir-ust">
          <span class="esnek" style={{ minWidth: 0 }}>
            <span class="arac-plaka">{formatPlaka(b.plaka)}</span>
            <span class="arac-alt" style={{ display: 'block' }}>
              {b.cikis_at ? formatGoreceli(b.cikis_at) : '—'} · {sureMetni(b.giris_at, b.cikis_at || undefined)}
              {yapanGoster(b.cikis_by, b.cikis_kaynak) ? ' · ' : ''}
              {yapanGoster(b.cikis_by, b.cikis_kaynak) && <Yapan id={b.cikis_by} kaynak={b.cikis_kaynak} adlar={adlar} />}
            </span>
          </span>
          <span class="satir-sag">
            <b class={bedava ? 'yazi-basari' : alindi ? '' : 'yazi-uyari'}>{bedava ? 'Ücretsiz' : formatTL(borc)}</b>
          </span>
        </span>
        <span class="kucuk-cipler" style={{ display: 'block' }}>
          {/* Owner 02.12: none on an Abonman / Misafir that owes nothing. */}
          {odemeCipiGoster(b) && (
            <span class={`kucuk-cip ton-${alindi || bedava ? 'notr' : 'uyari'}`}>
              {toplanacak ? 'Ödeme topla' : ODEME_DURUM_ETIKET[alindi ? 'ALINDI' : 'ALINMADI']}
            </span>
          )}
          {b.abonman_id && <AbonmanCipi doldu={doldu} />}
          {mr && <span class={`kucuk-cip ton-${mr.ton}`}>{mr.ad}</span>}
          {alindi && b.odeme_yontemi && <span class={`kucuk-cip odeme-${b.odeme_yontemi}`}>{ODEME_ETIKET[b.odeme_yontemi]}</span>}
        </span>
      </span>
    </button>
  )
}

/** The main app's camera strip (Gise.tsx SeritKutusu): warning icon + one line. */
/**
 * The top card (owner 17.12, "K1"), as in the main app's DolulukKarti.tsx:
 * the cars inside now, giriş and çıkış since 21:00 (134), the 21:00 line.
 * No timer of its own: the summary reloads every 30 s and redraws it.
 */
function DolulukKarti({ ozet }: { ozet: GunlukOzet }) {
  const now = new Date()
  const uclar = gunUclari(now)
  const yuzde = ozet.kapasite > 0 ? Math.round((ozet.doluluk / ozet.kapasite) * 100) : 0
  return (
    <div class="dk">
      <div class="dk-uc">
        <span>İçeride</span>
        <span>%{yuzde} dolu</span>
      </div>
      <p class="dk-sayi">
        {ozet.doluluk}
        <span class="dk-kapasite">/ {ozet.kapasite}</span>
      </p>
      <div class="dk-hareket">
        <span class="dk-ok dk-giris">
          <SimgeOk d="M12 5v14M6 13l6 6 6-6" boyut={12} />
        </span>
        <strong>{ozet.giris}</strong>
        <span class="dk-ad">giriş</span>
        <span class="dk-ok dk-cikis">
          <SimgeOk d="M12 19V5M6 11l6-6 6 6" boyut={12} />
        </span>
        <strong>{ozet.cikis}</strong>
        <span>çıkış</span>
      </div>
      <div class="dk-cizgi">
        <div class="dk-dolu" style={{ width: `${gunIlerlemesi(now) * 100}%` }} />
      </div>
      <div class="dk-uc">
        <span>{uclar.bas}</span>
        <span>{uclar.bit}</span>
      </div>
    </div>
  )
}

function KameraSeridi({ serit }: { serit: { metin: string } | null }) {
  if (!serit) return null
  return (
    <Kart ton="uyari">
      <div class="yan-yana" role="status">
        <SimgeUyari boyut={20} />
        <p class="esnek kalin">{serit.metin}</p>
      </div>
    </Kart>
  )
}
