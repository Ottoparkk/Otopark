import { useEffect, useMemo, useState } from 'react'
import { Navigate, useSearchParams } from 'react-router'
import { useAyarlar } from '../gise/api'
import { useEkranDurumu } from '../../lib/useEkranDurumu'
import {
  Button,
  Card,
  EmptyState,
  FloatingBar,
  Input,
  ListeDurumu,
  ScreenHeader,
  SegmentedControl,
} from '../../components/ui/primitives'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { FiltreChip } from '../../components/ui/FiltreChip'
import {
  useAbonmanOnayla,
  useAbonmanReddet,
  useOnayListesi,
  useTahsilatOnayla,
  useTahsilatReddet,
  useYeniAboneler,
  type YeniAbone,
} from './api'
import {
  bolumParam,
  bolumSatirlari,
  bolumSayilari,
  yeniAboneOdemeleri,
  type OnayBolum,
} from './kararlar'
import { useAdlar } from '../yonetim/api'
import { adCoz } from '../../lib/kimYapti'
import { ayinGunu } from '../../lib/abonman'
import { formatTL } from '../../lib/money'
import { formatTam } from '../../lib/dates'
import { formatPlaka } from '../../lib/plaka'
import { tahsilatKisileri } from '../../lib/kimYapti'
import { KimSatirlari } from '../../components/ui/KimSatirlari'
import { rpcErrorText } from '../../lib/errors'
import { ODEME_CHIP, ODEME_ETIKET, type OdemeYontemi, type OnayDurum } from '../../lib/types'
import { BiletFoto } from '../gise/components'
import { IconOnay, IconTik } from '../../components/ui/icons'

/**
 * The gate between what happened at the barrier and what the books accept.
 *
 * Collections (Bilet ve abonman) born BEKLIYOR; Finans counts only what is
 * approved here. 115 (owner 03.12): two sections — Bilet (every collection
 * that is not an abonman payment) and Abone (abonman payments, plus a
 * Personel's new abones, each approved or rejected on its own card). Bilet iptali moved to Sorunlu olaylar (owner 02.12); the
 * Vardiya card (035) went on 30.11. One Bekleyen / Onaylanan / Reddedilen
 * control. Yönetici only — the route guard says so and every RPC behind it
 * re-checks, which is where the boundary actually is.
 *
 * What this screen deliberately does NOT do is move cash. Approving a
 * collection does not collect anything and rejecting it does not refund
 * anything: the money changed hands at the barrier, and the shift's own cash
 * count still expects it. The rejected list is what keeps "no" from quietly
 * meaning "gone".
 *
 * SELECT, THEN ACT (collections). Nearly everything is approved and the
 * exception is picked out by eye, so a tap selects and the verbs live in one
 * bar in the thumb zone; with nothing selected the bar approves the whole
 * visible list. The bar exists only on the Bilet ve abonman card: "Tümünü
 * onayla" must never sweep up a ticket cancel, which is one decision at a
 * time and carries its own buttons.
 *
 * Decided cancel requests leave no row of their own, so their Onaylanan /
 * Reddedilen lists are read from audit_log (see kararlar.ts).
 */
/**
 * 127 (owner 10.12): the screen exists only while Tahsilat onayı is on.
 * Off, an old link or a bookmark lands on Finans instead. Kept, not deleted,
 * so turning the switch back on brings it back unchanged.
 */
export default function OnayKapisi() {
  const { data, isPending } = useAyarlar()
  if (isPending) return null
  if (data?.onay_acik !== true) return <Navigate to="/finans" replace />
  return <Onay />
}

