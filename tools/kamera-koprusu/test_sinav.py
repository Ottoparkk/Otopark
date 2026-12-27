# -*- coding: utf-8 -*-
"""
1.4.9 çıkış sınavı (`--sinav`) — sinav.py birim testleri.

    python test_sinav.py

Sahibin kararı (03.12): günde 4-5 çıkış kaydedilmiyor, plaka net olsa bile.
Başka kaynaklardan (sabit kameralı, Türk plakalı) videolar sahadaki GERÇEK
köprüden geçirilir; her araç için yakalandı / kart / kaçtı ve köprünün kendi
gerekçe satırları tek rapora yazılır. Burada bir hata ya yanlış puan (kaçan
araç "yakalandı" görünür), ya gizli bilginin geçici dosyaya yazılması, ya da
gerçek klip klasörünün sınav videolarıyla dolması demektir.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import time

for _a in (sys.stdout, sys.stderr):
    if hasattr(_a, "reconfigure"):
        _a.reconfigure(encoding="utf-8", errors="replace")

BURASI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, BURASI)

import cv2  # noqa: E402
import numpy as np  # noqa: E402

import sinav  # noqa: E402

ALAN = "0,0;320,0;320,240;0,240"
KAPI = "0,160;320,160;320,240;0,240"
GIZLI = {"KAMERA_SECRET": "gercek-sir-" + "k" * 30,
         "WEBHOOK_URL": "https://gercek.supabase.co/functions/v1/kamera-webhook",
         "RTSP_URL": "rtsp://admin:GercekSifre1@10.0.0.9:554/1"}


def _klasor() -> str:
    return tempfile.mkdtemp(prefix="otopark-test-sinav-")


def _yaz_json(yol: str, veri) -> str:
    with open(yol, "w", encoding="utf-8") as f:
        f.write(veri if isinstance(veri, str) else json.dumps(veri, ensure_ascii=False))
    return yol


def _yan(**ek) -> dict:
    v = {"KIRPMA_ALAN": ALAN, "KAPI_ALANI": KAPI,
         "araclar": [{"saniye": 12, "hareket": "CIKTI", "plaka": "34 abc 123"}]}
    v.update(ek)
    return v


def _hata(fn, *a, icerir: str):
    try:
        fn(*a)
    except sinav.SinavHatasi as e:
        assert icerir in str(e), (icerir, str(e))
        return
    raise AssertionError(f"hata bekleniyordu ({icerir})")


def _g(t, tur="PLAKA", plaka=None, tahmin=None, hareket=None):
    return {"t": t, "tur": tur, "plaka": plaka, "tahmin": tahmin, "hareket": hareket,
            "islem_id": f"id-{t}-{plaka}-{tur}"}


def _a(saniye, plaka, hareket="CIKTI"):
    return {"saniye": float(saniye), "hareket": hareket, "plaka": plaka}


# ---------------------------------------------------------------- yan dosya

def test_yan_dosya_gecerli():
    d = _klasor()
    y = sinav.yan_dosya_oku(_yaz_json(os.path.join(d, "a.json"), _yan()))
    assert y["KIRPMA_ALAN"] == ALAN and y["KAPI_ALANI"] == KAPI
    assert y["YON"] == "ORTAK", "varsayılan yön"
    assert y["araclar"] == [{"saniye": 12.0, "hareket": "CIKTI", "plaka": "34ABC123"}], y
    assert y["ayarlar"] == {}
    y = sinav.yan_dosya_oku(_yaz_json(os.path.join(d, "b.json"), _yan(YON="cikis")))
    assert y["YON"] == "CIKIS"


def test_yan_dosya_saati_tutar():
    # Kayıt günü anahtarı aracın saatini taşır (görünüm oranı canlı kayıtla eşler).
    yan = sinav.yan_dosya_oku(_yaz_json(os.path.join(_klasor(), "s.json"), _yan(araclar=[
        {"saniye": 5, "hareket": "CIKTI", "plaka": "34A1", "saat": "09:14:51"},
        {"saniye": 9, "hareket": "CIKTI", "plaka": "34A2", "saat": "bozuk"},
        {"saniye": 12, "hareket": "CIKTI", "plaka": "34A3"}])))
    assert [a.get("saat") for a in yan["araclar"]] == ["09:14:51", None, None], yan["araclar"]


def test_yan_dosya_hatalari():
    d = _klasor()
    oku = sinav.yan_dosya_oku
    _hata(oku, _yaz_json(os.path.join(d, "1.json"), "{bozuk"), icerir="okunamadı")
    y = _yan()
    del y["KIRPMA_ALAN"]
    _hata(oku, _yaz_json(os.path.join(d, "2.json"), y), icerir="KIRPMA_ALAN")
    _hata(oku, _yaz_json(os.path.join(d, "3.json"), _yan(KAPI_ALANI="1,2;3")), icerir="KAPI_ALANI")
    _hata(oku, _yaz_json(os.path.join(d, "4.json"), _yan(YON="YAN")), icerir="YON")
    _hata(oku, _yaz_json(os.path.join(d, "5.json"), _yan(araclar=[])), icerir="en az bir araç")
    _hata(oku, _yaz_json(os.path.join(d, "6.json"),
                         _yan(araclar=[{"saniye": 5, "hareket": "CIK", "plaka": "34A1"}])),
          icerir="hareket")
    _hata(oku, _yaz_json(os.path.join(d, "7.json"),
                         _yan(araclar=[{"saniye": -1, "hareket": "CIKTI", "plaka": "34A1"}])),
          icerir="saniye")
    _hata(oku, _yaz_json(os.path.join(d, "8.json"),
                         _yan(araclar=[{"saniye": 3, "hareket": "CIKTI", "plaka": ""}])),
          icerir="plaka")
    _hata(oku, _yaz_json(os.path.join(d, "9.json"), _yan(ayarlar=[1])), icerir="ayarlar")


# ---------------------------------------------------------------- ayar

def test_ayar_birlestir_gizli_bilgi_yazilmaz():
    kurulu = {**GIZLI, "YON": "ORTAK", "KIRPMA": "0,0,10,10", "KIRPMA_HARIC": "1,1,2,2",
              "KIRPMA_ALAN": "5,5;9,5;9,9", "KAPI_ALANI": "5,5;9,5;9,9",
              "PLAKA_OKU_ESIK": "0.95", "KART_GORUNUM": "6", "KLIP": "1", "PLAKA_KIRPIK": "1",
              "TAM_KARE": "1", "CIKIS_KENARI": "sol"}
    yan = sinav.yan_dosya_oku(_yaz_json(os.path.join(_klasor(), "a.json"), _yan(
        ayarlar={"CIKIS_KENARI": "sag", "KAMERA_SECRET": "x", "PLAKA_OKU_ESIK": "0.9"})))
    a = sinav.ayar_birlestir(kurulu, yan)
    assert a["KIRPMA_ALAN"] == ALAN and a["KAPI_ALANI"] == KAPI and a["YON"] == "ORTAK"
    assert "KIRPMA" not in a and "KIRPMA_HARIC" not in a
    assert a["KART_GORUNUM"] == "6", "sahanın eşikleri kalır"
    assert a["PLAKA_OKU_ESIK"] == "0.9", "yan dosyanın ayarı üstün"
    assert a["CIKIS_KENARI"] == "sag"
    assert a["KLIP"] == "0" and a["PLAKA_KIRPIK"] == "0", "gerçek klip klasörü dolmaz"
    metin = json.dumps(a, ensure_ascii=False)
    for v in GIZLI.values():
        assert v not in metin, f"gizli bilgi geçici ayara yazıldı: {v}"
    assert "GercekSifre1" not in metin
    assert all(a[k] for k in GIZLI), "köprü boş görmesin (kopru: tanımlı olmalı)"
    # Yan dosya kenar vermezse sahanın sol kenarı başka videoya taşınmaz.
    yan2 = sinav.yan_dosya_oku(_yaz_json(os.path.join(_klasor(), "b.json"), _yan()))
    assert sinav.ayar_birlestir(kurulu, yan2)["CIKIS_KENARI"] == "yok"


# ---------------------------------------------------------------- puan

def _durumlar(araclar, gon):
    sonuclar, fazla = sinav.puanla(araclar, gon)
    return [s.durum for s in sonuclar], fazla, sonuclar


def test_puanla_durumlar():
    araclar = [_a(10, "34ABC123"), _a(60, "35EK1468"), _a(120, "06XY99"),
               _a(180, "16MB67"), _a(240, "34Z1", "GIRDI")]
    gon = [_g(15, plaka="34ABC123", hareket="CIKTI"),
           _g(66, plaka="35EK1488", hareket="CIKTI"),
           _g(125, tur="OKUNAMADI", tahmin="06XY9"),
           _g(245, plaka="34Z1")]
    d, fazla, s = _durumlar(araclar, gon)
    assert d == [sinav.YAKALANDI, sinav.YANLIS_PLAKA, sinav.KART, sinav.KACTI,
                 sinav.YAKALANDI], d
    assert s[1].gonderim["plaka"] == "35EK1488" and s[3].gonderim is None
    assert fazla == []


def test_puanla_pencere_kenarlari():
    for t, tutar in ((5.0, True), (4.9, False), (30.0, True), (30.1, False)):
        d, fazla, _ = _durumlar([_a(10, "34ABC123")], [_g(t, plaka="34ABC123")])
        assert (d == [sinav.YAKALANDI]) is tutar, (t, d)
        assert (fazla == []) is tutar, (t, fazla)


def test_puanla_ayni_plaka_iki_arac():
    d, fazla, s = _durumlar([_a(10, "34ABC123"), _a(60, "34ABC123")],
                            [_g(15, plaka="34ABC123"), _g(65, plaka="34ABC123")])
    assert d == [sinav.YAKALANDI, sinav.YAKALANDI] and fazla == []
    assert [x.gonderim["t"] for x in s] == [15, 65]


def test_puanla_yanlis_yon_ve_yonsuz():
    d, _, _ = _durumlar([_a(10, "34ABC123")], [_g(12, plaka="34ABC123", hareket="GIRDI")])
    assert d == [sinav.YANLIS_YON], d
    d, _, _ = _durumlar([_a(10, "34ABC123")], [_g(12, plaka="34ABC123")])
    assert d == [sinav.YAKALANDI], "ORTAK şeritte yön ipucu olmayabilir"


def test_puanla_dogru_plaka_karta_ustun_kart_fazla():
    kart = _g(11, tur="OKUNAMADI")
    d, fazla, _ = _durumlar([_a(10, "34ABC123")], [kart, _g(20, plaka="34ABC123")])
    assert d == [sinav.YAKALANDI], d
    assert fazla == [kart], fazla


def test_puanla_fazla_gonderim():
    yabanci = _g(300, plaka="07AA7")
    d, fazla, _ = _durumlar([_a(10, "34ABC123")], [_g(12, plaka="34ABC123"), yabanci])
    assert d == [sinav.YAKALANDI] and fazla == [yabanci]


def test_puanla_giris_penceresi_35_cikis_20():
    # 18.12 (35CLE469 +29, 35NBK01 +33, 35CKR121 +29, 35CDJ474 +33 canlı 1.4.8'de de):
    # kapıda bekleyen araç girişte geç karara bağlanır; çıkış hızlı ve sıkı kalır.
    for t, tutar in ((45.0, True), (45.1, False)):
        d, _, _ = _durumlar([_a(10, "34ABC123", "GIRDI")], [_g(t, plaka="34ABC123", hareket="GIRDI")])
        assert (d == [sinav.YAKALANDI]) is tutar, (t, d)
    d, _, _ = _durumlar([_a(10, "34ABC123")], [_g(35, plaka="34ABC123", hareket="CIKTI")])
    assert d == [sinav.KACTI], d


def test_video_kaymasi_cikislarin_ortancasi():
    # 18.12 101513: 22 çıkış −6.3…−4.3 sn (ortanca −5.4): kaydın ilk karesi
    # dosya adındaki saatten geç geldi. Girişler geç karar verir: sayılmaz.
    araclar = [_a(100, "34A1"), _a(200, "34A2"), _a(300, "34A3"), _a(400, "34A4"),
               _a(500, "34G1", "GIRDI")]
    gon = [_g(94.6, plaka="34A1", hareket="CIKTI"), _g(194.9, plaka="34A2", hareket="CIKTI"),
           _g(294.4, plaka="34A3", hareket="CIKTI"), _g(395.1, plaka="34A4", hareket="CIKTI"),
           _g(510, plaka="34G1", hareket="CIKTI"), _g(150, plaka="07ZZ1", hareket="CIKTI")]
    # 34G1: girişin yanlış yönlü gönderimi — anahtarı giriş, sayılmaz.
    k = sinav.video_kaymasi(araclar, gon)
    assert k is not None and abs(k[0] - (-5.25)) < 1e-9 and k[1] == 4, k
    assert sinav.video_kaymasi(araclar[:2] + araclar[4:], gon) is None, "2 çıkış az"
    uzak = [dict(g, t=g["t"] - 20.0) for g in gon]          # −25 sn: kayma değil, başka şey
    assert sinav.video_kaymasi(araclar, uzak) is None
    yonsuz = [_g(94.6, plaka="34A1", hareket="GIRDI"), _g(194.9, plaka="34A2", hareket="GIRDI"),
              _g(294.4, plaka="34A3", hareket="GIRDI")]
    assert sinav.video_kaymasi(araclar, yonsuz) is None, "yanlış yön sayılmaz"


def test_video_satirlari_kaymayi_uygular():
    yan = _yan(araclar=[_a(100, "34A1"), _a(200, "34A2"), _a(300, "34A3")], YON="ORTAK")
    sonuc = {"gonderimler": [_g(94.5, plaka="34A1", hareket="CIKTI"),
                             _g(194.6, plaka="34A2", hareket="CIKTI"),
                             _g(294.4, plaka="34A3", hareket="CIKTI")]}
    toplam = sinav._bos_toplam()
    satir, fazla = sinav._video_satirlari("v.ts", yan, sonuc, None, toplam)
    assert toplam["CIKTI"][sinav.YAKALANDI] == 3 and fazla == 0, (toplam, satir)
    metin = "\n".join(satir)
    assert "anahtardan -5.5 sn kayık (3 çıkış)" in metin, metin


def test_video_gunu():
    assert sinav.video_gunu("kayit-20261218-090002.ts") == "18.12"
    assert sinav.video_gunu(r"C:\x\kayit-20261205-1426.ts") == "05.12"
    assert sinav.video_gunu("10-00.mp4") is None


def test_canli_gorunumler_gunun_satirlari():
    yol = os.path.join(_klasor(), "kopru-ortak.log")
    with open(yol + ".1", "w", encoding="utf-8") as f:
        f.write("17.12 09:15:17  [i] araç girdi (iz 1, 40 görünüm) — 1 plaka gönderiliyor\n"
                "18.12 09:15:17  [i] araç girdi (iz 1573, 49 görünüm) — 1 plaka gönderiliyor\n")
    with open(yol, "w", encoding="utf-8") as f:
        f.write("18.12 10:57:40  [i] araç çıktı (iz 63, 34 görünüm) — 1 plaka gönderiliyor\n"
                "18.12 10:58:00  [i] otopark içinde hareket — sayılmadı (iz 4)\n"
                "18.12 11:00:00  [i] araç girdi (iz 7, 2 görünüm, kapıda görülmedi) — gönderim yok\n")
    assert sinav.canli_gorunumler(yol, "18.12") == [
        (9 * 3600 + 15 * 60 + 17, "GIRDI", 49), (10 * 3600 + 57 * 60 + 40, "CIKTI", 34),
        (11 * 3600, "GIRDI", 2)]
    assert sinav.canli_gorunumler(yol + ".yok", "18.12") == []


def test_gorunum_orani():
    # Sınav aynı araçta canlı köprünün gördüğü karelerin ne kadarını gördü
    # (18.12: ortanca %68) — düşükse sınavın kartları sınavın yavaşlığındandır.
    araclar, sonuclar, olaylar = [], [], []
    canli = [(9 * 3600 + 5, "CIKTI", 999)]                   # yön tutmuyor: sayılmaz
    for i, (tv, cv) in enumerate(((20, 40), (30, 40), (10, 40), (40, 40), (12, 40))):
        a = dict(_a(100 * i + 10, f"34A{i}", "GIRDI"), saat=f"09:0{i}:00")
        g = _g(100 * i + 20, plaka=a["plaka"], hareket="GIRDI")
        araclar.append(a)
        sonuclar.append(sinav.Sonuc(a, sinav.YAKALANDI, g))
        olaylar.append([g["t"], f"[i] araç girdi (iz {i}, {tv} görünüm) — 1 plaka gönderiliyor"])
        canli.append((9 * 3600 + i * 60 + 12, "GIRDI", cv))
    assert sinav.gorunum_orani(sonuclar, olaylar, canli) == (0.5, 5)
    assert sinav.gorunum_orani(sonuclar[:4], olaylar, canli) is None, "4 araç az"
    kacan = [sinav.Sonuc(s.arac, sinav.KART, s.gonderim) for s in sonuclar]
    assert sinav.gorunum_orani(kacan, olaylar, canli) is None, "yalnız yakalananlar"


def test_video_satirlari_gorunum_satiri():
    araclar = [dict(_a(100 * i + 10, f"34A{i}", "GIRDI"), saat=f"09:0{i}:00") for i in range(5)]
    gon = [_g(100 * i + 20, plaka=f"34A{i}", hareket="GIRDI") for i in range(5)]
    sonuc = {"gonderimler": gon,
             "olaylar": [[g["t"], f"[i] araç girdi (iz {i}, 17 görünüm) — 1 plaka gönderiliyor"]
                         for i, g in enumerate(gon)],
             "canli_gorunum": [(9 * 3600 + i * 60 + 12, "GIRDI", 25) for i in range(5)]}
    satir, _ = sinav._video_satirlari("v.ts", _yan(araclar=araclar, YON="ORTAK"), sonuc, None,
                                      sinav._bos_toplam())
    metin = "\n".join(satir)
    assert "Görünüm oranı: %68 — sınav, canlı köprünün aynı araçlarda gördüğü karelerden " \
        "bu kadarını gördü (5 araç)" in metin, metin
    assert "sınavın yavaşlığından" in metin, "düşük oranda uyarı"


# ---------------------------------------------------------------- köprü satırları

def test_satir_saniyesi():
    bas = time.mktime((2026, 12, 3, 10, 0, 0, 0, 0, -1)) + 0.4
    assert abs(sinav.satir_saniyesi("03.12 10:00:12  [i] araç çıktı (iz 3)", bas) - 11.6) < 1e-6
    assert sinav.satir_saniyesi("bozuk satır", bas) is None
    assert sinav.satir_saniyesi("", bas) is None


def test_nedenler_pencereden_ve_saglik_satiri_yok():
    bas = time.mktime((2026, 12, 3, 10, 0, 0, 0, 0, -1))
    satirlar = ["03.12 10:00:01  [i] çalışıyor — 25 kare, 0 gönderim",
                "03.12 10:00:04  [i] önce (iz 1)",
                "03.12 10:00:06  [i] otopark içinde hareket — sayılmadı (iz 3)",
                "03.12 10:00:07  [i] plaka teşhisi: bulunmadı — 0 kutulu kare (iz 3)",
                "03.12 10:00:20  [i] çalışıyor — 400 kare, 0 gönderim",
                "03.12 10:00:31  [i] sonra (iz 9)"]
    n = sinav.nedenler(satirlar, bas, 10.0)
    assert [x[0] for x in n] == [6.0, 7.0], n
    assert "otopark içinde hareket" in n[0][1] and "03.12" not in n[0][1], n


def test_nedenler_ilk_kareden_onceki_acilis_satirlari_yok():
    # Gerçek koşu 03.12: köprünün açılış satırları (modeller, kamera) ilk
    # kareden önce yazılır; aracın penceresine girip 12 satırı dolduruyor,
    # asıl neden (kart satırı) kesiliyordu.
    bas = time.mktime((2026, 12, 3, 10, 0, 0, 0, 0, -1)) + 0.5
    satirlar = ["03.12 10:00:00  [i] kamera bağlandı"] * 15 + [
        "03.12 10:00:04  [i] araç kapı alanında kayboldu (iz 2, 13 görünüm)"]
    n = sinav.nedenler(satirlar, bas, 3.0)
    assert [x[1] for x in n] == ["[i] araç kapı alanında kayboldu (iz 2, 13 görünüm)"], n


# ---------------------------------------------------------------- çocuk süreç

def test_cocuk_ozeti_ve_kaydi_json_yazar():
    import video
    kayit = _klasor()
    with open(os.path.join(kayit, "kopru-ortak.log"), "w", encoding="utf-8") as f:
        f.write("03.12 10:00:06  [i] araç çıktı (iz 3)\n")
    cikti = os.path.join(_klasor(), "c.json")

    def sahte_oynat(dosya, **k):
        return video.Ozet(0, [_g(6, plaka="34ABC123")], {"cikis": 1}, kayit, baslangic=123.5)
    kod = sinav.cocuk("x.mp4", cikti, oynat=sahte_oynat)
    with open(cikti, encoding="utf-8") as f:
        v = json.load(f)
    assert kod == 0 and v["kod"] == 0 and v["baslangic"] == 123.5, v
    assert v["gonderimler"][0]["plaka"] == "34ABC123"
    assert v["satirlar"] == ["03.12 10:00:06  [i] araç çıktı (iz 3)"], v["satirlar"]


def test_cocuk_model_suresini_ortamdan_alir():
    # 20.12: SINAV_MODEL_MS="147,139" → plaka / araç çağrısı dizüstünün süresi.
    import okuma
    import video
    kayit = _klasor()
    goruldu = []

    def sahte_oynat(dosya, **k):
        goruldu.append(dict(okuma.MODEL_HEDEF_SN))
        return video.Ozet(0, [], {}, kayit)
    eski = os.environ.get("SINAV_MODEL_MS")
    try:
        for deger, beklenen in (("147,139", {"plaka": 0.147, "arac": 0.139}),
                                ("abc", {"plaka": 0.0, "arac": 0.0}),
                                ("", {"plaka": 0.0, "arac": 0.0})):
            os.environ["SINAV_MODEL_MS"] = deger
            okuma.MODEL_HEDEF_SN.update(plaka=0.0, arac=0.0)
            sinav.cocuk("x.mp4", os.path.join(_klasor(), "c.json"), oynat=sahte_oynat)
            assert goruldu[-1] == beklenen, (deger, goruldu[-1])
    finally:
        okuma.MODEL_HEDEF_SN.update(plaka=0.0, arac=0.0)
        if eski is None:
            os.environ.pop("SINAV_MODEL_MS", None)
        else:
            os.environ["SINAV_MODEL_MS"] = eski


# ---------------------------------------------------------------- uçtan uca (sahte çocuk)

def test_calistir_rapor_yazar_ve_acar():
    d = _klasor()
    masa = _klasor()
    for ad in ("a.mp4", "b.mp4", "c.mp4", "not.txt"):
        with open(os.path.join(d, ad), "wb") as f:
            f.write(b"\0")
    _yaz_json(os.path.join(d, "a.json"), _yan(araclar=[
        {"saniye": 10, "hareket": "CIKTI", "plaka": "34ABC123"},
        {"saniye": 60, "hareket": "CIKTI", "plaka": "35EK1468"},
        {"saniye": 90, "hareket": "GIRDI", "plaka": "06XY99"}]))
    _yaz_json(os.path.join(d, "c.json"), _yan(KAPI_ALANI="bozuk"))
    kurulu = os.path.join(_klasor(), "kopru-ortak.json")
    _yaz_json(kurulu, {**GIZLI, "YON": "ORTAK", "KIRPMA_ALAN": ALAN, "KAPI_ALANI": KAPI})
    bas = time.mktime((2026, 12, 3, 10, 0, 0, 0, 0, -1))
    gorulen = []

    def tek(video_yolu, ayar_yolu, ara_rapor=None):
        with open(ayar_yolu, encoding="utf-8") as f:
            metin = f.read()
        gorulen.append((os.path.basename(video_yolu), metin))
        return {"kod": 0, "baslangic": bas, "sayilar": {},
                "gonderimler": [_g(15, plaka="34ABC123", hareket="CIKTI"),
                                _g(95, plaka="06XY99", hareket="GIRDI")],
                "satirlar": ["03.12 10:01:02  [i] otopark içinde hareket — sayılmadı (iz 7)"]}
    acilan = []
    satirlar = []
    kod = sinav.calistir(d, kurulu, tek=tek, masaustu=masa, ac=acilan.append,
                         yaz=satirlar.append)
    assert kod == 0, kod
    assert [g[0] for g in gorulen] == ["a.mp4"], gorulen
    for v in GIZLI.values():
        assert v not in gorulen[0][1], "gizli bilgi çocuğa giden ayarda"
    raporlar = [a for a in os.listdir(masa) if a.startswith("otopark-sinav-")]
    assert len(raporlar) == 1 and raporlar[0].endswith(".txt"), raporlar
    yol = os.path.join(masa, raporlar[0])
    assert acilan == [yol], acilan
    with open(yol, encoding="utf-8") as f:
        r = f.read()
    assert "a.mp4" in r and "YAKALANDI" in r and "KAÇTI" in r, r
    assert "otopark içinde hareket — sayılmadı (iz 7)" in r, "kaçanın köprü satırı"
    assert "b.mp4" in r and "yan dosyası yok" in r, r
    assert "c.mp4" in r and "KAPI_ALANI" in r, r
    assert "Çıkış: 1/2 yakalandı" in r and "Giriş: 1/1 yakalandı" in r, r
    assert "grafik işlemcisi" in r, "canlı köprüyle paylaşım notu"
    assert any(yol in s for s in satirlar), satirlar


def test_calistir_kayit_gununun_canli_gorunumunu_okur():
    # Sahanın kaydı "kayit-YYYYMMDD-…": canlı köprünün o günkü satırları okunur,
    # rapora görünüm oranı yazılır. Başka adlı videoda okunmaz.
    d = _klasor()
    araclar = [{"saniye": 100 * i + 10, "hareket": "GIRDI", "plaka": f"34A{i}",
                "saat": f"09:0{i}:00"} for i in range(5)]
    for ad in ("kayit-20261218-090002.ts", "baska.ts"):
        with open(os.path.join(d, ad), "wb") as f:
            f.write(b"\0")
        _yaz_json(os.path.join(d, os.path.splitext(ad)[0] + ".json"), _yan(araclar=araclar))
    canli = os.path.join(_klasor(), "kopru-ortak.log")
    with open(canli, "w", encoding="utf-8") as f:
        for i in range(5):
            f.write(f"18.12 09:0{i}:12  [i] araç girdi (iz {i}, 20 görünüm) — 1 plaka gönderiliyor\n")
    kurulu = os.path.join(_klasor(), "kopru-ortak.json")
    _yaz_json(kurulu, {"YON": "ORTAK"})
    gon = [_g(100 * i + 20, plaka=f"34A{i}", hareket="GIRDI") for i in range(5)]

    def tek(video_yolu, ayar_yolu, ara_rapor=None):
        return {"kod": 0, "gonderimler": gon,
                "olaylar": [[g["t"], f"[i] araç girdi (iz {i}, 19 görünüm) — 1 plaka gönderiliyor"]
                            for i, g in enumerate(gon)]}
    masa = _klasor()
    kod = sinav.calistir(d, kurulu, tek=tek, masaustu=masa, ac=lambda p: None,
                         yaz=lambda s: None, canli_yol=canli)
    assert kod == 0
    with open(os.path.join(masa, os.listdir(masa)[0]), encoding="utf-8-sig") as f:
        r = f.read()
    assert r.count("Görünüm oranı:") == 1, r
    assert "Görünüm oranı: %95 " in r and "(5 araç)" in r and "yavaşlığından" not in r, r
    assert "girişte 35 sn" in r, "başlıkta giriş penceresi"


def test_calistir_ts_kaydini_da_sinar():
    # 06.12 sahada: kayıtlar .ts (MPEG-TS); sınav "klasörde video yok" diyordu.
    d = _klasor()
    with open(os.path.join(d, "kayit.ts"), "wb") as f:
        f.write(b"\0")
    _yaz_json(os.path.join(d, "kayit.json"), _yan())
    kurulu = os.path.join(_klasor(), "kopru-ortak.json")
    _yaz_json(kurulu, {"YON": "ORTAK"})
    gorulen = []

    def tek(video_yolu, ayar_yolu, ara_rapor=None):
        gorulen.append(os.path.basename(video_yolu))
        return {"kod": 0, "baslangic": None, "sayilar": {}, "gonderimler": [], "satirlar": []}
    kod = sinav.calistir(d, kurulu, tek=tek, masaustu=_klasor(), ac=lambda p: None,
                         yaz=lambda s: None)
    assert kod == 0 and gorulen == ["kayit.ts"], (kod, gorulen)


def test_calistir_canli_notu_okunmadi_ve_olaylar():
    d = _klasor()
    masa = _klasor()
    with open(os.path.join(d, "a.mp4"), "wb") as f:
        f.write(b"\0")
    _yaz_json(os.path.join(d, "a.json"), _yan(araclar=[
        {"saniye": 10, "hareket": "CIKTI", "plaka": "34ABC123"},
        {"saniye": 40, "hareket": "CIKTI", "plaka": "35EK1468"},
        {"saniye": 60, "hareket": "CIKTI", "plaka": "06XY99"}]))
    kurulu = os.path.join(_klasor(), "kopru-ortak.json")
    _yaz_json(kurulu, {"YON": "ORTAK"})

    def tek(video_yolu, ayar_yolu, ara_rapor=None):
        return {"kod": 0, "gonderimler": [_g(15, plaka="34ABC123")],
                "olaylar": [[42.0, "[i] araç kapı alanında kayboldu (iz 4)"]],
                "okunan_son": 50.0,
                "canli": {"izlendi": True, "normal": 40.0, "esik": 60.0, "yeniden_sn": 300.0,
                          "duruslar": [{"duvar": T0, "ms": 90.0, "nokta": 280.0,
                                        "kesilen": 580.0}]}}
    kod = sinav.calistir(d, kurulu, tek=tek, masaustu=masa, ac=lambda y: None,
                         yaz=lambda s: None)
    assert kod == 0
    with open(os.path.join(masa, os.listdir(masa)[0]), encoding="utf-8") as f:
        r = f.read()
    assert "araç kapı alanında kayboldu (iz 4)" in r, "kaçanın satırı olaylardan"
    assert "06XY99" in r and "OKUNMADI" in r, r
    assert "Çıkış: 1/2 yakalandı" in r, "okunmayan araç toplama girmez: " + r
    assert "normal araç 40 ms" in r and "eşik 60 ms" in r and "1 kez durdu" in r, r
    assert "5 dk yeniden okundu" in r and "04:40.0" in r, r
    # Kayıt izlenmediyse rapor söyler.
    masa2 = _klasor()
    sinav.calistir(d, kurulu, tek=lambda v, a, r=None: {"kod": 0, "gonderimler": [],
                                                 "canli": {"izlendi": False}},
                   masaustu=masa2, ac=lambda y: None, yaz=lambda s: None)
    with open(os.path.join(masa2, os.listdir(masa2)[0]), encoding="utf-8") as f:
        assert "izlenmedi" in f.read()


def test_calistir_ara_rapor_yazar_ve_sonda_acar():
    # Sahibin isteği (07.12): elektrik giderse de görülsün — rapor okudukça
    # Masaüstüne yazılır ("DEVAM EDİYOR"), sonda aynı dosya son haliyle açılır.
    d = _klasor()
    masa = _klasor()
    with open(os.path.join(d, "a.mp4"), "wb") as f:
        f.write(b"\0")
    _yaz_json(os.path.join(d, "a.json"), _yan(araclar=[
        {"saniye": 10, "hareket": "CIKTI", "plaka": "34ABC123"},
        {"saniye": 60, "hareket": "CIKTI", "plaka": "06XY99"}]))
    kurulu = os.path.join(_klasor(), "kopru-ortak.json")
    _yaz_json(kurulu, {"YON": "ORTAK"})
    acilan = []
    ara_gorulen = []

    def tek(video_yolu, ayar_yolu, ara_rapor=None):
        ara_rapor({"kod": 0, "gonderimler": [_g(15, plaka="34ABC123")], "olaylar": [],
                   "okunan_son": 50.0, "canli": {"izlendi": False}})
        raporlar = os.listdir(masa)
        with open(os.path.join(masa, raporlar[0]), encoding="utf-8") as f:
            ara_gorulen.append((raporlar, f.read(), list(acilan)))
        return {"kod": 0, "gonderimler": [_g(15, plaka="34ABC123"), _g(65, plaka="06XY99")],
                "olaylar": [], "okunan_son": None, "canli": {"izlendi": False}}
    kod = sinav.calistir(d, kurulu, tek=tek, masaustu=masa, ac=acilan.append, yaz=lambda s: None)
    assert kod == 0
    (raporlar, r, acik), = ara_gorulen
    assert len(raporlar) == 1 and acik == [], (raporlar, acik)
    assert r.splitlines()[0].lstrip("\ufeff").startswith("DEVAM EDİYOR — a.mp4: okunan 00:00–00:50"), r
    assert "34ABC123" in r and "OKUNMADI" in r, r
    assert os.listdir(masa) == raporlar and acilan == [os.path.join(masa, raporlar[0])], acilan
    with open(acilan[0], encoding="utf-8") as f:
        son = f.read()
    assert "DEVAM EDİYOR" not in son and "Çıkış: 2/2 yakalandı" in son, son


def test_calistir_bos_klasor():
    masa = _klasor()
    satirlar = []
    kod = sinav.calistir(_klasor(), "yok.json", tek=lambda *a: {}, masaustu=masa,
                         ac=lambda y: None, yaz=satirlar.append)
    assert kod == 2 and os.listdir(masa) == [], (kod, os.listdir(masa))
    assert any("video yok" in s for s in satirlar), satirlar


def test_alan_resmi():
    d = _klasor()
    yol = os.path.join(d, "v.avi")
    w = cv2.VideoWriter(yol, cv2.CAP_OPENCV_MJPEG, cv2.VideoWriter_fourcc(*"MJPG"), 10,
                        (320, 240))
    for _ in range(30):
        w.write(np.full((240, 320, 3), 60, np.uint8))
    w.release()
    yan = sinav.yan_dosya_oku(_yaz_json(os.path.join(d, "v.json"), _yan(araclar=[
        {"saniye": 1, "hareket": "CIKTI", "plaka": "34ABC123"}])))
    hedef = sinav.alan_resmi(yol, yan)
    assert hedef == os.path.join(d, "v-alanlar.jpg"), hedef
    img = cv2.imread(hedef)
    b, g, r = (int(c) for c in img[160, 160])            # kapı çizgisi: sarı
    assert r > 180 and g > 180 and b < 120, (b, g, r)
    assert sinav.alan_resmi(os.path.join(d, "yok.avi"), yan) is None


# ---------------------------------------------------------------- canlı köprüye yol ver
# Sahibin kararı 06.12: sınav sahadaki dizüstünün TEK grafik işlemcisini canlı
# köprüyle paylaşır; öncelik canlı köprünün. Canlı köprünün 5 dakikalık
# "çalışıyor" satırındaki araç bulucu süresi normalin 1.5 katını aşarsa sınav
# durur, canlı köprü normale dönünce o kısmı yeniden okur.

T0 = time.mktime((2026, 12, 6, 2, 0, 0, 0, 0, -1))


def _calisiyor(ts: float, ms: float, model: int = 120) -> str:
    damga = time.strftime("%d.%m %H:%M:%S", time.localtime(ts))
    return (f"{damga}  [i] çalışıyor — 900 kare, 2 gönderim · GPU · YOLO11s · "
            f"plaka 35 ms, araç {ms:.0f} ms · {model} model karesi")


def test_canli_olcum():
    o = sinav.canli_olcum(_calisiyor(T0, 40, 120), 2026)
    assert o == (T0, 40.0, 120), o
    assert sinav.canli_olcum(_calisiyor(T0, 41, 0), 2026) == (T0, 41.0, 0)
    eksik = "06.12 02:00:00  [i] çalışıyor — 900 kare, 2 gönderim · GPU · YOLO11s"
    assert sinav.canli_olcum(eksik, 2026) is None, "araç süresi yoksa ölçüm yok"
    assert sinav.canli_olcum("06.12 02:00:00  [i] araç çıktı (iz 3)", 2026) is None
    assert sinav.canli_olcum("bozuk", 2026) is None
    # Model karesi sayısı yazılmamışsa (izleme kapalı) sayı bilinmez.
    yok = "06.12 02:00:00  [i] çalışıyor — 900 kare, 2 gönderim · GPU · plaka 35 ms, araç 40 ms"
    assert sinav.canli_olcum(yok, 2026) == (T0, 40.0, None)


def test_canli_kayit_oku_dondurulmus_dosyalar_ve_yok():
    d = _klasor()
    yol = os.path.join(d, "kopru-ortak.log")
    with open(yol + ".1", "w", encoding="utf-8") as f:
        f.write(_calisiyor(T0 - 600, 40) + "\n03.12 01:00:00  [i] başka satır\n")
    with open(yol, "w", encoding="utf-8") as f:
        f.write(_calisiyor(T0 - 300, 41) + "\n" + _calisiyor(T0, 42) + "\n")
    o = sinav.canli_kayit_oku(yol, simdi=T0 + 10)
    assert [x[1] for x in o] == [40.0, 41.0, 42.0], o
    assert sinav.canli_kayit_oku(os.path.join(d, "yok.log"), simdi=T0) is None, \
        "canlı kayıt yoksa izlenecek köprü yok"
    import gunluk
    assert sinav.canli_kayit_yolu(r"C:\ProgramData\Otopark\kopru-ortak.json") == \
        gunluk.kayit_yolu("ortak"), "kurulu şeridin kendi kaydı"


def test_normal_hiz_medyan_son_24_saat_bostakiler_haric():
    olc = [(T0 - 90000, 10.0, 100),                    # 24 saatten eski
           (T0 - 3600, 40.0, 100), (T0 - 3000, 44.0, 80), (T0 - 2400, 38.0, 5),
           (T0 - 1800, 200.0, 0),                       # boşta: eski değer, sayılmaz
           (T0 - 1200, 42.0, None)]                     # sayı bilinmiyor: sayılır
    assert sinav.normal_hiz(olc, T0) == 41.0, sinav.normal_hiz(olc, T0)
    assert sinav.normal_hiz(olc[:3], T0) is None, "en az 3 ölçüm"
    assert sinav.normal_hiz([], T0) is None


def test_yavas_mi():
    assert sinav.yavas_mi((T0, 61.0, 10), 60.0)
    assert not sinav.yavas_mi((T0, 60.0, 10), 60.0), "eşiğin kendisi yavaş değil"
    assert not sinav.yavas_mi((T0, 300.0, 0), 60.0), "boştaki köprünün süresi eskidir"
    assert sinav.yavas_mi((T0, 61.0, None), 60.0)


def test_gece_mi():
    # Sahibin kararı (07.12): sınav gece önceliklidir — gece 22:00–07:00.
    def g(h, m=0, s=0):
        return sinav.gece_mi(time.mktime((2026, 12, 6, h, m, s, 0, 0, -1)))
    assert not g(21, 59, 59) and g(22) and g(0) and g(6, 59, 59), "gece 22:00–07:00"
    assert not g(7) and not g(12), "gündüz"


class _Saat:
    def __init__(self, t: float = T0):
        self.t = t
        self.beklemeler: list[float] = []

    def simdi(self) -> float:
        return self.t

    def bekle(self, sn: float) -> None:
        self.beklemeler.append(sn)
        self.t += sn


class _SahteCocuk:
    """Gerçek saate göre oynar: gönderimin t'si çocuğun ilk karesinden saniye."""

    def __init__(self, saat, bas, yukleme, sure, gonderimler, satirlar=()):
        self.saat, self.bas = saat, bas
        self.baslangic = saat.t + yukleme
        self.bitis = self.baslangic + sure
        self.gon, self.satirlar = list(gonderimler), list(satirlar)
        self.durdu: float | None = None

    def bitti(self) -> bool:
        return self.durdu is not None or self.saat.t >= self.bitis

    def durdur(self) -> None:
        self.durdu = self.saat.t

    def sonuc(self) -> dict:
        if not self.bitti():
            # Oynarken: gerçek çocuğun ara dosyası gibi — en son 60 sn önce yazıldı.
            son = self.saat.t - 60
            return {"kod": None, "baslangic": self.baslangic, "sayilar": {}, "klasor": "k",
                    "gonderimler": [g for g in self.gon if self.baslangic + g["t"] <= son],
                    "satirlar": self.satirlar, "ara": True, "yazildi": son}
        son = self.durdu if self.durdu is not None else self.bitis
        return {"kod": 0, "baslangic": self.baslangic, "sayilar": {}, "klasor": "k",
                "gonderimler": [g for g in self.gon if self.baslangic + g["t"] <= son],
                "satirlar": self.satirlar}


