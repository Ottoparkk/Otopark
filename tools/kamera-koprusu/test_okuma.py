# -*- coding: utf-8 -*-
"""
Okuma akışı (1.3.0) — okuma.py birim testleri.

    python test_okuma.py

Modeller kullanılmaz: sahte bir okuyucu, karenin sol üst pikselindeki kare
numarasına göre önceden yazılmış kutular ve okumalar döndürür. Böylece
kurallar (kesik plaka okunmaz, kesilen köşe, iki kırpıntı, oylama, ayrılış,
60 sn, bozuk okuyucu) gerçek modelden bağımsız sınanır.
"""
from __future__ import annotations

import datetime as dt
import os
import sys
import threading
import time

for _a in (sys.stdout, sys.stderr):
    if hasattr(_a, "reconfigure"):
        _a.reconfigure(encoding="utf-8", errors="replace")

BURASI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, BURASI)

import numpy as np  # noqa: E402

import arac  # noqa: E402
import gunluk  # noqa: E402
import okuma  # noqa: E402
import plaka  # noqa: E402

EN, BOY = 1568, 668
T0 = dt.datetime(2026, 11, 6, 10, 0, 0, tzinfo=dt.timezone.utc)
K = plaka.Kutu
ORTA = K(600, 300, 800, 345, 0.9)          # tam plaka
KENAR = K(600, 2, 800, 40, 0.9)            # üst kenara değiyor


def _z(sn: float) -> dt.datetime:
    return T0 + dt.timedelta(seconds=sn)


def _kare(no: int) -> np.ndarray:
    k = np.zeros((BOY, EN, 3), np.uint8)
    k[0, 0, 0] = no
    return k


class SahtePlakaci:
    """bul/oku_cift: karenin numarasına göre sabit cevaplar."""

    def __init__(self, kutular=None, okumalar=None, bekle=0.0, hata=False):
        self.kutular = kutular or {}
        self.okumalar = okumalar or {}
        self.bekle = bekle
        self.hata = hata
        self.cagrilar: list[int] = []

    def bul(self, kirpik):
        no = int(kirpik[0, 0, 0])
        self.cagrilar.append(no)
        if self.bekle:
            time.sleep(self.bekle)
        if self.hata:
            raise RuntimeError("model çöktü")
        return list(self.kutular.get(no, []))

    def oku_cift(self, kirpik, k):
        no = int(kirpik[0, 0, 0])
        return list(self.okumalar.get((no, k), []))


def _gecis(gid: int = 1) -> okuma.Gecis:
    return okuma.Gecis(gid, _z(0), plaka.Oylama(k_oy=2, oran=0.6, tek_esik=0.99, m_kutu=2))


# -------------------------------------------------------------- kare işleme --

def test_kutu_okuma_yardimcilari():
    """
    kareyi_isle'nin iki adımı ayrı yardımcılardır (kutulari_bul, kutuyu_oku):
    `--plaka` test kipi kutu kutu aynı kuralları gösterir — köprü ile test
    kipi ayrışamasın.
    """
    haric = (550, 280, 300, 100)                 # ORTA'nın tamamı kesilen köşede
    p = SahtePlakaci({1: [ORTA, KENAR]},
                     {(1, ORTA): [("34ABC123", 0.99), ("34ABC123", 0.97)],
                      (1, KENAR): [("06KZ4581", 1.0), ("06KZ4581", 1.0)]})
    assert okuma.kutulari_bul(p, _kare(1), None) == [ORTA, KENAR]
    assert okuma.kutulari_bul(p, _kare(1), haric) == [KENAR]
    # Tam ve iki kırpıntı ≥ eşik: (okumalar, (metin, en düşük)).
    okumalar, iki = okuma.kutuyu_oku(p, _kare(1), ORTA, None, 0.95)
    assert okumalar == [("34ABC123", 0.99), ("34ABC123", 0.97)] and iki == ("34ABC123", 0.97)
    # Eşik altı: okumalar döner, emin okuma yok.
    _, iki = okuma.kutuyu_oku(p, _kare(1), ORTA, None, 0.98)
    assert iki is None
    # Kesik plaka okunmaz bile (okuyucu çağrılmaz).
    assert okuma.kutuyu_oku(p, _kare(1), KENAR, None, 0.95) is None
    # Okuyucu boş döndüyse de None.
    assert okuma.kutuyu_oku(p, _kare(2), ORTA, None, 0.95) is None


# --------------------------------------------- 1.3.4: tam çözünürlükten okuma -

class KayitliOkuyucu:
    """Okuyucunun HANGİ resimden HANGİ kutuyu okuduğunu kaydeder."""

    def __init__(self, kutular):
        self.kutular = list(kutular)
        self.okunan: list = []

    def bul(self, kirpik):
        return list(self.kutular)

    def oku_cift(self, img, k):
        self.okunan.append((img.shape[:2], k))
        return [("34ABC123", 0.99), ("34ABC123", 0.99)]


TAM_BOY, TAM_EN = 891, 2124        # sahadaki kırpıntı 2124 px → 1568'e küçülür


def _tam() -> np.ndarray:
    return np.zeros((TAM_BOY, TAM_EN, 3), np.uint8)


def test_kutuyu_oku_tam_cozunurlukten():
    # Sahada 2026-11-07: 2124 px'lik kırpıntı 1568'e küçülüyor, kare plakanın
    # küçük harfleri ("35CDJ06") emin okunamıyordu. Kutu küçük kırpıntıda
    # bulunur, plaka TAM çözünürlükten okunur (kutu gerçek oranla taşınır).
    p = KayitliOkuyucu([ORTA])
    sonuc = okuma.kutuyu_oku(p, _kare(1), ORTA, None, 0.95, tam=_tam())
    assert sonuc is not None and sonuc[1] == ("34ABC123", 0.99), sonuc
    assert p.okunan == [((TAM_BOY, TAM_EN), plaka.kutu_olcekle(ORTA, TAM_EN / EN, TAM_BOY / BOY))]
    # Kenar kuralı KÜÇÜK kırpıntının koordinatlarında: kesik kutu okunmaz bile.
    p = KayitliOkuyucu([KENAR])
    assert okuma.kutuyu_oku(p, _kare(1), KENAR, None, 0.95, tam=_tam()) is None and p.okunan == []
    # Tam çözünürlük verilmediyse 1.3.3 ile aynı: küçük kırpıntıdan okunur.
    p = KayitliOkuyucu([ORTA])
    okuma.kutuyu_oku(p, _kare(1), ORTA, None, 0.95)
    assert p.okunan == [((BOY, EN), ORTA)], p.okunan


def test_kare_tam_cozunurluk_her_karede_kullanilir():
    # Geçişin karesi de, geçişten önceki kare de tam çözünürlükten okunur.
    for arka in (False, True):
        p = KayitliOkuyucu([ORTA])
        g = _gecis()
        okuma.kareyi_isle(p, g, _kare(1), _z(1), 1, None, 0.95, arka=arka, tam=_tam())
        assert [s for s, _ in p.okunan] == [(TAM_BOY, TAM_EN)], (arka, p.okunan)
    assert g.arka_okunan == {"34ABC123"}


def test_isci_tam_cozunurlugu_plaka_parcacigina_iletir():
    p = KayitliOkuyucu([ORTA])
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=lambda s: None)
    try:
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(9), _z(0), 0, arka=True, tam=_tam()), oncelik=True)
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1, tam=_tam()))
        assert isci.bekle(g, 2.0)
        isci.ver(okuma.Is(g, _kare(2), _z(2), 2, durgun=True, tam=_tam()), oncelik=True)
        assert isci.bekle(g, 2.0)
        assert [s for s, _ in p.okunan] == [(TAM_BOY, TAM_EN)] * 3, p.okunan
    finally:
        isci.durdur()


def test_kare_tam_plaka_oy_olur():
    p = SahtePlakaci({1: [ORTA]}, {(1, ORTA): [("34ABC123", 0.99), ("34ABC123", 0.97)]})
    g = _gecis()
    okuma.kareyi_isle(p, g, _kare(1), _z(1), 1, None, 0.95)
    k = g.oylama.karar()
    assert k.kutulu_kare == 1
    assert g.en_iyi["34ABC123"][0] == 0.97 and int(g.en_iyi["34ABC123"][1][0, 0, 0]) == 1
    assert g.kutulu is not None and int(g.kutulu[1][0, 0, 0]) == 1


def test_kare_kesik_plaka_okunmaz():
    p = SahtePlakaci({1: [KENAR]}, {(1, KENAR): [("34ABC123", 1.0), ("34ABC123", 1.0)]})
    g = _gecis()
    okuma.kareyi_isle(p, g, _kare(1), _z(1), 1, None, 0.95)
    assert g.oylama.karar().kutulu_kare == 1 and g.en_iyi == {}


def test_kare_kesik_plaka_yalniz_tahmin_olur():
    # 1.4.3 (sahibin kararı 19.11): kesik plaka okunur ama oy değil, yalnızca
    # kartın tahmini — iki kesik karede 1.0 okunsa da emin olmaz.
    p = SahtePlakaci({1: [KENAR], 2: [KENAR]},
                     {(1, KENAR): [("35DEA869", 1.0), ("35DEA869", 1.0)],
                      (2, KENAR): [("35DEA869", 0.99), ("35DEA86", 0.97)]})
    g = _gecis()
    okuma.kareyi_isle(p, g, _kare(1), _z(1), 1, None, 0.95)
    okuma.kareyi_isle(p, g, _kare(2), _z(2), 2, None, 0.95)
    k = g.oylama.karar()
    assert k.eminler == [] and k.belirsiz.tahmin == "35DEA869" and g.en_iyi == {}, k


def test_kesik_oku():
    # Yalnızca KESİK kutuyu okur (tam kutu kutuyu_oku'nun işi); boş okuma None.
    p = SahtePlakaci({1: [ORTA, KENAR]},
                     {(1, ORTA): [("34ABC123", 0.99), ("34ABC123", 0.99)],
                      (1, KENAR): [("35DEA869", 0.997), ("35DEA869", 0.998)]})
    assert okuma.kesik_oku(p, _kare(1), KENAR, None) == [("35DEA869", 0.997), ("35DEA869", 0.998)]
    assert okuma.kesik_oku(p, _kare(1), ORTA, None) is None
    assert okuma.kesik_oku(p, _kare(2), KENAR, None) is None
    # Tam çözünürlük verilmişse ondan okunur (kutuyu_oku ile aynı taşıma).
    p = KayitliOkuyucu([KENAR])
    assert okuma.kesik_oku(p, _kare(1), KENAR, None, tam=_tam()) == [("34ABC123", 0.99)] * 2
    assert p.okunan == [((TAM_BOY, TAM_EN), plaka.kutu_olcekle(KENAR, TAM_EN / EN, TAM_BOY / BOY))]


def test_arka_kare_kesik_plakayi_okumaz():
    # Geçişten önceki (arka) kare yine yalnızca emin okumayı saklar.
    p = SahtePlakaci({9: [KENAR]}, {(9, KENAR): [("34ABC123", 1.0), ("34ABC123", 1.0)]})
    g = _gecis()
    okuma.kareyi_isle(p, g, _kare(9), _z(0), 0, None, 0.95, arka=True)
    assert g.arka_okunan == set() and g.oylama.karar().kutulu_kare == 0


def test_kare_haric_alandaki_kutu_yok_sayilir():
    haric = (550, 280, 300, 100)                 # ORTA'nın tamamı kesilen köşede
    p = SahtePlakaci({1: [ORTA]}, {(1, ORTA): [("34ABC123", 1.0), ("34ABC123", 1.0)]})
    g = _gecis()
    okuma.kareyi_isle(p, g, _kare(1), _z(1), 1, haric, 0.95)
    assert g.oylama.karar().kutulu_kare == 0 and g.en_iyi == {}


def test_kare_haric_alana_degen_kutu_okunmaz_ama_sayilir():
    haric = (0, 0, 595, 400)                     # ORTA'nın soluna bitişik (pay içinde)
    p = SahtePlakaci({1: [ORTA]}, {(1, ORTA): [("34ABC123", 1.0), ("34ABC123", 1.0)]})
    g = _gecis()
    okuma.kareyi_isle(p, g, _kare(1), _z(1), 1, haric, 0.95)
    assert g.oylama.karar().kutulu_kare == 1 and g.en_iyi == {}


def test_kare_anlasmayan_okuma_tahmin_olur():
    p = SahtePlakaci({1: [ORTA]}, {(1, ORTA): [("35AEU362", 0.80), ("05AEU362", 0.96)]})
    g = _gecis()
    okuma.kareyi_isle(p, g, _kare(1), _z(1), 1, None, 0.95)
    okuma.kareyi_isle(p, g, _kare(1), _z(2), 2, None, 0.95)
    k = g.oylama.karar()
    assert k.eminler == [] and k.belirsiz.tahmin == "35AEU362" and g.en_iyi == {}


def test_arka_kare_oy_vermez_yalniz_okunani_saklar():
    p = SahtePlakaci({9: [ORTA]}, {(9, ORTA): [("34ABC123", 0.9), ("34ABC123", 0.85)]})
    g = _gecis()
    okuma.kareyi_isle(p, g, _kare(9), _z(0), 0, None, 0.95, arka=True)
    assert g.oylama.karar().kutulu_kare == 0
    assert g.arka_okunan == {"34ABC123"}


def test_arka_kare_kutu_gorulduyse_isaretlenir():
    # Geçişten ÖNCE kadrajda plakalı bir araç vardı (kesik ya da okunamasa da).
    p = SahtePlakaci({9: [KENAR]}, {})
    g = _gecis()
    okuma.kareyi_isle(p, g, _kare(9), _z(0), 0, None, 0.95, arka=True)
    assert g.arka_kutulu is True and g.arka_okunan == set()
    g2 = _gecis()
    okuma.kareyi_isle(SahtePlakaci({}, {}), g2, _kare(9), _z(0), 0, None, 0.95, arka=True)
    assert g2.arka_kutulu is False


def test_karar_arka_planda_arac_vardi_plakasiz_durulma_gidistir():
    # Sahada test_kopru `kuyruk` yakaladı: duran araç gidince boş şerit durulur;
    # sahne arka plandan farklı ve araç boyunda — ama plakalı araç GİTTİ, bir
    # şey DURMADI. Personele "plakasız araç" yazılmamalı.
    g = _gecis()
    g.arka_kutulu = True
    g.durgun_kirpik = _kare(8)
    gonder, satir = _karar(g, durdu=True, arac_boyu=True)
    assert gonder == [], gonder
    assert any(okuma.PLAKASIZ_ISARETI in s for s in satir), satir


def test_arka_kare_zayif_okuma_sayilmaz():
    p = SahtePlakaci({9: [ORTA]}, {(9, ORTA): [("34ABC123", 0.6), ("34ABC128", 0.9)]})
    g = _gecis()
    okuma.kareyi_isle(p, g, _kare(9), _z(0), 0, None, 0.95, arka=True)
    assert g.arka_okunan == set()


# --------------------------------------------------------- araç bulucu (1.3.1) -

def _ak(x1, y1, x2, y2, skor):
    import arac
    return arac.AracKutu(float(x1), float(y1), float(x2), float(y2), float(skor))


# 1.3.2: "önce de vardı" kontrolü YERE bakar. Kırpıntı 1568×668.
PARK = (1000, 500, 1500, 660)        # hep orada duran araç
UZAK = (0, 200, 160, 400)            # yavaş gelen aracın "geçişten önceki" karedeki yeri
YAKIN = (400, 150, 1100, 600)        # aynı araç, yaklaşınca


class SahteArac:
    """kutular: karenin numarasına göre (araç kutuları, insan puanı); hata=True ise patlar."""

    def __init__(self, kutular=None, hata=False, esik=0.35, gecis_esik=0.60, bekle=0.0):
        self.olcumler = kutular or {}
        self.hata = hata
        self.esik = esik
        self.gecis_esik = gecis_esik
        self.bekle = bekle
        self.cagrilar: list[int] = []

    def kutular(self, kirpik, haric):
        no = int(kirpik[0, 0, 0])
        self.cagrilar.append(no)
        if self.bekle:
            time.sleep(self.bekle)
        if self.hata:
            raise RuntimeError("araç modeli çöktü")
        kutular, insan = self.olcumler.get(no, ([], 0.0))
        return [_ak(*k) for k in kutular], insan


def _isle(g, no, a, p=None, **kw):
    okuma.kareyi_isle(p or SahtePlakaci(), g, _kare(no), _z(no), no, kw.pop("haric", None),
                      0.95, arac_kutulari=a.kutular, **kw)


def test_kare_arac_her_karede_olculur():
    # Sahibin kararı (2026-11-07): araç bulucu HER karede çalışır — plaka
    # kutusu olan karede de (plaka bulucu bir kez araç olmayan şeyi kutuladı).
    a = SahteArac({9: ([], 0.0), 1: ([YAKIN + (0.2,)], 0.9), 2: ([YAKIN + (0.7,)], 0.1)})
    p = SahtePlakaci({2: [ORTA]}, {(2, ORTA): [("34ABC123", 0.99), ("34ABC123", 0.99)]})
    g = _gecis()
    _isle(g, 9, a, arka=True)
    _isle(g, 1, a, p)
    _isle(g, 2, a, p)
    assert a.cagrilar == [9, 1, 2], a.cagrilar
    assert g.arac_max == 0.7 and int(g.arac_kirpik[0, 0, 0]) == 2 and g.insan_max == 0.9
    assert g.arac_durgun is None and g.arka_araclar == []
    assert g.en_iyi["34ABC123"][0] == 0.99                # plaka okuması etkilenmedi


def test_kare_park_etmis_arac_yeni_sayilmaz():
    # Geçişten önce de AYNI YERDE duran araç bu geçişin aracı değil; yanında
    # beliren araç yenidir.
    park2 = (1010, 505, 1505, 662)                        # aynı araç, kutu biraz oynadı
    a = SahteArac({9: ([PARK + (0.47,)], 0.0),
                   1: ([park2 + (0.48,), YAKIN + (0.92,)], 0.0),
                   2: ([park2 + (0.49,)], 0.9),
                   3: ([park2 + (0.47,)], 0.8)})
    g = _gecis()
    _isle(g, 9, a, arka=True)
    assert len(g.arka_araclar) == 1 and g.arac_max is None
    _isle(g, 1, a)
    _isle(g, 2, a)
    assert g.arac_max == 0.92 and int(g.arac_kirpik[0, 0, 0]) == 1, g.arac_max
    _isle(g, 3, a, durgun=True)
    assert g.arac_durgun == 0.0 and g.insan_max == 0.9   # durulan karede YENİ araç yok


def test_kare_yavas_gelen_arac_yeni_sayilir():
    # Sahada 2026-11-07: yavaş gelen araç "geçişten önceki" kareye uzaktayken
    # girdi. Yaklaşınca başka YERDE: yenidir.
    a = SahteArac({9: ([UZAK + (0.45,)], 0.0), 1: ([YAKIN + (0.92,)], 0.0)})
    g = _gecis()
    _isle(g, 9, a, arka=True)
    _isle(g, 1, a)
    assert g.arac_max == 0.92, g.arac_max


def test_kare_biraz_ilerleyen_buyuk_arac_yeni_sayilir():
    # Büyük araç kırpıntının çoğunu kaplar: boyunun %30'u kadar ilerlemiş
    # araçla önceki kutu yine ~%54 örtüşür. Gerçek fotoğraflarda (Faz 0
    # yeniden oynatma) farklı yerlerdeki iki araç 0.48 örtüştü. Park etmiş
    # aracın kutusu kareden kareye ~0.9 örtüşür: "aynı araç" eşiği 0.7.
    a = SahteArac({9: ([(0, 0, 1000, 400, 0.9)], 0.0), 1: ([(300, 0, 1300, 400, 0.9)], 0.0)})
    g = _gecis()
    _isle(g, 9, a, arka=True)
    _isle(g, 1, a)
    assert g.arac_max == 0.9, g.arac_max


