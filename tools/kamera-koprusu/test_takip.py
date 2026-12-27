# -*- coding: utf-8 -*-
"""
Araç izleme (1.4.0) — takip.py birim testleri.

    python test_takip.py

Köprü 1.4.0 her aracı kareler boyunca İZLER ve araç başına bir kez karar
verir; kapı alanı varsa aracı ancak kapıdan girip otoparka geçtiyse "girdi",
otoparktan gelip kapıda kaybolduysa "çıktı" sayar. Buradaki bir hata ya
kaçan araç ya da yanlış bilet (park etmiş aracın biletini kapatan sahte
"çıkış") demektir. Sahte kareler: gri görüntüde her araç kendi dokusuyla
çizilir — duran araç pikselleri değişmez, hareket eden aracınkiler değişir
(köprünün "yerel fark" ölçüsü budur).
"""
from __future__ import annotations

import datetime as dt
import os
import sys
import threading

for _a in (sys.stdout, sys.stderr):
    if hasattr(_a, "reconfigure"):
        _a.reconfigure(encoding="utf-8", errors="replace")

BURASI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, BURASI)

import numpy as np  # noqa: E402

import arac  # noqa: E402
import plaka  # noqa: E402
import takip  # noqa: E402

EN, BOY = 1600, 800
# Kapı alanı sol altta, kırpıntının kenarına değiyor (sahadaki yeşil alan gibi).
KAPI = [(0, 450), (520, 450), (760, 800), (0, 800)]
T0 = dt.datetime(2026, 11, 8, 12, 0, 0, tzinfo=dt.timezone.utc)
A = arac.AracKutu


class _Gecis:
    """okuma.Gecis yerine: yalnızca yazılan plaka ölçümlerini tutar."""
    sayac = 0

    def __init__(self):
        _Gecis.sayac += 1
        self.no = _Gecis.sayac
        self.yazilan: list = []


def _yaz(gecis, kirpik, zaman, gorunum, olcumler):
    gecis.yazilan.append((gorunum, [k for k, _ in olcumler]))


def _takipci(kapi=KAPI, **ek):
    return takip.Takipci(EN, BOY, kapi, yeni_gecis=_Gecis, yaz=_yaz, **ek)


class Sahne:
    """Kareleri sırayla üretir; her araç gri görüntüde kendi dokusuyla çizilir."""

    def __init__(self, t: takip.Takipci):
        self.t = t
        self.mono = 100.0
        self.no = 0
        self.olaylar: list[takip.Olay] = []

    def kare(self, araclar, plakalar=(), dt_sn=0.3, olculmedi=False, doku=None, cizim=None,
             okunan=None):
        """`cizim`: görüntüye çizilecek GERÇEK araçlar (verilmezse bulunan kutular).
        `okunan`: plaka kutularında emin okunan metin."""
        oku = None if okunan is None else ([(okunan, 0.99)] * 2, (okunan, 0.99))
        self.no += 1
        self.mono += dt_sn
        gri = np.zeros((120, 160), np.uint8)
        for i, a in enumerate(araclar if cizim is None else cizim):
            x1, y1 = max(0, int(a.x1 * 160 / EN)), max(0, int(a.y1 * 120 / BOY))
            x2 = min(160, max(x1 + 1, int(a.x2 * 160 / EN)))
            y2 = min(120, max(y1 + 1, int(a.y2 * 120 / BOY)))
            # Doku araca bağlı: araç kayınca bölgenin pikselleri değişir.
            yy, xx = np.mgrid[y1:y2, x1:x2]
            d = (doku or {}).get(i, 40 + 30 * i)
            gri[y1:y2, x1:x2] = (d + ((xx - x1) * 7 + (yy - y1) * 13) % 90).astype(np.uint8)
        kirpik = np.zeros((4, 4, 3), np.uint8)
        kirpik[0, 0, 0] = self.no % 256          # 1.4.8 N2: hangi karenin kırpığı
        o = takip.Olcum(self.no, self.mono, T0 + dt.timedelta(seconds=self.mono - 100.0),
                        kirpik, gri,
                        None if olculmedi else list(araclar),
                        None if olculmedi else [(k, oku) for k in plakalar])
        self._isle(self.t.guncelle(o))
        self._isle(self.t.zaman_gecti(self.mono))
        return self

    def _isle(self, olaylar):
        self.olaylar += olaylar

    def bekle(self, sn: float, araclar=(), adim=0.3):
        n = max(1, int(round(sn / adim)))
        for _ in range(n):
            self.kare(araclar, dt_sn=adim)
        return self

    def turler(self):
        return [o.tur for o in self.olaylar]


def _isin(s: Sahne, araclar=()):
    """Isınma: ilk iki ölçülen kare (köprü başlarken) — boş sahne."""
    s.kare(list(araclar)).kare(list(araclar))
    return s


def _arac(x, y, w=300, h=200, skor=0.8):
    return A(x, y, x + w, y + h, skor)


def _yol(s: Sahne, bas, son, adim=8, w=300, h=200, skor=0.8, plaka_ile=False, dt_sn=0.3):
    """(x, y) kutu sol üstünden (x, y)'ye `adim` karede düz yol."""
    for i in range(adim + 1):
        x = bas[0] + (son[0] - bas[0]) * i / adim
        y = bas[1] + (son[1] - bas[1]) * i / adim
        a = _arac(x, y, w, h, skor)
        p = [plaka.Kutu(x + w * 0.35, y + h * 0.7, x + w * 0.65, y + h * 0.82, 0.9)] if plaka_ile else []
        s.kare([a], p, dt_sn=dt_sn)
    return _arac(son[0], son[1], w, h, skor)


# --------------------------------------------------------------- eşleştirme --

def test_dogum_esigi_ve_devam_esigi():
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 100, skor=0.30)])
    assert not s.t.izler, "0.35 altı yeni iz açmamalı"
    s.kare([_arac(900, 100, skor=0.50)])
    assert len(s.t.izler) == 1
    iz = s.t.izler[0]
    s.kare([_arac(905, 100, skor=0.15)])          # zayıf ama süren
    assert len(s.t.izler) == 1 and s.t.izler[0] is iz and iz.kacirma == 0


def test_kopya_kutu_yeni_iz_acmaz():
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 100), _arac(940, 110, 300, 200, 0.6)])     # IoU ~0.6: aynı araç
    assert len(s.t.izler) == 1, s.t.izler


def test_olculmeyen_kare_kacirma_saymaz_ve_bostayken_donar():
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 100)])
    iz = s.t.izler[0]
    for _ in range(10):
        s.kare([], olculmedi=True)                 # araç bulucu sonucu yok
    assert iz.kacirma == 0 and iz.durum == "izleniyor"
    s.kare([_arac(900, 100)], dt_sn=120.0)         # iki dakika model çalışmadı
    assert s.t.izler == [iz] and iz.kacirma == 0


def test_kayip_uc_kare_ve_bir_bucuk_saniye():
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 100)])
    iz = s.t.izler[0]
    for _ in range(3):
        s.kare([], dt_sn=0.2)                      # 3 kaçırma ama 0.6 sn
    assert iz.durum == "izleniyor", iz.durum
    s.kare([], dt_sn=1.0)
    assert iz.durum == "kayip", iz.durum


def test_karsilikli_gecen_iki_arac_kimligini_korur():
    s = _isin(Sahne(_takipci(kapi=None)))
    for i in range(10):
        s.kare([_arac(100 + i * 120, 100, 300, 200), _arac(1200 - i * 120, 160, 300, 200)])
        if i == 0:
            ilk = list(s.t.izler)
    assert len(s.t.izler) == 2 and set(map(id, s.t.izler)) == set(map(id, ilk))
    sol = min(s.t.izler, key=lambda z: z.dogum_kutu.x1)
    assert sol.kutu.x1 > 1000, sol.kutu                # soldan doğan sağda


def test_ortulme_dikisi_ayni_izi_surdurur():
    s = _isin(Sahne(_takipci(kapi=None)))
    _yol(s, (100, 100), (500, 100), adim=5)
    iz = s.t.izler[0]
    s.bekle(2.5, [])                                   # önünden biri geçti: 2.5 sn yok
    _yol(s, (650, 100), (900, 100), adim=3)
    canli = [z for z in s.t.izler if z.durum == "izleniyor"]
    assert canli == [iz], s.t.izler


def test_kisa_ortulme_kayip_olmadan_da_dikilir():
    # 1 sn görünmedi (henüz "kayıp" değil: 1.5 sn dolmadı) ve ilerleyip uzakta
    # yeniden göründü: YENİ iz değil aynı iz. Yoksa kapıya giderken yarı
    # yolda bir yayanın arkasında kalan araç kapıda "yeni doğmuş" sayılır ve
    # çıkışı kaybolurdu.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(1.0, [_arac(900, 150)])
    _yol(s, (900, 150), (600, 300), adim=4)
    iz = s.t.izler[0]
    s.bekle(1.0, [], adim=0.25)                              # 4 kaçırma, 1 sn
    assert iz.durum == "izleniyor" and iz.kacirma >= 3, (iz.durum, iz.kacirma)
    # ~310 px ileride (kapının içinde) yeniden: olağan eşleşme payının
    # (0.6 × köşegen = 216 px) dışı, dikiş payının (1 × köşegen) içi.
    _yol(s, (330, 450), (60, 600), adim=3)
    s.bekle(6.0, [])
    canli_veya_biten = {z.id for z in s.t.izler}
    assert s.turler().count("CIKTI") == 1, s.turler()
    assert [o.iz for o in s.olaylar if o.tur == "CIKTI"][0] is iz, canli_veya_biten


def test_kapidan_cikan_izine_giren_dikilmez():
    # 1.4.6 (sahibin kararı 26.11): araç kapıdan çıktı (kenara gidiyordu,
    # kayıp); DIKIS_SN dolmadan BAŞKA araç aynı yerden giriyor. Eskiden giren
    # araç çıkanın izine dikilirdi: ÇIKTI hiç verilmez (çıkanın bileti açık
    # kalır), giren aracın plakası çıkanın oylamasına yazılır, park edince
    # yalnızca içeride sorusu giderdi (girenin bileti yok).
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(3.0, [_arac(900, 150)])   # park etmiş
    _yol(s, (900, 150), (60, 600), adim=10)                  # kapıdan kenara, çıktı
    cikan = s.t.izler[0]
    s.bekle(2.1, [])                                         # kayıp; 4 sn dolmadı
    assert cikan.durum == "kayip", cikan.durum
    _yol(s, (60, 600), (900, 150), adim=10)                  # başkası aynı yerden giriyor
    s.bekle(4.0, [_arac(900, 150)])                          # park etti
    cikti = [o.iz for o in s.olaylar if o.tur == "CIKTI"]
    girdi = [o.iz for o in s.olaylar if o.tur == "GIRDI"]
    assert cikti == [cikan], s.turler()
    assert len(girdi) == 1 and girdi[0] is not cikan, s.turler()


def test_kapidan_cikana_kare_araliginda_giren_dikilmez():
    # Yavaş bilgisayarda kareler seyrek: çıkan araç kenarda kayboldu, iki boş
    # kare (0.6 sn — henüz kayıp değil), sonra 1.2 sn ölçülen kare yok ve ilk
    # ölçülen karede başkası aynı yerden giriyor. "Kayıp" karenin SONUNDA
    # işaretlendiği için eskiden iz hâlâ "izleniyor"du, giren ona dikilirdi
    # (test_kopru takip_iki_yon_hizli yük altında 1/10). Kayıp, BU kare de
    # kaçırma sayılarak bu karede yargılanır.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(3.0, [_arac(900, 150)])
    _yol(s, (900, 150), (60, 600), adim=10)
    cikan = s.t.izler[0]
    s.kare([]).kare([])
    assert cikan.durum == "izleniyor" and cikan.kacirma == 2, (cikan.durum, cikan.kacirma)
    s.kare([_arac(60, 600)], dt_sn=1.2)                      # son görülmeden 1.8 sn sonra
    _yol(s, (60, 600), (900, 150), adim=10)
    s.bekle(4.0, [_arac(900, 150)])
    cikti = [o.iz for o in s.olaylar if o.tur == "CIKTI"]
    girdi = [o.iz for o in s.olaylar if o.tur == "GIRDI"]
    assert cikti == [cikan], s.turler()
    assert len(girdi) == 1 and girdi[0] is not cikan, s.turler()


def test_kapidan_cikan_plaka_izine_giren_dikilmez():
    # Aynı kural yalnız plakası görülen (gövdesi bulunmayan, karanlık) araçta:
    # plaka izi kapıdan resmin kenarına gidip kayboldu; 2 sn sonra aynı
    # yerden başka plaka giriyor — ayrı iz (sahibin kararı 26.11, "Extend").
    s = _isin(Sahne(_takipci()))
    for _ in range(10):                                      # otoparkta duruyor
        s.kare([], [plaka.Kutu(900, 200, 990, 225, 0.9)])
    for i in range(1, 16):                                   # kapıdan sol alt köşeye
        x, y = 900 - 60 * i, 200 + 575 * i / 15
        s.kare([], [plaka.Kutu(x, y, x + 90, y + 25, 0.9)])
    cikan = s.t._plakaci.izler[0]
    assert any(cikan.kenar_son) and cikan.disarida_bulundu, (cikan.kenar_son, cikan.disarida_bulundu)
    s.bekle(2.1, [])
    assert cikan.durum == "kayip", cikan.durum
    for i in range(15):                                      # başkası giriyor
        x, y = 60 * i, 775 - 575 * i / 15
        s.kare([], [plaka.Kutu(x, y, x + 90, y + 25, 0.9)])
    s.bekle(6.0, [])
    cikti = [o.iz for o in s.olaylar if o.tur == "CIKTI"]
    girdi = [o.iz for o in s.olaylar if o.tur == "GIRDI"]
    assert cikti == [cikan], s.turler()
    assert len(girdi) == 1 and girdi[0] is not cikan and girdi[0].kaynak == "plaka", s.turler()


def test_cikan_arac_kapida_kisa_ortulunce_ayni_iz():
    # Aynı kural çıkan aracı bölmemeli: kapıda 2 kare (0.6 sn) örtülüp
    # (henüz "kayıp" değil) kenara devam eden araç TEK iz, TEK çıkış.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(3.0, [_arac(900, 150)])
    _yol(s, (900, 150), (330, 450), adim=6)                  # kapıya geldi
    iz = s.t.izler[0]
    s.bekle(0.6, [])                                         # önünden biri geçti
    assert iz.durum == "izleniyor", iz.durum
    _yol(s, (250, 500), (60, 600), adim=3)
    s.bekle(6.0, [])
    assert [o.iz for o in s.olaylar if o.tur == "CIKTI"] == [iz], s.turler()
    assert s.t._no == 1, s.t._no


def test_kapida_kenara_varmadan_kaybolan_dikilir():
    # Kapının ortasında 2 sn örtülen (kayıp) ama resmin kenarına henüz
    # VARMAMIŞ araç, yolunda yeniden görülünce aynı iz: kapıdan çıkmış
    # sayılmaz (çıkış kenarda olur).
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(3.0, [_arac(900, 150)])
    _yol(s, (900, 150), (330, 450), adim=6)                  # kapıda, kenarda değil
    iz = s.t.izler[0]
    assert not any(iz.kenar_son), iz.kenar_son
    s.bekle(2.1, [])
    assert iz.durum == "kayip", iz.durum
    _yol(s, (200, 520), (60, 600), adim=3)
    s.bekle(6.0, [])
    assert [o.iz for o in s.olaylar if o.tur == "CIKTI"] == [iz], s.turler()
    assert s.t._no == 1, s.t._no


def test_kenardan_cikarken_kisa_ortulen_ayni_iz():
    # Kapıda resmin alt kenarına değerek çıkan araç 1.2 sn örtülür (henüz
    # kayıp değil: 1.5 sn dolmadı) ve 400 px ileride (hızıyla tahmin edilen
    # yerin de ötesinde: olağan eşleşme değil, dikiş) yine kenarda görülür:
    # aynı iz — kayıp sayılmamış iz kapıdan çıkmış değildir.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(3.0, [_arac(900, 150)])
    _yol(s, (900, 150), (400, 600), adim=12)                 # kapıda, alt kenara değiyor
    iz = s.t.izler[0]
    assert s.t._no == 1, s.t._no
    assert any(iz.kenar_son) and s.t._kapida(s.t._capa(iz.kutu)), iz.kutu
    s.bekle(1.2, [])
    assert iz.durum == "izleniyor", iz.durum
    _yol(s, (0, 600), (0, 600), adim=1)
    s.bekle(6.0, [])
    assert [o.iz for o in s.olaylar if o.tur == "CIKTI"] == [iz], s.turler()
    assert s.t._no == 1, s.t._no


def test_otoparkta_kenarda_ortulen_dikilir():
    # Otoparkın sağ kenarında (kapıdan uzak) yürüyen araç 2 sn örtülür:
    # kenara değiyordu ama kapıda değildi — kapıdan çıkmış sayılmaz, dikilir.
    s = _isin(Sahne(_takipci()))
    _ = _yol(s, (1300, 60), (1300, 250), adim=4)
    iz = s.t.izler[0]
    assert any(iz.kenar_son) and not s.t._kapida(s.t._capa(iz.kutu)), iz.kutu
    s.bekle(2.1, [])
    assert iz.durum == "kayip", iz.durum
    _yol(s, (1300, 400), (1300, 420), adim=2)
    assert s.t._no == 1, s.t._no


def test_kapida_kenarda_duran_ortulunce_yerinde_dikilir():
    # Otoparktan gelip kapıda alt kenara değerek DURAN araç (bariyer) 2 sn
    # örtülür (kayıp) ve YERİNDE yeniden görülür: aynı iz, çıkış yok.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(3.0, [_arac(900, 150)])
    son = _yol(s, (900, 150), (300, 600), adim=12)
    assert s.t._no == 1, s.t._no
    s.bekle(3.0, [son])                                      # duruyor
    iz = s.t.izler[0]
    assert iz.duruyor and any(iz.kenar_son), (iz.duruyor, iz.kenar_son)
    s.bekle(2.1, [])
    assert iz.durum == "kayip", iz.durum
    s.bekle(1.0, [son])
    assert s.t._no == 1 and "CIKTI" not in s.turler(), (s.t._no, s.turler())


def test_kapida_dogup_kenarda_ortulen_dikilir():
    # Kapıda (alt kenarda) doğan, otoparka hiç geçmemiş araç 2 sn örtülür:
    # kapıdan "çıkmış" sayılmaz (hiç girmedi) — yerinde yeniden görülünce
    # aynı iz (eskisi gibi).
    s = _isin(Sahne(_takipci()))
    _yol(s, (60, 600), (120, 600), adim=3)
    iz = s.t.izler[0]
    assert not iz.disarida_bulundu and any(iz.kenar_son), (iz.disarida_bulundu, iz.kenar_son)
    s.bekle(2.1, [])
    assert iz.durum == "kayip", iz.durum
    _yol(s, (120, 600), (160, 600), adim=2)
    assert s.t._no == 1, s.t._no


def test_ortulmede_hizla_tahmin_edilen_yerde_dikilir():
    # Yavaş dizüstünde (az kare) araç son görüldüğü yerden bir araç boyundan
    # FAZLA ilerlemiş olarak yeniden görünür — ama hızıyla tahmin edilen yerde.
    # Aynı iz sayılmalı (gerçek izleyiciler de kayıp izin yerini hızıyla
    # tahmin eder); yoksa kapıda "yeni doğmuş" sayılıp çıkışı kaybolurdu.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(1.0, [_arac(900, 150)])
    for i in range(1, 3):                                    # 0.5 sn arayla, 150 px/kare sola-aşağı
        s.kare([_arac(900 - 150 * i, 150 + 70 * i)], dt_sn=0.5)
    iz = s.t.izler[0]
    assert s.t._kapi_mesafe(s.t._capa(iz.kutu)) < -100, "son görüldüğü yer otoparkın içi"
    s.bekle(1.8, [], adim=0.6)                               # 1.8 sn görünmedi
    # Son görülen kutu (600, 290) (merkez 750, 390); hız ~(-300, 140) px/sn →
    # 2 sn sonra tahmin merkez ~(150, 670). Araç (60, 560)'ta (merkez 210, 660)
    # yeniden görülür: son yerden 604 px (> köşegen 360), tahmine ~60 px.
    _yol(s, (60, 560), (40, 600), adim=2, dt_sn=0.3)
    s.bekle(6.0, [])
    assert [o.iz for o in s.olaylar if o.tur == "CIKTI"] == [iz], s.turler()
    assert len({id(o.iz) for o in s.olaylar}) == 1, s.olaylar
    # 1.4.1: dikilmeseydi çıkışı hız kuralı yine verebilirdi — dikişin
    # kendisi sınanır: araç hiç yeni iz açmadı.
    assert s.t._no == 1, s.t._no


def test_yavas_dizustunde_buyuk_adimlar_tek_iz():
    # 2 kare/sn (yoğun dizüstü): araç kare başına kendi boyunun ~0.7'si kadar
    # ilerler — olağan eşleşme payının (0.6 köşegen) dışı. Yine TEK iz ve
    # tek "girdi" olmalı (her kare yeni iz olsaydı kapıdan doğan iz otoparka
    # hiç geçmez, giriş kaybolurdu).
    s = _isin(Sahne(_takipci()))
    # Kare başına (225, −120): 255 px — köşegen 360, olağan pay 216 px.
    son = _yol(s, (50, 600), (950, 120), adim=4, dt_sn=0.5)
    s.bekle(3.0, [son], adim=0.5)
    assert len(s.t.izler) == 1, s.t.izler
    assert s.turler().count("GIRDI") == 1, s.turler()


def test_duran_aracin_izini_yanindan_gecen_alamaz():
    # Park etmiş (duran) A, yanından geçen B'nin arkasında bir an görünmez.
    # B'nin kutusu A'nın izine DİKİLMEMELİ: B kapıdan çıkınca A'nın plakası
    # "çıktı" diye gitmesin (A'nın biletini kapatırdı). Duran iz yalnızca
    # yerinde (aynı yerde, örtüşerek) sürer.
    # B'nin merkezi A'nınkine 269 px (dikiş payı, köşegen 360) ve 212 px
    # (olağan eşleşme payı 216 px) — iki eşleşme yolu da ayrı ayrı sınanır.
    for bx, by in ((1100, 330), (1050, 300)):
        s = _isin(Sahne(_takipci()))
        a = _arac(900, 150)
        pa = plaka.Kutu(1005, 290, 1095, 314, 0.9)
        for _ in range(12):
            s.kare([a], [pa])
        iz_a = s.t.izler[0]
        assert iz_a.duruyor
        s.kare([_arac(bx, by)], dt_sn=0.3, cizim=[a, _arac(bx, by)])   # A görünmez, B yanında
        assert iz_a.kutu[:2] == (900, 150), (bx, iz_a.kutu)
        _yol(s, (bx, by), (60, 600), adim=8)
        s.bekle(6.0, [a], adim=0.3)
        cikan = [o.iz for o in s.olaylar if o.tur == "CIKTI"]
        assert iz_a not in cikan, (bx, s.olaylar)


# ------------------------------------------------------------ durma, görünüm --

def test_duran_aracin_kutu_titremesi_hareket_sayilmaz():
    # Sahada ölçüldü: duran aracın kutusu gürültüyle IoU 0.85'e kadar oynar;
    # pikseller değişmez. Durmuş sayılmalı ve yeni GÖRÜNÜM açmamalı (iki
    # görünüm kuralı aynı karenin iki okumasıyla delinmesin).
    s = _isin(Sahne(_takipci(kapi=None)))
    rng = np.random.default_rng(3)
    for _ in range(12):
        j = rng.integers(-12, 13, 4)
        s.kare([A(900 + j[0], 100 + j[1], 1200 + j[2], 300 + j[3], 0.8)],
               doku={0: 40}, dt_sn=0.3, cizim=[A(900, 100, 1200, 300, 0.8)])
    iz = s.t.izler[0]
    assert iz.duruyor, "titreyen duran araç durmuş sayılmalı"
    assert iz.gorunum_no == 1, iz.gorunum_no


def test_kenarda_kesik_hareketli_arac_durmus_sayilmaz():
    # Kenardan giren aracın kutusu alttan kesik: çapa kenara yapışık kalır,
    # ama araç (pikseller) hareket ediyor — durmuş SAYILMAMALI.
    s = _isin(Sahne(_takipci(kapi=None)))
    for i in range(10):
        s.kare([A(100, 700 - i * 30, 400, 800, 0.8)])
    assert not s.t.izler[0].duruyor


def test_surunen_arac_durmus_sayilmaz():
    # Çok yavaş ilerleyen araç (2 sn'de ~56 px: kutusu hâlâ IoU ≥ 0.6 ile
    # örtüşür) — ama PİKSELLERİ değişiyor: durmuş SAYILMAMALI.
    s = _isin(Sahne(_takipci(kapi=None)))
    for i in range(14):
        s.kare([_arac(600 + 8 * i, 150)])
    assert not s.t.izler[0].duruyor


def test_duran_aracin_gorunumu_baska_arac_kiprdayinca_artmaz():
    s = _isin(Sahne(_takipci(kapi=None)))
    for i in range(10):
        s.kare([_arac(900, 100), _arac(100 + i * 60, 450, 250, 150)])
    duran = min(s.t.izler, key=lambda z: abs(z.kutu.x1 - 900))
    giden = max(s.t.izler, key=lambda z: abs(z.kutu.x1 - 900))
    assert duran.gorunum_no == 1, duran.gorunum_no
    assert giden.gorunum_no >= 5, giden.gorunum_no


# -------------------------------------------------------------- kapı kuralı --

def test_giris_kapidan_otoparka_gecip_durunca():
    s = _isin(Sahne(_takipci()))
    son = _yol(s, (50, 600), (900, 150), adim=10)           # sol alttan otoparka
    assert "GIRDI" not in s.turler(), "durmadan karar yok"
    s.bekle(2.5, [son])
    assert s.turler().count("GIRDI") == 1, s.turler()
    o = [o for o in s.olaylar if o.tur == "GIRDI"][0]
    assert o.zaman < T0 + dt.timedelta(seconds=4), o.zaman   # kapıdan çıktığı an
    s.bekle(5.0, [son])
    assert s.turler().count("GIRDI") == 1, s.turler()       # bir kez


def test_giris_kaybolunca_ve_otuz_saniyede_karar():
    s = _isin(Sahne(_takipci()))
    _yol(s, (50, 600), (900, 150), adim=10)
    s.bekle(5.0, [])                                         # otoparkın derinliğinde kayboldu
    assert s.turler().count("GIRDI") == 1, s.turler()
    s = _isin(Sahne(_takipci()))
    _yol(s, (50, 600), (700, 150), adim=6)
    for i in range(110):                                     # 33 sn ağır ağır dolaşıyor
        s.kare([_arac(700 + (i % 20) * 15, 150)], dt_sn=0.3)
    assert s.turler().count("GIRDI") == 1, s.turler()


def test_kapidan_girip_geri_donen_sayilmaz():
    s = _isin(Sahne(_takipci()))
    # Çapa (670, 500): kapının eğik kenarının ~96 px dışı (pay 36 px) — iki
    # kare (yolun sonu ve dönüşün başı) dışarıda: kapıdan ÇIKTI sayılır …
    _yol(s, (50, 600), (520, 300), adim=4)
    _yol(s, (520, 300), (50, 600), adim=4)                   # … ama geri döndü
    s.bekle(6.0, [])                                         # kapıda kayboldu
    assert "GIRDI" not in s.turler() and "CIKTI" not in s.turler(), s.turler()
    assert "GERI_DONDU" in s.turler(), s.turler()


