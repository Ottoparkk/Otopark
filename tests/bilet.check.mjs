// Bilet ekranında gösterilen ücret — açık, kapalı ve iptal bilet.
//
//   node tests/bilet.check.mjs
//
// Hata (2026-11-02): açık biletin `ucret_kurus`'u çıkışa kadar 0'dır; Bilet
// Detay ücreti oradan okuduğu için içerideki araca ₺0 (puan kullanıldıysa
// eksi) yazıyordu. Açık bilette ücret, Tahsilat'taki gibi sunucunun canlı
// hesabından (ucret_hesapla) gelir.
//
// Gerçek dosyayı içe aktarır; lib/bilet.ts yalnızca `import type` kullanır.
import {
  odemeCipiGoster,
  otoparkDurumu,
  misafirIstegiDurumu,
  cikisDuzeltilebilir,
  cikisGeriAlma,
  gosterilenUcret,
  kalanBorc,
  kapaliBiletIslemYapabilir,
  sureBitisi,
  uzunKalan,
  zatenKapandi,
} from '../src/lib/bilet.ts'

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

const acik = { durum: 'ACIK', ucret_kurus: 0, indirim_kurus: 0, abonman_id: null }

esit('açık: canlı ücret', gosterilenUcret(acik, 15000), 15000)
esit('açık: saklı 0 değil canlı ücret okunur', gosterilenUcret({ ...acik, ucret_kurus: 0 }, 7500), 7500)
esit('açık: puan düşülür', gosterilenUcret({ ...acik, indirim_kurus: 5000 }, 15000), 10000)
esit('açık: puan ücreti aşsa da eksi olmaz', gosterilenUcret({ ...acik, indirim_kurus: 5000 }, 3000), 0)
esit('açık: abonman ücretsiz', gosterilenUcret({ ...acik, abonman_id: 'x' }, 15000), 0)
esit('açık: canlı ücret henüz yok → bilinmiyor', gosterilenUcret(acik, undefined), null)
esit('açık: abonmanda beklemeye gerek yok', gosterilenUcret({ ...acik, abonman_id: 'x' }, undefined), 0)
// 078: abonmanın otoparkı ücretsiz, oto yıkaması değil — ücret tam olarak yıkama.
esit('açık: abonman + yıkama = yıkama', gosterilenUcret({ ...acik, abonman_id: 'x', yikama_kurus: 15000 }, undefined), 15000)

const kapali = { durum: 'KAPALI', ucret_kurus: 20000, indirim_kurus: 5000, abonman_id: null }
esit('kapalı: saklı ücret − puan', gosterilenUcret(kapali, undefined), 15000)
esit('kapalı: canlı ücret yok sayılır', gosterilenUcret(kapali, 99999), 15000)

esit('iptal: ücret yok', gosterilenUcret({ ...kapali, durum: 'IPTAL' }, 99999), null)

// ---- Süre nerede biter --------------------------------------------------
// Hata (2026-11-02): bilet_iptal `cikis_at` yazmaz; içerideyken iptal edilen
// biletin süresi ekranda sonsuza dek artıyordu. Süre çıkışta, yoksa iptal
// anında biter; yalnızca açık bilette "şimdi"ye kadar sayılır (null).
const T1 = '2026-11-02T10:00:00Z'
const T2 = '2026-11-02T11:30:00Z'
esit('açık: şimdiye kadar', sureBitisi({ durum: 'ACIK', cikis_at: null, iptal_at: null }), null)
esit('kapalı: çıkışta', sureBitisi({ durum: 'KAPALI', cikis_at: T1, iptal_at: null }), T1)
esit('içerideyken iptal: iptal anında', sureBitisi({ durum: 'IPTAL', cikis_at: null, iptal_at: T2 }), T2)
esit('çıktıktan sonra iptal: yine çıkışta', sureBitisi({ durum: 'IPTAL', cikis_at: T1, iptal_at: T2 }), T1)

// ---- Tahsilat sırasında bilet kapandı -----------------------------------
// 054 (inceleme): kamera çıkışı görüp bileti ÖDEMESİZ kapatırsa, Tahsilat
// ekranındaki kasiyerin bilet_kapat'ı "zaten kapatılmış" ile düşer. Ekran
// bunu tanıyıp biletin sayfasına ("Ödeme topla") götürmeli; başka hatalar
// eskisi gibi yalnızca gösterilir.
esit('kapandı: sunucunun mesajı', zatenKapandi('Bu bilet zaten kapatılmış veya iptal edilmiş.'), true)
esit('kapandı: başka hata değil', zatenKapandi('Ödeme yöntemi seçin.'), false)
esit('kapandı: ağ hatası değil', zatenKapandi('Tahsilat kaydedilemedi. Tekrar deneyin — tahsilat otomatik tekrarlanmaz.'), false)
esit('kapandı: boş', zatenKapandi(''), false)

