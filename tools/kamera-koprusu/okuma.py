# -*- coding: utf-8 -*-
"""
Okuma akışı (köprü 1.3.0): bir geçişin karelerinden plakaya, plakadan karara.

Üç parça, üçü de kameradan bağımsız sınanır (test_okuma.py):
  · Gecis      — bir geçişin (aynı aracın karelerinin) toplanan bilgisi.
  · Isci       — modelleri yakalama döngüsünden AYRI bir iş parçacığında
                 çalıştırır. Döngü ASLA beklemez: tek bir kutuya en yeni kare
                 bırakılır (eskisi ezilir), ayrıca bir öncelikli kutu vardır
                 (geçişten önceki durgun kare, aracın durduğu kare). Yavaş bir
                 dizüstünde yalnızca daha az kare okunur.
  · karar_ver  — geçiş bitince ne gönderileceğine karar verir (saf fonksiyon).

Kurallar (işletme sahibinin kararları, 2026-11-06):
  · Emin olunan plaka → sunucuya plaka (bilet / çıkış). Zaman = plakanın İLK
    okunduğu karenin anı; fotoğraf = o plakanın en iyi okunduğu kare.
  · Emin olunamayan plaka → personele (okunamadi + tahmin + fotoğraf).
  · Plaka hiç görülmedi ama araç boyutunda bir şey DURDU → yine personele.
    Geçip giden plakasız hareket (yaya, gölge) yalnızca kayda yazılır.
  · Gönderilmiş, duran aracın gidişi (ayrılış) personele bir şey yazmaz ve
    o plakayı yeniden göndermez; aynı geçişteki BAŞKA bir emin plaka gider.
  · Aynı plaka (ya da bir karakter farklısı) 60 sn içinde ikinci kez gitmez.
  · Okuyucu bozuksa (model yok / çöktü) araç boyutundaki her geçiş personele.
Kayıt satırlarına plaka YAZILMAZ.

1.3.1 — araç bulucu (arac.py, sahibin kararları 2026-11-07):
  · Her karede çalışır (plaka kutusu olan karede de); plaka okumasından
    sonra, ondan bağımsız. Çökerse plaka okuma SÜRER, bulucu kapanır.
  · Duran, araç boyunda, plakasız şey: durduğu karede araç yoksa personele
    GİTMEZ — duran insanlar. Durduğu kare ölçülemediyse personele.
  · Durmadan geçen, plakası hiç okunamayan, NET bir araç da personele gider
    (1.3.0'da sessizce düşüyordu).
  · Bulucu yok / bozuk / kapalı: kararlar 1.3.0 ile birebir aynı.
1.3.2 — "önce de vardı" YERE bakar (sahada 2026-11-07 akşamı iki araç kayıtsız
geçti: yavaş gelen araç geçişten önceki kareye kendisi girmişti):
  · Yalnızca YENİ araç sayılır: geçişten önceki karede aynı yerde duran araç
    (park etmiş) sayılmaz; aynı araç başka yerdeyse yenidir.
  · Bulucu varken 1.3.0'ın "önceki karede plaka kutusu → gidiş" kuralı
    kullanılmaz. Gönderilmiş aracın gidişi `ayrilis`le kapalıdır.
  · Önceki kare ölçülmediyse 1.3.0 kuralı.
1.4.0 — araç İZLEME (takip.py): kare işi (`Is.kare`) iki modele aynı anda
verilir; ikisi bitince sonuç tek bir takip.Olcum olarak birleşir
(`biten_kareler`) ve izci plakayı içinde durduğu araca yazar
(`plakalari_yaz` — geçişin yazımıyla birebir). Karar iz başına `iz_karari`.
Geçiş kodu (TAKIP=0, bulucu yok/bozuk) değişmedi.
"""
from __future__ import annotations

import threading
from datetime import timedelta
import time
from typing import NamedTuple

import numpy as np

import arac
import gunluk
import plaka
import takip

AYRILIS_ISARETI = gunluk.AYRILIS_ISARETI
PLAKASIZ_ISARETI = gunluk.PLAKASIZ_ISARETI
OKUYUCU_BOZUK_ISARETI = gunluk.OKUYUCU_BOZUK_ISARETI
ARAC_BOZUK_ISARETI = gunluk.ARAC_BOZUK_ISARETI
OKUYUCU_DONDU_ISARETI = gunluk.OKUYUCU_DONDU_ISARETI
ARAC_DONDU_ISARETI = gunluk.ARAC_DONDU_ISARETI
ARAC_YOK_ISARETI = gunluk.ARAC_YOK_ISARETI
ARAC_YETISMEDI_ISARETI = gunluk.ARAC_YETISMEDI_ISARETI
PLAKASIZ_ARAC_ISARETI = gunluk.PLAKASIZ_ARAC_ISARETI
BIRLESIK_ISARETI = gunluk.BIRLESIK_ISARETI
YON_BILINMIYOR_ISARETI = gunluk.YON_BILINMIYOR_ISARETI

# 1.3.1: karar, durulan karenin sonucunu işçinin ölçülen kare süresinin bu
# katı kadar bekler (bir süren iş + durulan kare ≈ 2 kare), en az
# PLAKA_BEKLE_SN, en çok BEKLE_TAVAN_SN (o sırada yakalama döngüsü bekler).
BEKLE_KAT = 2.5
BEKLE_TAVAN_SN = 2.0
# 1.3.2: iki araç kutusu bu kadar örtüşüyorsa (IoU) aynı yerdeki aynı araçtır.
# Park etmiş aracın kutusu kareden kareye ≥0.93 örtüşür (gerçek modelle, gürültülü
# karelerde ölçüldü, 2026-11-07); büyük bir araç
# boyunun %30u kadar ilerlese de ~0.54 örtüşür (gerçek fotoğraflarda 0.48).
# Şüphede "yeni" sayılır: kayıt açmak, aracı kaçırmaktan iyidir.
AYNI_ARAC_ORTUSME = 0.7

# Arka plan (geçişten önceki durgun kare) okuması: ayrılışı tanımak için, oy değil.
ARKA_ESIK = 0.80
ARDISIK_HATA = 3
# 1.4.3: çalışırken bozulan okuyucu / bulucu bu kadar sonra TEK kareyle yeniden
# denenir; tutmazsa bekleme ikiye katlanır (en çok tavan). Önceden köprü
# yeniden başlayana kadar kapalı kalıyordu (izleme de).
YENIDEN_DENE_SN = 60.0
YENIDEN_DENE_TAVAN_SN = 900.0
# 20.12 tekrarlanabilir sınav: bir model çağrısı en az bu kadar sürer (sn).
# Sınavın bilgisayarı sahadaki dizüstünden hızlı (53 / 147 ms): çağrı dizüstünün
# süresine uzatılır, köprü sahadaki kadar kare görür. Yalnızca sınav çocuğu
# doldurur (SINAV_MODEL_MS); canlı köprüde 0 — hiçbir şey beklemez.
MODEL_HEDEF_SN = {"plaka": 0.0, "arac": 0.0}
YAKIN_SN = 60.0


def _yakin(a: str | None, b: str | None) -> bool:
    return a is not None and b is not None and (a == b or plaka.bir_fark(a, b))


def _yeni_gitti(p: str | None, son_gonderilen: list, simdi: float, *,
                yalniz_emin: bool = False, cikti_haric: bool = False,
                iceride_haric: bool = False) -> bool:
    """
    Bu plaka (ya da bir karakter farklısı) son 60 sn içinde gönderildi mi.
    Bellek kaydı (plaka ya da tahmin, monotonic, emin mi) — `gonderim_kaydi`;
    üçüncü alanı olmayan eski kayıt emin sayılır.
    1.4.3 (sahada 16.11 16:17): `yalniz_emin` — EMİN bir okuma yalnızca emin
    gönderilmiş plakalara bakar. Personele giden kartın TAHMİNİ aynı aracın
    sonraki emin okumasını düşürmez; yalnızca ikinci bir kartı engeller.
    1.4.3 (sahibin kararı 18.11): `cikti_haric` — içeride sorusu ÇIKTI
    ipuçlu kayda takılmaz: çıktı sanılan araç içeride görülürse sunucu
    "çıkmamış olabilir" kartı açar (072). Dördüncü alan yön ipucudur.
    1.4.6 A (sahibin kararı 24.11; sahada 23–24.11 11 gerçek geçiş düştü):
    `iceride_haric` — kapı olayı (GİRDİ / ÇIKTI) ICERIDE ipuçlu kayda
    takılmaz: içeride sorusu hiçbir bileti açıp kapatmaz, az sonra kapıdan
    çıkan (ya da giren) araç gerçek bir geçiştir.
    """
    for kayit in son_gonderilen:
        g, t = kayit[0], kayit[1]
        if yalniz_emin and not (kayit[2] if len(kayit) > 2 else True):
            continue
        if cikti_haric and len(kayit) > 3 and kayit[3] == "CIKTI":
            continue
        if iceride_haric and len(kayit) > 3 and kayit[3] == "ICERIDE":
            continue
        if _yakin(p, g) and simdi - t <= YAKIN_SN:
            return True
    return False


# ------------------------------------------------------------------ geçiş ----

class Gecis:
    """Bir geçiş. Alanlara işçi ve döngü `kilit` altında yazar."""

    def __init__(self, gid: int, baslangic, oylama: plaka.Oylama):
        self.id = gid
        self.baslangic = baslangic          # ilk hareketin karesinin anı (datetime)
        self.oylama = oylama
        # 1.4.8 F6 (sahibin kararı 01.12): fotoğraf, ARACIN en büyük (iz
        # kutusunun alanı) göründüğü kare; eşitse en geniş plaka, o da eşitse
        # yüksek skor. en_iyi yalnızca o METNİN emin okunduğu karelerden —
        # okuma ile fotoğraf karışmaz. `yakin`: aynı karenin aracı, tam
        # çözünürlükten (takip.arac_yakini) — uygulamanın küçük fotoğrafı.
        # metin → (enk, kırpık, genişlik, alan, yakın)
        self.en_iyi: dict[str, tuple] = {}
        # 1.4.11: metin → en net okunduğu kare (aynı beşli;
        # alan yerine netlik): tahminli kartın fotoğrafı (_net_yaz).
        self.net: dict[str, tuple] = {}
        self.kutulu: tuple | None = None        # (skor, kırpık, genişlik, alan, yakın)
        self.arka_okunan: set[str] = set()
        # Geçişten önceki durgun karede plaka KUTUSU vardı (kesik ya da
        # okunamamış olsa da): kadrajda zaten bir araç duruyordu.
        self.arka_kutulu = False
        self.durgun_kirpik: np.ndarray | None = None
        self.son_kirpik: np.ndarray | None = None
        # 1.4.8 F7: bu izden GÖNDERİLMİŞ fotoğraf kareleri (kimlikle) — sonraki
        # mesaj aynı kareyi yeniden göndermez (foto_gonderildi).
        self.gonderilen_kareler: list = []
        # Araç bulucu (1.3.1; 1.3.2'den beri YERE bakar). None = ÖLÇÜLMEDİ
        # (bulucu yok, iş yetişmedi). Puanlar yalnızca YENİ araçların puanı:
        # geçişten önceki karede aynı yerde duran araç sayılmaz.
        self.arka_araclar: list | None = None       # geçişten ÖNCEKİ karedeki kutular
        self.arka_plaka_sayisi: int | None = None   # o karedeki plaka kutuları (teşhis)
        self.arac_max: float | None = None          # geçişin karelerinde en yüksek yeni araç
        # 1.4.3: izleyicinin yazdığı en iyi kutunun sınıfı (arac.SINIF_ADLARI);
        # None/-1 = bilinmiyor. 1.3.4 geçiş kuralı bunu doldurmaz (o yol zaten 0.60).
        self.arac_sinif: int | None = None
        self.arac_kirpik: np.ndarray | None = None  # o karenin kendisi (fotoğraf)
        self.arac_yakin: np.ndarray | None = None   # 1.4.8 F6: o karenin aracı (takip yazar)
        # 1.4.8 N2 (29.11 21:16): izin SON hareket bölümünün en iyi araç karesi
        # (takip yazar) — plakasız kartın fotoğrafı. Eşik arac_max'tır.
        self.bolum_kirpik: np.ndarray | None = None
        self.bolum_yakin: np.ndarray | None = None   # 1.4.8 F6
        self.bolum_arac_max: float | None = None
        self.bolum_yeni = True
        self.arac_durgun: float | None = None       # durulan karedeki yeni araç
        self.insan_max: float | None = None         # yalnızca kayıt satırı için
        self.kilit = threading.Lock()
        self.teshis = PlakaTeshisi()                 # 1.4.6 L: plaka neden okunmadı


