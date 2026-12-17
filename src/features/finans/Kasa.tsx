import { useMemo, useState } from 'react'
import {
  Card,
  EmptyState,
  Input,
  ListeDurumu,
  ScreenHeader,
  SegmentedControl,
  Select,
} from '../../components/ui/primitives'
import { FormModal } from '../../components/ui/FormModal'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { YontemSecici } from '../../components/ui/YontemSecici'
import {
  DonemSecici,
  IstatKutu,
  useDonem,
  FINANS_DONEMLERI,
  FINANS_SECENEKLERI,
} from '../yonetim/components'
import {
  useDonemAralik,
  useKasaEkle,
  useKasaHareketleri,
  useKasaSil,
  useKasaTekrarDurdur,
  useKasaTekrarEkle,
  useKasaTekrarKurallari,
  useOnayliTahsilatlar,
} from './api'
import { formatTL, parseTLToKurus } from '../../lib/money'
import { ayAraligi, ayEkle, formatAy, formatTarih, istanbulAy, istanbulGun } from '../../lib/dates'
import { rpcErrorText } from '../../lib/errors'
import { adCoz, kaydedenSatiri, tahsilatKisileri } from '../../lib/kimYapti'
import {
  defter,
  kasaSatiri,
  tekrarGunu,
  yeniOnce,
  type DefterAraclari,
  type KasaSatiri,
} from './kasaDefteri'
import { KasaDefterListesi } from './KasaSatirKarti'
import { useAdlar } from '../yonetim/api'
import { useOnayAcik } from '../gise/api'
import { IconArti, IconKasa } from '../../components/ui/icons'
import {
  ODEME_ETIKET,
  type KasaTur,
  type OdemeYontemi,
} from '../../lib/types'

/**
 * The picker's floor. Nothing was recorded before the system went live, so an
 * empty month before it is a question nobody has.
 */
const AY_TABAN = '2026-09'

/**
 * How far ahead to plan. Twelve answers "what is coming" without turning the
 * picker into a scroll, and a recurring rule repeats monthly anyway — the
 * thirteenth month tells you nothing the first did not.
 */
const AY_ILERI = 12

/** Collections + kasa entries, one list: shared with Finans (kasaDefteri). */
const ARACLAR: DefterAraclari = { adCoz, kaydedenSatiri, tahsilatKisileri, istanbulGun }