function Onay() {
  const [sekme, setSekme] = useEkranDurumu<OnayDurum>('onay.sekme', 'BEKLIYOR', ['BEKLIYOR', 'ONAYLANDI', 'REDDEDILDI'])
  const bekleyen = sekme === 'BEKLIYOR'
  // 115 (owner 03.12): two sections. `?bolum=abone` (the new-abone
  // notification) opens Abone on Bekleyen.
  const [params, setParams] = useSearchParams()
  const [bolum, setBolum] = useEkranDurumu<OnayBolum>('onay.bolum', 'BILET', ['BILET', 'ABONE'])
  useEffect(() => {
    const b = bolumParam(params.get('bolum'))
    if (!b) return
    setBolum(b)
    setSekme('BEKLIYOR')
    const p = new URLSearchParams(params)
    p.delete('bolum')
    setParams(p, { replace: true })
  }, [params, setParams, setBolum, setSekme])

  // ---- collections ----------------------------------------------------------
  const liste = useOnayListesi(sekme, true)
  const onayla = useTahsilatOnayla()
  const reddet = useTahsilatReddet()

  // ---- new abones (115) -----------------------------------------------------
  const aboneler = useYeniAboneler(sekme, true)
  const aboneOnayla = useAbonmanOnayla()
  const aboneReddet = useAbonmanReddet()
  const adlar = useAdlar()
  /** The new abone a dialog is about, and which dialog. */
  const [abone, setAbone] = useState<{ a: YeniAbone; fiil: 'ONAY' | 'RET' } | null>(null)
  const [aboneSebep, setAboneSebep] = useState('')
  const [aboneHata, setAboneHata] = useState<string | null>(null)

  const [secili, setSecili] = useState<Set<string>>(new Set())
  const [sebep, setSebep] = useState('')
  /** Which dialog is open, if any. */
  const [soru, setSoru] = useState<'ONAY' | 'RET' | null>(null)
  const [hata, setHata] = useState<string | null>(null)
  /** One "done" line for whichever card was just acted on. */
  const [sonuc, setSonuc] = useState<string | null>(null)

  const yeniAboneler = aboneler.data ?? []
  const kartOdemeleri = useMemo(() => yeniAboneOdemeleri(yeniAboneler), [yeniAboneler])
  const tumKayitlar = liste.data ?? []
  const kayitlar = useMemo(
    () => bolumSatirlari(tumKayitlar, bolum, kartOdemeleri),
    [tumKayitlar, bolum, kartOdemeleri],
  )
  const sayilar = bolumSayilari(tumKayitlar, kartOdemeleri, yeniAboneler.length)
  const toplam = kayitlar.reduce((t, k) => t + k.tutar_kurus, 0)
  const aboneBolumu = bolum === 'ABONE'

  // Ids by value, not the Set itself: a row can disappear between the tap and
  // the decision (someone else decided it, a ticket was cancelled). The
  // server skips whatever is no longer BEKLIYOR, and the count it returns is
  // what the screen reports.
  const hedef = useMemo(() => {
    const gorunen = kayitlar.map((k) => k.id)
    return secili.size > 0 ? gorunen.filter((id) => secili.has(id)) : gorunen
  }, [kayitlar, secili])

  const hedefToplam = useMemo(
    () => kayitlar.filter((k) => hedef.includes(k.id)).reduce((a, k) => a + k.tutar_kurus, 0),
    [kayitlar, hedef],
  )

  function sec(id: string) {
    setHata(null)
    setSonuc(null)
    setSecili((onceki) => {
      const yeni = new Set(onceki)
      if (yeni.has(id)) yeni.delete(id)
      else yeni.add(id)
      return yeni
    })
  }

  function kapat() {
    setSoru(null)
    setSebep('')
    setHata(null)
  }

  /** Both verbs report the same way: what the server actually moved. */
  function bitir(n: number, fiil: string) {
    setSecili(new Set())
    kapat()
    setSonuc(
      n === 0
        ? 'Hiçbir tahsilat ' + fiil + ' — hepsi zaten karara bağlanmış.'
        : n < hedef.length
          ? n + ' tahsilat ' + fiil + '; ' + (hedef.length - n) + ' tanesi zaten karara bağlanmıştı.'
          : n + ' tahsilat ' + fiil + '.',
    )
  }

  /** Switching tab starts clean: nothing selected, no stale message. */
  function temizle() {
    setSecili(new Set())
    setHata(null)
    setSonuc(null)
  }

  function aboneKapat() {
    if (aboneOnayla.isPending || aboneReddet.isPending) return
    setAbone(null)
    setAboneSebep('')
    setAboneHata(null)
  }

  return (
    <div className="md:mx-auto md:max-w-[760px]">
      <ScreenHeader title="Onay" back="/finans" />

      <div className="space-y-4 px-5">
        {/* Counts only on Bekleyen: there they are work to do. */}
        <div className="flex flex-wrap gap-2">
          {(
            [
              ['BILET', 'Bilet', sayilar.bilet],
              ['ABONE', 'Abone', sayilar.abone],
            ] as const
          ).map(([deger, etiket, n]) => (
            <FiltreChip
              key={deger}
              aktif={bolum === deger}
              onClick={() => {
                setBolum(deger)
                temizle()
              }}
              etiket={bekleyen && n > 0 ? `${etiket} · ${n}` : etiket}
            />
          ))}
        </div>

        <SegmentedControl<OnayDurum>
          value={sekme}
          onChange={(v) => {
            setSekme(v)
            temizle()
          }}
          options={[
            { value: 'BEKLIYOR', label: 'Bekleyen' },
            { value: 'ONAYLANDI', label: 'Onaylanan' },
            { value: 'REDDEDILDI', label: 'Reddedilen' },
          ]}
        />

        {sonuc && <p className="text-body text-success">{sonuc}</p>}

        <>
            {/* 115: new abones first — one decision each, with its own buttons,
                never swept up by "Tümünü onayla". */}
            {aboneBolumu && (
              <ListeDurumu
                pending={aboneler.isPending}
                error={aboneler.error}
                onRetry={() => void aboneler.refetch()}
                empty={yeniAboneler.length === 0}
                bos={null}
              >
                <section className="space-y-3">
                  <h2 className="text-label font-medium tracking-wide text-faint uppercase">Yeni abone</h2>
                  {yeniAboneler.map((a) => (
                    <YeniAboneKarti
                      key={a.id}
                      a={a}
                      ekleyen={adCoz(a.olusturan, adlar)}
                      karar_veren={adCoz(a.onaylayan ?? null, adlar)}
                      bekleyen={bekleyen}
                      onOnayla={() => {
                        setAboneHata(null)
                        setAbone({ a, fiil: 'ONAY' })
                      }}
                      onReddet={() => {
                        setAboneSebep('')
                        setAboneHata(null)
                        setAbone({ a, fiil: 'RET' })
                      }}
                    />
                  ))}
                </section>
              </ListeDurumu>
            )}

            {bekleyen && kayitlar.length > 0 && (
              <Card>
                <p className="text-title font-semibold text-ink tnum">{formatTL(toplam)}</p>
                <p className="mt-0.5 text-label text-faint tnum">
                  {kayitlar.length} {aboneBolumu ? 'abonman tahsilatı' : 'tahsilat'} onay bekliyor
                </p>
              </Card>
            )}

            {aboneBolumu && kayitlar.length > 0 && (
              <h2 className="text-label font-medium tracking-wide text-faint uppercase">Abonman tahsilatı</h2>
            )}

            <ListeDurumu
              pending={liste.isPending}
              error={liste.error}
              onRetry={() => void liste.refetch()}
              empty={kayitlar.length === 0}
              bos={
                aboneBolumu && yeniAboneler.length > 0 ? null : (
                  <EmptyState
                    icon={<IconOnay size={22} />}
                    title={
                      !bekleyen
                        ? 'Kayıt yok'
                        : aboneBolumu
                          ? 'Onay bekleyen abone yok'
                          : 'Onay bekleyen tahsilat yok'
                    }
                    hint={
                      !bekleyen
                        ? undefined
                        : aboneBolumu
                          ? 'Yeni aboneler ve abonman tahsilatları burada birikir.'
                          : 'Bilet tahsilatları burada birikir; onaylananlar Finans’a geçer.'
                    }
                  />
                )
              }
            >
              <ul className="space-y-3">
                {kayitlar.map((k) => {
                  const isaretli = secili.has(k.id)
                  const govde = (
                    <>
                      <div className="min-w-0 flex-1">
                        <p className="truncate text-body font-semibold text-ink">
                          {k.etiket ? formatPlaka(k.etiket) : 'Kaydı silinmiş'}
                          <span className="ml-2 text-label font-medium text-faint">
                            {/* 094: a prepayment on the entry fiş — the car may still be inside. */}
                            {k.tur === 'ABONMAN' ? 'Abonman' : k.aciklama === 'Tahsilat alındı' ? 'Tahsilat alındı' : k.aciklama?.startsWith('Peşin ödeme') ? 'Peşin' : k.aciklama === 'Çıkış düzeltildi' ? 'Düzeltme' : 'Bilet'}
                          </span>
                        </p>
                        {/* 117 (owner 03.12): the method as its chip, as in
                            Finans › Biletler. */}
                        <p className="mt-1 flex flex-wrap items-center gap-x-2 gap-y-1 text-label text-faint">
                          <span className="tnum">{formatTam(k.created_at)}</span>
                          <YontemCipi yontem={k.yontem} />
                        </p>
                        {/* 063: who collected, and once decided who approved
                            or rejected it. */}
                        <KimSatirlari
                          className="mt-1"
                          satirlar={tahsilatKisileri({
                            tutar_kurus: k.tutar_kurus,
                            durum: k.durum,
                            toplayan: k.personel,
                            onaylayan: k.onaylayan,
                            onay_at: k.onay_at,
                          })}
                        />
                        {/* 122: the kind already says "Tahsilat alındı". */}
                        {k.aciklama && k.aciklama !== 'Tahsilat alındı' && <p className="mt-0.5 text-label text-faint">{k.aciklama}</p>}
                        {k.onay_notu && (
                          <p className="mt-0.5 text-label text-danger">{k.onay_notu}</p>
                        )}
                      </div>
                      {/* Negative rows are cancellation counter-entries: the
                          minus sign is the whole difference between a
                          collection and its undoing, so it is never stripped. */}
                      <p className="shrink-0 text-lead font-semibold text-ink tnum">
                        {formatTL(k.tutar_kurus)}
                      </p>
                    </>
                  )

                  // 117: the car's Giriş / Çıkış photos, as on Kayıt detay.
                  // BiletFoto shows nothing when the ticket has no photo.
                  const foto = k.bilet_id ? (
                    <BiletFoto
                      bilet={{
                        giris_foto: k.giris_foto ?? null,
                        cikis_foto: k.cikis_foto ?? null,
                        giris_yakin: k.giris_yakin ?? null,
                        cikis_yakin: k.cikis_yakin ?? null,
                      }}
                    />
                  ) : null

                  // Only the pending tab is interactive. A decided row is a
                  // record — decided rows are immutable by design.
                  return (
                    <li key={k.id}>
                      {bekleyen ? (
                        // 117: the photos open on their own tap, so they sit
                        // beside the select button, not inside it.
                        <div
                          className={[
                            'overflow-hidden rounded-card border bg-surface shadow-card',
                            isaretli
                              ? 'border-accent inset-ring-1 inset-ring-accent'
                              : 'border-border',
                          ].join(' ')}
                        >
                          <button
                            type="button"
                            onClick={() => sec(k.id)}
                            aria-pressed={isaretli}
                            className="flex w-full items-start gap-3 p-4 text-left transition-transform duration-100 active:scale-[0.99]"
                          >
                            {/* The tick box carries the state on its own, so the
                                selection survives being read in sunlight. */}
                            <span
                              className={[
                                'mt-0.5 flex size-5 shrink-0 items-center justify-center rounded-[6px] border',
                                isaretli
                                  ? 'border-accent bg-accent text-accent-ink'
                                  : 'border-border bg-field text-transparent',
                              ].join(' ')}
                            >
                              <IconTik size={14} />
                            </span>
                            {govde}
                          </button>
                          {foto && <div className="px-4 pb-4">{foto}</div>}
                        </div>
                      ) : (
                        <Card>
                          <div className="flex items-start gap-3">{govde}</div>
                          {foto && <div className="mt-3">{foto}</div>}
                        </Card>
                      )}
                    </li>
                  )
                })}
              </ul>
            </ListeDurumu>

            {hata && <p className="text-body text-danger">{hata}</p>}
        </>
      </div>

      {bekleyen && hedef.length > 0 && (
        <FloatingBar>
          <div className="flex items-center gap-2">
            <Button
              className="flex-1"
              onClick={() => {
                setHata(null)
                setSoru('ONAY')
              }}
            >
              {secili.size > 0 ? 'Onayla (' + hedef.length + ')' : 'Tümünü onayla'}
            </Button>
            <Button
              variant="secondary"
              onClick={() => {
                setSebep('')
                setHata(null)
                setSoru('RET')
              }}
            >
              Reddet
            </Button>
          </div>
          {/* Says what the bar would act on when nothing is ticked, because
              "Tümünü onayla" is otherwise a promise with no stated size. */}
          <p className="mt-2 text-center text-label text-faint tnum">
            {secili.size > 0 ? 'Seçili: ' : 'Listedeki '}
            {hedef.length} tahsilat · {formatTL(hedefToplam)}
          </p>
        </FloatingBar>
      )}

      {/* ---- new abone (115) --------------------------------------------- */}
      <ConfirmDialog
        open={abone?.fiil === 'ONAY'}
        onOpenChange={aboneKapat}
        title="Abone onaylansın mı?"
        description={
          abone && (
            <>
              <span className="block text-title font-semibold tracking-wide text-ink tnum">
                {formatPlaka(abone.a.plaka)}
              </span>
              <span className="mt-1 block tnum">
                {formatTL(abone.a.ucret_kurus)} / ay. İlk ödeme de onaylanır.
              </span>
            </>
          )
        }
        confirmLabel="Onayla"
        loading={aboneOnayla.isPending}
        error={aboneHata}
        onConfirm={() => {
          if (!abone || aboneOnayla.isPending) return
          const plaka = abone.a.plaka
          setAboneHata(null)
          void aboneOnayla
            .mutateAsync(abone.a.id)
            .then(() => {
              setAbone(null)
              setSonuc(formatPlaka(plaka) + ' abone oldu.')
            })
            .catch((e) => setAboneHata(rpcErrorText(e, 'Onaylanamadı.')))
        }}
      />

      <ConfirmDialog
        open={abone?.fiil === 'RET'}
        onOpenChange={aboneKapat}
        title="Abone reddedilsin mi?"
        description={
          abone && (
            <>
              <span className="block text-title font-semibold tracking-wide text-ink tnum">
                {formatPlaka(abone.a.plaka)}
              </span>
              <span className="mt-1 block">Abonman iptal edilir, ilk ödeme reddedilir.</span>
            </>
          )
        }
        confirmLabel="Reddet"
        tone="danger"
        loading={aboneReddet.isPending}
        error={aboneHata}
        onConfirm={() => {
          if (!abone || aboneReddet.isPending) return
          const plaka = abone.a.plaka
          setAboneHata(null)
          void aboneReddet
            .mutateAsync({ id: abone.a.id, sebep: aboneSebep })
            .then(() => {
              setAbone(null)
              setAboneSebep('')
              setSonuc(formatPlaka(plaka) + ' reddedildi.')
            })
            .catch((e) => setAboneHata(rpcErrorText(e, 'Reddedilemedi.')))
        }}
      >
        <Input
          label="Sebep (isteğe bağlı)"
          value={aboneSebep}
          onChange={(e) => setAboneSebep(e.target.value)}
          maxLength={200}
        />
      </ConfirmDialog>

      {/* ---- collections ------------------------------------------------ */}
      <ConfirmDialog
        open={soru === 'ONAY'}
        onOpenChange={kapat}
        title={secili.size > 0 ? 'Seçilenleri onayla' : 'Listedekileri onayla'}
        description={
          hedef.length + ' tahsilat, toplam ' + formatTL(hedefToplam) + ', ciroya eklenecek.'
        }
        confirmLabel="Onayla"
        loading={onayla.isPending}
        error={hata}
        onConfirm={() => {
          setHata(null)
          void onayla
            .mutateAsync(hedef)
            .then((n) => bitir(n, 'onaylandı'))
            .catch((e) => setHata(rpcErrorText(e, 'Onaylanamadı.')))
        }}
      />

      <ConfirmDialog
        open={soru === 'RET'}
        onOpenChange={kapat}
        title={secili.size > 0 ? 'Seçilenleri reddet' : 'Listedekileri reddet'}
        description={
          hedef.length +
          ' tahsilat, toplam ' +
          formatTL(hedefToplam) +
          ', ciroya girmeyecek. Para vardiya sayımında durmaya devam eder.'
        }
        confirmLabel="Reddet"
        tone="danger"
        loading={reddet.isPending}
        error={hata}
        onConfirm={() => {
          setHata(null)
          void reddet
            .mutateAsync({ ids: hedef, sebep })
            .then((n) => bitir(n, 'reddedildi'))
            .catch((e) => setHata(rpcErrorText(e, 'Reddedilemedi.')))
        }}
      >
        <Input
          label="Sebep (isteğe bağlı)"
          value={sebep}
          onChange={(e) => setSebep(e.target.value)}
          maxLength={200}
        />
      </ConfirmDialog>
    </div>
  )
}

