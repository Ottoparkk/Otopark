// Terminal Gişe durumu (sahip 03.12): Çıkanlar her girişte "3 gün" ile açılır.
//
//   node tests/terminalGiseDurum.check.mjs
//
// Durum terminal çalıştığı sürece kalır (bilete gidip dönünce aynı sekme,
// dönem, filtre). PIN ile giriş (Devral) yeni bir kişi demek: her şey baştan,
// dönem "3 gün". İlk sayfa boyu (ICERIDE_SAYFA) dışarıdan gelir: bu dosya
// Node'da çalışsın diye yalnızca tür içe aktarır.
import assert from 'node:assert/strict'
import { giseDurumu, giseDurumunuSifirla } from '../terminal/src/giseDurum.ts'

assert.equal(giseDurumu.donem, 'UC_GUN')
assert.equal(giseDurumu.filtre, 'ICERIDE')

giseDurumu.donem = 'BUGUN'
giseDurumu.filtre = 'CIKAN'
giseDurumu.odeme = 'ALINMADI'
giseDurumu.icerdeAdet = 75
giseDurumu.cikanSayfa = 3
giseDurumunuSifirla(25)
assert.deepEqual({ ...giseDurumu }, {
  filtre: 'ICERIDE',
  donem: 'UC_GUN',
  odeme: 'TUMU',
  icerdeAdet: 25,
  cikanSayfa: 1,
})

console.log('terminalGiseDurum.check: OK')