def _baslatici(saat, planlar):
    baslatilan = []

    def baslat(video_yolu, ayar_yolu, bas_sn):
        baslatilan.append((bas_sn, saat.t))
        p = planlar.pop(0)
        return _SahteCocuk(saat, bas_sn, p.get("yukleme", 20), p["sure"], p.get("gon", ()),
                           p.get("satirlar", ()))
    return baslat, baslatilan


def _normal(n=5, ms=40.0):
    return [(T0 - 3600 * (k + 1), ms, 100) for k in range(n)]


def test_bolumlu_kesintisiz():
    saat = _Saat()
    canli = _normal() + [(T0 + 300, 41.0, 50), (T0 + 600, 43.0, 50)]
    baslat, baslatilan = _baslatici(saat, [{"sure": 700, "gon": [_g(15, plaka="34ABC123")]}])
    s = sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: [o for o in canli if o[0] <= saat.t],
                      baslat=baslat, simdi=saat.simdi, bekle=saat.bekle)
    assert s["kod"] == 0 and baslatilan == [(0.0, T0)], (s, baslatilan)
    assert [g["t"] for g in s["gonderimler"]] == [15.0], s["gonderimler"]
    assert s["okunan_son"] is None and s["canli"]["duruslar"] == [], s["canli"]
    assert s["canli"]["normal"] == 40.0 and s["canli"]["esik"] == 60.0, s["canli"]
    assert all(b == sinav.CANLI_BAK_SN for b in saat.beklemeler), "30 sn'de bir bakar"


