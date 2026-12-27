# -*- coding: utf-8 -*-
"""
`--sinav [klasör]` (köprü 1.4.9, sahibin kararı 03.12): çıkış sınavı.

Günde 4-5 çıkış kaydedilmiyor — plaka net olsa bile. Kameramızın tam kaydı
yok; kliplerimiz kırpılmış ve küçük (`--video` onları oynatamaz). Bu yüzden
BAŞKA kaynaklardan videolar (sabit kamera, Türk plakası — ör. plaka tanıma
üreticilerinin bariyer tanıtımları) sahadaki GERÇEK köprüden geçirilir ve her
araç için tek rapor yazılır: yakalandı / yanlış plaka / yanlış yön / kart /
kaçtı, kaçanın yanında köprünün o anki kendi satırları (neden).

Klasördeki her video (`.mp4 .avi .mkv .mov`) yanında aynı adlı bir `.json`:

    {"KIRPMA_ALAN": "x,y;x,y;…", "KAPI_ALANI": "x,y;…", "YON": "ORTAK",
     "araclar": [{"saniye": 12, "hareket": "CIKTI", "plaka": "34ABC123"}],
     "ayarlar": {"CIKIS_KENARI": "sol"}}        # isteğe bağlı

Köşeler videonun kendi pikselinde. Eşikler ve modeller kurulu şeridin
ayarından gelir (sahadaki köprüyle aynı karar); alanlar ve yön videonun.

Her video AYRI bir süreçte oynar (`--sinav-video`): köprü ayarlarını içe
aktarılırken okur. Çocuk `video.oynat`ı (gerçek döngü, gerçek hız, hiçbir şey
gönderilmez) koşar ve özetini JSON'a yazar. Çocuğun ayar dosyasına GİZLİ BİLGİ
YAZILMAZ (kamera şifresi, sunucu adresi, sır yerine yer tutucu) ve klip /
kırpık kapalıdır: sahanın klip klasörü sınav videolarıyla dolmasın.

Rapor Masaüstüne yazılır ve Not Defteri'nde açılır. Plakalar rapordadır:
videolar herkese açık tanıtımlar, rapor bir kayıt (log) değildir.
"""
from __future__ import annotations

import copy
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from datetime import datetime
from typing import Callable, NamedTuple

UZANTILAR = (".mp4", ".avi", ".mkv", ".mov", ".ts")   # .ts: sahadaki kayıtlar (06.12)
PENCERE_ONCE_SN = 5.0          # gönderim, aracın kapıdan geçtiği andan en çok bu kadar önce
PENCERE_SONRA_SN = 20.0        # ... ve en çok bu kadar sonra (karar gecikir) sayılır
# 18.12 (sahibin isteği 20.12, "tam sınav"): kapıda bekleyen araç girişte geç
# karara bağlanır — canlı 1.4.8 de 35CLE469'u +29, 35NBK01'i +33, 35CKR121'i
# +29, 35CDJ474'ü +33 sn'de gönderdi (bilet saati yine geliş anı). Girişin
# penceresi bu yüzden geniş; çıkış hızlı (+4…+12 sn) ve sıkı kalır.
PENCERE_GIRIS_SONRA_SN = 35.0
# Videonun başı: kaydın ilk karesi dosya adındaki saatten birkaç sn sonra gelir
# (18.12: 090002 +0.6, 101513 −5.4, 144008 −2.7 sn; ikincisi çökmeden sonra).
# Anahtar bu kadar kayık olunca doğru çıkışlar pencerenin dışında kalır (18.12
# ham puan 31/52, düzeltilmiş 47/52). Kayma çıkışlardan ölçülür: çıkışın kararı
# iki sürümde de hızlı ve sabit (101513'te 22 çıkış ±1 sn içinde).
KAYMA_ARAMA_SN = 30.0          # bu kadar yakındaki aynı plaka + yön gönderimi
KAYMA_EN_AZ = 3                # bundan az çıkış tutarsa kayma ölçülmez
KAYMA_EN_COK_SN = 15.0         # bundan büyük ortanca kayma değil, başka bir sorun
# Görünüm oranı: sınav aynı araçta canlı köprünün (kayıt günü) gördüğü
# karelerin ne kadarını gördü. 18.12: ortanca %68 — sınav, canlı köprüyle aynı
# grafik işlemcisini paylaşır ve geride kalan kareleri atlar (canlı kamera
# gibi); az kare = daha çok kart. Oran düşükse kartlar sınavın yavaşlığındandır.
GORUNUM_EN_AZ = 5
GORUNUM_UYARI = 0.8
CANLI_KARAR_SN = 40.0          # canlı köprü aracın saatinden en geç bu kadar sonra karar verir
_GORUNUM = re.compile(r"araç (girdi|çıktı) \(iz \d+, (\d+) görünüm")
NEDEN_EN_COK = 12              # kaçan araç başına köprü satırı
YONLER = ("GIRIS", "CIKIS", "ORTAK")
HAREKETLER = ("GIRDI", "CIKTI")

# Çocuğun ayarında gizli bilginin yerine: köprü boş görmesin (tanımlı olmalı),
# ama hiçbiri gerçek değil — ve video.oynat ağı zaten sahteyle değiştirir.
YER_TUTUCU = {"KAMERA_SECRET": "sinav-" + "0" * 32,
              "WEBHOOK_URL": "https://sinav.invalid/functions/v1/kamera-webhook",
              "RTSP_URL": "rtsp://sinav.invalid/video"}
# Sınav sahanın klip / kırpık klasörüne yazmaz; sahanın kenarı başka videoya taşınmaz.
SABIT = {"KLIP": "0", "PLAKA_KIRPIK": "0", "TAM_KARE": "0"}
VARSAYILAN = {"CIKIS_KENARI": "yok"}
SAHAYA_OZEL = ("KIRPMA", "KIRPMA_HARIC", "KIRPMA_ALAN", "KAPI_ALANI", "YON")

YAKALANDI = "YAKALANDI"
YANLIS_PLAKA = "YANLIŞ PLAKA"
YANLIS_YON = "YANLIŞ YÖN"
KART = "KART"
KACTI = "KAÇTI"


class SinavHatasi(ValueError):
    """Yan dosya geçersiz — ileti Türkçe, rapora olduğu gibi yazılır."""


class Sonuc(NamedTuple):
    arac: dict                  # {"saniye", "hareket", "plaka"}
    durum: str
    gonderim: dict | None       # eşleşen gönderim (yoksa None)


# ---------------------------------------------------------------- yan dosya

def _cokgen(ad: str, metin) -> str:
    import plaka
    metin = str(metin or "").strip()
    if not metin:
        raise SinavHatasi(f"{ad} yok")
    try:
        plaka.cokgen_metinden(metin)
    except ValueError as e:
        raise SinavHatasi(f"{ad} hatalı: {e}") from None
    return metin


