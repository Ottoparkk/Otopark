import { useState, type ReactNode } from 'react'
import { Button, Card, EmptyState, Input, ListeDurumu } from '../../components/ui/primitives'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { KimSatirlari } from '../../components/ui/KimSatirlari'
import { IconKasa } from '../../components/ui/icons'
import { formatTL } from '../../lib/money'
import { formatTam } from '../../lib/dates'
import { rpcErrorText } from '../../lib/errors'
import { kararKisileri } from '../../lib/kimYapti'
import { type Karar } from '../finans/kararlar'
import {
  useKasaDuzeltmeOnayla,
  useKasaDuzeltmeReddet,
  useKasaSayimOnayla,
  useKasaSayimReddet,
  useKasaSayimTalepleri,
  type KasaSayimTalebi,
} from '../rapor/api'
import { farkRengi } from '../rapor/SayimParcalari'
import { gunBasligi } from '../rapor/takvim'
import { gunlereBol } from './gunler'
import { GunluListe, Satir } from './parcalar'

/**
 * Sorunlu olaylar › Onaylar › Kasa sayımı (123): Personel's daily till count
 * and its corrections, waiting for the Yönetici. Yönetici only — the four
 * decision RPCs refuse anyone else; this screen only mirrors that.
 */

/** "5 Aralık Cumartesi" — the day a count belongs to. */
function gunMetni(gun: string): string {
  return gunBasligi(gun, gun).alt
}

const TUR_ETIKETI = { SAYIM: 'Kasa sayımı', DUZELTME: 'Sayım düzeltmesi' } as const

/** 0 = "Tutuyor" (green); anything else the signed amount (a shortfall reads red). */
function FarkMetni({ kurus }: { kurus: number | null | undefined }) {
  if (kurus === null || kurus === undefined) return <span>—</span>
  if (kurus === 0) return <span className="font-bold text-success">Tutuyor</span>
  return (
    <span className={`font-semibold ${farkRengi(kurus)}`}>
      {kurus > 0 ? '+' : ''}
      {formatTL(kurus)}
    </span>
  )
}

function Kalem({ k, children }: { k: string; children: ReactNode }) {
  return (
    <div className="flex items-baseline justify-between gap-3">
      <span className="text-label text-faint">{k}</span>
      <span className="text-right text-body font-medium text-ink tnum">{children}</span>
    </div>
  )
}

function Not({ metin }: { metin: string | null | undefined }) {
  return metin ? <p className="mt-3 rounded-field bg-field px-3 py-2 text-label text-soft">{metin}</p> : null
}

/** The waiting list: one card per count / correction, newest day first. */
export function KasaSayimBekleyen({
  ad,
  onSonuc,
}: {
  ad: (id: string | null | undefined) => string
  onSonuc: (m: string | null) => void
}) {
  const q = useKasaSayimTalepleri()
  const gunler = gunlereBol<KasaSayimTalebi>(q.data ?? [], (t) => t.istek_at)

  const sayimOnayla = useKasaSayimOnayla()
  const sayimReddet = useKasaSayimReddet()
  const duzeltmeOnayla = useKasaDuzeltmeOnayla()
  const duzeltmeReddet = useKasaDuzeltmeReddet()

  const [soru, setSoru] = useState<{ t: KasaSayimTalebi; karar: 'ONAY' | 'RET' } | null>(null)
  const [sebep, setSebep] = useState('')
  const [hata, setHata] = useState<string | null>(null)

  function kapat() {
    setSoru(null)
    setSebep('')
    setHata(null)
  }

  const duzeltme = soru?.t.tur === 'DUZELTME'
  const mut = soru
    ? soru.t.tur === 'SAYIM'
      ? soru.karar === 'ONAY'
        ? sayimOnayla
        : sayimReddet
      : soru.karar === 'ONAY'
        ? duzeltmeOnayla
        : duzeltmeReddet
    : null

  function karar() {
    if (!soru) return
    setHata(null)
    const { t, karar: k } = soru
    const is =
      t.tur === 'SAYIM'
        ? k === 'ONAY'
          ? sayimOnayla.mutateAsync(t.id).then(() => 'Sayım onaylandı.')
          : sayimReddet.mutateAsync({ id: t.id, sebep }).then(() => 'Sayım reddedildi.')
        : k === 'ONAY'
          ? duzeltmeOnayla.mutateAsync(t.id).then(() => 'Düzeltme onaylandı.')
          : duzeltmeReddet.mutateAsync({ id: t.id, sebep }).then(() => 'Düzeltme reddedildi.')
    void is
      .then((m) => {
        kapat()
        onSonuc(m)
      })
      .catch((e) => setHata(rpcErrorText(e, k === 'ONAY' ? 'Onaylanamadı.' : 'Reddedilemedi.')))
  }

  function sor(t: KasaSayimTalebi, k: 'ONAY' | 'RET') {
    setSebep('')
    setHata(null)
    onSonuc(null)
    setSoru({ t, karar: k })
  }

  const tutar = soru ? (soru.t.yeni_kurus ?? soru.t.sayilan_kurus) : 0

  return (
    <>
      <ListeDurumu
        pending={q.isPending}
        error={q.error}
        onRetry={() => void q.refetch()}
        empty={gunler.length === 0}
        bos={<EmptyState icon={<IconKasa size={22} />} title="Sayım isteği yok" />}
      >
        <GunluListe
          gunler={gunler}
          anahtar={(t) => t.tur + t.id}
          satir={(t) => (
            <KasaSayimKarti t={t} ad={ad(t.isteyen_id)} onOnay={() => sor(t, 'ONAY')} onRet={() => sor(t, 'RET')} />
          )}
        />
      </ListeDurumu>

      <ConfirmDialog
        open={soru?.karar === 'ONAY'}
        onOpenChange={kapat}
        title={duzeltme ? 'Düzeltme onaylansın mı?' : 'Sayım onaylansın mı?'}
        description={soru ? `${gunMetni(soru.t.gun)} · ${formatTL(tutar)}. Personele bildirilir.` : ''}
        confirmLabel="Onayla"
        loading={mut?.isPending ?? false}
        error={hata}
        onConfirm={karar}
      />

      <ConfirmDialog
        open={soru?.karar === 'RET'}
        onOpenChange={kapat}
        title={duzeltme ? 'Düzeltmeyi reddet' : 'Sayımı reddet'}
        description={duzeltme ? 'Eski tutar kalır; personele bildirilir.' : 'Gün yeniden sayılabilir; personele bildirilir.'}
        confirmLabel="Reddet"
        tone="danger"
        loading={mut?.isPending ?? false}
        error={hata}
        onConfirm={karar}
      >
        <Input
          label="Sebep (isteğe bağlı)"
          value={sebep}
          onChange={(e) => setSebep(e.target.value)}
          placeholder="Personele bildirilir"
          maxLength={200}
        />
      </ConfirmDialog>
    </>
  )
}

