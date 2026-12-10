// P2 terminal (plan 2026-11-28, Task 3): hash routes and which screen opens.
//
//   node tests/terminalYol.check.mjs
import { yolOku, yolYaz, acilisYolu } from '../terminal/src/yol.ts'

let gecen = 0
let kalan = 0
function esit(ad, gercek, beklenen) {
  const a = JSON.stringify(gercek)
  const b = JSON.stringify(beklenen)
  if (a === b) gecen += 1
  else {
    kalan += 1
    console.error(`FAIL ${ad}\n  beklenen: ${b}\n  gelen:    ${a}`)
  }
}

const ID = '1a2b3c4d-0000-4000-8000-000000000001'

esit('boş', yolOku(''), null)
esit('yalnız #', yolOku('#'), null)
esit('bilinmeyen', yolOku('#/xyz'), null)
esit('kurulum', yolOku('#/kurulum'), { ekran: 'kurulum' })
esit('pin', yolOku('#/pin'), { ekran: 'pin' })
esit('gise', yolOku('#/gise'), { ekran: 'gise' })
esit('giris', yolOku('#/giris'), { ekran: 'giris' })
esit('okut', yolOku('#/okut'), { ekran: 'okut' })
esit('okut id ile', yolOku(`#/okut/${ID}`), null)
// 125 (owner 10.12): Fiş okut — the fiş's QR opens its ticket.
esit('fiş okut', yolOku('#/fisOkut'), { ekran: 'fisOkut' })
esit('fiş okut id ile', yolOku(`#/fisOkut/${ID}`), null)
esit('fiş okut yazılır', yolYaz({ ekran: 'fisOkut' }), '#/fisOkut')
esit('fiş uuid', yolOku(`#/fis/${ID}`), { ekran: 'fis', biletId: ID })
esit('fiş uuid değil', yolOku('#/fis/abc'), null)
esit('fiş id yok', yolOku('#/fis'), null)
esit('fazla parça', yolOku(`#/fis/${ID}/x`), null)

// Whole terminal (owner 28.11): every Personel screen of the app.
for (const t of ['kayip', 'istisnalar', 'abonman', 'profil', 'bildirimler']) esit(t, yolOku('#/' + t), { ekran: t })
esit('çıkış fişi', yolOku(`#/cfis/${ID}`), { ekran: 'cfis', biletId: ID })
esit('bilet', yolOku(`#/bilet/${ID}`), { ekran: 'bilet', biletId: ID })
esit('bilet uuid değil', yolOku('#/bilet/abc'), null)
esit('bilet id yok', yolOku('#/bilet'), null)
esit('abonman detay', yolOku(`#/abonman/${ID}`), { ekran: 'abonmanDetay', id: ID })
esit('abonman uuid değil', yolOku('#/abonman/abc'), null)
esit('kayip id ile', yolOku(`#/kayip/${ID}`), null)

// Rapor (owner 06.12): Personel's 21:00 day and the count's correction.
const GUN = '2026-12-05'
esit('rapor', yolOku('#/rapor'), { ekran: 'rapor' })
esit('rapor günü', yolOku(`#/rapor/${GUN}`), { ekran: 'rapor', gun: GUN })
esit('rapor gün bozuk', yolOku('#/rapor/2026-12-5'), null)
esit('rapor fazla', yolOku(`#/rapor/${GUN}/x`), null)
esit('sayım düzelt', yolOku(`#/duzelt/${ID}/${GUN}`), { ekran: 'sayimDuzelt', id: ID, gun: GUN })
esit('sayım düzelt gün yok', yolOku(`#/duzelt/${ID}`), null)
esit('sayım düzelt uuid değil', yolOku(`#/duzelt/abc/${GUN}`), null)
esit('sayım düzelt gün bozuk', yolOku(`#/duzelt/${ID}/x`), null)
esit('sayım düzelt fazla', yolOku(`#/duzelt/${ID}/${GUN}/x`), null)
esit('yolYaz rapor günsüz', yolYaz({ ekran: 'rapor' }), '#/rapor')

for (const h of ['#/kurulum', '#/pin', '#/gise', '#/giris', '#/okut', '#/fisOkut', `#/fis/${ID}`, '#/kayip', '#/istisnalar', '#/abonman', '#/profil', '#/bildirimler',
  `#/cfis/${ID}`, `#/bilet/${ID}`, `#/abonman/${ID}`, '#/rapor', `#/rapor/${GUN}`, `#/duzelt/${ID}/${GUN}`]) {
  esit(`gidiş-dönüş ${h}`, yolYaz(yolOku(h)), h)
}

const GIRIS = { ekran: 'giris' }
esit('terminal değil → kurulum', acilisYolu(false, false, GIRIS), { ekran: 'kurulum' })
esit('terminal değil, oturum var → kurulum', acilisYolu(false, true, GIRIS), { ekran: 'kurulum' })
esit('oturum yok → pin', acilisYolu(true, false, GIRIS), { ekran: 'pin' })
esit('oturum yok, kurulum istense de → pin', acilisYolu(true, false, { ekran: 'kurulum' }), { ekran: 'pin' })
esit('oturum var, yol yok → gişe', acilisYolu(true, true, null), { ekran: 'gise' })
esit('oturum var, istenen yol', acilisYolu(true, true, GIRIS), GIRIS)
esit('oturum var, pin = Devral', acilisYolu(true, true, { ekran: 'pin' }), { ekran: 'pin' })
esit('oturum var, kurulum → gişe', acilisYolu(true, true, { ekran: 'kurulum' }), { ekran: 'gise' })

console.log(`${gecen} geçti, ${kalan} kaldı`)
if (kalan > 0) process.exit(1)