def test_kapi_sinirinda_titreme_gecis_sayilmaz():
    s = _isin(Sahne(_takipci()))
    _yol(s, (50, 600), (200, 270), adim=3)                   # çapa (350, 470): kapının içi
    for i in range(12):                                      # sınırda ±12 px titriyor
        y = 245 + (24 if i % 2 else 0)
        s.kare([_arac(200, y)])
    s.bekle(6.0, [])
    assert "GIRDI" not in s.turler(), s.turler()
    # Kapının hemen dışında (payın içinde, ~20 px) duran araç otoparka
    # geçmiş sayılmaz: kapı alanı bir araç boyu derin çizilir, gerçek giriş
    # bu payı rahatça aşar.
    s = _isin(Sahne(_takipci()))
    son = _yol(s, (50, 600), (200, 230), adim=3)            # çapa (350, 430): üst kenarın 20 px dışı
    s.bekle(4.0, [son])
    assert "GIRDI" not in s.turler(), s.turler()


def test_cikis_otoparktan_kapida_kaybolunca():
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(3.0, [_arac(900, 150)])   # park etmiş (ısınmadan sonra doğdu)
    _yol(s, (900, 150), (60, 600), adim=10)                  # kapıya, kenara değerek
    son_gorulme = s.mono
    s.bekle(6.0, [])
    assert s.turler().count("CIKTI") == 1, s.turler()
    o = [o for o in s.olaylar if o.tur == "CIKTI"][0]
    assert abs((o.zaman - T0).total_seconds() - (son_gorulme - 100.0)) < 1e-6, o.zaman


def test_kapida_duran_arac_ortulunce_cikis_sayilmaz():
    # Kapı alanında DURAN araç (bekliyor) bir yayanın arkasında kaybolursa
    # "çıktı" SAYILMAZ: duruyorken kaybolan araç park belleğine gider.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(1.0, [_arac(900, 150)])
    son = _yol(s, (900, 150), (150, 500), adim=8)            # kapıya geldi
    s.bekle(3.0, [son])                                      # bekliyor
    s.bekle(8.0, [])                                         # uzun süre görünmedi
    assert "CIKTI" not in s.turler(), s.turler()
    s.kare([son]).bekle(1.0, [son])                         # yeniden göründü: aynı araç
    assert "GIRDI" not in s.turler(), s.turler()
    # Resmin kenarına DEĞEREK duran araç da (kapının tam ağzında bekliyor):
    # kenara değiyor ama duruyordu — gitmiş sayılmaz.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(1.0, [_arac(900, 150)])
    son = _yol(s, (900, 150), (100, 600), adim=8)            # kutunun altı kenarda
    s.bekle(3.0, [son])
    s.bekle(8.0, [])
    assert "CIKTI" not in s.turler(), s.turler()


def test_kapida_durup_ortulen_cikan_arac_sonra_cikinca_cikti():
    # 1.4.3: otoparktan gelen araç kapıda durdu, ≥ 4 sn görünmedi (park
    # belleğine gitti), aynı yerde yeniden doğdu ve kenardan çıktı. Park
    # belleği "otoparkta görülmüştü"yü unutuyordu: yeniden doğan iz kapıda
    # doğduğu için hiç otoparkta görülmemiş sayılıyor, çıkışı KAPIDA_KAYBOLDU
    # kartı oluyordu. Bellek bunu taşır: ÇIKTI, kart yok.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(1.0, [_arac(900, 150)])
    son = _yol(s, (900, 150), (150, 500), adim=8)            # kapıya geldi
    s.bekle(3.0, [son])                                      # bekliyor
    s.bekle(8.0, [])                                         # önünden araç geçti
    assert "CIKTI" not in s.turler(), s.turler()
    s.kare([son]).bekle(1.0, [son])                         # yeniden göründü
    _yol(s, (150, 500), (60, 600), adim=6)                   # kenardan çıkıyor
    s.bekle(6.0, [])
    assert s.turler().count("CIKTI") == 1, s.turler()
    assert "KAPIDA_KAYBOLDU" not in s.turler(), s.turler()


# 1.4.11 (18.12 13:26): kapıda durup bekleyen aracın önünden bir yaya,
# ardından ÇIKAN başka araç geçti; araç 6 sn örtülü kaldı ve hâlâ örtülüyken
# "çıktı" sayıldı, bileti kapandı. Örten araç çekildiğinde yerinde duruyordu.
def _kapida_ortulen(s: Sahne, ortulme_sn: float = 6.0):
    """Kapıda duran araç; yaya geçer, sonra önünü başka araç kapatır → (iz, son kutusu)."""
    s.kare([_arac(900, 150)]).bekle(1.0, [_arac(900, 150)])
    son = _yol(s, (900, 150), (60, 600), adim=8)
    s.bekle(3.0, [son])
    iz = s.t.izler[0]
    assert iz.duruyor, "araç kapıda duruyor olmalı"
    # Yaya: aracın kutusu kısalır, pikselleri değişir — "duruyor" düşer.
    s.kare([A(60, 640, 260, 800, 0.5), _arac(800, 250, 600, 400)], doku={0: 160})
    s.kare([A(60, 640, 260, 800, 0.5), _arac(600, 300, 600, 400)], doku={0: 160})
    assert not iz.duruyor, "örtülmeden hemen önce duruyor sayılmıyordu"
    _yol(s, (400, 350), (20, 400), adim=4, w=600, h=400)
    s.bekle(ortulme_sn - 1.5, [_arac(20, 400, 600, 400)])
    return iz, son


def _izin_olaylari(s: Sahne, iz):
    return [o.tur for o in s.olaylar if o.iz is iz]


def test_kapida_dururken_baska_aracla_ortulen_cikmadi():
    s = _isin(Sahne(_takipci()))
    iz, son = _kapida_ortulen(s)
    assert _izin_olaylari(s, iz) == [], ("örtülüyken karar verildi", s.turler())
    s.kare([], cizim=[son])                                  # örten araç çekildi
    s.bekle(1.0, [son])                                      # araç hâlâ yerinde
    assert iz.durum == "izleniyor", iz.durum
    _yol(s, (60, 600), (900, 150), adim=8)                   # otoparka geri döner
    s.bekle(6.0, [_arac(900, 150)])
    assert "CIKTI" not in _izin_olaylari(s, iz), s.turler()


def test_kapida_ortulen_arac_iki_kare_gorunup_yine_kaybolur():
    # Kayıttaki sıra: önü açılınca bulucu aracı iki kare gördü, 1.6 sn yine
    # görmedi, sonra yerinde gördü. Araç hiç kıpırdamadı: aynı iz.
    s = _isin(Sahne(_takipci()))
    iz, son = _kapida_ortulen(s)
    s.kare([], cizim=[son]).kare([son]).kare([son])
    s.bekle(1.8, [])
    s.bekle(0.6, [son])
    assert iz.durum == "izleniyor", iz.durum
    # Yerinden kalkınca "örtülmüştü" biter: sonra kapıdan çıkarsa olağan çıkış.
    _yol(s, (60, 600), (900, 150), adim=8)
    assert iz.ortulu_mono is None, iz.ortulu_mono
    _yol(s, (900, 150), (60, 600), adim=8)
    s.bekle(6.0, [])
    assert _izin_olaylari(s, iz) == ["CIKTI"], s.turler()


def test_kapida_ortulen_arac_kayip_sayilacagi_karede_gorunur():
    # Yeniden göründüğü kare, kayıp sayılacağı karenin ta kendisi (iz daha
    # "izleniyor" yazar ama 1.6 sn'dir görülmedi).
    s = _isin(Sahne(_takipci()))
    iz, son = _kapida_ortulen(s)
    s.kare([], cizim=[son]).kare([son]).kare([son])
    s.bekle(1.2, [])
    assert iz.durum == "izleniyor", iz.durum
    s.kare([son], dt_sn=0.4)
    s.bekle(6.0, [son])
    assert iz.durum == "izleniyor" and _izin_olaylari(s, iz) == [], (iz.durum, s.turler())


def test_kapida_ortulenin_yeri_bos_cikinca_cikti():
    # Örtülüyken gerçekten çıktı: önü açılınca yerinde yok → tek ÇIKTI, saati
    # aracın son görüldüğü an.
    s = _isin(Sahne(_takipci()))
    iz, _ = _kapida_ortulen(s)
    gorulen = iz.son_zaman
    s.bekle(6.0, [])
    ol = [o for o in s.olaylar if o.iz is iz]
    assert [o.tur for o in ol] == ["CIKTI"] and ol[0].zaman == gorulen, ol


def test_kapida_ortulenin_yerine_baska_kutu_dikilmez():
    # Önü açılınca başka yerde / boyda görünen kutu o araç değildir.
    s = _isin(Sahne(_takipci()))
    iz, _ = _kapida_ortulen(s)
    s.kare([], dt_sn=0.3)
    s.kare([_arac(250, 450)], dt_sn=0.3)
    assert iz.durum != "izleniyor", iz.durum
    s.bekle(6.0, [])
    assert _izin_olaylari(s, iz) == ["CIKTI"], s.turler()


def test_kapida_ortulen_en_cok_yarim_dakika_bekler():
    # Örten araç kapıda park ederse karar sonsuza dek beklemez.
    s = _isin(Sahne(_takipci()))
    iz, _ = _kapida_ortulen(s, ortulme_sn=takip.ORTULU_EN_COK_SN - 5.0)
    assert _izin_olaylari(s, iz) == [], s.turler()
    s.bekle(8.0, [_arac(20, 400, 600, 400)])
    assert _izin_olaylari(s, iz) == ["CIKTI"], s.turler()


def test_kapidan_yuruyerek_cikan_ardindan_gelenle_beklemez():
    # Kapıda DURMADAN çıkan aracın yerini hemen ardındaki araç kapatır: o
    # çıkmıştır, karar bugünkü gibi DIKIS_SN sonra verilir.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(3.0, [_arac(900, 150)])
    _yol(s, (900, 150), (60, 600), adim=8)
    iz = s.t.izler[0]
    s.bekle(takip.DIKIS_SN + 0.6, [_arac(20, 400, 600, 400)])
    assert _izin_olaylari(s, iz) == ["CIKTI"], s.turler()
    # Kapıda durmuştu ama sonra otoparka gidip durmadan geri geldi ve çıktı.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(1.0, [_arac(900, 150)])
    son = _yol(s, (900, 150), (60, 600), adim=8)
    s.bekle(3.0, [son])
    iz = s.t.izler[0]
    _yol(s, (60, 600), (900, 150), adim=8)
    _yol(s, (900, 150), (60, 600), adim=8)
    s.bekle(takip.DIKIS_SN + 0.6, [_arac(20, 400, 600, 400)])
    assert _izin_olaylari(s, iz) == ["CIKTI"], s.turler()


def test_kapida_kenardan_uzaklasirken_kaybolan_cikis_sayilmaz():
    # Kapı alanında kayboldu ama KENARA doğru gitmiyordu (otoparka dönüyordu).
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(1.0, [_arac(900, 150)])
    _yol(s, (900, 150), (150, 480), adim=6)
    _yol(s, (150, 480), (260, 420), adim=2)                  # geri, otoparka doğru
    s.bekle(6.0, [])
    assert "CIKTI" not in s.turler(), s.turler()


# 1.4.9 B (sahibin kararı 02.12; 35EK1468 20:18): sol sırada park etmiş araç
# geri çıkıp kırpıntının SOL kenarından (kapı alanının dışından) gitti; izi
# "içeride" bitti, bilet açık kaldı. Çıkış kenarında hareket hâlinde kaybolan
# park/otopark aracı KENARDAN_CIKTI olur (köprü plakasız kart açar).
SOL = ("sol",)


def _soldan_cikan(s: Sahne) -> None:
    """Sol üstte park etmiş araç durur, sonra sola gider ve sol kenara değer."""
    s.kare([_arac(300, 100)]).bekle(3.0, [_arac(300, 100)])
    _yol(s, (300, 100), (0, 100), adim=6)


def test_sol_kenardan_cikan_olasi_cikis():
    s = _isin(Sahne(_takipci(cikis_kenari=SOL)))
    _soldan_cikan(s)
    s.bekle(6.0, [])
    assert s.turler() == ["KENARDAN_CIKTI"], s.turler()
    assert s.t._no == 1, s.t._no


def test_sol_kenardan_cikan_geri_gelirse_dikilir():
    # Sol kenarda 2 sn örtülüp yerinde yeniden görülen araç: aynı iz, olası
    # çıkış yok (durunca eskisi gibi "içeride" denebilir).
    s = _isin(Sahne(_takipci(cikis_kenari=SOL)))
    _soldan_cikan(s)
    s.bekle(2.0, [])
    s.bekle(1.0, [_arac(0, 100)])
    assert "KENARDAN_CIKTI" not in s.turler(), s.turler()
    assert s.t._no == 1, s.t._no


def test_sol_kenarda_duran_arac_olasi_cikis_olmaz():
    # Sol kenara değerek park etmiş, kıpırdamadan kaybolan araç (bulucu bir
    # an görmedi): park belleğine gider, kart yok.
    s = _isin(Sahne(_takipci(cikis_kenari=SOL)))
    s.kare([_arac(0, 100)]).bekle(4.0, [_arac(0, 100)])
    s.bekle(6.0, [])
    assert "KENARDAN_CIKTI" not in s.turler(), s.turler()


def test_sol_kenardan_gelip_ayni_kenardan_giden_olasi_cikis_olmaz():
    # Sol kenarda hareketli doğan, hiç durmadan aynı kenardan giden araç
    # (kenarın dışındaki yoldan geçen, otoparka girmeyen): kart yok.
    s = _isin(Sahne(_takipci(cikis_kenari=SOL)))
    _yol(s, (0, 100), (200, 100), adim=4)
    _yol(s, (200, 100), (0, 100), adim=4)
    s.bekle(6.0, [])
    assert "KENARDAN_CIKTI" not in s.turler(), s.turler()


def test_cikis_kenari_kapaliyken_iceride():
    # CIKIS_KENARI=yok (izcide boş): 1.4.8 gibi "içeride".
    s = _isin(Sahne(_takipci()))
    _soldan_cikan(s)
    s.bekle(6.0, [])
    assert s.turler() == ["ICERIDE"], s.turler()


def test_baska_kenardan_kaybolan_olasi_cikis_olmaz():
    # Çıkış kenarı yalnızca sol: sağ kenarda kaybolan araç eskisi gibi içeride.
    s = _isin(Sahne(_takipci(cikis_kenari=SOL)))
    s.kare([_arac(900, 150)]).bekle(3.0, [_arac(900, 150)])
    _yol(s, (900, 150), (1300, 150), adim=6)
    s.bekle(6.0, [])
    assert "KENARDAN_CIKTI" not in s.turler(), s.turler()


def test_otoparkta_hareketliyken_kaybolan_cikis_sayilmaz():
    # Kapı alanında DEĞİL, otoparkın içinde (ör. kırpmanın kenarından park
    # yerine) giderken kaybolan araç çıkmış sayılmaz.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(1.0, [_arac(900, 150)])
    _yol(s, (900, 150), (1290, 150), adim=6)                  # sağ kenara, kapıdan uzak
    s.bekle(6.0, [])
    assert "CIKTI" not in s.turler(), s.turler()


def test_kapi_sinirinda_dogan_arac_kapida_kaybolunca_cikis_sayilmaz():
    # Kapının hemen dışında (pay içinde) doğan, hiç gerçekten otoparkta
    # görülmeyen araç kapıda kaybolursa çıkmış sayılmaz: nereden geldiği belli değil.
    s = _isin(Sahne(_takipci()))
    # Çapa (560, 468): eğik kenarın ~23 px dışı — tolerans (9 px) dışında,
    # "kapıdan çıktı" payının (36 px) içinde.
    s.kare([_arac(410, 268)])                                  # çapa = kutunun alt ORTASI
    _yol(s, (410, 268), (60, 600), adim=4)
    s.bekle(6.0, [])
    assert "CIKTI" not in s.turler(), s.turler()


def test_park_bellegi_karar_tekrarlanmaz():
    # Girip duran (GİRDİ gönderilmiş) araç uzun süre görünmez olup aynı yerde
    # yeniden doğarsa ikinci kez "girdi" sayılmaz — kararı park belleğinden alır.
    s = _isin(Sahne(_takipci()))
    son = _yol(s, (50, 600), (900, 150), adim=10)
    s.bekle(3.0, [son])
    assert s.turler().count("GIRDI") == 1, s.turler()
    s.bekle(8.0, [])                                           # önünde kamyon durdu
    s.kare([son]).bekle(3.0, [son])                           # yine orada
    _yol(s, (900, 150), (1000, 140), adim=3)                  # biraz kıpırdadı
    s.bekle(3.0, [_arac(1000, 140)])
    assert s.turler().count("GIRDI") == 1, s.turler()


def test_isinmada_kapida_olan_arac_personele():
    # Köprü açıldığında kapı alanında duran araç: dışarıdan mı geldi bilinmez.
    s = Sahne(_takipci())
    a = _arac(60, 560)
    s.kare([a]).kare([a])                                    # ısınma kareleri
    _yol(s, (60, 560), (900, 150), adim=8)
    s.bekle(3.0, [_arac(900, 150)])
    assert "GIRDI" not in s.turler(), s.turler()
    assert s.turler().count("ESKI_GIRDI") == 1, s.turler()


def test_otopark_icinde_hareket_sayilmaz():
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 100)]).bekle(1.0, [_arac(900, 100)])
    son = _yol(s, (900, 100), (1200, 300), adim=8)           # park yeri değiştirdi
    s.bekle(3.0, [son])
    s.bekle(6.0, [])
    assert not ({"GIRDI", "CIKTI", "ESKI_GIRDI", "KAPISIZ"} & set(s.turler())), s.turler()
    assert "ICERIDE" in s.turler(), s.turler()


class _Olcumler(list):
    """okuma.PlakaOlcumleri gibi: liste + olcek + kirpiklar (aynı sırada)."""


def test_ize_yazilan_olcum_kirpiklarini_korur():
    # 1.4.6 L: izci karenin plaka ölçümlerini izlere bölerken her kutunun
    # tam çözünürlük kırpığı ve oranı da o ize gider (plaka kırpığı, teşhis).
    gelen = []
    t = takip.Takipci(EN, BOY, KAPI, yeni_gecis=_Gecis,
                      yaz=lambda g, kirpik, z, gor, olc: gelen.append(olc))
    s = _isin(Sahne(t))
    s.kare([_arac(900, 100)])
    a, b = _arac(900, 100), _arac(200, 100)
    pa = plaka.Kutu(1005, 240, 1095, 264, 0.9)               # a'nın plakası
    pb = plaka.Kutu(305, 240, 395, 264, 0.9)                 # b'nin plakası
    olc = _Olcumler([(pb, None), (pa, None)])
    olc.olcek, olc.kirpiklar = 2.0, ["kirpik-b", "kirpik-a"]
    olc.tam = "tam-kare"                                     # 1.4.8 F6
    s.no += 1
    s.mono += 0.3
    o = takip.Olcum(s.no, s.mono, T0 + dt.timedelta(seconds=s.mono - 100.0),
                    np.zeros((4, 4, 3), np.uint8), np.zeros((120, 160), np.uint8), [a, b], olc)
    t.guncelle(o)
    assert gelen, "plaka ize yazılmadı"
    for liste in gelen:
        assert getattr(liste, "olcek", None) == 2.0, liste
        assert getattr(liste, "tam", None) == "tam-kare", liste          # 1.4.8 F6
        # 1.4.8 F3b: ölçümler düştükleri izin kutusunu taşır (yerinde duran plaka).
        # Yalnızca dört köşe: AracKutu'nun skor / sınıfı Oylama.konum'u
        # çökertiyordu (test_kopru, 30.11).
        assert liste.iz_kutu in (tuple(a[:4]), tuple(b[:4])), getattr(liste, "iz_kutu", None)
        beklenen = {pa: "kirpik-a", pb: "kirpik-b"}
        assert list(liste.kirpiklar) == [beklenen[k] for k, _ in liste], (list(liste), liste.kirpiklar)


def test_giris_bekleyen_iz_bilinir():
    # 1.4.6 E2 (sahibin kararı 25.11): içeride sorusu, kapıdan giren aracın
    # kararı beklenirken ertelenir — izci "giriş bekleyen var mı" der.
    t = _takipci()
    s = _isin(Sahne(t))
    assert not t.giris_bekliyor()
    s.kare([_arac(50, 600)]).kare([_arac(58, 594)])           # kapıda doğdu, kararsız
    assert t.giris_bekliyor()
    assert not t.giris_bekliyor(haric=t.izler[-1]), "soran iz kendini saymaz"
    son = _yol(s, (66, 588), (900, 150), adim=10)            # kapıdan geçti, durmadı
    assert "GIRDI" not in s.turler(), s.turler()
    assert t.giris_bekliyor()
    s.bekle(2.5, [son])
    assert s.turler().count("GIRDI") == 1, s.turler()
    assert not t.giris_bekliyor(), "karar verildi"
    t = _takipci()
    s = _isin(Sahne(t))
    s.kare([_arac(900, 100)]).bekle(1.0, [_arac(900, 100)])
    _yol(s, (900, 100), (1200, 300), adim=8)                 # otopark içinde gezen
    assert not t.giris_bekliyor()


def test_kapida_uzun_bekleyen_uyarisi():
    s = _isin(Sahne(_takipci()))
    son = _yol(s, (50, 600), (120, 520), adim=3)
    s.bekle(65.0, [son], adim=1.0)
    assert s.turler().count("KAPIDA_BEKLIYOR") == 1, s.turler()


def test_kopma_kapidan_cikmis_karar_bekleyen_girdi_sayilir():
    s = _isin(Sahne(_takipci()))
    _yol(s, (50, 600), (900, 150), adim=10)
    olay = s.t.kopma(s.mono)
    assert [o.tur for o in olay] == ["GIRDI"], olay
    s.t.yeniden_baglandi()
    assert not [z for z in s.t.izler if z.durum == "izleniyor"]
    assert s.t.kare_istiyor()                                # ısınma kareleri istenir


# ------------------------------------- 1.4.1: kapıda görülmeyen araç (hızlı) --
# Sahada ~3-4 kare/sn: hızlı araç kapı alanını iki kare ARASINDA geçebilir,
# ya da bulucu onu kapıda (yarısı görünür, bulanık) görmez. 1.4.0 böyle bir
# aracı ilk / son kez otoparkta görür ve "otopark içi hareket" sayardı —
# giriş ya da çıkış SESSİZCE kaybolurdu. 1.4.1: aracın yolu bir kare önce /
# sonra kapı alanından geçiyorsa (hızıyla) kapıdan geldi / kapıdan gitti.

def test_hizli_giris_kapida_hic_gorulmeden():
    s = _isin(Sahne(_takipci()))
    s.kare([])                                               # kapıdaydı, bulucu göremedi
    # İlk görüldüğü yer otoparkın içi: çapa (650, 400), kapının ~136 px dışı.
    # Kare başına (+330, -120) (~1 araç boyu, 0.3 sn'de): bir kare önce çapa
    # (320, 520) — kapının içi.
    s.kare([_arac(500, 200)]).kare([_arac(830, 80)])
    son = _arac(1100, 20)
    s.kare([son]).bekle(2.5, [son])
    assert s.turler().count("GIRDI") == 1, s.turler()
    assert "ICERIDE" not in s.turler(), s.turler()
    o = [o for o in s.olaylar if o.tur == "GIRDI"][0]
    assert o.iz.kapida_gorulmedi, "kayıtta 'kapıda görülmedi' yazmalı"


def test_hizli_giris_iki_kez_gorulup_kaybolan():
    # Kapının 20 px dışında (pay içinde) ilk görülen, bir sonraki karede
    # otoparkın içinde olan ve sonra bir şeyin arkasında kaybolan araç: iki
    # görülme yeter — kapıdan çıkışı doğduğu andır.
    s = _isin(Sahne(_takipci()))
    s.kare([])
    s.kare([_arac(150, 230)])                                # çapa (300, 430)
    s.kare([_arac(450, 130)])                                # çapa (600, 330)
    s.bekle(6.0, [])
    assert s.turler().count("GIRDI") == 1, s.turler()
    # 1.4.3: zamanı DOĞDUĞU an (hız kuralı) — kayıpta son görüldüğü an değil
    # (_kapidan_cikip_kayboldu_mu da GİRDİ derdi, ama son görülmenin anıyla).
    o = [o for o in s.olaylar if o.tur == "GIRDI"][0]
    assert o.zaman == o.iz.dogum_zaman, (o.zaman, o.iz.dogum_zaman)


def test_hizli_giris_frenleyen_arac():
    # Kapıdan hızlı geçip hemen fren yapan araç: ikinci görülmedeki hız
    # kapıdaki hızdan düşük, geri tahmin kapının biraz dışında kalır — kapı
    # payı (aynı "kapıdan çıktı" payı) içinde olduğu için yine giriş.
    s = _isin(Sahne(_takipci()))
    s.kare([])
    s.kare([_arac(500, 200)])                                # çapa (650, 400)
    s.kare([_arac(760, 100)])                                # (+260, -100): yavaşladı
    son = _arac(900, 60)
    s.kare([son]).bekle(2.5, [son])
    assert s.turler().count("GIRDI") == 1, s.turler()


def test_giris_kapidan_bir_kare_cikip_kaybolan():
    # 1.4.3 (test_kopru takip_park_gorunur_disaridan_giris_kapali, 20.11):
    # kapıda doğan araç kapının payı dışında YALNIZCA BİR karede görülüp
    # kayboldu (alanın gri yerine girdi / bir şeyin arkasına). İki kare kuralı
    # (GIRIS_KARE) dolmadığı için iz kararsız bitiyordu: ne bilet ne kart.
    # Son adımı kapıdan uzaklaşıyordu (_kapiya_gitti_mi'nin aynası): GİRDİ.
    # Pay 35.8 px; kapının eğik kenarı x = 520 + (y − 450)·240/350.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(50, 600)])                                 # çapa (200, 799.5): kapıda
    s.kare([_arac(200, 500)])                                # çapa (350, 700): kapıda
    s.kare([_arac(560, 360)])                                # çapa (710, 560): ~94 px dışarıda
    s.bekle(6.0, [])
    assert s.turler().count("GIRDI") == 1, s.turler()
    assert "ICERIDE" not in s.turler(), s.turler()


def test_giris_disari_cikip_kapiya_donerken_kaybolan_girmedi():
    # Kapıdan bir kare çıkıp kapıya DÖNERKEN (son adım kapıya doğru) kapının
    # hemen dibinde (pay içinde, tolerans dışında) kaybolan araç girdi sayılmaz.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(50, 600)])                                 # çapa (200, 799.5): kapıda
    s.kare([_arac(200, 500)])                                # çapa (350, 700): kapıda
    s.kare([_arac(560, 360)])                                # çapa (710, 560): ~94 px dışarıda
    s.kare([_arac(497, 400)])                                # çapa (647, 600): ~20 px dışarıda
    assert len(s.t.izler) == 1, s.t.izler                    # tek iz: dört kare aynı araç
    s.bekle(6.0, [])
    assert "GIRDI" not in s.turler(), s.turler()


def test_kapida_duran_aracin_kutusu_bir_kez_titreyip_kaybolan_girmedi():
    # Kapının kenarında DURAN aracın kutusu bir karede payın dışına titredi,
    # sonra yine yerinde durdu ve kayboldu: son adımı yok denecek kadar kısa.
    s = _isin(Sahne(_takipci()))
    yer = _arac(450, 400)                                    # çapa (600, 600): kapıda
    s.bekle(3.0, [yer])
    s.kare([_arac(520, 400)])                                # çapa (670, 600): ~39 px dışarıda
    s.bekle(3.0, [yer])
    s.bekle(6.0, [])
    assert "GIRDI" not in s.turler(), s.turler()


