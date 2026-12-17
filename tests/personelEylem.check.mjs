// Yönetim › Personel (owner 17.12, "A's list with B's menu"): a plain list,
// tapping a person opens one bottom menu. Which actions that menu offers is
// one rule, `src/features/yonetim/personelEylem.ts`; the server enforces the
// same limits (132, PASS 247).
// node tests/personelEylem.check.mjs
import { readFileSync } from 'node:fs'
import * as E from '../src/features/yonetim/personelEylem.ts'

let gecti = 0, kaldi = 0
function esit(ad, gercek, beklenen) {
  const g = JSON.stringify(gercek), b = JSON.stringify(beklenen)
  if (g === b) { gecti++; return }
  kaldi++
  console.log(`✗ ${ad}\n  beklenen ${b}\n  gelen    ${g}`)
}
const kisi = (o) => ({ id: 'x', ad_soyad: 'Ali', rol: 'PERSONEL', durum: 'ACTIVE', pin_personeli: false, ...o })

esit('kendim (Yönetici): ödemeler ve ismim',
  E.eylemler(kisi({ rol: 'YONETICI' }), true), ['ODEMELER', 'ISIM'])
esit('başka Yönetici: ismi yok, rolü ve silme var',
  E.eylemler(kisi({ rol: 'YONETICI' }), false), ['ODEMELER', 'ROL', 'SIL'])
esit('e-postalı Personel: hepsi',
  E.eylemler(kisi({}), false), ['ODEMELER', 'ISIM', 'PIN', 'SAAT', 'ROL', 'SIL'])
esit('isim + PIN Personel: Rol yok',
  E.eylemler(kisi({ pin_personeli: true }), false), ['ODEMELER', 'ISIM', 'PIN', 'SAAT', 'SIL'])
esit('silinen: yalnız geri ver ve ödemeler',
  E.eylemler(kisi({ durum: 'DISABLED' }), false), ['ODEMELER', 'GERI_VER'])

esit('gruplar: Yönetici, Personel, Silinen',
  E.gruplar([
    kisi({ id: 'a', ad_soyad: 'Zeki', rol: 'PERSONEL' }),
    kisi({ id: 'b', ad_soyad: 'Ayşe', rol: 'YONETICI' }),
    kisi({ id: 'c', ad_soyad: 'Can', rol: 'PERSONEL' }),
    kisi({ id: 'd', ad_soyad: 'Eda', durum: 'DISABLED' }),
    kisi({ id: 'e', ad_soyad: 'Bekir', durum: 'PENDING', rol: null }),
  ]).map((g) => [g.etiket, g.kisiler.map((k) => k.id)]),
  [['Yönetici', ['b']], ['Personel', ['c', 'a']], ['Silinen', ['d']]])
esit('boş grup gösterilmez', E.gruplar([kisi({ rol: 'YONETICI' })]).map((g) => g.etiket), ['Yönetici'])

esit('baş harfler', [E.basHarf('Mehmet Kaya'), E.basHarf('ali'), E.basHarf('  '), E.basHarf('Ahmet Can Er')], ['MK', 'A', '?', 'AE'])

const ekran = readFileSync(new URL('../src/features/yonetim/Personel.tsx', import.meta.url), 'utf8')
esit('ekran bu kuralı kullanır, kartlarda düğme yok',
  /eylemler\(/.test(ekran) && /gruplar\(/.test(ekran) && !/function KisiKart/.test(ekran), true)
esit('rol seçimi birleşik düğme değil', /SegmentedControl/.test(ekran), false)

console.log(`${gecti} geçti, ${kaldi} kaldı`)
if (kaldi) process.exit(1)
