import { useMemo, useState } from 'react'
import { useEkranDurumu } from '../../lib/useEkranDurumu'
import {
  Button,
  Card,
  EmptyState,
  Input,
  ListeDurumu,
  ScreenHeader,
} from '../../components/ui/primitives'
import { FormModal } from '../../components/ui/FormModal'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { useMisafirEkle, useMisafirGuncelle, useMisafirler, useMisafirSil } from './api'
import {
  misafirAra,
  misafirGirdisi,
  misafirHataMetni,
  misafirSirala,
  misafirUcretMetni,
  type MisafirFormu,
  type MisafirGirdi,
} from './liste'
import { formatPlaka, normalizePlaka, plakaGecerli } from '../../lib/plaka'
import { formatTL, kurusToInput, parseTLToKurus } from '../../lib/money'
import { formatTel, normalizeTel, telGonderilebilir } from '../../lib/telefon'
import { rpcErrorText } from '../../lib/errors'
import { IconAra, IconArti, IconCop, IconMisafir } from '../../components/ui/icons'
import type { Misafir } from '../../lib/types'

const YARDIM = { normalizePlaka, plakaGecerli, parseTLToKurus, normalizeTel, telGonderilebilir }
const BOS: MisafirFormu = { plaka: '', ad: '', tel: '', ucret: '', notlar: '' }

/**
 * Misafirler (097, owner 29.11): plates that pay one fixed price per visit
 * instead of the tariff (0 TL = nothing). Yönetici only — the route sits in
 * YoneticiRotalari and RLS refuses everyone else. A–Z by plate; tap a row to
 * edit everything, the plate included, or delete it.
 */
