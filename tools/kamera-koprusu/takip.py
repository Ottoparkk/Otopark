# -*- coding: utf-8 -*-
"""
Araç izleme (köprü 1.4.0): her aracı kareler boyunca izler, araç başına BİR
kez karar verir.

Neden: 1.3.x kararı "geçiş" başına veriyordu — kırpıntıda herhangi bir
hareket bir geçiş açıyordu. Sahada (2026-11-08 öğle) 75 dakikada 13 plaka
gönderildi ama 17 "Çözülmemiş kayıt" açıldı (13 saniyede 4): otopark içinde
dur-kalk eden, park eden araçların her kıpırtısı yeni bir geçişti. Personelin
park etmiş bir aracı kaydırması ise o aracın biletini "çıkış" diye
kapatabiliyordu.

Nasıl: araç bulucunun (YOLOX) kutuları kareden kareye eşleştirilir (iz);
plaka kutusu içinde durduğu araca yazılır; her izin kendi oylaması vardır
(okuma.Gecis). KAPI ALANI çizilmişse:
  · GİRDİ  — iz kapı alanında DOĞDU (dışarıdan geldi) ve otoparka geçti;
             karar araç durunca / kaybolunca / en geç 30 sn sonra.
  · ÇIKTI  — iz otoparktan kapı alanına geldi ve ORADA, hareket ederken,
             resmin kenarına giderek kayboldu.
  · Otopark içindeki hareket SAYILMAZ (kayda "içeride" yazılır).
Kapı alanı yoksa: araç yeterince yol alıp durunca ya da hareket ederken
kaybolunca karar (her hareket bölümünde bir kez).

Sahada ölçülenler (2026-11-08, 180 gerçek fotoğraf): DURAN aracın kutusu
gürültüyle IoU 0.85'e kadar oynar, çapası köşegenin %3'ü kadar kayar; bu
yüzden "duruyor" ve "yeni görünüm" kutuya değil aracın PİKSELLERİNE bakar
(köprünün DURGUN_ESIGI'si, kurulumda ölçülen). Kenardan giren araç yarısı
görünür olunca bulunur (puan ≥ 0.35) — kapı alanı en az bir araç boyu
derin çizilmeli.

Saf mantık: kamera, iş parçacığı yok. Plaka yazımı (`yaz`) ve izin oylama
kabı (`yeni_gecis`) dışarıdan verilir (köprüde okuma.plakalari_yaz /
okuma.Gecis); testler sahtelerini verir.
"""
from __future__ import annotations

import contextlib
import math
from collections import deque
from typing import NamedTuple

import cv2
import numpy as np

import arac
import esles
import gunluk
import plaka

# ---------------------------------------------------------------- sabitler ---

ESLES_IOU = 0.30          # tahmin edilen kutuyla bu kadar örtüşen kutu aynı araç
# 1.4.5 C (BYTE_ESLES, sahibin kararı 22.11): araç izcisi ByteTrack gibi eşler —
# önce yüksek puanlı kutular (≥ doğum eşiği), sonra düşükler yalnızca artan
# izlere; her turda EN İYİ bire bir atama (açgözlü değil) ve Kalman tahmini.
# Köprü kopru-ortak.json'daki BYTE_ESLES'i verir; bu, verilmezse.
BYTE_ESLES = True
MERKEZ_KAT = 0.6          # örtüşmeyen: merkez ≤ köşegen × bu ve alan oranı ALAN_ORAN içinde
ALAN_ORAN = (0.5, 2.0)
KOPYA_IOU = 0.5           # eşleşmiş bir kutuyla bu kadar örtüşen aday yeni iz açmaz
KAYIP_KARE = 3            # en az bu kadar ÖLÇÜLEN karede görülmedi …
KAYIP_SN = 1.5            # … ve en az bu kadar süre: iz kayıp
DIKIS_SN = 4.0            # kayıp iz bu süre içinde yakında yeniden görülürse aynı iz
DIKIS_KAT = 1.0           # dikiş: merkez ≤ köşegen × bu (son yere ya da hızla tahmin edilen yere)
DIKIS_TAHMIN_SN = 2.0     # görünmez aracın yeri hızıyla en çok bu kadar ileri tahmin edilir
DIKIS_ALAN = (0.4, 2.5)
GENC_IZ = 3               # 1.4.11: en çok bu kadar kez görülmüş iz: zayıf kutu boyunu belirlemez
# 1.4.11 (18.12 13:26): kapıda duran araç başka bir aracın arkasında
# kaldıysa karar, yeri açılıp DIKIS_SN geçene dek bekler (en çok bu kadar).
ORTULU_ORAN = 0.5         # son kutusunun en az bu payı başka aracın kutusunun altında
ORTULU_EN_COK_SN = 30.0
# 1.4.11: kutu, duran başka bir aracın yerinin en az bu payını içine alıyorsa ve o
# yer kutunun en az bu kadarıysa puan arkadaki aracın olabilir.
ARKADAKI_PAY, ARKADAKI_BOY = 0.8, 0.2
# 1.4.11 (22.12 16:11): bir saniyede en az iki kat büyüyüp kapıya uzanan (ya da
# küçülüp duran bir aracın yerine oturan) kutu başka araçtır.
YERI_IOU, YERI_KAT, YERI_SN = 0.6, 2.0, 1.0
# 1.4.11 (18.12 21:17): son kutusu son 10 sn'deki ortancasından bu kadar geniş
# olan ve onu kaplayan iz çıkmadı, şişti (gerçek çıkışlarda en çok 1,29).
SISME_KAT, SISME_SN, SISME_KARE = 1.5, 10.0, 5
# 1.4.11 (22.12 20:56): kapıda görülmeden "giren" iz, en az bu kadar ortak
# karenin hepsinde bir aracın altında ve onun genişliği içindeyse yansımadır.
YANSIMA_KARE, YANSIMA_PAY = 3, 0.9
KAPANAN_YERINDE = 0.8     # küçük kutu bu payıyla içindeyse "o yerde" (önü kapanan, ardında görünen)
# 1.4.11 (22.12 15:59): görüntüyü boydan boya, eninin de bu payından
# çok kaplayan araç (kamyon). Bulucu onu ara ara görmez (en uzunu 32 sn): kapıda
# daralmadan kaybolduysa bu kadar beklenir.
KOCA_EN, KOCA_BOY = 0.45, 0.95
KOCA_BEKLE_SN = 60.0
# 1.4.11 (24.12 19:57, 25.12 10:25): kenarda, sonraki en geniş hâlinin en çok bu
# payı kadar görünerek doğan araç resme YENİ giriyor; kenardan bu kadar karede
# ayrıldıysa bütünüyle girdi.
GIRIP_DOGUM_PAY = 0.5
GIRIP_SERBEST_KARE = 2
# 1.4.11 (25.12 12:49, 16:43 kamyonlar): son kutusu görüntünün bu payını kaplayan
# araç (iki kamyonda 0,96 ve 0,98; giren otomobillerde en çok 0,84).
KAPLADI_PAY = 0.9
KAPLADI_SN = 0.8          # … son bu kadar sn'de (son karede bir parçası bulunmuş olabilir)
# 1.4.11: kapıda beklerken izi yenilenen araç kenarda en az bu genişlikte doğar
# (ölçülen 0,24 ve 0,30); daha darı çıkan aracın kuyruğudur.
BEKLEYEN_EN_AZ = 0.15
# … ve doğduğu yerde (kutusunun bu payında) o an görünmeyen bir araç yoktu:
# park etmiş aracın önü açılırken de dar bir iz doğar.
GIRIP_YER_PAY = 0.5
# 1.4.11 (23.12 12:03): görüldüğü HER karede kutusunun bu payı aynı aracın kutusunun
# içinde olan iz o aracın parçasıdır (gölge): başka yerde görülen kutu ona bağlanmaz.
GOLGE_ORAN = 0.5
# 1.4.11 (25.12 17:52-18:00): lamba titremesi görüntüyü kayan koyu bantlarla
# doldurdu; bulucu boş avluda "araç" gördü, on yanlış kart açıldı. Satır
# boydan boya eşit kararıp aydınlanması: olağan sahnelerde (beş gün, 22 klip,
# görüntüyü kaplayan kamyonlar dahil) 10 sn'lik ortancası en çok 0,17, bantta 7,8.
ISIK_BANT_ESIK = 1.0
ISIK_BLOK = 8             # satır bu kadar parçaya bölünür; parçaların HEPSİ aynı yöne değişmeli
ISIK_BANT_SN = 10.0
ISIK_EN_AZ_OLCUM = 20
ISIK_HATIR_SN = 60.0      # bantlar kesildikten sonra da bu kadar (o izler sürüyor olabilir)
# 1.4.11 (25.12 18:23): emin plaka bu süre içinde bir buçuk genişlikten
# uzak iki yerde okunduysa aracı yürüyor (park etmiş aracınki yerinde durur).
YURUYEN_SN = 15.0
PARK_IOU = 0.5            # duruyorken kaybolan araç bu kadar örtüşen yerde doğarsa o araçtır
PARK_SN = 1800.0
PARK_EN_COK = 50
DURAN_SN = 2.0            # bu süre boyunca pikselleri değişmeyen araç duruyor
DURAN_IOU = 0.6           # … ve kutusu (titreme payıyla) yerinde: ölçülen en kötü 0.845
TAHMIN_SN = 1.0           # bundan uzun aradan sonra hızla tahmin yapılmaz
ADIM_KAT = 1.5            # 1.4.1 hız kuralı: geriye / ileriye en çok bu kadar ölçülmüş adım
TEK_KARE_ORTUSME = 0.10   # 1.4.1 tek kare: başka kutuyla kendi alanının bu payından çok örtüşen "hareketli" değil
ISINMA_KARE = 2           # açılış / yeniden bağlanma: bu karelerde görülen araç "eski"
GIRIS_KARE = 2            # kapının dışında art arda bu kadar kare: kapıdan çıktı
GIRIS_TAVAN_SN = 30.0     # kapıdan çıkıp hiç durmayan araç için en geç karar
GIRIS_PLAKASIZ_SN = 300.0 # 1.4.11: kapıda bekleyen, plakası henüz hiç görülmeyen araç
KAPIDA_BEKLEME_SN = 60.0  # kapı alanında bu kadar duran araç: uyarı (alan yanlış çizilmiş olabilir)
# 1.4.2 (A4): kapı alanı en çok bu kadar önce, izlenen hiçbir aracın
# açıklamadığı biçimde kıpırdadıysa kapının dibinde DURURKEN doğan araç
# kapıdan gelmiştir (sahada 11.11 19:08).
KAPI_GECIS_SN = 3.0
EN_AZ_YOL = 0.30          # kapısız kipte bir hareket bölümü: çapa ≥ köşegen × bu
KENAR_PX = 2.0            # kutu kırpıntının kenarına bu kadar yakınsa kenara değiyor
KENAR_KARE = 3            # son bu kadar ölçülen karede kenara değdiyse "kenardan çıkıyordu"
IZ_EN_COK = 20
YEREL_EN_AZ = 6           # yerel farkın gri görüntüdeki en küçük bölgesi (piksel)
# Sahipsiz plaka izi: plaka küçük, kare başına kendi boyunun katları kadar kayar.
PLAKA_MERKEZ_KAT = 3.0
PLAKA_ALAN_ORAN = (0.33, 3.0)
PLAKA_PAY = (0.05, 0.25)  # plaka → araç: önce %5, bulunamazsa %25 genişletilmiş kutu
PLAKA_ALT = 0.4           # plaka merkezi kutunun alt %60'ındaysa öncelikli
BELIRSIZ_ORAN = 1.3       # iki aday alan oranı bundan küçükse: hangisi bilinmez
# 1.4.5 A: bir geçiş = bir karar (Gecitci; 1.4.3'ün Emici'sinin yerine).
# Değerler benim seçimim (sahibin kararı yalnızca kuraldır), sahada ayarlanır.
TUTMA_EN_COK_SN = 40.0    # kart adayı, aynı geçişteki kararsız izi en çok bu kadar bekler
EMME_HAFIZA_SN = 60.0     # ele alınmış karar bu kadar hatırlanır
GECIT_ICERME = 0.5        # aynı karede: küçük kutunun en az bu payı büyüğün içinde …
GECIT_COGUNLUK = 0.5      # … ikisinin birlikte görüldüğü karelerin en az bu payında
GECIT_ARA_SN = 2.0        # baş / kuyruk: biri kaybolduktan en çok bu kadar sonra öteki doğdu
GECIT_TERS_PARCA_GORUNUM = 4   # 1.4.7 F8: çıkanın kutusunda doğan bu kadar görünümlük GİRDİ ikizdir
GECIT_IKIZ_SN = 25.0      # 1.4.6 C: kararın ardından bu kadar içinde doğan plakasız kapıda kaybolan
GECIT_YER_PAY = 0.25      # baş / kuyruk: küçüğün merkezi büyüğün bu kadar genişletilmişinde
GECIT_YURUME = 0.02       # bu kadardan (kutu köşegeni payı) az kayan kutu "yürümüyor"
GECMIS_ILK = 40           # izin ilk bu kadar kutusu (mono, kutu) saklanır …
GECMIS_SON = 120          # … ve son bu kadar (ayni_gecis'in "aynı karede" bakışı)
# 1.4.8 N1 (29.11 22:54, 34PJY918): plaka devri. Plakasız yeni araç izi, doğduğu
# karede kutusunun merkezi TEK bir emin plakalı izin (DEVIR_PAY genişletilmiş)
# kutusundaysa, o iz yürüyorsa ya da en çok DEVIR_HAREKET_SN önce durduysa ve
# yeni izin doğumundan sonra DIKIS_SN'den uzun görülmediyse, yeni izin çıkışı
# (CIKTI / KAPIDA_KAYBOLDU) o izin plakasıyla verilir. Uzun park etmiş aracın
# plakası yanından geçene geçmez (biletini kapatırdı).
DEVIR_PAY = 0.25
DEVIR_HAREKET_SN = 10.0
DEVIR_OLAYLARI = ("CIKTI", "KAPIDA_KAYBOLDU")
# 1.4.8 N3 (30.11 19:52, sarı araç beyaz 35EC8009'un hemen ardından): emin
# plakalı iz kapının hemen üstünde düştü (kadraj kenarında kutusu yarıya indi,
# DIKIS_ALAN'ın altında — izci dikmedi), kapıda tek karelik plakasız kuyruk
# doğdu (TEK_KARE, gönderim yok), bilet açık kaldı. Kapı alanında doğan
# plakasız iz, doğduğu karede görülmeyen TEK bir emin plakalı iz — DIKIS_SN
# içinde görülmüş, dikişin uzaklığında (son yeri ya da hızla tahmin edilen
# yeri, alan oranı aranmaz), KAPIYA DOĞRU yürüyen, uzun park etmemiş — varsa
# o izin plakasını alır ve olayı ÇIKTI olur. Belirsizse bugünkü gibi sessiz.
KUYRUK_OLAYLARI = ("TEK_KARE", "KAPIDA_KAYBOLDU", "CIKTI")
YONSUZ_OLAYLAR = ("TEK_KARE", "KAPIDA_KAYBOLDU", "ESKI_GIRDI", "KENARDAN_CIKTI")
YONLU_OLAYLAR = ("GIRDI", "CIKTI")


class Olcum(NamedTuple):
    """Bir karenin iki modelden sonucu. araclar / plakalar None = ölçülmedi."""
    no: int
    mono: float
    zaman: object
    kirpik: np.ndarray
    gri: np.ndarray                  # 160×120 gri (köprünün hareket ölçüsü)
    araclar: list | None             # [AracKutu]
    plakalar: list | None            # [(plaka.Kutu, kutuyu_oku sonucu | okuma.Kesik | None)]
    # 1.4.3 (PARK_GORUNUR): köprünün hareket tetiğinin (maskeli) grisi —
    # `gri` maskesizken degisti() bununla karşılaştırır. None = gri'nin kendisi.
    tetik_gri: np.ndarray | None = None
    # 1.4.8 F6: `kirpik`in küçültülmemiş hâli (okuma.Is.tam) — aracın yakın
    # planı buradan kesilir. None = küçültülmedi ya da PLAKA_TAM=0.
    tam: np.ndarray | None = None


# 1.4.8 F6 (sahibin kararı 01.12): uygulamanın küçük fotoğrafı aracın yakın
# planı — iz kutusu + %10, tam çözünürlükten, en çok YAKIN_EN_COK px (gönderilen
# fotoğrafın sınırı, kopru.KANIT_MAX_KENAR). Yalnızca bir kare en iyisi
# olduğunda kesilir (~1 ms); başka kare bedel ödemez.
YAKIN_PAY = 0.10
YAKIN_EN_COK = 1280


def arac_yakini(tam, kutu, kirpik) -> np.ndarray | None:
    """
    Aracın yakın planı: `kutu` (x1, y1, x2, y2) `kirpik`in pikselinde; kesim
    `tam`dan (yoksa `kirpik`ten) iki boyutun oranıyla. Kadraja kırpılır, uzun
    kenarı YAKIN_EN_COK'u aşarsa küçültülür. Kutu boşsa None.
    """
    kaynak = tam if tam is not None else kirpik
    if kaynak is None or kirpik is None or kutu is None:
        return None
    kh, kw = kirpik.shape[:2]
    h, w = kaynak.shape[:2]
    ox, oy = w / kw, h / kh
    x1, y1, x2, y2 = (float(v) for v in kutu[:4])
    px, py = (x2 - x1) * YAKIN_PAY, (y2 - y1) * YAKIN_PAY
    a1, b1 = max(0, int((x1 - px) * ox)), max(0, int((y1 - py) * oy))
    a2, b2 = min(w, int(math.ceil((x2 + px) * ox))), min(h, int(math.ceil((y2 + py) * oy)))
    if a2 <= a1 or b2 <= b1:
        return None
    parca = kaynak[b1:b2, a1:a2]
    uzun = max(parca.shape[:2])
    if uzun <= YAKIN_EN_COK:
        return parca.copy()
    k = YAKIN_EN_COK / uzun
    return cv2.resize(parca, (max(1, round(parca.shape[1] * k)), max(1, round(parca.shape[0] * k))),
                      interpolation=cv2.INTER_AREA)


