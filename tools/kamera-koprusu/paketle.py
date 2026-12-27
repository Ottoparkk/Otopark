# -*- coding: utf-8 -*-
"""
Dağıtılabilir paketi üretir: indirilip çift tıklanan bir .exe.

    python paketle.py

Bu betik GELİŞTİRİCİ tarafında çalışır, otoparktaki bilgisayarda değil. Amacı
kurulumun önündeki en büyük engeli kaldırmak: Python kurmak, `pip install`
çalıştırmak ve bir terminal açmak. Bunların üçü de teknik olmayan biri için
durdurucu ve üçü de paketleyerek ortadan kalkıyor.

    yapi/      ara dosyalar (sürüm bilgisi, PyInstaller çalışma klasörü)
    dagitim/   sonuç: OtoparkKamera-<sürüm>.zip

Neden --onedir:
  * --onefile her açılışta ~120 MB'ı geçici klasöre açıyor; köprü bir servis
    olarak sürekli yeniden başlıyor ve bu her seferinde saniyeler demek.
  * Kendini geçici klasöre açan tek dosyalı .exe, virüs tarayıcılarının
    en çok yanlış pozitif verdiği kalıp.

UPX bilerek KAPALI (`--noupx`): sıkıştırılmış bölüm, tarayıcılar için ikinci
bir şüphe sebebi ve kazanç birkaç on MB.
"""
from __future__ import annotations

import hashlib
import importlib.metadata as md
import os
import re
import shutil
import subprocess
import sys
import zipfile
from datetime import date

for _a in (sys.stdout, sys.stderr):
    if hasattr(_a, "reconfigure"):
        _a.reconfigure(encoding="utf-8", errors="replace")