def test_bolumlu_yavaslayinca_durur_ve_yeniden_okur():
    saat = _Saat()
    canli = _normal() + [(T0 + 300, 42.0, 50), (T0 + 600, 90.0, 50),     # yavaş → dur
                         (T0 + 900, 95.0, 50),                              # hâlâ yavaş
                         (T0 + 1200, 41.0, 50), (T0 + 1500, 40.0, 50)]
    baslat, baslatilan = _baslatici(saat, [
        {"sure": 5000, "gon": [_g(80, plaka="A1"), _g(259, plaka="A2"), _g(275, plaka="A3"),
                               _g(400, plaka="A4")],
         "satirlar": [time.strftime("%d.%m %H:%M:%S", time.localtime(T0 + 20 + 100))
                      + "  [i] önce (iz 1)",
                      time.strftime("%d.%m %H:%M:%S", time.localtime(T0 + 20 + 300))
                      + "  [i] kesilen (iz 2)"]},
        {"sure": 1000, "gon": [_g(30, plaka="B1"), _g(62, plaka="B2"), _g(500, plaka="B3")]}])
    s = sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: [o for o in canli if o[0] <= saat.t],
                      baslat=baslat, simdi=saat.simdi, bekle=saat.bekle)
    # Son iyi satır T0+300 = çocuğun 280. saniyesi; 60 sn ısınmayla 220'den
    # yeniden, ama ancak canlı köprü normale dönünce (T0+1200).
    assert baslatilan == [(0.0, T0), (220.0, T0 + 1200)], baslatilan
    assert [(g["t"], g["plaka"]) for g in s["gonderimler"]] == [
        (80.0, "A1"), (259.0, "A2"), (275.0, "A3"), (282.0, "B2"), (720.0, "B3")], s["gonderimler"]
    assert [m for _t, m in s["olaylar"]] == ["[i] önce (iz 1)"], s["olaylar"]
    assert s["okunan_son"] is None, "video sonuna kadar okundu"
    d = s["canli"]["duruslar"]
    assert len(d) == 1 and d[0]["ms"] == 90.0 and d[0]["nokta"] == 280.0, d
    assert d[0]["kesilen"] == 580.0 and s["canli"]["yeniden_sn"] == 300.0, d