def _merkezi_icinde(k, kutular) -> bool:
    cx, cy = (k.x1 + k.x2) / 2.0, (k.y1 + k.y2) / 2.0
    return any(b[0] <= cx <= b[2] and b[1] <= cy <= b[3] for b in kutular)


def kutulari_bul(p, kirpik: np.ndarray, haric, oku_disari=()) -> list:
    """
    Kırpıntıdaki plaka kutuları; çoğu kesilen köşede kalanlar düşer.
    1.4.3 (PARK_GORUNUR): merkezi `oku_disari` kutularından birinin içindeki
    plaka (yürüyen bir izin tahmini yeri) alanın dışında da tutulur.
    """
    return [k for k in p.bul(kirpik)
            if plaka.haric_orani(k, haric) <= plaka.HARIC_DUSUR
            or _merkezi_icinde(k, oku_disari)]


def _iki_okuma(p, kirpik: np.ndarray, k, tam: np.ndarray | None):
    """Kutunun iki kırpıntı okuması; `tam` varsa ondan, kutu gerçek oranla taşınır."""
    if tam is None:
        return p.oku_cift(kirpik, k)
    h, w = kirpik.shape[:2]
    th, tw = tam.shape[:2]
    return p.oku_cift(tam, plaka.kutu_olcekle(k, tw / w, th / h))


def kutuyu_oku(p, kirpik: np.ndarray, k, haric, esik: float, tam: np.ndarray | None = None):
    """
    Tek kutunun iki kırpıntı okuması: (okumalar, emin) — emin = (metin, en
    düşük olasılık) ya da None. Kutu kesikse (kenara / kesilen köşeye değiyor)
    okuyucu hiç çağrılmaz; kesik ya da boşsa None döner.

    1.3.4: `tam` verilmişse (aynı kırpıntının küçültülmemiş hâli) plaka ONDAN
    okunur — kutu gerçek boyut oranıyla taşınır. Kesiklik kuralı yine küçük
    kırpıntının koordinatlarında (kutu orada bulundu, kesilen köşeler de orada).

    Köprü (kareyi_isle) ile `--plaka` test kipi bunu paylaşır: ikisi ayrışamaz.
    """
    h, w = kirpik.shape[:2]
    if not plaka.tam_mi(k, w, h, haric):
        return None
    okumalar = _iki_okuma(p, kirpik, k, tam)
    if len(okumalar) != 2:
        return None
    return okumalar, plaka.iki_kirpinti(okumalar[0], okumalar[1], esik)


class Kesik(NamedTuple):
    """1.4.3: plakalari_olc'de kesik kutunun okuması (yalnızca son çare tahmin)."""
    okumalar: list


def kesik_oku(p, kirpik: np.ndarray, k, haric, tam: np.ndarray | None = None):
    """
    1.4.3 (sahibin kararı 19.11): KESİK kutunun (kenara / kırpma alanının
    kenarına / kesilen köşeye değen) iki kırpıntı okuması; tam kutuda ya da
    boş okumada None. Sonuç ASLA oy değildir: yalnızca oylamanın
    `kesik_tahmin`ine gider (kartın tahmini). Sahada 19.11 14:53: plaka gri
    köşeye 1 px yakındı, okuyucu 0.997 okurdu, kart tahminsiz gitti.
    """
    h, w = kirpik.shape[:2]
    if plaka.tam_mi(k, w, h, haric):
        return None
    okumalar = _iki_okuma(p, kirpik, k, tam)
    return okumalar if len(okumalar) == 2 else None


def _onceden_vardi(k, arka_araclar: list) -> bool:
    """Bu kutu geçişten önceki karede AYNI YERDE duran bir araç mı?"""
    return any(arac.ortusme(k, a) >= AYNI_ARAC_ORTUSME for a in arka_araclar)


def kareyi_isle(p, gecis: Gecis, kirpik: np.ndarray, zaman, gorunum, haric,
                oku_esik: float, arka: bool = False, arac_kutulari=None,
                durgun: bool = False, tam: np.ndarray | None = None) -> None:
    """
    Bir kareyi okur ve sonucu geçişe yazar (işçi çağırır; testler de).
    `arac_kutulari(kirpik, haric)` → (araç kutuları, insan puanı) ya da None
    (ölçülemedi); verilmişse plaka işinden SONRA her karede çağrılır.

    1.3.2: geçişin karesinde yalnızca YENİ araç sayılır — geçişten önceki
    karede aynı yerde (örtüşme ≥ AYNI_ARAC_ORTUSME) duran araç sayılmaz.
    Sahada 2026-11-07: yavaş gelen araç önceki kareye uzaktayken girdi ve
    1.3.1 onu "zaten oradaydı" saydı; yaklaşınca başka yerdedir → yenidir.
    Önceki kare ölçülmeden işlenen karede ne yeni bilinmez: sayılmaz.
    """
    _plaka_isle(p, gecis, kirpik, zaman, gorunum, haric, oku_esik, arka, tam)
    if arac_kutulari is not None:
        araci_isle(gecis, kirpik, haric, arac_kutulari, arka=arka, durgun=durgun)


def araci_isle(gecis: Gecis, kirpik: np.ndarray, haric, arac_kutulari, *, arka: bool = False,
               durgun: bool = False) -> None:
    """Kareyi araç bulucuyla ölçer ve geçişe yazar (1.3.3: kendi iş parçacığında)."""
    olcum = arac_kutulari(kirpik, haric)
    if olcum is None:
        return
    kutular, insan = olcum
    with gecis.kilit:
        if arka:
            gecis.arka_araclar = list(kutular)
            return
        gecis.insan_max = insan if gecis.insan_max is None else max(gecis.insan_max, insan)
        if gecis.arka_araclar is None:
            return
        yeni = max((k.skor for k in kutular if not _onceden_vardi(k, gecis.arka_araclar)),
                   default=0.0)
        if gecis.arac_max is None or yeni > gecis.arac_max:
            gecis.arac_max = yeni
            gecis.arac_kirpik = kirpik
        if durgun:
            gecis.arac_durgun = yeni


def _plaka_isle(p, gecis: Gecis, kirpik: np.ndarray, zaman, gorunum, haric,
                oku_esik: float, arka: bool, tam: np.ndarray | None = None) -> None:
    kutular = kutulari_bul(p, kirpik, haric)
    if arka:
        with gecis.kilit:
            gecis.arka_plaka_sayisi = len(kutular)      # 1.3.2: yalnızca teşhis
            if kutular:
                gecis.arka_kutulu = True
        for k in kutular:
            sonuc = kutuyu_oku(p, kirpik, k, haric, ARKA_ESIK, tam=tam)
            if sonuc is not None and sonuc[1] is not None:
                with gecis.kilit:
                    gecis.arka_okunan.add(sonuc[1][0])
        return
    if not kutular:
        return
    # Kutu oyu okumadan ÖNCE yazılır: karar okuyucuyu beklerken süre dolarsa
    # "plaka görüldü" bilgisi yine geçişte olmalı.
    with gecis.kilit:
        gecis.oylama.kutu(zaman, gorunum)
        en_genis = max(kutular, key=lambda k: (k.x2 - k.x1, k.skor))       # 1.4.8 F6
        _kutulu_yaz(gecis, en_genis.skor, kirpik, en_genis.x2 - en_genis.x1)
    for k in kutular:
        sonuc = kutuyu_oku(p, kirpik, k, haric, oku_esik, tam=tam)
        if sonuc is None:
            kesik = kesik_oku(p, kirpik, k, haric, tam=tam)        # 1.4.3: son çare tahmin
            if kesik is not None:
                with gecis.kilit:
                    gecis.oylama.kesik_tahmin(kesik[0][0], kesik[0][1])
            continue
        okumalar, iki = sonuc
        with gecis.kilit:
            # 1.4.8 F3a: iki kırpıntının okuduğu her metin (tek kare emin
            # kararında benzer metin) — izin yazımıyla (plakalari_yaz) aynı.
            gecis.oylama.gorulen([m for m, _ in okumalar])
            if iki is not None:
                gecis.oylama.okuma(iki[0], iki[1], zaman, gorunum)
                _en_iyi_yaz(gecis, iki[0], iki[1], kirpik, k.x2 - k.x1)
            else:
                gecis.oylama.tahmin(okumalar[0][0], okumalar[0][1])


# 1.4.3 (kontrol 20.11): en_iyi her FARKLI emin metin için bir kırpık (~3 MB)
# tutuyordu, sınırsız — bir gün park eden araçta yanlış okumalar yüzlerce
# kırpık demekti ve park belleği aynı Gecis'i taşır.
EN_IYI_EN_COK = 4


def _daha_buyuk(alan: float, genislik: float, skor: float, eski) -> bool:
    """
    1.4.8 F6: (araç alanı, plaka genişliği, skor) eskisinden büyük mü — eski
    (skor, kırpık, genişlik, alan, yakın). Alan iz kutusunun (kırpıntı pikseli;
    aynı geçişte hep aynı boyut), araç kutusu yoksa 0: kutulu kare kutusuzu geçer.
    """
    return eski is None or (alan, genislik, skor) > (eski[3], eski[2], eski[0])


def _kutu_alani(k) -> float:
    return 0.0 if k is None else max(0.0, float(k[2]) - float(k[0])) * max(0.0, float(k[3]) - float(k[1]))


def _kutulu_yaz(gecis: Gecis, skor: float, kirpik: np.ndarray, genislik: float,
                alan: float = 0.0, yakin=None) -> None:
    """
    1.4.8 F6: kartın fotoğrafı izin en büyük göründüğü (aracı, yoksa plakası)
    kare. `yakin`: kazanırsa çağrılır (yakın planı yalnızca o kare keser).
    `kilit` altında.
    """
    if _daha_buyuk(alan, genislik, skor, gecis.kutulu):
        gecis.kutulu = (skor, kirpik, genislik, alan, yakin() if yakin else None)