def test_hizli_cikis_kapida_hic_gorulmeden():
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(3.0, [_arac(900, 150)])   # park etmiş
    s.kare([_arac(750, 200)])                                # çapa (900, 400)
    s.kare([_arac(500, 250)])                                # çapa (650, 450): kapının ~107 px dışı
    son_gorulme = s.mono
    s.bekle(6.0, [])                                         # bir kare sonra kapıdaydı: gitti
    assert s.turler().count("CIKTI") == 1, s.turler()
    assert "ICERIDE" not in s.turler(), s.turler()
    o = [o for o in s.olaylar if o.tur == "CIKTI"][0]
    assert o.iz.kapida_gorulmedi
    assert abs((o.zaman - T0).total_seconds() - (son_gorulme - 100.0)) < 1e-6, o.zaman


def test_hizli_otopark_ici_sayilmaz():
    # Kapıdan uzakta doğup hızla kapıdan UZAKLAŞAN, kapıdan uzakta hızla
    # giderken kaybolan araç: ne giriş ne çıkış.
    s = _isin(Sahne(_takipci()))
    _yol(s, (800, 100), (1300, 100), adim=2)
    s.bekle(6.0, [])
    s.kare([_arac(900, 100)]).bekle(2.5, [_arac(900, 100)])
    _yol(s, (900, 100), (1300, 100), adim=2)
    s.bekle(6.0, [])
    assert not ({"GIRDI", "CIKTI"} & set(s.turler())), s.turler()


def test_kapi_yaninda_agir_kalkan_giris_sayilmaz():
    # Kapının hemen dışında (41 px) ilk görülen, kare başına 22 px ağır ağır
    # uzaklaşan araç: yolu kapıya ancak "payla" değer — hızlı geçiş değil
    # (kapının dibinde park etmiş, bulucunun o ana dek görmediği araç olabilir).
    s = _isin(Sahne(_takipci()))
    for i in range(6):
        s.kare([_arac(420 + 20 * i, 250 - 10 * i)])
    son = _arac(520, 200)
    s.kare([son]).bekle(2.5, [son])
    assert "GIRDI" not in s.turler(), s.turler()


def test_kapida_kalkan_park_arac_girdi_sayilmaz():
    # Kapı dışında DURARAK doğan araç (ilk iki görülmesi yerinde), sonra hızla
    # otoparka gider: hız kuralı yalnızca ilk iki görülmeye bakar.
    s = _isin(Sahne(_takipci()))
    a = _arac(500, 200)                                      # çapa (650, 400)
    s.kare([a]).kare([a])
    s.kare([_arac(780, 100)])                                # kare başına ~300 px: aynı iz
    son = _arac(1060, 20)
    s.kare([son]).bekle(2.5, [son])
    assert s.t._no == 1, s.t._no
    assert "GIRDI" not in s.turler(), s.turler()


def test_kapiya_giderken_otoparkta_kaybolan_cikis_sayilmaz():
    # Kapıya doğru hızla giderken otoparkın ortasında (kapıya bir kare yol
    # kala değil) bir şeyin arkasında kalan araç: çıkmış sayılmaz.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(1200, 100)]).bekle(3.0, [_arac(1200, 100)])
    s.kare([_arac(1000, 100)]).kare([_arac(800, 100)])       # çapa (950, 300)
    s.bekle(6.0, [])
    assert "CIKTI" not in s.turler(), s.turler()


def test_hizli_kapiya_gidip_otoparkta_duran_cikis_sayilmaz():
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(1.0, [_arac(900, 150)])
    s.kare([_arac(750, 200)])
    son = _arac(500, 250)                                    # kapının ~107 px dışında durdu
    s.kare([son]).bekle(3.0, [son])
    s.bekle(8.0, [])                                         # önünden biri geçti, uzun süre
    assert "CIKTI" not in s.turler(), s.turler()


# --------------------------------- 1.4.1: yalnızca TEK karede görülen araç ---
# Sahip (2026-11-09): "kırpmada görüldüyse yine gönderilmeli". Tek karede
# görülen aracın hızı yok, nereden geldiği bilinmez — 1.4.1'in ilk hâli onu
# sessizce düşürüyordu. Kapı alanında ya da bir kare yol yakınında ve GERÇEKTEN
# hareketli (pikselleri değişmiş) ise personele (Çözülmemiş kayıt). Otoparkın
# derinindeki tek kare (bulucunun bir an gördüğü park etmiş araç) gönderilmez.

def test_tek_karede_kapida_gorulen_hareketli_arac_personele():
    for kutu in ((500, 200), (100, 520)):                    # kapının 136 px dışı / içi
        s = _isin(Sahne(_takipci()))
        s.kare([])
        s.kare([_arac(*kutu)])
        s.bekle(6.0, [])
        assert s.turler() == ["TEK_KARE"], (kutu, s.turler())


def test_tek_karede_otoparkta_gorulen_sayilmaz():
    s = _isin(Sahne(_takipci()))
    s.kare([])
    s.kare([_arac(1200, 100)])                               # kapıdan uzak
    s.bekle(6.0, [])
    assert "TEK_KARE" not in s.turler(), s.turler()


def test_tek_karede_kipirdamayan_park_araci_sayilmaz():
    # Kapının yanında park etmiş araç: bulucu onu yalnızca bir kare gördü,
    # pikselleri hiç değişmedi — gelen giden araç değil.
    s = _isin(Sahne(_takipci()))
    a = _arac(500, 200)
    for _ in range(4):
        s.kare([], cizim=[a])
    s.kare([a], cizim=[a])
    for _ in range(20):
        s.kare([], cizim=[a])
    assert "TEK_KARE" not in s.turler(), s.turler()


def _olaylar(s):
    return [(o.tur, o.iz.kaynak) for o in s.olaylar]


def test_tek_kare_plaka_izinde_yok_giren_araca_ikinci_kart_olmaz():
    # İnceleme (2026-11-09, ikinci tur): araç kapıdan girerken ilk karede
    # yalnızca ön plakası görüldü (gövde henüz yarısı görünmedi), sonra gövde
    # izlendi, plaka bir daha o yakında okunmadı. Plaka izcisinin tek karelik
    # izi TEK_KARE verip aracın GİRDİ'sinin yanına ikinci (personel) kart
    # açıyordu. Tek kare kuralı yalnızca ARAÇ izinde.
    s = _isin(Sahne(_takipci()))
    s.kare([])
    yol = [(0, 600), (120, 520), (240, 440), (360, 360), (480, 300), (600, 260), (700, 240),
           (760, 230)]
    a0 = _arac(*yol[0])
    s.kare([], [plaka.Kutu(a0.x1 + 105, a0.y1 + 140, a0.x1 + 195, a0.y1 + 164, 0.9)], cizim=[a0])
    for x, y in yol[1:]:
        a = _arac(x, y)
        s.kare([a], [], cizim=[a])
    s.bekle(10.0, [a])
    assert _olaylar(s) == [("GIRDI", "arac")], _olaylar(s)


def test_tek_kare_devralinan_karari_tekrarlamaz():
    # İnceleme: koyu araç plakasıyla girdi, plaka izi GİRDİ verdi; lambanın
    # altında gövdesi BİR kez görüldü (araç izi devraldı), sonra yine karanlık
    # ve plaka okunmadı. Devralınan karar varken tek kare ikinci kart açmamalı.
    s = _isin(Sahne(_takipci()))
    s.kare([])
    yol = [(0, 600), (120, 520), (240, 440), (360, 360), (480, 300), (600, 260), (700, 240)]
    for x, y in yol:
        s.kare([], [_pk(x, y)], cizim=[_arac(x, y)])
    x, y = yol[-1]
    for _ in range(10):
        s.kare([], [_pk(x, y)], cizim=[_arac(x, y)])
    a = _arac(x, y)
    s.kare([a], [_pk(x, y)], cizim=[a], doku={0: 120})
    for _ in range(25):
        s.kare([], [], cizim=[a], doku={0: 120})
    assert _olaylar(s) == [("GIRDI", "plaka")], _olaylar(s)


def test_tek_kare_onunden_gecilen_park_araci_sayilmaz():
    # İnceleme: kapının yanında park etmiş (izlenmeyen) araç; önünden geçen
    # aracın karesinde bulucu onu bir an gördü — pikselleri GEÇEN araç yüzünden
    # değişti. Aynı karede başka bir aracın kutusuyla örtüşen doğum "hareketli"
    # sayılmaz.
    s = _isin(Sahne(_takipci()))
    park = _arac(560, 250)
    for _ in range(4):
        s.kare([], cizim=[park], doku={0: 40})
    for i, x in enumerate([900, 800, 700, 620, 540, 460]):
        p = _arac(x, 300)
        s.kare([p] + ([park] if i == 3 else []), cizim=[park, p], doku={0: 40, 1: 120})
    for _ in range(25):
        s.kare([], cizim=[park], doku={0: 40})
    assert "TEK_KARE" not in s.turler(), _olaylar(s)


def test_tek_kare_yeniden_baglanmada_eski_goruntuyle_karsilastirmaz():
    # İnceleme: kamera koptu, 5 dk sonra geri geldi; ilk kare kopmadan önceki
    # (eski, belki başka ışıktaki) gri görüntüyle karşılaştırılıyordu — orada
    # duran her araç "hareketli" sayılıyordu.
    s = _isin(Sahne(_takipci()))
    for _ in range(3):
        s.kare([])
    s.t.kopma(s.mono)
    s.t.yeniden_baglandi()
    s.mono += 300
    park = _arac(560, 250)
    s.kare([park], cizim=[park], doku={0: 40})
    for _ in range(25):
        s.kare([], cizim=[park], doku={0: 40})
    assert "TEK_KARE" not in s.turler(), _olaylar(s)


def test_tek_karede_kapisiz_kipte_degismez():
    s = _isin(Sahne(_takipci(kapi=None)))
    s.kare([])
    s.kare([_arac(500, 200)])
    s.bekle(6.0, [])
    assert s.turler() == [], s.turler()


# -------------------------- 1.4.1: karanlıkta gövde görünmez, plaka görünür --
# Gece koyu araç: bulucu gövdeyi görmez, plaka okunur (plaka izi). Gövde bir
# lambanın altında görünür olunca iz araca GEÇMELİ (1.4.0: plaka izi silinir,
# araç izi otoparkta yeni doğar → giriş kaybolurdu); gövde kapıya yaklaşırken
# karanlığa girerse plaka aracı yaşatmalı (1.4.0: araç otoparkta kaybolur →
# çıkış kaybolurdu).

def _pk(x, y):
    """`_arac(x, y)` aracının plakası (kutunun alt orta kısmı)."""
    return plaka.Kutu(x + 105, y + 140, x + 195, y + 164, 0.9)


def test_karanlik_arac_plakayla_girip_isikta_gorunur():
    s = _isin(Sahne(_takipci()))
    for i in range(11):
        x, y = 50 + 85 * i, 600 - 45 * i
        s.kare([_arac(x, y)] if i >= 6 else [], [_pk(x, y)])   # gövde i=6'dan sonra görünür
    for _ in range(10):
        s.kare([_arac(900, 150)], [_pk(900, 150)])
    s.bekle(6.0, [_arac(900, 150)])
    assert s.turler().count("GIRDI") == 1, s.turler()
    assert "ICERIDE" not in s.turler(), s.turler()
    o = [o for o in s.olaylar if o.tur == "GIRDI"][0]
    assert o.iz.kaynak == "arac", o.iz
    # Plaka izinin kapıdaki 6 okuması da aracın oylamasında (araç kendisi 15).
    assert len(o.iz.gecis.yazilan) == 21, len(o.iz.gecis.yazilan)


def test_isikta_gorunen_arac_karanlikta_plakayla_cikar():
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)], [_pk(900, 150)]).bekle(1.0, [_arac(900, 150)])
    iz = s.t.izler[0]
    # Gövde kapıdan UZAKTA (i=3'ten sonra) karanlığa girer: hız kuralı bir
    # adım ileriye bakar, kapıya yetişmez — çıkışı yalnızca plaka verebilir.
    for i in range(11):
        x, y = 900 - 84 * i, 150 + 45 * i
        s.kare([_arac(x, y)] if i < 3 else [], [_pk(x, y)])
    s.bekle(6.0, [])
    assert s.turler().count("CIKTI") == 1, s.turler()
    assert [o.iz for o in s.olaylar if o.tur == "CIKTI"] == [iz], s.olaylar
    assert not iz.kapida_gorulmedi, "çıkış plakayla izlenerek, kapıda verilmeli"
    assert "ICERIDE" not in s.turler(), s.turler()


def test_karanlikta_park_aracin_izini_gecen_plaka_alamaz():
    # Park etmiş (duran) A bir an görünmez (önünden koyu B geçiyor); B'nin
    # plakası A'nın kutusundan geçip kapıya gider. A'nın izi plakayla
    # SÜRÜKLENMEMELİ: yoksa A kapıdan "çıktı" sayılır, biletini kapatırdı.
    s = _isin(Sahne(_takipci()))
    a = _arac(900, 150)
    for _ in range(12):
        s.kare([a], [_pk(900, 150)])
    iz_a = s.t.izler[0]
    assert iz_a.duruyor
    for i in range(1, 11):
        x, y = 900 - 84 * i, 150 + 45 * i
        s.kare([] if i <= 3 else [a], [_pk(x, y)])
    s.bekle(6.0, [a])
    assert iz_a not in [o.iz for o in s.olaylar if o.tur == "CIKTI"], s.olaylar
    assert iz_a.kutu[:2] == (900, 150), iz_a.kutu


def test_karanlikta_yavas_gecen_plaka_park_araci_suruklemez():
    # Bağımsız inceleme (2026-11-09) buldu: koyu B park etmiş A'nın önünden
    # AĞIR geçerken (kare başına 50 px) ilk adım "yerinde" sayılıyor, A artık
    # "durmuyor", sonra B'nin plakası A'nın izini kapıya kadar sürüklüyordu →
    # A'nın biletini kapatan çıkış. Son GÖVDE görülmesinde duran araç plakayla
    # hiç ilerlemez. 1.4.5 C: iki eşlemede de (BYTE_ESLES açıkken ByteTrack
    # turları da korur; kapalıyken yalnızca bu kilit).
    for byte_esles, adim in ((True, 50), (True, 30), (False, 50), (False, 30)):
        s = _isin(Sahne(_takipci(byte_esles=byte_esles)))
        a = _arac(900, 150)
        for _ in range(12):
            s.kare([a], [_pk(900, 150)])
        iz_a = s.t.izler[0]
        assert iz_a.duruyor
        for i in range(1, int(900 / adim) + 1):
            s.kare([], [_pk(900 - adim * i, 150 + adim * 0.54 * i)])   # A hep B'nin arkasında
        s.bekle(6.0, [a])
        assert iz_a not in [o.iz for o in s.olaylar if o.tur == "CIKTI"], (byte_esles, adim,
                                                                          s.olaylar)
        assert iz_a.kutu[:2] == (900, 150), (byte_esles, adim, iz_a.kutu)


def test_cikan_arac_giren_karanlik_aracin_plaka_izini_devralmaz():
    # İnceleme: çıkan A (gövdesi görünür, plakası ilk kez kapıya yakın okundu)
    # yakındaki giren koyu B'nin plaka izini devralıyor, "kapıdan doğmuş"
    # oluyor, kapıda kaybolunca U dönüşü sayılıyordu — A'nın çıkışı kayboluyordu.
    s = _isin(Sahne(_takipci()))
    for i in range(4):
        s.kare([], [_pk(60 + 10 * i, 560 - 5 * i)])
    for i in range(10):
        ax, ay = 700 - 80 * i, 250 + 40 * i
        pl = [_pk(100 + 10 * i, 540 - 5 * i)] + ([_pk(ax, ay)] if i >= 4 else [])
        s.kare([_arac(ax, ay)], pl)
    s.bekle(6.0, [])
    cikan = [o.iz for o in s.olaylar if o.tur == "CIKTI"]
    assert len(cikan) == 1 and cikan[0].kaynak == "arac", s.olaylar


def test_yeni_gorunen_arac_kutusu_disindaki_plaka_izini_devralmaz():
    # Giren koyu B kapıda (plaka izi kapıda doğdu); çıkan A'nın gövdesi
    # kapının yakınında İLK KEZ görünür, plakası okunur. B'nin plaka izi
    # yakın (~270 px) ama A'nın kutusunda değil: A onu DEVRALMAMALI — yoksa
    # "kapıdan doğmuş" olur, kapıda kaybolunca çıkışı kaybolurdu.
    s = _isin(Sahne(_takipci()))
    for i in range(4):
        s.kare([], [_pk(410 + 3 * i, 488 - 2 * i)])
    yol = [(480, 230), (480, 230), (330, 280), (180, 330), (30, 380), (-120, 430)]
    for j, (ax, ay) in enumerate(yol, start=4):
        s.kare([_arac(ax, ay)], [_pk(ax, ay), _pk(410 + 3 * j, 488 - 2 * j)])
    s.bekle(6.0, [])
    cikan = [o.iz for o in s.olaylar if o.tur == "CIKTI"]
    assert len(cikan) == 1 and cikan[0].kaynak == "arac", s.olaylar


def test_bosta_bekleme_sonrasi_hiz_kurali_fazla_geriye_bakmaz():
    # İnceleme: sahne boşken köprü 2 sn'de bir ölçer; ondan sonra doğan aracın
    # adımı 0.3 sn'de ölçüldüğü hâlde 1 sn geriye (3 adım) bakılıyordu —
    # kapının 128 px dışında park etmiş, bulucunun görmediği, ağır kalkan araç
    # "girdi" sayılıyordu. Geriye en çok 1.5 adım bakılır.
    s = _isin(Sahne(_takipci()))
    s.kare([], dt_sn=2.0)
    for i in range(8):
        s.kare([_arac(560 + 30 * i, 300 - 30 * i)], dt_sn=2.0 if i == 0 else 0.3)
    s.bekle(3.0, [_arac(770, 90)])
    assert "GIRDI" not in s.turler(), s.turler()


def test_otoparkta_plakasi_izlenen_arac_isikta_kalkinca_girdi_sayilmaz():
    # Koyu, park etmiş aracın plakası otoparkta (kapının 136 px dışında)
    # izleniyor; araç kalkınca gövdesi görünür oldu ve hızla kapıdan uzaklaştı.
    # Devraldığı plaka izi otoparkta doğmuştu: zaten içerideydi — hız kuralı
    # onu kapıdan gelmiş saymamalı.
    s = _isin(Sahne(_takipci()))
    for _ in range(5):
        s.kare([], [_pk(500, 200)])
    for x, y in ((500, 200), (830, 80), (1100, 20)):
        s.kare([_arac(x, y)], [_pk(x, y)])
    s.bekle(3.0, [_arac(1100, 20)])
    assert "GIRDI" not in s.turler(), s.turler()


def test_plaka_izinde_birlestirme_kapali():
    # Bağımsız inceleme (2026-11-09, B2): plaka izinin kutusu küçük — gürültüyle
    # 4 px oynayan DURAN bir plaka "yeni görünüm" sayılabilir; çok karede
    # birleştirme bağımsız bakış ister. Plaka izinde birleştirme kapalı; araç
    # izinde açık (araç izi plaka izini devralırsa onun kapalı oylamasını alır).
    class _Oy:
        birlesik = True

    def yeni():
        g = _Gecis()
        g.oylama = _Oy()
        return g

    t = takip.Takipci(EN, BOY, KAPI, yeni_gecis=yeni, yaz=_yaz)
    s = _isin(Sahne(t))
    s.kare([], [_pk(900, 150)])
    s.kare([_arac(300, 100)], [])
    assert t._plakaci.izler[0].gecis.oylama.birlesik is False
    assert t.izler[0].gecis.oylama.birlesik is True


def test_kapida_bekleyen_karanlik_arac_isiga_girince_girdi_sayilmaz():
    # Plaka izi kapıdan hiç çıkmadı (koyu araç kapıda bekledi), sonra gövdesi
    # kapıda görünür oldu ve geri gitti: giriş yok.
    s = _isin(Sahne(_takipci()))
    for _ in range(4):
        s.kare([], [_pk(100, 520)])
    for i in range(4):
        s.kare([_arac(100 - 20 * i, 520 + 20 * i)], [_pk(100 - 20 * i, 520 + 20 * i)])
    s.bekle(6.0, [])
    assert "GIRDI" not in s.turler(), s.turler()


# -------------------------------------------------------------- kapı yoksa ---

def test_kapisiz_durunca_bir_kez_sonra_giderken_bir_kez():
    s = _isin(Sahne(_takipci(kapi=None)))
    son = _yol(s, (50, 600), (900, 150), adim=10)
    s.bekle(3.0, [son])
    assert s.turler().count("KAPISIZ") == 1, s.turler()
    s.bekle(5.0, [son])
    assert s.turler().count("KAPISIZ") == 1, s.turler()
    _yol(s, (900, 150), (50, 600), adim=8)
    s.bekle(6.0, [])
    assert s.turler().count("KAPISIZ") == 2, s.turler()


def test_kapisiz_kipirdama_ve_hic_kiprdamayan_sayilmaz():
    s = Sahne(_takipci(kapi=None))
    a = _arac(900, 150)
    s.kare([a]).kare([a])
    for i in range(20):
        s.kare([_arac(900 + (i % 3) * 10, 150)])            # yerinde kıpırdıyor (< %30 köşegen)
    s.bekle(3.0, [a])
    assert "KAPISIZ" not in s.turler(), s.turler()


# ------------------------------------------------------------ plaka ataması --

def test_plaka_alttaki_en_kucuk_araca_yazilir():
    s = _isin(Sahne(_takipci(kapi=None)))
    buyuk, kucuk = A(100, 100, 900, 700, 0.9), A(600, 120, 800, 260, 0.7)
    p = plaka.Kutu(660, 220, 740, 245, 0.9)                  # küçük aracın altında
    s.kare([buyuk, kucuk], [p])
    izk = min(s.t.izler, key=lambda z: (z.kutu.x2 - z.kutu.x1))
    izb = max(s.t.izler, key=lambda z: (z.kutu.x2 - z.kutu.x1))
    assert izk.gecis.yazilan and not izb.gecis.yazilan, (izk.gecis.yazilan, izb.gecis.yazilan)


def test_plaka_iki_esit_araca_belirsizse_kimseye_yazilmaz():
    s = _isin(Sahne(_takipci(kapi=None)))
    a, b = A(100, 100, 500, 400, 0.9), A(130, 110, 520, 420, 0.4)   # neredeyse aynı boy
    # Kopya korumasına takılmasınlar: ikinci kutu AYRI bir araç olsun diye kaydırılmış.
    b = A(350, 150, 760, 460, 0.8)
    p = plaka.Kutu(380, 330, 460, 350, 0.9)                  # ikisinin de alt kısmında
    s.kare([a, b], [p])
    assert all(not z.gecis.yazilan for z in s.t.izler), [z.gecis.yazilan for z in s.t.izler]
    assert s.t.belirsiz_plaka == 1, s.t.belirsiz_plaka


def test_plaka_genis_payla_ve_sahipsiz_plaka_izi():
    s = _isin(Sahne(_takipci(kapi=None)))
    a = A(100, 100, 500, 400, 0.9)
    s.kare([a], [plaka.Kutu(300, 410, 380, 430, 0.9)])       # kutunun hemen altı (+%25)
    assert s.t.izler[0].gecis.yazilan, "geniş payla araca yazılmalı"
    # Bulucunun görmediği araç: plaka kendi izinde (ticari ANPR gibi).
    s = _isin(Sahne(_takipci()))
    for i in range(9):
        x, y = 100 + i * 90, 700 - i * 60
        s.kare([], [plaka.Kutu(x, y, x + 90, y + 25, 0.9)])
    s.bekle(6.0, [])
    assert s.turler().count("GIRDI") == 1, s.turler()
    o = [o for o in s.olaylar if o.tur == "GIRDI"][0]
    assert o.iz.kaynak == "plaka" and o.iz.gecis.yazilan, o


def test_araca_ait_plaka_izi_duser():
    # Plaka önce sahipsizdi; araç bulunduğunda plaka izi bırakılır (çift karar yok).
    # Plaka izi kapıdan çıkmış (karar bekliyor) olsun: bırakılmasaydı bu iz de
    # "girdi" derdi (aynı araç iki kez).
    s = _isin(Sahne(_takipci()))
    for i in range(7):
        x, y = 100 + i * 90, 700 - i * 60
        s.kare([], [plaka.Kutu(x, y, x + 90, y + 25, 0.9)])
    assert any(z.gecti_mono is not None for z in s.t._plakaci.izler), s.t._plakaci.izler
    for i in range(7, 12):
        x, y = 100 + i * 90, 700 - i * 60
        s.kare([A(x - 100, y - 160, x + 190, y + 40, 0.8)], [plaka.Kutu(x, y, x + 90, y + 25, 0.9)])
    s.bekle(6.0, [])
    assert not [o for o in s.olaylar if o.iz.kaynak == "plaka"], s.olaylar
    # 1.4.1: plaka izinin "kapıdan çıktı" bilgisi araca geçer — giriş kaybolmaz.
    assert s.turler().count("GIRDI") == 1, s.turler()


# --------------------------------------------------------- kare isteği ------

def test_kare_istegi():
    t = _takipci()
    assert t.kare_istiyor(), "ısınma kareleri istenir"
    s = _isin(Sahne(t))
    assert not t.kare_istiyor(), "boş sahne: istek yok"
    s.kare([_arac(900, 100)])
    assert t.kare_istiyor(), "yeni iz: istek var"
    s.bekle(3.0, [_arac(900, 100)])
    assert not t.kare_istiyor(), "duran araç: istek yok"


def test_degisti_aracin_ya_da_kapinin_bolgesine_bakar():
    # Köprü model karesini yalnızca TÜM kareden ölçülen kıpırtıyla isteseydi
    # yavaş kalkan park etmiş araç (kareler arası fark küçük) hiç görülmez,
    # kapıya gidip kaybolurdu — çıkışı kaçardı (test_kopru takip_ortulme).
    # Araç ya da kapı bölgesi son ölçülen kareden beri değiştiyse kare istenir.
    t = _takipci()
    s = _isin(Sahne(t))
    s.kare([_arac(900, 100)]).bekle(3.0, [_arac(900, 100)])
    assert not t.kare_istiyor()
    ayni = s.t.son_gri.copy()
    assert not t.degisti(ayni), "hiçbir şey değişmedi"
    kaydi = ayni.copy()
    kaydi[15:45, 92:120] = 255 - kaydi[15:45, 92:120]          # aracın bölgesi değişti
    assert t.degisti(kaydi), "duran aracın pikselleri değişti"
    kapi = ayni.copy()
    kapi[100:118, 5:30] = 200                                   # kapı alanında bir şey belirdi
    assert t.degisti(kapi), "kapı alanı değişti"
    uzak = ayni.copy()
    uzak[2:6, 150:156] = 255                                    # alakasız küçük köşe
    assert not t.degisti(uzak)


# ------------------------------ 1.4.2 (A2): hiçbir iz sessizce bitmez ---------
# Sahada 11.11: 07:38, 19:15, 19:39, 12:10, 12:38 çıkan araçlar ne bilet ne
# kayıt satırı bıraktı. Hızlı ya da koyu araç ilk kez kapı alanında (ya da
# kapının "pay"ı içinde) bulundu ve kenardan çıktı: hiç otoparkta görülmediği
# için ÇIKTI sayılmadı, _son_karar sessizce döndü. 1.4.2: kapıda kaybolan,
# hareketli, kararsız araç izi personele (yönü bilinmez — KAPIDA_KAYBOLDU);
# kararsız biten her başka araç izi bir kayıt notu (kararsiz_al).

def _yerler(s):
    return [yer for _, yer in s.t.kararsiz_al()]


def test_kapida_dogup_kapida_kaybolan_arac_personele():
    s = _isin(Sahne(_takipci()))
    s.kare([])
    _yol(s, (150, 480), (60, 600), adim=3)                   # çapa (300, 680) → kenar
    s.bekle(6.0, [])
    assert s.turler() == ["KAPIDA_KAYBOLDU"], s.turler()
    assert s.olaylar[0].iz.kaynak == "arac"
    assert _yerler(s) == [], "personele giden iz ayrıca kararsız yazılmaz"


