import { useEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { useEkranDurumu } from '../../lib/useEkranDurumu'
import { useNavigate } from 'react-router'
import * as Dropdown from '@radix-ui/react-dropdown-menu'
import {
  BrandPanel,
  Button,
  Card,
  EmptyState,
  FloatingBar,
  Input,
  ListeDurumu,
  ScreenHeader,
} from '../../components/ui/primitives'
import { YontemSecici } from '../../components/ui/YontemSecici'
import { FormModal } from '../../components/ui/FormModal'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { Spinner } from '../../components/ui/Spinner'
import { puanaAcikKurus } from './yikama'
import {
  BiletDegistirModal,
  BiletDetayKarti,
  HizmetlerKarti,
  BiletFoto,
  BiletKart,
  CikanKart,
  FisKoparma,
  IptalButonu,
  IptalTalebiNotu,
  PlakaBasligi,
  useBiletAksiyonlari,
} from './components'
import {
  useAyarlar,
  useBilet,
  useBiletKapat,
  useBiletUcretsizCikis,
  useCikanBiletler,
  type OdemeFiltre,
  type OnayFiltre,
  useKayipBilet,
  usePuanDurumu,
  usePuanGeriAl,
  usePuanKullan,
  useUcretOnizleme,
  useTicariUcreti,
  useYikamaUcreti,
} from './api'
import { formatPlaka } from '../../lib/plaka'
import { PlakaInput } from '../../components/ui/PlakaInput'
import { formatTutar, formatTL, digitsOnly } from '../../lib/money'
import { sureMetni } from '../../lib/sure'
import { formatGoreceli, formatGunSaat, formatSaat, formatTam, istanbulGun } from '../../lib/dates'
import { rpcErrorText } from '../../lib/errors'
import { useAuth } from '../../app/providers/AuthProvider'
import { isYonetici } from '../../lib/rbac'
import { useAdlar } from '../yonetim/api'
import { useDolanAbonmanlar } from '../abonman/api'
import { abonmanCikisMetni, biletDoldu } from '../abonman/doldu'
import {
  IconAra,
  IconAraba,
  IconCikis,
  IconCop,
  IconEtiket,
  IconFis,
  IconKalem,
  IconKasa,
  IconAsagi,
  IconTik,
} from '../../components/ui/icons'
import {
  ODEME_DURUM_ETIKET,
  ODEME_ETIKET,
  ONAY_ETIKET,
  type AcikBilet,
  type OdemeYontemi,
  type UcretsizSebep,
} from '../../lib/types'
import { DegisimKutusu } from './DegisimKutusu'
import {
  rozetler,
  kapaliBiletIslemYapabilir,
  hizmetDegisir,
  onTahsilOlur,
  onayDurumu,
  pesinEtiketi,
  uzunKalan,
  zatenKapandi,
} from '../../lib/bilet'
import { ICERIDE_SAYFA, grupluSirala, icerideGorunen } from './iceride'
import {
  MUSTERI_FILTRELERI,
  musteriSuz,
  type MusteriFiltre,
} from './musteriTuru'
import { useVardiyaOzetim } from '../vardiya/api'
import { ucretsizEtiket } from '../../lib/ucretsiz'
import { FiltreChip } from '../../components/ui/FiltreChip'
import { UcretsizCikisPencereleri, type UcretsizGonderim } from './UcretsizCikis'
import { useKartCikis, useKartCikisOnizleme } from '../istisna/api'
import { kartCikisUyarisi, yeniBiletNotu, type KartCikisi, type KartCikisOnizleme } from '../istisna/cikisSaati'
import { useGecikmeli } from '../../lib/useGecikmeli'
import { FisSayfasi } from '../fis/FisSayfasi'
import { MisafirIstegi } from './MisafirIstegi'
import { UcretIstegi } from './UcretIstegi'
import { OnTahsilPenceresi } from './OnTahsil'
import { useFisBasimlari, useFisYazdirir, useGirisFisleri } from '../fis/api'
import { sonBasim } from '../fis/sonBasim'
import { fisAdaylari } from '../fis/fisIste'

// Two views, no "Tümü" (owner, 2026-11-15): the list is either the cars still
// here or the ones that left, and it opens on İçeride.
type Filtre = 'ICERIDE' | 'CIKAN'

// The icons are the ones the rows below already carry — a car on an open
// ticket, the exit arrow on a closed one — so a chip looks like what it shows
// (owner, 2026-10-31).
const FILTRELER: { deger: Filtre; etiket: string; ikon?: ReactNode }[] = [
  { deger: 'ICERIDE', etiket: 'İçeride', ikon: <IconAraba size={18} /> },
  { deger: 'CIKAN', etiket: 'Çıkanlar', ikon: <IconCikis size={18} /> },
]

/*
 * The İçeride / Çıkanlar chips use the shared FiltreChip.
 *
 * NOT labelled "Giriş" / "Çıkış" even though that is what this filters, because
 * the floating button on this same screen already says "Giriş" and means an
 * ACTION — recording an arrival. Two different meanings for one word on one
 * screen is the sort of thing that reads fine in a spec and confuses somebody
 * at a barrier. "İçeride" is also the more truthful label: the section holds
 * cars that are still here, not every car that entered today.
 */

const ONAY_FILTRELERI: { deger: OnayFiltre; etiket: string }[] = [
  { deger: 'TUMU', etiket: 'Tümü' },
  { deger: 'ONAYLANDI', etiket: ONAY_ETIKET.ONAYLANDI },
  { deger: 'ONAYLANMADI', etiket: ONAY_ETIKET.BEKLIYOR },
]

/** Owner 11.12: the customer-type menu's dots, the colours Gişe's cards
 *  already give each kind (Abonman green, Misafir yellow, Sabit ücretli red). */
const MUSTERI_NOKTA: Partial<Record<MusteriFiltre, string>> = {
  ABONE: 'bg-success',
  MISAFIR: 'bg-sari',
  SABIT: 'bg-danger',
  MUSTERI: 'bg-faint',
}
const MUSTERI_SECENEKLERI = MUSTERI_FILTRELERI.map((f) => ({
  ...f,
  nokta: MUSTERI_NOKTA[f.deger],
}))

const ODEME_FILTRELERI: { deger: OdemeFiltre; etiket: string }[] = [
  { deger: 'TUMU', etiket: 'Tümü' },
  { deger: 'ALINDI', etiket: ODEME_DURUM_ETIKET.ALINDI },
  { deger: 'ALINMADI', etiket: ODEME_DURUM_ETIKET.ALINMADI },
]

/**
 * Filter menu — a menu rather than more chips.
 *
 * The row already carries one filter axis; a second set of chips beside it
 * would read as one long row of six where any could be on, when in fact the
 * two axes are independent. A closed menu also states its current value in
 * one word, which is what a filter that is usually "Tümü" should cost.
 *
 * Generic: the caller decides who sees it. The Onay instance is Yönetici-only
 * because a Personel's embed cannot carry other shifts' approval state (see
 * `useCikanBiletler`); the Ödeme one is for everyone, because payment is a
 * fact on the ticket itself.
 */
function FiltreMenu<T extends string>({
  deger,
  varsayilan,
  secenekler,
  etiket,
  onChange,
}: {
  deger: T
  /** The "no filter" value — the trigger shows `etiket` while it is selected. */
  varsayilan: T
  /** `nokta`: a colour class for a small dot before the option. */
  secenekler: { deger: T; etiket: string; nokta?: string }[]
  etiket: string
  onChange: (d: T) => void
}) {
  const aktif = deger !== varsayilan
  const secili = secenekler.find((o) => o.deger === deger)
  return (
    <Dropdown.Root>
      <Dropdown.Trigger asChild>
        <button
          type="button"
          aria-label={`${etiket} filtresi`}
          className={[
            'flex min-h-[44px] shrink-0 items-center gap-1.5 rounded-chip px-4 text-body font-medium transition-colors',
            aktif ? 'bg-ink text-bg' : 'bg-field text-soft',
          ].join(' ')}
        >
          {aktif ? secili?.etiket : etiket}
          <IconAsagi size={16} />
        </button>
      </Dropdown.Trigger>
      <Dropdown.Portal>
        <Dropdown.Content
          align="start"
          sideOffset={6}
          className="z-50 min-w-[190px] rounded-card border border-border bg-surface p-1.5 shadow-modal"
        >
          {secenekler.map((o) => (
            <Dropdown.Item
              key={o.deger}
              onSelect={() => onChange(o.deger)}
              className="flex min-h-[44px] cursor-pointer items-center gap-2 rounded-field px-3 text-body text-ink outline-none select-none data-[highlighted]:bg-field"
            >
              <span className="flex size-4 shrink-0 items-center justify-center text-accent">
                {deger === o.deger && <IconTik size={15} />}
              </span>
              {o.nokta && (
                <span
                  className={`size-2.5 shrink-0 rounded-full ${o.nokta}`}
                  aria-hidden="true"
                />
              )}
              {o.etiket}
            </Dropdown.Item>
          ))}
        </Dropdown.Content>
      </Dropdown.Portal>
    </Dropdown.Root>
  )
}

/** The type's colour under the chosen name (owner 17.12, design "A"): the
 *  colours Gişe's cards already give each kind; Tümü has no line. */
const MUSTERI_CIZGI: Partial<Record<MusteriFiltre, string>> = {
  ABONE: 'decoration-success',
  MISAFIR: 'decoration-sari-dolu',
  SABIT: 'decoration-danger',
  MUSTERI: 'decoration-ink',
}

/**
 * Customer-type menu on the İçeride / Çıkanlar row (owner 17.12, design "A").
 *
 * Plain text behind a thin line, not a chip: the chips beside it pick WHICH
 * list, this narrows it, and the different shape says so. The trigger uses
 * the short name (`kisa`, "Sabit") because the row has ~90 px left at 360;
 * the menu keeps the full one.
 */
function MusteriMenusu({
  deger,
  onChange,
}: {
  deger: MusteriFiltre
  onChange: (d: MusteriFiltre) => void
}) {
  const secili = MUSTERI_FILTRELERI.find((f) => f.deger === deger)
  const cizgi = MUSTERI_CIZGI[deger]
  return (
    <div className="ml-auto flex shrink-0 items-center">
      <span className="h-6 w-px bg-faint/40" aria-hidden="true" />
      <Dropdown.Root>
        <Dropdown.Trigger asChild>
          <button
            type="button"
            aria-label={`Müşteri türü: ${secili?.etiket ?? 'Tümü'}`}
            className="flex min-h-[44px] items-center gap-0.5 rounded-field pl-2 text-body font-semibold whitespace-nowrap text-ink"
          >
            <span
              className={
                cizgi ? `underline decoration-[3px] underline-offset-[6px] ${cizgi}` : undefined
              }
            >
              {secili?.kisa ?? 'Tümü'}
            </span>
            <IconAsagi size={14} />
          </button>
        </Dropdown.Trigger>
        <Dropdown.Portal>
          <Dropdown.Content
            align="end"
            sideOffset={6}
            className="z-50 min-w-[190px] rounded-card border border-border bg-surface p-1.5 shadow-modal"
          >
            {MUSTERI_SECENEKLERI.map((o) => (
              <Dropdown.Item
                key={o.deger}
                onSelect={() => onChange(o.deger)}
                className="flex min-h-[44px] cursor-pointer items-center gap-2 rounded-field px-3 text-body text-ink outline-none select-none data-[highlighted]:bg-field"
              >
                <span className="flex size-4 shrink-0 items-center justify-center text-accent">
                  {deger === o.deger && <IconTik size={15} />}
                </span>
                {o.nokta && (
                  <span
                    className={`size-2.5 shrink-0 rounded-full ${o.nokta}`}
                    aria-hidden="true"
                  />
                )}
                {o.etiket}
              </Dropdown.Item>
            ))}
          </Dropdown.Content>
        </Dropdown.Portal>
      </Dropdown.Root>
    </div>
  )
}

/** A section heading inside the one list. */
function BolumBasligi({ metin, sayi }: { metin: string; sayi?: number }) {
  return (
    <h3 className="mb-2 flex items-baseline gap-2 text-label font-semibold tracking-wide text-ink uppercase">
      {metin}
      {sayi !== undefined && <span className="tnum text-soft">{sayi}</span>}
    </h3>
  )
}

/**
 * The vehicle list: what is inside, then what recently left.
 *
 * ONE list with two sections, NOT a tab bar. Both halves are visible by
 * default, so the plain arrival at this screen costs zero navigation
 * decisions and one search box filters BOTH at once — typing a plate answers
 * "is it still here, or did it already leave?" in a single glance, which is
 * the actual question at a barrier.
 *
 * The chip row narrows that default; it never hides a half behind a tap the
 * operator has to guess at. Filter chips sit ABOVE flat content here; an
 * earlier version put them under a segmented control and the nesting made
 * "Çıkış → İçeride" a readable path, which is nonsense.
 *
 * The open-ticket query lives in the PARENT. Gişe needs the same rows to count
 * cars waiting at the barrier, and the collect view has to replace the whole
 * page rather than render underneath it.
 */
export function AracListesi({
  sorgu,
  setSorgu,
  biletler,
  isPending,
  error,
  refetch,
  onSec,
  aramaOdak = false,
  cikisAralik = null,
  aramaSonucu = false,
  cikisDonem = null,
}: {
  /** Personel's Bugün / 3 gün chips (owner 29.11): shown only on Çıkanlar,
   *  first in the exit filter row. İçeride is the cars inside now. */
  cikisDonem?: ReactNode
  sorgu: string
  setSorgu: (v: string) => void
  biletler: AcikBilet[]
  /** `biletler` is the server's answer to a typed search (not placeholder). */
  aramaSonucu?: boolean
  isPending: boolean
  error: unknown
  refetch: () => void
  onSec: (b: AcikBilet) => void
  /** Arrived as "Çıkış" from Çözülmemiş kayıtlar: cursor in the search. */
  aramaOdak?: boolean
  /** Gişe's period chip as Istanbul days (067); null = Tümü, no bound. */
  cikisAralik?: { bas: string; bit: string } | null
}) {
  const navigate = useNavigate()
  const yonetici = isYonetici(useAuth().profile)
  // Once for the whole list, then handed to every row — same rule as the spot
  // codes above, and the reason both are props rather than hooks in the card.
  const adlar = useAdlar()
  const { data: dolanlar } = useDolanAbonmanlar() // 139
  // F14 (1.4.2): the "Terk edilmiş" threshold also marks long stays here.
  const { data: ayarlar } = useAyarlar()
  // Remembered (owner, 27.11): back from a ticket lands on the same tab,
  // filters and list length (useEkranDurumu).
  const [filtre, setFiltre] = useEkranDurumu<Filtre>('gise.filtre', 'ICERIDE', ['ICERIDE', 'CIKAN'])
  const aramaRef = useRef<HTMLDivElement>(null)
  useEffect(() => {
    if (aramaOdak) aramaRef.current?.scrollIntoView({ block: 'start' })
  }, [aramaOdak])
  const [onaySecim, setOnay] = useEkranDurumu<OnayFiltre>(
    'gise.onay',
    'TUMU',
    ONAY_FILTRELERI.map((f) => f.deger),
  )
  // 127: the Onay filter exists only while Tahsilat onayı is on; off, a
  // remembered choice is ignored rather than left filtering invisibly.
  const onayFiltresi = yonetici && ayarlar?.onay_acik === true
  const onay: OnayFiltre = onayFiltresi ? onaySecim : 'TUMU'
  const [odeme, setOdeme] = useEkranDurumu<OdemeFiltre>(
    'gise.odeme',
    'TUMU',
    ODEME_FILTRELERI.map((f) => f.deger),
  )
  // Owner 11.12: customer type, on both İçeride and Çıkanlar; remembered
  // like the other filters.
  const [musteri, setMusteri] = useEkranDurumu<MusteriFiltre>(
    'gise.musteri',
    'TUMU',
    MUSTERI_FILTRELERI.map((f) => f.deger),
  )

  const iceridiGoster = filtre === 'ICERIDE'
  const cikanGoster = filtre === 'CIKAN'

  // Asked when typing pauses, not per letter (see useGecikmeli).
  const aranan = useGecikmeli(sorgu)

  // İçeride draws 25 at a time (iceride.ts) — but never cuts the answer to a
  // typed search. `aramaSonucu` is false while the previous, unsearched list
  // is still on screen waiting for the answer, so that one stays cut too.
  const [icerdeAdet, setIcerdeAdet] = useEkranDurumu('gise.icerdeAdet', ICERIDE_SAYFA)
  // Back to 25 when the search CHANGES — not on arrival, which would undo
  // the remembered length and leave the scroll position past the list's end.
  const oncekiSorgu = useRef(sorgu)
  useEffect(() => {
    if (oncekiSorgu.current === sorgu) return
    oncekiSorgu.current = sorgu
    setIcerdeAdet(ICERIDE_SAYFA)
  }, [sorgu, setIcerdeAdet])
  // 088 (owner 28.11, "Gişe asks to print"): camera entries of the last hour
  // with no entry fiş yet carry a "Fiş" mark — Personel only (the P2), and
  // only once the server has answered, so the mark never flickers on.
  const yazici = useFisYazdirir()
  const fisAdayi = useMemo(() => (yazici ? fisAdaylari(biletler, Date.now()) : []), [yazici, biletler])
  const { data: fisliler } = useGirisFisleri(fisAdayi, yazici)
  const fisIste = useMemo(
    () => new Set(fisliler ? fisAdayi.filter((id) => !fisliler.has(id)) : []),
    [fisAdayi, fisliler],
  )
  // Owner 02.12: normal and Sabit ücretli first, then Misafir, then Abonman;
  // newest entry first inside each group (iceride.ts `grupluSirala`).
  const turlu = useMemo(
    () => musteriSuz(biletler, musteri),
    [biletler, musteri],
  )
  const sirali = useMemo(() => grupluSirala(turlu, (b) => b.giris_at), [turlu])
  const icerde = icerideGorunen(sirali, icerdeAdet, aramaSonucu, (b) =>
    uzunKalan(b, ayarlar?.terk_esik_saat),
  )
  // Skipped entirely while the filter hides it — a gate phone on mobile data
  // should not pull closed tickets nobody asked to see.
  const cikanlar = useCikanBiletler({
    sorgu: aranan,
    enabled: cikanGoster,
    // Approval is Yönetici-only (see the embed note in the query); payment is
    // not — it is a fact about the ticket, and the operator who let a car out
    // unpaid is the one who needs to find it again.
    onay,
    odeme,
    musteri,
    aralik: cikisAralik,
  })
  const cikanSatirlar = useMemo(() => (cikanlar.data?.pages ?? []).flat(), [cikanlar.data])
  // 067: Personel read 3 days of exits but act only on their own open shift's
  // (the server refuses the rest). Same query Gişe's shift card already runs.
  const { data: vardiyaOzet } = useVardiyaOzetim()

  return (
    <div className="flex flex-1 flex-col">
      <div ref={aramaRef} className="scroll-mt-4 px-5">
        {/* Arrived as "Çıkış": say what to do here — on a phone the page
            otherwise looks like the plain gate, and iOS does not open the
            keyboard for a focus the user did not tap. */}
        {aramaOdak && (
          <p className="mb-3 rounded-field bg-accent-soft px-3 py-2 text-label font-medium text-accent">
            Çıkan aracı listeden seçin.
          </p>
        )}
        <div className="relative">
          <IconAra
            size={20}
            className="pointer-events-none absolute top-1/2 left-4 -translate-y-1/2 text-faint"
          />
          <Input
            label="Plaka ara"
            hideLabel
            value={sorgu}
            onChange={(e) => setSorgu(e.target.value.toUpperCase())}
            placeholder="Plaka ara — son rakamlar da yeterli"
            inputMode="text"
            autoCapitalize="characters"
            autoCorrect="off"
            spellCheck={false}
            className="pl-11 tnum"
            autoFocus={aramaOdak}
          />
        </div>
      </div>

      {/* The only control layer on this screen — there is no tab bar above it
          to nest under, so these read as what they are: filters.

          TWO rows, and each one wraps. An earlier version put all five
          controls on one sideways-scrolling row, which hid the two menus off
          the right edge of a phone: a filter nobody can see is a filter
          nobody uses, and horizontal scroll inside a vertical list is a
          gesture that fights the page.

          Splitting them is also honest about the structure — the chips pick
          WHICH vehicles, the menus narrow the exits — so the break says
          something rather than just fitting.

          `flex-wrap` with `shrink-0` on every control is what keeps the
          original problem from coming back: nothing compresses into an
          unreadable sliver, and nothing escapes to the right and drags the
          whole PAGE into horizontal scroll. It has to wrap rather than merely
          fit, because an ACTIVE menu shows its value instead of its label
          ("Ödeme alınmadı", "Onaylanmadı") and the pair no longer fits a
          narrow screen. The menus themselves are portaled, so neither row
          clips them. */}
      {/* Owner 17.12, design "A": the customer-type menu ends this row, on
          both views, as text after a thin line (`MusteriMenusu`). */}
      <div className="mt-3 flex flex-wrap items-center gap-2 px-5" role="group" aria-label="Araç filtresi">
        {FILTRELER.map((f) => (
          <FiltreChip
            key={f.deger}
            aktif={filtre === f.deger}
            onClick={() => setFiltre(f.deger)}
            etiket={f.etiket}
            ikon={f.ikon}
          />
        ))}
        <MusteriMenusu deger={musteri} onChange={setMusteri} />
      </div>

      {/* The exit-only controls (period, Ödeme, Onay), on Çıkanlar only. */}
      {cikanGoster && (
      <div
        className="mt-2 flex flex-wrap gap-2 px-5"
        role="group"
        aria-label="Liste filtresi"
      >
        {cikisDonem}
        {cikanGoster && (
          <>
            <FiltreMenu
              deger={odeme}
              varsayilan="TUMU"
              secenekler={ODEME_FILTRELERI}
              etiket="Ödeme"
              onChange={(v) => {
                setOdeme(v)
                // An unpaid exit has no collection, so it has nothing to
                // approve — combining the two would have queried for a row
                // that cannot exist and returned an empty list that reads as
                // "there are none" rather than "these cannot overlap".
                if (v === 'ALINMADI') setOnay('TUMU')
              }}
            />
            {/* Yönetici only: a Personel's embed cannot carry other shifts'
              approval state at all (see `useCikanBiletler`). */}
            {onayFiltresi && odeme !== 'ALINMADI' && (
              <FiltreMenu
                deger={onay}
                varsayilan="TUMU"
                secenekler={ONAY_FILTRELERI}
                etiket="Onay"
                onChange={setOnay}
              />
            )}
          </>
        )}
      </div>
      )}

      <div className="mt-5 flex-1 space-y-6 px-5">
        {/* ---- still here: the actionable half ------------------------- */}
        {iceridiGoster && (
          <section>
            <BolumBasligi metin="İçeride" sayi={turlu.length} />
            <div className="space-y-2">
              {/* "İçeride araç yok" must never stand in for "the list did not
                  load" — an operator who believes the lot is empty stops
                  charging. */}
              <ListeDurumu
                pending={isPending}
                error={error}
                onRetry={refetch}
                empty={turlu.length === 0}
                bos={
                  <EmptyState
                    icon={<IconAraba size={44} />}
                    title={
                      sorgu || musteri !== 'TUMU'
                        ? 'Eşleşen araç yok'
                        : 'İçeride araç yok'
                    }
                    hint={
                      sorgu
                        ? 'Plakanın tamamını değil, son rakamlarını da arayabilirsiniz. Kaydı hiç yoksa kayıp bilet ücreti alın.'
                        : 'Giriş yapılan araçlar burada listelenir.'
                    }
                  />
                }
              >
                {icerde.gorunen.map((b) => (
                  <BiletKart
                    key={b.id}
                    bilet={b}
                    adlar={adlar}
                    uzunKalanSaat={ayarlar?.terk_esik_saat}
                    fisIste={fisIste.has(b.id)}
                    rozetler={yonetici ? rozetler({ ...b, durum: 'ACIK' }) : undefined}
                    doldu={biletDoldu(b, dolanlar, istanbulGun) !== null}
                    onClick={() => onSec(b)}
                  />
                ))}
              </ListeDurumu>
              {/* Owner 2026-11-22: 25 at a time (iceride.ts). The button says
                  how many wait behind it, and how many of those have stayed
                  long — the list is newest first, so those are the oldest. */}
              {icerde.kalan > 0 && (
                <Button
                  variant="secondary"
                  block
                  onClick={() => setIcerdeAdet((n) => n + ICERIDE_SAYFA)}
                >
                  Daha fazla göster ({icerde.kalan} araç daha
                  {icerde.kalanUzun > 0 ? ` · ${icerde.kalanUzun} uzun kalan` : ''})
                </Button>
              )}
            </div>
          </section>
        )}

        {/* ---- already gone: reference, so it sits below --------------- */}
        {cikanGoster && (
          <section>
            <BolumBasligi metin="Son çıkanlar" />
            <div className="space-y-2">
              <ListeDurumu
                pending={cikanlar.isPending}
                error={cikanlar.error}
                onRetry={() => void cikanlar.refetch()}
                empty={cikanSatirlar.length === 0}
                // A compact line, not another big empty state: two full
                // illustrations stacked on one screen would drown the section
                // that actually needs attention.
                bos={
                  <p className="py-2 text-body text-faint">
                    {/* "Henüz çıkış yok" while a filter is on would be a lie
                        about the car park rather than about the filter. */}
                    {onay !== 'TUMU' || odeme !== 'TUMU'
                      ? `Bu filtreye uyan çıkış yok (${[
                          odeme !== 'TUMU' &&
                            ODEME_FILTRELERI.find((o) => o.deger === odeme)?.etiket,
                          onay !== 'TUMU' &&
                            ONAY_FILTRELERI.find((o) => o.deger === onay)?.etiket,
                        ]
                          .filter(Boolean)
                          .join(', ')}).`
                      : sorgu
                        ? 'Bu plakayla eşleşen çıkış yok.'
                        : cikisAralik
                          ? 'Bu tarihlerde çıkış yok.'
                          : 'Henüz çıkış yok.'}
                  </p>
                }
              >
                {cikanSatirlar.map((b) => (
                  <CikanKart
                    key={b.id}
                    bilet={b}
                    adlar={adlar}
                    onay={yonetici ? onayDurumu(b) : null}
                    islem={kapaliBiletIslemYapabilir(b, yonetici, vardiyaOzet?.vardiya_id)}
                    rozetler={yonetici ? rozetler(b) : undefined}
                    doldu={biletDoldu(b, dolanlar, istanbulGun) !== null}
                    // A closed ticket cannot be collected again — this opens the
                    // record instead of the payment screen.
                    onClick={() => navigate(`/gise/bilet/${b.id}`)}
                  />
                ))}
              </ListeDurumu>
              {/* Pages of 20 (067): a "30 gün" range must not stop at the
                  newest 20 with no way to see the rest. */}
              {cikanlar.hasNextPage && (
                <Button
                  variant="secondary"
                  block
                  loading={cikanlar.isFetchingNextPage}
                  onClick={() => void cikanlar.fetchNextPage()}
                >
                  Daha fazla göster
                </Button>
              )}
            </div>
          </section>
        )}
      </div>

      <KayipBiletBolumu />
    </div>
  )
}

/* ==================================================== the collect screen === */

/**
 * The screen a car on the İçeride list opens. Same order as Bilet Detay
 * (owner, 2026-11-02): photo → plate → fee + stay → ticket facts │ müşteri →
 * Değiştir → undo. The collect button stays in the floating bar, always under
 * the thumb. The payment method is NOT on the page (owner, 2026-11-23): it is
 * asked in the box "Tahsil Et ve Çıkış Ver" opens, with nothing preselected.
 * "Sadece çıkış ver" (leave unpaid, 027) was removed 2026-11-23 and is back
 * (owner 30.11), under the collect button.
 *
 * `kart` (100, owner 30.11): the same screen inside the sheet a Çözülmemiş
 * card's Çıkış opens. The exit is recorded at the CARD's time and priced up
 * to then (istisna_cikis); a warning card on top says so. The sheet has no
 * Giriş fişi button and no undo (İptal / Bileti sil): it is there to give
 * the exit.
 */
export function Tahsilat({
  bilet,
  onKapat,
  kart = null,
}: {
  bilet: AcikBilet
  onKapat: () => void
  kart?: KartCikisi | null
}) {
  const navigate = useNavigate()
  const yonetici = isYonetici(useAuth().profile)
  const { data: dolanlar } = useDolanAbonmanlar() // 139
  const { data: ayarlar } = useAyarlar()
  // The full row — photos, facts, customer. `bilet` is the slim list
  // projection (AcikBilet), which carries none of them.
  const tamSorgu = useBilet(bilet.id)
  const tam = tamSorgu.data
  // Live fee (now) on the Gişe; the card's fee (card time) in the sheet. The
  // card's preview re-prices on the same changes the live one does.
  const canli = useUcretOnizleme(kart ? null : bilet)
  const kartSorgu = useKartCikisOnizleme(kart?.istisnaId ?? null, kart?.plaka ?? '', [
    tam?.yikama_kurus ?? null,
    tam?.ticari_kurus ?? null,
    bilet.indirim_kurus,
  ])
  // Until the re-check lands, the row that opened the sheet. No row any more
  // (closed meanwhile, plate changed) = null: the exit is refused below.
  const kartSatir: KartCikisOnizleme | null = kart
    ? kartSorgu.data === undefined
      ? kart.onizleme
      : kartSorgu.data.length === 1 && kartSorgu.data[0]?.bilet_id === bilet.id
        ? (kartSorgu.data[0] ?? null)
        : null
    : null
  const onizleme = kart ? kartSatir?.ucret_kurus : canli.data
  const ucretYukleniyor = kart ? false : canli.isPending
  const ucretHatali = kart ? kartSorgu.isError : canli.isError
  const ucretYenile = kart ? kartSorgu.refetch : canli.refetch
  const { data: puan } = usePuanDurumu(bilet.plaka, Boolean(ayarlar?.puan_aktif))
  const aksiyon = useBiletAksiyonlari(tam, { onSilindi: onKapat })

  const kapat = useBiletKapat()
  const kartCikis = useKartCikis()
  const ucretsiz = useBiletUcretsizCikis()
  const cikisBekliyor = kapat.isPending || kartCikis.isPending
  const puanKullan = usePuanKullan()
  const puanGeriAl = usePuanGeriAl()

  // Chosen in the box, never preselected (owner, 2026-11-23).
  const [yontem, setYontem] = useState<OdemeYontemi | null>(null)
  const [hata, setHata] = useState<string | null>(null)
  const [puanModal, setPuanModal] = useState(false)
  const [puanGirdi, setPuanGirdi] = useState('')
  const [puanHata, setPuanHata] = useState<string | null>(null)
  const [degistirAcik, setDegistirAcik] = useState(false)
  const [override, setOverride] = useState<{ kurus: number; sebep: string } | null>(null)
  // The box in front of "Tahsil Et" / "Çıkışı Kaydet" (owner, 2026-11-14:
  // every critical action is confirmed) and in front of "puan geri al".
  const [tahsilOnay, setTahsilOnay] = useState(false)
  // "Sadece çıkış ver" has its own box: the money stays owed.
  const [sadeceOnay, setSadeceOnay] = useState(false)
  const [puanGeriOnay, setPuanGeriOnay] = useState(false)
  // 104 (owner 01.12): a refusal under the buttons is scrolled to, so the
  // operator sees why nothing happened.
  const hataRef = useRef<HTMLParagraphElement>(null)
  const [puanGeriHata, setPuanGeriHata] = useState<string | null>(null)
  // 054: the camera closed this ticket while it was on screen.
  const [kapandi, setKapandi] = useState(false)
  const yazici = useFisYazdirir()
  const [girisFisAcik, setGirisFisAcik] = useState(false)
  const { data: fisler = [] } = useFisBasimlari(bilet.id, yazici && !kart)
  // 122 (owner 05.12): "Tahsilat al" — the final fee paid now, the car stays.
  const [onTahsilAcik, setOnTahsilAcik] = useState(false)
  const [sonuc, setSonuc] = useState<{ tahsil: number; ucret: number; indirim: number } | null>(
    null,
  )
  const [odemesizBitti, setOdemesizBitti] = useState(false)
  // 104: the card's Çıkış also opened the new visit's ticket (GIRISTE_ACIK_BILET).
  const [yeniBilet, setYeniBilet] = useState<string | null>(null)
  // 065 (owner, 2026-11-15): free exit — a car that only asked the price, the
  // police… Reason + REQUIRED note in the form; the form only asks, the box
  // reads it back and sends it (owner, 2026-11-14). The form and box are
  // shared with the "Ödeme topla" box (066, UcretsizCikis.tsx).
  const [ucretsizAcik, setUcretsizAcik] = useState(false)
  const [ucretsizBitti, setUcretsizBitti] = useState<string | null>(null)

  const abonman = Boolean(bilet.abonman_id)
  const doldu = biletDoldu(bilet, dolanlar, istanbulGun) !== null // 139
  // 078: the tariff's wash price (null = no wash offered).
  const yikamaTarife = useYikamaUcreti()
  const ticariTarife = useTicariUcreti() // 093
  const brutKurus = override?.kurus ?? onizleme ?? 0
  const netKurus = Math.max(0, brutKurus - bilet.indirim_kurus)
  // 094: money already taken on the entry fiş (Peşin Ödeme / prepaid deal).
  // Only the rest is collected at the exit (bilet_kapat); nothing left = no method.
  const pesinKurus = tam?.pesin_kurus ?? 0
  const odenecekKurus = Math.max(0, netKurus - pesinKurus)
  const odemeGerekli = odenecekKurus > 0
  // The fee field starts from the current fee, so it must exist first. A
  // subscriber has no fee to change; an override already is the fee.
  const degistirHazir = abonman || override !== null || onizleme !== undefined

  const kurusPerPuan = useMemo(() => {
    if (!puan || puan.bakiye <= 0) return 0
    return Math.round(puan.karsiligi_kurus / puan.bakiye)
  }, [puan])

  const maxPuan = useMemo(() => {
    if (!puan || kurusPerPuan <= 0) return 0
    // 078: points pay the parking part only (puan_kullan's cap).
    const puanaAcik = puanaAcikKurus(netKurus, tam?.yikama_kurus ?? null)
    return Math.min(puan.bakiye, Math.floor(puanaAcik / kurusPerPuan))
  }, [puan, kurusPerPuan, netKurus, tam?.yikama_kurus])

  /**
   * "Tahsil Et" / "Çıkışı Kaydet" only ASKS; the money is taken from the box.
   * The checks run first, so the box never opens on something that would be
   * refused — and never before the fee is known: while it loads the button
   * reads "Çıkışı Kaydet" (no fee yet), and a box saying "free exit" for a
   * car that owes money is exactly the mistake the box is there to stop.
   */
  useEffect(() => {
    if (hata && !tahsilOnay && !sadeceOnay) hataRef.current?.scrollIntoView({ block: 'center', behavior: 'smooth' })
  }, [hata, tahsilOnay, sadeceOnay])

  function tahsilSor(sadece = false) {
    if (cikisBekliyor) return
    setHata(null)
    if (kart && !kartSatir) {
      setHata('Bu kayıttan çıkış artık verilemiyor. Sayfayı kapatıp kartı yeniden açın.')
      return
    }
    // 078: not skipped for an abonman any more — with a wash it owes money,
    // and the box must not say "ücretsiz" before the fee is known.
    if (override === null && onizleme === undefined) {
      // A failed lookup is asked again NOW: left to the 30-second refetch,
      // the car could not leave for half a minute.
      if (ucretHatali) {
        void ucretYenile()
        setHata('Ücret alınamadı, yeniden soruluyor. Bir saniye sonra tekrar dokunun.')
        return
      }
      setHata('Ücret henüz hesaplanmadı. Bir saniye bekleyip tekrar deneyin.')
      return
    }
    // 094: the full row says whether something was prepaid.
    if (!tam) {
      setHata('Bilet yükleniyor. Bir saniye bekleyip tekrar deneyin.')
      return
    }
    // 110 (owner 02.12): no over-time decision — the fee is the full tariff.
    if (sadece) {
      setSadeceOnay(true)
      return
    }
    // The method is chosen in the box, every time from nothing.
    setYontem(null)
    setTahsilOnay(true)
  }

  /** Gişe: bilet_kapat (now). Sheet: istisna_cikis (the card's time). */
  function cikisGonder(g: {
    odeme_yontemi: OdemeYontemi | null
    tahsil: boolean
    ucretsiz?: { sebep: UcretsizSebep; not: string } | null
  }) {
    const ortak = {
      odeme_yontemi: g.odeme_yontemi,
      ucret_override_kurus: g.ucretsiz ? null : (override?.kurus ?? null),
      sebep: g.ucretsiz ? null : (override?.sebep ?? null),
      tahsil: g.tahsil,
    }
    if (kart) {
      return kartCikis
        .mutateAsync({
          ...ortak,
          istisna_id: kart.istisnaId,
          bilet_id: bilet.id,
          plaka: kart.plaka,
          ucretsiz: g.ucretsiz ?? null,
        })
        .then((r) => {
          if (kartSatir) {
            setYeniBilet(yeniBiletNotu(r.yeni_bilet_id, formatPlaka(bilet.plaka), kartSatir.cikis_at, formatGunSaat))
          }
          return r
        })
    }
    return kapat.mutateAsync({ ...ortak, bilet_id: bilet.id })
  }

  async function tahsilEt() {
    if (cikisBekliyor) return
    setHata(null)
    if (odemeGerekli && !yontem) {
      setHata('Ödeme yöntemi seçin.')
      return
    }
    try {
      const r = await cikisGonder({
        // Null with nothing to pay: the server refuses a method there rather
        // than ignoring it.
        odeme_yontemi: odemeGerekli ? yontem : null,
        tahsil: true,
      })
      setTahsilOnay(false)
      // The RECEIPT shows what the server actually charged, not the preview.
      setSonuc({ tahsil: r.tahsil_kurus, ucret: r.ucret_kurus, indirim: r.indirim_kurus })
    } catch (err) {
      const metin = rpcErrorText(
        err,
        'Tahsilat kaydedilemedi. Tekrar deneyin — tahsilat otomatik tekrarlanmaz.',
      )
      if (zatenKapandi(metin)) {
        // 054: the camera saw the car leave and closed the ticket unpaid
        // while this screen was open. Nothing was charged here; the money is
        // taken on the ticket's own page, so offer the way there.
        setTahsilOnay(false)
        setKapandi(true)
        // The same server message covers a colleague's exit and a cancel,
        // so the text names no cause; the ticket's page shows what is left.
        setHata('Bu bilet az önce kapandı ya da iptal edildi. Borç kaldıysa biletin sayfasından toplayın.')
        return
      }
      setHata(metin)
    }
  }

  /** "Ücretsiz çıkış" only ASKS: the shared box sends it through here. */
  async function ucretsizGonder(g: UcretsizGonderim) {
    try {
      // Sheet: the unpaid exit at the card's time and the free exit in one
      // call (100), so neither is left half done.
      if (kart) await cikisGonder({ odeme_yontemi: null, tahsil: false, ucretsiz: g })
      else await ucretsiz.mutateAsync({ bilet_id: bilet.id, sebep: g.sebep, not: g.not })
    } catch (err) {
      const metin = rpcErrorText(err, 'Ücretsiz çıkış kaydedilemedi. Tekrar deneyin.')
      if (zatenKapandi(metin)) {
        // Closed by the camera or a colleague meanwhile — as in tahsilEt.
        setUcretsizAcik(false)
        setKapandi(true)
        setHata('Bu bilet az önce kapandı ya da iptal edildi. Borç kaldıysa biletin sayfasından toplayın.')
        return
      }
      throw new Error(metin)
    }
    setUcretsizAcik(false)
    setUcretsizBitti(ucretsizEtiket(g.sebep) ?? 'Diğer')
  }

  /** "Sadece çıkış ver": the car leaves, the fee stays owed (027). */
  async function sadeceCikisVer() {
    if (cikisBekliyor) return
    setHata(null)
    try {
      const r = await cikisGonder({ odeme_yontemi: null, tahsil: false })
      setSadeceOnay(false)
      setOdemesizBitti(true)
      setSonuc({ tahsil: r.tahsil_kurus, ucret: r.ucret_kurus, indirim: r.indirim_kurus })
    } catch (err) {
      const metin = rpcErrorText(err, 'Çıkış kaydedilemedi. Tekrar deneyin.')
      if (zatenKapandi(metin)) {
        setSadeceOnay(false)
        setKapandi(true)
        setHata('Bu bilet az önce kapandı ya da iptal edildi. Borç kaldıysa biletin sayfasından toplayın.')
        return
      }
      setHata(metin)
    }
  }

  if (ucretsizBitti !== null) {
    return (
      <Fis
        plaka={bilet.plaka}
        sonuc={{ tahsil: 0, ucret: 0, indirim: 0 }}
        ucretsiz={ucretsizBitti}
        biletId={bilet.id}
        gomulu={Boolean(kart)}
        yeniBilet={yeniBilet}
        onTamam={onKapat}
      />
    )
  }

  if (sonuc) {
    return (
      <Fis
        plaka={bilet.plaka}
        sonuc={sonuc}
        odemesiz={odemesizBitti}
        biletId={bilet.id}
        gomulu={Boolean(kart)}
        yeniBilet={yeniBilet}
        onTamam={onKapat}
      />
    )
  }

  const kartUyari = kartSatir
    ? kartCikisUyarisi(kartSatir, {
        saat: formatSaat,
        tam: formatTam,
        gunSaat: formatGunSaat,
        gun: (iso) => istanbulGun(new Date(iso)),
        tl: (k) => formatTL(k),
        sure: (g, c) => sureMetni(g, c),
      })
    : null

  // 122: not once Tahsilat al was taken — the fiş would undo it (the server refuses).
  const girisFisi = yazici && !kapandi && !kart && !tam?.on_tahsil

  // The bar's second row (owner 26.12, "A"): what is not the usual "collect and
  // let out". Each opens its own box, so a stray tap changes nothing.
  const altEylemler: Eylem[] = []
  // 122 (owner 05.12): the customer pays the final fee now and the car stays
  // inside. A plain, unpaid ticket only.
  if (tam && !kart && !kapandi && override === null && onTahsilOlur(tam)) {
    altEylemler.push({
      ad: 'Tahsilat al',
      simge: <IconKasa size={20} />,
      kapali: cikisBekliyor,
      onBas: () => {
        setHata(null)
        setOnTahsilAcik(true)
      },
    })
  }
  // Only when there is money owed (078: an abonman's wash too).
  if (odemeGerekli) {
    const kapali = cikisBekliyor || ucretsiz.isPending || kapandi || (kart !== null && !kartSatir)
    // The car goes with the fee owed (027; removed 2026-11-23, back by the owner 30.11).
    altEylemler.push({ ad: 'Sadece çıkış', simge: <IconAraba size={20} />, kapali, onBas: () => tahsilSor(true) })
    // Waived with a reason (065). 094: a prepaid fee cannot be waived
    // (bilet_kapat / the guard refuse it).
    if (!pesinKurus) {
      altEylemler.push({
        ad: 'Ücretsiz',
        simge: <IconEtiket size={20} />,
        kapali,
        onBas: () => {
          setHata(null)
          // Points first: a fee lowered by points is not "free",
          // and the customer gets the points back (server says so too).
          if (bilet.indirim_kurus > 0) {
            setHata('Önce kullanılan puanı geri alın.')
            return
          }
          setUcretsizAcik(true)
        },
      })
    }
  }

  return (
    <div className={kart ? 'flex flex-col' : 'flex min-h-dvh flex-col md:min-h-0'}>
      {/* onBack, not `back`: this is a sub-view of the same route, so
          navigate(-1) would leave Çıkış entirely instead of returning to the
          search list. The sheet has its own title and close. */}
      {!kart && <ScreenHeader title="Tahsilat" onBack={onKapat} />}

      <div className={kart ? 'space-y-4' : 'flex-1 space-y-4 px-5'}>
        {/* 100: the one thing the sheet adds — the exit is recorded at the
            card's time, not now, and this is what that costs. */}
        {kart && (
          <div role="status" className="rounded-card bg-warn-soft px-4 py-3 text-warn">
            {kartUyari ? (
              <>
                <p className="text-body font-semibold tnum">{kartUyari.baslik}</p>
                <p className="mt-0.5 text-label">Çözülmemiş kayıttaki saat.</p>
                <p className="mt-2 text-body font-medium tnum">{kartUyari.aralik}</p>
                <p className="text-body tnum">
                  {kartUyari.sure} · <strong className="font-semibold">{kartUyari.ucret}</strong>
                </p>
              </>
            ) : (
              <p className="text-body font-medium">
                Bu kayıttan çıkış artık verilemiyor. Sayfayı kapatıp kartı yeniden açın.
              </p>
            )}
          </div>
        )}

        {tam && <BiletFoto bilet={tam} />}

        <PlakaBasligi plaka={bilet.plaka} durum="ACIK" />

        {/* 050: shown to everyone at the till — the car may still pay and
            leave, which drops the request (the server clears it). */}
        {bilet.iptal_talebi && <IptalTalebiNotu sebep={tam?.iptal_talebi_sebep} />}

        {/* ---- the one thing at full contrast -------------------------- */}
        {/* The amount being collected is the single most important number in
            the whole app, so it gets the one branded surface. Everything on
            this panel is either the fee or an explanation of the fee. */}
        <BrandPanel className={girisFisi ? 'mb-0 rounded-b-none text-center' : 'text-center'}>
          <div className="no-select">
            {ucretYukleniyor && !override ? (
              <div className="py-3">
                <Spinner label="Ücret hesaplanıyor" görünürEtiket tone="inherit" />
              </div>
            ) : (
              <p className="text-hero font-semibold tnum">
                {formatTutar(odenecekKurus)}
                <span className="ml-1 text-title font-medium text-on-brand-soft">₺</span>
              </p>
            )}
          </div>

          {/* The stay, then when it started. No labels — a duration looks like
              a duration and an entry time looks like an entry time. */}
          <p className="mt-1 text-body font-medium text-on-brand-soft tnum">
            {sureMetni(bilet.giris_at, kartSatir?.cikis_at)} · {formatGoreceli(bilet.giris_at)}
          </p>

          {abonman && (
            <p
              className={`mt-3 rounded-field px-3 py-2 text-body ${
                doldu ? 'bg-warn-soft text-warn' : 'bg-success-soft text-success'
              }`}
            >
              {abonmanCikisMetni(doldu, Boolean(tam?.yikama_kurus))}
            </p>
          )}
          {/* 097: a guest's fixed price, however long the stay (02.12:
              yellow Misafir, red Sabit ücretli). */}
          {tam && tam.misafir_kurus != null && (
            <p
              className={`mt-3 rounded-field px-3 py-2 text-body tnum ${
                tam.misafir_kurus === 0 ? 'bg-sari-soft text-sari' : 'bg-danger-soft text-danger'
              }`}
            >
              {tam.misafir_kurus === 0
                ? tam.yikama_kurus
                  ? 'Misafir — otopark ücretsiz, oto yıkama alınır'
                  : 'Misafir — ücretsiz çıkış'
                : `Sabit ücretli — ${formatTL(tam.misafir_kurus)}`}
            </p>
          )}

          {/* 094: prepaid on the entry fiş; the amount above is what is left.
              122: "Tahsilat alındı" when it came from Tahsilat al. */}
          {tam?.pesin_kurus ? (
            <p className="mt-3 rounded-field bg-success-soft px-3 py-2 text-body text-success tnum">
              {pesinEtiketi(tam)} · {tam.pesin_yontem ? `${ODEME_ETIKET[tam.pesin_yontem]} · ` : ''}
              {formatTL(tam.pesin_kurus)}
              {odenecekKurus > 0 ? ` · Toplam ${formatTL(netKurus)}` : ''}
            </p>
          ) : null}

          {/* on-brand-soft, not text-accent: indigo on the indigo panel would
              be all but unreadable. */}
          {bilet.indirim_kurus > 0 && (
            <p className="mt-3 flex items-center justify-center gap-2 text-label text-on-brand-soft">
              {bilet.puan_kullanilan} puan kullanıldı · −{formatTL(bilet.indirim_kurus)}
              <button
                type="button"
                onClick={() => {
                  setPuanGeriHata(null)
                  setPuanGeriOnay(true)
                }}
                className="min-h-[44px] font-medium text-on-brand underline"
              >
                geri al
              </button>
            </p>
          )}

          {override && (
            <p className="mt-3 rounded-field bg-warn-soft px-3 py-2 text-label text-warn">
              Ücret elle değiştirildi ({formatTL(onizleme ?? 0)} → {formatTL(override.kurus)}).
              Çıkışta uygulanır{yonetici ? '.' : ', Yönetici bilgilendirilir.'}
            </p>
          )}
        </BrandPanel>

        {/* 088: the entry fiş for a car already inside — Gişe marks camera
            entries that still have none ("Fiş"). Personel only (the P2). */}
        {girisFisi && (
          <FisKoparma son={sonBasim(fisler, 'GIRIS', formatSaat)} onClick={() => setGirisFisAcik(true)} />
        )}

        {/* 119 (owner 05.12): what was changed / waits, under the price. */}
        {yonetici && tam && <DegisimKutusu bilet={tam} />}

        {/* 112: an elle fee is the whole fee, with Kaldır. */}
        {tam && !kapandi && <UcretIstegi bilet={tam} />}

        {/* 109 (owner 02.12): right under the amount. Not on a card's exit. */}
        {tam && !kapandi && !kart && <MisafirIstegi bilet={tam} yonetici={yonetici} />}

        {/* 078: the same Hizmetler card as the ticket detail, right under the
            amount — the last chance to add a wash before the money is taken. */}
        {/* 122: not once Tahsilat al was taken (Çıkışı düzelt after the exit). */}
        {tam && !kapandi && hizmetDegisir(tam) && (!tam.abonman_id || yikamaTarife !== null || tam.yikama_kurus) ? (
          <HizmetlerKarti
            bilet={tam}
            toplamKurus={onizleme}
            tarifeKurus={yikamaTarife}
            ticariTarifeKurus={ticariTarife}
            // A hand-set fee was for the old total; switching the wash must
            // not leave it in place (it would drop or double the wash).
            onDegisti={() => {
              setOverride(null)
              // 082: the "decide first" message is answered once a decision lands.
              setHata(null)
            }}
          />
        ) : null}

        {/* ---- points ------------------------------------------------- */}
        {/* 094: no points on a prepaid ticket (the server refuses them too). */}
        {!abonman && !pesinKurus && puan?.hesap_var && bilet.indirim_kurus === 0 && maxPuan > 0 && (
          <button
            type="button"
            onClick={() => {
              setPuanGirdi(String(maxPuan))
              setPuanHata(null)
              setPuanModal(true)
            }}
            className="flex w-full items-center justify-between rounded-card bg-accent-soft px-4 py-3.5 text-left"
          >
            <span className="text-body text-accent">
              <strong className="font-semibold">{puan.hesap_adi}</strong> · {puan.bakiye} puan
            </span>
            <span className="text-body font-medium text-accent">Kullan</span>
          </button>
        )}

        {/* ---- the ticket: facts │ müşteri ----------------------------- */}
        {tam ? (
          <BiletDetayKarti bilet={tam} />
        ) : (
          <Card>
            <ListeDurumu
              pending={tamSorgu.isPending}
              error={tamSorgu.error}
              onRetry={() => void tamSorgu.refetch()}
              // The ticket exists — we are collecting on it — so the empty
              // branch is unreachable and carries no state.
              empty={false}
              bos={null}
            >
              {null}
            </ListeDurumu>
          </Card>
        )}

        {yazici && !kart && (
          <FisSayfasi biletId={bilet.id} tur="GIRIS" open={girisFisAcik} onOpenChange={setGirisFisAcik} />
        )}

        {/* Every correction behind ONE button, after everything it corrects. */}
        <Button
          variant="soft"
          block
          disabled={!degistirHazir}
          onClick={() => setDegistirAcik(true)}
        >
          <IconKalem size={18} />
          Değiştir
        </Button>

        {/* Both undo paths last, below a divider and well clear of "Tahsil
            Et". Yönetici only, exactly as before: this is a layout change, not
            an RBAC one. Sil is the quiet one: İptal reverses the money and
            keeps the history, deleting takes the record away. */}
        {yonetici && tam && !kart && (
          <div className="space-y-3 border-t border-divider pt-4">
            <IptalButonu onClick={aksiyon.iptalAc} />
            {aksiyon.silinebilir && (
              <button
                type="button"
                onClick={aksiyon.silAc}
                className="flex min-h-[44px] w-full items-center justify-center gap-2 text-label font-medium text-faint"
              >
                <IconCop size={16} />
                Bileti sil
              </button>
            )}
          </div>
        )}

        {/* Not while the dialog is open: it shows the same message next to
            the button that failed, and a second copy behind the overlay is
            one the operator cannot read anyway. */}
        {hata && !tahsilOnay && !sadeceOnay && (
          <p ref={hataRef} role="alert" className="rounded-card bg-danger-soft px-4 py-3 text-body text-danger">
            {hata}
          </p>
        )}
        {kapandi && (
          <Button block size="lg" onClick={() => navigate(`/gise/bilet/${bilet.id}`)}>
            Bileti aç
          </Button>
        )}
      </div>

      <AltCubuk gomulu={Boolean(kart)}>
        <div className="w-full space-y-2">
          <Button
            size="lg"
            block
            loading={cikisBekliyor && !sadeceOnay}
            disabled={kapandi || (kart !== null && !kartSatir)}
            onClick={() => tahsilSor()}
          >
            {/* Owner 05.12: an icon on each of the bar's buttons. */}
            {!(cikisBekliyor && !sadeceOnay) && <IconCikis size={22} />}
            {odemeGerekli
              ? `${formatTL(odenecekKurus)} Tahsil Et ve Çıkış Ver`
              : pesinKurus
                ? 'Çıkış Ver'
                : 'Çıkışı Kaydet'}
          </Button>
          <EylemSirasi eylemler={altEylemler} />
        </div>
      </AltCubuk>

      {/* "Sadece çıkış ver": said once more — the car leaves and the money
          stays owed, collected later on the ticket's page (Ödeme topla). */}
      <ConfirmDialog
        open={sadeceOnay}
        onOpenChange={setSadeceOnay}
        title="Ödemesiz çıkış verilsin mi?"
        description={
          <>
            <span className="block text-title font-semibold tracking-wide text-ink tnum">
              {formatPlaka(bilet.plaka)}
            </span>
            <span className="mt-1 block">
              <strong className="font-semibold text-ink tnum">{formatTL(odenecekKurus)}</strong> borç kalır.
            </span>
            {kartSatir && <span className="mt-1 block tnum">Çıkış: {formatGunSaat(kartSatir.cikis_at)}</span>}
          </>
        }
        confirmLabel="Çıkış ver"
        loading={cikisBekliyor}
        error={hata}
        onConfirm={() => void sadeceCikisVer()}
      />

      {/* The money, said once more before it is taken: a closed, collected
          ticket cannot be edited afterwards — only cancelled. Stays open on a
          refusal so the server's reason is read beside the button. The
          payment method is chosen HERE (owner, 2026-11-23), from nothing:
          the confirm stays disabled until one is tapped. */}
      <ConfirmDialog
        open={tahsilOnay}
        onOpenChange={setTahsilOnay}
        title={odemeGerekli ? 'Tahsilat onaylansın mı?' : 'Çıkış kaydedilsin mi?'}
        description={
          <>
            <span className="block text-title font-semibold tracking-wide text-ink tnum">
              {formatPlaka(bilet.plaka)}
            </span>
            {odemeGerekli ? (
              <>
                <span className="mt-1 block">
                  <strong className="font-semibold text-ink tnum">{formatTL(odenecekKurus)}</strong>
                  {yontem ? ` · ${ODEME_ETIKET[yontem]}` : ''} — tahsil edilip çıkış verilecek.
                </span>
                {pesinKurus > 0 && (
                  <span className="mt-1 block tnum">Peşin ödenen {formatTL(pesinKurus)} düşüldü.</span>
                )}
                {override && (
                  <span className="mt-1 block text-warn">Ücret elle değiştirildi.</span>
                )}
                <span className="mt-1 block">Tahsilat sonradan değiştirilemez.</span>
                {kartSatir && <span className="mt-1 block tnum">Çıkış: {formatGunSaat(kartSatir.cikis_at)}</span>}
              </>
            ) : (
              <span className="mt-1 block">
                {abonman
                  ? `${abonmanCikisMetni(doldu, false)}.`
                  : tam?.misafir_kurus === 0
                    ? 'Misafir — ücretsiz çıkış.'
                    : pesinKurus
                    ? `${tam ? pesinEtiketi(tam) : 'Peşin ödendi'} (${formatTL(pesinKurus)}) — çıkış verilecek.`
                    : 'Ödenecek ücret yok — çıkış verilecek.'}
              </span>
            )}
          </>
        }
        confirmLabel={odemeGerekli ? `${formatTL(odenecekKurus)} Tahsil Et` : pesinKurus ? 'Çıkış Ver' : 'Çıkışı Kaydet'}
        loading={cikisBekliyor}
        error={hata}
        confirmDisabled={odemeGerekli && !yontem}
        onConfirm={() => void tahsilEt()}
      >
        {odemeGerekli && <YontemSecici value={yontem} onChange={setYontem} />}
      </ConfirmDialog>

      {onTahsilAcik && tam && <OnTahsilPenceresi bilet={tam} onKapat={() => setOnTahsilAcik(false)} />}

      {/* ---- free exit (065; form + box shared with 066) ------------- */}
      {ucretsizAcik && (
        <UcretsizCikisPencereleri
          plaka={bilet.plaka}
          tutarKurus={onizleme ?? brutKurus}
          yonetici={yonetici}
          onKapat={() => setUcretsizAcik(false)}
          onGonder={ucretsizGonder}
        />
      )}

      {/* Undoing the points is a money change too (the fee goes back up). */}
      <ConfirmDialog
        open={puanGeriOnay}
        onOpenChange={setPuanGeriOnay}
        title="Puan geri alınsın mı?"
        description={`${bilet.puan_kullanilan} puan hesaba geri döner; ${formatTL(
          bilet.indirim_kurus,
        )} indirim kalkar.`}
        confirmLabel="Geri al"
        loading={puanGeriAl.isPending}
        error={puanGeriHata}
        onConfirm={() => {
          if (puanGeriAl.isPending) return
          setPuanGeriHata(null)
          puanGeriAl
            .mutateAsync(bilet.id)
            .then(() => setPuanGeriOnay(false))
            .catch((e) => setPuanGeriHata(rpcErrorText(e, 'Puan geri alınamadı.')))
        }}
      />

      {/* ---- points modal --------------------------------------------- */}
      <FormModal
        open={puanModal}
        onOpenChange={setPuanModal}
        title="Puan kullan"
        submitLabel="Uygula"
        loading={puanKullan.isPending}
        error={puanHata}
        onSubmit={() => {
          const adet = Number(puanGirdi)
          if (!adet || adet <= 0) {
            setPuanHata('Geçerli bir puan girin.')
            return
          }
          void puanKullan
            .mutateAsync({ bilet_id: bilet.id, puan: adet })
            .then(() => setPuanModal(false))
            .catch((e) => setPuanHata(rpcErrorText(e, 'Puan kullanılamadı.')))
        }}
      >
        <Input
          label="Kullanılacak puan"
          value={puanGirdi}
          onChange={(e) => setPuanGirdi(digitsOnly(e.target.value, 6))}
          inputMode="numeric"
          hint={`En fazla ${maxPuan} puan · 1 puan = ${formatTL(kurusPerPuan)}`}
        />
      </FormModal>

      {/* ---- plate / entry time / fee --------------------------------- */}
      {/* The fee is a LOCAL override, applied by bilet_kapat at exit (reason
          checked and the Yönetici notified there) — the same mechanism the old
          "Ücreti elle değiştir" link used, folded into this one form. It starts
          from the GROSS fee (override ?? computed): the old link pre-filled
          the net (after points) and saved it as gross, which charged the
          discount twice on a ticket with points. */}
      <BiletDegistirModal
        open={degistirAcik}
        onOpenChange={setDegistirAcik}
        bilet={bilet}
        ucret={
          abonman
            ? null
            : {
                kurus: override?.kurus ?? onizleme ?? 0,
                hesaplanan: onizleme ?? 0,
                onUygula: (kurus, sebep) => setOverride({ kurus, sebep }),
              }
        }
      />

      {aksiyon.dialoglar}
    </div>
  )
}

/* ============================================================== receipt === */

/**
 * The collect buttons' bar: the floating bar on the Gişe; inside the card's
 * sheet (100) a bar stuck to the sheet's own bottom (the floating bar sits
 * above the tab bar, which the sheet covers).
 */
function AltCubuk({ gomulu, children }: { gomulu: boolean; children: ReactNode }) {
  if (!gomulu) return <FloatingBar yuzey>{children}</FloatingBar>
  // The sheet's scroll box has a bottom padding (AltSayfa); the bar reaches
  // past it to the sheet's edge, solid, so nothing shows beneath it.
  return (
    <div className="sticky -bottom-[calc(20px+env(safe-area-inset-bottom))] z-10 -mx-5 mt-6 -mb-[calc(20px+env(safe-area-inset-bottom))] border-t border-divider bg-surface px-5 pt-3 pb-[calc(20px+env(safe-area-inset-bottom))]">
      {children}
    </div>
  )
}

interface Eylem {
  ad: string
  simge: ReactNode
  kapali: boolean
  onBas: () => void
}

/** Up to three separate boxes, icon above the word (owner 26.12, "A"); the terminal has the same. */
function EylemSirasi({ eylemler }: { eylemler: Eylem[] }) {
  if (eylemler.length === 0) return null
  return (
    <div className="flex gap-2">
      {eylemler.map((e) => (
        <button
          key={e.ad}
          type="button"
          disabled={e.kapali}
          onClick={e.onBas}
          className="flex min-h-[54px] min-w-0 flex-1 flex-col items-center justify-center gap-[3px] rounded-field border border-border bg-surface text-[14px] leading-[18px] font-semibold whitespace-nowrap text-ink transition-[filter,opacity,transform] duration-100 active:scale-[0.98] active:brightness-95 disabled:opacity-45 disabled:active:scale-100"
        >
          <span className="text-accent">{e.simge}</span>
          {e.ad}
        </button>
      ))}
    </div>
  )
}

function Fis({
  plaka,
  sonuc,
  ucretsiz = null,
  odemesiz = false,
  gomulu = false,
  biletId,
  yeniBilet = null,
  onTamam,
}: {
  plaka: string
  /** 104: "Yeni bilet açıldı: …" after a GIRISTE_ACIK_BILET card's Çıkış. */
  yeniBilet?: string | null
  /** "Sadece çıkış ver": nothing (or only the prepaid part) was taken. */
  odemesiz?: boolean
  /** Inside the card's sheet (100): no full-screen height. */
  gomulu?: boolean
  /** 088: the exit fiş is offered here, for Personel (the P2). */
  biletId: string
  sonuc: { tahsil: number; ucret: number; indirim: number }
  /** 065: the free exit's reason label — the receipt says so, not "₺0 taken". */
  ucretsiz?: string | null
  onTamam: () => void
}) {
  const yazici = useFisYazdirir()
  const [fisAcik, setFisAcik] = useState(false)
  // The receipt is what was taken; a free exit or an unpaid one says so.
  const borc = Math.max(0, sonuc.ucret - sonuc.indirim - sonuc.tahsil)
  return (
    <div
      className={
        gomulu
          ? 'flex flex-col items-center justify-center py-8 text-center'
          : 'flex min-h-dvh flex-col items-center justify-center px-6 text-center'
      }
    >
      <div className="mb-5 flex size-16 items-center justify-center rounded-chip bg-success-soft text-success">
        <IconTik size={34} />
      </div>

      <p className="text-lead font-medium tracking-wide text-soft tnum">{formatPlaka(plaka)}</p>

      <p className="mt-2 text-hero font-semibold text-ink tnum">
        {formatTutar(sonuc.tahsil)}
        <span className="ml-1 text-title font-medium text-faint">₺</span>
      </p>
      <p className="mt-1 text-label text-faint">
        {ucretsiz !== null
          ? `ücretsiz çıkış — ${ucretsiz}`
          : odemesiz
            ? `ödemesiz çıkış · ${formatTL(borc)} borç kaldı`
            : 'tahsil edildi'}
      </p>

      {sonuc.indirim > 0 && (
        <p className="mt-3 text-label text-faint">
          {formatTL(sonuc.ucret)} ücret · −{formatTL(sonuc.indirim)} puan indirimi
        </p>
      )}

      {yeniBilet && (
        <p role="status" className="mt-4 rounded-field bg-accent-soft px-3 py-2 text-body font-medium text-accent tnum">
          {yeniBilet}
        </p>
      )}

      <div className={`${gomulu ? '' : 'safe-bottom '}mt-10 w-full max-w-[360px] space-y-3`}>
        {/* 088 (owner 28.11): staff usually hand the exit fiş over before the
            customer walks to the car — so it is offered right here. */}
        {/* Not after an unpaid exit: the server prints no exit fiş while money is owed. */}
        {yazici && !odemesiz && (
          <Button size="lg" variant="secondary" block onClick={() => setFisAcik(true)}>
            <IconFis size={20} />
            Çıkış fişi yazdır
          </Button>
        )}
        <Button size="lg" block onClick={onTamam}>
          Tamam
        </Button>
      </div>
      {yazici && <FisSayfasi biletId={biletId} tur="CIKIS" open={fisAcik} onOpenChange={setFisAcik} />}
    </div>
  )
}

/* ========================================================== lost ticket === */

function KayipBiletBolumu() {
  const [acik, setAcik] = useState(false)
  const [plaka, setPlaka] = useState('')
  const [yontem, setYontem] = useState<OdemeYontemi | null>('NAKIT')
  const [hata, setHata] = useState<string | null>(null)
  const islemIdRef = useRef<string>(crypto.randomUUID())
  const kayip = useKayipBilet()

  return (
    <>
      <div className="safe-bottom px-5 pt-6">
        <button
          type="button"
          onClick={() => {
            setPlaka('')
            setHata(null)
            islemIdRef.current = crypto.randomUUID()
            setAcik(true)
          }}
          className="min-h-[44px] w-full text-label text-faint underline"
        >
          Kaydı olmayan araç — kayıp bilet ücreti al
        </button>
      </div>

      <ConfirmDialog
        open={acik}
        onOpenChange={setAcik}
        title="Kayıp bilet"
        description="Girişi kaydedilmemiş bir araç için tarifedeki kayıp bilet ücreti tahsil edilir."
        confirmLabel="Tahsil Et"
        loading={kayip.isPending}
        error={hata}
        onConfirm={() => {
          setHata(null)
          if (!plaka.trim()) {
            setHata('Plaka girin.')
            return
          }
          if (!yontem) {
            setHata('Ödeme yöntemi seçin.')
            return
          }
          void kayip
            .mutateAsync({
              plaka,
              odeme_yontemi: yontem,
              islem_id: islemIdRef.current,
            })
            .then(() => setAcik(false))
            .catch((e) => setHata(rpcErrorText(e, 'Kayıp bilet tahsil edilemedi.')))
        }}
      >
        <div className="space-y-4">
          <PlakaInput value={plaka} onChange={setPlaka} />
          <YontemSecici value={yontem} onChange={setYontem} />
        </div>
      </ConfirmDialog>
    </>
  )
}