class Olay(NamedTuple):
    # GIRDI | CIKTI | ESKI_GIRDI | KAPISIZ | ICERIDE | GERI_DONDU | KAPIDA_BEKLIYOR
    # | TEK_KARE (1.4.1: kapıda yalnızca bir karede görülen hareketli araç → personele)
    # | KAPIDA_KAYBOLDU (1.4.2: kapıda kaybolan, kararsız, hareketli araç → personele)
    tur: str
    iz: "Iz"
    zaman: object


# İzcinin verebileceği bütün olay türleri: köprünün iki yeri (canlı döngü ve
# --plaka) her birinin adını bilmeli (test_kurulum denetler).
OLAY_TURLERI = ("GIRDI", "CIKTI", "ESKI_GIRDI", "KAPISIZ", "ICERIDE", "GERI_DONDU",
                "KAPIDA_BEKLIYOR", "TEK_KARE", "KAPIDA_KAYBOLDU", "KENARDAN_CIKTI")


def _sayildi(olaylar: list[Olay]) -> list[Olay]:
    """Her olayın izine işler (kararsız biten iz = hiç olayı olmayan iz)."""
    for o in olaylar:
        o.iz.olay_sayisi += 1
    return olaylar


def _alandakiler(olaylar: list[Olay]) -> list[Olay]:
    """
    1.4.3 (PARK_GORUNUR): çapası hiç kırpma alanına ya da kapıya girmemiş izin
    olayı düşer — modellerin gördüğü alan dışındaki park araçları (kararı
    alana girmiş izler verir). Alan yoksa her iz alandadır: hiçbir şey düşmez.
    """
    return [o for o in olaylar if o.iz.alanda]


def _alt_olcumler(kaynak: list, secilenler: list) -> list:
    """
    1.4.6 L: karenin plaka ölçümlerinden bir ize düşenler — [(sıra, ölçüm)].
    Kaynak okuma.PlakaOlcumleri ise (`olcek`, `kirpiklar`) aynı türde ve aynı
    sırada taşınır (izin plaka kırpığı ve teşhisi); değilse düz liste.
    """
    if not hasattr(kaynak, "kirpiklar"):
        return [olcum for _, olcum in secilenler]
    alt = type(kaynak)(olcum for _, olcum in secilenler)
    alt.olcek = getattr(kaynak, "olcek", 1.0)
    alt.kirpiklar = [kaynak.kirpiklar[i] for i, _ in secilenler]
    alt.tam = getattr(kaynak, "tam", None)            # 1.4.8 F6: aracın yakın planı
    return alt


def _arac_karesini_tasi(kaynak, hedef, bolum: bool = False) -> None:
    """
    İz devrinde (Iz.devral, 1.4.8 N1 plaka devri) kaynak geçişin araç
    kanıtı hedefe: daha iyi araç puanı ve karesi, son kırpık. `bolum`: yeni
    izin hareket bölümü karesi (1.4.8 N2) hedefinkinin yerine geçer — kartın
    fotoğrafı çıkan aracın kendisi.
    """
    for ad in ("arac_kare", "moto_kare"):                          # 1.4.11
        setattr(hedef, ad, getattr(hedef, ad, 0) + getattr(kaynak, ad, 0))
    a_max = getattr(kaynak, "arac_max", None)
    if a_max is not None and (getattr(hedef, "arac_max", None) is None or a_max > hedef.arac_max):
        hedef.arac_max = a_max
        hedef.arac_sinif = getattr(kaynak, "arac_sinif", None)    # 1.4.3
        hedef.arac_kirpik = getattr(kaynak, "arac_kirpik", None)
        hedef.arac_yakin = getattr(kaynak, "arac_yakin", None)    # 1.4.8 F6
    son = getattr(kaynak, "son_kirpik", None)
    if son is not None:
        hedef.son_kirpik = son
    if bolum and getattr(kaynak, "bolum_kirpik", None) is not None:
        hedef.bolum_kirpik = kaynak.bolum_kirpik
        hedef.bolum_yakin = getattr(kaynak, "bolum_yakin", None)  # 1.4.8 F6
        hedef.bolum_arac_max = getattr(kaynak, "bolum_arac_max", None)
        hedef.bolum_yeni = getattr(kaynak, "bolum_yeni", False)


def _merkez(k) -> tuple[float, float]:
    return (k[0] + k[2]) / 2.0, (k[1] + k[3]) / 2.0


def _kosegen(k) -> float:
    return math.hypot(k[2] - k[0], k[3] - k[1])


def _alan(k) -> float:
    return max(0.0, k[2] - k[0]) * max(0.0, k[3] - k[1])


def _kesisim(a, b) -> float:
    return (max(0.0, min(a[2], b[2]) - max(a[0], b[0]))
            * max(0.0, min(a[3], b[3]) - max(a[1], b[1])))


def yerel_fark(a: np.ndarray, b: np.ndarray, k, en: int, boy: int) -> float:
    """İki gri karenin `k` kutusu bölgesindeki ortalama mutlak farkı."""
    gh, gw = a.shape[:2]
    x1, x2 = k[0] * gw / en, k[2] * gw / en
    y1, y2 = k[1] * gh / boy, k[3] * gh / boy
    cx, cy = (x1 + x2) / 2, (y1 + y2) / 2
    w, h = max(x2 - x1, YEREL_EN_AZ), max(y2 - y1, YEREL_EN_AZ)
    a1, a2 = int(max(0, math.floor(cx - w / 2))), int(min(gw, math.ceil(cx + w / 2)))
    b1, b2 = int(max(0, math.floor(cy - h / 2))), int(min(gh, math.ceil(cy + h / 2)))
    if a2 <= a1 or b2 <= b1:
        return 0.0
    return float(np.mean(cv2.absdiff(a[b1:b2, a1:a2], b[b1:b2, a1:a2])))


class IsikBandi:
    """
    1.4.11: görüntüde kayan yatay bantlar var mı. Bant satırı BOYDAN BOYA
    karartır: satırın her parçasının ortancası aynı yöne değişir (en az değişeni
    sayılır). Araç — görüntünün yarısından büyük kamyon da — satırın bir ucunu
    değiştirmez; karenin tümünün aydınlanması bütün satırlarda aynıdır.
    """

    def __init__(self):
        self._onceki: np.ndarray | None = None
        self._olculer: deque = deque()
        self._son_bozuk = float("-inf")

    def kare(self, gri: np.ndarray, mono: float) -> None:
        g, once = gri.astype(np.int16), self._onceki
        self._onceki = g
        if once is None or once.shape != g.shape:
            return
        p = np.stack([np.median(x, axis=1)
                      for x in np.array_split(g - once, ISIK_BLOK, axis=1)], axis=1)
        ayni = (p > 0).all(axis=1) | (p < 0).all(axis=1)
        satir = np.where(ayni, np.sign(p[:, 0]) * np.abs(p).min(axis=1), 0.0)
        satir = np.convolve(satir, np.ones(3) / 3, "valid")
        self._olculer.append((mono, float(np.ptp(satir))))
        while self._olculer[0][0] < mono - ISIK_BANT_SN:
            self._olculer.popleft()
        if (len(self._olculer) >= ISIK_EN_AZ_OLCUM
                and float(np.median([d for _, d in self._olculer])) >= ISIK_BANT_ESIK):
            self._son_bozuk = mono

    def bozuk(self, mono: float) -> bool:
        return mono - self._son_bozuk <= ISIK_HATIR_SN

    def kopma(self) -> None:
        """Önceki görüntüyle karşılaştırılmasın (kopma / yeniden bağlanma)."""
        self._onceki = None


class Iz:
    """Bir aracın (ya da sahipsiz bir plakanın) izi."""

    def __init__(self, no: int, kaynak: str, kutu, o: Olcum, gecis, koken: str,
                 kapidan: bool):
        self.id = no
        self.kaynak = kaynak                 # "arac" | "plaka"
        self.gecis = gecis
        self.kutu = kutu
        self.dogum_kutu = kutu
        self.dogum_mono = o.mono
        self.son_mono, self.son_zaman = o.mono, o.zaman
        self.hiz = (0.0, 0.0)
        self.kacirma = 0
        self.durum = "izleniyor"             # izleniyor | kayip | bitti
        self.koken = koken                   # kapi | yard | eski
        self.kapidan_dogdu = kapidan
        self.gecmis: deque = deque()         # (mono, kutu, gri)
        # 1.4.5 C: Kalman süzgeci (BYTE_ESLES) ve son güncellendiği an.
        self.kf: esles.Kalman | None = None
        self.kf_mono: float | None = None
        self.duruyor = False
        self.durma_bas: float | None = None
        # 1.4.11: son durduğu an ve kutusu; kayıpken en son örtülü görüldüğü an.
        self.durus_mono: float | None = None
        self.durus_kutu = None
        self.yerinde_mono: float | None = None      # durduğu yerde en son görüldüğü an
        self.ortulu_mono: float | None = None
        self.uyarildi = False
        self.gorunum_no = 0
        self.gorunum_capa: tuple | None = None
        self.gorunum_gri: np.ndarray | None = None
        self.disari_kare = 0
        self.disarida_bulundu = False
        self.gecti_mono: float | None = None
        self.gecti_zaman = None
        self.geri_dondu = False
        self.kapida = False
        self.giris_karari = False
        self.cikis_karari = False
        self.bolum_capa: tuple | None = None
        self.bolum_hareketli = False
        self.kenar_son: deque = deque(maxlen=KENAR_KARE)   # son ölçülen karelerde kenara değdi mi
        # 1.4.1: kapıda görülmeyen araç (hız kuralı) ve plaka ↔ araç devri.
        self.dogum_zaman = o.zaman
        self.gorulme = 0                     # kaç ölçülen karede görüldü (doğduğu dahil)
        self.onceki_bosluk: float | None = None   # doğmadan önceki ölçülen kareden beri (sn)
        self.son_adim: tuple | None = None   # (önceki çapa, çapa, sn): son iki görülme
        self.ilk_kacirma_mono: float | None = None  # son görülmeden sonraki ilk ölçülen kare
        self.kapida_gorulmedi = False        # karar hız kuralıyla verildi (kayda yazılır)
        self.isik_bozuk = False              # 1.4.11: olayı görüntü bantlıyken verildi
        self.yuruyen: set[str] = set()       # 1.4.11: olayı sırasında yürüyen plakalar
        self.yerlesik: set[str] = set()      # 1.4.11: girdiyse: o doğmadan önce orada duran plakalar
        self.kenarda_dondu = False           # 1.4.6 J: kenardan girip aynı kenardan döndü
        # 1.4.11: çıkış kenarında doğduysa o kenar(lar); ondan ayrı görüldüğü
        # kareler ve ilkinin saati; en geniş kutusu. Girip aynı kenardan
        # gittiyse son kararda `girip_cikti_zaman` = girdiği an.
        self.dogum_kenar: set = set()
        self.icinde: set | None = None       # görüldüğü her karede içinde olduğu izler
        self.serbest_kare = 0
        self.serbest_mono = self.serbest_zaman = None
        self.en_genis = kutu[2] - kutu[0]
        self.girip_cikti_zaman = self.giris_zaman = None
        self.sokaktan = False                # girdi derken: çıkış kenarında dar doğmuştu
        # 1.4.2 (A4): doğduğu kareden ÖNCEKİ son "açıklanmamış kapı kıpırtısı"nın anı.
        self.kapi_kipirti_once: float | None = None
        self.plaka_ofset: tuple | None = None    # araç kutusu − plaka kutusu (x1, y1, x2, y2)
        self.sentetik = False                # son kutu plakadan kuruldu (gövde görünmedi)
        self.guclu_kutu = kutu               # 1.4.11: doğum eşiğini geçen son kutusu
        self.yansima = False                 # 1.4.11: bir aracın ıslak zemindeki yansıması
        self.plaka_yazildi = False           # bu izin oylamasına plaka yazıldı
        self.devraldi = False                # bir plaka izinin yerini aldı
        # 1.4.8 N1: doğduğu karede plakasını devralabileceği izler; devraldıysa
        # o izin numarası (kayıt satırı).
        self.devir_adaylari: list = []
        self.kuyruk_adaylari: list = []      # 1.4.8 N3: kapıda doğan kuyruğun adayları
        self.plaka_devri: int | None = None
        self.hareket_bitti_mono: float | None = None   # son hareket bölümünün bittiği an
        self.taze = False                    # yeni doğdu (dikiş / park belleği değil)
        self.dogum_hareketli = False         # doğduğu karede pikselleri bir öncekinden farklı
        self.plaka_kilit = False             # durdu: gövde yeniden görülene dek plaka sürükleyemez
        self.olay_sayisi = 0                 # 1.4.2: bu izin verdiği olaylar (kararsız mı?)
        # 1.4.2 (A3): doğduğunda yanında (bir araç köşegeni, TAHMIN_SN içinde
        # görülmüş) başka bir araç izi vardı — kenardan çıkan aracın kuyruğu olabilir.
        self.dogumda_komsu = False
        self.dogumda_ortulu = False          # 1.4.11: başka bir aracın kapladığı yerde doğdu
        self.birlikte_dogdu = False          # 1.4.11: o karede başka araç da doğdu
        # 1.4.5 A: kutu geçmişi (an, kutu) — ilk GECMIS_ILK ve son GECMIS_SON
        # (Gecitci "aynı geçiş mi" bakar: aynı karelerde iç içe mi, baş / kuyruk mu).
        self.kutular_ilk: list = []
        self.kutular_son: deque = deque(maxlen=GECMIS_SON)
        # 1.4.3 (PARK_GORUNUR): çapası kırpma alanına ya da kapıya girdi mi
        # (alanda) / orada mı doğdu (dogum_alanda). Alan yoksa her yer alandır.
        self.alanda = True
        self.dogum_alanda = True
        # 1.4.7 F4: bu izin plakasız GİRDİ kartının islem_id'si (köprü yazar);
        # sonraki gönderimleri taşır, sunucu (090) bileti kartın saatinden açar.
        self.giris_karti: str | None = None
        # 1.4.9 (55TA530): girişte tek görünümle giden plakanın (islem_id,
        # plaka) çifti — aynı iz bir karakter farklı plakayı olağan kuralla
        # okursa o gönderim düzeltme ister. Bellekte; kayda yazılmaz.
        self.tek_giris: tuple[str, str] | None = None

    def kutu_ekle(self, mono: float, kutu) -> None:
        """1.4.5 A: bu izin bir ölçülen karedeki kutusu (geçmişe)."""
        if len(self.kutular_ilk) < GECMIS_ILK:
            self.kutular_ilk.append((mono, kutu))
        else:
            self.kutular_son.append((mono, kutu))

    def kutu_gecmisi(self) -> list:
        """(mono, kutu) — zaman sırasıyla, tekrarsız (ilk ve son kutular)."""
        return self.kutular_ilk + list(self.kutular_son)

    def tahmin(self, mono: float):
        dt = mono - self.son_mono
        if self.duruyor or dt <= 0 or dt > TAHMIN_SN:
            return self.kutu
        dx, dy = self.hiz[0] * dt, self.hiz[1] * dt
        k = self.kutu
        return (k[0] + dx, k[1] + dy, k[2] + dx, k[3] + dy)

    def devral(self, p: "Iz") -> None:
        """
        1.4.1: karanlıkta yalnızca plakası görülen araç (plaka izi `p`) bir
        lambanın altında gövdesiyle görünür oldu: bu araç izi onun yerini alır.
        Kapı bilgisi (nereden geldi, kapıdan çıktı mı, karar verildi mi) ve
        plaka okumaları (oylama kabı) bu ize geçer — 1.4.0'da plaka izi
        silinir, araç izi otoparkta "yeni doğmuş" sayılır, giriş kaybolurdu.
        """
        g = p.gecis
        _arac_karesini_tasi(self.gecis, g)
        self.gecis = g
        for ad in ("koken", "kapidan_dogdu", "gecti_mono", "gecti_zaman", "geri_dondu",
                   "giris_karari", "cikis_karari", "kapida_gorulmedi"):
            setattr(self, ad, getattr(p, ad))
        self.disarida_bulundu = self.disarida_bulundu or p.disarida_bulundu
        self.alanda = self.alanda or p.alanda          # 1.4.3 (PARK_GORUNUR)
        self.olay_sayisi += p.olay_sayisi
        # Görünüm numarası geri gitmesin: aynı numara iki ayrı görünüm sayılmaz
        # (ihtiyatlı — en kötü bir görünüm eksik sayılır, fazla değil).
        self.gorunum_no = max(self.gorunum_no, p.gorunum_no)
        self.plaka_yazildi = self.plaka_yazildi or p.plaka_yazildi
        self.giris_karti = self.giris_karti or p.giris_karti      # 1.4.7 F4
        self.tek_giris = self.tek_giris or p.tek_giris            # 1.4.9
        self.devraldi = True

    def __repr__(self) -> str:
        return f"Iz({self.id}, {self.kaynak}, {self.koken}, {self.durum})"


