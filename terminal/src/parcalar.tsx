import type { ComponentChildren, JSX } from 'preact'
import { useEffect, useRef, useState } from 'preact/hooks'
import { buyukFoto, kucukFoto } from '../../src/lib/fotoYakin'
import { misafirEtiketi } from '../../src/features/misafir/liste'
import { formatPlaka, plakaGecerli, plakaUyarisi } from '../../src/lib/plaka'
import type { OdemeYontemi } from '../../src/lib/types'
import type { Sunucu } from './sunucu'
import type { Yol } from './yol'
import { okunmamisSayisi } from './bildirimIslem'
import { onbellek } from './onbellek'
import { SimgeAbonman, SimgeAraba, SimgeKisi, SimgeSaat, SimgeZil } from './simgeler'

/**
 * The terminal's few building blocks. Flat, ≥ 44 px targets, no animation
 * (spec 2026-11-28). Spacing with margins: Chrome 56 has no flex `gap`.
 */

export function Dugme({
  metin,
  onBas,
  mesgul = false,
  ikincil = false,
  yumusak = false,
  devreDisi = false,
  buyuk = false,
  sari = false,
  simge,
}: {
  metin: string
  onBas: () => void
  mesgul?: boolean
  ikincil?: boolean
  yumusak?: boolean
  devreDisi?: boolean
  buyuk?: boolean
  /** Misafir yellow (owner 03.12: the "Sabit fiyatlı veya misafir" button). */
  sari?: boolean
  /** An icon before the text (owner 05.12: the Tahsilat bar). */
  simge?: ComponentChildren
}) {
  const sinif = ['dugme', sari ? 'dugme-sari' : yumusak ? 'dugme-yumusak' : ikincil ? 'dugme-ikincil' : 'dugme-ana', buyuk ? 'dugme-buyuk' : ''].join(' ')
  return (
    <button type="button" class={sinif} disabled={mesgul || devreDisi} onClick={onBas}>
      {!mesgul && simge ? <span class="dugme-simge">{simge}</span> : null}
      {mesgul ? <span class="dugme-don" aria-hidden="true" /> : null}
      {mesgul ? 'Bekleyin…' : metin}
    </button>
  )
}

export function Alan({ etiket, ...input }: { etiket: string } & JSX.IntrinsicElements['input']) {
  return (
    <label class="alan">
      <span class="alan-etiket">{etiket}</span>
      <input class="alan-girdi" {...input} />
    </label>
  )
}

/**
 * Under every plate field, as on Araç Girişi (owner 03.12): the plate as it
 * will read, and the main app's soft "alışılmadık" warning
 * (src/lib/plaka.ts `plakaUyarisi`, the same words). Never blocks.
 */
export function PlakaNotu({ plaka }: { plaka: string }) {
  if (!plaka) return null
  const uyari = plakaUyarisi(plaka)
  return (
    <>
      {plakaGecerli(plaka) && <p class="plaka-onizleme">{formatPlaka(plaka)}</p>}
      {uyari && <p class="plaka-uyari">{uyari}</p>}
    </>
  )
}

export function Hata({ metin }: { metin: string | null }) {
  if (!metin) return null
  return (
    <p class="hata" role="alert">
      {metin}
    </p>
  )
}

export function Bilgi({ metin }: { metin: string | null }) {
  if (!metin) return null
  return <p class="bilgi">{metin}</p>
}

export function Ekran({ baslik, children, ust }: { baslik: string; children: ComponentChildren; ust?: ComponentChildren }) {
  return (
    <div class="ekran">
      <header class="ust-cubuk">
        <h1 class="baslik">{baslik}</h1>
        {ust}
      </header>
      <main class="icerik">{children}</main>
    </div>
  )
}

/* ---- Whole terminal (owner 28.11): parts for the Personel screens ---------- */

