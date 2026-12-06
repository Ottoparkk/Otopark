// Onay ekranı — Bilet iptali geçmişi (audit_log satırı → kart) ve Finans'taki
// "Onay" kartının alt yazısı.
//
//   node tests/kararlar.check.mjs
//
// Gerçek dosyayı içe aktarır. audit_log.detay bir jsonb'dir: eski bir sürümün
// yazdığı ya da elle düzeltilmiş bir satır beklenen biçimde olmayabilir.
// Kural: tanınmayan alan sessizce null olur, ekran ASLA patlamaz.
//
// Vardiya kapatma isteği (035) 085'ten beri hiçbir ekrandan gönderilemiyor;
// Onay'daki Vardiya kartı kalktı (sahip, 30.11). Eski vardiya kararı
// satırları artık karta dönüşmez.
import {
  KARAR_AKSIYONLARI,
  kararAksiyonu,
  kararSatiri,
  bolumParam,
  bolumSayilari,
  bolumSatirlari,
  onayAltYazisi,
  onayBolumu,
  yeniAboneOdemeleri,
} from '../src/features/finans/kararlar.ts'

let gecen = 0
let kalan = 0

function esit(ad, gercek, beklenen) {
  const a = JSON.stringify(gercek)
  const b = JSON.stringify(beklenen)
  if (a === b) {
    gecen += 1
  } else {
    kalan += 1
    console.error(`FAIL ${ad}\n  beklenen: ${b}\n  gelen:    ${a}`)
  }
}

const YON = '11111111-1111-1111-1111-111111111111'
const PER = '22222222-2222-2222-2222-222222222222'
const ROW = '33333333-3333-3333-3333-333333333333'
const AT = '2026-11-07T10:00:00+00:00'

function satir(action, detay) {
  return { id: 42, actor: YON, action, row_id: ROW, detay, created_at: AT }
}

// ---- 1. Aksiyon adları — migration'lardaki audit() çağrılarıyla birebir -----
esit('aksiyon: iptal onay', kararAksiyonu('BILET_IPTAL', 'ONAY'), 'bilet_iptal_onay')
esit('aksiyon: iptal ret', kararAksiyonu('BILET_IPTAL', 'RET'), 'bilet_iptal_ret')
esit('aksiyon: otopark onay', kararAksiyonu('OTOPARK', 'ONAY'), 'bilet_otopark_onay')
esit('aksiyon: otopark ret', kararAksiyonu('OTOPARK', 'RET'), 'bilet_otopark_ret')
esit('aksiyon: misafir onay', kararAksiyonu('MISAFIR', 'ONAY'), 'bilet_misafir_onay')
esit('aksiyon: misafir ret', kararAksiyonu('MISAFIR', 'RET'), 'bilet_misafir_ret')
esit('aksiyon: anlaşma onay', kararAksiyonu('ANLASMA', 'ONAY'), 'bilet_anlasma_onay')
esit('aksiyon: anlaşma ret', kararAksiyonu('ANLASMA', 'RET'), 'bilet_anlasma_ret')
// 112 / 114 (sahip 03.12): Personel'in ücret isteği ve çıkış düzenlemesi.
esit('aksiyon: ücret onay', kararAksiyonu('UCRET', 'ONAY'), 'bilet_ucret_onay')
esit('aksiyon: ücret ret', kararAksiyonu('UCRET', 'RET'), 'bilet_ucret_ret')
esit('aksiyon: çıkış düzelt onay', kararAksiyonu('CIKIS_DUZELT', 'ONAY'), 'bilet_cikis_duzelt_onay')
esit('aksiyon: çıkış düzelt ret', kararAksiyonu('CIKIS_DUZELT', 'RET'), 'bilet_cikis_duzelt_ret')
esit('aksiyon: yedi tür (vardiya yok)', Object.keys(KARAR_AKSIYONLARI), ['BILET_IPTAL', 'OTOPARK', 'MISAFIR', 'ANLASMA', 'UCRET', 'CIKIS_DUZELT', 'KASA_SAYIM'])
// 123: kasa sayımı kararları (sayım ve düzeltme aynı aksiyon adını yazar).
esit('aksiyon: kasa onay', kararAksiyonu('KASA_SAYIM', 'ONAY'), 'kasa_sayim_onay')
esit('aksiyon: kasa ret', kararAksiyonu('KASA_SAYIM', 'RET'), 'kasa_sayim_ret')