def test_kapida_donen_arac_isaretlenir():
    # 1.4.6 J (sahibin kararı 25.11): 23–24.11 11:14, 16:48, 05:16 (polis
    # aracı): araç kenardan kapı alanına girip AYNI kenardan geri çıktı —
    # çizgiyi hiç geçmedi. KAPIDA_KAYBOLDU olayı kalır, iz `kenarda_dondu`
    # işaretlenir (köprü plakasızsa kart açmaz).
    s = _isin(Sahne(_takipci()))
    s.kare([])
    _yol(s, (0, 500), (150, 520), adim=4)                    # sol kenardan girer
    _yol(s, (150, 520), (0, 540), adim=4)                    # sol kenara döner
    s.bekle(6.0, [])
    assert s.turler() == ["KAPIDA_KAYBOLDU"], s.turler()
    assert s.olaylar[0].iz.kenarda_dondu is True
    # Sol kenardan doğup ALT kenardan kaybolan: dönmedi (yönü bilinmez, kart).
    s = _isin(Sahne(_takipci()))
    s.kare([])
    _yol(s, (0, 500), (200, 600), adim=6)                    # kutu alt kenara değer
    s.bekle(6.0, [])
    assert s.turler() == ["KAPIDA_KAYBOLDU"], s.turler()
    assert s.olaylar[0].iz.kenarda_dondu is False
    # Kenara değmeden doğan (kapının içinde bulunan) araç: işaret yok.
    s = _isin(Sahne(_takipci()))
    s.kare([])
    _yol(s, (150, 480), (60, 600), adim=3)
    s.bekle(6.0, [])
    assert s.turler() == ["KAPIDA_KAYBOLDU"], s.turler()
    assert s.olaylar[0].iz.kenarda_dondu is False
    # Kenarda tek görünümlük şerit (çıkan aracın kuyruğu, takip_kenar_kuyrugu):
    # içeri girip dönmedi — işaret yok; onu TEK_KARAR / IZ_ONAY tartar.
    s = _isin(Sahne(_takipci()))
    s.kare([])
    _yol(s, (150, BOY - 40), (150, BOY - 40), adim=2, w=260, h=40)
    s.bekle(6.0, [])
    assert s.olaylar and s.olaylar[0].iz.gorunum_no <= 1, \
        [(o.tur, o.iz.gorunum_no) for o in s.olaylar]
    assert s.olaylar[0].iz.kenarda_dondu is False


def _kirpik_yol(s, bas, son, adim=10, w=500, h=250):
    """_yol gibi, ama bulucunun gördüğü gibi: resmin solunda kalan kısım kutuda yok."""
    for i in range(adim + 1):
        x = bas[0] + (son[0] - bas[0]) * i / adim
        y = bas[1] + (son[1] - bas[1]) * i / adim
        if x + w > 20:
            s.kare([A(max(0.0, x), y, x + w, y + h, 0.8)])


def _girip_donen(donus=(160, 420), bas=(-420, 520), **ek):
    s = _isin(Sahne(_takipci(**{"cikis_kenari": ("sol",), **ek})))
    s.kare([])
    _kirpik_yol(s, bas, donus)
    _kirpik_yol(s, donus, donus, adim=2)
    _kirpik_yol(s, donus, (-520, 520))
    s.bekle(6.0, [])
    return s


def test_girip_hemen_cikan_arac_isaretlenir():
    # 1.4.11 (24.12 19:57): sokaktan bütünüyle içeri girdi, 5 sn
    # sonra aynı kenardan çıktı; çizgiyi geçmedi. Yönsüz gitti, sunucu bilet
    # açtı ve açık kaldı. Girdiği ve çıktığı biliniyor.
    s = _girip_donen()
    assert s.turler() == ["KAPIDA_KAYBOLDU"], s.turler()
    iz, o = s.olaylar[0].iz, s.olaylar[0]
    assert iz.girip_cikti_zaman == iz.dogum_zaman < o.zaman
    # Çizgiyi de geçti (25.12 10:25; 22 sn içeride): GERI_DONDU da işaretli.
    s = _girip_donen(donus=(500, 100))
    assert s.turler() == ["GERI_DONDU"], s.turler()
    assert s.olaylar[0].iz.girip_cikti_zaman is not None


def test_kenardaki_yere_park_edenin_girisi_dogdugu_andir():
    # 1.4.11 (18.12 16:43): sokaktan girip kenara bitişik ilk yere
    # park etti; kutusu kenardan ancak dört dakika sonra, çıkarken ayrıldı.
    # Girişi o an değil, kenarda belirdiği andır (ücret o saatten işler).
    def park():
        s = _kenar_saha()
        s.kare([])
        for i in range(13):
            s.kare([A(0, 315 - 21 * i, 24 + 32 * i, 470 - 2 * i, 0.8)], dt_sn=0.2)
        s.bekle(120.0, [A(0, 47, 460, 433, 0.9)])
        assert s.turler() in ([], ["ICERIDE"]) and len(s.t.izler) == 1, (s.turler(), s.t.izler)
        return s, s.t.izler[0]
    s, iz = park()
    n = len(s.olaylar)
    for k in ((120, 13, 640, 375), (240, 13, 800, 375), (330, 13, 900, 375), (330, 13, 900, 380)):
        s.kare([A(*k, 0.9)])
    # Geri dönüp aynı kenardan çıktı.
    for k in ((240, 40, 800, 480), (130, 90, 700, 580), (20, 160, 600, 680), (0, 230, 420, 750),
              (0, 300, 250, 780), (0, 400, 110, 790)):
        s.kare([A(*k, 0.9)])
    s.bekle(6.0, [])
    assert [(o.tur, o.iz is iz) for o in s.olaylar[n:]] == [("GERI_DONDU", True)], s.turler()
    assert iz.girip_cikti_zaman == iz.dogum_zaman, (iz.girip_cikti_zaman, iz.dogum_zaman)
    # İçeri yürüdü: GİRDİ'nin saati de o an (24.12 10:13 geçişin kuralı).
    s, iz = park()
    for x in (120, 240, 360, 480, 600, 700, 700):
        s.kare([A(x, 13, x + 560, 375, 0.9)])
    s.bekle(12.0, [A(700, 13, 1260, 375, 0.9)])
    o = [o for o in s.olaylar if o.tur == "GIRDI"]
    assert len(o) == 1 and o[0].iz is iz and o[0].zaman == iz.dogum_zaman, s.olaylar


def test_kamyon_park_aracinin_onune_girip_cikinca_kimlik_degismez():
    # 1.4.11 (22.12 16:11): kamyon kapıda park aracının önüne girip
    # çıktı; bulucu bir karede birini, sonrakinde ötekini gördü. Kamyonun izi
    # park aracına geçti: "araç girdi" — açık bileti kapanırdı.
    # Kutular o anın kaydından (0.2 sn arayla).
    s = _kenar_saha(byte_esles=True)
    P = (0, 1, 380, 261, 0.93)
    s.bekle(10.0, [A(*P)])
    park = s.t.izler[0]
    for kutular in (
            [P, (1, 146, 191, 627, 0.5)], [P, (0, 118, 200, 625, 0.83)], [P, (0, 111, 207, 625, 0.36)],
            [P, (0, 109, 210, 625, 0.31)], [P, (0, 110, 209, 625, 0.49)], [P, (0, 96, 215, 625, 0.52)],
            [(2, 1, 380, 261, 0.92), (0, 19, 239, 627, 0.66)], [(21, 1, 378, 259, 0.91), (1, 3, 119, 621, 0.19)],
            [(42, 1, 379, 261, 0.92), (0, 0, 171, 622, 0.22)], [(65, 0, 380, 260, 0.91), (0, 2, 145, 354, 0.12)],
            [(83, 1, 378, 253, 0.87), (0, 0, 167, 325, 0.11)], [(0, 11, 355, 624, 0.88)],
            [(0, 2, 371, 625, 0.91)], [(0, 1, 374, 625, 0.67)], [(0, 1, 373, 625, 0.8)],
            [(0, 7, 374, 625, 0.86)], [(0, 1, 373, 624, 0.86)], [(113, 0, 378, 242, 0.82)],
            [(110, 0, 378, 243, 0.74)], [(103, 0, 378, 244, 0.82)], [(96, 0, 378, 246, 0.89)]):
        s.kare([A(*k) for k in kutular], dt_sn=0.2)
    yerdeki = [z for z in s.t.izler if z.son_mono == s.mono and z.kutu[3] < 300]
    assert len(yerdeki) == 1 and yerdeki[0].gecis is park.gecis, s.t.izler
    s.bekle(12.0, [A(*P)])
    assert not [o for o in s.olaylar if o.iz.gecis is park.gecis and o.tur != "ICERIDE"], s.turler()


def test_onunden_cekilen_kamyonun_izi_park_aracina_dikilmez():
    # 1.4.11 (22.12 16:11, aynı olay): kamyon park aracının önünde durdu (aracın
    # izi park belleğine geçti), çekilirken bir an hiçbir şey bulunmadı, sonra
    # park aracı göründü: kamyonun izi ona dikildi, "araç girdi".
    s = _kenar_saha(kapi=[(0, 491), (382, 420), (1200, 415), (1136, 635), (0, 635)], byte_esles=True)
    P = (45, 1, 380, 261, 0.91)
    s.bekle(10.0, [A(*P)])
    park = s.t.izler[0]
    for k in ((0, 410, 67, 627), (0, 300, 150, 627), (0, 180, 260, 627), (0, 60, 380, 626)):
        s.kare([A(*P), A(*k, 0.7)], dt_sn=0.2)
    for i in range(28):
        s.kare([A(0, 7 + i % 2, 456 - 5 * i, 625, 0.6)], dt_sn=0.2, doku={0: 90 + 20 * (i % 3)})
    kamyon = [z for z in s.t.izler if z.kutu[3] > 600][0]
    s.kare([], dt_sn=0.2).kare([], dt_sn=0.2).kare([A(*P)], dt_sn=0.2)
    assert kamyon.kutu[3] > 600, kamyon.kutu
    assert [z.gecis is park.gecis for z in s.t.izler if z.kutu[3] < 300] == [True], s.t.izler


def test_dogmadan_once_orada_okunan_plaka_yerlesik():
    # Aynı olay, ikinci güvence: giren iz doğmadan ÖNCE hep aynı yerde okunan
    # plaka orada duran aracındır, girenin değil.
    def sahne(sonraki):
        s = _isin(Sahne(_takipci()))
        dur = _arac(1100, 20)
        for _ in range(8):
            s.kare([dur], [plaka.Kutu(1150, 100, 1200, 112, 0.9)], okunan="34PRS123")
        s.kare([dur])
        for x, y in ((180, 330), (400, 210)):
            s.kare([dur, _arac(x, y)])
        for _ in range(12):
            s.kare([dur, _arac(560, 100)], [plaka.Kutu(*sonraki, 0.9)], okunan="34PRS123")
        return [o for o in s.olaylar if o.tur == "GIRDI"]
    a, b = sahne((1152, 101, 1202, 113)), sahne((700, 280, 750, 292))
    assert len(a) == 1 and a[0].iz.yerlesik == {"34PRS123"}, a and a[0].iz.yerlesik
    assert len(b) == 1 and b[0].iz.yerlesik == set(), b and b[0].iz.yerlesik


def test_zayif_kutu_izin_boyunu_bozmaz():
    # 1.4.11 (25.12 18:10): kenarda beliren aracın ikinci kutusu zayıf
    # ve küçüktü (0.13, plakanın çevresi); 0.4 sn sonra içeride bulunan gövde
    # ona uymadı, araç iki parçaya bölündü ve girişi hiç yazılmadı.
    s = _kenar_saha(kapi=[(0, 491), (382, 420), (1200, 415), (1136, 635), (0, 635)], byte_esles=True)
    s.kare([]).kare([A(0, 225, 186, 565, 0.7)]).kare([], dt_sn=1.0)
    s.kare([A(0, 252, 130, 436, 0.13)], dt_sn=0.2)
    s.kare([A(108, 48, 362, 327, 0.39)], dt_sn=0.4)
    for k in ((172, 25, 510, 303), (275, 5, 603, 263), (434, 0, 697, 207), (492, 0, 831, 164),
              (628, 0, 1004, 118), (757, 0, 961, 110), (873, 0, 1065, 97), (1003, 0, 1088, 61)):
        s.kare([A(*k, 0.6)])
    s.bekle(6.0, [])
    assert s.turler() == ["GIRDI"], s.turler()
    assert s.olaylar[0].iz.kutu[0] > 900, s.olaylar[0].iz.kutu
    # Uzun izlenen araçta (23.12 15:07 derinde küçülüp kayboldu) son
    # kutu izindir: yanındaki aracın kutusu eski büyük kutusuna uyup dikilmez.
    s = _kenar_saha(kapi=[(0, 491), (382, 420), (1200, 415), (1136, 635), (0, 635)], byte_esles=True)
    s.kare([]).kare([])
    for i in range(12):
        s.kare([A(50 * i, 330 - 28 * i, 180 + 74 * i, 520 - 36 * i, 0.9)])
    for k in ((676, 0, 994, 165, 0.91), (785, 0, 987, 148, 0.85), (872, 0, 990, 100, 0.78),
              (912, 0, 993, 92, 0.7), (950, 0, 995, 85, 0.59), (967, 0, 995, 64, 0.19)):
        s.kare([A(*k)])
    z = [y for y in s.t.izler if y.kutu[0] == 967][0]
    s.bekle(2.5, []).kare([A(847, 0, 962, 22, 0.5)])
    assert z.kutu[0] == 967, z.kutu


def test_kenardaki_zayif_kutu_kenardan_cikis_degil():
    # 1.4.11 (18.12 12:00): park aracının önü kapandı, izi 3 sn sonra kenardaki
    # başka bir aracın zayıf (0.11) parçasına atladı: "kenardan çıktı" kartı.
    # Kenardan çıkan araç orada sağlam kutuyla görülür (25.12 18:22: 0.43).
    def sahne(skor):
        s = _kenar_saha()
        s.kare([A(300, 0, 690, 150, 0.8)])
        for i in range(12):
            s.kare([A(300 - 8 * i, 0, 690 - 14 * i, 150, 0.7)], doku={0: 40 + 20 * i})
        for x1, x2 in ((170, 430), (120, 330), (60, 250), (0, 186)):
            s.kare([A(x1, 4, x2, 140, 0.7 if x1 else skor)], doku={0: 90 + x1})
        s.bekle(6.0, [])
        return s.turler()
    assert "KENARDAN_CIKTI" in sahne(0.43), sahne(0.43)
    assert "KENARDAN_CIKTI" not in sahne(0.11), sahne(0.11)


def test_islak_zemindeki_yansima_girmez():
    # 1.4.11 (22.12 20:56): giren aracın kırmızı stop lambası ıslak
    # zeminde yansıdı; bulucu yansımaya "otomobil 0.76" dedi, ikinci bir araç
    # "kapıda görülmeden girdi". Yansıma aracın hemen altında, onun genişliği
    # içindedir; arkadan gelen gerçek araç kameraya yakın, yani daha geniştir.
    KAPI = [(0, 491), (382, 420), (1200, 415), (1136, 635), (0, 635)]
    onde = ((610, 0, 925, 149), (611, 0, 922, 147), (628, 0, 926, 131), (626, 0, 929, 124),
            (623, 0, 921, 115), (664, 0, 920, 107), (672, 0, 922, 81))
    yansima = ((621, 240, 843, 393), (630, 222, 856, 352), (640, 212, 852, 334), (642, 202, 855, 326),
               (661, 210, 875, 312), (673, 168, 880, 304), (702, 128, 893, 256))
    def sahne(arka):
        s = _kenar_saha(kapi=KAPI)
        s.kare([])
        for i in range(12):
            s.kare([A(50 * i, 330 - 26 * i, 230 + 60 * i, 520 - 32 * i, 0.9)])
        n = len(s.t.izler)
        for a, b in zip(onde, arka):
            s.kare([A(*a, 0.8), A(*b, 0.6)], dt_sn=0.2)
        assert len(s.t.izler) == n + 1, s.t.izler
        s.bekle(6.0, [])
        return s.turler()
    assert sahne(yansima).count("GIRDI") == 1, sahne(yansima)
    gercek = [(x1 - 90, y1, x2 + 90, y2) for x1, y1, x2, y2 in yansima]
    assert sahne(gercek).count("GIRDI") == 2, sahne(gercek)


def test_son_karede_sisen_kutu_cikis_degil():
    # 1.4.11 (18.12 21:17 minibüs): kapının dibinde kapısı açık duruyordu; son
    # karede bulucu onu arkasındaki araçla tek kutu yaptı, kutunun altı kapı
    # alanına indi, iz kayboldu: "araç çıktı". Kenardan çıkan aracın kutusu
    # daralır (78 çıkış: en çok 1,29 kat genişleyen oldu; bu 1,76). Kutular o
    # anın kaydından, kapı alanı sahanınki.
    def sahne(son):
        s = _kenar_saha(kapi=[(0, 491), (382, 420), (1200, 415), (1136, 635), (0, 635)])
        s.kare([])
        for x2, y2 in ((207, 503), (235, 490), (254, 473), (275, 451), (291, 440), (303, 432),
                       (317, 422), (327, 415), (332, 410)):
            s.kare([A(0, 1, x2, y2, 0.85)], dt_sn=0.3)
        s.bekle(8.0, [A(0, 1, 334, 410, 0.8)])
        assert s.turler() == ["GIRDI"], s.turler()
        for i in range(24):                              # kapısı açılıp kapanıyor
            s.kare([A(*((150, 1, 342, 279), (1, 1, 341, 419), (3, 0, 339, 401))[i % 3], 0.2)],
                   doku={0: 40 + 50 * (i % 3)})
        s.kare([A(*son, 0.6)], doku={0: 160})
        s.bekle(8.0, [])
        return s.turler()[1:]
    assert "CIKTI" not in sahne((4, 1, 602, 447)), sahne((4, 1, 602, 447))
    assert "CIKTI" in sahne((0, 60, 402, 480)), sahne((0, 60, 402, 480))


def test_arkadaki_park_aracinin_puani_sayilmaz():
    # 1.4.11 (18.12 13:24 ve 22.12 17:15 bira kasası taşıyanlar): park aracının
    # önünden geçerken bulucu ikisini tek kutu buldu, "otomobil 0.81". O puan
    # arkadaki aracındır; geçenin kendi puanı en çok 0.51'di.
    def sahne(son):
        s = _kenar_saha()
        c = A(0, 10, 420, 267, 0.96)
        s.bekle(8.0, [c])
        for k, p in (((0, 438, 117, 629), 0.31), ((0, 350, 179, 625), 0.42),
                     ((0, 217, 283, 570), 0.51), ((0, 102, 440, 470), 0.5)):
            s.kare([c, A(*k, p)])
        s.kare([son])
        return max((z for z in s.t.izler), key=lambda z: z.id).gecis.arac_max
    assert sahne(A(0, 7, 578, 391, 0.81)) == 0.51
    # Yeri örtmeyen kutu kendi puanıdır.
    assert sahne(A(30, 60, 520, 440, 0.81)) == 0.81
    # Küçücük bir park aracının önünden geçen büyük araç da.
    s = _kenar_saha()
    k = A(441, 0, 664, 84, 0.8)
    s.bekle(8.0, [k])
    s.kare([k, A(0, 300, 200, 700, 0.6)]).kare([A(0, 100, 420, 700, 0.7)]).kare([A(0, 0, 900, 600, 0.9)])
    assert max((z for z in s.t.izler), key=lambda z: z.id).gecis.arac_max == 0.9


def test_onu_acilan_park_araci_girdi_sayilmaz():
    # 1.4.11 (22.12 18:16): çıkan aracın arkasındaki park aracı yarım
    # bulundu, sonraki karede tam: kutusu "kapıdan uzaklaştı", girdi sayıldı.
    # Doğduğu karede başka bir aracın kapladığı yerdeki araç gelmedi, göründü.
    def sahne(onundeki):
        s = _kenar_saha()
        c = [A(0, 10, 420, 795, 0.9)] if onundeki else [A(900, 10, 1400, 300, 0.9)]
        s.bekle(1.2, c)
        s.kare(c + [A(141, 5, 386, 410, 0.5)]).kare(c + [A(122, 7, 377, 232, 0.64)])
        return s.bekle(8.0, c + [A(0, 7, 381, 245, 0.9)])
    assert "GIRDI" not in sahne(True).turler(), sahne(True).turler()
    assert "GIRDI" in sahne(False).turler(), "önü açık, kapıdan uzaklaşan araç girdi"


def test_girip_cikti_sayilmayanlar():
    # Yalnız önü girdi, kenardan hiç ayrılmadı (25.12 10:36 belediye kamyonu).
    s = _girip_donen(donus=(-40, 480))
    assert s.turler() == ["KAPIDA_KAYBOLDU"], s.turler()
    assert s.olaylar[0].iz.girip_cikti_zaman is None
    # Kapıda beklerken izi yenilenen, sonra ÇIKAN araç: kenarda BÜYÜK doğdu —
    # içeriden geliyor olabilir (girdi denirse eski bileti yanlış kapanırdı).
    s = _girip_donen(bas=(-150, 520))
    assert s.turler() == ["KAPIDA_KAYBOLDU"], s.turler()
    assert s.olaylar[0].iz.girip_cikti_zaman is None
    # Köprü açılırken kapıda olan araç: nereden geldiği bilinmez.
    s = Sahne(_takipci(cikis_kenari=("sol",)))
    for donus in ((160, 420),):
        _kirpik_yol(s, (-420, 520), donus)
        _kirpik_yol(s, donus, (-520, 520))
    s.bekle(6.0, [])
    assert all(o.iz.girip_cikti_zaman is None for o in s.olaylar), s.turler()
    # Çıkış kenarı tanımsız: kural kapalı.
    s = _girip_donen(cikis_kenari=())
    assert s.olaylar and s.olaylar[0].iz.girip_cikti_zaman is None


def _kutulu(kutular, **ek):
    s = _isin(Sahne(_takipci(**{"kapi": SAHA_KAPI, "cikis_kenari": ("sol",), **ek})))
    s.kare([])
    for x1, x2 in kutular:
        s.kare([A(x1, 5, x2, 799, 0.8)])
    s.bekle(6.0, [])
    return s


def test_goruntuyu_kaplayan_kamyon_girdi():
    # 1.4.11 (25.12 12:49, 16:43 Tuborg): kamyon sol kenarda dar doğdu,
    # görüntünün tümünü kapladı ve kameranın önünden geçip gitti. Kutusunun alt
    # ortası hep kapıda kaldı: "dönüp gitti" sayıldı, hiçbir kayıt oluşmadı.
    giren = [(0, 210), (2, 510), (1, 700), (1, 940), (20, 1560)]
    s = _kutulu(giren)
    assert s.turler() == ["GIRDI"], s.turler()
    assert s.olaylar[0].zaman == s.olaylar[0].iz.son_zaman
    # Son karede yalnızca bir parçası bulundu (23.12 11:17): yine girdi.
    s = _kutulu(giren + [(2, 755)])
    assert s.turler() == ["GIRDI"], s.turler()
    # Geri geri çıktı (23.12 15:41): girmedi.
    s = _kutulu(giren + [(1, 940), (1, 600), (0, 300), (0, 150)])
    assert "GIRDI" not in s.turler(), s.turler()
    # Kaplamadan kayboldu, büyük doğdu, çıkış kenarı tanımsız: eskisi gibi.
    for s in (_kutulu(giren[:-1]), _kutulu([(0, 900), (1, 1100), (20, 1560)]),
              _kutulu(giren, cikis_kenari=())):
        assert s.turler() == ["KAPIDA_KAYBOLDU"], s.turler()


def test_ortada_dogup_cikis_kenarindan_giden_cikti():
    # 1.4.11 (25.12 18:34 Tuborg): görüntünün ortasında bulunan kamyon sol
    # kenardan gitti — içerideydi, çıktı. Kart yönsüz açılıyordu.
    cikan = [(525, 1275), (373, 1105), (165, 1068), (7, 965), (1, 720), (1, 485), (0, 172)]
    s = _kutulu(cikan)
    assert s.turler() == ["CIKTI"], s.turler()
    # Kenarda doğan, kenara varmadan kaybolan, kenarı tanımsız: yönü bilinmez.
    for s in (_kutulu([(0, 700), (1, 720), (1, 485), (0, 172)]), _kutulu(cikan[:3]),
              _kutulu(cikan, cikis_kenari=())):
        assert s.turler() == ["KAPIDA_KAYBOLDU"], s.turler()


def test_kapida_bekleyip_kenardan_giden_cikti():
    # 1.4.11 (22.12 15:37, 25.12 16:04): kapıda bekleyen
    # aracın izi orada yenilendi (kenarda BÜYÜK doğdu, durdu), sonra kenardan
    # gitti. "Dönüp gitti" sayıldı, hiçbir kayıt oluşmadı.
    bekle = [(0, 440)] * 12
    cikan = [(0, 360), (0, 270), (0, 180), (0, 80)]
    s = _kutulu(bekle + cikan)
    assert s.turler() == ["CIKTI"], s.turler()
    assert s.olaylar[0].iz.kenarda_dondu is False
    # Sokaktan gelip kapıda bekleyen ve dönen (dar doğdu), kapıda hiç durmayan,
    # çıkan aracın kenarda kalan kuyruğu (araç boyunda değil): eskisi gibi.
    for k in ([(0, 60), (0, 130), (0, 210), (0, 300)] + bekle + cikan, [(0, 440)] + cikan,
              [(0, 160)] * 12 + [(0, 120), (0, 60)],
              [(0, 250), (0, 420), (0, 600)] + [(0, 600)] * 12 + [(0, 480), (0, 330), (0, 180), (0, 60)]):
        s = _kutulu(k)
        assert s.turler() == ["KAPIDA_KAYBOLDU"], (k[0], s.turler())


def _kenar_saha(**ek):
    return _isin(Sahne(_takipci(**{"kapi": SAHA_KAPI, "cikis_kenari": ("sol",), **ek})))


def test_onu_kapanan_park_araci_kenardan_cikmadi():
    # 1.4.11 (22.12 15:58 ve 18:44): sol sırada park etmiş aracın
    # önüne kamyon geldi, aracın kutusu kenara doğru daralıp kayboldu —
    # "kenardan çıktı" kartı açıldı. Araç yerinde: kamyon çekilince aynı iz.
    park = A(0, 5, 390, 330, 0.9)
    def kamyon(x):
        return A(x, 0, x + 700, 799, 0.8)
    s = _kenar_saha().bekle(4.0, [park])
    z = s.t.izler[0]
    for x, sag in ((450, 390), (300, 290), (150, 140), (20, 25)):
        s.kare([kamyon(x), A(0, 25, sag, 260, 0.6)])
    s.bekle(8.0, [kamyon(10)])
    assert "KENARDAN_CIKTI" not in s.turler() and z.durum == "bitti", (s.turler(), z)
    s.bekle(3.0, [park])
    assert [y for y in s.t.izler if y.gecis is z.gecis], "yerinde yeniden bulunan aynı araç"
    assert "KENARDAN_CIKTI" not in s.turler() and "GIRDI" not in s.turler(), s.turler()
    # Yerinden kalkıp kenardan giden araç — eski yerinde kamyon dursa da —
    # ve önü kapanmadan kenarda kaybolan araç: olası çıkış, eskisi gibi.
    for kamyonlu in (True, False):
        s = _kenar_saha().bekle(4.0, [A(500, 5, 890, 330, 0.9)])
        for x in (400, 280, 140, 0, 0):
            s.kare([A(x, 5, x + (390 if x else 200), 330, 0.9)]
                   + ([A(500, 0, 1200, 500, 0.8)] if kamyonlu and x < 280 else []))
        s.bekle(6.0, [A(500, 0, 1200, 500, 0.8)] if kamyonlu else [])
        assert "KENARDAN_CIKTI" in s.turler(), (kamyonlu, s.turler())
    # Yerinden kenara doğru çıkan, önünde kimse olmayan araç (başkası uzakta).
    s = _kenar_saha()
    for x in (300, 200, 100):
        s.kare([A(x, 5, x + 390, 330, 0.9)])
    s.bekle(4.0, [park])
    for sag, alt in ((240, 300), (130, 220), (60, 150), (40, 110)):
        s.kare([A(0, 5, sag, alt, 0.9), A(900, 0, 1300, 300, 0.8)])
    s.bekle(6.0, [A(900, 0, 1300, 300, 0.8)])
    assert s.turler()[-1:] == ["KENARDAN_CIKTI"], s.turler()


