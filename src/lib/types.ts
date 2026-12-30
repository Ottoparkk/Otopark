/**
 * Row and RPC types, mirroring supabase/migrations/001_schema.sql exactly.
 *
 * Money is `integer` in Postgres and therefore a plain JS number here, in
 * KURUŞ. There is no float arithmetic anywhere in src/ — see lib/money.ts.
 * Timestamps arrive as ISO strings; dates as 'YYYY-MM-DD'.
 */

/* ------------------------------------------------------------------ enums */

export type Rol = 'YONETICI' | 'PERSONEL'
export type KullaniciDurum = 'PENDING' | 'ACTIVE' | 'DISABLED'
export type BiletDurum = 'ACIK' | 'KAPALI' | 'IPTAL'
export type OdemeYontemi = 'NAKIT' | 'KREDI_KARTI' | 'HAVALE'
export type Kaynak = 'MOBIL' | 'KAMERA' | 'MANUEL'
export type ParkYeriTip = 'NORMAL' | 'ENGELLI' | 'SARJ'
// 115: BEKLIYOR — a Personel's new abonman, until the Yönetici approves it.
export type AbonmanDurum = 'AKTIF' | 'BEKLIYOR' | 'DOLDU' | 'IPTAL'
export type IstisnaTur =
  | 'GELECEK'
  | 'BAYAT'
  | 'ACIK_BILET_YOK'
  | 'COKLU_ESLESME'
  // 037: a single-gate camera could not tell an arrival from a departure.
  | 'YON_BELIRSIZ'
  // 039: a camera saw a car but its plate could not be read, or plate
  // reading itself was down. Entrance and single-gate lanes only.
  | 'OKUNAMADI'
  // 055/056: single gate, the bridge saw the car ENTER but an old ticket is
  // still open — today's rule would have closed it as an exit.
  | 'GIRISTE_ACIK_BILET'
  // 055/056: single gate, a car moving INSIDE the yard (plate sure) has no
  // open ticket. "Giriş aç" opens it (istisna_bilet_ac accepts it).
  | 'ICERIDE_BILETSIZ'
  // 071: the server REFUSED a camera car (bilet_ac / kamera_cikis_bildir /
  // kamera_tek_kapi); the refusal sentence is in ham_yanit.ret_sebebi.
  | 'REDDEDILDI'
  // 072: the camera closed this ticket as an exit, then saw the same plate
  // inside within minutes; aday_bilet_ids[0] is that ticket.
  | 'CIKMAMIS_OLABILIR'
export type HesapDurum = 'AKTIF' | 'PASIF'
export type PuanHareketTur = 'KAZANIM' | 'KULLANIM' | 'IPTAL' | 'DUZELTME'
export type KasaTur = 'GELIR' | 'GIDER'
export type TahsilatTur = 'BILET' | 'ABONMAN'
export type OnayDurum = 'BEKLIYOR' | 'ONAYLANDI' | 'REDDEDILDI'