def _en_iyi_yaz(gecis: Gecis, metin: str, skor: float, kirpik: np.ndarray,
                genislik: float, alan: float = 0.0, yakin=None) -> None:
    """
    Metnin kanıt kırpığı: yeni metinse ya da plaka eskisinden BÜYÜKSE (eşit
    genişlikte skor yüksekse) yazılır (1.4.8 F6; 1.4.2'de en yüksek skor).
    Yalnızca BU metnin emin okunduğu karede çağrılır: fotoğraf gönderilen
    plakanın kendi karesidir. `gecis.kilit` altında, oy YAZILDIKTAN sonra.
    Sınır aşılırsa en az görünümlü metin düşer (tam + yarım oy, Oylama);
    görünüm eşitse en düşük skor, o da eşitse en eski. Yeni metnin kendisi de
    düşebilir. Düşen metin kazanırsa fotoğrafı _foto(gecis) olur (bugünkü gibi).
    """
    if not _daha_buyuk(alan, genislik, skor, gecis.en_iyi.get(metin)):
        return
    gecis.en_iyi[metin] = (skor, kirpik, genislik, alan, yakin() if yakin else None)
    if len(gecis.en_iyi) > EN_IYI_EN_COK:
        o = gecis.oylama
        dusen = min(gecis.en_iyi, key=lambda m: (o.gorunum_sayisi(m), gecis.en_iyi[m][0]))
        gecis.en_iyi.pop(dusen)


def _net_yaz(gecis: Gecis, metin: str, guven: float, kirpik: np.ndarray,
             genislik: float, alan: float = 0.0, yakin=None) -> None:
    """
    1.4.11 (22.12 10:07): metnin en net okunduğu
    (genişlik² × güven; eşitse araç en büyük) kare. Kartın fotoğrafı aracın en büyük karesiydi: orada
    çoğu kez plaka görünmez, park etmiş komşununki görünür. En yüksek güvenli
    EN_IYI_EN_COK metin saklanır (tahmin en güvenlisidir). `gecis.kilit` altında.
    """
    net = (genislik * genislik * guven, alan)
    eski = gecis.net.get(metin)
    if eski is None or net > eski[3]:
        gecis.net[metin] = (guven, kirpik, genislik, net, yakin() if yakin else None)
    if eski is not None and guven > eski[0]:
        gecis.net[metin] = (guven, *gecis.net[metin][1:])
    if len(gecis.net) > EN_IYI_EN_COK:
        gecis.net.pop(min(gecis.net, key=lambda m: gecis.net[m][0]))


class PlakaOlcumleri(list):
    """
    1.4.6 L: `plakalari_olc`un sonucu — liste olarak eskisi gibi (kutu, sonuç);
    ayrıca tam çözünürlük oranı (`olcek`) ve her kutunun tam çözünürlük
    kırpığı (`kirpiklar`, aynı sırada) — yalnızca teşhis ve bu bilgisayarda
    saklanan plaka kırpığı için (PLAKA_KIRPIK).
    """

    def __init__(self, *a):
        super().__init__(*a)
        self.olcek = 1.0
        self.kirpiklar: list = []
        # 1.4.8 F3b: ölçümlerin düştüğü izin kutusu (izci yazar; yoksa None).
        self.iz_kutu = None
        # 1.4.8 F6: kırpıntının küçültülmemiş hâli (yalnızca referans; aracın
        # yakın planı buradan kesilir). None = tam çözünürlük yok.
        self.tam = None


def _kutu_kirpigi(img: np.ndarray, k, ox: float, oy: float) -> np.ndarray | None:
    h, w = img.shape[:2]
    x1, y1 = max(0, int(round(k.x1 * ox))), max(0, int(round(k.y1 * oy)))
    x2, y2 = min(w, int(round(k.x2 * ox))), min(h, int(round(k.y2 * oy)))
    return img[y1:y2, x1:x2].copy() if x2 > x1 and y2 > y1 else None


class PlakaTeshisi:
    """
    1.4.6 L (sahibin kararı 25.11): bir izin plaka kutularının sayımı — kural
    başına kaç kutu düştü, en geniş kutu (tam çözünürlük px), en iyi okuma ve
    en iyi kutunun kırpığı. Plaka METNİ tutulmaz. `gecis.kilit` altında yazılır.
    """

    def __init__(self):
        self.kesik = self.uyusmadi = self.esik_alti = self.emin = self.bos = 0
        self.emin_gorunum: set = set()
        self.en_genis = 0.0
        self.en_iyi: float | None = None
        self.kirpik: np.ndarray | None = None
        self._sira: tuple = (-1, -1.0)

    def kutu(self, genislik: float, sira: int, enk: float, kirpik) -> None:
        """sira: 3 emin, 2 iki kırpıntı okudu, 1 kesik okundu, 0 okunamadı."""
        self.en_genis = max(self.en_genis, genislik)
        if kirpik is not None and (sira, enk) > self._sira:
            self._sira, self.kirpik = (sira, enk), kirpik


def plaka_teshisi(gecis: Gecis, esik: float) -> str:
    """
    1.4.6 L: izin plakası neden okunmadı (ya da okundu) — tek kayıt satırı,
    plaka metni YOK. Kurallar: bulunmadı · kenara değiyor (tam_mi) ·
    dar/geniş uyuşmadı (iki_kirpinti) · eşik altı · tek görünüm · çok plaka.
    """
    with gecis.kilit:
        t = gecis.teshis
        k = gecis.oylama.karar()
    if k.kutulu_kare == 0:
        neden = "bulunmadı"
    elif len(k.eminler) >= 2:
        neden = "çok plaka"
    elif k.eminler:
        neden = "okundu"
    elif t.emin:
        neden = "tek görünüm" if len(t.emin_gorunum) <= 1 else "okumalar çelişti"
    elif t.esik_alti and t.esik_alti >= t.uyusmadi:
        neden = f"{esik:.2f} altı"
    elif t.uyusmadi:
        neden = "dar/geniş uyuşmadı"
    elif t.kesik:
        neden = "kenara değiyor"
    else:
        neden = "okunamadı"
    en_iyi = "—" if t.en_iyi is None else f"{t.en_iyi:.2f}"
    return (f"plaka teşhisi: {neden} — {k.kutulu_kare} kutulu kare, en geniş "
            f"{t.en_genis:.0f} px, en iyi {en_iyi} (kesik {t.kesik}, uyuşmadı {t.uyusmadi}, "
            f"eşik altı {t.esik_alti}, emin {t.emin})")


def plaka_kirpigi(gecis: Gecis) -> np.ndarray | None:
    """1.4.6 L: izin en iyi plaka kutusunun tam çözünürlük kırpığı (yoksa None)."""
    with gecis.kilit:
        return gecis.teshis.kirpik


def plakalari_olc(p, kirpik: np.ndarray, haric, oku_esik: float,
                  tam: np.ndarray | None = None, *, maskesiz: bool = False,
                  oku_disari: tuple = ()) -> list:
    """
    1.4.0: bir karenin plaka ölçümleri [(kutu, kutuyu_oku sonucu | Kesik | None)] —
    kesik kutular da listede: "plaka görüldü" bilgisi oylamaya girer; 1.4.3:
    okunabildiyse Kesik(okumalar) ile (yalnızca son çare tahmin), yoksa None.
    Okuma kuralları geçişle AYNI yardımcılardan (kutulari_bul, kutuyu_oku, kesik_oku).

    1.4.3 (PARK_GORUNUR) `maskesiz`: kırpıntı maskelenmedi (alanın dışı gri
    değil, pikseller gerçek). Alanın kenarı artık plakayı kesmez (yalnızca
    kırpıntının kenarları keser); alanın çoğu dışındaki plaka yalnızca merkezi
    bir `oku_disari` kutusundaysa okunur. Maskeli kipte `oku_disari` yok sayılır.
    """
    disari = oku_disari if maskesiz else ()
    kesen = None if maskesiz else haric
    olcumler = PlakaOlcumleri()
    kaynak, ox, oy = kirpik, 1.0, 1.0
    if tam is not None:                                            # 1.4.6 L
        kaynak = tam
        ox, oy = tam.shape[1] / kirpik.shape[1], tam.shape[0] / kirpik.shape[0]
        olcumler.olcek = ox
        olcumler.tam = tam                                         # 1.4.8 F6
    for k in kutulari_bul(p, kirpik, haric, disari):
        sonuc = kutuyu_oku(p, kirpik, k, kesen, oku_esik, tam=tam)
        if sonuc is None:
            kesik = kesik_oku(p, kirpik, k, kesen, tam=tam)        # 1.4.3: son çare tahmin
            sonuc = Kesik(kesik) if kesik is not None else None
        olcumler.append((k, sonuc))
        olcumler.kirpiklar.append(_kutu_kirpigi(kaynak, k, ox, oy))
    return olcumler


def plakalari_yaz(gecis: Gecis, kirpik: np.ndarray, zaman, gorunum, olcumler: list) -> None:
    """
    Bir izin bu karedeki plaka ölçümlerini oylamasına yazar. `_plaka_isle`nin
    (geçiş) yazımıyla birebir aynı sonuç (test_plakalari_yaz_plaka_isle_ile_ayni):
    önce "plaka görüldü" (kutu oyu), sonra her emin okuma ya da tahmin.
    """
    if not olcumler:
        return
    olcek = getattr(olcumler, "olcek", 1.0)                       # 1.4.6 L
    iz_kutu = getattr(olcumler, "iz_kutu", None)                  # 1.4.8 F3b
    # 1.4.8 F6: aracın büyüklüğü ve yakın planı (yalnızca kazanan kare keser).
    alan = _kutu_alani(iz_kutu)
    tam = getattr(olcumler, "tam", None)
    yakin = (lambda: takip.arac_yakini(tam, iz_kutu, kirpik)) if iz_kutu is not None else None
    en_genis = max((k for k, _ in olcumler), key=lambda k: (k.x2 - k.x1, k.skor))
    with gecis.kilit:
        gecis.oylama.kutu(zaman, gorunum)
        _kutulu_yaz(gecis, en_genis.skor, kirpik, (en_genis.x2 - en_genis.x1) * olcek, alan, yakin)
    kirpiklar = getattr(olcumler, "kirpiklar", None) or [None] * len(olcumler)
    for (_k, sonuc), pk in zip(olcumler, kirpiklar):
        _teshis_yaz(gecis, _k, sonuc, pk, olcek, gorunum)
        if isinstance(sonuc, Kesik):
            # 1.4.3: kesik kutu — oy değil, rakip değil; yalnızca son çare tahmin.
            with gecis.kilit:
                gecis.oylama.kesik_tahmin(sonuc.okumalar[0][0], sonuc.okumalar[0][1])
                gecis.oylama.konum(sonuc.okumalar[0][0], (_k.x1, _k.y1, _k.x2, _k.y2),
                                   iz_kutu)                       # 1.4.8 F3b
            continue
        if sonuc is None:
            continue
        okunan, emin = sonuc
        with gecis.kilit:
            # 1.4.8 F3b: okunan her metnin kutusu ve izin kutusu (yerinde duran plaka).
            for metin in {m for m, _ in okunan}:
                gecis.oylama.konum(metin, (_k.x1, _k.y1, _k.x2, _k.y2), iz_kutu)
            # 1.4.1: iki kırpıntının da okuduğu her metin (birleşik kararda rakip).
            gecis.oylama.gorulen([m for m, _ in okunan])
            if emin is None:
                # 1.4.7 F1: tahmin güveni iki kırpıntının DÜŞÜĞÜ (teşhis satırı
                # gibi) — 28.11 12:36 teşhis 0.88, kart > 0.90 gitmişti.
                gecis.oylama.tahmin(okunan[0][0], min(e for _, e in okunan))
                _net_yaz(gecis, okunan[0][0], min(e for _, e in okunan), kirpik,
                         (_k.x2 - _k.x1) * olcek, alan, yakin)         # 1.4.11
                # 1.4.1: iki kırpıntı AYNI metni, ikisi de ≥ YARIM_ESIK: yarım oy.
                if (len(okunan) == 2 and okunan[0][0] == okunan[1][0]
                        and min(okunan[0][1], okunan[1][1]) >= plaka.YARIM_ESIK):
                    dusuk = min(okunan[0][1], okunan[1][1])
                    gecis.oylama.yarim_oy(okunan[0][0], dusuk,
                                          max(okunan[0][1], okunan[1][1]), zaman, gorunum)
                    # Birleşik emin olursa kanıt fotoğrafı plakanın okunduğu kare.
                    _en_iyi_yaz(gecis, okunan[0][0], dusuk, kirpik, (_k.x2 - _k.x1) * olcek,
                                alan, yakin)
                continue
            gecis.oylama.okuma(emin[0], emin[1], zaman, gorunum)
            gecis.oylama.genislik_yaz(emin[0], (_k.x2 - _k.x1) * olcek)      # 1.4.11
            _en_iyi_yaz(gecis, emin[0], emin[1], kirpik, (_k.x2 - _k.x1) * olcek, alan, yakin)
            _net_yaz(gecis, emin[0], emin[1], kirpik, (_k.x2 - _k.x1) * olcek, alan, yakin)


