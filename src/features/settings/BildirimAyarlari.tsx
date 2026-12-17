import { useEffect, useState, type ComponentType } from 'react'
import { Button, Input } from '../../components/ui/primitives'
import { Toggle } from '../../components/ui/Toggle'
import { AltSayfa } from '../../components/ui/AltSayfa'
import { IconGuvenlikKamerasi, IconKisi, IconRapor } from '../../components/ui/icons'
import { rpcErrorText } from '../../lib/errors'
import { BILDIRIM_ETIKET, type BildirimTur } from '../../lib/types'
import { useAyarlar } from '../gise/api'
import { useAyarGuncelle } from '../yonetim/api'
import { useProfilGuncelle } from './api'
import type { BildirimBolum } from './bolumler'
import {
  acikSayisi,
  ayarBolumleri,
  dolulukHatasi,
  sayacMetni,
  topluYama,
  type AyarSatiri,
} from './bildirimAyar'

/**
 * Profil › Bildirimler switches (owner 17.12, design "A"): one card per
 * Bildirimler tab, coloured like nothing else on the page, each with its own
 * switch; "Tüm bildirimler" above them (a merged single card was tried and
 * undone, owner 17.12). A row is its name and its switch,
 * nothing under it (owner 17.12: too much text). The rules live in `bildirimAyar.ts`.
 */
const RENK: Record<BildirimBolum, { kenar: string; zemin: string; ikon: ComponentType<{ size?: number }> }> = {
  KAMERA: { kenar: 'border-l-kart', zemin: 'bg-kart-soft text-kart', ikon: IconGuvenlikKamerasi },
  PERSONEL: { kenar: 'border-l-warn', zemin: 'bg-warn-soft text-warn', ikon: IconKisi },
  DIGER: { kenar: 'border-l-success', zemin: 'bg-success-soft text-success', ikon: IconRapor },
}

export function BildirimAyarlari({
  prefs,
  yonetici,
  onayAcik,
  onKaydedildi,
  onHata,
}: {
  prefs: Record<string, boolean>
  yonetici: boolean
  onayAcik: boolean
  onKaydedildi: () => Promise<void>
  onHata: (m: string | null) => void
}) {
  const guncelle = useProfilGuncelle()
  // The switches answer at once; the server's copy catches up on save.
  const [yerel, setYerel] = useState(prefs)
  useEffect(() => setYerel(prefs), [prefs])
  const [dolulukAcik, setDolulukAcik] = useState(false)

  const bolumler = ayarBolumleri(yonetici, onayAcik)
  const hepsi = bolumler.flatMap((b) => b.satirlar.map((s) => s.tur))

  async function yaz(yeni: Record<string, boolean>) {
    const eski = yerel
    setYerel(yeni)
    onHata(null)
    try {
      await guncelle.mutateAsync({ notif_prefs: yeni })
      await onKaydedildi()
    } catch (err) {
      setYerel(eski)
      onHata(rpcErrorText(err, 'Tercih kaydedilemedi.'))
    }
  }
  const toplu = (turler: BildirimTur[], acik: boolean) => void yaz(topluYama(yerel, turler, acik))

  return (
    <>
      <div className="flex items-center gap-3 rounded-card bg-field px-4 py-3">
        <div className="min-w-0 flex-1">
          <p className="text-body font-semibold text-ink">Tüm bildirimler</p>
          <p className="mt-0.5 text-label text-faint">{sayacMetni(acikSayisi(yerel, hepsi), hepsi.length)}</p>
        </div>
        <Anahtar
          acik={acikSayisi(yerel, hepsi) > 0}
          etiket="Tüm bildirimler"
          onChange={(v) => toplu(hepsi, v)}
        />
      </div>

      {bolumler.map((b) => {
        const turler = b.satirlar.map((s) => s.tur)
        const acik = acikSayisi(yerel, turler)
        const R = RENK[b.key]
        return (
          <section
            key={b.key}
            aria-label={`${b.etiket} bildirimleri`}
            className={`rounded-card border border-l-4 border-border ${R.kenar} bg-surface px-4 pt-3 pb-1`}
          >
            <div className="-mx-4 flex items-center gap-3 border-b border-divider px-4 pb-3">
              <span className={`flex size-9 shrink-0 items-center justify-center rounded-field ${R.zemin}`}>
                <R.ikon size={18} />
              </span>
              <div className="min-w-0 flex-1">
                <h2 className="text-body font-bold text-ink">{b.etiket}</h2>
                <p className="text-label text-faint">{sayacMetni(acik, turler.length)}</p>
              </div>
              <Anahtar acik={acik > 0} etiket={`${b.etiket} bildirimleri`} onChange={(v) => toplu(turler, v)} />
            </div>
            <div className="divide-y divide-divider">
              {b.satirlar.map((s) => (
                <Satir
                  key={s.tur}
                  s={s}
                  acik={yerel[s.tur] !== false}
                  onChange={(v) => void yaz({ ...yerel, [s.tur]: v })}
                  onEsik={() => setDolulukAcik(true)}
                />
              ))}
            </div>
          </section>
        )
      })}

      {yonetici && <DolulukSayfasi open={dolulukAcik} onOpenChange={setDolulukAcik} />}
    </>
  )
}

