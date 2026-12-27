import { useEffect, useMemo, useRef, useState, type ComponentType } from 'react'
import { useNavigate, useSearchParams } from 'react-router'
import { EmptyState, ListeDurumu, ScreenHeader } from '../../components/ui/primitives'
import { useBildirimler, useHepsiniOkundu, useOkunmamislar } from './api'
import { formatGoreceli, formatSaat, istanbulGun } from '../../lib/dates'
import { formatTL } from '../../lib/money'
import {
  IconAbonman,
  IconCikis,
  IconFis,
  IconGiris,
  IconGuvenlikKamerasi,
  IconKalem,
  IconKasa,
  IconKisi,
  IconOnay,
  IconUyari,
  IconVardiya,
  IconZil,
} from '../../components/ui/icons'
import type { Bildirim, BildirimTur } from '../../lib/types'
import { bildirimLinki } from '../../lib/bildirimLinki'
import {
  BOLUMLER,
  FILTRELER,
  bolumSayilari,
  filtreTurleri,
  ilkBolum,
  kartMetni,
  type BildirimBolum,
  tumuGruplari,
} from './bolumler'

/** Tone per notification type — the icon tile's colour (15.12; it was the label chip). */
const TON: Record<BildirimTur, string> = {
  YENI_UYELIK: 'bg-accent-soft text-accent',
  ABONMAN_BITIYOR: 'bg-warn-soft text-warn',
  VARDIYA_FARK: 'bg-danger-soft text-danger',
  TERK_EDILMIS: 'bg-warn-soft text-warn',
  DOLULUK: 'bg-warn-soft text-warn',
  BILET_IPTAL: 'bg-danger-soft text-danger',
  UCRET_DEGISIKLIGI: 'bg-danger-soft text-danger',
  PUAN_KULLANIM: 'bg-accent-soft text-accent',
  KAMERA: 'bg-danger-soft text-danger',
  // Routine traffic, not a problem: neutral, so a hundred of these a day do
  // not make the list look like a hundred alarms.
  KAMERA_HAREKET: 'bg-field text-soft',
  ARAC_GIRISI: 'bg-field text-soft',
  ISTISNA: 'bg-warn-soft text-warn',
  VARDIYA_ACIK: 'bg-warn-soft text-warn',
  ONAY_BEKLIYOR: 'bg-warn-soft text-warn',
  PLAKA_SUPHE: 'bg-warn-soft text-warn',
  VARDIYA_KAPATMA: 'bg-warn-soft text-warn',
  // The only type an operator receives, and it carries either outcome — the
  // body says which, so the tone must not pre-announce bad news.
  VARDIYA_KARAR: 'bg-accent-soft text-accent',
  BILET_IPTAL_TALEBI: 'bg-warn-soft text-warn',
  // Sent to the operator either way; the body says which.
  BILET_IPTAL_KARAR: 'bg-accent-soft text-accent',
  // 054: money to collect — the same amber as the "Ödeme topla" row it opens.
  ODEME_BEKLIYOR: 'bg-warn-soft text-warn',
  KAMERA_GERI_ACILDI: 'bg-warn-soft text-warn',
  // 095: a paid exit's money was rewritten — worth a look, like the above.
  CIKIS_DUZELTILDI: 'bg-warn-soft text-warn',
  // 058: a routine daily summary, like KAMERA_HAREKET — neutral. A day with
  // no cars says so in its body; the tone does not pre-announce it.
  KAMERA_GUNLUK: 'bg-field text-soft',
  // 062: news, not a problem — the same tone as a new signup.
  YENI_ABONMAN: 'bg-accent-soft text-accent',
  // 065: money not taken, on purpose and with a reason — worth a look, not
  // an alarm (an unexplained fee change stays danger).
  UCRETSIZ_CIKIS: 'bg-warn-soft text-warn',
  // 080: a deal made, or its time over — worth a look, not an alarm.
  ANLASMA: 'bg-warn-soft text-warn',
  SURE_ASIMI: 'bg-warn-soft text-warn',
  // 084: someone is guessing a PIN — worth acting on.
  PIN_KILIT: 'bg-danger-soft text-danger',
  // 085: a nudge, not a problem.
  VARDIYA_DEGISIM: 'bg-accent-soft text-accent',
  // 108: like the cancel request and its answer.
  OTOPARK_TALEBI: 'bg-warn-soft text-warn',
  OTOPARK_KARAR: 'bg-accent-soft text-accent',
  MISAFIR_TALEBI: 'bg-warn-soft text-warn',
  MISAFIR_KARAR: 'bg-accent-soft text-accent',
  ANLASMA_TALEBI: 'bg-warn-soft text-warn',
  ANLASMA_KARAR: 'bg-accent-soft text-accent',
  UCRET_TALEBI: 'bg-warn-soft text-warn',
  UCRET_KARAR: 'bg-accent-soft text-accent',
  CIKIS_DUZELT_TALEBI: 'bg-warn-soft text-warn',
  CIKIS_DUZELT_KARAR: 'bg-accent-soft text-accent',
  ABONMAN_KARAR: 'bg-accent-soft text-accent',
  // 119: your change was undone — worth a look, like a reopened exit.
  HAREKET_GERI: 'bg-warn-soft text-warn',
  // 123: like the other requests and their answers.
  KASA_SAYIM: 'bg-warn-soft text-warn',
  KASA_SAYIM_KARAR: 'bg-accent-soft text-accent',
  // 128: a routine daily summary, neutral like KAMERA_GUNLUK.
  GUNLUK_RAPOR: 'bg-field text-soft',
}

