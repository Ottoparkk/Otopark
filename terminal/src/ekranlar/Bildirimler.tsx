import { useEffect, useRef } from 'preact/hooks'
import { formatGoreceli } from '../../../src/lib/dates'
import { BILDIRIM_ETIKET, type BildirimTur } from '../../../src/lib/types'
import { Bilgi, Ekran, Geri, Hata, useYukle, type Ton } from '../parcalar'
import { bildirimler, bildirimYolu, hepsiniOkundu } from '../bildirimIslem'
import type { EkranOzellik } from '../main'

/** The main app's tone per type (settings/Bildirimler.tsx), as terminal tones. */
const TON: Record<BildirimTur, Ton> = {
  YENI_UYELIK: 'marka',
  ABONMAN_BITIYOR: 'uyari',
  VARDIYA_FARK: 'tehlike',
  TERK_EDILMIS: 'uyari',
  DOLULUK: 'uyari',
  BILET_IPTAL: 'tehlike',
  UCRET_DEGISIKLIGI: 'tehlike',
  PUAN_KULLANIM: 'marka',
  KAMERA: 'tehlike',
  KAMERA_HAREKET: 'notr',
  ISTISNA: 'uyari',
  VARDIYA_ACIK: 'uyari',
  ONAY_BEKLIYOR: 'uyari',
  PLAKA_SUPHE: 'uyari',
  VARDIYA_KAPATMA: 'uyari',
  VARDIYA_KARAR: 'marka',
  BILET_IPTAL_TALEBI: 'uyari',
  BILET_IPTAL_KARAR: 'marka',
  OTOPARK_TALEBI: 'uyari',
  OTOPARK_KARAR: 'marka',
  MISAFIR_TALEBI: 'uyari',
  MISAFIR_KARAR: 'marka',
  ANLASMA_TALEBI: 'uyari',
  ANLASMA_KARAR: 'marka',
  UCRET_TALEBI: 'uyari',
  UCRET_KARAR: 'marka',
  CIKIS_DUZELT_TALEBI: 'uyari',
  CIKIS_DUZELT_KARAR: 'marka',
  ABONMAN_KARAR: 'marka',
  HAREKET_GERI: 'uyari',
  KASA_SAYIM: 'uyari',
  KASA_SAYIM_KARAR: 'marka',
  ODEME_BEKLIYOR: 'uyari',
  KAMERA_GERI_ACILDI: 'uyari',
  CIKIS_DUZELTILDI: 'uyari',
  KAMERA_GUNLUK: 'notr',
  GUNLUK_RAPOR: 'notr',
  YENI_ABONMAN: 'marka',
  UCRETSIZ_CIKIS: 'uyari',
  ANLASMA: 'uyari',
  SURE_ASIMI: 'uyari',
  PIN_KILIT: 'tehlike',
  VARDIYA_DEGISIM: 'marka',
}

/**
 * Bildirimler, as the main app's screen: newest first, opened = read
 * (fire-and-forget), a tap goes where the notification points when the
 * terminal has that screen.
 */
export function Bildirimler({ s, git }: EkranOzellik) {
  const liste = useYukle(() => bildirimler(s), [], 30000)
  const isaretlendi = useRef(false)

  useEffect(() => {
    const l = liste.veri
    if (!l || isaretlendi.current) return
    isaretlendi.current = true
    if (l.some((b) => b.read_at === null)) hepsiniOkundu(s, new Date().toISOString()).catch(() => undefined)
  }, [liste.veri])

  return (
    <Ekran baslik="Bildirimler" ust={<Geri onBas={() => git({ ekran: 'gise' })} />}>
      <Hata metin={liste.hata} />
      {!liste.veri && !liste.hata && <Bilgi metin="Yükleniyor…" />}
      {liste.veri && liste.veri.length === 0 && (
        <div class="bos">
          <p class="bos-baslik">Bildirim yok</p>
          <p class="kucuk">Vardiya farkı, ücret değişikliği ve abonman uyarıları burada görünür.</p>
        </div>
      )}
      {(liste.veri || []).map((b) => {
        const yol = bildirimYolu(b.link)
        return (
          <button
            key={b.id}
            type="button"
            class={b.read_at ? 'kart bildirim okundu' : 'kart bildirim'}
            disabled={!yol}
            onClick={() => yol && git(yol)}
          >
            <span class="satir-ust">
              <span class={`cip-durum ton-${TON[b.tur] || 'notr'}`}>{BILDIRIM_ETIKET[b.tur] || b.tur}</span>
              {!b.read_at && <span class="okunmadi-nokta" />}
            </span>
            <span class="bildirim-baslik">{b.baslik}</span>
            {b.govde && <span class="bildirim-govde">{b.govde}</span>}
            <span class="mikro" style={{ display: 'block', marginTop: '6px', fontSize: '13px' }}>
              {formatGoreceli(b.created_at)}
            </span>
          </button>
        )
      })}
    </Ekran>
  )
}
