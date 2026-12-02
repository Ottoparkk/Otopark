import { useMemo, useState } from 'react'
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
import {
  useOnayListesi,
  useOnayOzet,
  useTahsilatOnayla,
  useTahsilatReddet,
} from './api'
import { formatTL } from '../../lib/money'
import { formatTam } from '../../lib/dates'
import { formatPlaka } from '../../lib/plaka'
import { tahsilatKisileri } from '../../lib/kimYapti'
import { KimSatirlari } from '../../components/ui/KimSatirlari'
import { rpcErrorText } from '../../lib/errors'
import { ODEME_ETIKET, type OnayDurum } from '../../lib/types'
import { IconOnay, IconTik } from '../../components/ui/icons'

/**
 * The gate between what happened at the barrier and what the books accept.
 *
 * Collections (Bilet ve abonman) born BEKLIYOR; Finans counts only what is
 * approved here. Bilet iptali moved to Sorunlu olaylar (owner 02.12); the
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
export default function Onay() {
  const ozet = useOnayOzet()
  const [sekme, setSekme] = useEkranDurumu<OnayDurum>('onay.sekme', 'BEKLIYOR', ['BEKLIYOR', 'ONAYLANDI', 'REDDEDILDI'])
  const bekleyen = sekme === 'BEKLIYOR'

  // ---- Bilet ve abonman ---------------------------------------------------
  const liste = useOnayListesi(sekme, true)
  const onayla = useTahsilatOnayla()
  const reddet = useTahsilatReddet()

  const [secili, setSecili] = useState<Set<string>>(new Set())
  const [sebep, setSebep] = useState('')
  /** Which dialog is open, if any. */
  const [soru, setSoru] = useState<'ONAY' | 'RET' | null>(null)
  const [hata, setHata] = useState<string | null>(null)
  /** One "done" line for whichever card was just acted on. */
  const [sonuc, setSonuc] = useState<string | null>(null)

  const kayitlar = liste.data ?? []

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

  return (
    <div className="md:mx-auto md:max-w-[760px]">
      <ScreenHeader title="Onay" back="/finans" />

      <div className="space-y-4 px-5">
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
            {bekleyen && (ozet.data?.adet ?? 0) > 0 && (
              <Card>
                <p className="text-title font-semibold text-ink tnum">
                  {formatTL(ozet.data?.toplam_kurus ?? 0)}
                </p>
                <p className="mt-0.5 text-label text-faint tnum">
                  {ozet.data?.adet ?? 0} tahsilat onay bekliyor
                </p>
              </Card>
            )}

            <ListeDurumu
              pending={liste.isPending}
              error={liste.error}
              onRetry={() => void liste.refetch()}
              empty={kayitlar.length === 0}
              bos={
                <EmptyState
                  icon={<IconOnay size={22} />}
                  title={bekleyen ? 'Onay bekleyen tahsilat yok' : 'Kayıt yok'}
                  hint={
                    bekleyen
                      ? 'Bilet ve abonman tahsilatları burada birikir; onaylananlar Finans’a geçer.'
                      : undefined
                  }
                />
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
                            {k.tur === 'ABONMAN' ? 'Abonman' : k.aciklama?.startsWith('Peşin ödeme') ? 'Peşin' : k.aciklama === 'Çıkış düzeltildi' ? 'Düzeltme' : 'Bilet'}
                          </span>
                        </p>
                        <p className="mt-0.5 text-label text-faint">
                          {formatTam(k.created_at)} · {ODEME_ETIKET[k.yontem]}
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
                        {k.aciklama && <p className="mt-0.5 text-label text-faint">{k.aciklama}</p>}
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

                  // Only the pending tab is interactive. A decided row is a
                  // record — decided rows are immutable by design.
                  return (
                    <li key={k.id}>
                      {bekleyen ? (
                        <button
                          type="button"
                          onClick={() => sec(k.id)}
                          aria-pressed={isaretli}
                          className={[
                            'flex w-full items-start gap-3 rounded-card border bg-surface p-4 text-left shadow-card',
                            'transition-transform duration-100 active:scale-[0.99]',
                            isaretli
                              ? 'border-accent inset-ring-1 inset-ring-accent'
                              : 'border-border',
                          ].join(' ')}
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
                      ) : (
                        <Card className="flex items-start gap-3">{govde}</Card>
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