def yan_dosya_oku(yol: str) -> dict:
    """Yan dosyayı okur ve doğrular; bozuksa SinavHatasi (hangi alan, neden)."""
    try:
        with open(yol, encoding="utf-8-sig") as f:
            v = json.load(f)
    except (OSError, ValueError) as e:
        raise SinavHatasi(f"yan dosya okunamadı: {e}") from None
    if not isinstance(v, dict):
        raise SinavHatasi("yan dosya okunamadı: bir nesne ({...}) olmalı")
    yon = str(v.get("YON") or "ORTAK").strip().upper()
    if yon not in YONLER:
        raise SinavHatasi(f"YON {'/'.join(YONLER)} olmalı")
    ayarlar = v.get("ayarlar") or {}
    if not isinstance(ayarlar, dict):
        raise SinavHatasi('ayarlar {"AD": "değer"} biçiminde olmalı')
    araclar = v.get("araclar")
    if not isinstance(araclar, list) or not araclar:
        raise SinavHatasi("araclar: en az bir araç yazılmalı")
    temiz = []
    for i, a in enumerate(araclar, 1):
        if not isinstance(a, dict):
            raise SinavHatasi(f"araç {i}: nesne olmalı")
        try:
            saniye = float(a.get("saniye"))
        except (TypeError, ValueError):
            saniye = -1.0
        if saniye < 0:
            raise SinavHatasi(f"araç {i}: saniye 0 ya da üstü bir sayı olmalı")
        hareket = str(a.get("hareket") or "").strip().upper()
        if hareket not in HAREKETLER:
            raise SinavHatasi(f"araç {i}: hareket GIRDI ya da CIKTI olmalı")
        plaka_ = "".join(str(a.get("plaka") or "").split()).upper()
        if not plaka_:
            raise SinavHatasi(f"araç {i}: plaka yazılmalı")
        arac = {"saniye": saniye, "hareket": hareket, "plaka": plaka_}
        saat = str(a.get("saat") or "")
        if re.fullmatch(r"\d{2}:\d{2}:\d{2}", saat):       # kayıt günü anahtarı (görünüm oranı)
            arac["saat"] = saat
        temiz.append(arac)
    return {"KIRPMA_ALAN": _cokgen("KIRPMA_ALAN", v.get("KIRPMA_ALAN")),
            "KAPI_ALANI": _cokgen("KAPI_ALANI", v.get("KAPI_ALANI")),
            "YON": yon, "araclar": sorted(temiz, key=lambda a: a["saniye"]),
            "ayarlar": {str(k): str(d) for k, d in ayarlar.items()}}


def ayar_birlestir(kurulu: dict, yan: dict) -> dict:
    """
    Kurulu şeridin ayarı (eşikler, modeller) + videonun alanları ve yönü.
    Gizli bilgi yer tutucuyla değişir — yan dosya da onları veremez; klip /
    kırpık kapalı. Sonuç geçici dosyaya yazılır: içinde gerçek sır OLAMAZ.
    """
    a = {k: d for k, d in kurulu.items() if k not in SAHAYA_OZEL and k not in YER_TUTUCU}
    a.update(VARSAYILAN)
    a.update({k: d for k, d in yan.get("ayarlar", {}).items()
              if k not in YER_TUTUCU and k not in SAHAYA_OZEL})
    a.update(SABIT)
    a.update(YER_TUTUCU)
    a["KIRPMA_ALAN"], a["KAPI_ALANI"], a["YON"] = yan["KIRPMA_ALAN"], yan["KAPI_ALANI"], yan["YON"]
    return a


# ---------------------------------------------------------------- puan

def _sinif(arac: dict, g: dict) -> tuple[int, str]:
    """(öncelik — küçük iyi, durum) — bir gönderim bu araç için ne sayılır."""
    if g.get("tur") == "PLAKA":
        if (g.get("plaka") or "") == arac["plaka"]:
            if g.get("hareket") in (None, "", arac["hareket"]):
                return 0, YAKALANDI
            return 1, YANLIS_YON
        return 2, YANLIS_PLAKA
    return 3, KART


def puanla(araclar: list, gonderimler: list) -> tuple[list, list]:
    """
    Her beklenen araç, penceresindeki (saniye −5 … +20 sn; giriş +35) en iyi gönderimle
    eşleşir — doğru plaka > yanlış yön > yanlış plaka > kart; eşitse en yakın
    zaman. Bir gönderim en çok bir araca. Hiçbiri yoksa KAÇTI. Eşleşmeyen
    gönderimler: fazla.
    """
    kullanilan: set[int] = set()
    sonuclar = []
    for arac in sorted(araclar, key=lambda a: a["saniye"]):
        adaylar = []
        sonra = PENCERE_GIRIS_SONRA_SN if arac["hareket"] == "GIRDI" else PENCERE_SONRA_SN
        for i, g in enumerate(gonderimler):
            if i in kullanilan:
                continue
            fark = float(g.get("t") or 0.0) - arac["saniye"]
            if -PENCERE_ONCE_SN - 1e-9 <= fark <= sonra + 1e-9:
                oncelik, durum = _sinif(arac, g)
                adaylar.append((oncelik, abs(fark), i, durum))
        if not adaylar:
            sonuclar.append(Sonuc(arac, KACTI, None))
            continue
        _, _, i, durum = min(adaylar)
        kullanilan.add(i)
        sonuclar.append(Sonuc(arac, durum, gonderimler[i]))
    fazla = [g for i, g in enumerate(gonderimler) if i not in kullanilan]
    return sonuclar, fazla