def test_kare_onceki_kare_olculmeden_bilinmez():
    # Önceki kare henüz ölçülmediyse (ya da geçişin önceki karesi yoksa) ne
    # yeni olduğu bilinemez: sayılmaz, karar 1.3.0 kuralına döner.
    a = SahteArac({1: ([YAKIN + (0.92,)], 0.0)})
    g = _gecis()
    _isle(g, 1, a, durgun=True)
    assert g.arka_araclar is None and g.arac_max is None and g.arac_durgun is None
    g = _gecis()
    _isle(g, 9, a, arka=True)                              # ölçüldü, araç yok
    okuma.kareyi_isle(SahtePlakaci(), g, _kare(1), _z(1), 1, None, 0.95,
                      arac_kutulari=lambda k, h: None, durgun=True)   # bulucu ölçemedi
    assert g.arac_max is None and g.arac_durgun is None and g.insan_max is None
    okuma.kareyi_isle(SahtePlakaci(), g, _kare(2), _z(2), 2, None, 0.95)   # bulucu yok
    assert g.arac_max is None


def test_kare_onceki_karedeki_plaka_kutulari_sayilir():
    # Teşhis için: geçişten önceki karede kaç plaka kutusu vardı (kayıt satırı).
    g = _gecis()
    okuma.kareyi_isle(SahtePlakaci({9: [ORTA, KENAR]}, {}), g, _kare(9), _z(0), 0, None, 0.95,
                      arka=True)
    assert g.arka_kutulu is True and g.arka_plaka_sayisi == 2


def test_kare_arac_bulucuya_haric_alan_verilir():
    gorulen = []
    okuma.kareyi_isle(SahtePlakaci(), _gecis(), _kare(1), _z(1), 1, (1, 2, 3, 4), 0.95,
                      arac_kutulari=lambda k, h: gorulen.append(h) or ([], 0.0))
    assert gorulen == [(1, 2, 3, 4)], gorulen


# ------------------------------------------------------------------ işçi ----

def test_isci_en_yeni_kare_kazanir_oncelik_once():
    p = SahtePlakaci(bekle=0.15)
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=lambda s: None)
    try:
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1))          # hemen alınır, 0.15 sn sürer
        time.sleep(0.05)
        assert not isci.bos_mu()
        isci.ver(okuma.Is(g, _kare(2), _z(2), 2))
        isci.ver(okuma.Is(g, _kare(3), _z(3), 3))          # 2'yi ezer
        isci.ver(okuma.Is(g, _kare(7), _z(0), 0), oncelik=True)
        assert isci.bekle(g, 3.0)
        assert p.cagrilar == [1, 7, 3], p.cagrilar
        assert isci.bos_mu()
    finally:
        isci.durdur()


def test_isci_bekle_zaman_asimi():
    p = SahtePlakaci(bekle=0.5)
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=lambda s: None)
    try:
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1))
        time.sleep(0.05)
        bas = time.monotonic()
        assert not isci.bekle(g, 0.1)
        assert time.monotonic() - bas < 0.4
        assert isci.bekle(g, 2.0)
    finally:
        isci.durdur()


def test_isci_baska_gecis_beklenmez():
    p = SahtePlakaci(bekle=0.5)
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=lambda s: None)
    try:
        g1, g2 = _gecis(1), _gecis(2)
        isci.ver(okuma.Is(g1, _kare(1), _z(1), 1))
        time.sleep(0.05)
        bas = time.monotonic()
        assert isci.bekle(g2, 2.0)                          # g2'nin işi yok
        assert time.monotonic() - bas < 0.2
    finally:
        isci.durdur()


def test_isci_uc_hatada_bozulur():
    satirlar: list[str] = []
    p = SahtePlakaci(hata=True)
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=satirlar.append)
    try:
        g = _gecis()
        for i in range(3):
            isci.ver(okuma.Is(g, _kare(i + 1), _z(i), i))
            assert isci.bekle(g, 2.0)
        assert isci.bozuk is not None and "model çöktü" in isci.bozuk
        assert sum(1 for s in satirlar if s.startswith("[!]")) == 1, satirlar
        isci.ver(okuma.Is(g, _kare(9), _z(9), 9))           # bozukken iş alınmaz
        assert isci.bos_mu() and p.cagrilar == [1, 2, 3]
    finally:
        isci.durdur()


def test_isci_hatadan_sonra_basari_sayaci_sifirlar():
    p = SahtePlakaci()
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=lambda s: None)
    try:
        g = _gecis()
        for hata in (True, True, False, True, True):
            p.hata = hata
            isci.ver(okuma.Is(g, _kare(1), _z(1), 1))
            assert isci.bekle(g, 2.0)
        assert isci.bozuk is None
    finally:
        isci.durdur()


def test_isci_bozulan_okuyucuyu_sonra_yeniden_dener():
    # 1.4.3: üç hatada bozulan okuyucu köprü yeniden başlayana kadar KAPALI
    # kalıyordu. Şimdi bir süre sonra bir kare ile yeniden denenir: tutarsa
    # döner (kayıtta söylenir), tutmazsa bekleme ikiye katlanır (en çok 15 dk).
    satirlar: list[str] = []
    t = [100.0]
    p = SahtePlakaci(hata=True)
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=satirlar.append, saat=lambda: t[0])
    try:
        g = _gecis()
        for i in range(3):
            isci.ver(okuma.Is(g, _kare(i + 1), _z(i), i))
            assert isci.bekle(g, 2.0)
        assert isci.bozuk is not None
        t[0] += okuma.YENIDEN_DENE_SN - 1                     # henüz değil
        isci.ver(okuma.Is(g, _kare(4), _z(4), 4))
        assert isci.bekle(g, 2.0) and p.cagrilar == [1, 2, 3], p.cagrilar
        t[0] += 1                                             # süre doldu: TEK deneme
        isci.ver(okuma.Is(g, _kare(5), _z(5), 5))
        assert isci.bekle(g, 2.0) and p.cagrilar == [1, 2, 3, 5], p.cagrilar
        assert isci.bozuk is not None, "tek hata yeniden bozar"
        t[0] += okuma.YENIDEN_DENE_SN                         # bekleme ikiye katlandı
        isci.ver(okuma.Is(g, _kare(6), _z(6), 6))
        assert isci.bekle(g, 2.0) and p.cagrilar == [1, 2, 3, 5], p.cagrilar
        t[0] += okuma.YENIDEN_DENE_SN
        p.hata = False
        isci.ver(okuma.Is(g, _kare(7), _z(7), 7))
        assert isci.bekle(g, 2.0) and p.cagrilar == [1, 2, 3, 5, 7], p.cagrilar
        assert isci.bozuk is None
        assert any(gunluk.OKUYUCU_DONDU_ISARETI in s for s in satirlar), satirlar
        isci.ver(okuma.Is(g, _kare(8), _z(8), 8))             # artık her kare
        assert isci.bekle(g, 2.0) and p.cagrilar[-1] == 8
        assert okuma.YENIDEN_DENE_SN <= okuma.YENIDEN_DENE_TAVAN_SN == 900.0
    finally:
        isci.durdur()


def test_isci_bozulan_bulucuyu_sonra_yeniden_dener():
    # Aynı kural araç bulucuda (hataları okuyucudan AYRI sayılır). Bulucu
    # dönünce eşikler yine verilir — köprü izlemeyi yeniden açar.
    satirlar: list[str] = []
    t = [100.0]
    a = SahteArac(hata=True)
    isci = okuma.Isci(SahtePlakaci(), haric=None, oku_esik=0.95, kayit=satirlar.append,
                      arac=a, saat=lambda: t[0])
    try:
        g = _gecis()
        for i in range(3):
            isci.ver(okuma.Is(g, _kare(i + 1), _z(i), i))
            assert isci.bekle(g, 2.0)
        assert isci.arac_bozuk is not None and isci.arac_esikleri() is None
        t[0] += okuma.YENIDEN_DENE_SN
        a.hata = False
        isci.ver(okuma.Is(g, _kare(5), _z(5), 5))
        assert isci.bekle(g, 2.0)
        deadline = time.monotonic() + 2.0
        while isci.arac_bozuk is not None and time.monotonic() < deadline:
            time.sleep(0.01)
        assert a.cagrilar[-1] == 5, a.cagrilar
        assert isci.arac_bozuk is None and isci.arac_esikleri() == (0.35, 0.60)
        assert any(gunluk.ARAC_DONDU_ISARETI in s for s in satirlar), satirlar
    finally:
        isci.durdur()


def test_isci_okuyucusuz_bozuk_baslar():
    isci = okuma.Isci(None, haric=None, oku_esik=0.95, kayit=lambda s: None, sebep="model yok")
    try:
        assert isci.bozuk == "model yok"
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1))
        assert isci.bos_mu() and isci.bekle(g, 0.1)
    finally:
        isci.durdur()


def test_isci_takildi():
    p = SahtePlakaci(bekle=0.4)
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=lambda s: None)
    try:
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1))
        time.sleep(0.1)
        assert not isci.takildi(time.monotonic(), 30)
        assert isci.takildi(time.monotonic(), 0.05)
        isci.bekle(g, 2.0)
        assert not isci.takildi(time.monotonic(), 0.05)
    finally:
        isci.durdur()


def test_isci_arac_bulucuyu_calistirir_ve_esikleri_verir():
    a = SahteArac({9: ([], 0.0), 1: ([YAKIN + (0.8,)], 0.0)})
    isci = okuma.Isci(SahtePlakaci(), haric=None, oku_esik=0.95, kayit=lambda s: None, arac=a)
    try:
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(9), _z(0), 0, arka=True), oncelik=True)
        assert isci.bekle(g, 2.0)
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1, durgun=True), oncelik=True)
        assert isci.bekle(g, 2.0)
        assert g.arac_durgun == 0.8 and a.cagrilar == [9, 1], (g.arac_durgun, a.cagrilar)
        assert isci.arac_esikleri() == (0.35, 0.60)
    finally:
        isci.durdur()


def test_isci_bekleme_suresi_kare_suresine_uyar():
    # 1.3.1: her kare iki model; yavaş dizüstünde durulan karenin sonucu
    # PLAKA_BEKLE_SN (0.4) içinde yetişmezse duran yaya yine kayıt açardı.
    # Karar, işçinin ölçülen kare süresinin 2.5 katı kadar bekler (en çok 2 sn).
    isci = okuma.Isci(SahtePlakaci(bekle=0.3), haric=None, oku_esik=0.95, kayit=lambda s: None)
    try:
        assert isci.bekleme_suresi(0.4) == 0.4                 # henüz ölçüm yok
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1))
        assert isci.bekle(g, 2.0)
        s = isci.bekleme_suresi(0.4)
        assert 0.7 <= s <= 1.0, s
        assert isci.bekleme_suresi(5.0) == okuma.BEKLE_TAVAN_SN  # tavan
    finally:
        isci.durdur()


def test_isci_iki_model_paralel_calisir():
    # 1.3.3: sahadaki dizüstünde bir kare, plaka okuyucu SONRA araç bulucu
    # sırayla çalışınca 410 ms sürüyordu (~2.4 kare/sn): geçen plakaya 3-4
    # şans. İki model ayrı iş parçacığında, AYNI ANDA çalışır.
    p = SahtePlakaci(bekle=0.3)
    a = SahteArac(bekle=0.3)
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=lambda s: None, arac=a)
    try:
        g = _gecis()
        bas = time.monotonic()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1))
        assert isci.bekle(g, 3.0)
        gecen = time.monotonic() - bas
        assert p.cagrilar == [1] and a.cagrilar == [1]
        assert gecen < 0.5, gecen                      # sırayla olsaydı ≥ 0.6
    finally:
        isci.durdur()


def test_isci_yavas_arac_bulucu_plakayi_bekletmez():
    # Plaka okuyucu boşalınca yeni kare alır; araç bulucu yavaşsa EN YENİ
    # kareye atlar — plaka okuma onun yüzünden hiçbir kareyi kaçırmaz.
    p = SahtePlakaci(bekle=0.02)
    a = SahteArac(bekle=0.4)
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=lambda s: None, arac=a)
    try:
        g = _gecis()
        for i in range(1, 7):
            bitis = time.monotonic() + 2.0
            while not isci.bos_mu() and time.monotonic() < bitis:
                time.sleep(0.005)
            isci.ver(okuma.Is(g, _kare(i), _z(i), i))
        assert isci.bekle(g, 5.0)
        assert p.cagrilar == [1, 2, 3, 4, 5, 6], p.cagrilar
        assert a.cagrilar[0] == 1 and a.cagrilar[-1] == 6 and len(a.cagrilar) < 6, a.cagrilar
    finally:
        isci.durdur()


def test_isci_bekle_iki_modeli_de_bekler():
    # Karar, araç bulucunun durulan kare sonucunu da beklemeli.
    isci = okuma.Isci(SahtePlakaci(), haric=None, oku_esik=0.95, kayit=lambda s: None,
                      arac=SahteArac(bekle=0.4))
    try:
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1, durgun=True), oncelik=True)
        time.sleep(0.05)
        assert not isci.bekle(g, 0.1)                  # plaka bitti, araç sürüyor
        assert isci.bekle(g, 2.0)
    finally:
        isci.durdur()


def test_isci_bekleme_suresi_yavas_modele_gore():
    isci = okuma.Isci(SahtePlakaci(bekle=0.02), haric=None, oku_esik=0.95, kayit=lambda s: None,
                      arac=SahteArac(bekle=0.3))
    try:
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1))
        assert isci.bekle(g, 2.0)
        assert 0.7 <= isci.bekleme_suresi(0.4) <= 1.0, isci.bekleme_suresi(0.4)
    finally:
        isci.durdur()


def test_isci_sure_ozeti():
    # 1.4.2: kalp satırı modellerin kare başına süresini yazar (grafik
    # işlemcisinde ~35 ms, işlemcide ~120 ms) — sahadaki dizüstünün ısınıp
    # yavaşladığı kayıttan görülsün.
    isci = okuma.Isci(SahtePlakaci(bekle=0.05), haric=None, oku_esik=0.95, kayit=lambda s: None,
                      arac=SahteArac(bekle=0.15))
    try:
        assert isci.sure_ozeti() == "", isci.sure_ozeti()      # henüz ölçülmedi
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1))
        assert isci.bekle(g, 2.0)
        ozet = isci.sure_ozeti()
        import re as _re
        m = _re.fullmatch(r" · plaka (\d+) ms, araç (\d+) ms", ozet)
        assert m, ozet
        assert 40 <= int(m.group(1)) <= 120 and 140 <= int(m.group(2)) <= 260, ozet
    finally:
        isci.durdur()
    isci = okuma.Isci(SahtePlakaci(bekle=0.05), haric=None, oku_esik=0.95, kayit=lambda s: None)
    try:
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1))
        assert isci.bekle(g, 2.0)
        assert _re.fullmatch(r" · plaka \d+ ms", isci.sure_ozeti()), isci.sure_ozeti()
    finally:
        isci.durdur()


def test_isci_sinav_hedef_suresi_laptop_hizi():
    # Sınav bu bilgisayarda (20.12): modeller 53-56 ms, sahadaki dizüstü
    # 147 / 139 ms. Tekrarlanabilir sınav, model çağrısını dizüstünün süresine
    # uzatır: köprü sahadaki kadar kare görür. Varsayılan 0: canlı köprü değişmez.
    import re as _re
    eski = dict(okuma.MODEL_HEDEF_SN)
    okuma.MODEL_HEDEF_SN.update(plaka=0.2, arac=0.3)
    isci = okuma.Isci(SahtePlakaci(bekle=0.02), haric=None, oku_esik=0.95, kayit=lambda s: None,
                      arac=SahteArac(bekle=0.02))
    try:
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1))
        assert isci.bekle(g, 2.0)
        m = _re.fullmatch(r" · plaka (\d+) ms, araç (\d+) ms", isci.sure_ozeti())
        assert m, isci.sure_ozeti()
        assert 195 <= int(m.group(1)) <= 260 and 295 <= int(m.group(2)) <= 360, isci.sure_ozeti()
    finally:
        isci.durdur()
        okuma.MODEL_HEDEF_SN.clear()
        okuma.MODEL_HEDEF_SN.update(eski)
    assert okuma.MODEL_HEDEF_SN == {"plaka": 0.0, "arac": 0.0}, okuma.MODEL_HEDEF_SN


def test_isci_takildi_arac_bulucuyu_da_gorur():
    isci = okuma.Isci(SahtePlakaci(), haric=None, oku_esik=0.95, kayit=lambda s: None,
                      arac=SahteArac(bekle=0.4))
    try:
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1))
        time.sleep(0.1)
        assert isci.takildi(time.monotonic(), 0.05)    # plaka bitti, araç bulucu sürüyor
        isci.bekle(g, 2.0)
        assert not isci.takildi(time.monotonic(), 0.05)
    finally:
        isci.durdur()


def test_isci_iki_oncelikli_is_sirayla():
    # Geçişten önceki kare ve durulan kare ikisi de öncelikli; çok kısa bir
    # geçişte durulan kare, henüz işlenmemiş önceki kareyi EZMEMELİ (ezseydi
    # araç bulucu "yeni araç" bilemez, 1.3.0 kuralına düşerdi).
    p = SahtePlakaci(bekle=0.15)
    a = SahteArac(bekle=0.15)
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=lambda s: None, arac=a)
    try:
        g = _gecis()
        isci.ver(okuma.Is(g, _kare(1), _z(1), 1))                       # sürüyor
        time.sleep(0.05)
        isci.ver(okuma.Is(g, _kare(7), _z(0), 0, arka=True), oncelik=True)
        isci.ver(okuma.Is(g, _kare(8), _z(2), 2, durgun=True), oncelik=True)
        assert isci.bekle(g, 3.0)
        assert p.cagrilar == [1, 7, 8], p.cagrilar
        assert a.cagrilar == [1, 7, 8], a.cagrilar
    finally:
        isci.durdur()


def test_isci_arac_bulucusuz_esik_yok():
    isci = okuma.Isci(SahtePlakaci(), haric=None, oku_esik=0.95, kayit=lambda s: None)
    try:
        assert isci.arac_esikleri() is None
    finally:
        isci.durdur()


def test_isci_arac_hatasi_okumayi_durdurmaz():
    # Araç bulucu bozulursa plaka okuma SÜRER; bulucu kapanır ve karar
    # bugünkü (1.3.0) kurala döner — araç bulucu yüzünden araç kaybolmaz.
    satirlar: list[str] = []
    a = SahteArac(hata=True)
    p = SahtePlakaci({4: [ORTA]}, {(4, ORTA): [("34ABC123", 0.99), ("34ABC123", 0.99)]})
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=satirlar.append, arac=a)
    try:
        g = _gecis()
        for i in range(1, 5):
            isci.ver(okuma.Is(g, _kare(i), _z(i), i))
            assert isci.bekle(g, 2.0)
        assert isci.bozuk is None
        assert isci.arac_bozuk is not None and "araç modeli çöktü" in isci.arac_bozuk
        assert isci.arac_esikleri() is None
        assert a.cagrilar == [1, 2, 3], a.cagrilar              # bozulunca çağrılmaz
        assert p.cagrilar == [1, 2, 3, 4] and "34ABC123" in g.en_iyi
        uyarilar = [s for s in satirlar if s.startswith("[!]")]
        assert len(uyarilar) == 1 and okuma.ARAC_BOZUK_ISARETI in uyarilar[0], satirlar
    finally:
        isci.durdur()


def test_isci_arac_tek_hatasi_sayaci_sifirlanir():
    a = SahteArac()
    isci = okuma.Isci(SahtePlakaci(), haric=None, oku_esik=0.95, kayit=lambda s: None, arac=a)
    try:
        g = _gecis()
        for hata in (True, True, False, True, True):
            a.hata = hata
            isci.ver(okuma.Is(g, _kare(1), _z(1), 1))
            assert isci.bekle(g, 2.0)
        assert isci.arac_bozuk is None and isci.arac_esikleri() == (0.35, 0.60)
    finally:
        isci.durdur()


# ------------------------------------------------------------------ karar ---

def _oy(g: okuma.Gecis, metin: str, gorunumler, enk=0.98):
    for i in gorunumler:
        g.oylama.kutu(_z(i), i)
        g.oylama.okuma(metin, enk, _z(i), i)
        onceki = g.en_iyi.get(metin)
        if onceki is None or enk > onceki[0]:
            g.en_iyi[metin] = (enk, _kare(i), 0.0)      # 1.4.8 F6: (enk, kırpık, genişlik)