def _teshis_yaz(gecis: Gecis, k, sonuc, kirpik, olcek: float, gorunum) -> None:
    """1.4.6 L: bir kutunun sonucu izin teşhisine (hangi kural, ne kadar net)."""
    t = getattr(gecis, "teshis", None)
    if t is None:
        return
    genislik = (k.x2 - k.x1) * olcek
    with gecis.kilit:
        if isinstance(sonuc, Kesik):
            t.kesik += 1
            t.kutu(genislik, 1, min(e for _, e in sonuc.okumalar), kirpik)
        elif sonuc is None:
            t.bos += 1
            t.kutu(genislik, 0, 0.0, kirpik)
        else:
            okunan, emin = sonuc
            dusuk = min(e for _, e in okunan)
            t.en_iyi = dusuk if t.en_iyi is None else max(t.en_iyi, dusuk)
            if emin is not None:
                t.emin += 1
                t.emin_gorunum.add(gorunum)
                t.kutu(genislik, 3, dusuk, kirpik)
            else:
                if len(okunan) == 2 and okunan[0][0] != okunan[1][0]:
                    t.uyusmadi += 1
                else:
                    t.esik_alti += 1
                t.kutu(genislik, 2, dusuk, kirpik)


# ------------------------------------------------------------------- işçi ---

class KareIsi(NamedTuple):
    """1.4.0: izleme için bir kare — İKİ modelin sonucu birleşir (takip.Olcum)."""
    no: int
    mono: float
    gri: np.ndarray          # 160×120 gri (izcinin "yerel fark"ı)
    # 1.4.3 (PARK_GORUNUR): alanın dışındaki plakanın okunabileceği kutular
    # (Takipci.okunacak_kutular). Yalnızca `Is.acik` verilmişse kullanılır.
    oku_disari: tuple = ()
    # 1.4.3 (PARK_GORUNUR): maskesiz kırpıntının grisi — izcinin piksel ölçüsü
    # (durdu mu, yeni görünüm mü) alanın dışında da gerçek piksellere baksın.
    # `gri` (maskeli) köprünün hareket tetiği olarak kalır (Olcum.tetik_gri).
    acik_gri: np.ndarray | None = None


class Is(NamedTuple):
    gecis: Gecis
    kirpik: np.ndarray       # sahibi işçi: döngü KOPYASINI verir
    zaman: object
    gorunum: int
    arka: bool = False
    durgun: bool = False     # aracın durduğu kare (araç bulucu ayrıca saklar)
    # 1.3.4: aynı kırpıntının KÜÇÜLTÜLMEMİŞ hâli (plaka buradan okunur); None =
    # kırpıntı küçültülmedi ya da PLAKA_TAM=0. Sahibi işçi: döngü KOPYASINI verir.
    tam: np.ndarray | None = None
    # 1.4.0: izleme karesi (gecis None). Verilmişse iki modelin sonucu
    # birleşir ve biten_kareler() ile döngüye döner; geçişe hiçbir şey yazılmaz.
    kare: KareIsi | None = None
    # 1.4.3 (PARK_GORUNUR): izleme karesinin MASKESİZ kırpıntısı. Verilmişse
    # iki model bunu görür (araç bulucu alan dışını atmaz, plaka maskesiz
    # kuralla okunur). 1.4.5 (sahip 22.11): Olcum'a (fotoğrafa) da bu gider —
    # alanın dışındaki araç gri katmanın arkasında kalmasın; `kirpik` maskeli.
    # Sahibi işçi: döngü KOPYASINI verir.
    acik: np.ndarray | None = None


# Öncelikli işler sırayla tutulur: geçişten önceki kare ve durulan kare.
# Tek yer olsaydı çok kısa bir geçişte durulan kare, işlenmemiş önceki kareyi
# ezerdi (1.3.3).
ONCELIK_EN_COK = 2


class _Kuyruk:
    """Bir modelin işleri: tek yer (en yeni kare kazanır) + sıralı öncelikliler."""

    def __init__(self) -> None:
        self.slot: Is | None = None
        self.oncelik: list[Is] = []
        self.calisan: Is | None = None
        self.basladi: float | None = None
        self.ort_sure: float | None = None       # bir işin süresi (üstel ortalama, sn)

    def koy(self, is_: Is, oncelik: bool) -> None:
        if oncelik:
            # En yeni ONCELIK_EN_COK iş, geliş sırasıyla.
            self.oncelik = (self.oncelik + [is_])[-ONCELIK_EN_COK:]
        else:
            self.slot = is_

    def al(self) -> Is | None:
        if self.oncelik:
            return self.oncelik.pop(0)
        is_, self.slot = self.slot, None
        return is_

    def bos(self) -> bool:
        return self.slot is None and not self.oncelik and self.calisan is None

    def bekleyen(self, gecis: Gecis) -> bool:
        return any(i is not None and i.gecis is gecis
                   for i in (self.slot, self.calisan, *self.oncelik))

    def temizle(self) -> None:
        self.slot = None
        self.oncelik = []

    def bitti(self) -> None:
        if self.basladi is not None:
            s = time.monotonic() - self.basladi
            self.ort_sure = s if self.ort_sure is None else 0.8 * self.ort_sure + 0.2 * s
        self.calisan = None
        self.basladi = None


def _hedefe_uzat(model: str, bas: float) -> None:
    """Sınav: model çağrısı MODEL_HEDEF_SN'den kısa sürdüyse kalanı bekler."""
    kalan = MODEL_HEDEF_SN.get(model, 0.0) - (time.monotonic() - bas)
    if kalan > 0:
        time.sleep(kalan)