/** Board "Yonetici-onaylar": the day + kind, time, who asked, the figures, Onayla / Reddet. */
function KasaSayimKarti({
  t,
  ad,
  onOnay,
  onRet,
}: {
  t: KasaSayimTalebi
  ad: string
  onOnay: () => void
  onRet: () => void
}) {
  const duzeltme = t.tur === 'DUZELTME'
  const eskiFark = duzeltme && t.onceki_kurus !== null ? t.onceki_kurus - t.beklenen_kurus : null
  return (
    <Card>
      <p className="truncate text-body font-semibold text-ink">
        {gunMetni(t.gun)}
        <span className="ml-2 text-label font-medium text-faint">{TUR_ETIKETI[t.tur]}</span>
      </p>
      <p className="mt-0.5 text-label text-faint tnum">{formatTam(t.istek_at)}</p>
      <KimSatirlari className="mt-1" satirlar={[{ etiket: 'İsteyen', ad, zaman: null }]} />

      <div className="mt-3 space-y-1.5 border-t border-divider pt-3">
        {duzeltme ? (
          <>
            <Kalem k="Kaydedilen">
              <s className="text-faint">{formatTL(t.onceki_kurus ?? t.sayilan_kurus)}</s>
            </Kalem>
            <Kalem k="Yeni tutar">
              <span className="font-semibold">{formatTL(t.yeni_kurus ?? t.sayilan_kurus)}</span>
            </Kalem>
          </>
        ) : (
          <Kalem k="Sayılan">
            <span className="font-semibold">{formatTL(t.sayilan_kurus)}</span>
          </Kalem>
        )}
        <Satir k="Olması gereken" v={formatTL(t.beklenen_kurus)} />
        <Kalem k="Fark">
          {eskiFark !== null && eskiFark !== t.fark_kurus ? (
            <>
              <FarkMetni kurus={eskiFark} /> <span className="text-faint">→</span> <FarkMetni kurus={t.fark_kurus} />
            </>
          ) : (
            <FarkMetni kurus={t.fark_kurus} />
          )}
        </Kalem>
      </div>

      <Not metin={duzeltme ? t.sebep : t.notlar} />

      <div className="mt-4 flex items-center gap-2">
        <Button className="flex-1" onClick={onOnay}>
          Onayla
        </Button>
        <Button variant="secondary" onClick={onRet}>
          Reddet
        </Button>
      </div>
    </Card>
  )
}

/** A decided count / correction (the Onaylanan and Reddedilen tabs). */
export function KasaKararKarti({ k, ad }: { k: Karar; ad: (id: string | null) => string }) {
  const duzeltme = k.kasa_tur === 'DUZELTME'
  return (
    <Card>
      <p className="truncate text-body font-semibold text-ink">
        {k.gun ? gunMetni(k.gun) : 'Gün yok'}
        <span className="ml-2 text-label font-medium text-faint">
          {duzeltme ? TUR_ETIKETI.DUZELTME : TUR_ETIKETI.SAYIM}
        </span>
      </p>
      <KimSatirlari
        className="mt-1"
        satirlar={kararKisileri({
          sonuc: k.sonuc,
          karar_at: k.karar_at,
          isteyen: k.talep_eden ? ad(k.talep_eden) : null,
          karar_veren: k.karar_veren ? ad(k.karar_veren) : null,
        })}
      />
      <div className="mt-3 space-y-1.5 border-t border-divider pt-3">
        {duzeltme ? (
          <>
            {k.onceki !== null && k.onceki !== undefined && (
              <Kalem k="Kaydedilen">
                <s className="text-faint">{formatTL(k.onceki)}</s>
              </Kalem>
            )}
            <Kalem k="Yeni tutar">
              <span className="font-semibold">{k.yeni === null || k.yeni === undefined ? '—' : formatTL(k.yeni)}</span>
            </Kalem>
          </>
        ) : (
          <Kalem k="Sayılan">
            <span className="font-semibold">{k.sayilan === null || k.sayilan === undefined ? '—' : formatTL(k.sayilan)}</span>
          </Kalem>
        )}
        <Satir k="Olması gereken" v={k.beklenen === null || k.beklenen === undefined ? '—' : formatTL(k.beklenen)} />
        <Kalem k="Fark">
          <FarkMetni kurus={k.fark} />
        </Kalem>
      </div>
      <Not metin={k.sebep} />
      {k.ret_sebep && <p className="mt-2 text-label text-danger">Ret sebebi: {k.ret_sebep}</p>}
    </Card>
  )
}