def test_bolumlu_gece_2_kat_gunduz_1_5_kat():
    # Sahibin kararı (07.12): sınav gündüz de okur, ama gece kendine öncelik
    # verir — gece canlı köprü normalin 2 katını, gündüz 1.5 katını aşınca durur.
    # Normal 40 ms: gece eşiği 80, gündüz 60; 70 ms'lik satır yalnızca gündüz durdurur.
    for saat_bas, durur in ((time.mktime((2026, 12, 6, 2, 0, 0, 0, 0, -1)), False),
                            (time.mktime((2026, 12, 6, 12, 0, 0, 0, 0, -1)), True)):
        saat = _Saat(saat_bas)
        canli = [(saat_bas - 3600 * (k + 1), 40.0, 100) for k in range(5)] + [
            (saat_bas + 300, 70.0, 50), (saat_bas + 600, 40.0, 50)]
        baslat, _ = _baslatici(saat, [{"sure": 700}, {"sure": 700}])
        s = sinav.bolumlu("v.mp4", "a.json",
                          canli_oku=lambda: [o for o in canli if o[0] <= saat.t],
                          baslat=baslat, simdi=saat.simdi, bekle=saat.bekle)
        assert bool(s["canli"]["duruslar"]) is durur, (time.ctime(saat_bas), s["canli"])
        assert s["canli"]["esik"] == 60.0 and s["canli"]["esik_gece"] == 80.0, s["canli"]


