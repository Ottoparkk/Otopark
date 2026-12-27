import { useEffect, useRef, useState } from 'preact/hooks'
import { formatGoreceli, formatSaat, istanbulGun } from '../../../src/lib/dates'
import { formatTL } from '../../../src/lib/money'
import type { Bildirim, BildirimTur } from '../../../src/lib/types'
import {
  BOLUMLER,
  FILTRELER,
  bolumSayilari,
  filtreTurleri,
  ilkBolum,
  kartMetni,
  tumuGruplari,
  type BildirimBolum,
} from '../../../src/features/settings/bolumler'
import { Ekran, Geri, Hata, Iskelet, type Ton, useYukle } from '../parcalar'
import { bildirimler, bildirimYolu, hepsiniOkundu, okunmamislar } from '../bildirimIslem'
import { SimgeCikis, SimgeKalem, SimgeKasa, SimgeUyari, SimgeZil } from '../simgeler'
import {
  SimgeAbonman,
  SimgeFis,
  SimgeGiris,
  SimgeGuvenlikKamerasi,
  SimgeKisi,
  SimgeOnay,
  SimgeVardiya,
} from '../bildirimSimgeleri'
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
  ARAC_GIRISI: 'notr',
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

type Simge = (p: { boyut?: number }) => preact.JSX.Element

/** The main app's icon per filter (settings/Bildirimler.tsx SIMGE). */
const SIMGE: { [k: string]: Simge } = {
  GIRIS_CIKIS: SimgeGiris,
  ODEME: SimgeKasa,
  COZULMEMIS: SimgeUyari,
  ARIZA: SimgeGuvenlikKamerasi,
  ONAY: SimgeOnay,
  UCRETSIZ: SimgeFis,
  DUZELTME: SimgeKalem,
  VARDIYA: SimgeVardiya,
  RAPOR: SimgeKasa,
  ABONMAN: SimgeAbonman,
  UYARI: SimgeUyari,
}

function simgesi(b: Bildirim): Simge {
  if (b.tur === 'KAMERA_HAREKET' && /çıktı|çıkış/i.test(b.baslik)) return SimgeCikis
  if (b.tur === 'YENI_UYELIK') return SimgeKisi
  for (const bol of BOLUMLER) {
    for (const f of FILTRELER[bol.key]) if (f.turler.indexOf(b.tur) >= 0) return SIMGE[f.key] || SimgeZil
  }
  return SimgeZil
}

// The tab and filter last picked, so back from a ticket lands on them.
let sonSecim: { bolum: BildirimBolum; filtre: string | null } | null = null

/**
 * Bildirimler, as the main app's screen (owner 15.12, "A, three tabs"):
 * Kamera / Personel / Diğer, filters, cards with an icon tile, the plate
 * first and the time on the right, one header per day. Opened = read
 * (fire-and-forget); counts and dots come from the unread rows as it opened.
 */