class Takipci:
    """
    `en`, `boy`: ölçeklenmiş kırpıntının boyutu (kutuların pikseli). `kapi`:
    kapı alanının köşeleri aynı pikselde (None = kapı kuralı yok).
    `yeni_gecis()`: izin oylama kabı; `yaz(gecis, kirpik, zaman, gorunum,
    olcumler)`: o ize düşen plaka ölçümlerini yazar.
    """

    def __init__(self, en: int, boy: int, kapi=None, *, yeni_gecis, yaz,
                 dogum_esik: float = 0.35, durgun_esik: float = 2.0,
                 kaynak: str = "arac", alan=None, byte_esles: bool | None = None,
                 cikis_kenari=()):
        self.en, self.boy = int(en), int(boy)
        self.kapi = None if kapi is None else np.asarray(kapi, dtype=np.float32).reshape(-1, 1, 2)
        # 1.4.3 (PARK_GORUNUR): kırpma alanının köşeleri aynı pikselde. None =
        # bütün kırpıntı alandır (bugünkü davranış birebir).
        self.alan = None if alan is None else np.asarray(alan, dtype=np.float32).reshape(-1, 1, 2)
        self._yeni_gecis, self._yaz = yeni_gecis, yaz
        self.dogum_esik = float(dogum_esik)
        # 1.4.9 B (CIKIS_KENARI): kırpıntının çıkış sayılan kenarları ("sol", …).
        # Boş = kural kapalı (1.4.8: otoparkta kaybolan "içeride").
        self.cikis_kenari = frozenset(cikis_kenari or ())
        self.durgun_esik = float(durgun_esik)
        self.kaynak = kaynak
        # 1.4.5 C: yalnızca araç izcisi (plaka izcisi bugünkü gibi).
        self.byte_esles = (BYTE_ESLES if byte_esles is None else bool(byte_esles))             and kaynak == "arac"
        self.izler: list[Iz] = []
        self.park: list[tuple] = []
        self._no = 0
        self._isinma = ISINMA_KARE
        self.belirsiz_plaka = 0
        self.tasan_iz = 0
        # 1.4.2 (A2): kararsız biten araç izleri [(iz, "kapı" | "otopark")] —
        # köprü her birine bir kayıt satırı yazar (kararsiz_al).
        self._kararsizlar: list[tuple[Iz, str]] = []
        # 1.4.2 (A4): kapı alanının pikselleri son ölçülen kareye göre değişti ve
        # o karede kapıda izlenen hiçbir iz (araç ya da plaka) yoktu — son anı.
        self._kapi_kipirti_mono: float | None = None
        self.son_gri: np.ndarray | None = None    # son ÖLÇÜLEN karenin grisi
        self._son_olcum_mono: float | None = None  # son ölçülen karenin anı
        self._onceki_gri: np.ndarray | None = None  # bu kareden bir önceki ölçülenin grisi
        self.isik = IsikBandi()                     # 1.4.11
        self._plaka_yeri: deque = deque()           # 1.4.11: emin okumalar (an, metin, x, y, genişlik)
        self._tetik_gri: np.ndarray | None = None   # 1.4.3: son ölçülenin tetik (maskeli) grisi
        if self.kapi is None:
            self._kapi_kutu = None
        else:
            p = self.kapi.reshape(-1, 2)
            self._kapi_kutu = (max(0.0, float(p[:, 0].min())), max(0.0, float(p[:, 1].min())),
                               min(float(self.en), float(p[:, 0].max())),
                               min(float(self.boy), float(p[:, 1].max())))
        kosegen = math.hypot(self.en, self.boy)
        self.kapi_tolerans = max(2.0, 0.005 * kosegen)
        self._giris_payi_taban = 0.02 * kosegen
        self._plakaci = None if kaynak == "plaka" else Takipci(
            en, boy, kapi, yeni_gecis=yeni_gecis, yaz=yaz, dogum_esik=dogum_esik,
            durgun_esik=durgun_esik, kaynak="plaka", alan=alan, byte_esles=False)

    # ------------------------------------------------------------ geometri --

    def _kapi_mesafe(self, capa) -> float:
        """İçeride +, dışarıda − (piksel)."""
        return float(cv2.pointPolygonTest(self.kapi, (float(capa[0]), float(capa[1])), True))

    def _kapida(self, capa) -> bool:
        return self.kapi is not None and self._kapi_mesafe(capa) >= -self.kapi_tolerans

    def _alanda(self, capa) -> bool:
        """
        1.4.3 (PARK_GORUNUR): çapa kırpma alanında ya da kapıda mı (kapının
        payıyla). Frigate'in bölgeleri gibi: alt orta nokta.
        """
        if self.alan is None:
            return True
        nokta = (float(capa[0]), float(capa[1]))
        return (cv2.pointPolygonTest(self.alan, nokta, True) >= -self.kapi_tolerans
                or self._kapida(capa))

    def _capa(self, k) -> tuple[float, float]:
        return (k[0] + k[2]) / 2.0, min(k[3], self.boy - 0.5)

    def _kenarda(self, k) -> bool:
        return (k[0] <= KENAR_PX or k[1] <= KENAR_PX or k[2] >= self.en - KENAR_PX
                or k[3] >= self.boy - KENAR_PX)

    def _kenara_gidiyor(self, iz: Iz) -> bool:
        """Kayıptan önce resmin kenarına değiyordu ya da en yakın kenara gidiyordu."""
        if any(iz.kenar_son) or self._koca(iz.kutu):          # koca: 1.4.11
            return True
        x, y = self._capa(iz.kutu)
        uzak = {(-1, 0): x, (1, 0): self.en - x, (0, -1): y, (0, 1): self.boy - y}
        yon = min(uzak, key=uzak.get)
        hiz = iz.hiz[0] * yon[0] + iz.hiz[1] * yon[1]
        return hiz > 0.02 * _kosegen(iz.kutu)

    # ------------------------------------- 1.4.1: kapıda görülmeyen araç ---
    # Sahada ~3-4 kare/sn: hızlı araç kapı alanını iki kare ARASINDA geçer, ya
    # da bulucu onu kapıda (yarısı görünür, bulanık, karanlık) görmez. Aracın
    # son iki görülmesinden hızı bilinir: bir kare ÖNCESİ (giriş) ya da
    # SONRASI (çıkış) kapı alanından geçiyorsa kapıdan gelmiş / gitmiştir.
    # Pay, "kapıdan çıktı" payının aynısı: frenleyen / hızlanan araçta tahmin
    # birkaç piksel şaşar.

    def _payi(self, k) -> float:
        return max(self._giris_payi_taban, 0.10 * (k[3] - k[1]))

    def _yol_kapiya_degiyor(self, p, q, pay: float) -> bool:
        """p → q doğru parçası kapı alanına (pay içinde) değiyor mu."""
        n = int(min(200, math.dist(p, q) / max(1.0, pay / 2))) + 2
        for i in range(n):
            t = i / (n - 1)
            if self._kapi_mesafe((p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t)) >= -pay:
                return True
        return False

    def _kapidan_geldi_mi(self, z: Iz) -> bool:
        """
        İkinci görülmede: otoparkta DOĞMUŞ araç kapıdan uzaklaşıyor ve bir kare
        önceki yeri (hızıyla) kapı alanında mı. Duran / ağır kalkan araç
        (adım < pay) sayılmaz: kapının dibinde park etmiş, bulucunun o ana dek
        görmediği araç olabilir.
        """
        # Plaka izini devralan araç: nereden geldiği o izden biliniyor
        # (otoparkta izlenmiş plaka = zaten içerideydi).
        if (z.koken != "yard" or z.kapidan_dogdu or z.giris_karari or z.devraldi
                or z.son_adim is None or not z.onceki_bosluk):
            return False
        if z.dogumda_ortulu:
            return False                    # 1.4.11: gelmedi, önü açıldı
        if not z.dogum_alanda:
            # 1.4.3 (PARK_GORUNUR): alan dışında doğan araç (gece farını yakan
            # park aracı) kapıdan geldi sayılmaz.
            return False
        a, b, dt = z.son_adim
        pay = self._payi(z.kutu)
        if math.dist(a, b) < pay or self._kapi_mesafe(b) >= self._kapi_mesafe(a):
            return False
        # Sahne boşken köprü seyrek ölçer (2 sn): doğmadan önceki boşluk uzun
        # olabilir. Geriye en çok ADIM_KAT ölçülmüş adım bakılır.
        g = min(z.onceki_bosluk, ADIM_KAT * dt, TAHMIN_SN)
        geri = (a[0] - (b[0] - a[0]) / dt * g, a[1] - (b[1] - a[1]) / dt * g)
        return self._yol_kapiya_degiyor(geri, a, pay)

    def _kapidan_cikti_mi(self, z: Iz, mono: float) -> bool:
        """
        1.4.6 (sahibin kararı 26.11): kayıp araç ya da plaka izi kapıdan resmin DIŞINA
        çıkmış mı — otoparkta görülmüş, kapıda son görüldüğünde resmin
        kenarına değiyordu (_son_karar'ın kapıdaki ÇIKTI kuralının kesin
        hâli). Böyle bir ize yeni kutu DİKİLMEZ: DIKIS_SN içinde aynı yerden
        giren BAŞKA araçtır — dikilseydi çıkış hiç verilmez, girenin plakası
        çıkanın oylamasına yazılırdı. Kayıp sayılmamış iz (kısa örtülme),
        kenara varmadan örtülen ya da otoparktan kapıya giderken örtülen araç
        (yolunda yeniden görünür) ve duran iz (bariyerde) eskisi gibi dikilir.
        Kapıdan girip geri dönen de resmin dışına çıkmıştır: kendi kararı
        (GERI_DONDU, gönderim yok) değişmez, ardından giren yeni izdir.
        "Kayıp" BU karede yargılanır (bu kare de kaçırma sayılır): kayip
        işareti karenin sonunda konur — seyrek karede (yavaş bilgisayar) iz
        hâlâ "izleniyor" görünür, giren araç ona dikilirdi. Plaka izi de
        aynı (sahibin kararı 26.11, "Extend"): karanlık araç yalnız plakayla izlenir.
        """
        return (z.kacirma + 1 >= KAYIP_KARE and mono - z.son_mono >= KAYIP_SN
                and not z.duruyor and z.disarida_bulundu
                and self._kapida(self._capa(z.kutu)) and any(z.kenar_son))

    def _kapiya_gitti_mi(self, z: Iz) -> bool:
        """Kayıpta: kapıya doğru gidiyordu ve bir kare sonraki yeri kapı alanında mı."""
        if z.son_adim is None or z.ilk_kacirma_mono is None:
            return False
        a, b, dt = z.son_adim
        pay = self._payi(z.kutu)
        if math.dist(a, b) < pay or self._kapi_mesafe(b) <= self._kapi_mesafe(a):
            return False
        g = min(z.ilk_kacirma_mono - z.son_mono, ADIM_KAT * dt, TAHMIN_SN)
        if g <= 0:
            return False
        ileri = (b[0] + (b[0] - a[0]) / dt * g, b[1] + (b[1] - a[1]) / dt * g)
        return self._yol_kapiya_degiyor(b, ileri, pay)

    def _kapidan_cikip_kayboldu_mu(self, z: Iz) -> bool:
        """
        1.4.3, kayıpta (_kapiya_gitti_mi'nin aynası): kapıda doğan araç kapının
        dışında GIRIS_KARE'den az karede görülüp kayboldu ve son adımı kapıdan
        uzaklaşıyordu — kapıdan çıkıp otoparka girdi. Hızlı araç kapı ile
        alanın gri yeri (ya da bir engel) arasını bir iki karede geçer; iki
        kare kuralı dolmazsa iz kararsız biterdi: ne bilet ne kart (test_kopru
        takip_park_gorunur_disaridan_giris_kapali, 20.11). İki kare kuralı
        aynen durur: bu yalnızca KAYBOLAN, HAREKETLİ izde, kapının dışında.
        """
        if (not z.kapidan_dogdu or z.koken not in ("kapi", "eski") or z.giris_karari
                or z.gecti_mono is not None or z.geri_dondu or z.duruyor
                or z.son_adim is None):
            return False
        a, b, _dt = z.son_adim
        if self._kapida(b) or math.dist(a, b) < self._payi(z.kutu):
            return False
        return self._kapi_mesafe(b) < self._kapi_mesafe(a)

    # ----------------------------------------------------------- eşleştirme -

    def _canli(self) -> list[Iz]:
        return [z for z in self.izler if z.durum == "izleniyor"]

    def giris_bekliyor(self, haric: Iz | None = None) -> bool:
        """
        1.4.6 E2 (sahibin kararı 25.11): kapıdan giren bir aracın kararı
        bekleniyor mu — kapıda doğmuş (ya da kapıdan geçmiş) canlı iz henüz
        GİRDİ / ÇIKTI kararı almadı. Kapı alanından çıkıp "geçti" sayılana
        dek birkaç kare de bekleyen sayılır. Köprü bu sırada içeride sorusunu
        erteler (aynı aracın otopark içine kopan parçası "biletsiz" kaydı
        açmasın). `haric`: soran iz kendini saymaz.
        """
        return any(z is not haric and not (z.giris_karari or z.cikis_karari)
                   and (z.gecti_mono is not None
                        or (z.kapidan_dogdu and z.koken in ("kapi", "eski")))
                   for z in self._canli())

    def _esles(self, o: Olcum, araclar: list) -> tuple[list[tuple[Iz, object]], list]:
        # 1.4.6: bu karede kapıdan çıkmış sayılan iz (henüz "izleniyor" olsa
        # da) eşleşmeye girmez — seyrek karede aynı yerden giren başka araç
        # örtüşmeyle ona bağlanırdı. Eşleşmezse karenin sonunda kayıp olur.
        canli = [z for z in self._canli() if not self._kapidan_cikti_mi(z, o.mono)]
        tahmin = {id(z): z.tahmin(o.mono) for z in canli}
        adaylar = [a for a in araclar if a.skor >= arac.KUTU_ALT]
        eslesen: list[tuple[Iz, object]] = []
        kullanilan_iz, kullanilan = set(), set()
        if self.byte_esles:
            self._byte_turlari(o, canli, adaylar, tahmin, eslesen, kullanilan_iz, kullanilan)
        else:
            ciftler = []
            for z in canli:
                for j, a in enumerate(adaylar):
                    i = arac.ortusme(tahmin[id(z)], a)
                    if i >= ESLES_IOU:
                        ciftler.append((i, z, j))
            ciftler.sort(key=lambda c: -c[0])
            for _, z, j in ciftler:
                if id(z) in kullanilan_iz or j in kullanilan:
                    continue
                eslesen.append((z, adaylar[j]))
                kullanilan_iz.add(id(z))
                kullanilan.add(j)
        # İkinci tur: örtüşmeyen (hızlı) araçlar merkez uzaklığıyla.
        plaka_mi = self.kaynak == "plaka"
        kat = PLAKA_MERKEZ_KAT if plaka_mi else MERKEZ_KAT
        oran = PLAKA_ALAN_ORAN if plaka_mi else ALAN_ORAN
        taban = 0.05 * math.hypot(self.en, self.boy) if plaka_mi else 0.0
        ciftler = []
        for z in canli:
            # Duran araç yalnızca örtüşerek (birinci tur) sürer: duruştan kalkan
            # araç bir sonraki karede hâlâ eski yeriyle örtüşür; yanından geçen
            # başka bir aracın kutusu onun izini almasın.
            if id(z) in kullanilan_iz or z.duruyor:
                continue
            t = tahmin[id(z)]
            for j, a in enumerate(adaylar):
                if j in kullanilan or self._sinifi_ayri(z, a):
                    continue
                d = math.dist(_merkez(t), _merkez(a))
                r = _alan(a) / max(_alan(t), 1e-9)
                if d <= max(kat * _kosegen(t), taban) and oran[0] <= r <= oran[1]:
                    ciftler.append((d, z, j))
        ciftler.sort(key=lambda c: c[0])
        for _, z, j in ciftler:
            if id(z) in kullanilan_iz or j in kullanilan:
                continue
            eslesen.append((z, adaylar[j]))
            kullanilan_iz.add(id(z))
            kullanilan.add(j)
        kalan = [a for j, a in enumerate(adaylar) if j not in kullanilan]
        return eslesen, kalan

    @staticmethod
    def _yeri_ortulu(z: Iz, mono: float) -> bool:
        """1.4.11: kapıda duran araç örtüldü, yeri az önceye dek kapalıydı."""
        return z.ortulu_mono is not None and mono - max(z.son_mono, z.ortulu_mono) < DIKIS_SN

    def _byte_turlari(self, o: Olcum, canli: list, adaylar: list, tahmin: dict,
                      eslesen: list, kullanilan_iz: set, kullanilan: set) -> None:
        """
        1.4.5 C (BYTE_ESLES): ByteTrack'in iki turu. Önce doğum eşiğini geçen
        kutular, sonra düşük puanlılar yalnızca artan izlere — aracın içindeki
        düşük puanlı parça kutusu izi gerçek kutudan çalmasın (çalarsa gerçek
        kutu ikinci iz doğurur). İki turda da örtüşme ≥ ESLES_IOU şart (bugünkü
        gibi) ve atama EN İYİ toplamla (açgözlü değil). Örtüşme izin üç
        tahmininden en iyisiyle: hız tahmini, Kalman tahmini (en çok
        TAHMIN_SN ileri), son kutu. Duran iz yalnızca kendi yeriyle (bugünkü
        gibi). Birinci turda maliyet puanla harmanlanır (ByteTrack fuse_score).
        """
        def ortusme(z: Iz, a) -> float:
            if self._yeri_baskasinin(z, a, o.mono):                     # 1.4.11
                return 0.0
            kutular = [tahmin[id(z)]]
            if not z.duruyor:
                kutular.append(z.kutu)
                if z.kf is not None:
                    kutular.append(z.kf.tahmin(o.mono - z.kf_mono, en_cok=TAHMIN_SN))
            return max(arac.ortusme(k, a) for k in kutular)

        for yuksek in (True, False):
            izler = [z for z in canli if id(z) not in kullanilan_iz]
            js = [j for j, a in enumerate(adaylar)
                  if j not in kullanilan and (a.skor >= self.dogum_esik) == yuksek]
            if not izler or not js:
                continue
            maliyet = np.full((len(izler), len(js)), np.inf)
            for r, z in enumerate(izler):
                for c, j in enumerate(js):
                    i = ortusme(z, adaylar[j])
                    if i >= ESLES_IOU:
                        maliyet[r, c] = 1.0 - i * (adaylar[j].skor if yuksek else 1.0)
            ciftler, _, _ = esles.atama(maliyet, 1.0)
            for r, c in ciftler:
                eslesen.append((izler[r], adaylar[js[c]]))
                kullanilan_iz.add(id(izler[r]))
                kullanilan.add(js[c])

    def _koca(self, k) -> bool:
        """1.4.11: görüntüyü boydan boya kaplayan kamyon."""
        return k[2] - k[0] >= KOCA_EN * self.en and k[3] - k[1] >= KOCA_BOY * self.boy

    def _koca_bekliyor(self, z: Iz, mono: float) -> bool:
        """
        1.4.11 (22.12 15:59): içeriden gelip kapıda duran kamyon
        görüntüyü kaplarken kayboldu. Çıkan araç kenarda daralır; bu, bulucunun
        göremediği araçtır: KOCA_BEKLE_SN'ye dek çıktı denmez. Kapladığı yerde
        başka bir araç göründüyse gitmiştir (önünden geçen kişi / el arabası sayılmaz).
        """
        return (self.kaynak == "arac" and z.disarida_bulundu and not z.cikis_karari
                and mono - z.son_mono < KOCA_BEKLE_SN and self._koca(z.kutu)
                and self._kapida(self._capa(z.kutu))
                and not any(y is not z and y.son_mono > z.son_mono and y.gorulme >= 2
                            and getattr(y.kutu, "sinif", -1) != arac.MOTOSIKLET
                            and _kesisim(y.kutu, z.kutu) >= KAPANAN_YERINDE * _alan(y.kutu)
                            for y in self.izler))

    @staticmethod
    def _sinifi_ayri(z: Iz, a) -> bool:
        """
        1.4.11 (25.12 17:39): biri motosiklet (el arabası, bisikletli), öteki
        araç — örtüşmüyorlarsa iz birinden ötekine geçmez. Sınıf bilinmiyorsa hayır.
        """
        s = getattr(z.gecis, "arac_sinif", None)
        t = getattr(a, "sinif", -1)
        return (s is not None and s >= 0 and t >= 0
                and (s == arac.MOTOSIKLET) != (t == arac.MOTOSIKLET))

    def _yeri_baskasinin(self, z: Iz, a, mono: float) -> bool:
        """
        1.4.11 (22.12 16:11): kamyon kapıda park aracının önüne girip
        çıktı; bulucu bir karede birini, sonrakinde ötekini gördü, izler yer
        değiştirdi: park aracı "girdi". Bir saniyede olamaz: kapıya uzanan
        büyük kutu, yerini kapladığı duran aracın kutusu olmaz; o da ötekinin.
        """
        if self.kaynak != "arac" or self.kapi is None or mono - z.son_mono > YERI_SN:
            return False
        buyuk, kucuk = (z.kutu, a) if _alan(z.kutu) > _alan(a) else (a, z.kutu)
        if (_alan(buyuk) < YERI_KAT * _alan(kucuk)
                or _kesisim(buyuk, kucuk) < KAPANAN_YERINDE * _alan(kucuk)
                or not self._kapida(self._capa(buyuk)) or self._kapida(self._capa(kucuk))):
            return False
        yerler = [z.durus_kutu] if kucuk is z.kutu else (
            [y.durus_kutu for y in self.izler if y is not z] + [p[0] for p in self.park])
        return any(y is not None and arac.ortusme(y, kucuk) >= YERI_IOU for y in yerler)

    def _dogur(self, o: Olcum, a, bu_karede: set) -> Iz | None:
        """Eşleşmeyen kutu: dikiş, park belleği, ya da yeni iz."""
        for z in self.izler:                                            # 1.4.11
            if (id(z) not in bu_karede and self._koca_bekliyor(z, o.mono)
                    and arac.ortusme(z.kutu, a) >= PARK_IOU):
                z.durum = "izleniyor"
                return z
        # 1.4.11: kapıda dururken örtülen aracın önü açıldı, araç YERİNDE.
        for z in self.izler:
            if (id(z) not in bu_karede and self._yeri_ortulu(z, o.mono)
                    and arac.ortusme(z.durus_kutu, a) >= PARK_IOU):
                z.durum, z.yerinde_mono = "izleniyor", o.mono
                return z
        # Dikiş: bu karede eşleşmemiş bir iz yakında yeniden görüldü. Üç durum:
        #   · kayıp iz (önünden biri geçti),
        #   · henüz kayıp sayılmamış iz (1 sn'lik örtülmede araç kapıya varmış
        #     olabilir — yeni iz olsaydı kapıda "doğmuş" sayılır, çıkışı kaybolurdu),
        #   · bu kare de görülen ama olağan payın dışına sıçrayan iz (yoğun
        #     dizüstünde 2 kare/sn: araç kare başına kendi boyunun ~0.7'si kadar
        #     ilerler — her kare yeni iz olsaydı girişi de çıkışı da kaybolurdu).
        en_iyi, en_d = None, None
        for z in self.izler:
            gorunmez = z.durum in ("izleniyor", "kayip")
            if not gorunmez or id(z) in bu_karede or o.mono - z.son_mono >= DIKIS_SN:
                continue
            if self._kapidan_cikti_mi(z, o.mono) or z.icinde:
                continue
            if (self._sinifi_ayri(z, a) or self._yeri_baskasinin(z, a, o.mono)
                    or (self._koca(z.kutu) and _kesisim(z.kutu, a) <= 0)):
                continue                                                # 1.4.11
            # Görünmezken ilerlemiş olabilir: son yeri ya da HIZIYLA tahmin
            # edilen yeri (en çok DIKIS_TAHMIN_SN) — yavaş dizüstünde (az kare)
            # araç son görüldüğü yerden bir araç boyundan fazla ilerleyebilir.
            if z.duruyor and arac.ortusme(z.kutu, a) < PARK_IOU:
                # DURAN araç (park etmiş) yalnızca YERİNDE sürer: yanından geçen
                # aracın kutusu onun izine dikilseydi, o araç kapıdan çıkınca
                # park etmiş aracın plakası "çıktı" diye gider, biletini kapatırdı.
                continue
            gecen = 0.0 if z.duruyor else min(o.mono - z.son_mono, DIKIS_TAHMIN_SN)
            # 1.4.11 (25.12 18:10): son kutusu zayıf bir parçaysa (0.13)
            # yeni doğmuş izin boyu ve yeri son sağlam kutusundan da okunur.
            for k in (z.kutu, z.guclu_kutu if z.gorulme <= GENC_IZ else z.kutu):
                mx, my = _merkez(k)
                tahmin = (mx + z.hiz[0] * gecen, my + z.hiz[1] * gecen)
                d = min(math.dist((mx, my), _merkez(a)), math.dist(tahmin, _merkez(a)))
                r = _alan(a) / max(_alan(k), 1e-9)
                if (d <= DIKIS_KAT * _kosegen(k) and DIKIS_ALAN[0] <= r <= DIKIS_ALAN[1]
                        and (en_d is None or d < en_d)):
                    en_iyi, en_d = z, d
        if en_iyi is not None:
            en_iyi.durum = "izleniyor"
            return en_iyi
        if a.skor < self.dogum_esik:
            return None
        if len(self._canli()) >= IZ_EN_COK:
            self.tasan_iz += 1
            return None
        capa = self._capa(a)
        # Park belleği: duruyorken kaybolan araç aynı yerde yeniden doğdu.
        for i, p in enumerate(self.park):
            kutu = p[0]
            if (arac.ortusme(kutu, a) >= PARK_IOU
                    and math.dist(_merkez(kutu), _merkez(a)) <= 0.3 * _kosegen(kutu)):
                self.park.pop(i)
                _, koken, kapidan, giris, cikis, gecis, _m, disarida, alanda = p
                self._no += 1
                z = Iz(self._no, self.kaynak, a, o, gecis, koken, kapidan)
                z.giris_karari, z.cikis_karari = giris, cikis
                # 1.4.3 (PARK_GORUNUR): "alana girmişti" bellekten gelir.
                z.alanda = z.dogum_alanda = alanda or self._alanda(capa)
                # 1.4.3: "otoparkta görülmüştü" bellekten gelir — kapıda durup
                # örtülen, otoparktan gelen araç yeniden doğunca kapıda doğdu
                # diye unutulmasın (çıkışı KAPIDA_KAYBOLDU kartı oluyordu).
                z.disarida_bulundu = disarida or not self._kapida(capa)
                self.izler.append(z)
                return z
        if self._isinma > 0:
            koken = "eski"
        elif self._kapida(capa):
            koken = "kapi"
        else:
            koken = "yard"
        self._no += 1
        gecis = self._yeni_gecis()
        if self.kaynak == "plaka" and getattr(getattr(gecis, "oylama", None), "birlesik", False):
            # 1.4.1: plaka izinde çok karede birleştirme YOK — küçük kutu
            # gürültüyle oynar, duran plaka "yeni görünüm" sayılabilirdi
            # (bağımsız inceleme, 2026-11-09). Olağan %95 kuralı aynen.
            gecis.oylama.birlesik = False
        z = Iz(self._no, self.kaynak, a, o, gecis, koken, self._kapida(capa))
        z.alanda = z.dogum_alanda = self._alanda(capa)
        if koken != "eski":
            if not any(_kesisim(k, a) >= GIRIP_YER_PAY * _alan(a) for k in
                       [y.kutu for y in self.izler if id(y) not in bu_karede]
                       + [p[0] for p in self.park]):
                z.dogum_kenar = self._kenarlar(a) & self.cikis_kenari      # 1.4.11
        if self.kaynak == "arac":
            z.devir_adaylari = self._devir_adaylari(a, o.mono)     # 1.4.8 N1
            if self._kapida(capa):
                z.kuyruk_adaylari = self._kuyruk_adaylari(a, o.mono, bu_karede)   # 1.4.8 N3
        if self._son_olcum_mono is not None:
            z.onceki_bosluk = o.mono - self._son_olcum_mono
        z.taze = True
        z.kapi_kipirti_once = self._kapi_kipirti_mono       # 1.4.2 (A4): bu kareden önce
        # Pikselleri bir önceki ölçülen kareden farklı — ama aynı karedeki başka
        # bir aracın kutusuyla örtüşmüyorsa: önünden geçen araç park etmiş
        # aracın piksellerini değiştirir, o araç gelmiş gitmiş değildir
        # (bağımsız inceleme, 2026-11-09).
        z.dogum_hareketli = (
            self._onceki_gri is not None
            and yerel_fark(o.gri, self._onceki_gri, a, self.en, self.boy) >= self.durgun_esik
            and not any(b is not a and _kesisim(a, b) > TEK_KARE_ORTUSME * _alan(a)
                        for b in o.araclar))
        z.dogumda_komsu = self._komsu_var(a, o.mono)
        z.dogumda_ortulu = any(y.durum == "izleniyor"                       # 1.4.11
                               and _kesisim(y.kutu, a) >= ORTULU_ORAN * _alan(a) for y in self.izler)
        self.izler.append(z)
        return z

    def _komsu_var(self, a, mono: float) -> bool:
        """
        1.4.2 (A3): yeni doğan kutunun yanında — merkezler arası en çok bir araç
        köşegeni, son TAHMIN_SN içinde görülmüş — başka bir iz var mı. Alt
        kenardan çıkan aracın kuyruğu: kutusu çok küçüldüğü için kendi izine
        dikilmez, tek karelik yeni iz doğar; o iz personele tek kare eşiğinin
        düşüğüyle (doğum eşiği) gitmemeli (okuma.iz_arac_esigi).
        """
        for y in self.izler:
            if y.durum == "bitti" or mono - y.son_mono > TAHMIN_SN:
                continue
            k = y.tahmin(mono)
            if math.dist(_merkez(k), _merkez(a)) <= max(_kosegen(k), _kosegen(a)):
                return True
        return False

    # ---------------------------------------------------------------- kare ---

    def guncelle(self, o: Olcum) -> list[Olay]:
        """Bir ölçülen kare. Araç sonucu yoksa (None) hiçbir iz ilerlemez."""
        self.isik.kare(o.gri, o.mono)
        for k, s in o.plakalar or ():                                  # 1.4.11
            if s is not None and len(s) == 2 and s[1] is not None:
                self._plaka_yeri.append((o.mono, s[1][0], *_merkez(k), k[2] - k[0]))
        while self._plaka_yeri and self._plaka_yeri[0][0] < o.mono - 2 * YURUYEN_SN:
            self._plaka_yeri.popleft()
        if o.araclar is None:
            return []
        # 1.4.2 (A4): kapı alanı bir önceki ölçülen kareye göre kıpırdadı mı
        # (kim açıkladı, karenin sonunda bakılır).
        kapi_kipirdadi = (self.kaynak == "arac" and self._kapi_kutu is not None
                          and self.son_gri is not None
                          and yerel_fark(o.gri, self.son_gri, self._kapi_kutu, self.en, self.boy)
                          >= self.durgun_esik)
        self._onceki_gri, self.son_gri = self.son_gri, o.gri
        self._tetik_gri = o.gri if o.tetik_gri is None else o.tetik_gri
        olaylar: list[Olay] = []
        eslesen, kalan = self._esles(o, list(o.araclar))
        guncellenen: list[tuple[Iz, object]] = list(eslesen)
        eslesmis_kutular = [a for _, a in eslesen]
        for a in sorted(kalan, key=lambda k: -k.skor):
            if any(arac.ortusme(a, b) >= KOPYA_IOU for b in eslesmis_kutular):
                continue
            z = self._dogur(o, a, {id(g) for g, _ in guncellenen})
            if z is None:
                continue
            if any(z is g for g, _ in guncellenen):
                continue
            guncellenen.append((z, a))
            eslesmis_kutular.append(a)
        gorulen = {id(z) for z, _ in guncellenen}
        for z in self._canli():
            if id(z) not in gorulen:
                z.kacirma += 1
                if z.kacirma == 1:
                    z.ilk_kacirma_mono = o.mono
                if z.kacirma >= KAYIP_KARE and o.mono - z.son_mono >= KAYIP_SN:
                    z.durum = "kayip"
        yeniler = [z for z, _ in guncellenen if z.taze and z.gorulme == 0]
        for z in yeniler:
            z.birlikte_dogdu = len(yeniler) > 1                        # 1.4.11
        for z, a in guncellenen:
            self._ilerle(z, a, o, olaylar)
        self._golgeler(guncellenen)
        if self._isinma > 0:
            self._isinma -= 1
        if o.plakalar is not None:
            olaylar += self._plakalari_ata(o, guncellenen)
        if kapi_kipirdadi and not self._kapida_iz_var():
            self._kapi_kipirti_mono = o.mono          # 1.4.2 (A4): kimse açıklamıyor
        self._son_olcum_mono = o.mono
        return self._isaretle(_sayildi(_alandakiler(self._plaka_devirleri(olaylar))), o.mono)

    def yerlesik_plakalar(self, z: Iz) -> set[str]:
        """
        1.4.11 (22.12 16:11): iz doğmadan ÖNCE okunan, o gün bugün
        yerinden (bir plaka genişliği) kıpırdamayan emin plakalar — orada duran
        aracındır, kapıdan girenin değil.
        """
        once: dict[str, tuple] = {}
        gezen: set[str] = set()
        for an, m, x, y, w in self._plaka_yeri:
            if an < z.dogum_mono:
                once[m] = (x, y, w)
            elif m in once and math.dist((x, y), once[m][:2]) > max(w, once[m][2]):
                gezen.add(m)
        return set(once) - gezen

    def yuruyen_plakalar(self, mono: float) -> set[str]:
        """1.4.11: son YURUYEN_SN içinde yeri değişen emin plakalar (hangi izde olursa olsun)."""
        yer: dict[str, list] = {}
        for an, m, x, y, w in self._plaka_yeri:
            if mono - YURUYEN_SN <= an <= mono:
                yer.setdefault(m, []).append((x, y, w))
        return {m for m, p in yer.items()
                if plaka.yayilim(p) >= max(plaka.SABIT_IZ_PX,
                                           plaka.SABIT_IZ_KAT * max(a[2] for a in p))}

    def _isaretle(self, olaylar: list[Olay], mono: float) -> list[Olay]:
        """
        1.4.11: olayın izine köprünün kararı için iki not — görüntü bantlı mı
        (okuma: plaka şartı), iz son görüldüğünde hangi plakalar yürüyordu.
        """
        for o in olaylar:
            o.iz.isik_bozuk = self.isik.bozuk(mono)
            o.iz.yuruyen = self.yuruyen_plakalar(o.iz.son_mono)
            o.iz.yerlesik = self.yerlesik_plakalar(o.iz) if o.tur == "GIRDI" else set()
        return olaylar

    def _golgeler(self, guncellenen: list) -> None:
        """
        1.4.11 (23.12 12:03): her izin, bu karede de içinde olduğu daha
        büyük araçlar (`Iz.icinde`). Ev sahibi bu karede görülmediyse bilinmez,
        kalır; dışında bir kez görülen iz gölge değildir.
        """
        if self.kaynak != "arac":
            return
        gorulen = {id(z) for z, _ in guncellenen}
        for z, a in guncellenen:
            if z.icinde is not None and not z.icinde:
                continue
            ev = {id(y) for y, b in guncellenen if y is not z and _alan(b) > _alan(a)
                  and _kesisim(a, b) >= GOLGE_ORAN * _alan(a)}
            z.icinde = ev if z.icinde is None else {h for h in z.icinde
                                                    if h in ev or h not in gorulen}

    def _kapida_iz_var(self) -> bool:
        """1.4.2 (A4): kapı alanında yaşayan bir araç ya da plaka izi var mı."""
        izciler = [self] + ([self._plakaci] if self._plakaci is not None else [])
        return any(z.kapida for t in izciler for z in t.izler if z.durum != "bitti")

    def _ilerle(self, z: Iz, a, o: Olcum, olaylar: list[Olay], sentetik: bool = False) -> None:
        """
        Eşleşen iz: hız, durma, görünüm, kapı kuralları. `sentetik`: kutu
        gövdeden değil plakadan kuruldu (1.4.1, karanlık araç) — araç kanıtı
        sayılmaz.
        """
        dt = o.mono - z.son_mono
        if 0 < dt <= KAYIP_SN:
            (ex, ey), (yx, yy) = _merkez(z.kutu), _merkez(a)
            v = ((yx - ex) / dt, (yy - ey) / dt)
            z.hiz = (0.5 * (z.hiz[0] + v[0]), 0.5 * (z.hiz[1] + v[1])) if z.kacirma == 0 else v
        elif dt > KAYIP_SN:
            z.hiz = (0.0, 0.0)
        onceki_capa = self._capa(z.kutu)
        z.son_adim = (onceki_capa, self._capa(a), dt) if z.gorulme and 0 < dt <= KAYIP_SN else None
        z.gorulme += 1
        z.ilk_kacirma_mono = None
        z.sentetik = sentetik
        z.kutu = a
        if sentetik or a[4] >= self.dogum_esik:
            z.guclu_kutu = a
        z.kacirma = 0
        z.son_mono, z.son_zaman = o.mono, o.zaman
        z.gecmis.append((o.mono, a, o.gri))
        # "Duruyor": DURAN_SN boyunca HER karede kutusu (titreme payıyla)
        # yerinde ve pikselleri DURAN_SN öncesine göre değişmemiş. Daha genç
        # iz bilinmez = hareketli. "Her karede": yalnızca iki ana bakılsaydı
        # gidip aynı yere dönen araç (U dönüşü) duruyor sanılırdı.
        once = None
        while len(z.gecmis) >= 2 and z.gecmis[1][0] <= o.mono - DURAN_SN:
            z.gecmis.popleft()
        if z.gecmis and z.gecmis[0][0] <= o.mono - DURAN_SN:
            once = z.gecmis[0]
        z.duruyor = (once is not None
                     and all(arac.ortusme(g[1], a) >= DURAN_IOU for g in z.gecmis)
                     and yerel_fark(o.gri, once[2], a, self.en, self.boy) < self.durgun_esik)
        # 1.4.1: duran araç, gövdesi yeniden (hareketli) görülene dek plakayla
        # ilerletilmez — önünden AĞIR geçen koyu aracın plakası ilk adımda
        # "yerinde" görünür, sonra izini kapıya kadar sürüklerdi (bağımsız
        # inceleme, 2026-11-09).
        if z.duruyor:
            z.plaka_kilit = True
            z.durus_mono, z.durus_kutu = o.mono, a          # 1.4.11
            z.yerinde_mono = o.mono
        elif z.durus_kutu is not None and arac.ortusme(z.durus_kutu, a) >= PARK_IOU:
            if o.mono - z.yerinde_mono <= DIKIS_SN:
                z.yerinde_mono = o.mono                     # gidip geri gelen araç yerinde değildir
        else:
            z.ortulu_mono = None                            # yerinden kalktı
        if not z.duruyor and not sentetik:
            z.plaka_kilit = False
        z.kenar_son.append(self._kenarda(a))
        z.en_genis = max(z.en_genis, a[2] - a[0])       # 1.4.11
        if z.dogum_kenar and not self._kenarlar(a) & z.dogum_kenar:
            z.serbest_kare += 1
            if z.serbest_kare == 1:
                z.serbest_mono, z.serbest_zaman = o.mono, o.zaman
            if self.kapi is not None and z.koken == "yard" and self._yeni_girdi_mi(z):
                # 1.4.11 (24.12 10:13): sokaktan, kapı çizgisinin
                # üstünden girdi — kapıda doğmuş gibi (kayıtta "kapıda görülmedi").
                # Saati kenarda belirdiği an: kenara bitişik yere park eden
                # araç kenardan ancak çıkarken ayrılır (18.12 16:43).
                z.koken, z.kapidan_dogdu, z.kapida_gorulmedi = "kapi", True, True
                z.disarida_bulundu, z.giris_zaman = False, z.dogum_zaman
        z.kutu_ekle(o.mono, a)                  # 1.4.5 A: Gecitci'nin kutu geçmişi
        if z.kapida_gorulmedi and not z.giris_karari:                   # 1.4.11
            bakildi = self._yansima_mi(z)       # üstündeki aracın izi önce bitebilir
            z.yansima = z.yansima if bakildi is None else bakildi
        if self.byte_esles and not sentetik:    # 1.4.5 C: yalnızca gövdenin kutusu
            if z.kf is None or o.mono - z.kf_mono > TAHMIN_SN:
                z.kf = esles.Kalman(a)          # yeni iz ya da uzun aradan sonra
            else:
                z.kf.guncelle(a, o.mono - z.kf_mono)
            z.kf_mono = o.mono
        # Görünüm: aracın PİKSELLERİ değişti ve çapası kaydı (yalnızca kutu
        # titremesi yeni görünüm değildir — iki görünüm kuralı delinmesin).
        capa = self._capa(a)
        pay = max(4.0, 0.03 * _kosegen(a))
        if z.gorunum_gri is None:
            z.gorunum_no, z.gorunum_capa, z.gorunum_gri = 1, capa, o.gri
        elif (yerel_fark(o.gri, z.gorunum_gri, a, self.en, self.boy) >= self.durgun_esik
              and math.dist(capa, z.gorunum_capa) >= pay):
            z.gorunum_no += 1
            z.gorunum_capa, z.gorunum_gri = capa, o.gri
        g = z.gecis
        g.son_kirpik = o.kirpik
        if (self.kaynak == "arac" and not sentetik
                and (getattr(g, "arac_max", None) is None or a.skor > g.arac_max)
                and not self._arkadakini_gosteriyor(z, a)):
            g.arac_max = a.skor
            g.arac_sinif = a.sinif               # 1.4.3: motosiklet eşiği ve kayıt satırı
            g.arac_kirpik = o.kirpik
            g.arac_yakin = arac_yakini(o.tam, a, o.kirpik)       # 1.4.8 F6
        if self.kaynak == "arac" and not sentetik:
            g.arac_kare = getattr(g, "arac_kare", 0) + 1                        # 1.4.11
            g.moto_kare = getattr(g, "moto_kare", 0) + (getattr(a, "sinif", -1) == arac.MOTOSIKLET)
            # 1.4.8 N2 (29.11 21:16): bu hareket bölümünün en iyi karesi —
            # plakasız kartın fotoğrafı (uzun yaşayan izde ömrün en iyisi
            # oradan önce geçmiş başka bir araç olabiliyor).
            if getattr(g, "bolum_yeni", True) or a.skor > getattr(g, "bolum_arac_max", -1.0):
                g.bolum_arac_max, g.bolum_kirpik, g.bolum_yeni = a.skor, o.kirpik, False
                g.bolum_yakin = arac_yakini(o.tam, a, o.kirpik)  # 1.4.8 F6
        if not z.alanda and self._alanda(capa):
            z.alanda = True
        if z.bolum_capa is None:
            z.bolum_capa = capa
        if math.dist(capa, z.bolum_capa) >= EN_AZ_YOL * _kosegen(z.dogum_kutu):
            z.bolum_hareketli = True
        if self.kapi is None:
            self._kapisiz(z, capa, o, olaylar)
        else:
            if z.gorulme == 2 and self._kapidan_geldi_mi(z):
                # Kapıdan geldi ama kapıda görülmedi: kapıda doğmuş gibi; şu an
                # kapının payı dışındaysa kapıdan çıkışı doğduğu andır.
                z.koken, z.kapidan_dogdu, z.kapida_gorulmedi = "kapi", True, True
                if self._kapi_mesafe(capa) <= -self._payi(a):
                    z.disarida_bulundu = True
                    z.gecti_mono, z.gecti_zaman = z.dogum_mono, z.dogum_zaman
            elif z.gorulme == 2 and self._durarak_kapidan_geldi_mi(z):
                # 1.4.2 (A4): kapıdan görülmeden geçip hemen dibinde durdu.
                self._kapidan_gorulmeden_geldi(z, a, capa)
            self._kapi_kurali(z, a, capa, o, olaylar)

    def _arkadakini_gosteriyor(self, z: Iz, a) -> bool:
        """
        1.4.11 (18.12 13:24, 22.12 17:15: bira kasası taşıyanlar "otomobil
        0.81"): kutu, duran başka bir aracın yerini de içine alıyor — puanı ve
        yakın planı arkadaki aracın olabilir, geçenin kanıtı sayılmaz. Gerçek
        araçların hepsi başka karelerinde de ≥ 0.84 puan alıyor (60 klip).
        """
        yerler = [y.durus_kutu for y in self.izler if y is not z and y.durus_kutu is not None]
        return any(_kesisim(k, a) >= ARKADAKI_PAY * _alan(k) and _alan(k) >= ARKADAKI_BOY * _alan(a)
                   for k in yerler + [p[0] for p in self.park])

    def _bolum_bitti(self, z: Iz, capa) -> None:
        if z.bolum_hareketli:
            z.hareket_bitti_mono = z.son_mono          # 1.4.8 N1
        z.bolum_capa = capa
        z.bolum_hareketli = False
        z.gecis.bolum_yeni = True                      # 1.4.8 N2: sonraki kare yeni bölüm

    # ------------------------------------------------- 1.4.8 N1 plaka devri --

    def _devir_adaylari(self, a, mono: float) -> list:
        """Yeni kutunun merkezini içeren, az önce yürümüş, plakası yazılmış izler."""
        mx, my = _merkez(a)
        adaylar = []
        for d in self.izler:
            if (d.durum == "bitti" or not d.plaka_yazildi or d.cikis_karari
                    or mono - d.son_mono >= DIKIS_SN
                    or getattr(d.gecis, "oylama", None) is None):
                continue
            if d.duruyor and (d.hareket_bitti_mono is None
                              or mono - d.hareket_bitti_mono > DEVIR_HAREKET_SN):
                continue
            k = d.kutu
            pw, ph = DEVIR_PAY * (k[2] - k[0]), DEVIR_PAY * (k[3] - k[1])
            if k[0] - pw <= mx <= k[2] + pw and k[1] - ph <= my <= k[3] + ph:
                adaylar.append(d)
        return adaylar

    def _kuyruk_adaylari(self, a, mono: float, bu_karede: set) -> list:
        """
        1.4.8 N3: kapıda doğan kutunun, bu karede görülmeyen, kapıya doğru
        yürümüş emin plakalı izleri — dikişin uzaklığında (alan oranı yok:
        kadraj kenarında kutu yarıya iner).
        """
        adaylar = []
        for d in self.izler:
            if (d.durum == "bitti" or id(d) in bu_karede or not d.plaka_yazildi
                    or d.cikis_karari or d.duruyor or mono - d.son_mono >= DIKIS_SN
                    or getattr(d.gecis, "oylama", None) is None):
                continue
            gecen = min(mono - d.son_mono, DIKIS_TAHMIN_SN)
            dx, dy = d.hiz[0] * gecen, d.hiz[1] * gecen
            k = d.kutu
            ileri = (k[0] + dx, k[1] + dy, k[2] + dx, k[3] + dy)
            if self._kapi_mesafe(self._capa(ileri)) <= self._kapi_mesafe(self._capa(k)):
                continue                                   # kapıya doğru yürümüyor
            uzak = min(math.dist(_merkez(k), _merkez(a)), math.dist(_merkez(ileri), _merkez(a)))
            if uzak <= DIKIS_KAT * _kosegen(k):
                adaylar.append(d)
        return adaylar

    def _plaka_devri(self, z: Iz, kuyruk: bool = False) -> bool:
        """
        Çıkış kararındaki plakasız iz, tek adayının emin plakasını devralır.
        `kuyruk` (1.4.8 N3): adaylar kapıda doğan kuyruğunkiler; aday içeride
        kararını vermiş (bitti) olabilir — doğduğu anda kayıptı.
        """
        adaylar = z.kuyruk_adaylari if kuyruk else z.devir_adaylari
        if (self.kaynak != "arac" or z.plaka_yazildi or z.devraldi
                or len(adaylar) != 1):
            return False
        d = adaylar[0]
        if ((d.durum == "izleniyor" and d.kacirma == 0) or d.cikis_karari
                or d.son_mono - z.dogum_mono > DIKIS_SN):
            return False
        g = d.gecis
        with getattr(g, "kilit", None) or contextlib.nullcontext():
            if len(g.oylama.karar().eminler) != 1:
                return False
        _arac_karesini_tasi(z.gecis, g, bolum=True)
        z.gecis = g
        z.plaka_yazildi = z.devraldi = True
        z.plaka_devri = d.id
        d.durum = "bitti"
        if d in self.izler:
            self.izler.remove(d)
        self.park = [p for p in self.park if p[5] is not g]
        return True

    def _plaka_devirleri(self, olaylar: list[Olay]) -> list[Olay]:
        sonuc = []
        for ol in olaylar:
            if ol.tur in DEVIR_OLAYLARI:
                self._plaka_devri(ol.iz)
            if ol.tur in KUYRUK_OLAYLARI and self._plaka_devri(ol.iz, kuyruk=True):
                ol.iz.cikis_karari = True                  # 1.4.8 N3: kuyruk çıktı
                ol = ol._replace(tur="CIKTI")
            sonuc.append(ol)
        return sonuc

    def _kapisiz(self, z: Iz, capa, o: Olcum, olaylar: list[Olay]) -> None:
        if z.duruyor and z.bolum_hareketli:
            olaylar.append(Olay("KAPISIZ", z, o.zaman))
            self._bolum_bitti(z, capa)
        elif z.duruyor:
            self._bolum_bitti(z, capa)

    def _kapi_kurali(self, z: Iz, a, capa, o: Olcum, olaylar: list[Olay]) -> None:
        mesafe = self._kapi_mesafe(capa)
        ic = mesafe >= -self.kapi_tolerans
        payi = max(self._giris_payi_taban, 0.10 * (a[3] - a[1]))
        z.disari_kare = z.disari_kare + 1 if mesafe <= -payi else 0
        if z.disari_kare >= GIRIS_KARE:
            z.disarida_bulundu = True
            if (z.kapidan_dogdu and z.koken in ("kapi", "eski") and not z.giris_karari
                    and z.gecti_mono is None):
                z.gecti_mono, z.gecti_zaman = o.mono, z.giris_zaman or o.zaman
        if (ic and z.gecti_mono is not None and not z.giris_karari
                and (mesafe >= payi or self._kenarlar(a) & self._kenarlar(self._kapi_kutu))):
            # Kapıdan çıkıp geri döndü (U dönüşü): geçiş iptal. 1.4.11 (23.12
            # 20:27 polis aracı): çıkıştaki pay geri dönüşte de aranır — tam
            # çizgide duran aracın kutusu birkaç piksel oynar, dönmüş değildir.
            # Kapının değdiği resim kenarında pay aranmaz: orada çapa kapının
            # kenarına hep yakındır.
            z.gecti_mono, z.gecti_zaman = None, None
            z.geri_dondu = True
        z.kapida = ic
        if z.gecti_mono is not None and not z.giris_karari and z.duruyor:
            self._giris(z, olaylar)
            self._bolum_bitti(z, capa)
        elif z.duruyor and not ic:
            # Otopark içinde yer değiştirdi: sayılmaz, kayda yazılır. Kapıdan
            # doğup kararı bekleyen araç burada değildir (o yukarıdaki dal).
            if z.bolum_hareketli and not (z.kapidan_dogdu and not z.giris_karari):
                olaylar.append(Olay("ICERIDE", z, o.zaman))
            self._bolum_bitti(z, capa)
        elif z.duruyor:
            self._bolum_bitti(z, capa)
        # Kapı alanında uzun süre duran araç: alan yanlış çizilmiş olabilir.
        if ic and z.duruyor:
            if z.durma_bas is None:
                z.durma_bas = o.mono
            elif o.mono - z.durma_bas >= KAPIDA_BEKLEME_SN and not z.uyarildi:
                z.uyarildi = True
                olaylar.append(Olay("KAPIDA_BEKLIYOR", z, o.zaman))
        else:
            z.durma_bas = None

    def _yansima_mi(self, z: Iz) -> bool | None:
        """
        1.4.11 (22.12 20:56): giren aracın stop lambası ıslak zeminde
        yansıdı, bulucu ona "otomobil 0.76" dedi. Yansıma her karede bir aracın
        altında ve onun genişliği içindedir; arkadan gelen gerçek araç kameraya
        yakın, yani daha geniştir. None: yeterince birlikte görüldüğü araç yok.
        """
        kutular, bakildi = dict(z.kutu_gecmisi()), None
        for y in self.izler:
            if y is z or self.kaynak != "arac":
                continue
            cift = [(kutular[m], k) for m, k in y.kutu_gecmisi() if m in kutular]
            if len(cift) >= YANSIMA_KARE:
                if all(a[1] >= k[3]
                       and min(a[2], k[2]) - max(a[0], k[0]) >= YANSIMA_PAY * (a[2] - a[0])
                       for a, k in cift):
                    return True
                bakildi = False
        return bakildi

    def _giris(self, z: Iz, olaylar: list[Olay]) -> None:
        z.giris_karari = True
        if z.yansima:
            return                                                      # 1.4.11
        z.sokaktan = self._yeni_girdi_mi(z)                             # 1.4.11
        tur = "ESKI_GIRDI" if z.koken == "eski" else "GIRDI"
        olaylar.append(Olay(tur, z, z.gecti_zaman))

    # ------------------------------------------------------- plaka ataması --

    def _plakalari_ata(self, o: Olcum, guncellenen) -> list[Olay]:
        """Her plaka kutusu içinde durduğu ize; sahipsizler plaka izcisine."""
        adaylar = [(z, z.kutu) for z, _ in guncellenen]
        adaylar += [(z, z.tahmin(o.mono)) for z in self._canli()
                    if z.kacirma > 0 and all(z is not g for g, _ in guncellenen)]
        ize: dict[int, tuple[Iz, list]] = {}
        sahipsiz = []
        sahipli = []
        for sira_no, olcum in enumerate(o.plakalar):
            k = olcum[0]
            px, py = _merkez(k)
            secilen = None
            for pay in PLAKA_PAY:
                icinde = []
                for z, b in adaylar:
                    w, h = b[2] - b[0], b[3] - b[1]
                    if b[0] - pay * w <= px <= b[2] + pay * w and b[1] - pay * h <= py <= b[3] + pay * h:
                        icinde.append((z, b))
                if not icinde:
                    continue
                alt = [(z, b) for z, b in icinde if py >= b[1] + PLAKA_ALT * (b[3] - b[1])]
                sira = sorted(alt or icinde, key=lambda c: _alan(c[1]))
                if len(sira) >= 2 and _alan(sira[1][1]) / max(_alan(sira[0][1]), 1e-9) < BELIRSIZ_ORAN:
                    self.belirsiz_plaka += 1
                    secilen = False
                else:
                    secilen = sira[0][0]
                break
            if secilen is None:
                sahipsiz.append(olcum)
            elif secilen is not False:
                ize.setdefault(id(secilen), (secilen, []))[1].append((sira_no, olcum))
                sahipli.append(k)
        olaylar: list[Olay] = []
        gorulen = {id(z) for z, _ in guncellenen}
        for z, secilenler in ize.values():
            olcumler = _alt_olcumler(o.plakalar, secilenler)
            if self.kaynak == "arac" and len(olcumler) == 1:
                k = olcumler[0][0]
                if id(z) not in gorulen:
                    # 1.4.1: gövdesi görünmeyen (karanlık) aracın plakası onun
                    # tahmini kutusunda: araç plakayla sürer (yoksa otoparkta
                    # kaybolur, kapıdan çıkışı kaçardı).
                    self._plakayla_ilerlet(z, k, o, olaylar)
                elif not z.sentetik:
                    z.plaka_ofset = (z.kutu[0] - k.x1, z.kutu[1] - k.y1,
                                     z.kutu[2] - k.x2, z.kutu[3] - k.y2)
                    if self._plakaci is not None and self._devralabilir(z):
                        eski = [p for p in self._plakaci._plaka_izleri(k, o.mono)
                                if p.dogum_mono < z.dogum_mono
                                and self._kutuda(_merkez(p.tahmin(o.mono)), z.kutu)]
                        if eski:
                            # Yakındaki başka bir koyu aracın izi değil: en yakını.
                            z.devral(min(eski, key=lambda p: math.dist(
                                _merkez(p.tahmin(o.mono)), _merkez(k))))
            if hasattr(olcumler, "kirpiklar") and z.kutu is not None:
                # 1.4.8 F3b: yerinde duran plaka. Yalnızca dört köşe (AracKutu
                # skor ve sınıf da taşır).
                olcumler.iz_kutu = tuple(z.kutu[:4])
            self._yaz(z.gecis, o.kirpik, o.zaman, z.gorunum_no, olcumler)
            z.plaka_yazildi = True
        if self._plakaci is None:
            return olaylar
        # Bir araca yazılan plakanın sahipsiz izi bırakılır: çift karar olmasın.
        self._plakaci._birak(sahipli, o.mono)
        po = Olcum(o.no, o.mono, o.zaman, o.kirpik, o.gri,
                   [arac.AracKutu(k.x1, k.y1, k.x2, k.y2, max(float(k.skor), self.dogum_esik))
                    for k, _ in sahipsiz], sahipsiz, o.tetik_gri)
        return olaylar + self._plakaci.guncelle(po)

    @staticmethod
    def _devralabilir(z: Iz) -> bool:
        """
        Yalnızca YENİ doğmuş (ilk iki görülme), henüz hiçbir şeye karar
        verilmemiş araç izi bir plaka izini devralır. Bağımsız inceleme
        (2026-11-09): çıkan aracın izi yakındaki giren koyu aracın plaka izini
        devralıp "kapıdan doğmuş" oluyor, çıkışı kayboluyordu.
        """
        return (z.taze and z.gorulme <= GIRIS_KARE and not z.devraldi and not z.plaka_yazildi
                and z.gecti_mono is None and not z.giris_karari and not z.cikis_karari)

    @staticmethod
    def _kutuda(p, k) -> bool:
        """Nokta, plaka atamasının geniş payıyla araç kutusunun içinde mi."""
        pay = PLAKA_PAY[-1]
        w, h = k[2] - k[0], k[3] - k[1]
        return k[0] - pay * w <= p[0] <= k[2] + pay * w and k[1] - pay * h <= p[1] <= k[3] + pay * h

    def _plakayla_ilerlet(self, z: Iz, k, o: Olcum, olaylar: list[Olay]) -> None:
        """Gövdesi görünmeyen aracın kutusunu plakasından kurar ve izi ilerletir."""
        # DURMUŞ araç plakayla hiç ilerlemez: önünden geçen koyu aracın plakası
        # onu sürükleseydi, o araç kapıdan çıkınca park etmiş aracın biletini
        # kapatırdı. (Durup karanlıkta kalkan araç gövdesi görülmezse plaka
        # izinden sürer.)
        if z.plaka_ofset is None or z.plaka_kilit:
            return
        d = z.plaka_ofset
        yeni = arac.AracKutu(k.x1 + d[0], k.y1 + d[1], k.x2 + d[2], k.y2 + d[3], self.dogum_esik)
        self._ilerle(z, yeni, o, olaylar, sentetik=True)

    def _plaka_izleri(self, k, mono: float) -> list[Iz]:
        """Bu plaka kutusunun (tahmini yeriyle) yakınındaki plaka izleri."""
        yakin = []
        for z in self.izler:
            t = z.tahmin(mono)
            kat = max(PLAKA_MERKEZ_KAT * _kosegen(t), 0.05 * math.hypot(self.en, self.boy))
            if math.dist(_merkez(t), _merkez(k)) <= kat:
                yakin.append(z)
        return yakin

    def _birak(self, plakalar: list, mono: float) -> None:
        for k in plakalar:
            for z in self._plaka_izleri(k, mono):
                self.izler.remove(z)

    # -------------------------------------------------------------- zaman ---

    def zaman_gecti(self, mono: float) -> list[Olay]:
        """Kayıp izlerin son kararı ve kapıdan çıkıp durmayan aracın tavanı."""
        olaylar: list[Olay] = []
        for z in list(self.izler):
            if (z.durum == "izleniyor" and z.gecti_mono is not None and not z.giris_karari
                    and mono - z.gecti_mono >= GIRIS_TAVAN_SN):
                self._giris(z, olaylar)
            if (z.durum == "izleniyor" and z.kapidan_dogdu and not z.giris_karari
                    and self._yeni_girdi_mi(z) and mono - z.serbest_mono
                    >= (GIRIS_TAVAN_SN if z.plaka_yazildi else GIRIS_PLAKASIZ_SN)):
                # 1.4.11 (25.12 15:10, 23.12 20:27 polis aracı): sokaktan
                # girdi, kapı alanında bekliyor (ya da döndü ama gitmedi). Plakası
                # hiç görülmediyse acele yok: yürüyünce okunur (24.12 12:34).
                z.gecti_mono, z.gecti_zaman = z.serbest_mono, z.serbest_zaman
                z.disarida_bulundu = True                # çıkarsa ÇIKTI
                self._giris(z, olaylar)
            if z.durum == "kayip" and (self._ortulu_bekliyor(z, mono)
                                       or self._koca_bekliyor(z, mono)):
                continue                                    # 1.4.11
            if (z.durum == "kayip" and mono - z.son_mono >= DIKIS_SN
                    and not self._kuyrugu_bekliyor(z)):
                z.durum = "bitti"
                self.izler.remove(z)
                n = len(olaylar)
                self._son_karar(z, olaylar)
                if len(olaylar) == n:
                    self._kararsiz(z)
        if len(self.park) > PARK_EN_COK or (self.park and mono - self.park[0][6] > PARK_SN):
            self.park = [p for p in self.park if mono - p[6] <= PARK_SN][-PARK_EN_COK:]
        olaylar = self._plaka_devirleri(olaylar)       # 1.4.8 N1 / N3 (plaka izcisinde etkisiz)
        if self._plakaci is not None:
            olaylar += self._plakaci.zaman_gecti(mono)
        return self._isaretle(_sayildi(_alandakiler(olaylar)), mono)

    def _ortulu_bekliyor(self, z: Iz, mono: float) -> bool:
        """
        1.4.11 (18.12 13:26): kapıda az önce DURAN araç başka bir
        aracın arkasında kaldı. Görünmemesi çıktığı anlamına gelmez: yeri
        açılıp DIKIS_SN geçene dek karar verilmez. Yerinde görünürse aynı iz
        sürer (_dogur), görünmezse _son_karar olağan kararını verir. Kapıda
        durmadan çıkan araç beklemez. "Duruyor"a bakılmaz: önünden geçen yaya
        ya da yaklaşan aracın farı (23.12 20:35) piksellerini değiştirir.
        """
        if (z.yerinde_mono is None or z.son_mono - z.yerinde_mono > DIKIS_SN
                or not self._kapida(self._capa(z.durus_kutu))
                or z.duruyor or mono - z.son_mono > ORTULU_EN_COK_SN):
            return False
        if any(y is not z and y.durum == "izleniyor"
               and _kesisim(y.kutu, z.kutu) >= ORTULU_ORAN * _alan(z.kutu) for y in self.izler):
            z.ortulu_mono = mono
        return z.ortulu_mono is not None and mono - z.ortulu_mono < DIKIS_SN

    def _kuyrugu_bekliyor(self, d: Iz) -> bool:
        """
        1.4.8 N3: kapıda doğan, kararını henüz vermemiş bir kuyruğun adayı.
        Kararı (çoğu kez "içeride") kuyruğunkinden sonraya kalır: kuyruk
        plakasını alırsa iz biter, içeride sorusu hiç gitmez (yoksa açık bileti
        olmayan araç için önce bilet açılır, hemen kapanırdı).
        """
        return any(y is not d and y.durum != "bitti" and d in y.kuyruk_adaylari
                   for y in self.izler)

    def _kararsiz(self, z: Iz) -> None:
        """
        1.4.2 (A2): hiçbir olay vermeden, hareket hâlinde biten ARAÇ izi kayda
        geçer (sahada 11.11 beş araç iz bırakmadan kayboldu). Duran araç park
        belleğine gider (bitmedi); plaka izinin tek başına anlamı yok.
        """
        if (self.kaynak != "arac" or z.duruyor or z.olay_sayisi
                or z.giris_karari or z.cikis_karari):
            return
        if not z.alanda:
            return              # 1.4.3: alan dışındaki park yerinin izi not düşmez
        ic = self.kapi is not None and self._kapida(self._capa(z.kutu))
        self._kararsizlar.append((z, "kapı" if ic else "otopark"))

    def kararsiz_al(self) -> list[tuple[Iz, str]]:
        """Kararsız biten araç izleri [(iz, "kapı" | "otopark")]; alınan bir daha verilmez."""
        k, self._kararsizlar = self._kararsizlar, []
        return k

    def _son_karar(self, z: Iz, olaylar: list[Olay]) -> None:
        capa = self._capa(z.kutu)
        if self.kapi is None:
            if not z.duruyor and z.bolum_hareketli:
                olaylar.append(Olay("KAPISIZ", z, z.son_zaman))
            elif z.duruyor:
                self._parka(z)
            return
        # 1.4.1: YALNIZCA bir karede görülen, o karede gerçekten hareketli
        # (pikselleri değişmiş) araç kapı alanında ya da ona bir kare yol
        # (kutunun köşegeni) yakınında: hızı yok, nereden geldiği bilinmez,
        # ama sessizce kaybolmasın — personele. Otoparkın derinindeki tek kare
        # (bulucunun bir an gördüğü park etmiş araç) gönderilmez.
        # Yalnızca ARAÇ izinde: plaka izcisinin tek karelik izi çoğu zaman
        # gövdesi bir kare sonra bulunan aracın ön plakasıdır — o aracın kendi
        # kararının yanına ikinci kart açardı. Devralınmış bir karar da
        # tekrarlanmaz (bağımsız inceleme, 2026-11-09).
        if (self.kaynak == "arac" and z.gorulme == 1 and z.dogum_hareketli
                and not (z.devraldi or z.giris_karari or z.cikis_karari
                         or z.gecti_mono is not None)
                and self._kapi_mesafe(capa) >= -_kosegen(z.kutu)):
            olaylar.append(Olay("TEK_KARE", z, z.son_zaman))
            return
        ic = self._kapida(capa)
        if ic and self._kapida_kayboldu_mu(z) and self._kaplayip_girdi_mi(z):   # 1.4.11
            z.gecti_mono, z.gecti_zaman = z.son_mono, z.son_zaman
            self._giris(z, olaylar)
            return
        if (self.kaynak == "arac" and z.kapidan_dogdu and not z.giris_karari and not z.duruyor
                and not z.devraldi and self._girip_cikti_mi(z)):
            z.girip_cikti_zaman = z.dogum_zaman                 # 1.4.11
            z.kenarda_dondu = True
            dondu = z.geri_dondu or z.gecti_mono is not None
            olaylar.append(Olay("GERI_DONDU" if dondu else "KAPIDA_KAYBOLDU", z, z.son_zaman))
            return
        if z.gecti_mono is not None and not z.giris_karari:
            self._giris(z, olaylar)
            return
        if not ic and self._kapidan_cikip_kayboldu_mu(z):
            z.gecti_mono, z.gecti_zaman = z.son_mono, z.son_zaman
            self._giris(z, olaylar)
            return
        u_donusu = z.kapidan_dogdu and not z.giris_karari
        if ic and not z.duruyor and u_donusu:
            if z.geri_dondu:
                olaylar.append(Olay("GERI_DONDU", z, z.son_zaman))
            elif self._kapida_kayboldu_mu(z):
                if self._ortadan_kenara_gitti_mi(z):                            # 1.4.11
                    z.cikis_karari = True
                    olaylar.append(Olay("CIKTI", z, z.son_zaman))
                    return
                z.kenarda_dondu = self._kenarda_dondu_mu(z)
                olaylar.append(Olay("KAPIDA_KAYBOLDU", z, z.son_zaman))
            return
        if z.disarida_bulundu and not (z.duruyor or z.cikis_karari or u_donusu) and self._sisti_mi(z):
            self._parka(z)
            return
        if (ic and not z.duruyor and z.disarida_bulundu and not z.cikis_karari
                and self._kenara_gidiyor(z)):
            z.cikis_karari, z.kapida_gorulmedi = True, False     # 1.4.11: işaret girişten kalmasın
            olaylar.append(Olay("CIKTI", z, z.son_zaman))
            return
        # 1.4.1: otoparkta son görüldü ama kapıya doğru hızla gidiyordu ve bir
        # kare sonraki yeri kapı alanındaydı: kapıda görülmeden çıktı.
        if (not ic and not z.duruyor and z.disarida_bulundu and not z.cikis_karari
                and not u_donusu and self._kapiya_gitti_mi(z)):
            z.cikis_karari, z.kapida_gorulmedi = True, True
            olaylar.append(Olay("CIKTI", z, z.son_zaman))
            return
        # 1.4.2 (A2): kapının "pay"ı içinde doğmuş, hiç otoparkta (payın
        # dışında) görülmemiş araç kapıda kayboldu — ÇIKTI değil (nereden
        # geldiği bilinmez) ama sessizce de düşmez: personele.
        if (ic and not z.duruyor and not z.disarida_bulundu
                and self._kapida_kayboldu_mu(z)):
            z.kenarda_dondu = self._kenarda_dondu_mu(z)
            olaylar.append(Olay("KAPIDA_KAYBOLDU", z, z.son_zaman))
            return
        if self._onu_kapandi_mi(z):
            z.kutu = z.durus_kutu                                       # 1.4.11
            self._parka(z)
        elif z.duruyor:
            self._parka(z)
        elif not ic and z.bolum_hareketli and not u_donusu:
            # 1.4.9 B: çıkış kenarında hareket hâlinde kayboldu — olası çıkış.
            tur = "KENARDAN_CIKTI" if self._kenardan_cikti_mi(z) else "ICERIDE"
            olaylar.append(Olay(tur, z, z.son_zaman))

    def _sisti_mi(self, z: Iz) -> bool:
        """
        1.4.11 (18.12 21:17 minibüs): araç yerindeydi, son karede bulucu onu
        arkasındaki araçla tek kutu yaptı (altı kapı alanına indi) ve iz
        kayboldu. Kenardan çıkan aracın kutusu daralır. Gitmedi: park belleğine
        şişmeden önceki yeriyle girer.
        """
        once = [k for m, k in z.kutu_gecmisi() if 0 < z.son_mono - m <= SISME_SN]
        if self.kaynak != "arac" or len(once) < SISME_KARE:
            return False
        yer = tuple(float(np.median([k[i] for k in once])) for i in range(4))
        if (z.kutu[2] - z.kutu[0] < SISME_KAT * (yer[2] - yer[0])
                or _kesisim(z.kutu, yer) < KAPANAN_YERINDE * _alan(yer)):
            return False
        z.kutu = yer + tuple(z.kutu[4:])
        return True

    def _onu_kapandi_mi(self, z: Iz) -> bool:
        """
        1.4.11 (22.12 15:58 ve 18:44): park etmiş aracın durduğu yeri
        şimdi başka bir araç kaplıyor ve aracın son kutusu o yerin içindeydi:
        gitmedi, önü kapandı. Park belleğine durduğu kutuyla girer.
        """
        return (z.durus_kutu is not None and not self._kapida(self._capa(z.durus_kutu))
                and _kesisim(z.kutu, z.durus_kutu) >= KAPANAN_YERINDE * _alan(z.kutu)
                and any(y is not z and y.durum == "izleniyor"
                        and _kesisim(y.kutu, z.durus_kutu) >= ORTULU_ORAN * _alan(z.durus_kutu)
                        for y in self.izler))

    def _kapidan_gorulmeden_geldi(self, z: Iz, a, capa) -> None:
        """
        1.4.2 (A4): yukarıdaki hız kuralının işaretlerinin aynısı — kapıda
        doğmuş gibi (kayıtta "kapıda görülmedi"); şu an kapının payı dışındaysa
        kapıdan çıkışı doğduğu andır (duruyorsa _kapi_kurali GİRDİ der).
        """
        z.koken, z.kapidan_dogdu, z.kapida_gorulmedi = "kapi", True, True
        if self._kapi_mesafe(capa) <= -self._payi(a):
            z.disarida_bulundu = True
            z.gecti_mono, z.gecti_zaman = z.dogum_mono, z.dogum_zaman

    def _durarak_kapidan_geldi_mi(self, z: Iz) -> bool:
        """
        1.4.2 (A4), ikinci görülmede: otoparkta DURURKEN doğan araç kapıdan mı
        geldi (sahada 11.11 19:08 — bulucu onu kapıdan geçerken görmedi,
        hemen dibinde dururken buldu). Hepsi gerekir:
          · yeni doğmuş araç izi (park belleği / dikiş / plaka devri değil),
            otoparkta, yanında başka iz yok, doğduğu karede pikselleri değişmiş
            ve başka araç doğmamış (1.4.11: birden beliren park araçları);
          · duruyor (ilk adımı paydan küçük — yürüyen _kapidan_geldi_mi'nin);
          · doğduğu yer kapının DIŞINDA ama bir araç köşegeni içinde;
          · doğmadan en çok KAPI_GECIS_SN önce kapı alanı, orada izlenen hiçbir
            iz olmadan kıpırdadı — bir şey kapıdan geçti.
        Kapı kıpırdamadıysa 1.4.1'in koruması aynen: kapının dibinde park
        etmiş, bulucunun o ana dek görmediği araç girdi sayılmaz. Yanılırsa
        (B5) sunucu GIRDI ipucunu görür ve eski bileti kapatmaz (056).
        """
        if (self.kaynak != "arac" or z.koken != "yard" or not z.taze or z.kapidan_dogdu
                or z.giris_karari or z.devraldi or z.dogumda_komsu or z.birlikte_dogdu
                or not z.dogum_hareketli
                or z.son_adim is None or z.kapi_kipirti_once is None):
            return False
        if not z.dogum_alanda:
            return False        # 1.4.3: alan dışında duran araç kapı kıpırdasa da girmedi
        a, b, _dt = z.son_adim
        if math.dist(a, b) >= self._payi(z.kutu):
            return False
        mesafe = self._kapi_mesafe(a)
        if mesafe >= -self.kapi_tolerans or -mesafe > _kosegen(z.dogum_kutu):
            return False
        return z.dogum_mono - z.kapi_kipirti_once <= KAPI_GECIS_SN

    def _kapida_kayboldu_mu(self, z: Iz) -> bool:
        """
        1.4.2 (A2): kapı alanında hareketliyken kaybolan, en az iki karede
        görülmüş, hiçbir kararı olmayan ARAÇ izi (sahada 07:38 / 19:15 / 19:39 /
        12:10 / 12:38 — hızlı ya da koyu araç ilk kez kapıda bulundu ve kenardan
        çıktı). Yönü bilinmez: personele (iz_personele).
        """
        return (self.kaynak == "arac" and z.gorulme >= 2
                and not (z.giris_karari or z.cikis_karari or z.devraldi
                         or z.gecti_mono is not None))

    def _kenarlar(self, k) -> set:
        """Kutunun değdiği resim kenarları ("sol" / "ust" / "sag" / "alt")."""
        e = set()
        if k[0] <= KENAR_PX:
            e.add("sol")
        if k[1] <= KENAR_PX:
            e.add("ust")
        if k[2] >= self.en - KENAR_PX:
            e.add("sag")
        if k[3] >= self.boy - KENAR_PX:
            e.add("alt")
        return e

    def _kenardan_cikti_mi(self, z: Iz) -> bool:
        """
        1.4.9 B (sahibin kararı 02.12; 35EK1468 20:18 sol sıradan geri çıkıp
        kırpıntının SOL kenarından gitti, izi "içeride" bitti, bilet açık
        kaldı): kapının dışında hareket hâlinde kaybolan iz, son ölçülen
        karelerde bir ÇIKIŞ kenarına (CIKIS_KENARI) değiyordu. Hariç: o
        kenarda hareketli doğup hiç durmadan aynı kenardan giden iz (kenarın
        ötesindeki yoldan geçen, otoparka girmeyen araç). Dikiş (DIKIS_SN)
        zaten denendi: yeniden görülen araç bu karara hiç gelmez.
        """
        if not self.cikis_kenari or not any(z.kenar_son):
            return False
        # 1.4.11 (18.12 12:00): kenara sağlam kutuyla da değmiş olmalı — önü
        # kapanan park aracının izi kenardaki zayıf bir parçaya atlamıştı (0.11).
        cikis = self._kenarlar(z.kutu) & self._kenarlar(z.guclu_kutu) & self.cikis_kenari
        if not cikis:
            return False
        ilk = z.kutular_ilk[0][1] if z.kutular_ilk else z.dogum_kutu
        gecip_gitti = (z.dogum_hareketli and z.hareket_bitti_mono is None
                       and bool(self._kenarlar(ilk) & cikis))
        return not gecip_gitti

    def _girip_cikti_mi(self, z: Iz) -> bool:
        """
        1.4.11 (24.12 19:57 5 sn, 25.12 10:25 22 sn içeride):
        araç sokaktan bütünüyle girip aynı kenardan gitti. Üçü birden gerekir:
        çıkış kenarında DAR doğdu (kapıda beklerken izi yenilenen, içeriden
        gelen araç orada büyük doğar), o kenardan ayrıldı (yalnız önünü sokan
        kamyon ayrılmaz) ve yine o kenarda kayboldu.
        """
        return self._yeni_girdi_mi(z) and bool(self._kenarlar(z.kutu) & z.dogum_kenar)

    def _kaplayip_girdi_mi(self, z: Iz) -> bool:
        """
        1.4.11 (25.12 12:49, 16:43 Tuborg): çıkış kenarında dar doğan
        kamyon görüntünün tümünü kaplarken kayboldu — önü sağ uca varmıştı,
        kameranın önünden geçip içeri girdi. Kutusunun alt ortası bu boyda hep
        kapıdadır, çizgi kuralı onu göremez. Geri çıkanın son kutusu dardır.
        """
        return (bool(z.dogum_kenar) and not z.duruyor
                and z.dogum_kutu[2] - z.dogum_kutu[0] <= GIRIP_DOGUM_PAY * z.en_genis
                and any(k[2] - k[0] >= KAPLADI_PAY * self.en for m, k in z.kutu_gecmisi()
                        if z.son_mono - m <= KAPLADI_SN))

    def _ortadan_kenara_gitti_mi(self, z: Iz) -> bool:
        """
        1.4.11: çıkış kenarında daralarak kayboldu ve sokaktan gelmemişti —
        nereden geldiği görülmese de çıktı. Ya o kenardan uzakta bulundu (25.12
        18:34 Tuborg) ya da kapıda beklerken izi yenilendi: orada araç boyunda
        doğdu ve durdu (22.12 15:37, 25.12 16:04).
        """
        if (not self._kenarlar(z.kutu) & self.cikis_kenari
                or z.kutu[2] - z.kutu[0] > GIRIP_DOGUM_PAY * z.en_genis):
            return False
        en = z.dogum_kutu[2] - z.dogum_kutu[0]
        return (not self._kenarlar(z.dogum_kutu) & self.cikis_kenari
                or (z.durus_mono is not None and en >= BEKLEYEN_EN_AZ * self.en
                    and en > GIRIP_DOGUM_PAY * z.en_genis))

    def _yeni_girdi_mi(self, z: Iz) -> bool:
        """1.4.11: çıkış kenarında dar doğdu ve o kenardan ayrıldı: resme yeni girdi."""
        return (bool(z.dogum_kenar) and z.serbest_kare >= GIRIP_SERBEST_KARE
                and z.dogum_kutu[2] - z.dogum_kutu[0] <= GIRIP_DOGUM_PAY * z.en_genis)

    def _kenarda_dondu_mu(self, z: Iz) -> bool:
        """
        1.4.6 J (sahibin kararı 25.11): kapıda kaybolan iz resmin bir kenarına
        değerek doğdu ve AYNI kenara değerek kayboldu, çizgiyi hiç geçmedi,
        otoparkta hiç görülmedi — kapı alanına girip dönen araç (23–24.11
        11:14, 16:48, 05:16 polis aracı). Köprü plakasızsa kart açmaz.
        En az iki görünüm: kenarda tek görünümlük şerit (çıkan aracın kuyruğu)
        girip dönmedi — onu TEK_KARAR / IZ_ONAY tartar.
        """
        ilk = z.kutular_ilk[0][1] if z.kutular_ilk else z.dogum_kutu
        return (z.gecti_mono is None and not z.disarida_bulundu and z.gorunum_no >= 2
                and bool(self._kenarlar(ilk) & self._kenarlar(z.kutu)))

    def _parka(self, z: Iz) -> None:
        self.park.append((z.kutu, z.koken, z.kapidan_dogdu, z.giris_karari, z.cikis_karari,
                          z.gecis, z.son_mono, z.disarida_bulundu, z.alanda))

    # ------------------------------------------------------------- yaşam ---

    def kare_istiyor(self) -> bool:
        """Model karesi gerekiyor mu (hareket olmasa da)."""
        if self._isinma > 0:
            return True
        for z in self.izler:
            if not z.alanda:
                # 1.4.3 (PARK_GORUNUR): alan dışındaki iz yalnızca belirgin
                # hareket ederken kare ister (park aracı titrese de istemez).
                if z.bolum_hareketli and not z.duruyor:
                    return True
                continue
            if z.durum == "kayip":
                return True
            if not z.duruyor or z.kacirma > 0:
                return True
            if z.gecti_mono is not None and not z.giris_karari:
                return True
        return self._plakaci is not None and self._plakaci.kare_istiyor()

    def okunacak_kutular(self, mono: float) -> tuple[tuple[float, float, float, float], ...]:
        """
        1.4.3 (PARK_GORUNUR): kırpma alanının dışındaki plaka yalnızca bu
        kutulardan birinin içindeyse okunur — yürüyen (durmamış) ve alana girmiş
        ya da belirgin hareket etmiş izlerin bu andaki tahmini kutusu, plaka
        atamasının geniş payıyla (PLAKA_PAY[-1]) her yönde genişletilmiş.
        Duran park aracının plakası hiç okunmaz.
        """
        pay = PLAKA_PAY[-1]
        kutular = []
        for z in self._canli():
            if z.duruyor or not (z.alanda or z.bolum_hareketli):
                continue
            k = z.tahmin(mono)
            w, h = k[2] - k[0], k[3] - k[1]
            kutular.append((float(k[0] - pay * w), float(k[1] - pay * h),
                            float(k[2] + pay * w), float(k[3] + pay * h)))
        sonuc = tuple(kutular)
        if self._plakaci is not None:
            sonuc += self._plakaci.okunacak_kutular(mono)
        return sonuc

    def degisti(self, gri: np.ndarray) -> bool:
        """
        Son ölçülen kareden beri izlenen bir aracın ya da kapı alanının
        PİKSELLERİ değişti mi? Köprü model karesini buna göre de ister: tüm
        kareden ölçülen kıpırtı, yavaş kalkan aracı (kareler arası fark küçük)
        göremiyordu — park etmiş araç kapıya gidip görülmeden kaybolurdu.
        """
        if self._tetik_gri is None:
            return True
        bolgeler = [z.kutu for z in self.izler if z.durum == "izleniyor"]
        if self._kapi_kutu is not None:
            bolgeler.append(self._kapi_kutu)
        if any(yerel_fark(gri, self._tetik_gri, k, self.en, self.boy) >= self.durgun_esik
               for k in bolgeler):
            return True
        return self._plakaci is not None and self._plakaci.degisti(gri)

    def kopma(self, mono: float) -> list[Olay]:
        """Kamera koptu: kapıdan çıkmış, kararı bekleyen araç girdi sayılır; izler bırakılır."""
        olaylar: list[Olay] = []
        for z in self.izler:
            if z.gecti_mono is not None and not z.giris_karari:
                self._giris(z, olaylar)
            elif z.durum != "bitti" and not z.duruyor:
                # 1.4.2 (A2): hareket hâlindeyken kopan iz de kayda geçer.
                self._kararsiz(z)
        self.izler = []
        # Kopmadan önceki görüntü (dakikalar önce, belki başka ışıkta) ile
        # karşılaştırılmasın: her duran araç "hareketli" sayılırdı.
        self.son_gri = self._onceki_gri = self._tetik_gri = None
        if self._plakaci is not None:
            olaylar += self._plakaci.kopma(mono)
        self.isik.kopma()
        return self._isaretle(_sayildi(_alandakiler(olaylar)), mono)

    def yeniden_baglandi(self) -> None:
        self._isinma = ISINMA_KARE
        self.son_gri = self._onceki_gri = self._tetik_gri = None
        if self._plakaci is not None:
            self._plakaci.yeniden_baglandi()


