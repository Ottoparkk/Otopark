import { useState } from 'preact/hooks'
import { formatPlaka, normalizePlaka, plakaGecerli } from '../../../src/lib/plaka'
import { formatTL, kurusToInput, parseTLToKurus } from '../../../src/lib/money'
import { formatTam, formatTarih, istanbulGun } from '../../../src/lib/dates'
import { normalizeTel } from '../../../src/lib/telefon'
import { ayinGunu, sonrakiYenileme, yenilemeDonemi } from '../../../src/lib/abonman'
import {
  abonmanAra,
  abonmanGruplari,
  eklendiMetni,
  kalanRozeti,
  kisaTarih,
  onayRozeti,
  sekmeDurumlari,
  type AbonmanSiralama,
} from '../../../src/features/abonman/liste'
import { ODEME_ETIKET, type AbonmanDurum, type OdemeYontemi } from '../../../src/lib/types'
import {
  Alan,
  Bilgi,
  Cip,
  Dugme,
  Ekran,
  Geri,
  Hata,
  Iskelet,
  Kart,
  OdemeCip,
  Onay,
  PlakaNotu,
  Rozet,
  Satir,
  useTekSefer,
  useYukle,
  YontemSecici,
} from '../parcalar'
import { SimgeAra } from '../simgeler'
import {
  abonmanAl,
  abonmanEkle,
  abonmanFormu,
  abonmanTahsil,
  abonmanTahsilatlari,
  abonmanlar,
  type AbonmanFormu,
  type AbonmanGirdi,
} from '../abonmanIslem'
import { abonmanTamAy, onayAcik as onayAcikOku } from '../giseIslem'
import type { EkranOzellik } from '../main'

const SEKMELER: { value: AbonmanDurum; label: string; bos: string }[] = [
  { value: 'AKTIF', label: 'Aktif', bos: 'Abonman yok' },
  { value: 'DOLDU', label: 'Doldu', bos: 'Dolan abonman yok' },
  { value: 'IPTAL', label: 'İptal', bos: 'İptal edilen abonman yok' },
]
const GUNLER = Array.from({ length: 31 }, (_, i) => i + 1)
const FORM_ARACLARI = { normalizePlaka, plakaGecerli, parseTLToKurus, normalizeTel }

// Remembered while the app is open, like the main app's useEkranDurumu.
const durum: { filtre: AbonmanDurum; q: string; siralama: AbonmanSiralama } = { filtre: 'AKTIF', q: '', siralama: 'VARSAYILAN' }

function bugununGunu(): number {
  return Number(istanbulGun().slice(8, 10))
}
function bosForm(): AbonmanFormu {
  return { plaka: '', ad: '', tel: '', ucret: '', gun: bugununGunu(), tutar: '', tutarElle: false, yontem: 'NAKIT' }
}

/**
 * Abonmanlar, as the main app's AbonmanListe: "+" in the bar, Aktif / Doldu /
 * İptal, search and order on one row, grouped by payment day. "+" asks in a
 * form, the read-back sheet sends it (abonman_ekle with its first payment).
 */
