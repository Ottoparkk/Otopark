import { useState } from 'react'
import { Button, Input, SegmentedControl } from '../../components/ui/primitives'
import { FormModal } from '../../components/ui/FormModal'
import { misafirIstegiDurumu } from '../../lib/bilet'
import { formatTL, parseTLToKurus } from '../../lib/money'
import { rpcErrorText } from '../../lib/errors'
import type { Bilet } from '../../lib/types'
import { useMisafirGeriAl, useMisafirIste } from './api'

type Tur = 'SABIT' | 'MISAFIR'

/**
 * 109 (owner 02.12): "Sabit fiyatlı veya misafir" on Tahsilat, right under
 * the amount. Sabit fiyatlı asks a price and a reason, Misafir only a reason.
 * A Yönetici's choice applies at once; a Personel's waits in Sorunlu olaylar
 * (the full fee stands until then). The server checks everything again.
 */
export function MisafirIstegi({ bilet, yonetici }: { bilet: Bilet; yonetici: boolean }) {
  const durum = misafirIstegiDurumu(bilet)
  const iste = useMisafirIste()
  const geriAl = useMisafirGeriAl()
  const [acik, setAcik] = useState(false)
  const [tur, setTur] = useState<Tur>('SABIT')
  const [ucret, setUcret] = useState('')
  const [sebep, setSebep] = useState('')
  const [hata, setHata] = useState<string | null>(null)
  const [geriHata, setGeriHata] = useState<string | null>(null)

  if (durum === 'YOK') return null

  if (durum === 'BEKLIYOR') {
    const k = bilet.misafir_talebi_kurus ?? 0
    return (
      <div role="status" className="rounded-field bg-warn-soft px-4 py-3 text-warn">
        <p className="text-body font-semibold tnum">
          {k > 0 ? `Sabit fiyatlı ${formatTL(k)} istendi` : 'Misafir istendi'} · Onay bekliyor
        </p>
        {bilet.misafir_talebi_sebep && <p className="mt-0.5 text-label">{bilet.misafir_talebi_sebep}</p>}
        <button
          type="button"
          disabled={geriAl.isPending}
          onClick={() => {
            setGeriHata(null)
            geriAl.mutate(bilet.id, {
              onError: (e) => setGeriHata(rpcErrorText(e, 'İstek geri alınamadı.')),
            })
          }}
          className="mt-1 min-h-[44px] text-body font-medium underline"
        >
          İsteği geri al
        </button>
        {geriHata && <p className="text-label text-danger">{geriHata}</p>}
      </div>
    )
  }

  function ac() {
    setTur('SABIT')
    setUcret('')
    setSebep('')
    setHata(null)
    setAcik(true)
  }

  function gonder() {
    setHata(null)
    let kurus = 0
    if (tur === 'SABIT') {
      const k = parseTLToKurus(ucret)
      if (k === null || k <= 0) return setHata('Ücret yazın.')
      kurus = k
    }
    if (!sebep.trim()) return setHata('Sebep yazın.')
    iste.mutate(
      { bilet_id: bilet.id, kurus, sebep },
      {
        onSuccess: () => setAcik(false),
        onError: (e) => setHata(rpcErrorText(e, 'Gönderilemedi.')),
      },
    )
  }

  return (
    <>
      <Button variant="secondary" block onClick={ac}>
        Sabit fiyatlı veya misafir
      </Button>
      <FormModal
        open={acik}
        onOpenChange={setAcik}
        title="Sabit fiyatlı veya misafir"
        submitLabel={yonetici ? 'Kaydet' : 'Onaya gönder'}
        onSubmit={gonder}
        loading={iste.isPending}
        error={hata}
      >
        <div className="space-y-4">
          <SegmentedControl<Tur>
            value={tur}
            onChange={(v) => {
              setTur(v)
              setHata(null)
            }}
            options={[
              { value: 'SABIT', label: 'Sabit fiyatlı' },
              { value: 'MISAFIR', label: 'Misafir' },
            ]}
          />
          {tur === 'SABIT' && (
            <Input
              label="Ücret (TL)"
              inputMode="decimal"
              autoComplete="off"
              value={ucret}
              onChange={(e) => setUcret(e.target.value)}
            />
          )}
          <Input
            label="Sebep"
            maxLength={200}
            autoComplete="off"
            value={sebep}
            onChange={(e) => setSebep(e.target.value)}
          />
          <p className="text-label text-faint">
            {yonetici ? 'Plaka Misafirler listesine de eklenir.' : 'Onaylanana kadar tam ücret geçerli.'}
          </p>
        </div>
      </FormModal>
    </>
  )
}