class Isci:
    """
    Modelleri yakalama döngüsünden AYRI iş parçacıklarında çalıştırır.
    `plakaci` None ise (modeller yüklenemedi) baştan bozuktur ve iş almaz —
    köprü yine çalışır, araçlar personele gider.

    1.3.3: plaka okuyucu ve araç bulucu (`arac`, 1.3.1) AYRI iş parçacıklarında
    AYNI ANDA çalışır; her birinin kendi kuyruğu vardır. Plaka okuma araç
    bulucuyu hiç beklemez (sırayla sahada 410 ms/kare idi); araç bulucu
    yetişemezse en yeni kareye atlar, öncelikli kareleri (önceki / durulan)
    yine sırayla alır. Araç bulucunun hataları plaka okuyucusundan AYRI sayılır.
    """

    def __init__(self, plakaci, haric, oku_esik: float, kayit=None, sebep: str | None = None,
                 arac=None, saat=None):
        self._p = plakaci
        self.haric = haric
        self.oku_esik = oku_esik
        self._kayit = kayit or (lambda s: print(s, flush=True))
        self.bozuk: str | None = sebep if plakaci is None else None
        self._arac = arac
        self.arac_bozuk: str | None = None
        self._arac_ardisik = 0
        # 1.4.3: çalışırken bozulanın yeniden denenmesi (yüklenemeyen model
        # denenmez — `sebep` ile başlayan okuyucunun _bozuk_an'ı yok).
        self._saat = saat or time.monotonic
        self._bozuk_an: float | None = None
        self._bozuk_bekle = YENIDEN_DENE_SN
        self._denemede = False
        self._arac_bozuk_an: float | None = None
        self._arac_bekle = YENIDEN_DENE_SN
        self._arac_denemede = False
        self._kosul = threading.Condition()
        self._plaka_k = _Kuyruk()
        self._arac_k = _Kuyruk() if arac is not None else None
        self._ardisik = 0
        self._dur = False
        self.islenen = 0
        # 1.4.0: yarım kalan izleme kareleri (no → parçalar) ve bitenler.
        self._yarim: dict[int, dict] = {}
        self._biten: list = []
        self._ip = threading.Thread(target=self._plaka_dongu, daemon=True, name="plaka")
        self._ip.start()
        if self._arac_k is not None:
            threading.Thread(target=self._arac_dongu, daemon=True, name="arac").start()

    def _kuyruklar(self) -> list[_Kuyruk]:
        return [k for k in (self._plaka_k, self._arac_k) if k is not None]

    # ------------------------------------------------------------ döngü tarafı -

    def bos_mu(self) -> bool:
        """Plaka okuyucu boşta ve kutusu boş mu? (Döngü kareyi ancak o zaman kopyalar.)"""
        with self._kosul:
            return self._plaka_k.bos()

    def _yeniden_dene_belki(self) -> None:
        """1.4.3: bozulalı yeterince olduysa bu iş bir deneme olur (kilit altında)."""
        simdi = self._saat()
        if (self.bozuk is not None and self._p is not None and self._bozuk_an is not None
                and simdi - self._bozuk_an >= self._bozuk_bekle):
            self.bozuk = None
            self._ardisik = ARDISIK_HATA - 1          # tek hata yeniden bozar
            self._denemede = True
        if (self.arac_bozuk is not None and self._arac is not None
                and self._arac_bozuk_an is not None
                and simdi - self._arac_bozuk_an >= self._arac_bekle):
            self.arac_bozuk = None
            self._arac_ardisik = ARDISIK_HATA - 1
            self._arac_denemede = True

    def ver(self, is_: Is, oncelik: bool = False) -> None:
        with self._kosul:
            self._yeniden_dene_belki()
            if self.bozuk is not None or self._dur:
                return
            if is_.kare is not None:
                # Ezilecek yarım izleme karesi bir daha birleşemez: bırakılır.
                for k in self._kuyruklar():
                    if not oncelik and k.slot is not None and k.slot.kare is not None:
                        self._yarim.pop(k.slot.kare.no, None)
                bulucu = self._arac_k is not None and self.arac_bozuk is None
                self._yarim[is_.kare.no] = {"is": is_, "plaka": None, "arac": None,
                                            "bekle": {"plaka", "arac"} if bulucu else {"plaka"}}
            self._plaka_k.koy(is_, oncelik)
            if self._arac_k is not None and self.arac_bozuk is None:
                self._arac_k.koy(is_, oncelik)
            self._kosul.notify_all()

    def ikisi_bos(self) -> bool:
        """1.4.0: İKİ model de boşta mı? İzleme yeni kareyi ancak o zaman verir
        (bir karenin iki sonucu birleşmeli; bos_mu yalnızca plakaya bakar)."""
        with self._kosul:
            kuyruklar = self._kuyruklar()
            return all(k.bos() for k in kuyruklar)

    def biten_kareler(self) -> list:
        """İki modeli de biten izleme kareleri (takip.Olcum), kare sırasıyla."""
        with self._kosul:
            sonuc = sorted(self._biten, key=lambda o: o.no)
            self._biten = []
        return sonuc

    def _parca_bitti(self, no: int, ad: str, sonuc) -> None:
        """Bir modelin kare sonucu (kilit ALTINDA). İkisi de gelince kare biter."""
        e = self._yarim.get(no)
        if e is None or ad not in e["bekle"]:
            return
        e[ad] = sonuc
        e["bekle"].discard(ad)
        if e["bekle"]:
            return
        self._yarim.pop(no, None)
        is_ = e["is"]
        araclar = None if e["arac"] is None else list(e["arac"][0])
        k = is_.kare
        self._biten.append(takip.Olcum(k.no, k.mono, is_.zaman,
                                       is_.kirpik if is_.acik is None else is_.acik,
                                       k.gri if k.acik_gri is None else k.acik_gri,
                                       araclar, e["plaka"], k.gri, is_.tam))

    def _arac_parcasi_yok(self) -> None:
        """Bulucu bozuldu (kilit ALTINDA): bekleyen kareler araçsız biter."""
        for no in list(self._yarim):
            self._parca_bitti(no, "arac", None)

    def _bekleyen(self, gecis: Gecis) -> bool:
        return any(k.bekleyen(gecis) for k in self._kuyruklar())

    def bekle(self, gecis: Gecis, sn: float) -> bool:
        """Bu geçişin İKİ modeldeki bekleyen ve süren işi bitene kadar (en çok `sn`)."""
        bitis = time.monotonic() + sn
        with self._kosul:
            while self._bekleyen(gecis):
                kalan = bitis - time.monotonic()
                if kalan <= 0:
                    return False
                self._kosul.wait(kalan)
            return True

    def bekleme_suresi(self, taban: float) -> float:
        """Karar bu geçişin işlerini en çok ne kadar beklesin (sn) — yavaş modele göre."""
        with self._kosul:
            sureler = [k.ort_sure for k in self._kuyruklar() if k.ort_sure is not None]
        sure = taban if not sureler else max(taban, BEKLE_KAT * max(sureler))
        return min(sure, BEKLE_TAVAN_SN)

    def sure_ozeti(self) -> str:
        """1.4.2: kalp satırı için " · plaka 35 ms, araç 40 ms" (ölçülmediyse "")."""
        with self._kosul:
            sureler = [(ad, k.ort_sure) for ad, k in (("plaka", self._plaka_k), ("araç", self._arac_k))
                       if k is not None and k.ort_sure is not None]
        if not sureler:
            return ""
        return " · " + ", ".join(f"{ad} {s * 1000:.0f} ms" for ad, s in sureler)

    def takildi(self, simdi: float, sinir: float) -> bool:
        with self._kosul:
            return any(k.basladi is not None and simdi - k.basladi > sinir
                       for k in self._kuyruklar())

    def durdur(self) -> None:
        with self._kosul:
            self._dur = True
            self._kosul.notify_all()

    def arac_esikleri(self) -> tuple[float, float] | None:
        """
        (duran eşiği, geçen eşiği) — araç bulucu kullanılabiliyorsa; yoksa
        None ve karar 1.3.0 kuralına döner.
        """
        if self._arac is None or self.arac_bozuk is not None or self.bozuk is not None:
            return None
        return float(self._arac.esik), float(self._arac.gecis_esik)

    def _arac_kutulari(self, kirpik: np.ndarray, haric):
        """Araç bulucuyu çalıştırır (hataları _arac_dongu sayar — tek yerde)."""
        if self.arac_bozuk is not None:
            return None
        return self._arac.kutular(kirpik, haric)

    # ------------------------------------------------------------ işçi tarafı --

    def _sonraki(self, kuyruk: _Kuyruk) -> Is | None:
        """Kuyruktan sıradaki iş (kilit ALTINDA çağrılır); durdurulduysa None."""
        while not self._dur and kuyruk.slot is None and not kuyruk.oncelik:
            self._kosul.wait()
        if self._dur:
            return None
        is_ = kuyruk.al()
        kuyruk.calisan = is_
        kuyruk.basladi = time.monotonic()
        return is_

    def _plaka_dongu(self) -> None:
        while True:
            with self._kosul:
                is_ = self._sonraki(self._plaka_k)
            if is_ is None:
                return
            bas = time.monotonic()
            olcum = None                   # 1.4.0 izleme karesinin plaka sonucu
            try:
                if is_.kare is not None and is_.acik is not None:
                    olcum = plakalari_olc(self._p, is_.acik, self.haric, self.oku_esik, is_.tam,
                                          maskesiz=True, oku_disari=is_.kare.oku_disari)
                elif is_.kare is not None:
                    olcum = plakalari_olc(self._p, is_.kirpik, self.haric, self.oku_esik, is_.tam)
                else:
                    _plaka_isle(self._p, is_.gecis, is_.kirpik, is_.zaman, is_.gorunum,
                                self.haric, self.oku_esik, is_.arka, is_.tam)
                self._ardisik = 0
                if self._denemede:                                  # 1.4.3
                    self._denemede, self._bozuk_bekle = False, YENIDEN_DENE_SN
                    self._kayit(f"[i] {OKUYUCU_DONDU_ISARETI}")
            except Exception as e:  # noqa: BLE001 — bir kare okuyucuyu öldürmesin
                self._ardisik += 1
                if self._ardisik >= ARDISIK_HATA and self.bozuk is None:
                    self.bozuk = f"{type(e).__name__}: {e}"
                    if self._denemede:                              # 1.4.3
                        self._bozuk_bekle = min(self._bozuk_bekle * 2, YENIDEN_DENE_TAVAN_SN)
                    self._bozuk_an = self._saat()
                    self._kayit(f"[!] {OKUYUCU_BOZUK_ISARETI}: {self.bozuk} — araçlar "
                                f"personele gidecek ({self._bozuk_bekle:.0f} sn sonra "
                                "yeniden denenecek)")
            finally:
                _hedefe_uzat("plaka", bas)
                with self._kosul:
                    if is_.kare is not None:
                        self._parca_bitti(is_.kare.no, "plaka", olcum)
                    self._plaka_k.bitti()
                    self.islenen += 1
                    if self.bozuk is not None:
                        # Okuyucu bozuksa araç bulucu da durur (1.3.0 kuralı).
                        for k in self._kuyruklar():
                            k.temizle()
                        self._yarim.clear()       # köprü izlemeyi bırakır (1.3.4'e döner)
                    self._kosul.notify_all()

    def _arac_dongu(self) -> None:
        while True:
            with self._kosul:
                is_ = self._sonraki(self._arac_k)
            if is_ is None:
                return
            bas = time.monotonic()
            olcum = None                   # 1.4.0 izleme karesinin araç sonucu
            try:
                if is_.kare is not None and is_.acik is not None:
                    olcum = self._arac_kutulari(is_.acik, None)       # 1.4.3: PARK_GORUNUR
                elif is_.kare is not None:
                    olcum = self._arac_kutulari(is_.kirpik, self.haric)
                else:
                    araci_isle(is_.gecis, is_.kirpik, self.haric, self._arac_kutulari,
                               arka=is_.arka, durgun=is_.durgun)
                self._arac_ardisik = 0
                if self._arac_denemede:                             # 1.4.3
                    self._arac_denemede, self._arac_bekle = False, YENIDEN_DENE_SN
                    self._kayit(f"[i] {ARAC_DONDU_ISARETI}")
            except Exception as e:  # noqa: BLE001 — bulucu okuyucuyu öldürmesin
                self._arac_ardisik += 1
                if self._arac_ardisik >= ARDISIK_HATA and self.arac_bozuk is None:
                    self.arac_bozuk = f"{type(e).__name__}: {e}"
                    if self._arac_denemede:                         # 1.4.3
                        self._arac_bekle = min(self._arac_bekle * 2, YENIDEN_DENE_TAVAN_SN)
                    self._arac_bozuk_an = self._saat()
                    self._kayit(f"[!] {ARAC_BOZUK_ISARETI}: {self.arac_bozuk} — plakasız "
                                "araçlar 1.3.0 kuralıyla personele gidecek "
                                f"({self._arac_bekle:.0f} sn sonra yeniden denenecek)")
            finally:
                _hedefe_uzat("arac", bas)
                with self._kosul:
                    if is_.kare is not None:
                        self._parca_bitti(is_.kare.no, "arac", olcum)
                    self._arac_k.bitti()
                    if self.arac_bozuk is not None or self.bozuk is not None:
                        self._arac_k.temizle()
                        self._arac_parcasi_yok()
                    self._kosul.notify_all()


# ------------------------------------------------------------------ karar ---

class Gonderim(NamedTuple):
    tur: str                       # "PLAKA" | "OKUNAMADI"
    plaka: str | None
    tahmin: str | None
    guven: float | None
    zaman: object
    kirpik: np.ndarray | None
    # 1.4.2 (B5): izcinin gördüğü yön — "GIRDI" | "CIKTI" | "ICERIDE" | None.
    # Köprü olayın türünden ekler (iz_karari koymaz). 1.4.6 D (sahibin kararı
    # 25.11): PLAKA ile de personel kartıyla da gider; yönü bilinmeyen olayda yok.
    hareket: str | None = None
    # 1.4.3 (sahibin kararı 17.11): tek kapıda yönü bilinmeyen olayın emin
    # plakası — kart yerine PLAKA gider, sunucu bu işaretle kaydeder.
    yon_bilinmiyor: bool = False
    # 1.4.6 K (sahibin kararı 25.11): AYNI iz az önce bu plakayla GİRDİ diye
    # gönderildi, şimdi ÇIKTI — köprü ekler; sunucu yeni bileti kapatır (077).
    ayni_iz_dondu: bool = False
    # 1.4.7 F4 (sahibin kararı 28.11): AYNI izin önceki plakasız GİRDİ
    # kartının islem_id'si — köprü ekler; sunucu (090) bileti kartın
    # saatinden açar ve kartı çözer.
    giris_islem_id: str | None = None
    # 1.4.8 F3a (sahibin kararı 30.11): kartın tahmini tek karede emin okundu
    # (plaka.Belirsiz.tek_kare_emin) — sunucu (099) birebir tek açık bilette
    # ÇIKTI kartını çıkış yapar.
    tek_kare_emin: bool = False
    # 1.4.9 (55TA530): bu PLAKA girişte tek görünüm eşiğiyle (F3c) emin sayıldı.
    tek_gorunum: bool = False
    # 1.4.9: AYNI izin tek görünümle giden GİRDİ plakasının islem_id'si — bu
    # gönderim bir karakter farklı plakayı olağan kuralla okudu; sunucu (118)
    # o biletin plakasını düzeltir. Köprü ekler.
    duzelt_islem_id: str | None = None
    # 1.4.8 F6 (sahibin kararı 01.12): `kirpik`in AYNI karesinden aracın yakın
    # planı (tam çözünürlük) — uygulamanın küçük fotoğrafı. iz_karari ekler;
    # yoksa None (geçiş yolu, eski kare).
    yakin: np.ndarray | None = None