def test_bolumlu_ilerlemeden_ust_uste_durunca_bekler_ve_sinirda_biter():
    saat = _Saat()
    canli = _normal() + [(T0 + 300 * k, 90.0 if k % 2 else 40.0, 50) for k in range(1, 40)]
    baslat, baslatilan = _baslatici(saat, [{"sure": 99999} for _ in range(10)])
    s = sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: [o for o in canli if o[0] <= saat.t],
                      baslat=baslat, simdi=saat.simdi, bekle=saat.bekle, en_cok_sn=3000)
    assert [b for b, _ in baslatilan] == [0.0, 0.0, 0.0], baslatilan
    assert sinav.ARDISIK_BEKLE_SN in saat.beklemeler, "3 kez ilerlemeden durdu: 30 dk bekler"
    assert s["kod"] == 0 and s["okunan_son"] == 0.0, s
    assert saat.t - T0 <= 3000 + sinav.ARDISIK_BEKLE_SN + sinav.CANLI_BAK_SN, saat.t - T0


def test_bolumlu_sure_sinirinda_okunani_verir():
    saat = _Saat()
    canli = _normal()
    baslat, _ = _baslatici(saat, [{"sure": 99999, "gon": [_g(100, plaka="A1"),
                                                          _g(900, plaka="A2"),
                                                          _g(1200, plaka="A3")]}])
    s = sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: canli, baslat=baslat,
                      simdi=saat.simdi, bekle=saat.bekle, en_cok_sn=1000)
    assert s["kod"] == 0 and [g["plaka"] for g in s["gonderimler"]] == ["A1", "A2"], s
    assert 980.0 <= s["okunan_son"] <= 1000.0, s["okunan_son"]