export type BildirimTur =
  | 'YENI_UYELIK'
  | 'ABONMAN_BITIYOR'
  | 'VARDIYA_FARK'
  | 'TERK_EDILMIS'
  | 'DOLULUK'
  | 'BILET_IPTAL'
  | 'UCRET_DEGISIKLIGI'
  | 'PUAN_KULLANIM'
  | 'KAMERA'
  | 'KAMERA_HAREKET'
  // 135 (owner 27.12): the camera opened a ticket, to every Personel (the
  // Yönetici gets KAMERA_HAREKET, which also carries exits).
  | 'ARAC_GIRISI'
  | 'ISTISNA'
  | 'PLAKA_SUPHE'
  | 'VARDIYA_ACIK'
  | 'ONAY_BEKLIYOR'
  | 'VARDIYA_KAPATMA'
  | 'VARDIYA_KARAR'
  | 'BILET_IPTAL_TALEBI'
  | 'BILET_IPTAL_KARAR'
  | 'ODEME_BEKLIYOR'
  | 'KAMERA_GERI_ACILDI'
  // 095: "Çıkışı düzelt" corrected a closed ticket's payment method or
  // services. Yönetici-only.
  | 'CIKIS_DUZELTILDI'
  // 057/058: the nightly camera summary (yesterday's entries / exits / staff
  // cards). Yönetici-only.
  | 'KAMERA_GUNLUK'
  // 061/062: a new abonman was added; the body names who added it. Yönetici-only.
  | 'YENI_ABONMAN'
  // 064/065: a car was let out free (reason + note); the body names who did
  // it. Yönetici-only.
  | 'UCRETSIZ_CIKIS'
  // 079/080: a deal was made or changed (Yönetici), or its time ran out
  // (everyone, once).
  | 'ANLASMA'
  // 081/082: someone decided a stay past the first tier (full price or
  // first tier kept). Yönetici-only.
  | 'SURE_ASIMI'
  // 084: 5 wrong PINs on the shared terminal locked a worker. Yönetici-only.
  | 'PIN_KILIT'
  // 085: the worker's shift ended 15 min ago and nobody took over. To that
  // worker only.
  | 'VARDIYA_DEGISIM'
  // 108: a Personel asks to drop the parking fee (wash only). Yönetici-only.
  | 'OTOPARK_TALEBI'
  // 108: the Yönetici's answer, to the Personel who asked.
  | 'OTOPARK_KARAR'
  // 109: a Personel asks for Sabit fiyatlı / Misafir. Yönetici-only.
  | 'MISAFIR_TALEBI'
  // 109: the Yönetici's answer, to the Personel who asked.
  | 'MISAFIR_KARAR'
  // 111: a Personel's Anlaşmalı fiyat waits for approval. Yönetici-only.
  | 'ANLASMA_TALEBI'
  // 111: the Yönetici's answer, to the Personel who asked.
  | 'ANLASMA_KARAR'
  // 112: a Personel's fee change (Değiştir) waits for approval. Yönetici-only.
  | 'UCRET_TALEBI'
  // 112: the Yönetici's answer, to the Personel who asked.
  | 'UCRET_KARAR'
  // 114: a Personel's Çıkışı düzelt waits for approval. Yönetici-only.
  | 'CIKIS_DUZELT_TALEBI'
  // 114: the Yönetici's answer, to the Personel who asked.
  | 'CIKIS_DUZELT_KARAR'
  // 115: the Yönetici's answer on a new abonman, to the Personel who added it.
  | 'ABONMAN_KARAR'
  // 119: the Yönetici undid your change (Hareketler), to whoever made it.
  | 'HAREKET_GERI'
  // 123: a Personel's kasa sayımı or its correction waits for approval.
  // Yönetici-only.
  | 'KASA_SAYIM'
  // 128: the day's report (ciro, kasa, yöntemler, cars) after the count, or
  // at 00:05 if nobody counted. Yönetici-only.
  | 'GUNLUK_RAPOR'
  // 123: the Yönetici's answer on a count or correction (or one that was
  // dropped), to the Personel who made it. No fark in it.
  | 'KASA_SAYIM_KARAR'

/** 065: why a car left free. Labels: src/lib/ucretsiz.ts. */
export type UcretsizSebep = 'FIYAT_SORDU' | 'POLIS' | 'ACIL' | 'PERSONEL' | 'DIGER'

export type PlakaSaglayici = 'KAPALI' | 'VLM' | 'ALPR'

/**
 * Who closed a shift: the operator, a Yönetici, the recovery job, or (084)
 * a handover on the shared terminal — DEVIR, like OTOMATIK, has no count.
 */
export type VardiyaKapanisKaynak = 'ELLE' | 'YONETICI' | 'OTOMATIK' | 'DEVIR'

/* --------------------------------------------------- display label tables */

export type OdemeTur = 'MAAS' | 'AVANS' | 'PRIM'

export const ODEME_TUR_ETIKET: Record<OdemeTur, string> = {
  MAAS: 'Maaş',
  AVANS: 'Avans',
  PRIM: 'Prim',
}

export interface PersonelOdeme {
  id: string
  tur: OdemeTur
  tutar_kurus: number
  aciklama: string
  /** How much advance debt a salary payment absorbed. 0 on avans and prim. */
  avans_dusulen: number
  tarih: string
}

/** Badge wording. One vocabulary everywhere: a ticket row and an abonman
 *  collection describe the same state, so they must not name it differently. */
export const ONAY_ETIKET: Record<OnayDurum, string> = {
  BEKLIYOR: 'Onaylanmadı',
  ONAYLANDI: 'Onaylandı',
  REDDEDILDI: 'Reddedildi',
}

/** The two payment states a closed ticket can be in. One vocabulary, for the
 *  same reason as ONAY_ETIKET: the badge on a row and the filter that found
 *  that row must not name the state differently. */
export const ODEME_DURUM_ETIKET: Record<'ALINDI' | 'ALINMADI', string> = {
  ALINDI: 'Ödeme alındı',
  ALINMADI: 'Ödeme alınmadı',
}

/** Chip colours for the same three states. Beside the labels on purpose:
 *  a screen that names a state must not have to invent its colour. */
export const ONAY_CHIP: Record<OnayDurum, string> = {
  BEKLIYOR: 'bg-warn-soft text-warn',
  ONAYLANDI: 'bg-success-soft text-success',
  REDDEDILDI: 'bg-danger-soft text-danger',
}

export const ODEME_ETIKET: Record<OdemeYontemi, string> = {
  NAKIT: 'Nakit',
  KREDI_KARTI: 'Kredi Kartı',
  HAVALE: 'Havale',
}

/** Chip colours per payment method. Tokens only — flips with dark mode. */
export const ODEME_CHIP: Record<OdemeYontemi, string> = {
  NAKIT: 'bg-nakit-soft text-nakit',
  KREDI_KARTI: 'bg-kart-soft text-kart',
  HAVALE: 'bg-havale-soft text-havale',
}