/**
 * Bottom tab bar, like the main app's for a Personel: Gişe, Rapor, Abonman,
 * Profil. Owner 18.12: the main app's icons, the open tab's on a tinted pill.
 */
export function Sekmeler({ etkin, git }: { etkin: 'gise' | 'rapor' | 'abonman' | 'profil' | null; git: (y: Yol) => void }) {
  const s = (ad: 'gise' | 'rapor' | 'abonman' | 'profil', metin: string, simge: ComponentChildren) => (
    <button type="button" class={etkin === ad ? 'sekme etkin' : 'sekme'} onClick={() => git({ ekran: ad })}>
      <span class="sekme-simge">{simge}</span>
      <span class="sekme-ad">{metin}</span>
    </button>
  )
  return (
    <nav class="sekmeler">
      {s('gise', 'Gişe', <SimgeAraba />)}
      {s('rapor', 'Rapor', <SimgeSaat />)}
      {s('abonman', 'Abonman', <SimgeAbonman />)}
      {s('profil', 'Profil', <SimgeKisi />)}
    </nav>
  )
}

const YONTEMLER: { y: OdemeYontemi; metin: string }[] = [
  { y: 'NAKIT', metin: 'Nakit' },
  { y: 'KREDI_KARTI', metin: 'Kart' },
  { y: 'HAVALE', metin: 'Havale' },
]

/** Payment method, chosen every time from nothing (owner, 23.11). */
export function YontemSecici({ deger, sec }: { deger: OdemeYontemi | null; sec: (y: OdemeYontemi) => void }) {
  return (
    <div class="yontemler">
      {YONTEMLER.map((x) => (
        <button key={x.y} type="button" class={deger === x.y ? 'yontem secili' : 'yontem'} onClick={() => sec(x.y)}>
          {x.metin}
        </button>
      ))}
    </div>
  )
}

/** A white card. */
export function Kart({ children, ton }: { children: ComponentChildren; ton?: 'uyari' | 'basari' | 'marka' }) {
  return <section class={ton ? `kart kart-${ton}` : 'kart'}>{children}</section>
}

/**
 * Owner 18.12: grey blocks shaped like what is coming (cards, or one page
 * block), instead of the word "Yükleniyor…", so nothing jumps when it lands.
 */
export function Iskelet({ adet = 3, sayfa = false }: { adet?: number; sayfa?: boolean }) {
  const bloklar = []
  for (let i = 0; i < adet; i++)
    bloklar.push(
      <div key={i} class={sayfa && i === 0 ? 'iskelet iskelet-sayfa' : 'iskelet'}>
        <i />
        <i />
      </div>,
    )
  return (
    <div role="status" aria-label="Yükleniyor">
      {bloklar}
    </div>
  )
}

/** One label / value line. */
/**
 * 02.12 (owner): a guest ticket's badge, as the main app's `misafirEtiketi`:
 * yellow Misafir (pays nothing), red Sabit ücretli (pays its fixed price).
 */
export function misafirRozeti(kurus: number | null | undefined): { ad: string; ton: 'sari' | 'tehlike' } | null {
  const e = misafirEtiketi(kurus)
  return e && { ad: e.ad, ton: e.ton === 'sari' ? 'sari' : 'tehlike' }
}

export function Satir({ k, v }: { k: string; v: ComponentChildren }) {
  return (
    <p class="satir">
      <span class="satir-k">{k}</span>
      <span class="satir-v">{v}</span>
    </p>
  )
}

export function Rozet({ metin, ton }: { metin: string; ton?: 'uyari' | 'basari' | 'tehlike' | 'marka' }) {
  return <span class={ton ? `rozet rozet-${ton}` : 'rozet'}>{metin}</span>
}

/** A back button for the top bar. */
export function Geri({ onBas, metin = 'Geri' }: { onBas: () => void; metin?: string }) {
  return (
    <button type="button" class="ust-dugme" onClick={onBas}>
      {metin}
    </button>
  )
}

