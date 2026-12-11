import { useState } from 'react'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { Input } from '../../components/ui/primitives'
import { YontemSecici } from '../../components/ui/YontemSecici'
import { IconTik } from '../../components/ui/icons'
import { formatTL, parseTLToKurus } from '../../lib/money'
import { formatPlaka } from '../../lib/plaka'
import { rpcErrorText } from '../../lib/errors'
import type { Bilet, OdemeYontemi } from '../../lib/types'
import { useBiletTarifesi, useOnTahsilFiyatlari } from '../fis/api'
import { fisTahminSecenekleri, onTahsilSecenekleri } from '../fis/fisSecenek'
import { sureMetni } from '../fis/fisIcerik'
import { kademeAraliklari } from '../finans/kademe'
import { onTahsilOnceden } from '../../lib/bilet'
import { useOnayAcik, useOnTahsil } from './api'

/**
 * "Tahsilat al" (122, owner 05.12): the customer pays the FINAL fee now and
 * the car stays inside. A Giriş fişi range (tariff + the ticket's wash and
 * Büyük araç, priced by the server) or a typed price, then the method, then
 * confirm. What Peşin already paid and the points used are taken off: only
 * the rest is collected. No fiş. The payment waits in Onay as "Tahsilat
 * alındı"; the exit asks nothing more.
 *
 * Mounted only while open, so every opening starts from nothing.
 */
export function OnTahsilPenceresi({ bilet, onKapat }: { bilet: Bilet; onKapat: () => void }) {
  const onayAcik = useOnayAcik() // 127
  const { data: tarife } = useBiletTarifesi(bilet.tarife_id)
  const secenekler = fisTahminSecenekleri(tarife, { araliklar: kademeAraliklari, sure: sureMetni })
  const fiyatSorgu = useOnTahsilFiyatlari(
    bilet.id,
    secenekler.map((s) => s.dakika),
    true,
  )
  const onceden = onTahsilOnceden(bilet)
  const liste = onTahsilSecenekleri(
    secenekler,
    fiyatSorgu.data ? [...fiyatSorgu.data].map(([dakika, kurus]) => ({ dakika, kurus })) : undefined,
    onceden,
  )
  const al = useOnTahsil()

  const [secim, setSecim] = useState<number | 'OZEL' | null>(null)
  const [ozel, setOzel] = useState('')
  const [yontem, setYontem] = useState<OdemeYontemi | null>(null)
  const [hata, setHata] = useState<string | null>(null)

  const ozelKurus = parseTLToKurus(ozel)
  const tutar =
    secim === 'OZEL'
      ? ozelKurus !== null && ozelKurus > 0
        ? ozelKurus
        : null
      : secim !== null
        ? (liste.find((x) => x.dakika === secim)?.kurus ?? null)
        : null
  // Collected now: the price minus Peşin already paid and points used.
  const alinan = tutar !== null && tutar > onceden ? tutar - onceden : null

  async function onayla() {
    if (al.isPending) return
    setHata(null)
    if (tutar === null) {
      setHata(secim === 'OZEL' ? 'Geçerli bir fiyat yazın.' : 'Bir süre ya da fiyat seçin.')
      return
    }
    if (alinan === null) {
      setHata(`Fiyat ${formatTL(onceden)} üstünde olmalı.`)
      return
    }
    if (!yontem) {
      setHata('Ödeme yöntemi seçin.')
      return
    }
    try {
      await al.mutateAsync({
        bilet_id: bilet.id,
        dakika: secim === 'OZEL' ? null : (secim as number),
        kurus: secim === 'OZEL' ? tutar : null,
        yontem,
      })
      onKapat()
    } catch (err) {
      setHata(rpcErrorText(err, 'Tahsilat alınamadı. Tekrar deneyin.'))
    }
  }

  function satir(anahtar: number | 'OZEL', etiket: string, kurus: number | null) {
    const secili = secim === anahtar
    return (
      <li key={anahtar}>
        <button
          type="button"
          aria-pressed={secili}
          onClick={() => {
            setSecim(anahtar)
            setHata(null)
          }}
          className="flex min-h-[48px] w-full items-center gap-3 px-4 text-left active:bg-field"
        >
          <span className={`flex-1 text-body ${secili ? 'font-semibold text-ink' : 'text-soft'}`}>{etiket}</span>
          {kurus !== null && <span className="text-body text-faint tnum">{formatTL(kurus)}</span>}
          <span className="flex w-5 shrink-0 justify-center text-accent">{secili && <IconTik size={18} />}</span>
        </button>
      </li>
    )
  }

  return (
    <ConfirmDialog
      open
      onOpenChange={(o) => !o && onKapat()}
      title="Tahsilat alınsın mı?"
      description={
        <>
          <span className="block text-title font-semibold tracking-wide text-ink tnum">
            {formatPlaka(bilet.plaka)}
          </span>
          <span className="mt-1 block">
            {onayAcik ? 'Bu tutar son ücret olur; Yönetici onayına gider.' : 'Bu tutar son ücret olur.'}
          </span>
          {(bilet.pesin_kurus ?? 0) > 0 && (
            <span className="mt-1 block">Peşin ödenen {formatTL(bilet.pesin_kurus ?? 0)} düşülür.</span>
          )}
          {(bilet.indirim_kurus ?? 0) > 0 && (
            <span className="mt-1 block">Kullanılan puan {formatTL(bilet.indirim_kurus ?? 0)} düşülür.</span>
          )}
        </>
      }
      confirmLabel={alinan !== null ? `${formatTL(alinan)} Tahsil Et` : 'Tahsil Et'}
      loading={al.isPending}
      error={hata}
      confirmDisabled={tutar === null || !yontem}
      onConfirm={() => void onayla()}
    >
      {/* The list can be long (a tariff may have 12 bands): it scrolls, the
          buttons stay in view. */}
      <div className="max-h-[50vh] space-y-4 overflow-y-auto">
        <div className="overflow-hidden rounded-card border border-border bg-surface">
          <ul className="divide-y divide-divider">
            {liste.map((x) => satir(x.dakika, x.etiket, x.kurus))}
            {satir('OZEL', 'Özel fiyat', null)}
          </ul>
          {fiyatSorgu.isPending && (
            <p className="border-t border-divider px-4 py-2 text-label text-faint">Ücret hesaplanıyor…</p>
          )}
          {fiyatSorgu.isError && (
            <p className="border-t border-divider px-4 py-2 text-label text-danger">Aralık fiyatları alınamadı.</p>
          )}
          {secim === 'OZEL' && (
            <div className="border-t border-divider p-4">
              <Input
                label="Fiyat (₺)"
                inputMode="decimal"
                autoComplete="off"
                autoFocus
                value={ozel}
                onChange={(e) => {
                  setOzel(e.target.value)
                  setHata(null)
                }}
              />
            </div>
          )}
        </div>
        <YontemSecici value={yontem} onChange={setYontem} />
      </div>
    </ConfirmDialog>
  )
}
