import { render } from 'preact'
import { useEffect, useRef, useState } from 'preact/hooks'
import { rpcErrorText } from '../../src/lib/errors'
import { terminalOku } from '../../src/features/terminal/terminal'
import { sunucuKur, type Depo, type Sunucu } from './sunucu'
import { acilisYolu, yolOku, yolYaz, type Yol } from './yol'
import { kaydirmaGecisi, type KaydirmaKaydi } from './kaydirma'
import { Kurulum } from './ekranlar/Kurulum'
import { Pin } from './ekranlar/Pin'
import { Gise } from './ekranlar/Gise'
import { Giris } from './ekranlar/Giris'
import { Okut } from './ekranlar/Okut'
import { Fis } from './ekranlar/Fis'
import { Bilet } from './ekranlar/Bilet'
import { Kayip } from './ekranlar/Kayip'
import { Istisnalar } from './ekranlar/Istisnalar'
import { Abonman, AbonmanDetay } from './ekranlar/Abonman'
import { Profil } from './ekranlar/Profil'
import { BildirimlerTembel } from './bildirimTembel'
import { tembelEkran } from './tembel'
import { sayimGunu } from '../../src/features/rapor/gun'
import type { Rapor as RaporT, SayimDuzelt as SayimDuzeltT } from './ekranlar/Rapor'
import { temaOku, temaUygula } from './tema'
import { onbellek } from './onbellek'
import { Sekmeler } from './parcalar'
import './stil.css'

function depoAl(): Depo | null {
  try {
    return window.localStorage
  } catch (e) {
    return null
  }
}

const depo = depoAl()
// Owner 18.12: Rapor (with the Kasa sayımı sheet) and Sayımı düzelt load when
// opened, about once a day; the room goes to the speed work in the start files.
const RaporTembel = tembelEkran<Parameters<typeof RaporT>[0]>('Rapor', () => import('./ekranlar/Rapor').then((m) => m.Rapor))
// 31.12: Fiş okut too (its QR reader already did); the room goes to Çözülmemiş
// kayıtlar's tabs (141).
const FisOkutTembel = tembelEkran<EkranOzellik>('Fiş okut', () => import('./ekranlar/FisOkut').then((m) => m.FisOkut))
const SayimDuzeltTembel = tembelEkran<Parameters<typeof SayimDuzeltT>[0]>('Sayımı düzelt', () =>
  import('./ekranlar/Rapor').then((m) => m.SayimDuzelt),
)
// Koyu mod is per device (Profil), set before the first paint.
temaUygula(temaOku(depo))
const sunucu: Sunucu = sunucuKur({
  url: import.meta.env.VITE_SUPABASE_URL,
  anahtar: import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY,
  fetch: (girdi, init) => window.fetch(girdi, init),
  depo,
  simdi: () => Date.now(),
  hataMetni: rpcErrorText,
})

/** What every screen gets: the server and a way to move. */
export interface EkranOzellik {
  s: Sunucu
  depo: Depo | null
  git: (y: Yol) => void
}

export function git(y: Yol) {
  const h = yolYaz(y)
  if (window.location.hash === h) window.dispatchEvent(new HashChangeEvent('hashchange'))
  else window.location.hash = h
}

/**
 * The list may still be loading or drawing: try each frame for 1.5 s, and
 * stop the moment the user touches the screen (never fight a thumb).
 * Returns the stop function.
 */
function geriKaydir(hedef: number): () => void {
  const son = Date.now() + 1500
  let bitti = false
  let zaman = 0
  const dur = () => {
    bitti = true
    window.clearTimeout(zaman)
    window.removeEventListener('touchstart', dur)
    window.removeEventListener('wheel', dur)
  }
  window.addEventListener('touchstart', dur)
  window.addEventListener('wheel', dur)
  const dene = () => {
    if (bitti) return
    window.scrollTo(0, hedef)
    if (Math.abs(window.pageYOffset - hedef) > 2 && Date.now() < son) zaman = window.setTimeout(dene, 16)
    else dur()
  }
  zaman = window.setTimeout(dene, 0)
  return dur
}

/** The bottom tabs' screens: switching between them never animates. */
const ANA_EKRANLAR = ['gise', 'rapor', 'abonman', 'profil', 'kurulum', 'pin']