// ---- 2. Tam satırlar --------------------------------------------------------
// 050 bilet_iptal_onayla
esit(
  'iptal onay',
  kararSatiri(
    satir('bilet_iptal_onay', { talep_eden: PER, talep_at: AT, sebep: 'Yanlış giriş', plaka: '34ABC123' }),
  ),
  {
    id: '42', tur: 'BILET_IPTAL', sonuc: 'ONAY', karar_at: AT, karar_veren: YON, satir_id: ROW,
    talep_eden: PER, plaka: '34ABC123', sebep: 'Yanlış giriş', ret_sebep: null, kurus: null, saat: null, cikis: null,
  },
)
// 050 bilet_iptal_reddet — "sebep" İSTEK sebebi, "ret_sebep" karar sebebi
esit(
  'iptal ret',
  kararSatiri(
    satir('bilet_iptal_ret', {
      talep_eden: PER, talep_at: AT, sebep: 'Yanlış giriş', ret_sebep: 'Araç içeride', plaka: '34ABC123',
    }),
  ),
  {
    id: '42', tur: 'BILET_IPTAL', sonuc: 'RET', karar_at: AT, karar_veren: YON, satir_id: ROW,
    talep_eden: PER, plaka: '34ABC123', sebep: 'Yanlış giriş', ret_sebep: 'Araç içeride', kurus: null, saat: null, cikis: null,
  },
)
// Onay ekranında sebep yalnızca RET'te: onaylanmış iptalin ret_sebep'i olmaz.
esit(
  'iptal onay: ret_sebep yok sayılır',
  kararSatiri(satir('bilet_iptal_onay', { ret_sebep: 'olmamalı' })).ret_sebep,
  null,
)

