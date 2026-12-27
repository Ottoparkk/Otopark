# -*- coding: utf-8 -*-
"""
Plaka bulucu + okuyucu (köprü 1.3.0).

Köprü 1.2.x her aracın fotoğrafını sunucuya gönderiyor, plakayı bulutta bir
model okuyordu. 1.3.0'dan beri plakayı BU BİLGİSAYAR okur (işletme sahibinin
kararı, 2026-11-06): kamera menüsü (SMD) ayarı yok, okuma başına ücret yok,
internet beklemesi yok. Sunucuya yalnızca EMİN olunan plaka metni ve saklanan
fotoğraf gider; emin olunamayan araç personele düşer ("Çözülmemiş kayıtlar").

İki model, ikisi de ONNX, ikisi de onnxruntime ile işlemcide:
  · bulucu  — open-image-models `yolo-v9-t-640-license-plate-end2end`
              (kod MIT; ağırlıkların lisansı yazılı değil — sahip bu riski
              kabul etti). Karede plakanın KUTUSUNU bulur, okumaz. 640 seçildi:
              sahadaki küçük arka plakalar (kırpıntıda 65–110 px) 512'de
              kaçıyor, 640 %94–99.5 buluyor (Faz 0, 2026-11-06).
  · okuyucu — fast-plate-ocr `cct-s-v2-global` (kod ve ağırlıklar MIT,
              yazarı 2026-10-20). 66 bölge, Türkiye dahil; 2.359 Türk
              plakasında tek karede %97.5 tam doğru.

Ön işlem upstream paketlerle BİREBİR (open-image-models 0.5.1 letterbox,
fast-plate-ocr 1.1.0 resize); paketlerin kendisi gömülmez — yalnızca modeller
ve bu dosya. Modellerin SHA-256'sı sabit: değişmiş dosya yüklenmez.

Emin olma kuralları — tek karede bile yanlış plakaya bilet açılmasın:
  1. Yalnızca TAM plaka okunur: kutu kırpıntının (ve L şeklindeki kesik
     köşenin) kenarlarından uzak. Kenara değen plakada okuyucu eksik haneyi
     "tahmin eder" ve emin görünür (Faz 0'da görüldü).
  2. Okuma İKİ kez yapılır — dar kutu ve %10/%15 genişletilmiş kutu — ve
     ikisi aynı plakayı her karakterde ≥ PLAKA_OKU_ESIK ile vermelidir. Dar
     kutu son haneyi kesebilir, geniş kutu eğik plakada araba gövdesini
     görüp şaşırabilir; ikisi birden aynı yanlışı yapmadı (Faz 0).
  3. Kısıtlı çözüm: karakterler Türk plaka biçimine göre seçilir (il 01–81,
     harf yerinde harf, rakam yerinde rakam) ama körlemesine "O→0" düzeltmesi
     YOK — zorla seçilen karakterin olasılığı düşük kalır, okuma emin sayılmaz.
  4. Oylama: aynı aracın en az iki FARKLI görünümü (Oylama) aynı plakayı
     vermeli; tek görünümde ancak her karakter ≥ PLAKA_TEK_ESIK ise.

Ayarlar içe aktarmada değil BAŞLATIRKEN okunur (köprü bu modülü ayar dosyasını
yüklemeden önce içe aktarır): bozuk bir değer köprüyü düşürmez, varsayılana
döner ve uyarılır.
"""
from __future__ import annotations

import copy
import hashlib
import itertools
import math
import os
import re
from typing import NamedTuple

import cv2
import numpy as np

# ------------------------------------------------------------------ modeller ---


class ModelDosyasi(NamedTuple):
    dosya: str
    sha256: str
    kaynak: str


BULUCU = ModelDosyasi(
    "yolo-v9-t-640-license-plates-end2end.onnx",
    "c3c1026ca7d0585dd88084d68182dd897113712fa734ae1557ca70174440c076",
    "https://github.com/ankandrew/open-image-models/releases/download/assets/"
    "yolo-v9-t-640-license-plates-end2end.onnx",
)
OKUYUCU = ModelDosyasi(
    "cct_s_v2_global.onnx",
    "384bbbd2cea3ef54761d3df70822ef3a349ee1a112aeafddbe0e3ba06bc6e47b",
    "https://github.com/ankandrew/cnn-ocr-lp/releases/download/arg-plates/cct_s_v2_global.onnx",
)
# Paketlenmiş sürümde bu dosya _internal\ içindedir ve modeller _internal\modeller\
# altına konur (paketle.py --add-data); kaynaktan çalışırken yanındaki modeller\.
MODEL_DIZINI = os.path.join(os.path.dirname(os.path.abspath(__file__)), "modeller")

BULUCU_BOYUT = 640
# cct_s_v2_global_plate_config.yaml'dan (fast-plate-ocr): 64×128, RGB, oran
# korunmaz, doğrusal ara değerleme, 10 slot, dolgu "_".
OKUYUCU_EN, OKUYUCU_BOY = 128, 64
ALFABE = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ_"
DOLGU = "_"
SLOT = 10

# Sunucuyla AYNI desen (supabase/functions/_shared/vlm.ts TR_PLAKA; test_plaka
# metni karşılaştırır). Q, W, X yönetmelikte yok.
TR_PLAKA = re.compile(
    r"^(?:0[1-9]|[1-7][0-9]|8[01])(?:[A-PR-VYZ][0-9]{4,5}|[A-PR-VYZ]{2}[0-9]{3,4}"
    r"|[A-PR-VYZ]{3}[0-9]{2,3})$"
)
HARFLER = "ABCDEFGHIJKLMNOPRSTUVYZ"
_RAKAM_I = [ALFABE.index(c) for c in "0123456789"]
_HARF_I = [ALFABE.index(c) for c in HARFLER]
_DOLGU_I = ALFABE.index(DOLGU)
_YAPILAR = ((1, 4), (1, 5), (2, 3), (2, 4), (3, 2), (3, 3))     # (harf, rakam)
_ILLER = [f"{i:02d}" for i in range(1, 82)]

# Okumadan önce genişletme (her yana): kural 2'nin ikinci kırpıntısı.
PAY_X, PAY_Y = 0.10, 0.15
# Kutunun bu kadarı kesilen köşede kalıyorsa kutu hiç sayılmaz (L şekli).
HARIC_DUSUR = 0.20

# Oylama varsayılanları (Faz 0).
K_OY, ORAN, M_KUTU = 2, 0.6, 2


class PlakaHatasi(Exception):
    """Okuyucu kullanılamıyor — sebep kullanıcıya gösterilecek Türkçe metin."""


class HizlandiriciHatasi(Exception):
    """
    1.4.2: grafik işlemcisi (OpenVINO) açılamadı ya da bir çağrıda bozuldu.
    Burada tanımlı (hizlandirici.py değil): plaka ve arac onu yakalar,
    hizlandirici ise ikisini içe aktarır.
    """


# 1.4.2: çalışırken grafik işlemcisini bırakıp işlemciye geçen modeller (ad),
# geçiş sırasıyla. Kalp satırı (hizlandirici.kalp_etiketi) bunu söyler.
GPU_BIRAKILANLAR: list[str] = []
# Bir çağrı grafik işlemcisinde kaç kez denenir (sahibin isteği, 2026-11-13:
# tek hatada işlemciye düşmesin). Üçü de olmazsa AYNI çağrı işlemcide yapılır.
GPU_DENEME = 3


# ------------------------------------------------------------------ ayarlar ----

AYAR_ADLARI = ("PLAKA_BUL", "PLAKA_BUL_ESIK", "PLAKA_OKU_ESIK", "PLAKA_TEK_ESIK",
               "PLAKA_GIRIS_TEK_ESIK", "PLAKA_IPLIK", "PLAKA_BEKLE_SN",
               "ARAC_BUL", "ARAC_BUL_ESIK", "ARAC_GECIS_ESIK", "PLAKA_TAM", "TAKIP",
               "PLAKA_BIRLESIK", "HIZLANDIRICI", "ARAC_MODEL", "ARAC11_BUL_ESIK",
               "ARAC11_GECIS_ESIK", "KLIP", "PARK_GORUNUR",
               "ARAC11_MOTO_ESIK", "TEK_KARAR", "IZ_ONAY", "BYTE_ESLES",
               "ARAC11_KART_ESIK", "IKIZ_SN", "PLAKA_KIRPIK", "PLAKA_ICERIDE_TAZE_SN",
               "KLIP_GUN", "KLIP_GB", "KART_GORUNUM", "CIKIS_KENARI", "TAM_KARE",
               "KAMERA_SAAT")


# 1.4.8 F3c (sahibin kararı 30.11; 35CLS67 11:07 GİRDİ 0.9894 kart oldu): GİRDİ
# olayında tek görünüm bu eşikle emin — bilet açılır. Kanıt: denetlenen 8 tek
# görünüm okumasının 8'i doğru harf. ÇIKTI'da 0.99 + tek_kare_emin (099) kalır.
# 01.12 (sahibin kararı): ayar PLAKA_GIRIS_TEK_ESIK — sahada 0.99 yazılıp köprü
# yeniden başlatılınca kural kapanır (yeniden kurulum gerekmez).
GIRIS_TEK_ESIK = 0.95