def test_goruntuyu_kaplayan_kamyon_kapida_beklerken_cikmadi():
    # 1.4.11 (22.12 15:59): kamyon kapıda beş dakika bekledi. Bu
    # kadar büyükken bulucu onu ara ara görmez (32 sn'ye dek): çıkışı ilk
    # kayboluşunda, beş dakika erken yazıldı. Görüntüyü boydan boya kaplayan
    # araç daralmadan gitmez: yerinde yeniden görülürse aynı izdir.
    def gelen():
        s = _kenar_saha().bekle(0.9, [A(1000, 0, 1500, 180, 0.8)])
        for x1, x2, y2 in ((800, 1400, 300), (600, 1300, 500), (300, 1150, 700)):
            s.kare([A(x1, 0, x2, y2, 0.8)])
        return s.kare([A(6, 6, 930, 790, 0.8)]).bekle(1.8, [A(6, 6, 930, 790, 0.8)])
    s = gelen()
    z = s.t.izler[0]
    s.bekle(32.0, [])
    assert s.turler() == [], s.turler()
    s.kare([A(2, 3, 880, 799, 0.4)]).kare([A(2, 3, 880, 799, 0.4)])
    assert z.durum == "izleniyor", (z, s.t.izler)
    # Öteki ucu bir an tek başına bulundu: kamyon oraya sıçramadı (duruyor
    # sayılmazken de — ışığı değişti).
    s.kare([A(2, 3, 880, 799, 0.4)], doku={0: 150}).bekle(1.0, [])
    assert not z.duruyor
    s.kare([A(925, 3, 1597, 799, 0.4)]).kare([A(925, 3, 1597, 799, 0.4)])
    assert z.kutu.x1 == 2, z.kutu
    s.kare([A(2, 3, 800, 799, 0.4)])
    assert z.kutu.x1 == 2 and z.durum == "izleniyor", z.kutu
    for x2 in (600, 380, 150):
        s.kare([A(0, 3, x2, 799, 0.8)])
    son = z.son_zaman
    s.bekle(6.0, [])
    assert [(o.tur, o.zaman, o.iz is z) for o in s.olaylar if o.iz is z] == [("CIKTI", son, True)], s.turler()
    # Hiç yeniden görülmezse çıkmıştır (saati son görüldüğü an).
    s = gelen()
    z = s.t.izler[0]
    son = z.son_zaman
    s.bekle(takip.KOCA_BEKLE_SN + 6.0, [])
    assert [(o.tur, o.zaman) for o in s.olaylar] == [("CIKTI", son)], s.turler()
    # Ardındaki park aracı yeniden göründüyse kamyon gitmiştir: beklenmez.
    # Önünden geçen kişi / el arabası kamyonun gittiğini göstermez.
    for sinif, tur in ((2, ["CIKTI"]), (arac.MOTOSIKLET, [])):
        s = gelen()
        s.bekle(6.0, [A(450, 5, 700, 160, 0.8, sinif)])
        assert s.turler() == tur, (sinif, s.turler())
    # Boydan boya kaplamayan araç beklemez; kapıdan girmekte olan kamyon da.
    s = _kenar_saha().bekle(0.9, [A(1000, 0, 1500, 180, 0.8)])
    for x1, x2, y1, y2 in ((800, 1400, 0, 300), (600, 1300, 0, 500), (300, 1050, 50, 700), (0, 780, 200, 799)):
        s.kare([A(x1, y1, x2, y2, 0.8)])
    s.bekle(6.0, [])
    assert s.turler() == ["CIKTI"], s.turler()
    s = _kutulu([(0, 210), (2, 510), (1, 700), (1, 940), (20, 1560)])
    assert s.turler() == ["GIRDI"], s.turler()


def test_onunden_cikan_arac_kapida_durana_karismaz():
    # 1.4.11 (23.12 20:35): kapıda duran polis aracının önünden geçip
    # çıkan araç onu iki saniye örttü. Araç uzaklaşırken yeri yeniden görünen
    # polis aracının kutusu çıkanın izine, çıkanın kutusu polis aracının izine
    # geçti: çıkış hiç yazılmadı, dört dakika sonra polis aracı onun plakasıyla
    # "çıktı". Durduğu yerde yeniden görünen kutu duran aracındır.
    duran = A(0, 41, 393, 560, 0.9)
    s = _kenar_saha().bekle(6.0, [duran])
    p = s.t.izler[0]
    # Farları duranın piksellerini değiştirir: "duruyor" işareti düşer, ama
    # araç yerinden kıpırdamamıştır.
    for i, k in enumerate(((1000, 0, 1500, 300), (800, 20, 1400, 450), (640, 20, 1240, 650),
                           *[(640, 20, 1240, 650)] * 9, (540, 40, 1250, 700),
                           (440, 60, 1270, 790), (250, 90, 1200, 790), (110, 107, 1142, 790))):
        s.kare([A(*k, 0.9), duran], doku={1: 80 + 60 * (i % 2)})
    assert not p.duruyor and p.son_mono - p.durus_mono >= takip.DIKIS_SN
    c = next(z for z in s.t.izler if z is not p)
    for x2 in (1080, 1000, 935, 890, 850, 800, 730, 630, 522):
        s.kare([A(1, 40, x2, 790, 0.9)])
    s.kare([A(0, 41, 392, 460, 0.9), A(1, 410, 414, 790, 0.85)])
    assert p.kutu.y1 == 41 and p.kutu.x2 == 392 and c.kutu.y1 == 410, (p.kutu, c.kutu)
    s.kare([duran, A(0, 500, 300, 790, 0.6)])
    s.bekle(6.0, [duran])
    assert [(o.tur, o.iz) for o in s.olaylar if o.iz in (p, c)] == [("CIKTI", c)], s.olaylar
    assert p.kutu == duran and p.durum == "izleniyor", (p, p.kutu)


def test_farla_aydinlanan_duran_arac_ortulunce_cikmadi():
    # 1.4.11 (23.12 20:35, aynı olay): yaklaşan aracın farı altı saniye boyunca
    # duranın piksellerini değiştirdi ("duruyor" düştü), sonra araç onu altı
    # saniye örttü. Kutusu hep yerindeydi: beklenir, çıkmış sayılmaz.
    duran = A(0, 41, 393, 560, 0.9)
    s = _kenar_saha().bekle(6.0, [duran])
    p = s.t.izler[0]
    for i in range(20):
        s.kare([A(900 - 13 * i, 0, 1500 - 13 * i, 600, 0.9), duran], doku={1: 80 + 60 * (i % 2)})
    assert not p.duruyor and p.son_mono - p.durus_mono >= takip.DIKIS_SN
    for x1 in (440, 250, 110, 1):
        s.kare([A(x1, 60, x1 + 1000, 790, 0.9)])
    for i in range(20):
        s.kare([A(1, 60 + i % 2, 1000, 790, 0.9)], doku={0: 40 + 50 * (i % 3)})
    assert [o.tur for o in s.olaylar if o.iz is p] == [] and p.durum == "kayip", (p, s.turler())
    s.kare([duran, A(700, 60, 1500, 700, 0.9)])
    assert p.durum == "izleniyor" and p.kutu == duran, p


def test_motosiklet_gorunen_kareler_sayilir():
    # 1.4.11: el arabası karelerin çoğunda motosiklet, birkaçında araç diye
    # bulunur; izin sınıfı yalnız en iyi karesinden gelir. Pay köprüde sorulur.
    s = _isin(Sahne(_takipci()))
    for i in range(8):
        s.kare([A(300 + 20 * i, 200, 500 + 20 * i, 420, 0.5 + 0.03 * i, 3 if i % 2 else 2)])
    g = s.t.izler[0].gecis
    assert (g.moto_kare, g.arac_kare) == (4, 8), vars(g)
    # İz devrinde ikisi de taşınır.
    y = _Gecis()
    y.arac_max, y.moto_kare, y.arac_kare = 0.1, 1, 2
    takip._arac_karesini_tasi(g, y)
    assert (y.moto_kare, y.arac_kare) == (5, 10)


def test_arac_izi_yanindaki_el_arabasina_gecmez():
    # 1.4.11 (25.12 17:39): kapıda bekleyen aracın kutusu bir karede
    # bulunmadı, iz yanındaki el arabasının (bulucuya göre motosiklet) kutusuna
    # geçti; aracın kendisi el arabasının izine kaldı: girişi "içeride" oldu,
    # yanına plakasız bir kart açıldı.
    def m(x):
        return A(x, 420, x + 330, 798, 0.6, arac.MOTOSIKLET)
    s = _kenar_saha()
    for x2 in (150, 230, 290):
        s.kare([A(0, 270, x2, 799, 0.9, 2)])
    z = s.t.izler[0]
    s.kare([m(200)]).kare([A(0, 270, 290, 799, 0.9, 2), m(200)])
    assert z.kutu.x2 == 290 and len(s.t.izler) == 2, (z.kutu, s.t.izler)
    # Dikişte de; motosikletin kendi izi ise sürer.
    s = _kenar_saha()
    for x in (300, 320, 340):
        s.kare([m(x)])
    z = s.t.izler[0]
    s.bekle(2.1, [])
    s.kare([A(400, 420, 730, 798, 0.9, 2)]).kare([m(560), A(400, 420, 730, 798, 0.9, 2)])
    assert z.kutu.x1 == 560, (z.kutu, s.t.izler)


def _kenardan_giren(s, bas=(-470, 80), son=(700, 120), w=500):
    """Kapının ÜSTÜNDEN (çizginin dışından) sol kenardan giren araç, içeride durur."""
    _kirpik_yol(s, bas, son, adim=36, w=w)
    s.bekle(3.0, [A(son[0], son[1], son[0] + w, son[1] + 250, 0.8)])


def test_kapinin_ustunden_kenardan_giren_girdi():
    # 1.4.11 (24.12 10:13): aracın ilk görünen dar şeridi sol
    # kenarda, kapı çizgisinin 73 px üstündeydi — "zaten içerideydi" sayıldı,
    # giriş yerine "içeride" gitti. Sol kenar sokaktır (CIKIS_KENARI).
    s = _isin(Sahne(_takipci(cikis_kenari=("sol",))))
    s.kare([])
    _kenardan_giren(s)
    assert s.turler() == ["GIRDI"], s.turler()
    assert s.olaylar[0].iz.kapida_gorulmedi is True          # kayda yazılır
    # Çıkış kenarı tanımsızsa eskisi gibi.
    s = _isin(Sahne(_takipci()))
    s.kare([])
    _kenardan_giren(s)
    assert "GIRDI" not in s.turler(), s.turler()


def test_park_etmis_aracin_onunden_giren_girdi():
    # 1.4.11 (22.12 15:38): ilk şeridi, sol sırada park etmiş (ve
    # görülen) aracın kutusunun içindeydi. O araç görünüyor: giren başkasıdır.
    s = _isin(Sahne(_takipci(cikis_kenari=("sol",))))
    park = A(0, 20, 420, 300, 0.9)
    s.bekle(3.0, [park])
    for i in range(37):
        x = -470 + 1170 * i / 36
        if x + 500 > 20:
            s.kare([park, A(max(0.0, x), 80 + min(i, 12) * 14, x + 500, 330 + min(i, 12) * 6, 0.8)])
    s.bekle(3.0, [park, A(700, 248, 1200, 402, 0.8)])
    assert s.turler() == ["GIRDI"], s.turler()


def test_aracla_yuruyen_parcanin_izi_kopmaz():
    # 1.4.11 (test_kopru takip_ikiz_parca): parça kutu aracın kutusunun içinde,
    # onunla hızlı yürüyor; plaka parçanın içinde okunuyor. Gölge kuralı onu her
    # karede yeni ize bölüyordu: plaka tek görünümlük izlere dağılıp kayboldu.
    s = _kenar_saha()
    for i in range(10):
        x, y = 10 + 70 * i, 590 - 58 * i
        s.kare([A(x, y, x + 320, y + 200, 0.73), A(x + 128, y + 120, x + 448, y + 200, 0.58)], dt_sn=0.2)
    assert len(s.t.izler) == 2 and all(z.gorulme >= 9 for z in s.t.izler), s.t.izler


def test_park_aracinin_icindeki_golge_giren_araca_dikilmez():
    # 1.4.11 (23.12 12:03): park etmiş aracın kutusunun İÇİNDE ikinci
    # bir kutu (aynı aracın parçası) ayrı iz oldu, düştü; 1.8 sn sonra kapıdan
    # giren aracın ilk kutusu ona dikildi: "zaten içerideydi", girişi düştü.
    s = _isin(Sahne(_takipci(cikis_kenari=("sol",))))
    park = A(0, 20, 480, 300, 0.9)
    s.bekle(2.0, [park])
    for g in (A(5, 25, 300, 150, 0.4), A(5, 25, 310, 145, 0.4), A(90, 25, 215, 400, 0.4)):
        s.kare([park, g])
    golge = [z for z in s.t.izler if z.kutu[2] < 400][0]
    s.bekle(1.8, [park])
    for i in range(11):
        son = _arac(50 * i, 440 - 32 * i, 270, 350)
        s.kare([park, son])
    s.bekle(3.0, [park, son])
    assert "GIRDI" in s.turler(), s.turler()
    assert all(o.iz is not golge for o in s.olaylar if o.tur == "GIRDI")


def test_kenar_girisi_sayilmayanlar():
    # Kenarda BÜYÜK doğan (sol sırada park etmiş, izi yenilenen) araç yola çıktı.
    s = _isin(Sahne(_takipci(cikis_kenari=("sol",))))
    s.kare([])
    _kenardan_giren(s, bas=(-150, 80))
    assert "GIRDI" not in s.turler(), s.turler()
    # Park etmiş aracın önü açılırken dar doğan iz: yerinde kalır, kenardan ayrılmaz.
    s = _isin(Sahne(_takipci(cikis_kenari=("sol",))))
    s.kare([])
    for w in (60, 150, 300, 450, 450, 450):
        s.kare([A(0, 80, w, 330, 0.8)])
    s.bekle(3.0, [A(0, 80, 450, 330, 0.8)])
    assert "GIRDI" not in s.turler(), s.turler()
    # Başka bir aracın (park etmiş, az önce örtülen) yerinde dar doğan, sonra
    # yola çıkan: o araçtır, sokaktan gelmedi.
    s = _isin(Sahne(_takipci(cikis_kenari=("sol",))))
    park = A(0, 80, 480, 330, 0.8)
    s.bekle(3.0, [park])
    s.bekle(12.0, [])                                        # önünde görünmez
    _kenardan_giren(s, bas=(-440, 80))
    assert "GIRDI" not in s.turler(), s.turler()


def test_yuruyen_plaka():
    """
    1.4.11: aynı plaka kısa sürede bir buçuk genişlikten uzak iki yerde okunduysa
    aracı yürüyor (25.12 18:23) — hangi izde okunduğu fark etmez. Park
    etmiş aracın plakası (22.12 10:07) dakikalarca aynı yerdedir.
    """
    def oku(yerler, metin="35HA1234", emin=True, adim=0.6):
        t = _takipci()
        for i, (x, y) in enumerate(yerler):
            m = 100.0 + adim * i
            s = (([(metin, 0.99)] * 2, (metin, 0.99) if emin else None))
            t.guncelle(takip.Olcum(i, m, T0, np.zeros((4, 4, 3), np.uint8),
                                   np.zeros((120, 160), np.uint8), [],
                                   [(plaka.Kutu(x, y, x + 74, y + 24, 0.9), s)]))
        return t, m
    t, m = oku([(652, 78), (459, 111)])
    assert t.yuruyen_plakalar(m) == {"35HA1234"}
    assert t.yuruyen_plakalar(m + 4) == {"35HA1234"}
    assert t.yuruyen_plakalar(m + takip.YURUYEN_SN + 1) == set()      # eskidi
    for t, m in (oku([(355, 126)] * 30), oku([(355, 126), (455, 126)]),       # duran, az yürüyen
                 oku([(652, 78), (459, 111)], emin=False),                     # emin değil
                 oku([(652, 78), (459, 111)], adim=takip.YURUYEN_SN + 1)):     # dakikalar arayla
        assert t.yuruyen_plakalar(m) == set(), t.yuruyen_plakalar(m)


def _bantli(i: int, genlik: float = 25.0, taban: int = 80) -> np.ndarray:
    """25.12 17:52: satırlar boyunca kayan koyu bantlar (kare başına yer değiştirir)."""
    y = np.arange(120)
    satir = taban + genlik * np.sin(2 * np.pi * (y / 60.0 + 0.37 * i))
    return np.repeat(satir[:, None], 160, axis=1).astype(np.uint8)


def test_isik_bandi_olcusu():
    """
    1.4.11 (25.12 17:52-18:00): lamba titremesi görüntüyü yatay bantlarla
    doldurdu, boş avluda on yanlış kart. Beş günün 22 klibinde olağan sahnenin
    en büyüğü 0,17; bantta 7,8 (ISIK_BANT_ESIK 1).
    """
    def olc(gri, n=60, adim=0.2, b=None):
        b = b or takip.IsikBandi()
        for i in range(n):
            b.kare(gri(i), 100.0 + adim * i)
        return b
    b = olc(_bantli)
    assert b.bozuk(112.0) and b.bozuk(112.0 + takip.ISIK_HATIR_SN - 1)
    assert not b.bozuk(112.0 + takip.ISIK_HATIR_SN + 1)
    # Duran sahne, karenin tümünün aydınlanıp kararması, önünden geçen araç.
    assert not olc(lambda i: np.full((120, 160), 80, np.uint8)).bozuk(112.0)
    assert not olc(lambda i: np.full((120, 160), 60 + 30 * (i % 2), np.uint8)).bozuk(112.0)

    def arac(i):
        g = np.full((120, 160), 80, np.uint8)
        if i % 2:                       # karşı uçta: bir karede görünüp ötekinde yok
            g[30:90, 60:130] = 200
        return g
    assert not olc(arac).bozuk(112.0)

    # Görüntünün üçte ikisini kaplayan kamyon (25.12 16:43): satırın ortancasını
    # da oynatır ama bir ucunu oynatmaz.
    def kamyon(i):
        g = np.full((120, 160), 80, np.uint8)
        g[10 + i % 7:90 + i % 11, 0:110] = 90 + 40 * (i % 3)
        return g
    assert not olc(kamyon).bozuk(112.0)

    # Satırın sol yarısı aydınlanırken sağ yarısı kararıyor (iki araç): bant değil.
    def capraz(i):
        g = np.full((120, 160), 80, np.uint8)
        g[30:90, 0:80] += 40 * (i % 2)
        g[30:90, 80:] -= 40 * (i % 2)
        return g
    assert not olc(capraz).bozuk(112.0)
    # Tek tük bant (birkaç kare) yetmez; az ölçümle karar verilmez.
    assert not olc(lambda i: _bantli(i if i % 5 == 0 else 0)).bozuk(112.0)
    assert not olc(_bantli, n=takip.ISIK_EN_AZ_OLCUM - 1).bozuk(104.0)

    # Göze görünmeyen titreme: iki satır bir gri düzey.
    def titreme(i):
        g = np.full((120, 160), 80, np.uint8)
        g[40:42] += i % 2
        return g
    assert not olc(titreme).bozuk(112.0)


def test_isik_bozukken_olayin_izi_isaretli():
    # Olay bantlar varken (ya da hemen sonra) verildiyse izi işaretlidir.
    for bant in (True, False):
        t = _takipci()
        s = _isin(Sahne(t))
        if bant:
            for i in range(60):
                t.isik.kare(_bantli(i), s.mono - 12 + 0.2 * i)
        _yol(s, (60, 600), (900, 150), adim=10)
        s.bekle(4.0, [_arac(900, 150)])
        olay = [o for o in s.olaylar if o.tur == "GIRDI"]
        assert olay and olay[0].iz.isik_bozuk is bant, (bant, s.turler())


def test_sokaktan_girip_kapida_kalan_arac_girdi():
    # 1.4.11 (25.12 15:10): sokaktan geldi, kapı alanında 110 sn
    # bekledi; girdi ancak çizgiyi geçince verildi. 23.12 20:27 polis aracı:
    # girdi, döndü, kapı alanına park etti; "geri döndü" diye hiç verilmedi.
    # Sokaktan bütünüyle giren araç GIRIS_TAVAN_SN sonra girdiği anla girdidir.
    for yol in ([(160, 420)], [(500, 100), (160, 420)]):
        s = _isin(Sahne(_takipci(cikis_kenari=("sol",))))
        s.kare([])
        bas = (-420, 520)
        for son in yol:
            _kirpik_yol(s, bas, son)
            bas = son
        s.t.izler[0].plaka_yazildi = True
        s.bekle(40.0, [A(160, 420, 660, 670, 0.8)])
        assert s.turler() == ["GIRDI"], s.turler()
        assert (s.olaylar[0].zaman - T0).total_seconds() < 5, "giriş, resme girdiği an"
        # Sonra çıkarsa çıkışı olağan ÇIKTI'dır.
        _kirpik_yol(s, (160, 420), (-520, 520))
        s.bekle(6.0, [])
        assert s.turler() == ["GIRDI", "CIKTI"], s.turler()


def test_kapida_bekleyen_plakasiz_arac_acele_edilmez():
    # 1.4.11 (24.12 12:34): kapıda iki dakika bekledi, plakası ancak
    # yürüyünce okundu. 30 sn'de girdi denirse boş yere plakasız kart açılır.
    s = _isin(Sahne(_takipci(cikis_kenari=("sol",))))
    s.kare([])
    _kirpik_yol(s, (-420, 520), (160, 420))
    a = [A(160, 420, 660, 670, 0.8)]
    s.bekle(120.0, a)
    assert s.turler() == ["KAPIDA_BEKLIYOR"], s.turler()
    s.bekle(300.0, a)                                         # hiç okunmadı: kart
    assert s.turler() == ["KAPIDA_BEKLIYOR", "GIRDI"], s.turler()
    # Beklerken içeri yürürse girdi olağan yoldan gelir.
    s = _isin(Sahne(_takipci(cikis_kenari=("sol",))))
    s.kare([])
    _kirpik_yol(s, (-420, 520), (160, 420))
    s.bekle(50.0, a)
    son = _yol(s, (160, 420), (700, 100), adim=10, w=500, h=250)
    s.bekle(4.0, [son])
    assert s.turler() == ["GIRDI"], s.turler()


def test_kapida_gorulmedi_isareti_giristen_cikisa_kalmaz():
    # 1.4.11 (22.12 15:38): kapıda görülmeden giren aracın işareti
    # kapıda görülerek yapılan çıkışında da duruyordu: emin plaka karta döndü.
    s = _isin(Sahne(_takipci(cikis_kenari=("sol",))))
    s.kare([])
    _kenardan_giren(s)
    iz = s.olaylar[0].iz
    assert iz.kapida_gorulmedi is True
    _kirpik_yol(s, (700, 120), (-300, 520), adim=20)
    s.bekle(6.0, [])
    assert s.turler() == ["GIRDI", "CIKTI"] and s.olaylar[1].iz is iz, s.turler()
    assert iz.kapida_gorulmedi is False


def test_kapi_cizgisinde_duran_giren_arac_geri_donmus_sayilmaz():
    # 1.4.11 (23.12 20:27, polis aracı): içeri girdi, tam kapı çizgisinde
    # durdu; kutusu 2 px içeri oynayınca "geri döndü" sayıldı, giriş düştü.
    s = _isin(Sahne(_takipci()))
    s.kare([])
    _yol(s, (30, 560), (450, 190), adim=6)
    son = _yol(s, (450, 190), (300, 255), adim=3)            # alt kenar 455: çizginin 5 px içi
    s.bekle(4.0, [son])
    assert s.turler() == ["GIRDI"], s.turler()


def test_kapi_payinda_dogup_kapida_kaybolan_arac_personele():
    # test_kapi_sinirinda_dogan_arac_kapida_kaybolunca_cikis_sayilmaz'ın yolu:
    # ÇIKTI hâlâ sayılmaz (nereden geldiği bilinmez) ama sessizce de düşmez.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(410, 268)])
    _yol(s, (410, 268), (60, 600), adim=4)
    s.bekle(6.0, [])
    assert s.turler() == ["KAPIDA_KAYBOLDU"], s.turler()


def test_kapida_duran_arac_kaybolunca_personele_gitmez():
    s = _isin(Sahne(_takipci()))
    s.kare([])
    son = _yol(s, (150, 480), (100, 560), adim=3)
    s.bekle(3.0, [son])                                      # durdu
    s.bekle(8.0, [])                                         # örtüldü
    assert "KAPIDA_KAYBOLDU" not in s.turler(), s.turler()
    assert _yerler(s) == [], "duran araç park belleğine gider — kararsız değil"


def test_plaka_izi_kapida_kaybolunca_personele_gitmez():
    s = _isin(Sahne(_takipci()))
    s.kare([])
    for x, y in [(150, 480), (120, 520), (90, 560), (60, 600)]:
        s.kare([], [_pk(x, y)], cizim=[_arac(x, y)])
    s.bekle(6.0, [])
    assert "KAPIDA_KAYBOLDU" not in s.turler(), _olaylar(s)
    assert _yerler(s) == [], "plaka izi kayıt notu yazmaz"


def test_geri_donen_arac_kapida_kaybolunca_yalniz_geri_dondu():
    s = _isin(Sahne(_takipci()))
    _yol(s, (50, 600), (520, 300), adim=4)
    _yol(s, (520, 300), (50, 600), adim=4)
    s.bekle(6.0, [])
    assert "GERI_DONDU" in s.turler() and "KAPIDA_KAYBOLDU" not in s.turler(), s.turler()


def test_kapida_tek_karede_kipirdamayan_personele_gitmez_kayda_yazilir():
    s = _isin(Sahne(_takipci()))
    a = _arac(100, 520)                                      # kapının içinde, park etmiş gibi
    for _ in range(4):
        s.kare([], cizim=[a])
    s.kare([a], cizim=[a])
    for _ in range(20):
        s.kare([], cizim=[a])
    assert s.turler() == [], s.turler()
    assert _yerler(s) == ["kapı"]


def test_kararsiz_biten_iz_kayda_yazilir():
    # Otoparkın derininde bir kare görülen araç: gönderilmez, ama kayıtta.
    s = _isin(Sahne(_takipci()))
    s.kare([])
    s.kare([_arac(1200, 100)])
    s.bekle(6.0, [])
    assert "TEK_KARE" not in s.turler(), s.turler()
    assert _yerler(s) == ["otopark"]
    assert s.t.kararsiz_al() == [], "alınan notlar bir daha verilmez"
    # Otoparkta görülmüş, kapıda kaybolmuş ama kenara gitmiyordu: ÇIKTI değil,
    # personele kart da değil (kapı yanında manevra olabilir) — yalnızca kayıt.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(1.0, [_arac(900, 150)])
    _yol(s, (900, 150), (150, 480), adim=6)
    _yol(s, (150, 480), (260, 420), adim=2)
    s.bekle(6.0, [])
    assert not ({"CIKTI", "KAPIDA_KAYBOLDU"} & set(s.turler())), s.turler()
    assert _yerler(s) == ["kapı"]
    # Kapı alanı yokken de (olay listesi değişmez, yalnızca not).
    s = _isin(Sahne(_takipci(kapi=None)))
    s.kare([])
    s.kare([_arac(500, 200)])
    s.bekle(6.0, [])
    assert s.turler() == [], s.turler()
    assert _yerler(s) == ["otopark"]


