import { useNavigate } from 'react-router'
import { Chip } from '../../components/ui/primitives'
import { degisimler, rozetler } from '../../lib/bilet'
import { formatTL } from '../../lib/money'
import type { Bilet } from '../../lib/types'

/**
 * The box under the price on Tahsilat and Bilet detay (owner 05.12, 119),
 * for the Yönetici only: what waits for approval on this ticket (Bilet
 * iptali, Misafir / Sabit fiyat) and what was changed (Otopark ücreti,
 * anlaşma, a hand-set fee, a fee changed at exit), with the same badges as Gişe (140).
 * The link opens Sorunlu olaylar where the change can be undone.
 */
export function DegisimKutusu({ bilet }: { bilet: Bilet }) {
  const navigate = useNavigate()
  const satirlar = degisimler(bilet)
  if (satirlar.length === 0) return null
  const degisim = satirlar.some((s) => s.tur === 'DEGISIM')
  const bekliyor = satirlar.some((s) => s.tur === 'BEKLIYOR')
  return (
    <section aria-label="Değişiklikler" className="rounded-card border border-border bg-surface p-4 shadow-card">
      <div className="flex flex-wrap items-center gap-1.5">
        {rozetler(bilet).map((ad) => (
          <Chip key={ad} size="sm" tone="accent">
            {ad}
          </Chip>
        ))}
        {bekliyor && (
          <Chip size="sm" tone="warn">
            Onay bekliyor
          </Chip>
        )}
      </div>
      <ul className="mt-2.5 space-y-2">
        {satirlar.map((s) => (
          <li key={s.baslik}>
            <div className="flex items-baseline justify-between gap-3">
              <span className="text-body text-ink">{s.baslik}</span>
              {s.kurus != null && <span className="text-body font-medium text-ink tnum">{formatTL(s.kurus)}</span>}
            </div>
            {s.sebep && <p className="text-label text-faint">{s.sebep}</p>}
          </li>
        ))}
      </ul>
      <button
        type="button"
        onClick={() => navigate(`/sorunlu?bolum=${degisim ? 'hareketler' : 'onaylar'}`)}
        className="mt-1 min-h-[44px] text-body font-medium text-accent"
      >
        Sorunlu olaylar
      </button>
    </section>
  )
}