def gonderim_kaydi(g: Gonderim, simdi: float) -> tuple[str | None, float, bool, str | None]:
    """
    1.4.3: 60 sn belleğinin kaydı — gönderilen plaka ya da tahmin, an, emin mi,
    yön ipucu (içeride sorusu ÇIKTI kaydına takılmasın diye, 18.11).
    """
    return (g.plaka or g.tahmin, simdi, g.plaka is not None, g.hareket)


def _foto(gecis: Gecis) -> np.ndarray | None:
    if gecis.kutulu is not None:
        return gecis.kutulu[1]
    return gecis.durgun_kirpik if gecis.durgun_kirpik is not None else gecis.son_kirpik


def _puanlar(arac: float | None, insan: float | None) -> str:
    a = "?" if arac is None else f"{arac:.2f}"
    i = "?" if insan is None else f"{insan:.2f}"
    return f"araç {a}, insan {i}"


def karar_ver(gecis: Gecis, *, durdu: bool, arac_boyu: bool, ayrilis_sahne: bool,
              son_durdu_plaka: str | None, bozuk: bool,
              son_gonderilen: list, simdi: float,
              arac_esik: float | None = None,
              arac_gecis_esik: float | None = None) -> tuple[list[Gonderim], list[str]]:
    """
    (gönderilecekler, kayıt satırları). `son_gonderilen`: [(plaka, monotonic)].
    `son_durdu_plaka`: duran olarak gönderilmiş son aracın plakası (ayrılış).
    `arac_esik` / `arac_gecis_esik` (1.3.1): araç bulucu kullanılabiliyorsa
    eşikleri; None ise kararlar 1.3.0 ile birebir aynıdır. 1.3.2'den beri
    plakasız geçişte yalnızca YENİ araçlara bakılır (kareyi_isle).
    """
    satirlar: list[str] = []
    with gecis.kilit:
        k = gecis.oylama.karar()
        en_iyi = dict(gecis.en_iyi)
        arka = set(gecis.arka_okunan)
        arka_kutulu = gecis.arka_kutulu
        arac_max, arac_durgun = gecis.arac_max, gecis.arac_durgun
        insan_max, arac_kirpik = gecis.insan_max, gecis.arac_kirpik
        arka_araclar, arka_plaka = gecis.arka_araclar, gecis.arka_plaka_sayisi
    bulucu = arac_esik is not None and arac_gecis_esik is not None
    # 1.3.2: kurallar ancak geçişten önceki kare ölçüldüyse "yeni araç"
    # bilir; değilse (ya da bulucu yoksa) 1.3.0 kuralı.
    yere_bakar = bulucu and arka_araclar is not None
    ayrilis = ayrilis_sahne or (son_durdu_plaka is not None
                                and any(_yakin(son_durdu_plaka, a) for a in arka))

    def yeni_gitti(p: str | None, yalniz_emin: bool = False) -> bool:
        return _yeni_gitti(p, son_gonderilen, simdi, yalniz_emin=yalniz_emin)

    if bozuk and not k.eminler:
        if arac_boyu and not ayrilis:
            satirlar.append(f"[!] {OKUYUCU_BOZUK_ISARETI} — araç personele bırakılıyor")
            return [Gonderim("OKUNAMADI", None, None, None, gecis.baslangic, _foto(gecis))], satirlar
        return [], satirlar

    gonder: list[Gonderim] = []
    for e in k.eminler:
        if ayrilis and _yakin(son_durdu_plaka, e.metin):
            satirlar.append(f"[i] {AYRILIS_ISARETI}")
            continue
        if yeni_gitti(e.metin, yalniz_emin=True):
            satirlar.append(f"[i] {AYRILIS_ISARETI} (60 sn içinde aynı plaka)")
            continue
        foto = en_iyi.get(e.metin, (None, _foto(gecis)))[1]
        gonder.append(Gonderim("PLAKA", e.metin, None, None, e.zaman, foto))

    if k.belirsiz is not None:
        if ayrilis:
            satirlar.append(f"[i] {AYRILIS_ISARETI}")
        elif yeni_gitti(k.belirsiz.tahmin):
            satirlar.append(f"[i] {AYRILIS_ISARETI} (60 sn içinde aynı plaka)")
        else:
            gonder.append(Gonderim("OKUNAMADI", None, k.belirsiz.tahmin, k.belirsiz.guven,
                                   k.belirsiz.zaman, _foto(gecis)))
    elif not k.eminler:
        if ayrilis:
            satirlar.append(f"[i] {AYRILIS_ISARETI}")
        elif yere_bakar:
            # 1.3.2 (sahada 2026-11-07 akşamı iki araç kayıtsız geçti): YALNIZCA
            # yeni araç sayılır (kareyi_isle); 1.3.0'ın gidiş kuralı (önceki
            # karede plaka kutusu) burada KULLANILMAZ — onu yavaş gelen araç
            # tetikledi. Gönderilmiş aracın gidişi `ayrilis`le zaten kapalı.
            once = (f"önce: {len(arka_araclar)} araç, "
                    f"{'?' if arka_plaka is None else arka_plaka} plaka kutusu")
            if not arac_boyu:
                satirlar.append(f"[i] {PLAKASIZ_ISARETI} ({k.kutulu_kare} kutulu kare) — "
                                f"{_puanlar(arac_max, insan_max)}; {once}")
            elif durdu and arac_durgun is not None and arac_durgun >= arac_esik:
                # Kural 1: durulan karede yeni araç → personele.
                satirlar.append(f"[i] plakasız araç durdu — personele "
                                f"({_puanlar(arac_durgun, insan_max)}; {once})")
                gonder.append(Gonderim("OKUNAMADI", None, None, None, gecis.baslangic,
                                       _foto(gecis)))
            elif arac_max is not None and arac_max >= arac_gecis_esik:
                # Kural 2: geçişte NET yeni araç (durdu ya da durmadı — "durdu"
                # sahada yanıldı) → personele, aracın en iyi göründüğü kareyle.
                satirlar.append(f"[i] {PLAKASIZ_ARAC_ISARETI} — personele "
                                f"({_puanlar(arac_max, insan_max)}; {once})")
                foto = arac_kirpik if arac_kirpik is not None else _foto(gecis)
                gonder.append(Gonderim("OKUNAMADI", None, None, None, gecis.baslangic, foto))
            elif durdu and arac_durgun is None:
                # Durulan kare ölçülemedi: kaçırmak yerine personele.
                satirlar.append(f"[i] {ARAC_YETISMEDI_ISARETI} — personele ({once})")
                gonder.append(Gonderim("OKUNAMADI", None, None, None, gecis.baslangic,
                                       _foto(gecis)))
            else:
                # Kural 3: yeni araç yok (insanlar, gölge, park etmiş araç).
                satirlar.append(f"[i] {PLAKASIZ_ISARETI} ({k.kutulu_kare} kutulu kare) — "
                                f"{ARAC_YOK_ISARETI} ({_puanlar(arac_max, insan_max)}; {once})")
        elif durdu and arac_boyu and not arka_kutulu:
            # 1.3.0 kuralı (bulucu yok / bozuk / kapalı, ya da önceki kare
            # ölçülmedi). Geçişten önce kadrajda plakalı bir araç VARDIYSA ve
            # şimdi hiç plaka yoksa değişen şey o aracın GİDİŞİdir (test_kopru
            # `kuyruk`): personele yazılmaz.
            gonder.append(Gonderim("OKUNAMADI", None, None, None, gecis.baslangic, _foto(gecis)))
        else:
            ek = "" if arac_max is None else f" — {_puanlar(arac_max, insan_max)}"
            satirlar.append(f"[i] {PLAKASIZ_ISARETI} ({k.kutulu_kare} kutulu kare){ek}")

    gonder.sort(key=lambda g: g.zaman)
    return gonder, satirlar


def emin_plakalar(gecis: Gecis) -> set[str]:
    """1.4.3 (1a): izin emin plakaları (Oylama.karar yalnızca okur)."""
    with gecis.kilit:
        return {e.metin for e in gecis.oylama.karar().eminler}



def iz_plakalari(gecis: Gecis) -> set[str]:
    """
    1.4.5 A: izin plaka METİNLERİ — emin okumalar ve tahmin (Gecitci'nin
    plaka kuralı: iki iz farklı plaka okuduysa iki araçtır). Kayda yazılmaz.
    """
    with gecis.kilit:
        k = gecis.oylama.karar()
    metinler = {e.metin for e in k.eminler}
    if k.belirsiz is not None and k.belirsiz.tahmin:
        metinler.add(k.belirsiz.tahmin)
    return metinler

IKI_PLAKA_SATIRI = "iki plaka tek izde — iki araç karışmış olabilir, personele"
KENDI_PLAKA_SATIRI = "izde iki plaka — araçla birlikte yürüyen kendi plakası sayıldı"   # 1.4.11
# 1.4.8 F3b: iz yürürken kutusu yerinde kalan plaka (park etmiş komşu aracın
# plakası) yok sayıldı. Plaka metni yazılmaz.
SABIT_PLAKA_SATIRI = "yerinde duran plaka yok sayıldı (park etmiş başka araç)"
# 1.4.8 N6 (01.12 15:19, 35CIC495): F3b'nin aynası — iz yerinde dururken
# kutusu yürüyen plaka (önünden geçen başka araç) yok sayıldı. Plaka yazılmaz.
GECEN_PLAKA_SATIRI = "yerinde duran izde geçen plaka yok sayıldı (başka araç)"
# 1.4.8 N4 (01.12 13:47, 09 ATM 856): kapı olayında plakayı ÖNCE okumuş başka
# canlı izin plakası (park etmiş aracın plakası, önünden geçen aracın kutusunda
# okundu) yok sayıldı. Plaka metni yazılmaz.
BASKA_IZ_PLAKA_SATIRI = "park etmiş başka izin plakası yok sayıldı"
# 1.4.8 F3c: GİRDİ olayında tek görünüm girişin eşiğiyle (PLAKA_GIRIS_TEK_ESIK,
# varsayılan 0.95) emin sayıldı (olağan eşikte kart olurdu). Satır kullanılan
# eşiği yazar: "girişte tek görünüm 0.95 ile emin sayıldı". Plaka metni yazılmaz.
GIRIS_TEK_GORUNUM_SATIRI = "girişte tek görünüm"
# 1.4.9 (55TA530, 03.12 11:51; sahibin kararı 04.12): tek görünümün emin karesi
# vardı ama bir karede dar/geniş kırpıntı uyuşmadı — 0.95 kullanılmaz, olağan
# karar (plakasız giriş kartı; aynı izin sonraki emin okuması kartı bağlar).
GIRIS_TEK_RET_SATIRI = "girişte tek görünüm yok sayıldı — uyuşmayan kare var"
# 1.4.11 (22.12 10:07 76 px, 23.12 15:39 116 px): çıkışın plakası
# tek görünümde ve PLAKA_EN_AZ_PX'ten dar — park etmiş aracınki. Bilet kapatmaz,
# tahminsiz kart gider. 22–25.12'nin doğru tek görünümlü çıkışları 134 px ve üstü.
UZAK_PLAKA_SATIRI = "çıkışta tek ve uzak plaka yok sayıldı — park etmiş aracın olabilir"