BURASI = os.path.dirname(os.path.abspath(__file__))
YAPI = os.path.join(BURASI, "yapi")
DAGITIM = os.path.join(BURASI, "dagitim")
AD = "OtoparkKamera"
SURUM = "1.4.11"  # 1.4.11 (sahibin isteği 27.12, "bulunan her durumu düzelt"; sunucu 137
                  #        ile): beş günün 101 klibi. Kaçan / geç giriş ve çıkışlar
                  #        (örtülen, kamyon, kenar, bölünen iz), park aracının
                  #        plakası, yansıma, el arabası, kasa, koyu bant; kartta
                  #        plakanın en net karesi; kameranın gündüz / gece
                  #        saatleri her gece güneşten (KAMERA_SAAT) (README)
                  # 1.4.10 (sahibin isteği 20.12, 18.12 tam sınavı; sunucu değişmez):
                  #        köprünün kararları 1.4.9'la aynı; yalnız --sinav
                  #        puanı: video başı kayması çıkışlardan düzeltilir,
                  #        giriş penceresi +35 sn, görünüm oranı satırı
                  # 1.4.9 (sahibin kararı 02.12, "araç kaybetmeyelim"; sunucu değişmez):
                  #        A KART_GORUNUM (6) görünümden uzun plakasız kapı
                  #        kaybı geçiş eşiğiyle kart; B CIKIS_KENARI (sol)
                  #        kenardan çıkan araç olası çıkış KARTI (asla PLAKA);
                  #        C TAM_KARE plakasız kapı olayının tam boy kareleri
                  #        (tam-kare klasörü) + --tam-kare yeniden okuma
                  # 1.4.8 (sahibin kararları 30.11, 1.4.7 saha kontrolü; sunucu 099 ile):
                  #        F1 bölünmüş izde aynı plakanın 60 sn içindeki dönüşü
                  #        gider (ayni_iz_dondu); F3a tek karede emin okuma
                  #        (tek_kare_emin); F3b yerinde duran plaka düşer; F4 ≤2
                  #        görünümlük plakasız GİRDİ kart olmaz; F5 klip en çok
                  #        15 sn geri; N1 kaybolan izin plakası yerinde doğan
                  #        plakasız çıkışa devrolur; N2 plakasız kartın fotoğrafı
                  #        son hareket bölümünden
                  # 1.4.7 (sahibin kararı 28.11, 26–28.11 tanısı; sunucu 090 ile):
                  #        F1 tahmin güveni iki kırpıntının düşüğü, iki plakalı kart
                  #        güvensiz; F4 plakasız GİRDİ kartının kimliği aynı izin
                  #        sonraki gönderimlerinde (giris_islem_id); F5 içeride
                  #        sorusu kapı olayından 5 sn sonra / bekleyen kart gidince;
                  #        F7 plakasız motosiklet, tek görünümde kapıda kaybolan ve
                  #        kapıda görülmeyen çıkış kart olmaz; F8 çıkanın kutusunda
                  #        doğan ≤4 görünümlük plakasız GİRDİ ikizdir
                  # 1.4.6 (sahibin kararları 24–26.11): 24.11 kamera tanısının
                  #        düzeltmeleri A–L (kapı kararı ICERIDE kaydına takılmaz,
                  #        YOLO11s kart eşiği 0.75, ikiz 25 sn, kenarda dönen iz,
                  #        tahmin + hareket, aynı izin dönüşü, içeride sorgusu
                  #        ertelenir, plaka teşhisi + plaka kırpığı); Öneriyi
                  #        yükle'nin sarısı sol sıradaki park aracını dışarıda bırakır
                  # 1.4.5 (sahibin kararı 22.11, 1.4.4 kurulmadan içine katıldı):
                  #        A TEK_KARAR — bir geçiş = bir karar: aynı aracın ikinci
                  #        izinin kartı gönderilmez (takip.Gecitci, kayıt + klip);
                  #        B IZ_ONAY — tek karede görülen aracın kartı ancak plaka
                  #        okunduysa; C BYTE_ESLES — araç izcisi ByteTrack gibi
                  #        eşler (esles.py: Kalman + en iyi atama). Üçü de
                  #        kopru-ortak.json'da, varsayılan açık; PARCA_EMME kalktı
                  #        PARK_GORUNUR=1: fotoğraf ve klip de maskesiz (alanın
                  #        dışındaki araç gri katmanın arkasında kalmaz)
                  # 1.4.4: kutu içindeki kutu (aracın parçası) aynı araç — 21.11 16:30
                  #        ikizi (bilet + plakasız kart) biter; motosiklet eşiği 0.70,
                  #        her plakasız olayda (el arabası); KLIP=1 her personel
                  #        kartının ve HER çıkışın klibini tutar
                  #        — gunluk.KOPRU_SURUMU ile AYNI olmalı (test_kurulum)
                  # 1.4.3: tek kapıda yönü bilinmeyen emin plaka gönderilir; tahmin emin
                  #        plakayı engellemez; bozulan model yeniden denenir, izleme geri
                  #        açılır; kutu kameradan önce gönderir; canlı kamerada zaman
                  #        aşımı; kalp atışı sayılar taşır (sunucu 070, eskisi 400 der)
                  #        — gunluk.KOPRU_SURUMU ile AYNI olmalı (test_kurulum)
                  # 1.4.2: araç bulucu YOLO11s 640, grafik işlemcisinde (OpenVINO; olmazsa
                  #        işlemci); yerel kıpırtı model karesi ister; sessiz son yok
                  #        (KAPIDA_KAYBOLDU personele, KARARSIZ kayıtta); tek karede araç
                  #        doğum eşiğiyle (komşu korumalı); yön ipucu + otopark içi soru
                  #        (sunucu 055/056 ŞART); kapıda görülmeden girip duran araç;
                  #        --plaka [dakika]; --video (kayıttan deneme, hiçbir şey gitmez)
                  # 1.4.1: kapıda görülmeyen araç (hızlı / karanlık) hızıyla girdi-çıktı;
                  #        karanlıkta plaka izi ↔ araç izi devri (giriş/çıkış kaybolmaz)
                  # 1.4.0: her araç İZLENİR (takip.py), karar araç başına bir kez; kapı
                  #        alanı (girdi / çıktı, otopark içi sayılmaz); kırpma alanı
                  #        tıklanan çokgen (hariç dikdörtgenler yerine); TAKIP=0 eskisi
                  # 1.3.4: plaka küçültülmüş kırpıntıda bulunur, TAM çözünürlükten okunur
                  #        (sahada 2124 → 1568 px; kare plakanın küçük harfleri); PLAKA_TAM=0
                  #        eskisi; --plaka iki yolu karşılaştırır
                  # 1.3.3: plaka okuyucu ve araç bulucu AYNI ANDA (ayrı iş parçacıkları;
                  #        plaka okuma araç bulucuyu beklemez); en çok 3 hariç alan
                  #        (park etmiş araçların plakaları okunmaz); öncelikli kareler sırayla
                  #        (1.3.2 sahaya kurulmadı, içindekiler buradadır)
                  # 1.3.2: "önce de vardı" YERE bakar (yavaş gelen / park etmiş araç
                  #        kuralları kapatmaz; sahada iki araç kaçmıştı); plaka + araç
                  #        bulucu 2 iplik (410 → 268 ms); program klasörü yeniden
                  #        kısıtlanır (izin listesinde lisanslar\ yoktu, 1.3.0'dan beri)
                  # 1.3.1: araç bulucu (YOLOX-tiny, Apache-2.0) her karede: duran
                  #        yaya kayıt açmaz; durmadan geçen plakasız araç personele
                  # 1.3.0: plaka bu bilgisayarda okunur (YOLOv9 + fast-plate-ocr, ONNX);
                  #        kameranın SMD olayları ve sunucuda okuma yok; L biçimli alan
                  #        (KIRPMA_HARIC); internet yokken araçlar diskte bekler (giden.py)
                  # 1.1.0: tek kapı (ORTAK şeridi) · 1.2.0: boş şeridi kendi öğrenir · 1.2.3: sıkıştırılmış plaka fotoğrafı · 1.2.5: durmadan geçen araç
                  # 1.2.6: yalnızca kameranın araç olayı olan geçiş gönderilir (olay.py),
                  #        olaylar yoksa 1.2.5 gibi; desenli zeminde tam araç karesi
                  # 1.2.1: kurulum günü düzeltmeleri (şifre kilidi, saat, gece eşiği,
                  #        kalp atışı, kayıt döndürme, program klasörü, son deneme başlığı)
                  # 1.2.4: kendini toparlama (çökmede beklemez, dakikada bir yeniden
                  #        başlatma, bekçi, durum ekranında İNTERNET YOK)
                  # 1.2.2: kamera hesabını kilitlememek (şifre reddinde köprü bekler,
                  #        yeniden kurulum eski köprüyü durdurur, şifre akış yolunda
                  #        sınanır, kamera her ağdan aranır; kırpma sayfası
                  #        reddettiği isteğin gövdesini okur)