export const PARK_YERI_TIP_ETIKET: Record<ParkYeriTip, string> = {
  NORMAL: 'Normal',
  ENGELLI: 'Engelli',
  SARJ: 'Şarj',
}

export const ISTISNA_ETIKET: Record<IstisnaTur, string> = {
  GELECEK: 'Gelecek tarihli',
  BAYAT: 'Çok geç geldi',
  ACIK_BILET_YOK: 'Açık bilet yok',
  COKLU_ESLESME: 'Birden fazla eşleşme',
  YON_BELIRSIZ: 'Giriş mi çıkış mı belirsiz',
  OKUNAMADI: 'Plaka okunamadı',
  GIRISTE_ACIK_BILET: 'Girişte eski açık bilet',
  ICERIDE_BILETSIZ: 'İçeride bileti olmayan araç',
  REDDEDILDI: 'Sunucu reddetti',
  CIKMAMIS_OLABILIR: 'Çıkmamış olabilir',
}

/**
 * Lane names, in one place. ORTAK is the single-gate lane (037): cars enter
 * and leave through the same gate and the server tells them apart.
 *
 * A map rather than `yon === 'CIKIS' ? 'Çıkış' : 'Giriş'` at each call site:
 * that ternary would silently label a single-gate camera "Giriş".
 */
export const KAMERA_YON_ETIKET: Record<KameraYon, string> = {
  GIRIS: 'Giriş',
  CIKIS: 'Çıkış',
  ORTAK: 'Tek kapı',
}

export const BILDIRIM_ETIKET: Record<BildirimTur, string> = {
  YENI_UYELIK: 'Yeni kayıt isteği',
  ABONMAN_BITIYOR: 'Abonman bitiyor',
  // Owner 17.12: no screen says "vardiya" any more; the shift is plumbing.
  VARDIYA_FARK: 'Kasa eksik / fazla',
  TERK_EDILMIS: 'Terk edilmiş araç',
  DOLULUK: 'Doluluk uyarısı',
  BILET_IPTAL: 'Bilet iptali',
  UCRET_DEGISIKLIGI: 'Ücret değişikliği',
  PUAN_KULLANIM: 'Puan kullanımı',
  KAMERA: 'Kamera arızası',
  KAMERA_HAREKET: 'Kameradan giriş/çıkış',
  ARAC_GIRISI: 'Araç girişi',
  ISTISNA: 'Çözülmemiş kayıt',
  VARDIYA_ACIK: 'Kasa kendiliğinden kapandı',
  ONAY_BEKLIYOR: 'Onay bekleyen tahsilat',
  PLAKA_SUPHE: 'Plaka doğru okunmamış olabilir',
  VARDIYA_KAPATMA: 'Vardiya kapatma isteği',
  // Reaches the PERSONEL who asked, not the Yönetici — the only type in this
  // list that is not Yönetici-only, which is why 035 leaves it out of
  // `bildirim_yonetici_turu`.
  VARDIYA_KARAR: 'Vardiya kapatma kararı',
  // 050: a Personel's cancel is a request the Yönetici decides on.
  BILET_IPTAL_TALEBI: 'Bilet iptali isteği',
  // Like VARDIYA_KARAR: reaches the PERSONEL who asked, so 050 leaves it out
  // of `bildirim_yonetici_turu`.
  BILET_IPTAL_KARAR: 'Bilet iptali kararı',
  // 054: the camera closed a ticket unpaid. Sent to EVERYONE (Personel and
  // Yönetici), so it is not in `bildirim_yonetici_turu`.
  ODEME_BEKLIYOR: 'Ödeme bekliyor',
  // "Araç çıkmadı" reopened a closed ticket — camera-closed (054) or any
  // other (060). The enum keeps its 054 name. Yönetici-only.
  KAMERA_GERI_ACILDI: 'Çıkış geri alındı',
  // 095: payment method / wash / Ticari of a closed ticket corrected. Yönetici-only.
  CIKIS_DUZELTILDI: 'Çıkış düzeltildi',
  // 058: nightly summary of yesterday's camera work. Yönetici-only.
  KAMERA_GUNLUK: 'Kamera günlük özeti',
  // 062: a new abonman, with who added it. Yönetici-only.
  YENI_ABONMAN: 'Yeni abonman',
  // 065: a free exit, with who gave it, the reason and the note. Yönetici-only.
  UCRETSIZ_CIKIS: 'Ücretsiz çıkış',
  // 080: a deal was made (Yönetici) or its time ran out (everyone).
  ANLASMA: 'Anlaşmalı fiyat',
  // 082: a stay past the first tier was decided. Yönetici-only.
  SURE_ASIMI: 'Süre aşımı',
  // 084: a worker's terminal PIN was locked after 5 wrong tries.
  PIN_KILIT: 'PIN kilidi',
  // 085: your shift ended — hand over if the next worker is here.
  VARDIYA_DEGISIM: 'Vardiya değişimi',
  // 108: drop the parking fee (wash only) — the request and its answer.
  OTOPARK_TALEBI: 'Otopark ücreti isteği',
  OTOPARK_KARAR: 'Otopark ücreti kararı',
  // 109: Sabit fiyatlı / Misafir — the request and its answer.
  MISAFIR_TALEBI: 'Misafir isteği',
  MISAFIR_KARAR: 'Misafir kararı',
  // 111: Anlaşmalı fiyat — the request and its answer.
  ANLASMA_TALEBI: 'Anlaşmalı fiyat isteği',
  ANLASMA_KARAR: 'Anlaşmalı fiyat kararı',
  // 112: Değiştir's fee — the request and its answer.
  UCRET_TALEBI: 'Ücret değişikliği isteği',
  UCRET_KARAR: 'Ücret değişikliği kararı',
  // 114: Çıkış düzenlemesi — the request and its answer.
  CIKIS_DUZELT_TALEBI: 'Çıkış düzenlemesi isteği',
  CIKIS_DUZELT_KARAR: 'Çıkış düzenlemesi kararı',
  // 115: a new abonman approved or rejected.
  ABONMAN_KARAR: 'Abonman kararı',
  // 119: a change undone in Sorunlu olaylar › Hareketler.
  HAREKET_GERI: 'Değişiklik geri alındı',
  // 123: a Personel's count or correction, and the answer.
  KASA_SAYIM: 'Kasa sayımı',
  KASA_SAYIM_KARAR: 'Kasa sayımı kararı',
  // 128: the day's report. Yönetici-only.
  GUNLUK_RAPOR: 'Günlük rapor',
}

