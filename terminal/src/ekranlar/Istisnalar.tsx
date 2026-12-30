import { useState } from 'preact/hooks'
import { formatPlaka, normalizePlaka, plakaGecerli } from '../../../src/lib/plaka'
import { formatGoreceli, formatTam } from '../../../src/lib/dates'
import { adCoz } from '../../../src/lib/kimYapti'
import { kartGirissizCikis } from '../../../src/features/gise/degistir'
import {
  aciklama,
  baslangicPlakasi,
  eylemler,
  kapatSebebi,
  kartYonEtiketi,
  kimSatirlari,
  kisaDurum,
  sekme as sekmesi,
  SEKME_BOS,
  SEKMELER,
  tahminNotu,
  type Sekme,
} from '../../../src/features/istisna/kart'
import type { Istisna } from '../../../src/lib/types'
import { Alan, Bilgi, Dugme, Ekran, Foto, Geri, Hata, Iskelet, Kart, Onay, PlakaNotu, useTekSefer, useYukle } from '../parcalar'
import { adlar as adlarAl } from '../giseIslem'
import { istisnalar, istisnaBiletAc, istisnaGirissizBiletAc, istisnaKapat, kartCikisOnizle } from '../istisnaIslem'
import { kartCikisBiletYok, kartCikisSonucu, type KartCikisi } from '../../../src/features/istisna/cikisSaati'
import { Bilet } from './Bilet'
import type { EkranOzellik } from '../main'

const PLAKA = { normalizePlaka, plakaGecerli }

// Remembered while the app is open, like the main app's useEkranDurumu.
let sonSekme: Sekme = 'BEKLEYEN'

/**
 * Çözülmemiş kayıtlar (owner: "very important"), the main app's three tabs
 * (141): the camera events it could not match, with their photo and, while
 * waiting, the same actions as the main app — Giriş aç, Giriş aç with a typed time, Çıkış (the plate looked up
 * at once, a sheet with the exit at the card's time — 100), the ticket,
 * Kapat. Delete stays the Yönetici's.
 */
export function Istisnalar(o: EkranOzellik) {
  const { s, git } = o
  const [sekme, setSekme] = useState<Sekme>(sonSekme)
  // The answer carries its tab: the old tab's cards never show under the new one.
  const y = useYukle(() => istisnalar(s, sekme).then((liste) => ({ sekme, liste })), [sekme], 15000, 'istisnalar:' + sekme)
  const ad = useYukle(() => adlarAl(s), [], 300000, 'gise:adlar').veri || new Map<string, string>()
  const liste = y.veri && y.veri.sekme === sekme ? y.veri.liste : null
  const [basari, setBasari] = useState<{
    plaka: string
    biletId: string
    metin?: string
  } | null>(null)
  const [sayfa, setSayfa] = useState<KartCikisi | null>(null)
  return (
    <Ekran baslik="Çözülmemiş kayıtlar" ust={<Geri metin="Gişe" onBas={() => git({ ekran: 'gise' })} />}>
      <p class="bilgi">Kameranın bilet açamadığı araçlar</p>
      <div class="cipler">
        {SEKMELER.map((x) => (
          <button
            key={x.deger}
            type="button"
            class={sekme === x.deger ? 'cip secili' : 'cip'}
            onClick={() => {
              sonSekme = x.deger
              setSekme(x.deger)
            }}
          >
            {x.etiket}
          </button>
        ))}
      </div>
      {basari && (
        <Kart ton="basari">
          <p>
            {formatPlaka(basari.plaka)} {basari.metin || 'girişi açıldı'}.
          </p>
          <Dugme metin="Bileti aç" ikincil onBas={() => git({ ekran: 'bilet', biletId: basari.biletId })} />
        </Kart>
      )}
      <Hata metin={y.hata} />
      {!liste && !y.hata && <Iskelet adet={2} sayfa />}
      {liste && liste.length === 0 && <Bilgi metin={SEKME_BOS[sekme].title + '.'} />}
      {liste &&
        liste.map((i) => (
          <IstisnaKarti
            key={i.id}
            i={i}
            kimAdi={adCoz(i.cozuldu_by, ad)}
            s={s}
            git={git}
            bitti={(r) => {
              if (r) setBasari(r)
              y.yenile()
            }}
            cikisAc={setSayfa}
          />
        ))}
      {sayfa && (
        <Bilet
          {...o}
          key={sayfa.istisnaId}
          biletId={sayfa.onizleme.bilet_id}
          kart={sayfa}
          kapat={(r) => {
            setSayfa(null)
            if (r) setBasari(r)
            y.yenile()
          }}
        />
      )}
    </Ekran>
  )
}

type Mod = null | 'kapat'