/** The notifications bell in the top bar (owner 15.12: Gişe, left of Devral), with the unread count. */
export function UstZil({ s, git }: { s: Sunucu; git: (y: Yol) => void }) {
  const sayi = useYukle(() => okunmamisSayisi(s), [], 60000, 'zil')
  const n = sayi.veri || 0
  return (
    <button
      type="button"
      class="ust-zil"
      aria-label={n > 0 ? `Bildirimler, ${n} okunmamış` : 'Bildirimler'}
      onClick={() => git({ ekran: 'bildirimler' } as Yol)}
    >
      <SimgeZil boyut={24} />
      {n > 0 && <span class="ust-zil-sayi">{n > 99 ? '99+' : n}</span>}
    </button>
  )
}

/**
 * Runs one money or state call at a time: a second tap while the first is in
 * flight does nothing (the bench showed taps land before a redraw).
 */
export function useTekSefer(): [boolean, (is: () => Promise<unknown>, bitti?: () => void, hata?: (m: string) => void) => void] {
  const [mesgul, setMesgul] = useState(false)
  const suren = useRef(false)
  function calistir(is: () => Promise<unknown>, bitti?: () => void, hata?: (m: string) => void) {
    if (suren.current) return
    suren.current = true
    setMesgul(true)
    let p: Promise<unknown>
    try {
      p = is()
    } catch (e) {
      p = Promise.reject(e)
    }
    p.then(
      () => {
        suren.current = false
        setMesgul(false)
        if (bitti) bitti()
      },
      (e: Error) => {
        suren.current = false
        setMesgul(false)
        if (hata) hata(e && e.message ? e.message : 'Bir hata oldu. Tekrar deneyin.')
      },
    )
  }
  return [mesgul, calistir]
}

/** Loads now and again every `ms` (spec: polling, no realtime). */
export function useYukle<T>(yukle: () => Promise<T>, bagimli: unknown[], ms = 15000, anahtar?: string) {
  // Owner 18.12: with a key, the last answer (onbellek.ts) is drawn at once
  // and refreshed behind it. Lists and summaries only, never a fee to collect.
  const [veri, setVeri] = useState<T | null>(() => (anahtar ? onbellek.oku<T>(anahtar) : undefined) ?? null)
  const [hata, setHata] = useState<string | null>(null)
  const sira = useRef(0)
  const ilk = useRef(true)
  function yenile() {
    const benim = ++sira.current
    const k = anahtar
    yukle().then(
      (v) => {
        if (benim !== sira.current) return
        if (k) onbellek.yaz(k, v)
        setVeri(v)
        setHata(null)
      },
      (e: Error) => {
        if (benim !== sira.current) return
        setHata(e.message)
      },
    )
  }
  useEffect(() => {
    // A new filter or page with a remembered answer shows it at once.
    if (!ilk.current && anahtar) {
      const eski = onbellek.oku<T>(anahtar)
      if (eski !== undefined) setVeri(eski)
    }
    ilk.current = false
    yenile()
    if (!ms) return undefined
    const t = window.setInterval(yenile, ms)
    return () => window.clearInterval(t)
  }, bagimli)
  return { veri, hata, yenile }
}

/**
 * A plate photo, loaded only when it scrolls into view (spec), small; a tap
 * shows it full width.
 *
 * 101 (owner 01.12, same rule as the main app's BiletFoto / PlakaKontrol): a
 * camera photo may have a car close-up (`yakin`). Small, the close-up shows
 * (`kucukFoto`); the tap shows the whole scene (`buyukFoto`). A close-up that
 * fails to sign falls back to the scene.
 */