// --- uzunKalan (F14, 1.4.2): İçeride'de "Uzun süredir içeride" işareti ------------
// Eşik gece işinin "Terk edilmiş olabilir" bildirimiyle AYNI ayar
// (terk_esik_saat). Abonmanlı araç uzun kalabilir — işaretlenmez.
const SIMDI = new Date('2026-11-14T12:00:00Z')
const saatOnce = (sa) => new Date(SIMDI.getTime() - sa * 3600_000).toISOString()
const ab = (sa, abonman_id = null) => ({ giris_at: saatOnce(sa), abonman_id })
esit('uzun: eşiğin altında', uzunKalan(ab(47.99), 48, SIMDI), false)
esit('uzun: tam eşikte', uzunKalan(ab(48), 48, SIMDI), true)
esit('uzun: eşiğin üstünde', uzunKalan(ab(72), 48, SIMDI), true)
esit('uzun: 24 saat eşiği', uzunKalan(ab(30), 24, SIMDI), true)
esit('uzun: 48 saat eşiğinde 30 saat değil', uzunKalan(ab(30), 48, SIMDI), false)
esit('uzun: abonman işaretlenmez', uzunKalan(ab(200, 'abn-1'), 48, SIMDI), false)
esit('uzun: geçersiz giriş saati', uzunKalan({ giris_at: 'bozuk', abonman_id: null }, 48, SIMDI), false)
esit('uzun: eşik yok', uzunKalan(ab(200), undefined, SIMDI), false)
esit('uzun: eşik sıfır', uzunKalan(ab(200), 0, SIMDI), false)
esit('uzun: eşik sayı değil', uzunKalan(ab(200), Number.NaN, SIMDI), false)
esit('uzun: gelecekteki giriş', uzunKalan(ab(-5), 48, SIMDI), false)

// ---- Yanlış verilen çıkışı geri almak (060) ------------------------------
// Sahip (2026-11-15): elle verilen çıkış da (ödenmiş olsa da) geri alınır,
// sebep yazılarak. Kameranın PARASIZ kapattığı bilet 054'ün sebepsiz
// "Araç çıkmadı" kutusunda kalır; geri kalan her kapanmış bilet sebepli
// kutuya gider. Açık ve iptal bilette düğme yok.
const kapanmis = (cikis_kaynak, tahsil_kurus) => ({ durum: 'KAPALI', cikis_kaynak, tahsil_kurus })
esit('geri al: kamera, parasız → eski kutu', cikisGeriAlma(kapanmis('KAMERA', 0)), 'KAMERA')
esit('geri al: kamera, ödenmiş → sebepli', cikisGeriAlma(kapanmis('KAMERA', 5000)), 'SEBEPLI')
esit('geri al: elle, parasız → sebepli', cikisGeriAlma(kapanmis('MOBIL', 0)), 'SEBEPLI')
esit('geri al: elle, ödenmiş → sebepli', cikisGeriAlma(kapanmis('MOBIL', 5000)), 'SEBEPLI')
esit('geri al: manuel kaynak → sebepli', cikisGeriAlma(kapanmis('MANUEL', 2500)), 'SEBEPLI')
esit('geri al: açık bilet → yok', cikisGeriAlma({ durum: 'ACIK', cikis_kaynak: null, tahsil_kurus: 0 }), null)
esit('geri al: iptal → yok', cikisGeriAlma({ durum: 'IPTAL', cikis_kaynak: 'MOBIL', tahsil_kurus: 5000 }), null)
// 094: kamera peşin bileti kapattı; tetik tahsil'i peşine yükseltir. Çıkışta
// para alınmadıysa yine kameranın kutusu (peşin bilette kalır).
esit('geri al: kamera, yalnızca peşin → eski kutu',
  cikisGeriAlma({ durum: 'KAPALI', cikis_kaynak: 'KAMERA', tahsil_kurus: 30000, pesin_kurus: 30000 }), 'KAMERA')
esit('geri al: kamera, peşin + kalan alınmış → sebepli',
  cikisGeriAlma({ durum: 'KAPALI', cikis_kaynak: 'KAMERA', tahsil_kurus: 38000, pesin_kurus: 30000 }), 'SEBEPLI')