# ------------------------------ 1.4.5 A: bir geçiş = bir karar (Gecitci) ---

_OLAY_ADI = {"TEK_KARE": "tek kare", "KAPIDA_KAYBOLDU": "kapıda kayboldu",
             "ESKI_GIRDI": "açılışta kapıdaydı", "GIRDI": "girdi", "CIKTI": "çıktı"}
SAAT_SN = 3600.0


def _yonu(tur: str | None) -> str | None:
    """Olayın bilinen yönü (GIRDI / CIKTI); yönü bilinmeyen olay ya da canlı iz: None."""
    return tur if tur in YONLU_OLAYLAR else None


def _icerme(a, b) -> float:
    """Kesişim ÷ KÜÇÜK kutunun alanı (1.4.4'ün ölçüsü: küçük büyüğün içinde mi)."""
    kucuk = min(_alan(a), _alan(b))
    return _kesisim(a, b) / kucuk if kucuk > 0 else 0.0


def _yurume(k1, k2):
    """k1 → k2 merkez kayması; köşegenin GECIT_YURUME'sinden azsa None (yürümüyor)."""
    (x1, y1), (x2, y2) = _merkez(k1), _merkez(k2)
    d = (x2 - x1, y2 - y1)
    if math.hypot(*d) < GECIT_YURUME * max(_kosegen(k1), _kosegen(k2)):
        return None
    return d