/* ------------------------------------------------------------------- rows */

export interface Profile {
  id: string
  ad_soyad: string
  rol: Rol | null
  durum: KullaniciDurum
  notif_prefs: Record<string, boolean>
  created_at: string
}

/** 085: a worker's shift hours ('HH:MM:SS'), set by the Yönetici. */
export interface PersonelVardiyaSaati {
  id: string
  ad_soyad: string
  vardiya_baslangic: string | null
  vardiya_bitis: string | null
}

export interface OtoparkAyarlari {
  id: number
  ad: string
  adres: string | null
  telefon: string | null
  kapasite: number
  plaka_saglayici: PlakaSaglayici
  plaka_model: string | null
  /** Below this confidence an ACCEPTED read is flagged for checking (029).
   *  Above 0.75, because anything under that is never offered in the first
   *  place — a threshold below the acceptance gate could never fire. */
  plaka_supheli_esigi: number
  foto_saklama_gun: number
  kamera_gecikme_limiti_dk: number
  puan_aktif: boolean
  kamera_aktif: boolean
  terk_esik_saat: number
  doluluk_uyari_yuzde: number
  vardiya_esik_saat: number
  /** 'HH:MM:SS' — NULL disables the automatic shift open entirely (030). */
  vardiya_otomatik_saat: string | null
  vardiya_acilis_nakit_kurus: number
  kamera_kalp_atisi: string | null
  kamera_kalp_esik_dk: number
  /** Single-gate windows (037, 068): a car seen again this soon after its
   *  ticket opened (2-60) / closed (1-60) is ignored instead of acted on. */
  tek_kapi_giris_yoksay_dk: number
  tek_kapi_cikis_yoksay_dk: number
  /** 127 (owner 10.12): Tahsilat onayı. false (default) = every collection
   *  and a Personel's new abonman count at once; Finans › Onay is hidden.
   *  true = 017 / 115 as before. Undefined until 127 has run: read as off. */
  onay_acik?: boolean
  /** 135 (owner 27.12): 'HH:MM:SS', from when Personel may count the till (to
   *  23:59). Undefined until 135 has run: read as 20:30. */
  sayim_baslangic?: string
  /** 138: Haiku reads the cards the bridge could not. DENEME only records. */
  kamera_ikinci_okuma?: 'KAPALI' | 'DENEME' | 'ACIK'
  guncelleyen: string | null
  updated_at: string
}

export interface ParkYeri {
  id: string
  kod: string
  tip: ParkYeriTip
  rezerve: boolean
  is_active: boolean
  created_at: string
}

/**
 * park_yeri_durumu() — an active bay plus why it is or is not free (010).
 *
 * Not a `ParkYeri`: it carries no `is_active` (every row here is active by
 * construction) and it carries the two derived columns the picker draws.
 */
export interface ParkYeriDurumu {
  id: string
  kod: string
  tip: ParkYeriTip
  rezerve: boolean
  /** The plate standing on it, or null when nothing is. */
  dolu_plaka: string | null
  /** A reservation on this bay that has not run out yet. */
  rezervasyonlu: boolean
}

/**
 * SURELI  saate göre — ilk saat, sonraki saatler, günlük tavan
 * SABIT   giriş başına tek fiyat; saatlik alanlar 0 yazılır ve hesaba girmez
 */