// 094 kalanBorc: kapalı bilette hâlâ alınacak olan (ücret − puan − alınan).
const kb = (o) => ({ durum: 'KAPALI', ucret_kurus: 0, indirim_kurus: 0, tahsil_kurus: 0, ...o })
esit('kalan: ödenmemiş', kalanBorc(kb({ ucret_kurus: 20000 })), 20000)
esit('kalan: ödenmiş', kalanBorc(kb({ ucret_kurus: 20000, tahsil_kurus: 20000 })), 0)
esit('kalan: peşin + fazla süre', kalanBorc(kb({ ucret_kurus: 28000, tahsil_kurus: 20000 })), 8000)
esit('kalan: puanla', kalanBorc(kb({ ucret_kurus: 20000, indirim_kurus: 5000, tahsil_kurus: 0 })), 15000)
esit('kalan: ücretsiz', kalanBorc(kb({ ucret_kurus: 0 })), 0)
esit('kalan: açık bilet yok', kalanBorc(kb({ durum: 'ACIK', ucret_kurus: 0 })), 0)

// 067: Personel 3 günlük çıkışları OKUR ama yalnızca kendi açık vardiyasında
// kapanmış bilette işlem yapar (tahsil, ücretsiz, geri alma — sunucu da
// aynısını söyler, 034 / 066 / 054 / 060). Yönetici her bilette.
esit('işlem: Yönetici, başka vardiya', kapaliBiletIslemYapabilir({ kapatan_vardiya_id: 'v9' }, true, 'v1'), true)
esit('işlem: Yönetici, vardiyasız', kapaliBiletIslemYapabilir({ kapatan_vardiya_id: null }, true, null), true)
esit('işlem: Personel, kendi vardiyası', kapaliBiletIslemYapabilir({ kapatan_vardiya_id: 'v1' }, false, 'v1'), true)
esit('işlem: Personel, başka vardiya', kapaliBiletIslemYapabilir({ kapatan_vardiya_id: 'v9' }, false, 'v1'), false)
esit('işlem: Personel, vardiyasız bilet', kapaliBiletIslemYapabilir({ kapatan_vardiya_id: null }, false, 'v1'), false)
esit('işlem: Personel, açık vardiyası yok', kapaliBiletIslemYapabilir({ kapatan_vardiya_id: 'v1' }, false, null), false)
esit('işlem: Personel, ikisi de boş', kapaliBiletIslemYapabilir({ kapatan_vardiya_id: null }, false, null), false)

// 095 "Çıkışı düzelt": kapalı, borçsuz, ücretsiz çıkış verilmemiş, iptal
// isteği beklemeyen bilet; kimin yapabileceği kapaliBiletIslemYapabilir ile
// aynı. Sunucu (bilet_cikis_duzelt_hesap) aynısını yeniden denetler.
const dz = (x = {}) => ({
  durum: 'KAPALI', ucret_kurus: 40000, indirim_kurus: 0, tahsil_kurus: 40000,
  ucretsiz_sebep: null, iptal_talebi_at: null, kapatan_vardiya_id: 'v1', ...x,
})
esit('düzelt: ödenmiş, kendi vardiyası', cikisDuzeltilebilir(dz(), false, 'v1'), true)
esit('düzelt: ücretsiz abonman (0 ₺)', cikisDuzeltilebilir(dz({ ucret_kurus: 0, tahsil_kurus: 0 }), false, 'v1'), true)
esit('düzelt: içeride', cikisDuzeltilebilir(dz({ durum: 'ACIK' }), false, 'v1'), false)
esit('düzelt: iptal', cikisDuzeltilebilir(dz({ durum: 'IPTAL' }), true, 'v1'), false)
esit('düzelt: borçlu', cikisDuzeltilebilir(dz({ tahsil_kurus: 0 }), false, 'v1'), false)
esit('düzelt: peşin, kalan borç', cikisDuzeltilebilir(dz({ ucret_kurus: 70000, tahsil_kurus: 60000 }), false, 'v1'), false)
esit('düzelt: ücretsiz çıkış', cikisDuzeltilebilir(dz({ ucret_kurus: 0, tahsil_kurus: 0, ucretsiz_sebep: 'DIGER' }), false, 'v1'), false)
esit('düzelt: iptal isteği bekliyor', cikisDuzeltilebilir(dz({ iptal_talebi_at: '2026-11-29T10:00:00Z' }), true, null), false)
esit('düzelt: Personel, başka vardiya', cikisDuzeltilebilir(dz({ kapatan_vardiya_id: 'v9' }), false, 'v1'), false)
esit('düzelt: Yönetici, başka vardiya', cikisDuzeltilebilir(dz({ kapatan_vardiya_id: 'v9' }), true, null), true)