def iz_personele(tur: str) -> bool:
    """
    Plakası emin okunsa da personele giden izleme olayı mı: açılışta kapıda
    olan araç (ESKI_GIRDI — dışarıdan mı geldi bilinmez) ve 1.4.1'den beri
    yalnızca TEK karede görülen araç (TEK_KARE — hangi yöne gitti bilinmez);
    1.4.2'den beri kapı alanında kararsız kaybolan araç (KAPIDA_KAYBOLDU —
    kapıda doğdu, otoparkta hiç görülmedi: girdi mi çıktı mı bilinmez).
    """
    return tur in ("ESKI_GIRDI", "TEK_KARE", "KAPIDA_KAYBOLDU", "KENARDAN_CIKTI")   # 1.4.9 B


# 1.4.1 kurulum yardımı: sektörün tek sıra plaka genişliği (Axis en az 130 px;
# Dahua 130–170, en iyi 140–160). `--plaka` ölçer, kamera yakınlaştırması buna göre.
PLAKA_EN_AZ_PX = 130
PLAKA_EN_IYI_PX = (140, 160)


def plaka_genisligi_tam(k, kirpik_en: int, tam_en: int | None) -> float:
    """Plaka kutusunun TAM çözünürlükteki genişliği (kutu küçültülmüş kırpıntıda bulunur)."""
    en = float(k.x2 - k.x1)
    return en * tam_en / kirpik_en if tam_en else en


