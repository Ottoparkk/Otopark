# -*- coding: utf-8 -*-
"""
1.4.3 (1d) klip kaydedici — klip.py birim testleri.

    python test_klip.py

Sahibin kararı (17.11): kırpıntı kareleri saniyede ~5, varsayılan KAPALI,
yalnızca bu bilgisayarda, 7 gün. Klip 1a'nın deneme haftası içindir: her
"sayılırdı" satırı gerçekte ne olduğuyla karşılaştırılır. Burada bir hata ya
aracı göstermeyen klip (pencere yanlış), ya adında plaka olan dosya, ya da
diski dolduran / ana döngüyü düşüren kaydedici demektir.
"""
from __future__ import annotations

import os
import re
import sys
import tempfile
import time
from datetime import datetime, timedelta, timezone

for _a in (sys.stdout, sys.stderr):
    if hasattr(_a, "reconfigure"):
        _a.reconfigure(encoding="utf-8", errors="replace")

BURASI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, BURASI)

import cv2  # noqa: E402
import numpy as np  # noqa: E402

import gunluk  # noqa: E402
import klip  # noqa: E402

T0 = datetime(2026, 11, 18, 19, 26, 0, tzinfo=timezone.utc)     # 22:26 İstanbul
ISLEM = "ab12cd34-5678-4abc-8def-0123456789ab"


class _Kayit:
    def __init__(self):
        self.satirlar: list[str] = []

    def __call__(self, s: str) -> None:
        self.satirlar.append(s)


def _klasor() -> str:
    return tempfile.mkdtemp(prefix="otopark-test-klip-")


def _kare(en: int = 320, boy: int = 180, renk: int = 0) -> np.ndarray:
    img = np.zeros((boy, en, 3), np.uint8)
    img[:, :, 1] = renk % 256
    cv2.rectangle(img, (10, 10), (60, 60), (255, 255, 255), -1)
    return img


def _besle(k: klip.Klipci, bas: float, son: float, *, adim: float = 0.04,
           kare=None) -> None:
    """Kamera 25 kare/sn: bas..son (dahil) her kare kaydediciye verilir."""
    n = int(round((son - bas) / adim))
    for i in range(n + 1):
        m = bas + i * adim
        k.kare(kare if kare is not None else _kare(renk=i), m, T0 + timedelta(seconds=m))


def _klipler(d: str) -> list[str]:
    if not os.path.isdir(d):
        return []
    return sorted(f for f in os.listdir(d) if f.endswith(".avi"))


def _oku(yol: str) -> tuple[int, tuple[int, int] | None]:
    """Yazılan dosyayı OpenCV gerçekten açabiliyor mu: (kare sayısı, (en, boy))."""
    cap = cv2.VideoCapture(yol)
    assert cap.isOpened(), f"açılamadı: {yol}"
    n, boyut = 0, None
    while True:
        ok, img = cap.read()
        if not ok:
            break
        n += 1
        b = (img.shape[1], img.shape[0])
        assert boyut is None or b == boyut, (boyut, b)
        boyut = b
    cap.release()
    return n, boyut


def _klipci(d: str, kay=None, **kw) -> klip.Klipci:
    return klip.Klipci(d, yaz=kay or _Kayit(), is_parcacigi=False, **kw)


# ---------------------------------------------------------------- tampon

def test_saniyede_5_kare_tutulur():
    k = _klipci(_klasor())
    _besle(k, 0.0, 10.0)                      # 251 kamera karesi
    assert 49 <= k.kare_sayisi <= 52, k.kare_sayisi


def test_kare_gerek_tutulacak_kareyi_soyler():
    # 1.4.5 (PARK_GORUNUR): köprü maskesiz kırpıntıyı yalnızca klip o kareyi
    # tutacaksa hazırlar (her kamera karesinde değil). Sormak durumu değiştirmez.
    k = _klipci(_klasor())
    z = datetime(2026, 11, 22, 20, 0, tzinfo=timezone.utc)
    kare = np.zeros((48, 64, 3), np.uint8)
    assert k.kare_gerek(0.0) and k.kare_gerek(0.0)
    k.kare(kare, 0.0, z)
    assert not k.kare_gerek(0.1)
    assert k.kare_gerek(klip.KLIP_ARALIK_SN)
    for t in (0.04, 0.08, 0.12, 0.16, 0.2, 0.24):
        once = k.kare_sayisi
        gerek = k.kare_gerek(t)
        k.kare(kare, t, z)
        assert (k.kare_sayisi > once) == gerek, (t, gerek)