# 1.4.8 N5 (01.12 11:59, 35TN088 — araç 11:54'te çıkmıştı, eski park izi 5 dk
# sonra onun plakasıyla "içeride" sordu): içeride sorusu yalnızca olaydan önceki
# bu kadar saniye içinde okunmuş plakayla sorulur.
ICERIDE_TAZE_SN = 60.0


def _oran(alt_dahil: bool):
    def gecerli(v: float) -> bool:
        return (v >= 0 if alt_dahil else v > 0) and v <= 1
    return gecerli


KENARLAR = ("sol", "sag", "ust", "alt")


def _kenarlar(s: str) -> tuple:
    """1.4.9 B: "sol, ust" → ("sol", "ust") (sıralı, tekrarsız); "yok" → ()."""
    s = s.strip().lower()
    if s == "yok":
        return ()
    return tuple(sorted({p.strip() for p in s.split(",") if p.strip()}))


def _kenarlar_gecerli(v: tuple) -> bool:
    return all(k in KENARLAR for k in v)


_KURALLAR = (
    # ortam adı, anahtar, varsayılan, çevirici, geçerlilik
    ("PLAKA_BUL", "acik", True, lambda s: {"1": True, "0": False}[s.strip()], lambda v: True),
    ("PLAKA_BUL_ESIK", "bul_esik", 0.30, float, lambda v: 0 < v < 1),
    ("PLAKA_OKU_ESIK", "oku_esik", 0.95, float, _oran(False)),
    ("PLAKA_TEK_ESIK", "tek_esik", 0.99, float, _oran(False)),
    ("PLAKA_GIRIS_TEK_ESIK", "giris_tek_esik", GIRIS_TEK_ESIK, float, _oran(False)),
    # 1.3.2: sahadaki dizüstünde (8 mantıksal işlemci) kare başına plaka + araç
    # bulucu 1 iplikte 410 ms, 2 iplikte 268 ms, 4 iplikte 241 ms (2026-11-07).
    ("PLAKA_IPLIK", "iplik", 2, int, lambda v: 1 <= v <= 8),
    ("PLAKA_BEKLE_SN", "bekle_sn", 0.4, float, lambda v: 0 <= v <= 5),
    # 1.3.4: plaka küçültülmüş kırpıntıda BULUNUR, TAM çözünürlükten okunur
    # (sahada 2124 px'lik kırpıntı 1568'e küçülüyordu). 0 = 1.3.3 davranışı.
    ("PLAKA_TAM", "tam", True, lambda s: {"1": True, "0": False}[s.strip()], lambda v: True),
    # 1.3.1 araç bulucu (arac.py). Faz 0: araçlar 0.40-0.94, insanlar ≤0.27.
    # Duran şey ARAC_BUL_ESIK altındaysa araç sayılmaz; durmadan geçen plakasız
    # şey ancak ARAC_GECIS_ESIK'i geçerse araç sayılır (gölge kart açmasın).
    ("ARAC_BUL", "arac_acik", True, lambda s: {"1": True, "0": False}[s.strip()], lambda v: True),
    ("ARAC_BUL_ESIK", "arac_esik", 0.35, float, lambda v: 0 < v < 1),
    ("ARAC_GECIS_ESIK", "arac_gecis_esik", 0.60, float, lambda v: 0 < v < 1),
    # 1.4.0: her aracı izle (takip.py), karar araç başına bir kez. 0 = 1.3.4
    # geçiş kuralı birebir. Araç bulucu yok/bozuksa zaten 1.3.4'e döner.
    ("TAKIP", "takip", True, lambda s: {"1": True, "0": False}[s.strip()], lambda v: True),
    # 1.4.1: çok karede birleştirme (Oylama.birlesik; yalnızca izleme kipinde).
    # 0 = yalnızca tek karede %95 iki görünüm kuralı.
    ("PLAKA_BIRLESIK", "birlesik", True, lambda s: {"1": True, "0": False}[s.strip()],
     lambda v: True),
    # 1.4.2: modeller grafik işlemcisinde (OpenVINO). CPU = 1.4.1 kümesi
    # (ORT-CPU + YOLOX-tiny); GPU açılamazsa köprü kendiliğinden ona döner.
    ("HIZLANDIRICI", "hizlandirici", "GPU", lambda s: s.strip().upper(),
     lambda v: v in ("GPU", "CPU")),
    # Grafik işlemcisindeki araç modeli. "otomatik": YOLO11s'in eşikleri
    # ölçülene kadar (arac.YOLO11S.yer_tutucu) tiny; işlemci kümesi hep tiny.
    ("ARAC_MODEL", "arac_model", "otomatik", lambda s: s.strip().lower(),
     lambda v: v in ("otomatik", "yolo11s", "tiny")),
    # YOLO11s'in eşikleri (puan ölçeği YOLOX'tan farklı). Boş = profilin değeri.
    ("ARAC11_BUL_ESIK", "arac11_esik", None, float, lambda v: 0 < v < 1),
    ("ARAC11_GECIS_ESIK", "arac11_gecis_esik", None, float, lambda v: 0 < v < 1),
    # 1.4.3 (sahibin kararı 20.11): yönü bilinmeyen plakasız kapı olayı puanını
    # motosikletten alıyorsa gereken puan. 1.4.4 (21.11): her plakasız olayda,
    # arac.YOLO11S.moto_esik 0.70. Boş = profilin değeri; 0.30 (doğum eşiği) =
    # kural kapalı (sahada geri alma).
    ("ARAC11_MOTO_ESIK", "arac11_moto_esik", None, float, lambda v: 0 < v < 1),
    # 1.4.6 B (sahibin kararı 25.11): plakasız kapı kartının araç puanı
    # (arac.YOLO11S.kart_esik 0.75). Boş = profilin değeri; 0.30 = kural kapalı.
    ("ARAC11_KART_ESIK", "arac11_kart_esik", None, float, lambda v: 0 < v < 1),
    # 1.4.9 A (sahibin kararı 02.12; 35BJG676 minibüs 6 görünüm 0.63, kart
    # yoktu): kapıda en az bu kadar görünümle plakasız kaybolan, motosiklet
    # olmayan iz kart_esik'e bakmaz. 15.11–02.12: 18 günde 5 kart; 4 görünümde
    # el arabası 0.74 otomobildi. 0 = kapalı (1.4.8).
    ("KART_GORUNUM", "kart_gorunum", 6, int, lambda v: v == 0 or 2 <= v <= 100),
    # 1.4.9 B (sahibin kararı 02.12; 35EK1468 sol sıradan çıkıp kırpıntının
    # SOL kenarından gitti, bileti açık kaldı): otoparkın içinden bu kenar(lar)da
    # hareket hâlinde kaybolan araç "olası çıkış" kartı olur (plakasız; hiçbir
    # bileti kapatmaz). Virgülle: sol, sag, ust, alt. "yok" = kapalı.
    ("CIKIS_KENARI", "cikis_kenari", ("sol",), _kenarlar, _kenarlar_gecerli),
    # 1.4.5 (sahibin kararları 22.11) — üçü de varsayılan AÇIK; sahada bir
    # parça sorun çıkarırsa kopru-ortak.json'a "0" yazılıp yeniden başlatılır.
    # A: bir geçiş = bir karar (takip.Gecitci; 1.4.3'ün PARCA_EMME'si bunun
    # yerine geçti). Aynı araca ait ikinci izin kartı gönderilmez.
    ("TEK_KARAR", "tek_karar", True, lambda s: {"1": True, "0": False}[s.strip()],
     lambda v: True),
    # 1.4.6 C (sahibin kararı 25.11): karardan sonra bu kadar saniye içinde
    # doğan plakasız "kapıda kayboldu" izi o aracın ikizidir (takip.Gecitci).
    # 0 = kapalı (1.4.5 gibi yalnızca 2 sn'lik baş / kuyruk). TEK_KARAR=0 iken
    # etkisiz.
    ("IKIZ_SN", "ikiz_sn", 25.0, float, lambda v: 0 <= v <= 60),
    # B: yalnızca tek karede görülen aracın kartı ancak plakası okunduysa.
    ("IZ_ONAY", "iz_onay", True, lambda s: {"1": True, "0": False}[s.strip()],
     lambda v: True),
    # C: araç izcisinde ByteTrack eşleştirmesi (esles.py: Kalman + en iyi atama).
    ("BYTE_ESLES", "byte_esles", True, lambda s: {"1": True, "0": False}[s.strip()],
     lambda v: True),
    # 1.4.3 (1d, sahibin kararı 17.11): yönü bilinmeyen olayın klibi (klip.py) —
    # yalnızca bu bilgisayarda, KLIP_GUN gün. Varsayılan KAPALI.
    ("KLIP", "klip", False, lambda s: {"1": True, "0": False}[s.strip()], lambda v: True),
    # 1.4.8 (sahibin kararı 02.12): klip klasörü bu kadar gün / GB tutulur
    # (sınır aşılınca önce en eski). Plaka kırpıkları da KLIP_GUN gün.
    ("KLIP_GUN", "klip_gun", 14, int, lambda v: 1 <= v <= 365),
    ("KLIP_GB", "klip_gb", 10.0, float, lambda v: 0 < v < 1000),
    # 1.4.6 L (sahibin kararı 25.11): kartın en iyi plaka kırpığı bu
    # bilgisayarda (%PROGRAMDATA%\Otopark\plaka-kirpik, KLIP_GUN gün). Varsayılan AÇIK.
    # 1.4.9 C (sahibin kararı 02.12): plakasız kapı olayında kırpıntının TAM
    # çözünürlüklü kareleri (%PROGRAMDATA%\Otopark\tam-kare, KLIP_GUN gün;
    # gönderilmez) — plakanın neden okunmadığı `--tam-kare` ile görülür.
    # KLIP=1 ister. Varsayılan AÇIK.
    ("TAM_KARE", "tam_kare", True, lambda s: {"1": True, "0": False}[s.strip()],
     lambda v: True),
    ("PLAKA_KIRPIK", "plaka_kirpik", True, lambda s: {"1": True, "0": False}[s.strip()],
     lambda v: True),
    # 1.4.3 (sahip 19.11): modeller kırpma alanının DIŞINI da görür (izleme
    # karelerinde); olay yalnızca alana/kapıya girmiş izden çıkar. Hareket,
    # fotoğraf, klip ve 1.3.4 geçiş kuralı maskeli kalır. Yalnızca çokgenle
    # çalışır. Varsayılan KAPALI: sahip sahada denedikten sonra açar.
    ("PARK_GORUNUR", "park_gorunur", False, lambda s: {"1": True, "0": False}[s.strip()],
     lambda v: True),
    # 1.4.8 N5 (01.12 11:59, 35TN088): içeride sorusu yalnızca bu kadar saniye
    # içinde okunmuş plakayla. 86400 = kapalı (köprü yeniden başlatılır).
    ("PLAKA_ICERIDE_TAZE_SN", "iceride_taze_sn", ICERIDE_TAZE_SN, float,
     lambda v: 0 < v <= 86400),
    # 1.4.11 (sahibin kararı 27.12): kameranın gündüz / gece saatleri her gece
    # güneşten yazılır (kamera_saat.py). 0 = köprü kameraya dokunmaz.
    ("KAMERA_SAAT", "kamera_saat", True, lambda s: {"1": True, "0": False}[s.strip()],
     lambda v: True),
)


