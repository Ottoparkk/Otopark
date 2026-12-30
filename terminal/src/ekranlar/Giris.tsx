import { useEffect, useRef, useState } from 'preact/hooks'
import { formatPlaka, normalizePlaka, plakaGecerli } from '../../../src/lib/plaka'
import { fotoYolu, yeniKimlik } from '../../../src/lib/fotoYolu'
import { formatTL } from '../../../src/lib/money'
import { formatTam, formatTarih, istanbulGun } from '../../../src/lib/dates'
import { formatTel, normalizeTel, telGonderilebilir } from '../../../src/lib/telefon'
import { girisSaatiSonucu, istanbulYerel } from '../../../src/features/gise/degistir'
import { DOLDU_ETIKET, dolduMu } from '../../../src/features/abonman/doldu'
import type { AbonmanGecerlilik } from '../../../src/lib/types'
import { AltBar, Bilgi, Ekran, Hata, Onay, PlakaNotu, useYukle } from '../parcalar'
import { abonmanKontrol, girisAc, misafirKontrol, plakaOku, type OkumaSonucu } from '../girisIslem'
import { buyukYikama, buyukYikamaUcreti, ticari, ticariUcreti, yikama, yikamaUcreti } from '../giseIslem'
import { fotoHazirla } from '../foto'
import type { EkranOzellik } from '../main'

const GIRIS_ARACLARI = { normalizePlaka, plakaGecerli, fotoYolu: (yon: 'giris', p: string) => fotoYolu(yon, p) }

// The upload / wash warning travels to the fiş screen with the ticket.
let bekleyenUyari: string | null = null
/** Okut opens its ticket elsewhere and hands its warning over the same way. */
export function uyariKoy(u: string | null) {
  bekleyenUyari = u
}
export function uyariAl(): string | null {
  const u = bekleyenUyari
  bekleyenUyari = null
  return u
}

type FotoDurum = 'YOK' | 'HAZIRLIK' | 'OKUMA' | 'HAZIR'

/**
 * Giriş, in the main app's order (GirisBolumu): plate, "Abonman geçerli",
 * Giriş saati (Şimdi / Değiştir), the camera, Oto yıkama, Müşteri
 * ve not, then "Girişi Kaydet" in the bar and the "Giriş kaydedilsin mi?"
 * box. Kept different on purpose: no puan; after saving, the fiş screen.
 */