export function Bildirimler({ s, git }: EkranOzellik) {
  const okunmamis = useYukle(() => okunmamislar(s), [], 0)
  const [anlik, setAnlik] = useState<{ id: string; tur: BildirimTur }[] | null>(null)
  const [secim, setSecim] = useState<{ bolum: BildirimBolum | null; filtre: string | null }>(
    () => sonSecim || { bolum: null, filtre: null },
  )
  const isaretlendi = useRef(false)

  useEffect(() => {
    const l = okunmamis.veri
    if (!l || isaretlendi.current) return
    isaretlendi.current = true
    setAnlik(l)
    if (l.length > 0) hepsiniOkundu(s, new Date().toISOString()).catch(() => undefined)
  }, [okunmamis.veri])

  const bolum: BildirimBolum = secim.bolum || ilkBolum(anlik || [])
  const filtre = secim.filtre
  const turler = filtreTurleri(bolum, filtre)
  const liste = useYukle(() => bildirimler(s, turler), [bolum, filtre], 30000, 'bildirim:' + bolum + '|' + filtre)
  const sayilar = bolumSayilari(anlik || [])
  const yeniler: { [id: string]: boolean } = {}
  for (const o of anlik || []) yeniler[o.id] = true

  function sec(b: BildirimBolum, f: string | null) {
    sonSecim = { bolum: b, filtre: f }
    setSecim({ bolum: b, filtre: f })
  }

  // Tümü (owner 15.12, "B"): grouped under the filter names; a filter: by day.
  const tumu = !FILTRELER[bolum].some((x) => x.key === filtre)
  const bugun = istanbulGun()
  const gunler: { gun: string; baslik: string; satirlar: Bildirim[] }[] = []
  for (const b of liste.veri || []) {
    const g = istanbulGun(new Date(b.created_at))
    const son = gunler[gunler.length - 1]
    if (son && son.gun === g) son.satirlar.push(b)
    else gunler.push({ gun: g, baslik: formatGoreceli(b.created_at).replace(/ \d{2}:\d{2}$/, ''), satirlar: [b] })
  }

  const bolumlerListe: { key: string; baslik: string; Ik: Simge | null; sayi: number | null; satirlar: Bildirim[] }[] = tumu
    ? tumuGruplari(bolum, liste.veri || []).map((g) => ({
        key: g.filtre.key,
        baslik: g.filtre.etiket,
        Ik: SIMGE[g.filtre.key] || SimgeZil,
        sayi: g.satirlar.length,
        satirlar: g.satirlar,
      }))
    : gunler.map((g) => ({ key: g.gun, baslik: g.baslik, Ik: null, sayi: null, satirlar: g.satirlar }))

  return (
    <Ekran baslik="Bildirimler" ust={<Geri onBas={() => git({ ekran: 'gise' })} />}>
      <div class="bolum-sekmeler">
        {BOLUMLER.map((b) => (
          <button
            key={b.key}
            type="button"
            class={b.key === bolum ? 'bolum-sekme secili' : 'bolum-sekme'}
            onClick={() => sec(b.key, null)}
          >
            {b.etiket}
            {sayilar[b.key] > 0 && <span class="bolum-sayi">{sayilar[b.key] > 99 ? '99+' : sayilar[b.key]}</span>}
          </button>
        ))}
      </div>
      <div class="bildirim-filtre">
        {[{ key: null as string | null, etiket: 'Tümü' }].concat(FILTRELER[bolum]).map((f) => {
          const secili = f.key === filtre || (f.key === null && !FILTRELER[bolum].some((x) => x.key === filtre))
          return (
            <button key={f.key || 'tumu'} type="button" class={secili ? 'cip secili' : 'cip'} onClick={() => sec(bolum, f.key)}>
              {f.etiket}
            </button>
          )
        })}
      </div>
      <Hata metin={liste.hata} />
      {!liste.veri && !liste.hata && <Iskelet />}
      {liste.veri && liste.veri.length === 0 && (
        <div class="bos">
          <p class="bos-baslik">Burada bildirim yok</p>
          <p class="kucuk">Yeni bildirimler geldikçe bu bölümde görünür.</p>
        </div>
      )}
      {bolumlerListe.map((g) => {
        const Ik = g.Ik
        return (
        <div key={g.key}>
          <p class="bildirim-gun">
            {Ik && (
              <span class="bildirim-grup-simge">
                <Ik boyut={17} />
              </span>
            )}
            {g.baslik}
            {g.sayi !== null && <span class="bildirim-grup-sayi">{g.sayi}</span>}
          </p>
          {g.satirlar.map((b) => {
            const yol = bildirimYolu(b.link)
            const yeni = !!yeniler[b.id]
            const k = kartMetni(b, formatTL)
            const S = simgesi(b)
            return (
              <button
                key={b.id}
                type="button"
                class={yeni ? 'kart bildirim' : 'kart bildirim okundu'}
                disabled={!yol}
                onClick={() => yol && git(yol)}
              >
                <span class={`bildirim-simge ton-${TON[b.tur] || 'notr'}`}>
                  <S boyut={22} />
                </span>
                <span class="bildirim-ic">
                  <span class="bildirim-ust">
                    <span class="bildirim-baslik">{k.baslik}</span>
                    <span class="bildirim-saat">
                      {tumu && istanbulGun(new Date(b.created_at)) !== bugun ? formatGoreceli(b.created_at) : formatSaat(b.created_at)}
                    </span>
                  </span>
                  {k.govde && <span class="bildirim-govde">{k.govde}</span>}
                </span>
                {yeni && <span class="okunmadi-nokta" />}
              </button>
            )
          })}
        </div>
        )
      })}
    </Ekran>
  )
}