def calisma_ayarlari(ek: dict | None = None) -> tuple[dict, list[str]]:
    """
    (ayarlar, uyarılar). Ortam önce gelir (kopru'nun `setdefault` kuralı),
    sonra `ek` (`--plaka` kipinde şeridin ayar dosyası). Bozuk değer ASLA
    istisna fırlatmaz: varsayılan kullanılır ve uyarı satırı döner.
    """
    ayar: dict = {}
    uyarilar: list[str] = []
    for ad, anahtar, varsayilan, cevir, gecerli in _KURALLAR:
        ham = os.environ.get(ad)
        if ham is None and ek is not None and ek.get(ad) is not None:
            ham = str(ek[ad])
        if ham is None or ham.strip() == "":
            ayar[anahtar] = varsayilan
            continue
        try:
            deger = cevir(ham)
            if isinstance(deger, float) and not math.isfinite(deger):
                raise ValueError
            if not gecerli(deger):
                raise ValueError
            ayar[anahtar] = deger
        except (ValueError, KeyError, TypeError):
            ayar[anahtar] = varsayilan
            uyarilar.append(f"{ad}={ham!r} geçersiz — varsayılan {varsayilan} kullanılıyor")
    return ayar, uyarilar


# --------------------------------------------------------------- plaka kuralı --

def bir_fark(a: str | None, b: str | None) -> bool:
    """supabase 037 `plaka_yakin` ile birebir: tek değişim / tek eksik-fazla."""
    if a is None or b is None or len(a) < 5 or len(b) < 5 or a == b:
        return False
    if len(a) == len(b):
        return sum(1 for x, y in zip(a, b) if x != y) == 1
    if abs(len(a) - len(b)) == 1:
        uzun, kisa = (a, b) if len(a) > len(b) else (b, a)
        return any(uzun[:i] + uzun[i + 1:] == kisa for i in range(len(uzun)))
    return False


# ----------------------------------------------------------- görüntü hazırlığı -

class Kutu(NamedTuple):
    """Kırpıntı (kirpik) piksellerinde plaka kutusu."""
    x1: float
    y1: float
    x2: float
    y2: float
    skor: float


def letterbox(img: np.ndarray, n: int = BULUCU_BOYUT):
    """open-image-models 0.5.1 `preprocess` ile birebir: (girdi, r, dw, dh)."""
    h, w = img.shape[:2]
    r = min(n / h, n / w)
    nw, nh = int(round(w * r)), int(round(h * r))
    dw, dh = (n - nw) / 2, (n - nh) / 2
    if (w, h) != (nw, nh):
        img = cv2.resize(img, (nw, nh), interpolation=cv2.INTER_LINEAR)
    ust, alt = int(round(dh - 0.1)), int(round(dh + 0.1))
    sol, sag = int(round(dw - 0.1)), int(round(dw + 0.1))
    img = cv2.copyMakeBorder(img, ust, alt, sol, sag, cv2.BORDER_CONSTANT, value=(114, 114, 114))
    x = (img.transpose((2, 0, 1))[::-1] / 255.0).astype(np.float32)     # BGR → RGB, CHW
    return np.ascontiguousarray(x[None]), r, dw, dh


def kutulari_coz(cikti: np.ndarray, r: float, dw: float, dh: float, esik: float,
                 en: int, boy: int) -> list[Kutu]:
    """Model satırları [b, x1, y1, x2, y2, sınıf, skor] → kırpıntı kutuları (skora göre)."""
    kutular = []
    for satir in np.asarray(cikti).reshape(-1, 7).tolist():
        if satir[0] < 0:
            continue        # 1.4.2: OpenVINO'nun dolgu satırı (görüntü sırası -1)
        skor = float(satir[6])
        if skor < esik:
            continue
        x1 = min(max((satir[1] - dw) / r, 0.0), float(en))
        y1 = min(max((satir[2] - dh) / r, 0.0), float(boy))
        x2 = min(max((satir[3] - dw) / r, 0.0), float(en))
        y2 = min(max((satir[4] - dh) / r, 0.0), float(boy))
        if x2 - x1 <= 0 or y2 - y1 <= 0:
            continue
        kutular.append(Kutu(x1, y1, x2, y2, skor))
    kutular.sort(key=lambda k: -k.skor)
    return kutular


def _paylar(en: int, boy: int) -> tuple[float, float]:
    return max(3.0, 0.01 * en), max(3.0, 0.01 * boy)


# 1.3.3: en çok bu kadar kesilen köşe (park etmiş araçların üstü).
HARIC_EN_COK = 3


def haric_listesi(haric) -> tuple:
    """
    Kesilen köşe(ler) → dikdörtgen demeti ((x, y, w, h), …).

    İKİ biçimi ayıran TEK yer: None → (), tek dikdörtgen (dört sayı — 1.3.0
    biçimi) → bir elemanlı demet, dikdörtgen dizisi → demet. Kesilen köşeyi
    açan her fonksiyon bunu çağırır; eski çağıranlar değişmeden çalışır.
    """
    if haric is None:
        return ()
    if isinstance(haric, AlanMaskesi):
        # 1.4.0: çokgen alan dikdörtgen listesi DEĞİLDİR. Onu buraya getiren
        # yol çokgen dalını unutmuştur — sessizce "kesilen köşe yok" saymak
        # yerine düşer (test_haric_listesi_alan_maskesini_kabul_etmez).
        raise TypeError("AlanMaskesi dikdörtgen listesi değildir")
    ogeler = list(haric)
    if len(ogeler) == 4 and all(isinstance(v, (int, float, np.integer, np.floating)) for v in ogeler):
        return (tuple(v.item() if hasattr(v, "item") else v for v in ogeler),)
    return tuple(tuple(r) for r in ogeler)


def kesisim_parcalari(haric):
    """
    Birleşim alanı için (işaret, (x1, y1, x2, y2)) parçaları: dikdörtgenlerin
    boş olmayan her alt kümesinin kesişimi (içerme-dışlama). Üst üste binen
    kesilen köşeler böylece İKİ KEZ sayılmaz. En çok 3 alan → en çok 7 parça.
    """
    kutular = [(x, y, x + w, y + h) for x, y, w, h in haric_listesi(haric)]
    for n in range(1, len(kutular) + 1):
        for grup in itertools.combinations(kutular, n):
            x1, y1 = max(g[0] for g in grup), max(g[1] for g in grup)
            x2, y2 = min(g[2] for g in grup), min(g[3] for g in grup)
            if x2 > x1 and y2 > y1:
                yield (1 if n % 2 else -1), (x1, y1, x2, y2)


def kesilen_alan(x1: float, y1: float, x2: float, y2: float, haric) -> float:
    """(x1, y1, x2, y2) kutusunun kesilen köşelerin BİRLEŞİMİNDE kalan alanı."""
    toplam = 0.0
    for isaret, (a1, b1, a2, b2) in kesisim_parcalari(haric):
        ix = max(0.0, min(x2, a2) - max(x1, a1))
        iy = max(0.0, min(y2, b2) - max(y1, b1))
        toplam += isaret * ix * iy
    return toplam


