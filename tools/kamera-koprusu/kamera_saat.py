# -*- coding: utf-8 -*-
"""
Kameranın gündüz / gece saatleri güneşten (1.4.11, sahibin kararı 27.12).

Kamera gündüz ayarını (1/2000 deklanşör) sabit 08:00–18:00 arasında kullanıyordu.
Kışın 08:00 karanlık, 17:53'te lamba yanıyor: 1/2000'de 50 Hz lamba koyu bant
yapar. 22–25.12'de 43 plakasız kart bu dakikalardaydı. Sahip saati her ay elle
değiştirmek istemiyor; kameranın kendisi güneşi bilmiyor (yalnız sabit saat).

Köprü her gece 03:00'te o günün güneşini hesaplar ve kameranın KENDİ takvimine
yalnız iki saati yazar. Laptop kapalıysa kamera son saatlerle kendisi geçer.

Dokunduğu tek satır: VideoInMode[0].TimeSection[0][0]. Önce okur; ayar sahadaki
bilinen biçimde değilse HİÇBİR ŞEY yazmaz. Sonra geri okur. Reddedilen giriş ya
da istek ertesi geceye kadar tekrarlanmaz: kamera birkaç yanlış girişten sonra
hesabı kilitler ve köprü görüntüyü de aynı hesapla alır.

Neden `requests` değil: adresteki köşeli ayraçları %5B yapar; bu kamera onu
başka bir komutta 400 ile reddetmişti (04.11). Önce yazıldığı gibi, olmazsa kodlu.
"""
from __future__ import annotations

import http.client
import math
import re
import time
from datetime import date, datetime, timedelta, timezone

ISTANBUL = timezone(timedelta(hours=3))        # Türkiye'de yaz saati yok
ENLEM, BOYLAM = 38.42, 27.14                   # İzmir, Konak

# Gündüz ayarı güneş bu kadar yüksekteyken (doğuştan ~17 dk sonra, batıştan
# ~17 dk önce). Klipten ölçüldü: 25.12 (yağmur) görüntü 17:38'de iyi, 17:47'de
# loş, 17:53'te lamba yandı; o gün 2 derece = 17:40.
GUNES_ACISI = 2.0

GECE_SAATI = 3                                 # yazma saati: otopark boş
TEKRAR = timedelta(hours=1)                    # kameraya ulaşılamadıysa
ZAMAN_ASIMI_SN = 8.0

SATIR = "TimeSection[0][0]"
_OKU = "/cgi-bin/configManager.cgi?action=getConfig&name=VideoInMode"
_YAZ = "/cgi-bin/configManager.cgi?action=setConfig&VideoInMode{0}0{1}.TimeSection{0}0{1}{0}0{1}={2}"
_BICIM = re.compile(r"1 (\d\d:\d\d):\d\d-(\d\d:\d\d):\d\d")


class _Red(Exception):
    """Kesin cevap: ertesi geceye kadar yeniden denenmez."""


class _Tanimiyor(_Red):
    """400 / 404."""


# ---------------------------------------------------------------- güneş -----

def gunes_yuksekligi(an: datetime) -> float:
    """Güneşin ufuktan yüksekliği, derece (an: İstanbul saati). Hata < 0,1°."""
    n = (an - timedelta(hours=3) - datetime(2000, 1, 1, 12)).total_seconds() / 86400
    g = math.radians(357.528 + 0.9856003 * n)
    boylam = math.radians(280.460 + 0.9856474 * n + 1.915 * math.sin(g) + 0.020 * math.sin(2 * g))
    egim = math.radians(23.439 - 4e-7 * n)
    dik = math.asin(math.sin(egim) * math.sin(boylam))
    sag = math.atan2(math.cos(egim) * math.sin(boylam), math.cos(boylam))
    saat = math.radians((18.697374558 + 24.06570982441908 * n) * 15 + BOYLAM) - sag
    e = math.radians(ENLEM)
    return math.degrees(math.asin(math.sin(e) * math.sin(dik)
                                  + math.cos(e) * math.cos(dik) * math.cos(saat)))


def saatler(gun: date) -> tuple[str, str]:
    """O gün gündüz ayarının başladığı ve bittiği dakika: ("08:45", "17:42")."""
    ogle = datetime(gun.year, gun.month, gun.day, 13)
    dk = timedelta(minutes=1)
    bas = bit = ogle
    while gunes_yuksekligi(bas - dk) >= GUNES_ACISI:
        bas -= dk
    while gunes_yuksekligi(bit) >= GUNES_ACISI:
        bit += dk
    return bas.strftime("%H:%M"), bit.strftime("%H:%M")


# --------------------------------------------------------------- kamera -----

def _get(ip: str, port: int, yol: str, yetki: str | None) -> tuple[int, str, list[str]]:
    c = http.client.HTTPConnection(ip, port, timeout=ZAMAN_ASIMI_SN)
    try:
        c.request("GET", yol, headers={"Authorization": yetki} if yetki else {})
        r = c.getresponse()
        return (r.status, r.read(200_000).decode("utf-8", "replace"),
                r.headers.get_all("WWW-Authenticate") or [])
    finally:
        c.close()