def test_70_sn_den_eski_kare_atilir():
    k = _klipci(_klasor())
    _besle(k, 0.0, 100.0, adim=0.2)
    monolar = k.tampon_monolari()
    assert min(monolar) >= 30.0 - 1e-6, min(monolar)
    assert max(monolar) >= 100.0 - 1e-6, max(monolar)
    assert 345 <= len(monolar) <= 352, len(monolar)


def test_kare_kucultulur_960():
    d = _klasor()
    k = _klipci(d)
    buyuk = _kare(1920, 1080)
    _besle(k, 0.0, 2.0, kare=buyuk)
    k.iste(0.0, 2.0, "a.avi")
    k.bosalt(2.0)
    n, boyut = _oku(os.path.join(d, "a.avi"))
    assert boyut == (960, 540), boyut
    assert n == 11, n


# ---------------------------------------------------------------- pencere

def test_pencere():
    # Araç ilk görülmeden 5 sn önce .. olaydan 5 sn sonra.
    assert klip.pencere(50.0, 60.0) == (45.0, 65.0)
    # 1.4.8 F5 (29.11: klip klasörü ~22 saatte doluyordu; iz 2989 2,5 saat
    # yaşadı, her olayı 65 sn klip): en çok 15 sn geri.
    assert klip.pencere(0.0, 100.0) == (85.0, 105.0)
    # Kapıdan geçiş anı verildiyse 15 sn o andan geri (GİRDİ kararı araç
    # park edince gelir; geçiş klipte kalmalı).
    assert klip.pencere(0.0, 100.0, an=90.0) == (75.0, 105.0)
    assert klip.pencere(88.0, 100.0, an=90.0) == (83.0, 105.0)
    assert klip.pencere(50.0, 60.0, an=None) == (45.0, 65.0)


def test_son_gelmeden_yazilmaz_gelince_yazilir():
    d = _klasor()
    kay = _Kayit()
    k = _klipci(d, kay)
    _besle(k, 0.0, 20.0)
    k.iste(5.0, 25.0, "x.avi")
    _besle(k, 20.04, 24.96)
    assert _klipler(d) == [], _klipler(d)
    _besle(k, 25.0, 25.0)
    assert _klipler(d) == ["x.avi"], _klipler(d)
    n, _ = _oku(os.path.join(d, "x.avi"))
    assert 100 <= n <= 102, n                 # 5..25 sn, saniyede 5
    assert any(gunluk.KLIP_ISARETI in s and "x.avi" in s for s in kay.satirlar), kay.satirlar


def test_bas_tampondan_once_ise_eldeki_kareler():
    d = _klasor()
    k = _klipci(d)
    _besle(k, 0.0, 8.0)
    k.iste(-30.0, 8.0, "y.avi")
    _besle(k, 8.04, 8.04)
    n, _ = _oku(os.path.join(d, "y.avi"))
    assert 40 <= n <= 42, n


def test_bosalt_hemen_yazar():
    d = _klasor()
    k = _klipci(d)
    _besle(k, 0.0, 10.0)
    k.iste(5.0, 30.0, "z.avi")
    assert _klipler(d) == []
    k.bosalt(10.0)                            # kamera koptu
    n, _ = _oku(os.path.join(d, "z.avi"))
    assert 25 <= n <= 27, n
    k.bosalt(11.0)                            # ikinci kez: yeni dosya yok
    assert _klipler(d) == ["z.avi"], _klipler(d)


def test_boyut_degisse_de_yazilir():
    d = _klasor()
    k = _klipci(d)
    _besle(k, 0.0, 2.0, kare=_kare(320, 180))
    _besle(k, 2.04, 4.0, kare=_kare(640, 480))
    k.iste(0.0, 4.0, "b.avi")
    k.bosalt(4.0)
    n, boyut = _oku(os.path.join(d, "b.avi"))
    assert boyut == (320, 180), boyut
    assert 20 <= n <= 21, n


def test_ayni_ad_ustune_yazmaz():
    d = _klasor()
    k = _klipci(d)
    _besle(k, 0.0, 2.0)
    k.iste(0.0, 2.0, "c.avi")
    k.iste(0.0, 2.0, "c.avi")
    k.bosalt(2.0)
    assert _klipler(d) == ["c.avi", "c_2.avi"], _klipler(d)