def tam_mi(k: Kutu, en: int, boy: int, haric: tuple | None = None) -> bool:
    """
    Kutu kırpıntının her kenarından (ve HER kesilen köşeden) en az
    max(3 px, %1) uzakta mı? Değiyorsa plaka büyük olasılıkla kesik: okunmaz.
    """
    if isinstance(haric, AlanMaskesi):
        return haric.tam_mi(k)
    px, py = _paylar(en, boy)
    if k.x1 < px or k.y1 < py or k.x2 > en - px or k.y2 > boy - py:
        return False
    for hx, hy, hw, hh in haric_listesi(haric):
        ex1, ey1, ex2, ey2 = hx - px, hy - py, hx + hw + px, hy + hh + py
        if k.x1 < ex2 and k.x2 > ex1 and k.y1 < ey2 and k.y2 > ey1:
            return False
    return True


def haric_orani(k: Kutu, haric: tuple | None) -> float:
    """Kutunun kesilen köşelerde (birleşimlerinde) kalan alan oranı (0..1)."""
    if isinstance(haric, AlanMaskesi):
        return haric.oran(k)
    alan = (k.x2 - k.x1) * (k.y2 - k.y1)
    if alan <= 0:
        return 0.0
    return kesilen_alan(k.x1, k.y1, k.x2, k.y2, haric) / alan


# ------------------------------------------- 1.4.0: kırpma ALANI (çokgen) ----

# Kırpma sayfasında tıklanan alanın en çok köşesi.
COKGEN_EN_COK = 8
# Bundan küçük alan çizim hatasıdır (8×8 px): köprü hiçbir şey göremezdi.
COKGEN_EN_AZ_ALAN = 64
# Kayan nokta payı (piksel): sınırdaki kutu yuvarlama hatasıyla dışarı taşmasın.
_KAYAN = 1e-6


def _yon(a, b, c) -> int:
    v = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
    return (v > 0) - (v < 0)


def _uzerinde(a, b, c) -> bool:
    """c, a-b doğru parçasının üzerinde mi (üç nokta aynı doğrudayken)."""
    return min(a[0], b[0]) <= c[0] <= max(a[0], b[0]) and min(a[1], b[1]) <= c[1] <= max(a[1], b[1])


def _parcalar_kesisir(a, b, c, d) -> bool:
    """a-b ile c-d doğru parçaları kesişiyor ya da DEĞİYOR mu."""
    y1, y2, y3, y4 = _yon(a, b, c), _yon(a, b, d), _yon(c, d, a), _yon(c, d, b)
    if y1 != y2 and y3 != y4:
        return True
    return ((y1 == 0 and _uzerinde(a, b, c)) or (y2 == 0 and _uzerinde(a, b, d))
            or (y3 == 0 and _uzerinde(c, d, a)) or (y4 == 0 and _uzerinde(c, d, b)))


def cokgen_alani(noktalar) -> float:
    """Ayakkabı bağı formülü: çokgenin alanı (px²), yönden bağımsız."""
    n = len(noktalar)
    return abs(sum(noktalar[i][0] * noktalar[(i + 1) % n][1] - noktalar[(i + 1) % n][0] * noktalar[i][1]
                   for i in range(n))) / 2.0


def cokgen_coz(noktalar) -> tuple:
    """
    Tıklanan köşeler → ((x, y), …) tamsayı tuple; geçersizse ValueError
    (Türkçe). Kurallar: 3..COKGEN_EN_COK köşe, eksi olmayan tamsayılar (bool
    değil), aynı köşe iki kez yok, kenarlar birbirini KESMEZ (papyon şekli
    içini belirsiz bırakır), alan ≥ COKGEN_EN_AZ_ALAN. Köprü (KIRPMA_ALAN,
    KAPI_ALANI) ve kırpma sayfası bunu paylaşır: iki taraf ayrışamaz.
    """
    try:
        liste = [tuple(n) for n in noktalar]
    except TypeError:
        raise ValueError("alan köşelerin listesi olmalı") from None
    if not 3 <= len(liste) <= COKGEN_EN_COK:
        raise ValueError(f"alan 3 ile {COKGEN_EN_COK} arasında köşeden oluşmalı")
    for n in liste:
        if len(n) != 2 or any(isinstance(v, bool) or not isinstance(v, (int, np.integer)) for v in n):
            raise ValueError("alan köşeleri tamsayı (x, y) piksel olmalı")
        if n[0] < 0 or n[1] < 0:
            raise ValueError("alan köşeleri eksi olamaz")
    liste = [(int(x), int(y)) for x, y in liste]
    if len(set(liste)) != len(liste):
        raise ValueError("alanda aynı köşe iki kez var")
    k = len(liste)
    for i in range(k):
        for j in range(i + 1, k):
            if j == i + 1 or (i == 0 and j == k - 1):
                continue                      # komşu kenarlar köşede buluşur
            if _parcalar_kesisir(liste[i], liste[(i + 1) % k], liste[j], liste[(j + 1) % k]):
                raise ValueError("alanın kenarları birbirini kesiyor — köşeleri sırayla tıklayın")
    if cokgen_alani(liste) < COKGEN_EN_AZ_ALAN:
        raise ValueError("alan çok küçük")
    return tuple(liste)


def cokgen_kutusu(noktalar) -> tuple[int, int, int, int]:
    """Çokgenin çevreleyen dikdörtgeni (x, y, w, h) — köprü bunu kırpar."""
    xs, ys = [p[0] for p in noktalar], [p[1] for p in noktalar]
    return min(xs), min(ys), max(1, max(xs) - min(xs)), max(1, max(ys) - min(ys))


def cokgen_metni(noktalar) -> str:
    """((x, y), …) → ayar dosyasındaki "x,y;x,y;…" metni."""
    return ";".join(f"{x},{y}" for x, y in noktalar)


def cokgen_metinden(metin: str | None) -> tuple | None:
    """Ayar metni → doğrulanmış köşeler; boşsa None; bozuksa ValueError (Türkçe)."""
    metin = (metin or "").strip()
    if not metin:
        return None
    noktalar = []
    for parca in metin.split(";"):
        try:
            x, y = (int(v) for v in parca.split(","))
        except ValueError:
            raise ValueError('alan "x,y;x,y;x,y" biçiminde olmalı (piksel, en az 3 köşe)') from None
        noktalar.append((x, y))
    return cokgen_coz(noktalar)


def cokgen_dis_maskesi(noktalar, en: int, boy: int) -> np.ndarray:
    """
    (boy, en) uint8: 1 = çokgenin DIŞI. Köşeler kesirli olabilir (1/16 px
    hassasiyetle çizilir). Griye boyama (kopru.kirp_maskeli) ve kurallar
    (AlanMaskesi) bu TEK çizimi kullanır.
    """
    maske = np.ones((int(boy), int(en)), np.uint8)
    nokta = np.round(np.asarray(noktalar, dtype=np.float64) * 16).astype(np.int32)
    cv2.fillPoly(maske, [nokta.reshape(-1, 1, 2)], 0, cv2.LINE_8, 4)
    return maske


