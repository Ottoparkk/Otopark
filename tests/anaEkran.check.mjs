// Owner 17.12: the bell only on the main screens (the bottom tabs), never on
// a page opened from one. One rule, src/app/anaEkranlar.ts, checked against
// AppShell's tab list. node tests/anaEkran.check.mjs
import { readFileSync } from 'node:fs'
import { anaEkran, ANA_EKRANLAR } from '../src/app/anaEkranlar.ts'

let gecti = 0, kaldi = 0
function esit(ad, gercek, beklenen) {
  if (JSON.stringify(gercek) === JSON.stringify(beklenen)) { gecti++; return }
  kaldi++
  console.log(`✗ ${ad}\n  beklenen ${JSON.stringify(beklenen)}\n  gelen    ${JSON.stringify(gercek)}`)
}

esit('Yönetici sekmeleri', ANA_EKRANLAR.YONETICI, ['/gise', '/vardiya', '/finans', '/yonetim'])
esit('Personel sekmeleri', ANA_EKRANLAR.PERSONEL, ['/gise', '/vardiya', '/abonman', '/ayarlar'])

const Y = true, P = false
esit('Gişe ana', anaEkran('/gise', Y), true)
esit('Gişe sondaki / ile', anaEkran('/gise/', P), true)
esit('Rapor ana (gün seçili de)', anaEkran('/vardiya', Y), true)
esit('Finans ana', anaEkran('/finans', Y), true)
esit('Finans › Kasa alt sayfa', anaEkran('/finans/kasa', Y), false)
esit('Yönetim ana', anaEkran('/yonetim', Y), true)
esit('Yönetim › Personel alt sayfa', anaEkran('/yonetim/personel', Y), false)
esit('Yönetici için Abonmanlar alt sayfa', anaEkran('/abonman', Y), false)
esit('Personel için Abonman ana', anaEkran('/abonman', P), true)
esit('Personel Profil ana', anaEkran('/ayarlar', P), true)
esit('Yönetici Profil alt sayfa', anaEkran('/ayarlar', Y), false)
esit('Personel Finans yok', anaEkran('/finans', P), false)
esit('Bilet alt sayfa', anaEkran('/bilet/123', P), false)
esit('Bildirimler alt sayfa', anaEkran('/bildirimler', Y), false)

const kabuk = readFileSync(new URL('../src/app/AppShell.tsx', import.meta.url), 'utf8')
const yollar = [...kabuk.matchAll(/\{ to: '([^']+)', label/g)].map((m) => m[1])
esit('AppShell sekmeleri bu listedekiler', [...new Set(yollar)].sort(), [...new Set([...ANA_EKRANLAR.YONETICI, ...ANA_EKRANLAR.PERSONEL])].sort())

const ilkel = readFileSync(new URL('../src/components/ui/primitives.tsx', import.meta.url), 'utf8')
esit('ScreenHeader zili kurala bağlı', /anaEkran\(/.test(ilkel) && !/zil = true/.test(ilkel), true)

// Owner 17.12: no bell on Rapor, although it is a main screen (it draws its
// own header, so the rule above does not reach it).
const rapor = readFileSync(new URL('../src/features/rapor/Rapor.tsx', import.meta.url), 'utf8')
esit('Rapor zil çizmez', /BildirimZili/.test(rapor), false)

console.log(`${gecti} geçti, ${kaldi} kaldı`)
if (kaldi) process.exit(1)