export default function MisafirListe() {
  const [sorgu, setSorgu] = useEkranDurumu('misafir.q', '')
  const { data: liste = [], isPending, error, refetch } = useMisafirler()
  const gorunen = useMemo(() => misafirSirala(misafirAra(liste, sorgu)), [liste, sorgu])

  const ekle = useMisafirEkle()
  const guncelle = useMisafirGuncelle()
  const sil = useMisafirSil()

  // One form for both: `duzenlenen` null = "Yeni misafir".
  const [acik, setAcik] = useState(false)
  const [duzenlenen, setDuzenlenen] = useState<Misafir | null>(null)
  const [form, setForm] = useState<MisafirFormu>(BOS)
  const [hata, setHata] = useState<string | null>(null)
  // A new guest is read back before it is saved (the abonman pattern).
  const [onay, setOnay] = useState<MisafirGirdi | null>(null)
  const [onayHata, setOnayHata] = useState<string | null>(null)
  const [silAcik, setSilAcik] = useState(false)
  const [silHata, setSilHata] = useState<string | null>(null)

  const alan = (k: keyof MisafirFormu) => (v: string) => setForm((f) => ({ ...f, [k]: v }))

  function yeniAc() {
    setDuzenlenen(null)
    setForm(BOS)
    setHata(null)
    setAcik(true)
  }

  function duzenleAc(m: Misafir) {
    setDuzenlenen(m)
    setForm({
      plaka: m.plaka,
      ad: m.musteri_ad,
      tel: m.musteri_tel ?? '',
      ucret: kurusToInput(m.ucret_kurus),
      notlar: m.notlar ?? '',
    })
    setHata(null)
    setAcik(true)
  }

  return (
    <div>
      <ScreenHeader
        title="Misafirler"
        back="/yonetim"
        right={
          <button
            type="button"
            onClick={yeniAc}
            aria-label="Misafir ekle"
            className="flex size-11 items-center justify-center rounded-chip bg-accent text-accent-ink"
          >
            <IconArti size={20} />
          </button>
        }
      />

      <div className="space-y-3 px-5">
        <div className="relative">
          <IconAra
            size={20}
            className="pointer-events-none absolute top-1/2 left-4 -translate-y-1/2 text-faint"
          />
          <Input
            label="Plaka veya isim ara"
            hideLabel
            value={sorgu}
            onChange={(e) => setSorgu(e.target.value)}
            placeholder="Plaka, isim"
            autoCorrect="off"
            spellCheck={false}
            className="pl-11"
          />
        </div>

        <ListeDurumu
          pending={isPending}
          error={error}
          onRetry={() => void refetch()}
          empty={liste.length === 0}
          bos={
            <EmptyState
              icon={<IconMisafir size={44} />}
              title="Misafir yok"
              hint="Sabit ücretle girecek plakaları buradan ekleyin; girişte tanınırlar."
            />
          }
        >
          {gorunen.length === 0 ? (
            <EmptyState icon={<IconAra size={44} />} title="Sonuç yok" hint="Başka bir plaka ya da isim deneyin." />
          ) : (
            <div className="space-y-2">
              {gorunen.map((m) => (
                <Card key={m.id} as="div">
                  <button type="button" onClick={() => duzenleAc(m)} className="w-full text-left">
                    <div className="flex items-baseline justify-between gap-3">
                      <span className="min-w-0 truncate text-lead font-semibold tracking-wide text-ink tnum">
                        {formatPlaka(m.plaka)}
                      </span>
                      <span
                        className={[
                          'shrink-0 text-lead font-bold tnum',
                          m.ucret_kurus === 0 ? 'text-success' : 'text-ink',
                        ].join(' ')}
                      >
                        {misafirUcretMetni(m.ucret_kurus, formatTL)}
                      </span>
                    </div>
                    <p className="mt-1 truncate text-label text-faint tnum">
                      {[m.musteri_ad || 'İsimsiz', m.musteri_tel ? formatTel(m.musteri_tel) : null, m.notlar]
                        .filter(Boolean)
                        .join(' · ')}
                    </p>
                  </button>
                </Card>
              ))}
            </div>
          )}
        </ListeDurumu>
      </div>

      <FormModal
        open={acik}
        onOpenChange={setAcik}
        title={duzenlenen ? 'Misafiri düzenle' : 'Yeni misafir'}
        submitLabel={duzenlenen ? 'Kaydet' : 'Ekle'}
        loading={guncelle.isPending}
        error={hata}
        onSubmit={() => {
          const s = misafirGirdisi(form, YARDIM)
          if (s.hata !== undefined) {
            setHata(s.hata)
            return
          }
          setHata(null)
          if (!duzenlenen) {
            // One box at a time: the form steps aside for the read-back.
            setOnayHata(null)
            setOnay(s.girdi)
            setAcik(false)
            return
          }
          guncelle
            .mutateAsync({ id: duzenlenen.id, ...s.girdi })
            .then(() => setAcik(false))
            .catch((e) => setHata(misafirHataMetni(e, rpcErrorText)))
        }}
      >
        <Input
          label="Plaka"
          value={form.plaka}
          onChange={(e) => alan('plaka')(normalizePlaka(e.target.value))}
          placeholder="34ABC123"
          autoCapitalize="characters"
          className="tracking-widest tnum"
        />
        <Input label="Müşteri adı" value={form.ad} onChange={(e) => alan('ad')(e.target.value)} maxLength={80} />
        <Input
          label="Telefon (isteğe bağlı)"
          value={form.tel}
          onChange={(e) => alan('tel')(e.target.value)}
          inputMode="tel"
          placeholder="5XXXXXXXXX"
          maxLength={14}
        />
        <Input
          label="Sabit ücret (₺)"
          value={form.ucret}
          onChange={(e) => alan('ucret')(e.target.value)}
          inputMode="decimal"
          placeholder="0"
          hint="Her girişte bu ücret alınır; 0 ise ödeme alınmaz."
        />
        <Input
          label="Not (isteğe bağlı)"
          value={form.notlar}
          onChange={(e) => alan('notlar')(e.target.value)}
          maxLength={200}
        />
        {duzenlenen && (
          <Button
            type="button"
            variant="danger"
            block
            onClick={() => {
              // One box at a time: the form steps aside, and comes back on "Vazgeç".
              setSilHata(null)
              setAcik(false)
              setSilAcik(true)
            }}
          >
            <IconCop size={18} />
            Misafiri sil
          </Button>
        )}
      </FormModal>

      <ConfirmDialog
        open={onay !== null}
        onOpenChange={(o) => {
          if (o || ekle.isPending) return
          setOnay(null)
          setAcik(true)
        }}
        title="Misafir eklensin mi?"
        description={
          onay && (
            <>
              <span className="block text-title font-semibold tracking-wide text-ink tnum">
                {formatPlaka(onay.plaka)}
              </span>
              {onay.musteri_ad && <span className="mt-1 block">{onay.musteri_ad}</span>}
              <span className="mt-1 block font-semibold text-warn tnum">
                {onay.ucret_kurus === 0
                  ? 'Ödeme alınmaz'
                  : `Her girişte ${formatTL(onay.ucret_kurus)}`}
              </span>
            </>
          )
        }
        confirmLabel="Ekle"
        loading={ekle.isPending}
        error={onayHata}
        onConfirm={() => {
          if (!onay || ekle.isPending) return
          setOnayHata(null)
          ekle
            .mutateAsync(onay)
            .then(() => setOnay(null))
            .catch((e) => setOnayHata(misafirHataMetni(e, rpcErrorText)))
        }}
      />

      <ConfirmDialog
        open={silAcik}
        onOpenChange={(o) => {
          if (o || sil.isPending) return
          setSilAcik(false)
          setAcik(true)
        }}
        tone="danger"
        title="Misafiri sil"
        description={
          duzenlenen &&
          `${formatPlaka(duzenlenen.plaka)} listeden çıkar; sonraki girişleri tarifeden ücretlenir. İçerideki bileti değişmez.`
        }
        confirmLabel="Sil"
        loading={sil.isPending}
        error={silHata}
        onConfirm={() => {
          if (!duzenlenen) return
          void sil
            .mutateAsync(duzenlenen.id)
            .then(() => {
              setSilAcik(false)
              setDuzenlenen(null)
            })
            .catch((e) => setSilHata(rpcErrorText(e, 'Misafir silinemedi.')))
        }}
      />
    </div>
  )
}