class AlanMaskesi:
    """
    1.4.0: kırpma ALANI (tıklanan çokgen), ölçeklenmiş kırpıntının
    pikselinde. Hariç dikdörtgenlerin genellemesi: alanın dışı griye boyanır
    ve plaka / araç kuralları "kesilen köşe" yerine "alanın dışı"na bakar.

    Kenar kuralı (tam_mi) eskisiyle aynı ölçüdedir: kutu, `_paylar` kadar
    genişletildiğinde alanın dışına (ya da kırpıntının dışına) TEK piksel
    taşımıyorsa tamdır. Dikdörtgen ve L şekilli alanlarda eski kuralla
    birebir aynı sonucu verir (test_alan_maskesi_*). Sayım tümleşik görüntü
    ile O(1): her karede onlarca kutu için ucuz.
    """

    def __init__(self, dis: np.ndarray):
        dis = np.asarray(dis) != 0                       # True = alanın DIŞI
        self.boy, self.en = dis.shape[:2]
        self._ii = cv2.integral(dis.astype(np.uint8))    # (boy+1, en+1)

    @classmethod
    def cokgenden(cls, noktalar, en: int, boy: int) -> "AlanMaskesi":
        """Köşeler (bu maskenin pikselinde, kesirli olabilir) → maske."""
        return cls(cokgen_dis_maskesi(noktalar, en, boy))

    def _say(self, x1: int, y1: int, x2: int, y2: int) -> int:
        ii = self._ii
        return int(ii[y2, x2]) - int(ii[y1, x2]) - int(ii[y2, x1]) + int(ii[y1, x1])

    def disarida_px(self, x1: float, y1: float, x2: float, y2: float) -> int:
        """Kutunun (dışa yuvarlanmış) piksellerinden alanın DIŞINDA kalanlar;
        kırpıntının dışına taşan pikseller de dışarıda sayılır. _KAYAN: tam
        sınırdaki kutu (515.68 − 15.68 = 499.99999999999994) eski kuraldaki
        gibi içeride sayılsın."""
        a1, b1 = math.floor(x1 + _KAYAN), math.floor(y1 + _KAYAN)
        a2, b2 = math.ceil(x2 - _KAYAN), math.ceil(y2 - _KAYAN)
        if a2 <= a1 or b2 <= b1:
            return 0
        toplam = (a2 - a1) * (b2 - b1)
        c1, d1, c2, d2 = max(a1, 0), max(b1, 0), min(a2, self.en), min(b2, self.boy)
        if c2 <= c1 or d2 <= d1:
            return toplam
        return toplam - (c2 - c1) * (d2 - d1) + self._say(c1, d1, c2, d2)

    def tam_mi(self, k) -> bool:
        px, py = _paylar(self.en, self.boy)
        return self.disarida_px(k.x1 - px, k.y1 - py, k.x2 + px, k.y2 + py) == 0

    def oran(self, k) -> float:
        """Kutunun (kırpıntı içinde kalan kısmının) alanın dışındaki oranı."""
        return float(self.oranlar(np.array([[k.x1, k.y1, k.x2, k.y2]], dtype=np.float64))[0])

    def oranlar(self, kutular: np.ndarray) -> np.ndarray:
        """(N, ≥4) x1 y1 x2 y2 → (N,) dışarıda kalan oran (vektör)."""
        k = np.asarray(kutular, dtype=np.float64)
        if k.size == 0:
            return np.zeros(0)
        k = k.reshape(-1, k.shape[-1])
        x1 = np.clip(np.floor(k[:, 0] + _KAYAN), 0, self.en).astype(np.int64)
        y1 = np.clip(np.floor(k[:, 1] + _KAYAN), 0, self.boy).astype(np.int64)
        x2 = np.clip(np.ceil(k[:, 2] - _KAYAN), 0, self.en).astype(np.int64)
        y2 = np.clip(np.ceil(k[:, 3] - _KAYAN), 0, self.boy).astype(np.int64)
        alan = np.clip(x2 - x1, 0, None) * np.clip(y2 - y1, 0, None)
        ii = self._ii.astype(np.int64)
        x2, y2 = np.maximum(x2, x1), np.maximum(y2, y1)
        dis = ii[y2, x2] - ii[y1, x2] - ii[y2, x1] + ii[y1, x1]
        with np.errstate(divide="ignore", invalid="ignore"):
            return np.where(alan > 0, dis / np.maximum(alan, 1), 0.0)


def kutu_olcekle(k: Kutu, sx: float, sy: float) -> Kutu:
    """
    1.3.4: küçültülmüş kırpıntıda bulunan kutu → tam çözünürlüklü kırpıntının
    pikselleri (sx, sy = gerçek boyut oranları). Skor değişmez.
    """
    return Kutu(k.x1 * sx, k.y1 * sy, k.x2 * sx, k.y2 * sy, k.skor)


def genislet(k: Kutu, px: float, py: float, en: int, boy: int) -> Kutu:
    w, h = k.x2 - k.x1, k.y2 - k.y1
    return Kutu(max(0.0, k.x1 - px * w), max(0.0, k.y1 - py * h),
                min(float(en), k.x2 + px * w), min(float(boy), k.y2 + py * h), k.skor)


def okuyucu_girdisi(img: np.ndarray, k: Kutu) -> np.ndarray | None:
    """Kutunun içi → okuyucunun girdisi (64×128 RGB uint8); boşsa None."""
    h, w = img.shape[:2]
    x1, y1 = int(max(0.0, k.x1)), int(max(0.0, k.y1))
    x2, y2 = int(min(float(w), k.x2)), int(min(float(h), k.y2))
    if x2 <= x1 or y2 <= y1:
        return None
    parca = cv2.cvtColor(img[y1:y2, x1:x2], cv2.COLOR_BGR2RGB)
    return cv2.resize(parca, (OKUYUCU_EN, OKUYUCU_BOY), interpolation=cv2.INTER_LINEAR)


# ------------------------------------------------------------- kısıtlı çözüm --

def kisitli_coz(p: np.ndarray) -> tuple[str, float]:
    """
    (10, 37) olasılık → en olası GEÇERLİ Türk plakası ve seçilen her karakterin
    (boş slotlar dahil) en düşük olasılığı. Zorla seçilen karakter düşük
    olasılık taşır, yani okuma emin sayılmaz — sessiz düzeltme yoktur.
    """
    p = np.asarray(p, dtype=np.float64)
    lp = np.log(np.clip(p, 1e-12, 1.0))
    il_lp, il = max((lp[0, ALFABE.index(a)] + lp[1, ALFABE.index(b)], a + b) for a, b in _ILLER)
    en_iyi: tuple[float, str] | None = None
    for harf, rakam in _YAPILAR:
        n = 2 + harf + rakam
        s, metin = il_lp, il
        for i in range(2, 2 + harf):
            j = max(_HARF_I, key=lambda c: lp[i, c])
            s += lp[i, j]
            metin += ALFABE[j]
        for i in range(2 + harf, n):
            j = max(_RAKAM_I, key=lambda c: lp[i, c])
            s += lp[i, j]
            metin += ALFABE[j]
        s += lp[n:, _DOLGU_I].sum()
        if en_iyi is None or s > en_iyi[0]:
            en_iyi = (s, metin)
    metin = en_iyi[1]
    enk = min(float(p[i, ALFABE.index(c)]) for i, c in enumerate(metin))
    if len(metin) < SLOT:
        enk = min(enk, float(p[len(metin):, _DOLGU_I].min()))
    return metin, enk


def iki_kirpinti(o1: tuple[str, float], o2: tuple[str, float],
                 esik: float) -> tuple[str, float] | None:
    """Kural 2: iki kırpıntı aynı plakayı, ikisi de ≥ eşik verdiyse (metin, en düşük)."""
    if o1[0] == o2[0] and min(o1[1], o2[1]) >= esik:
        return o1[0], min(o1[1], o2[1])
    return None


# ------------------------------------------------------------------ oylama ----

class Emin(NamedTuple):
    metin: str
    zaman: object          # ilk okunduğu karenin yakalanma anı (datetime)
    guven: float
    birlesik: bool = False  # 1.4.1: çok karede birleştirmeyle emin (kayda yazılır)


# 1.4.1 çok karede birleştirme (Oylama.birlesik). Sektör: Rekor "plate groups",
# Axis "Update" olayları; kare oylaması makalesi %66.7 → %81.8 tam doğru.
YARIM_ESIK = 0.50          # iki kırpıntı AYNI metin, her biri en az bu: yarım oy
BIRLESIK_GORUNUM = 3       # yarım + tam oylar en az bu kadar FARKLI görünümden
BIRLESIK_TEPE = 0.90       # metnin en az bir kırpıntısı bu kadar net olmalı


# 1.4.11 (25.12 16:05): bundan zayıf okuma gürültüdür, tahmin olmaz. 22-25.12'nin
# gerçek plakalarıyla: 0.10'un altındaki 742 okumanın 3'ü doğru (test_plaka).
TAHMIN_EN_AZ = 0.10


class Belirsiz(NamedTuple):
    tahmin: str | None
    guven: float | None
    zaman: object
    # 1.4.8 F3a (sahibin kararı 30.11): tahmin TEK karede, iki kırpıntıda
    # aynı ve ≥ TEK_KARE_EMIN_ESIK okundu, izde başka / benzer metin yok.
    tek_kare_emin: bool = False


class Karar(NamedTuple):
    eminler: list
    belirsiz: Belirsiz | None
    kutulu_kare: int
    sabit: int = 0          # 1.4.8 F3b: yok sayılan yerinde duran plaka sayısı
    gecen: int = 0          # 1.4.8 N6: duran izde yok sayılan geçen plaka sayısı


# 1.4.8 F3a (sahibin kararı 30.11; Clio 34EVR165 28.11 19:49 tek karede 0.98,
# 0.99'luk tek kare eşiğini geçemedi): bu ve üstü tek kare okuması kartta
# `tek_kare_emin`. Kendisi bilet kapatmaz; sunucu (099) birebir tek açık
# bilette, benzeri yokken çıkış yapar.
TEK_KARE_EMIN_ESIK = 0.95
# 1.4.8 F3b (sahibin fikri; Peugeot 35CLF538 28.11 13:15, iz 2243: park etmiş
# Mercedes'in plakası çıkan aracın kutusunda okundu). En az SABIT_EN_AZ
# konumda, iz kutusunun merkezi en az SABIT_IZ_KAT plaka genişliği (ve
# SABIT_IZ_PX) yürüdüğü halde plaka kutusunun merkezi bunun en çok
# SABIT_PLAKA_ORAN'ı kadar kıpırdadıysa o plaka bu aracın değildir.
SABIT_EN_AZ = 3
SABIT_IZ_KAT = 1.5
SABIT_IZ_PX = 40.0
SABIT_PLAKA_ORAN = 0.2


