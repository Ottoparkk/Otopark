# -*- coding: utf-8 -*-
"""
Kameranın gündüz / gece saatleri güneşten (1.4.11) — kamera_saat.py testleri.

    python test_kamera_saat.py

Burada bir hata ya sabah / akşam plakasız kart yağmuru (saat yanlış) ya da
sahibin elle kurduğu görüntü ayarının bozulması (yanlış satır yazıldı) ya da
kilitlenen kamera hesabı demektir. Kamera gerçek bir HTTP sunucusuyla taklit
edilir; cevap metni sahadaki kameranın 27.12.2026 cevabıdır.
"""
from __future__ import annotations

import hashlib
import http.server
import os
import re
import sys
import threading
import urllib.parse
from datetime import date, datetime, timedelta

for _a in (sys.stdout, sys.stderr):
    if hasattr(_a, "reconfigure"):
        _a.reconfigure(encoding="utf-8", errors="replace")

BURASI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, BURASI)

import kamera_saat as ks  # noqa: E402

BAS = "table.VideoInMode[0]."
SATIR = "TimeSection[0][0]"


def _saha(bolum: str = "1 08:00:00-18:00:00") -> dict[str, str]:
    """Sahadaki kameranın VideoInMode cevabı (DH-IPC-HFW2441T-ZAS, 2.840)."""
    a = {"Config[0]": "0", "Config[1]": "1", "Mode": "1"}
    for g in range(7):
        for b in range(6):
            a[f"TimeSection[{g}][{b}]"] = "0 00:00:00-24:00:00"
    a[SATIR] = bolum
    return a


def _metin(a: dict[str, str]) -> str:
    return "".join(f"{BAS}{k}={v}\r\n" for k, v in a.items())


class _Kamera:
    """Digest isteyen sahte kamera. `kip` bir arızayı açar."""

    def __init__(self, ayar=None, sifre="p@ss:w1 ğ", kip="", algoritma="MD5"):
        self.ayar, self.kip = dict(ayar or _saha()), kip
        self.girisler = self.redler = self.meydanlar = 0
        self.yazilan: list[str] = []
        k = self

        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def yolla(self, kod, govde=b"", **b):
                self.send_response(kod)
                for ad, d in b.items():
                    self.send_header(ad.replace("_", "-"), d)
                self.send_header("Content-Length", str(len(govde)))
                self.end_headers()
                self.wfile.write(govde)

            def do_GET(self):
                yetki = self.headers.get("Authorization")
                if not yetki:
                    k.meydanlar += 1
                    alg = f", algorithm={algoritma}" if algoritma != "MD5" else ""
                    self.yolla(401, WWW_Authenticate=f'Digest realm="Login to 1", qop="auth", '
                                                     f'nonce="n{k.meydanlar}", opaque="o"{alg}')
                    return
                d = {m[0]: m[1] or m[2] for m in
                     re.findall(r'(\w+)=(?:"([^"]*)"|([^\s,]+))', yetki)}
                h = hashlib.sha256 if algoritma == "SHA-256" else hashlib.md5

                def oz(s):
                    return h(s.encode("utf-8")).hexdigest()
                beklenen = oz(f"{oz(f'otopark:Login to 1:{sifre}')}:n{k.meydanlar}:{d['nc']}:"
                              f"{d['cnonce']}:auth:{oz('GET:' + self.path)}")
                if d["uri"] != self.path or d["response"] != beklenen:
                    k.redler += 1
                    self.yolla(401, b"no")
                    return
                k.girisler += 1
                k.cevapla(self)

        self.sunucu = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
        self.port = self.sunucu.server_address[1]
        threading.Thread(target=self.sunucu.serve_forever, args=(0.02,), daemon=True).start()
        self.url = ("rtsp://otopark:"
                    + urllib.parse.quote("baska" if kip == "sifre" else sifre, safe="")
                    + "@127.0.0.1:554/cam/realmonitor?channel=1&subtype=0")

    def cevapla(self, h):
        yol, _, sorgu = h.path.partition("?")
        if yol != "/cgi-bin/configManager.cgi" or self.kip == "yok":
            h.yolla(404)
        elif self.kip == "izin":
            h.yolla(403, b"Error\r\nNo Authority\r\n")
        elif sorgu == "action=getConfig&name=VideoInMode":
            h.yolla(200, _metin(self.ayar).encode())
        elif ("%5B" in sorgu) != (self.kip == "yalniz_kodlu"):
            h.yolla(400, b"Error\r\nBad Request!\r\n")
        else:
            acik = urllib.parse.unquote(sorgu)
            self.yazilan.append(acik)
            if self.kip == "red_yaz":
                h.yolla(200, b"Error\r\n")
                return
            m = re.fullmatch(r"action=setConfig&VideoInMode\[0\]\.(TimeSection\[0\]\[0\])=(.+)",
                             acik)
            if m and self.kip != "yazmaz":
                self.ayar[m[1]] = m[2]
            if self.kip == "baska_bozar":
                self.ayar["Mode"] = "0"
            h.yolla(200, b"OK\r\n")

    def kapat(self):
        self.sunucu.shutdown()
        self.sunucu.server_close()

    def kos(self, gun=date(2026, 12, 28)):
        try:
            return ks.uygula(self.url, gun, port=self.port)
        finally:
            self.kapat()