function Satir({
  s,
  acik,
  onChange,
  onEsik,
}: {
  s: AyarSatiri
  acik: boolean
  onChange: (v: boolean) => void
  onEsik: () => void
}) {
  const ayar = useAyarlar()
  return (
    <Toggle
      checked={acik}
      onChange={onChange}
      label={BILDIRIM_ETIKET[s.tur]}
      ek={
        s.esik === 'DOLULUK' && ayar.data && (
          <button
            type="button"
            onClick={onEsik}
            className="mt-1.5 inline-flex min-h-[36px] items-center gap-1 rounded-chip border border-border bg-field px-3 text-label font-semibold text-ink"
          >
            %{ayar.data.doluluk_uyari_yuzde} ›
          </button>
        )
      }
    />
  )
}

/** A bare switch for a section header (the row's text is beside it). */
function Anahtar({ acik, etiket, onChange }: { acik: boolean; etiket: string; onChange: (v: boolean) => void }) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={acik}
      aria-label={etiket}
      onClick={() => onChange(!acik)}
      className={`relative h-[32px] w-[54px] shrink-0 rounded-full transition-colors ${acik ? 'bg-accent' : 'bg-border'}`}
    >
      <span
        className={`absolute top-[3px] size-[26px] rounded-full bg-surface transition-[left] duration-150 ${acik ? 'left-[25px]' : 'left-[3px]'}`}
      />
    </button>
  )
}

/** Doluluk uyarısı's limit, set where the notification is (owner 17.12). */
function DolulukSayfasi({ open, onOpenChange }: { open: boolean; onOpenChange: (v: boolean) => void }) {
  const ayar = useAyarlar()
  const kaydet = useAyarGuncelle()
  const [deger, setDeger] = useState('')
  const [hata, setHata] = useState<string | null>(null)
  useEffect(() => {
    if (open && ayar.data) {
      setDeger(String(ayar.data.doluluk_uyari_yuzde))
      setHata(null)
    }
  }, [open, ayar.data])

  async function gonder() {
    const h = dolulukHatasi(deger)
    if (h) return setHata(h)
    try {
      await kaydet.mutateAsync({ doluluk_uyari_yuzde: Number(deger) })
      onOpenChange(false)
    } catch (err) {
      setHata(rpcErrorText(err, 'Kaydedilemedi.'))
    }
  }

  return (
    <AltSayfa open={open} onOpenChange={onOpenChange} baslik="Doluluk uyarısı" aciklama="Otopark bu yüzdeye gelince bildirim gelir.">
      <div className="space-y-4">
        <Input
          label="Yüzde (%)"
          inputMode="numeric"
          value={deger}
          onChange={(e) => setDeger(e.target.value.replace(/\D/g, '').slice(0, 3))}
          error={hata ?? undefined}
        />
        <Button size="lg" block loading={kaydet.isPending} onClick={() => void gonder()}>
          Kaydet
        </Button>
      </div>
    </AltSayfa>
  )
}
