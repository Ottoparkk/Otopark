import { useEffect, useRef, useState } from 'preact/hooks'
import { normalizePlaka, plakaGecerli } from '../../../src/lib/plaka'
import { fotoYolu, yeniKimlik } from '../../../src/lib/fotoYolu'
import { formatTam } from '../../../src/lib/dates'
import { Dugme, Ekran, Geri, Hata, PlakaNotu } from '../parcalar'
import { girisAc, plakaOku, type OkumaSonucu } from '../girisIslem'
import { acikBiletler } from '../giseIslem'
import { okut, type OkutGirdisi } from '../okutIslem'
import { fotoHazirla } from '../foto'
import { uyariKoy } from './Giris'
import type { EkranOzellik } from '../main'

const ARACLAR = {
  normalizePlaka,
  plakaGecerli,
  fotoYolu: (yon: 'giris', p: string) => fotoYolu(yon, p),
  plakaOku,
  acikBiletler,
  girisAc,
}

// Gişe's Okut button hands the photo over (the camera opens there, one tap).
let bekleyenDosya: File | null = null
export function okutDosyaKoy(d: File) {
  bekleyenDosya = d
}

type Durum = 'FOTO_YOK' | 'OKUNUYOR' | 'ELLE' | 'ACILIYOR'

/**
 * Okut (owner 09.12, terminal only): the photo with a spinner while the plate
 * is read; an open ticket with exactly that plate opens its Tahsilat, else a
 * new ticket opens at once and its Giriş fişi follows. A weak read asks for
 * the plate under the same photo.
 */
export function Okut({ s, git }: EkranOzellik) {
  const [durum, setDurum] = useState<Durum>('FOTO_YOK')
  const [url, setUrl] = useState<string | null>(null)
  const [saat, setSaat] = useState<Date | null>(null)
  const [hata, setHata] = useState<string | null>(null)
  const [plaka, setPlaka] = useState('')
  const hazir = useRef<{ okumaBase64: string | null; kanit: Blob | null }>({ okumaBase64: null, kanit: null })
  const okuma = useRef<OkumaSonucu | null>(null)
  // One key for the whole screen: a retry never opens a second ticket.
  const islemId = useRef(yeniKimlik())
  const acik = useRef(true)

  useEffect(() => {
    const d = bekleyenDosya
    bekleyenDosya = null
    if (d) basla(d)
    return () => {
      acik.current = false
    }
  }, [])
  useEffect(
    () => () => {
      if (url) URL.revokeObjectURL(url)
    },
    [url],
  )

  function sonuc(g: OkutGirdisi) {
    okut(s, g, ARACLAR).then((r) => {
      if (!acik.current) return
      if (r.tur === 'BILET') return git({ ekran: 'bilet', biletId: r.biletId })
      if (r.tur === 'YENI') {
        uyariKoy(r.uyari)
        return git({ ekran: 'fis', biletId: r.biletId })
      }
      okuma.current = r.okuma
      if (r.plaka) setPlaka(r.plaka)
      setHata(r.hata)
      setDurum('ELLE')
    })
  }

  function basla(d: File) {
    setUrl(URL.createObjectURL(d))
    setSaat(new Date())
    setHata(null)
    setPlaka('')
    okuma.current = null
    hazir.current = { okumaBase64: null, kanit: null }
    setDurum('OKUNUYOR')
    fotoHazirla(d).then(
      (h) => {
        if (!acik.current) return
        hazir.current = h
        sonuc({ okumaBase64: h.okumaBase64, kanit: h.kanit, islemId: islemId.current })
      },
      () => {
        if (!acik.current) return
        setHata('Fotoğraf açılamadı. Plakayı yazın.')
        setDurum('ELLE')
      },
    )
  }

  function fotoSecildi(e: Event) {
    const girdi = e.currentTarget as HTMLInputElement
    const d = girdi.files && girdi.files[0]
    girdi.value = ''
    if (d) basla(d)
  }

  function girisAcElle() {
    if (durum === 'ACILIYOR') return
    setHata(null)
    setDurum('ACILIYOR')
    sonuc({
      okumaBase64: null,
      kanit: hazir.current.kanit,
      islemId: islemId.current,
      plakaElle: plaka,
      okuma: okuma.current,
    })
  }

  const mesgul = durum === 'OKUNUYOR' || durum === 'ACILIYOR'
  const kamera = (metin: string, ana: boolean) => (
    <label class={'dugme dugme-dosya ' + (ana ? 'dugme-ana dugme-buyuk' : 'dugme-ikincil') + (mesgul ? ' mesgul' : '')}>
      {metin}
      <input type="file" accept="image/*" capture="environment" class="gizli-dosya" disabled={mesgul} onChange={fotoSecildi} />
    </label>
  )

  return (
    <Ekran baslik="Okut" ust={<Geri metin="Gişe" onBas={() => git({ ekran: 'gise' })} />}>
      {url && (
        <div class="okut-foto">
          <img src={url} alt="Çekilen fotoğraf" />
          {mesgul && (
            <div class="okut-perde">
              <span class="okut-donen" />
              <span class="okut-metin">{durum === 'ACILIYOR' ? 'Giriş açılıyor…' : 'Plaka okunuyor…'}</span>
            </div>
          )}
        </div>
      )}
      {saat && <p class="kucuk-not okut-saat">Fotoğraf: {formatTam(saat.toISOString())}</p>}

      {durum === 'FOTO_YOK' && kamera('Fotoğraf çek', true)}

      {(durum === 'ELLE' || durum === 'ACILIYOR') && (
        <>
          <Hata metin={hata} />
          <input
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
              if (e.key === 'Enter' && plakaGecerli(plaka)) girisAcElle()
            }}
          />
          <PlakaNotu plaka={plaka} />
          <Dugme metin="Giriş aç" onBas={girisAcElle} mesgul={durum === 'ACILIYOR'} devreDisi={!plakaGecerli(plaka)} buyuk />
          {kamera('Tekrar okut', false)}
        </>
      )}
    </Ekran>
  )
}