def _karar(g, **kw):
    v = dict(durdu=False, arac_boyu=True, ayrilis_sahne=False, son_durdu_plaka=None,
             bozuk=False, son_gonderilen=[], simdi=1000.0)
    v.update(kw)
    return okuma.karar_ver(g, **v)


def test_karar_emin_plaka():
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    gonder, _satir = _karar(g)
    assert [(x.tur, x.plaka, x.zaman) for x in gonder] == [("PLAKA", "34ABC123", _z(1))]
    assert int(gonder[0].kirpik[0, 0, 0]) in (1, 2)


def test_karar_belirsiz_personele():
    g = _gecis()
    _oy(g, "34ABC123", [1], enk=0.96)
    g.oylama.kutu(_z(2), 1)
    g.kutulu = (0.8, _kare(5), 200.0)
    gonder, _satir = _karar(g)
    assert [(x.tur, x.tahmin, x.zaman) for x in gonder] == [("OKUNAMADI", "34ABC123", _z(1))]
    assert int(gonder[0].kirpik[0, 0, 0]) == 5


def test_karar_duran_arac_plakasiz_personele():
    g = _gecis()
    g.durgun_kirpik = _kare(8)
    gonder, _ = _karar(g, durdu=True, arac_boyu=True)
    assert [(x.tur, x.tahmin, x.zaman) for x in gonder] == [("OKUNAMADI", None, _z(0))]
    assert int(gonder[0].kirpik[0, 0, 0]) == 8


def test_karar_plakasiz_hareket_gonderilmez():
    g = _gecis()
    assert _karar(g, durdu=False)[0] == []                 # geçip giden (yaya, gölge)
    assert _karar(g, durdu=True, arac_boyu=False)[0] == []  # duran ama küçük
    _gonder, satir = _karar(g)
    assert any(okuma.PLAKASIZ_ISARETI in s for s in satir), satir


def test_karar_ayrilis_personele_bir_sey_yazmaz():
    g = _gecis()
    g.oylama.kutu(_z(1), 1); g.oylama.kutu(_z(2), 2)        # belirsiz olurdu
    g.durgun_kirpik = _kare(8)
    gonder, satir = _karar(g, ayrilis_sahne=True, durdu=True)
    assert gonder == [] and any(okuma.AYRILIS_ISARETI in s for s in satir), satir


def test_karar_ayrilis_gonderilen_plakayi_bastirir_digerini_gonderir():
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    _oy(g, "06KZ4581", [3, 4])
    gonder, _ = _karar(g, ayrilis_sahne=True, son_durdu_plaka="34ABC12")   # bir karakter fark
    assert [x.plaka for x in gonder] == ["06KZ4581"]


def test_karar_arka_planda_gonderilen_plaka_ayrilistir():
    # Işık değişti, sahne benzemiyor — ama geçişten ÖNCEKİ durgun karede
    # gönderilmiş plaka okunuyordu: bu, duran aracın gidişi.
    g = _gecis()
    g.arka_okunan = {"34ABC123"}
    _oy(g, "34ABC123", [1, 2])
    g.oylama.kutu(_z(3), 3)
    assert _karar(g, son_durdu_plaka="34ABC123")[0] == []


def test_karar_altmis_saniye_ayni_plaka():
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    assert _karar(g, son_gonderilen=[("34ABC123", 950.0)], simdi=1000.0)[0] == []
    assert _karar(g, son_gonderilen=[("34ABC128", 950.0)], simdi=1000.0)[0] == []
    assert len(_karar(g, son_gonderilen=[("34ABC123", 930.0)], simdi=1000.0)[0]) == 1


def test_karar_altmis_saniye_belirsiz_tahmin_de():
    g = _gecis()
    _oy(g, "34ABC123", [1], enk=0.96)
    g.oylama.kutu(_z(2), 1)
    assert _karar(g, son_gonderilen=[("34ABC123", 990.0)], simdi=1000.0)[0] == []


def test_karar_bozuk_okuyucu():
    g = _gecis()
    g.durgun_kirpik = _kare(4)
    gonder, _ = _karar(g, bozuk=True, arac_boyu=True)
    assert [(x.tur, x.tahmin) for x in gonder] == [("OKUNAMADI", None)]
    assert _karar(g, bozuk=True, arac_boyu=False)[0] == []           # yaya personeli boğmasın
    assert _karar(g, bozuk=True, arac_boyu=True, ayrilis_sahne=True)[0] == []


ESIK = dict(arac_esik=0.35, arac_gecis_esik=0.60)


def _arac(g: okuma.Gecis, durgun=None, enb=None, arka=(), insan=None, kirpik=None):
    """Geçişin ölçülmüş hâli: `durgun` / `enb` YENİ araç puanları, `arka` önceki karedeki kutular
    (None = önceki kare ölçülmedi)."""
    g.arac_durgun, g.arac_max, g.insan_max = durgun, enb, insan
    g.arka_araclar = None if arka is None else [_ak(*k) for k in arka]
    g.arac_kirpik = kirpik
    return g


def test_karar_duran_ama_arac_gorulmedi_gonderilmez():
    # Sahada 2026-11-07 (1.3.0'ın ilk günü): kameranın önünde DURAN iki kişi
    # araç boyunda sayıldı ve "Çözülmemiş kayıt" oldu.
    g = _arac(_gecis(), durgun=0.0, enb=0.27, insan=0.91)
    g.durgun_kirpik = _kare(8)
    gonder, satir = _karar(g, durdu=True, arac_boyu=True, **ESIK)
    assert gonder == [], gonder
    assert any(okuma.PLAKASIZ_ISARETI in s and okuma.ARAC_YOK_ISARETI in s for s in satir), satir


def test_karar_park_etmis_arac_yaninda_duran_yaya_gonderilmez():
    # Park etmiş araç kadrajda; yanında insan duruyor: durulan karede YENİ
    # araç yok (kareyi_isle park etmiş aracı saymadı) → hiçbir şey.
    g = _arac(_gecis(), durgun=0.0, enb=0.0, arka=[PARK + (0.47,)], insan=0.9)
    g.durgun_kirpik = _kare(8)
    gonder, satir = _karar(g, durdu=True, arac_boyu=True, **ESIK)
    assert gonder == [] and any(okuma.ARAC_YOK_ISARETI in s for s in satir), satir


def test_karar_duran_yeni_arac_personele():
    # 0.40: duran eşiğinin (0.35) üstü ama geçen eşiğinin (0.60) altı — örneğin
    # gece zayıf görülen, DURAN araç. Yalnızca kural 1 yakalar.
    g = _arac(_gecis(), durgun=0.40, enb=0.40)
    g.durgun_kirpik = _kare(8)
    gonder, _ = _karar(g, durdu=True, arac_boyu=True, **ESIK)
    assert [(x.tur, x.tahmin, x.zaman) for x in gonder] == [("OKUNAMADI", None, _z(0))]
    assert int(gonder[0].kirpik[0, 0, 0]) == 8


def test_karar_sahadaki_kacirma_personele_gider():
    # Sahada 2026-11-07 17:51 / 17:56 / 18:05 (1.3.1): araç sabit hızla geçti.
    # Yavaş gelirken "geçişten önceki" kareye uzakta girdi (plaka kutusuyla),
    # gidince boş şerit o kareye benzemedi → "araç durdu", durulan karede araç
    # yok. 1.3.1 hiçbir şey göndermedi (arka_kutulu + "önce de vardı").
    g = _arac(_gecis(), durgun=0.0, enb=0.94, arka=[UZAK + (0.45,)], insan=0.84,
              kirpik=_kare(6))
    g.arka_kutulu = True
    g.arka_plaka_sayisi = 1
    g.durgun_kirpik = _kare(8)
    gonder, satir = _karar(g, durdu=True, arac_boyu=True, **ESIK)
    assert [(x.tur, x.tahmin, x.zaman) for x in gonder] == [("OKUNAMADI", None, _z(0))], satir
    assert int(gonder[0].kirpik[0, 0, 0]) == 6                 # aracın göründüğü kare
    assert any(okuma.PLAKASIZ_ARAC_ISARETI in s for s in satir), satir
    # Teşhis: önceki karede ne vardı, kayda yazılır (yalnızca sayılar).
    assert any("önce: 1 araç, 1 plaka kutusu" in s for s in satir), satir


def test_karar_gecen_plakasiz_arac_personele():
    # Sahibin kararı (2026-11-07): durmadan geçen ve plakası hiç okunamayan
    # ARAÇ da personele (1.3.0'da sessizce düşüyordu). Fotoğraf = aracın en
    # iyi görüldüğü kare, son kare değil (araç gitmiş olabilir).
    g = _arac(_gecis(), enb=0.85, insan=0.1, kirpik=_kare(6))
    g.son_kirpik = _kare(9)
    gonder, satir = _karar(g, durdu=False, arac_boyu=True, **ESIK)
    assert [(x.tur, x.tahmin, x.zaman) for x in gonder] == [("OKUNAMADI", None, _z(0))]
    assert int(gonder[0].kirpik[0, 0, 0]) == 6
    assert any(okuma.PLAKASIZ_ARAC_ISARETI in s for s in satir), satir
    # "Plakasız hareket" sayılmaz: durum'da iki kez sayılmasın.
    assert not any(okuma.PLAKASIZ_ISARETI in s for s in satir), satir


def test_karar_yeni_arac_kosullari():
    tamam = dict(enb=0.85)
    durumlar = [
        ("zayıf yeni araç (gölge, kenar parçası)", dict(enb=0.50), {}, []),
        ("araç ölçülmedi", dict(enb=None), {}, []),
        ("hareket küçük", tamam, dict(arac_boyu=False), []),
        ("gönderilmiş aracın ayrılışı", tamam, dict(ayrilis_sahne=True), []),
        ("araç bulucu yok / bozuk → 1.3.0 (geçen plakasız düşer)", tamam, dict(esiksiz=True), []),
        # Önceki kare ölçülmedi: ne "yeni" bilinmez → 1.3.0 kuralı.
        ("önceki kare ölçülmedi, geçti", dict(enb=0.85, arka=None), {}, []),
        ("önceki kare ölçülmedi, durdu", dict(enb=0.85, durgun=0.0, arka=None),
         dict(durdu=True), ["OKUNAMADI"]),
        ("önceki kare ölçülmedi, durdu, önceki karede plaka", dict(enb=0.85, durgun=0.0, arka=None),
         dict(durdu=True, arka_kutulu=True), []),
    ]
    for ad, alan, ek, beklenen in durumlar:
        g = _arac(_gecis(), **alan)
        g.durgun_kirpik = _kare(8)
        g.arka_kutulu = ek.pop("arka_kutulu", False)
        esik = {} if ek.pop("esiksiz", False) else ESIK
        gonder, _ = _karar(g, **{"durdu": False, "arac_boyu": True, **ek, **esik})
        assert [x.tur for x in gonder] == beklenen, f"{ad}: {gonder}"


def test_karar_bulucuyla_onceki_karedeki_plaka_engel_degil():
    # 1.3.0'ın gidiş kuralı (önceki karede plaka kutusu → gidiş) bulucu
    # varken kullanılmaz: o kuralı sahada YAVAŞ GELEN araç tetikledi. Gidişin
    # kendisi zaten kapalı: gönderilmiş araç ayrılış sayılır (yukarıda).
    g = _arac(_gecis(), enb=0.85)
    g.arka_kutulu = True
    assert [x.tur for x in _karar(g, durdu=False, arac_boyu=True, **ESIK)[0]] == ["OKUNAMADI"]


def test_karar_duran_arac_bilinmiyorsa_personele():
    # Durulan kare ölçülemedi (işçi yetişmedi): personele (kaçırmak yerine),
    # ve sahada teşhis için kayda yazılır.
    g = _arac(_gecis(), durgun=None, enb=0.10)
    g.durgun_kirpik = _kare(8)
    gonder, satir = _karar(g, durdu=True, arac_boyu=True, **ESIK)
    assert [x.tur for x in gonder] == ["OKUNAMADI"]
    assert any(okuma.ARAC_YETISMEDI_ISARETI in s for s in satir), satir
    # Araç bulucu yok / bozuk (eşik verilmedi): ölçüm ne derse desin 1.3.0 kuralı.
    g = _arac(_gecis(), durgun=0.0, enb=0.0)
    g.durgun_kirpik = _kare(8)
    assert [x.tur for x in _karar(g, durdu=True, arac_boyu=True)[0]] == ["OKUNAMADI"]


def test_karar_arac_bulucu_plakayi_engellemez():
    # Emin plaka da belirsiz plaka da araç bulucunun puanına BAKMAZ.
    g = _arac(_gecis(), durgun=0.0, enb=0.0)
    _oy(g, "34ABC123", [1, 2])
    gonder, _ = _karar(g, durdu=True, **ESIK)
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "34ABC123")]
    g = _arac(_gecis(), durgun=0.0, enb=0.0)
    _oy(g, "34ABC123", [1], enk=0.96)
    g.oylama.kutu(_z(2), 1)
    gonder, _ = _karar(g, durdu=True, **ESIK)
    assert [(x.tur, x.tahmin) for x in gonder] == [("OKUNAMADI", "34ABC123")]


def test_karar_bozuk_okuyucu_arac_bulucuya_bakmaz():
    # Okuyucu bozukken işçi iş almaz, araç bulucu da çalışmaz: 1.3.0 kuralı.
    g = _arac(_gecis(), durgun=0.0, enb=0.0)
    g.durgun_kirpik = _kare(4)
    assert [x.tur for x in _karar(g, bozuk=True, arac_boyu=True, **ESIK)[0]] == ["OKUNAMADI"]


def test_karar_iki_arac_sirayla():
    g = _gecis()
    _oy(g, "06KZ4581", [3, 4])
    _oy(g, "34ABC123", [1, 2])
    gonder, _ = _karar(g)
    assert [x.plaka for x in gonder] == ["34ABC123", "06KZ4581"] or \
        [x.zaman for x in gonder] == sorted(x.zaman for x in gonder)


def test_karar_satirlarinda_plaka_yok():
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    _oy(g, "06KZ4581", [3], enk=0.96)
    g.oylama.kutu(_z(9), 9)
    _gonder, satirlar = _karar(g)
    for s in satirlar:
        assert "34ABC123" not in s and "06KZ4581" not in s, s


# ------------------------------------------- 1.4.0: araç izleme (kare işi) ---

def _gri() -> np.ndarray:
    return np.zeros((120, 160), np.uint8)


def _bekle_kare(isci, n=1, sn=3.0):
    bitis, sonuc = time.monotonic() + sn, []
    while time.monotonic() < bitis and len(sonuc) < n:
        sonuc += isci.biten_kareler()
        time.sleep(0.01)
    return sonuc


def test_isci_kare_iki_modelin_sonucunu_birlestirir():
    # İzleme bir karenin İKİ modelden sonucunu birlikte ister (plaka → araç ataması).
    p = SahtePlakaci({1: [ORTA, KENAR]}, {(1, ORTA): [("34ABC123", 0.99), ("34ABC123", 0.99)]},
                     bekle=0.05)
    a = SahteArac({1: ([YAKIN + (0.8,)], 0.3)}, bekle=0.2)
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=lambda s: None, arac=a)
    try:
        assert isci.ikisi_bos()
        isci.ver(okuma.Is(None, _kare(1), _z(1), 0, kare=okuma.KareIsi(7, 12.5, _gri())))
        time.sleep(0.1)
        assert isci.bos_mu() and not isci.ikisi_bos(), "araç bulucu sürerken ikisi boş değil"
        sonuc = _bekle_kare(isci)
        assert len(sonuc) == 1 and isci.ikisi_bos(), sonuc
        o = sonuc[0]
        assert (o.no, o.mono, o.zaman) == (7, 12.5, _z(1)) and int(o.kirpik[0, 0, 0]) == 1
        assert [round(k.skor, 2) for k in o.araclar] == [0.8], o.araclar
        assert [k for k, _ in o.plakalar] == [ORTA, KENAR], o.plakalar
        assert o.plakalar[0][1][1] == ("34ABC123", 0.99) and o.plakalar[1][1] is None, o.plakalar
        assert isci.biten_kareler() == []
    finally:
        isci.durdur()


def test_f6_isci_karesi_tam_cozunurlugu_tasir():
    # 1.4.8 F6: izleme karesinin Olcum'u küçültülmemiş kırpıntıyı taşır
    # (plakasız kartın yakın planı izcide ondan kesilir).
    p = SahtePlakaci({1: [ORTA]}, {(1, ORTA): [("34ABC123", 0.99), ("34ABC123", 0.99)]})
    isci = okuma.Isci(p, haric=None, oku_esik=0.95, kayit=lambda s: None)
    try:
        tam = _tam()
        isci.ver(okuma.Is(None, _kare(1), _z(1), 0, tam=tam, kare=okuma.KareIsi(7, 12.5, _gri())))
        sonuc = _bekle_kare(isci)
        assert len(sonuc) == 1 and sonuc[0].tam is tam, sonuc
        assert sonuc[0].plakalar.tam is tam
    finally:
        isci.durdur()


def test_isci_kare_model_hatasi_birlesimi_bitirir():
    # Bir modelin hatası o kısmı None yapar; kare yine biter (izci "ölçülmedi" sayar).
    isci = okuma.Isci(SahtePlakaci(), haric=None, oku_esik=0.95, kayit=lambda s: None,
                      arac=SahteArac(hata=True))
    try:
        isci.ver(okuma.Is(None, _kare(1), _z(1), 0, kare=okuma.KareIsi(1, 1.0, _gri())))
        o = _bekle_kare(isci)[0]
        assert o.araclar is None and o.plakalar == [], o
    finally:
        isci.durdur()
    isci = okuma.Isci(SahtePlakaci(hata=True), haric=None, oku_esik=0.95, kayit=lambda s: None,
                      arac=SahteArac({1: ([YAKIN + (0.8,)], 0.0)}))
    try:
        isci.ver(okuma.Is(None, _kare(1), _z(1), 0, kare=okuma.KareIsi(1, 1.0, _gri())))
        o = _bekle_kare(isci)[0]
        assert o.plakalar is None and len(o.araclar) == 1, o
    finally:
        isci.durdur()
    # Bulucusuz işçi: kare yalnızca plakayla biter.
    isci = okuma.Isci(SahtePlakaci(), haric=None, oku_esik=0.95, kayit=lambda s: None)
    try:
        isci.ver(okuma.Is(None, _kare(1), _z(1), 0, kare=okuma.KareIsi(1, 1.0, _gri())))
        o = _bekle_kare(isci)[0]
        assert o.araclar is None and o.plakalar == [], o
    finally:
        isci.durdur()


def test_plakalari_yaz_plaka_isle_ile_ayni():
    # İzin plaka yazımı geçişinkiyle (1.3.4) birebir: aynı kare, aynı oylama.
    okumalar = {(1, ORTA): [("34ABC123", 0.99), ("34ABC123", 0.97)],
                (1, KENAR): [("06KZ4581", 1.0), ("06KZ4581", 1.0)],
                (2, ORTA): [("34ABC123", 0.96), ("34ABC12", 0.90)]}
    p = SahtePlakaci({1: [ORTA, KENAR], 2: [ORTA]}, okumalar)
    g1, g2 = _gecis(1), _gecis(2)
    for no in (1, 2):
        okuma._plaka_isle(p, g1, _kare(no), _z(no), no, None, 0.95, False)
        olc = okuma.plakalari_olc(p, _kare(no), None, 0.95)
        okuma.plakalari_yaz(g2, _kare(no), _z(no), no, olc)
    k1, k2 = g1.oylama.karar(), g2.oylama.karar()
    assert k1 == k2, (k1, k2)
    assert g1.kutulu[0] == g2.kutulu[0] and set(g1.en_iyi) == set(g2.en_iyi)