# Sahibin isteği (07.12): "elektrik giderse kaldığı yerden devam etsin" — yer
# ve okunanlar <video>.ilerleme.json'da; her parçadan sonra ve 5 dakikada bir
# yazılır, açılışta okunur. 14-26 gecesi bellekte tutulduğu için kayboldu.

def _kesen_bekle(saat, sinir):
    def bekle(sn):
        saat.bekle(sn)
        if saat.t > sinir:
            raise KeyboardInterrupt("elektrik gitti")
    return bekle


def _oku_json(yol):
    with open(yol, encoding="utf-8") as f:
        return json.load(f)


def test_bolumlu_kesintiden_sonra_kaldigi_yerden():
    p = os.path.join(_klasor(), "v.ilerleme.json")
    saat = _Saat()
    canli = _normal() + [(T0 + 300, 40.0, 50), (T0 + 600, 40.0, 50)]
    baslat, _ = _baslatici(saat, [{"sure": 5000, "gon": [_g(t, plaka=f"A{t}")
                                                          for t in (100, 400, 510, 600)]}])
    try:
        sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: [o for o in canli if o[0] <= saat.t],
                      baslat=baslat, simdi=saat.simdi, bekle=_kesen_bekle(saat, T0 + 800),
                      ilerleme=p)
        raise AssertionError("kesilmedi")
    except KeyboardInterrupt:
        pass
    d = _oku_json(p)
    assert d["tut_bas"] == 520.0 and [g["t"] for g in d["gonderimler"]] == [100, 400, 510], d
    baslat2, baslatilan = _baslatici(saat, [{"sure": 300, "gon": [_g(50, plaka="A510"),
                                                                    _g(110, plaka="B570"),
                                                                    _g(240, plaka="B700")]}])
    s = sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: [o for o in canli if o[0] <= saat.t],
                      baslat=baslat2, simdi=saat.simdi, bekle=saat.bekle, ilerleme=p)
    assert baslatilan[0][0] == 460.0, baslatilan
    assert [g["t"] for g in s["gonderimler"]] == [100, 400, 510, 570, 700], s["gonderimler"]