# ---------------------------------------------------------------- güneş -----

def test_saatler_yil_boyu():
    """İzmir: güneş 2 derecenin üstündeyken gündüz (doğuştan ~17 dk sonra ..
    batıştan ~17 dk önce)."""
    for gun, bas, bit in ((date(2026, 12, 28), "08:45", "17:42"),
                          (date(2027, 1, 15), "08:44", "17:58"),
                          (date(2027, 3, 20), "07:31", "19:09"),
                          (date(2027, 6, 21), "06:05", "20:22"),
                          (date(2027, 9, 22), "07:14", "18:55")):
        assert ks.saatler(gun) == (bas, bit), (gun, ks.saatler(gun))


def test_saatler_lamba_yanmadan_geceye_gecer():
    """25.12: lamba 17:53'te yandı, gündüz ayarı 18:00'e dek koyu bant yaptı."""
    assert "17:35" <= ks.saatler(date(2026, 12, 25))[1] <= "17:45"


def test_her_gun_makul_ve_bir_onceki_gune_yakin():
    onceki = None
    for g in range(0, 366):
        gun = date(2027, 1, 1) + timedelta(days=g)
        a, b = (int(s[:2]) * 60 + int(s[3:]) for s in ks.saatler(gun))
        assert 5 * 60 + 30 < a < 9 * 60 and 17 * 60 + 15 < b < 21 * 60, (gun, a, b)
        if onceki:                       # laptop bir gün kapalı kalsa da fark küçük
            assert abs(a - onceki[0]) <= 3 and abs(b - onceki[1]) <= 3, (gun, a, b, onceki)
        onceki = (a, b)


# ------------------------------------------------------------ kameraya yaz ---

def test_yalniz_saat_satiri_yazilir():
    k = _Kamera()
    once = dict(k.ayar)
    durum, satir = k.kos()
    assert durum == "yazildi", (durum, satir)
    assert k.yazilan == ["action=setConfig&VideoInMode[0].TimeSection[0][0]=1 08:45:00-17:42:00"]
    assert {a: d for a, d in k.ayar.items() if once[a] != d} == {SATIR: "1 08:45:00-17:42:00"}
    assert "08:00–18:00" in satir and "08:45–17:42" in satir, satir
    assert k.redler == 0 and k.girisler == 3          # oku, yaz, geri oku


def test_saat_dogruysa_yazmaz():
    k = _Kamera(_saha("1 08:45:00-17:42:00"))
    durum, satir = k.kos()
    assert durum == "dogru" and not k.yazilan and k.girisler == 1, (durum, satir)


def test_koseli_ayrac_kodlu_isteyen_kamera():
    k = _Kamera(kip="yalniz_kodlu")
    assert k.kos()[0] == "yazildi" and k.ayar[SATIR] == "1 08:45:00-17:42:00"


def test_sha256_isteyen_kamera():
    k = _Kamera(algoritma="SHA-256")
    assert k.kos()[0] == "yazildi" and k.redler == 0


def test_yanlis_sifre_tek_deneme():
    k = _Kamera(kip="sifre")
    durum, satir = k.kos()
    assert durum == "red" and k.redler == 1 and k.meydanlar == 1 and not k.yazilan, (durum, satir)
    assert "şifre" in satir and "baska" not in satir, satir


def test_izin_yoksa_soyler_ve_durur():
    k = _Kamera(kip="izin")
    durum, satir = k.kos()
    assert durum == "red" and "Kamera izni yok" in satir, (durum, satir)
    assert k.girisler == 1 and not k.yazilan


def test_ayari_tanimayan_kamera():
    k = _Kamera(kip="yok")
    durum, satir = k.kos()
    assert durum == "red" and not k.yazilan, (durum, satir)


def test_beklenmeyen_ayara_dokunmaz():
    for degisen in ({"Mode": "0"}, {"Mode": "2"}, {"Config[0]": "1"}, {"Config[1]": "0"},
                    {SATIR: "0 08:00:00-18:00:00"}, {SATIR: "1 08:00:00-18:00"},
                    {"TimeSection[0][1]": "1 19:00:00-20:00:00"},
                    {"TimeSection[3][0]": "1 08:00:00-18:00:00"}):
        a = {**_saha(), **degisen}
        k = _Kamera(a)
        durum, satir = k.kos()
        assert durum == "red" and not k.yazilan and k.ayar == a, (degisen, durum, satir)
    k = _Kamera({ad: d for ad, d in _saha().items() if ad != SATIR})
    assert k.kos()[0] == "red" and not k.yazilan