def test_kirpma_alaninin_kenarindaki_plaka_okunmaz():
    # 1.4.0: kırpma alanının (çokgen) eğik kenarı da bir KENARDIR: ona değen
    # plaka kesik sayılır, okuyucu çağrılmaz; çoğu dışarıdaki kutu hiç sayılmaz.
    m = plaka.AlanMaskesi.cokgenden([(0, 0), (EN, 0), (0, BOY)], EN, BOY)   # sol üst üçgen
    ic = K(100, 100, 300, 145, 0.9)
    # Köşegen y = 668 − 0.426·x kutunun sağ alt köşesini kesiyor (~%8 dışarıda).
    kesik = K(700, 300, 800, 345, 0.9)
    disari = K(1300, 500, 1500, 545, 0.9)       # tamamen dışarıda
    okumalar = {(1, k): [("34ABC123", 0.99), ("34ABC123", 0.99)] for k in (ic, kesik, disari)}
    p = SahtePlakaci({1: [ic, kesik, disari]}, okumalar)
    assert okuma.kutulari_bul(p, _kare(1), m) == [ic, kesik], okuma.kutulari_bul(p, _kare(1), m)
    assert okuma.kutuyu_oku(p, _kare(1), ic, m, 0.95) is not None
    assert okuma.kutuyu_oku(p, _kare(1), kesik, m, 0.95) is None
    # 1.4.3: kesik kutu yalnızca tahmin için okunur (sahada 19.11 14:53).
    assert okuma.kesik_oku(p, _kare(1), kesik, m) == [("34ABC123", 0.99)] * 2
    assert okuma.kesik_oku(p, _kare(1), ic, m) is None


def test_izleme_kesik_plaka_karta_tahmin_olur():
    # 1.4.3: izleme yolu (plakalari_olc → plakalari_yaz → iz_karari). Sahada
    # 19.11 14:53: plaka yalnızca kesik görüldü, kart TAHMİNSİZ gitti; şimdi
    # kart tahminle gider — plaka yine gönderilmez (PLAKA değil OKUNAMADI).
    okumalar = {(no, KENAR): [("35DEA869", 0.997), ("35DEA869", 0.998)] for no in (1, 2, 3)}
    p = SahtePlakaci({no: [KENAR] for no in (1, 2, 3)}, okumalar)
    g = _gecis()
    for no in (1, 2, 3):
        olc = okuma.plakalari_olc(p, _kare(no), None, 0.95)
        assert [k for k, _ in olc] == [KENAR] and isinstance(olc[0][1], okuma.Kesik), olc
        okuma.plakalari_yaz(g, _kare(no), _z(no), no, olc)
    assert g.en_iyi == {} and g.kutulu is not None
    gonder, _ = _iz_karari(g)
    assert [(x.tur, x.plaka, x.tahmin) for x in gonder] == [("OKUNAMADI", None, "35DEA869")], gonder
    # Okuyucu kesik kutudan bir şey okumadıysa ölçüm 1.4.2'deki gibi None.
    olc = okuma.plakalari_olc(SahtePlakaci({1: [KENAR]}, {}), _kare(1), None, 0.95)
    assert olc == [(KENAR, None)], olc


def _teshis(kutular, okumalar, n=3, tam=None):
    p = SahtePlakaci({no: kutular for no in range(1, n + 1)},
                     {(no, k): v for no in range(1, n + 1) for k, v in okumalar.items()})
    g = _gecis()
    for no in range(1, n + 1):
        olc = okuma.plakalari_olc(p, _kare(no), None, 0.95, tam)
        okuma.plakalari_yaz(g, _kare(no), _z(no), no, olc)
    s = okuma.plaka_teshisi(g, 0.95)
    assert not any(m in s for m in ("34ABC", "06KZ")), f"satırda plaka metni: {s}"
    return s, g


def test_plaka_teshisi_nedenleri():
    # 1.4.6 L (sahibin kararı 25.11): her izin kararında plakanın neden
    # okunmadığı tek satırda — kural, en geniş kutu (tam çözünürlük px), en
    # iyi okuma (iki kırpıntının düşüğü = en düşük karakter olasılığı).
    # Plaka metni ASLA yazılmaz.
    iki = K(900, 300, 1100, 345, 0.9)
    s, g = _teshis([], {})
    assert "bulunmadı" in s and okuma.plaka_kirpigi(g) is None, s
    s, g = _teshis([KENAR], {KENAR: [("34ABC123", 0.99)] * 2})
    assert "kenara değiyor" in s and okuma.plaka_kirpigi(g) is not None, s
    s, _ = _teshis([ORTA], {ORTA: [("34ABC123", 0.99), ("34ABC128", 0.98)]})
    # Sayaç kısmı da "uyuşmadı" kelimesini taşır: nedeni ve sayıları ayrı ayrı.
    assert "dar/geniş uyuşmadı —" in s and "uyuşmadı 3, eşik altı 0" in s, s
    s, _ = _teshis([ORTA], {ORTA: [("34ABC123", 0.93), ("34ABC123", 0.90)]})
    assert "0.95 altı" in s and "en iyi 0.90" in s, s
    s, _ = _teshis([ORTA], {ORTA: [("34ABC123", 0.97), ("34ABC123", 0.96)]}, n=1)
    assert "tek görünüm" in s, s
    s, _ = _teshis([ORTA, iki], {ORTA: [("34ABC123", 0.99)] * 2, iki: [("06KZ4581", 0.99)] * 2})
    assert "çok plaka" in s, s
    s, g = _teshis([ORTA], {ORTA: [("34ABC123", 0.99)] * 2})
    assert "okundu" in s and "200 px" in s, s
    k = okuma.plaka_kirpigi(g)
    assert k is not None and k.shape[:2] == (45, 200), None if k is None else k.shape
    # Kırpık en iyi kutunun: önce görülen kesik kutu (38 px boy) değil, emin okunan.
    _, g = _teshis([KENAR, ORTA], {KENAR: [("34ABC123", 0.99)] * 2,
                                   ORTA: [("34ABC123", 0.99)] * 2})
    assert okuma.plaka_kirpigi(g).shape[:2] == (45, 200), okuma.plaka_kirpigi(g).shape
    # Tam çözünürlük (1.3.4): genişlik ve kırpık büyük resimden.
    tam = np.zeros((BOY * 2, EN * 2, 3), np.uint8)
    tam[0, 0, 0] = 1
    s, g = _teshis([ORTA], {}, n=1, tam=tam)
    assert "okunamadı" in s and "400 px" in s, s
    assert okuma.plaka_kirpigi(g).shape[:2] == (90, 400)


def _iz_karari(g, **kw):
    v = dict(olay_zamani=_z(50), son_gonderilen=[], simdi=1000.0, arac_gecis_esik=0.60)
    v.update(kw)
    return okuma.iz_karari(g, **v)


def test_iz_karari():
    # Emin plaka → PLAKA; zamanı OLAYIN anı (ilk okunduğu an değil — saatlerce
    # duran aracın çıkışı eski zamanla gitmesin).
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    gonder, _ = _iz_karari(g)
    assert [(x.tur, x.plaka, x.zaman) for x in gonder] == [("PLAKA", "34ABC123", _z(50))]
    # 60 sn içinde aynı plaka gitmez (sunucunun kuralıyla aynı).
    gonder, satir = _iz_karari(g, son_gonderilen=[("34ABC123", 990.0)])
    assert gonder == [] and any(gunluk.AYRILIS_ISARETI in s for s in satir), satir
    # Personele (ısınmada kapıda olan araç): emin plaka TAHMİN olarak gider.
    gonder, _ = _iz_karari(g, personele=True)
    assert [(x.tur, x.tahmin) for x in gonder] == [("OKUNAMADI", "34ABC123")], gonder
    # Bir izde iki FARKLI emin plaka: iki araç karışmış — personele, plaka gitmez.
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    _oy(g, "06KZ4581", [3, 4])
    gonder, satir = _iz_karari(g)
    assert [x.tur for x in gonder] == ["OKUNAMADI"] and gonder[0].plaka is None, gonder
    # 1.4.7 F1 (28.11 15:59, 35AOL140): iki plakalı izin kartı GÜVEN taşımaz —
    # sunucunun tahmin kuralı (077 D) ilk plakanın 1.00'ıyla bilet kapattı.
    assert gonder[0].guven is None, gonder[0].guven
    assert any("iki plaka" in s for s in satir), satir
    for s in satir:
        assert "34ABC123" not in s and "06KZ4581" not in s, s
    # Emin + belirsiz: yalnızca emin gider.
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    _oy(g, "06KZ4581", [3], enk=0.96)
    g.oylama.kutu(_z(9), 9)
    gonder, _ = _iz_karari(g)
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "34ABC123")], gonder
    # Yalnız belirsiz → tahminle personele.
    g = _gecis()
    _oy(g, "34ABC123", [1], enk=0.96)
    g.oylama.kutu(_z(2), 1)
    g.kutulu = (0.8, _kare(5), 200.0)
    gonder, _ = _iz_karari(g)
    assert [(x.tur, x.tahmin, x.zaman) for x in gonder] == [("OKUNAMADI", "34ABC123", _z(50))]
    # Plakasız: net araç (≥ 0.60) personele, en iyi göründüğü kareyle; zayıfsa hiç.
    g = _gecis()
    g.arac_max, g.arac_kirpik = 0.7, _kare(8)
    gonder, satir = _iz_karari(g)
    assert [x.tur for x in gonder] == ["OKUNAMADI"] and int(gonder[0].kirpik[0, 0, 0]) == 8
    assert any(gunluk.PLAKASIZ_ARAC_ISARETI in s for s in satir), satir
    g.arac_max = 0.5
    gonder, satir = _iz_karari(g)
    assert gonder == [] and any(gunluk.ARAC_YOK_ISARETI in s for s in satir), satir


def test_plakalari_yaz_tahmin_guveni_dusuk_kirpinti():
    # 1.4.7 F1 (28.11 12:36, 35BBT810): eşik altı okumanın tahmin güveni İKİ
    # kırpıntının düşüğü — teşhis satırı 0.88 dedi, kart > 0.90 gitti ve
    # sunucu park etmiş aracın biletini kapattı.
    g = _gecis()
    for no in (1, 2):
        okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                            [(ORTA, ([("35BBT810", 0.97), ("35BBT810", 0.40)], None))])
    k = g.oylama.karar()
    assert k.eminler == [] and k.belirsiz is not None, k
    assert (k.belirsiz.tahmin, k.belirsiz.guven) == ("35BBT810", 0.40), k.belirsiz
    # Kırpıntılar ayrı metin okuduysa da güven düşüğü.
    g = _gecis()
    for no in (1, 2):
        okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                            [(ORTA, ([("35AOL140", 0.97), ("35A0L140", 0.88)], None))])
    k = g.oylama.karar()
    assert k.belirsiz is not None and k.belirsiz.guven == 0.88, k.belirsiz
    gonder, _ = _iz_karari(g)
    assert [(x.tur, x.guven) for x in gonder] == [("OKUNAMADI", 0.88)], gonder


def test_iz_karari_giriste_tek_gorunum_095():
    # 1.4.8 F3c (sahibin kararı 30.11): GİRDİ olayında tek görünüm 0.95 yeter —
    # kart değil PLAKA; kayda bir satır (plaka metni yok). Başka olayda kart.
    g = _gecis()
    _oy(g, "35CLS67", [1], enk=0.9894)
    g.oylama.kutu(_z(2), 2)
    gonder, satir = _iz_karari(g, giris=True)
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "35CLS67")], gonder
    assert any(okuma.GIRIS_TEK_GORUNUM_SATIRI in s for s in satir), satir
    assert not any("35CLS67" in s for s in satir), satir
    gonder, _ = _iz_karari(g)
    assert [(x.tur, x.tahmin) for x in gonder] == [("OKUNAMADI", "35CLS67")], gonder
    # Yönü bilinmeyen olay (personele) girişte de kart — tek kapıda da.
    for tek_kapi in (False, True):
        gonder, _ = _iz_karari(g, giris=True, personele=True, tek_kapi=tek_kapi)
        assert [x.tur for x in gonder] == ["OKUNAMADI"], (tek_kapi, gonder)
    # 0.95 altı girişte de kart.
    g = _gecis()
    _oy(g, "35CLS67", [1], enk=0.94)
    g.oylama.kutu(_z(2), 2)
    gonder, _ = _iz_karari(g, giris=True)
    assert [x.tur for x in gonder] == ["OKUNAMADI"], gonder
    # İki farklı plaka tek görünümle: iki araç karışmış olabilir — kart, güvensiz.
    g = _gecis()
    _oy(g, "35CLS67", [1], enk=0.97)
    _oy(g, "06KZ4581", [5], enk=0.97)
    gonder, _ = _iz_karari(g, giris=True)
    assert [(x.tur, x.guven) for x in gonder] == [("OKUNAMADI", None)], gonder
    # Zaten emin olan (iki görünüm) plaka: satır yazılmaz.
    g = _gecis()
    _oy(g, "35CLS67", [1, 2], enk=0.97)
    gonder, satir = _iz_karari(g, giris=True)
    assert [x.tur for x in gonder] == ["PLAKA"], gonder
    assert not any(okuma.GIRIS_TEK_GORUNUM_SATIRI in s for s in satir), satir


def test_iz_karari_giris_tek_gorunum_uyusmadi():
    # 1.4.9 (55TA530, 03.12 11:51; sahibin kararı 04.12): tek görünüm emin ama
    # bir karede dar/geniş kırpıntı uyuşmadı — 0.95 kullanılmaz, kart gider;
    # kayda satır (plaka metni yok). Uyuşmayan kare yoksa PLAKA, işaretli.
    g = _gecis()
    _oy(g, "35TA530", [1], enk=0.9894)
    g.oylama.kutu(_z(2), 2)
    g.teshis.uyusmadi = 1
    gonder, satir = _iz_karari(g, giris=True)
    assert [x.tur for x in gonder] == ["OKUNAMADI"], gonder
    assert any(okuma.GIRIS_TEK_RET_SATIRI in s for s in satir), satir
    assert not any(okuma.GIRIS_TEK_GORUNUM_SATIRI + " 0" in s for s in satir), satir
    assert not any("35TA530" in s for s in satir), satir
    g.teshis.uyusmadi = 0
    gonder, satir = _iz_karari(g, giris=True)
    assert [(x.tur, x.tek_gorunum) for x in gonder] == [("PLAKA", True)], gonder
    assert not any(okuma.GIRIS_TEK_RET_SATIRI in s for s in satir), satir
    # Olağan kuralla emin (iki görünüm): işaret yok, uyuşmayan kare olsa da.
    g = _gecis()
    _oy(g, "35TA530", [1, 2], enk=0.97)
    g.teshis.uyusmadi = 3
    gonder, satir = _iz_karari(g, giris=True)
    assert [(x.tur, x.tek_gorunum) for x in gonder] == [("PLAKA", False)], gonder
    assert not any(okuma.GIRIS_TEK_RET_SATIRI in s for s in satir), satir


def test_iz_karari_giris_tek_esik_ayardan():
    # 01.12 (sahibin kararı): girişin tek görünüm eşiği ayar (Oylama'da).
    # 0.99 = kural kapalı: 0.9894'lük tek görünüm girişte de kart, satır yok.
    # Kayıt satırı kullanılan eşiği yazar.
    def gecis(esik):
        return okuma.Gecis(1, _z(0), plaka.Oylama(k_oy=2, oran=0.6, tek_esik=0.99, m_kutu=2,
                                                  giris_tek_esik=esik))
    g = gecis(0.99)
    _oy(g, "35CLS67", [1], enk=0.9894)
    g.oylama.kutu(_z(2), 2)
    gonder, satir = _iz_karari(g, giris=True)
    assert [x.tur for x in gonder] == ["OKUNAMADI"], gonder
    assert not any("girişte tek görünüm" in s for s in satir), satir
    g = gecis(0.97)
    _oy(g, "35CLS67", [1], enk=0.975)
    g.oylama.kutu(_z(2), 2)
    gonder, satir = _iz_karari(g, giris=True)
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "35CLS67")], gonder
    assert any("girişte tek görünüm 0.97 ile emin sayıldı" in s for s in satir), satir
    g = gecis(0.97)
    _oy(g, "35CLS67", [1], enk=0.96)
    g.oylama.kutu(_z(2), 2)
    gonder, _ = _iz_karari(g, giris=True)
    assert [x.tur for x in gonder] == ["OKUNAMADI"], gonder


def test_iz_karari_tek_kare_emin_ve_yerinde_duran_plaka():
    # 1.4.8 F3a: tek karede emin okunan tahmin kartla işaretli gider.
    g = _gecis()
    _oy(g, "34EVR165", [1])
    g.oylama.kutu(_z(2), 2)
    gonder, _ = _iz_karari(g)
    assert [(x.tur, x.tahmin, x.tek_kare_emin) for x in gonder] == [
        ("OKUNAMADI", "34EVR165", True)], gonder
    g = _gecis()
    _oy(g, "34EVR165", [1], enk=0.93)
    g.oylama.kutu(_z(2), 2)
    gonder, _ = _iz_karari(g)
    assert [x.tek_kare_emin for x in gonder] == [False], gonder
    # 1.4.8 F3b: plakalari_yaz ölçümlerle gelen iz kutusunu konum olarak
    # yazar; iz yürürken yerinde kalan plaka yok sayılır, kayıt satırı yazılır
    # (plaka metni yok).
    g = _gecis()
    for no in range(4):
        olc = okuma.PlakaOlcumleri(
            [(ORTA, ([("35CLS67", 0.99), ("35CLS67", 0.99)], ("35CLS67", 0.99)))])
        olc.iz_kutu = (120 * no, 0, 120 * no + 900, 500)
        okuma.plakalari_yaz(g, _kare(no), _z(no), no, olc)
    g.arac_max = 0.9
    gonder, satir = _iz_karari(g)
    assert [(x.tur, x.plaka, x.tahmin) for x in gonder] == [("OKUNAMADI", None, None)], gonder
    assert any(okuma.SABIT_PLAKA_SATIRI in s for s in satir), satir
    assert not any("35CLS67" in s for s in satir), satir
    # İz kutusu yoksa (eski yol) eskisi gibi PLAKA.
    g = _gecis()
    for no in range(4):
        okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                            [(ORTA, ([("35CLS67", 0.99), ("35CLS67", 0.99)], ("35CLS67", 0.99)))])
    gonder, _ = _iz_karari(g)
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "35CLS67")], gonder


def test_iz_karari_plakasiz_kart_bolum_karesiyle():
    # 1.4.8 N2 (29.11 21:16): plakasız kartın fotoğrafı son hareket
    # bölümünün en iyi karesi; yoksa ömrün en iyisi. Eşik ömrün en iyisi.
    g = _gecis()
    g.arac_max, g.arac_kirpik, g.bolum_kirpik = 0.9, _kare(3), _kare(7)
    gonder, _ = _iz_karari(g)
    assert [x.tur for x in gonder] == ["OKUNAMADI"] and int(gonder[0].kirpik[0, 0, 0]) == 7
    g.bolum_kirpik = None
    gonder, _ = _iz_karari(g)
    assert int(gonder[0].kirpik[0, 0, 0]) == 3
    assert okuma.Gecis(1, _z(0), plaka.Oylama()).bolum_kirpik is None


def _birlesik_gecis() -> okuma.Gecis:
    return okuma.Gecis(1, _z(0), plaka.Oylama(k_oy=2, oran=0.6, tek_esik=0.99, m_kutu=2,
                                              birlesik=True))


