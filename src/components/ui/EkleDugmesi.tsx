import { IconArti } from './icons'

/**
 * The header's add button (owner 17.12): "Ekle +", the word first, on
 * Abonman, Sabit Fiyatlı ve Misafirler and Personel. A word says what a
 * lone "+" only hints at. The terminal draws the same (`.ust-ekle`).
 */
export function EkleDugmesi({ onClick, etiket }: { onClick: () => void; etiket?: string }) {
  return (
    <button
      type="button"
      onClick={onClick}
      aria-label={etiket}
      className="flex min-h-[44px] items-center gap-1 rounded-chip bg-accent px-3.5 text-label font-semibold text-accent-ink active:brightness-95"
    >
      Ekle
      <IconArti size={16} />
    </button>
  )
}
