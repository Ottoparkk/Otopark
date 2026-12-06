import { useState } from 'react'
import * as Dialog from '@radix-ui/react-dialog'
import { ayBasligi, ayHucreleri, ayKaydir, gunSecilir } from './takvim'

const HAFTA = ['Pt', 'Sa', 'Ça', 'Pe', 'Cu', 'Ct', 'Pz']

/**
 * "Gün seç" — the month calendar behind the pager's "Bugün ▾" (mockups
 * Aplus-tarih, Personel-rapor-sonra). Days after today are grey; for
 * Personel so is every day before `enEski` (the server refuses them anyway).
 * The sheet's look follows AltSayfa, with "Bugüne dön" where its × sits.
 */
export function GunSecici({
  open,
  onOpenChange,
  secili,
  bugun,
  enEski,
  onSec,
}: {
  open: boolean
  onOpenChange: (open: boolean) => void
  secili: string
  /** The Rapor's today (raporGunu). */
  bugun: string
  /** Personel's oldest day (personelEnEskiGun); null for the Yönetici. */
  enEski: string | null
  onSec: (gun: string) => void
}) {
  return (
    <Dialog.Root open={open} onOpenChange={onOpenChange}>
      <Dialog.Portal>
        <Dialog.Overlay className="fixed inset-0 z-40 bg-black/45 backdrop-blur-[2px]" />
        <Dialog.Content className="fixed bottom-0 left-1/2 z-50 flex max-h-[85dvh] w-full max-w-[480px] -translate-x-1/2 flex-col rounded-t-card bg-surface shadow-modal sm:bottom-auto sm:top-1/2 sm:-translate-y-1/2 sm:rounded-card">
          {/* Mounted only while open, so the month starts on the picked day each time. */}
          {open && (
            <Takvim
              secili={secili}
              bugun={bugun}
              enEski={enEski}
              onSec={(g) => {
                onSec(g)
                onOpenChange(false)
              }}
            />
          )}
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  )
}

function Takvim({
  secili,
  bugun,
  enEski,
  onSec,
}: {
  secili: string
  bugun: string
  enEski: string | null
  onSec: (gun: string) => void
}) {
  const [ay, setAy] = useState(secili.slice(0, 7))
  const sinir = { bugun, enEski }
  const oncekiVar = enEski === null || enEski.slice(0, 7) < ay
  const sonrakiVar = ay < bugun.slice(0, 7)

  return (
    <div className="overflow-y-auto px-4 pt-2.5 pb-[calc(24px+env(safe-area-inset-bottom))]">
      <div aria-hidden="true" className="mx-auto mb-2.5 h-[5px] w-10 rounded-chip bg-border" />
      <div className="flex items-center justify-between gap-3">
        <Dialog.Title className="text-lead font-semibold text-ink">Gün seç</Dialog.Title>
        <button
          type="button"
          onClick={() => onSec(bugun)}
          className="min-h-[44px] rounded-field bg-accent-soft px-3 text-body font-medium text-accent active:brightness-95"
        >
          Bugüne dön
        </button>
      </div>
      <Dialog.Description className="sr-only">Raporu görülecek günü seçin.</Dialog.Description>

      <div className="mt-2 flex items-center">
        <button
          type="button"
          aria-label="Önceki ay"
          disabled={!oncekiVar}
          onClick={() => setAy((a) => ayKaydir(a, -1))}
          className="flex size-11 items-center justify-center rounded-field text-[22px] text-soft active:bg-field disabled:opacity-35"
        >
          ‹
        </button>
        <p className="flex-1 text-center text-body font-semibold text-ink">{ayBasligi(ay)}</p>
        <button
          type="button"
          aria-label="Sonraki ay"
          disabled={!sonrakiVar}
          onClick={() => setAy((a) => ayKaydir(a, 1))}
          className="flex size-11 items-center justify-center rounded-field text-[22px] text-soft active:bg-field disabled:opacity-35"
        >
          ›
        </button>
      </div>

      <div className="mt-1 mb-1 grid grid-cols-7 text-center text-label text-faint">
        {HAFTA.map((h) => (
          <span key={h}>{h}</span>
        ))}
      </div>
      <div className="grid grid-cols-7 gap-0.5 text-center text-body tnum">
        {ayHucreleri(ay).map((g, i) => {
          if (g === null) return <span key={`b${i}`} />
          const secilen = g === secili
          const acik = gunSecilir(g, sinir)
          return (
            <button
              key={g}
              type="button"
              disabled={!acik}
              aria-pressed={secilen}
              aria-current={g === bugun ? 'date' : undefined}
              onClick={() => onSec(g)}
              className={[
                'h-11 min-w-0 rounded-field',
                secilen
                  ? 'bg-accent font-semibold text-accent-ink'
                  : g === bugun
                    ? 'font-semibold text-accent active:bg-field'
                    : 'text-ink active:bg-field',
                'disabled:text-faint disabled:opacity-45',
              ].join(' ')}
            >
              {Number(g.slice(8, 10))}
            </button>
          )
        })}
      </div>
      <p className="mx-1 mt-2.5 text-label text-faint">
        {enEski === null ? "Her gün bir önceki akşam 21:00'de başlar." : 'Son 7 gün görünür.'}
      </p>
    </div>
  )
}