def _iste(ip: str, port: int, kullanici: str, sifre: str, yol: str) -> str:
    """Bir istek, en çok BİR kimlikli deneme. 200 dışındaki her cevap _Red."""
    import kesif           # geç: cv2'yi içe aktarır
    kod, govde, meydan = _get(ip, port, yol, None)
    if kod == 401:
        yetki = kesif._yetki_basligi(meydan, kullanici, sifre, yol, yontem="GET",
                                     algoritmalar=("MD5", "SHA-256"))
        if yetki is None:
            raise _Red("kamera tanınmayan bir giriş biçimi istiyor")
        kod, govde, _ = _get(ip, port, yol, yetki)
    if kod == 200:
        return govde
    if kod == 401:
        raise _Red("kamera şifreyi kabul etmedi")
    if kod == 403:
        raise _Red("kameradaki kullanıcının Kamera izni yok (Hesap ekranında 'Kamera' kutusu)")
    if kod in (400, 404):
        raise _Tanimiyor(f"kamera bu isteği tanımıyor ({kod})")
    raise _Red(f"kamera {kod} cevabı verdi")


def _ayar_oku(metin: str) -> dict[str, str]:
    return dict(re.findall(r"^table\.VideoInMode\[0\]\.(\S+?)=(.*?)\r?$", metin, re.M))


def _bilinen_bicim(ayar: dict[str, str]) -> tuple[str, str]:
    """
    Şimdiki (başlangıç, bitiş). Yalnız sahadaki biçim: saate göre geçiş, tek
    zaman aralığı, aralıkta gündüz (0), dışında gece (1). Başka her şey _Red —
    sahibin elle kurduğu bir düzen ezilmez.
    """
    m = _BICIM.fullmatch(ayar.get(SATIR, ""))
    if (not m or ayar.get("Mode") != "1" or ayar.get("Config[0]") != "0"
            or ayar.get("Config[1]") != "1"
            or any(d.startswith("1") for ad, d in ayar.items()
                   if ad.startswith("TimeSection") and ad != SATIR)):
        raise _Red("kameranın gündüz / gece düzeni tanınan biçimde değil")
    return m[1], m[2]


def uygula(rtsp_url: str, gun: date, port: int = 80) -> tuple[str, str]:
    """
    Kameranın saatlerini o güne getir. (durum, kayıt satırı):
    "yazildi" | "dogru" (zaten öyle) | "red" (ertesi gece) | "hata" (ulaşılamadı).
    """
    import kesif
    p = kesif.rtsp_parcala(rtsp_url)
    if p is None:
        return "red", "kamera saatleri ayarlanmadı: kamera adresinde kullanıcı yok"
    ip, _, kullanici, sifre, _ = p

    def iste(yol: str) -> str:
        return _iste(ip, port, kullanici, sifre, yol)
    try:
        once = _ayar_oku(iste(_OKU))
        eski = _bilinen_bicim(once)
        yeni = saatler(gun)
        if yeni == eski:
            return "dogru", f"kamera saatleri doğru: gündüz {yeni[0]}–{yeni[1]}"
        deger = f"1 {yeni[0]}:00-{yeni[1]}:00"
        kodlu = deger.replace(" ", "%20")
        try:
            cevap = iste(_YAZ.format("[", "]", kodlu))
        except _Tanimiyor:
            cevap = iste(_YAZ.format("%5B", "%5D", kodlu))
        if cevap.strip() != "OK":
            raise _Red("kamera yeni saati kabul etmedi")
        sonra = _ayar_oku(iste(_OKU))
        if sonra.get(SATIR) != deger:
            raise _Red("yazıldı ama kameradaki saat değişmedi")
        if sonra != {**once, SATIR: deger}:
            raise _Red("saat yazıldı ama kamerada başka bir ayar da değişti")
    except _Red as e:
        return "red", f"kamera saatleri ayarlanmadı: {e}"
    except (OSError, http.client.HTTPException) as e:
        return "hata", f"kamera saatleri ayarlanmadı: kameraya ulaşılamadı ({type(e).__name__})"
    return "yazildi", (f"kamera saatleri ayarlandı: gündüz {eski[0]}–{eski[1]} "
                       f"→ {yeni[0]}–{yeni[1]}")


# ------------------------------------------------------------ günde bir ----

def _sonraki_gece(an: datetime) -> datetime:
    g = an.replace(hour=GECE_SAATI, minute=0, second=0, microsecond=0)
    return g if g > an else g + timedelta(days=1)


def dongu(rtsp_url: str, *, simdi=lambda: datetime.now(ISTANBUL), uyu=time.sleep,
          uygula=uygula, yaz=lambda s: print(s, flush=True)) -> None:
    """Açılışta bir kez, sonra her gece 03:00'te. Kendi iş parçacığında koşar."""
    sonraki = None
    while True:
        an = simdi()
        # Bir günden uzak "sonraki": bilgisayarın saati geri düzeltilmiş.
        if sonraki is None or an >= sonraki or sonraki - an > timedelta(days=1):
            try:
                durum, satir = uygula(rtsp_url, an.date())
            except Exception as e:  # noqa: BLE001 — köprüyü asla düşürmez
                durum, satir = "red", f"kamera saatleri ayarlanmadı: {type(e).__name__}"
            yaz(f"[{'i' if durum in ('yazildi', 'dogru') else '!'}] {satir}")
            sonraki = an + TEKRAR if durum == "hata" else _sonraki_gece(an)
        uyu(60)
