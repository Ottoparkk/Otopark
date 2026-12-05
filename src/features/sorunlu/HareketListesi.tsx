import { useState, type ReactNode } from 'react'
import { useNavigate } from 'react-router'
import { useEkranDurumu } from '../../lib/useEkranDurumu'
import { Button, Card, Chip, EmptyState, Input, ListeDurumu } from '../../components/ui/primitives'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { FiltreChip } from '../../components/ui/FiltreChip'
import { KimSatirlari } from '../../components/ui/KimSatirlari'
import { IconAraba, IconCikis, IconKalem, IconTakvim } from '../../components/ui/icons'
import { BiletFoto } from '../gise/components'
import { formatTL } from '../../lib/money'
import { formatTam } from '../../lib/dates'
import { formatPlaka } from '../../lib/plaka'
import { rpcErrorText } from '../../lib/errors'
import { ODEME_ETIKET, type OdemeYontemi } from '../../lib/types'
import { gunlereBol } from './gunler'
import { GunluListe, Satir } from './parcalar'
import { useHareketGeriAl, useHareketler } from './api'
import {
  geriAlUyarilari,
  hareketSatirlari,
  hareketSebebi,
  type Bicim,
  type GeriAlUyarisi,
  type Hareket,
  type HareketTur,
} from './hareketler'

/**
 * Sorunlu olaylar › Hareketler (owner 05.12, 119). Otopark ücreti, Anlaşmalı
 * fiyat, Ücret değişikliği and Çıkışı düzelt apply at once, whoever makes
 * them; here the Yönetici sees everyone's changes of the last 7 days and can
 * undo one ("İptal et"). Undoing asks up to three times (owner): a fiş was
 * printed, money was taken, and always "emin misiniz".
 */
type Filtre = 'TUMU' | HareketTur

const FILTRELER: [Filtre, string][] = [
  ['TUMU', 'Tümü'],
  ['OTOPARK', 'Otopark'],
  ['ANLASMA', 'Anlaşma'],
  ['UCRET', 'Ücret'],
  ['CIKIS', 'Çıkış'],
]

const TUR_ADI: Record<HareketTur, string> = {
  OTOPARK: 'Otopark ücreti kaldırma',
  ANLASMA: 'Anlaşmalı fiyat',
  UCRET: 'Ücret değişikliği',
  CIKIS: 'Çıkış düzenlemesi',
}

const TUR_IKONU: Record<HareketTur, ReactNode> = {
  OTOPARK: <IconAraba size={22} />,
  ANLASMA: <IconTakvim size={22} />,
  UCRET: <IconKalem size={22} />,
  CIKIS: <IconCikis size={22} />,
}

const BICIM: Bicim = {
  tl: formatTL,
  saat: formatTam,
  odeme: (y) => ODEME_ETIKET[y as OdemeYontemi] ?? y,
}

const UYARI: Record<GeriAlUyarisi, { baslik: string; aciklama: string }> = {
  FIS: { baslik: 'Bunun için fiş çıkarılmış.', aciklama: 'Fişteki tutar artık geçerli olmaz.' },
  TAHSILAT: { baslik: 'Tahsilat alınmış.', aciklama: 'Eksik kalan borç olur, fazlası iade edilir.' },
  EMIN: { baslik: 'Değişiklik geri alınsın mı?', aciklama: 'Bilet değişiklikten önceki hâline döner.' },
}