# ---------------------------------------------------------------- ad

def test_ad_bicimi_istanbul_saati():
    ad = klip.klip_adi(T0 + timedelta(seconds=5), 368, "KAPIDA_KAYBOLDU", ISLEM)
    assert ad == "2026-11-18_22-26-05_iz368_KAPIDA_KAYBOLDU_ab12cd34.avi", ad
    assert klip.klip_adi(T0, 5, "TEK_KARE", None) == \
        "2026-11-18_22-26-00_iz5_TEK_KARE_gonderimyok.avi"
    assert klip.klip_adi(T0, 5, "ESKI_GIRDI", None, emildi=True) == \
        "2026-11-18_22-26-00_iz5_ESKI_GIRDI_emildi.avi"


def test_ad_her_gonderilen_olay_adini_tasir():
    # 1.4.4: her personel kartının klibi var — kapıdan girdiği / çıktığı
    # izlenen plakasız araç da. Gönderilebilen her olay (kopru.OLAY_ADLARI)
    # adında kendi adıyla görünür, "OLAY" değil.
    for tur in ("GIRDI", "CIKTI", "ESKI_GIRDI", "KAPISIZ", "TEK_KARE", "KAPIDA_KAYBOLDU"):
        assert klip.klip_adi(T0, 5, tur, ISLEM) == \
            f"2026-11-18_22-26-00_iz5_{tur}_ab12cd34.avi", tur


def test_ad_plaka_tasiyamaz():
    # Ne olay adı ne kimlik yerine plaka konabilir: yalnızca bilinen olay
    # adları ve uuid biçimindeki islem_id adın parçası olur.
    for tur, islem in (("34ABC123", ISLEM), ("TEK_KARE", "34ABC123"),
                       ("TEK_KARE", "34abc123-0000-4000-8000-000000000000x")):
        ad = klip.klip_adi(T0, 7, tur, islem)
        assert "ABC" not in ad.upper(), ad
        assert re.fullmatch(r"\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d_iz7_"
                            r"(GIRDI|CIKTI|KAPISIZ|TEK_KARE|KAPIDA_KAYBOLDU|ESKI_GIRDI|OLAY)_"
                            r"([0-9a-f]{8}|gonderimyok|emildi)\.avi", ad), ad


# ---------------------------------------------------------------- temizlik

def _dosya(d: str, ad: str, gun_once: float, boyut: int = 10) -> str:
    os.makedirs(d, exist_ok=True)
    yol = os.path.join(d, ad)
    with open(yol, "wb") as f:
        f.write(b"\0" * boyut)
    t = time.time() - gun_once * 86400
    os.utime(yol, (t, t))
    return yol


def test_temizlik_7_gun():
    d = _klasor()
    _dosya(d, "eski.avi", 8)
    _dosya(d, "alti.avi", 6)
    _dosya(d, "dun.avi", 1)
    _dosya(d, "not.txt", 30)
    silinen = klip.temizle(d, time.time(), gun=7)
    assert sorted(os.listdir(d)) == ["alti.avi", "dun.avi", "not.txt"], os.listdir(d)
    assert silinen == 1, silinen


def test_temizlik_sinir_once_en_eski():
    d = _klasor()
    _dosya(d, "a.avi", 6, 300)
    _dosya(d, "b.avi", 1, 300)
    _dosya(d, "c.avi", 0, 300)
    klip.temizle(d, time.time(), en_cok_bayt=700)
    assert sorted(os.listdir(d)) == ["b.avi", "c.avi"], os.listdir(d)


def test_varsayilan_14_gun_10_gb():
    # 1.4.8 (sahibin kararı 02.12): klasör bir günde doluyordu (2 GB) —
    # varsayılan 14 gün / 10 GB; ikisi de kopru-ortak.json'da ayar.
    assert klip.KLIP_GUN == 14, klip.KLIP_GUN
    assert klip.KLIP_EN_COK_BAYT == 10 * 1024 ** 3, klip.KLIP_EN_COK_BAYT
    d = _klasor()
    _dosya(d, "onbes.avi", 15)
    _dosya(d, "onuc.avi", 13)
    assert klip.temizle(d, time.time()) == 1
    assert os.listdir(d) == ["onuc.avi"], os.listdir(d)