/**
 * One new abone (115). Bekleyen: what the Yönetici decides on — plate, name,
 * price and payment day, the first payment, who added it — and its two
 * buttons. Decided: the same card, read-only, with who decided and why.
 */
function YeniAboneKarti({
  a,
  ekleyen,
  karar_veren,
  bekleyen,
  onOnayla,
  onReddet,
}: {
  a: YeniAbone
  ekleyen: string | null
  karar_veren: string | null
  bekleyen: boolean
  onOnayla: () => void
  onReddet: () => void
}) {
  const ilk = (a.tahsilatlar ?? []).filter((t) => !a.onay_at || t.created_at <= a.onay_at)
  const odemeGunu = a.yenileme_gunu ?? Number(a.bitis.slice(8, 10))
  return (
    <Card>
      <div className="flex items-baseline justify-between gap-3">
        <span className="min-w-0 truncate text-lead font-semibold tracking-wide text-ink tnum">
          {formatPlaka(a.plaka)}
        </span>
        <span className="shrink-0 text-lead font-bold text-ink tnum">{formatTL(a.ucret_kurus)}</span>
      </div>
      <p className="mt-1 truncate text-label text-faint tnum">
        {a.musteri_ad || 'İsimsiz'} · {ayinGunu(odemeGunu)}
      </p>
      {ilk.length === 0 ? (
        <p className="mt-0.5 text-label text-faint">İlk ödeme alınmadı</p>
      ) : (
        ilk.map((t) => (
          <p key={t.id} className="mt-1 flex flex-wrap items-center gap-2 text-label text-faint tnum">
            İlk ödeme {formatTL(t.tutar_kurus)}
            <YontemCipi yontem={t.yontem} />
          </p>
        ))
      )}
      {ekleyen && (
        <p className="mt-0.5 text-label text-faint tnum">
          Ekleyen: {ekleyen} · {formatTam(a.created_at)}
        </p>
      )}
      {!bekleyen && a.onay_at && (
        <p className="mt-0.5 text-label text-faint tnum">
          {a.onay_karar === 'REDDEDILDI' ? 'Reddeden' : 'Onaylayan'}: {karar_veren ?? '—'} ·{' '}
          {formatTam(a.onay_at)}
        </p>
      )}
      {a.ret_sebep && <p className="mt-0.5 text-label text-danger">{a.ret_sebep}</p>}
      {bekleyen && (
        <div className="mt-3 flex gap-2">
          <Button className="flex-1" onClick={onOnayla}>
            Onayla
          </Button>
          <Button variant="secondary" className="flex-1" onClick={onReddet}>
            Reddet
          </Button>
        </div>
      )}
    </Card>
  )
}

/** 117: the payment method as the chip Finans › Biletler uses. */
function YontemCipi({ yontem }: { yontem: OdemeYontemi }) {
  return (
    <span className={`rounded-chip px-2 py-0.5 text-micro font-medium ${ODEME_CHIP[yontem]}`}>
      {ODEME_ETIKET[yontem]}
    </span>
  )
}
