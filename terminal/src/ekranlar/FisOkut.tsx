import { useEffect, useRef, useState } from 'preact/hooks'
import type QrScannerTipi from 'qr-scanner'
import { qrKodu } from '../../../src/features/fis/qrKod'
import { Dugme, Ekran, Geri, Hata } from '../parcalar'
import { qrAc, type QrSonuc } from '../qrIslem'
import { akisiKapat, kameraAc, type KameraSonucu } from '../kameraIslem'
import type { EkranOzellik } from '../main'

type Durum = 'ACILIYOR' | 'ARIYOR' | 'SORULUYOR' | 'YOK' | 'HATA' | 'IZIN_YOK' | 'KAMERA_YOK' | 'OKUYUCU_YOK'

const ACILMADI: { [k: string]: string } = {
  IZIN_YOK: "Kamera izni kapalı. Chrome'da site ayarlarından izin verin.",
  KAMERA_YOK: 'Kamera açılamadı. Kamerayı kullanan başka uygulama varsa kapatın.',
  OKUYUCU_YOK: 'Okuyucu yüklenemedi. İnternet bağlantısını kontrol edin.',
}

const bekle = (ms: number) => new Promise<void>((r) => window.setTimeout(r, ms))

/** Until the video shows a picture (a busy camera can give a black one), at most 4 s. */
async function goruntuBekle(v: HTMLVideoElement) {
  for (let i = 0; i < 40; i++) {
    if (v.readyState >= 2 && v.videoWidth > 0) return
    await bekle(100)
  }
  throw new Error('Görüntü gelmedi')
}