def test_plakalari_yaz_yarim_oy_ve_birlesik_karar():
    # 1.4.1: iki kırpıntı AYNI metni (her biri ≥ 0.50) verdiyse yarım oy; üç
    # farklı görünüm → birleşik emin plaka (sahada 35CKM57 0.94 / 0.53 gibi).
    g = _birlesik_gecis()
    for no in (1, 2, 3):
        okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                            [(ORTA, ([("35CKM57", 0.94), ("35CKM57", 0.53)], None))])
    # Daha net ama OKUNAMAYAN (kesik) bir kutunun karesi: kanıt fotoğrafı o
    # olmamalı — plakanın okunduğu kare gitmeli (bağımsız inceleme, 2026-11-09).
    okuma.plakalari_yaz(g, _kare(4), _z(4), 4,
                        [(K(ORTA.x1, ORTA.y1, ORTA.x2, ORTA.y2, 0.99), None)])
    k = g.oylama.karar()
    assert [(e.metin, e.birlesik) for e in k.eminler] == [("35CKM57", True)], k
    gonder, satir = _iz_karari(g)
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "35CKM57")], gonder
    assert int(gonder[0].kirpik[0, 0, 0]) == 1, int(gonder[0].kirpik[0, 0, 0])
    assert any(gunluk.BIRLESIK_ISARETI in s for s in satir), satir
    assert all("35CKM57" not in s for s in satir), satir          # kayda plaka yazılmaz
    # Bir karede kırpıntılar anlaşmadı (35CKM51): rakip görüldü — emin değil.
    g = _birlesik_gecis()
    for no in (1, 2, 3):
        okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                            [(ORTA, ([("35CKM57", 0.94), ("35CKM57", 0.53)], None))])
    okuma.plakalari_yaz(g, _kare(4), _z(4), 4,
                        [(ORTA, ([("35CKM57", 0.94), ("35CKM51", 0.93)], None))])
    assert g.oylama.karar().eminler == []
    # Kırpıntıların anlaşmadığı kare (öteki metin bambaşka) yarım oy DEĞİL:
    # iki anlaşan görünüm + bir anlaşmayan = yalnızca iki görünüm.
    g = _birlesik_gecis()
    for no in (1, 2):
        okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                            [(ORTA, ([("35CKM57", 0.94), ("35CKM57", 0.53)], None))])
    okuma.plakalari_yaz(g, _kare(3), _z(3), 3,
                        [(ORTA, ([("35CKM57", 0.94), ("06KZ4581", 0.60)], None))])
    assert g.oylama.karar().eminler == []
    # Kırpıntılardan biri 0.50'nin altında: yarım oy değil.
    g = _birlesik_gecis()
    for no in (1, 2, 3):
        okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                            [(ORTA, ([("35CKM57", 0.94), ("35CKM57", 0.45)], None))])
    assert g.oylama.karar().eminler == []


def test_plaka_genisligi_ve_ozet():
    # 1.4.1 kurulum yardımı (Axis'in piksel sayacı gibi): `--plaka` plakanın
    # TAM çözünürlükteki genişliğini yazar; sektör tek sıra plakada en az 130,
    # en iyi 140–160 px ister. Sahadaki kart fotoğraflarında 83–156 px.
    k = K(100, 100, 177, 120, 0.8)                       # küçültülmüş kırpıntıda 77 px
    assert abs(okuma.plaka_genisligi_tam(k, 1568, 2124) - 77 * 2124 / 1568) < 1e-6
    assert okuma.plaka_genisligi_tam(k, 1568, None) == 77.0   # küçültülmemiş
    az = okuma.plaka_boyu_ozeti([83, 92, 104, 130, 156])
    assert "104 px" in az and "yakınlaştırın" in az, az
    iyi = okuma.plaka_boyu_ozeti([140, 150, 160])
    assert "150 px" in iyi and "yakınlaştırın" not in iyi and "yeterli" in iyi, iyi
    assert okuma.plaka_boyu_ozeti([]) is None


def test_iz_arac_esigi_kapidan_gecen_plakasiz_arac():
    # Sahada 2026-11-10 (1.3.4 kaydı): plakası görülmeyen gerçek araçlar 0.46 /
    # 0.54 puanla "araç görülmedi" diye düştü — personele bile gitmedi.
    # İzleyicinin KAPIDAN geçtiğini gördüğü araç (GİRDİ / ÇIKTI) personele
    # izin doğum eşiğinden (0.35) gider; sahadaki fotoğraflarda insanlar en
    # çok 0.27 aldı. Kapı kanıtı olmayan olaylar 0.60'ta kalır.
    # 1.4.2 (A3): tek karede kapıda görülen hareketli araç (TEK_KARE) da
    # doğum eşiğinden gider — test_tek_kare_plakasiz_arac_dogum_esiginden.
    for tur in ("GIRDI", "CIKTI", "TEK_KARE"):
        assert okuma.iz_arac_esigi(tur, 0.35, 0.60) == 0.35, tur
    for tur in ("KAPISIZ", "ESKI_GIRDI"):
        assert okuma.iz_arac_esigi(tur, 0.35, 0.60) == 0.60, tur
    g = _gecis()
    g.arac_max, g.arac_kirpik = 0.46, _kare(8)
    gonder, _ = _iz_karari(g, arac_gecis_esik=okuma.iz_arac_esigi("GIRDI", 0.35, 0.60))
    assert [x.tur for x in gonder] == ["OKUNAMADI"], gonder
    gonder, _ = _iz_karari(g, arac_gecis_esik=okuma.iz_arac_esigi("KAPISIZ", 0.35, 0.60))
    assert gonder == [], gonder


def test_iz_personele_olaylari():
    # Plakası emin okunsa da personele giden izleme olayları: açılışta kapıda
    # olan (dışarıdan mı geldi bilinmez) ve 1.4.1'den beri yalnızca TEK karede
    # görülen (hangi yöne gitti bilinmez). Köprünün iki yeri (canlı döngü ve
    # --plaka) aynı listeyi buradan alır.
    assert okuma.iz_personele("ESKI_GIRDI") and okuma.iz_personele("TEK_KARE")
    for tur in ("GIRDI", "CIKTI", "KAPISIZ", "ICERIDE", "GERI_DONDU", "KAPIDA_BEKLIYOR"):
        assert not okuma.iz_personele(tur), tur


def test_tek_kare_plakasiz_arac_dogum_esiginden():
    # 1.4.2 (A3): sahada 11.11 13:52 hızlı giren araç yalnızca bir karede
    # görüldü (araç 0.49, plaka yok): "tek karede görüldü — gönderim yok" —
    # 0.60'ın altında kaldı, ne kart ne bilet. Tek kare kuralı zaten yalnızca
    # kapıda / kapının bir araç boyu yakınında, gerçekten hareketli araçta
    # olay verir; plakasızın eşiği GİRDİ / ÇIKTI gibi doğum eşiği.
    assert okuma.iz_arac_esigi("TEK_KARE", 0.35, 0.60) == 0.35
    g = _gecis()
    g.arac_max, g.arac_kirpik = 0.49, _kare(8)
    gonder, _ = _iz_karari(g, arac_gecis_esik=okuma.iz_arac_esigi("TEK_KARE", 0.35, 0.60),
                           personele=okuma.iz_personele("TEK_KARE"))
    assert [x.tur for x in gonder] == ["OKUNAMADI"], gonder
    assert gonder[0].tahmin is None, gonder


def test_gonderim_hareket_ipucu_varsayilan_bos():
    # 1.4.2 (B5): yön ipucu Gonderim'in SON alanı, varsayılanı None — bütün
    # mevcut kurulumlar (konumsal, 6 alan) değişmeden çalışır; iz_karari ipucu
    # koymaz (köprü olayın türünden ekler).
    g = okuma.Gonderim("PLAKA", "34ABC123", None, None, _z(1), None)
    assert g.hareket is None
    assert g._replace(hareket="GIRDI").hareket == "GIRDI"
    gecis = _gecis()
    gecis.oylama.okuma("34ABC123", 0.99, _z(1), 1)
    gecis.oylama.okuma("34ABC123", 0.99, _z(2), 2)
    gonder, _ = _iz_karari(gecis)
    assert [x.tur for x in gonder] == ["PLAKA"] and gonder[0].hareket is None, gonder


def test_tek_kare_komsulu_kuyruk_eski_esikte():
    # 1.4.2 (A3 koruması): alt kenardan çıkan aracın kuyruğu tek karelik ayrı
    # iz olarak görülebilir (test_kopru takip_gece_hizli_cikis: 0.39 ile
    # personele kart). Yanında bir saniye içinde görülmüş başka araç izi olan
    # ("komşulu") tek kare 1.4.1 gibi ARAC_GECIS_ESIK'te kalır. Komşu bilgisi
    # yalnızca TEK_KARE'yi etkiler.
    assert okuma.iz_arac_esigi("TEK_KARE", 0.35, 0.60, komsu=True) == 0.60
    assert okuma.iz_arac_esigi("TEK_KARE", 0.35, 0.60, komsu=False) == 0.35
    for tur in ("GIRDI", "CIKTI", "KAPIDA_KAYBOLDU"):
        assert okuma.iz_arac_esigi(tur, 0.35, 0.60, komsu=True) == 0.35, tur
    for tur in ("KAPISIZ", "ESKI_GIRDI"):
        assert okuma.iz_arac_esigi(tur, 0.35, 0.60, komsu=False) == 0.60, tur


def test_motosiklet_esigi_yonsuz_kapi_olayinda():
    # 1.4.3 (sahibin kararı 20.11): 19.11'de el arabası iten kişi 5 kart oldu
    # — hepsi TEK_KARE / KAPIDA_KAYBOLDU, 1-5 görünüm, plakasız, 0.37-0.52;
    # 17:38 kartı YOLO11s'te motosiklet 0.50. Yönü bilinmeyen plakasız kapı
    # olayı puanını MOTOSİKLETTEN alıyorsa moto_esik (0.60) ister. Sahibinin
    # skuter fotoğrafları 0.77-0.92. GİRDİ / ÇIKTI ve öteki sınıflar aynen.
    # 1.4.4 (sahibin kararı 21.11): 21.11 18:00:34 ve 18:11:24'te iki EL
    # ARABASI "araç girdi, kapıda görülmedi" olarak kart oldu — motosiklet
    # 0.61 / 0.56. Eşik 0.70 ve HER olay türünde (GİRDİ / ÇIKTI dahil).
    m = arac.MOTOSIKLET
    for tur in ("TEK_KARE", "KAPIDA_KAYBOLDU", "GIRDI", "CIKTI"):
        assert okuma.iz_arac_esigi(tur, 0.30, 0.60, sinif=m, moto_esik=0.70) == 0.70, tur
        for s in (2, 5, 7, -1, None):
            assert okuma.iz_arac_esigi(tur, 0.30, 0.60, sinif=s, moto_esik=0.70) == 0.30, (tur, s)
        assert okuma.iz_arac_esigi(tur, 0.30, 0.60, sinif=m, moto_esik=None) == 0.30, tur
        # Sahada geri alma: ARAC11_MOTO_ESIK=0.30 → kural yok (araç eşiği).
        assert okuma.iz_arac_esigi(tur, 0.30, 0.60, sinif=m, moto_esik=0.30) == 0.30, tur
    for tur in ("KAPISIZ", "ESKI_GIRDI"):
        assert okuma.iz_arac_esigi(tur, 0.30, 0.60, sinif=m, moto_esik=0.70) == 0.70, tur
        # Düşük bir moto_esik 0.60'ı indirmez.
        assert okuma.iz_arac_esigi(tur, 0.30, 0.60, sinif=m, moto_esik=0.45) == 0.60, tur
    # Komşulu tek kare zaten 0.60: düşük bir moto_esik onu indirmez.
    assert okuma.iz_arac_esigi("TEK_KARE", 0.30, 0.60, komsu=True, sinif=m, moto_esik=0.45) == 0.60
    assert okuma.iz_arac_esigi("TEK_KARE", 0.30, 0.60, komsu=True, sinif=m, moto_esik=0.70) == 0.70


def test_kart_esigi_plakasiz_kapi_olayinda():
    # 1.4.6 B (sahibin kararı 25.11): 23–24.11'de plakasız kapı kartlarının
    # 16'sı araç değildi (insan, el arabası, yağmur: YOLO11s 0.32–0.73) ve 4'ü
    # ikizdi (0.35–0.75); gerçek araçların en düşüğü 0.84. Plakasız kapı olayı
    # (GİRDİ / ÇIKTI / KAPIDA_KAYBOLDU / komşusuz TEK_KARE) en az `kart_esik`
    # (YOLO11s 0.75) ister. Motosiklet bugünkü kuralında kalır (sahip: kart
    # olmaya devam etsin, 0.70). tiny'de kural yok (None).
    m = arac.MOTOSIKLET
    for tur in ("GIRDI", "CIKTI", "KAPIDA_KAYBOLDU", "TEK_KARE"):
        for s in (2, 5, 7, None):
            assert okuma.iz_arac_esigi(tur, 0.30, 0.60, sinif=s, moto_esik=0.70,
                                       kart_esik=0.75) == 0.75, (tur, s)
        assert okuma.iz_arac_esigi(tur, 0.30, 0.60, sinif=m, moto_esik=0.70,
                                   kart_esik=0.75) == 0.70, tur
        assert okuma.iz_arac_esigi(tur, 0.30, 0.60, kart_esik=None) == 0.30, tur
        # Sahada geri alma: ARAC11_KART_ESIK=0.30 → bugünkü eşik.
        assert okuma.iz_arac_esigi(tur, 0.30, 0.60, kart_esik=0.30) == 0.30, tur
        # Araç eşiğinin altında bir değer eşiği İNDİRMEZ (ayar 0 < v < 1 kabul eder).
        assert okuma.iz_arac_esigi(tur, 0.30, 0.60, kart_esik=0.20) == 0.30, tur
    # Kapı kanıtı olmayan olaylar ve komşulu tek kare 0.60'ta kalır.
    for tur in ("KAPISIZ", "ESKI_GIRDI"):
        assert okuma.iz_arac_esigi(tur, 0.30, 0.60, kart_esik=0.75) == 0.60, tur
    assert okuma.iz_arac_esigi("TEK_KARE", 0.30, 0.60, komsu=True, kart_esik=0.75) == 0.60
    # Karar: 0.74 kayıt satırı, 0.75 kart.
    esik = okuma.iz_arac_esigi("CIKTI", 0.30, 0.60, sinif=2, kart_esik=0.75)
    g = _gecis()
    g.arac_max, g.arac_sinif, g.arac_kirpik = 0.74, 2, _kare(8)
    gonder, satir = _iz_karari(g, arac_gecis_esik=esik)
    assert gonder == [] and any(gunluk.ARAC_YOK_ISARETI in s for s in satir), satir
    g.arac_max = 0.75
    gonder, _ = _iz_karari(g, arac_gecis_esik=esik)
    assert [x.tur for x in gonder] == ["OKUNAMADI"], gonder


def test_iz_karari_sinifi_kayda_yazar():
    # 1.4.3: plakasız satırlar en iyi kutunun sınıfını söyler — sahada
    # `Select-String motosiklet` her düşen izi bulur. Sınıf bilinmiyorsa satır
    # bugünküyle birebir.
    esik = okuma.iz_arac_esigi("TEK_KARE", 0.30, 0.60, sinif=arac.MOTOSIKLET, moto_esik=0.60)
    g = _gecis()
    g.arac_max, g.arac_sinif, g.arac_kirpik = 0.52, arac.MOTOSIKLET, _kare(8)
    gonder, satir = _iz_karari(g, arac_gecis_esik=esik, personele=True)
    assert gonder == [], gonder
    assert any(gunluk.ARAC_YOK_ISARETI in s and "(araç 0.52 motosiklet)" in s for s in satir), satir
    g.arac_max = 0.75
    gonder, satir = _iz_karari(g, arac_gecis_esik=esik, personele=True)
    assert [x.tur for x in gonder] == ["OKUNAMADI"], gonder
    assert any(gunluk.PLAKASIZ_ARAC_ISARETI in s and s.endswith("(araç 0.75 motosiklet)")
               for s in satir), satir
    g.arac_sinif = 2
    _, satir = _iz_karari(g, arac_gecis_esik=0.30)
    assert any(s.endswith("(araç 0.75 otomobil)") for s in satir), satir
    for bilinmez in (None, -1):
        g.arac_sinif = bilinmez
        _, satir = _iz_karari(g, arac_gecis_esik=0.30)
        assert any(gunluk.PLAKASIZ_ARAC_ISARETI in s and s.endswith("(araç 0.75)")
                   for s in satir), (bilinmez, satir)


def test_iz_karari_tahmin_emin_plakayi_engellemez():
    # 1.4.3 (sahada 16.11 16:17): personele giden kartın TAHMİNİ 60 sn
    # belleğine girdi; aynı aracın 57 sn sonraki EMİN okuması "60 sn içinde
    # aynı plaka" diye düştü — araç hiç gönderilmedi. Bellek artık plakanın
    # emin mi tahmin mi gittiğini bilir: tahmin yalnızca İKİNCİ KARTI engeller.
    tahmin_kaydi = ("35CJE033", 990.0, False)
    g = _gecis()
    _oy(g, "35CJE033", [1, 2])
    gonder, _ = _iz_karari(g, son_gonderilen=[tahmin_kaydi])
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "35CJE033")], gonder
    # Emin GÖNDERİLMİŞ plaka (ya da bir karakter farklısı) hâlâ düşer.
    gonder, satir = _iz_karari(g, son_gonderilen=[("35CJE033", 990.0, True)])
    assert gonder == [] and any(gunluk.AYRILIS_ISARETI in s for s in satir), satir
    gonder, _ = _iz_karari(g, son_gonderilen=[("35CJE038", 990.0, True)])
    assert gonder == []
    # Belirsiz okuma: tahmin kaydı ikinci kartı engeller (eskisi gibi).
    b = _gecis()
    _oy(b, "35CJE033", [1], enk=0.96)
    b.oylama.kutu(_z(2), 1)
    assert _iz_karari(b, son_gonderilen=[tahmin_kaydi])[0] == []


def test_karar_tahmin_emin_plakayi_engellemez():
    # 1.4.3: izleme kapalıyken çalışan 1.3.4 geçiş kuralı da aynı belleği
    # kullanır — aynı kural orada da.
    tahmin_kaydi = ("34ABC123", 990.0, False)
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    assert [x.plaka for x in _karar(g, son_gonderilen=[tahmin_kaydi])[0]] == ["34ABC123"]
    assert _karar(g, son_gonderilen=[("34ABC123", 990.0, True)])[0] == []
    b = _gecis()
    _oy(b, "34ABC123", [1], enk=0.96)
    b.oylama.kutu(_z(2), 1)
    assert _karar(b, son_gonderilen=[tahmin_kaydi])[0] == []


def test_gonderim_kaydi_emin_mi_bilir():
    # 1.4.3: köprü her gönderimi belleğe bu kayıtla yazar.
    p = okuma.Gonderim("PLAKA", "34ABC123", None, None, _z(0), None)
    t = okuma.Gonderim("OKUNAMADI", None, "34ABC123", 0.9, _z(0), None)
    n = okuma.Gonderim("OKUNAMADI", None, None, None, _z(0), None)
    assert okuma.gonderim_kaydi(p, 5.0) == ("34ABC123", 5.0, True, None)
    assert okuma.gonderim_kaydi(t, 5.0) == ("34ABC123", 5.0, False, None)
    assert okuma.gonderim_kaydi(n, 5.0) == (None, 5.0, False, None)
    # 1.4.3 (sahip 18.11): yön ipucu da kaydedilir (içeride sorusu için).
    assert okuma.gonderim_kaydi(p._replace(hareket="CIKTI"), 5.0) == ("34ABC123", 5.0, True, "CIKTI")


def test_iceride_sorusu_cikti_kaydina_takilmaz():
    # 1.4.3 (sahibin kararı 18.11): kameranın ÇIKTI diye gönderdiği araç
    # birkaç saniye sonra otoparkın İÇİNDE görülürse sunucu "çıkmamış
    # olabilir" kartı açar (072). 60 sn belleği bu içeride sorusunu yutmamalı:
    # içeride sorusu ÇIKTI ipuçlu kayda takılmaz. GİRDİ, ipucusuz ve içeride
    # kaydı eskisi gibi engeller (az önce giren araç durunca ikinci kez gitmez).
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    cikti = ("34ABC123", 990.0, True, "CIKTI")
    gonder, _ = _iz_karari(g, son_gonderilen=[cikti], iceride=True)
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "34ABC123")], gonder
    # Bir karakter farklı ÇIKTI kaydı da engellemez.
    gonder, _ = _iz_karari(g, son_gonderilen=[("34ABC128", 990.0, True, "CIKTI")], iceride=True)
    assert [x.plaka for x in gonder] == ["34ABC123"], gonder
    for kayit in (("34ABC123", 990.0, True, "GIRDI"), ("34ABC123", 990.0, True, None),
                  ("34ABC123", 990.0, True, "ICERIDE"), ("34ABC123", 990.0, True)):
        gonder, satir = _iz_karari(g, son_gonderilen=[kayit], iceride=True)
        assert gonder == [] and any(gunluk.AYRILIS_ISARETI in s for s in satir), (kayit, gonder)
    # İçeride sorusu DEĞİLSE ÇIKTI kaydı eskisi gibi engeller.
    assert _iz_karari(g, son_gonderilen=[cikti])[0] == []