type Simge = ComponentType<{ size?: number; className?: string }>

/** One icon per filter: what kind of thing happened, before a word is read. */
const SIMGE: Record<string, Simge> = {
  GIRIS_CIKIS: IconGiris,
  ODEME: IconKasa,
  COZULMEMIS: IconUyari,
  ARIZA: IconGuvenlikKamerasi,
  ONAY: IconOnay,
  UCRETSIZ: IconFis,
  DUZELTME: IconKalem,
  VARDIYA: IconVardiya,
  RAPOR: IconKasa,
  ABONMAN: IconAbonman,
  UYARI: IconUyari,
}

function simgesi(b: Bildirim): Simge {
  if (b.tur === 'KAMERA_HAREKET' && /çıktı|çıkış/i.test(b.baslik)) return IconCikis
  if (b.tur === 'YENI_UYELIK') return IconKisi
  for (const bol of BOLUMLER) {
    for (const f of FILTRELER[bol.key]) if (f.turler.includes(b.tur)) return SIMGE[f.key] ?? IconZil
  }
  return IconZil
}

/** "Bugün" / "Dün" / "12 Aralık" — the day header above its cards. */
function gunBasligi(iso: string): string {
  return formatGoreceli(iso).replace(/ \d{2}:\d{2}$/, '')
}

/**
 * Bildirimler, owner 15.12 ("A, three tabs"): Kamera / Personel / Diğer,
 * each with its own filters (src/features/settings/bolumler.ts), cards with
 * an icon tile, the plate first and the time on the right, grouped by day.
 * The tab and filter live in the URL, so back from a ticket lands here.
 */