# Kendi modüllerimiz. PyInstaller fonksiyon içi `import`ları da tarıyor ama
# bunlar geç içe aktarma zinciriyle bağlı (giris -> kurulum -> kirpma_sunucu
# -> kopru) ve zincirin bir halkası kaçarsa sonuç ancak SAHADA, kurulumun
# ortasında patlayan bir .exe olur. Açıkça saymak ucuz sigorta.
MODULLER = ["kopru", "kurulum", "durum", "kaldir", "kesif", "kirpma_sunucu", "gunluk",
            "plaka", "okuma", "giden", "arac", "takip", "esles", "hizlandirici", "video",
            "klip", "sinav", "kamera_saat"]

# Paketi küçültür ve ilgisiz bağımlılıkların içeri sızmasını engeller.
# 1.4.2: openvino_telemetry de — OpenVINO onsuz çalışır, köprü bir şey göndermez.
HARIC = ["tkinter", "matplotlib", "scipy", "pandas", "PyQt5", "PyQt6",
         "PySide2", "PySide6", "IPython", "pytest", "setuptools", "pip",
         "openvino_telemetry"]
# Pakete GİRMEYEN bağımlılıklar: lisans listesinde de görünmez.
PAKETE_GIRMEZ = {"openvino-telemetry"}

# 1.4.2: OpenVINO'nun PyInstaller kancası YOK — eklentileri (GPU) çalışırken
# kendisi yükler, PyInstaller göremez. Açıkça toplanır; hız aracının sahada
# çalışan seçimiyle (tools/hiz-testi/OtoparkHizTesti.spec) gerekmeyenler
# girmez: NPU (sahadaki dizüstünde yok, ~103 MB), ONNX / IR dışındaki model
# okuyucuları, bağlama (.lib) ve debug dosyaları, OpenCV'nin video kitaplığı.
OV_DISLA = ("openvino_intel_npu", "_frontend.lib", "openvino_gguf_frontend",
            "openvino_jax_frontend", "openvino_paddle_frontend", "openvino_pytorch_frontend",
            "openvino_tensorflow_frontend", "openvino_tensorflow_lite_frontend",
            "opencv_videoio_ffmpeg")