def test_klipci_ayarli_gun_ve_sinir():
    # KLIP_GUN / KLIP_GB kopru'dan Klipci'ye gelir; temizlik onlarla.
    d = _klasor()
    _dosya(d, "dort.avi", 4, 300)
    _dosya(d, "iki.avi", 2, 300)
    _dosya(d, "bir.avi", 1, 300)
    kay = _Kayit()
    _klipci(d, kay, gun=3, en_cok_bayt=400)
    assert os.listdir(d) == ["bir.avi"], os.listdir(d)
    assert any("2 eski klip silindi (3 gün / sınır)" in s for s in kay.satirlar), kay.satirlar


def test_temizlik_klasor_yoksa_sessiz():
    assert klip.temizle(os.path.join(_klasor(), "yok"), time.time()) == 0


# ------------------------------------------- 1.4.6 L: plaka kırpığı (.jpg) ----

def test_temizlik_uzantiya_gore():
    # Plaka kırpıkları kliplerle aynı kuralla temizlenir; uzantı ayrı.
    d = _klasor()
    _dosya(d, "eski.jpg", 15)
    _dosya(d, "eski.avi", 15)
    _dosya(d, "dun.jpg", 1)
    assert klip.temizle(d, time.time(), uzanti=".jpg") == 1
    assert sorted(os.listdir(d)) == ["dun.jpg", "eski.avi"], os.listdir(d)
    assert klip.temizle(d, time.time()) == 1                   # varsayılan .avi
    assert sorted(os.listdir(d)) == ["dun.jpg"], os.listdir(d)


def test_kirpik_adi_ve_klasoru():
    z = datetime(2026, 11, 25, 7, 26, 5, tzinfo=timezone.utc)
    kimlik = "ab12cd34-0000-4000-8000-000000000000"
    assert klip.kirpik_adi(z, 7, "GIRDI", kimlik) == "2026-11-25_10-26-05_iz7_GIRDI_ab12cd34.jpg"
    assert klip.kirpik_adi(z, 7, "34ABC123", "34ABC123") == "2026-11-25_10-26-05_iz7_OLAY_gonderimyok.jpg"
    eski = os.environ.get("PROGRAMDATA")
    os.environ["PROGRAMDATA"] = r"C:\PD"
    try:
        assert klip.kirpik_klasoru() == os.path.join(r"C:\PD", "Otopark", "plaka-kirpik")
    finally:
        if eski is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski


def test_kirpik_yaz():
    d = os.path.join(_klasor(), "plaka-kirpik")
    img = _kare(200, 45, renk=120)
    yol = klip.kirpik_yaz(d, "a.jpg", img)
    assert yol == os.path.join(d, "a.jpg") and cv2.imread(yol).shape == (45, 200, 3)
    assert klip.kirpik_yaz(d, "a.jpg", _kare(10, 10)) is None, "üstüne yazmaz"
    assert cv2.imread(yol).shape == (45, 200, 3)
    assert klip.kirpik_yaz(d, "b.jpg", img, bos_alan=lambda y: 1024) is None, "disk az"
    assert klip.kirpik_yaz(d, "c.jpg", None) is None
    assert klip.kirpik_yaz(d, "d.jpg", np.zeros((0, 0, 3), np.uint8)) is None, "hata yutulur"
    assert sorted(os.listdir(d)) == ["a.jpg"], os.listdir(d)


# ------------------------- 1.4.9 C: tam boy kareler (plakasız kapı olayları) ----
# Sahibin kararı 02.12 ("çok önemli"): plaka neden kaçtı, tam çözünürlükte
# bakılsın. Klibin kendisi 960 px; burada maskeli kırpıntının KENDİSİ (okuyucunun
# gördüğü) — yalnızca bu bilgisayarda, asla gönderilmez, klip adıyla.

def _tam_besle(k: klip.Klipci, bas: float, son: float, *, adim: float = 0.1) -> None:
    """10 kare/sn: 0.5 sn'lik adım tam denk gelir (25 kare/sn'de 0.52 olur)."""
    n = int(round((son - bas) / adim))
    for i in range(n + 1):
        m = bas + i * adim
        k.tam_kare(_kare(renk=int(round(m * 10))), m, T0 + timedelta(seconds=m))


def _yesil(yol: str) -> float:
    img = cv2.imread(yol)
    return float(img[100:170, 100:300, 1].mean())


