import { useEffect, useState } from 'react'
import { Link } from 'react-router'
import { IconIleri, IconTerminal } from '../../components/ui/icons'
import {
  Button,
  Card,
  Input,
  LoadError,
  ScreenHeader,
  Select,
} from '../../components/ui/primitives'
import { Toggle } from '../../components/ui/Toggle'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { Spinner } from '../../components/ui/Spinner'
import { useAyarlar } from '../gise/api'
import { useAyarGuncelle } from './api'
import { digitsOnly, formatTL, kurusToInput, parseTLToKurus } from '../../lib/money'
import {
  SAAT_SECENEKLERI,
  vardiyaAyarBaslangic,
  vardiyaAyarHatasi,
  vardiyaAyarYamasi,
  type VardiyaAyarTaslak,
} from '../vardiya/vardiyaAyar'
import { rpcErrorText } from '../../lib/errors'
import type { PlakaSaglayici } from '../../lib/types'
import { PLAKA_MODELLERI, plakaModeliMetni } from '../../lib/plakaModelleri'
import { tekKapiHatasi } from './tekKapiAyar'
import { MenuKart } from './components'

/** Settings read back as words, so the confirmation lists a change, not a number. */
// 0 is out of range since 024, but a row written before it can still hold one.
const gunMetni = (g: number) => (g > 0 ? `${g} gün` : 'kapalı')
const acikKapali = (v: boolean) => (v ? 'açık' : 'kapalı')
/** The real money helpers, handed to the pure kasa settings module. */
const PARA = { parseTLToKurus, kurusToInput }

/** 138: what each mode of the second read does, in a few words. */
type IkinciOkuma = 'KAPALI' | 'DENEME' | 'ACIK'
const IKINCI_OKUMA: Record<IkinciOkuma, { ad: string; not: string }> = {
  KAPALI: { ad: 'Kapalı', not: 'Kameranın okuyamadığı plakalar için.' },
  DENEME: { ad: 'Deneme', not: 'Yalnızca not alır, bilete dokunmaz.' },
  ACIK: { ad: 'Açık', not: 'Emin olunca bileti açar ya da kapatır.' },
}

/** 135's CHECK: 21:00 at the latest, when the report day turns. */
const SAYIM_SAATLERI = SAAT_SECENEKLERI.filter((s) => s <= '21:00')