/** 051 adds KADEMELI: "N saate kadar X ₺" bands, priced by the server. */
export type TarifeTur = 'SURELI' | 'SABIT' | 'KADEMELI'

export interface Tarife {
  id: string
  tur: TarifeTur
  /** Only meaningful when `tur` is SABIT; 0 otherwise. */
  sabit_kurus: number
  ucretsiz_dakika: number
  ilk_saat_kurus: number
  sonraki_saat_kurus: number
  /** 0 means no daily cap. */
  gunluk_tavan_kurus: number
  kayip_bilet_kurus: number
  /** 051: only on a KADEMELI tariff — ascending upper bounds in minutes,
   *  the last one 1440. Optional so a read before 051 has run types correctly. */
  kademeler?: { dakika: number; kurus: number }[] | null
  /** 078: oto yıkama price; null = no wash offered (the switch is hidden). */
  yikama_kurus?: number | null
  /** 093: Ticari araç surcharge; null = not offered (the switch is hidden). */
  ticari_kurus?: number | null
  /** 113: Büyük oto yıkama price; null = not offered (the switch is hidden). */
  buyuk_yikama_kurus?: number | null
  gecerli_baslangic: string
  gecerli_bitis: string | null
  olusturan: string | null
  created_at: string
}

export interface Vardiya {
  id: string
  /** NULL when the cron opened it — an automatic shift has no opener (030). */
  personel_id: string | null
  /** Who counted the drawer. Shared till: the closer need not be the opener. */
  kapatan_id: string | null
  otomatik_acildi: boolean
  acilis_at: string
  kapanis_at: string | null
  acilis_nakit_kurus: number
  beklenen_nakit_kurus: number | null
  sayilan_nakit_kurus: number | null
  fark_kurus: number | null
  notlar: string | null
  /** NULL only while the shift is open — 025 makes the two inseparable. */
  kapanis_kaynak: VardiyaKapanisKaynak | null
  /**
   * A Personel's count waiting for Yönetici approval (035). No screen files
   * one since 085, and the Onay card for them is gone (owner, 30.11); the
   * columns stay in the table.
   */
  kapatma_talebi_at: string | null
  kapatma_talebi_by: string | null
  talep_sayilan_kurus: number | null
  /** Expected cash at the moment of counting (035). */
  talep_beklenen_kurus: number | null
  talep_notlar: string | null
}

export interface Abonman {
  id: string
  plaka: string
  musteri_ad: string
  musteri_tel: string | null
  baslangic: string
  bitis: string
  ucret_kurus: number
  park_yeri_id: string | null
  // 062: payment day of the month (1–31; 29–31 fall on a shorter month's
  // last day). Null only on a row the pre-062 app inserted after 062 ran.
  yenileme_gunu: number | null
  durum: AbonmanDurum
  notlar: string | null
  olusturan: string | null
  created_at: string
  // 115: who decided a Personel's new abonman, when, and how.
  onaylayan?: string | null
  onay_at?: string | null
  onay_karar?: 'ONAYLANDI' | 'REDDEDILDI' | null
  ret_sebep?: string | null
}

/** 097: a guest plate — one fixed price per visit instead of the tariff. Yönetici only. */
export interface Misafir {
  id: string
  plaka: string
  musteri_ad: string
  musteri_tel: string | null
  /** Per visit, however long the stay; 0 = no payment. */
  ucret_kurus: number
  notlar: string | null
  olusturan: string | null
  created_at: string
}

export interface Rezervasyon {
  id: string
  park_yeri_id: string
  abonman_id: string | null
  plaka: string | null
  /** tstzrange, serialised by PostgREST as e.g. ["2026-01-01 00:00+03",...) */
  gecerlilik: string
  notlar: string | null
  olusturan: string | null
  created_at: string
}

export interface Hesap {
  id: string
  ad: string
  telefon: string | null
  durum: HesapDurum
  notlar: string | null
  olusturan: string | null
  created_at: string
}

export interface HesapAraci {
  id: string
  hesap_id: string
  plaka: string
  created_at: string
}

export interface PuanKurali {
  id: string
  tekil: boolean
  kazanim_puan: number
  kurus_per_puan: number
  bekleme_saat: number
  puan_gecerlilik_gun: number
  gecerli_baslangic: string
  gecerli_bitis: string | null
  olusturan: string | null
  created_at: string
}

/** 094: the entry fiş's three modes (owner 29.11). */
export type GirisModu = 'BELIRSIZ' | 'PESIN' | 'ANLASMALI'