/**
 * Fiş okut (125, owner 10.12, terminal first): the camera opens at once and
 * reads the Giriş fişi's QR by itself — no shutter tap. Our code opens the
 * ticket (`#/bilet/<id>`, the same screen as its Gişe card); any other QR
 * only shows a short note and the camera keeps looking. The reader
 * (qr-scanner, jsQR in a worker; Chrome 56 has no BarcodeDetector) is its
 * own chunk, loaded only here, so Gişe opens as fast as before.
 *
 * Owner 27.12: always this camera, never the photo app by surprise. The
 * stream is opened here (`kameraAc` retries), not by qr-scanner, which hides
 * why it failed; "Fotoğraf çek" shows only once the camera has really failed,
 * under "Kamerayı yeniden aç". Leaving the app frees the camera, coming back
 * opens it again.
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
  /** Which opening is the current one; an older one stops by itself. */
  const kosu = useRef(0)
  const suanki = useRef<Durum>(durum)
  suanki.current = durum
  /** The camera was given up while the app was in the background. */
  const donunce = useRef(false)

  useEffect(() => {
    baslat()
    const gorunurluk = () => {
      if (document.hidden) {
        if (suanki.current === 'ARIYOR' || suanki.current === 'SORULUYOR') {
          durdur()
          donunce.current = true
        }
      } else if (donunce.current) {
        donunce.current = false
        baslat()
      }
    }
    document.addEventListener('visibilitychange', gorunurluk)
    return () => {
      document.removeEventListener('visibilitychange', gorunurluk)
      acik.current = false
      durdur()
      if (tarayici.current) tarayici.current.destroy()
    }
  }, [])

  function yukle(): Promise<typeof QrScannerTipi> {
    if (sinif.current) return Promise.resolve(sinif.current)
    return import('qr-scanner').then((m) => (sinif.current = m.default))
  }

  async function oynat(akis: MediaStream) {
    const v = video.current as HTMLVideoElement
    let Q: typeof QrScannerTipi
    try {
      Q = await yukle()
    } catch (e) {
      const y = new Error('Okuyucu yüklenemedi')
      y.name = 'OkuyucuYok'
      throw y
    }
    if (!acik.current) throw new Error('Ekran kapandı')
    if (!tarayici.current) {
      tarayici.current = new Q(v, (r) => okundu(r.data), {
        returnDetailedScanResult: true,
        maxScansPerSecond: 8,
        onDecodeError: () => undefined,
      })
    }
    tarayici.current.stop()
    v.srcObject = akis
    // Another app can take the camera while we look.
    akis.getTracks().forEach((t) => {
      t.onended = () => {
        if (acik.current && v.srcObject === akis && suanki.current === 'ARIYOR') baslat()
      }
    })
    // With a stream already set, start() only plays it.
    await Promise.race([tarayici.current.start(), bekle(4000)])
    await goruntuBekle(v)
  }

  function baslat() {
    const bu = ++kosu.current
    durdur()
    setHata(null)
    setNot(null)
    setDurum('ACILIYOR')
    mesgul.current = false
    // Loaded beside the camera, so the first picture can already be read.
    yukle().catch(() => undefined)
    kameraAc({
      iste: (secim) => navigator.mediaDevices.getUserMedia({ video: secim, audio: false }),
      oynat,
      bekle,
      acik: () => acik.current && bu === kosu.current,
    }).then((r: KameraSonucu) => {
      if (r === 'IPTAL' || !acik.current || bu !== kosu.current) return
      // A code may already be read (SORULUYOR) before the opening settles.
      if (r === 'ACIK') return setDurum((d) => (d === 'ACILIYOR' ? 'ARIYOR' : d))
      durdur()
      if (document.hidden) donunce.current = true
      setDurum(r)
    })
  }

  function yenidenAc() {
    // After a new release the old page's reader file is gone: load the page afresh.
    if (durum === 'OKUYUCU_YOK' && navigator.onLine) return window.location.reload()
    baslat()
  }

  /** Frees the camera at once: the photo app must find it free. */
  function durdur() {
    if (tarayici.current) tarayici.current.stop()
    const v = video.current
    if (v && v.srcObject) {
      akisiKapat(v.srcObject as MediaStream)
      v.srcObject = null
    }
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

  const ariyor = durum === 'ACILIYOR' || durum === 'ARIYOR' || durum === 'SORULUYOR'
  const kameraYok = !!ACILMADI[durum]
  const sonucta = durum === 'YOK' || durum === 'HATA'

  return (
    <Ekran baslik="Fiş okut" ust={<Geri metin="Gişe" onBas={() => git({ ekran: 'gise' })} />}>
      <div class={sonucta ? 'qr-vizor qr-vizor-kapali' : 'qr-vizor'}>
        <video ref={video} class="qr-video" muted playsInline />
        {ariyor && <span class="qr-kare" />}
        {(durum === 'ACILIYOR' || durum === 'SORULUYOR') && (
          <span class="qr-perde">
            <span class="okut-donen" />
          </span>
        )}
        {kameraYok && (
          <p class="qr-vizor-metin" role="alert">
            {ACILMADI[durum]}
          </p>
        )}
        {not && ariyor && <p class="qr-not">{not}</p>}
      </div>

      {ariyor && <p class="kucuk-not qr-ipucu">{durum === 'ACILIYOR' ? 'Kamera açılıyor…' : 'Fişteki kodu kareye getirin.'}</p>}
      {not && !ariyor && <p class="qr-not qr-not-duz">{not}</p>}

      {durum === 'YOK' && (
        <div class="qr-sonuc" role="alert">
          <p class="qr-sonuc-baslik">Bu fişin kaydı bulunamadı.</p>
          <p class="qr-sonuc-alt">Plakayı yazarak arayın.</p>
        </div>
      )}
      <Hata metin={hata} />

      {sonucta && <Dugme metin="Tekrar okut" onBas={baslat} buyuk />}
      {kameraYok && <Dugme metin="Kamerayı yeniden aç" onBas={yenidenAc} buyuk />}
      {kameraYok && (
        <label class="dugme dugme-dosya dugme-ikincil">
          Fotoğraf çek
          <input type="file" accept="image/*" capture="environment" class="gizli-dosya" onChange={fotoSecildi} />
        </label>
      )}
      <Dugme metin="Plakayı yaz" ikincil onBas={() => git({ ekran: 'gise' })} />
    </Ekran>
  )
}