def test_karar_verilen_ya_da_duran_iz_kararsiz_yazilmaz():
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(3.0, [_arac(900, 150)])
    _yol(s, (900, 150), (60, 600), adim=10)
    s.bekle(6.0, [])
    assert s.turler().count("CIKTI") == 1 and _yerler(s) == [], s.turler()
    s = _isin(Sahne(_takipci()))
    son = _yol(s, (50, 600), (900, 150), adim=10)
    s.bekle(3.0, [son]).bekle(8.0, [])
    assert s.turler().count("GIRDI") == 1 and _yerler(s) == [], s.turler()


def test_kenardan_cikan_aracin_kuyrugu_komsulu_dogar():
    # 1.4.2 (A3 koruması): araç alt kenardan çıkarken resimde yalnızca kuyruğu
    # kalır; kutusu çok küçüldüğü için (alan oranı DIKIS_ALAN dışında) kendi
    # izine dikilmez, tek karelik YENİ iz doğar (test_kopru'da 0.39 ile
    # personele kart açtı). Bu iz "komşulu" doğar: yanında, bir saniye içinde
    # görülmüş başka bir araç izi var — tek kare eşiği onda 0.60 kalır.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150)]).bekle(3.0, [_arac(900, 150)])
    _yol(s, (900, 150), (60, 560), adim=8)                   # kapıda, kenarın dibinde
    s.kare([A(60, 740, 360, 800, 0.4)])                      # yalnızca kuyruğu (alan ×0.3)
    yeni = [z for z in s.t.izler if z.gorulme == 1]
    assert len(yeni) == 1 and yeni[0].dogumda_komsu, s.t.izler
    s.bekle(6.0, [])
    tek = [o for o in s.olaylar if o.tur == "TEK_KARE"]
    assert tek and all(o.iz.dogumda_komsu for o in tek), _olaylar(s)


def test_yalniz_tek_kare_komsusuz_dogar():
    # 13:52'deki gibi YALNIZ görülen araç: komşusuz (doğum eşiği geçerli).
    s = _isin(Sahne(_takipci()))
    s.kare([])
    s.kare([_arac(100, 520)])
    s.bekle(6.0, [])
    assert s.turler() == ["TEK_KARE"] and not s.olaylar[0].iz.dogumda_komsu
    # Uzakta park etmiş (izlenen) araç komşu sayılmaz: komşu = bir araç
    # köşegeni içinde.
    s = _isin(Sahne(_takipci()))
    park = _arac(1200, 100)
    s.kare([park]).bekle(2.0, [park])
    s.kare([park, _arac(100, 520)])
    s.bekle(6.0, [park])
    tek = [o for o in s.olaylar if o.tur == "TEK_KARE"]
    assert len(tek) == 1 and not tek[0].iz.dogumda_komsu, _olaylar(s)


# ----------------------- 1.4.2 (A4): kapıdan görülmeden girip hemen duran araç --
# Sahada 11.11 19:08: giren araç kapı alanından geçerken bulucu onu yakalamadı,
# kapının hemen dışında DURURKEN buldu. Duran doğum bilerek giriş sayılmıyor
# (kapının dibinde park etmiş araç da böyle görünür) → "otopark içinde hareket",
# hiçbir şey gönderilmedi. Ayırt eden: az önce (≤ KAPI_GECIS_SN) kapı alanının
# pikselleri değişti ve bunu izlenen hiçbir araç açıklamıyor — bir şey kapıdan
# geçti. O zaman kapının bir araç boyu yakınında, duran, yeni doğan, yanında
# başka araç olmayan iz kapıdan gelmiştir ("kapıda görülmedi"). Yalnızca B5
# ile: yanılırsa sunucu GIRDI ipucunu görür, eski bileti kapatmaz.

GECEN = [(60, 600), (100, 450), (130, 300)]                  # kapıdan içeri (çizilir, bulunmaz)
DURAN = (150, 180)                                           # çapa (300, 380): kapının 70 px dışı


def _kapidan_gorulmeden_gecer(s, ek=()):
    for x, y in GECEN:
        s.kare(list(ek), cizim=list(ek) + [_arac(x, y)])


def test_kapidan_gorulmeden_girip_duran_arac_girdi():
    s = _isin(Sahne(_takipci()))
    s.kare([])
    _kapidan_gorulmeden_gecer(s)
    a = _arac(*DURAN)
    s.kare([a]).bekle(3.0, [a])
    assert s.turler() == ["GIRDI"], s.turler()
    assert s.olaylar[0].iz.kapida_gorulmedi, "kayıtta 'kapıda görülmedi' yazmalı"


def test_kapi_yaninda_duran_dogum_kapi_kipirtisi_yoksa_girdi_degil():
    s = _isin(Sahne(_takipci()))
    for _ in range(4):
        s.kare([])
    a = _arac(*DURAN)
    s.kare([a]).bekle(3.0, [a])
    assert "GIRDI" not in s.turler(), s.turler()


def test_ayni_karede_beliren_park_araclari_girdi_degil():
    # 1.4.11: yeniden bağlanınca ilk iki kare gri gelirse otoparkın bütün
    # araçları üçüncü karede birden "doğar"; kapı da kıpırdamış görünür. Kapıya
    # en yakın duranı girdi sayılırsa sunucu açık biletini kapatır (137).
    s = _isin(Sahne(_takipci()))
    s.kare([])
    _kapidan_gorulmeden_gecer(s)
    a, b = _arac(*DURAN), _arac(1300, 100)
    s.kare([a, b]).bekle(3.0, [a, b])
    assert "GIRDI" not in s.turler(), s.turler()


def test_kapi_kipirtisi_eskiyse_girdi_degil():
    s = _isin(Sahne(_takipci()))
    s.kare([])
    _kapidan_gorulmeden_gecer(s)
    s.bekle(4.0, [])                                         # KAPI_GECIS_SN'den uzun
    a = _arac(*DURAN)
    s.kare([a]).bekle(3.0, [a])
    assert "GIRDI" not in s.turler(), s.turler()


def test_kapi_kipirtisini_izlenen_arac_aciklarsa_girdi_degil():
    # Kapıdaki değişimi kapıda İZLENEN bir araç yapıyor (sağ tarafta, yeni
    # doğanın bir araç boyundan uzağında): kimse görülmeden geçmedi.
    s = _isin(Sahne(_takipci()))
    s.kare([])
    for x in (360, 400, 440):
        s.kare([_arac(x, 600)])                              # çapa (510..590, 800): kapıda
    b = _arac(440, 600)
    a = _arac(*DURAN)
    s.kare([b, a]).bekle(3.0, [b, a])
    tur = [o.tur for o in s.olaylar if o.iz.dogum_kutu == a]
    assert "GIRDI" not in tur, _olaylar(s)


def test_kapidan_gecis_sonrasi_komsulu_duran_dogum_girdi_degil():
    # Yeni doğanın hemen yanında izlenen (park etmiş) bir araç var: kapıdaki
    # değişim ona ya da yanındaki bir harekete ait olabilir — kural uygulanmaz.
    s = _isin(Sahne(_takipci()))
    park = _arac(500, 150)                                   # çapa (650, 350)
    s.kare([park]).bekle(2.5, [park])
    _kapidan_gorulmeden_gecer(s, ek=(park,))
    a = _arac(*DURAN)
    s.kare([park, a]).bekle(3.0, [park, a])
    assert "GIRDI" not in s.turler(), _olaylar(s)


def test_kapidan_gecis_sonrasi_uzakta_duran_dogum_girdi_degil():
    s = _isin(Sahne(_takipci()))
    s.kare([])
    _kapidan_gorulmeden_gecer(s)
    a = _arac(1000, 100)                                     # kapıdan bir araç boyundan uzak
    s.kare([a]).bekle(3.0, [a])
    assert "GIRDI" not in s.turler(), s.turler()


def test_kopmada_hareketli_kararsiz_iz_kayda_yazilir():
    s = _isin(Sahne(_takipci()))
    _yol(s, (900, 100), (1100, 100), adim=3)                 # otoparkta gidiyor
    assert s.t.kopma(s.mono) == []
    assert _yerler(s) == ["otopark"]
    s = _isin(Sahne(_takipci()))
    _yol(s, (50, 600), (900, 150), adim=10)                  # GİRDİ bekliyor: olay olur
    assert [o.tur for o in s.t.kopma(s.mono)] == ["GIRDI"]
    assert _yerler(s) == []
    s = _isin(Sahne(_takipci()))
    son = _yol(s, (900, 100), (1000, 100), adim=3)
    s.bekle(3.0, [son])                                      # durmuş (park)
    s.t.kopma(s.mono)
    assert _yerler(s) == [], "duran araç kopmada kararsız sayılmaz"


# ---------------------- 1.4.5 A: bir geçiş = bir karar (takip.Gecitci) ------
# Sahada bir aracın İKİNCİ izi (lastik, köşe, kenar parçası, kutu içinde kutu)
# doğru biletin yanında ikinci bir kart açtı:
#   · kuyruk: 16.11 22:26, iz 367 ÇIKTI, 2 sn sonra iz 368 KAPIDA_KAYBOLDU (lastik);
#   · baş: 17.11 09:36, iz 448 TEK_KARE (kenar parçası), 4 sn sonra iz 449 GİRDİ;
#   · aynı karelerde: 21.11 18:10:39, iz 75 ÇIKTI plakalı + iz 77 kart;
#   · kutu içinde kutu: 21.11 16:30, iz 6 / iz 7 ikisi de GİRDİ, biri plakasız.
# 1.4.3'ün Emici'si yalnızca kenara değen, araçla aynı karede GÖRÜLMEYEN parçayı
# sayıyordu ve sahada kapalıydı (PARCA_EMME=0). Gecitci: kart olacak olay
# (plakasız / yönü bilinmeyen) bekletilir; aynı geçişin kararı (ele alınmış
# olay) varsa kartı gönderilmez, yoksa geçiş başına BİR kart gider.

class GecSahne(Sahne):
    """Olaylar Gecitci'den geçer; `gonderilen` gönderim sırası, `satirlar` kayıt."""

    def __init__(self, t, acik=True, ele_alindi=None, kart=None, ikiz_sn=None):
        super().__init__(t)
        self.gonderilen: list = []           # (olay, mono)
        self.uretilen: list = []             # (olay, mono)
        self.satirlar: list[str] = []
        self.birakilan: list = []            # (parça olayı, gerçek olay, mono) — klip için
        self.ele_alindi = ele_alindi or (lambda o: True)
        self.kart = kart
        ek = {} if ikiz_sn is None else {"ikiz_sn": ikiz_sn}
        self.e = takip.Gecitci(gonder=self._gonder, kart_mi=self._kart_mi,
                               plakalar=lambda g: getattr(g, "plakalar", set()),
                               yaz=self.satirlar.append, acik=acik,
                               birakinca=lambda p, r, m: self.birakilan.append((p, r, m)),
                               **ek)

    def _kart_mi(self, olay, mono):
        """Sahte karar: geçişin `kart`ı yoksa yönü bilinmeyen olay karttır."""
        if self.kart is not None:
            return self.kart(olay)
        return getattr(olay.iz.gecis, "kart", olay.tur in takip.YONSUZ_OLAYLAR)

    def _gonder(self, olay, mono):
        self.gonderilen.append((olay, mono))
        return self.ele_alindi(olay)

    def _isle(self, olaylar):
        self.olaylar += olaylar
        self.uretilen += [(o, self.mono) for o in olaylar]
        self.e.al(self.t, olaylar, self.mono)

    def giden(self):
        return [o.tur for o, _ in self.gonderilen]

    def sayildi(self):
        return [x for x in self.satirlar if "sayıldı" in x]


def _kuyruklu_cikis(s, tekerlek=True):
    """iz 367/368: park etmiş araç kapıdan alt kenara çıkar; ardından lastiği iki kare."""
    _isin(s)
    park = _arac(900, 150)
    s.kare([park]).bekle(3.0, [park])
    _yol(s, (900, 150), (200, 600), adim=10)                 # alt kenara değiyor
    s.kare([A(200, 650, 500, 800, 0.8)])                     # kenardan çıkıyor
    s.kare([A(200, 700, 500, 800, 0.7)])
    if tekerlek:
        s.kare([A(230, 760, 330, 800, 0.6)])                 # yalnızca lastik (alan ×0.13)
        s.kare([A(236, 762, 336, 800, 0.6)])
    return s


def _parcali_giris(s, adim=10):
    """iz 448/449: alt kenarda bir kare köşe parçası, sonra aracın kendisi girer."""
    _isin(s)
    s.kare([])
    s.kare([A(350, 760, 500, 800, 0.46)])                    # parça (aracın 1/10'u)
    s.kare([])                                               # bulucu bir kare kaçırdı
    son = _yol(s, (200, 600), (900, 150), adim=adim)         # araç kenardan doğar, girer
    return s, son


def _izler_ve_parca(s):
    return sorted(s.t.izler, key=lambda z: z.dogum_mono)


def test_gecit_kuyruk_parcasinin_karti_gitmez():
    s = _kuyruklu_cikis(GecSahne(_takipci()))
    s.bekle(8.0, [])
    assert s.turler() == ["CIKTI", "KAPIDA_KAYBOLDU"], s.turler()
    assert s.giden() == ["CIKTI"], s.giden()
    cikti, parca = s.olaylar[0].iz, s.olaylar[1].iz
    assert len(s.sayildi()) == 1 and f"iz {parca.id} → iz {cikti.id}" in s.sayildi()[0], s.satirlar
    # 1.4.6 C'nin ikiz kuralı da bu parçayı düşürürdü: neden aynı geçiş olmalı.
    assert "ikiz" not in s.sayildi()[0], s.sayildi()
    assert s.e.son_saat(s.mono) == (0, 1)
    assert s.e.son_saat(s.mono + 3601) == (0, 0), "son bir saat"
    # Klip için bir kez: (parça olayı, gerçek izin olayı).
    assert [(p.tur, r.tur) for p, r, _ in s.birakilan] == [("KAPIDA_KAYBOLDU", "CIKTI")]
    assert s.birakilan[0][0] is s.olaylar[1] and s.birakilan[0][1] is s.olaylar[0]


def test_gecit_bas_parcasi_gercek_izin_kararini_bekler():
    s, son = _parcali_giris(GecSahne(_takipci()))
    s.bekle(3.0, [son]).bekle(8.0, [])
    assert s.turler() == ["TEK_KARE", "GIRDI"], s.turler()
    assert s.giden() == ["GIRDI"], s.giden()
    assert [(p.tur, r.tur) for p, r, _ in s.birakilan] == [("TEK_KARE", "GIRDI")]


def test_gecit_kapaliyken_her_olay_hemen_gider():
    s = _kuyruklu_cikis(GecSahne(_takipci(), acik=False))
    s.bekle(8.0, [])
    assert s.gonderilen == s.uretilen and s.giden() == ["CIKTI", "KAPIDA_KAYBOLDU"]
    assert s.sayildi() == [] and s.e.son_saat(s.mono) == (0, 0)


def test_gecit_kamera_koparsa_tutulan_bir_kez_gider():
    # Araç ağır gidiyor (6 sn): parçanın olayı geldi, araç hâlâ yürüyor — kararsız.
    s, _ = _parcali_giris(GecSahne(_takipci()), adim=20)
    assert "TEK_KARE" in s.turler() and "GIRDI" not in s.turler(), s.turler()
    assert s.giden() == [], "parça, aynı geçişteki izin kararını bekliyor"
    s.e.birak(s.mono)
    assert s.giden() == ["TEK_KARE"], s.giden()
    s.e.birak(s.mono)
    assert s.giden() == ["TEK_KARE"], "bir kez"


def test_gecit_tutma_tavani():
    # Aynı geçişteki iz hiç karar vermezse (kapıda durup bekleyen araç) parça
    # en çok TUTMA_EN_COK_SN bekletilir, sonra kartı gider.
    s = _isin(GecSahne(_takipci()))
    s.kare([])
    s.kare([A(350, 760, 500, 800, 0.46)])                    # parça
    s.kare([])
    bekleyen = _arac(200, 600)                               # kapı alanında durur
    while "TEK_KARE" not in s.turler() and s.mono < 200:
        s.kare([bekleyen])
    assert s.giden() == [], "parça, kapıda bekleyen aracın kararını bekliyor"
    gelis = s.mono
    while not s.giden() and s.mono - gelis < takip.TUTMA_EN_COK_SN + 5:
        s.kare([bekleyen], dt_sn=1.0)
    assert s.giden() == ["TEK_KARE"], s.giden()
    assert takip.TUTMA_EN_COK_SN <= s.mono - gelis <= takip.TUTMA_EN_COK_SN + 1.5, s.mono - gelis


def test_gecit_yalniz_kenar_araci_tek_kart():
    # iz 465: yalnızca kenarda görülen araç — kartı kalır.
    s = _isin(GecSahne(_takipci()))
    s.kare([])
    s.kare([A(0, 700, 200, 800, 0.91)]).kare([A(0, 705, 190, 800, 0.9)])
    s.bekle(8.0, [])
    assert s.giden() == ["KAPIDA_KAYBOLDU"], s.giden()
    assert s.sayildi() == [] and s.e.son_saat(s.mono) == (0, 0)


def test_gecit_kuyruktaki_iki_araci_birlestirmez():
    # Önde giren araç görünürken arkadakinin parçası kenarda bir kare — iki
    # kutu aynı karede, ama biri ötekinin içinde değil: iki araçtır.
    s = _isin(GecSahne(_takipci()))
    s.kare([])
    s.kare([_arac(200, 600)])
    s.kare([_arac(130, 555), A(350, 760, 500, 800, 0.5)])
    son = _yol(s, (130, 555), (900, 150), adim=9)
    s.bekle(3.0, [son]).bekle(8.0, [])
    assert sorted(s.turler()) == ["GIRDI", "TEK_KARE"], s.turler()
    assert sorted(s.giden()) == ["GIRDI", "TEK_KARE"], s.giden()
    assert s.sayildi() == [], s.satirlar


def test_gecit_cikanin_ardindan_gelen_araci_birlestirmez():
    # A alt kenardan çıktı; 0.3 sn sonra B'nin parçası kenardan İÇERİ yürüdü
    # ve kayboldu — A'nın kuyruğu değil (ters yönde yürüyor).
    s = _kuyruklu_cikis(GecSahne(_takipci()), tekerlek=False)
    s.kare([A(300, 750, 420, 800, 0.6)])
    s.kare([A(300, 730, 420, 780, 0.6)])
    s.bekle(8.0, [])
    assert s.turler() == ["CIKTI", "KAPIDA_KAYBOLDU"], s.turler()
    assert s.giden() == ["CIKTI", "KAPIDA_KAYBOLDU"], s.giden()
    assert s.sayildi() == [], s.satirlar


def test_gecit_gec_gelen_parca_sayilmaz():
    # Araç çıktıktan 3 sn sonra kenarda görülen parça (GECIT_ARA_SN 2 sn): başka
    # şey — ikiz penceresi kapalıyken (IKIZ_SN=0, 1.4.5 davranışı).
    s = _kuyruklu_cikis(GecSahne(_takipci(), ikiz_sn=0), tekerlek=False)
    s.bekle(3.0, [])
    s.kare([A(230, 760, 330, 800, 0.6)]).kare([A(236, 762, 336, 800, 0.6)])
    s.bekle(8.0, [])
    assert s.giden() == ["CIKTI", "KAPIDA_KAYBOLDU"], s.giden()


def _gec_iz(no):
    o = takip.Olcum(1, 100.0, T0, np.zeros((4, 4, 3), np.uint8), np.zeros((120, 160), np.uint8),
                    [], [])
    return takip.Iz(no, "arac", _arac(300, 100), o, _Gecis(), "kapi", True)


def test_gecit_kapi_olayi_iceride_sorusundan_once():
    # 1.4.7 F5 (28.11: 35BNC539, 16PR385 — içeride sorusu AYNI karede gelen
    # kendi kapı kartından 4–6 sn önce gitti, sunucu "içeride, bileti yok"
    # kartı açtı). Bir karenin kapı olayları içeride olaylarından önce ele
    # alınır; içeride olayı geldiğinde Gecitci kapı olayını görmüş olur.
    gelen = []

    def gonder(o, m):
        gelen.append((o.tur, e.kapi_yakin(m, 5.0)))
        return True
    e = takip.Gecitci(gonder=gonder, kart_mi=lambda o, m: False, plakalar=lambda g: set(),
                      yaz=lambda s: None, acik=False)
    e.al(None, [takip.Olay("ICERIDE", _gec_iz(1), T0), takip.Olay("GIRDI", _gec_iz(2), T0)],
         100.0)
    assert gelen == [("GIRDI", True), ("ICERIDE", True)], gelen
    assert e.kapi_yakin(104.9, 5.0) and not e.kapi_yakin(105.1, 5.0)
    # Kart da (bekletilip gönderilen) kapı olayıdır; içeride olayı tek başına değil.
    gelen.clear()
    e = takip.Gecitci(gonder=gonder, kart_mi=lambda o, m: o.tur == "KAPIDA_KAYBOLDU",
                      plakalar=lambda g: set(), yaz=lambda s: None, acik=True)
    e.al(None, [takip.Olay("ICERIDE", _gec_iz(3), T0)], 100.0)
    assert gelen == [("ICERIDE", False)], gelen
    # Kart bekletilir (karenin sonunda çözülür); içeride olayı geldiğinde kapı
    # yine "yakın"dır — köprü soruyu erteler, kart önce gider.
    e.al(None, [takip.Olay("ICERIDE", _gec_iz(4), T0),
                takip.Olay("KAPIDA_KAYBOLDU", _gec_iz(5), T0)], 101.0)
    assert sorted(gelen[1:]) == [("ICERIDE", True), ("KAPIDA_KAYBOLDU", True)], gelen


def test_gecit_kapi_yakin_bekleyen_kartta():
    # 1.4.7 F5: Gecitci bir kartı bekletirken (aynı geçişteki izin kararı)
    # kapı "yakın" sayılır — 5 sn geçse de; kart gidince 5 sn sonra değil.
    s = _isin(GecSahne(_takipci()))
    s.kare([])
    s.kare([A(350, 760, 500, 800, 0.46)])                    # parça
    s.kare([])
    bekleyen = _arac(200, 600)                               # kapı alanında durur
    while "TEK_KARE" not in s.turler() and s.mono < 200:
        s.kare([bekleyen])
    assert s.giden() == [], "parça bekletiliyor"
    s.bekle(10.0, [bekleyen])
    assert s.giden() == [] and s.e.kapi_yakin(s.mono, 5.0)
    s.e.birak(s.mono)
    assert s.giden() == ["TEK_KARE"], s.giden()
    assert not s.e.kapi_yakin(s.mono + 5.1, 5.0)


def _kutulu_iz(no, kutular, gorunum=1, plakalar=None):
    """Elle kurulan araç izi: kutular [(mono, kutu)], doğumu ilk kutunun anı."""
    o = takip.Olcum(1, kutular[0][0], T0, np.zeros((4, 4, 3), np.uint8),
                    np.zeros((120, 160), np.uint8), [], [])
    z = takip.Iz(no, "arac", kutular[0][1], o, _Gecis(), "kapi", True)
    for m, k in kutular:
        z.kutu_ekle(m, k)
    z.gorunum_no = gorunum
    if plakalar:
        z.gecis.plakalar = set(plakalar)
    return z


def _ters_parca(gorunum=4, dogum_sonra=3.0, yer=(260, 650, 380, 760), plakalar=None,
                cikti_kart=False):
    """
    Araç (iz 1) alt kenardan ÇIKTI (karar ele alındı, an 100); `dogum_sonra`
    sn sonra kutusunun içinde doğan plakasız parça (iz 2) GİRDİ kartı.
    """
    gonderilen, satirlar = [], []
    e = takip.Gecitci(
        gonder=lambda o, m: gonderilen.append(o.tur) or True,
        kart_mi=lambda o, m: o.tur != "CIKTI" or cikti_kart,
        plakalar=lambda g: getattr(g, "plakalar", set()), yaz=satirlar.append, acik=True)
    arac_kutu = [(97.0 + i * 0.3, (200 - i * 5, 600 + i * 10, 500 - i * 5, 800)) for i in range(10)]
    r = _kutulu_iz(1, arac_kutu, gorunum=12)
    e.al(None, [takip.Olay("CIKTI", r, T0)], 100.0)
    d = 100.0 + dogum_sonra
    p = _kutulu_iz(2, [(d + i * 0.3, (yer[0], yer[1] - i * 8, yer[2], yer[3] - i * 8))
                       for i in range(4)], gorunum=gorunum, plakalar=plakalar)
    e.al(None, [takip.Olay("GIRDI", p, T0)], d + 2.0)
    return gonderilen, satirlar


def test_gecit_ters_kisa_parca_ikiz():
    # 1.4.7 F8 (28.11 16:51, beyaz kamyonet çıkarken): 4 görünümlük plakasız
    # parça kamyonetin kutusunun içinde doğup içeri yürüdü — "GİRDİ" kartı
    # oldu. Ele alınmış bir ÇIKTI kararının kutusunda 25 sn içinde doğan,
    # en çok 4 görünümlük plakasız GİRDİ ikizdir: kart gitmez.
    gonderilen, satirlar = _ters_parca()
    assert gonderilen == ["CIKTI"], gonderilen
    assert len(satirlar) == 1 and "ikiz" in satirlar[0], satirlar
    # Şunlarda kart gider: 5 görünüm, plaka tahmini, kutunun dışında doğdu,
    # 25 sn'den sonra doğdu, önceki olay karar değil kart.
    for kw in (dict(gorunum=5), dict(plakalar={"35AB12"}), dict(yer=(1100, 100, 1250, 200)),
               dict(dogum_sonra=26.0), dict(cikti_kart=True)):
        gonderilen, satirlar = _ters_parca(**kw)
        assert gonderilen == ["CIKTI", "GIRDI"], (kw, gonderilen, satirlar)


def _karardan_sonra_parca(sn, **kw):
    """Araç çıktı (karar ele alındı); kararın `sn` saniye ardından kenarda plakasız parça."""
    s = _kuyruklu_cikis(GecSahne(_takipci(), **kw), tekerlek=False)
    s.bekle(6.0, [])                                         # ÇIKTI ~4 sn sonra
    assert s.giden() == ["CIKTI"], s.giden()
    karar = s.gonderilen[0][1]
    s.bekle(max(0.3, karar + sn - s.mono), [])
    s.kare([A(230, 760, 330, 800, 0.6)]).kare([A(236, 762, 336, 800, 0.6)])
    parca = _izler_ve_parca(s)[-1]
    s.bekle(8.0, [])
    return s, parca, parca.dogum_mono - karar


def test_gecit_ikiz_penceresi():
    # 1.4.6 C (sahibin kararı 25.11): 23–24.11'deki 7 ikizin 3'ü kararın 5–24
    # sn ARDINDAN kapıda doğup kapıda kayboldu (aracın kuyruğu sol kenarda,
    # 0.94–0.95 — B'nin eşiği tutmaz). Ele alınmış bir GİRDİ / ÇIKTI kararından
    # sonra IKIZ_SN (25) içinde doğan, plakası okunmamış KAPIDA_KAYBOLDU kartı
    # gönderilmez (emildi, klip yazılır).
    assert takip.GECIT_IKIZ_SN == 25.0
    for sn in (5.0, 20.0):
        s, parca, fark = _karardan_sonra_parca(sn)
        assert 0 < fark <= 25.0, fark
        assert s.giden() == ["CIKTI"], (sn, s.giden())
        assert len(s.sayildi()) == 1 and "ikiz" in s.sayildi()[0], s.satirlar
        assert [(p.tur, r.tur) for p, r, _ in s.birakilan] == [("KAPIDA_KAYBOLDU", "CIKTI")]
    # Pencerenin dışı: kart gider.
    s, _, fark = _karardan_sonra_parca(30.0)
    assert fark > 25.0, fark
    assert s.giden() == ["CIKTI", "KAPIDA_KAYBOLDU"], s.giden()
    # Pencere kapalı (IKIZ_SN=0): kart gider.
    s, _, _ = _karardan_sonra_parca(5.0, ikiz_sn=0)
    assert s.giden() == ["CIKTI", "KAPIDA_KAYBOLDU"], s.giden()