export default function Bildirimler() {
  const navigate = useNavigate()
  const [params, setParams] = useSearchParams()
  const okunmamisQ = useOkunmamislar()
  const okundu = useHepsiniOkundu()

  // The unread rows as the screen opened: the counts and the dots. Taken
  // once, because the screen marks everything read right after.
  const [anlik, setAnlik] = useState<{ id: string; tur: BildirimTur }[] | null>(null)
  const isaretlendi = useRef(false)
  useEffect(() => {
    const l = okunmamisQ.data
    if (!l || isaretlendi.current) return
    isaretlendi.current = true
    setAnlik(l)
    // Fire-and-forget: a failure must not stop anyone reading.
    if (l.length > 0) okundu.mutate()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [okunmamisQ.data])

  const okunmamisIdler = useMemo(() => new Set((anlik ?? []).map((o) => o.id)), [anlik])
  const sayilar = bolumSayilari(anlik ?? [])

  const bolumParam = params.get('bolum') as BildirimBolum | null
  const bolum: BildirimBolum =
    bolumParam && BOLUMLER.some((b) => b.key === bolumParam) ? bolumParam : ilkBolum(anlik ?? [])
  const filtre = params.get('filtre')
  const turler = filtreTurleri(bolum, filtre)
  const { data: liste = [], isPending, error, refetch } = useBildirimler(turler)

  const sec = (b: BildirimBolum, f: string | null) => {
    const yeni = new URLSearchParams()
    yeni.set('bolum', b)
    if (f) yeni.set('filtre', f)
    setParams(yeni, { replace: true })
  }

  // Tümü (owner 15.12, "B"): grouped under the tab's filter names, each
  // group newest first. A single filter: one header per Istanbul day.
  const tumu = !FILTRELER[bolum].some((f) => f.key === filtre)
  const bugun = istanbulGun()
  const gunler: { gun: string; baslik: string; satirlar: Bildirim[] }[] = []
  for (const b of liste) {
    const g = istanbulGun(new Date(b.created_at))
    const son = gunler[gunler.length - 1]
    if (son && son.gun === g) son.satirlar.push(b)
    else gunler.push({ gun: g, baslik: gunBasligi(b.created_at), satirlar: [b] })
  }
  const bolumlerListe: { key: string; baslik: string; Ik: Simge | null; sayi: number | null; satirlar: Bildirim[] }[] = tumu
    ? tumuGruplari(bolum, liste).map((g) => ({
        key: g.filtre.key,
        baslik: g.filtre.etiket,
        Ik: SIMGE[g.filtre.key] ?? IconZil,
        sayi: g.satirlar.length,
        satirlar: g.satirlar,
      }))
    : gunler.map((g) => ({ key: g.gun, baslik: g.baslik, Ik: null, sayi: null, satirlar: g.satirlar }))

  return (
    <div>
      <ScreenHeader title="Bildirimler" back="/gise" zil={false} />

      <div className="px-5">
        {/* Owner 15.12: three separate buttons like Gişe's İçeride / Çıkanlar
            (FiltreChip's look), never one merged segmented bar. */}
        <div className="flex gap-2" role="tablist">
          {BOLUMLER.map((b) => {
            const aktif = b.key === bolum
            return (
              <button
                key={b.key}
                type="button"
                role="tab"
                aria-selected={aktif}
                onClick={() => sec(b.key, null)}
                className={[
                  'flex min-h-[44px] flex-1 items-center justify-center gap-1.5 rounded-chip px-2 text-body font-medium transition-colors',
                  aktif ? 'bg-ink text-bg' : 'bg-field text-soft',
                ].join(' ')}
              >
                {b.etiket}
                {sayilar[b.key] > 0 && (
                  <span className="min-w-[20px] rounded-full bg-accent px-1.5 text-center text-micro leading-5 font-bold text-accent-ink tnum">
                    {sayilar[b.key] > 99 ? '99+' : sayilar[b.key]}
                  </span>
                )}
              </button>
            )
          })}
        </div>
      </div>

      {/* Filters scroll sideways at 360 px rather than wrap. */}
      <div className="-mb-1 flex gap-2 overflow-x-auto px-5 pt-3 pb-3 [scrollbar-width:none]">
        {[{ key: null as string | null, etiket: 'Tümü' }, ...FILTRELER[bolum]].map((f) => {
          const aktif = (filtre ?? null) === f.key || (f.key === null && !FILTRELER[bolum].some((x) => x.key === filtre))
          return (
            <button
              key={f.key ?? 'tumu'}
              type="button"
              aria-pressed={aktif}
              onClick={() => sec(bolum, f.key)}
              className={[
                'min-h-[44px] shrink-0 rounded-full px-4 text-label font-medium whitespace-nowrap',
                aktif ? 'bg-accent-soft font-semibold text-accent' : 'border border-border bg-surface text-soft',
              ].join(' ')}
            >
              {f.etiket}
            </button>
          )
        })}
      </div>

      <div className="px-5">
        <ListeDurumu
          pending={isPending}
          error={error}
          onRetry={() => void refetch()}
          empty={liste.length === 0}
          bos={
            <EmptyState
              icon={<IconZil size={44} />}
              title="Burada bildirim yok"
              hint="Yeni bildirimler geldikçe bu bölümde görünür."
            />
          }
        >
          {bolumlerListe.map((g) => (
            <section key={g.key} className="mb-4">
              <h2 className="mb-2 flex items-center gap-2 text-label font-semibold text-faint">
                {g.Ik && <g.Ik size={17} />}
                {g.baslik}
                {g.sayi !== null && <span className="ml-auto font-medium tnum">{g.sayi}</span>}
              </h2>
              <div className="space-y-2">
                {g.satirlar.map((b) => {
                  const yeni = okunmamisIdler.has(b.id)
                  const k = kartMetni(b, formatTL)
                  const S = simgesi(b)
                  return (
                    <button
                      key={b.id}
                      type="button"
                      disabled={!b.link}
                      onClick={() => b.link && navigate(bildirimLinki(b.tur, b.link))}
                      className="flex w-full items-start gap-3 rounded-card bg-surface p-3 text-left shadow-raised disabled:cursor-default"
                    >
                      <span
                        className={`flex size-11 shrink-0 items-center justify-center rounded-field ${TON[b.tur] ?? 'bg-field text-soft'}`}
                      >
                        <S size={22} />
                      </span>
                      <span className="min-w-0 flex-1">
                        <span className="flex items-baseline gap-2">
                          <span
                            className={`min-w-0 flex-1 text-body leading-snug ${yeni ? 'font-semibold text-ink' : 'font-medium text-soft'}`}
                          >
                            {k.baslik}
                          </span>
                          <span className="shrink-0 text-micro text-faint tnum">
                            {tumu && istanbulGun(new Date(b.created_at)) !== bugun
                              ? formatGoreceli(b.created_at)
                              : formatSaat(b.created_at)}
                          </span>
                        </span>
                        {k.govde && (
                          <span className="mt-0.5 block text-label leading-snug whitespace-pre-line text-soft">
                            {k.govde}
                          </span>
                        )}
                      </span>
                      {yeni && <span className="mt-2 size-2.5 shrink-0 rounded-full bg-accent" aria-label="Yeni" />}
                    </button>
                  )
                })}
              </div>
            </section>
          ))}
        </ListeDurumu>
      </div>
    </div>
  )
}