def ov_gerekli(ad: str) -> bool:
    """Bu dosya pakete girsin mi (OpenVINO seçimi)?"""
    k = ad.replace("\\", "/").lower()
    if k.endswith(".lib") or "_debug" in k:
        return False
    return not any(d in k for d in OV_DISLA)


def ov_toplanacaklar(collect=None) -> tuple[list, list, list]:
    """
    (veriler, ikililer, gizli içe aktarmalar) — collect_all("openvino"), süzülmüş.
    PyInstaller'ın kancası (pyi_kancalari/hook-openvino.py) bunu çağırır:
    ~950 dosyayı komut satırına yazmak Windows'un sınırını aşıyordu (WinError 206).
    """
    if collect is None:
        from PyInstaller.utils.hooks import collect_all as collect
    veriler, ikililer, gizli = collect("openvino")
    return ([v for v in veriler if ov_gerekli(v[0])], [b for b in ikililer if ov_gerekli(b[0])],
            [g for g in gizli if "telemetry" not in g])


KANCA_DIZINI = os.path.join(BURASI, "pyi_kancalari")

GEREKSINIM = os.path.join(BURASI, "requirements.txt")
MODEL_KLASORU = os.path.join(BURASI, "modeller")
# 1.3.0: pakete giren model klasörü dosyaları — açık liste (klasördeki
# .gitattributes ve ileride bırakılabilecek başka bir şey pakete girmesin).
MODEL_DOSYALARI = ["yolo-v9-t-640-license-plates-end2end.onnx", "cct_s_v2_global.onnx",
                   "cct_s_v2_global_plate_config.yaml", "LISANS.txt",
                   # 1.3.1: araç bulucu ve öz sınama resmi
                   "yolox_tiny.onnx", "arac_sinama.jpg",
                   # 1.4.2: araç bulucu YOLO11s (AGPL-3.0, modeller/LISANS.txt 5)
                   "yolo11s_640.onnx"]

# Lisans dosyası sayılan adlar (dist-info içinde).
_LISANS_ADI = re.compile(r"(LICEN[CS]E|COPYING|NOTICE)", re.I)
# Paket klasörünün KENDİSİNDE (dist-info dışında) duran bildirimler.
EK_BILDIRIMLER = {"onnxruntime": ["LICENSE", "ThirdPartyNotices.txt", "Privacy.md"]}
# Tekerleği lisans METNİ taşımayan paket → aynı lisansın tam metnini taşıyan
# başka bir paket (derlemede doğrulanır: "Apache License / Version 2.0").
METINSIZ = {"flatbuffers": ("Apache-2.0", "requests", "LICENSE")}


def yaz(m: str = "") -> None:
    print(m, flush=True)


# ------------------------------------------------------------ ön kontrol ---

def sabitlenenler(yol: str = GEREKSINIM) -> dict[str, str | None]:
    """requirements.txt → {ad: sürüm}; `==` ile sabitlenmemiş satırın sürümü None."""
    pins: dict[str, str | None] = {}
    with open(yol, encoding="utf-8") as f:
        for satir in f:
            satir = satir.split("#", 1)[0].strip()
            if not satir:
                continue
            m = re.fullmatch(r"([A-Za-z0-9][A-Za-z0-9._-]*)\s*==\s*([A-Za-z0-9.+!-]+)", satir)
            if m:
                pins[m.group(1).lower()] = m.group(2)
            else:
                pins[satir] = None
    return pins


def surum_sorunlari(yol: str = GEREKSINIM) -> list[str]:
    """
    Sabitlenen her sürüm, DERLEYEN Python'da kurulu olanla aynı mı? Başka
    sürümle derlenmiş bir .exe sınanmamış bir okuyucu demektir (plaka.py'nin
    altın çıktısı onnxruntime 1.31.0 ile ölçüldü).
    """
    sorunlar = []
    for ad, surum in sabitlenenler(yol).items():
        if surum is None:
            sorunlar.append(f"{ad}: sürüm sabitlenmemiş (ad==sürüm yazın)")
            continue
        try:
            kurulu = md.version(ad)
        except md.PackageNotFoundError:
            sorunlar.append(f"{ad}=={surum} bu Python'da kurulu değil")
            continue
        if kurulu != surum:
            sorunlar.append(f"{ad}: requirements.txt {surum}, kurulu {kurulu}")
    return sorunlar