function IstisnaKarti({
  i,
  kimAdi,
  s,
  git,
  bitti,
  cikisAc,
}: {
  i: Istisna
  /** Who resolved it (adCoz). */
  kimAdi: string | null
  s: EkranOzellik['s']
  git: EkranOzellik['git']
  bitti: (r: { plaka: string; biletId: string } | null) => void
  /** 100: opens the sheet (exit at the card's time). */
  cikisAc: (k: KartCikisi) => void
}) {
  const e = eylemler(i)
  const [mod, setMod] = useState<Mod>(null)
  const [plaka, setPlaka] = useState(baslangicPlakasi(i))
  // 072: the entry time starts EMPTY and must be typed, with a reason (main app).
  const [saatYerel, setSaatYerel] = useState('')
  const [sebep, setSebep] = useState('')
  const [saatHata, setSaatHata] = useState<{ alan: 'giris' | 'sebep'; metin: string } | null>(null)
  // The button only ASKS; the ticket opens from the sheet (owner 2026-10-31).
  const [onay, setOnay] = useState(false)
  const [metin, setMetin] = useState('')
  const [hata, setHata] = useState<string | null>(null)
  const [mesgul, calistir] = useTekSefer()
  const not = tahminNotu(i)
  const durum = sekmesi(i)
  const bekliyor = durum === 'BEKLEYEN'

  function ac(m: Mod) {
    setMod(m)
    setHata(null)
    setMetin('')
  }
  function girisSor() {
    if (!plakaGecerli(plaka) || mesgul) return
    setHata(null)
    setOnay(true)
  }
  // 100: Çıkış looks the typed plate up at once; a miss is said under it.
  // 105: on the tek kapı "no open ticket" card a miss with a typed entry
  // time opens the ticket from that time, then the exit at the card's time.
  function cikisSor() {
    if (mesgul) return
    setHata(null)
    setSaatHata(null)
    const p = normalizePlaka(plaka)
    let uyari: string | null = null
    const ara = () =>
      kartCikisOnizle(s, i.id, p, PLAKA).then((r) => {
        const k = kartCikisSonucu(r)
        if (k.tur === 'SAYFA') {
          cikisAc({ istisnaId: i.id, plaka: p, onizleme: k.onizleme })
          return null
        }
        return k.metin
      })
    calistir(
      () =>
        ara().then((ilk) => {
          const adim = kartCikisBiletYok(ilk, e.girisSaati, saatYerel !== '')
          if (adim.tur === 'BITTI') return
          if (adim.tur === 'UYARI') {
            uyari = adim.metin
            return
          }
          const k = kartGirissizCikis(saatYerel, sebep, i.kaynak_zaman || i.alindi_zaman, new Date())
          if (k.hata !== null) {
            setSaatHata({ alan: k.alan, metin: k.hata })
            return
          }
          return istisnaGirissizBiletAc(s, i.id, p, k.girisISO, k.sebep, PLAKA)
            .then(ara)
            .then((m) => {
              uyari = m
            })
        }),
      () => setHata(uyari),
      (m) => setHata(m || 'Bilet aranamadı. Tekrar deneyin.'),
    )
  }
  function girisAc() {
    if (!onay) return
    let sonuc: { bilet_id: string; plaka: string } | null = null
    calistir(
      () =>
        istisnaBiletAc(s, i.id, plaka, PLAKA).then((r) => {
          sonuc = r
        }),
      () => {
        setOnay(false)
        bitti(sonuc ? { plaka: sonuc.plaka, biletId: sonuc.bilet_id } : null)
      },
      // Closed, and the reason goes under the plate: the likeliest refusal
      // ("plate already inside") is fixed in the field, not in the sheet.
      (m) => {
        setOnay(false)
        setHata(m || 'Giriş açılamadı.')
      },
    )
  }

  // The main app's card (PlakaKontrol): lane · time, photo, one status line,
  // the short "what to do", the plate, then the actions.
  return (
    <Kart>
      <p class="meta">
        {/* 109: no "Tek kapı" — a single-gate card shows only its time. */}
        {[kartYonEtiketi(i.yon), formatGoreceli(i.kaynak_zaman || i.created_at)].filter(Boolean).join(' · ')}
      </p>
      <Foto s={s} yol={i.foto_path} yakin={i.yakin_path} etiket={kartYonEtiketi(i.yon) || 'Kamera'} />
      <p class={bekliyor ? 'durum-satiri' : durum === 'COZULMUS' ? 'durum-satiri cozuldu' : 'durum-satiri kapandi'}>
        <span class="durum-nokta" />
        <span class="esnek">{kisaDurum(i)}</span>
      </p>
      {bekliyor && (
        <p class="kucuk">
          {not ? `${not} ` : ''}
          {aciklama(i)}
        </p>
      )}
      {kimSatirlari(i, kimAdi).map((k) => (
        <p key={k.etiket} class="kucuk kim-satiri">
          {k.etiket}: <b>{k.ad}</b>
          {k.zaman ? ` · ${formatTam(k.zaman)}` : ''}
        </p>
      ))}

      {mod === 'kapat' ? (
        <div class="panel">
          <p class="panel-baslik">Kaydı kapat</p>
          <p class="kucuk">Kayıt silinmez, sebebiyle Kapatılan sekmesine geçer.</p>
          {/* 103 (owner 01.12): everyone writes a reason, as in the main app. */}
          <Alan
            etiket="Sebep"
            value={metin}
            maxLength={200}
            placeholder="Polis aracı, park etmedi"
            onInput={(ev) => {
              setMetin(ev.currentTarget.value)
              setHata(null)
            }}
          />
          <Hata metin={hata} />
          <Dugme
            metin="Kapat"
            mesgul={mesgul}
            buyuk
            devreDisi={kapatSebebi(metin) === null}
            onBas={() => {
              const sebep = kapatSebebi(metin)
              if (sebep === null) return
              calistir(
                () => istisnaKapat(s, i.id, sebep),
                () => bitti(null),
                setHata,
              )
            }}
          />
          <Dugme metin="Vazgeç" ikincil onBas={() => ac(null)} />
        </div>
      ) : (
        <>
          {/* 100: an exit card gets the field too — the plate is checked at once. */}
          {e.girisAc || e.cikis ? (
            <>
              <input
                class="alan-girdi plaka-girdi"
                placeholder="Plakayı yazın"
                value={plaka}
                maxLength={15}
                autoComplete="off"
                spellcheck={false}
                onInput={(ev) => {
                  setPlaka(normalizePlaka(ev.currentTarget.value))
                  setHata(null)
                }}
                style={{ marginBottom: '12px' }}
              />
              <PlakaNotu plaka={plaka} />
            </>
          ) : bekliyor || i.plaka ? (
            <p class="buyuk-plaka" style={{ textAlign: 'center' }}>
              {i.plaka ? formatPlaka(i.plaka) : '—'}
            </p>
          ) : null}
          {e.girisSaati && (
            <>
              {/* Araç Girişi's field, as in the main app: no min/max. */}
              <label class="alan">
                <span class="alan-etiket">Giriş tarihi ve saati</span>
                <input
                  class="alan-girdi"
                  type="datetime-local"
                  value={saatYerel}
                  onInput={(ev) => {
                    setSaatYerel(ev.currentTarget.value)
                    setSaatHata(null)
                  }}
                />
                {saatHata && saatHata.alan === 'giris' && <span class="alan-hata">{saatHata.metin}</span>}
              </label>
              <label class="alan">
                <span class="alan-etiket">Sebep</span>
                <input
                  class="alan-girdi"
                  value={sebep}
                  maxLength={200}
                  placeholder="Kamera görmedi"
                  onInput={(ev) => {
                    setSebep(ev.currentTarget.value)
                    setSaatHata(null)
                  }}
                />
                {saatHata && saatHata.alan === 'sebep' && <span class="alan-hata">{saatHata.metin}</span>}
              </label>
            </>
          )}
          <Hata metin={hata} />
          {(e.girisAc || e.bileteGit || e.cikis) && (
            <div class="dugme-cifti">
              {e.girisAc && (
                <Dugme metin="Giriş aç" mesgul={mesgul} devreDisi={!plakaGecerli(plaka)} onBas={girisSor} />
              )}
              {e.bileteGit && <Dugme metin="Bilete git" onBas={() => git({ ekran: 'bilet', biletId: e.bileteGit as string })} />}
              {e.cikis && (
                <Dugme metin="Çıkış" ikincil mesgul={mesgul} devreDisi={!plakaGecerli(plaka)} onBas={cikisSor} />
              )}
            </div>
          )}
          {e.kapat && (
            <div class="yan-yana">
              <span style={{ display: 'inline-block' }}>
                <button type="button" class="dugme dugme-ikincil" style={{ width: 'auto', padding: '0 20px' }} onClick={() => ac('kapat')}>
                  Kapat
                </button>
              </span>
            </div>
          )}
        </>
      )}
      {onay && (
        <Onay baslik="Giriş açılsın mı?" onayMetni="Giriş aç" mesgul={mesgul} onVazgec={() => setOnay(false)} onOnay={girisAc}>
          <p>{formatPlaka(plaka)} için giriş bileti açılacak.</p>
        </Onay>
      )}
    </Kart>
  )
}