// 108 bilet_otopark_reddet / onayla — isteğin sebebi yok, ret sebebi var.
esit(
  'otopark ret',
  kararSatiri(satir('bilet_otopark_ret', { talep_eden: PER, talep_at: AT, ret_sebep: 'Yıkama yok', plaka: '34ABC123' })),
  {
    id: '42', tur: 'OTOPARK', sonuc: 'RET', karar_at: AT, karar_veren: YON, satir_id: ROW,
    talep_eden: PER, plaka: '34ABC123', sebep: null, ret_sebep: 'Yıkama yok', kurus: null, saat: null, cikis: null,
  },
)
esit('otopark onay: tür', kararSatiri(satir('bilet_otopark_onay', { talep_eden: PER, plaka: '34ABC123' })).tur, 'OTOPARK')
// 109 bilet_misafir_onayla / reddet — isteğin ücreti (0 = Misafir) ve sebebi var.
esit(
  'misafir ret',
  kararSatiri(satir('bilet_misafir_ret', { talep_eden: PER, talep_at: AT, plaka: '34ABC123', kurus: 5000, sebep: 'Komşu esnaf', ret_sebep: 'Tanımıyoruz' })),
  {
    id: '42', tur: 'MISAFIR', sonuc: 'RET', karar_at: AT, karar_veren: YON, satir_id: ROW,
    talep_eden: PER, plaka: '34ABC123', sebep: 'Komşu esnaf', ret_sebep: 'Tanımıyoruz', kurus: 5000, saat: null, cikis: null,
  },
)
esit('misafir onay: Misafir 0', kararSatiri(satir('bilet_misafir_onay', { talep_eden: PER, kurus: 0, sebep: 'x' })).kurus, 0)
esit('misafir: bozuk ücret → null', kararSatiri(satir('bilet_misafir_onay', { kurus: '5000' })).kurus, null)
esit('misafir: eksi ücret → null', kararSatiri(satir('bilet_misafir_onay', { kurus: -1 })).kurus, null)
// 111: Personel'in anlaşmalı fiyat isteği — ücret ve süre (saat) kartta.
esit(
  'anlaşma onay',
  kararSatiri(satir('bilet_anlasma_onay', { talep_eden: PER, talep_at: AT, plaka: '34ABC123', kurus: 60000, saat: 72 })),
  {
    id: '42', tur: 'ANLASMA', sonuc: 'ONAY', karar_at: AT, karar_veren: YON, satir_id: ROW,
    talep_eden: PER, plaka: '34ABC123', sebep: null, ret_sebep: null, kurus: 60000, saat: 72, cikis: null,
  },
)
esit('anlaşma ret: sebep', kararSatiri(satir('bilet_anlasma_ret', { talep_eden: PER, kurus: 60000, saat: 5, ret_sebep: 'Olmaz' })).ret_sebep, 'Olmaz')
esit('anlaşma: bozuk saat → null', kararSatiri(satir('bilet_anlasma_onay', { saat: '72' })).saat, null)
esit('anlaşma: sıfır saat → null', kararSatiri(satir('bilet_anlasma_onay', { saat: 0 })).saat, null)
// Yöneticinin doğrudan kurması (bilet_anlasma) ve Personel'in isteği karar değildir.
esit('anlaşma doğrudan → null', kararSatiri(satir('bilet_anlasma', { kurus: 60000, saat: 72 })), null)
esit('anlaşma isteği → null', kararSatiri(satir('bilet_anlasma_talebi', { kurus: 60000, saat: 72 })), null)
// 112: ücret isteği — istenen ücret kartta.
esit(
  'ücret onay',
  kararSatiri(satir('bilet_ucret_onay', { talep_eden: PER, plaka: '34ABC123', kurus: 25000, sebep: 'İtiraz' })),
  {
    id: '42', tur: 'UCRET', sonuc: 'ONAY', karar_at: AT, karar_veren: YON, satir_id: ROW,
    talep_eden: PER, plaka: '34ABC123', sebep: 'İtiraz', ret_sebep: null, kurus: 25000, saat: null, cikis: null,
  },
)
esit('ücret ret: sebep', kararSatiri(satir('bilet_ucret_ret', { kurus: 25000, ret_sebep: 'Olmaz' })).ret_sebep, 'Olmaz')
esit('ücret isteği → null', kararSatiri(satir('bilet_ucret_talebi', { kurus: 25000 })), null)
// 114: çıkış düzenlemesi — yeni ücret (yeni_ucret) ve yeni çıkış saati kartta.
esit(
  'çıkış düzelt onay',
  kararSatiri(satir('bilet_cikis_duzelt_onay', {
    talep_eden: PER, plaka: '34ABC123', sebep: 'Saat yanlış', ucret: null, yeni_ucret: 30000,
    cikis: '2026-12-03T08:15:00+00:00',
  })),
  {
    id: '42', tur: 'CIKIS_DUZELT', sonuc: 'ONAY', karar_at: AT, karar_veren: YON, satir_id: ROW,
    talep_eden: PER, plaka: '34ABC123', sebep: 'Saat yanlış', ret_sebep: null, kurus: 30000, saat: null,
    cikis: '2026-12-03T08:15:00+00:00',
  },
)
esit('çıkış düzelt ret', kararSatiri(satir('bilet_cikis_duzelt_ret', { yeni_ucret: 30000, cikis: null, ret_sebep: 'Olmaz' })).ret_sebep, 'Olmaz')
esit('çıkış düzelt: kurus önce', kararSatiri(satir('bilet_cikis_duzelt_onay', { kurus: 100, yeni_ucret: 30000 })).kurus, 100)
// Yöneticinin doğrudan düzeltmesi ve Personel'in isteği karar değildir.
esit('çıkış düzeltildi → null', kararSatiri(satir('bilet_cikis_duzeltildi', {})), null)
esit('çıkış düzelt isteği → null', kararSatiri(satir('bilet_cikis_duzelt_talebi', {})), null)
// Yöneticinin doğrudan uygulaması (bilet_misafir) bir karar değildir.
esit('misafir doğrudan → null', kararSatiri(satir('bilet_misafir', { kurus: 0 })), null)
// Yöneticinin doğrudan kaldırması (bilet_otopark) bir karar değildir.
esit('otopark doğrudan → null', kararSatiri(satir('bilet_otopark', { acik: false })), null)

// ---- 3. Vardiya kararları artık kart değil -----------------------------------
esit('vardiya onay → null', kararSatiri(satir('vardiya_kapatma_onay', { sayilan: 1, fark: 0 })), null)
esit('vardiya ret → null', kararSatiri(satir('vardiya_kapatma_ret', { sebep: 'x' })), null)