export function Abonman({ s, git }: EkranOzellik) {
  const y = useYukle(() => abonmanlar(s), [], 60000, 'abonmanlar')
  const onayAcik = useYukle(() => onayAcikOku(s), [], 600000, 'onayAcik').veri === true // 127
  const [filtre, setFiltreH] = useState<AbonmanDurum>(durum.filtre)
  const [q, setQH] = useState(durum.q)
  const [siralama, setSiralamaH] = useState<AbonmanSiralama>(durum.siralama)
  const [acik, setAcik] = useState(false)
  const [form, setForm] = useState<AbonmanFormu>(bosForm)
  const [hata, setHata] = useState<string | null>(null)
  const [onay, setOnay] = useState<AbonmanGirdi | null>(null)
  const [onayHata, setOnayHata] = useState<string | null>(null)
  // 115: the one line after "Ekle" ("Yönetici onayına gönderildi.").
  const [basari, setBasari] = useState<string | null>(null)
  const [mesgul, calistir] = useTekSefer()

  const setFiltre = (f: AbonmanDurum) => setFiltreH((durum.filtre = f))
  const setQ = (v: string) => setQH((durum.q = v))
  const setSiralama = (v: AbonmanSiralama) => setSiralamaH((durum.siralama = v))
  const set = (yama: Partial<AbonmanFormu>) => {
    setForm((f) => ({ ...f, ...yama }))
    setHata(null)
  }

  const bugun = istanbulGun()
  // 115: Aktif also lists the ones awaiting the Yönetici's approval.
  const durumlar = sekmeDurumlari(filtre)
  const liste = (y.veri || []).filter((a) => durumlar.indexOf(a.durum) >= 0)
  const gruplar = abonmanGruplari(abonmanAra(liste, q), filtre, siralama)
  const bosMetni = (SEKMELER.find((x) => x.value === filtre) || { bos: 'Abonman yok' }).bos
  const bitis = sonrakiYenileme(form.gun, bugun)

  const arti = (
    <button
      type="button"
      class="ust-ekle"
      aria-label="Abonman ekle"
      title="Abonman ekle"
      onClick={() => {
        setForm(bosForm())
        setHata(null)
        setBasari(null)
        setAcik(true)
      }}
    >
      Ekle +
    </button>
  )

  if (acik) {
    return (
      <Ekran baslik="Yeni abonman" ust={<Geri metin="Vazgeç" onBas={() => setAcik(false)} />}>
        <label class="alan">
          <span class="alan-etiket">Plaka</span>
          <input
            class="alan-girdi plaka-girdi"
            value={form.plaka}
            placeholder="34ABC123"
            maxLength={15}
            autoCapitalize="characters"
            autoComplete="off"
            spellcheck={false}
            onInput={(e) => set({ plaka: normalizePlaka(e.currentTarget.value) })}
          />
        </label>
        <PlakaNotu plaka={form.plaka} />
        <Alan etiket="Müşteri adı" value={form.ad} maxLength={80} onInput={(e) => set({ ad: e.currentTarget.value })} />
        <Alan
          etiket="Telefon (isteğe bağlı)"
          value={form.tel}
          inputMode="tel"
          placeholder="5XXXXXXXXX"
          maxLength={10}
          onInput={(e) => set({ tel: e.currentTarget.value })}
        />
        <Alan etiket="Aylık ücret (₺)" value={form.ucret} inputMode="decimal" onInput={(e) => set({ ucret: e.currentTarget.value })} />
        <label class="alan">
          <span class="alan-etiket">Ödeme günü</span>
          <select class="alan-girdi" value={String(form.gun)} onChange={(e) => set({ gun: Number(e.currentTarget.value) })}>
            {GUNLER.map((n) => (
              <option key={n} value={n}>
                {ayinGunu(n)}
              </option>
            ))}
          </select>
          {bitis && <span class="alan-ipucu">Geçerli: bugün — {formatTarih(bitis)}</span>}
        </label>
        <div class="kart-ayrac" style={{ margin: '4px 0 14px' }} />
        <p class="kart-baslik">İLK ÖDEME</p>
        <Alan
          etiket="Tutar (₺)"
          value={form.tutarElle ? form.tutar : form.ucret}
          inputMode="decimal"
          onInput={(e) => set({ tutar: e.currentTarget.value, tutarElle: true })}
        />
        <YontemSecici deger={form.yontem} sec={(v) => set({ yontem: v })} />
        <div style={{ marginTop: '12px' }}>
          <Hata metin={hata} />
        </div>
        <Dugme
          metin="Ekle"
          buyuk
          onBas={() => {
            const r = abonmanFormu(form, FORM_ARACLARI)
            if ('hata' in r) return setHata(r.hata)
            setOnayHata(null)
            setOnay(r.girdi)
          }}
        />
        {onay && (
          <Onay
            baslik="Abonman eklensin mi?"
            onayMetni="Ekle"
            hata={onayHata}
            mesgul={mesgul}
            onVazgec={() => setOnay(null)}
            onOnay={() =>
              calistir(
                // The state the server wrote says which line to show.
                () =>
                  abonmanEkle(s, onay).then((id) =>
                    abonmanAl(s, id).then(
                      (a) => setBasari(eklendiMetni(a.durum)),
                      () => setBasari(eklendiMetni('BEKLIYOR')),
                    ),
                  ),
                () => {
                  setOnay(null)
                  setAcik(false)
                  y.yenile()
                },
                (m) => setOnayHata(m || 'Abonman eklenemedi. Aynı plakada çakışan bir dönem olabilir.'),
              )
            }
          >
            <p class="buyuk-plaka">{formatPlaka(onay.plaka)}</p>
            <p>
              {formatTL(onay.ucret_kurus)} / ay · {ayinGunu(onay.yenileme_gunu)}
            </p>
            <p>{formatTarih(sonrakiYenileme(onay.yenileme_gunu, istanbulGun()) || '')} tarihine kadar geçerli.</p>
            <p class="yazi-uyari">
              {onay.tutar_kurus > 0 && onay.yontem
                ? `İlk ödeme ${formatTL(onay.tutar_kurus)} · ${ODEME_ETIKET[onay.yontem]}`
                : 'İlk ödeme alınmadı'}
            </p>
            {onayAcik && <p>Yönetici onayına gider.</p>}
          </Onay>
        )}
      </Ekran>
    )
  }

  return (
    <Ekran baslik="Abonmanlar" ust={arti}>
      <div class="cipler">
        {SEKMELER.map((f) => (
          <button key={f.value} type="button" class={filtre === f.value ? 'cip secili' : 'cip'} onClick={() => setFiltre(f.value)}>
            {f.label}
          </button>
        ))}
      </div>
      <div class="ara-sirala">
        <label class="arama esnek">
          <span class="arama-simge">
            <SimgeAra boyut={20} />
          </span>
          <input
            class="alan-girdi arama-girdi"
            value={q}
            aria-label="Plaka veya isim ara"
            placeholder="Plaka, isim"
            autoComplete="off"
            spellcheck={false}
            onInput={(e) => setQ(e.currentTarget.value)}
          />
        </label>
        <select
          class="alan-girdi sirala"
          aria-label="Sıralama"
          value={siralama}
          onChange={(e) => setSiralama(e.currentTarget.value as AbonmanSiralama)}
        >
          <option value="VARSAYILAN">{filtre === 'AKTIF' ? 'Ödeme günü' : 'Bitiş tarihi'}</option>
          <option value="ARTAN">Düşük → yüksek</option>
          <option value="AZALAN">Yüksek → düşük</option>
        </select>
      </div>
      {basari && (
        <Kart ton="basari">
          <p>{basari}</p>
        </Kart>
      )}
      <Hata metin={y.hata} />
      {!y.veri && !y.hata && <Iskelet />}
      {y.veri && liste.length === 0 && (
        <div class="bos">
          <p class="bos-baslik">{bosMetni}</p>
          {filtre === 'AKTIF' && <p class="kucuk">Aylık müşterileri buradan ekleyin; girişte tanınırlar.</p>}
        </div>
      )}
      {y.veri && liste.length > 0 && gruplar.length === 0 && (
        <div class="bos">
          <p class="bos-baslik">Sonuç yok</p>
          <p class="kucuk">Başka bir plaka ya da isim deneyin.</p>
        </div>
      )}
      {gruplar.map((g) => (
        <div key={String(g.gun)}>
          {g.gun !== null && (
            <p class="bolum abonman-grup">
              <span class="esnek">{ayinGunu(g.gun)}</span>
              <span class="abonman-grup-ozet">
                {g.adet} abonman · {formatTL(g.toplamKurus)}
              </span>
            </p>
          )}
          {g.ogeler.map((a) => {
            const rozet = kalanRozeti(a, bugun)
            const bekliyor = onayRozeti(a)
            return (
              <button key={a.id} type="button" class="arac" onClick={() => git({ ekran: 'abonmanDetay', id: a.id })}>
                <span class="esnek">
                  <span class="arac-plaka">{formatPlaka(a.plaka)}</span>
                  <span class="arac-alt" style={{ display: 'block' }}>
                    {a.musteri_ad || 'İsimsiz'} · {kisaTarih(a.baslangic)} → {kisaTarih(a.bitis)}
                  </span>
                  {bekliyor && <Rozet metin={bekliyor} ton="uyari" />}
                  {rozet && <Rozet metin={rozet} ton="uyari" />}
                </span>
                <span class="arac-sag">{formatTL(a.ucret_kurus)}</span>
              </button>
            )
          })}
        </div>
      ))}
    </Ekran>
  )
}

