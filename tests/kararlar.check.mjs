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
  onayAltYazisi,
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
esit('aksiyon: tek tür (vardiya yok)', Object.keys(KARAR_AKSIYONLARI), ['BILET_IPTAL'])

// ---- 2. Tam satırlar --------------------------------------------------------
// 050 bilet_iptal_onayla
esit(
  'iptal onay',
  kararSatiri(
    satir('bilet_iptal_onay', { talep_eden: PER, talep_at: AT, sebep: 'Yanlış giriş', plaka: '34ABC123' }),
  ),
  {
    id: '42', tur: 'BILET_IPTAL', sonuc: 'ONAY', karar_at: AT, karar_veren: YON, satir_id: ROW,
    talep_eden: PER, plaka: '34ABC123', sebep: 'Yanlış giriş', ret_sebep: null,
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
    talep_eden: PER, plaka: '34ABC123', sebep: 'Yanlış giriş', ret_sebep: 'Araç içeride',
  },
)
// Onay ekranında sebep yalnızca RET'te: onaylanmış iptalin ret_sebep'i olmaz.
esit(
  'iptal onay: ret_sebep yok sayılır',
  kararSatiri(satir('bilet_iptal_onay', { ret_sebep: 'olmamalı' })).ret_sebep,
  null,
)

// ---- 3. Vardiya kararları artık kart değil -----------------------------------
esit('vardiya onay → null', kararSatiri(satir('vardiya_kapatma_onay', { sayilan: 1, fark: 0 })), null)
esit('vardiya ret → null', kararSatiri(satir('vardiya_kapatma_ret', { sebep: 'x' })), null)

// ---- 4. Bozuk / eksik satırlar asla patlamaz -------------------------------
const BOS_IPTAL = {
  id: '42', tur: 'BILET_IPTAL', sonuc: 'ONAY', karar_at: AT, karar_veren: YON, satir_id: ROW,
  talep_eden: null, plaka: null, sebep: null, ret_sebep: null,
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
esit('alt: boş', onayAltYazisi({ tahsilat: 0, iptal: 0 }), 'bekleyen yok')
esit('alt: tahsilat', onayAltYazisi({ tahsilat: 3, iptal: 0 }), '3 tahsilat bekliyor')
esit('alt: iptal', onayAltYazisi({ tahsilat: 0, iptal: 2 }), '2 bilet iptali bekliyor')
esit('alt: ikisi', onayAltYazisi({ tahsilat: 3, iptal: 2 }), '3 tahsilat + 2 bilet iptali')
// Eski çağıran hâlâ vardiya sayısı yollarsa metne girmez.
esit('alt: vardiya sayılmaz', onayAltYazisi({ tahsilat: 0, iptal: 0, vardiya: 1 }), 'bekleyen yok')

console.log(`${gecen} geçti, ${kalan} kaldı`)
process.exit(kalan === 0 ? 0 : 1)