// ---- 3b. Kasa sayımı (123) ----------------------------------------------------
// Düzeltme onayı: önceki / yeni / beklenen / fark ve isteyen kartta.
esit(
  'kasa düzeltme onay',
  kararSatiri(satir('kasa_sayim_onay', {
    tur: 'DUZELTME', gun: '2026-12-04', talep_eden: PER, sayilan: 740000, onceki: 735000,
    yeni: 740000, beklenen: 740000, fark: 0, sebep: '50 ₺ çekmecede kalmış', ret_sebep: null,
  })),
  {
    id: '42', tur: 'KASA_SAYIM', sonuc: 'ONAY', karar_at: AT, karar_veren: YON, satir_id: ROW,
    talep_eden: PER, plaka: null, sebep: '50 ₺ çekmecede kalmış', ret_sebep: null, kurus: null, saat: null, cikis: null,
    kasa_tur: 'DUZELTME', gun: '2026-12-04', sayilan: 740000, onceki: 735000, yeni: 740000, beklenen: 740000, fark: 0,
  },
)
// Sayım reddi: ret sebebi var; eksi fark geçerlidir.
esit(
  'kasa sayım ret',
  kararSatiri(satir('kasa_sayim_ret', {
    tur: 'SAYIM', gun: '2026-12-05', talep_eden: PER, sayilan: 700000, onceki: null, yeni: null,
    beklenen: 735000, fark: -35000, sebep: null, ret_sebep: 'Tekrar sayın',
  })),
  {
    id: '42', tur: 'KASA_SAYIM', sonuc: 'RET', karar_at: AT, karar_veren: YON, satir_id: ROW,
    talep_eden: PER, plaka: null, sebep: null, ret_sebep: 'Tekrar sayın', kurus: null, saat: null, cikis: null,
    kasa_tur: 'SAYIM', gun: '2026-12-05', sayilan: 700000, onceki: null, yeni: null, beklenen: 735000, fark: -35000,
  },
)
// Bozuk detay: boş alanlar, patlamaz.
esit(
  'kasa: bozuk detay → null alanlar',
  kararSatiri(satir('kasa_sayim_onay', { tur: 'X', gun: 5, sayilan: '7', onceki: -1, yeni: 1.5, beklenen: {}, fark: 'a' })),
  {
    id: '42', tur: 'KASA_SAYIM', sonuc: 'ONAY', karar_at: AT, karar_veren: YON, satir_id: ROW,
    talep_eden: null, plaka: null, sebep: null, ret_sebep: null, kurus: null, saat: null, cikis: null,
    kasa_tur: null, gun: null, sayilan: null, onceki: null, yeni: null, beklenen: null, fark: null,
  },
)
esit('kasa: detay yok', kararSatiri({ id: 1, actor: YON, action: 'kasa_sayim_ret', row_id: ROW, created_at: AT }).kasa_tur, null)
esit('kasa: istek (talebi) karar değil', kararSatiri(satir('kasa_sayim_talebi', { tur: 'SAYIM' })), null)

// ---- 4. Bozuk / eksik satırlar asla patlamaz -------------------------------
const BOS_IPTAL = {
  id: '42', tur: 'BILET_IPTAL', sonuc: 'ONAY', karar_at: AT, karar_veren: YON, satir_id: ROW,
  talep_eden: null, plaka: null, sebep: null, ret_sebep: null, kurus: null, saat: null, cikis: null,
}
esit('detay null', kararSatiri(satir('bilet_iptal_onay', null)), BOS_IPTAL)
esit('detay yok', kararSatiri({ id: 42, actor: YON, action: 'bilet_iptal_onay', row_id: ROW, created_at: AT }), BOS_IPTAL)
esit('detay metin', kararSatiri(satir('bilet_iptal_onay', 'bozuk')), BOS_IPTAL)
esit('detay dizi', kararSatiri(satir('bilet_iptal_onay', [1, 2])), BOS_IPTAL)
esit('detay sayı', kararSatiri(satir('bilet_iptal_onay', 5)), BOS_IPTAL)
esit(
  'metin: boş / boşluk / sayı → null',
  [
    kararSatiri(satir('bilet_iptal_ret', { ret_sebep: '' })).ret_sebep,
    kararSatiri(satir('bilet_iptal_ret', { ret_sebep: '   ' })).ret_sebep,
    kararSatiri(satir('bilet_iptal_ret', { plaka: 34 })).plaka,
    kararSatiri(satir('bilet_iptal_ret', { talep_eden: {} })).talep_eden,
  ],
  [null, null, null, null],
)
esit('metin: kenar boşlukları kırpılır', kararSatiri(satir('bilet_iptal_ret', { ret_sebep: '  dolu  ' })).ret_sebep, 'dolu')
esit('tanınmayan aksiyon → null', kararSatiri(satir('vardiya_sil', {})), null)
esit('silinmiş aktör', kararSatiri({ ...satir('bilet_iptal_onay', {}), actor: null }).karar_veren, null)
esit('satır kimliği yok', kararSatiri({ ...satir('bilet_iptal_onay', {}), row_id: null }).satir_id, null)
esit('kimlik metin', kararSatiri({ ...satir('bilet_iptal_onay', {}), id: '7' }).id, '7')