export default function OtoparkAyarlari() {
  const { data: ayar, isPending, error, refetch } = useAyarlar()
  const guncelle = useAyarGuncelle()

  const [ad, setAd] = useState('')
  const [kapasite, setKapasite] = useState('')
  const [saklama, setSaklama] = useState('')
  const [terk, setTerk] = useState('')
  const [dolulukUyari, setDolulukUyari] = useState('')
  const [saglayici, setSaglayici] = useState<PlakaSaglayici>('KAPALI')
  const [model, setModel] = useState('')
  const [kameraAktif, setKameraAktif] = useState(false)
  const [ikinciOkuma, setIkinciOkuma] = useState<IkinciOkuma>('KAPALI')
  const [gecikme, setGecikme] = useState('')
  const [tkGiris, setTkGiris] = useState('')
  const [tkCikis, setTkCikis] = useState('')
  const [onayAcik, setOnayAcik] = useState(false)
  // 127: Tahsilat onayı (not the dialog above — that is `onayAcik`).
  const [tahsilatOnayi, setTahsilatOnayi] = useState(false)
  // Owner 16.12: the two kasa (shift) settings, moved here from the Kasa
  // screen, which is gone.
  const [kasa, setKasa] = useState<VardiyaAyarTaslak>({ acilisNakit: '', esik: '' })
  // 135 (owner 27.12): from when Personel may count the till.
  const [sayimBas, setSayimBas] = useState('20:30')
  // 136 (owner 27.12): a lapsed abonman renews for a month, not to its payment day.
  const [abonmanTamAy, setAbonmanTamAy] = useState(false)
  const [hata, setHata] = useState<string | null>(null)
  const [kaydedildi, setKaydedildi] = useState(false)

  // Hydrate once the row arrives. The early return below guarantees the form
  // is never drawn before this runs.
  useEffect(() => {
    if (!ayar) return
    setAd(ayar.ad)
    setKapasite(String(ayar.kapasite))
    setSaklama(String(ayar.foto_saklama_gun))
    setTerk(String(ayar.terk_esik_saat))
    setDolulukUyari(String(ayar.doluluk_uyari_yuzde))
    setSaglayici(ayar.plaka_saglayici)
    setModel(ayar.plaka_model ?? '')
    setKameraAktif(ayar.kamera_aktif)
    setIkinciOkuma(ayar.kamera_ikinci_okuma ?? 'KAPALI')
    setGecikme(String(ayar.kamera_gecikme_limiti_dk))
    // ?? : both columns arrive with 037, and their defaults are 3 and 5.
    setTkGiris(String(ayar.tek_kapi_giris_yoksay_dk ?? 2))
    setTkCikis(String(ayar.tek_kapi_cikis_yoksay_dk ?? 5))
    setTahsilatOnayi(ayar.onay_acik === true)
    setKasa(vardiyaAyarBaslangic(ayar, PARA))
    setSayimBas((ayar.sayim_baslangic ?? '20:30').slice(0, 5))
    setAbonmanTamAy(ayar.abonman_tam_ay === true)
  }, [ayar])


  // Owner 10.12: no park yerleri; capacity is only what occupancy is measured against.
  const kapasiteSayi = Number(kapasite) || 0

  /**
   * ⚠ Never render the form over a failed load.
   *
   * If the query errors and we draw the inputs at their empty defaults, the
   * first Save silently overwrites real settings with blanks — and the user,
   * seeing an empty form, reasonably concludes the data was deleted. Fail
   * loudly instead.
   */
  if (isPending) {
    return (
      <div className="py-20">
        <Spinner label="Ayarlar yükleniyor" />
      </div>
    )
  }
  if (error || !ayar) {
    return (
      <div className="px-5">
        <ScreenHeader title="Otopark Ayarları" back="/yonetim" />
        <LoadError error={error} onRetry={() => void refetch()} />
      </div>
    )
  }

  /**
   * Everything Kaydet is about to write, in ONE object.
   *
   * Built here rather than inside kaydet() so the confirmation screen and the
   * mutation read the same values. A dialog that lists one thing while the
   * save writes another is worse than no dialog at all.
   */
  const yeniAyar = {
    ad: ad.trim() || 'Otopark',
    kapasite: kapasiteSayi,
    foto_saklama_gun: Number(saklama) || 0,
    terk_esik_saat: Number(terk) || 48,
    doluluk_uyari_yuzde: Number(dolulukUyari) || 90,
    // Owner 16.12: the two kasa settings are back here (the Kasa screen is
    // gone). Sent only once they pass vardiyaAyarHatasi (dogrula).
    ...(vardiyaAyarHatasi(kasa, PARA) === null && vardiyaAyarYamasi(kasa, PARA)),
    plaka_saglayici: saglayici,
    plaka_model: model.trim() || null,
    kamera_aktif: kameraAktif,
    kamera_gecikme_limiti_dk: Number(gecikme) || 720,
    // The fields are only on screen while the camera is on. With it off the
    // stored values are written back unchanged, so an edit the user can no
    // longer see is neither saved nor able to block the save.
    tek_kapi_giris_yoksay_dk: kameraAktif
      ? Number(tkGiris)
      : (ayar.tek_kapi_giris_yoksay_dk ?? 2),
    tek_kapi_cikis_yoksay_dk: kameraAktif
      ? Number(tkCikis)
      : (ayar.tek_kapi_cikis_yoksay_dk ?? 5),
    // 127. Sent only once the column exists, so a build that reaches the
    // phone before the migration cannot break Kaydet.
    ...(ayar.onay_acik !== undefined && { onay_acik: tahsilatOnayi }),
    // 135 and 136, the same way.
    ...(ayar.sayim_baslangic !== undefined && { sayim_baslangic: sayimBas }),
    ...(ayar.abonman_tam_ay !== undefined && { abonman_tam_ay: abonmanTamAy }),
    ...(ayar.kamera_ikinci_okuma !== undefined && { kamera_ikinci_okuma: ikinciOkuma }),
  }

  /**
   * The diff, in the operator's words.
   *
   * Only rows that actually change are listed — a confirmation that repeats
   * every setting is one nobody reads, and an unread warning is the same as
   * no warning.
   */
  const degisimListesi: string[] = []
  const fark = (etiket: string, eski: string | number, yeni: string | number) => {
    if (String(eski) !== String(yeni)) degisimListesi.push(`${etiket}: ${eski} → ${yeni}`)
  }
  fark('Ad', ayar.ad, yeniAyar.ad)
  fark('Kapasite', ayar.kapasite, yeniAyar.kapasite)
  fark('Doluluk uyarısı', `%${ayar.doluluk_uyari_yuzde}`, `%${yeniAyar.doluluk_uyari_yuzde}`)
  fark('Terk süresi', `${ayar.terk_esik_saat} saat`, `${yeniAyar.terk_esik_saat} saat`)
  fark('Fotoğraf saklama', gunMetni(ayar.foto_saklama_gun), gunMetni(yeniAyar.foto_saklama_gun))
  fark(
    'Plaka okuma',
    acikKapali(ayar.plaka_saglayici !== 'KAPALI'),
    acikKapali(yeniAyar.plaka_saglayici !== 'KAPALI'),
  )
  fark(
    'Plaka okuma modeli',
    plakaModeliMetni(ayar.plaka_model),
    plakaModeliMetni(yeniAyar.plaka_model),
  )
  fark('Kamera girişi', acikKapali(ayar.kamera_aktif), acikKapali(yeniAyar.kamera_aktif))
  if (yeniAyar.kamera_aktif) {
    fark(
      'Kamera gecikme sınırı',
      `${ayar.kamera_gecikme_limiti_dk} dk`,
      `${yeniAyar.kamera_gecikme_limiti_dk} dk`,
    )
    fark(
      'Tek kapı: girişten sonra yok sayma',
      `${ayar.tek_kapi_giris_yoksay_dk ?? 2} dk`,
      `${yeniAyar.tek_kapi_giris_yoksay_dk} dk`,
    )
    fark(
      'Tek kapı: çıkıştan sonra yok sayma',
      `${ayar.tek_kapi_cikis_yoksay_dk ?? 5} dk`,
      `${yeniAyar.tek_kapi_cikis_yoksay_dk} dk`,
    )
  }
  fark('Tahsilat onayı', acikKapali(ayar.onay_acik === true), acikKapali(tahsilatOnayi))
  if (vardiyaAyarHatasi(kasa, PARA) === null) {
    const k = vardiyaAyarYamasi(kasa, PARA)
    fark('Açılış nakdi', formatTL(ayar.vardiya_acilis_nakit_kurus ?? 0), formatTL(k.vardiya_acilis_nakit_kurus))
  }
  fark('Kasa sayımı başlangıcı', (ayar.sayim_baslangic ?? '20:30').slice(0, 5), sayimBas)
  fark('Süresi dolan abonmana tam ay', acikKapali(ayar.abonman_tam_ay === true), acikKapali(abonmanTamAy))
  fark(
    'Yapay zekâ ile ikinci okuma',
    IKINCI_OKUMA[ayar.kamera_ikinci_okuma ?? 'KAPALI'].ad,
    IKINCI_OKUMA[ikinciOkuma].ad,
  )
  if (ayar.onay_acik === true && !tahsilatOnayi) {
    degisimListesi.push('Onay bekleyen tahsilat ve abonmanlar kasaya geçer')
  }

  /** The single validation site: the dialog never promises a save that cannot happen. */
  function dogrula(): string | null {
    if (kapasiteSayi < 1) return 'Kapasite en az 1 olmalı.'
    const kasaSorun = vardiyaAyarHatasi(kasa, PARA)
    if (kasaSorun) return kasaSorun
    // Mirrors the RPC's own ceiling, so the limit is explained here instead of
    // arriving as a rejection after the settings have already been written.
    if (kapasiteSayi > 2000) {
      return 'Kapasite en fazla 2000 olabilir.'
    }
    // Mirrors the CHECK added in 024. Storage is finite and a plate photo is
    // personal data, so "keep forever" is not an option the screen offers.
    const gun = Number(saklama) || 0
    if (gun < 1 || gun > 30) return 'Fotoğraf saklama süresi 1-30 gün arasında olmalı.'
    // Mirrors the CHECKs in 037. Only while the fields are on screen — with the
    // camera off the stored values are written back untouched (see yeniAyar).
    if (kameraAktif) {
      const tekKapi = tekKapiHatasi(tkGiris, tkCikis)
      if (tekKapi) return tekKapi
    }
    return null
  }

  function kaydetOnayla() {
    const sorun = dogrula()
    setHata(sorun)
    if (sorun) return
    setOnayAcik(true)
  }

  /** Runs only from the confirmation dialog — dogrula() has already passed. */
  async function kaydet() {
    setHata(null)
    try {
      await guncelle.mutateAsync(yeniAyar)
    } catch (err) {
      setHata(rpcErrorText(err, 'Ayarlar kaydedilemedi.'))
      return
    }

    setOnayAcik(false)
    setKaydedildi(true)
    setTimeout(() => setKaydedildi(false), 2500)
  }

  return (
    <div>
      <ScreenHeader title="Otopark Ayarları" back="/yonetim" />

      <div className="space-y-4 px-5">
        {/* 084 terminals, moved here from the Yönetim menu (owner 29.11), at
            the top. Its own screen: it writes at once, not with this form's Kaydet. */}
        <MenuKart
          satir
          to="/yonetim/terminaller"
          tone="accent"
          icon={<IconTerminal size={22} />}
          baslik="Terminaller"
          aciklama="Ortak el terminali: isim + PIN ile devir"
        />

        <Card className="space-y-4">
          <p className="text-label font-medium tracking-wide text-faint uppercase">Otopark</p>
          <Input label="Ad" value={ad} onChange={(e) => setAd(e.target.value)} maxLength={80} />
          <Input
            label="Kapasite"
            value={kapasite}
            onChange={(e) => setKapasite(digitsOnly(e.target.value, 4))}
            inputMode="numeric"
          />
          <Input
            label="Doluluk uyarısı (%)"
            value={dolulukUyari}
            onChange={(e) => setDolulukUyari(digitsOnly(e.target.value, 3))}
            inputMode="numeric"
          />
          <Input
            label="Terk edilmiş sayılma süresi (saat)"
            value={terk}
            onChange={(e) => setTerk(digitsOnly(e.target.value, 3))}
            inputMode="numeric"
          />
        </Card>

        {/* Owner 16.12: moved from the Kasa screen. Açılış nakdi: what the
            till starts with after each count. Kasa kapanma süresi left the
            screen (owner 17.12): since 085 an uncounted shift carries its
            cash into the next, so it changed nothing; the loaded value is
            sent back unchanged. */}
        <Card className="space-y-4">
          <p className="text-label font-medium tracking-wide text-faint uppercase">Kasa</p>
          <Input
            label="Açılış nakdi (₺)"
            value={kasa.acilisNakit}
            onChange={(e) => setKasa({ ...kasa, acilisNakit: e.target.value })}
            inputMode="decimal"
          />
          {ayar.sayim_baslangic !== undefined && (
            <Select label="Kasa sayımı başlangıcı" value={sayimBas} onChange={(e) => setSayimBas(e.target.value)}>
              {SAYIM_SAATLERI.map((s) => (
                <option key={s} value={s}>
                  {s}
                </option>
              ))}
              {!SAYIM_SAATLERI.includes(sayimBas) && <option value={sayimBas}>{sayimBas}</option>}
            </Select>
          )}
        </Card>

        {ayar.abonman_tam_ay !== undefined && (
          <Card className="space-y-4">
            <p className="text-label font-medium tracking-wide text-faint uppercase">Abonman</p>
            <Toggle
              checked={abonmanTamAy}
              onChange={setAbonmanTamAy}
              label="Süresi dolana tam ay"
              hint={abonmanTamAy ? 'Ödediği günden bir ay sürer.' : 'Ödeme gününe kadar sürer.'}
            />
          </Card>
        )}

        {/* 127 (owner 10.12): Finans › Onay, kept behind a switch. Off: every
            collection and a Personel's new abonman count at once. Only once
            the column exists (migration before deploy). */}
        {ayar.onay_acik !== undefined && (
          <Card className="space-y-4">
            <p className="text-label font-medium tracking-wide text-faint uppercase">Tahsilat onayı</p>
            <Toggle
              checked={tahsilatOnayi}
              onChange={setTahsilatOnayi}
              label="Tahsilat onayı açık"
              hint={
                tahsilatOnayi
                  ? 'Tahsilat ve Personel’in abonmanı Yönetici onayı bekler.'
                  : 'Tahsilat doğrudan kasaya girer.'
              }
            />
          </Card>
        )}

        <Card className="space-y-4">
          <p className="text-label font-medium tracking-wide text-faint uppercase">
            Fotoğraf saklama (KVKK)
          </p>
          <Input
            label="Saklama süresi (gün)"
            value={saklama}
            onChange={(e) => setSaklama(digitsOnly(e.target.value, 2))}
            inputMode="numeric"
            hint="1-30 gün"
          />
        </Card>

        <Card className="space-y-4">
          <p className="text-label font-medium tracking-wide text-faint uppercase">Plaka okuma</p>
          <Toggle
            checked={saglayici !== 'KAPALI'}
            onChange={(v) => setSaglayici(v ? 'VLM' : 'KAPALI')}
            label="Plaka okuma açık"
          />
          {/* Since bridge 1.3.0 the camera reads plates on the laptop and never
              asks the server, so this switch only drives the phone's OCR
              (plaka-oku). Exception: a bridge rolled back to 1.2.x still sends
              photos, and kamera-webhook refuses them with this switch off. */}
          {/* Only for the Claude reader: the other provider has no models, and
              this would read as a choice that does nothing. */}
          {saglayici === 'VLM' && (
            <Select
              label="Okuma modeli"
              value={model}
              onChange={(e) => setModel(e.target.value)}
            >
              <option value="">{plakaModeliMetni(null)}</option>
              {PLAKA_MODELLERI.map((m) => (
                <option key={m.id} value={m.id}>
                  {m.onerilen ? `${m.etiket} — önerilen` : m.etiket}
                </option>
              ))}
              {/* A value written by hand that is not on the list. Shown as what
                  it is instead of being swapped for something on the list —
                  the server is using the default for it right now. */}
              {model !== '' && !PLAKA_MODELLERI.some((m) => m.id === model) && (
                <option value={model}>{plakaModeliMetni(model)}</option>
              )}
            </Select>
          )}
        </Card>

        <Card className="space-y-4">
          <p className="text-label font-medium tracking-wide text-faint uppercase">Kamera</p>
          <Toggle
            checked={kameraAktif}
            onChange={setKameraAktif}
            label="Kamera girişi açık"
          />
          {kameraAktif && (
            <>
              <Input
                label="Gecikme sınırı (dakika)"
                value={gecikme}
                onChange={(e) => setGecikme(digitsOnly(e.target.value, 5))}
                inputMode="numeric"
              />
              {ayar.kamera_ikinci_okuma !== undefined && (
                <Select
                  label="Yapay zekâ ile ikinci okuma"
                  value={ikinciOkuma}
                  onChange={(e) => setIkinciOkuma(e.target.value as IkinciOkuma)}
                  hint={IKINCI_OKUMA[ikinciOkuma].not}
                >
                  <option value="KAPALI">{IKINCI_OKUMA.KAPALI.ad}</option>
                  <option value="DENEME">{IKINCI_OKUMA.DENEME.ad}</option>
                  <option value="ACIK">{IKINCI_OKUMA.ACIK.ad}</option>
                </Select>
              )}
              {/* Only matter for a "Tek kapı" camera (one gate for entry and
                  exit). Kept here rather than on the camera screen because
                  that screen writes instantly and this one saves on Kaydet.
                  Grouped under one heading so each label stays one line on a
                  phone — the full wording is in the save confirmation. */}
              <div className="space-y-4 border-t border-border pt-4">
                <div>
                  <p className="text-body font-medium text-ink">Tek kapı</p>
                  <p className="mt-0.5 text-label text-faint">
                    Yeniden görülen araç yok sayılır.
                  </p>
                </div>
                <Input
                  label="Girişten sonra (dakika)"
                  value={tkGiris}
                  onChange={(e) => setTkGiris(digitsOnly(e.target.value, 2))}
                  inputMode="numeric"
                  hint="2-60"
                />
                <Input
                  label="Çıkıştan sonra (dakika)"
                  value={tkCikis}
                  onChange={(e) => setTkCikis(digitsOnly(e.target.value, 2))}
                  inputMode="numeric"
                  hint="1-60"
                />
              </div>
              {/* Aracı damgalayan saat: köprüyle (1.3.0'dan beri, sahadaki
                  kurulum) köprü bilgisayarının saati — kameranınki değil;
                  webhook'a doğrudan gönderen kamerada kameranın kendi saati. */}
              <p className="rounded-field bg-warn-soft px-3 py-2.5 text-label text-warn">
                Köprü bilgisayarının saati otomatik ayarlı olmalı — yanlış saat yanlış ücret
                demek.
              </p>
            </>
          )}

          {/* Eşleştirme ve cihaz durumu buraya değil kendi ekranına ait: bu
              ekran tek bir Kaydet'e bağlı bir form ve anında yazan bir kontrol
              o akışa girmez. */}
          <Link
            to="/yonetim/kameralar"
            className="flex min-h-[44px] items-center justify-between gap-3 rounded-field bg-field px-3.5 text-body text-ink active:bg-border"
          >
            Kamera kurulumu ve durumu
            <IconIleri size={16} className="shrink-0 text-faint" />
          </Link>
        </Card>


        {/* While a dialog is open the same message is shown INSIDE it, next to
            the button that failed. Repeating it behind the overlay would just
            be a second copy the user cannot see. */}
        {hata && !onayAcik && (
          <p role="alert" className="rounded-card bg-danger-soft px-4 py-3 text-body text-danger">
            {hata}
          </p>
        )}

        <div className="safe-bottom flex items-center gap-3 pt-2">
          <Button size="lg" block onClick={kaydetOnayla} loading={guncelle.isPending}>
            Kaydet
          </Button>
        </div>
        {kaydedildi && <p className="pb-4 text-center text-label text-success">Kaydedildi</p>}
      </div>

      {/* The confirmation is a diff, not a rhetorical question. "Emin misiniz?"
          trains people to tap through; a list of what is about to change is
          the only version that can actually catch a mistyped capacity. It
          stays open on a server refusal so the Turkish message is read. */}
      <ConfirmDialog
        open={onayAcik}
        onOpenChange={setOnayAcik}
        title="Değişiklikleri kaydet"
        description={
          degisimListesi.length === 0
            ? 'Kaydedilecek bir değişiklik görünmüyor.'
            : 'Kaydedince şunlar uygulanacak:'
        }
        confirmLabel={degisimListesi.length === 0 ? 'Yine de kaydet' : 'Kaydet'}
        tone="primary"
        loading={guncelle.isPending}
        error={hata}
        onConfirm={() => void kaydet()}
      >
        {degisimListesi.length > 0 && (
          <ul className="space-y-2 rounded-field bg-field px-3.5 py-3">
            {degisimListesi.map((d) => (
              <li key={d} className="text-body text-ink">
                {d}
              </li>
            ))}
          </ul>
        )}
      </ConfirmDialog>

    </div>
  )
}