def _ortanca(xs: list) -> float:
    xs = sorted(xs)
    n = len(xs)
    return xs[n // 2] if n % 2 else (xs[n // 2 - 1] + xs[n // 2]) / 2.0


def video_kaymasi(araclar: list, gonderimler: list) -> tuple[float, int] | None:
    """
    (gönderim − anahtar ortancası, çıkış sayısı): yalnız çıkışlar, aynı plaka ve
    yön, ±KAYMA_ARAMA_SN içinde en yakını. KAYMA_EN_AZ'dan az çıkış ya da
    KAYMA_EN_COK_SN'den büyük ortanca → None (düzeltilmez).
    """
    farklar = []
    for a in araclar:
        if a["hareket"] != "CIKTI":
            continue
        f = [float(g.get("t") or 0.0) - a["saniye"] for g in gonderimler
             if g.get("tur") == "PLAKA" and (g.get("plaka") or "") == a["plaka"]
             and g.get("hareket") == "CIKTI"
             and abs(float(g.get("t") or 0.0) - a["saniye"]) <= KAYMA_ARAMA_SN]
        if f:
            farklar.append(min(f, key=abs))
    if len(farklar) < KAYMA_EN_AZ:
        return None
    k = _ortanca(farklar)
    return None if abs(k) > KAYMA_EN_COK_SN else (k, len(farklar))


def video_gunu(yol: str) -> str | None:
    """Sahanın VLC kaydı "kayit-YYYYMMDD-…" → "DD.MM" (canlı kayıttaki gün); değilse None."""
    m = re.search(r"kayit-(\d{4})(\d{2})(\d{2})-", os.path.basename(yol))
    return f"{m.group(3)}.{m.group(2)}" if m else None


def canli_gorunumler(yol: str, gun: str) -> list:
    """Canlı kaydın (ve .1'in) o günkü "araç girdi/çıktı (iz, N görünüm)" satırları:
    [(günün saniyesi, "GIRDI" | "CIKTI", görünüm)], eskiden yeniye."""
    sonuc = []
    for p in (yol + ".1", yol):
        try:
            with open(p, encoding="utf-8", errors="replace") as f:
                satirlar = f.read().splitlines()
        except OSError:
            continue
        for s in satirlar:
            if not s.startswith(gun + " "):
                continue
            m = _GORUNUM.search(s)
            if not m:
                continue
            try:
                h, d, x = (int(n) for n in s[6:14].split(":"))
            except ValueError:
                continue
            sonuc.append((h * 3600 + d * 60 + x, "GIRDI" if m.group(1) == "girdi" else "CIKTI",
                          int(m.group(2))))
    return sorted(sonuc)


def gorunum_orani(sonuclar: list, olaylar: list, canli: list) -> tuple[float, int] | None:
    """
    Yakalanan araçlarda sınavın görünümü / canlı köprününki, ortanca ve araç
    sayısı. Sınavınki: eşleşen gönderimle aynı andaki "araç girdi/çıktı" satırı;
    canlınınki: aynı yönde, aracın saatinden 0…CANLI_KARAR_SN sonraki ilk satır.
    """
    oranlar = []
    for s in sonuclar:
        a, g = s.arac, s.gonderim
        if s.durum != YAKALANDI or g is None or not a.get("saat"):
            continue
        try:
            h, d, x = (int(p) for p in str(a["saat"]).split(":"))
        except ValueError:
            continue
        an = h * 3600 + d * 60 + x
        tv = [int(m.group(2)) for t, metin in olaylar
              if abs(float(t) - float(g["t"])) <= 1.5 and (m := _GORUNUM.search(metin))
              and ("GIRDI" if m.group(1) == "girdi" else "CIKTI") == a["hareket"]]
        cv = [v for t, hareket, v in canli
              if hareket == a["hareket"] and 0 <= t - an <= CANLI_KARAR_SN]
        if tv and cv and cv[0] > 0:
            oranlar.append(tv[0] / cv[0])
    if len(oranlar) < GORUNUM_EN_AZ:
        return None
    return _ortanca(oranlar), len(oranlar)


# ---------------------------------------------------------------- köprü satırları

def satir_saniyesi(satir: str, baslangic: float) -> float | None:
    """Kayıt satırının ("03.12 10:00:12  …", yerel saat) oynatma başından saniyesi."""
    try:
        damga = satir[:14]
        yil = time.localtime(baslangic).tm_year
        t = time.strptime(f"{yil}.{damga}", "%Y.%d.%m %H:%M:%S")
        return time.mktime(t) - baslangic
    except (ValueError, TypeError, OverflowError):
        return None


def satir_olaylari(satirlar: list, baslangic: float | None, kaydir: float = 0.0) -> list:
    """
    Köprü satırları → [(videonun saniyesi, metin)]: `kaydir` oynatmanın videoda
    başladığı saniye (yeniden okunan parça). Sağlık satırı hariç.
    """
    if baslangic is None:
        return []
    sonuc = []
    for s in satirlar:
        t = satir_saniyesi(s, baslangic)
        # İlk kareden önceki satırlar köprünün açılışıdır (modeller, kamera):
        # aracın penceresine girip asıl nedeni kesmesin (gerçek koşu 03.12).
        if t is None or t < 0:
            continue
        metin = s[14:].strip()
        if not metin or "çalışıyor —" in metin:
            continue
        sonuc.append((round(t + kaydir, 1), metin))
    return sonuc


def pencere_olaylari(olaylar: list, saniye: float) -> list:
    """Aracın penceresindeki (−5 … +20 sn) olaylar, en çok NEDEN_EN_COK."""
    return [(t, m) for t, m in olaylar
            if saniye - PENCERE_ONCE_SN <= t <= saniye + PENCERE_SONRA_SN][:NEDEN_EN_COK]


def nedenler(satirlar: list, baslangic: float | None, saniye: float) -> list:
    """Aracın penceresindeki köprü satırları [(saniye, metin)] — sağlık satırı hariç."""
    return pencere_olaylari(satir_olaylari(satirlar, baslangic), saniye)


# ---------------------------------------------------------------- canlı köprüye yol ver
# Sahibin kararı 06.12: sınav sahadaki dizüstünün TEK grafik işlemcisini canlı
# köprüyle paylaşır ve öncelik canlı köprünündür. Canlı köprü (1.4.8 de) beş
# dakikada bir "çalışıyor — … araç N ms · K model karesi" yazar; N, araç
# bulucunun son işlerinin süresi. Normal = son 24 saatin ortancası; normalin
# CANLI_KAT katını aşan satır görülünce sınav durur, canlı köprü normale
# dönünce o kısmı (son iyi satırdan, ısınma payıyla) yeniden okur. Bilinen
# sınır: tek ölçü beş dakikalık satır — sınav en geç bir satır sonra durur,
# o arada geçen araç yavaş köprüye denk gelebilir.
# Sahibin kararı (07.12): sınav gündüz de okur ama gece kendine öncelik verir —
# gece (22:00–07:00) canlı köprü normalin CANLI_KAT_GECE katını, gündüz
# CANLI_KAT katını aşınca durur. Her satır kendi saatine göre tartılır.
# 06.12 gecesi: normal 129 ms; 1.5 kat (194 ms) 24 duruş, 2 kat (258 ms) 5.

CANLI_KAT = 1.5                # gündüz: normalin bu katını aşan araç süresi = yavaş
CANLI_KAT_GECE = 2.0           # gece: bu kat
GECE_BAS_SAAT = 22             # gece bu saatte başlar (yerel saat, İstanbul) ...
GECE_SON_SAAT = 7              # ... bu saatte biter
CANLI_BAK_SN = 30.0            # canlı kayda bu aralıkla bakılır
NORMAL_PENCERE_SN = 24 * 3600  # normal hız: bu kadar geriye
NORMAL_EN_AZ = 3               # en az bu kadar ölçüm yoksa normal bilinmez
CANLI_SESSIZ_SN = 600.0        # bu kadar satır yoksa canlı köprü çalışmıyor (kalp 5 dk'da bir)
ISINMA_SN = 60.0               # yeniden okuma bu kadar önceden başlar; bu kısım sayılmaz
ILERLEME_SN = 600.0            # durana kadar bundan az okuduysa "ilerlemedi"
ARDISIK_DURUS = 3              # üst üste bu kadar ilerlemeden duruş ...
ARDISIK_BEKLE_SN = 1800.0      # ... bu kadar ek bekleme
SINAV_EN_COK_SN = 4 * 24 * 3600   # video başına en çok (duvar saati; gün aşar)

_ARAC_MS = re.compile(r"araç (\d+(?:\.\d+)?) ms")
_MODEL_KARE = re.compile(r"· (\d+) model karesi")


def canli_olcum(satir: str, yil: int):
    """Canlı köprünün `çalışıyor` satırı → (duvar saati, araç ms, model karesi | None)."""
    if "[i] çalışıyor —" not in satir:
        return None
    m = _ARAC_MS.search(satir)
    if not m:
        return None
    try:
        ts = time.mktime(time.strptime(f"{yil}.{satir[:14]}", "%Y.%d.%m %H:%M:%S"))
    except (ValueError, OverflowError):
        return None
    k = _MODEL_KARE.search(satir)
    return ts, float(m.group(1)), (int(k.group(1)) if k else None)


def canli_kayit_yolu(kurulu_ayar_yolu: str) -> str:
    """Kurulu şeridin ayarı (kopru-ortak.json) → canlı köprünün kaydı (kayit/kopru-ortak.log)."""
    import gunluk
    ad = os.path.splitext(os.path.basename(kurulu_ayar_yolu))[0]
    serit = ad[len("kopru-"):] if ad.startswith("kopru-") else ad
    return gunluk.kayit_yolu(serit)


def canli_kayit_oku(yol: str, *, simdi: float | None = None):
    """Canlı kaydın (ve bir eski döndürülmüşünün) ölçümleri, eskiden yeniye; kayıt yoksa None."""
    if not os.path.isfile(yol):
        return None
    simdi = time.time() if simdi is None else simdi
    yil = time.localtime(simdi).tm_year
    olc = []
    for p in (yol + ".1", yol):
        try:
            with open(p, encoding="utf-8", errors="replace") as f:
                satirlar = f.read().splitlines()
        except OSError:
            continue
        for s in satirlar:
            o = canli_olcum(s, yil)
            if o is not None and o[0] > simdi + 86400:          # yılbaşını geçen satır
                o = canli_olcum(s, yil - 1)
            if o is not None:
                olc.append(o)
    return sorted(olc, key=lambda o: o[0])


def normal_hiz(olcumler: list, simdi: float) -> float | None:
    """Son 24 saatin araç süresi ortancası; boştaki (0 model karesi) satırlar eski değer taşır."""
    xs = sorted(ms for ts, ms, model in olcumler
                if simdi - NORMAL_PENCERE_SN <= ts <= simdi and model != 0)
    if len(xs) < NORMAL_EN_AZ:
        return None
    n = len(xs)
    return xs[n // 2] if n % 2 else (xs[n // 2 - 1] + xs[n // 2]) / 2.0


def gece_mi(ts: float) -> bool:
    """22:00–07:00 (yerel saat): sınav canlı köprüye daha az yol verir."""
    saat = time.localtime(ts).tm_hour
    return saat >= GECE_BAS_SAAT or saat < GECE_SON_SAAT


def yavas_mi(olcum, esik: float) -> bool:
    """Boştaki köprünün (0 model karesi) süresi son işten kalmadır: yavaş sayılmaz."""
    _ts, ms, model = olcum
    return model != 0 and ms > esik


class _Cocuk:
    """Bir videoyu ayrı süreçte, BelowNormal önceliğinde ve `bas_sn`'den oynatır."""

    _sayac = 0

    def __init__(self, video_yolu: str, ayar_yolu: str, bas_sn: float, *,
                 popen: Callable = subprocess.Popen):
        _Cocuk._sayac += 1
        klasor = os.path.dirname(ayar_yolu)
        self.cikti = os.path.join(klasor, f"sonuc-{_Cocuk._sayac}.json")
        self.dur = os.path.join(klasor, f"dur-{_Cocuk._sayac}")
        if getattr(sys, "frozen", False):
            komut = [sys.executable, "--sinav-video", video_yolu]
        else:
            komut = [sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                  "giris.py"), "--sinav-video", video_yolu]
        ortam = {**os.environ, "OTOPARK_AYAR": ayar_yolu, "SINAV_CIKTI": self.cikti,
                 "SINAV_BAS_SN": f"{float(bas_sn):.1f}", "SINAV_DUR": self.dur,
                 "GPU_YENIDEN_BASLAT_SN": "1000000000", "PYTHONIOENCODING": "utf-8"}
        # stdin yok: paketli .exe her kipin sonunda "Enter'a basın" der (giris.bekle);
        # çocuk bunu beklerse rapor yazılmaz (06.12 sahada).
        kw: dict = {"env": ortam, "stdin": subprocess.DEVNULL}
        if os.name == "nt":
            kw["creationflags"] = subprocess.BELOW_NORMAL_PRIORITY_CLASS
        self.p = popen(komut, **kw)

    def bitti(self) -> bool:
        return self.p.poll() is not None

    def durdur(self, bekle_sn: float = 120.0) -> None:
        """Dur dosyası: çocuk videoyu bitmiş sayar ve özetini yazar; olmazsa öldürülür."""
        try:
            with open(self.dur, "w"):
                pass
        except OSError:
            pass
        try:
            self.p.wait(timeout=bekle_sn)
        except subprocess.TimeoutExpired:
            self.p.kill()
            self.p.wait()

    def sonuc(self) -> dict:
        try:
            with open(self.cikti, encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return {"kod": 1, "hata": "köprü sonuç yazmadı (ayrıntı: konsol)"}


def _parca(sonuc: dict, bas: float, tut_bas: float, tut_son: float | None):
    """Bir oynatmanın gönderimleri ve olayları videonun saniyesinde, [tut_bas, tut_son)."""
    def tut(t: float) -> bool:
        return t >= tut_bas and (tut_son is None or t < tut_son)
    gon = []
    for g in sonuc.get("gonderimler") or []:
        t = round(bas + float(g.get("t") or 0.0), 1)
        if tut(t):
            gon.append({**g, "t": t})
    olay = [(t, m) for t, m in satir_olaylari(sonuc.get("satirlar") or [],
                                              sonuc.get("baslangic"), kaydir=bas) if tut(t)]
    return gon, olay


# Sahibin isteği (07.12): elektrik giderse sınav kaldığı yerden devam etsin.
# Yer (tut_bas) ve o noktaya kadar okunanlar videonun yanındaki ilerleme
# dosyasında; her parçadan sonra ve KAYIT_ARALIGI_SN'de bir yazılır.
KAYIT_ARALIGI_SN = 300.0


def _video_boyutu(video_yolu: str) -> int | None:
    try:
        return os.path.getsize(video_yolu)
    except OSError:
        return None


def _kenara_al(yol: str, ek: str) -> None:
    try:
        os.replace(yol, f"{yol}.{ek}-{time.strftime('%Y%m%d-%H%M%S')}")
    except OSError:
        pass


def ilerleme_oku(yol: str, video_yolu: str) -> dict | None:
    """
    Kayıtlı ilerleme ya da None (yok). Bozuksa `.bozuk-<zaman>`, başka bir
    videonunsa (ad ya da boyut farklı) `.eski-<zaman>` adıyla kenara alınır —
    silinmez — ve video baştan okunur.
    """
    if not os.path.exists(yol):
        return None
    try:
        with open(yol, encoding="utf-8") as f:
            d = json.load(f)
        d["tut_bas"] = float(d["tut_bas"])
        d["gonderimler"] = [dict(g) for g in d["gonderimler"]]
        d["olaylar"] = [(float(t), str(m)) for t, m in d["olaylar"]]
        d["duruslar"] = list(d.get("duruslar") or [])
        d["yeniden_sn"] = float(d.get("yeniden_sn") or 0.0)
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        _kenara_al(yol, "bozuk")
        return None
    if d.get("video") != os.path.basename(video_yolu) or d.get("boyut") != _video_boyutu(video_yolu):
        _kenara_al(yol, "eski")
        return None
    return d


def ilerleme_yaz(yol: str, durum: dict) -> None:
    _json_yaz(yol, durum)


def bolumlu(video_yolu: str, ayar_yolu: str, *, canli_oku: Callable,
            baslat: Callable | None = None, simdi: Callable[[], float] = time.time,
            bekle: Callable[[float], None] = time.sleep, kat: float = CANLI_KAT,
            en_cok_sn: float = SINAV_EN_COK_SN, ilerleme: str | None = None,
            ara_rapor: Callable[[dict], None] | None = None) -> dict:
    """
    Videoyu canlı köprüye yol vererek oynatır. `canli_oku()`: canlı kaydın
    ölçümleri (kayıt yoksa None → izlenmeden oynar). Sonuç çocuğun özeti
    gibi, ama gönderimler ve `olaylar` videonun saniyesinde; `okunan_son`
    videonun okunmadan kalan kısmının başı (hepsi okunduysa None); `canli`.
    """
    baslat = baslat or (lambda v, a, b: _Cocuk(v, a, b))
    basla = simdi()
    olc = canli_oku()
    izlendi = olc is not None
    normal = esik = esik_gece = None
    if izlendi:
        normal = normal_hiz(olc, basla)
        if normal is None:
            # Sahibin isteği (07.12): kamera bir günden uzun yoksa son 24 saatte
            # satır olmaz — son bilinen hız (en yeni ölçümle biten 24 saat) geçer.
            son_olcum = max((o[0] for o in olc if o[2] != 0), default=None)
            normal = normal_hiz(olc, son_olcum) if son_olcum is not None else None
        if normal is None:
            return {"kod": 1, "hata": "canlı köprü hızı bilinmiyor (son 24 saatte en az "
                    f"{NORMAL_EN_AZ} 'çalışıyor' satırı yok) — sınav canlı köprüyü korumadan "
                    "başlamaz", "canli": {"izlendi": True}}
        esik = normal * kat
        esik_gece = normal * CANLI_KAT_GECE
    son_ts = max((o[0] for o in olc), default=0.0) if izlendi else 0.0
    canli = {"izlendi": izlendi, "normal": normal, "esik": esik, "esik_gece": esik_gece,
             "duruslar": [], "yeniden_sn": 0.0}

    def esigi_asar(o) -> bool:                    # her satır kendi saatinin eşiğiyle
        return yavas_mi(o, esik_gece if gece_mi(o[0]) else esik)
    gonderimler: list = []
    olaylar: list = []
    bas = tut_bas = 0.0
    durum = ilerleme_oku(ilerleme, video_yolu) if ilerleme else None
    if durum:                                     # elektrik / yeniden açılış: kaldığı yer
        tut_bas = durum["tut_bas"]
        bas = max(0.0, tut_bas - ISINMA_SN)
        gonderimler, olaylar = durum["gonderimler"], durum["olaylar"]
        canli["duruslar"], canli["yeniden_sn"] = durum["duruslar"], durum["yeniden_sn"]
    ardisik = 0
    son_klasor = None

    def yeni_satirlar() -> list:
        nonlocal son_ts
        yeni = [o for o in (canli_oku() or []) if o[0] > son_ts]
        if yeni:
            son_ts = max(o[0] for o in yeni)
        return yeni

    def bitir(okunan_son: float | None, ek_g: list = (), ek_o: list = ()) -> dict:
        return {"kod": 0, "gonderimler": sorted(gonderimler + list(ek_g), key=lambda g: g["t"]),
                "olaylar": sorted(olaylar + list(ek_o)), "okunan_son": okunan_son,
                "canli": canli, "baslangic": None, "satirlar": [], "klasor": son_klasor}

    def kaydet(nokta: float, ek_g: list = (), ek_o: list = (), bitti: bool = False) -> None:
        """İlerleme dosyası: `nokta`ya kadar okunanlar (+ süren parçanın o kısmı)."""
        s = bitir(nokta, ek_g, ek_o)
        if ilerleme:
            try:
                ilerleme_yaz(ilerleme, {"surum": 1, "video": os.path.basename(video_yolu),
                                        "boyut": _video_boyutu(video_yolu), "tut_bas": nokta,
                                        "gonderimler": s["gonderimler"],
                                        "olaylar": [list(x) for x in s["olaylar"]],
                                        "duruslar": canli["duruslar"],
                                        "yeniden_sn": canli["yeniden_sn"], "bitti": bitti})
            except OSError:                       # disk dolu / klasör yok: sınav sürer
                pass
        if ara_rapor is not None and not bitti:
            try:
                ara_rapor(s)
            except Exception:                     # rapor yazılamadı: sınav sürer
                pass

    while True:
        cocuk = baslat(video_yolu, ayar_yolu, bas)
        cocuk_bas = son_kayit = simdi()
        son_iyi = None
        yavas = None
        sinirda = False
        while not cocuk.bitti():
            if simdi() - basla >= en_cok_sn:
                sinirda = True
                break
            bekle(CANLI_BAK_SN)
            if izlendi:
                for o in yeni_satirlar():
                    if esigi_asar(o):
                        yavas = o
                        break
                    son_iyi = o[0]
                if yavas is not None:
                    break
                # Sahibin isteği (07.12): kamera yokken canlı köprü satır yazmaz ve
                # grafik işlemcisini kullanmaz. Ölçülü ilk satırı işe başladıktan en
                # geç 5 dk sonra gelir; 10 dk satır yoksa 10 dk öncesine kadar güvenli.
                if simdi() - son_ts > CANLI_SESSIZ_SN:
                    son_iyi = max(son_iyi or 0.0, simdi() - CANLI_SESSIZ_SN)
            if simdi() - son_kayit >= KAYIT_ARALIGI_SN:
                son_kayit = simdi()
                # Çocuğun ara dosyası (dakikada bir yazılır): güvenli nokta, hem
                # son iyi canlı satırdan hem dosyanın yazıldığı andan ileri gitmez.
                ara = cocuk.sonuc() or {}
                if ara.get("baslangic") is not None and (ara.get("kod") == 0 or ara.get("ara")):
                    ust = min((son_iyi or cocuk_bas) if izlendi else simdi(),
                              ara.get("yazildi") or simdi())
                    nokta_ara = max(tut_bas, bas + max(0.0, ust - ara["baslangic"]))
                    kaydet(nokta_ara, *_parca(ara, bas, tut_bas, nokta_ara))
        durduruldu = yavas is not None or sinirda
        if durduruldu:
            cocuk.durdur()
        sonuc = cocuk.sonuc() or {}
        son_klasor = sonuc.get("klasor") or son_klasor
        if not durduruldu:
            if sonuc.get("kod", 1) != 0:
                return {**sonuc, "canli": canli}
            g, o = _parca(sonuc, bas, tut_bas, None)
            gonderimler += g
            olaylar += o
            if ilerleme:                          # bitti: silinmez, adı değişir
                kaydet(tut_bas, bitti=True)
                kok = ilerleme[:-5] if ilerleme.endswith(".json") else ilerleme
                try:
                    os.replace(ilerleme, f"{kok}-bitti-{time.strftime('%Y%m%d-%H%M%S')}.json")
                except OSError:
                    pass
            return bitir(None)
        ilk_kare = sonuc.get("baslangic") if sonuc.get("kod", 1) == 0 else None
        if ilk_kare is None:
            nokta = tut_bas                       # sonuç yok: bu parça baştan
        else:
            ref = simdi() if sinirda and yavas is None else (son_iyi or cocuk_bas)
            nokta = max(tut_bas, bas + max(0.0, ref - ilk_kare))
            g, o = _parca(sonuc, bas, tut_bas, nokta)
            gonderimler += g
            olaylar += o
        if yavas is None:                          # süre sınırı
            kaydet(nokta)
            return bitir(nokta)
        kesilen = bas + max(0.0, simdi() - ilk_kare) if ilk_kare is not None else nokta
        canli["duruslar"].append({"duvar": yavas[0], "ms": yavas[1], "nokta": nokta,
                                  "kesilen": kesilen})
        canli["yeniden_sn"] += max(0.0, kesilen - nokta)
        ardisik = ardisik + 1 if nokta - tut_bas < ILERLEME_SN else 0
        tut_bas = nokta
        kaydet(tut_bas)
        bas = max(0.0, nokta - ISINMA_SN)
        if ardisik >= ARDISIK_DURUS:
            ardisik = 0
            bekle(ARDISIK_BEKLE_SN)
        # Canlı köprü normale dönene kadar bekle (yeni bir iyi satır).
        while True:
            if simdi() - basla >= en_cok_sn:
                return bitir(tut_bas)
            yeni = yeni_satirlar()
            if any(not esigi_asar(o) for o in yeni):
                break
            bekle(CANLI_BAK_SN)


# ---------------------------------------------------------------- alan resmi

def alan_resmi(video_yolu: str, yan: dict) -> str | None:
    """
    İlk beklenen aracın anındaki kare; mavi kırpma alanı, sarı kapı alanı —
    alanları gözle denetlemek için `<video>-alanlar.jpg`. Olmazsa None.
    """
    try:
        import cv2
        import numpy as np
        import plaka
        cap = cv2.VideoCapture(video_yolu)
        if not cap.isOpened():
            return None
        cap.set(cv2.CAP_PROP_POS_MSEC, yan["araclar"][0]["saniye"] * 1000.0)
        ok, kare = cap.read()
        if not ok or kare is None:
            cap.set(cv2.CAP_PROP_POS_MSEC, 0)
            ok, kare = cap.read()
        cap.release()
        if not ok or kare is None:
            return None
        for ad, renk in (("KIRPMA_ALAN", (255, 128, 0)), ("KAPI_ALANI", (0, 220, 255))):
            k = np.array(plaka.cokgen_metinden(yan[ad]), np.int32).reshape(-1, 1, 2)
            cv2.polylines(kare, [k], True, renk, 3, cv2.LINE_AA)
        hedef = os.path.splitext(video_yolu)[0] + "-alanlar.jpg"
        return hedef if cv2.imwrite(hedef, kare) else None
    except Exception:  # noqa: BLE001 — resim yalnızca yardımcı
        return None


# ---------------------------------------------------------------- çocuk süreç

def model_hizi_ayarla(deger: str) -> None:
    """
    20.12 tekrarlanabilir sınav: "147,139" → plaka / araç model çağrısı en az
    o kadar ms sürer (sahadaki dizüstünün 18.12 ortalaması). Geçersiz ya da
    boşsa 0: bu bilgisayarın kendi hızı.
    """
    import okuma
    try:
        p, a = (float(x) / 1000.0 for x in deger.split(","))
    except ValueError:
        p = a = 0.0
    if not (0.0 <= p <= 5.0 and 0.0 <= a <= 5.0):
        p = a = 0.0
    okuma.MODEL_HEDEF_SN.update(plaka=p, arac=a)


def cocuk(video_yolu: str, cikti_yolu: str, *, oynat: Callable | None = None) -> int:
    """
    `--sinav-video` (OTOPARK_AYAR geçici ayarı gösterir): videoyu oynatır,
    özeti + köprünün bütün kayıt satırlarını JSON'a yazar.
    """
    if oynat is None:
        import video
        oynat = video.oynat
    # 1.4.9 (06.12): yeniden okunan parça buradan başlar; dur dosyası oluşunca
    # video bitmiş sayılır (canlı köprü yavaşladı).
    try:
        bas_sn = float(os.environ.get("SINAV_BAS_SN") or 0.0)
    except ValueError:
        bas_sn = 0.0
    model_hizi_ayarla(os.environ.get("SINAV_MODEL_MS", ""))
    # Sahibin isteği (07.12): elektrik giderse okunan kaybolmasın — oynarken
    # de (dakikada bir) yazılır; "ara": True, ana süreç kalan yeri buradan bulur.
    def ara_yaz(gonderimler: list, baslangic, klasor: str) -> None:
        _json_yaz(cikti_yolu, {"kod": None, "gonderimler": gonderimler, "sayilar": {},
                               "baslangic": baslangic, "satirlar": _kayit_satirlari(klasor),
                               "klasor": klasor, "ara": True, "yazildi": time.time()})

    oz = oynat(video_yolu, bas_sn=bas_sn, dur_dosyasi=os.environ.get("SINAV_DUR") or None,
               ara_yaz=ara_yaz)
    _json_yaz(cikti_yolu, {"kod": oz.kod, "gonderimler": oz.gonderimler, "sayilar": oz.sayilar,
                           "baslangic": getattr(oz, "baslangic", None),
                           "satirlar": _kayit_satirlari(oz.klasor), "klasor": oz.klasor})
    return oz.kod


def _kayit_satirlari(klasor: str) -> list[str]:
    """Köprünün geçici kayıt klasöründeki bütün .log satırları (sırayla)."""
    satirlar: list[str] = []
    if klasor and os.path.isdir(klasor):
        for ad in sorted(os.listdir(klasor)):
            if ad.endswith(".log"):
                with open(os.path.join(klasor, ad), encoding="utf-8", errors="replace") as f:
                    satirlar += f.read().splitlines()
    return satirlar


def _json_yaz(yol: str, veri: dict) -> None:
    """Atomik yazım: önce <yol>.yeni, sonra yerine — yarıda kesilen yazım eskisini bozmaz."""
    gecici = yol + ".yeni"
    with open(gecici, "w", encoding="utf-8") as f:
        json.dump(veri, f, ensure_ascii=False)
        f.flush()
        os.fsync(f.fileno())
    os.replace(gecici, yol)


# ---------------------------------------------------------------- rapor

def _sa(t: float) -> str:
    dk, sn = divmod(max(0.0, float(t)), 60)
    return f"{int(dk):02d}:{sn:04.1f}"


def _gonderim_metni(g: dict) -> str:
    if g.get("tur") == "PLAKA":
        ipucu = f" ({g['hareket'].lower()})" if g.get("hareket") else ""
        return f"{_sa(g['t'])} {g.get('plaka')}{ipucu}"
    return f"{_sa(g['t'])} personele (tahmin {g.get('tahmin') or 'yok'})"


def _masaustu() -> str:
    return os.path.join(os.path.expanduser("~"), "Desktop")


def calistir(klasor: str, kurulu_ayar_yolu: str, *, tek: Callable | None = None,
             masaustu: str | None = None, ac: Callable | None = None,
             yaz: Callable[[str], None] = print, canli_yol: str | None = None) -> int:
    """
    Klasördeki her videoyu sınar, raporu Masaüstüne yazar ve açar.
    0: rapor yazıldı · 1: kurulu ayar okunamadı · 2: sınanacak video yok.
    `canli_yol`: canlı köprünün kaydı (görünüm oranı için); verilmezse kurulu
    şeridinki — yalnız gerçek koşuda (tek verilmemişse).
    """
    if tek is None:
        canli_yol = canli_yol or canli_kayit_yolu(kurulu_ayar_yolu)

        def tek(v: str, a: str, ara_rapor: Callable | None = None) -> dict:
            # 07.12: yer videonun yanında — elektrik giderse kaldığı yerden.
            return bolumlu(v, a, canli_oku=lambda: canli_kayit_oku(canli_yol),
                           ilerleme=os.path.splitext(v)[0] + ".ilerleme.json",
                           ara_rapor=ara_rapor)
    try:
        videolar = sorted(a for a in os.listdir(klasor) if a.lower().endswith(UZANTILAR))
    except OSError:
        videolar = []
    if not videolar:
        yaz(f"  Klasörde video yok: {klasor}")
        return 2
    try:
        with open(kurulu_ayar_yolu, encoding="utf-8-sig") as f:
            kurulu = json.load(f)
        if not isinstance(kurulu, dict):
            raise ValueError("bozuk")
    except (OSError, ValueError) as e:
        yaz(f"  ✗ Kurulu ayar okunamadı ({kurulu_ayar_yolu}): {e}")
        return 1

    import gunluk
    simdi = datetime.now()
    hedef_klasor = masaustu or _masaustu()
    rapor = os.path.join(hedef_klasor, f"otopark-sinav-{simdi:%Y-%m-%d_%H-%M-%S}.txt")
    bas_satir: list[str] = []
    bas_satir.append(f"OTOPARK ÇIKIŞ SINAVI — {simdi:%d.%m.%Y %H:%M} · köprü {gunluk.KOPRU_SURUMU}")
    bas_satir.append(f"Eşikler: {os.path.basename(kurulu_ayar_yolu)} (sahadaki köprüyle aynı); "
                     "alanlar ve yön her videonun kendi .json dosyasından.")
    bas_satir.append("Not: sınav canlı köprüyle aynı grafik işlemcisini kullanır; gece "
                     f"({GECE_BAS_SAAT}:00–{GECE_SON_SAAT:02d}:00) canlı köprü normalin "
                     f"{CANLI_KAT_GECE:g} katını, gündüz {CANLI_KAT:g} katını aşınca yol verir. "
                     "Hiçbir şey gönderilmez.")
    bas_satir.append(f"Pencere: gönderim aracın saniyesinden {PENCERE_ONCE_SN:g} sn önce ile "
                     f"{PENCERE_SONRA_SN:g} sn sonra (girişte {PENCERE_GIRIS_SONRA_SN:g} sn) "
                     "arasında sayılır.")
    satir: list[str] = []                         # biten videolar
    toplam = _bos_toplam()
    fazla_toplam = 0
    atlanan: list[str] = []
    for ad in videolar:
        yol = os.path.join(klasor, ad)
        yan_yol = os.path.splitext(yol)[0] + ".json"
        if not os.path.isfile(yan_yol):
            atlanan.append(f"{ad} — yan dosyası yok ({os.path.basename(yan_yol)})")
            continue
        try:
            yan = yan_dosya_oku(yan_yol)
        except SinavHatasi as e:
            atlanan.append(f"{ad} — {e}")
            continue
        yaz(f"\n  ── {ad}: {len(yan['araclar'])} araç, gerçek hızında oynatılıyor…")
        gecici = tempfile.mkdtemp(prefix="otopark-sinav-")
        ayar_yolu = os.path.join(gecici, "kopru-sinav.json")
        with open(ayar_yolu, "w", encoding="utf-8") as f:
            json.dump(ayar_birlestir(kurulu, yan), f, ensure_ascii=False, indent=1)

        # Sahibin isteği (07.12): rapor okudukça yazılır — elektrik giderse de
        # o ana kadarki sonuç Masaüstünde. Açılmaz; sonda aynı dosya açılır.
        def ara_rapor(ara: dict, ad=ad, yan=yan) -> None:
            t = copy.deepcopy(toplam)
            govde, fazla = _video_satirlari(ad, yan, ara, None, t)
            _rapor_dosyasi(rapor, [f"DEVAM EDİYOR — {ad}: okunan 00:00–"
                                   f"{_sa(ara.get('okunan_son') or 0.0)}"] + bas_satir + satir
                           + govde + _toplam_satirlari(t, fazla_toplam + fazla, atlanan))
        sonuc = tek(yol, ayar_yolu, ara_rapor) or {}
        gun = video_gunu(yol)
        if canli_yol and gun:
            sonuc["canli_gorunum"] = canli_gorunumler(canli_yol, gun)
        resim = alan_resmi(yol, yan)
        if sonuc.get("kod", 1) != 0:
            satir.append("")
            satir.append(f"── {ad} ({len(yan['araclar'])} araç, yön {yan['YON']})"
                         + (f" · alanlar: {resim}" if resim else ""))
            satir.append(f"  HATA: video oynatılamadı — {sonuc.get('hata') or 'ayrıntı: konsol'}"
                         + (f" ({sonuc['klasor']})" if sonuc.get("klasor") else ""))
            atlanan.append(f"{ad} — oynatılamadı")
            continue
        govde, fazla = _video_satirlari(ad, yan, sonuc, resim, toplam)
        satir += govde
        fazla_toplam += fazla
    _rapor_dosyasi(rapor, bas_satir + satir + _toplam_satirlari(toplam, fazla_toplam, atlanan))
    yaz(f"\n  Rapor: {rapor}")
    try:
        (ac or os.startfile)(rapor)
    except (AttributeError, OSError):
        pass
    return 0


def _bos_toplam() -> dict:
    return {h: {d: 0 for d in (YAKALANDI, YANLIS_PLAKA, YANLIS_YON, KART, KACTI)}
            for h in HAREKETLER}


def _rapor_dosyasi(yol: str, satirlar: list[str]) -> None:
    """Notepad için CRLF + BOM; atomik (yarıda kesilen yazım eskisini bozmaz)."""
    os.makedirs(os.path.dirname(yol), exist_ok=True)
    gecici = yol + ".yeni"
    with open(gecici, "w", encoding="utf-8-sig", newline="") as f:
        f.write("\r\n".join(satirlar) + "\r\n")
    os.replace(gecici, yol)


def _toplam_satirlari(toplam: dict, fazla_toplam: int, atlanan: list[str]) -> list[str]:
    satir = ["", "TOPLAM"]
    for h, ad in (("CIKTI", "Çıkış"), ("GIRDI", "Giriş")):
        t = toplam[h]
        n = sum(t.values())
        if n:
            satir.append(f"  {ad}: {t[YAKALANDI]}/{n} yakalandı · {t[KART]} kart · "
                         f"{t[KACTI]} kaçtı · {t[YANLIS_PLAKA]} yanlış plaka · "
                         f"{t[YANLIS_YON]} yanlış yön")
    satir.append(f"  Fazla gönderim: {fazla_toplam}")
    for a in atlanan:
        satir.append(f"  Atlandı: {a}")
    return satir


def _video_satirlari(ad: str, yan: dict, sonuc: dict, resim: str | None,
                     toplam: dict) -> tuple[list[str], int]:
    """Bir videonun rapor satırları (toplam'a da sayar) ve fazla gönderim sayısı."""
    satir = ["", f"── {ad} ({len(yan['araclar'])} araç, yön {yan['YON']})"
             + (f" · alanlar: {resim}" if resim else "")]
    canli = sonuc.get("canli") or {}
    if canli.get("izlendi"):
        d = canli.get("duruslar") or []
        gece = canli.get("esik_gece")
        gece = f" (gece {gece:.0f} ms)" if gece else ""
        satir.append(f"  Canlı köprü: normal araç {canli['normal']:.0f} ms, eşik "
                     f"{canli['esik']:.0f} ms{gece} · {len(d)} kez durdu, "
                     f"{canli.get('yeniden_sn', 0.0) / 60:.0f} dk yeniden okundu")
        for x in d:
            satir.append(f"    durdu {time.strftime('%d.%m %H:%M', time.localtime(x['duvar']))}"
                         f" (canlı araç {x['ms']:.0f} ms) — videonun {_sa(x['nokta'])}"
                         " noktasından yeniden okundu")
    elif canli:
        satir.append("  Canlı köprü kaydı yok — izlenmedi (bu bilgisayarda canlı köprü yok)")
    son = sonuc.get("okunan_son")
    gon = sonuc.get("gonderimler") or []
    araclar = yan["araclar"]
    kayma = video_kaymasi(araclar, gon)
    if kayma is not None:
        araclar = [dict(a, saniye=a["saniye"] + kayma[0]) for a in araclar]
        satir.append(f"  Videonun başı: anahtardan {kayma[0]:+.1f} sn kayık ({kayma[1]} çıkış)"
                     " — anahtar buna göre kaydırıldı")
    okunan = [a for a in araclar if son is None or a["saniye"] < son]
    sonuclar, fazla = puanla(okunan, gon)
    if sonuc.get("canli_gorunum") and sonuc.get("olaylar"):
        o = gorunum_orani(sonuclar, sonuc["olaylar"], sonuc["canli_gorunum"])
        if o is not None:
            satir.append(f"  Görünüm oranı: %{o[0] * 100:.0f} — sınav, canlı köprünün aynı "
                         f"araçlarda gördüğü karelerden bu kadarını gördü ({o[1]} araç)"
                         + (" — kartların bir kısmı sınavın yavaşlığından olabilir"
                            if o[0] < GORUNUM_UYARI else ""))
    for s in sonuclar:
        a = s.arac
        toplam[a["hareket"]][s.durum] += 1
        eslesen = f" ({_gonderim_metni(s.gonderim)})" if s.gonderim else ""
        satir.append(f"  {_sa(a['saniye'])}  {a['hareket']:<5}  {a['plaka']:<10} → "
                     f"{s.durum}{eslesen}")
        if s.durum != YAKALANDI:
            if sonuc.get("olaylar") is not None:
                pencere = pencere_olaylari(sonuc["olaylar"], a["saniye"])
            else:
                pencere = nedenler(sonuc.get("satirlar") or [], sonuc.get("baslangic"),
                                   a["saniye"])
            for t, metin in pencere:
                satir.append(f"        köprü {_sa(t)}  {metin}")
    for a in araclar:
        if son is not None and a["saniye"] >= son:
            satir.append(f"  {_sa(a['saniye'])}  {a['hareket']:<5}  {a['plaka']:<10} → "
                         "OKUNMADI (süre doldu: canlı köprü yavaştı) — toplama girmez")
    for g in fazla:
        satir.append(f"  FAZLA: {_gonderim_metni(g)}")
    return satir, len(fazla)