def test_iz_karari_baska_izin_plakasi():
    # 1.4.8 N4 (01.12 13:47, 09 ATM 856): kapının yanında park etmiş aracın
    # (iz 1233) plakası önünden geçen kamyonun (iz 1235) kutusunda okundu;
    # kamyonun GİRDİ / ÇIKTI'sı o plakayla gitti. Plakayı ÖNCE okumuş başka
    # canlı izin plakası (kopru.baska_izin_plakalari) bu izin oyunda yok
    # sayılır; satır yazılır, plaka yazılmaz.
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    gonder, satir = _iz_karari(g, baska_izde={"34ABC123"})
    assert all(x.plaka != "34ABC123" and x.tahmin != "34ABC123" for x in gonder), gonder
    assert any(okuma.BASKA_IZ_PLAKA_SATIRI in s for s in satir), satir
    for s in satir:
        assert "34ABC123" not in s, s
    # Başka izin plakası bu izde okunmadıysa: eskisi gibi, satır yok.
    gonder, satir = _iz_karari(g, baska_izde={"06KZ4581"})
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "34ABC123")], gonder
    assert not any(okuma.BASKA_IZ_PLAKA_SATIRI in s for s in satir), satir
    # İki emin plakadan biri başka izin: öteki (bu aracın) gider.
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    _oy(g, "06KZ4581", [3, 4])
    gonder, _ = _iz_karari(g, baska_izde={"06KZ4581"})
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "34ABC123")], gonder
    # GİRDİ'nin tek görünüm eşiğinde de (F3c) düşer.
    g = _gecis()
    _oy(g, "34ABC123", [1], enk=0.97)
    assert [x.plaka for x in _iz_karari(g, giris=True)[0]] == ["34ABC123"]
    gonder, _ = _iz_karari(g, giris=True, baska_izde={"34ABC123"})
    assert all(x.plaka != "34ABC123" for x in gonder), gonder


def test_iceride_sorusu_eski_plakayla_sorulmaz():
    # 1.4.8 N5 (01.12 11:59, 35TN088): araç 11:54'te çıktı, eski park izi
    # (iz 1030) canlı kaldı ve 5 dk sonra onun plakasıyla "içeride" sordu.
    # İçeride sorusu yalnızca son `taze_sn` içinde okunmuş plakayla.
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])                       # son okuma _z(2)
    gonder, satir = _iz_karari(g, iceride=True, olay_zamani=_z(200), taze_sn=60.0)
    assert gonder == [], gonder
    assert any(gunluk.ICERIDE_ESKI_PLAKA_ISARETI in s for s in satir), satir
    for s in satir:
        assert "34ABC123" not in s, s
    # Taze okuma (sınır _z(1), son okuma _z(2)): sorulur.
    gonder, satir = _iz_karari(g, iceride=True, olay_zamani=_z(61), taze_sn=60.0)
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "34ABC123")], gonder
    assert not any(gunluk.ICERIDE_ESKI_PLAKA_ISARETI in s for s in satir), satir
    # Eski ve taze iki plaka: tazesi sorulur.
    _oy(g, "06KZ4581", [190, 195])
    gonder, _ = _iz_karari(g, iceride=True, olay_zamani=_z(200), taze_sn=60.0)
    assert [x.plaka for x in gonder] == ["06KZ4581"], gonder
    # Kapı olayı (taze_sn verilmez): eski okuma eskisi gibi gider.
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    gonder, _ = _iz_karari(g, olay_zamani=_z(200))
    assert [x.plaka for x in gonder] == ["34ABC123"], gonder


def _gecen_oy(g, metin, gorunumler, kendi=False):
    """1.4.8 N6: duran izde (kutu yerinde) yürüyen ya da duran plaka okuması."""
    for n, i in enumerate(gorunumler):
        g.oylama.kutu(_z(i), i)
        g.oylama.okuma(metin, 0.99, _z(i), i)
        x = 20 if kendi else 150 + 60 * n
        g.oylama.konum(metin, (x, 250, x + 100, 280), (0, 100, 300, 320))
        g.en_iyi.setdefault(metin, (0.99, _isaretli(i), 0.0))


def test_iz_karari_duran_izde_gecen_plaka():
    # 1.4.8 N6 (01.12 15:19-15:39, 35CIC495 Opel'in izinde): geçen aracın
    # plakası duran izin oyundan düşer; satır yazılır, plaka yazılmaz. Opel'in
    # kendi plakası tek emin plaka kalır.
    g = _gecis()
    _gecen_oy(g, "35CIC495", [1, 2, 3, 4])
    gonder, satir = _iz_karari(g, iceride=True, olay_zamani=_z(5))
    assert all(x.tur != "PLAKA" and x.tahmin != "35CIC495" for x in gonder), gonder
    assert any(okuma.GECEN_PLAKA_SATIRI in s for s in satir), satir
    for s in satir:
        assert "35CIC495" not in s, s
    _gecen_oy(g, "35DGJ457", [10, 11, 12], kendi=True)
    gonder, satir = _iz_karari(g, olay_zamani=_z(20))
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "35DGJ457")], gonder
    assert any(okuma.GECEN_PLAKA_SATIRI in s for s in satir), satir


def test_iz_karari_iki_plaka_karti_cikan_arac():
    # 1.4.8 N6 (01.12 15:39): iki plakalı kartın fotoğrafı ilk plakanın
    # karesiydi (15:19'da geçen RAV4); çıkan Opel'di. Fotoğraf plakasız kart
    # gibi son hareket bölümünün karesi (N2), tahmin EN SON okunan plaka.
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    _oy(g, "06KZ4581", [3, 4])
    g.arac_max, g.arac_kirpik, g.arac_yakin = 0.9, _isaretli(8), _isaretli(8)
    g.bolum_kirpik, g.bolum_yakin = _isaretli(9), _isaretli(9)
    gonder, _ = _iz_karari(g)
    assert [(x.tur, x.tahmin, x.guven, _no(x.kirpik), _no(x.yakin)) for x in gonder] ==         [("OKUNAMADI", "06KZ4581", None, 9, 9)], gonder
    g.bolum_kirpik = g.bolum_yakin = None
    assert _no(_iz_karari(g)[0][0].kirpik) == 8
    g.arac_kirpik = g.arac_yakin = None
    assert _no(_iz_karari(g)[0][0].kirpik) == 3          # en son okunanın en iyi karesi
    # Sonra yine ilk plaka okunursa tahmin o olur (en son okunan).
    _oy(g, "34ABC123", [5])
    assert _iz_karari(g)[0][0].tahmin == "34ABC123"


def test_iz_karari_isik_bozukken_plakasiz_kart_yok():
    # 1.4.11 (25.12 17:52-18:00): görüntü bantlıyken plakası okunmayan "araç"
    # kart açmaz — kayda yazılır; plakası (emin ya da tahmin) olan gider.
    g = _gecis()
    g.arac_max, g.arac_kirpik = 0.88, _kare(8)
    assert [x.tur for x in _iz_karari(g)[0]] == ["OKUNAMADI"]
    gonder, satir = _iz_karari(g, isik_bozuk=True)
    assert gonder == [] and any(gunluk.ISIK_BOZUK_ISARETI in s for s in satir), (gonder, satir)
    assert not any(gunluk.TEK_KARE_ONAYSIZ_ISARETI in s for s in satir), satir
    g.oylama.kutu(_z(2), 1)
    g.oylama.kutu(_z(3), 2)
    assert _iz_karari(g, isik_bozuk=True)[0] == []
    g.oylama.tahmin("34ABC123", 0.6)
    assert [x.tahmin for x in _iz_karari(g, isik_bozuk=True)[0]] == ["34ABC123"]
    _oy(g, "34ABC123", [4, 5])
    assert [x.plaka for x in _iz_karari(g, isik_bozuk=True)[0]] == ["34ABC123"]


def test_iz_karari_iki_plakadan_kendi_plakasi():
    # 1.4.11 (18.12 12:13): önünden geçen aracın plakası da izde;
    # izle birlikte yürüyen ve en son okunan plaka aracın kendisinindir.
    g = _gecis()
    _oy(g, "06DEF126", [1, 2])
    _oy(g, "34GHJ300", [3, 4, 5, 6])
    for i in range(4):
        g.oylama.konum("34GHJ300", (200 - 60 * i, 250 + 60 * i, 300 - 60 * i, 280 + 60 * i),
                       (50 - 60 * i, 100 + 60 * i, 350 - 60 * i, 320 + 60 * i))
    gonder, satir = _iz_karari(g)
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "34GHJ300")], gonder
    assert any("kendi plakası" in s for s in satir), satir
    assert not any("34GHJ300" in s or "06DEF126" in s for s in satir), satir
    # Sonra öteki okunursa yine kart.
    _oy(g, "06DEF126", [7])
    assert [(x.tur, x.plaka) for x in _iz_karari(g)[0]] == [("OKUNAMADI", None)]


def test_kapi_olayi_iceride_kaydina_takilmaz():
    # 1.4.6 A (sahibin kararı 24.11; sahada 23–24.11, 11 kayıp geçiş): araç
    # otoparkın içinde okunur, "içeride" sorusu gider; 2–38 sn sonra kapıdan
    # ÇIKAR (ya da başka iz içeride sorduktan sonra GİRER). 60 sn belleği bu
    # gerçek geçişi yutmamalı: kapı olayı (GİRDİ / ÇIKTI) ICERIDE kaydına
    # takılmaz — 18.11 istisnasının tersi. GİRDİ, ÇIKTI, ipucusuz kayıt
    # eskisi gibi engeller (24.11 08:32: manevra yapan aracın girişi).
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    iceride = ("34ABC123", 990.0, True, "ICERIDE")
    gonder, _ = _iz_karari(g, son_gonderilen=[iceride], kapi_olayi=True)
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "34ABC123")], gonder
    # Bir karakter farklı ICERIDE kaydı da engellemez.
    gonder, _ = _iz_karari(g, son_gonderilen=[("34ABC128", 990.0, True, "ICERIDE")],
                           kapi_olayi=True)
    assert [x.plaka for x in gonder] == ["34ABC123"], gonder
    for kayit in (("34ABC123", 990.0, True, "GIRDI"), ("34ABC123", 990.0, True, "CIKTI"),
                  ("34ABC123", 990.0, True, None), ("34ABC123", 990.0, True)):
        gonder, satir = _iz_karari(g, son_gonderilen=[kayit], kapi_olayi=True)
        assert gonder == [] and any(gunluk.AYRILIS_ISARETI in s for s in satir), (kayit, gonder)
    # ICERIDE kaydı ve başka bir engelleyen kayıt birlikte: yine engeller.
    gonder, _ = _iz_karari(g, son_gonderilen=[iceride, ("34ABC123", 995.0, True, "GIRDI")],
                           kapi_olayi=True)
    assert gonder == [], gonder
    # Kapı olayı DEĞİLSE (yönü bilinmeyen olay) ICERIDE kaydı eskisi gibi engeller.
    assert _iz_karari(g, son_gonderilen=[iceride])[0] == []
    # İçeride sorusu ICERIDE kaydına eskisi gibi takılır.
    assert _iz_karari(g, son_gonderilen=[iceride], iceride=True)[0] == []
    # Yalnız tahmin okunan kapı olayı: ICERIDE kaydına takılmaz, kart gider.
    g = _gecis()
    _oy(g, "34ABC123", [1], enk=0.96)
    g.oylama.kutu(_z(2), 1)
    g.kutulu = (0.8, _kare(5), 200.0)
    gonder, _ = _iz_karari(g, son_gonderilen=[iceride], kapi_olayi=True)
    assert [(x.tur, x.tahmin) for x in gonder] == [("OKUNAMADI", "34ABC123")], gonder
    assert _iz_karari(g, son_gonderilen=[iceride])[0] == []
    gonder, _ = _iz_karari(g, son_gonderilen=[("34ABC123", 990.0, True, "CIKTI")],
                           kapi_olayi=True)
    assert gonder == [], gonder


def test_tek_kapida_yonu_bilinmeyen_emin_plaka_gider():
    # 1.4.3 (sahibin kararı 17.11): tek kapıda yönü bilinmeyen olayın (TEK_KARE,
    # KAPIDA_KAYBOLDU, ESKI_GIRDI) EMİN plakası kart değil PLAKA olarak gider —
    # sunucu bilet durumundan karar verir. Yön ipucu YOK; "yön bilinmiyor"
    # işareti var. Sahada 16.11 10:24 / 10:27: 0.9996 okunan iki araç yalnızca
    # yön yüzünden karttı.
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    gonder, _ = _iz_karari(g, personele=True, tek_kapi=True)
    assert [(x.tur, x.plaka, x.tahmin, x.hareket, x.yon_bilinmiyor) for x in gonder] == [
        ("PLAKA", "34ABC123", None, None, True)], gonder
    assert gonder[0].zaman == _z(50)
    # 60 sn kuralı emin plakada aynen: az önce giden aynı plaka ikinci kez gitmez.
    gonder, satir = _iz_karari(g, personele=True, tek_kapi=True,
                               son_gonderilen=[("34ABC123", 990.0, True)])
    assert gonder == [] and any(gunluk.AYRILIS_ISARETI in s for s in satir), satir
    # Giriş / çıkış şeridinde bugünkü kural: emin plaka TAHMİN olarak personele
    # (orada sunucu yönü bilet durumundan çıkaramaz).
    gonder, _ = _iz_karari(g, personele=True, tek_kapi=False)
    assert [(x.tur, x.tahmin, x.yon_bilinmiyor) for x in gonder] == [
        ("OKUNAMADI", "34ABC123", False)], gonder
    # Yönü BİLİNEN olayda işaret yok (tek kapıda da).
    gonder, _ = _iz_karari(g, tek_kapi=True)
    assert [(x.tur, x.yon_bilinmiyor) for x in gonder] == [("PLAKA", False)], gonder
    # Belirsiz okuma tek kapıda da kart (tahminle) — bugünkü gibi 60 sn
    # belleği bu kartı yutmaz.
    g = _gecis()
    _oy(g, "34ABC123", [1], enk=0.96)
    g.oylama.kutu(_z(2), 1)
    gonder, _ = _iz_karari(g, personele=True, tek_kapi=True,
                           son_gonderilen=[("34ABC123", 990.0, False)])
    assert [(x.tur, x.tahmin, x.yon_bilinmiyor) for x in gonder] == [
        ("OKUNAMADI", "34ABC123", False)], gonder
    # İki farklı emin plaka: iki araç karışmış — tek kapıda da kart, plaka gitmez.
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    _oy(g, "06KZ4581", [3, 4])
    gonder, _ = _iz_karari(g, personele=True, tek_kapi=True)
    assert [(x.tur, x.plaka) for x in gonder] == [("OKUNAMADI", None)], gonder


def test_kapida_kaybolan_arac_personele_ve_kapi_esigi():
    # 1.4.2 (A2): kapı alanında kaybolan, kararsız araç — yönü bilinmez, emin
    # plakası olsa da personele (tahmin olarak). Kapıda görüldüğü için plakasız
    # araç da GİRDİ / ÇIKTI gibi doğum eşiğinden (0.35) gider.
    assert okuma.iz_personele("KAPIDA_KAYBOLDU")
    assert okuma.iz_arac_esigi("KAPIDA_KAYBOLDU", 0.35, 0.60) == 0.35
    g = _gecis()
    g.arac_max, g.arac_kirpik = 0.46, _kare(8)
    gonder, _ = _iz_karari(g, arac_gecis_esik=okuma.iz_arac_esigi("KAPIDA_KAYBOLDU", 0.35, 0.60))
    assert [x.tur for x in gonder] == ["OKUNAMADI"], gonder


def test_plaka_sart_okunmayan_arac_kart_olmaz():
    # 1.4.5 B (IZ_ONAY, sahibin kararı 22.11): YALNIZCA bir karede görülen
    # aracın (TEK_KARE) kartı ancak bir plaka OKUNDUYSA açılır — emin plaka
    # PLAKA olarak gider (1.4.3 kuralı), tahmin kart olur. Plaka hiç okunmadıysa
    # (plakasız ya da kutusu okunamayan) kart açılmaz: kayıt satırı (puanı ve
    # sınıfıyla) ve klip kalır. Sahada kartların çoğu böyle araç parçalarıydı.
    esik = okuma.iz_arac_esigi("TEK_KARE", 0.35, 0.60)
    # Plakasız, araç puanı eşiğin üstünde: bugün kart — plaka şartıyla kart yok.
    g = _gecis()
    g.arac_max, g.arac_kirpik, g.arac_sinif = 0.49, _kare(8), arac.MOTOSIKLET
    assert [x.tur for x in _iz_karari(g, arac_gecis_esik=esik, personele=True)[0]] == ["OKUNAMADI"]
    gonder, satir = _iz_karari(g, arac_gecis_esik=esik, personele=True, plaka_sart=True)
    assert gonder == [], gonder
    assert any(gunluk.TEK_KARE_ONAYSIZ_ISARETI in s and "0.49 motosiklet" in s
               for s in satir), satir
    # Plaka kutuları görüldü ama hiçbir şey okunmadı (tahmin yok): kart yok.
    g = _gecis()
    g.arac_max = 0.8
    g.oylama.kutu(_z(2), 1)
    g.oylama.kutu(_z(3), 2)
    assert g.oylama.karar().belirsiz.tahmin is None
    assert [x.tur for x in _iz_karari(g, personele=True)[0]] == ["OKUNAMADI"]
    gonder, satir = _iz_karari(g, personele=True, plaka_sart=True)
    assert gonder == [] and any(gunluk.TEK_KARE_ONAYSIZ_ISARETI in s for s in satir), satir
    # Tahmin okundu: kart (tahminle) — şart karşılandı.
    g = _gecis()
    _oy(g, "34ABC123", [1], enk=0.96)
    g.oylama.kutu(_z(2), 1)
    gonder, _ = _iz_karari(g, personele=True, plaka_sart=True)
    assert [(x.tur, x.tahmin) for x in gonder] == [("OKUNAMADI", "34ABC123")], gonder
    # Emin plaka: tek kapıda PLAKA (yönü bilinmiyor), şeritte tahminle kart.
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    gonder, _ = _iz_karari(g, personele=True, tek_kapi=True, plaka_sart=True)
    assert [(x.tur, x.plaka, x.yon_bilinmiyor) for x in gonder] == [
        ("PLAKA", "34ABC123", True)], gonder
    gonder, _ = _iz_karari(g, personele=True, tek_kapi=False, plaka_sart=True)
    assert [(x.tur, x.tahmin) for x in gonder] == [("OKUNAMADI", "34ABC123")], gonder
    # Zayıf plakasız araç: şartsız da gönderilmiyordu — satır bugünkü gibi.
    g = _gecis()
    g.arac_max = 0.2
    gonder, satir = _iz_karari(g, arac_gecis_esik=esik, personele=True, plaka_sart=True)
    assert gonder == [] and any(gunluk.ARAC_YOK_ISARETI in s for s in satir), satir



def test_iz_plakalari_emin_ve_tahmin():
    # 1.4.5 A: Gecitci'nin plaka kuralı izin plaka METİNLERİNE bakar — emin
    # okumalar ve tahmin; hiç okunmadıysa boş küme (plakasız parça).
    g = _gecis()
    assert okuma.iz_plakalari(g) == set()
    g.oylama.kutu(_z(2), 1)
    assert okuma.iz_plakalari(g) == set()                  # kutu var, okuma yok
    _oy(g, "34ABC123", [1], enk=0.96)
    assert okuma.iz_plakalari(g) == {"34ABC123"}           # tahmin
    g = _gecis()
    _oy(g, "34ABC123", [1, 2])
    assert okuma.iz_plakalari(g) == {"34ABC123"}           # emin
    _oy(g, "35DEF456", [3, 4])
    assert okuma.iz_plakalari(g) == {"34ABC123", "35DEF456"}

# ----------------- 1.4.3 PARK_GORUNUR: modeller maskesiz kırpıntıyı görür --

UCGEN = [(0, 0), (EN, 0), (0, BOY)]                 # sol üst üçgen (kırpma alanı)
IC = K(100, 100, 300, 145, 0.9)
KESIK = K(700, 300, 800, 345, 0.9)                  # ~%8 alanın dışında: bugün kesik
DISARI = K(1300, 500, 1500, 545, 0.9)               # tamamen alanın dışında