def test_tam_kare_klasoru():
    eski = os.environ.get("PROGRAMDATA")
    os.environ["PROGRAMDATA"] = r"C:\PD"
    try:
        assert klip.tam_klasoru() == os.path.join(r"C:\PD", "Otopark", "tam-kare")
    finally:
        if eski is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski
    assert klip.TAM_EN_COK_BAYT == 2 * 1024 ** 3, klip.TAM_EN_COK_BAYT


def test_tam_tampon_25_sn_yarim_saniye():
    d = _klasor()
    k = _klipci(os.path.join(d, "klipler"), tam_klasor=os.path.join(d, "tam-kare"))
    assert k.tam_kare_gerek(0.0)
    _tam_besle(k, 0.0, 40.0)
    assert 50 <= k.tam_kare_sayisi <= 52, k.tam_kare_sayisi
    assert not k.tam_kare_gerek(40.2) and k.tam_kare_gerek(40.5)
    assert k.kare_sayisi == 0, "960'lık klip tamponu ayrı"


def test_tam_iste_en_cok_12_ilki_ve_sonu_dahil():
    d = _klasor()
    tam = os.path.join(d, "tam-kare")
    kay = _Kayit()
    k = _klipci(os.path.join(d, "klipler"), kay, tam_klasor=tam)
    _tam_besle(k, 0.0, 20.0)
    k.tam_iste(2.0, 18.0, "2026-12-02_19-20-01_iz981_KAPIDA_KAYBOLDU_gonderimyok")
    k.tam_iste(2.0, 25.0, "sonra")
    _tam_besle(k, 20.1, 20.1)                  # sonraki kare teslim eder
    adlar = sorted(os.listdir(tam))
    assert adlar == [f"2026-12-02_19-20-01_iz981_KAPIDA_KAYBOLDU_gonderimyok_{i:02d}.jpg"
                     for i in range(1, 13)], adlar
    assert abs(_yesil(os.path.join(tam, adlar[0])) - 20) < 4, "ilk kare (2.0 sn) kalır"
    assert abs(_yesil(os.path.join(tam, adlar[-1])) - 180) < 4, "son kare (18.0 sn)"
    assert cv2.imread(os.path.join(tam, adlar[0])).shape == (180, 320, 3), "küçültülmez"
    assert any("tam kare" in s and "12" in s for s in kay.satirlar), kay.satirlar
    assert k.tam_yazilan_al() == 12 and k.tam_yazilan_al() == 0
    _tam_besle(k, 20.2, 24.9)
    assert not any(a.startswith("sonra") for a in os.listdir(tam)), "son gelmeden yazılmaz"
    _tam_besle(k, 25.0, 25.0)
    assert len([a for a in os.listdir(tam) if a.startswith("sonra")]) == 12


def test_tam_iste_az_kare_hepsi():
    d = _klasor()
    tam = os.path.join(d, "tam-kare")
    k = _klipci(os.path.join(d, "klipler"), tam_klasor=tam)
    _tam_besle(k, 0.0, 6.0)
    k.tam_iste(2.0, 4.0, "az")
    k.bosalt(6.0)
    assert sorted(os.listdir(tam)) == [f"az_{i:02d}.jpg" for i in range(1, 6)], os.listdir(tam)
    assert _klipler(os.path.join(d, "klipler")) == [], "tam istek klip yazmaz"


def test_tam_kare_kapaliyken_hicbir_sey():
    d = _klasor()
    k = _klipci(os.path.join(d, "klipler"))
    assert not k.tam_kare_gerek(0.0)
    _tam_besle(k, 0.0, 4.0)
    k.tam_iste(0.0, 4.0, "yok")
    k.bosalt(4.0)
    assert k.tam_kare_sayisi == 0 and os.listdir(d) == [], os.listdir(d)


def test_tam_kare_disk_az_yazilmaz():
    d = _klasor()
    tam = os.path.join(d, "tam-kare")
    kay = _Kayit()
    k = _klipci(os.path.join(d, "klipler"), kay, tam_klasor=tam, bos_alan=lambda y: 1024)
    _tam_besle(k, 0.0, 4.0)
    k.tam_iste(0.0, 4.0, "disk")
    k.bosalt(4.0)
    assert not os.path.exists(tam) or os.listdir(tam) == []
    assert sum("diskte yer az" in s for s in kay.satirlar) == 1, kay.satirlar