function Uygulama() {
  const [hash, setHash] = useState(window.location.hash)
  // Owner 18.12: a page opened from another fades in (160 ms, opacity only:
  // a moving wrapper would carry its fixed buttons); returns and tabs don't.
  const kap = useRef<HTMLDivElement>(null)
  const gir = useRef(false)
  useEffect(() => {
    const el = kap.current
    if (!el) return
    el.classList.remove('gecis-gir')
    if (!gir.current) return
    void el.offsetWidth // restart the animation
    el.classList.add('gecis-gir')
  }, [hash])
  useEffect(() => {
    // A new screen starts at the top; back to the screen just left (Gişe
    // after a ticket) lands where it was (kaydirma.ts, owner 03.12).
    try {
      window.history.scrollRestoration = 'manual'
    } catch (e) {
      /* ignore */
    }
    let yigin: KaydirmaKaydi[] = []
    let onceki = window.location.hash
    let iptal: (() => void) | null = null
    const dinle = () => {
      const yeni = window.location.hash
      const r = kaydirmaGecisi(yigin, onceki, window.pageYOffset, yeni)
      yigin = r.yigin
      onceki = yeni
      const hedefYol = yolOku(yeni)
      gir.current = !r.geri && hedefYol !== null && ANA_EKRANLAR.indexOf(hedefYol.ekran) < 0
      setHash(yeni)
      if (iptal) iptal()
      iptal = null
      window.scrollTo(0, 0)
      if (r.hedef > 0) iptal = geriKaydir(r.hedef)
    }
    window.addEventListener('hashchange', dinle)
    return () => {
      window.removeEventListener('hashchange', dinle)
      if (iptal) iptal()
    }
  }, [])

  // Owner 18.12: remembered answers belong to who is signed in; Devral or
  // sign-out forgets them before any screen reads one.
  const kim = sunucu.oturum()
  onbellek.sahip(kim ? kim.user_id : null)
  const yol = acilisYolu(terminalOku(depo) !== null, kim !== null, yolOku(hash))
  const o: EkranOzellik = { s: sunucu, depo, git }

  if (yol.ekran === 'kurulum') return <Kurulum {...o} />
  // Keyed by who is signed in, so Devral starts from a fresh list.
  if (yol.ekran === 'pin') return <Pin key={sunucu.oturum()?.user_id ?? 'yok'} {...o} />

  // Signed in: the screen plus the main app's bottom tabs (Personel: Gişe,
  // Rapor, Abonman, Profil). Every other screen hangs off Gişe, as in the app.
  const sekme =
    yol.ekran === 'abonman' || yol.ekran === 'abonmanDetay'
      ? 'abonman'
      : yol.ekran === 'profil'
        ? 'profil'
        : yol.ekran === 'rapor' || yol.ekran === 'sayimDuzelt'
          ? 'rapor'
          : 'gise'
  return (
    <div class="kabuk">
      <div ref={kap}>
        <Ekranlar yol={yol} o={o} />
      </div>
      <Sekmeler etkin={sekme} git={git} />
    </div>
  )
}

function Ekranlar({ yol, o }: { yol: Yol; o: EkranOzellik }) {
  switch (yol.ekran) {
    case 'giris':
      return <Giris {...o} />
    case 'okut':
      return <Okut {...o} />
    case 'fisOkut':
      return <FisOkutTembel {...o} />
    case 'fis':
      return <Fis key={yol.biletId} {...o} biletId={yol.biletId} />
    case 'cfis':
      return <Fis key={'c' + yol.biletId} {...o} biletId={yol.biletId} tur="CIKIS" />
    case 'bilet':
      return <Bilet key={yol.biletId} {...o} biletId={yol.biletId} />
    case 'kayip':
      return <Kayip {...o} />
    case 'istisnalar':
      return <Istisnalar {...o} />
    case 'abonman':
      return <Abonman {...o} />
    case 'abonmanDetay':
      return <AbonmanDetay key={yol.id} {...o} id={yol.id} />
    case 'profil':
      return <Profil {...o} />
    case 'bildirimler':
      return <BildirimlerTembel {...o} />
    // Owner 16.12: the count is a sheet on Rapor; this route opens it there.
    case 'kasaSayimi':
      return <RaporTembel {...o} gun={sayimGunu(new Date()) || undefined} say />
    case 'rapor':
      return <RaporTembel {...o} gun={yol.gun} />
    case 'sayimDuzelt':
      return <SayimDuzeltTembel key={yol.id} {...o} id={yol.id} gun={yol.gun} />
    default:
      return <Gise {...o} />
  }
}

render(<Uygulama />, document.getElementById('uygulama')!)