export interface Bilet {
  id: string
  /** 078: wash price locked onto the ticket when it was switched on; null = none. */
  yikama_kurus?: number | null
  yikama_at?: string | null
  /** 097: a guest's fixed price, locked at entry (0 = no payment); null = not a guest. */
  misafir_kurus?: number | null
  /** 093: Ticari araç fee locked onto the ticket; charged only without an abonman or anlaşma. */
  ticari_kurus?: number | null
  ticari_at?: string | null
  /** 080: agreed price for the deal time (entry → anlasma_bitis); null = none. */
  anlasma_kurus?: number | null
  anlasma_bitis?: string | null
  /** 080: when staff pressed "Fazla süreyi ekle"; null = extra time not charged. */
  anlasma_fazla_at?: string | null
  anlasma_bildirim_at?: string | null
  /** 094: the entry fiş's mode (Belirsiz / Peşin Ödeme / Anlaşmalı); null = never chosen. */
  giris_modu?: GirisModu | null
  /** 094: money taken while the car is inside (fixed fee); goes to Onay, never closes the ticket. */
  pesin_kurus?: number | null
  pesin_yontem?: OdemeYontemi | null
  /** 122: the Peşin came from "Tahsilat al" — the final fee, paid upfront ("Tahsilat alındı"). */
  on_tahsil?: boolean
  /** 094: print the Ticari araç line on the fiş (the price counts either way). */
  ticari_fiste?: boolean
  /** 082: past the first tier — 'TAM' full tariff price approved, 'ILK' first tier kept; null = not decided. */
  asim_karar?: 'TAM' | 'ILK' | null
  asim_karar_by?: string | null
  asim_karar_at?: string | null
  islem_id: string
  plaka: string
  giris_at: string
  cikis_at: string | null
  tarife_id: string
  ucret_kurus: number
  indirim_kurus: number
  puan_kullanilan: number
  tahsil_kurus: number
  odeme_yontemi: OdemeYontemi | null
  durum: BiletDurum
  abonman_id: string | null
  park_yeri_id: string | null
  vardiya_id: string | null
  kapatan_vardiya_id: string | null
  giris_by: string | null
  cikis_by: string | null
  giris_kaynak: Kaynak
  cikis_kaynak: Kaynak | null
  giris_foto: string | null
  cikis_foto: string | null
  /** 101: the car close-up next to each camera photo (the small photo); null = none. */
  giris_yakin?: string | null
  cikis_yakin?: string | null
  gecikmeli_kayit: boolean
  kaynak_zaman: string | null
  alindi_zaman: string | null
  kayip_bilet: boolean
  /** 029: the read this plate came from, and whether its confidence was below
   *  `plaka_supheli_esigi`. Only ever true when the operator ACCEPTED the
   *  suggestion unchanged — an edited plate is the operator's, not the model's. */
  plaka_okuma_id: string | null
  plaka_supheli: boolean
  /**
   * The collections written for this ticket, when the caller asked for them
   * (`useBiletGecmisi` embeds them). Usually one row; a cancelled ticket also
   * carries its reversal, which is the row with `iptal_of` set.
   */
  tahsilat?: { durum: OnayDurum; iptal_of: string | null }[]
  ucret_degistirildi: boolean
  ucret_sebep: string | null
  /** 065: a free exit's reason and its required note. Absent before 065. */
  ucretsiz_sebep?: UcretsizSebep | null
  ucretsiz_not?: string | null
  /** 066: who gave the free exit, and when (at the gate or after the camera). */
  ucretsiz_by?: string | null
  ucretsiz_at?: string | null
  cikis_bekliyor_at: string | null
  /** Optional, driver-supplied, all three nullable (migration 008). */
  arac_bilgi: string | null
  musteri_ad: string | null
  musteri_tel: string | null
  notlar: string | null
  iptal_sebep: string | null
  iptal_by: string | null
  iptal_at: string | null
  /**
   * 050: a Personel's pending cancel request — the ticket stays open until a
   * Yönetici decides. Optional so a read before 050 has run types correctly.
   */
  iptal_talebi_at?: string | null
  iptal_talebi_by?: string | null
  iptal_talebi_sebep?: string | null
  /** 108: the parking fee was dropped (a wash is on); only the wash is paid. */
  otopark_kapali_at?: string | null
  otopark_kapali_by?: string | null
  /** 108: a Personel's request to drop the parking fee, waiting for the Yönetici. */
  otopark_talebi_at?: string | null
  otopark_talebi_by?: string | null
  /**
   * 109: a Personel's Sabit fiyatlı (kurus > 0) / Misafir (0) request with
   * its reason, waiting for the Yönetici. The full fee stands until then.
   */
  misafir_talebi_at?: string | null
  misafir_talebi_by?: string | null
  misafir_talebi_kurus?: number | null
  misafir_talebi_sebep?: string | null
  /**
   * 111: a Personel's Anlaşmalı fiyat (price, hours from entry) waiting for
   * the Yönetici. The ticket's fee is unchanged until then.
   */
  anlasma_talebi_at?: string | null
  anlasma_talebi_by?: string | null
  anlasma_talebi_kurus?: number | null
  anlasma_talebi_saat?: number | null
  /**
   * 112: a Personel's fee change (Değiştir) waiting for the Yönetici, and the
   * approved elle fee — the whole fee once set (bilet_ucreti).
   */
  ucret_talebi_at?: string | null
  ucret_talebi_by?: string | null
  ucret_talebi_kurus?: number | null
  ucret_talebi_sebep?: string | null
  ucret_elle_kurus?: number | null
  ucret_elle_sebep?: string | null
  /** 113: the wash on the ticket is Büyük oto yıkama (price in yikama_kurus). */
  yikama_buyuk?: boolean
  created_at: string
}