def test_yazdigini_geri_okur():
    for kip, parca in (("yazmaz", "değişmedi"), ("red_yaz", "kabul etmedi"),
                       ("baska_bozar", "başka bir ayar")):
        k = _Kamera(kip=kip)
        durum, satir = k.kos()
        assert durum == "red" and parca in satir, (kip, durum, satir)
        assert len(k.yazilan) == 1, k.yazilan          # ikinci kez denemez


def test_kamera_ulasilamiyorsa_hata():
    k = _Kamera()
    k.kapat()
    durum, satir = ks.uygula(k.url, date(2026, 12, 28), port=k.port)
    assert durum == "hata" and "p%40ss" not in satir and "p@ss" not in satir, (durum, satir)


def test_kimliksiz_adreste_istek_yok():
    assert ks.uygula("rtsp://127.0.0.1:554/x", date(2026, 12, 28), port=1)[0] == "red"


# ------------------------------------------------------------ günde bir ----

def _dongu(cevaplar, basla, saat):
    """dongu'yu sahte saatle koştur: her uyuma saati ilerletir."""
    an, denenen, satirlar = [basla], [], []
    bitis = basla + timedelta(hours=saat)

    class Dur(BaseException):
        pass

    def uyu(sn):
        an[0] += timedelta(seconds=sn)
        if an[0] >= bitis:
            raise Dur

    def uygula(url, gun):
        denenen.append((an[0].strftime("%d %H:%M"), gun.day))
        c = cevaplar.pop(0) if cevaplar else ("dogru", "x")
        if isinstance(c, Exception):
            raise c
        return c
    try:
        ks.dongu("rtsp://a:b@c/", simdi=lambda: an[0], uyu=uyu, uygula=uygula,
                 yaz=satirlar.append)
    except Dur:
        pass
    return denenen, satirlar


def test_acilista_ve_her_gece_ucte_bir_kez():
    d, s = _dongu([("yazildi", "aa"), ("yazildi", "bb")], datetime(2026, 12, 28, 22, 10), 52)
    assert [x[1] for x in d] == [28, 29, 30], d
    assert d[0][0] == "28 22:10" and d[1][0].startswith("29 03:0") and d[2][0].startswith("30 03:0")
    assert any("aa" in x for x in s) and any("bb" in x for x in s), s


def test_reddedilince_ertesi_geceye_kadar_denemez():
    d, s = _dongu([("red", "kamera şifreyi kabul etmedi")], datetime(2026, 12, 28, 9, 0), 17)
    assert len(d) == 1, d
    assert s and s[0].startswith("[!]"), s


def test_ulasilamazsa_saatte_bir_dener():
    d, _ = _dongu([("hata", "h"), ("hata", "h"), ("yazildi", "ok")],
                  datetime(2026, 12, 28, 9, 0), 10)
    assert len(d) == 3 and d[1][0].startswith("28 10:0") and d[2][0].startswith("28 11:0"), d


def test_saati_ileri_acilan_bilgisayar():
    """Pil bitince saat yanlış açılır, sonra düzelir: 2 yıl beklemesin."""
    saatler_ = [datetime(2028, 12, 28, 9, 0), datetime(2026, 12, 28, 9, 1)]
    denenen: list[date] = []

    class Dur(BaseException):
        pass

    def uyu(_sn):
        saatler_.pop(0)
        if not saatler_:
            raise Dur
    try:
        ks.dongu("x", simdi=lambda: saatler_[0], uyu=uyu, yaz=lambda s: None,
                 uygula=lambda u, g: denenen.append(g) or ("dogru", "x"))
    except Dur:
        pass
    assert denenen == [date(2028, 12, 28), date(2026, 12, 28)], denenen


def test_beklenmeyen_hata_donguyu_oldurmez():
    d, s = _dongu([ValueError("bozuk")], datetime(2026, 12, 28, 9, 0), 20)
    assert [x[1] for x in d] == [28, 29], d
    assert s[0].startswith("[!]") and "ValueError" in s[0], s


def test_ayar_varsayilan_acik_ve_kapanir():
    import plaka
    eski = {k: os.environ.pop(k, None) for k in plaka.AYAR_ADLARI}
    try:
        assert "KAMERA_SAAT" in plaka.AYAR_ADLARI
        assert plaka.calisma_ayarlari()[0]["kamera_saat"] is True
        assert plaka.calisma_ayarlari({"KAMERA_SAAT": "0"})[0]["kamera_saat"] is False
    finally:
        os.environ.update({k: v for k, v in eski.items() if v is not None})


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
