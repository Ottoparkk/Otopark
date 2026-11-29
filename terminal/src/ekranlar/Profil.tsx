import { useEffect, useState } from 'preact/hooks'
import { terminalOku } from '../../../src/features/terminal/terminal'
import { Dugme, Ekran, Hata, Kart, Satir, useYukle } from '../parcalar'
import { SimgeIleri, SimgeZil } from '../simgeler'
import { benKimim, type Ben } from '../oturumIslem'
import { okunmamisSayisi } from '../bildirimIslem'
import { temaOku, temaUygula, temaYaz } from '../tema'
import type { EkranOzellik } from '../main'

/**
 * Profil, in the main app's order: who, Görünüm (Koyu mod), Bildirimler
 * (Gelen bildirimler). Kept different on purpose: no name edit and no
 * sign-out — on the terminal the hand-over is Devral (084/085); no push
 * switches (the terminal has no push).
 */
export function Profil({ s, depo, git }: EkranOzellik) {
  const [ben, setBen] = useState<Ben | null>(null)
  const [hata, setHata] = useState<string | null>(null)
  const [koyu, setKoyu] = useState(temaOku(depo) === 'dark')
  const okunmamis = useYukle(() => okunmamisSayisi(s), [], 60000)
  useEffect(() => {
    benKimim(s).then(setBen, (e: Error) => setHata(e.message))
  }, [])
  const t = terminalOku(depo)
  const sayi = okunmamis.veri || 0

  function temaDegistir(v: boolean) {
    const tema = v ? 'dark' : 'light'
    temaYaz(depo, tema)
    temaUygula(tema)
    setKoyu(v)
  }

  return (
    <Ekran baslik="Profil">
      <Hata metin={hata} />
      <Kart>
        <p class="bolum-ust">Profil</p>
        <Satir k="Vardiyada" v={ben ? ben.ad_soyad : '…'} />
        <Satir k="Rol" v={ben ? (ben.rol === 'YONETICI' ? 'Yönetici' : 'Personel') : '…'} />
        {t && <Satir k="Cihaz" v={t.ad} />}
      </Kart>

      <Kart>
        <p class="bolum-ust">Görünüm</p>
        <label class="anahtar-satir">
          <span class="esnek">Koyu mod</span>
          <input type="checkbox" class="anahtar-kutu" checked={koyu} onChange={(e) => temaDegistir(e.currentTarget.checked)} />
        </label>
        <p class="kucuk" style={{ margin: '4px 0 0' }}>
          {koyu ? 'Koyu tema açık' : 'Açık tema'}
        </p>
      </Kart>

      <Kart>
        <p class="bolum-ust">Bildirimler</p>
        <button type="button" class="liste-satir" onClick={() => git({ ekran: 'bildirimler' })}>
          <span class="soluk">
            <SimgeZil boyut={18} />
          </span>
          <span class="esnek liste-satir-metin">Gelen bildirimler</span>
          {sayi > 0 && <span class="sayi-rozet">{sayi}</span>}
          <span class="mikro">
            <SimgeIleri boyut={16} />
          </span>
        </button>
      </Kart>

      <p class="bilgi">Vardiyayı başka biri alacaksa Devral'a basın; o kişi kendi PIN'ini girer.</p>
      <Dugme metin="Devral" buyuk onBas={() => git({ ekran: 'pin' })} />
    </Ekran>
  )
}