def test_bolumlu_ara_kayit_yazilandan_ileri_gitmez():
    p = os.path.join(_klasor(), "v.ilerleme.json")
    saat = _Saat()
    baslat, _ = _baslatici(saat, [{"sure": 5000, "gon": [_g(510, plaka="A1"),
                                                          _g(530, plaka="A2")]}])
    try:
        sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: None, baslat=baslat,
                      simdi=saat.simdi, bekle=_kesen_bekle(saat, T0 + 700), ilerleme=p)
        raise AssertionError("kesilmedi")
    except KeyboardInterrupt:
        pass
    d = _oku_json(p)
    assert d["tut_bas"] == 520.0 and [g["plaka"] for g in d["gonderimler"]] == ["A1"], d


def test_bolumlu_bitince_ilerleme_bitti_adiyla_saklanir():
    k = _klasor()
    p = os.path.join(k, "v.ilerleme.json")
    saat = _Saat()
    baslat, _ = _baslatici(saat, [{"sure": 400, "gon": [_g(10, plaka="A1"), _g(350, plaka="A2")]}])
    s = sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: None, baslat=baslat,
                      simdi=saat.simdi, bekle=saat.bekle, ilerleme=p)
    assert s["kod"] == 0 and not os.path.exists(p), os.listdir(k)
    bitti = [a for a in os.listdir(k) if a.startswith("v.ilerleme-bitti-") and a.endswith(".json")]
    assert len(bitti) == 1, os.listdir(k)
    d = _oku_json(os.path.join(k, bitti[0]))
    assert d.get("bitti") is True and [g["plaka"] for g in d["gonderimler"]] == ["A1", "A2"], d


def test_bolumlu_ilerleme_yazilamazsa_sinav_surer():
    # Disk dolu / klasör yok: ilerleme yazılamaz ama sınav bitmeli, rapor da yazılmalı.
    p = os.path.join(_klasor(), "yok", "v.ilerleme.json")
    saat = _Saat()
    baslat, _ = _baslatici(saat, [{"sure": 700, "gon": [_g(100, plaka="A1"),
                                                         _g(650, plaka="A2")]}])
    gelen = []
    s = sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: None, baslat=baslat,
                      simdi=saat.simdi, bekle=saat.bekle, ilerleme=p,
                      ara_rapor=lambda s: gelen.append(s["okunan_son"]))
    assert s["kod"] == 0 and [g["plaka"] for g in s["gonderimler"]] == ["A1", "A2"], s
    assert gelen, "ilerleme yazılamasa da ara rapor yazılır"


def test_ilerleme_baska_videonunsa_bastan():
    k = _klasor()
    p = _yaz_json(os.path.join(k, "v.ilerleme.json"),
                  {"surum": 1, "video": "baska.mp4", "boyut": None, "tut_bas": 900.0,
                   "gonderimler": [], "olaylar": [], "duruslar": [], "yeniden_sn": 0.0})
    assert sinav.ilerleme_oku(p, "v.mp4") is None
    assert not os.path.exists(p) and any(".eski-" in a for a in os.listdir(k)), os.listdir(k)
    _yaz_json(p, {"surum": 1, "video": "baska.mp4", "boyut": None, "tut_bas": 900.0,
                  "gonderimler": [], "olaylar": [], "duruslar": [], "yeniden_sn": 0.0})
    saat = _Saat()
    baslat, baslatilan = _baslatici(saat, [{"sure": 100}])
    sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: None, baslat=baslat,
                  simdi=saat.simdi, bekle=saat.bekle, ilerleme=p)
    assert baslatilan[0][0] == 0.0, baslatilan


def test_ilerleme_bozuksa_kenara_alinir():
    k = _klasor()
    p = _yaz_json(os.path.join(k, "v.ilerleme.json"), '{"tut_bas": 5')
    assert sinav.ilerleme_oku(p, "v.mp4") is None
    assert not os.path.exists(p) and any(".bozuk-" in a for a in os.listdir(k)), os.listdir(k)


def test_bolumlu_ara_rapor_her_kayitta():
    saat = _Saat()
    baslat, _ = _baslatici(saat, [{"sure": 700, "gon": [_g(100, plaka="A1")]}])
    gelen = []
    sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: None, baslat=baslat,
                  simdi=saat.simdi, bekle=saat.bekle,
                  ilerleme=os.path.join(_klasor(), "v.ilerleme.json"),
                  ara_rapor=lambda s: gelen.append((s["okunan_son"],
                                                    [g["plaka"] for g in s["gonderimler"]])))
    assert gelen == [(220.0, ["A1"]), (520.0, ["A1"])], gelen


def test_bolumlu_canli_susarsa_ara_kayit_ilerler():
    # Sahibin sorusu (07.12): kamera yokken canlı köprü satır yazmaz; ara kayıt
    # yine de ilerlemeli (10 dk önceye kadar), yoksa elektrik gidince sınav baştan.
    p = os.path.join(_klasor(), "v.ilerleme.json")
    saat = _Saat()
    baslat, _ = _baslatici(saat, [{"sure": 5000, "gon": [_g(100, plaka="A1"),
                                                          _g(950, plaka="A2")]}])
    try:
        sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: _normal(), baslat=baslat,
                      simdi=saat.simdi, bekle=_kesen_bekle(saat, T0 + 1500), ilerleme=p)
        raise AssertionError("kesilmedi")
    except KeyboardInterrupt:
        pass
    d = _oku_json(p)
    assert d["tut_bas"] == 880.0 and [g["plaka"] for g in d["gonderimler"]] == ["A1"], d