def test_tam_kare_temizligi():
    d = _klasor()
    tam = os.path.join(d, "tam-kare")
    _dosya(tam, "dort_01.jpg", 4)
    _dosya(tam, "bir_01.jpg", 1)
    _dosya(tam, "not.txt", 30)
    kay = _Kayit()
    _klipci(os.path.join(d, "klipler"), kay, tam_klasor=tam, gun=3)
    assert sorted(os.listdir(tam)) == ["bir_01.jpg", "not.txt"], os.listdir(tam)
    assert any("1 eski tam kare silindi" in s for s in kay.satirlar), kay.satirlar


def test_tam_kare_is_parcacigi_ile():
    d = _klasor()
    tam = os.path.join(d, "tam-kare")
    kay = _Kayit()
    k = klip.Klipci(os.path.join(d, "klipler"), yaz=kay, tam_klasor=tam)
    _tam_besle(k, 0.0, 3.0)
    _besle(k, 0.0, 3.0)
    k.iste(0.0, 3.0, "h.avi")
    k.tam_iste(0.0, 3.0, "h")
    k.bosalt(3.0)
    son = time.monotonic() + 10
    while time.monotonic() < son and not (
            any("h.avi" in s for s in kay.satirlar) and any("tam kare" in s for s in kay.satirlar)):
        time.sleep(0.05)
    assert len(os.listdir(tam)) == 7, os.listdir(tam)
    assert _klipler(os.path.join(d, "klipler")) == ["h.avi"]


# ---------------------------------------------------------------- dayanıklılık

def test_disk_az_ise_yazilmaz():
    d = _klasor()
    kay = _Kayit()
    k = _klipci(d, kay, bos_alan=lambda yol: 1024)
    _besle(k, 0.0, 2.0)
    k.iste(0.0, 2.0, "d.avi")
    k.bosalt(2.0)
    assert _klipler(d) == [], _klipler(d)
    assert sum("diskte yer az" in s for s in kay.satirlar) == 1, kay.satirlar


def test_yazici_hatasi_ana_donguye_cikmaz():
    d = _klasor()
    kay = _Kayit()
    eski = klip._video_ac

    def bozuk(*a, **k):
        raise RuntimeError("bozuk yazıcı")
    klip._video_ac = bozuk
    try:
        k = _klipci(d, kay)
        _besle(k, 0.0, 2.0)
        k.iste(0.0, 2.0, "e.avi")
        k.bosalt(2.0)                          # yükselmemeli
    finally:
        klip._video_ac = eski
    assert any("klip yazılamadı" in s for s in kay.satirlar), kay.satirlar


def test_bos_pencere_dosya_acmaz():
    d = _klasor()
    kay = _Kayit()
    k = _klipci(d, kay)
    _besle(k, 0.0, 2.0)
    k.iste(50.0, 60.0, "f.avi")
    k.bosalt(2.0)
    assert _klipler(d) == []


def test_is_parcacigi_ile_yazar_ve_baslarken_temizler():
    d = _klasor()
    _dosya(d, "eski.avi", 15)
    kay = _Kayit()
    k = klip.Klipci(d, yaz=kay)               # gerçek kip: yazıcı iş parçacığı
    _besle(k, 0.0, 2.0)
    k.iste(0.0, 2.0, "g.avi")
    k.bosalt(2.0)
    son = time.monotonic() + 10
    while time.monotonic() < son and not any("g.avi" in s for s in kay.satirlar):
        time.sleep(0.05)
    assert _klipler(d) == ["g.avi"], _klipler(d)


def test_kurulunca_klasor_acmaz():
    d = os.path.join(_klasor(), "klipler")
    _klipci(d)
    assert not os.path.exists(d)


def test_klasor_programdata_altinda():
    eski = os.environ.get("PROGRAMDATA")
    os.environ["PROGRAMDATA"] = r"C:\PD"
    try:
        assert klip.klip_klasoru() == os.path.join(r"C:\PD", "Otopark", "klipler")
    finally:
        if eski is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski


if __name__ == "__main__":
    # Bu çalıştırmanın geçici dosyaları tek klasörde toplanır ve SİLİNMEZ
    # (sahibin kuralı: hiçbir betik bir şey silmez); yolu sonunda yazılır.
    import kalinti
    kok = kalinti.klasor("otopark-test-klip-")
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
    print(f"Geçici dosyalar (silinmez, elle temizlenir): {kok}")
    sys.exit(1 if basarisiz else 0)