def model_sorunlari(dizin: str = MODEL_KLASORU) -> list[str]:
    """Modeller yerinde ve özetleri plaka.py / arac.py'deki sabitlerle aynı mı?"""
    import arac
    import plaka
    sorunlar = []
    for m in (plaka.BULUCU, plaka.OKUYUCU, arac.MODEL, arac.SINAMA, arac.YOLO11S.model):
        yol = os.path.join(dizin, m.dosya)
        if not os.path.isfile(yol):
            sorunlar.append(f"model yok: {m.dosya}")
        elif plaka.sha256_dosya(yol) != m.sha256:
            sorunlar.append(f"model özeti kodla (plaka.py / arac.py) tutmuyor: {m.dosya}")
    return sorunlar


# --------------------------------------------------------------- lisanslar ---

def _normal(ad: str) -> str:
    return re.sub(r"[-_.]+", "-", ad).lower()


def calisma_paketleri(kokler) -> list:
    """
    Kökler ve çalışma bağımlılıkları (DERLEYEN Python'dan): pakete girenler.
    `extra` bağımlılıkları alınmaz; ortam işaretli olanlar yalnızca kuruluysa.
    """
    bulunan: dict = {}
    yigin = list(kokler)
    while yigin:
        ad = yigin.pop()
        if _normal(ad) in bulunan or _normal(ad) in PAKETE_GIRMEZ:
            continue
        try:
            dist = md.distribution(ad)
        except md.PackageNotFoundError:
            sys.exit(f"  ✗ {ad} kurulu değil — lisansı toplanamadı")
        bulunan[_normal(ad)] = dist
        for gereken in dist.requires or []:
            if re.search(r"extra\s*==", gereken):
                continue
            alt = re.match(r"\s*([A-Za-z0-9][A-Za-z0-9._-]*)", gereken).group(1)
            if _normal(alt) in PAKETE_GIRMEZ:
                continue
            if ";" in gereken:
                try:
                    md.distribution(alt)
                except md.PackageNotFoundError:
                    continue
            yigin.append(alt)
    return sorted(bulunan.values(), key=lambda d: _normal(d.metadata["Name"]))


def _lisans_adi(dist) -> str:
    m = dist.metadata
    if m.get("License-Expression"):
        return m["License-Expression"]
    siniflar = [c.split("::")[-1].strip() for c in (m.get_all("Classifier") or [])
                if c.startswith("License ::")]
    if siniflar:
        return ", ".join(siniflar)
    ilk = (m.get("License") or "").strip().splitlines()
    return ilk[0] if ilk and len(ilk[0]) <= 60 else "metne bakın"


def _kopyala(kaynak: str, hedef: str, ust: str = "") -> None:
    with open(kaynak, "rb") as a:
        veri = a.read()
    with open(hedef, "wb") as b:
        b.write(ust.encode("utf-8"))
        b.write(veri)