def park_plakasi(bu: "Oylama", park: "Oylama", metin: str) -> bool:
    """
    1.4.8 N4 (01.12 13:47, 09 ATM 856): `metin` başka izin (`park`) plakası
    mı — o izde en az SABIT_EN_AZ konumda kutusu bir plaka genişliği içinde
    yerinde durdu ve BU izdeki okumalarının en az yarısı o yerde. Kamyon
    okurken durduğu için F3b yakalamadı; aracın kendi yeni izi (eski park
    izi hayalet kalırsa) plakayı yol boyunca okur, düşmez.
    """
    pk = park._konum.get(metin, [])
    bk = bu._konum.get(metin, [])
    if len(pk) < SABIT_EN_AZ or not bk:
        return False
    genislik = sorted(a[2] for a in pk)[len(pk) // 2]
    if yayilim([(a[0], a[1]) for a in pk]) > genislik:
        return False
    cx = sorted(a[0] for a in pk)[len(pk) // 2]
    cy = sorted(a[1] for a in pk)[len(pk) // 2]
    yerinde = sum(1 for a in bk if math.hypot(a[0] - cx, a[1] - cy) <= genislik)
    return 2 * yerinde >= len(bk)


def yayilim(noktalar) -> float:
    """Merkezlerin kapsadığı kutunun köşegeni (px)."""
    xs = [p[0] for p in noktalar]
    ys = [p[1] for p in noktalar]
    return math.hypot(max(xs) - min(xs), max(ys) - min(ys))


class Oylama:
    """
    Bir geçişin (aynı aracın karelerinin) okumalarını toplar.

    `gorunum`: köprünün verdiği görünüm kimliği. Duran aracın birbirinin aynı
    kareleri AYNI görünümdür — aynı hatayı tekrarlamaları bağımsız oy değildir.
    """

    def __init__(self, k_oy: int = K_OY, oran: float = ORAN, tek_esik: float = 0.99,
                 m_kutu: int = M_KUTU, birlesik: bool = False,
                 giris_tek_esik: float = GIRIS_TEK_ESIK):
        self.k_oy, self.oran, self.tek_esik, self.m_kutu = k_oy, oran, tek_esik, m_kutu
        self.giris_tek_esik = giris_tek_esik           # 01.12: PLAKA_GIRIS_TEK_ESIK
        self.birlesik = bool(birlesik)
        self._kutulu = 0
        self._ilk_kutu = None
        self._okumalar: dict[str, dict] = {}
        self._tahminler: dict[str, float] = {}
        self._tahmin_sayi: dict[str, int] = {}
        self._yarim: dict[str, dict] = {}      # 1.4.1: metin → {gorunum, tepe, zaman, sira}
        self._gorulen: set[str] = set()        # 1.4.1: izde okunan HER metin (iki kırpıntı)
        self._kesik: dict[str, float] = {}     # 1.4.3: kesik kutunun okuması (son çare tahmin)
        self._kesik_sayi: dict[str, int] = {}
        # 1.4.8 F3b: metin → [(plaka merkezi x, y, plaka genişliği, iz merkezi x, y)]
        self._konum: dict[str, list[tuple[float, float, float, float, float]]] = {}
        self._sira = 0

    def kutu(self, zaman, gorunum) -> None:
        """Bu karede en az bir plaka kutusu görüldü (tam ya da kesik)."""
        self._kutulu += 1
        if self._ilk_kutu is None:
            self._ilk_kutu = zaman

    def okuma(self, metin: str, enk: float, zaman, gorunum) -> None:
        """İki kırpıntının anlaştığı, eşiği geçen okuma (oy)."""
        o = self._okumalar.get(metin)
        if o is None:
            self._sira += 1
            o = self._okumalar[metin] = {"gorunum": set(), "enk": 0.0, "zaman": zaman,
                                         "sira": self._sira, "kare": 0}
        o["gorunum"].add(gorunum)
        o["enk"] = max(o["enk"], enk)
        o["kare"] += 1                          # 1.4.8 F3a
        o["son"] = zaman                        # 1.4.8 N5

    def genislik_yaz(self, metin: str, px: float) -> None:
        """1.4.11: metnin emin okunduğu plaka kutusunun tam çözünürlük genişliği (en büyüğü)."""
        o = self._okumalar.get(metin)
        if o is not None:
            o["genis"] = max(o.get("genis", 0.0), px)

    def tek_uzak(self, metin: str, en_az_px: float) -> bool:
        """1.4.11: metin TEK görünümde ve `en_az_px`ten dar mı okundu (genişlik biliniyorsa)."""
        o = self._okumalar.get(metin)
        return (o is not None and len(o["gorunum"]) == 1
                and 0 < o.get("genis", 0.0) < en_az_px)

    def eskiler(self, sinir) -> set[str]:
        """1.4.8 N5: son emin okuması `sinir`dan önce kalan metinler."""
        return {m for m, o in self._okumalar.items() if o["son"] < sinir}

    def tahmin(self, metin: str, enk: float) -> None:
        """Emin olunmayan okuma: oy değil, yalnızca personele tahmin."""
        if enk < TAHMIN_EN_AZ:
            return
        self._tahminler[metin] = max(self._tahminler.get(metin, 0.0), enk)
        self._tahmin_sayi[metin] = self._tahmin_sayi.get(metin, 0) + 1

    def kesik_tahmin(self, metin: str, enk: float) -> None:
        """
        1.4.3 (sahibin kararı 19.11): kenara değen (kesik) kutunun okuması.
        Yarım plaka geçerli görünebilir ("35DEA86"): ASLA oy, yarım oy ya da
        birleşik rakibi değildir — yalnızca başka hiçbir okuma yoksa kartın
        tahmini (personel fotoğrafla doğrular).
        """
        if enk < TAHMIN_EN_AZ:
            return
        self._kesik[metin] = max(self._kesik.get(metin, 0.0), enk)
        self._kesik_sayi[metin] = self._kesik_sayi.get(metin, 0) + 1

    def konum(self, metin: str, plaka_kutu, iz_kutu) -> None:
        """
        1.4.8 F3b: metnin okunduğu plaka kutusu ve o karede izin kutusu
        (ikisi de izleme karesinde x1, y1, x2, y2). İz kutusu yoksa (geçiş
        yolu) yazılmaz — o metin yerinde duran sayılamaz.
        """
        if iz_kutu is None or plaka_kutu is None:
            return
        px1, py1, px2, py2 = (float(v) for v in plaka_kutu)
        ix1, iy1, ix2, iy2 = (float(v) for v in iz_kutu)
        self._konum.setdefault(metin, []).append(
            ((px1 + px2) / 2, (py1 + py2) / 2, px2 - px1, (ix1 + ix2) / 2, (iy1 + iy2) / 2))

    def yerinde_kaldi(self, metin: str) -> bool:
        """
        1.4.11 (18.12 17:24): metnin son SABIT_EN_AZ okuması bir plaka
        genişliği içinde mi — plaka en son dururken görüldü, izin sonraki
        hareketiyle gitmedi.
        """
        k = self._konum.get(metin, [])[-SABIT_EN_AZ:]
        return (len(k) == SABIT_EN_AZ
                and yayilim([(a[0], a[1]) for a in k]) <= sorted(a[2] for a in k)[SABIT_EN_AZ // 2])

    def _sabitler(self) -> set[str]:
        """1.4.8 F3b: iz yürürken kutusu yerinde kalan metinler."""
        sabit = set()
        for m, k in self._konum.items():
            if len(k) < SABIT_EN_AZ:
                continue
            iz = yayilim([(a[3], a[4]) for a in k])
            genislik = sorted(a[2] for a in k)[len(k) // 2]
            if (iz >= max(SABIT_IZ_PX, SABIT_IZ_KAT * genislik)
                    and yayilim([(a[0], a[1]) for a in k]) <= SABIT_PLAKA_ORAN * iz):
                sabit.add(m)
        return sabit

    def _gecenler(self) -> set[str]:
        """
        1.4.8 N6 (01.12 15:19, 35CIC495 Opel'in izinde): F3b'nin aynası — iz
        yerinde dururken kutusu yürüyen plaka (önünden geçen başka araç).
        """
        gecen = set()
        for m, k in self._konum.items():
            if len(k) < SABIT_EN_AZ:
                continue
            pl = yayilim([(a[0], a[1]) for a in k])
            genislik = sorted(a[2] for a in k)[len(k) // 2]
            if (pl >= max(SABIT_IZ_PX, SABIT_IZ_KAT * genislik)
                    and yayilim([(a[3], a[4]) for a in k]) <= SABIT_PLAKA_ORAN * pl):
                gecen.add(m)
        return gecen

    def kendi_plakasi(self, metinler) -> str | None:
        """
        1.4.11 (18.12 12:13): bir izde birden çok emin plaka varken
        aracın kendisininki — izle BİRLİKTE yürüyen tek plaka, en son okunan
        da oysa. İkisi de izle yürüdüyse iz araç değiştirmiştir: None.
        """
        def yurudu(m: str) -> bool:
            k = self._konum.get(m, [])
            if len(k) < SABIT_EN_AZ:
                return False
            pl, iz = yayilim([(a[0], a[1]) for a in k]), yayilim([(a[3], a[4]) for a in k])
            genislik = sorted(a[2] for a in k)[len(k) // 2]
            return min(pl, iz) >= max(SABIT_IZ_PX, SABIT_IZ_KAT * genislik)

        yuruyen = [m for m in metinler if yurudu(m)]
        son = max(metinler, key=lambda m: self._okumalar[m]["son"])
        return son if yuruyen == [son] else None

    def _sabitsiz(self, sabit: set[str]) -> "Oylama":
        """1.4.8 F3b: yerinde duran metinler hiç okunmamış gibi bir kopya."""
        o = copy.copy(self)
        o._okumalar = {m: v for m, v in self._okumalar.items() if m not in sabit}
        o._tahminler = {m: v for m, v in self._tahminler.items() if m not in sabit}
        o._tahmin_sayi = {m: v for m, v in self._tahmin_sayi.items() if m not in sabit}
        o._yarim = {m: v for m, v in self._yarim.items() if m not in sabit}
        o._gorulen = {m for m in self._gorulen if m not in sabit}
        o._kesik = {m: v for m, v in self._kesik.items() if m not in sabit}
        o._kesik_sayi = {m: v for m, v in self._kesik_sayi.items() if m not in sabit}
        o._konum = {m: v for m, v in self._konum.items() if m not in sabit}
        return o

    def _tek_kare_emin(self, m: str) -> bool:
        """1.4.8 F3a: belirsiz tahmin m tek karede emin mi (izde başka / benzer metin yok)."""
        ok = self._okumalar.get(m)
        if ok is None or ok["kare"] != 1 or ok["enk"] < TEK_KARE_EMIN_ESIK:
            return False
        if set(self._okumalar) != {m} or any(r != m for r in self._yarim):
            return False
        if any(r != m and g >= YARIM_ESIK for r, g in self._tahminler.items()):
            return False
        return not any(r != m and bir_fark(r, m) for r in self._gorulen)

    def gorulen(self, metinler) -> None:
        """1.4.1: bu karede okunan metinler (iki kırpıntı da) — birleşik kararda rakip."""
        self._gorulen.update(m for m in metinler if m)

    def yarim_oy(self, metin: str, enk: float, tepe: float, zaman, gorunum) -> None:
        """
        1.4.1: iki kırpıntının AYNI metni verdiği ama eşiğin altında kalan kare
        (`enk` iki kırpıntının düşüğü, `tepe` yükseği). Tek başına hiçbir şey
        değildir; `birlesik` açıksa karar() bunları görünümlerle birleştirir.
        """
        y = self._yarim.get(metin)
        if y is None:
            self._sira += 1
            y = self._yarim[metin] = {"gorunum": set(), "tepe": 0.0, "zaman": zaman,
                                      "sira": self._sira}
        y["gorunum"].add(gorunum)
        y["tepe"] = max(y["tepe"], tepe)

    def gorunum_sayisi(self, metin: str) -> int:
        """1.4.3: metnin oy aldığı görünüm sayısı (tam ve yarım oy birlikte)."""
        tam = self._okumalar.get(metin)
        yarim = self._yarim.get(metin)
        return len((tam["gorunum"] if tam else set()) | (yarim["gorunum"] if yarim else set()))

    def _sira_al(self, metin: str) -> int:
        kayit = self._okumalar.get(metin) or self._yarim.get(metin)
        return kayit["sira"] if kayit else 0

    def _birlesik_eminler(self, emin_metinler: set[str]) -> list[Emin]:
        """KATI birleşik kural (bkz. YARIM_ESIK / BIRLESIK_*)."""
        rakipler = (self._gorulen | set(self._okumalar) | set(self._yarim)
                    | set(self._tahminler) | emin_metinler)
        cikti: list[Emin] = []
        for m in sorted(self._yarim, key=self._sira_al):
            if m in emin_metinler:
                continue
            tam = self._okumalar.get(m)
            gorunum = self._yarim[m]["gorunum"] | (tam["gorunum"] if tam else set())
            tepe = max(self._yarim[m]["tepe"], tam["enk"] if tam else 0.0)
            if len(gorunum) < BIRLESIK_GORUNUM or tepe < BIRLESIK_TEPE:
                continue
            if any(r != m and bir_fark(r, m) for r in rakipler):
                continue
            # Bağımsız inceleme (2026-11-09): izde BAŞKA bir plakanın oyu, yarım
            # oyu ya da ≥ YARIM_ESIK tahmini varsa iki araç karışmış olabilir
            # (sürüklenen iz, arkadaki aracın ön plakası) — birleştirme yok.
            if any(r != m for r in set(self._okumalar) | set(self._yarim)) or any(
                    r != m and g >= YARIM_ESIK for r, g in self._tahminler.items()):
                continue
            zaman = tam["zaman"] if tam and tam["sira"] < self._yarim[m]["sira"] \
                else self._yarim[m]["zaman"]
            cikti.append(Emin(m, zaman, tepe, True))
        return cikti

    def _kumeler(self) -> list[list[str]]:
        metinler = sorted(self._okumalar, key=lambda m: self._okumalar[m]["sira"])
        ata = {m: m for m in metinler}

        def kok(m: str) -> str:
            while ata[m] != m:
                ata[m] = ata[ata[m]]
                m = ata[m]
            return m

        for i, a in enumerate(metinler):
            for b in metinler[i + 1:]:
                if bir_fark(a, b):
                    ata[kok(b)] = kok(a)
        kumeler: dict[str, list[str]] = {}
        for m in metinler:
            kumeler.setdefault(kok(m), []).append(m)
        return list(kumeler.values())

    def karar(self, tek_esik: float | None = None) -> Karar:
        """`tek_esik`: tek görünüm eşiği bu karar için (1.4.8 F3c girişte 0.95)."""
        tek_esik = self.tek_esik if tek_esik is None else tek_esik
        sabit = self._sabitler()                          # 1.4.8 F3b
        gecen = self._gecenler() - sabit                  # 1.4.8 N6
        if sabit or gecen:
            return self._sabitsiz(sabit | gecen).karar(tek_esik)._replace(
                sabit=len(sabit), gecen=len(gecen))
        eminler: list[Emin] = []
        adaylar: list[tuple] = []                # emin olmayan kümeler: ((toplam, sıra, üst), küme)
        for kume in self._kumeler():
            ok = self._okumalar
            ust = max(kume, key=lambda m: (len(ok[m]["gorunum"]), -ok[m]["sira"]))
            ust_g = len(ok[ust]["gorunum"])
            toplam = sum(len(ok[m]["gorunum"]) for m in kume)
            emin = (ust_g >= self.k_oy and ust_g >= self.oran * toplam) or (
                len(kume) == 1 and ust_g == 1 and ok[ust]["enk"] >= tek_esik)
            if emin:
                eminler.append(Emin(ust, ok[ust]["zaman"], ok[ust]["enk"]))
            else:
                adaylar.append(((toplam, -ok[ust]["sira"], ust), set(kume)))
        if self.birlesik:
            # 1.4.1: olağan kuralla emin olmayan metin çok karede birleşerek
            # emin olabilir; o metnin kümesi artık "belirsiz" adayı değildir.
            birlesik = self._birlesik_eminler({e.metin for e in eminler})
            eminler += birlesik
            yeni = {e.metin for e in birlesik}
            adaylar = [a for a in adaylar if not (a[1] & yeni)]
        belirsiz_kume: tuple | None = max((a[0] for a in adaylar), default=None)
        eminler.sort(key=lambda e: self._sira_al(e.metin))

        belirsiz: Belirsiz | None = None
        if eminler:
            # İkinci, emin olunamayan bir araç (emin plakadan ≥2 karakter uzak).
            if belirsiz_kume is not None and belirsiz_kume[0] >= self.m_kutu:
                m = belirsiz_kume[2]
                belirsiz = Belirsiz(m, self._okumalar[m]["enk"], self._okumalar[m]["zaman"])
        elif self._kutulu >= self.m_kutu:
            if belirsiz_kume is not None:
                m = belirsiz_kume[2]
                belirsiz = Belirsiz(m, self._okumalar[m]["enk"], self._ilk_kutu,
                                    self._tek_kare_emin(m))
            elif self._tahminler:
                m = max(self._tahminler, key=lambda t: (self._tahmin_sayi[t], self._tahminler[t]))
                belirsiz = Belirsiz(m, self._tahminler[m], self._ilk_kutu)
            elif self._kesik:                                  # 1.4.3: son çare
                m = max(self._kesik, key=lambda t: (self._kesik_sayi[t], self._kesik[t]))
                belirsiz = Belirsiz(m, self._kesik[m], self._ilk_kutu)
            else:
                belirsiz = Belirsiz(None, None, self._ilk_kutu)
        return Karar(eminler, belirsiz, self._kutulu)


# ------------------------------------------------------------------ modeller ---

def sha256_dosya(yol: str) -> str:
    h = hashlib.sha256()
    with open(yol, "rb") as f:
        for parca in iter(lambda: f.read(1 << 20), b""):
            h.update(parca)
    return h.hexdigest()


def sabit_okuyucu_girdisi() -> np.ndarray:
    """
    Öz sınama ve altın test için SABİT girdi: kodla çizilmiş, kenar
    yumuşatmasız (LINE_8 — sürümden sürüme aynı pikseller) bir plaka.
    Çizim bilerek seçildi: okuyucu bu yazı tipinde "34ABC123"ü üç Hershey
    yazı tipinde de doğru okuyor (bazı çizimler, ör. DUPLEX "35 PA 052",
    "35PA051" diye okunuyordu — kodla çizilen "2" ona belirsiz). Gerçek
    plakadaki doğruluğu bu girdi ÖLÇMEZ (Faz 0 ölçtü); yalnızca model ve ön
    işlem değişmedi mi, ona bakar.
    """
    gen, yuk = 300, 66
    p = np.full((yuk, gen, 3), 245, np.uint8)
    cv2.rectangle(p, (0, 0), (gen - 1, yuk - 1), (20, 20, 20), 3)
    cv2.rectangle(p, (3, 3), (24, yuk - 4), (160, 60, 0), -1)
    cv2.putText(p, "34 ABC 123", (34, 50), cv2.FONT_HERSHEY_SIMPLEX, 1.4, (15, 15, 15), 3, cv2.LINE_8)
    p = cv2.cvtColor(p, cv2.COLOR_BGR2RGB)
    return cv2.resize(p, (OKUYUCU_EN, OKUYUCU_BOY), interpolation=cv2.INTER_LINEAR)


# Altın değer: sabit_okuyucu_girdisi() → okuyucu. Upstream fast-plate-ocr 1.1.0
# (LicensePlateRecognizer) aynı girdide aynı metni ve olasılığı verdi.
ALTIN_METIN = "34ABC123"
ALTIN_ENK = 0.99969       # 2026-11-06, onnxruntime 1.31.0, upstream ile fark 0.0
ALTIN_PAYI = 0.05         # sahada başka bir işlemci (AVX2/AVX512) küçük fark verebilir


class Plakaci:
    """Yüklenmiş iki model. Yalnızca `yukle()` oluşturur."""

    def __init__(self, bulucu, okuyucu, ayar: dict):
        self._bulucu = bulucu
        self._okuyucu = okuyucu
        self.ayar = ayar
        self._bulucu_girdi = bulucu.get_inputs()[0].name

    def bul(self, img: np.ndarray) -> list[Kutu]:
        """Kırpıntıdaki plaka kutuları (skor ≥ PLAKA_BUL_ESIK), skora göre."""
        x, r, dw, dh = letterbox(img, BULUCU_BOYUT)
        cikti = self._bulucu.run(None, {self._bulucu_girdi: x})[0]
        h, w = img.shape[:2]
        return kutulari_coz(cikti, r, dw, dh, self.ayar["bul_esik"], w, h)

    def ham_oku(self, girdi: np.ndarray) -> np.ndarray:
        """(N, 64, 128, 3) uint8 RGB → (N, 10, 37) olasılık."""
        return self._okuyucu.run(["plate"], {"input": np.ascontiguousarray(girdi, dtype=np.uint8)})[0]

    def oku_cift(self, img: np.ndarray, k: Kutu) -> list[tuple[str, float]]:
        """Kural 2: dar ve genişletilmiş kırpıntı, TEK çağrıda. Kutu boşsa []."""
        h, w = img.shape[:2]
        g1 = okuyucu_girdisi(img, k)
        g2 = okuyucu_girdisi(img, genislet(k, PAY_X, PAY_Y, w, h))
        if g1 is None or g2 is None:
            return []
        p = self.ham_oku(np.stack([g1, g2]))
        return [kisitli_coz(p[0]), kisitli_coz(p[1])]

    def oz_sinama(self) -> None:
        """Model dosyası doğru ama ÇALIŞIYOR mu? Değilse PlakaHatasi."""
        bos = np.full((668, 1568, 3), 110, np.uint8)
        if self.bul(bos):
            raise PlakaHatasi("öz sınama başarısız: boş sahnede plaka bulundu")
        p = self.ham_oku(sabit_okuyucu_girdisi()[None])
        if p.shape != (1, SLOT, len(ALFABE)) or not np.allclose(p.sum(axis=-1), 1.0, atol=1e-3):
            raise PlakaHatasi(f"öz sınama başarısız: okuyucu çıktısı beklenmedik ({p.shape})")
        metin, enk = kisitli_coz(p[0])
        if metin != ALTIN_METIN or (ALTIN_ENK is not None and abs(enk - ALTIN_ENK) > ALTIN_PAYI):
            raise PlakaHatasi(f"öz sınama başarısız: sabit plaka {metin} ({enk:.3f}) okundu")


def _ort_yukle():
    """
    onnxruntime'ı TELEMETRİSİ KAPALI açar — köprüde onu içe aktaran TEK yer.

    Resmî paket telemetriyi varsayılan AÇIK gönderir (Microsoft'a, HTTPS;
    paketin Privacy.md'si). Otoparkın bilgisayarı kimseye veri göndermemeli.
    ORT_DISABLE_TELEMETRY=1 ancak onnxruntime İLK kez yüklenmeden önce
    kurulursa işe yarar ve ortam ne derse desin zorla kurulur; API'nin
    kapatması da ayrıca çağrılır (yalnızca "zorunlu olmayan" olayları keser).
    """
    os.environ["ORT_DISABLE_TELEMETRY"] = "1"
    import onnxruntime as ort
    kapat = getattr(ort, "disable_telemetry_events", None)
    if callable(kapat):
        try:
            kapat()
        except Exception:  # noqa: BLE001 — telemetri API'si okumayı durduramaz
            pass
    return ort


def oturum_ayarlari(ort, iplik: int):
    """Köprünün iki modülünün (plaka, araç) ortak onnxruntime oturum ayarları."""
    so = ort.SessionOptions()
    so.intra_op_num_threads = int(iplik)
    so.inter_op_num_threads = 1
    so.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
    so.log_severity_level = 3
    # Boşta dönen iş parçacığı bir çekirdeği yakar; köprü 7/24 çalışıyor.
    so.add_session_config_entry("session.intra_op.allow_spinning", "0")
    return so


def ort_oturumu(yol: str, iplik: int):
    """Bir modelin onnxruntime (işlemci) oturumu; onnxruntime yoksa ImportError."""
    ort = _ort_yukle()
    return ort.InferenceSession(yol, oturum_ayarlari(ort, iplik), providers=["CPUExecutionProvider"])


# 1.4.2: okuyucu grafik işlemcisinde bu toplu boyutlarla baştan derlenir
# (öz sınama 1, oku_cift 2); girdisi değişken boyutlu, GPU ilk görüşte derler.
OKUYUCU_SEKILLERI = [(1, OKUYUCU_BOY, OKUYUCU_EN, 3), (2, OKUYUCU_BOY, OKUYUCU_EN, 3)]


def yukle(ayar: dict, dizin: str | None = None, hiz=None) -> Plakaci:
    """
    İki modeli doğrular, açar ve sınar. Her hata PlakaHatasi (Türkçe sebep);
    köprü bunu yakalar, kayda yazar ve plaka okuyucusuz (araçlar personele)
    çalışmaya devam eder — asla düşmez.

    `hiz` (1.4.2, hizlandirici.Hizlandirici): modeller grafik işlemcisinde
    açılır — bulucu f16, okuyucu f32 (f16 olasılığı 0.007'ye kadar kaydırıyor:
    0.95 / 0.99 eşiklerinin dibinde). Öz sınama grafik işlemcisinde YEDEKSİZ
    koşar (bozuk GPU sınamayı işlemcide geçip "GPU" denmesin — 2026-11-13);
    geçince her oturum işlemci yedeğiyle sarılır (hiz.yedekli): çalışırken
    bozulursa AYNI modelin işlemci oturumuna geçer.
    """
    d = dizin or MODEL_DIZINI
    for m in (BULUCU, OKUYUCU):
        yol = os.path.join(d, m.dosya)
        if not os.path.isfile(yol):
            raise PlakaHatasi(f"model dosyası bulunamadı: {m.dosya}")
        if sha256_dosya(yol) != m.sha256:
            raise PlakaHatasi(f"model doğrulanamadı (özet uyuşmuyor): {m.dosya}")
    b_yol, o_yol = os.path.join(d, BULUCU.dosya), os.path.join(d, OKUYUCU.dosya)
    iplik = ayar["iplik"]
    if hiz is None:
        try:
            _ort_yukle()
        except ImportError as e:
            raise PlakaHatasi(f"onnxruntime yüklenemedi: {e}") from None
    try:
        if hiz is None:
            bulucu = ort_oturumu(b_yol, iplik)
            okuyucu = ort_oturumu(o_yol, iplik)
        else:
            bulucu = hiz.oturum(b_yol, hassas=False)
            okuyucu = hiz.oturum(o_yol, hassas=True, sekiller=OKUYUCU_SEKILLERI)
    except Exception as e:  # noqa: BLE001
        raise PlakaHatasi(f"model açılamadı: {type(e).__name__}: {e}") from None
    p = Plakaci(bulucu, okuyucu, ayar)
    try:
        p.oz_sinama()
    except PlakaHatasi:
        raise
    except Exception as e:  # noqa: BLE001
        raise PlakaHatasi(f"öz sınama çalışmadı: {type(e).__name__}: {e}") from None
    if hiz is not None:
        p._bulucu = hiz.yedekli(bulucu, lambda: ort_oturumu(b_yol, iplik), "plaka bulucu")
        p._okuyucu = hiz.yedekli(okuyucu, lambda: ort_oturumu(o_yol, iplik), "plaka okuyucu")
    return p