export function Foto({
  s,
  yol,
  yakin,
  etiket,
}: {
  s: Sunucu
  yol: string | null
  yakin?: string | null
  etiket?: string
}) {
  const kutu = useRef<HTMLDivElement>(null)
  const [url, setUrl] = useState<string | null>(null)
  // undefined = not signed yet; null = none / failed.
  const [yakinUrl, setYakinUrl] = useState<string | null | undefined>(yakin ? undefined : null)
  const [buyuk, setBuyuk] = useState(false)
  const [yok, setYok] = useState(false)
  useEffect(() => {
    if (!yol || !kutu.current) return undefined
    let bitti = false
    const al = () => {
      s.imzaliUrl('plaka-foto', yol, 600).then(
        (u) => {
          if (!bitti) setUrl(u)
        },
        () => {
          if (!bitti) setYok(true)
        },
      )
      if (yakin) {
        s.imzaliUrl('plaka-foto', yakin, 600).then(
          (u) => {
            if (!bitti) setYakinUrl(u)
          },
          () => {
            if (!bitti) setYakinUrl(null)
          },
        )
      }
    }
    const IO = (
      window as unknown as {
        IntersectionObserver?: typeof IntersectionObserver
      }
    ).IntersectionObserver
    if (!IO) {
      al()
      return () => {
        bitti = true
      }
    }
    const g = new IO((kayitlar) => {
      for (const k of kayitlar) {
        if (k.isIntersecting || k.intersectionRatio > 0) {
          g.disconnect()
          al()
          return
        }
      }
    })
    g.observe(kutu.current)
    return () => {
      bitti = true
      g.disconnect()
    }
  }, [yol, yakin])
  // Owner 03.12: opening the Giriş photo showed a scrollbar. Full screen is
  // now its own layer over a page that cannot scroll, and the thumbnail
  // keeps its place, so the page behind neither jumps nor scrolls.
  useEffect(() => {
    if (!buyuk) return undefined
    const kok = document.documentElement
    kok.classList.add('foto-acik')
    return () => kok.classList.remove('foto-acik')
  }, [buyuk])
  if (!yol) return null
  // Wait for the close-up's link too, so the scene does not flash first.
  const kucuk = yakinUrl === undefined ? null : kucukFoto(url, yakinUrl)
  const tam = yakinUrl === undefined ? null : buyukFoto(url, yakinUrl)
  const ad = etiket || 'Plaka fotoğrafı'
  return (
    <div ref={kutu} class="foto" onClick={() => setBuyuk(true)}>
      {kucuk ? <img src={kucuk} alt={ad} /> : <span class="foto-yer">{yok ? 'Fotoğraf açılamadı' : 'Fotoğraf'}</span>}
      {etiket && <span class="foto-etiket">{etiket}</span>}
      {buyuk && (
        <div
          class="foto-tam"
          onClick={(e) => {
            e.stopPropagation()
            setBuyuk(false)
          }}
        >
          {tam && <img src={tam} alt={ad} />}
          {etiket && <span class="foto-etiket">{etiket}</span>}
        </div>
      )}
    </div>
  )
}

export type Ton = 'marka' | 'basari' | 'tehlike' | 'uyari' | 'notr'

/** A state chip, as the main app's Chip. */
export function Cip({ metin, ton }: { metin: string; ton: Ton }) {
  return <span class={`cip-durum ton-${ton}`}>{metin}</span>
}

/** The plate, with the record's state chip on the right (main app's PlakaBasligi). */
export function PlakaBasligi({ plaka, cip }: { plaka: string; cip: ComponentChildren }) {
  return (
    <div class="plaka-satiri">
      <p class="buyuk-plaka">{plaka}</p>
      {cip}
    </div>
  )
}

/** The payment method in its own colour (main app's ODEME_CHIP). */
export function OdemeCip({ yontem, etiket }: { yontem: OdemeYontemi; etiket: string }) {
  return <span class={`cip-durum odeme-${yontem}`}>{etiket}</span>
}