def lisanslari_topla(hedef: str, kokler) -> str:
    """
    Pakete giren her üçüncü taraf paketin lisans metni, DERLEME ANINDA kurulu
    sürümden `<hedef>/lisanslar/` klasörüne; dizin LISANSLAR.txt. Elle
    kopyalanmış metin sürüm değişince ayrışırdı. Lisans metni bulunamayan paket
    derlemeyi durdurur: lisanssız dağıtılmaz. Modellerin lisansı (modeller/
    LISANS.txt) ve Python'un kendi lisansı da eklenir.
    """
    klasor = os.path.join(hedef, "lisanslar")
    os.makedirs(klasor, exist_ok=True)
    dagitimlar = calisma_paketleri(kokler)
    satirlar = ["Otopark kamera köprüsü — üçüncü taraf lisansları",
                f"(paketle.py {SURUM} derlemesinde, kurulu sürümlerden toplandı)", ""]
    for dist in dagitimlar:
        ad = dist.metadata["Name"]
        dosyalar: list[str] = []
        ekler = EK_BILDIRIMLER.get(_normal(ad), [])
        for f in dist.files or []:
            parcalar = str(f).replace("\\", "/").split("/")
            dist_info = parcalar[0].endswith(".dist-info") and _LISANS_ADI.search(parcalar[-1])
            ek = len(parcalar) == 2 and parcalar[1] in ekler
            if dist_info or ek:
                ad_hedef = f"{ad}-" + "_".join(parcalar[1:])
                _kopyala(str(dist.locate_file(f)), os.path.join(klasor, ad_hedef))
                dosyalar.append(ad_hedef)
        if not dosyalar and _normal(ad) in METINSIZ:
            lisans, veren, veren_dosya = METINSIZ[_normal(ad)]
            vd = md.distribution(veren)
            yol = next((vd.locate_file(f) for f in vd.files or []
                        if str(f).split("/")[0].endswith(".dist-info")
                        and str(f).endswith("/" + veren_dosya)), None)
            metin = open(yol, encoding="utf-8").read() if yol else ""
            if "Apache License" not in metin or "Version 2.0" not in metin:
                sys.exit(f"  ✗ {ad}: {lisans} metni {veren} paketinden alınamadı")
            ad_hedef = f"{ad}-LICENSE.txt"
            _kopyala(str(yol), os.path.join(klasor, ad_hedef),
                     ust=f"{ad} {dist.version}: tekerleği lisans metni taşımıyor; lisansı "
                         f"{lisans} (paket bilgisi: {_lisans_adi(dist)}). Tam metin:\n\n")
            dosyalar.append(ad_hedef)
        if not dosyalar:
            sys.exit(f"  ✗ {ad} {dist.version}: lisans metni bulunamadı — lisanssız dağıtılmaz")
        satirlar.append(f"{ad} {dist.version}  —  {_lisans_adi(dist)}")
        satirlar += [f"    {x}" for x in dosyalar]
    py = os.path.join(sys.base_prefix, "LICENSE.txt")
    if os.path.isfile(py):
        _kopyala(py, os.path.join(klasor, "Python-LICENSE.txt"))
        satirlar.append(f"Python {sys.version.split()[0]}  —  PSF License")
        satirlar.append("    Python-LICENSE.txt")
    _kopyala(os.path.join(MODEL_KLASORU, "LISANS.txt"), os.path.join(klasor, "modeller-LISANS.txt"))
    satirlar.append("Plaka modelleri (open-image-models, fast-plate-ocr)  —  MIT")
    satirlar.append("Araç bulucu (YOLOX-tiny, Megvii) ve öz sınama resmi  —  Apache-2.0")
    satirlar.append("Araç bulucu (YOLO11s, Ultralytics)  —  AGPL-3.0 (yalnızca kendi otoparkımız)")
    satirlar.append("    modeller-LISANS.txt")
    with open(os.path.join(klasor, "LISANSLAR.txt"), "w", encoding="utf-8") as f:
        f.write("\n".join(satirlar) + "\n")
    return klasor


def surum_dosyasi() -> str:
    """
    Windows sürüm kaynağı. Ne SmartScreen'i ne de imzayı yerine koyar, ama
    özelliklerinde adı ve yayıncısı yazan bir dosya, tamamen boş olandan daha
    az şüpheli görünür.
    """
    yol = os.path.join(YAPI, "surum.txt")
    s = SURUM.split(".") + ["0"]
    dort = ", ".join(s[:4])
    icerik = f"""VSVersionInfo(
  ffi=FixedFileInfo(filevers=({dort}), prodvers=({dort}),
    mask=0x3f, flags=0x0, OS=0x40004, fileType=0x1, subtype=0x0),
  kids=[
    StringFileInfo([StringTable('041F04B0', [
      StringStruct('CompanyName', 'Otopark'),
      StringStruct('FileDescription', 'Otopark kamera koprusu kurulumu'),
      StringStruct('FileVersion', '{SURUM}'),
      StringStruct('InternalName', '{AD}'),
      StringStruct('OriginalFilename', '{AD}.exe'),
      StringStruct('ProductName', 'Otopark Kamera Koprusu'),
      StringStruct('ProductVersion', '{SURUM}')])]),
    VarFileInfo([VarStruct('Translation', [1055, 1200])])
  ]
)
"""
    with open(yol, "w", encoding="utf-8") as f:
        f.write(icerik)
    return yol


def simge() -> str | None:
    """PyInstaller PNG'yi Pillow varsa kendisi .ico'ya çevirir; yoksa simgesiz."""
    png = os.path.abspath(os.path.join(BURASI, "..", "..", "public", "icons", "icon-512.png"))
    if not os.path.isfile(png):
        return None
    try:
        import PIL  # noqa: F401
    except ImportError:
        yaz("  · Pillow yok — .exe simgesiz olacak (işlevsel fark yok).")
        return None
    return png


