import { useEffect, useRef, useState } from 'preact/hooks'
import type QrScannerTipi from 'qr-scanner'
import { qrKodu } from '../../../src/features/fis/qrKod'
import { Dugme, Ekran, Geri, Hata } from '../parcalar'
import { qrAc, type QrSonuc } from '../qrIslem'
import type { EkranOzellik } from '../main'

type Durum = 'ACILIYOR' | 'ARIYOR' | 'SORULUYOR' | 'YOK' | 'KAMERA_YOK' | 'HATA'

/**
 * Fiş okut (125, owner 10.12, terminal first): the camera opens at once and
 * reads the Giriş fişi's QR by itself — no shutter tap. Our code opens the
 * ticket (`#/bilet/<id>`, the same screen as its Gişe card); any other QR
 * only shows a short note and the camera keeps looking. The reader
 * (qr-scanner, jsQR in a worker; Chrome 56 has no BarcodeDetector) is its
 * own chunk, loaded only here, so Gişe opens as fast as before.
 */
export function FisOkut({ s, git }: EkranOzellik) {
  const [durum, setDurum] = useState<Durum>('ACILIYOR')
  const [not, setNot] = useState<string | null>(null)
  const [hata, setHata] = useState<string | null>(null)
  const video = useRef<HTMLVideoElement>(null)
  const tarayici = useRef<QrScannerTipi | null>(null)
  const sinif = useRef<typeof QrScannerTipi | null>(null)
  const mesgul = useRef(false)
  const sonYabanci = useRef({ metin: '', an: 0 })
  const acik = useRef(true)

  useEffect(() => {
    baslat()
    return () => {
      acik.current = false
      if (tarayici.current) tarayici.current.destroy()
    }
  }, [])

  function yukle(): Promise<typeof QrScannerTipi> {
    if (sinif.current) return Promise.resolve(sinif.current)
    return import('qr-scanner').then((m) => (sinif.current = m.default))
  }

  function baslat() {
    setHata(null)
    setNot(null)
    setDurum('ACILIYOR')
    mesgul.current = false
    yukle()
      .then((Q) => {
        if (!acik.current || !video.current) return
        if (!tarayici.current) {
          tarayici.current = new Q(video.current, (r) => okundu(r.data), {
            returnDetailedScanResult: true,
            preferredCamera: 'environment',
            maxScansPerSecond: 8,
            onDecodeError: () => undefined,
          })
        }
        return tarayici.current.start().then(() => {
          // A code may already be read (SORULUYOR) before start() settles.
          if (acik.current) setDurum((d) => (d === 'ACILIYOR' ? 'ARIYOR' : d))
        })
      })
      .catch(() => {
        if (acik.current) setDurum('KAMERA_YOK')
      })
  }

  function durdur() {
    if (tarayici.current) tarayici.current.stop()
  }

  function okundu(metin: string) {
    if (mesgul.current || !acik.current) return
    // The same foreign QR keeps showing up while it stays in view: note it once.
    if (!qrKodu(metin) && sonYabanci.current.metin === metin && Date.now() - sonYabanci.current.an < 3000) return
    mesgul.current = true
    setDurum((d) => (d === 'ARIYOR' || d === 'ACILIYOR' ? 'SORULUYOR' : d))
    qrAc(s, metin, qrKodu).then((r) => sonuc(r, metin), (e: Error) => {
      if (!acik.current) return
      durdur()
      setHata(e.message || 'Bağlantı kurulamadı.')
      setDurum('HATA')
    })
  }

  function sonuc(r: QrSonuc, metin: string) {
    if (!acik.current) return
    if (r.tur === 'bilet') {
      durdur()
      return git({ ekran: 'bilet', biletId: r.id })
    }
    if (r.tur === 'yabanci') {
      sonYabanci.current = { metin, an: Date.now() }
      setNot('Bu kod otopark fişi değil.')
      mesgul.current = false
      setDurum((d) => (d === 'SORULUYOR' ? 'ARIYOR' : d))
      return
    }
    durdur()
    setDurum('YOK')
  }

  function fotoSecildi(e: Event) {
    const girdi = e.currentTarget as HTMLInputElement
    const d = girdi.files && girdi.files[0]
    girdi.value = ''
    if (!d) return
    setHata(null)
    setNot(null)
    yukle()
      .then((Q) => Q.scanImage(d, { returnDetailedScanResult: true }))
      .then(
        (r) => {
          mesgul.current = false
          okundu(r.data)
        },
        () => {
          if (!acik.current) return
          setHata('Kod okunamadı. Fişi yakından ve düz çekin.')
        },
      )
  }

  const kameraVar = durum === 'ACILIYOR' || durum === 'ARIYOR' || durum === 'SORULUYOR'
  const foto = (ana: boolean) => (
    <label class={'dugme dugme-dosya ' + (ana ? 'dugme-ana dugme-buyuk' : 'dugme-ikincil')}>
      Fotoğraf çek
      <input type="file" accept="image/*" capture="environment" class="gizli-dosya" onChange={fotoSecildi} />
    </label>
  )

  return (
    <Ekran baslik="Fiş okut" ust={<Geri metin="Gişe" onBas={() => git({ ekran: 'gise' })} />}>
      <div class={kameraVar ? 'qr-vizor' : 'qr-vizor qr-vizor-kapali'}>
        <video ref={video} class="qr-video" muted playsInline />
        {kameraVar && <span class="qr-kare" />}
        {durum === 'SORULUYOR' && <span class="qr-perde"><span class="okut-donen" /></span>}
        {not && kameraVar && <p class="qr-not">{not}</p>}
      </div>

      {kameraVar && <p class="kucuk-not qr-ipucu">Fişteki kodu kareye getirin.</p>}
      {not && !kameraVar && <p class="qr-not qr-not-duz">{not}</p>}

      {durum === 'YOK' && (
        <div class="qr-sonuc" role="alert">
          <p class="qr-sonuc-baslik">Bu fişin kaydı bulunamadı.</p>
          <p class="qr-sonuc-alt">Plakayı yazarak arayın.</p>
        </div>
      )}
      {durum === 'KAMERA_YOK' && <Hata metin="Kamera açılamadı. Fişin fotoğrafını çekin." />}
      {(durum === 'HATA' || hata) && <Hata metin={hata} />}

      {(durum === 'YOK' || durum === 'HATA') && <Dugme metin="Tekrar okut" onBas={baslat} buyuk />}
      {durum === 'KAMERA_YOK' ? foto(true) : foto(false)}
      <Dugme metin="Plakayı yaz" ikincil onBas={() => git({ ekran: 'gise' })} />
    </Ekran>
  )
}