def test_bolumlu_canli_24_saatten_uzun_sustuysa_son_bilinen_hiz():
    # Kamera bir günden uzun yok: son 24 saatte satır yok; son bilinen hızla başlar.
    saat = _Saat()
    eski = [(T0 - 2 * 86400 - 3600 * k, 40.0, 100) for k in range(5)] \
        + [(T0 - 3600, 500.0, 0)]                     # boştaki satır: ölçüm değil
    baslat, baslatilan = _baslatici(saat, [{"sure": 100, "gon": [_g(15, plaka="A1")]}])
    s = sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: eski, baslat=baslat,
                      simdi=saat.simdi, bekle=saat.bekle)
    assert s["kod"] == 0 and baslatilan, s
    assert s["canli"]["normal"] == 40.0 and s["canli"]["esik"] == 60.0, s["canli"]


def test_bolumlu_canli_hiz_bilinmiyorsa_baslamaz():
    saat = _Saat()
    baslat, baslatilan = _baslatici(saat, [{"sure": 10}])
    s = sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: _normal(2), baslat=baslat,
                      simdi=saat.simdi, bekle=saat.bekle)
    assert s["kod"] == 1 and "canlı köprü hızı bilinmiyor" in s["hata"], s
    assert baslatilan == [], "canlı köprü korunmadan sınav başlamaz"


def test_bolumlu_canli_kayit_yoksa_izlemeden_oynar():
    saat = _Saat()
    baslat, baslatilan = _baslatici(saat, [{"sure": 100, "gon": [_g(15, plaka="A1")]}])
    s = sinav.bolumlu("v.mp4", "a.json", canli_oku=lambda: None, baslat=baslat,
                      simdi=saat.simdi, bekle=saat.bekle)
    assert s["kod"] == 0 and s["canli"]["izlendi"] is False, s
    assert [g["plaka"] for g in s["gonderimler"]] == ["A1"] and len(baslatilan) == 1


def test_cocuk_dusuk_oncelikte_ve_baslangic_noktasiyla_baslar():
    d = _klasor()
    ayar = os.path.join(d, "kopru-sinav.json")
    cagri = {}

    class _P:
        def __init__(self, komut, **kw):
            cagri["komut"], cagri["kw"] = komut, kw
            self.beklendi = False

        def poll(self):
            return None

        def wait(self, timeout=None):
            self.beklendi = True
            return 0

        def kill(self):
            pass
    c = sinav._Cocuk("v.mp4", ayar, 220.0, popen=_P)
    ortam = cagri["kw"]["env"]
    assert float(ortam["SINAV_BAS_SN"]) == 220.0, ortam.get("SINAV_BAS_SN")
    assert os.path.dirname(ortam["SINAV_DUR"]) == d and os.path.dirname(ortam["SINAV_CIKTI"]) == d
    assert "--sinav-video" in cagri["komut"]
    if os.name == "nt":
        assert cagri["kw"].get("creationflags") == subprocess.BELOW_NORMAL_PRIORITY_CLASS, \
            "canlı köprü işlemcide de önce gelir"
    # 06.12 sahada: paketli çocuk bitince "Enter'a basın" bekliyor, rapor yazılmıyordu.
    assert cagri["kw"].get("stdin") == subprocess.DEVNULL, "çocuk klavyeyi beklememeli"
    assert not c.bitti()
    c.durdur()
    assert os.path.exists(ortam["SINAV_DUR"]) and c.p.beklendi
    assert c.sonuc()["kod"] == 1, "çocuk sonuç yazmadıysa hata"


def test_cocuk_baslangic_ve_dur_dosyasini_oynata_verir():
    import video
    cikti = os.path.join(_klasor(), "c.json")
    gelen = {}

    def sahte_oynat(dosya, **k):
        gelen.update(k)
        return video.Ozet(0, [], {}, "", baslangic=1.0)
    eski = {k: os.environ.get(k) for k in ("SINAV_BAS_SN", "SINAV_DUR")}
    os.environ["SINAV_BAS_SN"], os.environ["SINAV_DUR"] = "220.0", r"C:\x\dur-1"
    try:
        sinav.cocuk("x.mp4", cikti, oynat=sahte_oynat)
    finally:
        for k, v in eski.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
    assert gelen.get("bas_sn") == 220.0 and gelen.get("dur_dosyasi") == r"C:\x\dur-1", gelen
    assert callable(gelen.get("ara_yaz")), "çocuk ara sonucu yazdırır"


def test_cocuk_ara_sonucu_dakikada_bir_yazar():
    # Sahibin isteği (07.12): elektrik giderse okunan kaybolmasın — çocuk
    # gönderimleri yalnız sonda değil, oynarken de (dakikada bir) yazar.
    import video
    kayit = _klasor()
    _yaz_json(os.path.join(kayit, "kopru-ortak.log"), "03.12 10:00:06  [i] araç çıktı (iz 3)\n")
    cikti = os.path.join(_klasor(), "c.json")
    gorulen = {}

    def sahte_oynat(dosya, **k):
        k["ara_yaz"]([_g(6, plaka="34ABC123")], 123.5, kayit)
        with open(cikti, encoding="utf-8") as f:
            gorulen.update(json.load(f))
        return video.Ozet(0, [_g(6, plaka="34ABC123")], {}, kayit, baslangic=123.5)
    sinav.cocuk("x.mp4", cikti, oynat=sahte_oynat)
    assert gorulen["ara"] is True and gorulen["baslangic"] == 123.5 and gorulen["yazildi"] > 0
    assert gorulen["gonderimler"][0]["plaka"] == "34ABC123", gorulen
    assert gorulen["satirlar"] == ["03.12 10:00:06  [i] araç çıktı (iz 3)"], gorulen
    with open(cikti, encoding="utf-8") as f:
        assert "ara" not in json.load(f), "son yazım ara değil"


def test_satir_olaylari_kaydirir():
    bas = time.mktime((2026, 12, 3, 10, 0, 0, 0, 0, -1))
    satirlar = ["03.12 09:59:59  [i] açılış", "03.12 10:00:05  [i] çalışıyor — 25 kare",
                "03.12 10:00:07  [i] araç çıktı (iz 3)"]
    assert sinav.satir_olaylari(satirlar, bas, kaydir=220.0) == [(227.0, "[i] araç çıktı (iz 3)")]


def _renkli_video(yol: str, n: int = 50, fps: float = 10.0) -> None:
    w = cv2.VideoWriter(yol, cv2.CAP_OPENCV_MJPEG, cv2.VideoWriter_fourcc(*"MJPG"), fps,
                        (64, 48))
    for i in range(n):
        w.write(np.full((48, 64, 3), i * 4, np.uint8))
    w.release()


def test_dosya_kamera_baslangictan_oynar_ve_dur_dosyasinda_biter():
    import threading
    import video
    d = _klasor()
    yol = os.path.join(d, "r.avi")
    _renkli_video(yol)
    bitti, saat = threading.Event(), {"t0": None, "sure": None}
    dur = os.path.join(d, "dur-1")
    k = video.DosyaKamera(yol, 0.3, bitti, saat, cv2.VideoCapture, bas_sn=2.0, dur_dosyasi=dur)
    ok, kare = k.read()
    assert ok and abs(int(kare[0, 0, 0]) - 80) <= 8, int(kare[0, 0, 0])   # 20. kare
    k.read()
    with open(dur, "w"):
        pass
    bas = time.monotonic()
    while not bitti.is_set() and time.monotonic() - bas < 5.0:
        k.read()
    assert bitti.is_set(), "dur dosyası video sonu gibi"
    assert saat["sure"] is not None and saat["sure"] < 1.0, saat


if __name__ == "__main__":
    import kalinti
    kok = kalinti.klasor("otopark-test-sinav-")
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