export function Giris({ s, git }: EkranOzellik) {
  const [plaka, setPlaka] = useState('')
  const [musteri, setMusteri] = useState({ arac: '', ad: '', tel: '', not: '' })
  const [telHata, setTelHata] = useState<string | null>(null)
  const [saatYerel, setSaatYerel] = useState<string | null>(null)
  const [sebep, setSebep] = useState('')
  const [saatHata, setSaatHata] = useState<{ alan: 'giris' | 'sebep'; metin: string } | null>(null)
  const [yikamaAcik, setYikamaAcik] = useState(false)
  const [buyukAcik, setBuyukAcik] = useState(false) // 113: one wash at a time
  const [ticariAcik, setTicariAcik] = useState(false) // 093
  const [foto, setFoto] = useState<FotoDurum>('YOK')
  const [kanit, setKanit] = useState<Blob | null>(null)
  const [okuma, setOkuma] = useState<OkumaSonucu | null>(null)
  const [bilgi, setBilgi] = useState<string | null>(null)
  const [onay, setOnay] = useState<{ plaka: string; saat: { iso: string; sebep: string } | null } | null>(null)
  const [mesgul, setMesgul] = useState(false)
  const [hata, setHata] = useState<string | null>(null)
  const [abonman, setAbonman] = useState<{ plaka: string; a: AbonmanGecerlilik | null } | null>(null)
  // 097: the plate's guest price, asked with the abonman (same rule as the app).
  const [misafirY, setMisafirY] = useState<{ plaka: string; m: { ucret_kurus: number; musteri_ad: string } | null } | null>(null)
  const islemId = useRef(yeniKimlik())

  const yikamaTarife = useYukle(() => yikamaUcreti(s), [], 0)
  const ticariTarifeY = useYukle(() => ticariUcreti(s), [], 0)
  const buyukTarifeY = useYukle(() => buyukYikamaUcreti(s), [], 0)
  const normalize = normalizePlaka(plaka)
  const gecerli = plakaGecerli(normalize)

  // Asked once typing pauses; the answer counts only while it is about the
  // plate in the field.
  useEffect(() => {
    if (!gecerli) return undefined
    const t = window.setTimeout(() => {
      abonmanKontrol(s, normalize).then(
        (a) => setAbonman({ plaka: normalize, a }),
        () => undefined,
      )
      misafirKontrol(s, normalize).then(
        (m) => setMisafirY({ plaka: normalize, m }),
        () => undefined,
      )
    }, 300)
    return () => window.clearTimeout(t)
  }, [normalize])
  const ab = abonman && abonman.plaka === normalize ? abonman.a : null
  const abDoldu = !!(ab && ab.bitis_tarihi && dolduMu(ab.bitis_tarihi, istanbulGun())) // 139
  // Abonman wins when a plate is both (bilet_ac's rule).
  const misafir = !(ab && ab.gecerli) && misafirY && misafirY.plaka === normalize ? misafirY.m : null

  const tarife = yikamaTarife.veri === undefined ? null : yikamaTarife.veri
  const buyukTarife = buyukTarifeY.veri === undefined ? null : buyukTarifeY.veri
  // 093: Ticari araç — hidden for an abonman and a guest (owner 29.11).
  const ticariTarife = ticariTarifeY.veri === undefined ? null : ticariTarifeY.veri
  const ticariGoster = ticariTarife !== null && !(ab && ab.gecerli) && misafir === null

  function fotoSecildi(e: Event) {
    const girdi = e.currentTarget as HTMLInputElement
    const dosya = girdi.files && girdi.files[0]
    girdi.value = ''
    if (!dosya) return
    setHata(null)
    setBilgi(null)
    setFoto('HAZIRLIK')
    const cekimdeki = plaka
    let hazir = false
    fotoHazirla(dosya)
      .then((h) => {
        hazir = true
        setKanit(h.kanit)
        setFoto('OKUMA')
        return plakaOku(s, h.okumaBase64)
      })
      .then(
        (o) => {
          setOkuma(o)
          setFoto('HAZIR')
          // Typing while the read runs wins; never while the box is open.
          if (o.plaka && !onay) {
            setPlaka((m) => (m === cekimdeki ? normalizePlaka(o.plaka as string) : m))
            setBilgi('Kameranın okuduğu plaka. Kontrol edin.')
          } else if (!o.plaka) {
            setBilgi('Plaka okunamadı. Yazın.')
          }
        },
        (err: Error) => {
          // A failed read keeps the photo for the ticket; a failed shrink has none.
          setFoto(hazir ? 'HAZIR' : 'YOK')
          setBilgi(`${err.message} Plakayı yazın.`)
        },
      )
  }

  function girisSor() {
    if (mesgul) return
    setHata(null)
    if (!gecerli) {
      setHata('Geçerli bir plaka girin.')
      return
    }
    setTelHata(null)
    if (!telGonderilebilir(musteri.tel)) {
      setTelHata('10 hane girin ya da alanı boş bırakın.')
      setHata('Müşteri numarasını düzeltin veya boş bırakın.')
      return
    }
    setSaatHata(null)
    const saat = girisSaatiSonucu(saatYerel, sebep, new Date())
    if (saat.hata !== null) {
      setSaatHata({ alan: saat.alan, metin: saat.hata })
      setHata('Giriş saatini kontrol edin.')
      return
    }
    const aktif = document.activeElement as HTMLElement | null
    if (aktif && aktif.blur) aktif.blur()
    setOnay({ plaka: normalize, saat: saat.girisISO ? { iso: saat.girisISO, sebep: saat.sebep || '' } : null })
  }

  function kaydet() {
    if (!onay || mesgul) return
    setMesgul(true)
    setHata(null)
    girisAc(
      s,
      {
        plaka: onay.plaka,
        islemId: islemId.current,
        kanit,
        okuma,
        aracBilgi: musteri.arac,
        musteriAd: musteri.ad,
        musteriTel: normalizeTel(musteri.tel) || null,
        notlar: musteri.not,
        girisAt: onay.saat ? onay.saat.iso : null,
        sebep: onay.saat ? onay.saat.sebep : null,
      },
      GIRIS_ARACLARI,
    )
      .then((r) => {
        // 078: the wash is a second call; a failure never undoes the entry.
        if (!yikamaAcik || tarife === null) return r
        return yikama(s, r.biletId, true).then(
          () => r,
          (e: Error) => ({
            biletId: r.biletId,
            uyari: `Giriş kaydedildi, oto yıkama eklenemedi: ${e.message} Bilet detayından ekleyin.`,
          }),
        )
      })
      .then((r: { biletId: string; uyari?: string | null }) => {
        // 113: Büyük oto yıkama the same way.
        if (!buyukAcik || buyukTarife === null) return r
        return buyukYikama(s, r.biletId, true).then(
          () => r,
          (e: Error) => ({
            biletId: r.biletId,
            uyari: `Giriş kaydedildi, büyük oto yıkama eklenemedi: ${e.message} Bilet detayından ekleyin.`,
          }),
        )
      })
      .then((r: { biletId: string; uyari?: string | null }) => {
        // 093: Ticari araç the same way.
        if (!ticariAcik || !ticariGoster) return r
        return ticari(s, r.biletId, true).then(
          () => r,
          (e: Error) => {
            const m = `Giriş kaydedildi, büyük araç ücreti eklenemedi: ${e.message} Bilet detayından ekleyin.`
            return { biletId: r.biletId, uyari: r.uyari ? r.uyari + ' ' + m : m }
          },
        )
      })
      .then(
        (r) => {
          islemId.current = yeniKimlik()
          bekleyenUyari = r.uyari || null
          git({ ekran: 'fis', biletId: r.biletId })
        },
        (err: Error) => {
          setMesgul(false)
          setHata(err.message || 'Giriş kaydedilemedi. Bağlantınızı kontrol edip tekrar deneyin; sorun sürerse plakayı kâğıda not edin.')
        },
      )
  }

  const fotoMetni =
    foto === 'HAZIRLIK' ? 'Hazırlanıyor…' : foto === 'OKUMA' ? 'Okunuyor…' : foto === 'HAZIR' ? 'Yeniden çek' : 'Fotoğraf çek'
  const ust = (
    <button type="button" class="ust-dugme" onClick={() => git({ ekran: 'gise' })}>
      Geri
    </button>
  )
  const setM = (y: Partial<typeof musteri>) => setMusteri((x) => ({ ...x, ...y }))

  return (
    <Ekran baslik="Araç Girişi" ust={ust}>
      <input
        id="plaka-alani"
        class="alan-girdi plaka-girdi buyuk-girdi"
        aria-label="Plaka"
        placeholder="34 ABC 123"
        value={plaka}
        autoCapitalize="characters"
        autoComplete="off"
        spellcheck={false}
        maxLength={15}
        onInput={(e) => setPlaka(normalizePlaka(e.currentTarget.value))}
        onKeyDown={(e) => {
          if (e.key === 'Enter') girisSor()
        }}
      />
      <PlakaNotu plaka={plaka} />

      {ab && ab.gecerli && (
        <p class={`kart kart-${abDoldu ? 'uyari' : 'basari'}`}>
          <b>{abDoldu ? DOLDU_ETIKET : 'Abonman geçerli'}</b>
          {ab.musteri_ad ? ` · ${ab.musteri_ad}` : ''}
          {abDoldu ? ` · ${formatTarih(ab.bitis_tarihi || '')}` : ab.bitis_tarihi ? ` · ${formatTarih(ab.bitis_tarihi)} tarihine kadar` : ''}
          <span class="kucuk-not">Bu araç ücretsiz girer.</span>
        </p>
      )}
      {misafir && (
        <p class={`kart kart-${misafir.ucret_kurus === 0 ? 'sari' : 'tehlike'}`}>
          <b>{misafir.ucret_kurus === 0 ? 'Misafir' : 'Sabit ücretli'}</b>
          {misafir.musteri_ad ? ` · ${misafir.musteri_ad}` : ''}
          <span class="kucuk-not">
            {misafir.ucret_kurus === 0
              ? 'Bu araçtan ücret alınmaz.'
              : `Kaç saat kalırsa kalsın ${formatTL(misafir.ucret_kurus)} alınır.`}
          </span>
        </p>
      )}

      {saatYerel === null ? (
        <div class="satir-ust saat-satiri">
          <p class="esnek soluk">
            Giriş saati <b class="koyu">Şimdi</b>
          </p>
          <button
            type="button"
            class="bag-dugme"
            onClick={() => {
              setSaatYerel(istanbulYerel(new Date()))
              setSaatHata(null)
            }}
          >
            Değiştir
          </button>
        </div>
      ) : (
        <div>
          <label class="alan">
            <span class="alan-etiket">Giriş tarihi ve saati</span>
            <input
              class="alan-girdi"
              type="datetime-local"
              value={saatYerel}
              onInput={(e) => {
                setSaatYerel(e.currentTarget.value)
                setSaatHata(null)
              }}
            />
            {saatHata && saatHata.alan === 'giris' && <span class="alan-hata">{saatHata.metin}</span>}
          </label>
          <label class="alan">
            <span class="alan-etiket">Sebep</span>
            <input
              class="alan-girdi"
              value={sebep}
              maxLength={200}
              placeholder="Araç önceden girmiş"
              onInput={(e) => {
                setSebep(e.currentTarget.value)
                setSaatHata(null)
              }}
            />
            {saatHata && saatHata.alan === 'sebep' && <span class="alan-hata">{saatHata.metin}</span>}
          </label>
          <button
            type="button"
            class="bag-dugme"
            style={{ marginLeft: 0 }}
            onClick={() => {
              setSaatYerel(null)
              setSebep('')
              setSaatHata(null)
            }}
          >
            Şimdiye dön
          </button>
        </div>
      )}

      <label class={foto === 'HAZIRLIK' || foto === 'OKUMA' ? 'dugme dugme-ikincil dugme-dosya mesgul' : 'dugme dugme-ikincil dugme-dosya'}>
        {fotoMetni}
        <input
          type="file"
          accept="image/*"
          capture="environment"
          class="gizli-dosya"
          disabled={foto === 'HAZIRLIK' || foto === 'OKUMA' || mesgul}
          onChange={fotoSecildi}
        />
      </label>
      <Bilgi metin={bilgi} />

      {tarife !== null && (
        <label class="kart anahtar-satir">
          <span class="esnek">
            <b>Oto yıkama</b>
            <span class="kucuk-not">{formatTL(tarife)}</span>
          </span>
          <input
            type="checkbox"
            class="anahtar-kutu"
            checked={yikamaAcik}
            onChange={(e) => {
              const v = e.currentTarget.checked
              setYikamaAcik(v)
              if (v) setBuyukAcik(false)
            }}
          />
        </label>
      )}

      {buyukTarife !== null && (
        <label class="kart anahtar-satir">
          <span class="esnek">
            <b>Büyük oto yıkama</b>
            <span class="kucuk-not">{formatTL(buyukTarife)}</span>
          </span>
          <input
            type="checkbox"
            class="anahtar-kutu"
            checked={buyukAcik}
            onChange={(e) => {
              const v = e.currentTarget.checked
              setBuyukAcik(v)
              if (v) setYikamaAcik(false)
            }}
          />
        </label>
      )}

      {ticariGoster && ticariTarife !== null && (
        <label class="kart anahtar-satir">
          <span class="esnek">
            <b>Büyük araç</b>
            <span class="kucuk-not">{formatTL(ticariTarife)}</span>
          </span>
          <input type="checkbox" class="anahtar-kutu" checked={ticariAcik} onChange={(e) => setTicariAcik(e.currentTarget.checked)} />
        </label>
      )}

      <h3 class="form-baslik">
        Müşteri ve not <span class="soluk">(isteğe bağlı)</span>
      </h3>
      <MusteriAlanlari deger={musteri} set={setM} telHata={telHata} />

      {hata && !onay && <Hata metin={hata} />}

      <AltBar>
        <button type="button" class="dugme dugme-ana dugme-buyuk" disabled={!gecerli || mesgul} onClick={girisSor}>
          {mesgul ? 'Kaydediliyor…' : 'Girişi Kaydet'}
        </button>
      </AltBar>

      {onay && (
        <Onay
          baslik="Giriş kaydedilsin mi?"
          onayMetni="Girişi Kaydet"
          hata={hata}
          mesgul={mesgul}
          onOnay={kaydet}
          onVazgec={() => {
            setOnay(null)
            setHata(null)
          }}
        >
          <p class="buyuk-plaka">{formatPlaka(onay.plaka)}</p>
          {ab && ab.gecerli && <p class="soluk">{abDoldu ? DOLDU_ETIKET : 'Abonman'} — ücretsiz</p>}
          {misafir && (
            <p class="soluk">
              {misafir.ucret_kurus === 0 ? 'Misafir — ücretsiz' : `Sabit ücretli — ${formatTL(misafir.ucret_kurus)}`}
            </p>
          )}
          {yikamaAcik && tarife !== null && <p class="koyu">+ Oto yıkama {formatTL(tarife)}</p>}
          {buyukAcik && buyukTarife !== null && <p class="koyu">+ Büyük oto yıkama {formatTL(buyukTarife)}</p>}
          {ticariAcik && ticariGoster && ticariTarife !== null && <p class="koyu">+ Büyük araç {formatTL(ticariTarife)}</p>}
          {onay.saat && <p class="yazi-uyari koyu">Giriş {formatTam(onay.saat.iso)}</p>}
        </Onay>
      )}
    </Ekran>
  )
}