// ---- 5. Finans "Onay" kartı alt yazısı --------------------------------------
// Sahip 02.12: bilet iptali Sorunlu olaylar'a taşındı; Onay yalnızca tahsilat.
esit('alt: boş', onayAltYazisi({ tahsilat: 0 }), 'bekleyen yok')
esit('alt: tahsilat', onayAltYazisi({ tahsilat: 3 }), '3 tahsilat bekliyor')
esit('alt: iptal sayılmaz', onayAltYazisi({ tahsilat: 0, iptal: 2 }), 'bekleyen yok')
// 115 (sahip 03.12): yeni abone de Onay'da bekler.
esit('alt: yeni abone', onayAltYazisi({ tahsilat: 0, abone: 1 }), '1 yeni abone bekliyor')
esit('alt: ikisi', onayAltYazisi({ tahsilat: 3, abone: 2 }), '3 tahsilat · 2 yeni abone bekliyor')

// ---- 6. Onay iki bölüm: Bilet ve Abone (115) -----------------------------
// Sahip 03.12: "make the onaylar tab ... two separate section: bilet and
// abone tahsilat / yeni abone". Abone = abonman ödemeleri + yeni aboneler.
esit('bölüm: bilet', onayBolumu({ tur: 'BILET' }), 'BILET')
esit('bölüm: abonman', onayBolumu({ tur: 'ABONMAN' }), 'ABONE')
esit('bölüm: bilinmeyen tür biletlere', onayBolumu({ tur: 'KAYIP' }), 'BILET')
esit('param: abone', bolumParam('abone'), 'ABONE')
esit('param: bilet', bolumParam('bilet'), 'BILET')
esit('param: yok', bolumParam(null), null)
esit('param: bozuk', bolumParam('x'), null)

const K = [
  { id: 'b1', tur: 'BILET' },
  { id: 'a1', tur: 'ABONMAN' },   // bekleyen yeni abonenin ilk ödemesi
  { id: 'b2', tur: 'BILET' },
  { id: 'a2', tur: 'ABONMAN' },   // süren abonmanın ödemesi
]
// Bekleyen yeni abonenin ilk ödemesi kendi kartındadır; listede ikinci kez yok.
const BEKLEYEN_ODEME = new Set(['a1'])
esit('satırlar: bilet', bolumSatirlari(K, 'BILET', BEKLEYEN_ODEME).map((k) => k.id), ['b1', 'b2'])
esit('satırlar: abone', bolumSatirlari(K, 'ABONE', BEKLEYEN_ODEME).map((k) => k.id), ['a2'])
esit('satırlar: kimlik yoksa hepsi', bolumSatirlari(K, 'ABONE', new Set()).map((k) => k.id), ['a1', 'a2'])
esit('sayılar', bolumSayilari(K, BEKLEYEN_ODEME, 1), { bilet: 2, abone: 2 })
esit('sayılar: yeni abone yok', bolumSayilari(K, new Set(), 0), { bilet: 2, abone: 2 })
esit('sayılar: boş', bolumSayilari([], new Set(), 0), { bilet: 0, abone: 0 })

// Yeni abonenin kartındaki ödemeler: onaydan önce alınanlar (ilk ödeme).
// Onaydan sonraki aylık ödemeler kartın değil, listenin satırıdır.
const AB = [
  { id: 'x', onay_at: '2026-12-03T10:00:00Z', tahsilatlar: [
    { id: 'a1', created_at: '2026-12-03T09:00:00Z' },
    { id: 'a3', created_at: '2027-01-03T09:00:00Z' },
  ] },
  { id: 'y', onay_at: null, tahsilatlar: [{ id: 'a4', created_at: '2026-12-03T11:00:00Z' }] },
  { id: 'z', onay_at: null },                 // embed gelmediyse
  { id: 'w', onay_at: null, tahsilatlar: null },
]
esit('yeni abone ödemeleri', [...yeniAboneOdemeleri(AB)].sort(), ['a1', 'a4'])
esit('yeni abone ödemeleri: boş', [...yeniAboneOdemeleri([])], [])

console.log(`${gecen} geçti, ${kalan} kaldı`)
process.exit(kalan === 0 ? 0 : 1)