def derle() -> str:
    os.makedirs(YAPI, exist_ok=True)
    komut = derleme_komutu(surum=surum_dosyasi(), ikon=simge())
    yaz("  PyInstaller çalışıyor (birkaç dakika sürebilir)…")
    r = subprocess.run(komut)
    if r.returncode:
        sys.exit("  ✗ Derleme başarısız.")
    return os.path.join(YAPI, "dist", AD)


def derleme_komutu(surum: str | None = None, ikon: str | None = None) -> list[str]:
    """PyInstaller komutu (saf: test onu okur)."""
    komut = [
        sys.executable, "-m", "PyInstaller",
        os.path.join(BURASI, "giris.py"),
        "--name", AD,
        "--onedir", "--console", "--noupx", "--clean", "--noconfirm",
        "--distpath", os.path.join(YAPI, "dist"),
        "--workpath", os.path.join(YAPI, "work"),
        "--specpath", YAPI,
        "--paths", BURASI,
    ]
    if surum:
        komut += ["--version-file", surum]
    if os.name == "nt":
        # Kurulum görev oluşturuyor, uyku ayarlarını değiştiriyor ve
        # ProgramData'ya yazıyor — hepsi yönetici gerektiriyor. Manifest ile
        # UAC kendiliğinden çıkıyor; "sağ tıklayıp yönetici olarak çalıştırın"
        # adımı, atlanınca kurulumun yarısını sessizce başarısız yapıyordu.
        komut.append("--uac-admin")
    for m in MODULLER:
        komut += ["--hidden-import", m]
    for m in HARIC:
        komut += ["--exclude-module", m]
    # 1.3.0: modeller `_internal\modeller` klasörüne (plaka.MODEL_DIZINI =
    # plaka modülünün klasörü + "modeller"; paketlenmişte o `_internal`).
    for ad in MODEL_DOSYALARI:
        komut += ["--add-data", f"{os.path.join(MODEL_KLASORU, ad)}{os.pathsep}modeller"]
    # onnxruntime'ın paket bilgisi de girsin (sürümünü okuyan kod çökmesin).
    komut += ["--copy-metadata", "onnxruntime"]
    # 1.4.2: OpenVINO (grafik işlemcisi) — kendi kancamız süzülmüş seçimi
    # toplar (pyi_kancalari/hook-openvino.py → ov_toplanacaklar), paket bilgisiyle.
    komut += ["--additional-hooks-dir", KANCA_DIZINI, "--hidden-import", "openvino",
              "--copy-metadata", "openvino"]
    if ikon:
        komut += ["--icon", ikon]
    return komut


def derleme_sinamasi(klasor: str) -> None:
    """
    Derlenmiş .exe'yi GERÇEKTEN çalıştırır: modeller pakette ve özetleri doğru
    mu, onnxruntime (DLL'leriyle) açılıyor mu, öz sınama geçiyor mu
    (`--plaka-sina`). Eksik bir DLL ya da model sahada değil burada görülür.

    `__COMPAT_LAYER=RunAsInvoker`: .exe yönetici izni ister (--uac-admin);
    öz sınama için gerekmez ve izinsiz süreç onu başka türlü başlatamaz.
    """
    sorunlar = model_sorunlari(os.path.join(klasor, "_internal", "modeller"))
    if sorunlar:
        sys.exit("  ✗ Pakette model sorunu:\n    " + "\n    ".join(sorunlar))
    exe = os.path.join(klasor, f"{AD}.exe")
    yaz("  Derlenen .exe sınanıyor (--plaka-sina)…")
    try:
        r = subprocess.run([exe, "--plaka-sina"], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, encoding="utf-8",
                           errors="replace", timeout=300,
                           env={**os.environ, "__COMPAT_LAYER": "RunAsInvoker"})
    except (OSError, subprocess.TimeoutExpired) as e:
        sys.exit(f"  ✗ Derlenen .exe çalıştırılamadı: {e}")
    hata = sinama_hatasi(r.returncode, r.stdout, gpu_var=_derleyende_gpu_var())
    if hata:
        sys.exit(f"  ✗ {hata}:\n{(r.stdout + r.stderr)[-1500:]}")
    yaz("  ✓ Derlenen .exe'de plaka okuyucu hazır.")
    for satir in r.stdout.splitlines():
        if "Grafik işlemcisi" in satir:
            yaz(f"  {satir.strip()}")