/** The main app's EkBilgiFormu: vehicle, name, number, note. */
export function MusteriAlanlari({
  deger,
  set,
  telHata,
}: {
  deger: { arac: string; ad: string; tel: string; not: string }
  set: (y: Partial<{ arac: string; ad: string; tel: string; not: string }>) => void
  telHata: string | null
}) {
  return (
    <div>
      <label class="alan">
        <span class="alan-etiket">Araç marka model</span>
        <input class="alan-girdi" value={deger.arac} maxLength={60} onInput={(e) => set({ arac: e.currentTarget.value })} />
      </label>
      <label class="alan">
        <span class="alan-etiket">Müşteri adı</span>
        <input class="alan-girdi" value={deger.ad} maxLength={80} onInput={(e) => set({ ad: e.currentTarget.value })} />
      </label>
      <label class="alan">
        <span class="alan-etiket">Müşteri numarası</span>
        <input
          class="alan-girdi"
          type="tel"
          value={deger.tel}
          maxLength={10}
          autoComplete="tel"
          onInput={(e) => set({ tel: normalizeTel(e.currentTarget.value) })}
        />
        {telHata ? <span class="alan-hata">{telHata}</span> : deger.tel ? <span class="alan-ipucu">{formatTel(deger.tel)}</span> : null}
      </label>
      <label class="alan">
        <span class="alan-etiket">Not</span>
        <textarea
          class="alan-girdi alan-not"
          rows={3}
          maxLength={500}
          value={deger.not}
          onInput={(e) => set({ not: e.currentTarget.value })}
        />
      </label>
    </div>
  )
}