class OkunanKayitli(SahtePlakaci):
    """oku_cift'e verilen kutuları da kaydeder."""

    def __init__(self, *a, **kw):
        super().__init__(*a, **kw)
        self.okunan: list = []

    def oku_cift(self, kirpik, k):
        self.okunan.append(k)
        return super().oku_cift(kirpik, k)


class HaricKayitli(SahteArac):
    """Araç bulucuya verilen `haric`ı da kaydeder."""

    def __init__(self, *a, **kw):
        super().__init__(*a, **kw)
        self.haricler: list = []

    def kutular(self, kirpik, haric):
        self.haricler.append(haric)
        return super().kutular(kirpik, haric)


def _uc_plaka(no=1):
    okumalar = {(no, k): [("34ABC123", 0.99), ("34ABC123", 0.99)] for k in (IC, KESIK, DISARI, KENAR)}
    return OkunanKayitli({no: [IC, KESIK, DISARI, KENAR]}, okumalar)


def test_izleme_karesi_modeller_acik_kirpigi_gorur():
    m = plaka.AlanMaskesi.cokgenden(UCGEN, EN, BOY)
    p = _uc_plaka(5)
    a = HaricKayitli({5: ([YAKIN + (0.8,)], 0.0)})
    isci = okuma.Isci(p, haric=m, oku_esik=0.95, kayit=lambda s: None, arac=a)
    try:
        isci.ver(okuma.Is(None, _kare(1), _z(1), 0, acik=_kare(5),
                          kare=okuma.KareIsi(1, 1.0, _gri())))
        o = _bekle_kare(isci)[0]
    finally:
        isci.durdur()
    assert p.cagrilar == [5] and a.cagrilar == [5], (p.cagrilar, a.cagrilar)
    assert a.haricler == [None], "açık kırpıntıda araç bulucu alan dışını atmaz"
    # 1.4.5 (sahip 22.11): fotoğraf da maskesiz kırpıntıdan — alanın dışındaki
    # araç gri katmanın arkasında kalmasın.
    assert int(o.kirpik[0, 0, 0]) == 5, "fotoğraf maskesiz kırpıntıdan (Olcum.kirpik)"
    assert len(o.araclar) == 1
    # Alan kenarındaki plaka artık kesik değil; tamamen dışarıdaki okunmaz
    # (oku_disari boş); dikdörtgenin kenarına değen yine kesik.
    sonuc = dict(o.plakalar)
    assert set(sonuc) == {IC, KESIK, KENAR}, sonuc
    assert sonuc[KESIK][1] == ("34ABC123", 0.99), sonuc
    assert isinstance(sonuc[KENAR], okuma.Kesik), sonuc
    assert DISARI not in p.okunan


def test_maskesiz_kenardaki_plaka_okunur():
    m = plaka.AlanMaskesi.cokgenden(UCGEN, EN, BOY)
    p = _uc_plaka()
    bugun = dict(okuma.plakalari_olc(p, _kare(1), m, 0.95))
    assert set(bugun) == {IC, KESIK, KENAR}, bugun
    assert isinstance(bugun[KESIK], okuma.Kesik) and isinstance(bugun[KENAR], okuma.Kesik)
    acik = dict(okuma.plakalari_olc(p, _kare(1), m, 0.95, maskesiz=True))
    assert set(acik) == {IC, KESIK, KENAR}, acik
    assert acik[KESIK][1] == ("34ABC123", 0.99), acik
    assert isinstance(acik[KENAR], okuma.Kesik), "dikdörtgenin kenarı yine keser"


def test_maskesiz_alan_disindaki_plaka():
    m = plaka.AlanMaskesi.cokgenden(UCGEN, EN, BOY)
    yuruyen = ((1250.0, 450.0, 1550.0, 600.0),)      # DISARI'nın merkezi (1400, 522.5) içinde
    p = _uc_plaka()
    olc = dict(okuma.plakalari_olc(p, _kare(1), m, 0.95, maskesiz=True))
    assert DISARI not in olc and DISARI not in p.okunan, olc
    p = _uc_plaka()
    olc = dict(okuma.plakalari_olc(p, _kare(1), m, 0.95, maskesiz=True, oku_disari=yuruyen))
    assert olc[DISARI][1] == ("34ABC123", 0.99), olc
    # Başka bir kutu merkezini kapsamıyorsa okunmaz.
    p = _uc_plaka()
    olc = dict(okuma.plakalari_olc(p, _kare(1), m, 0.95, maskesiz=True,
                                   oku_disari=((0.0, 0.0, 1300.0, 500.0),)))
    assert DISARI not in olc and DISARI not in p.okunan, olc
    # Maskeli kip (bugün) oku_disari'yı yok sayar.
    p = _uc_plaka()
    olc = dict(okuma.plakalari_olc(p, _kare(1), m, 0.95, oku_disari=yuruyen))
    assert DISARI not in olc and isinstance(olc[KESIK], okuma.Kesik), olc
    # kutulari_bul: verilen kutunun içindeki merkez alan dışında da tutulur.
    assert okuma.kutulari_bul(p, _kare(1), m) == [IC, KESIK, KENAR]
    assert okuma.kutulari_bul(p, _kare(1), m, yuruyen) == [IC, KESIK, DISARI, KENAR]


def test_izleme_karesi_acik_gri_izciye():
    # PARK_GORUNUR: izcinin piksel ölçüsü (durdu mu, yeni görünüm mü) maskesiz
    # griyle; köprünün hareket tetiği maskeli griyle (Olcum.tetik_gri).
    maskeli_gri, acik_gri = _gri(), np.full((120, 160), 50, np.uint8)
    isci = okuma.Isci(_uc_plaka(5), haric=None, oku_esik=0.95, kayit=lambda s: None,
                      arac=SahteArac({5: ([YAKIN + (0.8,)], 0.0)}))
    try:
        isci.ver(okuma.Is(None, _kare(1), _z(1), 0, acik=_kare(5),
                          kare=okuma.KareIsi(1, 1.0, maskeli_gri, (), acik_gri)))
        o = _bekle_kare(isci)[0]
        isci.ver(okuma.Is(None, _kare(1), _z(2), 0, kare=okuma.KareIsi(2, 2.0, maskeli_gri)))
        o2 = _bekle_kare(isci)[0]
    finally:
        isci.durdur()
    assert o.gri is acik_gri and o.tetik_gri is maskeli_gri, (o.gri, o.tetik_gri)
    assert o2.gri is maskeli_gri, "maskesiz gri yoksa bugünkü gibi"


def test_izleme_karesi_acik_yoksa_bugunku_gibi():
    m = plaka.AlanMaskesi.cokgenden(UCGEN, EN, BOY)
    p = _uc_plaka(1)
    a = HaricKayitli({1: ([YAKIN + (0.8,)], 0.0)})
    isci = okuma.Isci(p, haric=m, oku_esik=0.95, kayit=lambda s: None, arac=a)
    try:
        isci.ver(okuma.Is(None, _kare(1), _z(1), 0, kare=okuma.KareIsi(1, 1.0, _gri())))
        o = _bekle_kare(isci)[0]
    finally:
        isci.durdur()
    assert p.cagrilar == [1] and a.cagrilar == [1] and a.haricler == [m]
    sonuc = dict(o.plakalar)
    assert set(sonuc) == {IC, KESIK, KENAR} and isinstance(sonuc[KESIK], okuma.Kesik), sonuc
    assert okuma.KareIsi(1, 1.0, _gri()).oku_disari == ()


# ----------------------------------------------------- en_iyi sınırı (1.4.3) --
# Kontrol 20.11: en_iyi her FARKLI emin metin için bir kırpık (~3 MB) tutuyordu,
# sınırsız. Bir gün park eden araçta %1 emin yanlış okuma yüzlerce kırpık
# demekti (park belleği aynı Gecis'i 50 iz boyunca taşır). Sınır 4: en az
# görünümlü metin düşer (görünüm eşitse en düşük skor); gerçek plaka en çok
# görünümlüdür, kendi fotoğrafı kalır.

def _isaretli(no: int) -> np.ndarray:
    k = np.zeros((4, 4, 3), np.uint8)
    k[0, 0, 0] = no % 256
    k[0, 0, 1] = no // 256
    return k


def _no(k: np.ndarray) -> int:
    return int(k[0, 0, 0]) + 256 * int(k[0, 0, 1])


def _emin(g, kirpik, gorunum, metin, skor):
    okuma.plakalari_yaz(g, kirpik, _z(1), gorunum,
                        [(ORTA, ([(metin, skor), (metin, skor)], (metin, skor)))])


def test_en_iyi_en_az_gorunumlu_duser():
    g = _gecis()
    _emin(g, _isaretli(1), 1, "34ABC123", 0.99)
    _emin(g, _isaretli(2), 2, "34ABC123", 0.98)
    for i, m in enumerate(("34ABC128", "34ABC129", "34ABC120"), start=3):
        _emin(g, _isaretli(i), i, m, 0.97)
        _emin(g, _isaretli(i), i + 10, m, 0.97)       # iki görünüm
    _emin(g, _isaretli(9), 9, "34ABC127", 0.999)       # tek görünüm, en yüksek skor
    assert okuma.EN_IYI_EN_COK == 4
    assert set(g.en_iyi) == {"34ABC123", "34ABC128", "34ABC129", "34ABC120"}, set(g.en_iyi)
    assert _no(g.en_iyi["34ABC123"][1]) == 1          # kendi en iyi karesi


def test_en_iyi_gorunum_esitse_dusuk_skor_duser():
    g = _gecis()
    for i, (m, s) in enumerate((("34ABC121", 0.96), ("34ABC122", 0.99), ("34ABC123", 0.98),
                                ("34ABC124", 0.97), ("34ABC125", 0.995)), start=1):
        _emin(g, _isaretli(i), 1, m, s)
    assert set(g.en_iyi) == {"34ABC122", "34ABC123", "34ABC124", "34ABC125"}, set(g.en_iyi)


def test_en_iyi_yarim_oy_gorunumu_sayilir():
    # Yarım oyun görünümü de görünümdür: yalnızca yarım oyla okunan metin
    # (birleşik kararın kazananı olabilir) tam oylu tek görünümlüden önce düşmez.
    g = _gecis()
    for no in (1, 2, 3):
        okuma.plakalari_yaz(g, _isaretli(no), _z(no), no,
                            [(ORTA, ([("34ABC123", 0.90), ("34ABC123", 0.92)], None))])
    for i, m in enumerate(("34ABC128", "34ABC129", "34ABC120", "34ABC127"), start=4):
        _emin(g, _isaretli(i), i, m, 0.97)
    assert "34ABC123" in g.en_iyi and len(g.en_iyi) == 4, set(g.en_iyi)
    assert "34ABC128" not in g.en_iyi                 # en eski, eşit görünüm ve skor


def test_en_iyi_yaz_plaka_isle_de_sinirli():
    # Geçiş yolu (_plaka_isle) da aynı yardımcıdan yazar.
    okumalar = {(no, ORTA): [(f"34ABC12{no}", 0.99), (f"34ABC12{no}", 0.99)] for no in range(1, 8)}
    p = SahtePlakaci({no: [ORTA] for no in range(1, 8)}, okumalar)
    g = _gecis()
    for no in range(1, 8):
        okuma._plaka_isle(p, g, _kare(no), _z(no), no, None, 0.95, False)
    assert len(g.en_iyi) == 4, set(g.en_iyi)


def test_en_iyi_park_eden_arac_bir_gun():
    # park_soak (20.11): 43.200 kare (2 sn'de bir, bir gün), %1 emin yanlış
    # okuma, %20 tahmin. Duran araç tek görünümdür; sahne arada değişir.
    import random
    r = random.Random(1)
    harf = "ABCDEFGHJKLMNPRSTUVYZ0123456789"
    gercek = "35KV044"
    g = okuma.Gecis(1, _z(0), plaka.Oylama())
    dogru_kareler: set[int] = set()
    gorunum = 1
    for i in range(43_200):
        if i % 3600 == 0:
            gorunum += 1                               # saatte bir sahne değişir
        kirpik = _isaretli(i)
        x = r.random()
        if x < 0.01:
            j = r.randrange(len(gercek))
            m = gercek[:j] + r.choice(harf) + gercek[j + 1:]
            sonuc = ([(m, 0.97), (m, 0.96)], (m, 0.96))
        elif x < 0.21:
            sonuc = ([("35XX000", 0.4)], None)
        else:
            s = 0.90 + r.random() * 0.09
            sonuc = ([(gercek, s), (gercek, s)], (gercek, s))
            dogru_kareler.add(i)
        okuma.plakalari_yaz(g, kirpik, _z(i), gorunum, [(ORTA, sonuc)])
    assert len(g.en_iyi) <= okuma.EN_IYI_EN_COK, len(g.en_iyi)
    assert gercek in g.en_iyi, set(g.en_iyi)
    assert _no(g.en_iyi[gercek][1]) in dogru_kareler   # gerçek plakanın KENDİ karesi


# ------------------------------------------------- 1.4.8 F6: fotoğraf --------
# Sahibin kararı 01.12: emin plakanın fotoğrafı, O METNİN emin okunduğu
# karelerden plakanın EN BÜYÜK göründüğü kare (en yüksek güvenli değil — o
# çoğu zaman uzaktaki küçük plaka). Kartın fotoğrafı izin en geniş plaka
# kutusunun karesi. Okuma ile fotoğraf karışmaz: fotoğraf hep gönderilen
# metnin kendi emin karesidir.

DAR = K(650, 300, 750, 322, 0.95)       # 100 px
GENIS = K(500, 290, 800, 350, 0.60)     # 300 px (ORTA 200 px)


def _olc(k, metin, skor, olcek=1.0, emin=True):
    o = okuma.PlakaOlcumleri([(k, ([(metin, skor), (metin, skor)],
                                   (metin, skor) if emin else None))])
    o.olcek = olcek
    return o


def test_f6_foto_en_buyuk_emin_plaka():
    for olcek in (1.0, 2.0):
        g = _gecis()
        okuma.plakalari_yaz(g, _isaretli(1), _z(1), 1, _olc(DAR, "34ABC123", 0.999, olcek))
        okuma.plakalari_yaz(g, _isaretli(2), _z(2), 2, _olc(GENIS, "34ABC123", 0.97, olcek))
        okuma.plakalari_yaz(g, _isaretli(3), _z(3), 3, _olc(ORTA, "34ABC123", 0.995, olcek))
        assert _no(g.en_iyi["34ABC123"][1]) == 2, (olcek, _no(g.en_iyi["34ABC123"][1]))
        assert g.en_iyi["34ABC123"][0] == 0.97, g.en_iyi["34ABC123"][0]
        gonder, _ = _iz_karari(g)
        assert [(x.tur, x.plaka, _no(x.kirpik)) for x in gonder] == [("PLAKA", "34ABC123", 2)],             [(x.tur, x.plaka) for x in gonder]


def test_f6_foto_esit_genislikte_yuksek_guven():
    g = _gecis()
    okuma.plakalari_yaz(g, _isaretli(1), _z(1), 1, _olc(ORTA, "34ABC123", 0.97))
    okuma.plakalari_yaz(g, _isaretli(2), _z(2), 2, _olc(ORTA, "34ABC123", 0.99))
    okuma.plakalari_yaz(g, _isaretli(3), _z(3), 3, _olc(ORTA, "34ABC123", 0.98))
    assert _no(g.en_iyi["34ABC123"][1]) == 2, _no(g.en_iyi["34ABC123"][1])


def test_f6_foto_metne_bagli_karismaz():
    # En geniş kutu BAŞKA bir metin okudu: gönderilen plakanın fotoğrafı yine
    # kendi emin karesi — başka metnin karesi asla.
    g = _gecis()
    okuma.plakalari_yaz(g, _isaretli(1), _z(1), 1, _olc(DAR, "34ABC123", 0.99))
    okuma.plakalari_yaz(g, _isaretli(2), _z(2), 2, _olc(ORTA, "34ABC123", 0.99))
    okuma.plakalari_yaz(g, _isaretli(3), _z(3), 3, _olc(GENIS, "06KZ4581", 0.98))
    assert _no(g.en_iyi["34ABC123"][1]) == 2 and _no(g.en_iyi["06KZ4581"][1]) == 3
    gonder, _ = _iz_karari(g)
    assert [(x.tur, x.plaka, _no(x.kirpik)) for x in gonder] == [("PLAKA", "34ABC123", 2)],         [(x.tur, x.plaka) for x in gonder]


def test_f6_kart_fotosu_en_genis_kutu():
    # Emin okuma yok: kartın fotoğrafı izin en geniş plaka kutusunun karesi —
    # kutu bulucunun en yüksek puanlısı (DAR 0.95) değil.
    g = _gecis()
    for no, k in ((1, ORTA), (2, GENIS), (3, DAR)):
        okuma.plakalari_yaz(g, _isaretli(no), _z(no), no,
                            _olc(k, "34ABC12", 0.80, emin=False))
    assert _no(okuma._foto(g)) == 2, _no(okuma._foto(g))
    gonder, _ = _iz_karari(g)
    assert [(x.tur, _no(x.kirpik)) for x in gonder] == [("OKUNAMADI", 2)],         [(x.tur, x.tahmin) for x in gonder]
    # Eşit genişlikte kutu bulucunun yüksek puanlısı.
    g = _gecis()
    okuma.plakalari_yaz(g, _isaretli(1), _z(1), 1,
                        _olc(ORTA._replace(skor=0.5), "34ABC12", 0.8, emin=False))
    okuma.plakalari_yaz(g, _isaretli(2), _z(2), 2,
                        _olc(ORTA._replace(skor=0.7), "34ABC12", 0.8, emin=False))
    okuma.plakalari_yaz(g, _isaretli(3), _z(3), 3,
                        _olc(ORTA._replace(skor=0.6), "34ABC12", 0.8, emin=False))
    assert _no(okuma._foto(g)) == 2, _no(okuma._foto(g))


def test_f6_gecis_yolu_da_en_buyuk_plaka():
    # 1.3.4 geçiş yolu (_plaka_isle) da aynı kural: emin metin ve kart.
    p = SahtePlakaci({1: [DAR], 2: [GENIS], 3: [ORTA]},
                     {(1, DAR): [("34ABC123", 0.999)] * 2,
                      (2, GENIS): [("34ABC123", 0.97)] * 2,
                      (3, ORTA): [("34ABC123", 0.995)] * 2})
    g = _gecis()
    for no in (1, 2, 3):
        okuma.kareyi_isle(p, g, _kare(no), _z(no), no, None, 0.95)
    assert int(g.en_iyi["34ABC123"][1][0, 0, 0]) == 2
    assert int(g.kutulu[1][0, 0, 0]) == 2



# 1.4.8 F6 (sahibin kararı 01.12, ikinci adım): kare ARACIN büyüklüğüyle
# seçilir (plaka genişliği gerçek kliplerde 84–97 px arası oynadı, araç 291 →
# 566 px büyüdü); fotoğrafın yanında aracın tam çözünürlükten yakın planı.

def _olc_iz(k, metin, skor, iz, tam=None, emin=True):
    o = _olc(k, metin, skor, emin=emin)
    o.iz_kutu = iz
    o.tam = tam
    return o


def _tam_kare(no: int) -> np.ndarray:
    return np.full((BOY * 2, EN * 2, 3), no, np.uint8)


IZ_KUCUK = (100, 100, 200, 200)        # 100×100
IZ_ORTA = (100, 100, 400, 300)         # 300×200
IZ_BUYUK = (100, 100, 500, 400)        # 400×300


def test_f6_arac_buyuklugu_plakadan_once():
    g = _gecis()
    okuma.plakalari_yaz(g, _isaretli(1), _z(1), 1, _olc_iz(GENIS, "34ABC123", 0.99, IZ_KUCUK))
    okuma.plakalari_yaz(g, _isaretli(2), _z(2), 2, _olc_iz(DAR, "34ABC123", 0.97, IZ_BUYUK))
    okuma.plakalari_yaz(g, _isaretli(3), _z(3), 3, _olc_iz(ORTA, "34ABC123", 0.99, IZ_ORTA))
    assert _no(g.en_iyi["34ABC123"][1]) == 2, _no(g.en_iyi["34ABC123"][1])
    gonder, _ = _iz_karari(g)
    assert [(x.plaka, _no(x.kirpik)) for x in gonder] == [("34ABC123", 2)], gonder
    # Araç kutusu olan kare kutusuz kareyi geçer (plaka ne kadar geniş olursa olsun).
    g = _gecis()
    okuma.plakalari_yaz(g, _isaretli(1), _z(1), 1, _olc(GENIS, "34ABC123", 0.99))
    okuma.plakalari_yaz(g, _isaretli(2), _z(2), 2, _olc_iz(DAR, "34ABC123", 0.99, IZ_KUCUK))
    assert _no(g.en_iyi["34ABC123"][1]) == 2