def test_gecit_ikiz_penceresi_plakali_parcayi_ve_karti_saymaz():
    # Parçanın plakası okunduysa (tahmin de) başka araç olabilir: kart gider.
    s = _kuyruklu_cikis(GecSahne(_takipci()), tekerlek=False)
    s.bekle(6.0, [])
    karar = s.gonderilen[0][1]
    s.bekle(max(0.3, karar + 5.0 - s.mono), [])
    s.kare([A(230, 760, 330, 800, 0.6)]).kare([A(236, 762, 336, 800, 0.6)])
    _izler_ve_parca(s)[-1].gecis.plakalar = {"35CD2"}
    s.bekle(8.0, [])
    assert s.giden() == ["CIKTI", "KAPIDA_KAYBOLDU"], s.giden()
    # Önceki olay KART idiyse (karar değil): ikiz sayılmaz, kart gider.
    s, _, _ = _karardan_sonra_parca(5.0, kart=lambda o: True)
    assert s.giden() == ["CIKTI", "KAPIDA_KAYBOLDU"], s.giden()


def test_gecit_aracla_ayni_karede_gorulen_parca_sayilir():
    # 21.11 18:10:39: lastik çıkan araçla AYNI karelerde, aracın kutusunun
    # içinde görüldü (Emici'nin bilinen sınırı) — aynı geçiş, kartı gitmez.
    s = _isin(GecSahne(_takipci()))
    park = _arac(900, 150)
    s.kare([park]).bekle(3.0, [park])
    _yol(s, (900, 150), (200, 600), adim=10)
    s.kare([A(200, 650, 500, 800, 0.8), A(230, 760, 330, 800, 0.6)])
    s.kare([A(200, 700, 500, 800, 0.7), A(236, 762, 336, 800, 0.6)])
    s.kare([A(242, 762, 342, 800, 0.6)])
    s.bekle(8.0, [])
    assert sorted(s.turler()) == ["CIKTI", "KAPIDA_KAYBOLDU"], s.turler()
    assert s.giden() == ["CIKTI"], s.giden()
    assert len(s.sayildi()) == 1, s.satirlar


def test_gecit_kenarin_baska_yerindeki_parca_sayilmaz():
    # Araç alt kenarın solundan (x 200–500) çıktı; parça aynı kenarın başka
    # yerinde (x 600–700): aynı araç değil.
    s = _kuyruklu_cikis(GecSahne(_takipci()), tekerlek=False)
    s.kare([A(600, 760, 700, 800, 0.6)]).kare([A(606, 762, 706, 800, 0.6)])
    s.bekle(8.0, [])
    assert s.giden() == ["CIKTI", "KAPIDA_KAYBOLDU"], s.giden()


def test_gecit_farkli_plakalari_birlestirmez():
    # Parçanın plakası (emin ya da tahmin) gerçek izde yoksa iki araçtır.
    for r_pl, p_pl, emilir in ((set(), set(), True), ({"34AB1"}, {"34AB1"}, True),
                               ({"34AB123"}, {"34AB128"}, True),     # bir karakter: aynı
                               ({"34AB1"}, {"35CD2"}, False), (set(), {"35CD2"}, False)):
        s = _kuyruklu_cikis(GecSahne(_takipci()))
        cikan, parca = _izler_ve_parca(s)[-2:]
        assert parca.gorulme == 2 and cikan.gorulme > 10, (cikan, parca)
        cikan.gecis.plakalar, parca.gecis.plakalar = r_pl, p_pl
        s.bekle(8.0, [])
        beklenen = ["CIKTI"] if emilir else ["CIKTI", "KAPIDA_KAYBOLDU"]
        assert s.giden() == beklenen, (r_pl, p_pl, s.giden())


def test_gecit_motosiklet_karti_birlestirilmez():
    # Motosiklet sınıfı kart (puanı 1.4.4'ün 0.70'ini geçmiş) hiç bekletilmez,
    # hiç düşürülmez: aracın yanından geçen gerçek bir motosiklet olabilir.
    s = _kuyruklu_cikis(GecSahne(_takipci()))
    _izler_ve_parca(s)[-1].gecis.arac_sinif = arac.MOTOSIKLET
    s.bekle(8.0, [])
    assert s.giden() == ["CIKTI", "KAPIDA_KAYBOLDU"], s.giden()


def test_gecit_ele_alinmayan_karar_parcayi_dusurmez():
    # Gerçek izin kararı hiçbir şey göndermediyse (araç puanı düşük) parça
    # tek kanıttır: kartı kalır.
    s = _kuyruklu_cikis(GecSahne(_takipci(), ele_alindi=lambda o: o.tur != "CIKTI"))
    s.bekle(8.0, [])
    assert s.giden() == ["CIKTI", "KAPIDA_KAYBOLDU"], s.giden()


def test_gecit_iki_kart_adayi_tek_kart():
    # Parçanın ardından kenarda doğan iz de kapıda kayboldu (yönü yok): ikisi
    # aynı geçiş, hiçbiri ele alınmadı — BİR kart gider (en çok görüleni).
    s = _isin(GecSahne(_takipci()))
    s.kare([])
    s.kare([A(350, 760, 500, 800, 0.46)])
    s.kare([])
    s.kare([A(200, 600, 500, 800, 0.8)]).kare([A(190, 590, 490, 790, 0.8)])
    s.bekle(8.0, [])
    assert sorted(s.turler()) == ["KAPIDA_KAYBOLDU", "TEK_KARE"], s.turler()
    assert s.giden() == ["KAPIDA_KAYBOLDU"], s.giden()
    assert [(p.tur, r.tur) for p, r, _ in s.birakilan] == [("TEK_KARE", "KAPIDA_KAYBOLDU")]


def _iki_aday(s, tek_pl=set(), kayip_pl=set()):
    """test_gecit_iki_kart_adayi_tek_kart'ın sahnesi, izlere plaka metinleriyle."""
    s = _isin(s)
    s.kare([])
    s.kare([A(350, 760, 500, 800, 0.46)])
    s.kare([])
    s.kare([A(200, 600, 500, 800, 0.8)])
    for z in s.t.izler:
        z.gecis.plakalar = tek_pl if z.dogum_kutu[0] == 350 else kayip_pl
    s.kare([A(190, 590, 490, 790, 0.8)])
    s.bekle(8.0, [])
    assert sorted(s.turler()) == ["KAPIDA_KAYBOLDU", "TEK_KARE"], s.turler()
    return s


def test_gecit_plaka_tahmini_olan_aday_gider():
    # Aynı geçişin iki kart adayından plaka tahmini olanı gider (az görülse de).
    s = _iki_aday(GecSahne(_takipci()), tek_pl={"34ABC123"})
    assert s.giden() == ["TEK_KARE"], s.giden()


def test_gecit_farkli_plakali_iki_aday_iki_kart():
    # İki adayın da plakası var ve ayrı: iki araç — ikisi de gider.
    s = _iki_aday(GecSahne(_takipci()), tek_pl={"34ABC123"}, kayip_pl={"35DEF456"})
    assert sorted(s.giden()) == ["KAPIDA_KAYBOLDU", "TEK_KARE"], s.giden()
    # Bir karakter farkı: aynı araç — bir kart (ikisinde de plaka var: çok görülen).
    s = _iki_aday(GecSahne(_takipci()), tek_pl={"34ABC123"}, kayip_pl={"34ABC128"})
    assert s.giden() == ["KAPIDA_KAYBOLDU"], s.giden()


def test_gecit_bekleyen_kart_karari_degisirse_yeniden_bakilir():
    # Bekletilen olay artık kart değilse (iz emin plaka kazandı, 60 sn kuralı)
    # bırakılırken kart diye değil, yeni kararıyla gider.
    s, son = _parcali_giris(GecSahne(_takipci(), ele_alindi=lambda o: o.tur != "GIRDI"),
                            adim=20)
    parca = next(o for o in s.olaylar if o.tur == "TEK_KARE")
    assert s.giden() == []
    parca.iz.gecis.kart = False
    s.kare([son])
    assert s.giden() == ["TEK_KARE"], s.giden()       # aracı beklemeden
    s.bekle(3.0, [son]).bekle(8.0, [])
    assert sorted(s.giden()) == ["GIRDI", "TEK_KARE"], s.giden()
    assert s.sayildi() == []


def test_gecit_kenara_degmeyen_tek_kare_hemen_gider():
    # Yanında aynı geçişten iz olmayan tek kare: bekletilmeden gider.
    s = _isin(GecSahne(_takipci()))
    s.kare([])
    s.kare([_arac(100, 520)])
    s.bekle(6.0, [])
    assert s.gonderilen == s.uretilen and s.giden() == ["TEK_KARE"], s.giden()


def test_gecit_karar_bellegi_altmis_saniye():
    # Ele alınmış karar EMME_HAFIZA_SN hatırlanır; daha sonraki olaya sayılmaz.
    s = _kuyruklu_cikis(GecSahne(_takipci()), tekerlek=False)
    s.bekle(8.0, [])
    assert s.giden() == ["CIKTI"]
    s.e.al(s.t, [], s.mono + takip.EMME_HAFIZA_SN + 1)
    assert s.e._yonlu == [], s.e._yonlu


# Elle kurulan izler: ayni_gecis kuralının parçaları (kutu geçmişi + olay türü).

def _tarihli_iz(no, kutular, tur_sinif=2):
    """İz, kutu geçmişiyle: kutular = [(mono, (x1, y1, x2, y2)), ...]."""
    m0, k0 = kutular[0]
    o = takip.Olcum(0, m0, T0, np.zeros((4, 4, 3), np.uint8), np.zeros((120, 160), np.uint8),
                    [], [])
    z = takip.Iz(no, "arac", A(*k0, 0.8), o, _Gecis(), "kapi", True)
    for m, k in kutular:
        z.kutu_ekle(m, A(*k, 0.8, tur_sinif))
    z.son_mono, z.kutu = kutular[-1][0], A(*kutular[-1][1], 0.8)
    return z


def _cikan_arac():
    """Alt kenara doğru inen araç: üç kare, 0.3 sn arayla (10.0 / 10.3 / 10.6)."""
    return _tarihli_iz(1, [(10.0, (200, 600, 500, 800)), (10.3, (200, 650, 500, 800)),
                           (10.6, (200, 700, 500, 800))])


def test_ayni_gecis_ayni_karelerde_icinde():
    r = _cikan_arac()
    p = _tarihli_iz(2, [(10.3, (230, 760, 330, 800)), (10.6, (236, 762, 336, 800))])
    assert takip.ayni_gecis(p, r, "KAPIDA_KAYBOLDU", "CIKTI")
    assert takip.ayni_gecis(r, p, "CIKTI", "KAPIDA_KAYBOLDU"), "bakışımlı"
    # Plakasız ÇIKTI (16:30 türü) de aynı karelerde içerdeyse aynı geçiş.
    assert takip.ayni_gecis(p, r, "CIKTI", "CIKTI")
    # Ters yönler (giren / çıkan) asla aynı geçiş değildir.
    assert not takip.ayni_gecis(p, r, "GIRDI", "CIKTI")


def test_ayni_gecis_karsilasan_araclar_degil():
    # İki araç kapıda karşılaştı: aynı karelerde kutuları çok örtüşüyor ama
    # ters yöne gidiyorlar — iki araç.
    a = _tarihli_iz(1, [(10.0, (300, 300, 600, 500)), (10.3, (320, 300, 620, 500)),
                        (10.6, (340, 300, 640, 500))])
    b = _tarihli_iz(2, [(10.0, (360, 300, 660, 500)), (10.3, (340, 300, 640, 500)),
                        (10.6, (320, 300, 620, 500))])
    assert not takip.ayni_gecis(a, b, "KAPIDA_KAYBOLDU", "TEK_KARE")


def test_ayni_gecis_ters_yurume_tek_kareye_bakmaz():
    # 1.4.11 (25.12 18:17): aracın iki izi yalnızca iki karede birlikte
    # görüldü; o karelerin birinde kutunun biri bir an sıçramıştı — "ters
    # yürüyorlar" sayıldı, plakalı çıkışın yanına plakasız kart açıldı.
    b = _tarihli_iz(1, [(9.0, (0, 0, 750, 500)), (10.0, (0, 2, 755, 498)), (10.3, (0, 0, 753, 502)),
                        (10.6, (0, 4, 777, 502)), (14.0, (0, 0, 760, 493)), (14.4, (0, 4, 766, 490)),
                        (15.0, (116, 0, 763, 331)), (15.2, (0, 1, 760, 487))])
    k = _tarihli_iz(2, [(9.6, (0, 149, 226, 499)), (10.0, (0, 180, 306, 499)), (10.2, (0, 157, 314, 503)),
                        (11.0, (0, 166, 263, 501)), (13.8, (0, 218, 317, 498)), (15.0, (0, 154, 218, 485))])
    assert takip.ayni_gecis(b, k, "CIKTI", None) and takip.ayni_gecis(k, b, "CIKTI", "CIKTI")


def test_ayni_gecis_ayni_karelerde_icinde_degilse_degil():
    # Aynı karelerde görülen ama çoğu karede ötekinin içinde OLMAYAN iki şey.
    r = _cikan_arac()
    p = _tarihli_iz(2, [(10.0, (600, 600, 700, 700)), (10.3, (230, 760, 330, 800)),
                        (10.6, (650, 650, 750, 750))])
    assert not takip.ayni_gecis(p, r, "KAPIDA_KAYBOLDU", "CIKTI")


def test_ayni_gecis_kuyruk_ve_bas():
    r = _cikan_arac()
    kuyruk = _tarihli_iz(2, [(12.1, (230, 760, 330, 800)), (12.4, (236, 762, 336, 800))])
    assert takip.ayni_gecis(kuyruk, r, "KAPIDA_KAYBOLDU", "CIKTI")         # 1.5 sn sonra
    gec = _tarihli_iz(3, [(13.7, (230, 760, 330, 800)), (14.0, (236, 762, 336, 800))])
    assert not takip.ayni_gecis(gec, r, "KAPIDA_KAYBOLDU", "CIKTI")        # 3.1 sn sonra
    # Kuyruk/baş yalnızca yönü bilinmeyen olayla: iki yönlü olay ardışık
    # görüldüyse iki araçtır (öndeki çıktı, arkadaki çıktı).
    assert not takip.ayni_gecis(kuyruk, r, "CIKTI", "CIKTI")
    # Baş: parça aracın doğumundan 0.6 sn önce, aracın ilk kutusunun içinde.
    bas = _tarihli_iz(4, [(9.4, (350, 760, 500, 800))])
    assert takip.ayni_gecis(bas, r, "TEK_KARE", "CIKTI")
    # Başka yerde (kenarın öbür ucu): değil.
    uzak = _tarihli_iz(5, [(12.1, (600, 760, 700, 800)), (12.4, (606, 762, 706, 800))])
    assert not takip.ayni_gecis(uzak, r, "KAPIDA_KAYBOLDU", "CIKTI")
    # İçeri yürüyen (aracın gidişine ters) kuyruk: arkadan gelen başka araç.
    iceri = _tarihli_iz(6, [(12.1, (300, 750, 420, 800)), (12.4, (300, 730, 420, 780))])
    assert not takip.ayni_gecis(iceri, r, "KAPIDA_KAYBOLDU", "CIKTI")


def test_bekleyen_iz():
    # Parça, aynı geçişten KARARSIZ bir iz varken bekletilir. Kapıda / bariyerde
    # duran araç bekler; otoparkın derininde çoktan park etmiş araç beklemez.
    z = _cikan_arac()
    m = 20.0
    assert takip.bekleyen_iz(z, m)                                         # yürüyor
    z.duruyor = True
    z.dogum_mono = m - takip.TUTMA_EN_COK_SN - 1
    assert not takip.bekleyen_iz(z, m), "park etmiş"
    z.kapida = True
    assert takip.bekleyen_iz(z, m), "kapıda duruyor (bariyer)"
    z.kapida, z.gecti_mono = False, m - 5
    assert takip.bekleyen_iz(z, m), "kapıdan geçti, kararı bekliyor"
    z.giris_karari = True
    assert not takip.bekleyen_iz(z, m), "karar verildi"
    z.giris_karari, z.gecti_mono = False, None
    z.dogum_mono = m - 3
    assert takip.bekleyen_iz(z, m), "yeni doğdu"
    z.kaynak = "plaka"
    assert not takip.bekleyen_iz(z, m), "plaka izi araç değildir"


def test_kutu_gecmisi_ilk_ve_son():
    z = _tarihli_iz(1, [(float(i), (i, 0, i + 10, 10)) for i in range(300)])
    g = z.kutu_gecmisi()
    monolar = [m for m, _ in g]
    assert monolar == sorted(set(monolar)), "sıralı, tekrarsız"
    assert monolar[:takip.GECMIS_ILK] == [float(i) for i in range(takip.GECMIS_ILK)]
    assert monolar[-1] == 299.0 and len(g) == takip.GECMIS_ILK + takip.GECMIS_SON


# ------------------------- 1.4.3 PARK_GORUNUR: olay yalnızca alana girmiş izden --
# Kırpma alanı (mavi) sağ altı dışarıda bırakır: orası park yeri. Kapı (sarı)
# alanın içinde. Modeller dışarıyı da görür; dışarıda doğup hiç alana / kapıya
# girmeyen iz olay vermez, not düşmez, hareket etmedikçe kare istemez.
ALAN_SAG = [(0, 0), (1600, 0), (1600, 300), (800, 300), (800, 800), (0, 800)]
# Kapının hemen üstü dışarıda (DURAN'ın çapası (300, 380) alanın 40 px dışı).
ALAN_ALT = [(0, 420), (1600, 420), (1600, 800), (0, 800)]


def test_alan_yoksa_her_iz_alanda():
    s = _isin(Sahne(_takipci(alan=None)))
    son = _yol(s, (50, 600), (900, 150), adim=10)
    s.kare([_arac(1300, 100)])
    s.bekle(2.5, [son, _arac(1300, 100)])
    assert s.turler().count("GIRDI") == 1, s.turler()
    assert s.t.izler and all(z.alanda for z in s.t.izler), s.t.izler


def test_alana_hic_girmeyen_iz_olay_vermez():
    # Bugün (alan yok): park yerinde yer değiştirirken kaybolan araç ICERIDE.
    for alan, beklenen in ((None, ["ICERIDE"]), (ALAN_SAG, [])):
        s = _isin(Sahne(_takipci(alan=alan)))
        _yol(s, (1000, 500), (820, 500), adim=6)              # çapa (1150, 700) → (970, 700)
        s.bekle(6.0, [])
        assert s.turler() == beklenen, (alan, s.turler())
        assert s.t.kararsiz_al() == [], alan
    # İki karede görülüp kaybolan (hareket bölümü yok): bugün "otopark" notu.
    for alan, beklenen in ((None, ["otopark"]), (ALAN_SAG, [])):
        s = _isin(Sahne(_takipci(alan=alan)))
        s.kare([_arac(1000, 500)]).kare([_arac(990, 500)])
        s.bekle(6.0, [])
        assert s.turler() == [], (alan, s.turler())
        assert _yerler(s) == beklenen, alan


def test_alan_disinda_park_kapi_kipirdasa_da_girdi_degil():
    for alan in (None, ALAN_ALT):
        s = _isin(Sahne(_takipci(alan=alan)))
        s.kare([])
        _kapidan_gorulmeden_gecer(s)
        a = _arac(*DURAN)
        s.kare([a]).bekle(3.0, [a])
        if alan is None:
            assert s.turler() == ["GIRDI"], s.turler()        # bugünkü A4 kuralı
            continue
        assert "GIRDI" not in s.turler(), s.turler()
        iz = s.t.izler[0]
        assert not iz.kapidan_dogdu and not iz.alanda, iz
        son = _yol(s, DURAN, (900, 400), adim=8)               # sonra alana sürüp durdu
        s.bekle(3.0, [son])
        assert "GIRDI" not in s.turler(), s.turler()
        assert iz.alanda and not iz.kapidan_dogdu, iz


def test_alan_disinda_dogan_hiz_kurali_girdi_degil():
    # İkinci görülmede kapıdan uzaklaşıyor, bir kare öncesi kapıda (1.4.1 hız
    # kuralı): bugün GİRDİ. Alanın dışında doğduysa (gece farlarını yakan park
    # aracı) kapıdan geldi sayılmaz.
    # Sonra durmadan alana sürüp orada duruyor (olay alanda verilir).
    for alan in (None, ALAN_ALT):
        s = _isin(Sahne(_takipci(alan=alan)))
        s.kare([])
        s.kare([_arac(150, 180)])                              # çapa (300, 380)
        s.kare([_arac(150, 80)])                               # çapa (300, 280)
        son = _yol(s, (150, 80), (900, 400), adim=8)            # çapa (1050, 600): alanda
        s.bekle(3.0, [son])
        if alan is None:
            assert s.turler() == ["GIRDI"], s.turler()
        else:
            assert "GIRDI" not in s.turler() and s.t.izler[0].alanda, s.turler()


def test_alan_disindan_gelip_kapidan_cikan_cikti():
    s = _isin(Sahne(_takipci(alan=ALAN_SAG)))
    p = _arac(1100, 400)                                       # çapa (1250, 600): alanın dışı
    s.kare([p]).bekle(3.0, [p])
    assert not s.t.izler[0].alanda
    _yol(s, (1100, 400), (60, 600), adim=12)                   # maviden sarıya, alt kenara
    s.bekle(6.0, [])
    assert s.turler() == ["CIKTI"], s.turler()


def test_kapidan_girip_alan_disindan_gecen_girdi():
    # Sahibin derdi: boşken giren araç mavinin dışından geçip orada duruyor.
    s = _isin(Sahne(_takipci(alan=ALAN_SAG)))
    son = _yol(s, (50, 600), (1000, 350), adim=10)             # son çapa (1150, 550): dışarıda
    s.bekle(3.0, [son])
    assert s.turler() == ["GIRDI"], s.turler()
    assert s.olaylar[0].iz.alanda


def test_kapi_alanin_disinda_da_alandir():
    # Kapı (sarı) mavinin dışına taşabilir: kapıda doğup kapıda kaybolan araç
    # yine kart olur (alan = mavi ∪ sarı).
    s = _isin(Sahne(_takipci(alan=[(0, 0), (1600, 0), (1600, 440), (0, 440)])))
    s.kare([])
    _yol(s, (150, 480), (60, 600), adim=3)                   # çapa (300, 680) → kenar
    s.bekle(6.0, [])
    assert s.turler() == ["KAPIDA_KAYBOLDU"], s.turler()


def test_alan_disindaki_iz_kare_istemez():
    s = _isin(Sahne(_takipci(alan=ALAN_SAG)))
    p = _arac(1100, 400)
    s.kare([p])
    assert not s.t.kare_istiyor(), "dışarıda yeni doğan, kıpırdamayan iz kare istemez"
    s.bekle(3.0, [p])
    assert not s.t.kare_istiyor(), "dışarıda duran"
    s.kare([])
    assert s.t.izler[0].kacirma == 1 and not s.t.kare_istiyor(), "dururken kaçırılan"
    s.bekle(2.0, [])
    assert s.t.izler[0].durum == "kayip" and not s.t.kare_istiyor(), "dururken kaybolan"
    s = _isin(Sahne(_takipci(alan=ALAN_SAG)))
    _yol(s, (1300, 450), (1000, 450), adim=6)                  # dışarıda belirgin hareket
    assert s.t.kare_istiyor(), "dışarıda yürüyen iz kare ister"
    s = _isin(Sahne(_takipci(alan=ALAN_SAG)))
    s.kare([_arac(300, 100)])                                  # alanda yeni iz (bugünkü gibi)
    assert s.t.kare_istiyor()


def _genis(k, pay=0.25):
    w, h = k[2] - k[0], k[3] - k[1]
    return (k[0] - pay * w, k[1] - pay * h, k[2] + pay * w, k[3] + pay * h)


def _yakin(a, b) -> bool:
    return len(a) == len(b) and all(
        all(abs(float(x) - float(y)) < 1e-6 for x, y in zip(k, m)) for k, m in zip(a, b))


def test_okunacak_kutular():
    s = _isin(Sahne(_takipci(alan=ALAN_SAG)))
    assert s.t.okunacak_kutular(s.mono) == ()
    a = _arac(300, 100)
    s.kare([a])
    kutular = s.t.okunacak_kutular(s.mono)
    assert _yakin(kutular, [_genis((300, 100, 600, 300))]), kutular
    assert all(isinstance(v, float) for k in kutular for v in k), kutular
    s.bekle(3.0, [a])
    assert s.t.okunacak_kutular(s.mono) == (), "duran araç okunmaz"
    s = _isin(Sahne(_takipci(alan=ALAN_SAG)))
    s.kare([_arac(1100, 400)])
    assert s.t.okunacak_kutular(s.mono) == (), "dışarıda kıpırdamamış iz okunmaz"
    son = _yol(s, (1300, 450), (1000, 450), adim=6)
    assert _yakin(s.t.okunacak_kutular(s.mono), [_genis(tuple(son[:4]))]), \
        s.t.okunacak_kutular(s.mono)
    s = _isin(Sahne(_takipci(alan=ALAN_SAG)))
    pk = _pk(300, 100)                                         # gövdesiz plaka izi
    s.kare([], [pk])
    assert _yakin(s.t.okunacak_kutular(s.mono), [_genis((pk.x1, pk.y1, pk.x2, pk.y2))]), \
        s.t.okunacak_kutular(s.mono)


def test_park_bellegi_alanda_bilgisini_tasir():
    s = _isin(Sahne(_takipci(alan=ALAN_SAG)))
    s.kare([_arac(300, 100)])                                  # alanda doğdu
    son = _yol(s, (300, 100), (1100, 400), adim=8)             # alanın dışına park etti
    s.bekle(3.0, [son])
    s.bekle(6.0, [])                                           # önünden kamyon geçti
    assert not s.t.izler and len(s.t.park) == 1
    s.kare([son])
    assert len(s.t.izler) == 1 and s.t.izler[0].alanda, "park belleği 'alandaydı' bilgisini taşır"
    # Hiç alana girmemiş park aracı bellekten yine "alanda değil" döner.
    s = _isin(Sahne(_takipci(alan=ALAN_SAG)))
    p = _arac(1100, 400)
    s.kare([p]).bekle(3.0, [p]).bekle(6.0, [])
    assert not s.t.izler and len(s.t.park) == 1
    s.kare([p])
    assert len(s.t.izler) == 1 and not s.t.izler[0].alanda, s.t.izler


def test_degisti_tetik_grisine_bakar():
    # PARK_GORUNUR: izci maskesiz griyle ölçer (Olcum.gri), ama köprünün her
    # karedeki hareket tetiği maskeli griyle sorar — karşılaştırma maskeli olanla
    # (Olcum.tetik_gri); yoksa alanın dışı her karede "değişti" derdi.
    t = _takipci()
    acik = np.full((120, 160), 50, np.uint8)
    maskeli = np.full((120, 160), 114, np.uint8)
    o = takip.Olcum(1, 100.0, T0, np.zeros((4, 4, 3), np.uint8), acik, [], [], maskeli)
    t.guncelle(o)
    assert t.son_gri is acik, "izcinin kendi ölçüsü maskesiz griyle"
    assert not t.degisti(maskeli.copy())
    assert t.degisti(acik.copy()), "tetik maskeli olana göre"
    assert not t._plakaci.degisti(maskeli.copy()), "plaka izcisi de tetik grisini alır"
    # tetik_gri verilmezse (bugün) gri ikisi birden.
    t = _takipci()
    t.guncelle(takip.Olcum(1, 100.0, T0, np.zeros((4, 4, 3), np.uint8), acik, [], []))
    assert not t.degisti(acik.copy()) and t.degisti(maskeli.copy())