def _arada_yurume(s: list, t1: float, t2: float):
    """
    İzin t1–t2 arasındaki yürüyüşü: ilk ve son üç kutusunun (az kutuda daha
    azının) ortancası arasında — bir an sıçrayan kutu yön sayılmaz (1.4.11).
    """
    k = [tuple(b[:4]) for m, b in s if t1 <= m <= t2]
    n = max(1, min(3, len(k) // 2))
    return _yurume(*(np.median(np.array(p, float), axis=0) for p in (k[:n], k[-n:])))


def _ters(d1, d2) -> bool:
    """İki yürüme ters yönde mi (ikisi de ölçülebildiyse)."""
    return d1 is not None and d2 is not None and d1[0] * d2[0] + d1[1] * d2[1] < 0


def _merkezi_icinde(kucuk, buyuk, pay: float) -> bool:
    x, y = _merkez(kucuk)
    w, h = buyuk[2] - buyuk[0], buyuk[3] - buyuk[1]
    return (buyuk[0] - pay * w <= x <= buyuk[2] + pay * w
            and buyuk[1] - pay * h <= y <= buyuk[3] + pay * h)


def ayni_gecis(a: Iz, b: Iz, tur_a: str | None, tur_b: str | None) -> str | None:
    """
    1.4.5 A: iki araç izi AYNI geçişin (aynı aracın) parçaları olabilir mi —
    olabilirse nedeni ("aynı karelerde" / "hemen ardından" / "hemen önünde",
    `a`'nın `b`'ye göre yeri), değilse None. `tur_*`: izin olayı (canlı,
    kararsız iz: None).
      · Ters bilinen yönler (GİRDİ ↔ ÇIKTI) asla: kapıda karşılaşan iki araç.
      · Birlikte görüldükleri karelerin en az GECIT_COGUNLUK'unda küçük kutu
        büyüğün içinde (GECIT_ICERME) ve ters yöne yürümüyorlar: aynı araç
        (kutu içinde kutu 21.11 16:30, aracın lastiği 18:10:39). Birlikte
        görülüp iç içe değillerse iki ayrı şeydir (kuyruktaki iki araç).
      · Hiç birlikte görülmediler: biri kaybolduktan en çok GECIT_ARA_SN sonra
        öteki aynı yerde doğdu ve ters yöne yürümüyor (baş / kuyruk: 17.11
        09:36, 16.11 22:26). Yalnızca biri yönü bilinmeyen olaysa: ardışık iki
        yönlü olay kuyruktaki iki araçtır.
    """
    if a is b or a.kaynak != "arac" or b.kaynak != "arac":
        return None
    ya, yb = _yonu(tur_a), _yonu(tur_b)
    if ya is not None and yb is not None and ya != yb:
        return None
    sa, sb = a.kutu_gecmisi(), b.kutu_gecmisi()
    if not sa or not sb:
        return None
    ka, kb = dict(sa), dict(sb)
    ortak = sorted(set(ka) & set(kb))
    if ortak:
        icinde = sum(1 for m in ortak if _icerme(ka[m], kb[m]) >= GECIT_ICERME)
        if icinde < GECIT_COGUNLUK * len(ortak):
            return None
        if _ters(*(_arada_yurume(s, ortak[0], ortak[-1]) for s in (sa, sb))):
            return None
        return "aynı karelerde"
    if ya is not None and yb is not None:
        return None
    for once, sonra, neden in ((sb, sa, "hemen ardından"), (sa, sb, "hemen önünde")):
        if not 0 < sonra[0][0] - once[-1][0] <= GECIT_ARA_SN:
            continue
        k_once, k_sonra = once[-1][1], sonra[0][1]
        if not (_merkezi_icinde(k_sonra, k_once, GECIT_YER_PAY)
                or _merkezi_icinde(k_once, k_sonra, GECIT_YER_PAY)):
            continue
        d_once = _yurume(once[-2][1], once[-1][1]) if len(once) >= 2 else None
        d_sonra = _yurume(sonra[0][1], sonra[min(len(sonra), 4) - 1][1])
        if _ters(d_once, d_sonra):
            continue                            # kuyrukta içeri yürüyen: arkadan gelen araç
        return neden
    return None


def bekleyen_iz(z: Iz, mono: float) -> bool:
    """
    1.4.5 A: kararı hâlâ gelebilecek araç izi — aynı geçişin kart adayı onu
    bekler: yürüyen, kapı alanında (bariyerde) duran, kapıdan geçip kararını
    bekleyen ya da yeni doğmuş (TUTMA_EN_COK_SN) iz. Otoparkın derininde çoktan
    durmuş araç beklenmez (kartı boşuna gecikmesin).
    """
    if z.kaynak != "arac" or z.durum == "bitti" or z.giris_karari or z.cikis_karari:
        return False
    return (not z.duruyor or z.kapida or z.gecti_mono is not None
            or mono - z.dogum_mono < TUTMA_EN_COK_SN)


class _Tutulan(NamedTuple):
    olay: Olay
    geldi: float


class Gecitci:
    """
    1.4.5 A (TEK_KARAR, sahibin kararı 22.11): bir geçiş = bir karar. Sahada
    bir aracın ikinci izi (lastik, köşe, kenar parçası, kutu içinde kutu)
    doğru biletin yanında ikinci bir kart açıyordu; 1.4.3'ün Emici'si yalnızca
    kenara değen, araçla aynı karede görülmeyen parçayı sayıyordu (ve sahada
    yalnızca kayıttaydı).

    Kart OLACAK araç olayı (`kart_mi`: köprünün kararı — plakasız, belirsiz ya
    da yönü bilinmeyen) bekletilir; öteki her olay hemen gider (`gonder`).
    Ele alınmış olay (gönderildi ya da bilerek gönderilmedi: şeridin yönü, 60
    sn kuralı) EMME_HAFIZA_SN hatırlanır. Bekleyen kart:
      · aynı geçişte (ayni_gecis) ele alınmış bir karar varsa GÖNDERİLMEZ —
        kayıt satırı ve `birakinca` (klip). Parçanın plakası o kararda yoksa
        (başka araç) düşmez;
      · aynı geçişte kararsız canlı iz (bekleyen_iz) varsa en çok
        TUTMA_EN_COK_SN bekler;
      · yoksa aynı geçişin bekleyen kartları arasından YÖN BAŞINA BİR kart
        gider (plaka tahmini olan, sonra araç puanı yüksek, sonra çok
        görülen); yönü bilinen kart giderse yönü bilinmeyenler düşer.
    Her bırakılışta karar yeniden sorulur: bekleyen iz bu arada emin plaka
    kazandıysa ya da 60 sn kuralına girdiyse kart diye değil, yeni kararıyla
    gider. Motosiklet sınıfı kart hiç bekletilmez (aracın yanından geçen gerçek
    motosiklet olabilir; 1.4.4'ün 0.70'i zaten süzer). Kamera koparsa (birak)
    bekleyenler aynı kuralla, beklemeden çözülür.

    `acik` kapalı (TEK_KARAR=0): her olay geldiği anda gider (1.4.4 gibi).
    `plakalar(gecis) -> set`: izin plaka metinleri (emin + tahmin; kayda yazılmaz).
    """

    def __init__(self, *, gonder, kart_mi, plakalar, yaz, acik: bool = True,
                 birakinca=None, ikiz_sn: float = None):
        self._gonder, self._kart_mi, self._plakalar = gonder, kart_mi, plakalar
        self._yaz, self._birakinca = yaz, birakinca
        self.acik = bool(acik)
        self.ikiz_sn = GECIT_IKIZ_SN if ikiz_sn is None else float(ikiz_sn)
        self._tutulan: list[_Tutulan] = []
        self._yonlu: list[tuple[Olay, float]] = []      # ele alınmış kararlar
        self._dusen: list[float] = []
        self._son_kapi: float | None = None              # 1.4.7 F5: son kapı olayının anı

    def al(self, izci, olaylar: list[Olay], mono: float) -> None:
        """
        İzcinin olayları (boş liste de: bekleyenlere bakılır). 1.4.7 F5: bir
        karenin kapı olayları İÇERİDE olaylarından önce ele alınır (sıralama
        kararlı) — içeride sorusu geldiğinde kapı olayı görülmüş olur.
        """
        for o in sorted(olaylar, key=lambda x: x.tur == "ICERIDE"):
            if o.tur != "ICERIDE":
                self._son_kapi = mono
            if (self.acik and o.iz.kaynak == "arac" and not self._motosiklet(o)
                    and self._kart_mi(o, mono)):
                self._tutulan.append(_Tutulan(o, mono))
            elif self._gonder(o, mono):
                self._yonlu.append((o, mono))
        self._coz(izci, mono)

    def kapi_yakin(self, mono: float, sn: float) -> bool:
        """
        1.4.7 F5: bekletilen bir kart var ya da son `sn` saniyede bir kapı
        olayı görüldü — köprü içeride sorusunu erteler (28.11: soru kendi
        kapı kartından önce gitti, sunucu "içeride, bileti yok" kartı açtı).
        """
        return bool(self._tutulan) or (self._son_kapi is not None
                                       and mono - self._son_kapi <= sn)

    def birak(self, mono: float) -> None:
        """
        Kamera koptu / izleme kapandı / izci yeniden kuruldu: bekleyen hemen
        çözülür (izci yok: beklenecek canlı iz yok).
        """
        self._coz(None, mono)
        self._yonlu = []

    def son_saat(self, mono: float) -> tuple[int, int]:
        """Son bir saatte (0, gönderilmeyen kart) — kalp atışının (emilirdi, emildi)'si."""
        self._dusen = [m for m in self._dusen if mono - m <= SAAT_SN]
        return 0, len(self._dusen)

    # ------------------------------------------------------------ iç işler --

    @staticmethod
    def _motosiklet(o: Olay) -> bool:
        return getattr(o.iz.gecis, "arac_sinif", None) == arac.MOTOSIKLET

    def _coz(self, izci, mono: float) -> None:
        self._yonlu = [(o, m) for o, m in self._yonlu if mono - m <= EMME_HAFIZA_SN]
        kalan = []
        for t in self._tutulan:
            if self._kart_mi(t.olay, mono):
                kalan.append(t)
            elif self._gonder(t.olay, mono):              # karar değişti: yeni kararıyla
                self._yonlu.append((t.olay, mono))
        self._tutulan = []
        canli = [] if izci is None else [z for z in izci.izler if bekleyen_iz(z, mono)]
        for grup in self._gruplar(kalan):
            grup = self._kararla_dusur(grup, mono)
            if not grup:
                continue
            uyeler = {id(t.olay.iz) for t in grup}
            if (mono - min(t.geldi for t in grup) < TUTMA_EN_COK_SN
                    and any(id(z) not in uyeler and ayni_gecis(t.olay.iz, z, t.olay.tur, None)
                            for t in grup for z in canli)):
                self._tutulan.extend(grup)
                continue
            self._sonuclandir(grup, mono)

    def _uyar(self, p: Olay, r: Olay, kapsar: bool) -> bool:
        """
        Plakalar aynı aracı mı söylüyor. `kapsar` (r ele alınmış karar): p'nin
        her plakası r'de (bir karakter payıyla) olmalı. Değilse (iki kart
        adayı): ikisinde de plaka varsa en az biri ortak olmalı.
        """
        pp, rr = self._plakalar(p.iz.gecis), self._plakalar(r.iz.gecis)

        def yakin(x, y):
            return x == y or plaka.bir_fark(x, y)
        if kapsar:
            return all(any(yakin(x, y) for y in rr) for x in pp)
        return not pp or not rr or any(yakin(x, y) for x in pp for y in rr)

    def _gruplar(self, tutulan: list[_Tutulan]) -> list[list[_Tutulan]]:
        """Aynı geçişin bekleyen kartları (birbirine ayni_gecis ile bağlı)."""
        ust = list(range(len(tutulan)))

        def kok(i):
            while ust[i] != i:
                ust[i] = ust[ust[i]]
                i = ust[i]
            return i
        for i, a in enumerate(tutulan):
            for j in range(i):
                b = tutulan[j]
                if (ayni_gecis(a.olay.iz, b.olay.iz, a.olay.tur, b.olay.tur)
                        and self._uyar(a.olay, b.olay, kapsar=False)):
                    ust[kok(i)] = kok(j)
        gruplar: dict[int, list[_Tutulan]] = {}
        for i, t in enumerate(tutulan):
            gruplar.setdefault(kok(i), []).append(t)
        return list(gruplar.values())

    def _kararla_dusur(self, grup: list[_Tutulan], mono: float) -> list[_Tutulan]:
        """Aynı geçişte ele alınmış karar varsa o yöndeki (ve yönsüz) kartlar düşer."""
        kapsayan: dict[int, tuple[Olay, str]] = {}
        for t in grup:
            for r, _ in self._yonlu:
                neden = ayni_gecis(t.olay.iz, r.iz, t.olay.tur, r.tur)
                if neden and self._uyar(t.olay, r, kapsar=True):
                    kapsayan[id(t)] = (r, neden)
                    break
        for t in grup:
            if id(t) not in kapsayan:
                r = self._ikiz_karari(t.olay, mono)
                if r is not None:
                    kapsayan[id(t)] = (r, f"{self.ikiz_sn:g} sn içinde ikiz")
        if not kapsayan:
            return grup
        kalan = []
        for t in grup:
            y = _yonu(t.olay.tur)
            r, neden = kapsayan.get(id(t), (None, None))
            if r is None:
                for r2, _ in kapsayan.values():
                    y2 = _yonu(r2.tur)
                    if y2 is None or y is None or y2 == y:
                        r, neden = r2, "aynı geçişin kararı"
                        break
            if r is None:
                kalan.append(t)
            else:
                self._dusur(t.olay, r, neden, mono)
        return kalan

    def _ikiz_karari(self, p: Olay, mono: float) -> Olay | None:
        """
        1.4.6 C (sahibin kararı 25.11): 23–24.11'de aracın kuyruğu kararın 5–24
        sn ardından kapıda doğup kapıda kayboldu (GECIT_ARA_SN'nin 2 sn'si
        tutmadı). Plakası okunmamış KAPIDA_KAYBOLDU, ele alınmış bir GİRDİ /
        ÇIKTI KARARININ (kart değil) ardından `ikiz_sn` içinde doğduysa o
        geçişin ikizidir. Pencere kararın ELE ALINDIĞI andan sayılır (giren
        araç park edip izlenmeye devam etse de). Baş / kuyruk kuralının yer ve
        yön şartları aynen: parça aracın geçtiği bir yerde doğmuş olmalı
        (kutularından birinin GECIT_YER_PAY genişletilmişinde) ve aracın o
        uçtaki yürüyüşüne TERS yürümemeli (arkadan içeri giren başka araç).
        0 = kural kapalı.
        1.4.7 F8 (sahibin kararı 28.11; 28.11 16:51 beyaz kamyonet çıkarken):
        en çok GECIT_TERS_PARCA_GORUNUM görünümlük plakasız GİRDİ, ele alınmış
        bir ÇIKTI kararının kutusunda aynı pencerede doğduysa o çıkışın
        ikizidir — burada ters yürüyüş şartı yok (parça çıkan aracın üstünde
        içeri "yürüdü"). Gerçek, yönü bilinen kararlar asla birleşmez (ayni_gecis).
        """
        ters_parca = (p.tur == "GIRDI" and p.iz.gorunum_no <= GECIT_TERS_PARCA_GORUNUM)
        if (self.ikiz_sn <= 0 or (p.tur != "KAPIDA_KAYBOLDU" and not ters_parca)
                or self._plakalar(p.iz.gecis)):
            return None
        sp = p.iz.kutu_gecmisi()
        if not sp:
            return None
        d_p = _yurume(sp[0][1], sp[min(len(sp), 4) - 1][1])
        for r, m in reversed(self._yonlu):
            if (r.tur not in YONLU_OLAYLAR or r.iz is p.iz
                    or (ters_parca and r.tur != "CIKTI")
                    or not r.iz.dogum_mono <= p.iz.dogum_mono <= m + self.ikiz_sn):
                continue
            sr = r.iz.kutu_gecmisi()
            if not sr or not any(_merkezi_icinde(sp[0][1], k, GECIT_YER_PAY) for _, k in sr):
                continue
            uc = (_yurume(sr[-2][1], sr[-1][1]) if r.tur == "CIKTI" and len(sr) >= 2
                  else _yurume(sr[0][1], sr[min(len(sr), 4) - 1][1]))
            if (not ters_parca and _ters(uc, d_p)) or self._kart_mi(r, mono):
                continue
            return r
        return None

    def _sira(self, t: _Tutulan):
        g = t.olay.iz.gecis
        return (bool(self._plakalar(g)), getattr(g, "arac_max", None) or 0.0,
                t.olay.iz.gorulme, -t.geldi)

    def _sonuclandir(self, grup: list[_Tutulan], mono: float) -> None:
        """Yön başına BİR kart; yönü bilinen kart gidiyorsa yönsüzler düşer."""
        kova: dict[str | None, list[_Tutulan]] = {}
        for t in grup:
            kova.setdefault(_yonu(t.olay.tur), []).append(t)
        giden = [max(kova[y], key=self._sira) for y in ("GIRDI", "CIKTI") if y in kova]
        if not giden:
            giden = [max(kova[None], key=self._sira)]
        giden.sort(key=lambda t: t.geldi)
        for g in giden:
            if self._gonder(g.olay, mono):
                self._yonlu.append((g.olay, mono))
        for t in grup:
            if any(t is g for g in giden):
                continue
            y = _yonu(t.olay.tur)
            r = next((g for g in giden if _yonu(g.olay.tur) == y), giden[0])
            self._dusur(t.olay, r.olay, "aynı geçişin kartı", mono)

    def _dusur(self, p: Olay, r: Olay, neden: str, mono: float) -> None:
        self._dusen.append(mono)
        self._yaz(f"[i] {gunluk.EMILDI_ISARETI}: iz {p.iz.id} → iz {r.iz.id} "
                  f"({_OLAY_ADI.get(r.tur, r.tur)}, {neden}) — "
                  f"{_OLAY_ADI.get(p.tur, p.tur)} kartı gönderilmedi")
        if self._birakinca is not None:
            self._birakinca(p, r, mono)