/** One abonman: details, "Tahsilat al" (every staff role, 062), its payments. */
export function AbonmanDetay({ s, git, id }: EkranOzellik & { id: string }) {
  const y = useYukle(() => Promise.all([abonmanAl(s, id), abonmanTahsilatlari(s, id)]), [id], 60000, 'abonman:' + id)
  const onayAcik = useYukle(() => onayAcikOku(s), [], 600000, 'onayAcik').veri === true // 127
  const tamAy = useYukle(() => abonmanTamAy(s), [], 60000, 'abonmanTamAy').veri === true // 136
  const [acik, setAcik] = useState(false)
  const [tutar, setTutar] = useState('')
  const [yontem, setYontem] = useState<OdemeYontemi | null>(null)
  const [yenile, setYenile] = useState(true)
  const [hata, setHata] = useState<string | null>(null)
  const [basari, setBasari] = useState<string | null>(null)
  const [mesgul, calistir] = useTekSefer()
  const geri = <Geri onBas={() => git({ ekran: 'abonman' })} />
  if (!y.veri) {
    return (
      <Ekran baslik="Abonman" ust={geri}>
        <Hata metin={y.hata} />
        {!y.hata && <Iskelet adet={2} sayfa />}
      </Ekran>
    )
  }
  const [a, tahsilatlar] = y.veri
  const rozet = kalanRozeti(a, istanbulGun())
  const kurus = parseTLToKurus(tutar)
  // The main app's rule and words: running → longer, over → a new period.
  const suresiVar = a.durum === 'AKTIF' && a.bitis >= istanbulGun()
  const donem = yenilemeDonemi(a, istanbulGun(), tamAy)
  return (
    <Ekran baslik={formatPlaka(a.plaka)} ust={geri}>
      <Kart>
        <div class="plaka-satiri">
          <div>
            <p class="ikili-v">{formatTL(a.ucret_kurus, { decimals: 0 })}</p>
            <p class="ikili-k">aylık ücret</p>
          </div>
          {a.durum === 'BEKLIYOR' ? (
            <Cip metin="Onay bekliyor" ton="uyari" />
          ) : a.durum === 'IPTAL' ? (
            <Cip metin="İptal" ton="notr" />
          ) : a.durum === 'DOLDU' ? (
            <Cip metin="Süresi doldu" ton="notr" />
          ) : rozet ? (
            <Cip metin={rozet} ton="uyari" />
          ) : (
            <Cip metin="Aktif" ton="basari" />
          )}
        </div>
        <Satir k="Müşteri" v={a.musteri_ad || 'İsimsiz müşteri'} />
        <Satir k="Geçerli" v={`${kisaTarih(a.bitis)} tarihine kadar`} />
        {a.musteri_tel && <Satir k="Telefon" v={a.musteri_tel} />}
        {a.notlar && <Satir k="Not" v={a.notlar} />}
        {a.ret_sebep && <Satir k="Ret sebebi" v={a.ret_sebep} />}
      </Kart>
      {basari && (
        <Kart ton="basari">
          <p>{basari}</p>
        </Kart>
      )}
      {/* 115: a waiting abonman takes no payment until the Yönetici approves. */}
      {a.durum !== 'IPTAL' &&
        a.durum !== 'BEKLIYOR' &&
        (acik ? (
          <div class="panel">
            <p class="panel-baslik">Abonman tahsilatı</p>
            <Alan etiket="Tutar (₺)" inputMode="decimal" value={tutar} onInput={(e) => setTutar(e.currentTarget.value)} />
            <p class="alan-etiket">Ödeme yöntemi</p>
            <YontemSecici deger={yontem} sec={setYontem} />
            <button
              type="button"
              role="switch"
              aria-checked={yenile}
              class={yenile ? 'hizmet-anahtar donem-anahtar acik' : 'hizmet-anahtar donem-anahtar'}
              onClick={() => setYenile(!yenile)}
            >
              <span class="ad">
                <b>{suresiVar ? 'Dönemi uzat' : 'Yeni dönem başlat'}</b>
                <span class="donem-tarih">
                  {!yenile
                    ? 'Dönem değişmez'
                    : donem.bit
                      ? `${formatTarih(donem.bas)} — ${formatTarih(donem.bit)}`
                      : ayinGunu(a.yenileme_gunu || Number(a.bitis.slice(8, 10)))}
                </span>
              </span>
              <span class="dugmecik" aria-hidden="true" />
            </button>
            <p class="bilgi">
              {onayAcik ? 'Tahsilat Yönetici onayına gider. Tahsilat otomatik tekrarlanmaz.' : 'Tahsilat otomatik tekrarlanmaz.'}
            </p>
            <Hata metin={hata} />
            <Dugme
              metin={kurus ? `${formatTL(kurus)} Tahsil et` : 'Tahsil et'}
              mesgul={mesgul}
              devreDisi={!kurus || !yontem}
              buyuk
              onBas={() =>
                calistir(
                  () =>
                    abonmanTahsil(s, {
                      id: a.id,
                      yontem: yontem as OdemeYontemi,
                      tutar: kurus || 0,
                      yenile,
                    }),
                  () => {
                    setAcik(false)
                    setBasari(`${formatTL(kurus || 0)} tahsil edildi.`)
                    y.yenile()
                  },
                  setHata,
                )
              }
            />
            <Dugme metin="Vazgeç" ikincil onBas={() => setAcik(false)} />
          </div>
        ) : (
          <Dugme
            metin="Tahsilat al"
            buyuk
            onBas={() => {
              setTutar(kurusToInput(a.ucret_kurus))
              setYontem(null)
              setYenile(true)
              setHata(null)
              setBasari(null)
              setAcik(true)
            }}
          />
        ))}
      <p class="bolum">Tahsilatlar</p>
      {tahsilatlar.length === 0 && <Bilgi metin="Tahsilat yok." />}
      {tahsilatlar.map((t) => (
        <Kart key={t.id}>
          <div class="plaka-satiri" style={{ margin: 0 }}>
            <div>
              <p style={{ margin: 0, fontWeight: 700 }}>{formatTL(t.tutar_kurus)}</p>
              <p class="ikili-k">{formatTam(t.created_at)}</p>
            </div>
            <div>
              <OdemeCip yontem={t.yontem} etiket={ODEME_ETIKET[t.yontem]} />{' '}
              {t.iptal_of ? (
                <Cip metin="Ters kayıt" ton="tehlike" />
              ) : t.durum === 'ONAYLANDI' ? (
                <Cip metin="Onaylandı" ton="basari" />
              ) : t.durum === 'REDDEDILDI' ? (
                <Cip metin="Reddedildi" ton="tehlike" />
              ) : (
                <Cip metin="Onay bekliyor" ton="uyari" />
              )}
            </div>
          </div>
        </Kart>
      ))}
    </Ekran>
  )
}
