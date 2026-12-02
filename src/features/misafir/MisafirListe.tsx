import { useMemo, useState } from 'react'
import { useEkranDurumu } from '../../lib/useEkranDurumu'
import {
  Button,
  Card,
  Chip,
  EmptyState,
  Input,
  ListeDurumu,
  ScreenHeader,
  SegmentedControl,
} from '../../components/ui/primitives'
import { FormModal } from '../../components/ui/FormModal'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { useMisafirEkle, useMisafirGuncelle, useMisafirler, useMisafirSil } from './api'
import {
  misafirAra,
  misafirEtiketi,
  misafirGirdisi,
  misafirHataMetni,
  misafirSekmesi,
  misafirSirala,
  misafirTuru,
  misafirUcretMetni,
  type MisafirFormu,
  type MisafirGirdi,
  type MisafirTuru,
} from './liste'
import { formatPlaka, normalizePlaka, plakaGecerli } from '../../lib/plaka'
import { formatTL, kurusToInput, parseTLToKurus } from '../../lib/money'
import { formatTel, normalizeTel, telGonderilebilir } from '../../lib/telefon'
import { rpcErrorText } from '../../lib/errors'
import { IconAra, IconArti, IconCop, IconMisafir } from '../../components/ui/icons'
import type { Misafir } from '../../lib/types'

const YARDIM = { normalizePlaka, plakaGecerli, parseTLToKurus, normalizeTel, telGonderilebilir }
const BOS: MisafirFormu = { plaka: '', ad: '', tel: '', ucret: '', notlar: '' }
const TURLER: { value: MisafirTuru; label: string }[] = [
  { value: 'SABIT', label: 'Sabit ücretli' },
  { value: 'MISAFIR', label: 'Misafir' },
]
const AD: Record<MisafirTuru, string> = { SABIT: 'sabit ücretli', MISAFIR: 'misafir' }
const BOS_SEKME: Record<MisafirTuru, { title: string; hint: string }> = {
  SABIT: { title: 'Sabit ücretli yok', hint: 'Her girişte aynı ücreti ödeyecek plakaları + ile ekleyin.' },
  MISAFIR: { title: 'Misafir yok', hint: 'Ücret alınmayacak plakaları + ile ekleyin.' },
}

/**
 * Misafirler (097, owner 29.11): plates that pay one fixed price per visit
 * instead of the tariff. Yönetici only — the route sits in YoneticiRotalari
 * and RLS refuses everyone else. A–Z by plate; tap a row to edit everything,
 * the plate included, or delete it.
 *
 * Two tabs (owner 02.12): Sabit ücretli (a price, red) and Misafir (no price,
 * pays nothing, yellow). The kind is the price (`misafirTuru`); a row keeps
 * its kind when edited — to change it, delete and add again.
 */