// --- Çıkanlar'da ödeme çipi (sahip 02.12): Abonman ve Misafir (0 TL)
// borçsuzsa "Ödeme alınmadı" çipi yok; oto yıkama varsa (borç) çip kalır.
// Normal ve Sabit ücretli her zaman çipli (ücretsiz çıkış dahil).
const cb = (o) => ({ abonman_id: null, misafir_kurus: null, ucret_kurus: 0, indirim_kurus: 0, tahsil_kurus: 0, ...o })
esit('çip: abonman borçsuz → yok', odemeCipiGoster(cb({ abonman_id: 'a1' })), false)
esit('çip: abonman + yıkama → var', odemeCipiGoster(cb({ abonman_id: 'a1', ucret_kurus: 15000, yikama_kurus: 15000 })), true)
esit('çip: misafir borçsuz → yok', odemeCipiGoster(cb({ misafir_kurus: 0 })), false)
esit('çip: misafir + yıkama → var', odemeCipiGoster(cb({ misafir_kurus: 0, ucret_kurus: 15000, yikama_kurus: 15000 })), true)
esit('çip: Sabit ücretli → var', odemeCipiGoster(cb({ misafir_kurus: 5000, ucret_kurus: 5000 })), true)
esit('çip: normal → var', odemeCipiGoster(cb({ ucret_kurus: 20000 })), true)
esit('çip: normal ücretsiz çıkış → var (değişmedi)', odemeCipiGoster(cb({ ucret_kurus: 0 })), true)

// --- Otopark anahtarı (108, sahip 02.12): yalnızca yıkama varken kapanır;
// Personel'inki onay bekler. Abonman, Misafir (0 TL) ve anlaşmalıda yok.
const ob = (o) => ({ abonman_id: null, misafir_kurus: null, anlasma_kurus: null, yikama_kurus: null,
  otopark_kapali_at: null, otopark_talebi_at: null, ...o })
esit('otopark: yıkamasız → kilitli', otoparkDurumu(ob({})), 'KILITLI')
esit('otopark: yıkamalı → açık', otoparkDurumu(ob({ yikama_kurus: 15000 })), 'ACIK')
esit('otopark: istek → bekliyor', otoparkDurumu(ob({ yikama_kurus: 15000, otopark_talebi_at: 'x' })), 'BEKLIYOR')
esit('otopark: kaldırıldı → kapalı', otoparkDurumu(ob({ yikama_kurus: 15000, otopark_kapali_at: 'x' })), 'KAPALI')
esit('otopark: abonman → yok', otoparkDurumu(ob({ abonman_id: 'a1', yikama_kurus: 15000 })), 'YOK')
esit('otopark: misafir 0 → yok', otoparkDurumu(ob({ misafir_kurus: 0, yikama_kurus: 15000 })), 'YOK')
esit('otopark: Sabit ücretli → açık', otoparkDurumu(ob({ misafir_kurus: 5000, yikama_kurus: 15000 })), 'ACIK')
esit('otopark: anlaşma → yok', otoparkDurumu(ob({ anlasma_kurus: 50000, yikama_kurus: 15000 })), 'YOK')
esit('otopark: alanlar hiç yok (108 öncesi) → kilitli', otoparkDurumu({ abonman_id: null }), 'KILITLI')

// --- Sabit fiyatlı / Misafir isteği (109, sahip 02.12): açık bilette;
// abonman, zaten misafir/sabit, peşin ödenmiş ve puan kullanılmış bilette yok.
const mb = (o) => ({ durum: 'ACIK', abonman_id: null, misafir_kurus: null, pesin_kurus: null,
  indirim_kurus: 0, misafir_talebi_at: null, ...o })
esit('misafir isteği: normal → açık', misafirIstegiDurumu(mb({})), 'ACIK')
esit('misafir isteği: anlaşmalı / otopark kapalı da → açık', misafirIstegiDurumu(mb({ anlasma_kurus: 50000, otopark_kapali_at: 'x' })), 'ACIK')
esit('misafir isteği: bekleyen → bekliyor', misafirIstegiDurumu(mb({ misafir_talebi_at: 'x' })), 'BEKLIYOR')
esit('misafir isteği: kapanmış → yok', misafirIstegiDurumu(mb({ durum: 'KAPALI' })), 'YOK')
esit('misafir isteği: abonman → yok', misafirIstegiDurumu(mb({ abonman_id: 'a1' })), 'YOK')
esit('misafir isteği: Misafir → yok', misafirIstegiDurumu(mb({ misafir_kurus: 0 })), 'YOK')
esit('misafir isteği: Sabit ücretli → yok', misafirIstegiDurumu(mb({ misafir_kurus: 5000 })), 'YOK')
esit('misafir isteği: peşin → yok', misafirIstegiDurumu(mb({ pesin_kurus: 20000 })), 'YOK')
esit('misafir isteği: puan → yok', misafirIstegiDurumu(mb({ indirim_kurus: 1000 })), 'YOK')
esit('misafir isteği: alanlar hiç yok (109 öncesi) → açık', misafirIstegiDurumu({ durum: 'ACIK' }), 'ACIK')

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