def test_devral_alanda_bilgisini_birlestirir():
    o = takip.Olcum(1, 100.0, T0, np.zeros((4, 4, 3), np.uint8), np.zeros((120, 160), np.uint8),
                    [], [])
    p = takip.Iz(1, "plaka", _arac(300, 100), o, _Gecis(), "kapi", True)
    z = takip.Iz(2, "arac", _arac(300, 100), o, _Gecis(), "yard", False)
    assert z.alanda and p.alanda, "kurucu varsayılanı: alanda (alan yok = her yer)"
    p.alanda, z.alanda = True, False
    z.devral(p)
    assert z.alanda


def test_devral_giris_kartini_tasir():
    # 1.4.7 F4: plakasız GİRDİ kartının kimliği izde durur (yeni izde yok);
    # plaka izinin yerini alan araç izi onu taşır — çıkışı kartı bulsun.
    o = takip.Olcum(1, 100.0, T0, np.zeros((4, 4, 3), np.uint8), np.zeros((120, 160), np.uint8),
                    [], [])
    p = takip.Iz(1, "plaka", _arac(300, 100), o, _Gecis(), "kapi", True)
    z = takip.Iz(2, "arac", _arac(300, 100), o, _Gecis(), "yard", False)
    assert p.giris_karti is None and z.giris_karti is None
    p.giris_karti = "kart-1"
    z.devral(p)
    assert z.giris_karti == "kart-1", z.giris_karti


def test_iz_en_iyi_kutunun_sinifini_tutar():
    # 1.4.3 (2026-11-20): kararın motosiklet eşiği ve kayıt satırı izin EN
    # İYİ kutusunun sınıfına bakar (arac_max ile birlikte değişir).
    s = _isin(Sahne(_takipci()))
    s.kare([A(900, 100, 1200, 300, 0.45, 3)])
    g = s.t.izler[0].gecis
    assert (g.arac_max, g.arac_sinif) == (0.45, 3), vars(g)
    s.kare([A(905, 100, 1205, 300, 0.40, 2)])            # daha zayıf: sınıf değişmez
    assert (g.arac_max, g.arac_sinif) == (0.45, 3), vars(g)
    s.kare([A(910, 100, 1210, 300, 0.70, 2)])
    assert (g.arac_max, g.arac_sinif) == (0.70, 2), vars(g)


def test_devral_sinifi_tasir():
    o = takip.Olcum(1, 100.0, T0, np.zeros((4, 4, 3), np.uint8), np.zeros((120, 160), np.uint8),
                    [], [])
    p = takip.Iz(1, "plaka", _arac(300, 100), o, _Gecis(), "kapi", True)
    z = takip.Iz(2, "arac", _arac(300, 100), o, _Gecis(), "yard", False)
    z.gecis.arac_max, z.gecis.arac_sinif = 0.5, 3
    z.devral(p)
    assert (z.gecis.arac_max, z.gecis.arac_sinif) == (0.5, 3), vars(z.gecis)
    # Plaka izinin geçişi daha yüksek puanı zaten taşıyorsa onunki kalır.
    p = takip.Iz(3, "plaka", _arac(300, 100), o, _Gecis(), "kapi", True)
    p.gecis.arac_max, p.gecis.arac_sinif = 0.8, 2
    z = takip.Iz(4, "arac", _arac(300, 100), o, _Gecis(), "yard", False)
    z.gecis.arac_max, z.gecis.arac_sinif = 0.5, 3
    z.devral(p)
    assert (z.gecis.arac_max, z.gecis.arac_sinif) == (0.8, 2), vars(z.gecis)


# ------------------------------------- 1.4.4: kutu içinde kutu (21.11 16:30) --

# Sahadaki kapı alanı (kirpma_sunucu.SAHA_ONERISI["kapi"]) bu testlerin
# 1600 × 800 kırpıntısında; kart fotoğrafı 1280 × 505 idi (sx 1.25, sy 800/505).
SAHA_KAPI = [(0, 494), (1194, 590), (1124, 800), (0, 800)]
_SX, _SY = 1600 / 1280, 800 / 505


def _saha(x1, y1, x2, y2, skor, sinif=2):
    return A(x1 * _SX, y1 * _SY, x2 * _SX, y2 * _SY, skor, sinif)


def _kutu_icinde_kutu_sahnesi(suzgec, sahne=Sahne):
    """
    21.11 16:30 (35 ALN 793): araç sol alttan girer (burnu kırpıntının sol ve
    alt kenarında, kart fotoğrafındaki 0.93'lük kutu), otoparka geçer ve bilet
    fotoğrafındaki yerde durur. Bulucu HER karede bütün kutunun yanında onun
    içinde bir parça kutusu da verir. `suzgec`: kutuların izciye gitmeden
    önceki son hâli (köprüde arac.kutulari_coz'un döndürdüğü).
    """
    s = _isin(sahne(_takipci(kapi=SAHA_KAPI, dogum_esik=0.30)))
    bas, son = (0, 230, 330, 505), (407, 6, 823, 306)
    adim = 8
    for i in list(range(adim + 1)) + [adim] * 10:
        t = i / adim
        w = [bas[j] + (son[j] - bas[j]) * t for j in range(4)]
        butun = _saha(*w, 0.94)
        parca = _saha(w[0], w[1] + 0.3 * (w[3] - w[1]), w[0] + 0.5 * (w[2] - w[0]), w[3], 0.6)
        en, boy = butun.x2 - butun.x1, butun.y2 - butun.y1
        p = plaka.Kutu(butun.x1 + 0.35 * en, butun.y1 + 0.78 * boy,
                       butun.x1 + 0.65 * en, butun.y1 + 0.88 * boy, 0.9)
        s.kare(suzgec([butun, parca]), [p], cizim=[butun])
    s.bekle(8)
    return s


def test_kutu_icinde_kutu_ham_hali_iki_giris():
    # Sahadaki hata birebir: aynı anda kapıdan geçen, aynı karede duran İKİ
    # GİRDİ; plaka küçük kutunun izine gider, öteki plakasız kart olur. İzci
    # bu ham kutularla iki araç görür — düzeltme bulucuda (kutulari_coz).
    s = _kutu_icinde_kutu_sahnesi(lambda k: k)
    girdi = [o for o in s.olaylar if o.tur == "GIRDI"]
    assert len(girdi) == 2, s.turler()
    assert girdi[0].zaman == girdi[1].zaman, [o.zaman for o in girdi]
    assert sorted(bool(o.iz.gecis.yazilan) for o in girdi) == [False, True]


def test_kutu_icinde_kutu_birlesince_tek_giris_plakali():
    # 1.4.4: bulucunun birleştirmesinden geçen kutularla tek araç, tek GİRDİ,
    # plaka onda; kart yok.
    s = _kutu_icinde_kutu_sahnesi(arac.icerenleri_birlestir)
    assert s.turler() == ["GIRDI"], s.turler()
    assert s.olaylar[0].iz.gecis.yazilan


def test_kutu_icinde_kutu_gecitte_plakali_gider_kart_gitmez():
    # 1.4.5 A: bulucunun birleştirmesi kaçırsa da (parça 0.80 içermenin altında
    # kalsa da) iki GİRDİ aynı karelerde biri ötekinin içinde: aynı geçiş.
    # Plakalı olan gider; plakasızın kartı gitmez.
    s = _kutu_icinde_kutu_sahnesi(
        lambda k: k, sahne=lambda t: GecSahne(t, kart=lambda o: not o.iz.gecis.yazilan))
    assert s.turler() == ["GIRDI", "GIRDI"], s.turler()
    assert len(s.giden()) == 1 and s.gonderilen[0][0].iz.gecis.yazilan, s.giden()
    assert len(s.sayildi()) == 1, s.satirlar


def test_kutu_icinde_kutu_iki_plakasiz_tek_kart():
    # İkisi de kart olacaksa (plaka hiç okunmadı): geçiş başına BİR kart.
    s = _kutu_icinde_kutu_sahnesi(lambda k: k,
                                  sahne=lambda t: GecSahne(t, kart=lambda o: True))
    assert s.turler() == ["GIRDI", "GIRDI"], s.turler()
    assert s.giden() == ["GIRDI"], s.giden()
    assert len(s.birakilan) == 1, s.birakilan



# ------------------------------------- 1.4.5 C: ByteTrack eşlemesi (BYTE_ESLES) --

def _canli_araclar(t):
    return [z for z in t.izler if z.durum == "izleniyor" and z.kaynak == "arac"]


def _parca_sahnesi(byte_esles: bool):
    """
    Otoparkta sağa yürüyen araç (40 px / kare); sonra bir karede bulucu
    aracın gerçek kutusunu tahminin 150 px önünde (örtüşme 0.33), bir de
    doğum eşiğinin hemen altında (0.30) parça kutusunu tahminin üstünde
    (örtüşme 0.92) verir. Açgözlü eşleme — puanla harmanlanmış maliyet de —
    izi parçaya verir; gerçek kutu parçayla 0.33 örtüşür (KOPYA_IOU'nun
    altında) ve İKİNCİ iz doğar — ikiz kartın bir yolu.
    """
    t = _takipci(kapi=None, byte_esles=byte_esles)
    s = _isin(Sahne(t))
    x = 400
    for _ in range(6):
        x += 40
        s.kare([_arac(x, 100)])
    z = _canli_araclar(t)[0]
    p = z.tahmin(s.mono + 0.3)
    px, py = p[0], p[1]
    gercek = A(px + 150, py, px + 450, py + 200, 0.8)
    parca = A(px + 10, py + 10, px + 300, py + 200, 0.30)
    s.kare([gercek, parca])
    return t, z, gercek


def test_byte_yuksek_kutu_once_eslesir():
    # ByteTrack: önce yüksek puanlı kutular, düşük puanlı kutu yalnızca artan
    # izlere — iz gerçek kutuyla sürer, parça iz doğurmaz.
    t, z, gercek = _parca_sahnesi(byte_esles=True)
    canli = _canli_araclar(t)
    assert canli == [z], canli
    assert tuple(z.kutu[:4]) == tuple(gercek[:4]), (z.kutu, gercek)


def test_byte_kapaliyken_parca_ikinci_iz():
    # BYTE_ESLES=0: 1.4.4'ün açgözlü eşlemesi (bugünkü sahadaki davranış).
    t, z, _ = _parca_sahnesi(byte_esles=False)
    assert len(_canli_araclar(t)) == 2, _canli_araclar(t)


def test_byte_iki_kare_kacan_arac_ayni_iz():
    # Karanlıkta bulucu yürüyen aracı iki ölçülen karede kaçırır; üçüncüde
    # aracın gittiği yerde yine görür: aynı iz sürer, yeni iz doğmaz.
    for byte_esles in (True, False):
        t = _takipci(kapi=None, byte_esles=byte_esles)
        s = _isin(Sahne(t))
        x = 300
        for _ in range(5):
            x += 60
            s.kare([_arac(x, 100)])
        z = _canli_araclar(t)[0]
        s.kare([]).kare([])
        x += 180
        s.kare([_arac(x, 100)])
        assert _canli_araclar(t) == [z], (byte_esles, _canli_araclar(t))


def test_byte_karsilasan_iki_arac_izini_korur():
    # İki araç aynı şeritte karşılaşır (biri sağa, biri sola); kesiştikleri
    # karelerde izler yer değiştirmez.
    for byte_esles in (True, False):
        t = _takipci(kapi=None, byte_esles=byte_esles)
        s = _isin(Sahne(t))
        sag, sol = 200, 1100
        for _ in range(12):
            sag += 60
            sol -= 60
            s.kare([_arac(sag, 100), _arac(sol, 140)])
        canli = sorted(_canli_araclar(t), key=lambda z: z.id)
        assert len(canli) == 2, (byte_esles, canli)
        assert canli[0].kutu[0] > canli[1].kutu[0], (byte_esles, [z.kutu for z in canli])
        assert canli[0].hiz[0] > 0 > canli[1].hiz[0], (byte_esles, [z.hiz for z in canli])


# ------------------------------------------------- 1.4.8 N1 / N2 (29.11) --

class _OyGecis:
    """okuma.Gecis gibi: gerçek oylama (emin plaka sorulur) ve kilit."""

    def __init__(self):
        self.oylama = plaka.Oylama(k_oy=2, oran=0.6, tek_esik=0.99, m_kutu=2)
        self.kilit = threading.Lock()


def _yaz_oy(gecis, kirpik, zaman, gorunum, olcumler):
    for _k, _ in olcumler:
        gecis.oylama.kutu(zaman, gorunum)
        gecis.oylama.okuma("34PJY918", 0.99, zaman, gorunum)


def _devir_sahnesi(park_sn: float, ikinci: bool = False, kalir: bool = False):
    """
    29.11 22:54 (34PJY918): araç otopark içinde yürüdü, plakası emin okundu,
    durdu (iz 3313, "otopark içinde hareket"). Dönerken başka biçimde
    görüldü: yeni iz (3473) eski izin kutusunda doğdu, 0 plaka kutusuyla
    kapıdan çıktı → plakasız kart, bilet açık kaldı. `park_sn`: durduktan
    sonra yeni izin doğmasına kadar. `ikinci`: yanında, yeni izin doğduğu
    karede görülen ikinci plakalı duran araç. `kalir`: eski iz kaybolmaz
    (yanından başka bir araç geçip çıkıyor).
    """
    t = takip.Takipci(EN, BOY, KAPI, yeni_gecis=_OyGecis, yaz=_yaz_oy)
    s = _isin(Sahne(t))
    a2 = _arac(560, 470)                       # kutusu dönen aracın doğduğu yeri de içerir
    yan = [a2] if ikinci else []
    if ikinci:
        _yol(s, (1300, 470), (560, 470), adim=6, plaka_ile=True)
    s.kare([_arac(900, 150)] + yan).bekle(3.0, [_arac(900, 150)] + yan)
    for i in range(7):                                         # plakasıyla yürür
        x, y = 900 - 200 * i / 6, 150 + 100 * i / 6
        a = _arac(x, y)
        p = plaka.Kutu(x + 105, y + 140, x + 195, y + 164, 0.9)
        s.kare([a] + yan, [p])
    s.bekle(park_sn, [_arac(700, 250)] + yan)                  # durdu
    eski = [z for z in t.izler if getattr(z.gecis.oylama.karar(), "eminler", None)
            and z.kutu[0] >= 650]
    assert len(eski) == 1, eski
    b = (540, 410)                                             # dönen araç: küçük, başka yerde
    s.kare([_arac(b[0], b[1], 200, 140)] + yan + ([_arac(700, 250)] if kalir else []))
    for i in range(9):
        x, y = b[0] + (40 - b[0]) * i / 8, b[1] + (660 - b[1]) * i / 8
        s.kare([_arac(x, y, 200, 140)] + ([_arac(700, 250)] if kalir else []))
    s.bekle(6.0, [_arac(700, 250)] if kalir else [])
    return t, s, eski[0]


def test_plaka_devri_kaybolan_izin_plakasi_yerinde_doganin_cikisina():
    # 1.4.8 N1: yeni iz plakasızsa, doğduğu anda TEK aday (az önce yürümüş /
    # yürüyen, emin plakalı iz, kutusu yeni kutunun merkezini içeriyor)
    # varsa ve o iz sonra görülmediyse çıkış onun plakasıyla gider.
    t, s, eski = _devir_sahnesi(2.4)
    cikti = [o for o in s.olaylar if o.tur == "CIKTI"]
    assert len(cikti) == 1, s.turler()
    z = cikti[0].iz
    assert z is not eski and z.gecis is eski.gecis, (z, eski)
    assert [e.metin for e in z.gecis.oylama.karar().eminler] == ["34PJY918"]
    assert z.plaka_devri == eski.id, getattr(z, "plaka_devri", None)
    # Eski iz bitti: ne izlerde ne park belleğinde (ikinci karar yok).
    assert eski not in t.izler and not any(p[5] is eski.gecis for p in t.park)
    assert [o.iz for o in s.olaylar if o.tur != "ICERIDE"] == [z], s.olaylar


def test_plaka_devri_uzun_park_etmis_aractan_olmaz():
    # Yanından geçen aracın izi park etmiş aracın plakasını alsaydı çıkınca
    # onun biletini kapatırdı: son hareketi DEVIR_HAREKET_SN'den eskiyse yok.
    t, s, eski = _devir_sahnesi(takip.DEVIR_HAREKET_SN + 3.0)
    cikti = [o for o in s.olaylar if o.tur == "CIKTI"]
    assert len(cikti) == 1 and cikti[0].iz.gecis is not eski.gecis, s.olaylar
    assert cikti[0].iz.gecis.oylama.karar().eminler == []


def test_plaka_devri_gorunen_izden_olmaz():
    # Az önce park eden aracın yanından başka bir araç geçip çıktı: plakalı
    # iz hâlâ görülüyor — o başka bir araçtır, plakası geçmez.
    t, s, eski = _devir_sahnesi(2.4, kalir=True)
    cikti = [o for o in s.olaylar if o.tur == "CIKTI"]
    assert len(cikti) == 1 and cikti[0].iz.gecis is not eski.gecis, s.olaylar
    assert cikti[0].iz.devir_adaylari == [eski], cikti[0].iz.devir_adaylari
    assert eski in t.izler


def test_plaka_devri_gorunen_izden_hizli_cikista_olmaz():
    # Aynısı, ama çıkış kararı yeni iz doğduktan DIKIS_SN dolmadan verilmiş
    # olsun (kapının yanında doğan iz): "sonra görüldü" süresi engel değil —
    # hâlâ görülen izi yalnızca "görülüyor" kuralı korur (mutasyon, 30.11).
    t, s, eski = _devir_sahnesi(2.4, kalir=True)
    z = [o for o in s.olaylar if o.tur == "CIKTI"][0].iz
    assert z.devir_adaylari == [eski] and eski.durum == "izleniyor" and eski.kacirma == 0
    kendi = z.gecis
    z.plaka_yazildi = z.devraldi = False
    eski.son_mono = z.dogum_mono + 1.0                 # DIKIS_SN içinde
    t._plaka_devri(z)
    assert z.gecis is kendi and not z.devraldi and eski in t.izler


def test_plaka_devri_iki_aday_varsa_olmaz():
    t, s, eski = _devir_sahnesi(2.4, ikinci=True)
    z = [o for o in s.olaylar if o.tur == "CIKTI"][0].iz
    assert len(z.devir_adaylari) == 2, z.devir_adaylari
    cikti = [o for o in s.olaylar if o.tur == "CIKTI"]
    assert len(cikti) == 1 and cikti[0].iz.gecis is not eski.gecis, s.olaylar
    assert cikti[0].iz.gecis.oylama.karar().eminler == []


# ------------------------------------------------------ 1.4.8 N3 (30.11) --

def _kuyruk_sahnesi(geri: bool = False, bekle_sn: float = 0.0, park_sn: float = 0.0):
    """
    30.11 19:52 (sarı araç, beyaz 35EC8009'un hemen ardından): plakası emin
    okunan araç kapıya doğru hızla iniyor, kapının hemen üstünde izi düşüyor
    (kare başına çok yol, sol kenar); bir sonraki karede kapı alanında tek
    karelik plakasız yeni iz doğuyor (iz 180, TEK_KARE) — sonra hiçbir şey.
    `geri`: araç kapıya YAKLAŞMIYOR (kapının üstünde yana gidiyor; aynı son yer). `bekle_sn`: iz düştükten
    sonra kuyruğa kadar boş kareler. `park_sn`: son yerinde bu kadar durur.
    """
    t = takip.Takipci(EN, BOY, KAPI, yeni_gecis=_OyGecis, yaz=_yaz_oy)
    s = _isin(Sahne(t))
    bas, son = ((-200, 220), (100, 220)) if geri else ((1000, 50), (250, 150))
    s.kare([_arac(*bas)]).bekle(1.2, [_arac(*bas)])
    _yol(s, bas, son, adim=7, plaka_ile=True)
    if park_sn:
        s.bekle(park_sn, [_arac(*son)])
    eski = [z for z in t.izler if z.gecis.oylama.karar().eminler]
    assert len(eski) == 1, [(z.id, z.kutu) for z in t.izler]
    if bekle_sn:
        s.bekle(bekle_sn, [])
    # Kuyruk: kapı alanında, sol kenarda kadrajdan taşmış küçük kutu (alan
    # oranı DIKIS_ALAN'ın 0.4'ünün altı — izci onu eski ize dikmez), tek kare.
    s.kare([_arac(0, 450, 140, 150)])
    s.bekle(8.0, [])
    return t, s, eski[0]


def test_kuyruk_kapidan_cikista_plakayi_alir():
    # 1.4.8 N3: kapının üstünde düşen emin plakalı izin plakasını kapıda doğan
    # tek karelik kuyruk alır; olay ÇIKTI (bilet kapanır), kart yok, eski iz
    # içeride sorusu sormaz.
    # Eski izin "içeride" kararı kuyruğunkini bekler (yoksa önce düşerdi):
    # kuyruk plakayı alınca eski iz biter, içeride sorusu hiç gitmez.
    t, s, eski = _kuyruk_sahnesi()
    assert [o.tur for o in s.olaylar] == ["CIKTI"], s.turler()
    z = s.olaylar[0].iz
    assert z is not eski and z.gecis is eski.gecis, (z, eski)
    assert [e.metin for e in z.gecis.oylama.karar().eminler] == ["34PJY918"]
    assert z.plaka_devri == eski.id
    assert eski not in t.izler and not any(p[5] is eski.gecis for p in t.park)


def test_kuyruk_kapiya_yaklasmayan_izden_almaz():
    # Kapıya doğru gitmeyen aracın plakası kapıda beliren kuyruğa geçmez.
    t, s, eski = _kuyruk_sahnesi(geri=True)
    assert "CIKTI" not in s.turler(), s.turler()
    assert all(o.iz.gecis is not eski.gecis for o in s.olaylar if o.tur != "ICERIDE"), s.olaylar


def test_kuyruk_dikis_suresinden_sonra_almaz():
    t, s, eski = _kuyruk_sahnesi(bekle_sn=takip.DIKIS_SN + 0.6)
    assert "CIKTI" not in s.turler(), s.turler()


def test_kuyruk_uzun_park_etmis_aractan_almaz():
    t, s, eski = _kuyruk_sahnesi(park_sn=takip.DEVIR_HAREKET_SN + 3.0)
    assert "CIKTI" not in s.turler(), s.turler()


def test_kuyruk_iki_aday_varsa_almaz():
    # Aynı karede iki aday: hangisi olduğu bilinmez — bugünkü gibi sessiz.
    t, s, eski = _kuyruk_sahnesi()
    z = s.olaylar[0].iz
    ikinci = takip.Iz(999, "arac", eski.kutu, takip.Olcum(0, z.dogum_mono, T0, None, None, [], []),
                      _OyGecis(), "yard", False)
    z.kuyruk_adaylari = [eski, ikinci]
    z.plaka_yazildi = z.devraldi = False
    kendi = _OyGecis()
    z.gecis = kendi
    t.izler.append(eski)
    eski.durum = "kayip"
    t._plaka_devri(z, kuyruk=True)
    assert z.gecis is kendi and not z.devraldi


def test_bolum_karesi_uzun_yasayan_izde_son_hareketten():
    # 1.4.8 N2 (29.11 21:16, iz 2989: 18:43'ten beri yaşayan iz; kartın
    # fotoğrafı ömrün en iyi karesi — oradan önce geçmiş MAVİ bir araç; çıkan
    # siyah sedandı). Plakasız kartın fotoğrafı son hareket bölümünün en iyi
    # karesi; ömrün en iyisi eşik için aynen.
    s = _isin(Sahne(_takipci()))
    s.kare([_arac(900, 150, skor=0.95)])
    ilk = s.no
    s.bekle(3.0, [_arac(900, 150, skor=0.6)])
    _yol(s, (900, 150), (60, 600), adim=10, skor=0.7)
    hareket = range(s.no - 10, s.no + 1)
    s.bekle(6.0, [])
    o = [o for o in s.olaylar if o.tur == "CIKTI"][0]
    g = o.iz.gecis
    assert g.arac_max == 0.95 and int(g.arac_kirpik[0, 0, 0]) == ilk, g.arac_kirpik[0, 0, 0]
    assert int(g.bolum_kirpik[0, 0, 0]) in hareket, (g.bolum_kirpik[0, 0, 0], list(hareket))



def test_f6_arac_yakini():
    # 1.4.8 F6: iz kutusu + %10, tam çözünürlükten (iki boyutun oranı); kadraja
    # kırpılır; uzun kenar en çok YAKIN_EN_COK.
    kirpik = np.zeros((100, 200, 3), np.uint8)
    tam = np.zeros((300, 600, 3), np.uint8)
    tam[:, :, 0] = np.arange(600, dtype=np.uint16)[None, :] % 256
    y = takip.arac_yakini(tam, (50, 20, 150, 70), kirpik)
    assert y.shape[:2] == (180, 360), y.shape          # (40..160)×3, (15..75)×3
    assert int(y[0, 0, 0]) == 120, int(y[0, 0, 0])
    # Tam yoksa kırpıntıdan.
    assert takip.arac_yakini(None, (50, 20, 150, 70), kirpik).shape[:2] == (60, 120)
    # Kenarda kırpılır.
    assert takip.arac_yakini(tam, (0, 0, 40, 30), kirpik).shape[:2] == (99, 132)
    # Büyükse küçültülür.
    buyuk = np.zeros((1600, 3200, 3), np.uint8)
    y = takip.arac_yakini(buyuk, (0, 0, 200, 50), kirpik)
    assert max(y.shape[:2]) == takip.YAKIN_EN_COK, y.shape
    assert takip.arac_yakini(tam, (10, 10, 10, 10), kirpik) is None
    assert takip.arac_yakini(tam, None, kirpik) is None


def test_f6_plakasiz_aracin_yakin_plani():
    # İzci araç karesini (plakasız kartın fotoğrafı) yazarken yakın planını da
    # aynı kareden keser — Olcum.tam'dan.
    t = _takipci()
    s = _isin(Sahne(t))
    tam = np.full((BOY * 2, EN * 2, 3), 7, np.uint8)
    s.no += 1
    s.mono += 0.3
    a = _arac(900, 100)
    o = takip.Olcum(s.no, s.mono, T0 + dt.timedelta(seconds=s.mono - 100.0),
                    np.zeros((BOY, EN, 3), np.uint8), np.zeros((120, 160), np.uint8), [a], [],
                    tam=tam)
    t.guncelle(o)
    z = [z for z in t.izler if z.durum != "bitti"][0]
    for ad in ("arac_yakin", "bolum_yakin"):
        y = getattr(z.gecis, ad, None)
        assert y is not None and y.shape[:2] == (480, 720) and int(y[0, 0, 0]) == 7,             (ad, None if y is None else y.shape)


if __name__ == "__main__":
    # 1.4.5 C: `TAKIP_BYTE_ESLES=0 python test_takip.py` — bütün testler
    # 1.4.4'ün eşlemesiyle de (BYTE_ESLES=0) geçmeli.
    takip.BYTE_ESLES = os.environ.get("TAKIP_BYTE_ESLES", "1") != "0"
    print(f"  (BYTE_ESLES={int(takip.BYTE_ESLES)})")
    testler = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    basarisiz: list[str] = []
    for t in testler:
        try:
            t()
            print(f"  PASS  {t.__name__}")
        except Exception as e:  # noqa: BLE001
            basarisiz.append(t.__name__)
            print(f"  FAIL  {t.__name__}: {type(e).__name__}: {e}")
    print(f"\n{len(testler) - len(basarisiz)}/{len(testler)} geçti")
    sys.exit(1 if basarisiz else 0)