export default function MisafirListe() {
  const [sorgu, setSorgu] = useEkranDurumu('misafir.q', '')
  const [sekme, setSekme] = useEkranDurumu<MisafirTuru>('misafir.sekme', 'SABIT', ['SABIT', 'MISAFIR'])
  const { data: liste = [], isPending, error, refetch } = useMisafirler()
  const sekmedeki = useMemo(() => misafirSekmesi(liste, sekme), [liste, sekme])
  const gorunen = useMemo(() => misafirSirala(misafirAra(sekmedeki, sorgu)), [sekmedeki, sorgu])

  const ekle = useMisafirEkle()
  const guncelle = useMisafirGuncelle()
  const sil = useMisafirSil()

  // One form for both: `duzenlenen` null = "Yeni misafir".
  const [acik, setAcik] = useState(false)
  const [duzenlenen, setDuzenlenen] = useState<Misafir | null>(null)
  // The kind of the row in the form: chosen for a new one, fixed for an edit.
  const [tur, setTur] = useState<MisafirTuru>('SABIT')
  const [form, setForm] = useState<MisafirFormu>(BOS)
  const [hata, setHata] = useState<string | null>(null)
  // A new guest is read back before it is saved (the abonman pattern).
  const [onay, setOnay] = useState<MisafirGirdi | null>(null)
  const onayEtiketi = onay ? misafirEtiketi(onay.ucret_kurus) : null
  const [onayHata, setOnayHata] = useState<string | null>(null)
  const [silAcik, setSilAcik] = useState(false)
  const [silHata, setSilHata] = useState<string | null>(null)

  const alan = (k: keyof MisafirFormu) => (v: string) => setForm((f) => ({ ...f, [k]: v }))

  function yeniAc() {
    setDuzenlenen(null)
    setTur(sekme)
    setForm(BOS)
    setHata(null)
    setAcik(true)
  }

  function duzenleAc(m: Misafir) {
    setDuzenlenen(m)
    setTur(misafirTuru(m.ucret_kurus) ?? 'SABIT')
    setForm({
      plaka: m.plaka,
      ad: m.musteri_ad,
      tel: m.musteri_tel ?? '',
      ucret: m.ucret_kurus === 0 ? '' : kurusToInput(m.ucret_kurus),
      notlar: m.notlar ?? '',
    })
    setHata(null)
    setAcik(true)
  }

  return (
    <div>
      <ScreenHeader
        title="Sabit Fiyatlı ve Misafirler"
        sar
        back="/yonetim"
        right={
          <button
            type="button"
            onClick={yeniAc}
            aria-label="Ekle"
            className="flex size-11 items-center justify-center rounded-chip bg-accent text-accent-ink"
          >
            <IconArti size={20} />
          </button>
        }
      />

      <div className="space-y-3 px-5">
        <SegmentedControl<MisafirTuru> value={sekme} onChange={setSekme} options={TURLER} />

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
          empty={sekmedeki.length === 0}
          bos={<EmptyState icon={<IconMisafir size={44} />} {...BOS_SEKME[sekme]} />}
        >
          {gorunen.length === 0 ? (
            <EmptyState icon={<IconAra size={44} />} title="Sonuç yok" hint="Başka bir plaka ya da isim deneyin." />
          ) : (
            <div className="space-y-2">
              {gorunen.map((m) => {
                const etiket = misafirEtiketi(m.ucret_kurus)
                return (
                  <Card key={m.id} as="div">
                    <button type="button" onClick={() => duzenleAc(m)} className="w-full text-left">
                      <div className="flex items-center justify-between gap-3">
                        <span className="flex min-w-0 items-center gap-2">
                          <span className="min-w-0 truncate text-lead font-semibold tracking-wide text-ink tnum">
                            {formatPlaka(m.plaka)}
                          </span>
                          {etiket && (
                            <Chip size="sm" tone={etiket.ton} className="shrink-0">
                              {etiket.ad}
                            </Chip>
                          )}
                        </span>
                        <span
                          className={[
                            'shrink-0 tnum',
                            m.ucret_kurus === 0 ? 'text-label text-faint' : 'text-lead font-bold text-ink',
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
                )
              })}
            </div>
          )}
        </ListeDurumu>
      </div>

      <FormModal
        open={acik}
        onOpenChange={setAcik}
        title={duzenlenen ? (tur === 'SABIT' ? 'Sabit ücretliyi düzenle' : 'Misafiri düzenle') : `Yeni ${AD[tur]}`}
        submitLabel={duzenlenen ? 'Kaydet' : 'Ekle'}
        loading={guncelle.isPending}
        error={hata}
        onSubmit={() => {
          const s = misafirGirdisi(form, YARDIM, tur)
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
        {/* The two kinds on +; an edit keeps its kind (the title names it). */}
        {!duzenlenen && (
          <SegmentedControl<MisafirTuru>
            value={tur}
            onChange={(v) => {
              setTur(v)
              setHata(null)
            }}
            options={TURLER}
          />
        )}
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
        {tur === 'SABIT' && (
          <Input
            label="Sabit ücret (₺)"
            value={form.ucret}
            onChange={(e) => alan('ucret')(e.target.value)}
            inputMode="decimal"
            placeholder="0"
            hint="Her girişte bu ücret alınır."
          />
        )}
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
            Sil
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
        title={onayEtiketi ? `${onayEtiketi.ad} eklensin mi?` : 'Eklensin mi?'}
        description={
          onay && (
            <>
              <span className="block text-title font-semibold tracking-wide text-ink tnum">
                {formatPlaka(onay.plaka)}
              </span>
              {onay.musteri_ad && <span className="mt-1 block">{onay.musteri_ad}</span>}
              <span
                className={`mt-1 block font-semibold tnum ${onay.ucret_kurus === 0 ? 'text-sari' : 'text-danger'}`}
              >
                {onay.ucret_kurus === 0 ? 'Ücret alınmaz' : `Her girişte ${formatTL(onay.ucret_kurus)}`}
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
            .then(() => {
              // Show the new row: its tab may not be the one in view.
              setSekme(misafirTuru(onay.ucret_kurus) ?? sekme)
              setOnay(null)
            })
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
        title="Listeden silinsin mi?"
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
            .catch((e) => setSilHata(rpcErrorText(e, 'Silinemedi.')))
        }}
      />
    </div>
  )
}