def plaka_boyu_ozeti(genislikler: list[float]) -> str | None:
    """`--plaka` sonundaki plaka genişliği satırı (ortanca); ölçüm yoksa None."""
    if not genislikler:
        return None
    s = sorted(genislikler)
    orta = s[len(s) // 2] if len(s) % 2 else (s[len(s) // 2 - 1] + s[len(s) // 2]) / 2
    alt, ust = PLAKA_EN_IYI_PX
    if orta < PLAKA_EN_AZ_PX:
        return (f"Plaka genişliği: ortanca {orta:.0f} px — AZ (en az {PLAKA_EN_AZ_PX}, en iyi "
                f"{alt}–{ust} px). Kamerayı aracın durduğu yere yakınlaştırın.")
    return f"Plaka genişliği: ortanca {orta:.0f} px — yeterli ({alt}–{ust} px önerilir)."


def sinif_eki(sinif: int | None) -> str:
    """1.4.3: kayıt satırında puanın ardına " motosiklet" gibi; bilinmiyorsa ""."""
    ad = arac.SINIF_ADLARI.get(sinif) if sinif is not None else None
    return f" {ad}" if ad else ""


def iz_arac_esigi(tur: str, arac_esik: float, arac_gecis_esik: float,
                  komsu: bool = False, sinif: int | None = None,
                  moto_esik: float | None = None,
                  kart_esik: float | None = None) -> float:
    """
    1.4.1: plakası hiç okunamayan aracın personele gitmesi için gereken araç
    puanı. İzleyicinin KAPIDAN geçtiğini gördüğü araç (GIRDI / CIKTI) izin
    doğum eşiğinden (ARAC_BUL_ESIK, 0.35) gider — sahada 2026-11-10 gerçek
    araçlar 0.46 / 0.54 ile düşüyordu; insanlar sahadaki fotoğraflarda en çok
    0.27 aldı. 1.4.2: kapı alanında kaybolan araç (KAPIDA_KAYBOLDU) da kapıda
    görüldü — aynı eşik; tek karede kapıda / yakınında görülen hareketli araç
    (TEK_KARE) da — sahada 11.11 13:52 araç 0.49 ile hiçbir şey gönderilmedi.
    Ama `komsu` (iz doğarken yanında başka araç izi vardı: alt kenardan çıkan
    aracın kuyruğu ayrı tek kare olabilir) TEK_KARE 1.4.1 gibi 0.60'ta kalır.
    Kapı kanıtı olmayan olaylar ARAC_GECIS_ESIK'te (0.60) kalır.
    1.4.3 (sahibin kararı 20.11): yönü bilinmeyen kapı olayı (TEK_KARE /
    KAPIDA_KAYBOLDU) puanını MOTOSİKLETTEN (`sinif`, izin en iyi kutusu)
    alıyorsa en az `moto_esik` ister (YOLO11s 0.60; tiny'de None = kural yok).
    19.11'de el arabası iten kişi bu olaylarla 5 kart oldu (0.37-0.52).
    1.4.4 (sahibin kararı 21.11): HER olay türünde — 21.11 18:00:34 / 18:11:24
    iki el arabası "araç girdi, kapıda görülmedi" kartı oldu (motosiklet 0.61
    / 0.56); eşik de 0.70 (YOLO11s profili).
    1.4.6 B (sahibin kararı 25.11): kapı olayının kartı en az `kart_esik`
    (YOLO11s 0.75) — 23–24.11'de araç olmayan 16 kart 0.32–0.73, gerçek
    araçlar ≥ 0.84. Motosiklet bugünkü kuralında (moto_esik) kalır.
    """
    kapi = False
    if tur == "TEK_KARE" and komsu:
        esik = arac_gecis_esik
    elif tur in ("GIRDI", "CIKTI", "KAPIDA_KAYBOLDU", "TEK_KARE"):
        esik, kapi = arac_esik, True
    else:
        esik = arac_gecis_esik
    if moto_esik is not None and sinif == arac.MOTOSIKLET:
        esik = max(esik, moto_esik)
    elif kart_esik is not None and kapi:
        esik = max(esik, kart_esik)
    return esik


def _yakin_ciftleri(gecis: Gecis) -> list:
    """1.4.8 F6: (kırpık, yakın) çiftleri — her fotoğraf adayının kendi yakın planı."""
    with gecis.kilit:
        ciftler = [(v[1], v[4]) for v in (*gecis.en_iyi.values(), *gecis.net.values())
                   if len(v) > 4]
        if gecis.kutulu is not None and len(gecis.kutulu) > 4:
            ciftler.append((gecis.kutulu[1], gecis.kutulu[4]))
    for k, y in (("bolum_kirpik", "bolum_yakin"), ("arac_kirpik", "arac_yakin")):
        ciftler.append((getattr(gecis, k, None), getattr(gecis, y, None)))
    return ciftler


# 1.4.11 (25.12 17:01, bira kasasındaki "TUBORG"): tahmini çıkmayan plaka
# kutusu tek başına araç değildir — araç puanı ister. Gövdesi hiç bulunmayan
# (karanlık) araçta en az bu kadar kutulu kare; kasalar 2-3 karede kutulandı.
TAHMINSIZ_KUTU_EN_AZ = 4


def iz_karari(gecis: Gecis, **kw) -> tuple[list[Gonderim], list[str]]:
    """
    1.4.8 F6: _iz_karari + her gönderimin yakın planı. Yakın plan fotoğrafın
    KENDİ karesininki (kırpık nesnesinin kimliğiyle eşlenir): başka karenin ya
    da başka metnin aracı asla. Eşi yoksa None.
    """
    gonder, satirlar = _iz_karari(gecis, **kw)
    if not gonder:
        return gonder, satirlar
    ciftler = _yakin_ciftleri(gecis)
    with gecis.kilit:
        gitti = list(gecis.gonderilen_kareler)
    son = gecis.son_kirpik

    def yeni(kirpik):
        # 1.4.8 F7: bu izden zaten gönderilmiş kare → aracın son karesi
        # (yoksa ya da o da gönderilmişse eskisi; fotoğrafsız gitmez).
        if (kirpik is not None and any(kirpik is k for k in gitti)
                and son is not None and not any(son is k for k in gitti)):
            return son
        return kirpik

    def yakini(kirpik):
        if kirpik is None:
            return None
        return next((y for k, y in ciftler if k is kirpik and y is not None), None)

    sonuc = []
    for g in gonder:
        k = yeni(g.kirpik)
        sonuc.append(g._replace(kirpik=k, yakin=yakini(k)))
    return sonuc, satirlar


# 1.4.8 F7: bir izin en çok bu kadar gönderilmiş karesi hatırlanır.
GONDERILEN_KARE_EN_COK = 4


def foto_gonderildi(gecis: Gecis, gonderimler) -> None:
    """
    1.4.8 F7 (sahibin kararı 01.12; 35HIZ21: 04:54 içeride sorusu ile 04:59
    ÇIKTI aynı fotoğrafı taşıdı): mesaj GERÇEKTEN gönderildiğinde çağrılır
    (kopru.iz_gonder, kopru.iceride_sor) — iz_karari yan etkisizdir. Gönderilen
    kareler hatırlanır ve fotoğraf seçimi baştan başlar: sonraki mesajın
    fotoğrafı o metnin bundan SONRAKİ emin karelerinden en büyük araç, plaka
    kutulu kartta sonraki kutulu kare; yoksa aracın son karesi. Oylama
    (gecis.oylama) değişmez — yalnızca fotoğraf adayları.
    """
    kareler = [g.kirpik for g in gonderimler if getattr(g, "kirpik", None) is not None]
    if not kareler:
        return
    with gecis.kilit:
        gecis.gonderilen_kareler = (gecis.gonderilen_kareler + kareler)[-GONDERILEN_KARE_EN_COK:]
        gecis.en_iyi = {}
        gecis.net = {}
        gecis.kutulu = None


def _iz_karari(gecis: Gecis, *, olay_zamani, son_gonderilen: list, simdi: float,
              arac_gecis_esik: float, personele: bool = False, tek_kapi: bool = False,
              iceride: bool = False, plaka_sart: bool = False,
              kapi_olayi: bool = False, giris: bool = False,
              baska_izde=frozenset(), taze_sn: float | None = None,
              cikis: bool = False, isik_bozuk: bool = False,
              yuruyen=frozenset()) -> tuple[list[Gonderim], list[str]]:
    """
    1.4.0: BİR izin (aracın) kararı — izci "girdi / çıktı / durdu" dediğinde.
    Zaman OLAYIN anıdır (kapıdan çıktığı / son görüldüğü an), plakanın ilk
    okunduğu an değil: saatlerce duran aracın çıkışı eski zamanla gitmesin.

      · Tek emin plaka → PLAKA (60 sn kuralı geçişteki gibi).
      · Bir izde iki FARKLI emin plaka → iki araç karışmış olabilir: personele,
        plaka GÖNDERİLMEZ (yanlış araca bilet olmasın).
      · Emin plaka yok, belirsiz okuma (ya da okunamayan plaka kutuları) →
        tahminle personele.
      · Plaka hiç görülmedi: araç puanı ≥ arac_gecis_esik ise personele (en
        iyi göründüğü kareyle), değilse yalnızca kayıt.
    `personele`: emin plaka da olsa personele (ısınmada kapıda olan araç —
    dışarıdan mı geldi bilinmez); plaka tahmin olarak gider.
    1.4.3 `tek_kapi` (sahibin kararı 17.11): `personele` olayın emin plakası
    tek kapıda kart OLMAZ — PLAKA, yön ipucusuz, `yon_bilinmiyor` işaretli
    gider (sunucu bilet durumundan karar verir; 60 sn kuralı aynen). Belirsiz
    ve plakasız araç yine kart.
    1.4.3 `iceride` (sahibin kararı 18.11): içeride sorusu — emin plaka, az
    önce ÇIKTI ipucuyla gönderilmiş kayda takılmaz (`_yeni_gitti`).
    1.4.6 A `kapi_olayi` (sahibin kararı 24.11): olay kapıdan GİRDİ / ÇIKTI —
    emin plaka da tahmin de az önceki içeride sorusuna (ICERIDE kaydı)
    takılmaz; GİRDİ / ÇIKTI / ipucusuz kayıt eskisi gibi engeller.
    1.4.5 `plaka_sart` (B, IZ_ONAY; sahibin kararı 22.11): kart ancak bir
    plaka OKUNDUYSA (emin ya da tahmin) — plakasız ya da kutusu okunamayan
    araç kart olmaz, kayıt satırı yazılır (köprü yalnızca TEK_KARE'de verir).
    1.4.8 N4 `baska_izde`: başka canlı izin, o izde bu izden ÖNCE okunmuş
    plakaları (kopru.baska_izin_plakalari) — bu izin oyunda yok sayılır.
    1.4.8 N5 `taze_sn` (yalnızca içeride sorusu): olaydan önceki `taze_sn`
    saniyede okunmamış plaka yok sayılır; hiç plaka kalmazsa sorulmaz.
    1.4.11 `cikis`: olay çıkış ya da kapıda kayboluş — tek görünümlü, uzak
    (PLAKA_EN_AZ_PX'ten dar) plaka bilet kapatmaz; kartta varsa aracın öteki
    okuması tahmin olur. `yuruyen`: az önce yer değiştirdiği görülen plakalar
    (takip.yuruyen_plakalar) — onlar park etmiş aracın değildir, kural dışı.
    1.4.11 `isik_bozuk`: görüntü bantlıyken (takip.IsikBandi) her olayda
    `plaka_sart` geçerlidir: plakası okunmayan araç kart olmaz.
    Kayıt satırlarına plaka YAZILMAZ.
    """
    plakasiz_ret = (gunluk.ISIK_BOZUK_ISARETI if isik_bozuk
                    else gunluk.TEK_KARE_ONAYSIZ_ISARETI if plaka_sart else None)
    satirlar: list[str] = []
    giris_tek: set[str] = set()
    giris_tek_ret = False                                      # 1.4.9
    giris_esik = plaka.GIRIS_TEK_ESIK
    with gecis.kilit:
        oy = gecis.oylama
        baska = set(baska_izde) & (set(oy._okumalar) | set(oy._tahminler))
        eski: set[str] = set()
        if iceride and taze_sn is not None:
            eski = oy.eskiler(olay_zamani - timedelta(seconds=taze_sn))
        if baska or eski:
            oy = oy._sabitsiz(baska | eski)
        k = oy.karar()
        # 1.4.8 F3c (sahibin kararı 30.11): GİRDİ olayında (yönü bilinen,
        # personele değil) tek görünüm 0.95 yeter.
        if giris and not personele:
            giris_esik = gecis.oylama.giris_tek_esik            # 01.12: ayar
            kg = oy.karar(giris_esik)
            giris_tek = {e.metin for e in kg.eminler} - {e.metin for e in k.eminler}
            # 1.4.9: bir kare iki kırpıntıda farklı okunduysa tek görünüme
            # güvenilmez (sahada 4 tek görünümlü girişin 3'ünde vardı).
            if giris_tek and gecis.teshis.uyusmadi:
                giris_tek, giris_tek_ret = set(), True
            if giris_tek:
                k = kg
        en_iyi = dict(gecis.en_iyi)
        net = dict(gecis.net)
        son_okuma = {m: o.get("son") for m, o in oy._okumalar.items()}   # 1.4.8 N6
    arac_max = getattr(gecis, "arac_max", None)
    # 1.4.8 N2: plakasız kartın fotoğrafı son hareket bölümünden, yoksa ömrün en iyisi.
    arac_kirpik = getattr(gecis, "bolum_kirpik", None)
    if arac_kirpik is None:
        arac_kirpik = getattr(gecis, "arac_kirpik", None)
    foto = _foto(gecis)

    def tahmin_foto(metin, yoksa):
        """1.4.11: tahminli kartın fotoğrafı tahminin kendi (en net) karesi."""
        return net.get(metin, (None, yoksa))[1]
    if giris_tek_ret:
        satirlar.append(f"[i] {GIRIS_TEK_RET_SATIRI}")           # 1.4.9
    if getattr(k, "sabit", 0):
        satirlar.append(f"[i] {SABIT_PLAKA_SATIRI}")             # 1.4.8 F3b
    if getattr(k, "gecen", 0):
        satirlar.append(f"[i] {GECEN_PLAKA_SATIRI}")             # 1.4.8 N6
    if baska:
        satirlar.append(f"[i] {BASKA_IZ_PLAKA_SATIRI}")          # 1.4.8 N4
    if eski and not k.eminler:
        satirlar.append(f"[i] {gunluk.ICERIDE_ESKI_PLAKA_ISARETI}")  # 1.4.8 N5
        return [], satirlar

    if len(k.eminler) >= 2:
        kendi = oy.kendi_plakasi({e.metin for e in k.eminler})
        if kendi is not None:                                  # 1.4.11
            satirlar.append(f"[i] {KENDI_PLAKA_SATIRI}")
            k = k._replace(eminler=[e for e in k.eminler if e.metin == kendi])
    if len(k.eminler) >= 2:
        # 1.4.8 N6 (01.12 15:39, 35DGJ457): tahmin EN SON okunan plaka, fotoğraf
        # plakasız kart gibi son hareket bölümünün karesi (N2) — çıkan araç;
        # ilk plakanın karesi 15:19'da önünden geçen RAV4'ü gösteriyordu.
        e = max(k.eminler, key=lambda x: (son_okuma.get(x.metin) is not None,
                                          son_okuma.get(x.metin) or 0))
        satirlar.append(f"[i] {IKI_PLAKA_SATIRI}")
        # 1.4.7 F1: iki plakalı izin kartı güven taşımaz (28.11 15:59 35AOL140:
        # ilk plakanın 1.00'ı sunucunun tahmin kuralıyla bilet kapattı).
        return [Gonderim("OKUNAMADI", None, e.metin, None, olay_zamani,
                         arac_kirpik if arac_kirpik is not None
                         else en_iyi.get(e.metin, (None, foto))[1])], satirlar
    if k.eminler:
        e = k.eminler[0]
        if e.birlesik:
            satirlar.append(f"[i] {BIRLESIK_ISARETI}")
        if e.metin in giris_tek:
            satirlar.append(f"[i] {GIRIS_TEK_GORUNUM_SATIRI} {giris_esik:.2f} ile emin sayıldı")
        if k.belirsiz is not None:
            satirlar.append("[i] emin plakanın yanındaki belirsiz okuma yok sayıldı")
        if personele and not tek_kapi:
            return [Gonderim("OKUNAMADI", None, e.metin, e.guven, olay_zamani,
                             en_iyi.get(e.metin, (None, foto))[1])], satirlar
        if _yeni_gitti(e.metin, son_gonderilen, simdi, yalniz_emin=True, cikti_haric=iceride,
                       iceride_haric=kapi_olayi):
            satirlar.append(f"[i] {AYRILIS_ISARETI} (60 sn içinde aynı plaka)")
            return [], satirlar
        if (cikis and oy.tek_uzak(e.metin, PLAKA_EN_AZ_PX)          # 1.4.11
                and e.metin not in yuruyen):
            satirlar.append(f"[i] {UZAK_PLAKA_SATIRI}")
            b = oy._sabitsiz({e.metin}).karar().belirsiz
            t, g = (b.tahmin, b.guven) if b else (None, None)
            return [Gonderim("OKUNAMADI", None, t, g, olay_zamani, tahmin_foto(
                t, arac_kirpik if arac_kirpik is not None else foto))], satirlar
        if personele:
            satirlar.append(f"[i] {YON_BILINMIYOR_ISARETI}")
        return [Gonderim("PLAKA", e.metin, None, None, olay_zamani,
                         en_iyi.get(e.metin, (None, foto))[1],
                         yon_bilinmiyor=personele,
                         tek_gorunum=e.metin in giris_tek)], satirlar
    puan = "?" if arac_max is None else f"{arac_max:.2f}"
    puan += sinif_eki(getattr(gecis, "arac_sinif", None))          # 1.4.3
    if k.belirsiz is not None:
        if not personele and _yeni_gitti(k.belirsiz.tahmin, son_gonderilen, simdi,
                                         iceride_haric=kapi_olayi):
            satirlar.append(f"[i] {AYRILIS_ISARETI} (60 sn içinde aynı plaka)")
            return [], satirlar
        if k.belirsiz.tahmin is None and not (
                k.kutulu_kare >= TAHMINSIZ_KUTU_EN_AZ if arac_max is None
                else arac_max >= arac_gecis_esik):                              # 1.4.11
            satirlar.append(f"[i] {PLAKASIZ_ISARETI} ({k.kutulu_kare} kutulu kare, okunamadı) — "
                            f"{ARAC_YOK_ISARETI} (araç {puan})")
            return [], satirlar
        if plakasiz_ret and k.belirsiz.tahmin is None:
            satirlar.append(f"[i] {plakasiz_ret} (plaka kutusu okunamadı, "
                            f"araç {puan})")
            return [], satirlar
        return [Gonderim("OKUNAMADI", None, k.belirsiz.tahmin, k.belirsiz.guven,
                         olay_zamani, tahmin_foto(k.belirsiz.tahmin, foto),
                         tek_kare_emin=bool(getattr(k.belirsiz, "tek_kare_emin", False)))
                ], satirlar
    if arac_max is not None and arac_max >= arac_gecis_esik:
        if plakasiz_ret:
            satirlar.append(f"[i] {plakasiz_ret} (araç {puan})")
            return [], satirlar
        satirlar.append(f"[i] {PLAKASIZ_ARAC_ISARETI} — personele (araç {puan})")
        return [Gonderim("OKUNAMADI", None, None, None, olay_zamani,
                         arac_kirpik if arac_kirpik is not None else foto)], satirlar
    satirlar.append(f"[i] {PLAKASIZ_ISARETI} ({k.kutulu_kare} kutulu kare) — "
                    f"{ARAC_YOK_ISARETI} (araç {puan})")
    return [], satirlar