/**
 * 114 (owner 03.12): a Personel's Çıkışı düzelt waiting for the Yönetici
 * (Sorunlu olaylar › Çıkış düzenlemesi). The asked values as chosen; the
 * ticket and the money change only when approved.
 */
export interface CikisDuzeltTalebi {
  id: string
  bilet_id: string
  yikama: boolean
  yikama_buyuk: boolean
  ticari: boolean
  odeme_yontemi: OdemeYontemi | null
  /** Hand fee; null = computed. */
  ucret_kurus: number | null
  /** New exit time; null = unchanged. */
  cikis_at: string | null
  sebep: string
  /** The new total as priced when asked (re-priced on approval). */
  yeni_ucret_kurus: number | null
  talep_eden: string | null
  talep_at: string
  vardiya_id: string | null
  durum: 'BEKLIYOR' | 'ONAYLANDI' | 'REDDEDILDI' | 'GERI_ALINDI' | 'DUSTU'
  karar_by: string | null
  karar_at: string | null
  ret_sebep: string | null
}

export interface PuanHareketi {
  id: string
  hesap_id: string
  tur: PuanHareketTur
  puan: number
  bilet_id: string | null
  kural_id: string | null
  aciklama: string | null
  created_by: string | null
  created_at: string
}

export interface Tahsilat {
  id: string
  tur: TahsilatTur
  bilet_id: string | null
  abonman_id: string | null
  tutar_kurus: number
  yontem: OdemeYontemi
  vardiya_id: string | null
  iptal_of: string | null
  aciklama: string | null
  /** 094: prepaid on the entry fiş (the car is still inside). */
  pesin?: boolean
  created_by: string | null
  created_at: string
  /** Yönetici onayı. Finans yalnızca ONAYLANDI satırları sayar. */
  durum: OnayDurum
  onay_notu: string | null
  /** Who approved OR rejected it (`durum` says which), and when (017). */
  onaylayan: string | null
  onay_at: string | null
}

export interface KasaHareketi {
  id: string
  /** Set when a recurring rule wrote this row (014). `on delete set null`, so
   *  a row whose rule was DELETED reads as one-off — stopping a rule only sets
   *  `is_active = false`, which leaves this intact. */
  tekrar_kural_id: string | null
  tur: KasaTur
  tutar_kurus: number
  kategori: string | null
  aciklama: string
  yontem: OdemeYontemi | null
  tarih: string
  created_by: string | null
  created_at: string
}

export interface Istisna {
  id: string
  tur: IstisnaTur
  yon: KameraYon
  plaka: string | null
  kaynak: Kaynak
  islem_id: string | null
  ham_yanit: Record<string, unknown> | null
  foto_path: string | null
  /** 101: the car close-up next to `foto_path` (the small photo); null = none. */
  yakin_path?: string | null
  kaynak_zaman: string | null
  alindi_zaman: string
  aday_bilet_ids: string[] | null
  cozuldu_by: string | null
  cozuldu_at: string | null
  cozum_notu: string | null
  created_at: string
  /** 075: closed with "Kapat" (istisna_coz). Null on rows restored from an older bin copy. */
  kapatildi?: boolean | null
}

export interface PlakaOkumaLog {
  id: string
  saglayici: string
  ham_yanit: Record<string, unknown> | null
  guven: number | null
  onerilen: string | null
  kabul_edilen: string | null
  operator_id: string | null
  gecen_ms: number | null
  created_at: string
}

export interface Bildirim {
  id: string
  profile_id: string
  tur: BildirimTur
  baslik: string
  govde: string
  link: string | null
  read_at: string | null
  created_at: string
}

/* ------------------------------------------------------------ RPC results */