/** Expenses and non-ticket income. Yönetici only — Personel never see this. */
export default function Kasa() {
  // Tümü, like Finans: this IS the list of işlemler, and opening it on a
  // 30-day window hides older rows behind a filter nobody was told about.
  // Owner 10.12: the same period as Finans, so "Tümünü gör" opens on what
  // its last five came from.
  const { donem, ozel, secim } = useDonem('TUMU', 'finans', FINANS_DONEMLERI)
  const adlar = useAdlar()
  const onayAcik = useOnayAcik() // 127
  /** '' = one-off. Otherwise the day of the month, 1-28. */
  const [tekrarGun, setTekrarGun] = useState('')
  const { bas, bit, hazir, ilkGunHatasi } = useDonemAralik(donem, ozel)
  const {
    data: liste = [],
    isPending,
    error,
    refetch,
  } = useKasaHareketleri(bas, bit, hazir)

  // Approved barrier money, shown in the same ledger. NOT written into
  // kasa_hareketleri on approval: that would be a second copy of money that
  // already exists in `tahsilatlar`, and two ledgers for one lira is how they
  // drift apart. The till is a VIEW over both tables.
  const { data: tahsilatlar = [] } = useOnayliTahsilatlar(bas, bit, hazir)

  const ekle = useKasaEkle()
  const sil = useKasaSil()
  const tekrarEkle = useKasaTekrarEkle()
  const tekrarDurdur = useKasaTekrarDurdur()
  const { data: kurallar = [] } = useKasaTekrarKurallari()

  const [acik, setAcik] = useState(false)
  const [duzenliSuzgec, setDuzenliSuzgec] = useState(false)
  const [tur, setTur] = useState<KasaTur>('GIDER')
  const [tutar, setTutar] = useState('')
  const [aciklama, setAciklama] = useState('')
  const [kategori, setKategori] = useState('')
  const [yontem, setYontem] = useState<OdemeYontemi | null>('NAKIT')
  const [hata, setHata] = useState<string | null>(null)
  const [silinecek, setSilinecek] = useState<string | null>(null)
  // "Durdur" on a recurring rule only asks (owner, 2026-11-14).
  const [durdurulacak, setDurdurulacak] = useState<(typeof kurallar)[number] | null>(null)
  const [durdurHata, setDurdurHata] = useState<string | null>(null)

  /**
   * The two sources as one list, newest first.
   *
   * `kasaId` is what separates them: only a hand-made entry can be deleted,
   * because a collection is undone by cancelling its ticket, not by removing a
   * line from the till.
   */
  const satirlar = useMemo<KasaSatiri[]>(
    () => defter(liste, tahsilatlar, adlar, ARACLAR),
    [liste, tahsilatlar, adlar],
  )

  /**
   * The filter offers itself only where the concept exists at all — an
   * always-empty chip teaches the operator to stop reading the row, the same
   * reason the rules card and the chart below are conditional.
   *
   * Both halves are needed: `kurallar` holds only ACTIVE rules, so a business
   * that stopped all of them would lose the filter while its history still
   * carries rule-written rows; and a brand-new rule can exist before its first
   * row falls inside the selected period.
   */
  const duzenliVar = kurallar.length > 0 || satirlar.some((r) => r.duzenli)

  /**
   * `&& duzenliVar` is not belt-and-braces: without it, turning the filter on
   * and then switching to a period with no recurring rows would hide the chip
   * while it was still filtering — an empty list with nothing on screen to
   * switch off. Deriving it here rather than resetting in an effect means that
   * state simply cannot exist.
   */
  /**
   * The Düzenli view is scoped by MONTH, not by the period chips above.
   *
   * It has to be: a future month has no rows at all, so no period range could
   * ever reach it. The subtotal line names the month for exactly that reason —
   * the summary card keeps reporting the period, and two scopes on one screen
   * must each say which one they are.
   */
  const ayModu = duzenliSuzgec && duzenliVar
  const [ay, setAy] = useState(istanbulAy)

  const aylar = useMemo(() => {
    const son = ayEkle(AY_ILERI)
    const out: string[] = []
    let a = AY_TABAN
    // Bounded loop, not `while (a <= son)`: a mistyped constant must not hang
    // the screen it is supposed to draw.
    for (let i = 0; i < 240 && a <= son; i += 1) {
      out.push(a)
      a = ayEkle(1, a)
    }
    return out
  }, [])

  const ayAralik = useMemo(() => ayAraligi(ay), [ay])
  const ayKasa = useKasaHareketleri(ayAralik.bas, ayAralik.bit, ayModu)

  /**
   * What a rule WILL write, for days that have not arrived yet.
   *
   * Two rules keep this from becoming fiction:
   *   • `gun > bugün` — a date that has passed either has a row or genuinely
   *     did not happen. Projecting one would put money on screen that nobody
   *     spent, in the ledger whose whole job is to be trustworthy.
   *   • `gun >= next_run` — the rule's own schedule decides. A rule created
   *     after this month's day has `next_run` in a later month and must not
   *     appear here at all.
   * Plus the same dedupe the cron uses, so a day already written is never
   * shown twice.
   */
  const planlanan = useMemo<KasaSatiri[]>(() => {
    if (!ayModu) return []
    const bugun = istanbulGun()
    const yazilmis = new Set(
      (ayKasa.data ?? [])
        .filter((k) => k.tekrar_kural_id)
        .map((k) => `${k.tekrar_kural_id}|${k.tarih}`),
    )
    return kurallar
      // `odeme_gunu` is CHECK-constrained to 1-28, so this is always a real
      // date: no month-length table, and February needs no special case.
      .map((k) => ({ k, gun: `${ay}-${String(k.odeme_gunu).padStart(2, '0')}` }))
      .filter(
        ({ k, gun }) => gun > bugun && gun >= k.next_run && !yazilmis.has(`${k.id}|${gun}`),
      )
      .map(({ k, gun }) => ({
        id: `plan-${k.id}-${gun}`,
        kasaId: null,
        gun,
        zaman: '',
        tutar: k.tur === 'GELIR' ? k.tutar_kurus : -k.tutar_kurus,
        tur: k.tur === 'GELIR' ? 'GELIR' : 'GIDER',
        baslik: k.aciklama || k.kategori || '—',
        ikinci: tekrarGunu(gun),
        yontem: k.yontem,
        not: null,
        duzenli: true,
        planlanan: true,
        kisiler: [],
        fotolar: null,
        saatler: null,
      }))
  }, [ayModu, ay, ayKasa.data, kurallar])

  const gosterilen = useMemo<KasaSatiri[]>(() => {
    if (!ayModu) return satirlar
    const gercek = (ayKasa.data ?? [])
      .filter((k) => k.tekrar_kural_id != null)
      .map((k) => kasaSatiri(k, adlar, ARACLAR))
    return [...gercek, ...planlanan].sort(yeniOnce)
  }, [ayModu, satirlar, ayKasa.data, planlanan, adlar])

  /** Signed, so a month of rent and electricity reads as one negative number
   *  rather than a turnover figure that hides which way the money went. */
  const duzenliNet = useMemo(() => gosterilen.reduce((a, r) => a + r.tutar, 0), [gosterilen])
  const planSayisi = useMemo(
    () => gosterilen.filter((r) => r.planlanan).length,
    [gosterilen],
  )

  const toplam = useMemo(() => {
    // Collections are summed SIGNED: a cancelled ticket writes a negative
    // counter-entry, and it has to reduce income rather than show up as an
    // expense. Same rule `rapor_ozet` uses for ciro, which is what keeps this
    // screen's net equal to the Net on Finans.
    const tahsilat = tahsilatlar.reduce((a, t) => a + t.tutar_kurus, 0)
    const gelir =
      tahsilat + liste.filter((k) => k.tur === 'GELIR').reduce((a, k) => a + k.tutar_kurus, 0)
    const gider = liste.filter((k) => k.tur === 'GIDER').reduce((a, k) => a + k.tutar_kurus, 0)

    // Per channel, from THESE rows only — never from `yontem_ozet`, which
    // also sums tahsilatlar. Borrowing that here would contradict the line
    // printed under these very figures: bilet and abonman money is ciro and
    // does not belong to the kasa.
    const isaretli = (k: { tur: KasaTur; tutar_kurus: number }) =>
      k.tur === 'GELIR' ? k.tutar_kurus : -k.tutar_kurus
    const yontemler: { etiket: string; net: number }[] = (
      ['NAKIT', 'KREDI_KARTI', 'HAVALE'] as OdemeYontemi[]
    ).map((y) => ({
      etiket: ODEME_ETIKET[y],
      net:
        liste.filter((k) => k.yontem === y).reduce((a, k) => a + isaretli(k), 0) +
        tahsilatlar.filter((t) => t.yontem === y).reduce((a, t) => a + t.tutar_kurus, 0),
    }))
    // `yontem` is optional on a kasa entry, so without this the three
    // channels would quietly fail to add up to net. Shown only when there is
    // something in it — an always-present zero is furniture.
    const yontemsiz = liste.filter((k) => !k.yontem).reduce((a, k) => a + isaretli(k), 0)
    if (yontemsiz !== 0) yontemler.push({ etiket: 'yöntemsiz', net: yontemsiz })

    return { gelir, gider, net: gelir - gider, yontemler }
  }, [liste, tahsilatlar])

  return (
    <div>
      <ScreenHeader
        title="Kasa"
        back="/finans"
        right={
          <button
            type="button"
            onClick={() => {
              setTur('GIDER')
              setTutar('')
              setAciklama('')
              setKategori('')
              // Both of these used to survive the close and arrive already
              // filled on the next entry. The method carrying over is a
              // wrong bucket; the recurrence day carrying over is worse —
              // it silently turns the next one-off into a standing rule.
              setYontem('NAKIT')
              setTekrarGun('')
              setHata(null)
              setAcik(true)
            }}
            // Labelled, not a bare plus: this screen carries three different
            // things somebody might want to add, and a lone icon makes the
            // user find out which one it is by pressing it.
            className="flex min-h-[44px] items-center gap-1.5 rounded-chip bg-accent px-3 text-label font-medium text-accent-ink"
          >
            <IconArti size={18} />
            İşlem ekle
          </button>
        }
      />

      <div className="space-y-4 px-5">
        <Card>
          {/* Net leads: it is the figure this screen exists to report, and
              gelir and gider are the two halves it is made of. */}
          <div className="grid grid-cols-3 gap-3">
            <IstatKutu
              deger={formatTL(toplam.net, { decimals: 0 })}
              etiket="net"
              tone={toplam.net < 0 ? 'danger' : 'default'}
            />
            <IstatKutu
              deger={formatTL(toplam.gelir, { decimals: 0 })}
              etiket="gelir"
              tone="success"
            />
            <IstatKutu deger={formatTL(toplam.gider, { decimals: 0 })} etiket="gider" tone="danger" />
          </div>

          {/* How that net splits across the drawer, the card machine and the
              bank. Net per channel, not turnover: a channel that paid out
              more than it took in reads negative, which is the honest answer
              to "how much cash is in there". */}
          <div className="mt-3 flex flex-wrap gap-x-6 gap-y-2 border-t border-border pt-3">
            {toplam.yontemler.map((y) => (
              <div key={y.etiket}>
                <p className="text-lead font-semibold text-ink tnum">
                  {formatTL(y.net, { decimals: 0 })}
                </p>
                <p className="text-label text-faint">{y.etiket}</p>
              </div>
            ))}
          </div>

          {/* 127: with Tahsilat onayı off every collection is here at once. */}
          {onayAcik && (
            <p className="mt-3 text-label text-faint">
              Bilet ve abonman tahsilatları yalnızca onaylandıktan sonra buraya girer.
            </p>
          )}
        </Card>

        {/* Under the totals, matching Finans and Raporlar: the number is the
            answer, the period is the follow-up question. */}
        <DonemSecici
          value={donem}
          ozel={ozel}
          onChange={secim}
          secenekler={FINANS_SECENEKLERI}
          takvimSatirda
        />

        {/* Only when there are any: a permanently empty card teaches the
            operator to stop reading this part of the screen. */}
        {kurallar.length > 0 && (
          <Card>
            <h3 className="mb-3 text-label font-medium tracking-wide text-faint uppercase">
              Düzenli kayıtlar
            </h3>
            <ul className="space-y-2.5">
              {kurallar.map((k) => (
                <li key={k.id} className="flex items-center gap-3">
                  <div className="min-w-0 flex-1">
                    <p className="truncate text-body text-ink">
                      <span className="font-semibold tnum">
                        {k.tur === 'GIDER' ? '−' : '+'}
                        {formatTL(k.tutar_kurus)}
                      </span>{' '}
                      {k.aciklama}
                    </p>
                    <p className="mt-0.5 text-label text-faint tnum">
                      Her ayın {k.odeme_gunu}. günü · sonraki {formatTarih(k.next_run)}
                    </p>
                  </div>
                  {/* Stopping leaves every entry it already wrote in the kasa —
                      this ends the rule, it does not undo the money. */}
                  <button
                    type="button"
                    onClick={() => {
                      setDurdurHata(null)
                      setDurdurulacak(k)
                    }}
                    className="min-h-[44px] shrink-0 text-label font-medium text-accent"
                  >
                    Durdur
                  </button>
                </li>
              ))}
            </ul>
          </Card>
        )}

        {/* Deliberately NOT wired to the summary card above. That card's net
            is the same figure Finans reports, and the comment on its
            arithmetic says so — making a list filter silently re-cut it would
            leave two screens disagreeing about the period's net. The filtered
            total goes beside the chip instead, where it is plainly a subtotal
            of what is on screen. */}
        {duzenliVar && (
          // Owner 10.12 (chose "list tabs"): as a chip it read as one more
          // period next to Tümü / Bugün / 7 gün. Tabs say "which list".
          <div className="space-y-2">
            <div role="tablist" aria-label="Liste" className="flex gap-6 border-b border-divider">
              {([
                [false, 'Tüm işlemler'],
                [true, 'Düzenli'],
              ] as const).map(([deger, ad]) => {
                const secili = duzenliSuzgec === deger
                return (
                  <button
                    key={ad}
                    type="button"
                    role="tab"
                    aria-selected={secili}
                    onClick={() => setDuzenliSuzgec(deger)}
                    className={[
                      '-mb-px min-h-11 border-b-2 text-body transition-colors',
                      secili
                        ? 'border-accent font-semibold text-ink'
                        : 'border-transparent font-medium text-soft',
                    ].join(' ')}
                  >
                    {ad}
                  </button>
                )
              })}
            </div>
            {/* The month belongs to the Düzenli tab only: on its own it would
                look like it scoped the whole screen. Native select so the
                phone opens its own wheel picker. */}
            {duzenliSuzgec && (
              <div className="flex flex-wrap items-center gap-3">
                <select
                  aria-label="Ay seç"
                  value={ay}
                  onChange={(e) => setAy(e.target.value)}
                  className="min-h-[44px] shrink-0 rounded-chip border border-border bg-field px-3 text-body font-medium text-ink outline-none focus:border-accent"
                >
                  {aylar.map((a) => (
                    <option key={a} value={a}>
                      {formatAy(a)}
                    </option>
                  ))}
                </select>
                <p className="text-label text-faint tnum">
                  {gosterilen.length} kayıt · {formatTL(duzenliNet)}
                  {planSayisi > 0 && ` · ${planSayisi} planlanan`}
                </p>
              </div>
            )}
          </div>
        )}

        <div className="space-y-2">
          {/* The month view has its own query, so its loading and error states
              are its own too — showing the period query's spinner here would
              report on data this list is not made of. */}
          <ListeDurumu
            pending={ayModu ? ayKasa.isPending : !hazir || isPending}
            error={ayModu ? ayKasa.error : (ilkGunHatasi ?? error)}
            onRetry={() => void (ayModu ? ayKasa.refetch() : refetch())}
            empty={gosterilen.length === 0}
            bos={
              <EmptyState
                icon={<IconKasa size={44} />}
                title={
                  duzenliSuzgec
                    ? 'Düzenli kayıt yok'
                    : donem === 'TUMU'
                      ? 'Henüz kayıt yok'
                      : 'Bu dönemde kayıt yok'
                }
                hint={
                  duzenliSuzgec
                    ? `${formatAy(ay)} için düzenli gelir ya da gider yok.`
                    : 'Elektrik, temizlik, bakım gibi giderleri buraya girin.'
                }
              />
            }
          >
            <KasaDefterListesi satirlar={gosterilen} onSil={setSilinecek} />
          </ListeDurumu>
        </div>
      </div>

      <FormModal
        open={acik}
        onOpenChange={setAcik}
        title="Kasa kaydı"
        submitLabel="Ekle"
        loading={ekle.isPending || tekrarEkle.isPending}
        error={hata}
        onSubmit={() => {
          const kurus = parseTLToKurus(tutar)
          if (kurus === null || kurus <= 0) {
            setHata('Geçerli bir tutar girin.')
            return
          }
          if (!aciklama.trim()) {
            setHata('Açıklama zorunludur.')
            return
          }
          // A recurring entry writes this month's row itself, inside the
          // RPC — calling both would book the expense twice.
          const gun = Number(tekrarGun)
          const istek: Promise<void> = tekrarGun
            ? tekrarEkle.mutateAsync({
                tur,
                tutar_kurus: kurus,
                aciklama: aciklama.trim(),
                kategori: kategori.trim() || null,
                yontem,
                gun,
              })
            : ekle.mutateAsync({
                tur,
                tutar_kurus: kurus,
                aciklama: aciklama.trim(),
                kategori: kategori.trim() || null,
                yontem,
              })

          void istek
            .then(() => setAcik(false))
            .catch((e) => setHata(rpcErrorText(e, 'Kayıt eklenemedi.')))
        }}
      >
        <SegmentedControl
          value={tur}
          onChange={setTur}
          options={[
            { value: 'GIDER', label: 'Gider' },
            { value: 'GELIR', label: 'Gelir' },
          ]}
        />
        <Input
          label="Tutar (₺)"
          value={tutar}
          onChange={(e) => setTutar(e.target.value)}
          inputMode="decimal"
        />
        <Input
          label="Açıklama"
          value={aciklama}
          onChange={(e) => setAciklama(e.target.value)}
          maxLength={200}
        />
        <Input
          label="Kategori (isteğe bağlı)"
          value={kategori}
          onChange={(e) => setKategori(e.target.value)}
          placeholder="Elektrik, temizlik, bakım…"
          maxLength={60}
        />
        <YontemSecici value={yontem} onChange={setYontem} />
        {/* Last, because it changes what Ekle MEANS: with a day chosen this
            stops being one entry and becomes a standing one. Capped at 28 —
            a rule set to the 31st would skip February entirely. */}
        <Select
          id="kasa-tekrar"
          label="Tekrar"
          value={tekrarGun}
          onChange={(e) => setTekrarGun(e.target.value)}
          hint={
            tekrarGun
              ? `Bu kayıt bugün yazılır, sonra her ayın ${tekrarGun}. günü otomatik tekrarlar.`
              : undefined
          }
        >
          <option value="">Yok (tek sefer)</option>
          {Array.from({ length: 28 }, (_, i) => i + 1).map((g) => (
            <option key={g} value={g}>
              Her ayın {g}. günü
            </option>
          ))}
        </Select>
      </FormModal>

      <ConfirmDialog
        open={silinecek !== null}
        onOpenChange={() => setSilinecek(null)}
        tone="danger"
        title="Kaydı sil"
        description="Bu kasa kaydı kalıcı olarak silinecek."
        confirmLabel="Sil"
        loading={sil.isPending}
        onConfirm={() => {
          if (!silinecek) return
          void sil.mutateAsync(silinecek).then(() => setSilinecek(null))
        }}
      />

      {/* Was one tap, and a refusal was swallowed. Stopping ends the rule; the
          entries it already wrote stay in the kasa. */}
      <ConfirmDialog
        open={durdurulacak !== null}
        onOpenChange={(a) => {
          if (!a) setDurdurulacak(null)
        }}
        tone="danger"
        title="Tekrarlayan kayıt durdurulsun mu?"
        description={
          durdurulacak ? (
            <>
              <span className="block font-semibold text-ink tnum">
                {durdurulacak.tur === 'GIDER' ? '−' : '+'}
                {formatTL(durdurulacak.tutar_kurus)} {durdurulacak.aciklama}
              </span>
              <span className="mt-1 block">
                Her ayın {durdurulacak.odeme_gunu}. günü. Bundan sonra yazılmaz; yazılmış
                kayıtlar kasada kalır.
              </span>
            </>
          ) : undefined
        }
        confirmLabel="Durdur"
        loading={tekrarDurdur.isPending}
        error={durdurHata}
        onConfirm={() => {
          if (!durdurulacak || tekrarDurdur.isPending) return
          setDurdurHata(null)
          tekrarDurdur
            .mutateAsync(durdurulacak.id)
            .then(() => setDurdurulacak(null))
            .catch((e) => setDurdurHata(rpcErrorText(e, 'Kayıt durdurulamadı.')))
        }}
      />
    </div>
  )
}