def _derleyende_gpu_var() -> bool:
    try:
        import openvino as ov
        return "GPU" in ov.Core().available_devices
    except Exception:  # noqa: BLE001
        return False


def sinama_hatasi(kod: int, cikti: str, gpu_var: bool) -> str | None:
    """
    `--plaka-sina` sonucu → hata metni ya da None. 1.4.2: derleyen bilgisayarda
    grafik işlemcisi varsa .exe de onu kullanabilmeli — eksik bir OpenVINO
    eklentisi sahada sessizce işlemciye düşmesin.
    """
    if kod != 0 or "hazır" not in cikti:
        return f"Derlenen .exe'de plaka okuyucu çalışmıyor (çıkış {kod})"
    if gpu_var and "Grafik işlemcisi hazır" not in cikti:
        return ("Bu bilgisayarda grafik işlemcisi var ama derlenen .exe onu kullanamıyor "
                "(pakette OpenVINO eklentisi eksik olabilir)")
    return None


def oku_beni(klasor: str) -> None:
    kaynak = os.path.join(BURASI, "OKU-BENI.txt")
    if os.path.isfile(kaynak):
        shutil.copy2(kaynak, os.path.join(klasor, "OKU-BENI.txt"))


def zipleyip_ozetle(klasor: str) -> str:
    os.makedirs(DAGITIM, exist_ok=True)
    hedef = os.path.join(DAGITIM, f"{AD}-{SURUM}-{date.today():%Y%m%d}.zip")
    if os.path.exists(hedef):
        os.remove(hedef)
    yaz("  Paketleniyor…")
    with zipfile.ZipFile(hedef, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for kok, _, dosyalar in os.walk(klasor):
            for d in dosyalar:
                tam = os.path.join(kok, d)
                # Zip içinde her şey tek bir klasörün altında dursun: doğrudan
                # Masaüstü'ne açılırsa 300 dosya oraya saçılırdı.
                z.write(tam, os.path.join(AD, os.path.relpath(tam, klasor)))
    return hedef


def main() -> int:
    try:
        import PyInstaller  # noqa: F401
    except ImportError:
        yaz("\n  PyInstaller kurulu değil. Derlemek için:")
        yaz("      pip install pyinstaller")
        yaz("\n  (Yalnızca paketi ÜRETEN bilgisayarda gerekli;")
        yaz("   otoparktaki bilgisayarda hiçbir şey kurulmuyor.)")
        return 1

    yaz(f"\n  OTOPARK — kamera köprüsü paketleniyor  (sürüm {SURUM})\n")
    sorunlar = surum_sorunlari() + model_sorunlari()
    if sorunlar:
        yaz("  ✗ Derlemeden önce düzeltilmeli:")
        for s in sorunlar:
            yaz(f"    · {s}")
        yaz("\n  Paket venv'inde: <venv>\\Scripts\\python -m pip install -r requirements.txt")
        return 1
    yaz("  ✓ Sürümler ve model özetleri doğru.")
    klasor = derle()
    derleme_sinamasi(klasor)
    lisanslari_topla(klasor, list(sabitlenenler()))
    yaz("  ✓ Lisanslar eklendi (lisanslar\\LISANSLAR.txt).")
    oku_beni(klasor)
    zip_yolu = zipleyip_ozetle(klasor)

    with open(zip_yolu, "rb") as f:
        ozet = hashlib.sha256(f.read()).hexdigest()
    mb = os.path.getsize(zip_yolu) / 1024 / 1024

    yaz(f"\n  ✓ Hazır: {zip_yolu}")
    yaz(f"    Boyut  : {mb:.0f} MB")
    yaz(f"    SHA-256: {ozet}")
    yaz("\n  Dağıtırken bu özeti de verin: indirilen dosyanın yolda")
    yaz("  değişmediğini doğrulamanın tek yolu.")
    yaz("      Get-FileHash .\\" + os.path.basename(zip_yolu) + " -Algorithm SHA256")
    return 0


if __name__ == "__main__":
    sys.exit(main())