export function Hareketler() {
  const q = useHareketler(7)
  const geriAl = useHareketGeriAl()
  const navigate = useNavigate()
  const [filtre, setFiltre] = useEkranDurumu<Filtre>(
    'sorunlu.hareket',
    'TUMU',
    FILTRELER.map(([f]) => f),
  )
  const [soru, setSoru] = useState<{ h: Hareket; adim: number } | null>(null)
  const [sebep, setSebep] = useState('')
  const [hata, setHata] = useState<string | null>(null)
  const [sonuc, setSonuc] = useState<string | null>(null)

  const liste = (q.data ?? []).filter((h) => filtre === 'TUMU' || h.tur === filtre)
  const gunler = gunlereBol<Hareket>(liste, (h) => h.degisim_at)

  const uyarilar = soru ? geriAlUyarilari(soru.h) : []
  const uyari = soru ? uyarilar[soru.adim] : undefined
  const son = soru ? soru.adim === uyarilar.length - 1 : false

  function kapat() {
    if (geriAl.isPending) return
    setSoru(null)
    setSebep('')
    setHata(null)
  }

  function ilerle() {
    if (!soru) return
    if (!son) {
      setSoru({ h: soru.h, adim: soru.adim + 1 })
      return
    }
    setHata(null)
    geriAl
      .mutateAsync({ id: soru.h.hareket_id, sebep })
      .then((r) => {
        const plaka = formatPlaka(soru.h.plaka)
        setSoru(null)
        setSebep('')
        setSonuc(
          `${plaka}: değişiklik geri alındı.` + (r && r.iade_kurus > 0 ? ` ${formatTL(r.iade_kurus)} iade edildi.` : ''),
        )
      })
      .catch((e) => setHata(rpcErrorText(e, 'Geri alınamadı.')))
  }

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap gap-2" role="group" aria-label="Değişiklik türü">
        {FILTRELER.map(([f, etiket]) => (
          <FiltreChip
            key={f}
            aktif={filtre === f}
            onClick={() => {
              setFiltre(f)
              setSonuc(null)
            }}
            etiket={etiket}
          />
        ))}
      </div>

      {sonuc && <p className="text-body text-success">{sonuc}</p>}

      <ListeDurumu
        pending={q.isPending}
        error={q.error}
        onRetry={() => void q.refetch()}
        empty={gunler.length === 0}
        bos={
          <EmptyState
            icon={filtre === 'TUMU' ? <IconKalem size={22} /> : TUR_IKONU[filtre]}
            title="Son 7 günde değişiklik yok"
          />
        }
      >
        <GunluListe
          gunler={gunler}
          anahtar={(h) => String(h.hareket_id)}
          satir={(h) => (
            <HareketKarti
              h={h}
              onBilet={() => navigate(`/gise/bilet/${h.bilet_id}`)}
              onGeriAl={() => {
                setSonuc(null)
                setHata(null)
                setSebep('')
                setSoru({ h, adim: 0 })
              }}
            />
          )}
        />
        {(q.data?.length ?? 0) >= 300 && (
          <p className="pt-3 text-center text-label text-faint">Son 300 değişiklik gösteriliyor.</p>
        )}
      </ListeDurumu>

      <ConfirmDialog
        open={Boolean(uyari)}
        onOpenChange={kapat}
        title={uyari ? UYARI[uyari].baslik : ''}
        description={
          soru && uyari ? `${formatPlaka(soru.h.plaka)} — ${UYARI[uyari].aciklama}` : undefined
        }
        confirmLabel={son ? 'İptal et' : 'Devam'}
        cancelLabel="Vazgeç"
        tone={son ? 'danger' : undefined}
        loading={geriAl.isPending}
        error={son ? hata : null}
        onConfirm={ilerle}
      >
        {son && (
          <Input
            label="Sebep (isteğe bağlı)"
            value={sebep}
            onChange={(e) => setSebep(e.target.value)}
            placeholder="Değişikliği yapana bildirilir"
            maxLength={200}
          />
        )}
      </ConfirmDialog>
    </div>
  )
}

function HareketKarti({ h, onBilet, onGeriAl }: { h: Hareket; onBilet: () => void; onGeriAl: () => void }) {
  const satirlar = hareketSatirlari(h.tur, h.detay, BICIM)
  const sebep = hareketSebebi(h.detay)
  return (
    <Card>
      <div className="mb-3">
        <BiletFoto bilet={h} />
      </div>
      <p className="truncate text-body font-semibold text-ink">
        {formatPlaka(h.plaka)}
        <span className="ml-2 text-label font-medium text-faint">{TUR_ADI[h.tur]}</span>
      </p>
      <p className="mt-0.5 text-label text-faint tnum">{formatTam(h.degisim_at)}</p>
      <KimSatirlari className="mt-1" satirlar={[{ etiket: 'Yapan', ad: h.yapan || 'Bilinmiyor', zaman: null }]} />

      {satirlar.length > 0 && (
        <div className="mt-3 space-y-1.5 border-t border-divider pt-3">
          {satirlar.map((s) => (
            <Satir key={s.k} k={s.k} v={s.v} />
          ))}
        </div>
      )}
      {sebep && <p className="mt-3 rounded-field bg-field px-3 py-2 text-label text-soft">{sebep}</p>}

      {h.geri_alindi ? (
        <div className="mt-3 space-y-1">
          <Chip tone="neutral" size="sm">
            Geri alındı
          </Chip>
          <KimSatirlari
            satirlar={[{ etiket: 'Geri alan', ad: h.geri_alan || 'Bilinmiyor', zaman: h.geri_at }]}
          />
          {h.geri_sebep && <p className="text-label text-faint">Sebep: {h.geri_sebep}</p>}
        </div>
      ) : h.engel ? (
        <p className="mt-3 text-label text-faint">{h.engel}</p>
      ) : null}

      <div className="mt-4 flex items-center gap-2">
        {!h.geri_alindi && !h.engel && (
          <Button variant="danger" className="flex-1" onClick={onGeriAl}>
            İptal et
          </Button>
        )}
        <Button variant="secondary" className={h.geri_alindi || h.engel ? 'flex-1' : ''} onClick={onBilet}>
          Bilet
        </Button>
      </div>
    </Card>
  )
}