/** acik_bilet_ara() — a narrow projection, not the whole ticket row. */
export interface AcikBilet {
  id: string
  /** 078: wash on this ticket (its `ucret_kurus` already includes it). */
  yikama_kurus?: number | null
  /** 080: for the "Anlaşma bitti" chip (its `ucret_kurus` already prices the deal). */
  anlasma_bitis?: string | null
  anlasma_fazla_at?: string | null
  /** 082: past the first tier and nobody has decided yet (the "Süre aşımı" chip). */
  asim_bekliyor?: boolean
  /** 098: a guest's fixed price (097), null = not a guest — the "Misafir" chip. */
  misafir_kurus?: number | null
  plaka: string
  giris_at: string
  abonman_id: string | null
  park_yeri_id: string | null
  cikis_bekliyor_at: string | null
  indirim_kurus: number
  puan_kullanilan: number
  tarife_id: string
  gecikmeli_kayit: boolean
  /** Derived by acik_bilet_ara (008): whether a note exists, and the fee
   *  accrued so far — priced server-side by the same `ucret_hesapla` that
   *  bilet_kapat uses, so the list cannot quote a different number. */
  notu_var: boolean
  ucret_kurus: number
  /** 029 — drives the "!" badge on the list card. */
  plaka_supheli: boolean
  /** 031 — who let this car in. NULL with `giris_kaynak = 'KAMERA'`, because
   *  the webhook has no user. */
  giris_by: string | null
  giris_kaynak: Kaynak
  /** 050 — a Personel's cancel request is waiting for a Yönetici. Optional:
   *  absent until the migration has run. */
  iptal_talebi?: boolean
  /** 077 — the single-gate bridge last saw this car moving inside the yard.
   *  Optional: absent until 077 has run. */
  iceride_goruldu_at?: string | null
  /** 140 — what was changed on the ticket, read by `rozetler` for the
   *  Yönetici's badges. Optional: absent until 140 has run. */
  anlasma_kurus?: number | null
  giris_modu?: GirisModu | null
  otopark_kapali_at?: string | null
  ucret_elle_kurus?: number | null
  ucret_elle_sebep?: string | null
  /** 122 — "Tahsilat al": the final fee was paid upfront (the "Tahsilat
   *  alındı" chip). Optional: absent until 122 has run. */
  on_tahsil?: boolean
}

export interface GunlukOzet {
  toplam_kurus: number
  arac_sayisi: number
  doluluk: number
  kapasite: number
  /** 134: since 21:00, counted as the Günlük rapor counts them. */
  giris: number
  cikis: number
}

export interface VardiyaOzet {
  vardiya_id: string
  acilis_at: string
  acilis_nakit_kurus: number
  nakit_kurus: number
  kart_kurus: number
  havale_kurus: number
  toplam_kurus: number
  bilet_sayisi: number
  /** Opening float came from settings, not from anyone counting it. */
  otomatik_acildi: boolean
}

export interface AbonmanGecerlilik {
  gecerli: boolean
  bitis_tarihi: string | null
  musteri_ad: string | null
}

export interface PuanDurumu {
  hesap_var: boolean
  hesap_adi: string | null
  bakiye: number
  karsiligi_kurus: number
}

export interface BiletKapatSonuc {
  ucret_kurus: number
  indirim_kurus: number
  tahsil_kurus: number
  /** 104: istisna_cikis on a GIRISTE_ACIK_BILET card opens the new visit's ticket. */
  yeni_bilet_id?: string | null
}

export interface VardiyaKapatSonuc {
  /**
   * FALSE when the count only became a request: a Personel cannot close the
   * till, so the drawer stays open until a Yönetici approves (035). The
   * screen must branch on this — reporting "kapandı" either way would tell
   * the operator the shift is over when it is not.
   */
  kapandi: boolean
  beklenen_kurus: number
  sayilan_kurus: number
  fark_kurus: number
}

export interface RaporGun {
  gun: string
  ciro_kurus: number
  bilet_sayisi: number
  nakit_kurus: number
  kart_kurus: number
  havale_kurus: number
}

export interface RaporOzet {
  ciro_kurus: number
  bilet_sayisi: number
  ortalama_dakika: number | null
  abonman_giris: number
  saatlik_giris: number
  iptal_sayisi: number
  ucret_degisiklik_sayisi: number
  puan_borcu_kurus: number
}

/* ---------------------------------------------------------------- kamera */

export type KameraYon = 'GIRIS' | 'CIKIS' | 'ORTAK'

/**
 * A paired camera bridge (036).
 *
 * `gizli_hash` is deliberately absent: the column grant leaves it out, so the
 * client could not read it even if this type named it.
 */
export interface KameraCihaz {
  id: string
  ad: string
  yon: KameraYon
  aktif: boolean
  /** null until the bridge's first heartbeat. */
  son_gorulme: string | null
  /** When it was last switched off or back on; null if never. */
  durum_at: string | null
  olusturan: string | null
  created_at: string
}

/** An outstanding pairing code. The code ITSELF is never returned here. */
export interface KameraKod {
  id: string
  ad: string
  yon: KameraYon
  bitis: string
}

/** kamera_kod_uret response — the only time the code is ever readable. */
export interface KameraYeniKod {
  /** The code ROW's id — what the screen polls with. Not the code. */
  id: string
  kod: string
  bitis: string
}

/**
 * kamera_kod_durum response: what became of one code. Never carries the code.
 * `YOK` covers both "cancelled" and "never existed".
 */
export type KameraKodDurum =
  | { durum: 'BEKLIYOR' | 'DOLDU' | 'YOK' }
  | { durum: 'KULLANILDI'; cihaz_id: string | null }

/** plaka-oku Edge Function response. */
export interface PlakaOkumaSonuc {
  /** null when the read was too weak to prefill — show an empty field. */
  plaka: string | null
  guven: number
  saglayici: string
  log_id: string | null
  dusuk_guven: boolean
}