/** Two figures side by side (Ücret / Süre), like the main app's ticket page. */
export function Ikili({ a, b }: { a: { k: string; v: string }; b: { k: string; v: string } }) {
  return (
    <div class="ikili">
      <div class="ikili-hucre">
        <p class="ikili-v">{a.v}</p>
        <p class="ikili-k">{a.k}</p>
      </div>
      <div class="ikili-hucre">
        <p class="ikili-v">{b.v}</p>
        <p class="ikili-k">{b.k}</p>
      </div>
    </div>
  )
}

/**
 * The main app's floating bar: fixed above the tabs, with a spacer so nothing hides behind it.
 * `uclu` is given on Tahsilat only (owner 26.12, "A"): the white bar, and whether it has
 * the row of boxes — the spacer follows its height.
 */
export function AltBar({ uclu, children }: { uclu?: boolean; children: ComponentChildren }) {
  const tahsil = uclu !== undefined
  return (
    <>
      <div class={'alt-bar-bosluk' + (tahsil ? (uclu ? ' bosluk-uclu' : ' bosluk-tek') : '')} />
      <div class={tahsil ? 'alt-bar alt-bar-tahsil' : 'alt-bar'}>{children}</div>
    </>
  )
}

export interface Eylem {
  ad: string
  simge: ComponentChildren
  kapali: boolean
  onBas: () => void
}

/** Tahsilat's second row: up to three separate boxes, icon above the word (owner 26.12, "A"). */
export function EylemSirasi({ eylemler }: { eylemler: Eylem[] }) {
  if (eylemler.length === 0) return null
  return (
    <div class="eylem-sirasi">
      {eylemler.map((e) => (
        <button key={e.ad} type="button" class="eylem-kutu" disabled={e.kapali} onClick={e.onBas}>
          <span class="eylem-simge">{e.simge}</span>
          {e.ad}
        </button>
      ))}
    </div>
  )
}

/**
 * The main app's AltSayfa (100): a tall sheet from the bottom over the list —
 * title and Kapat, then whatever it holds, scrolling inside. Its AltBar is
 * not fixed (stil.css): the buttons end the sheet.
 */
export function AltSayfa({ baslik, kapat, children }: { baslik: string; kapat: () => void; children: ComponentChildren }) {
  return (
    <div class="onay-ortu">
      <div class="alt-sayfa" role="dialog" aria-label={baslik}>
        <div class="alt-sayfa-ust">
          <p class="onay-baslik">{baslik}</p>
          <button type="button" class="dugme dugme-ikincil alt-sayfa-kapat" onClick={kapat}>
            Kapat
          </button>
        </div>
        {children}
      </div>
    </div>
  )
}

/**
 * The main app's ConfirmDialog: a sheet from the bottom over a dimmed page,
 * title, what is about to happen, the error beside the button that failed,
 * then [Vazgeç | confirm].
 */
export function Onay({
  baslik,
  children,
  onayMetni,
  hata,
  mesgul,
  tehlike = false,
  onayKapali = false,
  onOnay,
  onVazgec,
}: {
  baslik: string
  children?: ComponentChildren
  onayMetni: string
  hata?: string | null
  mesgul?: boolean
  tehlike?: boolean
  onayKapali?: boolean
  onOnay: () => void
  onVazgec: () => void
}) {
  return (
    <div class="onay-ortu">
      <div class="onay" role="dialog" aria-label={baslik}>
        <p class="onay-baslik">{baslik}</p>
        {children && <div class="onay-govde">{children}</div>}
        {hata && (
          <p class="hata" role="alert">
            {hata}
          </p>
        )}
        <div class="dugme-cifti">
          <button type="button" class="dugme dugme-ikincil" disabled={mesgul} onClick={onVazgec}>
            Vazgeç
          </button>
          <button
            type="button"
            class={tehlike ? 'dugme dugme-tehlike' : 'dugme dugme-ana'}
            disabled={mesgul || onayKapali}
            onClick={onOnay}
          >
            {mesgul ? 'Bekleyin…' : onayMetni}
          </button>
        </div>
      </div>
    </div>
  )
}
