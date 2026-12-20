# -*- coding: utf-8 -*-
"""
denetim.ps1 — Windows 11'e geçen kapı bilgisayarının tek seferlik denetimi.

    python test_denetim.py

Betik sahada yönetici olarak çalışır, raporu ve kanıt zipini sahibi bize
gönderir. Burada bir hata ya rapora / zipe giren bir sır (kamera şifresi,
KAMERA_SECRET, sunucu adresi), ya yanlış pencereden kopyalanan (ya da hiç
kopyalanmayan) klip, ya da bozuk bir köprüyü "TAMAM" gösteren rapor demektir.

Testler -ExeYok ile koşar: köprü exe'si ve canlı sistem yoklamaları atlanır,
yalnızca dosyaya dayanan bölümler (ayarlar, günlük, klipler) sınanır.
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import time
import zipfile

for _a in (sys.stdout, sys.stderr):
    if hasattr(_a, "reconfigure"):
        _a.reconfigure(encoding="utf-8", errors="replace")

BURASI = os.path.dirname(os.path.abspath(__file__))
BETIK = os.path.join(BURASI, "denetim.ps1")

SIR = "gizli-SIR-7781"
PAROLA = "Parola9X"
HOST = "abcref123.supabase.co"
SIRLAR = (SIR, PAROLA, HOST)

AYAR = {
    "KAMERA_SECRET": SIR,
    "RTSP_URL": f"rtsp://otopark:{PAROLA}@192.168.50.20:554/cam/realmonitor?channel=1&subtype=0",
    "WEBHOOK_URL": f"https://{HOST}/functions/v1/kamera-webhook",
    "YON": "ORTAK",
    "KLIP": "1",
    "PLAKA_IPLIK": "3",
}

BASLANGIC_GPU = [
    "30.11 05:00:00  [i] ——— köprü başladı (ORTAK) — pid 1 ———",
    "30.11 05:00:07  [i] modeller çalışıyor: GPU · YOLO11s",
    "30.11 05:00:10  [i] kamera bağlandı",
    "30.11 05:00:11  [i] sunucu bağlantısı doğrulandı",
]
# Pencere içindeki satırlar (06:00–08:59 ve 11:00–11:15) ve dışındakiler.
ICERDE = [
    "30.11 07:14:02  [i] plaka teşhisi: bulunmadı — 0 kutulu kare (iz 5)",
    # Köprü şifreyi gizler; yine de eski bir satır gizlenmemiş olabilir.
    f"30.11 07:20:00  [!] kamera açılamadı: rtsp://otopark:{PAROLA}@192.168.50.20:554/x",
    f"30.11 08:59:30  [!] kalp gönderilemedi: HTTPSConnectionPool(host='{HOST}', port=443)",
    "30.11 11:07:08  [+] gönderildi -> abcd1234 GIRIS YENI_ARAC",
    "30.11 11:15:59  [i] klip yazıldı: 2026-11-30_11-07-08_iz9_GIRDI_abcd1234.avi",
]
PLAKA_SATIRI = "30.11 10:00:00  [i] plaka teşhisi: okundu 35CLS67 (iz 7)"
DISARIDA = [
    "30.11 05:59:59  [i] çalışıyor — 1 kare",
    "30.11 09:30:00  [i] çalışıyor — 2 kare",
    "30.11 11:16:00  [i] çalışıyor — 3 kare",
    "29.11 07:30:00  [i] dünkü satır",
]

KLIPLER_ICERDE = [
    "2026-11-30_06-00-00_iz1_TEK_KARE_gonderimyok.avi",
    "2026-11-30_07-12-00_iz5_KAPIDA_KAYBOLDU_gonderimyok.avi",
    "2026-11-30_11-07-08_iz9_GIRDI_abcd1234.avi",
    "2026-11-30_11-15-40_iz9_GIRDI_abcd1234_2.avi",
]
KLIPLER_DISARIDA = [
    "2026-11-30_05-59-59_iz0_OLAY_gonderimyok.avi",
    "2026-11-30_09-00-00_iz6_CIKTI_11112222.avi",
    "2026-11-30_11-16-00_iz10_CIKTI_33334444.avi",
    "2026-11-29_07-30-00_iz2_GIRDI_55556666.avi",
]
KIRPIK_ICERDE = ["2026-11-30_11-07-08_iz9_GIRDI_abcd1234.jpg"]
KIRPIK_DISARIDA = ["2026-11-30_12-00-00_iz11_GIRDI_77778888.jpg"]


def _yaz(yol: str, metin: str) -> None:
    os.makedirs(os.path.dirname(yol), exist_ok=True)
    with open(yol, "w", encoding="utf-8", newline="\n") as f:
        f.write(metin)


def agac(kok: str, *, ayar: bool = True, baslangic: list[str] | None = None,
         eski_dk: float = 0, pencere_klipleri: bool = True) -> str:
    """Sahte %ProgramData%\\Otopark. Yolunu döndürür."""
    pd = os.path.join(kok, "Otopark")
    os.makedirs(pd, exist_ok=True)
    if ayar:
        _yaz(os.path.join(pd, "kopru-ortak.json"), json.dumps(AYAR, ensure_ascii=False))
    kayit = os.path.join(pd, "kayit")
    _yaz(os.path.join(kayit, "kopru-ortak.log.1"), "\n".join([DISARIDA[3]]) + "\n")
    satirlar = (baslangic or BASLANGIC_GPU) + [DISARIDA[0]] + ICERDE[:3] + [PLAKA_SATIRI] \
        + [DISARIDA[1]] + ICERDE[3:] + [DISARIDA[2]]
    log = os.path.join(kayit, "kopru-ortak.log")
    _yaz(log, "\n".join(satirlar) + "\n")
    if eski_dk:
        t = time.time() - eski_dk * 60
        os.utime(log, (t, t))
    for ad in (KLIPLER_ICERDE if pencere_klipleri else []) + KLIPLER_DISARIDA:
        _yaz(os.path.join(pd, "klipler", ad), "avi")
    for ad in KIRPIK_ICERDE + KIRPIK_DISARIDA:
        _yaz(os.path.join(pd, "plaka-kirpik", ad), "jpg")
    return pd


def calistir(pd: str, cikis: str) -> tuple[str, subprocess.CompletedProcess]:
    s = subprocess.run(
        ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", BETIK,
         "-Kok", pd, "-Cikis", cikis, "-ExeYok", "-NotepadYok"],
        capture_output=True, timeout=300)
    rapor = os.path.join(cikis, "rapor.txt")
    assert os.path.exists(rapor), (
        f"rapor yok; çıkış {s.returncode}\n"
        + s.stdout.decode("utf-8", "replace")[-2000:]
        + s.stderr.decode("utf-8", "replace")[-2000:])
    with open(rapor, encoding="utf-8-sig") as f:
        return f.read(), s


def _yeni(kok: str, ad: str) -> tuple[str, str]:
    k = os.path.join(kok, ad)
    os.makedirs(k, exist_ok=True)
    return k, os.path.join(k, "cikis")


def _satirlar(rapor: str, seviye: str) -> list[str]:
    return [s for s in rapor.splitlines() if s.startswith(f"[{seviye}]")]


def test_sir_hicbir_yere_girmez() -> None:
    k, c = _yeni(KOK, "sir")
    rapor, _ = calistir(agac(k), c)
    for kk, _d, dosyalar in os.walk(c):
        for ad in dosyalar:
            yol = os.path.join(kk, ad)
            if ad.endswith(".zip"):
                with zipfile.ZipFile(yol) as z:
                    for n in z.namelist():
                        icerik = z.read(n).decode("utf-8", "replace")
                        for s in SIRLAR:
                            assert s not in icerik, f"{s!r} zipte: {n}"
                continue
            with open(yol, "rb") as f:
                icerik = f.read().decode("utf-8", "replace")
            for s in SIRLAR:
                assert s not in icerik, f"{s!r} şurada: {yol}"
    # Gizli olmayan ayarlar görünür kalır.
    assert re.search(r"YON\s*=\s*ORTAK", rapor), rapor
    assert re.search(r"KAMERA_SECRET\s*=\s*\*\*\*", rapor), rapor


def test_yalnizca_penceredeki_klipler_kopyalanir() -> None:
    k, c = _yeni(KOK, "klip")
    calistir(agac(k), c)
    klipler = sorted(os.listdir(os.path.join(c, "kanit", "klipler")))
    assert klipler == sorted(KLIPLER_ICERDE), klipler
    kirpik = sorted(os.listdir(os.path.join(c, "kanit", "plaka-kirpik")))
    assert kirpik == sorted(KIRPIK_ICERDE), kirpik
    zipler = [a for a in os.listdir(c) if a.endswith(".zip")]
    assert len(zipler) == 1, os.listdir(c)
    with zipfile.ZipFile(os.path.join(c, zipler[0])) as z:
        adlar = {os.path.basename(n) for n in z.namelist()}
    assert set(KLIPLER_ICERDE) <= adlar and "rapor.txt" in adlar, adlar
    assert not (set(KLIPLER_DISARIDA) & adlar), adlar


def test_pencere_sayilari_ayri() -> None:
    """Her pencere kendi kliplerini sayar (06:00-08:59: 2 klip 0 kırpık; 11:00-11:15: 2 ve 1)."""
    k, c = _yeni(KOK, "sayi")
    rapor, _ = calistir(agac(k), c)
    assert re.search(r"06:00-08:59: 2 klip, 0 plaka kırpığı", rapor), rapor
    assert re.search(r"11:00-11:15: 2 klip, 1 plaka kırpığı", rapor), rapor
    # Başlık, özet ve boş satır ayrı satırlarda.
    ilk = rapor.splitlines()[:3]
    assert ilk[0].startswith("Otopark kapı bilgisayarı denetimi"), ilk
    assert re.fullmatch(r"\d+ TAMAM / \d+ UYARI / \d+ HATA", ilk[1]), ilk
    assert ilk[2] == "", ilk


def test_gunluk_kesiti_pencere_ve_plaka() -> None:
    k, c = _yeni(KOK, "kesit")
    calistir(agac(k), c)
    with open(os.path.join(c, "kanit", "gunluk-kesit.txt"), encoding="utf-8-sig") as f:
        kesit = [s for s in f.read().splitlines() if re.match(r"\d\d\.\d\d ", s)]
    beklenen = [s[:15] for s in ICERDE[:3]] + [PLAKA_SATIRI[:15]] + [s[:15] for s in ICERDE[3:]]
    assert [s[:15] for s in kesit] == beklenen, kesit


def test_sunucu_adi_ayarsiz_da_gizlenir() -> None:
    """Ayar dosyası yoksa ya da adres okunamazsa da günlükteki sunucu adı gizlenir."""
    k, c = _yeni(KOK, "hostsuz")
    pd = agac(k, ayar=False)
    with open(os.path.join(pd, "kayit", "kopru-ortak.log"), "a", encoding="utf-8") as f:
        f.write(f"30.11 11:10:00  [!] ağ hatası: host='{HOST}' 35CLS67\n")
    rapor, _ = calistir(pd, c)
    for kk, _d, dosyalar in os.walk(c):
        for ad in dosyalar:
            if ad.endswith(".zip"):
                continue
            with open(os.path.join(kk, ad), "rb") as f:
                assert HOST.encode() not in f.read(), os.path.join(kk, ad)


def test_ayar_dosyasi_yoksa_hata() -> None:
    k, c = _yeni(KOK, "ayaryok")
    rapor, _ = calistir(agac(k, ayar=False), c)
    assert any("kopru-ortak.json" in s for s in _satirlar(rapor, "HATA")), rapor


def test_eski_gunluk_hata() -> None:
    k, c = _yeni(KOK, "eski")
    rapor, _ = calistir(agac(k, eski_dk=60), c)
    assert any("Günlük" in s and "dk" in s for s in _satirlar(rapor, "HATA")), rapor


def test_taze_gunluk_ve_gpu_tamam() -> None:
    k, c = _yeni(KOK, "taze")
    rapor, _ = calistir(agac(k), c)
    assert any("Günlük" in s for s in _satirlar(rapor, "TAMAM")), rapor
    assert any("GPU" in s for s in _satirlar(rapor, "TAMAM")), rapor
    assert not any("GPU" in s for s in _satirlar(rapor, "UYARI")), rapor
    # Özet en üstte.
    assert re.search(r"\d+ TAMAM / \d+ UYARI / \d+ HATA", rapor.split("\n\n")[0]), rapor[:400]


def test_gpu_yoksa_uyari() -> None:
    k, c = _yeni(KOK, "cpu")
    bas = [s.replace("GPU · YOLO11s", "CPU · YOLOX-tiny") for s in BASLANGIC_GPU]
    rapor, _ = calistir(agac(k, baslangic=bas), c)
    assert any("GPU" in s for s in _satirlar(rapor, "UYARI")), rapor


def test_pencere_bossa_soyler() -> None:
    k, c = _yeni(KOK, "bos")
    rapor, _ = calistir(agac(k, pencere_klipleri=False), c)
    assert any("06:00-08:59" in s and "klip yok" in s for s in _satirlar(rapor, "UYARI")), rapor


if __name__ == "__main__":
    import kalinti
    KOK = kalinti.klasor("otopark-test-denetim-")
    testler = [v for k_, v in sorted(globals().items()) if k_.startswith("test_")]
    basarisiz: list[str] = []
    for t in testler:
        try:
            t()
            print(f"  PASS  {t.__name__}")
        except Exception as e:  # noqa: BLE001
            basarisiz.append(t.__name__)
            print(f"  FAIL  {t.__name__}: {type(e).__name__}: {str(e)[:600]}")
    print(f"\n{len(testler) - len(basarisiz)}/{len(testler)} geçti")
    print(f"Geçici dosyalar (silinmez, elle temizlenir): {KOK}")
    sys.exit(1 if basarisiz else 0)