def test_f6_yakin_plan_ayni_kareden():
    # (_kare: kırpıntı boyunda, köşesinde kare no.) Yakın plan, fotoğrafın seçildiği karenin TAM çözünürlüğünden, iz kutusu
    # + %10: 400×300 kutu (60,70)-(540,430) olur, ×2 → 960×720.
    g = _gecis()
    for no, iz in ((1, IZ_KUCUK), (2, IZ_BUYUK), (3, IZ_ORTA)):
        okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                            _olc_iz(ORTA, "34ABC123", 0.99, iz, tam=_tam_kare(no)))
    y = g.en_iyi["34ABC123"][4]
    assert y is not None and y.shape[:2] == (720, 960), None if y is None else y.shape
    assert int(y[0, 0, 0]) == 2, int(y[0, 0, 0])
    gonder, _ = _iz_karari(g)
    assert [(_no(x.kirpik), int(x.yakin[0, 0, 0])) for x in gonder] == [(2, 2)], gonder
    # Tam çözünürlük yoksa (PLAKA_TAM=0) yakın plan kırpıntının kendisinden.
    g = _gecis()
    okuma.plakalari_yaz(g, _kare(4), _z(4), 4, _olc_iz(ORTA, "34ABC123", 0.99, IZ_BUYUK))
    y = g.en_iyi["34ABC123"][4]
    assert y is not None and y.shape[:2] == (360, 480), None if y is None else y.shape


def test_f6_yakin_plan_kartta_ve_metne_bagli():
    # Kart (emin okuma yok): yakın plan kartın fotoğrafının karesinden.
    g = _gecis()
    for no, iz in ((1, IZ_ORTA), (2, IZ_BUYUK), (3, IZ_KUCUK)):
        okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                            _olc_iz(ORTA, "34ABC12", 0.45, iz, tam=_tam_kare(no), emin=False))
    gonder, _ = _iz_karari(g)
    assert [(x.tur, _no(x.kirpik), int(x.yakin[0, 0, 0])) for x in gonder] == \
        [("OKUNAMADI", 2, 2)], [(x.tur, x.tahmin) for x in gonder]
    # 1.4.11: kutuda hiçbir şey okunamadı, tahmin yok — fotoğraf ve yakın plan
    # plaka kutulu kareden.
    g = _gecis()
    g.arac_max = 0.9
    for no, iz in ((1, IZ_ORTA), (2, IZ_BUYUK), (3, IZ_KUCUK)):
        o = _olc_iz(ORTA, "34ABC12", 0.05, iz, tam=_tam_kare(no), emin=False)
        o[0] = (o[0][0], None)
        okuma.plakalari_yaz(g, _kare(no), _z(no), no, o)
    gonder, _ = _iz_karari(g)
    assert [(x.tur, x.tahmin, _no(x.kirpik), int(x.yakin[0, 0, 0])) for x in gonder] == \
        [("OKUNAMADI", None, 2, 2)], [(x.tur, x.tahmin) for x in gonder]
    # Başka metnin büyük karesi gönderilen plakanın yakın planı olamaz (önce
    # yazılan başka metin, en büyük araç).
    g = _gecis()
    okuma.plakalari_yaz(g, _kare(1), _z(1), 1,
                        _olc_iz(ORTA, "06KZ4581", 0.98, IZ_BUYUK, tam=_tam_kare(1)))
    okuma.plakalari_yaz(g, _kare(2), _z(2), 2,
                        _olc_iz(ORTA, "34ABC123", 0.99, IZ_KUCUK, tam=_tam_kare(2)))
    okuma.plakalari_yaz(g, _kare(3), _z(3), 3,
                        _olc_iz(ORTA, "34ABC123", 0.99, IZ_ORTA, tam=_tam_kare(3)))
    gonder, _ = _iz_karari(g)
    assert [(x.plaka, _no(x.kirpik), int(x.yakin[0, 0, 0])) for x in gonder] == \
        [("34ABC123", 3, 3)], gonder


def test_f6_plakasiz_kartin_yakin_plani():
    g = _gecis()
    g.arac_max, g.arac_kirpik, g.arac_yakin = 0.9, _isaretli(7), _isaretli(7)
    g.bolum_kirpik, g.bolum_yakin = _isaretli(8), _isaretli(8)
    gonder, _ = _iz_karari(g)
    assert [(x.tur, _no(x.kirpik), _no(x.yakin)) for x in gonder] == [("OKUNAMADI", 8, 8)], gonder


def test_tahminli_kartin_fotografi_plakanin_en_net_karesi():
    # 1.4.11 (22.12 10:07): kartın fotoğrafı aracın en büyük olduğu
    # kareydi; o karede kendi plakası görünmüyor, park etmiş aracınki
    # görünüyordu. Fotoğrafı okuyan (Haiku ya da kişi) yanlış bileti kapatırdı.
    # Fotoğraf, tahminin en net (genişlik² × güven) okunduğu kare.
    def yaz(*okumalar):
        g = _gecis()
        for no, (kutu, metin, guven, iz) in enumerate(okumalar, 1):
            okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                                _olc_iz(kutu, metin, guven, iz, tam=_tam_kare(no), emin=False))
        return g
    def foto(g, **kw):
        gonder, _ = _iz_karari(g, cikis=True, **kw)
        assert [x.tur for x in gonder] == ["OKUNAMADI"], gonder
        return gonder[0].tahmin, _no(gonder[0].kirpik), int(gonder[0].yakin[0, 0, 0])
    g = yaz((DAR, "35KLM90", 0.50, IZ_KUCUK), (ORTA, "35KLM90", 0.60, IZ_KUCUK),
            (DAR, "35KLM90", 0.70, IZ_KUCUK), (GENIS, "35P1212", 0.55, IZ_BUYUK))
    assert foto(g) == ("35KLM90", 2, 2)
    # Tek karede emin okunan metnin karesi de kendi karesidir.
    g = yaz((GENIS, "35P1212", 0.55, IZ_BUYUK))
    okuma.plakalari_yaz(g, _kare(9), _z(9), 9,
                        _olc_iz(DAR, "35KLM90", 0.97, IZ_KUCUK, tam=_tam_kare(9)))
    assert foto(g) == ("35KLM90", 9, 9)
    # Uzak plaka yok sayılınca aracın kendi okuması tahminse yine onun karesi.
    g = yaz((ORTA, "35KLM90", 0.60, IZ_KUCUK))
    okuma.plakalari_yaz(g, _kare(5), _z(5), 5, _olc_iz(UZAK_PLAKA, "35P1212", 0.999, IZ_BUYUK))
    g.arac_kirpik, g.arac_max = _kare(9), 0.9
    assert foto(g) == ("35KLM90", 1, 1)
    # Gönderilen kare bir daha seçilmez; bellek sınırlı.
    g = yaz(*[(ORTA, f"35BD{i:03d}", 0.3 + i / 100, IZ_KUCUK) for i in range(12)])
    assert len(g.net) == okuma.EN_IYI_EN_COK and foto(g) == ("35BD011", 12, 12)
    okuma.foto_gonderildi(g, _iz_karari(g)[0])
    assert g.net == {}


def test_okunamayan_kutu_arac_degilse_kart_olmaz():
    # 1.4.11 (25.12 17:01-17:05 beş, 16:49, 22.12 17:04 birer kart): bira
    # kasasındaki yazıyı plaka bulucu kutuladı, okuyucu plakaya benzetemedi.
    # Tahminsiz kutu tek başına araç değildir: plakasız araç gibi araç puanı
    # ister. Gövdesi hiç bulunmayan (karanlık) araçta en az
    # TAHMINSIZ_KUTU_EN_AZ kutulu kare yeter.
    def g(n, puan=None, metin=None, guven=0.0):
        g = _gecis()
        for no in range(1, n + 1):
            okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                                _olc_iz(ORTA, metin or "TUBORG", guven, IZ_KUCUK, emin=False))
        g.arac_max, g.arac_kirpik = puan, None if puan is None else _kare(9)
        return g
    def kart(g, esik=0.75):
        gonder, satir = _iz_karari(g, arac_gecis_esik=esik)
        assert len(gonder) == 1 or any(okuma.ARAC_YOK_ISARETI in s for s in satir), satir
        return [(x.tur, x.tahmin) for x in gonder]
    n = getattr(okuma, "TAHMINSIZ_KUTU_EN_AZ", 4)
    assert kart(g(n - 1)) == [] and kart(g(n)) == [("OKUNAMADI", None)]
    assert kart(g(n + 3, puan=0.74)) == [] and kart(g(1, puan=0.75)) == [("OKUNAMADI", None)]
    assert kart(g(n + 3, puan=0.99), esik=float("inf")) == [], "motosiklet / el arabası"
    # Tahmini olan plaka araç puanına bakmaz (karanlık araç).
    assert kart(g(2, metin="35TN123", guven=0.30)) == [("OKUNAMADI", "35TN123")]


def test_f6_gecis_yolunda_yakin_plan_yok():
    p = SahtePlakaci({1: [ORTA], 2: [ORTA]}, {(1, ORTA): [("34ABC123", 0.99)] * 2,
                                              (2, ORTA): [("34ABC123", 0.99)] * 2})
    g = _gecis()
    for no in (1, 2):
        okuma.kareyi_isle(p, g, _kare(no), _z(no), no, None, 0.95)
    assert g.en_iyi["34ABC123"][4] is None and g.kutulu[4] is None


def test_f6_plakalari_olc_tam_tasir():
    p = SahtePlakaci({1: [ORTA]}, {(1, ORTA): [("34ABC123", 0.99)] * 2})
    tam = np.zeros((BOY * 2, EN * 2, 3), np.uint8)
    tam[0, 0, 0] = 1
    assert okuma.plakalari_olc(p, _kare(1), None, 0.95, tam=tam).tam is tam
    assert okuma.plakalari_olc(p, _kare(1), None, 0.95).tam is None


# 1.4.8 F7 (sahibin kararı 01.12, 35HIZ21 04:54 / 04:59): aynı izin ikinci
# mesajı (içeride sorusu → ÇIKTI) ilk mesajın karesini yeniden göndermez.
# Gönderimden sonra fotoğraf seçimi baştan başlar: o metnin SONRAKİ emin
# karelerinden en büyük araç; yoksa aracın son karesi.
def _gonder_ve_isaretle(g):
    gonder, _ = _iz_karari(g)
    okuma.foto_gonderildi(g, gonder)
    return gonder


def test_f7_ikinci_mesaj_sonraki_kareden():
    g = _gecis()
    okuma.plakalari_yaz(g, _kare(1), _z(1), 1,
                        _olc_iz(ORTA, "34ABC123", 0.99, IZ_BUYUK, tam=_tam_kare(1)))
    assert [_no(x.kirpik) for x in _gonder_ve_isaretle(g)] == [1]
    # Sonra daha KÜÇÜK görünen ama emin okunan kare: ikinci mesajın fotoğrafı o.
    okuma.plakalari_yaz(g, _kare(2), _z(2), 2,
                        _olc_iz(ORTA, "34ABC123", 0.99, IZ_KUCUK, tam=_tam_kare(2)))
    gonder, _ = _iz_karari(g)
    assert [(_no(x.kirpik), int(x.yakin[0, 0, 0])) for x in gonder] == [(2, 2)], gonder


def test_f7_yeni_emin_kare_yoksa_son_kare():
    g = _gecis()
    okuma.plakalari_yaz(g, _kare(1), _z(1), 1,
                        _olc_iz(ORTA, "34ABC123", 0.99, IZ_BUYUK, tam=_tam_kare(1)))
    _gonder_ve_isaretle(g)
    g.son_kirpik = _kare(5)                     # araç kapıda, plaka okunmadı
    gonder, _ = _iz_karari(g)
    assert [(x.tur, x.plaka, _no(x.kirpik), x.yakin) for x in gonder] ==         [("PLAKA", "34ABC123", 5, None)], gonder


def test_f7_karar_yan_etkisiz():
    # iz_karari kendisi bir şey işaretlemez: işaretlenmeden iki kez sorulan
    # karar aynı kareyi verir (kopru.iz_kart_mi de onu sorar).
    g = _gecis()
    okuma.plakalari_yaz(g, _kare(1), _z(1), 1,
                        _olc_iz(ORTA, "34ABC123", 0.99, IZ_BUYUK, tam=_tam_kare(1)))
    g.son_kirpik = _kare(5)
    a, _ = _iz_karari(g)
    b, _ = _iz_karari(g)
    assert [_no(x.kirpik) for x in a] == [_no(x.kirpik) for x in b] == [1]


def test_f7_kart_ve_plakasiz_tekrar_gitmez():
    # Plaka kutulu kart: ikinci mesaj sonraki kutulu kareden.
    g = _gecis()
    for no, iz in ((1, IZ_BUYUK), (3, IZ_ORTA)):
        okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                            _olc_iz(ORTA, "34ABC12", 0.45, iz, tam=_tam_kare(no), emin=False))
    assert [_no(x.kirpik) for x in _gonder_ve_isaretle(g)] == [1]
    for no, iz in ((2, IZ_KUCUK), (4, IZ_ORTA)):
        okuma.plakalari_yaz(g, _kare(no), _z(no), no,
                            _olc_iz(ORTA, "34ABC12", 0.45, iz, tam=_tam_kare(no), emin=False))
    gonder, _ = _iz_karari(g)
    assert [(x.tur, _no(x.kirpik), int(x.yakin[0, 0, 0])) for x in gonder] ==         [("OKUNAMADI", 4, 4)], gonder
    # 1.4.11: tahminsiz kutulu kart da ikinci mesajda sonraki kutulu kareden.
    g = _gecis()
    g.arac_max = 0.9
    okuma.plakalari_yaz(g, _kare(1), _z(1), 1,
                        _olc_iz(ORTA, "34ABC12", 0.05, IZ_BUYUK, tam=_tam_kare(1), emin=False))
    assert [(x.tahmin, _no(x.kirpik)) for x in _gonder_ve_isaretle(g)] == [(None, 1)]
    g.arac_max = 0.9
    okuma.plakalari_yaz(g, _kare(2), _z(2), 2,
                        _olc_iz(ORTA, "34ABC12", 0.05, IZ_KUCUK, tam=_tam_kare(2), emin=False))
    gonder, _ = _iz_karari(g)
    assert [(x.tahmin, _no(x.kirpik)) for x in gonder] == [(None, 2)], gonder
    # Plakasız kart: aynı araç karesi ikinci kez gitmez — son kare.
    g = _gecis()
    g.arac_max, g.arac_kirpik, g.arac_yakin = 0.9, _isaretli(7), _isaretli(7)
    assert [_no(x.kirpik) for x in _gonder_ve_isaretle(g)] == [7]
    g.son_kirpik = _isaretli(9)
    gonder, _ = _iz_karari(g)
    assert [(_no(x.kirpik), x.yakin) for x in gonder] == [(9, None)], gonder
    # Hiç yeni kare yoksa (son kare de gönderilenin kendisi) yine o — fotoğrafsız gitmez.
    g = _gecis()
    g.arac_max, g.arac_kirpik = 0.9, _isaretli(7)
    g.son_kirpik = g.arac_kirpik
    _gonder_ve_isaretle(g)
    gonder, _ = _iz_karari(g)
    assert [_no(x.kirpik) for x in gonder] == [7], gonder


def test_f7_son_kare_yoksa_gonderilen_kare():
    # Aracın son karesi hiç yoksa gönderilmiş kare yine gider — fotoğrafsız değil.
    g = _gecis()
    g.arac_max, g.arac_kirpik = 0.9, _isaretli(7)
    g.son_kirpik = None
    _gonder_ve_isaretle(g)
    gonder, _ = _iz_karari(g)
    assert [_no(x.kirpik) for x in gonder] == [7], gonder


def test_f7_baska_izin_karesi_karismaz():
    # İşaret izin KENDİ geçişine yazılır: başka aracın ilk mesajı etkilenmez.
    a, b = _gecis(1), _gecis(2)
    for g in (a, b):
        okuma.plakalari_yaz(g, _kare(1), _z(1), 1,
                            _olc_iz(ORTA, "34ABC123", 0.99, IZ_BUYUK, tam=_tam_kare(1)))
    _gonder_ve_isaretle(a)
    gonder, _ = _iz_karari(b)
    assert [_no(x.kirpik) for x in gonder] == [1], gonder


UZAK_PLAKA = K(600, 300, 716, 326, 0.9)     # 116 px (23.12 15:39)
YAKIN_PLAKA = K(600, 300, 734, 330, 0.9)    # 134 px (25.12 18:59)


def test_iz_karari_cikista_tek_uzak_plaka():
    # 1.4.11 (22.12 10:07 76 px, 23.12 15:39 116 px): çıkışın
    # plakası TEK görünümde ve kapıdaki aracınkinden dar okundu — park etmiş
    # aracındır. Bilet kapatmaz: tahminsiz kart, fotoğraf çıkan aracın karesi.
    def yaz(kutu, gorunumler):
        g = _gecis()
        for i in gorunumler:
            okuma.plakalari_yaz(g, _kare(i), _z(i), i, _olc_iz(kutu, "35BA123", 0.999, IZ_BUYUK))
        g.arac_kirpik, g.arac_max = _kare(9), 0.9
        return g
    g = yaz(UZAK_PLAKA, [1])
    for ek in ({}, {"personele": True, "tek_kapi": True}):
        gonder, satir = _iz_karari(g, cikis=True, **ek)
        assert [(x.tur, x.plaka, x.tahmin, x.guven, x.tek_kare_emin) for x in gonder] == [
            ("OKUNAMADI", None, None, None, False)], gonder
        assert _no(gonder[0].kirpik) == 9, _no(gonder[0].kirpik)
        assert any(okuma.UZAK_PLAKA_SATIRI in s for s in satir), satir
        assert not any("35BA123" in s for s in satir), satir
    # Çıkış değilse, plaka yakından ya da iki görünümde okunduysa eskisi gibi.
    for g, kw in ((g, {}), (yaz(YAKIN_PLAKA, [1]), {"cikis": True}),
                  (yaz(UZAK_PLAKA, [1, 2]), {"cikis": True})):
        gonder, satir = _iz_karari(g, **kw)
        assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "35BA123")], (kw, gonder)
        assert not any(okuma.UZAK_PLAKA_SATIRI in s for s in satir), satir
    # Aynı plaka az önce başka yerde de okunduysa araç yürüyor (25.12 18:23,
    # aynı gün 72 px, tek görünüm, 190 px yürüdü): bilet eskisi gibi kapanır.
    gonder, _ = _iz_karari(yaz(UZAK_PLAKA, [1]), cikis=True, yuruyen={"35BA123"})
    assert [(x.tur, x.plaka) for x in gonder] == [("PLAKA", "35BA123")], gonder
    gonder, _ = _iz_karari(yaz(UZAK_PLAKA, [1]), cikis=True, yuruyen={"35HA1234"})
    assert [x.tur for x in gonder] == ["OKUNAMADI"], gonder
    # Çıkan aracın kendi (emin olunamayan) okuması karta tahmin olur.
    g = yaz(UZAK_PLAKA, [1])
    g.oylama.kutu(_z(2), 2)
    g.oylama.tahmin("35KLM90", 0.45)
    assert [(x.tur, x.tahmin) for x in _iz_karari(g, cikis=True)[0]] == [("OKUNAMADI", "35KLM90")]
    # Genişliği bilinmeyen okuma eskisi gibi.
    g = _gecis()
    _oy(g, "35BA123", [1], enk=0.999)
    assert [x.tur for x in _iz_karari(g, cikis=True)[0]] == ["PLAKA"]


if __name__ == "__main__":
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
