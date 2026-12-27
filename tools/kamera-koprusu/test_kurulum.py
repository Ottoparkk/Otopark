# -*- coding: utf-8 -*-
"""
Kurulum tarafının birim testleri.

    python test_kurulum.py

Ayar yükleme burada test ediliyor çünkü bozulursa köprü hiç BAŞLAMAZ ve bunu
kimse fark etmez: bariyerde sessizce duran bir süreç, arabası olmayan bir
otoparka benzer. Kalanı (RTSP adres kurma, eşik önerisi) saf fonksiyon.
"""
from __future__ import annotations

import ast
import base64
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

# kopru içe aktarılırken `requests` gerekiyor ama kurulu olmayabilir; testin
# konusu o değil.
ONYUK = (
    "import sys,types\n"
    "r=types.ModuleType('requests')\n"
    "r.RequestException=Exception\n"
    "r.post=lambda *a,**k: None\n"
    "sys.modules['requests']=r\n"
    f"sys.path.insert(0, {BURASI!r})\n"
)


def kopru_degeri(alanlar: list[str], ayar: dict | None, env: dict | None = None,
                 argv: list[str] | None = None) -> list[str]:
    """Ayrı süreçte kopru'yu içe aktarır ve istenen modül değişkenlerini döndürür."""
    with tempfile.TemporaryDirectory() as klasor:
        yol = os.path.join(klasor, "ayar.json")
        if ayar is not None:
            with open(yol, "w", encoding="utf-8") as f:
                json.dump(ayar, f)
        kod = ONYUK + (
            "import kopru\n"
            "print('\\n'.join(str(getattr(kopru, a)) for a in "
            f"{alanlar!r}))\n"
        )
        # PROGRAMDATA da çevrilir: ayar verilmediğinde kopru varsayılan yola,
        # yani makinenin gerçek %PROGRAMDATA%\Otopark\kopru.json dosyasına bakar.
        ortam = {**os.environ, "PYTHONIOENCODING": "utf-8", "PROGRAMDATA": klasor}
        # Testi çalıştıran kabuktan sızabilecek değerler sonucu kirletmesin.
        for a in ("WEBHOOK_URL", "KAMERA_SECRET", "RTSP_URL", "YON", "CIHAZ",
                  "OTOPARK_AYAR"):
            ortam.pop(a, None)
        if ayar is not None and not argv:
            ortam["OTOPARK_AYAR"] = yol
        ortam.update(env or {})
        komut = [sys.executable, "-c", kod] + [
            (yol if p == "@AYAR@" else p) for p in (argv or [])
        ]
        r = subprocess.run(komut, capture_output=True, text=True,
                           encoding="utf-8", env=ortam)
        if r.returncode:
            raise AssertionError(f"alt süreç hata verdi:\n{r.stderr[-800:]}")
        return r.stdout.strip().splitlines()


def test_ayar_json() -> None:
    d = kopru_degeri(["WEBHOOK_URL", "YON", "KIRPMA"],
                     {"WEBHOOK_URL": "http://x/kamera-webhook",
                      "YON": "CIKIS", "KIRPMA": "1,2,3,4"})
    assert d == ["http://x/kamera-webhook", "CIKIS", "1,2,3,4"], d


def test_env_json_yener() -> None:
    """Gerçek ortam değişkeni dosyayı yenmeli: elle çalıştırma yolu bozulmasın."""
    d = kopru_degeri(["YON"], {"YON": "CIKIS"}, env={"YON": "GIRIS"})
    assert d == ["GIRIS"], d


def test_argv_ayar() -> None:
    d = kopru_degeri(["YON"], {"YON": "CIKIS"}, argv=["--ayar", "@AYAR@"])
    assert d == ["CIKIS"], d


def test_ayar_yoksa_patlamaz() -> None:
    """Dosya yoksa köprü yine de açılmalı — elle env ile başlatma yolu var."""
    d = kopru_degeri(["MAX_KENAR", "YON", "MAX_KENAR"], None)
    # Şeridin VARSAYILANI YOK: eskiden "GIRIS"e düşüyordu, yani YON verilmeden
    # elle başlatılan bir çıkış köprüsü giden araçlara bilet açıyordu. İçe
    # aktarma yine patlamaz (--kare / --test şerit istemez); eksik şeridi
    # main() reddeder — bkz. test_kopru_seritsiz_baslamaz.
    assert d == ["1568", "", "1568"], d      # ortadaki boş satır: YON


def test_bozuk_ayar_patlamaz() -> None:
    with tempfile.TemporaryDirectory() as klasor:
        yol = os.path.join(klasor, "bozuk.json")
        with open(yol, "w", encoding="utf-8") as f:
            f.write("{ bu json degil")
        kod = ONYUK + "import kopru\nprint(kopru.YON)\n"
        ortam = {**os.environ, "PYTHONIOENCODING": "utf-8", "OTOPARK_AYAR": yol,
                 "PROGRAMDATA": klasor}
        for a in ("YON", "WEBHOOK_URL"):
            ortam.pop(a, None)
        ortam["OTOPARK_AYAR"] = yol
        r = subprocess.run([sys.executable, "-c", kod], capture_output=True,
                           text=True, encoding="utf-8", env=ortam)
        assert r.returncode == 0, r.stderr[-600:]
        assert "okunamadı" in r.stdout, r.stdout


def test_rtsp_adresi_kacisi() -> None:
    import kesif
    # '@' ve ':' içeren şifre kaçırılmazsa adres tamamen başka bir host'a gider.
    u = kesif.rtsp_adresi("10.0.0.5", "admin", "p@ss:w/ord", "/stream1")
    assert u == "rtsp://admin:p%40ss%3Aw%2Ford@10.0.0.5:554/stream1", u
    assert kesif.rtsp_adresi("10.0.0.5", "", "", "/x") == "rtsp://10.0.0.5:554/x"


def test_esik_oner() -> None:
    import kirpma_sunucu
    # Az veri: kopru.py varsayılanları. Kötü bir öneri, tahminden tehlikelidir.
    assert kirpma_sunucu.esik_oner([1.0] * 10) == (2.0, 6.0)
    # Çoğu zaman durgun, arada hareket olan gerçekçi bir dağılım.
    olcum = [0.3] * 900 + [14.0] * 100
    durgun, hareket = kirpma_sunucu.esik_oner(olcum)
    assert 0.5 <= durgun < hareket, (durgun, hareket)
    assert hareket <= 14.0, hareket
    # Yalnızca DURGUN bir sahne gözlendiyse (kutu kaydedildikten sonraki birkaç
    # saniye çoğu zaman böyle) hareketin ölçeği bilinmiyor demektir. Gürültü
    # tabanından "hareket eşiği" uydurmak, eşiği gürültünün hemen üstüne koyar
    # ve şerit hiç durgun görünmez. Varsayılanlar korunur; yalnızca gürültü
    # tabanı onları AŞIYORSA yükseltilir.
    assert kirpma_sunucu.esik_oner([0.3] * 120) == (2.0, 6.0)
    assert kirpma_sunucu.esik_oner([0.0] * 120) == (2.0, 6.0)
    durgun, hareket = kirpma_sunucu.esik_oner([2.5] * 120)
    assert durgun > 2.5 and hareket >= 3 * durgun - 0.01, (durgun, hareket)


def test_teshis_kapsami() -> None:
    """Webhook'un ürettiği her ret kodunun Türkçe bir karşılığı olmalı."""
    import kurulum
    for kod in (401, 403, 409, 429, 502, 503):
        assert kod in kurulum.TESHIS, kod


def test_kurulum_kodu_cozulur() -> None:
    import base64
    import builtins
    import kurulum

    ayar = {"WEBHOOK_URL": "http://x/functions/v1/kamera-webhook",
            "KAMERA_SECRET": "y" * 32, "YON": "CIKIS"}
    kod = base64.b64encode(json.dumps(ayar).encode()).decode().rstrip("=")
    eski = builtins.input
    builtins.input = lambda *a: kod
    try:
        import io
        from contextlib import redirect_stdout
        yakala = io.StringIO()
        with redirect_stdout(yakala):
            cikan = kurulum.sunucu_bilgisi()
    finally:
        builtins.input = eski
    assert cikan == ayar, cikan
    # Ekrana yazılan şerit de doğru olmalı: küçük harf 'yon' okuyan bir sürüm
    # sessizce GIRIS diyordu ve çıkış kamerası kuran kişi bunu fark etmezdi.
    assert "CIKIS şeridi" in yakala.getvalue(), yakala.getvalue()


def test_baglanti_teshisi() -> None:
    """
    400 BAŞARI demek: webhook gövdeyi ayrıştırmadan önce gizli anahtarı
    doğrulayıp kalp atışını günceller, yani boş POST'a 400 döner. Bunu hata
    sayan bir sihirbaz, çalışan bir kurulumu bozuk gösterirdi.
    """
    import types
    import kurulum

    class Yanit:
        def __init__(self, k, metin=""):
            self.status_code = k
            self.text = metin

    def sahte(kod):
        # Güncel sunucu: okunamadı yoklamasına 200 + okunamadi_destekli döner
        # (bkz. test_baglanti_testi_eski_sunucuyu_yakalar).
        m = types.ModuleType("requests")
        m.post = lambda *a, json=None, **k: (
            Yanit(200, '{"okunamadi_destekli": true}')
            if (json or {}).get("okunamadi") else Yanit(kod))
        return m

    ayar = {"WEBHOOK_URL": "http://x", "KAMERA_SECRET": "z" * 32}
    for kod, beklenen in ((400, True), (401, False), (403, False), (429, False)):
        sys.modules["requests"] = sahte(kod)
        assert kurulum.baglanti_testi(ayar) is beklenen, kod
    sys.modules.pop("requests", None)


def test_gorev_komutu_kopruyu_calistirir() -> None:
    """
    Paketlenmiş sürümde görev komutu `--kopru` TAŞIMAK ZORUNDA.

    Tek .exe argümansız çalıştırıldığında sihirbazı açıyor: bu bayrak
    düşerse Görev Zamanlayıcı her açılışta SYSTEM olarak görünmez bir
    kurulum sihirbazı başlatır, köprü hiç çalışmaz ve otopark kameranın
    çalıştığını sanarak bilet açmadan işler. Sessiz ve pahalı.
    """
    import kurulum
    eski = getattr(sys, "frozen", None)
    try:
        sys.frozen = True                      # type: ignore[attr-defined]
        k = kurulum.gorev_komutu(r"C:\ProgramData\Otopark\kopru-giris.json")
        assert "--kopru" in k, k
        assert "--ayar" in k and k.index("--kopru") < k.index("--ayar"), k
        # Yol boşluk içerebilir; tırnaksız komut schtasks'ta parçalanır.
        assert k.count('"') >= 4, k
    finally:
        if eski is None:
            del sys.frozen                     # type: ignore[attr-defined]
        else:
            sys.frozen = eski                  # type: ignore[attr-defined]

    # Kaynaktan çalışırken kopru.py'ye gidilmeli, sihirbaza değil.
    k = kurulum.gorev_komutu("/tmp/a.json")
    assert "kopru.py" in k and "kurulum.py" not in k, k


def test_gunluk_dondurur() -> None:
    """Kayıt dosyası sınırsız büyümemeli ve EN YENİ satır etkin dosyada kalmalı."""
    import glob
    import gunluk
    eski = gunluk.AZAMI_BOYUT
    try:
        gunluk.AZAMI_BOYUT = 200
        klasor = tempfile.mkdtemp()
        yol = os.path.join(klasor, "r.log")
        t = gunluk._Ikili(None, yol)
        for i in range(60):
            t.write(f"satir-{i:03d} xxxxxxxxxxxxxxxxxxxxxxxxxxxx\n")
        t.flush()
        dosyalar = sorted(os.path.basename(f) for f in glob.glob(yol + "*"))
        assert dosyalar == ["r.log", "r.log.1", "r.log.2"], dosyalar
        # Kaydırma yazmadan ÖNCE olmalı: sonra olursa etkin dosya boş kalır ve
        # `durum` sağlıklı bir köprüyü "kayıt yok" diye bildirir.
        assert "satir-059" in open(yol, encoding="utf-8").read()
        for f in glob.glob(yol + "*"):
            assert os.path.getsize(f) <= 280, (f, os.path.getsize(f))
    finally:
        gunluk.AZAMI_BOYUT = eski


def test_gunluk_satirlar_bolunmez() -> None:
    """
    İki iş parçacığının satırları birbirine karışmamalı.

    `print()` metni ve satır sonunu AYRI write() çağrılarıyla yazıyor; köprüde
    yakalama döngüsü ile gönderici aynı anda yazıyor ve bozulan şey elimizdeki
    tek tanı kaydı oluyor.
    """
    import re
    import threading
    import gunluk
    yol = os.path.join(tempfile.mkdtemp(), "p.log")
    t = gunluk._Ikili(None, yol)

    def yaz(ad: str) -> None:
        for i in range(300):
            print(f"{ad}-{i}", "ek", "alan", file=t)

    isler = [threading.Thread(target=yaz, args=(a,)) for a in ("A", "B", "C")]
    for x in isler:
        x.start()
    for x in isler:
        x.join()
    t.flush()
    satirlar = [s for s in open(yol, encoding="utf-8").read().split("\n") if s]
    assert len(satirlar) == 900, len(satirlar)
    bozuk = [s for s in satirlar
             if not re.match(r"\d\d\.\d\d \d\d:\d\d:\d\d  [ABC]-\d+ ek alan$", s)]
    assert not bozuk, bozuk[:3]


def _durum_senaryosu(satirlar: list[str], gorev: bool = True,
                     yas_sn: float = 0) -> tuple[bool, str]:
    import io as _io
    import time as _time
    from contextlib import redirect_stdout
    import durum
    import gunluk

    klasor = tempfile.mkdtemp()
    eski_pd = os.environ.get("PROGRAMDATA")
    os.environ["PROGRAMDATA"] = klasor
    onceki = durum.gorev_var_mi
    try:
        ayar = os.path.join(klasor, "Otopark", "kopru-giris.json")
        os.makedirs(os.path.dirname(ayar), exist_ok=True)
        with open(ayar, "w", encoding="utf-8") as f:
            json.dump({"YON": "GIRIS", "KAMERA_SECRET": "cok-gizli-anahtar-123",
                       "RTSP_URL": "rtsp://admin:hunter2@10.0.0.42:554/s1",
                       "KIRPMA": "1,2,3,4"}, f)
        log = gunluk.kayit_yolu("GIRIS")
        os.makedirs(os.path.dirname(log), exist_ok=True)
        with open(log, "w", encoding="utf-8") as f:
            f.write("\n".join(satirlar) + "\n")
        if yas_sn:
            n = _time.time() - yas_sn
            os.utime(log, (n, n))

        durum.gorev_var_mi = lambda y: gorev
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            ok = durum.serit_durumu(ayar)
        return ok, yakala.getvalue()
    finally:
        durum.gorev_var_mi = onceki
        # durum.serit_durumu PROGRAMDATA'yı okuyarak koştu; ancak şimdi geri konur.
        if eski_pd is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski_pd


def test_durum_baslar_baslamaz_olen_kopru() -> None:
    """
    Başlar başlamaz ölen köprü SAĞLIKLI görünmemeli.

    Tek ölçüt kayıt dosyasının tazeliği olduğunda ölmek de dosyayı tazeliyordu:
    kameraya bağlanamayıp çıkan bir köprü on beş dakika "ÇALIŞIYOR" diyordu.
    Yanlış yönde yanılan bir gösterge, göstergesizlikten kötüdür.
    """
    bugun = time.strftime("%d.%m")
    ok, cikti = _durum_senaryosu([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [!] ——— köprü durdu (GIRIS) ———",
    ])
    assert ok is False, cikti
    assert "DURMUŞ" in cikti, cikti


def test_durum_yeniden_baslamis_kopru_saglikli() -> None:
    """Durduktan sonra yeniden başlamışsa son işaret 'başladı'dır — sağlıklı."""
    bugun = time.strftime("%d.%m")
    ok, cikti = _durum_senaryosu([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [!] ——— köprü durdu (GIRIS) ———",
        f"{bugun} 09:00:11  [i] ——— köprü başladı (GIRIS) — pid 2 ———",
        f"{bugun} 09:05:11  [i] çalışıyor — 900 kare, 3 gönderim",
    ])
    assert ok is True, cikti
    assert "ÇALIŞIYOR" in cikti, cikti


def test_durum_bayat_kayit() -> None:
    """Kalp atışı 5 dk; yazmayı kesmiş dosya ölü köprü demek."""
    ok, cikti = _durum_senaryosu(
        ["01.01 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———"],
        yas_sn=3600)
    assert ok is False and "DURMUŞ" in cikti, cikti


def test_durum_gorev_yoksa_saglikli_degil() -> None:
    """Şu an koşuyor olabilir ama açılışta dönmezse otopark yarın sessizce durur."""
    bugun = time.strftime("%d.%m")
    ok, cikti = _durum_senaryosu(
        [f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———"],
        gorev=False)
    assert ok is False, cikti
    assert "açılışta başlamaz" in cikti, cikti


def test_durum_sir_sizdirmaz() -> None:
    """Ne kamera şifresi ne webhook anahtarı ekrana düşmeli."""
    bugun = time.strftime("%d.%m")
    _, cikti = _durum_senaryosu([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:01:00  [+] gönderildi -> ok",
        f"{bugun} 09:02:00  [!] reddedildi 409: kapali",
    ])
    assert "hunter2" not in cikti and "cok-gizli-anahtar" not in cikti, cikti
    assert "•••" in cikti, cikti
    assert "1 gönderim, 1 reddedilme" in cikti, cikti


def test_durum_rtsp_gizle() -> None:
    import durum
    assert durum.rtsp_gizle("rtsp://a:b@1.2.3.4:554/x") == "rtsp://a:•••@1.2.3.4:554/x"
    assert durum.rtsp_gizle("rtsp://1.2.3.4:554/x") == "rtsp://1.2.3.4:554/x"
    assert durum.rtsp_gizle("") == ""


def test_bom_lu_ayar_okunur() -> None:
    """
    Not Defteri UTF-8'i BOM ile kaydeder ve düz "utf-8" onu ayrıştıramaz.

    KIRPMA'yı ya da RTSP adresini elle düzeltmek belgelenmiş bir iş: tek bir
    "Kaydet", ayar dosyasını okunamaz yapıyor, köprü sessizce varsayılanlara
    düşüyor ve "WEBHOOK_URL tanımlı olmalı" diye ölüyordu — yani hata mesajı
    insanı asıl sebepten tamamen başka bir yere gönderiyordu.
    """
    with tempfile.TemporaryDirectory() as klasor:
        yol = os.path.join(klasor, "bom.json")
        with open(yol, "w", encoding="utf-8-sig") as f:
            json.dump({"YON": "CIKIS", "KIRPMA": "9,9,9,9"}, f)
        with open(yol, "rb") as f:
            assert f.read(3) == b"\xef\xbb\xbf", "fixture BOM'suz yazıldı"

        kod = ONYUK + "import kopru\nprint(kopru.YON)\nprint(kopru.KIRPMA)\n"
        ortam = {**os.environ, "PYTHONIOENCODING": "utf-8", "OTOPARK_AYAR": yol,
                 "PROGRAMDATA": klasor}
        for a in ("YON", "KIRPMA", "WEBHOOK_URL"):
            ortam.pop(a, None)
        ortam["OTOPARK_AYAR"] = yol
        r = subprocess.run([sys.executable, "-c", kod], capture_output=True,
                           text=True, encoding="utf-8", env=ortam)
        assert r.returncode == 0, r.stderr[-600:]
        assert r.stdout.split() == ["CIKIS", "9,9,9,9"], (r.stdout, r.stderr[-300:])


def test_bozuk_ayar_yaniltici_mesaj_vermez() -> None:
    """
    Okunamayan ayar dosyası varken çıkış mesajı SEBEBİ söylemeli.

    Eskiden "WEBHOOK_URL ve KAMERA_SECRET tanımlı olmalı" diyordu; dosya
    oradaydı, adı doğruydu, içi doluydu — kimse bozuk olduğunu anlamıyordu.
    """
    with tempfile.TemporaryDirectory() as klasor:
        yol = os.path.join(klasor, "bozuk.json")
        with open(yol, "w", encoding="utf-8") as f:
            f.write("{ bu json degil")
        kod = ONYUK + "import kopru\nkopru.main()\n"
        ortam = {**os.environ, "PYTHONIOENCODING": "utf-8", "OTOPARK_AYAR": yol,
                 "PROGRAMDATA": klasor}
        for a in ("WEBHOOK_URL", "KAMERA_SECRET", "YON"):
            ortam.pop(a, None)
        ortam["OTOPARK_AYAR"] = yol
        r = subprocess.run([sys.executable, "-c", kod], capture_output=True,
                           text=True, encoding="utf-8", env=ortam)
        cikti = r.stdout + r.stderr
        assert "Ayar dosyası okunamadı" in cikti, cikti[-600:]
        assert "bozuk.json" in cikti, cikti[-600:]
        # kopru.main() ilk iş kayıt dosyasını açar (gunluk.baslat). O dosya bu
        # testin KENDİ klasöründe olmalı: PROGRAMDATA devralındığında köprü,
        # testi çalıştıran makinenin gerçek C:\ProgramData\Otopark\kayit
        # klasörüne yazıyordu — her koşuda dört satır.
        kayit = os.path.join(klasor, "Otopark", "kayit", "kopru-kopru.log")
        assert os.path.isfile(kayit), f"kayıt testin klasörüne yazılmadı: {kayit}"
        with open(kayit, encoding="utf-8") as f:
            assert "köprü başladı" in f.read()


def test_kayit_kamera_sifresi_sizdirmaz() -> None:
    """
    Kamera şifresi kayıt DOSYASINA yazılmamalı.

    Kayıt dosyası eklenmeden önce `kamera açılamadı: rtsp://admin:SIFRE@…`
    kimsenin bakmadığı bir konsola gidiyordu. Dosyaya yazmaya başlayınca aynı
    satır diskte KALICI hâle geldi — yani görünürlük düzeltmesi, yanında yeni
    bir sızıntı açmıştı. Süzgeç kayıt katmanında, çağrı yerinde değil: sonradan
    eklenen bir `print` de kapsansın.
    """
    import gunluk
    yol = os.path.join(tempfile.mkdtemp(), "s.log")
    t = gunluk._Ikili(None, yol)
    t.write("kamera açılamadı: rtsp://admin:hunter2@10.0.0.9:554/s1\n")
    t.write("ikinci: rtsp://kul:p@ss@10.0.0.9/x\n")   # şifrede '@' — yaygın
    t.flush()
    icerik = open(yol, encoding="utf-8").read()
    assert "hunter2" not in icerik, icerik
    assert "p@ss" not in icerik and "ss@10.0.0.9" not in icerik, icerik
    assert icerik.count("•••") == 2, icerik
    # Host ve yol DURMALI: aşırı gizleme kaydı tanı için işe yaramaz yapar.
    assert "10.0.0.9:554/s1" in icerik, icerik


def test_gizle_sinir_durumlari() -> None:
    import gunluk
    e = [
        ("rtsp://admin:hunter2@10.0.0.9:554/s1", "rtsp://admin:•••@10.0.0.9:554/s1"),
        # Son '@' ayırıyor (RFC 3986); ilkine bakan sürüm "ss"i sızdırıyordu.
        ("rtsp://admin:p@ss@10.0.0.9:554/s1",    "rtsp://admin:•••@10.0.0.9:554/s1"),
        ("rtsp://10.0.0.9:554/stream1",          "rtsp://10.0.0.9:554/stream1"),
        ("rtsp://admin@10.0.0.9/x",              "rtsp://admin@10.0.0.9/x"),
        # Yoldaki '@' yetki bölümünün dışında: kalıp oraya taşmamalı.
        ("rtsp://a:b@h/p@x",                     "rtsp://a:•••@h/p@x"),
        ("adres yok",                            "adres yok"),
    ]
    for giris, beklenen in e:
        assert gunluk.gizle(giris) == beklenen, (giris, gunluk.gizle(giris))


def _kod_metni(ayar: dict) -> str:
    import base64 as b64
    return b64.b64encode(json.dumps(ayar).encode()).decode().rstrip("=")


def _kod_dosyasiyla(ayar: dict, cevaplar: list[str]) -> tuple[dict, str, str]:
    """kurulum-kodu.txt'yi geçici klasöre koyar ve sihirbazın 1. adımını koşar."""
    import builtins
    import io as _io
    from contextlib import redirect_stdout
    import kurulum

    klasor = tempfile.mkdtemp()
    yol = os.path.join(klasor, kurulum.KOD_DOSYASI)
    with open(yol, "w", encoding="utf-8") as f:
        f.write(_kod_metni(ayar) + "\n")

    eski_burasi, eski_input = kurulum.BURASI, builtins.input
    sira = list(cevaplar)
    builtins.input = lambda *a: sira.pop(0) if sira else ""
    kurulum.BURASI = klasor
    try:
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            cikan = kurulum.sunucu_bilgisi()
        return cikan, yakala.getvalue(), yol
    finally:
        kurulum.BURASI, builtins.input = eski_burasi, eski_input


def test_kod_dosyasindan_okunur() -> None:
    """
    Elle yazılacak en uzun ve en hataya açık şey gizli anahtar. Yanına konmuş
    bir dosya varsa hiç sorulmamalı — 40 karakterin birindeki hata kurulumun
    SONUNDA "gizli anahtar yanlış" olarak çıkıyor ve sebebi görünmüyor.
    """
    ayar = {"WEBHOOK_URL": "https://p.supabase.co/functions/v1/kamera-webhook",
            "KAMERA_SECRET": "a" * 40, "YON": "CIKIS"}
    cikan, cikti, yol = _kod_dosyasiyla(ayar, ["h"])   # h = dosyayı silme
    assert cikan == ayar, cikan
    assert "dosyadan okundu" in cikti, cikti
    assert "CIKIS şeridi" in cikti, cikti
    assert os.path.isfile(yol), "silme reddedildiği hâlde dosya silindi"


def test_kod_dosyasi_onayla_silinir() -> None:
    """Dosya gizli anahtar taşıyor; işi bitince ortalıkta kalmamalı."""
    ayar = {"WEBHOOK_URL": "https://p.supabase.co/functions/v1/kamera-webhook",
            "KAMERA_SECRET": "b" * 40, "YON": "GIRIS"}
    _, cikti, yol = _kod_dosyasiyla(ayar, ["e"])
    assert not os.path.isfile(yol), cikti
    assert "Silindi" in cikti, cikti


def test_eksik_alanli_kod_reddedilir() -> None:
    """
    Alanları eksik bir kod kabul edilmemeli.

    Eskiden sessizce geçiyor ve bağlantı testinde `'WEBHOOK_URL'` diye anlamsız
    bir hataya dönüşüyordu — kullanıcıya kodun bozuk olduğunu söyleyen hiçbir
    şey yoktu.
    """
    import kurulum
    assert kurulum.kodu_coz(_kod_metni({"YON": "GIRIS"})) is None
    assert kurulum.kodu_coz(_kod_metni({"WEBHOOK_URL": "x"})) is None
    assert kurulum.kodu_coz("bu base64 degil!!") is None
    assert kurulum.kodu_coz("") is None
    tam = {"WEBHOOK_URL": "x", "KAMERA_SECRET": "y" * 20, "YON": "CIKIS"}
    assert kurulum.kodu_coz(_kod_metni(tam)) == tam


def _sahte_requests(kod: int, govde):
    """`eslestir` requests'i fonksiyon içinde import ediyor — modülü değiştir."""
    import types

    class Yanit:
        status_code = kod

        def __init__(self):
            self.text = str(govde)

        def json(self):
            if isinstance(govde, Exception):
                raise govde
            return govde

    gonderilen = {}

    def post(adres, json=None, timeout=None):
        gonderilen["adres"] = adres
        gonderilen["govde"] = json
        return Yanit()

    m = types.ModuleType("requests")
    m.post = post
    sys.modules["requests"] = m
    return gonderilen


def test_eslestirme_adresi() -> None:
    """
    Adres türetme düz `replace` OLMAMALI.

    Eski kurulumlarda webhook adresi gizli anahtarı YOL PARÇASI olarak
    taşıyabiliyor (VIGI'nin auth alanı yok). Düz replace o anahtarı yeni
    adrese de taşır ve eşleştirme isteğiyle birlikte sunucu kayıtlarına
    düşürürdü.
    """
    import kurulum
    t = kurulum.eslestirme_adresi
    assert t("https://p.supabase.co/functions/v1/kamera-webhook") == \
        "https://p.supabase.co/functions/v1/kamera-eslestir"
    assert t("https://p.supabase.co/functions/v1/kamera-webhook/GIZLI123/giris") == \
        "https://p.supabase.co/functions/v1/kamera-eslestir"
    # /functions/v1/ hiç yoksa yine de makul bir adres üret.
    assert t("https://p.supabase.co").endswith("/functions/v1/kamera-eslestir")


def test_kodu_coz_yeni_bicim() -> None:
    """Yeni biçim gizli anahtar TAŞIMAZ — yalnızca kısa kod ve adres."""
    import kurulum
    ham = base64.b64encode(json.dumps(
        {"WEBHOOK_URL": "https://p.supabase.co/functions/v1/kamera-webhook",
         "KOD": "7K2M9-4QX3F"}).encode()).decode().rstrip("=")
    v = kurulum.kodu_coz(ham)
    assert v == {"WEBHOOK_URL": "https://p.supabase.co/functions/v1/kamera-webhook",
                 "KOD": "7K2M9-4QX3F"}, v
    assert "KAMERA_SECRET" not in v


def test_eslestir_basarili() -> None:
    """Sunucudan dönen kimlik olduğu gibi ayara geçmeli, cihaz kimliğiyle."""
    import kurulum
    gonderilen = _sahte_requests(200, {
        "webhook_url": "https://p.supabase.co/functions/v1/kamera-webhook",
        "gizli": "a" * 64, "yon": "CIKIS", "cihaz": "11111111-2222-3333-4444-555555555555",
        "ad": "Çıkış bariyeri"})
    try:
        v = kurulum.eslestir("https://p.supabase.co/functions/v1/kamera-webhook",
                             "7K2M9-4QX3F")
    finally:
        sys.modules.pop("requests", None)
    assert v is not None
    assert v["KAMERA_SECRET"] == "a" * 64
    assert v["YON"] == "CIKIS"
    assert v["CIHAZ"] == "11111111-2222-3333-4444-555555555555"
    # Kod eşleştirme adresine gitmeli, webhook'a değil.
    assert gonderilen["adres"].endswith("/kamera-eslestir"), gonderilen["adres"]
    assert gonderilen["govde"] == {"kod": "7K2M9-4QX3F"}


def test_eslestir_serit_tahmin_etmez() -> None:
    """
    Sunucudan anlaşılmaz bir şerit gelirse kurulum DURMALI.

    'GIRIS'e düşmek, çıkış kamerasının giden araçlara bilet açmasıyla biter
    ve bunu kimse fark etmez — otopark sessizce iki kat dolu görünür.
    """
    import kurulum
    for bozuk in ({"webhook_url": "https://p/functions/v1/kamera-webhook", "gizli": "a" * 64, "yon": "SAGA"},
                  {"webhook_url": "https://p/functions/v1/kamera-webhook", "gizli": "a" * 64}):
        _sahte_requests(200, bozuk)
        try:
            v = kurulum.eslestir("https://p/functions/v1/kamera-webhook", "K")
        finally:
            sys.modules.pop("requests", None)
        assert v is None, bozuk


def test_eslestir_eksik_cevap_reddedilir() -> None:
    import kurulum
    for eksik in ({"webhook_url": "https://p/functions/v1/kamera-webhook", "yon": "GIRIS"},
                  {"gizli": "a" * 64, "yon": "GIRIS"}):
        _sahte_requests(200, eksik)
        try:
            v = kurulum.eslestir("https://p/functions/v1/kamera-webhook", "K")
        finally:
            sys.modules.pop("requests", None)
        assert v is None, eksik


def test_eslestir_sunucu_hatasini_gosterir() -> None:
    """Sunucunun Türkçe mesajı kullanıcıya AYNEN görünmeli."""
    import io as _io
    from contextlib import redirect_stdout
    import kurulum
    _sahte_requests(400, {"hata": "Bu kurulum kodu zaten kullanılmış."})
    yakala = _io.StringIO()
    try:
        with redirect_stdout(yakala):
            v = kurulum.eslestir("https://p/functions/v1/kamera-webhook", "K")
    finally:
        sys.modules.pop("requests", None)
    assert v is None
    assert "zaten kullanılmış" in yakala.getvalue(), yakala.getvalue()


def test_koddan_ayar_eski_bicim_eslestirmez() -> None:
    """
    Eski biçim AĞA ÇIKMAMALI.

    İnternetsiz ya da sunucu tarafı henüz hazır olmayan bir kurulumun tek
    yolu o; eşleştirme denemesi orada tamamen gereksiz bir başarısızlık olur.
    """
    import kurulum
    ham = base64.b64encode(json.dumps(
        {"WEBHOOK_URL": "https://p/functions/v1/kamera-webhook",
         "KAMERA_SECRET": "s" * 32, "YON": "CIKIS"}).encode()).decode().rstrip("=")

    def patla(*a, **k):
        raise AssertionError("eski biçimde ağa çıkıldı")

    eski = kurulum.eslestir
    kurulum.eslestir = patla
    try:
        import io as _io
        from contextlib import redirect_stdout
        with redirect_stdout(_io.StringIO()):
            v = kurulum.koddan_ayar(ham)
    finally:
        kurulum.eslestir = eski
    assert v is not None and v["YON"] == "CIKIS" and v["KAMERA_SECRET"] == "s" * 32


# ------------------------------------------------- kimlik reddi (401 / 403) ---

def _kalp_ciktisi(kodlar: list[int], tarih: str | None = None) -> str:
    """
    Ayrı süreçte kopru.kalp()'i verilen durum kodlarıyla sırayla çağırır.
    `tarih`: cevabın HTTP `Date` başlığı (saat kayması testi için).
    Kod 0: sunucuya hiç ulaşılamadı (internet yok) — istek hata fırlatır.
    """
    kod = (
        "import sys,types\n"
        "r=types.ModuleType('requests')\n"
        "r.RequestException=Exception\n"
        f"_k={kodlar!r}\n"
        f"_t={tarih!r}\n"
        "class Y:\n"
        "    def __init__(self,k):\n"
        "        self.status_code=k\n"
        "        self.text=''\n"
        "        self.headers={'Date': _t} if _t else {}\n"
        "def _post(*a,**k):\n"
        "    c=_k.pop(0)\n"
        "    if c==0:\n"
        "        raise r.RequestException('ağ yok (test)')\n"
        "    return Y(c)\n"
        "r.post=_post\n"
        "sys.modules['requests']=r\n"
        f"sys.path.insert(0, {BURASI!r})\n"
        "import kopru\n"
        f"for _ in range({len(kodlar)}):\n"
        "    kopru.kalp()\n"
    )
    gecici = tempfile.mkdtemp()
    ortam = {**os.environ, "PYTHONIOENCODING": "utf-8", "PROGRAMDATA": gecici}
    for a in ("WEBHOOK_URL", "KAMERA_SECRET", "RTSP_URL", "YON", "CIHAZ"):
        ortam.pop(a, None)
    ortam["OTOPARK_AYAR"] = os.path.join(gecici, "yok.json")
    r = subprocess.run([sys.executable, "-c", kod], capture_output=True,
                       text=True, encoding="utf-8", env=ortam)
    if r.returncode:
        raise AssertionError(f"alt süreç hata verdi:\n{r.stderr[-800:]}")
    return r.stdout


def test_kalp_kimlik_reddini_kaydeder() -> None:
    """
    Kalp atışına 401 dönüyorsa köprü bunu YAZMALI.

    Uygulamadan kaldırılan ya da devre dışı bırakılan bir kameranın köprüsü
    çalışmaya devam ediyor; her kalp atışı reddediliyor ama eskiden hiçbir şey
    kaydedilmiyordu. Kayıt taze kaldığı için `durum` da "ÇALIŞIYOR" diyordu —
    oysa geçen her araç reddediliyordu.
    """
    import durum
    import gunluk
    c = _kalp_ciktisi([401])
    assert durum.RED_ISARETI in c, c
    # 400 beklenen cevaptır. Yalnızca İLK seferinde bağlantının doğrulandığını
    # bir kez yazar (1.2.1: kurulum sihirbazı bu satırı bekler); başka hiçbir
    # şey yazmaz ve sonraki kalp atışları sessizdir.
    c = _kalp_ciktisi([400, 400])
    assert c.strip().splitlines() == [f"[i] {gunluk.SUNUCU_TAMAM_ISARETI}"], c
    # 403 kimlik değil ayar sorunudur ve AYRI söylenmeli.
    c = _kalp_ciktisi([403])
    assert durum.KAPALI_ISARETI in c and durum.RED_ISARETI not in c, c


def test_kalp_duzelince_bildirir() -> None:
    """Ret bittiğinde bunu söyleyen bir satır olmalı; yoksa `durum` takılı kalır."""
    import durum
    c = _kalp_ciktisi([401, 400, 400])
    assert durum.RED_ISARETI in c and durum.KABUL_ISARETI in c, c
    assert c.count(durum.KABUL_ISARETI) == 1, c        # her kalp atışında değil
    assert c.index(durum.RED_ISARETI) < c.index(durum.KABUL_ISARETI), c


# ------------------------------------------- kendini toparlama (1.2.4) ---

def test_kalp_ag_donunce_bildirir() -> None:
    """
    İnternet giderse kalp atışı bunu yazıyordu ama DÖNDÜĞÜNÜ yazmıyordu:
    kayıttaki son ağ sözü "kalp gönderilemedi" olarak kalıyor, `durum` ise ağ
    kesintisini hiç görmüyordu (ÇALIŞIYOR). Artık ilk cevapta bir kez
    "internet bağlantısı geri geldi" yazılır; kesinti yokken hiç yazılmaz.
    """
    import gunluk
    c = _kalp_ciktisi([0, 400])
    assert gunluk.KALP_YOK_ISARETI in c and gunluk.AG_DONDU_ISARETI in c, c
    assert c.index(gunluk.KALP_YOK_ISARETI) < c.index(gunluk.AG_DONDU_ISARETI), c
    c = _kalp_ciktisi([0, 0, 400, 400])
    assert c.count(gunluk.AG_DONDU_ISARETI) == 1, c          # her seferinde değil
    c = _kalp_ciktisi([0])
    assert gunluk.AG_DONDU_ISARETI not in c, c                # dönmedi
    c = _kalp_ciktisi([400, 400])
    assert gunluk.AG_DONDU_ISARETI not in c, c                # hiç gitmedi


def _gonder_ciktisi(kodlar: list[int]) -> str:
    """
    Ayrı süreçte kopru.gonder_olay()'ı her cevap kodu için bir kez çağırır
    (1.3.0: tek POST, yeniden deneme gönderim kutusunun işi); kod 0 = ağ yok.
    """
    kod = (
        "import sys,types\n"
        "r=types.ModuleType('requests')\n"
        "r.RequestException=Exception\n"
        f"_k={kodlar!r}\n"
        "class Y:\n"
        "    def __init__(self,k):\n"
        "        self.status_code=k\n"
        "        self.text='{}'\n"
        "def _post(*a,**k):\n"
        "    c=_k.pop(0)\n"
        "    if c==0:\n"
        "        raise r.RequestException('ağ yok (test)')\n"
        "    return Y(c)\n"
        "r.post=_post\n"
        "sys.modules['requests']=r\n"
        f"sys.path.insert(0, {BURASI!r})\n"
        "import kopru\n"
        "for _ in range(len(_k)):\n"
        "    kopru.gonder_olay({'islem_id': 'abcd1234-0000', 'yon': 'GIRIS'})\n"
    )
    gecici = tempfile.mkdtemp()
    ortam = {**os.environ, "PYTHONIOENCODING": "utf-8", "PROGRAMDATA": gecici,
             "WEBHOOK_URL": "http://stub/kamera-webhook", "KAMERA_SECRET": "x" * 32,
             "YON": "GIRIS", "OTOPARK_AYAR": os.path.join(gecici, "yok.json")}
    for a in ("RTSP_URL", "CIHAZ"):
        ortam.pop(a, None)
    r = subprocess.run([sys.executable, "-c", kod], capture_output=True,
                       text=True, encoding="utf-8", env=ortam)
    if r.returncode:
        raise AssertionError(f"alt süreç hata verdi:\n{r.stderr[-800:]}")
    return r.stdout


def test_gonderim_ag_donunce_bildirir() -> None:
    """Araç gönderimi de aynı: ağ hatasından sonraki ilk cevap dönüşü yazar."""
    import gunluk
    c = _gonder_ciktisi([0, 200])
    assert gunluk.AG_HATASI_ISARETI in c and gunluk.AG_DONDU_ISARETI in c, c
    assert c.index(gunluk.AG_DONDU_ISARETI) < c.index("[+] gönderildi"), c
    c = _gonder_ciktisi([200])
    assert gunluk.AG_DONDU_ISARETI not in c, c


def test_gonderim_kayda_plaka_yazmaz() -> None:
    """
    1.3.0 kayda plaka YAZMAZ: kayıt yalnızca boyutla döner, plaka orada süresiz
    kalırdı. Sunucunun ret mesajı plakayı içerebilir ("Bu plaka için zaten açık
    bir bilet var: 34ABC123", "Geçersiz plaka: …"); köprü mesajın okunur
    kısmını yazar, plakayı maskeler. Başarı satırı yalnızca karar kodlarını yazar.
    """
    import io as _io
    from contextlib import redirect_stdout
    _kopru_yuklu()
    import giden
    import kopru

    class Y:
        def __init__(self, kod, metin):
            self.status_code, self.text = kod, metin

    cevaplar = [Y(409, '{"hata":"Bu plaka için zaten açık bir bilet var: 34ABC123"}'),
                Y(400, '{"hata":"Geçersiz plaka: 06 KZ 4581"}'),
                Y(400, '{"hata":"Geçersiz plaka: 35pa052"}'),
                Y(200, '{"ok":true,"karar":"GIRIS","sebep":"YENI_GIRIS"}')]
    eski = kopru.requests.post
    kopru.requests.post = lambda *a, **k: cevaplar.pop(0)
    yakala = _io.StringIO()
    try:
        with redirect_stdout(yakala):
            sonuc = [kopru.gonder_olay({"islem_id": "abcd1234-0000-4000-8000-000000000001",
                                        "yon": "GIRIS", "plaka": "34ABC123"})
                     for _ in range(4)]
    finally:
        kopru.requests.post = eski
    c = yakala.getvalue()
    assert sonuc == [giden.RED, giden.RED, giden.RED, giden.TAMAM], (sonuc, c)
    for plaka in ("34ABC123", "06 KZ 4581", "06KZ4581", "4581", "35pa052"):
        assert plaka not in c, (plaka, c)
    assert "reddedildi 409 (abcd1234)" in c and "zaten açık bir bilet var" in c, c
    assert "Geçersiz plaka" in c and "GIRIS YENI_GIRIS" in c, c


def test_durum_internet_yok() -> None:
    """
    Köprü ve kamera çalışırken internet giderse `durum` ÇALIŞIYOR diyordu —
    oysa o sırada geçen araçların hiçbiri sunucuya ulaşmıyor. Artık İNTERNET
    YOK (sağlıksız); dönüş, başarılı gönderim ya da yeniden başlama bunu bitirir.
    """
    import gunluk
    bugun = time.strftime("%d.%m")
    bas = [f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
           f"{bugun} 09:00:01  [i] {gunluk.KAMERA_VAR_ISARETI}"]
    kalp_yok = f"{bugun} 09:05:01  [!] {gunluk.KALP_YOK_ISARETI}: zaman aşımı"
    ag_hatasi = f"{bugun} 09:05:02  [!] {gunluk.AG_HATASI_ISARETI}: DNS"

    for satir in (kalp_yok, ag_hatasi):
        ok, cikti = _durum_senaryosu(bas + [satir])
        assert ok is False and "İNTERNET YOK" in cikti, cikti

    # Döndü: açık satır, başarılı gönderim ya da sunucunun her cevabı.
    for sonra in (f"{bugun} 09:10:01  [i] {gunluk.AG_DONDU_ISARETI}",
                  f"{bugun} 09:10:01  [+] gönderildi -> {{}}",
                  f"{bugun} 09:10:01  [i] {gunluk.BOS_GORUNTU_ISARETI}"):
        ok, cikti = _durum_senaryosu(bas + [kalp_yok, sonra])
        assert ok is True and "ÇALIŞIYOR" in cikti, (sonra, cikti)

    # Yeniden başlayan köprü eski kesintiyi taşımaz.
    ok, cikti = _durum_senaryosu(bas + [kalp_yok] + bas)
    assert ok is True and "ÇALIŞIYOR" in cikti, cikti

    # Kamera da yoksa önce kamera söylenir (kişiyi önce oraya göndermeli).
    ok, cikti = _durum_senaryosu(
        bas + [kalp_yok, f"{bugun} 09:06:00  [!] {gunluk.KARE_YOK_ISARETI}, yeniden"])
    assert ok is False and "KAMERA YOK" in cikti, cikti


def test_durum_takilan_kopru() -> None:
    """Bekçinin kapattığı köprü, yeniden başlamadıysa DURMUŞ görünmeli."""
    import gunluk
    bugun = time.strftime("%d.%m")
    ok, cikti = _durum_senaryosu([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [i] {gunluk.KAMERA_VAR_ISARETI}",
        f"{bugun} 09:20:00  [!] {gunluk.TAKILDI_ISARETI} — 15 dakika",
    ])
    assert ok is False and "DURMUŞ" in cikti, cikti
    ok, cikti = _durum_senaryosu([
        f"{bugun} 09:20:00  [!] {gunluk.TAKILDI_ISARETI} — 15 dakika",
        f"{bugun} 09:21:00  [i] ——— köprü başladı (GIRIS) — pid 2 ———",
        f"{bugun} 09:21:05  [i] {gunluk.KAMERA_VAR_ISARETI}",
    ])
    assert ok is True and "ÇALIŞIYOR" in cikti, cikti


def _kopru_kos(govde: str, env: dict | None = None) -> list[str]:
    """Ayrı süreçte kopru'yu içe aktarır, `govde`yi çalıştırır, çıktı satırları."""
    gecici = tempfile.mkdtemp()
    ortam = {**os.environ, "PYTHONIOENCODING": "utf-8", "PROGRAMDATA": gecici,
             "OTOPARK_AYAR": os.path.join(gecici, "yok.json")}
    for a in ("WEBHOOK_URL", "KAMERA_SECRET", "RTSP_URL", "YON", "CIHAZ", "BEKCI_SN"):
        ortam.pop(a, None)
    ortam.update(env or {})
    r = subprocess.run([sys.executable, "-c", ONYUK + "import kopru\n" + govde],
                       capture_output=True, text=True, encoding="utf-8", env=ortam)
    if r.returncode:
        raise AssertionError(f"alt süreç hata verdi:\n{r.stderr[-800:]}")
    return r.stdout.strip().splitlines()


def test_bekci_karari() -> None:
    """
    Bekçi (1.2.4): yakalama döngüsü BEKCI_SN boyunca hiç ilerlemezse köprü
    takılmıştır — süreç kapanır ve görev onu bir dakika içinde yeniden başlatır.
    Ama bekçinin KENDİSİ de zamanında uyanmadıysa bilgisayar uyumuştur: o zaman
    takılma yok, süre sıfırlanır (uykudan dönen sağlam bir köprü öldürülmez).
    """
    satirlar = _kopru_kos(
        "k = kopru.bekci_karari\n"
        "print(k(1000, 990, 970, 900, 30))\n"     # her şey yolunda
        "print(k(2000, 1000, 1990, 900, 30))\n"   # 1000 sn ilerleme yok → takıldı
        "print(k(5000, 1000, 1000, 900, 30))\n"   # bekçi de 4000 sn uyumamış → uyku
        "print(k(1900, 1000, 1880, 900, 30))\n"   # tam eşik: henüz değil
        "print(k(1000, 900, 910, 900, 30))\n"     # bekçi 90 sn = 3 aralık: uyku değil
        "print(kopru.BEKCI_SN, kopru.BEKCI_ARALIK_SN)\n"
    )
    assert satirlar[:5] == ["tamam", "takildi", "uyandi", "tamam", "tamam"], satirlar
    assert satirlar[5] == "900.0 30.0", satirlar
    satirlar = _kopru_kos("print(kopru.BEKCI_SN, kopru.BEKCI_ARALIK_SN)\n",
                          env={"BEKCI_SN": "6"})
    assert satirlar == ["6.0 2.0"], satirlar


def test_uyu_canlilik_damgalar() -> None:
    """
    Uzun meşru beklemeler (yeniden bağlanma, 10 dk'lık şifre beklemesi) bekçiyi
    tetiklememeli: `uyu` beklerken dilim dilim canlılık damgası basar.
    """
    satirlar = _kopru_kos(
        "import time\n"
        "kopru._son_canli = 0.0\n"
        "t = time.monotonic()\n"
        "kopru.uyu(0.3)\n"
        "print(kopru._son_canli > 0, round(time.monotonic() - t, 1) >= 0.3)\n",
        env={"BEKCI_SN": "0.3"})                    # aralık 0.1 sn → birkaç dilim
    assert satirlar == ["True True"], satirlar


def _giris_kos(argv: list[str]) -> tuple[str, str]:
    """
    giris.py'yi PAKETLENMİŞ gibi (sys.frozen) ayrı süreçte koşturur. kopru
    taklittir ve cli() beklenmeyen bir hata fırlatır; input() sayılır.
    """
    giris = os.path.join(BURASI, "giris.py")
    kod = (
        "import sys, types, builtins, runpy\n"
        "sys.frozen = True\n"
        "_n = [0]\n"
        "def _input(*a):\n"
        "    _n[0] += 1\n"
        "    return ''\n"
        "builtins.input = _input\n"
        "k = types.ModuleType('kopru')\n"
        "def _cli():\n"
        "    raise RuntimeError('test: beklenmeyen hata')\n"
        "k.cli = _cli\n"
        "sys.modules['kopru'] = k\n"
        f"sys.argv = [{giris!r}] + {argv!r}\n"
        "kod = None\n"
        "try:\n"
        f"    runpy.run_path({giris!r}, run_name='__main__')\n"
        "except SystemExit as e:\n"
        "    kod = e.code\n"
        "print('KOD=%s INPUT=%d' % (kod, _n[0]))\n"
    )
    ortam = {**os.environ, "PYTHONIOENCODING": "utf-8",
             "PROGRAMDATA": tempfile.mkdtemp()}
    r = subprocess.run([sys.executable, "-c", kod], capture_output=True, text=True,
                       encoding="utf-8", env=ortam, timeout=60)
    return r.stdout.strip().splitlines()[-1] if r.stdout.strip() else "", r.stdout + r.stderr


def test_kopru_cokerse_tusa_basilmayi_beklemez() -> None:
    """
    Görev Zamanlayıcı'nın başlattığı köprü beklenmeyen bir hatayla çökerse
    eskiden "Kapatmak için Enter'a basın" deyip SONSUZA DEK bekliyordu: kimse
    basmaz, süreç "çalışıyor" görünür, IgnoreNew ikinci kopyayı engeller ve
    şerit yeniden başlatılana kadar kördür. Artık hatayı yazar ve 1 ile çıkar
    — görev onu yeniden başlatır. Çift tıklanan pencere ise beklemeye devam
    eder (yazılanı okuyabilsin).
    """
    son, tumu = _giris_kos(["--kopru", "--ayar", "x.json"])
    assert son == "KOD=1 INPUT=0", tumu
    assert "test: beklenmeyen hata" in tumu, tumu          # sebep kayda düşer
    son, tumu = _giris_kos(["--yok-boyle-bir-kip"])
    assert son == "KOD=2 INPUT=1", tumu


def test_gorev_olu_kopruyu_dakikada_bir_baslatir() -> None:
    """
    RestartOnFailure, çalışmaya BAŞLAYIP sonra hata koduyla çıkan bir programı
    çoğu zaman "başarısız" saymaz — yani çöken köprü yeniden başlamayabilir.
    Açılış tetiğinin dakikada bir, süresiz tekrarı + IgnoreNew bunu kapatır:
    köprü koşarken tekrar yok sayılır, ölmüşse en geç bir dakikada başlar.
    Öğe sırası Görev Zamanlayıcı şeması için önemli: Repetition önce.
    """
    import xml.etree.ElementTree as ET
    import kurulum

    kok = ET.fromstring(kurulum.gorev_xml("C:\\x\\OtoparkKamera.exe", "--kopru"))
    ns = {"t": "http://schemas.microsoft.com/windows/2004/02/mit/task"}
    bt = kok.find("t:Triggers/t:BootTrigger", ns)
    assert bt is not None
    sira = [c.tag.split("}")[1] for c in bt]
    assert sira == ["Repetition", "Enabled", "Delay"], sira
    assert bt.find("t:Repetition/t:Interval", ns).text == "PT1M"
    assert bt.find("t:Repetition/t:StopAtDurationEnd", ns).text == "false"
    assert bt.find("t:Repetition/t:Duration", ns) is None          # süresiz
    assert kok.find("t:Settings/t:MultipleInstancesPolicy", ns).text == "IgnoreNew"


def test_durum_kimlik_reddi_saglikli_degil() -> None:
    import durum
    bugun = time.strftime("%d.%m")
    ok, cikti = _durum_senaryosu([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [!] {durum.RED_ISARETI} (401)",
        f"{bugun} 09:05:01  [i] çalışıyor — 900 kare, 0 gönderim",
    ])
    assert ok is False, cikti
    assert "KİMLİK REDDEDİLDİ" in cikti, cikti


def test_durum_kamera_girisi_kapali_saglikli_degil() -> None:
    import durum
    bugun = time.strftime("%d.%m")
    ok, cikti = _durum_senaryosu([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [!] {durum.KAPALI_ISARETI} (403)",
    ])
    assert ok is False, cikti
    assert "KAMERA GİRİŞİ KAPALI" in cikti, cikti


def test_durum_ret_bittiyse_saglikli() -> None:
    """Son söz kimdeyse o: ret satırından SONRA kabul ya da gönderim varsa sağlıklı."""
    import durum
    bugun = time.strftime("%d.%m")
    bas = f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———"
    red = f"{bugun} 09:00:01  [!] {durum.RED_ISARETI} (401)"
    for sonra in (f"{bugun} 09:05:01  [i] {durum.KABUL_ISARETI}",
                  f"{bugun} 09:05:01  [+] gönderildi -> ok",
                  f"{bugun} 09:05:01  [i] ——— köprü başladı (GIRIS) — pid 2 ———"):
        ok, cikti = _durum_senaryosu([bas, red, sonra])
        assert ok is True, (sonra, cikti)
        assert "ÇALIŞIYOR" in cikti, cikti


# ---------------------------------------------------- şerit tahmin edilmez ---

def test_eski_kod_seridi_tahmin_etmez() -> None:
    """
    Eski biçimli kodda şerit yoksa ya da anlaşılmıyorsa GIRIS'e DÜŞÜLMEZ.

    Çıkış kamerası için hazırlanmış ama YON'u eksik bir kod, eskiden tek
    satırlık bir uyarıyla giriş kamerası olarak kuruluyordu — giden her araca
    bilet açan bir kamera.
    """
    import builtins
    import io as _io
    from contextlib import redirect_stdout
    import kurulum

    taban = {"WEBHOOK_URL": "https://p/functions/v1/kamera-webhook",
             "KAMERA_SECRET": "s" * 32}
    for bozuk in (taban, {**taban, "YON": "CIKIŞ"}, {**taban, "YON": ""}):
        v = kurulum.kodu_coz(_kod_metni(bozuk))
        assert v is not None and v["YON"] == "", (bozuk, v)

    # Sihirbaz şeridi SORAR; boş ve anlamsız cevabı kabul etmez.
    eski = builtins.input
    sira = ["", "sağ", "cikis"]
    builtins.input = lambda *a: sira.pop(0)
    try:
        with redirect_stdout(_io.StringIO()):
            v = kurulum.koddan_ayar(_kod_metni(taban))
    finally:
        builtins.input = eski
    assert v is not None and v["YON"] == "CIKIS", v
    assert sira == [], "şerit sorusu geçerli cevabı beklemeden bitti"


# --------------------------------------------------- ayar dosyası izinleri ---

def _ayari_yaz_izle(icacls_basarili: bool):
    """ayari_yaz'ı Windows gibi koşturur; (çağrılar, çıktı, dosya içeriği) döner."""
    import io as _io
    from contextlib import redirect_stdout
    import kurulum

    klasor = tempfile.mkdtemp()
    cagrilar: list[tuple[list[str], str]] = []

    def sahte_calistir(komut):
        icerik = ""
        if os.path.isfile(komut[1]):
            with open(komut[1], encoding="utf-8") as f:
                icerik = f.read()
        cagrilar.append((komut, icerik))
        return icacls_basarili, "" if icacls_basarili else "Access is denied."

    eski = (kurulum.calistir, kurulum.WINDOWS, kurulum.AYAR_KLASORU,
            os.environ.get("PROGRAMDATA"))
    kurulum.calistir, kurulum.WINDOWS = sahte_calistir, True
    kurulum.AYAR_KLASORU = os.path.join(klasor, "Otopark")
    os.environ["PROGRAMDATA"] = klasor
    try:
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            yol = kurulum.ayari_yaz({"YON": "CIKIS", "KAMERA_SECRET": "GIZLI" * 8,
                                     "WEBHOOK_URL": "https://p"})
        with open(yol, encoding="utf-8") as f:
            return cagrilar, yakala.getvalue(), f.read(), yol
    finally:
        kurulum.calistir, kurulum.WINDOWS, kurulum.AYAR_KLASORU = eski[:3]
        if eski[3] is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski[3]


def test_ayar_dosyasi_once_kisitlanir() -> None:
    """
    Gizli anahtar, izinler DARALTILDIKTAN SONRA yazılmalı.

    ProgramData'da yeni dosya her kullanıcının okuyabildiği izinlerle doğar.
    Önce yazıp sonra kısıtlamak kısa bir pencere bırakır; kısıtlama başarısız
    olursa o pencere hiç kapanmaz.
    """
    cagrilar, _, son, yol = _ayari_yaz_izle(True)
    dosya = [c for c in cagrilar if c[0][1] == yol]
    assert dosya, cagrilar
    komut, o_anki_icerik = dosya[0]
    assert "GIZLI" not in o_anki_icerik, "anahtar izinlerden önce yazılmış"
    assert "GIZLI" in son
    # Grup ADI değil SID: 'Administrators' Windows'un diline göre değişir ve
    # tutmayan bir ad bütün komutu — devralmayı kaldırmayı da — düşürür.
    metin = " ".join(komut)
    assert "*S-1-5-18:(F)" in metin and "*S-1-5-32-544:(F)" in metin, metin
    assert "Administrators" not in metin and "SYSTEM:" not in metin, metin
    assert "/inheritance:r" in komut, komut


def test_kayit_klasoru_devralinan_izinle_kisitlanir() -> None:
    """
    Kayıt klasörü yalnızca SYSTEM + yöneticilere açılır ve izin DEVRALINIR
    ((OI)(CI)): içine sonradan açılan her şey — 1.2.6'nın olaysız atlanan
    geçiş fotoğrafları (`kayit\\atlanan`, plakalı araç görüntüleri, KVKK) —
    aynı kısıtlamayı kendiliğinden alır. Devralma düşerse o fotoğraflar
    bilgisayardaki her kullanıcıya açık kalırdı.
    """
    import gunluk
    cagrilar, _, _, yol = _ayari_yaz_izle(True)
    # Yardımcı PROGRAMDATA'yı geri koydu; klasör ayar dosyasının yanından türetilir.
    beklenen = os.path.join(os.path.dirname(yol), "kayit")
    assert os.path.basename(gunluk.kayit_klasoru()) == "kayit"
    kayit = [c[0] for c in cagrilar if c[0][1] == beklenen]
    assert len(kayit) == 1, cagrilar
    komut = kayit[0]
    assert "/inheritance:r" in komut, komut
    for hak in ("*S-1-5-18:(OI)(CI)(F)", "*S-1-5-32-544:(OI)(CI)(F)"):
        assert hak in komut, (hak, komut)
    assert not any("S-1-5-32-545" in p for p in komut), komut   # Users okumaz


def test_ayar_izni_basarisizsa_uyarir() -> None:
    """icacls tutmadıysa bunu SÖYLE: sessiz kalmak, anahtarı açıkta bırakmaktır."""
    _, cikti, son, _ = _ayari_yaz_izle(False)
    assert "kısıtlanamadı" in cikti, cikti
    assert "GIZLI" in son          # kurulum yine de tamamlanabilmeli


# ----------------------------------------------- kayıtlı kimliği yeniden kullan ---

def _mevcut_kimlik(durum_kodu: int | None, cevaplar: list[str],
                   ayar: dict | None = None):
    import builtins
    import io as _io
    import types
    from contextlib import redirect_stdout
    import kurulum

    klasor = tempfile.mkdtemp()
    if ayar is not None:
        with open(os.path.join(klasor, "kopru-cikis.json"), "w", encoding="utf-8") as f:
            json.dump(ayar, f)

    class Yanit:
        status_code = durum_kodu
        text = ""

    def post(*a, **k):
        if durum_kodu is None:
            raise OSError("ağ yok")
        return Yanit()

    m = types.ModuleType("requests")
    m.post = post
    sys.modules["requests"] = m

    eski_klasor, eski_input = kurulum.AYAR_KLASORU, builtins.input
    sira = list(cevaplar)
    builtins.input = lambda *a: sira.pop(0) if sira else ""
    kurulum.AYAR_KLASORU = klasor
    try:
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            v = kurulum.mevcut_kimlik_sor()
        return v, yakala.getvalue()
    finally:
        kurulum.AYAR_KLASORU, builtins.input = eski_klasor, eski_input
        sys.modules.pop("requests", None)


_KAYITLI = {"WEBHOOK_URL": "https://p/functions/v1/kamera-webhook",
            "KAMERA_SECRET": "a" * 64, "YON": "CIKIS",
            "CIHAZ": "11111111-2222-3333-4444-555555555555",
            "RTSP_URL": "rtsp://admin:x@10.0.0.9:554/s1", "KIRPMA": "1,2,3,4"}


def test_kayitli_kimlik_yeniden_kullanilir() -> None:
    """
    Yarıda kalmış bir kurulum YENİ KOD istememeli.

    Eşleştirme kodu ilk denemede harcanmıştır; sihirbaz yeniden çalıştırılınca
    eskiden yine kod soruyordu ve tek çıkış yolu uygulamadan kamerayı silip
    yenisini üretmekti. Kimlik diskte duruyor ve hâlâ geçerliyse kullanılır.
    """
    v, cikti = _mevcut_kimlik(400, ["e"], _KAYITLI)
    assert v == _KAYITLI, v                 # RTSP/kırpma da korunur
    assert "CIKIS" in cikti, cikti
    # Anahtar ekrana düşmemeli.
    assert "a" * 16 not in cikti, cikti
    # 403 = kimlik doğru, kamera girişi kapalı. Kimlik yine kullanılabilir.
    v, _ = _mevcut_kimlik(403, ["e"], _KAYITLI)
    assert v == _KAYITLI


def test_kayitli_kimlik_reddedilirse_kullanilmaz() -> None:
    """Sunucunun artık tanımadığı (kaldırılmış) bir kimlik TEKLİF EDİLMEZ."""
    v, cikti = _mevcut_kimlik(401, ["e"], _KAYITLI)
    assert v is None, v
    assert "geçerli değil" in cikti, cikti


def test_kayitli_kimlik_dogrulanamazsa_kullanilmaz() -> None:
    """Sunucuya ulaşılamıyorsa kimliğin geçerli olduğu VARSAYILMAZ."""
    v, cikti = _mevcut_kimlik(None, ["e"], _KAYITLI)
    assert v is None, cikti
    v, _ = _mevcut_kimlik(500, ["e"], _KAYITLI)
    assert v is None


def test_kayitli_kimlik_istenmezse_ya_da_yoksa() -> None:
    v, _ = _mevcut_kimlik(400, ["h"], _KAYITLI)
    assert v is None
    v, cikti = _mevcut_kimlik(400, ["e"], None)
    assert v is None and cikti == "", cikti
    # Yarım / bozuk dosya: şerit ya da anahtar yoksa hiç teklif edilmez.
    for eksik in ({**_KAYITLI, "YON": "SAG"}, {"YON": "CIKIS"},
                  {**_KAYITLI, "KAMERA_SECRET": ""}):
        v, _ = _mevcut_kimlik(400, ["e"], eksik)
        assert v is None, eksik


# ------------------------------------------------------------ yalnızca https ---

def test_eslestirme_duz_http_ile_yapilmaz() -> None:
    """
    Kod ve dönen gizli anahtar düz http üzerinden GİTMEZ.

    Adres yapıştırılan bir dosyadan geliyor; `http://` ile başlayan bir adres
    kodu ve ardından gelen anahtarı ağdaki herkese okuturdu.
    """
    import io as _io
    import types
    from contextlib import redirect_stdout
    import kurulum

    def patla(*a, **k):
        raise AssertionError("düz http adresine istek atıldı")

    m = types.ModuleType("requests")
    m.post = patla
    sys.modules["requests"] = m
    try:
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            v = kurulum.eslestir("http://p.supabase.co/functions/v1/kamera-webhook", "K")
    finally:
        sys.modules.pop("requests", None)
    assert v is None
    assert "https" in yakala.getvalue(), yakala.getvalue()

    # Sunucu düz http bir webhook adresi döndürürse o da kabul edilmez.
    _sahte_requests(200, {"webhook_url": "http://p.supabase.co/functions/v1/kamera-webhook",
                          "gizli": "a" * 64, "yon": "GIRIS"})
    try:
        with redirect_stdout(_io.StringIO()):
            v = kurulum.eslestir("https://p.supabase.co/functions/v1/kamera-webhook", "K")
    finally:
        sys.modules.pop("requests", None)
    assert v is None

    # Yerel geliştirme (supabase start) bilerek serbest.
    assert kurulum.guvenli_adres("http://localhost:54321/functions/v1/kamera-webhook")
    assert kurulum.guvenli_adres("http://127.0.0.1:54321/functions/v1/x")
    assert kurulum.guvenli_adres("https://p.supabase.co/functions/v1/x")
    assert not kurulum.guvenli_adres("http://localhost.evil.com/functions/v1/x")
    assert not kurulum.guvenli_adres("ftp://p.supabase.co/x")
    assert not kurulum.guvenli_adres("")


# ---------------------------------------------------- üçüncü inceleme (10-08) ---

def _kopru_calistir(govde: str, env: dict | None = None) -> tuple[int, str]:
    """Ayrı süreçte, sahte `requests` ile kopru'yu içe aktarıp `govde`yi koşar."""
    kod = ONYUK + "import kopru\n" + govde
    ortam = {**os.environ, "PYTHONIOENCODING": "utf-8",
             "PROGRAMDATA": tempfile.mkdtemp()}
    for a in ("WEBHOOK_URL", "KAMERA_SECRET", "RTSP_URL", "YON", "CIHAZ"):
        ortam.pop(a, None)
    ortam["OTOPARK_AYAR"] = os.path.join(tempfile.mkdtemp(), "yok.json")
    ortam.update(env or {})
    try:
        r = subprocess.run([sys.executable, "-c", kod], capture_output=True,
                           text=True, encoding="utf-8", env=ortam, timeout=25)
    except subprocess.TimeoutExpired as e:
        raise AssertionError(f"alt süreç 25 sn içinde bitmedi: {e.stdout!r}")
    return r.returncode, r.stdout + r.stderr


def test_kopru_seritsiz_baslamaz() -> None:
    """
    Köprü, şerit verilmeden BAŞLAMAZ. Varsayılan GIRIS idi: ortam değişkeniyle
    elle başlatılan ve YON'u unutulan bir çıkış köprüsü, giden her araca bilet
    açıyordu. Bu projede tahmin edilmeyen tek ayar şerit.
    """
    kod, cikti = _kopru_calistir(
        "kopru.main()\n",
        {"WEBHOOK_URL": "https://p/functions/v1/kamera-webhook",
         "KAMERA_SECRET": "x" * 32, "RTSP_URL": "rtsp://stub/1"})
    assert kod != 0, cikti
    assert "YON" in cikti and "GIRIS" in cikti and "CIKIS" in cikti, cikti


def test_serit_uyusmazligi_kaydedilir() -> None:
    """
    Sunucu "bu kamera öbür şeride eşleştirilmiş" diye reddediyorsa (409 +
    SERIT_UYUSMAZ) köprü bunu AYRI bir satırla yazmalı. Sıradan 409 (aynı
    plakaya ikinci bilet gibi) bir arıza DEĞİL ve işaret üretmemeli.
    """
    import gunluk
    _, cikti = _kopru_calistir(
        "kopru.ret_kaydet(409, '{\"hata\":\"x\",\"kod\":\"SERIT_UYUSMAZ\"}')\n")
    assert gunluk.SERIT_ISARETI in cikti, cikti
    _, cikti = _kopru_calistir("kopru.ret_kaydet(409, '{\"hata\":\"Açık bilet var\"}')\n")
    assert gunluk.SERIT_ISARETI not in cikti, cikti


def test_durum_serit_uyusmazligi_saglikli_degil() -> None:
    import gunluk
    bugun = time.strftime("%d.%m")
    bas = f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———"
    kotu = f"{bugun} 09:00:09  [!] {gunluk.SERIT_ISARETI} (409)"
    ok, cikti = _durum_senaryosu([bas, kotu])
    assert ok is False and "ŞERİT UYUŞMUYOR" in cikti, cikti
    # Sonradan bir gönderim kabul edildiyse geçmiş demektir.
    ok, cikti = _durum_senaryosu([bas, kotu, f"{bugun} 09:01:00  [+] gönderildi -> ok"])
    assert ok is True, cikti


def test_kamera_kapaliyken_arac_atilir() -> None:
    """
    Sahip kararı 20.11: uygulamada kamera girişi KAPALIYKEN görülen araç
    ATILIR, kuyrukta beklemez. Sunucu araca 410 + KAMERA_KAPALI der; köprü
    tek bir açık satır yazar ve giden.RED döner. Ret SAYILMAZ: kalp atışının
    `reddedilen` sayısı artsaydı Gişe "sunucu reddediyor" diye yanlış uyarırdı.
    Gövdesiz düz bir 410 ise sıradan 4xx gibi reddedilir ve sayılır.
    """
    import io as _io
    from contextlib import redirect_stdout
    _kopru_yuklu()
    import giden
    import gunluk
    import kopru

    class Y:
        def __init__(self, kod, metin):
            self.status_code, self.text = kod, metin

    cevaplar = [Y(410, '{"kod":"KAMERA_KAPALI","hata":"Kamera girişi kapalı."}'),
                Y(410, '{"hata":"Gitti."}')]
    eski_post = kopru.requests.post
    eski_liste = list(kopru._reddedilenler)
    kopru.requests.post = lambda *a, **k: cevaplar.pop(0)
    kopru._reddedilenler.clear()
    yakala = _io.StringIO()
    try:
        with redirect_stdout(yakala):
            atilan = kopru.gonder_olay({"islem_id": "abcd1234-0000", "yon": "GIRIS"})
            c1 = yakala.getvalue()
            sayi1 = kopru.son_saat_reddedilen(time.monotonic())
            duz = kopru.gonder_olay({"islem_id": "ef567890-0000", "yon": "GIRIS"})
            c2 = yakala.getvalue()[len(c1):]
            sayi2 = kopru.son_saat_reddedilen(time.monotonic())
    finally:
        kopru.requests.post = eski_post
        kopru._reddedilenler[:] = eski_liste
    assert atilan == giden.RED, (atilan, c1)
    assert f"[!] {gunluk.KAMERA_KAPALI_ATILDI_ISARETI} (abcd1234)" in c1, c1
    assert c1.count("\n") == 1, c1                       # tek satır
    assert "[!] reddedildi" not in c1, c1
    assert sayi1 == 0, sayi1                             # _reddedildi_say çağrılmadı
    assert duz == giden.RED, (duz, c2)
    assert "[!] reddedildi 410 (ef567890)" in c2, c2
    assert gunluk.KAMERA_KAPALI_ATILDI_ISARETI not in c2, c2
    assert sayi2 == 1, sayi2


def test_kamera_kapali_410_kabul_sayilmaz() -> None:
    """
    Kamera kapalıyken araca gelen 410, kimliğin "yeniden kabul edildiği"
    anlamına GELMEZ: 403'ten sonra KABUL satırı yazılmamalı, yoksa `durum`
    KAMERA GİRİŞİ KAPALI demeyi bırakırdı.
    """
    import gunluk
    _, cikti = _kopru_calistir(
        "kopru.ret_kaydet(403)\n"
        "kopru.ret_kaydet(410, '{\"kod\":\"KAMERA_KAPALI\",\"hata\":\"Kamera girişi kapalı.\"}')\n"
        "kopru.ret_kaydet(410, '{\"hata\":\"x\"}')\n")
    assert gunluk.KAPALI_ISARETI in cikti, cikti
    assert gunluk.KABUL_ISARETI not in cikti, cikti


def test_durum_kamera_kapaliyken_atilan_ret_sayilmaz() -> None:
    """Kapalıyken atılan araçlar: durum KAMERA GİRİŞİ KAPALI der, ret saymaz."""
    import gunluk
    bugun = time.strftime("%d.%m")
    ok, cikti = _durum_senaryosu([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [!] {gunluk.KAPALI_ISARETI} (403)",
        f"{bugun} 09:02:00  [!] {gunluk.KAMERA_KAPALI_ATILDI_ISARETI} (abcd1234)",
        f"{bugun} 09:03:00  [!] {gunluk.KAMERA_KAPALI_ATILDI_ISARETI} (ef567890)",
    ])
    assert ok is False, cikti
    assert "KAMERA GİRİŞİ KAPALI" in cikti, cikti
    assert "0 reddedilme" in cikti, cikti
    assert "KİMLİK REDDEDİLDİ" not in cikti and "ŞERİT" not in cikti, cikti
    assert "İNTERNET YOK" not in cikti, cikti


def test_baglanti_denemesi_kalp_atisi_saymaz() -> None:
    """
    Sihirbazın bağlantı testi ve kayıtlı-kimlik yoklaması `x-kamera-deneme`
    başlığını taşır; sunucu o istekte kalp atışı VURMAZ.

    Vursaydı uygulama, kurulum daha ikinci adımdayken kamerayı "Çalışıyor"
    gösterirdi (yönetici telefonu kapatır, kurulum yarıda kalır) ve aynı kod
    ile yeniden eşleştirme penceresi de o anda kapanırdı.
    """
    import types
    import kurulum

    yakalanan = {}

    class Yanit:
        status_code = 400
        text = ""

    def post(adres, json=None, headers=None, timeout=None):
        yakalanan["h"] = headers or {}
        return Yanit()

    m = types.ModuleType("requests")
    m.post = post
    sys.modules["requests"] = m
    try:
        kod, _, _ = kurulum.webhook_yokla({"WEBHOOK_URL": "https://p", "KAMERA_SECRET": "s" * 64})
    finally:
        sys.modules.pop("requests", None)
    assert kod == 400
    assert yakalanan["h"].get("x-kamera-deneme") == "1", yakalanan
    assert yakalanan["h"].get("x-kamera-secret") == "s" * 64


def test_kayitli_kimlik_varsayilani_hayir() -> None:
    """
    "Bu kimlik kullanılsın mı" sorusunda Enter HAYIR demek.

    İkinci şeridi kurmaya gelen kişi Enter'a basınca ilk şeridin kimliği
    kabul ediliyordu: giriş köprüsü çıkış kamerasına bağlanıyor, yeni kod hiç
    okunmuyordu. Yanlış "evet" yanlış şeride kamera bağlar; yanlış "hayır"
    yalnızca bir soru daha sordurur.
    """
    v, cikti = _mevcut_kimlik(400, [""], _KAYITLI)
    assert v is None, cikti
    # Soru hangi şeridin YENİDEN kurulacağını açıkça söylemeli.
    assert "CIKIS" in cikti and "başka" in cikti.lower(), cikti


def test_yeni_kod_dosyasi_varsa_kayitli_kimlik_sorulmaz() -> None:
    """Yanına yeni bir kurulum-kodu.txt konmuşsa niyet bellidir: YENİ eşleştirme."""
    import builtins
    import io as _io
    import types
    from contextlib import redirect_stdout
    import kurulum

    ayar_klasoru = tempfile.mkdtemp()
    with open(os.path.join(ayar_klasoru, "kopru-giris.json"), "w", encoding="utf-8") as f:
        json.dump({**_KAYITLI, "YON": "GIRIS"}, f)
    kod_klasoru = tempfile.mkdtemp()
    with open(os.path.join(kod_klasoru, kurulum.KOD_DOSYASI), "w", encoding="utf-8") as f:
        f.write("herhangi-bir-kod\n")

    # Yoklama BAŞARILI cevap verir ve soru "e" ile cevaplanır: koruma olmasa
    # kayıtlı kimlik kabul edilirdi. (İstisna atan bir taklit işe yaramaz —
    # webhook_yokla onu "ulaşılamadı" sayar ve test korumasız da geçerdi.)
    cagri: list[str] = []

    class Yanit:
        status_code = 400
        text = ""

    def post(adres, **k):
        cagri.append(adres)
        return Yanit()

    m = types.ModuleType("requests")
    m.post = post
    sys.modules["requests"] = m
    eski = (kurulum.AYAR_KLASORU, kurulum.BURASI, builtins.input)
    kurulum.AYAR_KLASORU, kurulum.BURASI = ayar_klasoru, kod_klasoru
    builtins.input = lambda *a: "e"
    try:
        with redirect_stdout(_io.StringIO()):
            v = kurulum.mevcut_kimlik_sor()
    finally:
        kurulum.AYAR_KLASORU, kurulum.BURASI, builtins.input = eski
        sys.modules.pop("requests", None)
    assert v is None, "yeni kod dosyası varken kayıtlı kimlik kabul edildi"
    assert cagri == [], "yeni kod dosyası varken kayıtlı kimlik yoklandı"


def test_kimlik_erken_yazilirken_eski_ayar_korunur() -> None:
    """
    Eşleştirmeden hemen sonraki ilk yazım, o şeridin ESKİ ayarını silmemeli.

    Dosya yalnızca kimlikle değiştiriliyordu: yeniden eşleştirilen bir şeritte
    sihirbaz kamera adımında bırakılırsa RTSP adresi ve kırpma kutusu gitmiş
    oluyor, köprü de her açılışta "RTSP_URL tanımlı değil" diye çıkıyordu.
    """
    import io as _io
    from contextlib import redirect_stdout
    import kurulum

    klasor = tempfile.mkdtemp()
    eski = (kurulum.AYAR_KLASORU, kurulum.WINDOWS, os.environ.get("PROGRAMDATA"))
    kurulum.AYAR_KLASORU, kurulum.WINDOWS = klasor, False
    os.environ["PROGRAMDATA"] = klasor
    try:
        with open(os.path.join(klasor, "kopru-cikis.json"), "w", encoding="utf-8") as f:
            json.dump(_KAYITLI, f)
        yeni = {"WEBHOOK_URL": "https://p/functions/v1/kamera-webhook",
                "KAMERA_SECRET": "b" * 64, "YON": "CIKIS", "CIHAZ": "yeni-cihaz"}
        with redirect_stdout(_io.StringIO()):
            yol = kurulum.kimligi_sakla(yeni)
        with open(yol, encoding="utf-8") as f:
            v = json.load(f)
        assert v["KAMERA_SECRET"] == "b" * 64 and v["CIHAZ"] == "yeni-cihaz", v
        assert v["RTSP_URL"] == _KAYITLI["RTSP_URL"] and v["KIRPMA"] == "1,2,3,4", v
        # Başka şeridin dosyasına dokunulmaz; dosya yoksa yalnızca kimlik yazılır.
        with redirect_stdout(_io.StringIO()):
            yol2 = kurulum.kimligi_sakla({**yeni, "YON": "GIRIS"})
        with open(yol2, encoding="utf-8") as f:
            assert "RTSP_URL" not in json.load(f)
    finally:
        kurulum.AYAR_KLASORU, kurulum.WINDOWS = eski[:2]
        if eski[2] is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski[2]


def test_baslangic_kamera_girisi_kapaliysa_ne_yapilacagini_soyler() -> None:
    import gunluk
    bugun = time.strftime("%d.%m")
    ok, cikti = _baslangic([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [i] {gunluk.KAMERA_VAR_ISARETI}",
        f"{bugun} 09:00:02  [!] {gunluk.KAPALI_ISARETI} (403)",
    ])
    assert ok is False, cikti
    assert "Otopark Ayarları" in cikti and "kamera girişi" in cikti.lower(), cikti


def test_baslangic_erken_baslamis_kopruyu_kacirmaz() -> None:
    """
    Zaman penceresi GÖREV BAŞLATILMADAN önce açılmalı. Pencere `schtasks /run`
    döndükten sonra açılıyordu: yavaş bir bilgisayarda köprü o sırada çoktan
    "başladı" yazıp kamerayı beklemeye geçmiş oluyor, kayıt pencereden eski
    kalıyor ve sağlıklı bir köprü "başlamadı" diye bildiriliyordu.
    """
    import io as _io
    from contextlib import redirect_stdout
    import gunluk
    import kurulum

    eski = os.environ.get("PROGRAMDATA")
    os.environ["PROGRAMDATA"] = tempfile.mkdtemp()
    try:
        yol = gunluk.kayit_yolu("GIRIS")
        os.makedirs(os.path.dirname(yol), exist_ok=True)
        bugun = time.strftime("%d.%m")
        with open(yol, "w", encoding="utf-8") as f:
            f.write(f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———\n"
                    f"{bugun} 09:00:01  [i] {gunluk.KAMERA_VAR_ISARETI}\n"
                    f"{bugun} 09:00:02  [i] {gunluk.SUNUCU_TAMAM_ISARETI}\n")
        on_sn_once = time.time() - 10
        os.utime(yol, (on_sn_once, on_sn_once))
        with redirect_stdout(_io.StringIO()):
            ok = kurulum.baslangic_dogrula("GIRIS", azami_sn=2, kamera_sn=1,
                                           basladi=time.time() - 12)
        assert ok is True
        with redirect_stdout(_io.StringIO()):
            ok = kurulum.baslangic_dogrula("GIRIS", azami_sn=2, kamera_sn=1)
        assert ok is False, "pencereden eski kayıt bu denemeye sayıldı"
    finally:
        if eski is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski


def test_kirpma_sunucusu_bos_baglantida_takilmaz() -> None:
    """
    Tarayıcılar sayfanın adresine yedek, BOŞ bağlantılar açar. Tek iş
    parçacıklı sunucu onlardan birini okurken takılıyor; saniyede bir gelen
    kare ve hareket istekleri o soket kapanana kadar bekliyordu.
    """
    import socket
    ks, d, sunucu, sonuc, bitti, belirtec = _kirpma_sunucusu()
    port = sunucu.server_address[1]
    bos = socket.create_connection(("127.0.0.1", port))     # hiçbir şey göndermez
    try:
        t = time.monotonic()
        kod, _ = _istek(port, "/olcum")
        assert kod == 200 and time.monotonic() - t < 3, (kod, time.monotonic() - t)
    finally:
        bos.close()
        sunucu.shutdown()
        sunucu.server_close()


# ------------------------------------------------------- görev tanımı (XML) ---

def test_gorev_xml_varsayilanlari_ezer() -> None:
    """
    `schtasks /create` bayraklarıyla kurulan görev Windows varsayılanlarını
    taşır ve ikisi köprüyü SESSİZCE durdurur (bu makinede ölçüldü):

      ExecutionTimeLimit = PT72H   → üç gün sonra "çok uzun koştu" diye sonlanır
      StopIfGoingOnBatteries = true → dizüstünde elektrik kesilince durur

    İkisinde de görev bir sonraki açılışa kadar geri gelmez. Bayraklarla
    değiştirilemedikleri için görev XML'den kurulur.
    """
    import xml.etree.ElementTree as ET
    import kurulum

    x = kurulum.gorev_xml(r"C:\Program Files\Otopark & Co\OtoparkKamera.exe",
                          r'--kopru --ayar "C:\ProgramData\Otopark\kopru-giris.json"')
    kok = ET.fromstring(x)                     # geçerli XML olmalı ('&' kaçışlı)
    ns = {"t": "http://schemas.microsoft.com/windows/2004/02/mit/task"}

    def deger(yol: str) -> str | None:
        e = kok.find(yol, ns)
        return None if e is None else e.text

    assert deger("t:Settings/t:ExecutionTimeLimit") == "PT0S"
    assert deger("t:Settings/t:DisallowStartIfOnBatteries") == "false"
    assert deger("t:Settings/t:StopIfGoingOnBatteries") == "false"
    assert deger("t:Settings/t:MultipleInstancesPolicy") == "IgnoreNew"
    # Köprü ölürse (ya da Windows onu öldürürse) kendiliğinden dönsün.
    assert deger("t:Settings/t:RestartOnFailure/t:Interval") == "PT1M"
    assert int(deger("t:Settings/t:RestartOnFailure/t:Count") or 0) >= 100
    # 1.3.0 (sahibin kararı): NORMAL öncelik (4-6). Varsayılan 7 "normalin
    # altı"; hibrit işlemcide Windows köprüyü verimlilik çekirdeklerine itiyor,
    # plaka okuyucu 5 kata kadar yavaşlıyordu (Faz 0 ölçümü).
    assert deger("t:Settings/t:Priority") == "5"
    # Açılışta, SYSTEM olarak, en yüksek yetkiyle.
    assert kok.find("t:Triggers/t:BootTrigger", ns) is not None
    assert deger("t:Principals/t:Principal/t:UserId") == "S-1-5-18"
    assert deger("t:Principals/t:Principal/t:RunLevel") == "HighestAvailable"
    # Komut ve argümanlar AYRI alanlarda; yol boşluk ve '&' taşıyabilir.
    assert deger("t:Actions/t:Exec/t:Command") == \
        r"C:\Program Files\Otopark & Co\OtoparkKamera.exe"
    assert "--kopru" in (deger("t:Actions/t:Exec/t:Arguments") or "")


def test_gorev_kur_xml_ile_kurar() -> None:
    """gorev_kur gerçekten /xml yolunu kullanmalı ve geçici dosyayı bırakmamalı."""
    import io as _io
    from contextlib import redirect_stdout
    import kurulum

    cagrilar: list[list[str]] = []
    xml_icerik: list[str] = []

    def sahte(komut):
        cagrilar.append(komut)
        if "/xml" in komut:
            yol = komut[komut.index("/xml") + 1]
            with open(yol, encoding="utf-16") as f:
                xml_icerik.append(f.read())
            xml_icerik.append(yol)
        return True, ""

    eski = (kurulum.calistir, kurulum.baslangic_dogrula)
    kurulum.calistir = sahte
    kurulum.baslangic_dogrula = lambda yon, **k: True
    try:
        with redirect_stdout(_io.StringIO()):
            ok = kurulum.gorev_kur(r"C:\ProgramData\Otopark\kopru-cikis.json", "CIKIS")
    finally:
        kurulum.calistir, kurulum.baslangic_dogrula = eski
    assert ok is True
    olustur = [c for c in cagrilar if "/create" in c]
    assert len(olustur) == 1 and "/xml" in olustur[0], cagrilar
    assert "/sc" not in olustur[0], "bayraklı kurulum geri gelmiş"
    assert "PT0S" in xml_icerik[0] and "kopru-cikis.json" in xml_icerik[0]
    assert not os.path.exists(xml_icerik[1]), "geçici görev dosyası silinmedi"


# ------------------------------------------------------ başlangıç doğrulaması ---

def _baslangic(satirlar: list[str], gecikme_sn: float = 0) -> tuple[bool, str]:
    import io as _io
    from contextlib import redirect_stdout
    import gunluk
    import kurulum

    eski = os.environ.get("PROGRAMDATA")
    os.environ["PROGRAMDATA"] = tempfile.mkdtemp()
    try:
        yol = gunluk.kayit_yolu("GIRIS")
        os.makedirs(os.path.dirname(yol), exist_ok=True)
        # Pencere kayıt yazılmadan ÖNCE açılır — sihirbazın `schtasks /run`dan
        # önce açtığı gibi. Sonra açılsaydı arada 2 sn'yi aşan bir takılma kaydı
        # bayat gösterirdi.
        basladi = time.time()
        with open(yol, "w", encoding="utf-8") as f:
            f.write("\n".join(satirlar) + "\n")
        if gecikme_sn:
            time.sleep(gecikme_sn)     # makine kayıttan sonra takıldı
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            ok = kurulum.baslangic_dogrula("GIRIS", azami_sn=2, kamera_sn=1,
                                           basladi=basladi)
        return ok, yakala.getvalue()
    finally:
        if eski is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski


def test_baslangic_duran_kopruyu_basari_saymaz() -> None:
    """
    "Köprü başladı" satırı tek başına başarı DEĞİL.

    Eskiden o satır görülünce ✓ yazılıyordu; hemen ardından duran köprü için
    de. Kurulumu yapan kişi "Kurulum tamamlandı" okuyup gidiyordu.
    """
    bugun = time.strftime("%d.%m")
    ok, cikti = _baslangic([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [!] YON must be GIRIS or CIKIS",
        f"{bugun} 09:00:01  [!] ——— köprü durdu (GIRIS) ———",
    ])
    assert ok is False, cikti
    assert "✓" not in cikti and "durdu" in cikti, cikti


def test_baslangic_kamera_acilamiyorsa_basari_saymaz() -> None:
    import gunluk
    bugun = time.strftime("%d.%m")
    ok, cikti = _baslangic([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [!] {gunluk.KAMERA_YOK_ISARETI}: rtsp://a:•••@1.2.3.4/s — 5 sn sonra",
    ])
    assert ok is False, cikti
    assert "kamera" in cikti.lower() and "✓" not in cikti, cikti


def test_baslangic_sunucu_reddediyorsa_basari_saymaz() -> None:
    import gunluk
    bugun = time.strftime("%d.%m")
    ok, cikti = _baslangic([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [i] {gunluk.KAMERA_VAR_ISARETI}",
        f"{bugun} 09:00:02  [!] {gunluk.RED_ISARETI} (401)",
    ])
    assert ok is False, cikti
    assert "✓" not in cikti, cikti


def test_baslangic_saglikli() -> None:
    # 1.2.1: sağlıklı = kamera bağlandı VE sunucu ilk kalp atışını kabul etti.
    import gunluk
    bugun = time.strftime("%d.%m")
    ok, cikti = _baslangic([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [i] {gunluk.KAMERA_VAR_ISARETI}",
        f"{bugun} 09:00:02  [i] çalışıyor — 1 kare, 0 gönderim",
        f"{bugun} 09:00:02  [i] {gunluk.SUNUCU_TAMAM_ISARETI}",
    ])
    assert ok is True and "✓" in cikti, cikti


def test_baslangic_plaka_okuyucu_calismiyorsa_basari_saymaz() -> None:
    """
    1.3.0: okuyucu yüklenemezse köprü DÜŞMEZ (araçlar personele gider) ama
    kurulum "tamamlandı" DEMEMELİ — her araç insana düşer. Sebep söylenir.
    """
    import gunluk
    bugun = time.strftime("%d.%m")
    ok, cikti = _baslangic([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:00  [!] {gunluk.OKUYUCU_BOZUK_ISARETI}: model doğrulanamadı (özet "
        "uyuşmuyor): x.onnx — araçlar personele gidecek",
        f"{bugun} 09:00:01  [i] {gunluk.KAMERA_VAR_ISARETI}",
        f"{bugun} 09:00:02  [i] {gunluk.SUNUCU_TAMAM_ISARETI}",
    ])
    assert ok is False and "✓" not in cikti, cikti
    assert "plaka okuyucu" in cikti.lower() and "model doğrulanamadı" in cikti, cikti
    ok, cikti = _baslangic([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:00  [i] {gunluk.PLAKA_HAZIR_ISARETI} (1 iş parçacığı)",
        f"{bugun} 09:00:01  [i] {gunluk.KAMERA_VAR_ISARETI}",
        f"{bugun} 09:00:02  [i] {gunluk.SUNUCU_TAMAM_ISARETI}",
    ])
    assert ok is True and "plaka okuyucu hazır" in cikti.lower(), cikti


def test_baslangic_yazim_gecikse_de_saglikli() -> None:
    """
    Kayıt yazıldıktan sonra makine bir an takılsa da (yük, antivirüs taraması)
    sağlıklı köprü sağlıklı görünmeli. `_son_baslangic` pencerenin açılışından
    2 sn'den eski kaydı bayat sayar; yardımcı pencereyi kaydı yazdıktan SONRA
    açıyordu, yani 2 sn'yi aşan bir takılma sağlıklı köprüyü "başlamadı"
    gösteriyordu. Gerçek sihirbazda pencere `schtasks /run`dan önce açılır.
    """
    import gunluk
    bugun = time.strftime("%d.%m")
    ok, cikti = _baslangic([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [i] {gunluk.KAMERA_VAR_ISARETI}",
        f"{bugun} 09:00:02  [i] {gunluk.SUNUCU_TAMAM_ISARETI}",
    ], gecikme_sn=2.5)
    assert ok is True and "✓" in cikti, cikti


def test_durum_kamera_yoksa_saglikli_degil() -> None:
    """
    Görüntü alamayan köprü kayıt yazmaya devam eder (her denemede bir satır),
    yani dosya TAZE kalır. Tazelik ölçütü onu "ÇALIŞIYOR" gösterirdi.
    """
    import gunluk
    bugun = time.strftime("%d.%m")
    bas = f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———"
    for kotu in (f"{bugun} 09:00:05  [!] {gunluk.KAMERA_YOK_ISARETI}: rtsp://x — 5 sn sonra",
                 f"{bugun} 09:00:05  [!] {gunluk.KARE_YOK_ISARETI}, yeniden bağlanılıyor"):
        ok, cikti = _durum_senaryosu([bas, kotu])
        assert ok is False, cikti
        assert "KAMERA YOK" in cikti, cikti
    # Sonradan görüntü geldiyse sağlıklı. Bir araç fotoğrafı da görüntüdür:
    # duran araç ("araç durdu") ve 1.2.5'ten beri durmadan geçen araç
    # ("araç geçti"). Bariyersiz bir kapıda kamera bütün gün yalnızca ikincisini
    # yazabilir; sayılmasaydı çalışan kamera "KAMERA YOK" görünürdü.
    for iyi in (f"{bugun} 09:01:00  [i] {gunluk.KAMERA_VAR_ISARETI}",
                f"{bugun} 09:05:00  [i] çalışıyor — 900 kare, 0 gönderim",
                f"{bugun} 09:05:00  [i] araç durdu (fark=0.40) — gönderiliyor",
                f"{bugun} 09:05:00  [i] {gunluk.ARAC_GECTI_ISARETI} "
                f"(keskinlik=812, fark=41.3, 6 aday) — gönderiliyor"):
        ok, cikti = _durum_senaryosu(
            [bas, f"{bugun} 09:00:05  [!] {gunluk.KARE_YOK_ISARETI}, yeniden", iyi])
        assert ok is True, cikti


# ------------------------------------------------------------- kırpma sayfası ---

def _kirpma_sunucusu():
    import kirpma_sunucu as ks
    d = ks._Durum()
    sunucu, sonuc, bitti, belirtec = ks.sunucu_baslat(d)
    import threading
    threading.Thread(target=sunucu.serve_forever, daemon=True).start()
    return ks, d, sunucu, sonuc, bitti, belirtec


def _istek(port: int, yol: str, govde: bytes | None = None,
           basliklar: dict | None = None) -> tuple[int, bytes]:
    import urllib.error
    import urllib.request
    r = urllib.request.Request(f"http://127.0.0.1:{port}{yol}", data=govde,
                               headers=basliklar or {},
                               method="POST" if govde is not None else "GET")
    try:
        with urllib.request.urlopen(r, timeout=5) as c:
            return c.status, c.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


def test_kirpma_sunucusu_bos_port_ve_belirtec() -> None:
    """
    Kırpma sayfası sabit 8099 portuna bağlanıyordu (doluysa sihirbaz çöküyordu)
    ve /kaydet kimden gelirse gelsin kabul ediliyordu — aynı tarayıcıda açık
    herhangi bir sayfa kırpma kutusunu sessizce değiştirebilirdi.
    """
    ks, d, sunucu, sonuc, bitti, belirtec = _kirpma_sunucusu()
    ks2, d2, sunucu2, *_ = _kirpma_sunucusu()          # ikincisi de açılabilmeli
    try:
        port = sunucu.server_address[1]
        assert port != sunucu2.server_address[1] and port != 0
        assert len(belirtec) >= 32

        # Kare yokken 503: sayfa "bekleniyor" diyebilsin.
        kod, _ = _istek(port, "/kare.jpg")
        assert kod == 503, kod
        # Sayfa belirteci taşır ve bekleme mesajını içerir.
        kod, sayfa = _istek(port, "/")
        assert kod == 200 and belirtec.encode() in sayfa
        assert "görüntü bekleniyor".encode("utf-8") in sayfa

        iyi = json.dumps({"x": 10, "y": 20, "w": 300, "h": 120}).encode()
        # Belirteçsiz ve yanlış belirteçli kayıt REDDEDİLİR, sihirbaz beklemeye devam eder.
        kod, _ = _istek(port, "/kaydet", iyi, {"Content-Type": "application/json"})
        assert kod == 403 and not bitti.is_set(), kod
        kod, _ = _istek(port, "/kaydet", iyi, {"X-Otopark-Belirtec": "x" * 43})
        assert kod == 403 and not bitti.is_set(), kod
        # Başka bir sitenin Origin'i ile gelen istek, belirteç doğru olsa da reddedilir.
        kod, _ = _istek(port, "/kaydet", iyi, {"X-Otopark-Belirtec": belirtec,
                                               "Origin": "http://kotu.example"})
        assert kod == 403 and not bitti.is_set(), kod
        # DNS rebinding: Host başlığı yerel adres değilse hiçbir şey sunulmaz.
        kod, _ = _istek(port, "/kare.jpg", None, {"Host": "kotu.example"})
        assert kod == 403, kod

        # Bozuk gövdeler 400 alır; istisna atıp cevapsız KALMAZ.
        for bozuk in (b"{", b'{"x":1}', b'{"x":-5,"y":0,"w":10,"h":10}',
                      b'{"x":"a","y":0,"w":10,"h":10}', b'{"x":0,"y":0,"w":0,"h":10}',
                      b'[1,2,3,4]', b'{"x":1.5,"y":0,"w":10,"h":10}'):
            kod, _ = _istek(port, "/kaydet", bozuk, {"X-Otopark-Belirtec": belirtec})
            assert kod == 400 and not bitti.is_set(), (bozuk, kod)

        kod, _ = _istek(port, "/kaydet", iyi, {"X-Otopark-Belirtec": belirtec})
        assert kod == 200 and bitti.is_set(), kod
        assert sonuc["kutu"] == (10, 20, 300, 120), sonuc
        # Hariç alan çizilmediyse None — eski gövde biçimi aynen çalışır.
        assert sonuc["haric"] is None, sonuc
    finally:
        sunucu.shutdown()
        sunucu2.shutdown()
        sunucu.server_close()
        sunucu2.server_close()


def test_kirpma_sunucusu_reddederken_govdeyi_okur() -> None:
    """
    Reddedilen /kaydet isteğinin gövdesi ÖNCE okunur, 403 ONDAN SONRA yazılır.

    Sunucu 403'ü gövdeyi okumadan yazıp bağlantıyı kapatıyordu. Windows,
    okunmamış veri bekleyen bir soketi kapatınca bağlantıyı SIFIRLAR (RST);
    gövde başlıklardan biraz sonra geldiyse istemci 403'ü okuyamadan
    "WinError 10053/10054" alıyordu. test_kirpma_sunucusu_bos_port_ve_belirtec
    bu yüzden ara sıra düşüyordu (1.2.1'de de: 15 tekte 2, tam koşuda 2'de 2).

    Yarışı beklemeden sınar: başlıklar gider, gövde GİTMEZ — sunucu henüz
    cevap vermemeli; gövde gidince 403 tam ve temiz gelmeli.
    """
    import socket
    ks, d, sunucu, sonuc, bitti, belirtec = _kirpma_sunucusu()
    port = sunucu.server_address[1]
    govde = json.dumps({"x": 10, "y": 20, "w": 300, "h": 120}).encode()
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    try:
        # Belirteç yok: reddedilecek bir istek.
        s.sendall((f"POST /kaydet HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n"
                   f"Content-Type: application/json\r\nContent-Length: {len(govde)}\r\n"
                   "\r\n").encode("ascii"))
        s.settimeout(0.5)
        try:
            erken = s.recv(4096)
        except socket.timeout:
            erken = None
        assert erken is None, f"sunucu gövdeyi okumadan cevap verdi: {erken[:40]!r}"
        s.settimeout(5)
        s.sendall(govde)
        cevap = b""
        while True:
            parca = s.recv(4096)          # sıfırlanan bağlantıda burada patlardı
            if not parca:
                break
            cevap += parca
    finally:
        s.close()
        sunucu.shutdown()
        sunucu.server_close()
    assert cevap.split(b"\r\n", 1)[0].split(b" ")[1:2] == [b"403"], cevap[:80]
    assert not bitti.is_set()


def test_kirpma_sunucusu_haric_alan() -> None:
    """
    /kaydet gövdesi 1.3.0'da isteğe bağlı bir "haric" dikdörtgeni taşır
    (park etmiş araçların üstü). Kutunun içine kırpılarak saklanır. Kutuyla
    hiç kesişmeyen, kutunun tamamını kaplayan ya da bozuk bir hariç alan
    TÜM isteği reddeder: köprü onu başlangıçta reddederdi, burada söylemek
    kurulum bittikten sonra başlamayan bir köprüden iyidir.
    """
    kutu = {"x": 100, "y": 100, "w": 600, "h": 400}
    # 1.3.3: sonuç her zaman dikdörtgen LİSTESİ (en çok 3); eski tek nesne de
    # kabul edilir (eski sayfa / eski kurulum programı).
    iyi = [
        ({"x": 100, "y": 100, "w": 200, "h": 150}, ((100, 100, 200, 150),)),
        # Kutunun dışına taşan kısım kırpılır.
        ({"x": 50, "y": 60, "w": 250, "h": 190}, ((100, 100, 200, 150),)),
        ({"x": 600, "y": 400, "w": 500, "h": 500}, ((600, 400, 100, 100),)),
        ([{"x": 100, "y": 100, "w": 200, "h": 150}], ((100, 100, 200, 150),)),
        ([{"x": 100, "y": 100, "w": 200, "h": 150}, {"x": 50, "y": 450, "w": 100, "h": 100}],
         ((100, 100, 200, 150), (100, 450, 50, 50))),
        ([{"x": 100, "y": 100, "w": 50, "h": 50}, {"x": 300, "y": 100, "w": 50, "h": 50},
          {"x": 500, "y": 100, "w": 50, "h": 50}],
         ((100, 100, 50, 50), (300, 100, 50, 50), (500, 100, 50, 50))),
    ]
    for haric, beklenen in iyi:
        ks, d, sunucu, sonuc, bitti, belirtec = _kirpma_sunucusu()
        try:
            govde = json.dumps({**kutu, "haric": haric}).encode()
            kod, _ = _istek(sunucu.server_address[1], "/kaydet", govde,
                            {"X-Otopark-Belirtec": belirtec})
            assert kod == 200 and bitti.is_set(), (haric, kod)
            assert sonuc["kutu"] == (100, 100, 600, 400), sonuc
            assert sonuc["haric"] == beklenen, (haric, sonuc)
        finally:
            sunucu.shutdown()
            sunucu.server_close()

    # "haric": null ya da [] = çizilmedi.
    for bos in (None, []):
        ks, d, sunucu, sonuc, bitti, belirtec = _kirpma_sunucusu()
        try:
            kod, _ = _istek(sunucu.server_address[1], "/kaydet",
                            json.dumps({**kutu, "haric": bos}).encode(),
                            {"X-Otopark-Belirtec": belirtec})
            assert kod == 200 and sonuc["haric"] is None, (bos, kod, sonuc)
        finally:
            sunucu.shutdown()
            sunucu.server_close()

    kotu = [
        {"x": 0, "y": 0, "w": 50, "h": 50},              # kutuyla kesişmiyor
        {"x": 100, "y": 0, "w": 50, "h": 100},           # yalnızca kenara değiyor
        {"x": 90, "y": 90, "w": 700, "h": 500},          # kutunun tamamını kaplıyor
        {"x": 100, "y": 100, "w": 600, "h": 400},        # tam kutu
        {"x": 100, "y": 100, "w": 0, "h": 10},
        {"x": -1, "y": 100, "w": 50, "h": 50},
        {"x": 100.5, "y": 100, "w": 50, "h": 50},
        {"x": True, "y": 100, "w": 50, "h": 50},
        {"x": 100, "y": 100, "w": 50},
        [100, 100, 50, 50],
        "100,100,50,50",
        # 1.3.3: liste
        [{"x": 100, "y": 100, "w": 50, "h": 50}] * 4,                       # 3'ten fazla
        [{"x": 100, "y": 100, "w": 50, "h": 50}, {"x": 0, "y": 0, "w": 50, "h": 50}],  # biri dışarıda
        [{"x": 100, "y": 100, "w": 50, "h": 50}, {"x": 100, "y": 100, "w": 0, "h": 5}],  # biri bozuk
        # Tek tek değil ama BİRLİKTE kutunun tamamını örtüyor.
        [{"x": 100, "y": 100, "w": 300, "h": 400}, {"x": 400, "y": 100, "w": 300, "h": 400}],
    ]
    ks, d, sunucu, sonuc, bitti, belirtec = _kirpma_sunucusu()
    try:
        port = sunucu.server_address[1]
        for haric in kotu:
            govde = json.dumps({**kutu, "haric": haric}).encode()
            kod, _ = _istek(port, "/kaydet", govde, {"X-Otopark-Belirtec": belirtec})
            assert kod == 400 and not bitti.is_set(), (haric, kod)
    finally:
        sunucu.shutdown()
        sunucu.server_close()

    # 1.4.0: sayfa artık hariç dikdörtgen değil çokgen çizer (bkz.
    # test_kirpma_sunucusu_alan_ve_kapi); eski gövde yukarıdaki gibi kabul
    # edilmeye devam eder (eski sayfa açık kalmışsa).


def _alan_kaydet(govde, kare=True):
    """1.4.0 gövdesini /kaydet'e gönderir: (kod, sonuc, bitti)."""
    import numpy as np
    ks, d, sunucu, sonuc, bitti, belirtec = _kirpma_sunucusu()
    if kare:
        d.kare = np.zeros((1000, 2000, 3), np.uint8)          # en 2000, boy 1000
    try:
        kod, _ = _istek(sunucu.server_address[1], "/kaydet", json.dumps(govde).encode(),
                        {"X-Otopark-Belirtec": belirtec})
        return kod, dict(sonuc), bitti.is_set()
    finally:
        sunucu.shutdown()
        sunucu.server_close()


def test_kirpma_sunucusu_alan_ve_kapi() -> None:
    """
    1.4.0: /kaydet {"alan": [[x, y], …] | null, "kapi": [[x, y], …] | null}.
    Köşeler 3-8, tamsayı, kenarları kesişmez (plaka.cokgen_coz — köprüyle
    aynı kural). Karenin kenarına %3'ten yakın kırpma köşesi KENARA yapışır
    (kenardan giren aracın alttan kesilen kutusu alanın içinde kalsın);
    kapı köşeleri kırpma alanının çevreleyen dikdörtgenine yapışır. Kapı
    alanı kırpmanın dışına taşabilir ama kırpmayla HİÇ kesişmiyorsa
    reddedilir (köprü onu hiçbir zaman göremezdi). Python esastır: sayfanın
    yapıştırması yalnızca görüntü.
    """
    dik = [[100, 100], [1900, 100], [1900, 900], [100, 900]]
    kod, s, bitti = _alan_kaydet({"alan": dik, "kapi": None})
    assert kod == 200 and bitti, kod
    assert s["alan"] == ((100, 100), (1900, 100), (1900, 900), (100, 900)), s
    assert s["kutu"] == (100, 100, 1800, 800) and s["haric"] is None and s["kapi"] is None, s

    # Kenara %3'ten yakın (x ≤ 60 / ≥ 1940, y ≤ 30 / ≥ 970) ya da dışına taşan köşe kenara yapışır.
    kod, s, _ = _alan_kaydet({"alan": [[40, 20], [1990, 10], [2050, 995], [30, 980]], "kapi": None})
    assert kod == 200 and s["alan"] == ((0, 0), (2000, 0), (2000, 1000), (0, 1000)), s
    assert s["kutu"] == (0, 0, 2000, 1000), s

    # Kapı köşeleri kırpmanın çevreleyen dikdörtgenine yapışır (%3: x 54, y 24 px).
    kod, s, _ = _alan_kaydet({"alan": dik, "kapi": [[110, 600], [700, 600], [700, 890], [110, 890]]})
    assert kod == 200 and s["kapi"] == ((100, 600), (700, 600), (700, 900), (100, 900)), s
    # Kırpmanın dışına taşan kapı alanı kabul edilir (araç kenardan girer).
    kod, s, _ = _alan_kaydet({"alan": dik, "kapi": [[0, 800], [600, 800], [600, 1000], [0, 1000]]})
    assert kod == 200 and s["kapi"] == ((0, 800), (600, 800), (600, 1000), (0, 1000)), s
    # Kırpma yok (tüm kare) + kapı: kapı karenin kenarına yapışır.
    kod, s, _ = _alan_kaydet({"alan": None, "kapi": [[20, 600], [700, 600], [700, 980], [20, 980]]})
    assert kod == 200 and s["kutu"] is None and s["alan"] is None, s
    assert s["kapi"] == ((0, 600), (700, 600), (700, 1000), (0, 1000)), s
    kod, s, _ = _alan_kaydet({"alan": None, "kapi": None})
    assert kod == 200 and s["kutu"] is None and s["alan"] is None and s["kapi"] is None, s

    kotu = [
        {"alan": [[i * 100 + 100, (i % 2) * 300 + 100] for i in range(9)], "kapi": None},   # 9 köşe
        {"alan": [[100, 100], [900, 100], [100, 900], [900, 900]], "kapi": None},          # papyon
        {"alan": [[100, 100], [900.5, 100], [500, 900]], "kapi": None},                    # kesir
        {"alan": [[100, 100], [True, 100], [500, 900]], "kapi": None},                     # bool
        {"alan": [[100, 100], [900, -5], [500, 900]], "kapi": None},                       # eksi
        {"alan": [[100, 100], [900, 100]], "kapi": None},                                  # 2 köşe
        {"alan": "100,100;900,100;500,900", "kapi": None},                                 # metin
        {"alan": [[10, 10], [20, 15], [1000, 10], [1000, 900]], "kapi": None},   # yapışınca aynı köşe
        # Kapı kırpmayla hiç kesişmiyor (kırpma üst yarı, kapı alt kenar).
        {"alan": [[100, 100], [1900, 100], [1900, 500], [100, 500]],
         "kapi": [[100, 800], [600, 800], [600, 990], [100, 990]]},
        {"alan": dik, "kapi": [[100, 600], [700, 600]]},                                   # kapı 2 köşe
    ]
    for govde in kotu:
        kod, s, bitti = _alan_kaydet(govde)
        assert kod == 400 and not bitti, (govde, kod)
    # Kare hiç gelmediyse (sayfa çizemezdi) çokgen kaydedilemez.
    kod, s, bitti = _alan_kaydet({"alan": dik, "kapi": None}, kare=False)
    assert kod == 400 and not bitti, kod

    # Sayfa iki çizimi de sunar: kırpma alanı ve kapı alanı, köşe köşe.
    ks, d, sunucu, sonuc, bitti, belirtec = _kirpma_sunucusu()
    try:
        kod, sayfa = _istek(sunucu.server_address[1], "/")
        metin = sayfa.decode("utf-8")
        for parca in ("Kırpma alanı", "Kapı alanı", "Son köşeyi sil", "COKGEN_EN_COK=8",
                      "YAPIS=0.03"):
            assert parca in metin, parca
    finally:
        sunucu.shutdown()
        sunucu.server_close()


# 1.4.3 (sahibin isteği 19.11): kırpma sayfasında saha önerisi ve kayıtlı
# alanlar hazır yüklenir; köşeler sürüklenir / araya eklenir / silinir.
# Saha kanıtı karenin oranı olarak (19.11 16:53 ekran görüntüsünden):
_PLAKA_1453 = (0.251, 0.5457, 0.3179, 0.5954)          # 14:53 kesik sayılan plaka
_BUGUNKU_ALAN = [(0.476, 0.3011), (0.6479, 0.3011), (1.0, 0.8401), (1.0, 1.0),
                 (0, 1.0), (0, 0.8185)]                # kart fotoğraflarından tahmini
_KAYBOLAN_ARACLAR = {"19:44": (0.7574, 0.8535), "19:57": (0.765, 0.7984)}   # alt orta nokta
# Sahibin 21.11 çizgisi (20.11 19:50 karesi): mavinin sağ üst kenarı drenaj
# kanalı boyunca, (0.659, 0.314) → (0.745, 0.463). Sağındaki park şeridi dışarıda,
# solundaki şerit içeride.
_KANAL_SAGI_DISARI = {"üst": (0.68, 0.33), "kanal sağı": (0.76, 0.44)}
_KANAL_SOLU_ICERI = {"üst": (0.63, 0.33), "orta": (0.70, 0.44)}
# 1.4.6 (sahibin kararı 26.11, 25.11 analizi, 22.11 22:51 → 24.11 18:09, bugünkü
# zum, tam kare 2688 × 1520): sol sıraya park eden araçların (siyah CLS67
# 23.11, mavi Tesla 24.11) kutusu, önünden araç geçince ≈1190 px'e kadar
# kayıyordu — eski sarının içine, park eden araç giriyor / çıkıyor görünüyordu.
# Sokaktan her gerçek giriş ≥ 1370 px'te başlar.
_ESKI_KAPI = [(0.0, 0.6169), (0.746, 0.7379), (0.7027, 1.0), (0.0, 1.0)]   # 1.4.3–1.4.5
_SOL_PARK_KAYMASI = {"sol kenar": (60, 1190), "CLS67 yeri": (300, 1021),
                     "orta": (400, 1150), "Tesla yeri": (600, 1100)}
_SOKAK_GIRISI = {"sol": (100, 1400), "orta": (600, 1400), "sağ": (1500, 1450)}
# 1.4.6 zum (26.11, sahibin onayıyla 1.10× hedefi): iki anlık görüntüden
# (20:15 → 20:39) ölçüldü — 1.0926×, kayma (−123.24, −77.34) px, yaklaşma
# noktası ≈ (1328, 840). Yukarıdaki kanıtlar ESKİ zumdadır; sahne kareyle
# birlikte büyür, öneri aynı dönüşümle taşınmış kanıta göre sınanır.
_ZUM, _ZUM_DX, _ZUM_DY = 1.0926, -123.24 / 2688, -77.34 / 1520
# 1.4.8 zum (02.12, sahibin kararı "açıklık ve güvenlik için geri"): 09:46 →
# 09:48 anlık görüntülerinden ölçüldü — 0.9833×, kayma (+24.46, +14.00) px
# (2744 / 3305 eşleşme, dönme 0.005°). İlk orijinal zuma göre ≈ 1.074×; sahibi
# 1.05× yerine bunda kaldı (bir tık daha 1.03–1.06 arası rastgele düşerdi).
_ZUM2, _ZUM2_DX, _ZUM2_DY = 0.98332, 24.459 / 2688, 14.002 / 1520
# 1.4.6–1.4.7'nin önerisi (1.0926× zumda) — 1.4.8 önerisi bundan taşındı.
_ONERI_146 = {
    "alan": [(0.4534, 0.2781), (0.6655, 0.278), (0.7684, 0.4548), (1.0, 0.5575),
             (1.0, 1.0), (0.0, 1.0), (0.0, 0.7115), (0.1977, 0.5205)],
    "kapi": [(0.0, 0.8398), (0.2388, 0.7612), (0.7693, 0.7552), (0.729, 1.0), (0.0, 1.0)],
}


def _zumla2(fx: float, fy: float) -> tuple[float, float]:
    """1.4.6 zumundaki kare oranı → 1.4.8 zumundaki kare oranı."""
    return (_ZUM2 * fx + _ZUM2_DX, _ZUM2 * fy + _ZUM2_DY)


def _zumla(fx: float, fy: float) -> tuple[float, float]:
    """Eski (19.11) zumdaki kare oranı → bugünkü (1.4.8) zumdaki kare oranı."""
    return _zumla2(_ZUM * fx + _ZUM_DX, _ZUM * fy + _ZUM_DY)


def test_saha_onerisi_148_zumuna_tasindi() -> None:
    """
    02.12 zum geri: içteki köşe dönüşümle taşınır; kare kenarındaki köşe kenarda
    kalır (uzaklaşınca içeri kaçmaz — kenarda boş şerit kalmasın), kenar
    boyunca komşusundan gelen çizginin kenarı kestiği yere oturur.
    """
    import kirpma_sunucu as ks
    for ad, eski in _ONERI_146.items():
        yeni = ks.SAHA_ONERISI[ad]
        assert len(yeni) == len(eski), (ad, yeni)
        for i, (e, y) in enumerate(zip(eski, yeni)):
            kenarda = [j for j in (0, 1) if e[j] in (0.0, 1.0)]
            for j in kenarda:
                assert y[j] == e[j], f"{ad} {i + 1}. köşe kenardan ayrıldı: {y}"
            if not kenarda:
                b = _zumla2(*e)
                assert abs(y[0] - b[0]) <= 0.0006 and abs(y[1] - b[1]) <= 0.0006, \
                    f"{ad} {i + 1}. köşe {y} ≠ taşınmış {b}"
            elif len(kenarda) == 1:
                # Kenar köşesi: taşınmış komşudan taşınmış kendisine giden çizgide.
                k = next(c for c in (eski[i - 1], eski[(i + 1) % len(eski)])
                         if c[0] not in (0.0, 1.0) and c[1] not in (0.0, 1.0))
                (ax, ay), (bx, by) = _zumla2(*k), _zumla2(*e)
                capraz = (bx - ax) * (y[1] - ay) - (by - ay) * (y[0] - ax)
                assert abs(capraz) <= 0.0006, f"{ad} {i + 1}. köşe çizginin dışında: {y}"


def _onerili_kayit(en=2560, boy=1440):
    """SAHA_ONERISI'ni bu kareye ölçekleyip /kaydet'ten geçirir: (kod, sonuc)."""
    import numpy as np
    ks, d, sunucu, sonuc, bitti, belirtec = _kirpma_sunucusu()
    d.kare = np.zeros((boy, en, 3), np.uint8)
    try:
        govde = {m: ks.oneri_pikselleri(m, en, boy) for m in ("alan", "kapi")}
        kod, _ = _istek(sunucu.server_address[1], "/kaydet", json.dumps(govde).encode(),
                        {"X-Otopark-Belirtec": belirtec})
        return kod, dict(sonuc)
    finally:
        sunucu.shutdown()
        sunucu.server_close()


def _kirpikta_tam_mi(alan, kutu_oran, en=2560, boy=1440) -> bool:
    """Plaka kutusu (karenin oranı) bu kırpma alanında kesik sayılmaz mı?"""
    import plaka
    x0, y0, w, h = plaka.cokgen_kutusu(alan)
    m = plaka.AlanMaskesi.cokgenden([(x - x0, y - y0) for x, y in alan], w, h)
    k = plaka.Kutu(kutu_oran[0] * en - x0, kutu_oran[1] * boy - y0,
                   kutu_oran[2] * en - x0, kutu_oran[3] * boy - y0, 0.9)
    return plaka.tam_mi(k, w, h, m)


def _icinde(cokgen, nokta) -> bool:
    import cv2
    import numpy as np
    return cv2.pointPolygonTest(np.array(cokgen, np.float32), tuple(map(float, nokta)), False) > 0


def test_saha_onerisi_gecerli_ve_sahadaki_hatalari_onler() -> None:
    import kirpma_sunucu as ks
    assert len(ks.SAHA_ONERISI["alan"]) == 8 and len(ks.SAHA_ONERISI["kapi"]) == 5, ks.SAHA_ONERISI
    for en, boy in ((2560, 1440), (1920, 1080), (1280, 720)):
        kod, s = _onerili_kayit(en, boy)
        assert kod == 200 and s["alan"] is not None and s["kapi"] is not None, (en, boy, kod)
    kod, s = _onerili_kayit()
    alan, kapi = s["alan"], s["kapi"]
    # 14:53: bugünkü alanda plaka kenara değiyordu (kesik); önerilen alanda payıyla içeride.
    bugun = [(round(x * 2560), round(y * 1440)) for x, y in _BUGUNKU_ALAN]
    assert not _kirpikta_tam_mi(bugun, _PLAKA_1453), "saha kanıtı: bugün kesikti"
    # Kanıtın kendi tutarlılığı eski zumda; öneri yeni zumda, taşınmış kanıtla.
    plaka_z = _zumla(*_PLAKA_1453[:2]) + _zumla(*_PLAKA_1453[2:])
    assert _kirpikta_tam_mi(alan, plaka_z), "öneri 14:53 plakasını yine kesiyor"
    # 18.11 19:44 / 19:57: kanalın sağında kaybolan araçlar — öneride kapı alanının
    # DIŞINDA ama kırpmanın içinde (yönü bilinir).
    for ad, (fx, fy) in _KAYBOLAN_ARACLAR.items():
        fx, fy = _zumla(fx, fy)
        p = (fx * 2560, fy * 1440)
        assert _icinde(alan, p) and not _icinde(kapi, p), ad
    # 21.11: sağ üst kenar sahibin çizdiği kanal çizgisinde.
    for ad, n in _KANAL_SAGI_DISARI.items():
        fx, fy = _zumla(*n)
        assert not _icinde(alan, (fx * 2560, fy * 1440)), f"kanalın sağı içeride: {ad}"
    for ad, n in _KANAL_SOLU_ICERI.items():
        fx, fy = _zumla(*n)
        assert _icinde(alan, (fx * 2560, fy * 1440)), f"şerit dışarıda: {ad}"
    # Mavinin 2. ve 3. köşesi zumlanmış kanal çizgisinin ÜSTÜNDE (≤ 10 px).
    # Eski zumun önerisi burada ≈ 50 px kayar: zum önerisi yeni kareye ait.
    import math
    (ax, ay), (bx, by) = _zumla(0.659, 0.314), _zumla(0.745, 0.463)
    ax, bx, ay, by = ax * 2560, bx * 2560, ay * 1440, by * 1440
    for i in (1, 2):
        px, py = alan[i]
        uzak = abs((bx - ax) * (py - ay) - (by - ay) * (px - ax)) / math.hypot(bx - ax, by - ay)
        assert uzak <= 10, f"mavinin {i + 1}. köşesi kanal çizgisinden {uzak:.0f} px uzak"
    # Kapı alanı alt kenara oturur (araç sokaktan alttan girer, kanalın solundan).
    assert sum(1 for _x, y in kapi if y == 1440) == 2, kapi
    assert max(x for x, _y in kapi) < 0.8 * 2560, kapi
    # 1.4.6: sol sıradaki park aracının kayan kutusu sarının DIŞINDA (eskisinde
    # içerideydi — saha kanıtı), sokaktan giriş yine sarının İÇİNDE.
    eski = [(round(x * 2560), round(y * 1440)) for x, y in _ESKI_KAPI]
    for ad, (px, py) in _SOL_PARK_KAYMASI.items():
        assert _icinde(eski, (px / 2688 * 2560, py / 1520 * 1440)), \
            f"saha kanıtı: eski sarıda değil: {ad}"
        fx, fy = _zumla(px / 2688, py / 1520)
        p = (fx * 2560, fy * 1440)
        assert not _icinde(kapi, p), f"park aracı sarıda: {ad}"
        if fx <= 0:
            continue   # zumla karenin dışına çıktı ("sol kenar": x ≈ −58 px)
        assert _icinde(alan, p), f"park aracı kırpmanın dışında: {ad}"
    for ad, (px, py) in _SOKAK_GIRISI.items():
        fx, fy = _zumla(px / 2688, py / 1520)
        if fx <= 0:
            continue   # zumla karenin dışına çıktı ("sol": x ≈ −14 px)
        assert _icinde(kapi, (fx * 2560, fy * 1440)), f"giriş sarının dışında: {ad}"


def test_kayitli_alanlar_cozulur() -> None:
    import kirpma_sunucu as ks
    assert ks.mevcut_coz("0,0;100,0;100,100", "0,50;100,50;100,100") == {
        "alan": [[0, 0], [100, 0], [100, 100]], "kapi": [[0, 50], [100, 50], [100, 100]]}
    # Bozuk ya da boş metin sayfaya gitmez, çökmez.
    assert ks.mevcut_coz("x,y;1", "") == {"alan": None, "kapi": None}
    assert ks.mevcut_coz(None, "0,0;10,0") == {"alan": None, "kapi": None}
    assert ks.mevcut_coz("", "0,50;100,50;100,100")["kapi"] == [[0, 50], [100, 50], [100, 100]]


def test_kirpma_sayfasi_oneri_kayitli_ve_duzenleme() -> None:
    import kirpma_sunucu as ks
    d = ks._Durum()
    sunucu, *_ = ks.sunucu_baslat(d, mevcut=ks.mevcut_coz("10,20;300,20;300,200", ""))
    import threading
    threading.Thread(target=sunucu.serve_forever, daemon=True).start()
    try:
        kod, sayfa = _istek(sunucu.server_address[1], "/")
        metin = sayfa.decode("utf-8")
    finally:
        sunucu.shutdown()
        sunucu.server_close()
    assert kod == 200
    for parca in ("Öneriyi yükle", "Kayıtlı alanları yükle", "sürükleyin", "sağ tıklayın",
                  json.dumps(ks.SAHA_ONERISI), '"alan": [[10, 20], [300, 20], [300, 200]]'):
        assert parca in metin, parca
    assert "__ONERI__" not in metin and "__MEVCUT__" not in metin
    # Kayıtlı alan yoksa sayfa yine açılır (null).
    sunucu, *_ = ks.sunucu_baslat(ks._Durum())
    threading.Thread(target=sunucu.serve_forever, daemon=True).start()
    try:
        _, sayfa = _istek(sunucu.server_address[1], "/")
    finally:
        sunucu.shutdown()
        sunucu.server_close()
    assert "const KAYITLI=null" in sayfa.decode("utf-8")


def test_kirpma_ve_esikler_kayitli_alanlari_iletir() -> None:
    import io as _io
    from contextlib import redirect_stdout
    import kirpma_sunucu
    import kurulum
    gelen = {}
    eski = (kirpma_sunucu.kirpma_sec, kirpma_sunucu.esik_oner)
    kirpma_sunucu.kirpma_sec = lambda rtsp, mevcut=None: (gelen.__setitem__("m", mevcut), None, [])
    kirpma_sunucu.esik_oner = lambda olcum: (2.0, 6.0)
    try:
        with redirect_stdout(_io.StringIO()):
            kurulum.kirpma_ve_esikler("rtsp://x/1", mevcut=("1,1;9,1;9,9", "1,5;9,5;9,9"))
    finally:
        kirpma_sunucu.kirpma_sec, kirpma_sunucu.esik_oner = eski
    assert gelen["m"] == ("1,1;9,1;9,9", "1,5;9,5;9,9"), gelen
    assert kurulum.kayitli_alanlar({"KIRPMA_ALAN": "a", "KAPI_ALANI": "b", "X": 1}) == ("a", "b")
    assert kurulum.kayitli_alanlar({}) == ("", "")


def test_kirpma_alani_esikleri_alanin_icinde_olcer() -> None:
    """Kaydedilen alanın DIŞINDAKİ hareket eşik ölçümüne girmez (köprü orayı griye boyar)."""
    import numpy as np
    import kirpma_sunucu
    d = kirpma_sunucu._Durum()
    alan = ((0, 0), (400, 0), (400, 150), (0, 150))           # üst yarı
    d.kutu, d.alan = (0, 0, 400, 300), alan
    for i in range(6):
        kare = np.zeros((300, 400, 3), np.uint8)
        kare[200:300, :] = 255 if i % 2 else 0                 # yalnızca alt yarı yanıp söner
        d.olcum_ekle(kare)
    assert d.kirpik_hareketler and max(d.kirpik_hareketler) == 0.0, d.kirpik_hareketler


def test_kirpma_tum_kare_secimi() -> None:
    ks, d, sunucu, sonuc, bitti, belirtec = _kirpma_sunucusu()
    try:
        kod, _ = _istek(sunucu.server_address[1], "/kaydet", b"null",
                        {"X-Otopark-Belirtec": belirtec})
        assert kod == 200 and bitti.is_set() and sonuc["kutu"] is None
    finally:
        sunucu.shutdown()
        sunucu.server_close()


def test_esikler_kirpma_uzerinde_olculur() -> None:
    """
    Köprü hareketi KIRPILMIŞ görüntüde ölçer. Sihirbaz tüm karede ölçüyordu:
    kutunun dışındaki hareket eşiklere giriyor, içindeki hareket ise bütün
    kareye yayılıp küçülüyordu — yani eşikler başka bir sinyalden çıkıyordu.
    """
    import types
    import numpy as np
    import kirpma_sunucu as ks

    # Ölçüm kopru'nun yardımcılarını kullanıyor ve kopru `requests` ister;
    # testin konusu o değil, kurulu olmayabilir.
    if "kopru" not in sys.modules:
        try:
            import requests  # noqa: F401
        except ImportError:
            sahte = types.ModuleType("requests")
            sahte.RequestException = Exception
            sahte.post = lambda *a, **k: None
            sys.modules["requests"] = sahte
            try:
                import kopru  # noqa: F401
            finally:
                sys.modules.pop("requests", None)

    kutu = (100, 100, 200, 100)

    def kare(ic: int, dis: int):
        f = np.full((480, 640, 3), dis, np.uint8)
        f[100:200, 100:300] = ic
        return f

    # Hareket yalnızca kutunun DIŞINDA: kırpma serisi sıfır kalmalı.
    d = ks._Durum()
    d.kutu = kutu
    for dis in (10, 200, 10, 200):
        d.olcum_ekle(kare(50, dis))
    assert max(d.kirpik_hareketler) == 0.0, d.kirpik_hareketler
    assert max(d.hareketler) > 50, d.hareketler

    # Hareket yalnızca kutunun İÇİNDE: kırpmada tam şiddetiyle, tüm karede seyrelmiş.
    d = ks._Durum()
    d.kutu = kutu
    for ic in (10, 200, 10, 200):
        d.olcum_ekle(kare(ic, 50))
    assert max(d.kirpik_hareketler) > 150, d.kirpik_hareketler
    assert max(d.hareketler) < max(d.kirpik_hareketler) / 4, d.hareketler

    # Hareket yalnızca HARİÇ ALANDA (kutunun içinde ama park etmiş araçların
    # üstü): köprü orayı griye boyar, eşik ölçümü de görmemeli.
    def kare_haric(h: int):
        f = np.full((480, 640, 3), 50, np.uint8)
        f[100:150, 100:180] = h
        return f

    d = ks._Durum()
    d.kutu = kutu
    d.haric = (100, 100, 80, 50)
    for h in (10, 200, 10, 200):
        d.olcum_ekle(kare_haric(h))
    assert max(d.kirpik_hareketler) == 0.0, d.kirpik_hareketler
    # Aynı hareket hariç alan YOKKEN kırpmada görünür (sınamanın kendisi sağlam).
    d = ks._Durum()
    d.kutu = kutu
    for h in (10, 200, 10, 200):
        d.olcum_ekle(kare_haric(h))
    assert max(d.kirpik_hareketler) > 20, d.kirpik_hareketler

    # Kutu yokken ("tüm kare") kırpma serisi tutulmaz; tüm kare zaten doğru sinyal.
    d = ks._Durum()
    for ic in (10, 200):
        d.olcum_ekle(kare(ic, 50))
    assert d.kirpik_hareketler == [] and len(d.hareketler) == 2

    assert ks.esik_secimi(kutu, [1.0] * 9, [2.0] * 80) == [2.0] * 80
    assert ks.esik_secimi(None, [1.0] * 9, []) == [1.0] * 9


# ----------------------------------------------------------------- port sorusu ---

def test_rtsp_portu_dogrulanir() -> None:
    """`int()` ham girdiye uygulanıyordu: tek yanlış tuş sihirbazı çökertiyordu."""
    import builtins
    import io as _io
    from contextlib import redirect_stdout
    import kurulum

    def sor(cevaplar: list[str]) -> int:
        sira = list(cevaplar)
        eski = builtins.input
        builtins.input = lambda *a: sira.pop(0)
        try:
            with redirect_stdout(_io.StringIO()):
                p = kurulum.port_sor()
        finally:
            builtins.input = eski
        assert sira == [], sira
        return p

    assert sor([""]) == 554
    assert sor(["8554"]) == 8554
    assert sor(["abc", "70000", "0", "-1", "554x", " 10554 "]) == 10554


# ---------------------------------------------------------------- kamera arama ---

def test_rtsp_denemesi_zaman_asimi_tasir() -> None:
    """
    Ölçüldü (opencv-python-headless 4.13.0.92): `stimeout` seçeneği denemeyi
    KISALTMIYOR — cevap vermeyen bir adreste her şablon 30 sn bekliyordu, on
    şablon beş dakika. Sınır OpenCV'nin kendi açma zaman aşımıyla konur.
    """
    import kesif

    yakalanan = {}

    class Sahte:
        def __init__(self, *a, **k):
            yakalanan["a"] = a

        def isOpened(self):
            return False

        def release(self):
            pass

    eski = kesif.cv2.VideoCapture
    kesif.cv2.VideoCapture = Sahte
    try:
        ok, _ = kesif._kare_alinabiliyor_mu("rtsp://1.2.3.4/x")
    finally:
        kesif.cv2.VideoCapture = eski
    assert ok is False
    a = yakalanan["a"]
    assert len(a) == 3, "zaman aşımı parametreleri verilmemiş"
    p = list(a[2])
    cv2 = kesif.cv2
    assert cv2.CAP_PROP_OPEN_TIMEOUT_MSEC in p and cv2.CAP_PROP_READ_TIMEOUT_MSEC in p
    acma = p[p.index(cv2.CAP_PROP_OPEN_TIMEOUT_MSEC) + 1]
    assert 2000 <= acma <= 10000, acma
    assert "stimeout" not in kesif._PROBE_SECENEK


def test_port_acik() -> None:
    """Ulaşılamayan kamera on şablon denenmeden, tek soruda anlaşılmalı."""
    import socket
    import kesif

    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    s.listen(1)
    port = s.getsockname()[1]
    try:
        assert kesif.port_acik("127.0.0.1", port, 2.0) is True
    finally:
        s.close()
    assert kesif.port_acik("127.0.0.1", port, 2.0) is False
    assert kesif.port_acik("gecersiz..ad", 554, 1.0) is False


# --------------------------------------------------------------------- kaldırma ---

def _kaldir(sonuclar: dict, ayar: dict | None = None, ad: str = "kopru-cikis.json"):
    """sonuclar: {'/query': bool, '/delete': bool}. (başarı, çıktı, ayar duruyor mu, çağrılar)"""
    import io as _io
    from contextlib import redirect_stdout
    import kaldir

    klasor = tempfile.mkdtemp()
    yol = os.path.join(klasor, ad)
    with open(yol, "w", encoding="utf-8") as f:
        if ayar is None:
            f.write("{bozuk")
        else:
            json.dump(ayar, f)
    cagrilar: list[list[str]] = []

    def sahte(komut):
        cagrilar.append(komut)
        for anahtar, deger in sonuclar.items():
            if anahtar in komut:
                return deger
        return True

    eski = (kaldir.calistir, kaldir.WINDOWS, os.environ.get("PROGRAMDATA"))
    kaldir.calistir, kaldir.WINDOWS = sahte, True
    os.environ["PROGRAMDATA"] = klasor
    try:
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            ok = kaldir.serit_kaldir(yol)
        return ok, yakala.getvalue(), os.path.isfile(yol), cagrilar
    finally:
        kaldir.calistir, kaldir.WINDOWS = eski[:2]
        if eski[2] is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski[2]


def test_kaldir_basarisizligi_gizlemez() -> None:
    """
    Görev SİLİNEMEDİYSE "zaten yoktu" denmemeli ve ayar silinmemeli.

    Eskiden her başarısızlık "zaten yoktu" diye yazılıyor, ayar da siliniyordu:
    görev her açılışta ayarsız başlayıp çıkıyor, uygulamadaki kamera da
    "haber yok" uyarısı üretmeye başlıyordu.
    """
    ayar = {"YON": "CIKIS", "KAMERA_SECRET": "x" * 32}
    ok, cikti, duruyor, _ = _kaldir({"/query": True, "/delete": False}, ayar)
    assert ok is False and duruyor, cikti
    assert "KALDIRILAMADI" in cikti and "zaten yoktu" not in cikti, cikti

    ok, cikti, duruyor, _ = _kaldir({"/query": True, "/delete": True}, ayar)
    assert ok is True and not duruyor and "kaldırıldı" in cikti, cikti

    ok, cikti, duruyor, cagrilar = _kaldir({"/query": False}, ayar)
    assert ok is True and not duruyor and "zaten yoktu" in cikti, cikti
    assert not any("/delete" in c for c in cagrilar), cagrilar


def test_kaldir_seridi_dosya_adindan_bulur() -> None:
    """Ayar bozuksa ya da YON taşımıyorsa görev adı dosya adından çıkarılır."""
    for ayar in (None, {"KAMERA_SECRET": "x"}, {"YON": "sağ"}):
        _, _, _, cagrilar = _kaldir({"/query": True, "/delete": True}, ayar)
        adlar = [c[c.index("/tn") + 1] for c in cagrilar if "/tn" in c]
        assert adlar and all(a == "Otopark Kamera Koprusu (CIKIS)" for a in adlar), adlar


# ------------------------------------------------------------ tek kapı (037) ---
#
# ORTAK üçüncü bir şerittir: giriş ve çıkış aynı kapıdan. Kurulumun şeridi
# tanıdığı ALTI yer var ve biri unutulursa sonuç sessizdir — o yüzden her biri
# kendi testini taşıyor.

def test_tek_kapi_eski_bicim_kodda_korunur() -> None:
    """Elle hazırlanmış kodda YON=ORTAK boşaltılıp yeniden SORULMAMALI."""
    import kurulum
    v = kurulum.kodu_coz(_kod_metni(
        {"WEBHOOK_URL": "https://p/functions/v1/kamera-webhook",
         "KAMERA_SECRET": "s" * 32, "YON": "ortak"}))
    assert v is not None and v["YON"] == "ORTAK", v


def test_tek_kapi_serit_sorusunda_secilebilir() -> None:
    """Şerit sorusu ORTAK'ı kabul etmeli ve soruda adını söylemeli."""
    import builtins
    import io as _io
    from contextlib import redirect_stdout
    import kurulum

    sorulan: list[str] = []
    eski = builtins.input
    sira = ["ortak"]

    def cevapla(*a):
        sorulan.append(" ".join(str(x) for x in a))
        return sira.pop(0)

    builtins.input = cevapla
    try:
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            yon = kurulum.serit_sor()
    finally:
        builtins.input = eski
    assert yon == "ORTAK", yon
    assert "ORTAK" in (" ".join(sorulan) + yakala.getvalue()), sorulan


def test_tek_kapi_eslestirmede_tasinir() -> None:
    """
    Sunucu ORTAK dediyse ayara ORTAK yazılır. Eskiden "şerit anlaşılmadı" diye
    duruyordu — yani tek kapılı bir otoparkta kurulum HİÇ bitmezdi.
    """
    import kurulum
    _sahte_requests(200, {
        "webhook_url": "https://p.supabase.co/functions/v1/kamera-webhook",
        "gizli": "a" * 64, "yon": "ORTAK",
        "cihaz": "11111111-2222-3333-4444-555555555555", "ad": "Tek kapı"})
    try:
        v = kurulum.eslestir("https://p.supabase.co/functions/v1/kamera-webhook",
                             "7K2M9-4QX3F")
    finally:
        sys.modules.pop("requests", None)
    assert v is not None and v["YON"] == "ORTAK", v


def test_tek_kapi_kayitli_kimligi_taninir() -> None:
    """Yarıda kalan tek kapı kurulumunun diskteki kimliği teklif edilmeli."""
    ayar = {**_KAYITLI, "YON": "ORTAK"}
    v, cikti = _mevcut_kimlik(400, ["e"], ayar)
    assert v == ayar, (v, cikti)
    assert "ORTAK" in cikti, cikti


def test_tek_kapi_kaldirirken_dogru_gorev() -> None:
    """
    Görev adı şeride bağlı. ORTAK tanınmasaydı şerit DOSYA ADINDAN okunur,
    var olmayan bir görev "silinir" ve gerçek görev her açılışta ayarsız
    başlamak üzere yerinde kalırdı.
    """
    _, _, _, cagrilar = _kaldir({"/query": True, "/delete": True},
                                {"YON": "ORTAK", "KAMERA_SECRET": "x" * 32})
    adlar = [c[c.index("/tn") + 1] for c in cagrilar if "/tn" in c]
    assert adlar and all(a == "Otopark Kamera Koprusu (ORTAK)" for a in adlar), adlar


def test_tek_kapi_seritler_tek_yerde() -> None:
    """
    Şerit listesi TEK yerde durur (gunluk.SERITLER). Altı ayrı demet,
    dördüncü bir şerit eklendiği gün beşinin güncellenip birinin unutulması
    demektir — bu testin yakaladığı hata tam olarak öyle başladı.
    """
    import re
    import gunluk
    assert gunluk.SERITLER == ("GIRIS", "CIKIS", "ORTAK"), gunluk.SERITLER
    burasi = os.path.dirname(os.path.abspath(__file__))
    for ad in ("kurulum.py", "kaldir.py", "kopru.py", "durum.py", "giris.py"):
        with open(os.path.join(burasi, ad), encoding="utf-8") as f:
            metin = f.read()
        elle = re.findall(r'\(\s*"GIRIS"\s*,\s*"CIKIS"\s*(?:,\s*"ORTAK"\s*)?\)', metin)
        assert not elle, f"{ad}: şerit listesi elle yazılmış: {elle}"


# 1.2.3: her araçla birlikte plakanın SIKIŞTIRILMIŞ bir kopyası gider
# (`foto_kanit_base64`); sunucu onu bilete/istisnaya fotoğraf olarak bağlar (042).
# 1.3.0'dan beri giden TEK fotoğraf budur — plaka bu bilgisayarda okunur.
_KANIT_HAZIRLIK = r"""
import base64 as _b64
import cv2, numpy as np
def coz(s):
    b = _b64.b64decode(s, validate=True)
    assert b[:3] == b'\xff\xd8\xff', b[:3]
    assert len(b) <= 102_400, len(b)
    img = cv2.imdecode(np.frombuffer(b, np.uint8), cv2.IMREAD_COLOR)
    assert img is not None
    return img
"""


def _kanit_kos(govde: str) -> str:
    kod, cikti = _kopru_calistir(_KANIT_HAZIRLIK + govde + "\nprint('TAMAM')\n")
    assert kod == 0 and "TAMAM" in cikti, cikti
    return cikti


def test_kanit_fotografi_sinirda() -> None:
    """
    Kanıt kopyası her zaman sunucunun kabul ettiği şeydir: geçerli JPEG,
    en fazla 100 KB, uzun kenarı en fazla 1280, en-boy oranı korunur. Gürültü
    gibi sıkışmayan bir görüntü de kalite/boyut düşürülerek sığdırılır. Aynı
    kırpık okuma kopyasını da beslediği için girdi DEĞİŞTİRİLMEZ.
    """
    _kanit_kos(r"""
rng = np.random.default_rng(7)
kirpik = rng.integers(0, 255, (220, 600, 3), dtype=np.uint8)
kirpik[60:160, 100:500] = 235
once = kirpik.copy()
img = coz(kopru.kanit_base64(kirpik))
assert img.shape[:2] == (220, 600), img.shape
assert np.array_equal(kirpik, once), 'girdi değişti'

buyuk = np.full((1520, 2688, 3), 90, np.uint8)
img = coz(kopru.kanit_base64(buyuk))
assert max(img.shape[:2]) == 1280, img.shape
assert abs(img.shape[1] / img.shape[0] - 2688 / 1520) < 0.01, img.shape

gurultu = rng.integers(0, 255, (900, 1568, 3), dtype=np.uint8)
ilk = cv2.imencode('.jpg', kopru.olcekle(gurultu), [int(cv2.IMWRITE_JPEG_QUALITY), 80])[1]
assert len(ilk) > 102_400, 'gürültü sınırı aşmıyor — test kademeyi sınamıyor'
coz(kopru.kanit_base64(gurultu))
assert kopru.KANIT_EN_COK_BAYT == 102_400
""")


def test_kanit_fotografi_sigmazsa_yok() -> None:
    """
    Sığmayan ya da kodlanamayan fotoğraf None'dır, ASLA istisna değil:
    fotoğraf yüzünden araç kaybedilmez, yalnızca fotoğrafsız gider.
    """
    _kanit_kos(r"""
img = np.full((220, 600, 3), 120, np.uint8)
kopru.KANIT_EN_COK_BAYT = 50
assert kopru.kanit_base64(img) is None
kopru.KANIT_EN_COK_BAYT = 102_400
gercek = kopru.cv2.imencode
kopru.cv2.imencode = lambda *a, **k: (False, None)
assert kopru.kanit_base64(img) is None
def patla(*a, **k): raise RuntimeError('kodlayıcı yok')
kopru.cv2.imencode = patla
assert kopru.kanit_base64(img) is None
kopru.cv2.imencode = gercek
assert kopru.kanit_base64(None) is None
assert kopru.kanit_base64(img) is not None
""")


def test_olay_arac_esigi_kart_olmayanlar() -> None:
    """
    1.4.7 F7 (sahibin kararı 28.11): plakasız şu olaylar kart OLMAZ (kayıt
    satırı ve klip kalır): motosiklet sınıfı (26–28.11'de 4 kartın 4'ü
    polis), kapıda tek görünümde kaybolan parça, kapıda hiç görülmeyen
    "çıkış". Plakası okunan / tahmin edilen her olay eskisi gibi gider —
    eşik yalnızca plakasız kararda kullanılır.
    """
    kod, cikti = _kopru_calistir(r"""
import types, arac
B = types.SimpleNamespace(esik=0.35, gecis_esik=0.60, moto_esik=0.70, kart_esik=0.75)
def olay(tur, sinif=None, gorunum=5, kapida_gorulmedi=False):
    iz = types.SimpleNamespace(dogumda_komsu=False, gorunum_no=gorunum,
                               kapida_gorulmedi=kapida_gorulmedi,
                               gecis=types.SimpleNamespace(arac_sinif=sinif))
    return types.SimpleNamespace(tur=tur, iz=iz)
inf = float('inf')
e = kopru.olay_arac_esigi
for tur in ('GIRDI', 'CIKTI', 'KAPIDA_KAYBOLDU', 'TEK_KARE', 'ESKI_GIRDI'):
    assert e(olay(tur, arac.MOTOSIKLET), B) == inf, tur
    assert e(olay(tur), B) < inf, tur
assert e(olay('KAPIDA_KAYBOLDU', gorunum=1), B) == inf
assert e(olay('KAPIDA_KAYBOLDU', gorunum=2), B) < inf
assert e(olay('TEK_KARE', gorunum=1), B) < inf
assert e(olay('CIKTI', kapida_gorulmedi=True), B) == inf
assert e(olay('GIRDI', kapida_gorulmedi=True), B) < inf
# 1.4.11 (22.12 14:28, 17:04, 25.12 17:39 el arabaları): karelerin dörtte
# birinde motosiklet görünen iz de; bir iki kare yetmez (gerçek araçta en çok
# yüzde iki).
def pay(moto, kare):
    o = olay('GIRDI', 2, gorunum=8)
    o.iz.gecis.moto_kare, o.iz.gecis.arac_kare = moto, kare
    return e(o, B)
assert pay(3, 8) == inf and pay(7, 25) == inf and pay(18, 26) == inf
assert pay(1, 4) < inf and pay(2, 100) < inf and pay(4, 25) < inf and pay(0, 0) < inf
print('TAMAM')
""")
    assert kod == 0 and "TAMAM" in cikti, cikti


def test_olay_arac_esigi_uzun_kayip() -> None:
    """
    1.4.9 A (sahibin kararı 02.12; 35BJG676 minibüs 19:20: kapıda 6 görünüm,
    plakasız, 0.63 otomobil → kart_esik 0.75 altında kart yoktu, çıkış
    kayboldu): kapıda en az KART_GORUNUM görünümle plakasız kaybolan,
    motosiklet olmayan iz kart_esik'e bakmaz — kapı eşiği yeter. 15.11–02.12
    kayıtlarında bu 18 günde 5 kart ekler; 4 görünümde el arabası 0.74
    otomobildi (eşik bu yüzden 6). 0 = kural kapalı (1.4.8).
    """
    kod, cikti = _kopru_calistir(r"""
import types, arac
B = types.SimpleNamespace(esik=0.35, gecis_esik=0.60, moto_esik=0.70, kart_esik=0.75)
def olay(tur, sinif=None, gorunum=5):
    iz = types.SimpleNamespace(dogumda_komsu=False, gorunum_no=gorunum,
                               kapida_gorulmedi=False,
                               gecis=types.SimpleNamespace(arac_sinif=sinif))
    return types.SimpleNamespace(tur=tur, iz=iz)
inf = float('inf')
e = kopru.olay_arac_esigi
assert e(olay('KAPIDA_KAYBOLDU', 2, gorunum=6), B, kart_gorunum=6) == 0.35
assert e(olay('KAPIDA_KAYBOLDU', 7, gorunum=9), B, kart_gorunum=6) == 0.35
assert e(olay('KAPIDA_KAYBOLDU', 2, gorunum=5), B, kart_gorunum=6) == 0.75
assert e(olay('KAPIDA_KAYBOLDU', arac.MOTOSIKLET, gorunum=12), B, kart_gorunum=6) == inf
assert e(olay('KAPIDA_KAYBOLDU', 2, gorunum=6), B, kart_gorunum=0) == 0.75
assert e(olay('KAPIDA_KAYBOLDU', 2, gorunum=6), B) == 0.75
# yalnızca kapıda kaybolan: tek kare / girdi / çıktı eskisi gibi
assert e(olay('TEK_KARE', 2, gorunum=6), B, kart_gorunum=6) == 0.75
assert e(olay('GIRDI', 2, gorunum=6), B, kart_gorunum=6) == 0.75
print('TAMAM')
""")
    assert kod == 0 and "TAMAM" in cikti, cikti


def test_tam_kare_istenir() -> None:
    """
    1.4.9 C (sahibin kararı 02.12): tam boy kare yalnızca PLAKA gitmeyen kapı
    olaylarında (plaka neden kaçtı) — kapıda kaybolan, tek kare, kenardan
    çıkan; plakasız giriş / çıkış. Plakası giden olayda ve içeride / emilen
    parçada yok (disk boşa dolmasın).
    """
    kod, cikti = _kopru_calistir(r"""
import okuma
G = okuma.Gonderim
p = G("PLAKA", "35EK1468", None, 0.99, "z", None)
k = G("OKUNAMADI", None, None, None, "z", None)
t = kopru.tam_kare_istenir
for tur in ("KAPIDA_KAYBOLDU", "TEK_KARE", "KENARDAN_CIKTI", "GIRDI", "CIKTI"):
    assert t(tur, []) and t(tur, [k]), tur
    assert not t(tur, [p]) and not t(tur, [k, p]), tur
for tur in ("ICERIDE", "ESKI_GIRDI", "KAPISIZ"):
    assert not t(tur, []), tur
print("TAMAM")
""")
    assert kod == 0 and "TAMAM" in cikti, cikti


def test_kapida_gorulmeyen_cikista_park_plakasi() -> None:
    """
    1.4.11 (18.12 17:24): park etmiş aracın izi yanından geçen adama
    sıçrayıp "kapıda görülmeden çıktı" oldu, bilet kapandı. Plakanın son
    okumaları park yerindeyse yönsüz kart olur; plaka yürürken okunduysa
    (23.12 04:34, 25.12 18:23) çıkış eskisi gibi.
    """
    kod, cikti = _kopru_calistir(r"""
import types, okuma, plaka
G = okuma.Gonderim
def olay(xler, tur="CIKTI", gorulmedi=True):
    g = okuma.Gecis(1, None, plaka.Oylama())
    for x in xler:
        g.oylama.konum("09L1234", (x, 250, x + 80, 270), (0, 100, 300, 320))
    return types.SimpleNamespace(tur=tur, iz=types.SimpleNamespace(gecis=g, kapida_gorulmedi=gorulmedi))
p = [G("PLAKA", "09L1234", None, 0.99, "z", None, hareket="CIKTI")]
DURAN, YURUYEN = [400, 401, 402], [400, 520, 650]
r = kopru.olasi_cikis_suz(olay(DURAN), p)
assert [(g.tur, g.plaka, g.tahmin, g.hareket) for g in r] == [("OKUNAMADI", None, "09L1234", None)], r
assert kopru.olasi_cikis_suz(olay(YURUYEN), p) == p
assert kopru.olasi_cikis_suz(olay(DURAN, gorulmedi=False), p) == p
assert kopru.olasi_cikis_suz(olay(DURAN, tur="GIRDI"), p) == p
b = [G("OKUNAMADI", None, None, None, "z", None, hareket="CIKTI")]
assert kopru.olasi_cikis_suz(olay(DURAN), b) == b
r = kopru.olasi_cikis_suz(olay(YURUYEN, tur="KENARDAN_CIKTI", gorulmedi=False), p)
assert [(g.tur, g.tahmin, g.hareket) for g in r] == [("OKUNAMADI", "09L1234", None)], r
print("TAMAM")
""")
    assert kod == 0 and "TAMAM" in cikti, cikti


def test_kararin_iki_yeri_ayni_notlari_verir() -> None:
    # 1.4.11: canlı döngü ve --plaka / --sinav kararı (okuma.iz_karari) izin
    # aynı notlarıyla ister; biri unutulursa sınav sahayı ölçmez.
    kaynak = open(os.path.join(BURASI, "kopru.py"), encoding="utf-8").read()
    cagri = [n for n in ast.walk(ast.parse(kaynak)) if isinstance(n, ast.Call)
             and ast.unparse(n.func) == "okuma.iz_karari"
             and "iceride" not in {k.arg for k in n.keywords}]      # içeride sorusu ayrı
    assert len(cagri) == 2, len(cagri)
    for c in cagri:
        kw = {k.arg: ast.unparse(k.value) for k in c.keywords}
        assert kw.get("isik_bozuk") == "olay.iz.isik_bozuk", kw
        assert kw.get("yuruyen") == "olay.iz.yuruyen", kw
        assert kw.get("cikis") == "olay.tur in ('CIKTI', 'KAPIDA_KAYBOLDU')", kw


def test_girip_cikan_iki_gonderim() -> None:
    """
    1.4.11 (24.12 19:57, 25.12 10:25): kenardan bütünüyle
    girip aynı kenardan çıkan araç emin plakayla GİRDİ + ÇIKTI diye gider
    (çıkış `ayni_iz_dondu`: sunucu biletini kapatır, ücretsiz süre içinde 0).
    Emin plaka yoksa hiçbir şey: kart açılmaz.
    """
    kod, cikti = _kopru_calistir(r"""
import types, okuma
G = okuma.Gonderim
def olay(tur, giris="t1"):
    return types.SimpleNamespace(tur=tur, zaman="t2", iz=types.SimpleNamespace(
        girip_cikti_zaman=giris, gecis=types.SimpleNamespace(son_kirpik="son")))
p = [G("PLAKA", "35ABD010", None, 0.99, "t2", "ilk", yon_bilinmiyor=True)]
b = [G("OKUNAMADI", None, "35ABD01", 0.6, "t2", "ilk")]
for tur in ("KAPIDA_KAYBOLDU", "GERI_DONDU"):
    r = kopru.girip_cikti_suz(olay(tur), p)
    assert [(g.tur, g.plaka, g.hareket, g.zaman, g.yon_bilinmiyor, g.ayni_iz_dondu, g.kirpik)
            for g in r] == [("PLAKA", "35ABD010", "GIRDI", "t1", False, False, "ilk"),
                            ("PLAKA", "35ABD010", "CIKTI", "t2", False, True, "son")], r
    # Kart gitmez; KAPIDA_KAYBOLDU'da satırı kapida_dondu yazar ("dönüp gitti").
    assert kopru.girip_cikti_suz(olay(tur), b) == (b if tur == "KAPIDA_KAYBOLDU" else []), tur
    assert kopru.girip_cikti_suz(olay(tur), []) == []
# İşaretsiz: kapıda kaybolan eskisi gibi; geri dönen hiç gönderilmez.
assert kopru.girip_cikti_suz(olay("KAPIDA_KAYBOLDU", None), p) == p
assert kopru.girip_cikti_suz(olay("GERI_DONDU", None), p) == []
assert kopru.girip_cikti_suz(olay("CIKTI"), p) == p
print("TAMAM")
""")
    assert kod == 0 and "TAMAM" in cikti, cikti


def test_olasi_cikis_karti_plakasiz() -> None:
    """
    1.4.9 B (sahibin kararı 02.12; 35EK1468 sol kenardan çıktı): KENARDAN_CIKTI
    yalnızca KART olur — emin plaka bile `tahmin` olarak gider (yönsüz emin
    plaka sunucuda bileti kapatırdı: 099 CIKIS ACIK_BILET), yön ipucu ve
    tek_kare_emin hiç gitmez (sunucu tahminle çıkış denemez). Eşik: tek
    görünüm ve motosiklet kart değil; gerisi geçiş eşiği (kapı kanıtı yok).
    """
    kod, cikti = _kopru_calistir(r"""
import types, arac, okuma
G = okuma.Gonderim
p = G("PLAKA", "35EK1468", None, 0.99, "z", None, hareket="CIKTI", yon_bilinmiyor=True)
o = G("OKUNAMADI", None, "35EK146", 0.8, "z", None, hareket="CIKTI", tek_kare_emin=True)
b = G("OKUNAMADI", None, None, None, "z", None)
r = kopru.olasi_cikis_karti([p, o, b])
assert [g.tur for g in r] == ["OKUNAMADI"] * 3, r
assert r[0].plaka is None and r[0].tahmin == "35EK1468" and r[0].guven == 0.99, r[0]
assert r[1].tahmin == "35EK146" and r[2].tahmin is None
assert all(g.hareket is None and not g.tek_kare_emin and not g.yon_bilinmiyor for g in r)
assert okuma.iz_personele("KENARDAN_CIKTI")
B = types.SimpleNamespace(esik=0.35, gecis_esik=0.60, moto_esik=0.70, kart_esik=0.75)
def olay(sinif=2, gorunum=5):
    iz = types.SimpleNamespace(dogumda_komsu=False, gorunum_no=gorunum, kapida_gorulmedi=False,
                               gecis=types.SimpleNamespace(arac_sinif=sinif))
    return types.SimpleNamespace(tur="KENARDAN_CIKTI", iz=iz)
inf = float("inf")
e = kopru.olay_arac_esigi
assert e(olay(), B, 6) == 0.60
assert e(olay(gorunum=1), B, 6) == inf
assert e(olay(arac.MOTOSIKLET, 12), B, 6) == inf
print("TAMAM")
""")
    assert kod == 0 and "TAMAM" in cikti, cikti


def test_klip_gerekli_tek_kare_parcasi() -> None:
    """
    1.4.8 F5 (29.11: klip klasörü ~22 saatte doluyordu): tek görünümlü,
    plaka kutusu hiç görülmemiş TEK_KARE (park etmiş aracın kutusunun
    sıçraması, gölge) klip YAZDIRMAZ. Kutu görüldüyse, iki görünüm varsa ya
    da başka olayda eskisi gibi klip.
    """
    kod, cikti = _kopru_calistir(r"""
import types
def olay(tur, gorunum=1, kutulu=None):
    iz = types.SimpleNamespace(gorunum_no=gorunum,
                               gecis=types.SimpleNamespace(kutulu=kutulu))
    return types.SimpleNamespace(tur=tur, iz=iz)
k = kopru.klip_gerekli
assert not k(olay('TEK_KARE'))
assert k(olay('TEK_KARE', kutulu=(0.5, None)))
assert k(olay('TEK_KARE', gorunum=2))
for tur in ('GIRDI', 'CIKTI', 'KAPIDA_KAYBOLDU', 'ESKI_GIRDI', 'KAPISIZ'):
    assert k(olay(tur)), tur
print('TAMAM')
""")
    assert kod == 0 and "TAMAM" in cikti, cikti


def test_oylama_kur_ayarlari() -> None:
    """
    01.12 (sahibin kararı): köprünün üç yolu (canlı izci, `--plaka`, izcisiz)
    oylamasını `kopru.oylama_kur` ile kurar: tek görünüm eşikleri
    (PLAKA_TEK_ESIK, PLAKA_GIRIS_TEK_ESIK) ayardan; birleştirme yalnızca
    izlemede.
    """
    kod, cikti = _kopru_calistir(r"""
p = {'tek_esik': 0.98, 'giris_tek_esik': 0.99, 'birlesik': True}
o = kopru.oylama_kur(p, izleme=True)
assert (o.tek_esik, o.giris_tek_esik, o.birlesik) == (0.98, 0.99, True), vars(o)
o = kopru.oylama_kur(p, izleme=False)
assert (o.tek_esik, o.giris_tek_esik, o.birlesik) == (0.98, 0.99, False), vars(o)
o = kopru.oylama_kur(dict(p, birlesik=False), izleme=True)
assert o.birlesik is False
print('TAMAM')
""")
    assert kod == 0 and "TAMAM" in cikti, cikti


def test_govde_tek_kare_emin() -> None:
    """
    1.4.8 F3a: tek karede emin okunan tahminin kartı `tek_kare_emin: true`
    taşır (webhook gövdeyi `ham` olarak kamera_tahmin_cikis'e verir, 099).
    İşaretsiz kartta ve PLAKA'da anahtar hiç yazılmaz.
    """
    kod, cikti = _kopru_calistir(r"""
from datetime import datetime, timezone
import okuma
g = okuma.Gonderim("OKUNAMADI", None, "34EVR165", 0.98, datetime.now(timezone.utc), None,
                   hareket="CIKTI", tek_kare_emin=True)
b = kopru.olay_govdesi(g, None)
assert b["okunamadi"] is True and b["tek_kare_emin"] is True and b["hareket"] == "CIKTI", b
assert "tek_kare_emin" not in kopru.olay_govdesi(g._replace(tek_kare_emin=False), None)
p = okuma.Gonderim("PLAKA", "34EVR165", None, None, datetime.now(timezone.utc), None,
                   tek_kare_emin=True)
assert "tek_kare_emin" not in kopru.olay_govdesi(p, None)
print('TAMAM')
""")
    assert kod == 0 and "TAMAM" in cikti, cikti


def test_govde_yakin_plan() -> None:
    """
    1.4.8 F6 (sahibin kararı 01.12): fotoğraf giderken aracın yakın planı da
    `foto_yakin_base64` ile gider (aynı sınırlar). Fotoğraf yoksa (kırpma
    kutusu yok ya da kırpık yok) ya da yakın plan yoksa anahtar yazılmaz.
    """
    kod, cikti = _kopru_calistir(r"""
import base64
from datetime import datetime, timezone
import numpy as np
import okuma
sahne = np.full((400, 800, 3), 90, np.uint8)
yakin = np.full((200, 300, 3), 150, np.uint8)
g = okuma.Gonderim("PLAKA", "34EVR165", None, None, datetime.now(timezone.utc), sahne,
                   yakin=yakin)
b = kopru.olay_govdesi(g, (0, 0, 800, 400))
assert b["foto_kanit_base64"] and b["foto_yakin_base64"], sorted(b)
raw = base64.b64decode(b["foto_yakin_base64"])
assert list(raw[:3]) == [255, 216, 255] and len(raw) <= kopru.KANIT_EN_COK_BAYT, len(raw)
assert "foto_yakin_base64" not in kopru.olay_govdesi(g, None)
assert "foto_yakin_base64" not in kopru.olay_govdesi(g._replace(kirpik=None), (0, 0, 800, 400))
assert "foto_yakin_base64" not in kopru.olay_govdesi(g._replace(yakin=None), (0, 0, 800, 400))
k = okuma.Gonderim("OKUNAMADI", None, None, None, datetime.now(timezone.utc), sahne, yakin=yakin)
assert kopru.olay_govdesi(k, (0, 0, 800, 400))["foto_yakin_base64"]
print('TAMAM')
""")
    assert kod == 0 and "TAMAM" in cikti, cikti


def test_olay_arac_esigi_kisa_giris() -> None:
    """
    1.4.8 F4 (28.11 19:18 insanlar, 2 görünüm, plaka okunmadı → kart):
    plakasız GİRDİ en çok 2 görünümse kart olmaz. 3 görünüm ve başka olay
    eskisi gibi (KAPIDA_KAYBOLDU'nun 2 görünüm sınırı 1.4.7 F7'de).
    """
    kod, cikti = _kopru_calistir(r"""
import types
B = types.SimpleNamespace(esik=0.35, gecis_esik=0.60, moto_esik=0.70, kart_esik=0.75)
def olay(tur, gorunum):
    iz = types.SimpleNamespace(dogumda_komsu=False, gorunum_no=gorunum,
                               kapida_gorulmedi=False,
                               gecis=types.SimpleNamespace(arac_sinif=None))
    return types.SimpleNamespace(tur=tur, iz=iz)
inf = float('inf')
e = kopru.olay_arac_esigi
assert e(olay('GIRDI', 1), B) == inf
assert e(olay('GIRDI', 2), B) == inf
assert e(olay('GIRDI', 3), B) < inf
assert e(olay('CIKTI', 2), B) < inf
assert e(olay('KAPIDA_KAYBOLDU', 2), B) < inf
print('TAMAM')
""")
    assert kod == 0 and "TAMAM" in cikti, cikti


def test_kanit_siniri_sunucuyla_ayni() -> None:
    """
    Köprü sınırı sunucunun sınırıyla AYNI sayı olmalı: köprü daha büyüğüne izin
    verirse sunucu fotoğrafı sessizce atar (kanitFotoCoz), personel hiç görmez.
    """
    import re
    yol = os.path.join(BURASI, "..", "..", "supabase", "functions", "_shared", "serit.ts")
    with open(yol, encoding="utf-8") as f:
        m = re.search(r"export const KANIT_FOTO_EN_COK_BAYT = ([\d_]+)", f.read())
    assert m, "serit.ts içinde KANIT_FOTO_EN_COK_BAYT bulunamadı"
    sunucu = int(m.group(1).replace("_", ""))
    deger = kopru_degeri(["KANIT_EN_COK_BAYT"], None)
    assert deger == [str(sunucu)], (deger, sunucu)


def test_durum_eski_satirlari_gostermez() -> None:
    """
    1.3.0'da kameranın araç olayları (SMD kapısı) ve boş şerit öğrenme yok:
    `durum` "Araç olayları" ve "Boş şerit" satırlarını artık göstermez — güncelleme
    günü kayıtta kalan 1.2.6 satırları da bir şey göstermemeli.

    O satırlar yine de kameranın görüntü verdiğinin KANITI sayılır (KAMERA YOK
    değil): güncelleme günü gece boyunca yalnızca onlar olabilir.
    """
    import durum
    import gunluk
    bugun = time.strftime("%d.%m")
    assert durum.kamera_kopuk([
        f"{bugun} 01:00:00  [!] {gunluk.KARE_YOK_ISARETI}, yeniden bağlanılıyor",
        f"{bugun} 01:00:09  [i] {gunluk.BOS_ATLANDI_ISARETI} (fark=0.40, ref=öğrenilen-1)",
    ]) is False
    satirlar = [
        f"{bugun} 08:00:00  [i] {gunluk.BOS_GORUNTU_ISARETI}",
        f"{bugun} 08:01:00  [i] {gunluk.BOS_ATLANDI_ISARETI} (fark=0.10, ref=öğrenilen-1)",
        f"{bugun} 08:02:00  [i] {gunluk.OLAY_ATLANDI_ISARETI} (kapsam=40.0)",
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [i] {gunluk.OLAY_DOGRULANDI_ISARETI}",
        f"{bugun} 09:01:00  [+] gönderildi -> ok",
    ]
    ok, cikti = _durum_senaryosu(satirlar)
    assert ok is True, cikti
    assert "1 gönderim, 0 reddedilme" in cikti, cikti
    # Ham kayıt satırları "Son satırlar" altında aynen görünebilir; burada
    # bakılan, durum'un KENDİ yazdığı özet satırları.
    for eski_satir in ("Boş şerit    :", "Araç olayları:", "atlandı (araç olayı yok)"):
        assert eski_satir not in cikti, (eski_satir, cikti)
    for ad in ("bos_ozet", "olay_durumu", "olay_atlanan"):
        assert not hasattr(durum, ad), ad


# ------------------------------------------------ 1.2.6: araç olayları ---

def test_durum_olaysiz_atlama_kamera_kaniti() -> None:
    """
    Kapı açıkken bir gece boyunca yalnızca "araç olayı yok — gönderilmedi" ve
    "gönderilmiş araç" satırları olabilir: bunlar da kameranın görüntü
    verdiğinin kanıtıdır — KAMERA YOK gösterilmemeli.
    """
    import durum
    import gunluk
    bugun = time.strftime("%d.%m")
    kopuk = f"{bugun} 01:00:00  [!] {gunluk.KARE_YOK_ISARETI}, yeniden bağlanılıyor"
    for iyi in (f"{bugun} 01:00:09  [i] {gunluk.OLAY_ATLANDI_ISARETI} (kapsam=12.0)",
                f"{bugun} 01:00:09  [i] {gunluk.AYRILIS_ISARETI}"):
        assert durum.kamera_kopuk([kopuk, iyi]) is False, iyi
    # Olay dinleyicisinin kendi sorunları KAMERA (görüntü) sorunu değildir.
    for olay_satiri in (f"{bugun} 01:00:09  [!] {gunluk.OLAY_YOK_ISARETI}: kamera "
                        "şifreyi kabul etmedi",
                        f"{bugun} 01:00:09  [!] {gunluk.OLAY_YOK_ISARETI}: kameraya "
                        "bağlanılamadı"):
        assert durum.kamera_kopuk([f"{bugun} 01:00:00  [i] {gunluk.KAMERA_VAR_ISARETI}",
                                   olay_satiri]) is False, olay_satiri
        assert durum.kamera_sifre_reddi([olay_satiri]) is False, olay_satiri


def test_paket_tum_moduller() -> None:
    """
    Klasördeki her kendi modülümüz paketlenmeli (paketle.MODULLER). Biri
    unutulursa sonuç ancak SAHADA görülür: .exe "No module named …" ile
    çöker (1.2.6'da olay.py eklendi).
    """
    import paketle
    burasi = os.path.dirname(os.path.abspath(__file__))
    kendi = {f[:-3] for f in os.listdir(burasi)
             if f.endswith(".py") and not f.startswith("test_")
             # kalinti.py yalnızca testlerin (bıraktıkları tek klasörde): pakete girmez.
             # gercek.py bu bilgisayarın sınama aracıdır (kayıttan doğru liste).
             and f not in ("paketle.py", "giris.py", "kalinti.py", "gercek.py")}
    eksik = kendi - set(paketle.MODULLER)
    assert not eksik, f"paketlenmeyen modül: {sorted(eksik)}"
    # Tersi de: listede olup dosyası olmayan modül (1.3.0'da silinen olay.py)
    # derlemede yalnızca uyarı verir, .exe'de sessizce eksik kalırdı.
    yok = set(paketle.MODULLER) - kendi
    assert not yok, f"MODULLER'de olup dosyası olmayan: {sorted(yok)}"


# ------------------------------------------------ 1.2.1: kurulum günü ---

def _kopru_yuklu() -> None:
    """kopru'yu bir kez içe aktarır; `requests` kurulu değilse sahtesiyle."""
    import types
    if "kopru" in sys.modules:
        return
    try:
        import requests  # noqa: F401
    except ImportError:
        sahte = types.ModuleType("requests")
        sahte.RequestException = Exception
        sahte.post = lambda *a, **k: None
        sys.modules["requests"] = sahte
        try:
            import kopru  # noqa: F401
        finally:
            sys.modules.pop("requests", None)
        return
    import kopru  # noqa: F401,F811


def test_esik_oner_gece_icin_varsayilanin_altina_inmez() -> None:
    """
    Eşikler yalnızca YUKARI çekilebilir, varsayılanın (2.0 / 6.0) altına inmez.

    Kutu gündüz, altı saniyelik bir örnekle ölçülüyor. O sırada bir araç
    kıpırdarsa öneri DURGUN'u 0.5'e, HAREKET'i ~2'ye indiriyordu. Gece kızıl
    ötesi gürültüsü ikisinin ARASINA düşer: her kare durgun sayacını sıfırlar,
    hiçbir araç "durmaz", hiçbir şey gönderilmez — kalp atışı sürdüğü için de
    sunucu ve `durum` köprüyü sağlıklı gösterir. Her gece bütün girişler
    sessizce kaybolurdu.
    """
    import kirpma_sunucu
    for olcum in ([0.3] * 900 + [14.0] * 100, [0.1] * 950 + [4.0] * 50):
        durgun, hareket = kirpma_sunucu.esik_oner(olcum)
        assert durgun >= 2.0 and hareket >= 6.0, (durgun, hareket)
        assert durgun < hareket, (durgun, hareket)


def test_tum_kare_eski_kirpmayi_temizler() -> None:
    """
    "Tüm kareyi kullan" eski kırpma kutusunu SİLMELİ.

    Kayıtlı kimlikle yeniden kurulumda ayar eski dosyadan gelir ve KIRPMA
    taşır. Tüm kare seçilince yeni kutu yazılmıyordu, yani ekranda "tüm kare
    gönderilecek" denirken eski kutu — artık plakayı içermeyen bir bölge —
    köprüye geri yazılıyordu.
    """
    import io as _io
    from contextlib import redirect_stdout
    import kirpma_sunucu
    import kurulum

    eski = (kirpma_sunucu.kirpma_sec, kirpma_sunucu.esik_oner)
    kirpma_sunucu.kirpma_sec = lambda rtsp, mevcut=None: (None, None, [])
    kirpma_sunucu.esik_oner = lambda olcum: (2.0, 6.0)
    try:
        with redirect_stdout(_io.StringIO()):
            yeni = kurulum.kirpma_ve_esikler("rtsp://x/1")
    finally:
        kirpma_sunucu.kirpma_sec, kirpma_sunucu.esik_oner = eski
    ayar = {**_KAYITLI, "KIRPMA_HARIC": "1,2,3,4"}   # KIRPMA "1,2,3,4" + eski hariç alan
    ayar.update(yeni)
    assert ayar.get("KIRPMA") == "", ayar
    assert ayar.get("KIRPMA_HARIC") == "", ayar


def test_haric_alan_ayara_yazilir_ve_yeniden_kurulumda_silinir() -> None:
    """
    1.3.0 L biçimli alan: kutu + park etmiş araçların üstünde bir hariç alan.

    Hariç alan çizilmişse KIRPMA_HARIC olarak yazılır ve ekranda gösterilir.
    Çizilmemişse AÇIKÇA boş yazılır — KIRPMA ile aynı sebep: kayıtlı kimlikle
    yeniden kurulumda ayar eski dosyadan gelir ve eski hariç alan yeni kutuya
    geri dönerdi (yeni kutuda plakanın tam üstüne düşebilir).
    """
    import io as _io
    from contextlib import redirect_stdout
    import kirpma_sunucu
    import kurulum

    eski = (kirpma_sunucu.kirpma_sec, kirpma_sunucu.esik_oner)
    kirpma_sunucu.esik_oner = lambda olcum: (2.0, 6.0)
    try:
        kirpma_sunucu.kirpma_sec = lambda rtsp, mevcut=None: ((10, 20, 600, 400), (10, 20, 200, 150), [])
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            yeni = kurulum.kirpma_ve_esikler("rtsp://x/1")
        assert yeni["KIRPMA"] == "10,20,600,400", yeni
        assert yeni["KIRPMA_HARIC"] == "10,20,200,150", yeni
        assert "10,20,200,150" in yakala.getvalue(), yakala.getvalue()

        # 1.3.3: birden çok alan ";" ile yazılır; tek alan eskisiyle aynı metin.
        kirpma_sunucu.kirpma_sec = lambda rtsp, mevcut=None: ((10, 20, 600, 400),
                                                 ((10, 20, 200, 150), (300, 50, 100, 80)), [])
        with redirect_stdout(_io.StringIO()):
            yeni = kurulum.kirpma_ve_esikler("rtsp://x/1")
        assert yeni["KIRPMA_HARIC"] == "10,20,200,150;300,50,100,80", yeni
        kirpma_sunucu.kirpma_sec = lambda rtsp, mevcut=None: ((10, 20, 600, 400), ((10, 20, 200, 150),), [])
        with redirect_stdout(_io.StringIO()):
            yeni = kurulum.kirpma_ve_esikler("rtsp://x/1")
        assert yeni["KIRPMA_HARIC"] == "10,20,200,150", yeni

        kirpma_sunucu.kirpma_sec = lambda rtsp, mevcut=None: ((10, 20, 600, 400), None, [])
        with redirect_stdout(_io.StringIO()):
            yeni = kurulum.kirpma_ve_esikler("rtsp://x/1")
        ayar = {**_KAYITLI, "KIRPMA_HARIC": "10,20,200,150"}
        ayar.update(yeni)
        assert ayar["KIRPMA"] == "10,20,600,400", ayar
        assert ayar["KIRPMA_HARIC"] == "", ayar
    finally:
        kirpma_sunucu.kirpma_sec, kirpma_sunucu.esik_oner = eski


def test_kirpma_alani_ve_kapi_ayara_yazilir_ve_yeniden_kurulumda_silinir() -> None:
    """
    1.4.0: kırpma sayfası (kutu, haric, ölçümler, alan, kapı) döndürür. Alan
    çizildiyse KIRPMA_ALAN yazılır ve eski KIRPMA / KIRPMA_HARIC AÇIKÇA
    boşaltılır (tek doğru kaynak). KIRPMA_ALAN ve KAPI_ALANI da HER ZAMAN
    yazılır (boşsa "") — yeniden kurulumda eski dosyadan gelen eski alan yeni
    kırpmanın üstüne dönmesin. Eski (3 değerli) dönüş de çalışır: o zaman
    ikisi de "" yazılır. TAKIP hiç yazılmaz (elle konmuş 0 korunsun).
    """
    import io as _io
    from contextlib import redirect_stdout
    import kirpma_sunucu
    import kurulum

    eski = (kirpma_sunucu.kirpma_sec, kirpma_sunucu.esik_oner)
    kirpma_sunucu.esik_oner = lambda olcum: (2.0, 6.0)
    alan = ((100, 100), (1900, 100), (1900, 900), (100, 900))
    kapi = ((100, 600), (700, 600), (700, 900), (100, 900))
    onceki = {**_KAYITLI, "KIRPMA_HARIC": "10,20,200,150", "KIRPMA_ALAN": "1,1;50,1;1,50",
              "KAPI_ALANI": "1,1;50,1;1,50", "TAKIP": "0"}
    try:
        kirpma_sunucu.kirpma_sec = lambda rtsp, mevcut=None: ((100, 100, 1800, 800), None, [], alan, kapi)
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            yeni = kurulum.kirpma_ve_esikler("rtsp://x/1")
        assert yeni["KIRPMA_ALAN"] == "100,100;1900,100;1900,900;100,900", yeni
        assert yeni["KAPI_ALANI"] == "100,600;700,600;700,900;100,900", yeni
        assert yeni["KIRPMA"] == "" and yeni["KIRPMA_HARIC"] == "", yeni
        assert "TAKIP" not in yeni, yeni
        assert "Kırpma alanı" in yakala.getvalue() and "Kapı alanı" in yakala.getvalue(), \
            yakala.getvalue()
        ayar = {**onceki, **yeni}
        assert ayar["TAKIP"] == "0" and ayar["KIRPMA"] == "" and ayar["KIRPMA_HARIC"] == ""

        # Tüm kare + kapı: kırpma yok, kapı yazılır.
        kirpma_sunucu.kirpma_sec = lambda rtsp, mevcut=None: (None, None, [], None, kapi)
        with redirect_stdout(_io.StringIO()):
            yeni = kurulum.kirpma_ve_esikler("rtsp://x/1")
        assert yeni["KIRPMA_ALAN"] == "" and yeni["KIRPMA"] == "", yeni
        assert yeni["KAPI_ALANI"] == "100,600;700,600;700,900;100,900", yeni

        # Eski 3 değerli dönüş: alanlar AÇIKÇA boş (eskileri silinir).
        kirpma_sunucu.kirpma_sec = lambda rtsp, mevcut=None: ((10, 20, 600, 400), None, [])
        with redirect_stdout(_io.StringIO()):
            yeni = kurulum.kirpma_ve_esikler("rtsp://x/1")
        ayar = {**onceki, **yeni}
        assert ayar["KIRPMA"] == "10,20,600,400" and ayar["KIRPMA_ALAN"] == "", ayar
        assert ayar["KAPI_ALANI"] == "" and ayar["KIRPMA_HARIC"] == "", ayar
    finally:
        kirpma_sunucu.kirpma_sec, kirpma_sunucu.esik_oner = eski


def test_kod_dosyasi_en_yenisi_okunur() -> None:
    """
    Tarayıcı ikinci indirmeyi "kurulum-kodu (1).txt" diye kaydeder.

    İlk kodun süresi dolup yenisi indirildiğinde sihirbaz yalnızca tam adı
    arıyordu: ya hiç bulamıyordu ya da yanındaki ESKİ, süresi dolmuş dosyayı
    okuyup "kodun süresi dolmuş" diyordu.
    """
    import kurulum

    def klasor_kur(dosyalar: dict[str, tuple[str, float]]) -> str:
        k = tempfile.mkdtemp()
        for ad, (icerik, yas) in dosyalar.items():
            yol = os.path.join(k, ad)
            with open(yol, "w", encoding="utf-8") as f:
                f.write(icerik)
            os.utime(yol, (time.time() - yas, time.time() - yas))
        return k

    eski = kurulum.BURASI
    try:
        k = klasor_kur({"kurulum-kodu.txt": ("ESKI\n", 600),
                        "kurulum-kodu (1).txt": ("YENI\n", 0)})
        kurulum.BURASI = k
        assert kurulum.dosyadan_kod() == ("YENI", os.path.join(k, "kurulum-kodu (1).txt"))

        k = klasor_kur({"kurulum-kodu (1).txt": ("YALNIZ\n", 0)})
        kurulum.BURASI = k
        assert kurulum.dosyadan_kod() == ("YALNIZ", os.path.join(k, "kurulum-kodu (1).txt"))

        # Boş bir yeni dosya, dolu eskisini gölgelememeli.
        k = klasor_kur({"kurulum-kodu.txt": ("DOLU\n", 600),
                        "kurulum-kodu (1).txt": ("\n", 0)})
        kurulum.BURASI = k
        assert kurulum.dosyadan_kod() == ("DOLU", os.path.join(k, "kurulum-kodu.txt"))

        k = klasor_kur({"baska.txt": ("X\n", 0)})
        kurulum.BURASI = k
        assert kurulum.dosyadan_kod() is None
    finally:
        kurulum.BURASI = eski


def test_gunluk_iki_akis_birlikte_dondurur() -> None:
    """
    Kayıt dosyası, stdout VE stderr açıkken de döndürülmeli.

    İkisi aynı dosyayı AYRI tutamaçlarla açıyordu. Windows'ta Python dosyayı
    silme/yeniden adlandırma paylaşımı olmadan açar; biri döndürmeye kalkınca
    öbürünün açık tutamacı yüzünden yeniden adlandırma başarısız oluyor, hata
    yutuluyor ve dosya sınırsız büyüyordu — üstelik o andan sonra HER satırda
    kapat/aç yapılıyordu. Tek akışlı test bunu göremezdi.
    """
    klasor = tempfile.mkdtemp()
    kod = (
        "import sys\n"
        f"sys.path.insert(0, {BURASI!r})\n"
        "import gunluk\n"
        "gunluk.AZAMI_BOYUT = 400\n"
        "gunluk.baslat('GIRIS')\n"
        "for i in range(60):\n"
        "    print(f'[i] satir {i:03d} ' + 'x' * 20, flush=True)\n"
        "sys.stderr.write('[!] stderr satiri\\n')\n"
        "sys.stderr.flush()\n"
    )
    ortam = {**os.environ, "PYTHONIOENCODING": "utf-8", "PROGRAMDATA": klasor}
    r = subprocess.run([sys.executable, "-c", kod], capture_output=True, text=True,
                       encoding="utf-8", env=ortam)
    assert r.returncode == 0, r.stderr[-800:]
    yol = os.path.join(klasor, "Otopark", "kayit", "kopru-giris.log")
    assert os.path.isfile(yol + ".1"), "kayıt hiç döndürülmedi"
    assert os.path.getsize(yol) < 1000, os.path.getsize(yol)
    hepsi = ""
    for p in (yol + ".2", yol + ".1", yol):
        if os.path.isfile(p):
            with open(p, encoding="utf-8") as f:
                hepsi += f.read()
    assert "stderr satiri" in hepsi, "stderr kayda düşmedi"
    assert "satir 059" in hepsi, "son satır kayboldu"


def test_kirpma_sayfasi_tcp_ile_baglanir() -> None:
    """
    Kırpma sayfası kameraya köprüyle AYNI yoldan (RTSP üzerinden TCP) bağlanmalı.

    Kendi VideoCapture'ını kuruyordu; kamera taraması seçeneği geri almış ve
    kopru henüz içe aktarılmamış oluyordu, yani sayfa UDP ile bağlanıyordu.
    Windows Güvenlik Duvarı yeni programın gelen UDP paketlerini engellerse
    sayfa "görüntü bekleniyor"da kalıyordu — tarama ve köprü (ikisi de TCP)
    çalışırken.
    """
    import cv2
    import kirpma_sunucu
    _kopru_yuklu()

    gorulen: list[str | None] = []

    class Sahte:
        def set(self, *a):
            return True

    def yakala(*a, **k):
        gorulen.append(os.environ.get("OPENCV_FFMPEG_CAPTURE_OPTIONS"))
        return Sahte()

    eski_vc = cv2.VideoCapture
    eski_ortam = os.environ.pop("OPENCV_FFMPEG_CAPTURE_OPTIONS", None)
    cv2.VideoCapture = yakala
    try:
        kirpma_sunucu._kamera("rtsp://1.2.3.4/x")
    finally:
        cv2.VideoCapture = eski_vc
        if eski_ortam is None:
            os.environ.pop("OPENCV_FFMPEG_CAPTURE_OPTIONS", None)
        else:
            os.environ["OPENCV_FFMPEG_CAPTURE_OPTIONS"] = eski_ortam
    assert gorulen == ["rtsp_transport;tcp"], gorulen


def test_canli_kamera_acma_ve_okuma_zaman_asimi() -> None:
    """
    1.4.3: köprünün canlı kamerası da açma ve okuma zaman aşımıyla kurulur
    (kurulumun yoklaması gibi, kesif._kare_alinabiliyor_mu). OpenCV bunları
    yalnızca yakalama KURULURKEN alır; yoksa takılan bir akışta read() FFmpeg'in
    varsayılanı kadar bekler. Değerler köprünün sabitleridir.
    """
    import cv2
    _kopru_yuklu()
    import kopru

    gorulen: list[tuple] = []

    class Sahte:
        def set(self, *a):
            return True

    def yakala(*a, **k):
        gorulen.append(a)
        return Sahte()

    eski_vc = kopru.cv2.VideoCapture
    kopru.cv2.VideoCapture = yakala
    try:
        kopru.kamera_baglan("rtsp://1.2.3.4/x")
    finally:
        kopru.cv2.VideoCapture = eski_vc
    assert len(gorulen) == 1, gorulen
    a = gorulen[0]
    assert a[0] == "rtsp://1.2.3.4/x" and a[1] == cv2.CAP_FFMPEG, a
    p = dict(zip(a[2][::2], a[2][1::2]))
    assert p == {cv2.CAP_PROP_OPEN_TIMEOUT_MSEC: kopru.KAMERA_ACMA_MS,
                 cv2.CAP_PROP_READ_TIMEOUT_MSEC: kopru.KAMERA_OKUMA_MS}, p
    assert 5000 <= kopru.KAMERA_OKUMA_MS <= 15000 and 5000 <= kopru.KAMERA_ACMA_MS <= 15000



def test_kalp_bilgisi_sayilari() -> None:
    """
    1.4.3 (plan adım 2): kalp atışı boş POST değil, sayılar taşır — sürüm,
    izleme karesi/sn, kuyruk ve en eski bekleyenin yaşı, son saatte reddedilen,
    izleme açık / kapalı / kapandı, model kümesi, saat farkı. Sunucu
    (kamera_kalp_bilgi, 070) anahtarları süzer; burada yalnızca tanıdığı
    anahtarlar, doğru türde. Bilinmeyen değer YAZILMAZ (0 değil).
    """
    from datetime import datetime, timezone
    _kopru_yuklu()
    import kopru
    import gunluk
    import paketle
    assert gunluk.KOPRU_SURUMU == paketle.SURUM == "1.4.11", (gunluk.KOPRU_SURUMU, paketle.SURUM)
    simdi = datetime(2026, 11, 18, 10, 10, tzinfo=timezone.utc)
    b = kopru.kalp_bilgisi(model_kare=43, sure_sn=5.0, izleme=True, istendi=True,
                           kume="GPU · YOLO11s", kuyruk=(2, "2026-11-18T10:00:00+00:00"),
                           simdi=simdi, reddedilen=1, saat_farki=-2.44)
    assert b == {"surum": "1.4.11", "fps": 8.6, "kuyruk": 2, "kuyruk_en_eski_sn": 600,
                 "takip": "acik", "kume": "GPU · YOLO11s", "reddedilen": 1,
                 "saat_farki_sn": -2.4}, b
    # İzleme çalışırken kapandı: kare sayısı anlamsız, gönderilmez.
    b = kopru.kalp_bilgisi(model_kare=0, sure_sn=5.0, izleme=False, istendi=True,
                           kume="CPU · YOLOX-tiny", kuyruk=(0, None), simdi=simdi,
                           reddedilen=0, saat_farki=None)
    assert b == {"surum": "1.4.11", "kuyruk": 0, "kuyruk_en_eski_sn": 0, "takip": "kapandi",
                 "kume": "CPU · YOLOX-tiny", "reddedilen": 0}, b
    # Ayarla kapalı (TAKIP=0), ilk kalp (süre yok), bozuk zaman, uzun küme adı.
    b = kopru.kalp_bilgisi(model_kare=5, sure_sn=0.0, izleme=False, istendi=False,
                           kume="x" * 60, kuyruk=(1, "bozuk"), simdi=simdi,
                           reddedilen=0, saat_farki=0.0)
    assert b["takip"] == "kapali" and "fps" not in b, b
    assert b["kuyruk"] == 1 and b["kuyruk_en_eski_sn"] == 0, b
    assert len(b["kume"]) == 40 and b["saat_farki_sn"] == 0.0, b
    # 1.4.3 (1a): son saatte parça sayıları (sayılırdı, sayıldı) — yalnızca izlemede.
    b = kopru.kalp_bilgisi(model_kare=43, sure_sn=5.0, izleme=True, istendi=True,
                           kume="GPU · YOLO11s", kuyruk=(0, None), simdi=simdi,
                           reddedilen=0, saat_farki=None, parca=(3, 0))
    assert b["emilirdi"] == 3 and b["emildi"] == 0, b
    b = kopru.kalp_bilgisi(model_kare=0, sure_sn=5.0, izleme=False, istendi=True,
                           kume="GPU · YOLO11s", kuyruk=(0, None), simdi=simdi,
                           reddedilen=0, saat_farki=None, parca=(3, 1))
    assert "emilirdi" not in b and "emildi" not in b, b


def _acik_varsayilan_ayar(ad: str, anahtar: str) -> None:
    """1.4.5: varsayılan AÇIK anahtar — 0 kapatır; bozuk değer açık + uyarı; json'dan da."""
    import plaka
    eski = {k: os.environ.pop(k, None) for k in plaka.AYAR_ADLARI}
    try:
        assert ad in plaka.AYAR_ADLARI
        assert plaka.calisma_ayarlari()[0][anahtar] is True
        os.environ[ad] = "0"
        assert plaka.calisma_ayarlari()[0][anahtar] is False
        os.environ[ad] = "1"
        assert plaka.calisma_ayarlari()[0][anahtar] is True
        os.environ[ad] = "hayir"
        ayar, uyari = plaka.calisma_ayarlari()
        assert ayar[anahtar] is True and uyari, (ayar, uyari)
        os.environ.pop(ad, None)
        assert plaka.calisma_ayarlari({ad: "0"})[0][anahtar] is False
    finally:
        os.environ.pop(ad, None)
        for k, v in eski.items():
            if v is not None:
                os.environ[k] = v


def test_tek_karar_ayari() -> None:
    """1.4.5 A (sahibin kararı 22.11): bir geçiş = bir karar. Varsayılan AÇIK."""
    _acik_varsayilan_ayar("TEK_KARAR", "tek_karar")


def test_iz_onay_ayari() -> None:
    """1.4.5 B: tek karede görülen plakasız araç kart olmaz. Varsayılan AÇIK."""
    _acik_varsayilan_ayar("IZ_ONAY", "iz_onay")


def test_byte_esles_ayari() -> None:
    """1.4.5 C: ByteTrack eşleştirmesi (araç izcisi). Varsayılan AÇIK."""
    _acik_varsayilan_ayar("BYTE_ESLES", "byte_esles")


def test_parca_emme_ayari_kalkti() -> None:
    """1.4.5: PARCA_EMME (1.4.3 Emici) TEK_KARAR'a dönüştü — ad tanınmaz, okunmaz."""
    import plaka
    assert "PARCA_EMME" not in plaka.AYAR_ADLARI
    assert "parca_emme" not in plaka.calisma_ayarlari()[0]


def test_klip_ayari() -> None:
    """1.4.3 (1d): KLIP varsayılan 0 (kayıt yok); 1 açar; bozuk değer 0 + uyarı."""
    import plaka
    eski = {k: os.environ.pop(k, None) for k in plaka.AYAR_ADLARI}
    try:
        assert "KLIP" in plaka.AYAR_ADLARI
        assert plaka.calisma_ayarlari()[0]["klip"] is False
        os.environ["KLIP"] = "1"
        assert plaka.calisma_ayarlari()[0]["klip"] is True
        os.environ["KLIP"] = "evet"
        ayar, uyari = plaka.calisma_ayarlari()
        assert ayar["klip"] is False and uyari, (ayar, uyari)
        # kopru.json'dan da (kurulum sonrası sahibin açtığı yol).
        os.environ.pop("KLIP", None)
        assert plaka.calisma_ayarlari({"KLIP": "1"})[0]["klip"] is True
    finally:
        os.environ.pop("KLIP", None)
        for k, v in eski.items():
            if v is not None:
                os.environ[k] = v


def test_park_gorunur_ayari() -> None:
    """1.4.3 (sahip 19.11): PARK_GORUNUR varsayılan 0 (bugünkü gibi); 1 açar; bozuk 0 + uyarı."""
    import plaka
    eski = {k: os.environ.pop(k, None) for k in plaka.AYAR_ADLARI}
    try:
        assert "PARK_GORUNUR" in plaka.AYAR_ADLARI
        assert plaka.calisma_ayarlari()[0]["park_gorunur"] is False
        os.environ["PARK_GORUNUR"] = "1"
        assert plaka.calisma_ayarlari()[0]["park_gorunur"] is True
        os.environ["PARK_GORUNUR"] = "evet"
        ayar, uyari = plaka.calisma_ayarlari()
        assert ayar["park_gorunur"] is False and uyari, (ayar, uyari)
        os.environ.pop("PARK_GORUNUR", None)
        assert plaka.calisma_ayarlari({"PARK_GORUNUR": "1"})[0]["park_gorunur"] is True
    finally:
        os.environ.pop("PARK_GORUNUR", None)
        for k, v in eski.items():
            if v is not None:
                os.environ[k] = v


def test_kalp_govdesi_ve_reddedilen_sayaci() -> None:
    """
    kalp(bilgi) {"kalp": bilgi} gönderir (eski sunucu 400 der, köprü bunu
    beklenen sayar); bilgisiz çağrı eskisi gibi boş gövde. Kesin ret alan
    (giden.RED) her araç bir saat sayılır — 071'den sonra kalan kayıp yolu
    (şerit uyuşmazlığı, bozuk gövde) Gişe şeridinde görünsün.
    """
    _kopru_yuklu()
    import kopru
    import giden

    gorulen: list = []

    class Yanit:
        def __init__(self, kod, text=""):
            self.status_code = kod
            self.text = text
            self.headers = {}

    cevap = {"kod": 200, "text": '{"kalp":true}'}

    def post(url, json=None, headers=None, timeout=None):
        gorulen.append(json)
        return Yanit(cevap["kod"], cevap["text"])

    eski_post = kopru.requests.post
    eski_liste = list(kopru._reddedilenler)
    kopru.requests.post = post
    try:
        kopru.kalp({"surum": "1.4.3"})
        kopru.kalp()
        assert gorulen == [{"kalp": {"surum": "1.4.3"}}, {}], gorulen

        kopru._reddedilenler.clear()
        cevap.update(kod=409, text='{"hata":"x","kod":"SERIT_UYUSMAZ"}')
        assert kopru.gonder_olay({"islem_id": "a"}) == giden.RED
        cevap.update(kod=400, text='{"hata":"Geçersiz gövde."}')
        assert kopru.gonder_olay({"islem_id": "b"}) == giden.RED
        cevap.update(kod=503, text="")
        assert kopru.gonder_olay({"islem_id": "c"}) == giden.TEKRAR
        cevap.update(kod=200, text='{"ok":true,"karar":"ISTISNA","sebep":"REDDEDILDI"}')
        assert kopru.gonder_olay({"islem_id": "d"}) == giden.TAMAM
        simdi = time.monotonic()
        assert kopru.son_saat_reddedilen(simdi) == 2
        assert kopru.son_saat_reddedilen(simdi + 3601) == 0
    finally:
        kopru.requests.post = eski_post
        kopru._reddedilenler[:] = eski_liste

def test_gecit_hatasi_araci_dusurmez() -> None:
    """
    1.4.11: 402 (Supabase kotası aşıldı), 404 (işlev yok / yanlış yayım), 408 ve
    425 bizim işlevin cevabı DEĞİL, geçidin geçici hatası. Araç kutuda kalır,
    "reddedilen" sayılmaz; işlevin kendi 4xx cevabı eskisi gibi kesin rettir.
    """
    _kopru_yuklu()
    import giden
    import kopru

    class Yanit:
        def __init__(self, kod, text):
            self.status_code, self.text, self.headers = kod, text, {}

    cevap: list = []
    eski_post, eski_liste = kopru.requests.post, list(kopru._reddedilenler)
    kopru.requests.post = lambda *a, **k: cevap[-1]
    try:
        kopru._reddedilenler.clear()
        for kod in (402, 404, 408, 425):
            cevap.append(Yanit(kod, '{"code":"NOT_FOUND","message":"x"}'))
            assert kopru.gonder_olay({"islem_id": "a", "plaka": "34ABC123"}) == giden.TEKRAR, kod
            assert kopru.gonder_olay({"islem_id": "b", "okunamadi": True}) == giden.TEKRAR, kod
        assert kopru.son_saat_reddedilen(time.monotonic()) == 0
        for kod in (400, 405, 409, 413):
            cevap.append(Yanit(kod, '{"hata":"x"}'))
            assert kopru.gonder_olay({"islem_id": "c", "plaka": "34ABC123"}) == giden.RED, kod
    finally:
        kopru.requests.post = eski_post
        kopru._reddedilenler[:] = eski_liste


def test_elle_rtsp_adresi_dogrulanir() -> None:
    """
    Elle yazılan RTSP adresi rtsp:// ile başlamalı ve kare vermeli.

    Keşif kamerayı bulamayınca yazılan adres hiç denenmeden kabul ediliyordu.
    Hemen üstteki soru IP istediği için kişi çoğu kez yalnızca IP yazar;
    kırpma sayfası sonsuza dek kare bekliyordu.
    """
    import builtins
    import io as _io
    from contextlib import redirect_stdout
    import kesif
    import kurulum

    denenen: list[str] = []

    def dene(url):
        denenen.append(url)
        return (True, (2688, 1520)) if url.endswith("/dogru") else (False, None)

    eski = (builtins.input, kesif.dene)
    sira = ["192.168.50.20", "rtsp://admin:Gizli1@1.2.3.4:554/yanlis",
            "rtsp://admin:Gizli1@1.2.3.4:554/dogru"]
    builtins.input = lambda *a: sira.pop(0) if sira else ""
    kesif.dene = dene
    try:
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            sonuc = kurulum.elle_rtsp_sor()
        builtins.input = lambda *a: ""
        with redirect_stdout(_io.StringIO()):
            bos = kurulum.elle_rtsp_sor()
    finally:
        builtins.input, kesif.dene = eski
    cikti = yakala.getvalue()
    assert sonuc == ("rtsp://admin:Gizli1@1.2.3.4:554/dogru", (2688, 1520)), sonuc
    assert denenen == ["rtsp://admin:Gizli1@1.2.3.4:554/yanlis",
                       "rtsp://admin:Gizli1@1.2.3.4:554/dogru"], denenen
    assert "rtsp://" in cikti, cikti
    assert "Gizli1" not in cikti, "kamera şifresi ekrana yazıldı"
    assert bos is None


def _sahte_rtsp(mod: str, kapat_401: bool = False):
    """
    Küçük bir RTSP sunucusu: DESCRIBE'a kimlik ister, sonra doğrular.

    mod: "digest" | "digest_qop" | "basic" | "meydan_yok" (kimlik istemez) |
         "stale" (ilk kimlikli isteğe "nonce eskidi" der, yeni nonce verir) |
         "yol_meydan" (kökte ve başka yollarda kimlik İSTEMEZ, 404 der; yalnızca
         Dahua akış yolunda ister — 1.2.1'in kök sınamasının göremediği kamera).
    kapat_401: ilk 401'den sonra bağlantıyı kapatır (bazı kameralar böyle).
    Döndürür: (port, sayaç, durdur). sayaç["istekler"]: gelen her isteğin
    (yol, kimlikli mi) çifti, geliş sırasıyla.
    """
    import base64 as _b64
    import hashlib
    import re
    import socket
    import threading

    sifre = "Gizli@Sifre:1"
    realm = "Login to TEST"
    durum = {"nonce": "abc123nonce", "stale_verildi": False}
    sayac: dict = {"yetkili": 0, "istekler": []}
    meydan_yolu = "/cam/realmonitor?channel=1&subtype=0"
    sunucu = socket.socket()
    sunucu.bind(("127.0.0.1", 0))
    sunucu.listen(5)
    sunucu.settimeout(0.2)
    port = sunucu.getsockname()[1]
    dur = threading.Event()

    def md5(s: str) -> str:
        return hashlib.md5(s.encode("utf-8")).hexdigest()

    def dogru_mu(baslik: str) -> bool:
        if baslik.lower().startswith("basic "):
            return _b64.b64decode(baslik[6:]).decode("utf-8") == "admin:" + sifre
        p = dict(re.findall(r'(\w+)="?([^",]*)"?', baslik[7:]))
        nonce = durum["nonce"]
        ha1 = md5(f"{p.get('username')}:{realm}:{sifre}")
        ha2 = md5(f"DESCRIBE:{p.get('uri')}")
        if p.get("qop"):
            beklenen = md5(f"{ha1}:{nonce}:{p.get('nc')}:{p.get('cnonce')}:{p['qop']}:{ha2}")
        else:
            beklenen = md5(f"{ha1}:{nonce}:{ha2}")
        return (p.get("username") == "admin" and p.get("nonce") == nonce
                and p.get("response") == beklenen)

    def cevap(b, cseq: str, kod: int, ek: str = "") -> None:
        ad = {200: "OK", 401: "Unauthorized", 404: "Not Found"}[kod]
        b.sendall(f"RTSP/1.0 {kod} {ad}\r\nCSeq: {cseq}\r\n{ek}\r\n".encode("utf-8"))

    def isle(b) -> None:
        tampon = b""
        with b:
            b.settimeout(3)
            while True:
                try:
                    veri = b.recv(4096)
                except OSError:
                    return
                if not veri:
                    return
                tampon += veri
                while b"\r\n\r\n" in tampon:
                    istek, tampon = tampon.split(b"\r\n\r\n", 1)
                    satirlar = istek.decode("utf-8").split("\r\n")
                    basliklar = {s.split(":", 1)[0].strip().lower(): s.split(":", 1)[1].strip()
                                 for s in satirlar[1:] if ":" in s}
                    cseq = basliklar.get("cseq", "0")
                    yetki = basliklar.get("authorization")
                    # İstek satırı: "DESCRIBE rtsp://127.0.0.1:<port><yol> RTSP/1.0"
                    uri = satirlar[0].split(" ")[1] if " " in satirlar[0] else ""
                    yol = uri.split(f":{port}", 1)[1] if f":{port}" in uri else uri
                    sayac["istekler"].append((yol, bool(yetki)))
                    if mod == "meydan_yok":
                        cevap(b, cseq, 404)
                        continue
                    if mod == "yol_meydan" and yol != meydan_yolu:
                        # Korumasız kök / olmayan yol: kimliğe hiç bakmadan 404.
                        # Kimlikli bir istek buraya gelirse "geçti" sanılır — şifre
                        # yanlış olsa bile; testin yakaladığı hata tam bu.
                        cevap(b, cseq, 404)
                        continue
                    if not yetki:
                        if mod == "basic":
                            ek = f'WWW-Authenticate: Basic realm="{realm}"\r\n'
                        else:
                            qop = ', qop="auth"' if mod == "digest_qop" else ""
                            ek = (f'WWW-Authenticate: Digest realm="{realm}", '
                                  f'nonce="{durum["nonce"]}"{qop}\r\n')
                        cevap(b, cseq, 401, ek)
                        if kapat_401:
                            return
                        continue
                    sayac["yetkili"] += 1
                    if mod == "stale" and not durum["stale_verildi"]:
                        # Şifreye bakmadan: "nonce eskidi, şununla tekrar dene".
                        durum["stale_verildi"] = True
                        durum["nonce"] = "yeni456nonce"
                        cevap(b, cseq, 401, f'WWW-Authenticate: Digest realm="{realm}", '
                                            f'nonce="{durum["nonce"]}", stale=TRUE\r\n')
                        continue
                    # Kimlik doğruysa "/" yolu yok: 404 (yol_meydan'da akış var:
                    # 200). Yanlışsa yine 401.
                    if not dogru_mu(yetki):
                        cevap(b, cseq, 401)
                    else:
                        cevap(b, cseq, 200 if mod == "yol_meydan" else 404)

    def dongu() -> None:
        while not dur.is_set():
            try:
                b, _ = sunucu.accept()
            except OSError:
                continue
            threading.Thread(target=isle, args=(b,), daemon=True).start()
        sunucu.close()

    threading.Thread(target=dongu, daemon=True).start()
    return port, sayac, dur.set


def test_kamera_sifresi_tek_denemeyle_dogrulanir() -> None:
    """
    Şifre, şablon taramasından ÖNCE ve TEK bir kimlikli istekle sınanır.

    Tarama on yolu aynı şifreyle deniyor ve yanlış şifreyle yanlış yolu
    ayırt edemiyordu: tek bir yazım hatası on başarısız giriş demekti. Dahua
    beş, Hikvision yedi yanlıştan sonra hesabı kilitler; doğru şifreyle
    yeniden deneyen kişi de kilit sürerken "şifre yanlış" görüyordu.
    """
    import socket
    import kesif

    for mod in ("digest", "digest_qop", "basic"):
        for kapat in (False, True):
            port, sayac, durdur = _sahte_rtsp(mod, kapat)
            try:
                s = kesif.kimlik_dogrula("127.0.0.1", port, "admin", "Gizli@Sifre:1")
                assert s == "tamam" and sayac["yetkili"] == 1, (mod, kapat, s, sayac)
                sayac["yetkili"] = 0
                s = kesif.kimlik_dogrula("127.0.0.1", port, "admin", "yanlis")
                assert s == "yanlis" and sayac["yetkili"] == 1, (mod, kapat, s, sayac)
            finally:
                durdur()

    # "stale": şifre doğru ama nonce eskimiş. Bu YANLIŞ ŞİFRE DEĞİLDİR —
    # yanlış sayılsaydı doğru şifre reddedilir, kurulum boşuna takılırdı.
    for sifre, beklenen in (("Gizli@Sifre:1", "tamam"), ("yanlis", "yanlis")):
        port, sayac, durdur = _sahte_rtsp("stale")
        try:
            s = kesif.kimlik_dogrula("127.0.0.1", port, "admin", sifre)
            assert s == beklenen and sayac["yetkili"] == 2, (sifre, s, sayac)
        finally:
            durdur()

    # Kimlik istemeyen sunucu: bilinmiyor → bugünkü tarama aynen sürer.
    port, sayac, durdur = _sahte_rtsp("meydan_yok")
    try:
        assert kesif.kimlik_dogrula("127.0.0.1", port, "admin", "x") == "bilinmiyor"
        assert sayac["yetkili"] == 0
    finally:
        durdur()

    # Kapalı port da bilinmiyor; sihirbaz durmaz.
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    bos_port = s.getsockname()[1]
    s.close()
    assert kesif.kimlik_dogrula("127.0.0.1", bos_port, "admin", "x", zaman_asimi=1.0) == "bilinmiyor"


def _kamera_bilgisi(dogrulamalar: list[str], girdiler: list[str],
                    bulunan: list[str] | None = None, sorular: list[str] | None = None):
    """
    kurulum.kamera_bilgisi'ni ağsız koşar. `sorular` verilirse sorulan her
    sorunun metni oraya eklenir; seçilen IP'ler `secilen` olarak döner.
    """
    import builtins
    import io as _io
    from contextlib import redirect_stdout
    import kesif
    import kurulum

    taranan: list[str] = []
    kalan = list(dogrulamalar)
    sira = list(girdiler)
    secilen: list[str] = []

    def bul(ip, kullanici, sifre, port=554, bildir=None):
        taranan.append(sifre)
        return f"rtsp://{kullanici}:{sifre}@{ip}:{port}/x", "Dahua / Amcrest", (2688, 1520)

    def girdi(soru=""):
        if sorular is not None:
            sorular.append(soru)
        if not sira:
            raise EOFError                      # cevap kalmadı: sonsuz soru döngüsü olmasın
        return sira.pop(0)

    def dogrula(*a, **k):
        return kalan.pop(0)

    # Şifre sınaması iki adla da taklit edilir: kurulum hangisini çağırırsa
    # çağırsın test ağa çıkmaz (1.2.2 öncesi `kimlik_dogrula`, sonrası
    # `kimlik_dogrula_yollar`).
    adlar = ("kameralari_ara", "port_acik", "kimlik_dogrula", "kimlik_dogrula_yollar", "rtsp_bul")
    eski_input = builtins.input
    eski = {ad: getattr(kesif, ad, None) for ad in adlar}
    builtins.input = girdi
    kesif.kameralari_ara = lambda *a, **k: list(bulunan if bulunan is not None else ["10.0.0.5"])
    kesif.port_acik = lambda ip, *a, **k: secilen.append(ip) or True
    kesif.kimlik_dogrula = dogrula
    kesif.kimlik_dogrula_yollar = dogrula
    kesif.rtsp_bul = bul
    yakala = _io.StringIO()
    try:
        with redirect_stdout(yakala):
            try:
                sonuc = kurulum.kamera_bilgisi()
            except SystemExit as e:
                sonuc = ("cikis", str(e.code))
    finally:
        builtins.input = eski_input
        for ad, deger in eski.items():
            if deger is None:
                delattr(kesif, ad)
            else:
                setattr(kesif, ad, deger)
    return sonuc, taranan, yakala.getvalue(), secilen


def test_yanlis_kamera_sifresi_taramayi_baslatmaz() -> None:
    # Girdiler: kamera seçimi, kullanıcı, şifre, port; her yanlıştan sonra
    # kullanıcı (Enter = aynısı) ve şifre yeniden sorulur.
    # Üç FARKLI yanlış: tarama HİÇ başlamaz, kilit uyarısıyla durur.
    sonuc, taranan, cikti, _ = _kamera_bilgisi(
        ["yanlis"] * 3, ["1", "admin", "s1", "554", "", "s2", "", "s3"])
    assert taranan == [], taranan
    assert sonuc[0] == "cikis", sonuc
    assert "kilit" in (sonuc[1] + cikti).lower(), cikti
    # Yanlış, sonra doğru: tarama DOĞRU şifreyle ve bir kez.
    sonuc, taranan, cikti, _ = _kamera_bilgisi(
        ["yanlis", "tamam"], ["1", "admin", "s1", "554", "", "s2"])
    assert taranan == ["s2"], taranan
    assert str(sonuc[0]).startswith("rtsp://"), sonuc
    # Kamera doğrulamaya cevap vermiyorsa bugünkü tarama aynen.
    sonuc, taranan, _, _ = _kamera_bilgisi(["bilinmiyor"], ["1", "admin", "s1", "554"])
    assert taranan == ["s1"], taranan
    # Kontrol kurulumu ASLA tek başına durdurmaz: kişi aynı şifrede ısrar
    # ederse (Enter) tarama o şifreyle sürer. Kontrolün bir kameranın
    # tuhaflığı yüzünden yanılması, doğru şifreyle kurulumu kilitlememeli.
    sonuc, taranan, cikti, _ = _kamera_bilgisi(
        ["yanlis"], ["1", "admin", "s1", "554", "", ""])
    assert taranan == ["s1"], (taranan, cikti)
    assert str(sonuc[0]).startswith("rtsp://"), sonuc


def test_saat_farki() -> None:
    from email.utils import formatdate
    import gunluk

    simdi = time.time()
    f = gunluk.saat_farki(formatdate(simdi - 600, usegmt=True), simdi)
    assert f is not None and abs(f - 600) < 2, f          # bu bilgisayar İLERİ
    f = gunluk.saat_farki(formatdate(simdi + 300, usegmt=True), simdi)
    assert f is not None and abs(f + 300) < 2, f          # bu bilgisayar GERİ
    for bozuk in (None, "", "dün", "Mon, 99 Foo 2026"):
        assert gunluk.saat_farki(bozuk, simdi) is None, bozuk
    assert "10 dakika ileri" in gunluk.saat_farki_metni(600)
    assert "5 dakika geri" in gunluk.saat_farki_metni(-300)


def test_baglanti_testi_saat_farkini_yakalar() -> None:
    """
    Bağlantı testi bu bilgisayarın saatini sunucununkiyle karşılaştırır.

    Köprü her aracın zamanını BU bilgisayarın saatiyle damgalar ve ücret o
    damgadan hesaplanır. Saat beş dakikadan fazla ileriyse her giriş "ileri
    tarihli" kayda düşer, geriyse her araç fazla ücretlendirilir. Sihirbaz bunu
    hiç sınamıyor, kapanışta da yanlış cihazın (kameranın) saatini söylüyordu.
    """
    import io as _io
    import types
    from contextlib import redirect_stdout
    from email.utils import formatdate
    import kurulum

    class Yanit:
        def __init__(self, tarih, kod=400, metin=""):
            self.status_code = kod
            self.text = metin
            self.headers = {"Date": tarih} if tarih else {}

    ayar = {"WEBHOOK_URL": "https://x/functions/v1/kamera-webhook", "KAMERA_SECRET": "z" * 32}
    durumlar = (
        (formatdate(time.time() - 600, usegmt=True), False, "ileri"),
        (formatdate(time.time() + 600, usegmt=True), False, "geri"),
        (formatdate(time.time(), usegmt=True), True, None),
        (None, True, None),                       # başlık yoksa sınanamaz, durdurmaz
    )
    try:
        for tarih, beklenen, kelime in durumlar:
            m = types.ModuleType("requests")
            m.post = lambda *a, _t=tarih, json=None, **k: (
                Yanit(_t, 200, '{"okunamadi_destekli": true}')
                if (json or {}).get("okunamadi") else Yanit(_t))
            sys.modules["requests"] = m
            yakala = _io.StringIO()
            with redirect_stdout(yakala):
                ok = kurulum.baglanti_testi(ayar)
            cikti = yakala.getvalue()
            assert ok is beklenen, (tarih, cikti)
            if kelime:
                assert kelime in cikti and "saat" in cikti.lower(), cikti
    finally:
        sys.modules.pop("requests", None)


def test_baglanti_testi_eski_sunucuyu_yakalar() -> None:
    """
    1.3.0 köprüsü okuyamadığı aracı `okunamadi: true` ile gönderir. Eski
    kamera-webhook bu alanı tanımaz: istisna kaydı yazmaz, araç personele
    hiç düşmez. Sihirbaz bunu kurulum günü söylemeli — sahada değil.

    Yoklama `x-kamera-deneme` taşır ve ne plaka ne fotoğraf ne zaman içerir:
    güncel sunucu hiçbir şey yazmadan 200 döner, eski sunucu zamansız gövdeyi
    400 ile reddeder — iki durumda da kasada kayıt kalmaz.
    """
    import io as _io
    import types
    from contextlib import redirect_stdout
    import kurulum

    class Yanit:
        def __init__(self, kod, metin=""):
            self.status_code = kod
            self.text = metin
            self.headers = {}

    ayar = {"WEBHOOK_URL": "https://x/functions/v1/kamera-webhook", "KAMERA_SECRET": "z" * 32}
    durumlar = (
        ((200, '{"okunamadi_destekli": true}'), True),
        ((400, '{"hata": "Zaman damgası olmadan kabul edilmez."}'), False),   # eski sunucu
        ((200, "{}"), False),
        ((200, "html değil json"), False),
        ((503, '{"hata": "geçici"}'), False),
        (None, False),                                                       # ulaşılamadı
    )
    try:
        for cevap, beklenen in durumlar:
            istekler: list[tuple[dict, dict]] = []

            def post(adres, json=None, headers=None, timeout=None, _c=cevap):
                istekler.append((json or {}, headers or {}))
                if (json or {}).get("okunamadi"):
                    if _c is None:
                        raise OSError("ağ yok")
                    return Yanit(*_c)
                return Yanit(400)

            m = types.ModuleType("requests")
            m.post = post
            sys.modules["requests"] = m
            yakala = _io.StringIO()
            with redirect_stdout(yakala):
                ok = kurulum.baglanti_testi(ayar)
            cikti = yakala.getvalue()
            assert ok is beklenen, (cevap, cikti)
            yoklama = [i for i in istekler if i[0].get("okunamadi")]
            assert len(yoklama) == 1, istekler
            govde, basliklar = yoklama[0]
            assert basliklar.get("x-kamera-deneme") == "1", basliklar
            assert basliklar.get("x-kamera-secret") == "z" * 32, basliklar
            assert set(govde) == {"okunamadi"}, govde
            if beklenen:
                assert "okunamayan" in cikti.lower(), cikti
            else:
                assert "kamera-webhook" in cikti, cikti
    finally:
        sys.modules.pop("requests", None)

    # 1.3.0 plakayı bu bilgisayarda okur: hata metinleri artık bulut okumasını
    # (ANTHROPIC_API_KEY, "plaka okuma kapalı") anlatmamalı. Boş POST'ta 409
    # yalnızca şerit uyuşmazlığından gelir (_shared/serit.ts seritKarari).
    metinler = " ".join(kurulum.TESHIS.values())
    assert "ANTHROPIC" not in metinler and "okuma kapalı" not in metinler, metinler
    assert "şerid" in kurulum.TESHIS[409].lower(), kurulum.TESHIS[409]
    assert 503 in kurulum.TESHIS, kurulum.TESHIS


def test_kalp_saat_farkini_yazar() -> None:
    """Köprü de saat kaymasını yazar — saatte en çok bir kez, `durum` görsün."""
    from email.utils import formatdate
    import gunluk
    c = _kalp_ciktisi([400, 400], tarih=formatdate(time.time() - 600, usegmt=True))
    assert c.count(gunluk.SAAT_ISARETI) == 1, c
    assert "ileri" in c, c
    c = _kalp_ciktisi([400], tarih=formatdate(time.time(), usegmt=True))
    assert gunluk.SAAT_ISARETI not in c, c


def test_kalp_sunucu_dogrulandi_bir_kez() -> None:
    """
    Kabul edilen ilk kalp atışı BİR KEZ "sunucu bağlantısı doğrulandı" yazar.

    Kurulum sihirbazı bunu bekler: kamera bağlandıktan iki saniye sonra
    "çalışıyor" deniyordu; ilk kalp atışının cevabı (TLS + soğuk başlangıç)
    daha geç gelirse sunucunun reddi görülmeden kurulum "tamamlandı" oluyordu.
    """
    import gunluk
    c = _kalp_ciktisi([400, 400, 400])
    assert c.count(gunluk.SUNUCU_TAMAM_ISARETI) == 1, c
    c = _kalp_ciktisi([401])
    assert gunluk.SUNUCU_TAMAM_ISARETI not in c, c


def test_baslangic_sunucu_cevabini_bekler() -> None:
    import gunluk
    bugun = time.strftime("%d.%m")
    bas = f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———"
    kamera = f"{bugun} 09:00:01  [i] {gunluk.KAMERA_VAR_ISARETI}"
    ok, cikti = _baslangic([bas, kamera, f"{bugun} 09:00:02  [i] çalışıyor — 1 kare, 0 gönderim"])
    assert ok is False and "sunucu" in cikti.lower() and "✓" not in cikti, cikti
    ok, cikti = _baslangic([bas, kamera, f"{bugun} 09:00:03  [!] {gunluk.KALP_YOK_ISARETI}: ağ yok"])
    assert ok is False and "internet" in cikti.lower(), cikti


def _program_klasoru(ad: str, dosyalar: list[str]) -> str:
    klasor = os.path.join(tempfile.mkdtemp(), ad)
    os.makedirs(os.path.join(klasor, "_internal"))
    for d in dosyalar:
        with open(os.path.join(klasor, d), "w", encoding="utf-8"):
            pass
    return klasor


def _kisitla(klasor: str, donmus: bool = True):
    import io as _io
    from contextlib import redirect_stdout
    import kurulum

    komutlar: list[list[str]] = []
    eski = (kurulum.calistir, sys.executable, getattr(sys, "frozen", None))
    kurulum.calistir = lambda k: (komutlar.append(k), (True, ""))[1]
    sys.executable = os.path.join(klasor, "OtoparkKamera.exe")
    if donmus:
        sys.frozen = True                          # type: ignore[attr-defined]
    yakala = _io.StringIO()
    try:
        with redirect_stdout(yakala):
            sonuc = kurulum.program_klasorunu_kisitla()
    finally:
        kurulum.calistir, sys.executable = eski[0], eski[1]
        if eski[2] is None:
            if hasattr(sys, "frozen"):
                del sys.frozen                     # type: ignore[attr-defined]
        else:
            sys.frozen = eski[2]                   # type: ignore[attr-defined]
    return sonuc, komutlar, yakala.getvalue()


def test_program_klasoru_yalnizca_kendi_klasorumuzse_kisitlanir() -> None:
    """
    Görev SYSTEM olarak OtoparkKamera.exe'yi çalıştırıyor. Önerilen C:\\Otopark
    C:\\'den "Authenticated Users: Değiştir" devralır: o bilgisayardaki HERHANGİ
    bir hesap .exe'yi ya da _internal'daki bir DLL'i değiştirip bir sonraki
    açılışta SYSTEM olarak çalıştırabilirdi.

    Ama ASLA bizim olmayan bir klasöre dokunulmaz: program Masaüstü'ne ya da
    İndirilenler'e çıkarılmışsa o klasörü kısıtlamak, kişiyi kendi klasörünün
    dışında bırakırdı. Yalnızca adı OtoparkKamera olan ve içinde yalnızca
    paket dosyaları bulunan klasör kısıtlanır.
    """
    k = _program_klasoru("OtoparkKamera", ["OtoparkKamera.exe", "OKU-BENI.txt",
                                           "kurulum-kodu (1).txt", "kare.jpg", "desktop.ini"])
    sonuc, komutlar, cikti = _kisitla(k)
    assert sonuc is True and len(komutlar) == 1, (komutlar, cikti)
    c = komutlar[0]
    assert c[0] == "icacls" and c[1] == k and "/inheritance:r" in c, c
    for hak in ("*S-1-5-18:(OI)(CI)(F)", "*S-1-5-32-544:(OI)(CI)(F)",
                "*S-1-5-32-545:(OI)(CI)(RX)"):
        assert hak in c, (hak, c)

    for ad, dosyalar in (("OtoparkKamera", ["OtoparkKamera.exe", "Belgem.docx"]),
                         ("Masaüstü", ["OtoparkKamera.exe"]),
                         ("Downloads", ["OtoparkKamera.exe", "OKU-BENI.txt"])):
        k = _program_klasoru(ad, dosyalar)
        sonuc, komutlar, cikti = _kisitla(k)
        assert sonuc is False and komutlar == [], (ad, dosyalar, komutlar)
        assert "C:\\Otopark" in cikti, cikti

    # Sahada 2026-11-07 (1.3.1 kurulumu): 1.3.0'dan beri paketin kökünde
    # `lisanslar\` klasörü var (paketle.lisanslari_topla) ama izin listesinde
    # yoktu — HER 1.3.x kurulumunda klasör kısıtlanmadan kalıyordu.
    k = _program_klasoru("OtoparkKamera", ["OtoparkKamera.exe", "OKU-BENI.txt",   # + _internal
                                           "lisanslar"])
    sonuc, komutlar, cikti = _kisitla(k)
    assert sonuc is True and len(komutlar) == 1, (komutlar, cikti)

    # Kaynaktan çalışırken (paketlenmemiş) hiçbir şeye dokunulmaz.
    k = _program_klasoru("OtoparkKamera", ["OtoparkKamera.exe"])
    sonuc, komutlar, _ = _kisitla(k, donmus=False)
    assert sonuc is None and komutlar == [], komutlar


def test_gorev_kur_program_klasorunu_kisitlar() -> None:
    import io as _io
    from contextlib import redirect_stdout
    import kurulum

    cagri: list[int] = []
    eski = (kurulum.calistir, kurulum.baslangic_dogrula,
            kurulum.program_klasorunu_kisitla, getattr(sys, "frozen", None))
    kurulum.calistir = lambda k: (True, "")
    kurulum.baslangic_dogrula = lambda yon, **k: True
    kurulum.program_klasorunu_kisitla = lambda: cagri.append(1) or True
    try:
        sys.frozen = True                          # type: ignore[attr-defined]
        with redirect_stdout(_io.StringIO()):
            assert kurulum.gorev_kur(r"C:\ProgramData\Otopark\kopru-giris.json", "GIRIS")
    finally:
        kurulum.calistir, kurulum.baslangic_dogrula, kurulum.program_klasorunu_kisitla = eski[:3]
        if eski[3] is None:
            del sys.frozen                         # type: ignore[attr-defined]
        else:
            sys.frozen = eski[3]                   # type: ignore[attr-defined]
    assert cagri == [1], cagri


# ---------------------------------- 1.2.2: kamera hesabını kilitlememek ---
# Kurulum öncesi check-up (handoff 14): A köprü eski şifreyle durmadan dener,
# B yeniden kurulum o yüzden çıkmaza girer, C şifre sınaması yalnızca kökü
# soruyor, D kamera araması yanlış ağdan çıkıyor.

_DAHUA_YOLU = "/cam/realmonitor?channel=1&subtype=0"


def test_kamera_sifresi_kokte_meydan_yoksa_yolda_sinanir() -> None:
    """
    (C) Kamera kökte (`/`) şifre İSTEMİYORSA şifre akış yollarında sınanır —
    yine TEK kimlikli istekle.

    1.2.1 yalnızca kökü soruyordu. Kökte şifre istemeyen bir kamerada sonuç
    "bilinmiyor" oluyor ve tarama on yolu yazılan şifreyle deniyordu: tek bir
    yazım hatası on başarısız giriş, Dahua beşte kilitler. Her yolun İLK isteği
    şifresiz gider; şifre isteyen ilk yola tek kimlikli istek gider ve cevabı
    kesindir.
    """
    import kesif

    port, sayac, durdur = _sahte_rtsp("yol_meydan")
    try:
        # 1.2.1'in kök sınaması bu kamerada kör — kapatılan açık bu.
        assert kesif.kimlik_dogrula("127.0.0.1", port, "admin", "yanlis") == "bilinmiyor"
        assert sayac["yetkili"] == 0, sayac
        for kapat in (False, True):
            for sifre, beklenen in (("Gizli@Sifre:1", "tamam"), ("yanlis", "yanlis")):
                sayac["yetkili"] = 0
                sayac["istekler"].clear()
                s = kesif.kimlik_dogrula_yollar("127.0.0.1", port, "admin", sifre)
                assert s == beklenen and sayac["yetkili"] == 1, (sifre, s, sayac)
                # Kimlikli istek YALNIZCA şifre isteyen yola, en sonda, bir kez;
                # öncekilerin hepsi şifresiz ve ilk sorulan yer kök.
                ist = sayac["istekler"]
                assert ist[0] == ("/", False) and ist[-1] == (_DAHUA_YOLU, True), ist
                assert all(not y for _, y in ist[:-1]), ist
    finally:
        durdur()

    # Kökte şifre isteyen kamerada davranış 1.2.1 ile aynı: yalnızca kök.
    for mod in ("digest", "basic"):
        port, sayac, durdur = _sahte_rtsp(mod, kapat_401=True)
        try:
            for sifre, beklenen in (("Gizli@Sifre:1", "tamam"), ("yanlis", "yanlis")):
                sayac["yetkili"] = 0
                sayac["istekler"].clear()
                s = kesif.kimlik_dogrula_yollar("127.0.0.1", port, "admin", sifre)
                assert s == beklenen and sayac["yetkili"] == 1, (mod, sifre, s, sayac)
                assert {y for y, _ in sayac["istekler"]} == {"/"}, sayac["istekler"]
        finally:
            durdur()

    # Hiçbir yolda şifre istemeyen kamera: bilinmiyor, SIFIR kimlikli istek.
    port, sayac, durdur = _sahte_rtsp("meydan_yok")
    try:
        assert kesif.kimlik_dogrula_yollar("127.0.0.1", port, "admin", "x") == "bilinmiyor"
        assert sayac["yetkili"] == 0, sayac
        assert len(sayac["istekler"]) == 1 + len(kesif.RTSP_YOLLARI), sayac["istekler"]
    finally:
        durdur()


def test_kurulum_sifreyi_akis_yolunda_sinar() -> None:
    """
    (C) Sihirbaz da yol taramalı sınamayı kullanır: kökte şifre istemeyen
    kamerada yanlış şifre BİR başarısız girişle reddedilir ve soru geri gelir;
    yanlış şifreyle tarama hiç başlamaz.
    """
    import builtins
    import io as _io
    from contextlib import redirect_stdout
    import kesif
    import kurulum

    port, sayac, durdur = _sahte_rtsp("yol_meydan")
    sira = ["", "Gizli@Sifre:1"]          # kullanıcı (Enter = aynı), yeni şifre

    def girdi(*a):
        if not sira:
            raise EOFError
        return sira.pop(0)

    eski = builtins.input
    builtins.input = girdi
    yakala = _io.StringIO()
    try:
        with redirect_stdout(yakala):
            sonuc = kurulum.kamera_kimligi_dogrula(kesif, "127.0.0.1", port, "admin", "yanlis")
    finally:
        builtins.input = eski
        durdur()
    cikti = yakala.getvalue()
    assert sonuc == ("admin", "Gizli@Sifre:1"), (sonuc, cikti)
    assert "kabul etmedi" in cikti, cikti
    assert sayac["yetkili"] == 2, sayac          # bir yanlış + bir doğru


def test_rtsp_adresi_cozulur() -> None:
    """
    (A) Köprü kendi RTSP adresinden kameranın kimliğini geri çıkarır (şifre
    sınaması için). Sihirbaz kullanıcı adını ve şifreyi URL-kodlu yazar;
    '@' ya da ':' içeren bir şifre yanlış çözülürse köprü DOĞRU şifreyi
    "yanlış" sanar ve kendini on dakika bekletir.
    """
    import kesif

    for kullanici, sifre in (("admin", "Gizli@Sifre:1"), ("ad min", "p@ss:w/rd%1?#")):
        url = kesif.rtsp_adresi("10.0.0.5", kullanici, sifre, _DAHUA_YOLU)
        assert kesif.rtsp_parcala(url) == ("10.0.0.5", 554, kullanici, sifre, _DAHUA_YOLU), url
    assert kesif.rtsp_parcala("rtsp://admin:x@192.168.50.20:8554/stream1") == \
        ("192.168.50.20", 8554, "admin", "x", "/stream1")
    assert kesif.rtsp_parcala("rtsp://admin:x@10.0.0.5") == ("10.0.0.5", 554, "admin", "x", "/")
    # Kimliksiz ya da anlaşılmaz adres: sınanacak kimlik yok → None. Kimliksiz
    # bir DESCRIBE'a boş kimlikle cevap vermek kendi başına başarısız giriş olurdu.
    for adres in ("rtsp://10.0.0.5:554/x", "rtsp://stub/1", "rtsp://:x@10.0.0.5/",
                  r"C:\video.mp4", "http://a:b@10.0.0.5/x", "",
                  "rtsp://a:b@10.0.0.5:99999/x"):
        assert kesif.rtsp_parcala(adres) is None, adres


def test_kopru_sifreyi_kendi_akis_yolunda_sinar() -> None:
    """
    (A) Köprünün şifre sınaması KENDİ adresinin yolunda ve çözülmüş kimlikle
    yapılır; kimliksiz adreste hiç yapılmaz; sınama patlarsa köprü ölmez
    ("bilinmiyor" = bugünkü gibi bağlanmayı dene).
    """
    _kopru_yuklu()
    import kesif
    import kopru

    cagri: list = []
    eski = kesif.kimlik_dogrula

    def sahte(*a, **k):
        cagri.append((a, k))
        return "yanlis"

    kesif.kimlik_dogrula = sahte
    try:
        url = kesif.rtsp_adresi("10.0.0.5", "admin", "Gizli@Sifre:1", _DAHUA_YOLU)
        assert kopru.kamera_sifresi_kontrol(url) == "yanlis"
        assert cagri == [(("10.0.0.5", 554, "admin", "Gizli@Sifre:1"),
                          {"yol": _DAHUA_YOLU})], cagri
        cagri.clear()
        assert kopru.kamera_sifresi_kontrol("rtsp://10.0.0.5:554/x") == "bilinmiyor"
        assert cagri == [], cagri

        def patla(*a, **k):
            raise OSError("ağ yok")

        kesif.kimlik_dogrula = patla
        assert kopru.kamera_sifresi_kontrol(url) == "bilinmiyor"
    finally:
        kesif.kimlik_dogrula = eski


def test_durum_kamera_sifresi_reddedildi() -> None:
    """
    (A) Köprü kameranın şifreyi reddettiğini yazdıysa `durum` bunu AYRICA ve ne
    yapılacağıyla söyler. "KAMERA YOK — fişi kontrol edin" kişiyi yanlış yere
    gönderirdi; doğrusu programı açıp 'Yeniden kur' demek.
    """
    import gunluk
    bugun = time.strftime("%d.%m")
    bas = f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———"
    var = f"{bugun} 09:00:01  [i] {gunluk.KAMERA_VAR_ISARETI}"
    kopma = f"{bugun} 09:30:00  [!] {gunluk.KARE_YOK_ISARETI}, yeniden bağlanılıyor"
    red = f"{bugun} 09:30:03  [!] {gunluk.SIFRE_RED_ISARETI} — 10 dakika sonra yeniden denenecek"
    ok, cikti = _durum_senaryosu([bas, var, kopma, red])
    assert ok is False, cikti
    assert "KAMERA ŞİFRESİ REDDEDİLDİ" in cikti and "Yeniden kur" in cikti, cikti
    assert "KAMERA YOK" not in cikti, cikti
    # Sonradan kamera döndüyse geçmiş demektir.
    ok, cikti = _durum_senaryosu(
        [bas, red, f"{bugun} 09:40:04  [i] {gunluk.KAMERA_VAR_ISARETI} (yeniden)"])
    assert ok is True, cikti
    # Şifre reddi olmayan kopma hâlâ KAMERA YOK.
    ok, cikti = _durum_senaryosu([bas, var, kopma])
    assert ok is False and "KAMERA YOK" in cikti and "ŞİFRESİ" not in cikti, cikti


def test_baslangic_kamera_sifresi_reddedildi() -> None:
    """(A) Sihirbazın son adımı da aynı cümleyi söyler ve başarı saymaz."""
    import gunluk
    bugun = time.strftime("%d.%m")
    ok, cikti = _baslangic([
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:00:01  [!] {gunluk.SIFRE_RED_ISARETI} — 10 dakika sonra yeniden denenecek",
    ])
    assert ok is False and "✓" not in cikti, cikti
    assert "ŞİFRESİ REDDEDİLDİ" in cikti and "Yeniden kur" in cikti, cikti


def _main_eski_kopru(kamera: BaseException | None = None, olustur_ok: bool = True,
                     gorev_var: bool = True):
    """
    kurulum.main()'i ağsız ve görev kurmadan koşar (ORTAK şeridi). schtasks
    komutları ve kamera adımı ("KAMERA") geliş sırasıyla kaydedilir.
    """
    import io as _io
    from contextlib import redirect_stdout
    import kurulum

    olaylar: list = []

    def sahte_calistir(komut):
        olaylar.append(tuple(komut))
        if komut[:2] == ["schtasks", "/query"]:
            return gorev_var, ""
        if komut[:2] == ["schtasks", "/create"]:
            return olustur_ok, "" if olustur_ok else "Erişim engellendi."
        return True, ""

    def kamera_adimi():
        olaylar.append("KAMERA")
        if kamera is not None:
            raise kamera
        return "rtsp://admin:x@10.0.0.5:554/x", (2688, 1520)

    taklit = dict(
        WINDOWS=True,
        bagimliliklar_tamam=lambda: True,
        yonetici_mi=lambda: True,
        mevcut_kimlik_sor=lambda: {"WEBHOOK_URL": "https://p/functions/v1/kamera-webhook",
                                   "KAMERA_SECRET": "x" * 64, "YON": "ORTAK",
                                   "KIRPMA_ALAN": "1,1;9,1;9,9", "KAPI_ALANI": "1,5;9,5;9,9"},
        kimligi_sakla=lambda a: "",
        baglanti_testi=lambda a: True,
        kamera_bilgisi=kamera_adimi,
        kirpma_ve_esikler=lambda r, mevcut=None: (
            setattr(_main_eski_kopru, "mevcut", mevcut), {"KIRPMA": ""})[1],
        ayari_yaz=lambda a: r"C:\ProgramData\Otopark\kopru-ortak.json",
        guc_ayarlari=lambda: None,
        program_klasorunu_kisitla=lambda: None,
        baslangic_dogrula=lambda yon, **k: True,
        calistir=sahte_calistir,
    )
    eski = {ad: getattr(kurulum, ad) for ad in taklit}
    for ad, deger in taklit.items():
        setattr(kurulum, ad, deger)
    yakala = _io.StringIO()
    try:
        with redirect_stdout(yakala):
            try:
                sonuc = kurulum.main()
            except (SystemExit, KeyboardInterrupt) as e:
                sonuc = type(e).__name__
    finally:
        for ad, deger in eski.items():
            setattr(kurulum, ad, deger)
    return sonuc, olaylar, yakala.getvalue()


def test_yeniden_kurulum_kayitli_alanlari_sayfaya_verir() -> None:
    """1.4.3: Yeniden kur, bugünkü KIRPMA_ALAN / KAPI_ALANI'yı kırpma sayfasına taşır."""
    _main_eski_kopru.mevcut = None
    sonuc, _olaylar, cikti = _main_eski_kopru()
    assert sonuc == 0, cikti
    assert _main_eski_kopru.mevcut == ("1,1;9,1;9,9", "1,5;9,5;9,9"), _main_eski_kopru.mevcut


def test_yeniden_kurulum_eski_kopruyu_duraklatir() -> None:
    """
    (B) Sihirbaz yeniden çalıştırılınca o şeridin ESKİ köprüsü kamera adımından
    ÖNCE durdurulur; kurulum yeni görevi kurmadan biterse eskisi yeniden
    başlatılır.

    Eski köprü ancak 5. adımda duruyordu. Kameranın şifresi değiştiği için
    sihirbaz açıldıysa, eski köprü 2.-3. adımlar boyunca eski şifreyle girişi
    deniyor ve kamerayı kilitli tutuyordu: sihirbazın şifre sınaması üç kez
    reddediliyor, "30 dakika bekleyin" deniyor, beklemek de işe yaramıyordu —
    schtasks bilmeden çıkışı yoktu. Öte yandan yarıda kalan bir kurulum, şeridi
    karanlıkta bırakmamalı. Başka şeritlere hiç dokunulmaz.
    """
    ad = "Otopark Kamera Koprusu (ORTAK)"
    durdur = ("schtasks", "/end", "/tn", ad)
    baslat = ("schtasks", "/run", "/tn", ad)

    def komut_turu(olaylar, tur):
        return [i for i, o in enumerate(olaylar) if o != "KAMERA" and o[1] == tur]

    def baska_serit(olaylar):
        return [o for o in olaylar if o != "KAMERA" and "/tn" in o
                and o[o.index("/tn") + 1] != ad]

    # Başarılı yeniden kurulum: eski köprü kamera adımından önce durur; sonda
    # yalnızca YENİ görev başlatılır — bir kez, oluşturulduktan sonra.
    sonuc, olaylar, cikti = _main_eski_kopru()
    assert sonuc == 0, cikti
    assert durdur in olaylar[:olaylar.index("KAMERA")], olaylar
    calis = komut_turu(olaylar, "/run")
    assert len(calis) == 1 and calis[0] > komut_turu(olaylar, "/create")[0], olaylar
    assert not baska_serit(olaylar), olaylar

    # Kamera adımında bırakıldı (sys.exit) ya da Ctrl+C: yeni görev yok →
    # eski köprü yeniden başlar.
    for hata in (SystemExit("  Kurulum durduruldu."), KeyboardInterrupt()):
        sonuc, olaylar, cikti = _main_eski_kopru(kamera=hata)
        assert sonuc == type(hata).__name__, (sonuc, cikti)
        assert durdur in olaylar[:olaylar.index("KAMERA")], olaylar
        assert not komut_turu(olaylar, "/create"), olaylar
        assert olaylar[-1] == baslat, olaylar
        assert not baska_serit(olaylar), olaylar

    # Görev oluşturulamadı: eski tanım yerinde → eski köprü yeniden başlar.
    sonuc, olaylar, cikti = _main_eski_kopru(olustur_ok=False)
    assert sonuc == 1, cikti
    assert olaylar[-1] == baslat and len(komut_turu(olaylar, "/run")) == 1, olaylar
    assert komut_turu(olaylar, "/run")[0] > komut_turu(olaylar, "/create")[0], olaylar

    # İlk kurulum (görev yok): hiçbir şey durdurulmaz ya da başlatılmaz.
    sonuc, olaylar, _ = _main_eski_kopru(kamera=SystemExit("x"), gorev_var=False)
    assert durdur not in olaylar and baslat not in olaylar, olaylar


def test_kamera_aramasi_her_agdan_gider() -> None:
    """
    (D) Kamera araması bilgisayarın HER ağından ayrı ayrı gönderilir.

    Tek gönderimde ağı Windows rota ölçüsüne göre seçiyordu: kamera 100 Mbps
    kabloda, internet Wi-Fi'de olunca arama Wi-Fi'den çıkıp kameraya hiç
    ulaşmıyordu. Bir ağın hata vermesi ötekileri durdurmamalı; hiç ağ
    bulunamazsa (ya da hiçbirinden gidemezse) bugünkü tek gönderime düşülür.
    """
    import socket
    import kesif

    if not hasattr(kesif, "_udp_soketi") or not hasattr(kesif, "yerel_ipv4"):
        raise AssertionError("kesif._udp_soketi / yerel_ipv4 yok — arama ağ başına "
                             "gönderilmiyor (test gerçek ağa çıkmasın diye durdu)")

    class SahteSoket:
        def __init__(self, bozuk: set[str], cevap_veren: dict[str, str]):
            self.olaylar: list[tuple] = []
            self.arayuz: str | None = None
            self.bozuk, self.cevap_veren = bozuk, cevap_veren
            self.gelen: list[tuple[str, int]] = []

        def setsockopt(self, seviye, ad, deger):
            if seviye == socket.IPPROTO_IP and ad == socket.IP_MULTICAST_IF:
                self.arayuz = socket.inet_ntoa(deger)
                self.olaylar.append(("arayuz", self.arayuz))

        def settimeout(self, t):
            pass

        def sendto(self, veri, adres):
            if self.arayuz in self.bozuk:
                raise OSError("Ağa ulaşılamıyor")
            self.olaylar.append(("gonder", self.arayuz, adres))
            if self.arayuz in self.cevap_veren:
                self.gelen.append((self.cevap_veren[self.arayuz], 3702))

        def recvfrom(self, n):
            if self.gelen:
                return b"<cevap/>", self.gelen.pop(0)
            time.sleep(0.02)
            raise socket.timeout()

        def close(self):
            pass

    grup = ("239.255.255.250", 3702)
    eski = (kesif._udp_soketi, kesif.yerel_ipv4)
    try:
        # Üç ağ: biri hata veriyor, ikisinden gidiyor; kamera kablodaki ağda.
        s = SahteSoket({"192.168.1.10"}, {"10.77.0.10": "10.77.0.20"})
        kesif._udp_soketi = lambda: s
        kesif.yerel_ipv4 = lambda: ["192.168.1.10", "10.77.0.10", "172.20.0.1"]
        assert kesif.kameralari_ara(saniye=0.3) == ["10.77.0.20"], s.olaylar
        gonderim = [o for o in s.olaylar if o[0] == "gonder"]
        assert gonderim == [("gonder", "10.77.0.10", grup), ("gonder", "172.20.0.1", grup)], s.olaylar

        # Ağ listesi boş: bugünkü gibi tek gönderim, varsayılan ağdan.
        s = SahteSoket(set(), {})
        kesif._udp_soketi = lambda: s
        kesif.yerel_ipv4 = lambda: []
        kesif.kameralari_ara(saniye=0.1)
        assert s.olaylar == [("arayuz", "0.0.0.0"), ("gonder", "0.0.0.0", grup)], s.olaylar

        # Hiçbir ağdan gidemedi: varsayılan ağa geri dönülüp bir kez gönderilir.
        s = SahteSoket({"192.168.1.10"}, {})
        kesif._udp_soketi = lambda: s
        kesif.yerel_ipv4 = lambda: ["192.168.1.10"]
        kesif.kameralari_ara(saniye=0.1)
        assert s.olaylar[-2:] == [("arayuz", "0.0.0.0"), ("gonder", "0.0.0.0", grup)], s.olaylar
    finally:
        kesif._udp_soketi, kesif.yerel_ipv4 = eski


def test_birden_cok_cihaz_cevap_verirse_varsayilan_secilmez() -> None:
    """
    (D) Aramaya birden çok cihaz cevap verirse Enter hiçbirini seçmez.

    Enter = "1" iken site Wi-Fi'sindeki başka bir ONVIF cihazı (kayıt cihazı,
    başka kamera) listenin başına düşerse kameranın şifresi ONA denenirdi.
    Tek cihaz cevap verdiyse Enter onu seçer, bugünkü gibi.
    """
    sorular: list[str] = []
    _, _, cikti, secilen = _kamera_bilgisi(
        ["tamam"], ["", "2", "admin", "s1", "554"],
        bulunan=["192.168.1.30", "192.168.50.20"], sorular=sorular)
    assert secilen == ["192.168.50.20"], (secilen, cikti)
    secim = [s for s in sorular if "Numara" in s]
    assert len(secim) == 2 and not any("[1]" in s for s in secim), sorular

    _, _, cikti, secilen = _kamera_bilgisi(
        ["tamam"], ["", "admin", "s1", "554"], bulunan=["192.168.50.20"])
    assert secilen == ["192.168.50.20"], (secilen, cikti)


# ------------------------------------------- testler makineye dokunmaz ---

def test_alt_surecler_programdata_devralmaz() -> None:
    """
    Bu dosyada alt süreç başlatan her fonksiyon PROGRAMDATA'yı geçici bir
    klasöre çevirir.

    Köprü ayarını da kaydını da %PROGRAMDATA%\\Otopark altında arar. Ortamı
    `os.environ`den kurup PROGRAMDATA'yı devralan bir alt süreç, testi
    çalıştıran makinenin GERÇEK klasörünü görür: `kopru.main()` oradaki kayıt
    dosyasına yazar, ayarsız bir içe aktarma da oradaki `kopru.json`u okur.
    """
    import ast

    with open(os.path.abspath(__file__), encoding="utf-8") as f:
        agac = ast.parse(f.read())
    eksik = []
    for fn in ast.walk(agac):
        if not isinstance(fn, ast.FunctionDef):
            continue
        dugumler = list(ast.walk(fn))
        baslatir = any(
            isinstance(d, ast.Call) and isinstance(d.func, ast.Attribute)
            and d.func.attr == "run" and isinstance(d.func.value, ast.Name)
            and d.func.value.id == "subprocess"
            for d in dugumler)
        cevirir = any(
            isinstance(d, ast.Dict) and any(
                isinstance(k, ast.Constant) and k.value == "PROGRAMDATA"
                for k in d.keys)
            for d in dugumler)
        if baslatir and not cevirir:
            eksik.append(fn.name)
    assert not eksik, f"PROGRAMDATA'yı devralan alt süreç: {eksik}"


def _tuzaktakiler(tuzak: str) -> list[str]:
    return sorted(os.path.relpath(os.path.join(kok, ad), tuzak)
                  for kok, _, dosyalar in os.walk(tuzak) for ad in dosyalar)


def test_durum_plaka_okuyucu_satiri() -> None:
    """
    1.3.0: "Plaka okuma:" satırı okuyucunun hâlini kayıttan okur (bu
    başlangıçtan beri SON söz). Okuyucu çalışmıyorsa araçlar personele gider —
    araç kaybolmaz ama her araç insana düşer: sağlık KIRMIZI.
    """
    import durum
    import gunluk
    bugun = time.strftime("%d.%m")
    bas = f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———"
    eski = f"{bugun} 08:00:00  [i] {gunluk.PLAKA_HAZIR_ISARETI} (1 iş parçacığı)"
    assert durum.plaka_durumu([bas]) == (None, False)
    assert durum.plaka_durumu([eski, bas]) == (None, False)          # önceki başlangıç sayılmaz
    m, bozuk = durum.plaka_durumu([bas, f"{bugun} 09:00:01  [i] {gunluk.PLAKA_HAZIR_ISARETI} (1 iş parçacığı)"])
    assert "hazır" in m and bozuk is False, m
    m, bozuk = durum.plaka_durumu([bas, f"{bugun} 09:00:01  [!] {gunluk.OKUYUCU_BOZUK_ISARETI}: "
                                        "model dosyası bulunamadı: x — araçlar personele gidecek"])
    assert "çalışmıyor" in m and "model dosyası bulunamadı" in m and bozuk is True, m
    m, bozuk = durum.plaka_durumu([bas, f"{bugun} 09:00:01  [i] {gunluk.PLAKA_KAPALI_ISARETI} (PLAKA_BUL=0)"])
    assert "kapalı" in m and bozuk is True, m
    # 1.4.3: bozulan okuyucu yeniden denenip döndüyse SON söz o: sağlık yeşil.
    m, bozuk = durum.plaka_durumu([bas, f"{bugun} 09:00:01  [!] {gunluk.OKUYUCU_BOZUK_ISARETI}: x",
                                   f"{bugun} 09:01:01  [i] {gunluk.OKUYUCU_DONDU_ISARETI}"])
    assert "hazır" in m and "yeniden" in m and bozuk is False, m

    calisiyor = f"{bugun} 09:05:00  [i] çalışıyor — 900 kare, 0 gönderim"
    ok, cikti = _durum_senaryosu([bas, f"{bugun} 09:00:01  [!] {gunluk.OKUYUCU_BOZUK_ISARETI}: x",
                                  f"{bugun} 09:00:02  [i] {gunluk.KAMERA_VAR_ISARETI}", calisiyor])
    assert ok is False and "PLAKA OKUYUCU ÇALIŞMIYOR" in cikti and "Plaka okuma  : " in cikti, cikti
    ok, cikti = _durum_senaryosu([bas, f"{bugun} 09:00:01  [i] {gunluk.PLAKA_HAZIR_ISARETI} (1)",
                                  f"{bugun} 09:00:02  [i] {gunluk.KAMERA_VAR_ISARETI}", calisiyor])
    assert ok is True and "Plaka okuma  : hazır" in cikti, cikti


def test_durum_arac_izleme_satiri() -> None:
    """
    1.4.0: "Araç izleme:" satırı izlemenin hâlini kayıttan okur (bu
    başlangıçtan beri SON söz). Kapalıysa köprü 1.3.4 geçiş kuralıyla sürer —
    hata değil, sağlık kırmızı OLMAZ. "Bugün" satırı giriş / çıkış / otopark
    içi hareket sayılarını gösterir. İzleme olayları kameranın görüntü
    verdiğinin kanıtıdır (KAMERA YOK gösterilmez).
    """
    import durum
    import gunluk
    bugun = time.strftime("%d.%m")
    bas = f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———"
    acik = f"{bugun} 09:00:01  [i] {gunluk.TAKIP_ACIK_ISARETI} (kapı alanı var)"
    assert durum.takip_durumu([bas]) is None
    assert durum.takip_durumu([acik, bas]) is None                   # önceki başlangıç sayılmaz
    assert durum.takip_durumu([bas, acik]) == "açık (kapı alanı var)"
    m = durum.takip_durumu([bas, f"{bugun} 09:00:01  [i] {gunluk.TAKIP_KAPALI_ISARETI} "
                                 "(TAKIP=0) — 1.3.4 geçiş kuralı"])
    assert "kapalı" in m and "TAKIP=0" in m and "1.3.4" in m, m
    m = durum.takip_durumu([bas, acik, f"{bugun} 10:00:00  [!] {gunluk.TAKIP_KAPANDI_ISARETI} "
                                       "— 1.3.4 geçiş kuralı"])
    assert "kapandı" in m and "1.3.4" in m, m

    satirlar = [bas, acik,
                f"{bugun} 09:10:00  [i] {gunluk.GIRDI_ISARETI} (iz 3, 4 görünüm) — 1 plaka gönderiliyor",
                f"{bugun} 09:20:00  [i] {gunluk.GIRDI_ISARETI} (iz 5, 6 görünüm) — 1 personele gönderiliyor",
                f"{bugun} 09:30:00  [i] {gunluk.CIKTI_ISARETI} (iz 3, 9 görünüm) — 1 plaka gönderiliyor",
                f"{bugun} 09:31:00  [i] {gunluk.CIKTI_ISARETI} — {gunluk.YON_DISI_ISARETI} (iz 8)",
                f"{bugun} 09:40:00  [i] {gunluk.ICERIDE_ISARETI} (iz 7)",
                f"{bugun} 09:41:00  [i] {gunluk.ICERIDE_ISARETI} (iz 9)",
                f"{bugun} 09:42:00  [i] {gunluk.KAPIDA_BEKLIYOR_ISARETI} (iz 9)"]
    assert durum.izleme_ozet(satirlar) == (2, 1, 2, 1), durum.izleme_ozet(satirlar)

    kopuk = f"{bugun} 09:00:05  [!] {gunluk.KARE_YOK_ISARETI}, yeniden bağlanılıyor"
    for iyi in (f"{bugun} 09:10:00  [i] {gunluk.GIRDI_ISARETI} (iz 3, 4 görünüm) — gönderim yok",
                f"{bugun} 09:10:00  [i] {gunluk.ICERIDE_ISARETI} (iz 7)",
                f"{bugun} 09:10:00  [i] {gunluk.GERI_DONDU_ISARETI} (iz 7)",
                f"{bugun} 09:10:00  [i] {gunluk.KAPISIZ_ISARETI} (iz 7, 2 görünüm) — gönderim yok",
                # 1.4.1: tek karede görülen araç da görüntüden doğar.
                f"{bugun} 09:10:00  [i] {gunluk.TEK_KARE_ISARETI} (iz 7, 1 görünüm) — "
                "1 personele gönderiliyor"):
        assert durum.kamera_kopuk([kopuk, iyi]) is False, iyi

    calisiyor = f"{bugun} 09:50:00  [i] çalışıyor — 900 kare, 0 gönderim"
    ok, cikti = _durum_senaryosu(satirlar + [f"{bugun} 09:00:02  [i] {gunluk.KAMERA_VAR_ISARETI}",
                                             calisiyor])
    assert ok is True, cikti
    assert "Araç izleme  : açık (kapı alanı var)" in cikti, cikti
    assert "2 giriş, 1 çıkış, 2 otopark içi hareket" in cikti, cikti
    assert "kapıda bekleyen: 1" in cikti, cikti


def test_yerel_kipirti_kucuk_hareketi_gorur() -> None:
    """
    1.4.2 (A1): sahada gece hareket eden araçta bütün kırpıntının ortalama
    farkı 0.27 (durgunken 0.04) — DURGUN_ESIGI (≥ 2.0) hiç aşılmıyordu.
    Yerel kıpırtı = 16×15 px yamaların (160×120 gri) en büyük ortalama farkı:
    küçük bir araç onu aşar, hafif gürültü aşmaz.
    """
    _kopru_yuklu()
    import numpy as np
    import kopru
    a = np.full((120, 160), 100, np.uint8)
    b = a.copy()
    b[40:50, 64:76] = 220                                    # küçük araç belirdi
    assert kopru.fark(a, b) < 2.0, kopru.fark(a, b)
    assert kopru.yerel_kipirti(a, b) >= 2.0, kopru.yerel_kipirti(a, b)
    r = np.random.default_rng(0)
    g1 = (a + r.integers(0, 3, a.shape)).astype(np.uint8)
    g2 = (a + r.integers(0, 3, a.shape)).astype(np.uint8)
    assert kopru.yerel_kipirti(g1, g2) < 2.0, kopru.yerel_kipirti(g1, g2)
    assert kopru.yerel_kipirti(None, a) == 0.0
    assert kopru.yerel_kipirti(a, a[:60]) == 0.0              # şekil değişti (kamera)
    assert kopru.yerel_kipirti(a, a.copy()) == 0.0


def test_model_karesi_istegi() -> None:
    """
    1.4.2: izleme döngüsü modellere ne zaman kare verir — tek fonksiyon, her
    koşul tek tek. `degisti` (aracın / kapı alanının pikselleri SON MODEL
    karesinden beri değişti) A1'in yerel tetiğiyle çoğu durumda örtüşür, ama
    kare başına ~1 px'ten yavaş sürünen aracı yalnızca o yakalar — sahibin
    kararı (2026-11-14): güvenli yol, kalır.
    """
    _kopru_yuklu()
    import kopru

    class Izci:
        def __init__(self, istiyor=False, degisti=False):
            self.i, self.d = istiyor, degisti

        def kare_istiyor(self):
            return self.i

        def degisti(self, gri):
            return self.d

    eski = float("-inf")
    sessiz = dict(simdi=100.0, son_kipirti=eski, son_yerel=eski, son_kare_t=99.5)
    assert not kopru.model_karesi_istenir(Izci(), None, **sessiz)
    assert kopru.model_karesi_istenir(Izci(istiyor=True), None, **sessiz)
    assert kopru.model_karesi_istenir(Izci(degisti=True), None, **sessiz)
    assert kopru.model_karesi_istenir(Izci(), None, **dict(sessiz, son_kipirti=98.0))
    assert kopru.model_karesi_istenir(Izci(), None, **dict(sessiz, son_yerel=98.0))
    assert not kopru.model_karesi_istenir(
        Izci(), None, **dict(sessiz, son_kipirti=100.0 - kopru.KUYRUK_SN))
    assert kopru.model_karesi_istenir(
        Izci(), None, **dict(sessiz, son_kare_t=100.0 - kopru.YOKLAMA_SN))


def test_her_izleme_olayinin_kopruda_adi_var() -> None:
    """
    1.4.2 (A2): izcinin verebileceği HER olay türü köprünün iki yerinde de
    tanınır — canlı döngü (gönderilen / yalnız kayda yazılan) ve `--plaka`.
    Biri eksik kalırsa `olay_adlari[olay.tur]` KeyError verir ve köprü düşer.
    """
    _kopru_yuklu()
    import kopru
    import takip
    canli = set(kopru.OLAY_ADLARI) | set(kopru.YALNIZ_KAYIT)
    assert set(takip.OLAY_TURLERI) <= canli, set(takip.OLAY_TURLERI) - canli
    assert set(takip.OLAY_TURLERI) <= set(kopru.PLAKA_OLAY_ADLARI), \
        set(takip.OLAY_TURLERI) - set(kopru.PLAKA_OLAY_ADLARI)
    assert "KAPIDA_KAYBOLDU" in kopru.OLAY_ADLARI      # gönderilir (personele)


def test_kararsiz_iz_satiri() -> None:
    """
    1.4.2 (A2): kararsız biten iz kayda TEK satır yazar — yer, görünüm, en iyi
    araç puanı, plaka görüldü mü. Plakanın kendisi kayda YAZILMAZ.
    """
    _kopru_yuklu()
    import gunluk
    import kopru
    import okuma
    import plaka
    import takip

    class Iz:
        id, gorunum_no = 7, 3
        gecis = okuma.Gecis(1, None, plaka.Oylama())

    iz = Iz()
    iz.gecis.arac_max = 0.4567
    s = kopru.kararsiz_satiri(iz, "kapı")
    assert s.startswith(f"[i] {gunluk.KARARSIZ_ISARETI} (iz 7"), s
    assert "yer kapı" in s and "3 görünüm" in s and "araç 0.46" in s and "plaka görülmedi" in s, s
    iz.gecis.kutulu = (0.9, None)
    iz.gecis.oylama.okuma("34ABC123", 0.99, None, 0)
    s = kopru.kararsiz_satiri(iz, "otopark")
    assert "plaka görüldü" in s and "34ABC123" not in s and "yer otopark" in s, s
    iz.gecis.arac_max = None
    assert "araç —" in kopru.kararsiz_satiri(iz, "otopark")
    # 1.4.3: puanın ardında en iyi kutunun sınıfı; bilinmiyorsa bugünkü metin.
    iz.gecis.arac_max, iz.gecis.arac_sinif = 0.47, 3
    assert "araç 0.47 motosiklet," in kopru.kararsiz_satiri(iz, "kapı")
    iz.gecis.arac_sinif = -1
    assert "araç 0.47," in kopru.kararsiz_satiri(iz, "kapı")
    assert takip.Takipci.kararsiz_al  # izcinin kayıt notları


def test_durum_kararsiz_ozet() -> None:
    """1.4.2 (A2): --durum kapıda kaybolan (personele) ve kararsız biten izleri sayar."""
    import durum
    import gunluk
    bugun = time.strftime("%d.%m")
    satirlar = [f"{bugun} 09:10:00  [i] {gunluk.KAPIDA_KAYBOLDU_ISARETI} (iz 3, 4 görünüm) — "
                "1 personele gönderiliyor",
                f"{bugun} 09:20:00  [i] {gunluk.KARARSIZ_ISARETI} (iz 5, yer otopark, 2 görünüm, "
                "araç 0.41, plaka görülmedi)",
                f"{bugun} 09:21:00  [i] {gunluk.KARARSIZ_ISARETI} (iz 6, yer kapı, 1 görünüm, "
                "araç 0.38, plaka görülmedi)",
                f"01.01 09:21:00  [i] {gunluk.KARARSIZ_ISARETI} (iz 6, yer kapı, 1 görünüm, "
                "araç 0.38, plaka görülmedi)"]
    assert durum.kararsiz_ozet(satirlar) == (1, 2), durum.kararsiz_ozet(satirlar)
    for s in satirlar[:2]:
        assert durum.kamera_kopuk([f"{bugun} 09:00:05  [!] {gunluk.KARE_YOK_ISARETI}", s]) is False, s


def test_durum_arac_bulucu_satiri() -> None:
    """
    1.3.1: "Araç bulucu:" satırı bulucunun hâlini kayıttan okur (bu
    başlangıçtan beri SON söz). Bulucu çalışmıyorsa köprü 1.3.0 kuralıyla
    sürer (duran plakasız her şey personele) — araç kaybolmaz, sağlık
    KIRMIZI olmaz; ama satır bunu açıkça söyler.
    """
    import durum
    import gunluk
    bugun = time.strftime("%d.%m")
    bas = f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———"
    eski = f"{bugun} 08:00:00  [i] {gunluk.ARAC_HAZIR_ISARETI}"
    assert durum.arac_durumu([bas]) is None
    assert durum.arac_durumu([eski, bas]) is None                    # önceki başlangıç sayılmaz
    assert durum.arac_durumu([bas, f"{bugun} 09:00:01  [i] {gunluk.ARAC_HAZIR_ISARETI}"]) == "hazır"
    bozuk = (f"{bugun} 09:00:01  [!] {gunluk.ARAC_BOZUK_ISARETI}: araç bulucu dosyası "
             "bulunamadı: yolox_tiny.onnx — plakasız araçlar 1.3.0 kuralıyla personele gidecek")
    m = durum.arac_durumu([bas, bozuk])
    assert "çalışmıyor" in m and "yolox_tiny.onnx" in m and "1.3.0" in m, m
    m = durum.arac_durumu([bas, f"{bugun} 09:00:01  [i] {gunluk.ARAC_KAPALI_ISARETI} (ARAC_BUL=0)"])
    assert "kapalı" in m, m
    # 1.4.3: yeniden denenip dönen bulucu.
    m = durum.arac_durumu([bas, bozuk, f"{bugun} 09:01:01  [i] {gunluk.ARAC_DONDU_ISARETI}"])
    assert "hazır" in m and "yeniden" in m, m

    calisiyor = f"{bugun} 09:05:00  [i] çalışıyor — 900 kare, 0 gönderim"
    plaka_hazir = f"{bugun} 09:00:01  [i] {gunluk.PLAKA_HAZIR_ISARETI} (1)"
    ok, cikti = _durum_senaryosu([bas, plaka_hazir, bozuk,
                                  f"{bugun} 09:00:02  [i] {gunluk.KAMERA_VAR_ISARETI}", calisiyor])
    assert ok is True and "Araç bulucu  : çalışmıyor" in cikti, cikti
    ok, cikti = _durum_senaryosu([bas, plaka_hazir, f"{bugun} 09:00:01  [i] {gunluk.ARAC_HAZIR_ISARETI}",
                                  f"{bugun} 09:00:02  [i] {gunluk.KAMERA_VAR_ISARETI}", calisiyor])
    assert ok is True and "Araç bulucu  : hazır" in cikti, cikti
    # Kurulum: bulucu çalışmasa da kurulum tamamlanır, ama söylenir.
    ok, cikti = _baslangic([bas, plaka_hazir, bozuk,
                            f"{bugun} 09:00:02  [i] {gunluk.KAMERA_VAR_ISARETI}",
                            f"{bugun} 09:00:03  [i] {gunluk.SUNUCU_TAMAM_ISARETI}"])
    assert ok is True and "araç bulucu çalışmıyor" in cikti.lower(), cikti


def test_durum_model_kumesi() -> None:
    """
    1.4.2: modeller hangi kümede — grafik işlemcisi mi, işlemci mi; GPU neden
    kullanılamadı ya da çalışırken neyi bıraktı. Sağlığı BOZMAZ: işlemcide
    köprü 1.4.1 gibi çalışır (yalnızca yavaş).
    """
    import durum
    import gunluk
    bugun = time.strftime("%d.%m")
    bas = f"{bugun} 09:00:00  [i] ——— köprü başladı (ORTAK) — pid 1 ———"
    gpu = f"{bugun} 09:00:01  [i] {gunluk.MODELLER_ISARETI}: GPU · YOLO11s"
    assert durum.model_durumu([bas]) is None
    assert durum.model_durumu([gpu, bas]) is None                    # önceki başlangıç sayılmaz
    assert durum.model_durumu([bas, gpu]) == "GPU · YOLO11s"
    yok = (f"{bugun} 09:00:01  [!] {gunluk.GPU_YOK_ISARETI}: grafik işlemcisi bulunamadı "
           "(aygıtlar: CPU) — modeller işlemcide (1.4.1 kümesi)")
    cpu = f"{bugun} 09:00:01  [i] {gunluk.MODELLER_ISARETI}: CPU · YOLOX-tiny (yedek)"
    m = durum.model_durumu([bas, yok, cpu])
    assert m == "CPU · YOLOX-tiny (yedek) — GPU kullanılamadı: grafik işlemcisi bulunamadı " \
                "(aygıtlar: CPU)", m
    birakti = (f"{bugun} 11:00:00  [!] {gunluk.GPU_BIRAKILDI_ISARETI}: araç bulucu "
               "(HizlandiriciHatasi: CL) — işlemcide YOLOX-tiny ile sürüyor")
    m = durum.model_durumu([bas, gpu, birakti])
    assert m == "GPU · YOLO11s — GPU bırakıldı (11:00): araç bulucu → işlemci", m
    calisiyor = f"{bugun} 09:05:00  [i] çalışıyor — 900 kare, 0 gönderim · GPU · YOLO11s"
    plaka_hazir = f"{bugun} 09:00:01  [i] {gunluk.PLAKA_HAZIR_ISARETI} (GPU · YOLO11s)"
    ok, cikti = _durum_senaryosu([bas, gpu, plaka_hazir, birakti,
                                  f"{bugun} 09:00:02  [i] {gunluk.KAMERA_VAR_ISARETI}", calisiyor])
    assert ok is True and "Modeller     : GPU · YOLO11s — GPU bırakıldı (11:00)" in cikti, cikti
    # 1.4.2: GPU geri gelince durum ekranı onu da söyler.
    geldi = (f"{bugun} 11:02:00  [i] {gunluk.GPU_GERI_GELDI_ISARETI}: GPU · YOLO11s — "
             "işlemcide 2 dk kaldı")
    m = durum.model_durumu([bas, gpu, birakti, geldi])
    assert m == "GPU · YOLO11s — GPU bırakıldı (11:00), geri geldi (11:02)", m
    # Açılışta GPU yoktu, sonra geldi.
    m = durum.model_durumu([bas, yok, cpu, geldi])
    assert m == "GPU · YOLO11s — açılışta GPU yoktu, geri geldi (11:02)", m


def test_durum_uzun_sure_islemcide_uyarir() -> None:
    """
    1.4.2: köprü 1 saatten uzun süredir işlemcide (GPU yok / geri gelmedi)
    ise durum ekranı uyarır ve son sebebi yazar — sağlığı BOZMAZ (köprü
    1.4.1 gibi çalışır, yalnızca yavaş). GPU için yeniden başlatma süreyi
    SIFIRLAMAZ (yeni süreç de işlemcide açıldıysa süre sürer).
    """
    from datetime import datetime, timedelta
    import durum
    import gunluk
    t0 = datetime.now().replace(microsecond=0) - timedelta(minutes=100)

    def s(dk: int, metin: str) -> str:
        return f"{(t0 + timedelta(minutes=dk)).strftime('%d.%m %H:%M:%S')}  {metin}"

    bas = "[i] ——— köprü başladı (ORTAK) — pid 1 ———"
    gpu = f"[i] {gunluk.MODELLER_ISARETI}: GPU · YOLO11s"
    birakti = (f"[!] {gunluk.GPU_BIRAKILDI_ISARETI}: araç bulucu (CL_DEVICE_LOST) — 3 denemede "
               "olmadı, işlemcide YOLOX-tiny ile sürüyor")
    hala = (f"[!] {gunluk.GPU_HALA_YOK_ISARETI}: HizlandiriciHatasi: CL_DEVICE_NOT_AVAILABLE — "
            "işlemcide 10 dk; 30 sn'de bir deneniyor")
    simdi = t0 + timedelta(minutes=100)
    # 40 dk işlemcide: uyarı yok.
    assert durum.model_uyarisi([s(0, bas), s(0, gpu), s(60, birakti), s(70, hala)], simdi) is None
    # 80 dk işlemcide: uyarı, son sebep ile.
    u = durum.model_uyarisi([s(0, bas), s(0, gpu), s(20, birakti), s(30, hala)], simdi)
    assert u and "1 sa 20 dk" in u and "CL_DEVICE_NOT_AVAILABLE" in u, u
    # GPU geri geldiyse uyarı yok.
    geldi = f"[i] {gunluk.GPU_GERI_GELDI_ISARETI}: GPU · YOLO11s — işlemcide 30 dk kaldı"
    assert durum.model_uyarisi([s(0, bas), s(0, gpu), s(20, birakti), s(50, geldi)], simdi) is None
    # GPU için yeniden başlatıldı ve yeni süreç de GPU'suz açıldı: süre sürer.
    yeniden = f"[!] {gunluk.GPU_YENIDEN_BASLAT_ISARETI} — CPU · YOLOX-tiny (yedek, 10 dk)"
    yok = f"[!] {gunluk.GPU_YOK_ISARETI}: grafik işlemcisi bulunamadı — modeller işlemcide"
    cpu = f"[i] {gunluk.MODELLER_ISARETI}: CPU · YOLOX-tiny (yedek)"
    u = durum.model_uyarisi([s(0, bas), s(0, gpu), s(20, birakti), s(31, yeniden),
                             s(33, bas), s(33, yok), s(33, cpu)], simdi)
    assert u and "1 sa 20 dk" in u, u
    # Elle yeniden başlatma (GPU için değil) süreyi sıfırlar.
    u = durum.model_uyarisi([s(0, bas), s(0, gpu), s(20, birakti),
                             s(60, bas), s(60, yok), s(60, cpu)], simdi)
    assert u is None, u
    # Durum ekranında satır olarak; sağlık bozulmaz.
    ok, cikti = _durum_senaryosu([s(0, bas), s(0, gpu), s(1, f"[i] {gunluk.KAMERA_VAR_ISARETI}"),
                                  s(20, birakti), s(30, hala),
                                  s(99, "[i] çalışıyor — 900 kare, 0 gönderim · CPU · YOLOX-tiny")])
    assert ok is True and "işlemcide" in cikti and "CL_DEVICE_NOT_AVAILABLE" in cikti, cikti


def test_durum_arac_gorulmedi_sayilir() -> None:
    """Bugün kaç duran plakasız şeyde araç görülmedi (gönderilmedi) — ayrıca yazılır."""
    import durum
    import gunluk
    bugun = time.strftime("%d.%m")
    satirlar = [
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:03:00  [i] {gunluk.PLAKASIZ_ISARETI} (0 kutulu kare) — "
        f"{gunluk.ARAC_YOK_ISARETI} (araç 0.10, insan 0.91)",
        f"{bugun} 09:04:00  [i] {gunluk.PLAKASIZ_ISARETI} (0 kutulu kare)",
        f"01.01 09:03:00  [i] {gunluk.PLAKASIZ_ISARETI} (0 kutulu kare) — "
        f"{gunluk.ARAC_YOK_ISARETI} (araç 0.10, insan 0.91)",                  # dün
    ]
    assert durum.plaka_ozet(satirlar) == (0, 0, 2)
    assert durum.arac_yok_sayisi(satirlar) == 1
    ok, cikti = _durum_senaryosu(satirlar + [f"{bugun} 09:05:00  [i] {gunluk.KAMERA_VAR_ISARETI}",
                                             f"{bugun} 09:05:00  [i] çalışıyor — 9 kare, 0 gönderim"])
    assert "2 plakasız hareket (araç görülmedi: 1)" in cikti, cikti


def test_durum_plaka_ozeti_ve_kamera_kaniti() -> None:
    import durum
    import gunluk
    bugun = time.strftime("%d.%m")
    satirlar = [
        f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
        f"{bugun} 09:01:00  [+] gönderildi -> 1a2b3c4d GIRIS YENI_ARAC",
        f"{bugun} 09:02:00  [+] gönderildi -> 5e6f7a8b {gunluk.PERSONELE_ISARETI}",
        f"{bugun} 09:03:00  [i] {gunluk.PLAKASIZ_ISARETI} (0 kutulu kare)",
        f"01.01 09:03:00  [i] {gunluk.PLAKASIZ_ISARETI} (0 kutulu kare)",      # dün: sayılmaz
    ]
    assert durum.plaka_ozet(satirlar) == (1, 1, 1)
    # Plakasız hareket de kameranın görüntü verdiğinin kanıtıdır.
    assert durum._son_kamera_sozu(satirlar[:1] + satirlar[3:4]) == "var"
    ok, cikti = _durum_senaryosu(satirlar[:4] + [f"{bugun} 09:05:00  [i] çalışıyor — 1 kare, 2 gönderim"])
    assert "2 gönderim, 0 reddedilme, 1 personele, 1 plakasız hareket" in cikti, cikti


def test_durum_giden_kutusu_ve_haric_alan() -> None:
    """
    1.3.0: internet yokken araçlar KUTUDA bekler — durum kaç araç beklediğini
    ve en eskisini söyler; internet yok metni artık "elle girin" demez.
    Kesilen köşe (KIRPMA_HARIC) ayar satırında görünür.
    """
    import io as _io
    from contextlib import redirect_stdout
    import durum
    import giden
    import gunluk
    bugun = time.strftime("%d.%m")
    klasor = tempfile.mkdtemp()
    eski_pd = os.environ.get("PROGRAMDATA")
    os.environ["PROGRAMDATA"] = klasor
    onceki = durum.gorev_var_mi
    try:
        ayar = os.path.join(klasor, "Otopark", "kopru-giris.json")
        os.makedirs(os.path.dirname(ayar), exist_ok=True)
        with open(ayar, "w", encoding="utf-8") as f:
            json.dump({"YON": "GIRIS", "RTSP_URL": "rtsp://10.0.0.42:554/s1",
                       "KIRPMA": "31,613,2072,1100", "KIRPMA_HARIC": "31,613,500,300"}, f)
        log = gunluk.kayit_yolu("GIRIS")
        os.makedirs(os.path.dirname(log), exist_ok=True)
        with open(log, "w", encoding="utf-8") as f:
            f.write("\n".join([
                f"{bugun} 09:00:00  [i] ——— köprü başladı (GIRIS) — pid 1 ———",
                f"{bugun} 09:00:01  [i] {gunluk.KAMERA_VAR_ISARETI}",
                f"{bugun} 09:01:00  [!] {gunluk.AG_HATASI_ISARETI}: bağlanılamadı",
                f"{bugun} 09:05:00  [i] çalışıyor — 900 kare, 2 gönderim"]) + "\n")
        k = giden.Giden(os.path.join(gunluk.kayit_klasoru(), "giden-giris"), kayit=lambda s: None)
        k.yaz({"islem_id": "11111111-1111-4111-8111-111111111111", "zaman": "2026-11-06T07:01:00Z"})
        k.yaz({"islem_id": "22222222-2222-4222-8222-222222222222", "zaman": "2026-11-06T07:03:00Z"})
        durum.gorev_var_mi = lambda y: True
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            ok = durum.serit_durumu(ayar)
        cikti = yakala.getvalue()
        assert ok is False and "İNTERNET YOK" in cikti and "elle girin" not in cikti, cikti
        assert "Bekleyen     : 2 araç" in cikti and "internet gelince" in cikti, cikti
        assert "Hariç alan   : 31,613,500,300" in cikti, cikti
    finally:
        durum.gorev_var_mi = onceki
        if eski_pd is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski_pd


# ------------------------------------------------- 1.3.0: --plaka test kipi ---

def test_kirpma_metinleri_cozulur() -> None:
    """
    KIRPMA / KIRPMA_HARIC metinlerini köprü ile `--plaka` kipi AYNI yardımcıyla
    çözer (kopru.kutu_metni_coz / haric_metni_coz). Kurallar 1.3.0'daki
    kirpma_kutusu / kirpma_haric ile birebir: bozuk biçim ValueError (köprü
    onu sys.exit'e çevirir), kutunun dışındaki hariç alan uyarıyla yok sayılır.
    """
    _kopru_yuklu()
    import kopru

    assert kopru.kutu_metni_coz("") is None
    assert kopru.kutu_metni_coz("820,540,600,220") == (820, 540, 600, 220)
    assert kopru.kutu_metni_coz(" 820, 540,600,220 ") == (820, 540, 600, 220)
    for bozuk in ("a", "1,2,3", "1,2,3,4,5", "1,2,0,5", "1,2,5,-1", "1.5,2,3,4"):
        try:
            kopru.kutu_metni_coz(bozuk)
        except ValueError as e:
            assert "KIRPMA" in str(e), e
        else:
            raise AssertionError(f"kabul edildi: {bozuk!r}")

    kutu = (100, 100, 600, 400)
    assert kopru.haric_metni_coz("", kutu) == (None, None)
    h, uyari = kopru.haric_metni_coz("100,100,200,150", None)
    assert h is None and "KIRPMA yok" in uyari, uyari
    h, uyari = kopru.haric_metni_coz("0,0,50,50", kutu)
    assert h is None and "dışında" in uyari, uyari
    # 1.3.3: sonuç dikdörtgen LİSTESİ; tek dikdörtgenli eski metin aynen çalışır.
    assert kopru.haric_metni_coz("100,100,200,150", kutu) == (((100, 100, 200, 150),), None)
    assert kopru.haric_metni_coz("100,100,200,150;400,300,100,50", kutu) == \
        (((100, 100, 200, 150), (400, 300, 100, 50)), None)
    assert kopru.haric_metni_coz(" 100,100,50,50 ; 300,100,50,50;500,100,50,50 ", kutu) == \
        (((100, 100, 50, 50), (300, 100, 50, 50), (500, 100, 50, 50)), None)
    # Biri kutunun dışında: o düşer, uyarılır, öbürü kalır.
    h, uyari = kopru.haric_metni_coz("0,0,50,50;100,100,200,150", kutu)
    assert h == ((100, 100, 200, 150),) and "dışında" in uyari, (h, uyari)
    for bozuk in ("a,b,c,d", "1,2,3", "100,100,0,5", "90,90,700,500", "100,100,600,400",
                  "100,100,50,50;100,100,50,50;100,100,50,50;100,100,50,50",   # 4 alan
                  "100,100,50,50;",                                           # boş parça
                  "100,100,300,400;400,100,300,400"):                         # birlikte tamamı
        try:
            kopru.haric_metni_coz(bozuk, kutu)
        except ValueError as e:
            assert "KIRPMA_HARIC" in str(e), e
        else:
            raise AssertionError(f"kabul edildi: {bozuk!r}")


def test_kirp_maskeli_birden_cok_alan() -> None:
    """1.3.3: her kesilen köşe griye boyanır ve ölçeklenmiş kırpıntıya taşınır."""
    import numpy as np
    _kopru_yuklu()
    import kopru
    kare = np.full((200, 300, 3), 255, np.uint8)
    kutu = (0, 0, 300, 200)
    haric = ((10, 10, 50, 40), (200, 100, 60, 60))
    k = kopru.kirp_maskeli(kare, kutu, haric)
    assert (k[10:50, 10:60] == 114).all() and (k[100:160, 200:260] == 114).all()
    assert (k[0:10, :] == 255).all() and (k[60:100, 70:190] == 255).all()
    assert (kare == 255).all()                                   # kameranın karesi değişmedi
    assert kopru.haric_olcekli(kare.shape, kutu, haric, (100, 150, 3)) == \
        ((5.0, 5.0, 25.0, 20.0), (100.0, 50.0, 30.0, 30.0))
    # Tek dikdörtgen (eski biçim) aynen çalışır.
    k1 = kopru.kirp_maskeli(kare, kutu, (10, 10, 50, 40))
    assert (k1[10:50, 10:60] == 114).all() and (k1[100:160, 200:260] == 255).all()


def test_kirpma_alani_metni_ve_kutusu() -> None:
    """
    1.4.0: KIRPMA_ALAN ("x,y;x,y;…", tam kare pikseli, 3-8 köşe). Bozuk metin
    ValueError (köprü sys.exit'e çevirir — KIRPMA gibi); kutu = alanın
    çevreleyen dikdörtgeni (fotoğraf yolu "kutu varsa fotoğraf" kuralıyla sürer).
    """
    _kopru_yuklu()
    import kopru
    assert kopru.alan_metni_coz("") is None and kopru.alan_metni_coz("  ") is None
    assert kopru.alan_metni_coz("100,100;700,100;700,500;100,500") == \
        ((100, 100), (700, 100), (700, 500), (100, 500))
    for bozuk in ("a", "1,2;3,4", "0,0;100,0;0,100;100,100", "0,0;100,0;-5,50",
                  "0,0;1,0;0,1"):
        try:
            kopru.alan_metni_coz(bozuk)
        except ValueError as e:
            assert "KIRPMA_ALAN" in str(e), e
        else:
            raise AssertionError(f"kabul edildi: {bozuk!r}")
    assert kopru.alan_kutusu(((100, 120), (700, 100), (650, 500), (90, 480))) == (90, 100, 610, 400)


def test_kirp_maskeli_cokgen() -> None:
    """1.4.0: alanın DIŞI griye (114) boyanır; kameranın karesi değişmez."""
    import numpy as np
    _kopru_yuklu()
    import kopru
    kare = np.full((200, 300, 3), 255, np.uint8)
    ucgen = ((0, 0), (300, 0), (0, 200))
    kutu = kopru.alan_kutusu(ucgen)
    assert kutu == (0, 0, 300, 200)
    k = kopru.kirp_maskeli(kare, kutu, None, ucgen)
    assert (k[10, 10] == 255).all() and (k[190, 290] == 114).all() and (k[5, 280] == 255).all()
    assert (kare == 255).all()
    # Dikdörtgen alan: hiçbir şey boyanmaz (eski kırpmayla aynı görüntü).
    dik = ((100, 50), (250, 50), (250, 150), (100, 150))
    kutu = kopru.alan_kutusu(dik)
    assert kutu == (100, 50, 150, 100)
    k = kopru.kirp_maskeli(kare, kutu, None, dik)
    assert k.shape == (100, 150, 3) and (k == 255).all()
    # Ölçeklenmiş kırpıntının maskesi: aynı şekil, kırpıntı pikselinde.
    L = ((150, 50), (250, 50), (250, 150), (100, 150), (100, 100), (150, 100))
    kutu = kopru.alan_kutusu(L)                                   # (100, 50, 150, 100)
    m = kopru.alan_maskesi(kare.shape, kutu, L, (50, 75, 3))
    assert (m.en, m.boy) == (75, 50)
    import plaka
    assert plaka.haric_orani(plaka.Kutu(0, 0, 20, 20, 0.9), m) == 1.0     # kesilen köşe
    assert plaka.haric_orani(plaka.Kutu(40, 30, 70, 48, 0.9), m) == 0.0
    # Kapı alanı aynı dönüşümle, KIRPILMADAN (kırpıntının dışına taşabilir).
    kapi = ((100, 150), (300, 150), (300, 250))
    assert np.allclose(kopru.kapi_kirpikta(kare.shape, kutu, kapi, (50, 75, 3)),
                       [(0, 50), (100, 50), (100, 100)])


def test_kirpma_sayfasinin_kaydettigi_haric_kopruce_kabul_edilir() -> None:
    """
    Kırpma sayfasının kabul edip kaydettiği her hariç alanı köprü de AYNEN
    kabul etmeli (uyarısız, değiştirmeden). Ayrışsalardı kurulum "kaydedildi"
    der, köprü ise hariç alanı sessizce yok sayar ya da hiç başlamazdı.
    """
    import random
    import kirpma_sunucu
    _kopru_yuklu()
    import kopru

    r = random.Random(1306)
    kabul = 0
    for _ in range(3000):
        kutu = {"x": r.randint(0, 900), "y": r.randint(0, 500),
                "w": r.randint(1, 1200), "h": r.randint(1, 700)}
        # 1.3.3: tek nesne (eski) ya da 1-3 dikdörtgenlik liste.
        alanlar = [{"x": r.randint(0, 1500), "y": r.randint(0, 900),
                    "w": r.randint(1, 900), "h": r.randint(1, 600)}
                   for _ in range(r.randint(1, 3))]
        haric = alanlar[0] if r.random() < 0.3 else alanlar
        gecerli, k, h = kirpma_sunucu._kutu_coz({**kutu, "haric": haric})
        if not gecerli:
            continue
        kabul += 1
        metin = ";".join(",".join(str(v) for v in d) for d in h)
        assert kopru.haric_metni_coz(metin, k) == (h, None), (kutu, haric, h)
    assert kabul > 500, kabul


def test_giris_plaka_kipi() -> None:
    """
    `OtoparkKamera.exe --plaka` kurulu her şeridin ayar dosyasıyla plaka test
    kipini açar. Kurulum yoksa ne yapılacağını söyler ve hata koduyla döner.
    """
    import io as _io
    from contextlib import redirect_stdout
    import giris
    _kopru_yuklu()
    import kopru
    assert "--plaka" in giris.KIPLER
    # 1.3.0: kameranın araç olayları (SMD) kullanılmıyor; test kipi de yok.
    assert "--olay" not in giris.KIPLER
    klasor = tempfile.mkdtemp()
    eski_pd = os.environ.get("PROGRAMDATA")
    os.environ["PROGRAMDATA"] = klasor
    onceki = kopru.plaka_testi
    cagrilar: list[str] = []
    kopru.plaka_testi = lambda yol, *a, **k: (cagrilar.append(yol), 0)[1]
    try:
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            kod = giris.KIPLER["--plaka"]()
        assert kod != 0 and cagrilar == [], (kod, cagrilar)
        assert "kurulum" in yakala.getvalue().lower(), yakala.getvalue()
        os.makedirs(os.path.join(klasor, "Otopark"))
        for ad in ("kopru-giris.json", "kopru-cikis.json"):
            with open(os.path.join(klasor, "Otopark", ad), "w", encoding="utf-8") as f:
                f.write("{}")
        with redirect_stdout(_io.StringIO()):
            kod = giris.KIPLER["--plaka"]()
        assert kod == 0, kod
        assert sorted(os.path.basename(c) for c in cagrilar) == [
            "kopru-cikis.json", "kopru-giris.json"], cagrilar
    finally:
        kopru.plaka_testi = onceki
        if eski_pd is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski_pd


def test_giris_sinav_kipi() -> None:
    """
    1.4.9 çıkış sınavı (sahibin kararı 03.12): `--sinav [klasör]` kurulu
    şeridin ayarıyla sinav.calistir'ı çağırır (klasör verilmezse Masaüstü /
    otopark-sinav); kurulum yoksa kurulumu söyler. `--sinav-video` çocuk
    süreçtir: KIPLER'de var, kullanım satırında yok.
    """
    import io as _io
    from contextlib import redirect_stdout
    import giris
    import sinav
    assert "--sinav" in giris.KIPLER and "--sinav-video" in giris.KIPLER
    eski_pd, eski_argv, onceki = os.environ.get("PROGRAMDATA"), list(sys.argv), sinav.calistir
    klasor = tempfile.mkdtemp()
    os.environ["PROGRAMDATA"] = klasor
    cagrilar: list = []
    sinav.calistir = lambda k, yol, **kw: (cagrilar.append((k, os.path.basename(yol))), 0)[1]
    try:
        sys.argv = ["giris.py", "--yok-boyle-bir-sey"]
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            giris.main()
        assert "--sinav" in yakala.getvalue() and "--sinav-video" not in yakala.getvalue()
        sys.argv = ["giris.py", "--sinav", r"D:\videolar"]
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            kod = giris.KIPLER["--sinav"]()
        assert kod != 0 and cagrilar == [] and "kurulum" in yakala.getvalue().lower()
        os.makedirs(os.path.join(klasor, "Otopark"))
        with open(os.path.join(klasor, "Otopark", "kopru-ortak.json"), "w", encoding="utf-8") as f:
            f.write("{}")
        with redirect_stdout(_io.StringIO()):
            kod = giris.KIPLER["--sinav"]()
        assert kod == 0 and cagrilar == [(r"D:\videolar", "kopru-ortak.json")], cagrilar
        sys.argv = ["giris.py", "--sinav"]
        cagrilar.clear()
        with redirect_stdout(_io.StringIO()):
            giris.KIPLER["--sinav"]()
        assert cagrilar[0][0].endswith(os.path.join("Desktop", "otopark-sinav")), cagrilar
    finally:
        sinav.calistir = onceki
        sys.argv = eski_argv
        if eski_pd is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski_pd


def test_giris_tam_kare_kipi() -> None:
    """
    1.4.9 C: `OtoparkKamera.exe --tam-kare <ad parçası>` — kaydedilen tam boy
    kareleri kurulu şeridin ayarıyla yeniden okur. Parça yoksa kullanımı
    söyler (kod 2), kurulum yoksa kurulumu.
    """
    import io as _io
    from contextlib import redirect_stdout
    import giris
    _kopru_yuklu()
    import kopru
    assert "--tam-kare" in giris.KIPLER
    klasor = tempfile.mkdtemp()
    eski_pd, eski_argv, onceki = os.environ.get("PROGRAMDATA"), list(sys.argv), kopru.tam_kare_testi
    os.environ["PROGRAMDATA"] = klasor
    cagrilar: list = []
    kopru.tam_kare_testi = lambda yol, desen, **k: (cagrilar.append(
        (os.path.basename(yol), desen)), 0)[1]
    try:
        sys.argv = ["giris.py", "--tam-kare"]
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            kod = giris.KIPLER["--tam-kare"]()
        assert kod == 2 and cagrilar == [] and "--tam-kare <" in yakala.getvalue(), yakala.getvalue()
        sys.argv = ["giris.py", "--tam-kare", "iz981"]
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            kod = giris.KIPLER["--tam-kare"]()
        assert kod != 0 and cagrilar == [] and "kurulum" in yakala.getvalue().lower()
        os.makedirs(os.path.join(klasor, "Otopark"))
        with open(os.path.join(klasor, "Otopark", "kopru-ortak.json"), "w", encoding="utf-8") as f:
            f.write("{}")
        with redirect_stdout(_io.StringIO()):
            kod = giris.KIPLER["--tam-kare"]()
        assert kod == 0 and cagrilar == [("kopru-ortak.json", "iz981")], (kod, cagrilar)
    finally:
        kopru.tam_kare_testi = onceki
        sys.argv = eski_argv
        if eski_pd is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski_pd


def test_tam_kare_testi_teshis() -> None:
    """
    1.4.9 C: tam boy kare yeniden okunur — her kare için plaka bulunmadı /
    kenara değiyor / EMİN (plaka maskeli: ekran çıktısı Masaüstü dosyasına
    gider) ve okuyucuya TAM kare gider. Hiçbir dosya yazılmaz; eşleşen kare
    yoksa kod 2.
    """
    import io as _io
    from contextlib import redirect_stdout
    import cv2
    import numpy as np
    _kopru_yuklu()
    import kopru
    import plaka
    K = plaka.Kutu
    gorulen: list = []

    class SahtePlakaci:
        def bul(self, kirpik):
            m = float(kirpik.mean())
            if m < 50:
                return []
            if m < 180:
                return [K(0, 100, 200, 140, 0.88)]            # sol kenara değiyor
            return [K(600, 300, 800, 345, 0.91)]

        def oku_cift(self, img, k):
            gorulen.append(img.shape[1])
            return [("35EK1468", 0.99), ("35EK1468", 0.98)]

    tam = tempfile.mkdtemp()
    for ad, v in (("x_iz9_KAPIDA_KAYBOLDU_gonderimyok_01.jpg", 20),
                  ("x_iz9_KAPIDA_KAYBOLDU_gonderimyok_02.jpg", 128),
                  ("x_iz9_KAPIDA_KAYBOLDU_gonderimyok_03.jpg", 240),
                  ("y_iz4_GIRDI_ab12cd34_01.jpg", 240)):
        cv2.imwrite(os.path.join(tam, ad), np.full((700, 1600, 3), v, np.uint8))
    ayar = os.path.join(tempfile.mkdtemp(), "kopru-ortak.json")
    with open(ayar, "w", encoding="utf-8") as f:
        json.dump({"YON": "ORTAK", "KIRPMA": "0,0,1600,700"}, f)
    once = sorted(os.listdir(tam))
    yakala = _io.StringIO()
    with redirect_stdout(yakala):
        kod = kopru.tam_kare_testi(ayar, "iz9_", klasor=tam, plakaci=SahtePlakaci())
    c = yakala.getvalue()
    assert kod == 0, (kod, c)
    assert sorted(os.listdir(tam)) == once, "dosya yazılmaz"
    assert "y_iz4" not in c and c.count("gonderimyok_0") == 3, c
    assert "bulunmadı" in c and "kenara değiyor" in c and "EMİN" in c, c
    assert "35EK1468" not in c and "35•••••8" in c, c
    assert gorulen == [1600], gorulen                    # tam kareden okundu
    assert "3 kare" in c and "1 emin" in c, c
    with redirect_stdout(_io.StringIO()):
        assert kopru.tam_kare_testi(ayar, "iz77_", klasor=tam, plakaci=SahtePlakaci()) == 2


def test_giris_plaka_kipi_dakika() -> None:
    """
    1.4.2 (E11): `--plaka <dakika>` — gece bir araç iki dakikalık koşunun
    sınırına denk geldi (handoff §4). 1-60 dakika; verilmezse 2. Geçersiz
    değer kod 2 ile ne yazılacağını söyler ve hiçbir şey koşmaz.
    """
    import io as _io
    from contextlib import redirect_stdout
    import giris
    _kopru_yuklu()
    import kopru
    klasor = tempfile.mkdtemp()
    os.makedirs(os.path.join(klasor, "Otopark"))
    for ad in ("kopru-giris.json", "kopru-cikis.json"):
        with open(os.path.join(klasor, "Otopark", ad), "w", encoding="utf-8") as f:
            f.write("{}")
    eski_pd, eski_argv, onceki = os.environ.get("PROGRAMDATA"), list(sys.argv), kopru.plaka_testi
    os.environ["PROGRAMDATA"] = klasor
    cagrilar: list[tuple[str, float]] = []
    kopru.plaka_testi = lambda yol, sure_sn=kopru.PLAKA_TEST_SN, **k: (
        cagrilar.append((os.path.basename(yol), sure_sn)), 0)[1]
    try:
        for argv, beklenen in ((["--plaka", "10"], 600.0), (["--plaka"], 120.0),
                               (["--plaka", "1"], 60.0), (["--plaka", "60"], 3600.0)):
            cagrilar.clear()
            sys.argv = ["giris.py"] + argv
            with redirect_stdout(_io.StringIO()):
                kod = giris.KIPLER["--plaka"]()
            assert kod == 0, (argv, kod)
            assert sorted(cagrilar) == [("kopru-cikis.json", beklenen),
                                        ("kopru-giris.json", beklenen)], (argv, cagrilar)
        for kotu in ("0", "61", "abc", "1.5", "-5"):
            cagrilar.clear()
            sys.argv = ["giris.py", "--plaka", kotu]
            yakala = _io.StringIO()
            with redirect_stdout(yakala):
                kod = giris.KIPLER["--plaka"]()
            assert kod == 2 and cagrilar == [], (kotu, kod, cagrilar)
            assert "1-60" in yakala.getvalue() and "--plaka 10" in yakala.getvalue(), yakala.getvalue()
    finally:
        kopru.plaka_testi = onceki
        sys.argv = eski_argv
        if eski_pd is None:
            os.environ.pop("PROGRAMDATA", None)
        else:
            os.environ["PROGRAMDATA"] = eski_pd


def test_giris_video_kipi() -> None:
    """
    1.4.2 (E12): `--video <dosya> [GIRIS|CIKIS|ORTAK]` bir kaydı GERÇEK köprü
    döngüsünden geçirir, hiçbir şey göndermez (video.oynat; döngünün kendisi
    test_kopru `video_tekrar`). Burada yalnızca argümanlar: dosya yok /
    bulunamadı / birden çok şerit seçilmedi → kod 2; tek şerit ya da seçilen
    şerit → o şeridin ayar dosyasıyla oynatılır. Ayar dosyası köprü İÇE
    AKTARILMADAN önce ortama yazılır (kopru ayarları içe aktarılırken okur).
    """
    import io as _io
    from contextlib import redirect_stdout
    import giris
    import video
    assert "--video" in giris.KIPLER
    klasor = tempfile.mkdtemp()
    os.makedirs(os.path.join(klasor, "Otopark"))
    kayit = os.path.join(klasor, "kayit.mp4")
    with open(kayit, "wb") as f:
        f.write(b"x")
    eski = {k: os.environ.get(k) for k in ("PROGRAMDATA", "OTOPARK_AYAR", "GPU_YENIDEN_BASLAT_SN")}
    eski_argv, onceki = list(sys.argv), video.oynat
    os.environ["PROGRAMDATA"] = klasor
    cagrilar: list[tuple] = []
    video.oynat = lambda dosya, **k: (cagrilar.append(
        (dosya, os.environ.get("OTOPARK_AYAR"), os.environ.get("GPU_YENIDEN_BASLAT_SN"))),
        video.Ozet(0, [], {}, klasor))[1]

    def kos(*argv):
        sys.argv = ["giris.py", "--video", *argv]
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            kod = giris.KIPLER["--video"]()
        return kod, yakala.getvalue()

    try:
        kod, cikti = kos()
        assert kod == 2 and "--video" in cikti and not cagrilar, (kod, cikti)
        kod, cikti = kos(os.path.join(klasor, "yok.mp4"))
        assert kod == 2 and "bulunamadı" in cikti and not cagrilar, (kod, cikti)
        kod, cikti = kos(kayit)
        assert kod == 1 and "kurulum" in cikti.lower() and not cagrilar, (kod, cikti)
        for ad in ("kopru-giris.json", "kopru-cikis.json"):
            with open(os.path.join(klasor, "Otopark", ad), "w", encoding="utf-8") as f:
                f.write("{}")
        kod, cikti = kos(kayit)
        assert kod == 2 and "GIRIS" in cikti and "CIKIS" in cikti and not cagrilar, (kod, cikti)
        kod, cikti = kos(kayit, "ORTAK")
        assert kod == 2 and not cagrilar, (kod, cikti)              # o şerit kurulu değil
        # Paketli .exe kendi klasörüne geçer (giris içe aktarılırken): göreli
        # yol komutun YAZILDIĞI klasöre göre çözülmeli.
        eski_bas = giris.BASLANGIC_KLASORU
        giris.BASLANGIC_KLASORU = klasor
        try:
            kod, cikti = kos("kayit.mp4", "giris")
        finally:
            giris.BASLANGIC_KLASORU = eski_bas
        assert kod == 0 and cagrilar and cagrilar[-1][0] == kayit, (kod, cikti, cagrilar)
        cagrilar.clear()
        kod, cikti = kos(kayit, "cikis")
        assert kod == 0 and len(cagrilar) == 1, (kod, cikti, cagrilar)
        dosya, ayar, gpu = cagrilar[0]
        assert dosya == kayit and os.path.basename(ayar) == "kopru-cikis.json", cagrilar
        assert float(gpu) >= 1e8, gpu        # oynatma GPU için köprüyü yeniden başlatmaz
        # Tek şerit kurulu (ayrı, yeni klasör — testler dosya silmez): seçmeye gerek yok.
        tek = tempfile.mkdtemp()
        os.makedirs(os.path.join(tek, "Otopark"))
        with open(os.path.join(tek, "Otopark", "kopru-ortak.json"), "w", encoding="utf-8") as f:
            f.write("{}")
        os.environ["PROGRAMDATA"] = tek
        cagrilar.clear()
        kod, cikti = kos(kayit)
        assert kod == 0 and os.path.basename(cagrilar[0][1]) == "kopru-ortak.json", cagrilar
    finally:
        video.oynat = onceki
        sys.argv = eski_argv
        for k, v in eski.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v


def test_video_yardimcilari() -> None:
    """
    1.4.2 (E12, bağımsız inceleme): oynatmanın kenar durumları.
      · süre / zaman aşımı: dosyanın fps'i ve kare sayısı yanlış olabilir
        (0, -1, 1000 — NVR dışa aktarımları); süre KAMERANIN kullandığı aynı
        sınırlanmış fps'le hesaplanır, kare sayısı ≤ 0 ise süre bilinmez;
      · geride kalan döngü kareleri ATLAR (canlı kamera yalnızca en yeni kareyi
        tutar — her kareyi işlemek zamanı uzatır, kararları değiştirirdi);
      · oynatma bitince köprü DONAR (özetin altına satır yazmasın, işlemciyi
        boşuna kullanmasın);
      · kayıt sayıları tarihe bakmaz (gece yarısını geçen oynatma).
    """
    import threading as _th
    import numpy as np
    import gunluk
    import video
    assert video.oynatma_suresi(25.0, 150) == (25.0, 6.0)
    assert video.oynatma_suresi(0.0, 150) == (25.0, 6.0)
    assert video.oynatma_suresi(1000.0, 15000) == (25.0, 600.0)
    assert video.oynatma_suresi(25.0, -1) == (25.0, None)
    assert video.oynatma_suresi(25.0, 0) == (25.0, None)
    assert video.oynatma_suresi(float("nan"), 100) == (25.0, 4.0)

    class Sahte:
        def __init__(self):
            self.no = 0

        def isOpened(self):
            return True

        def get(self, _p):
            return 25.0

        def grab(self):
            self.no += 1
            return True

        def read(self):
            self.no += 1
            return True, np.full((2, 2, 3), self.no % 256, np.uint8)

    s = Sahte()
    bitti, dur = _th.Event(), _th.Event()
    saat = {"t0": time.monotonic() - 1.0, "sure": None}
    k = video.DosyaKamera("x", 1.0, bitti, saat, acici=lambda d: s, dur=dur)
    ok, kare = k.read()
    assert ok and int(kare[0, 0, 0]) >= 24, int(kare[0, 0, 0])   # ~1 sn geride: atladı
    dur.set()
    is_ = _th.Thread(target=k.read, daemon=True)
    is_.start()
    is_.join(0.3)
    assert is_.is_alive(), "oynatma bittikten sonra kamera donmalı"

    satirlar = [
        f"13.11 23:59:58  [i] {gunluk.GIRDI_ISARETI} (iz 3, 4 görünüm) — 1 plaka gönderiliyor",
        f"14.11 00:00:05  [i] {gunluk.CIKTI_ISARETI} (iz 5, 6 görünüm) — 1 plaka gönderiliyor",
        f"14.11 00:00:06  [i] {gunluk.ICERIDE_ISARETI} (iz 7)",
        f"14.11 00:00:07  [i] {gunluk.KAPIDA_KAYBOLDU_ISARETI} (iz 8, 2 görünüm) — gönderim yok",
        f"14.11 00:00:08  [i] {gunluk.KARARSIZ_ISARETI} (iz 9, yer otopark, 2 görünüm, "
        "araç 0.41, plaka görülmedi)",
        f"14.11 00:00:09  [i] {gunluk.CIKTI_ISARETI} — {gunluk.YON_DISI_ISARETI} (iz 10)",
    ]
    assert video.kayit_sayilari(satirlar) == {
        "giris": 1, "cikis": 1, "iceride": 1, "kapida_kaybolan": 1, "kararsiz": 1}, \
        video.kayit_sayilari(satirlar)


def _plaka_kipi(okumalar, kutular=None, ayar_ek=None, yukle_hata=False, arac_hata=False,
                gpu=False):
    """
    kopru.plaka_testi'ni sahte kamera ve sahte okuyucuyla koşar: (kod, çıktı,
    kamera açıldı mı). 1.4.2: `gpu` — sahte grafik işlemcisi kümesi (YOLO11s,
    eşikleri 0.20 / 0.45); yoksa işlemci kümesi (HIZLANDIRICI=CPU).
    """
    import io as _io
    from contextlib import redirect_stdout
    import numpy as np
    _kopru_yuklu()
    import arac
    import gunluk
    import kopru
    import plaka

    class SahteArac:
        esik, gecis_esik = 0.35, 0.60

        def kutular(self, kirpik, haric):
            # Beyaz blok = araç (izleme testi); yoksa kareyi kaplayan tek kutu.
            # 1.4.3: her ayrı blok ayrı araç (park görünür testi iki araç çizer).
            bloklar = _bloklar(kirpik)
            if bloklar:
                return [arac.AracKutu(x1, y1, x2, y2, 0.9) for x1, y1, x2, y2 in bloklar], 0.05
            return [arac.AracKutu(10.0, 10.0, 300.0, 200.0, 0.9)], 0.05

    def arac_yukle(ayar, dizin=None, profil=None, hiz=None):
        if arac_hata:
            raise plaka.PlakaHatasi("araç bulucu dosyası bulunamadı: (test)")
        b = SahteArac()
        if profil is arac.YOLO11S:
            b.esik, b.gecis_esik = 0.20, 0.45
        return b

    K = plaka.Kutu
    orta = K(600, 300, 800, 345, 0.9)

    def _bloklar(kirpik):
        import cv2
        m = (kirpik.min(axis=2) >= 250).astype(np.uint8)
        n, _, st, _ = cv2.connectedComponentsWithStats(m)
        return [(float(st[i, 0]), float(st[i, 1]), float(st[i, 0] + st[i, 2]),
                 float(st[i, 1] + st[i, 3])) for i in range(1, n)]

    class SahtePlakaci:
        def bul(self, kirpik):
            if yol_ is not None:
                # İzleme testi: plaka beyaz bloğun (aracın) alt ortasında.
                return [K(x1 + 0.35 * (x2 - x1), y2 - 50, x1 + 0.65 * (x2 - x1), y2 - 25, 0.9)
                        for x1, _, x2, y2 in _bloklar(kirpik)]
            return list(kutular if kutular is not None else [orta])

        def oku_cift(self, kirpik, k):
            if yol_ is not None:
                # 1.4.3: plakanın ortasındaki piksel: 255 okunur, 254 park
                # aracının plakası, 253 bu karede okunamaz (bulanık).
                v = int(kirpik[int((k.y1 + k.y2) / 2), int((k.x1 + k.x2) / 2)].min())
                if v == 254:
                    return [("35PARK99", 0.99), ("35PARK99", 0.99)]
                if v != 255:
                    return []
            return list(okumalar)

    yol_ = ayar_ek.pop("_yol", None) if ayar_ek else None
    park_ = ayar_ek.pop("_park", ()) if ayar_ek else ()
    sayac = [0]

    class SahteKamera:
        def read(self):
            f = np.full((720, 1600, 3), 90, np.uint8)
            if yol_ is not None:
                # Aracın (beyaz blok) kare kare konumu (tam kare pikseli);
                # üçüncü değer bloğun parlaklığı (okuyucu ona bakar).
                x, y, *d = yol_[min(sayac[0], len(yol_) - 1)]
                sayac[0] += 1
                f[max(0, y):min(720, y + 200), max(0, x):min(1600, x + 300)] = d[0] if d else 255
                for x, y in park_:                     # 1.4.3: park etmiş araç (254)
                    f[y:y + 200, x:x + 300] = 254
            return True, f

        def release(self):
            pass

    def yukle(ayar, dizin=None, hiz=None):
        if yukle_hata:
            raise plaka.PlakaHatasi("model dosyası bulunamadı: (test)")
        return SahtePlakaci()

    def yasak(*a, **k):
        raise AssertionError("test kipi bir şey göndermemeli / günlük açmamalı")

    klasor = tempfile.mkdtemp()
    yol = os.path.join(klasor, "kopru-giris.json")
    with open(yol, "w", encoding="utf-8") as f:
        json.dump({"YON": "GIRIS", "RTSP_URL": "rtsp://u:p@10.0.0.9:554/1",
                   "WEBHOOK_URL": "https://x", "KAMERA_SECRET": "z" * 32,
                   "KIRPMA": "0,0,1600,700", "KIRPMA_HARIC": "",
                   "HIZLANDIRICI": "GPU" if gpu else "CPU",
                   **({"ARAC_MODEL": "yolo11s"} if gpu else {}), **(ayar_ek or {})}, f)
    calisma = tempfile.mkdtemp()
    acildi: list[str] = []
    import hizlandirici
    eski = (plaka.yukle, gunluk.baslat, kopru.requests.post, os.getcwd(), arac.yukle,
            hizlandirici.Hizlandirici.__dict__["ac"])
    plaka.yukle, gunluk.baslat, kopru.requests.post = yukle, yasak, yasak
    arac.yukle = arac_yukle
    hizlandirici.Hizlandirici.ac = classmethod(lambda cls, *a, **k: object())
    try:
        os.chdir(calisma)
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            # A path ends on its frame count (65 frames ≈ 13.5 s alone); 15 s
            # cut it short on a busy machine (06.12), so the time cap is only
            # a safety net there.
            kod = kopru.plaka_testi(yol, sure_sn=120.0 if yol_ else 15.0,
                                    ara_sn=0.1 if yol_ else 0.0,
                                    en_cok_kare=len(yol_) if yol_ else 3,
                                    kamera=lambda url: (acildi.append(url), SahteKamera())[1])
    finally:
        plaka.yukle, gunluk.baslat, kopru.requests.post = eski[:3]
        arac.yukle = eski[4]
        hizlandirici.Hizlandirici.ac = eski[5]
        os.chdir(eski[3])
    # Hiçbir dosya yazılmaz: ne çalışma klasörüne ne ayar klasörüne.
    assert os.listdir(calisma) == [], os.listdir(calisma)
    assert os.listdir(klasor) == ["kopru-giris.json"], os.listdir(klasor)
    return kod, yakala.getvalue(), acildi


def test_plaka_kipi_emin_okuma() -> None:
    """
    `--plaka`: canlı kameradan kutuları, iki kırpıntının okumasını ve süreyi
    yazar; hiçbir şey göndermez, hiçbir şey kaydetmez, günlük açmaz. Emin
    okuma varsa 0 döner.
    """
    kod, c, acildi = _plaka_kipi([("34ABC123", 0.99), ("34ABC123", 0.97)])
    assert kod == 0, c
    assert acildi == ["rtsp://u:p@10.0.0.9:554/1"], acildi
    assert "34ABC123" in c and "EMİN" in c and " ms" in c, c
    assert "hazır" in c.lower(), c
    # 1.3.1: araç bulucunun puanı da her satırda; ms ikisinin toplam süresi.
    assert "Araç bulucu hazır" in c and "araç 0.90" in c, c
    # 1.3.3: iki model köprüde AYNI ANDA çalışır — ayrı süreler ve köprünün
    # yakalayacağı kare hızı (yavaş olana göre) yazılır.
    assert "plaka okuyucu ortalama" in c and "araç bulucu ortalama" in c, c
    assert "kare/sn" in c, c
    # 1.3.4: kırpıntı (1600 px) küçültülüyor → her kutu İKİ yoldan okunur ve
    # sonunda hangisinin kaç emin okuma verdiği yazar (sahada ölçmek için).
    assert "küçük:" in c and "Emin okuma: tam çözünürlükte 3 kare, küçültülmüşte 3 kare" in c, c
    # 1.4.1: her okumada plakanın TAM çözünürlükteki genişliği ve sonunda
    # ortanca + öneri (sektör: en az 130, en iyi 140–160 px).
    assert any(" px" in s and "EMİN" in s for s in c.splitlines()), c
    assert "Plaka genişliği: ortanca" in c, c


def test_plaka_kipi_gpu_kumesi() -> None:
    """
    1.4.2: `--plaka` köprüyle AYNI kümeyi açar (önce grafik işlemcisi) ve
    hangisinde çalıştığını yazar. Eşikler YÜKLENEN bulucunun: gece YOLO11s
    karşılaştırması (ARAC_MODEL=yolo11s) onun eşikleriyle karar verir.
    """
    kod, c, _ = _plaka_kipi([("34ABC123", 0.99), ("34ABC123", 0.97)], gpu=True)
    assert kod == 0, c
    assert "GPU · YOLO11s" in c, c
    assert "Araç bulucu hazır (duran ≥0.20, geçen ≥0.45)" in c, c
    kod, c, _ = _plaka_kipi([("34ABC123", 0.99), ("34ABC123", 0.97)])
    assert "CPU · YOLOX-tiny" in c and "duran ≥0.35, geçen ≥0.60" in c, c


def test_plaka_kipi_izleme_ve_kirpma_alani() -> None:
    """
    1.4.0: `--plaka` köprünün izleyicisini de çalıştırır ve kapı alanının
    doğru çizildiğini sahada gösterir: araç kapıdan girip durunca
    "ARAÇ GİRDİ" ve hangi plakanın gideceği yazılır (yalnızca ekrana).
    Kırpma alanı (çokgen) ve kapı alanı ayar dosyasından okunur.
    """
    # İlk kareler boş (ısınma); araç sonra kapıdan girer ve durur.
    yol = ([(-2000, -2000)] * 3 + [(50, 520)] * 2
           + [(50 + 43 * i, 520 - 21 * i) for i in range(1, 21)] + [(910, 100)] * 30)
    kod, c, _ = _plaka_kipi([("34ABC123", 0.99), ("34ABC123", 0.99)], ayar_ek={
        "KIRPMA": "", "KIRPMA_ALAN": "0,0;1600,0;1600,720;0,720",
        "KAPI_ALANI": "0,400;500,400;600,720;0,720", "_yol": yol})
    assert kod == 0, c
    assert "Araç izleme: kapı alanı var" in c, c
    assert "ARAÇ GİRDİ" in c and "34ABC123 gönderilirdi" in c, c
    assert "İzleme: 1 giriş, 0 çıkış" in c, c
    # 1.4.5: köprünün üç anahtarı burada da (varsayılan açık) ve özet satırı.
    assert "1.4.5: TEK_KARAR=1, IZ_ONAY=1, BYTE_ESLES=1" in c, c
    assert "Tek karar (TEK_KARAR=1): 0 kart aynı geçişin parçası sayıldı" in c, c
    kod, c, _ = _plaka_kipi([("34ABC123", 0.99), ("34ABC123", 0.99)], ayar_ek={
        "KIRPMA": "", "KIRPMA_ALAN": "0,0;1600,0;1600,720;0,720",
        "KAPI_ALANI": "0,400;500,400;600,720;0,720", "_yol": yol,
        "TEK_KARAR": "0", "IZ_ONAY": "0", "BYTE_ESLES": "0"})
    assert kod == 0, c
    assert "1.4.5: TEK_KARAR=0, IZ_ONAY=0, BYTE_ESLES=0" in c, c
    assert "ARAÇ GİRDİ" in c and "34ABC123 gönderilirdi" in c, c
    assert "Tek karar (TEK_KARAR=0): kapalı" in c, c
    # Bozuk kapı alanı: kamera açılmadan 1.
    kod, c, acildi = _plaka_kipi([], ayar_ek={"KAPI_ALANI": "0,0;1,1"})
    assert kod == 1 and "KAPI_ALANI" in c and acildi == [], c


# 1.4.3 PARK_GORUNUR: kırpma alanı sağ altı dışarıda bırakır (park yeri).
PG_ALAN = "0,0;1600,0;1600,250;900,250;900,720;0,720"
PG_ALAN_N = ((0, 0), (1600, 0), (1600, 250), (900, 250), (900, 720), (0, 720))


def test_acik_kirpik() -> None:
    """1.4.3: modellerin kırpıntısı — maskeli olanla aynı boyutta, gri yok, kameranın karesinin kopyası."""
    import numpy as np
    _kopru_yuklu()
    import kopru
    frame = np.random.default_rng(7).integers(0, 256, (720, 1600, 3), dtype=np.uint8)
    kutu = (0, 0, 1600, 720)
    maskeli = kopru.olcekle(kopru.kirp_maskeli(frame, kutu, None, PG_ALAN_N))
    acik, tam = kopru.acik_kirpik(frame, kutu, True)
    assert acik.shape == maskeli.shape, (acik.shape, maskeli.shape)
    assert np.array_equal(acik, kopru.olcekle(kopru.kirp(frame, kutu)))
    assert not np.array_equal(acik, maskeli), "maskeli olanla aynı olmamalı (alanın dışı gerçek)"
    assert np.array_equal(tam, kopru.kirp(frame, kutu))
    assert not np.shares_memory(acik, frame) and not np.shares_memory(tam, frame)
    acik2, tam2 = kopru.acik_kirpik(frame, kutu, False)
    assert tam2 is None and np.array_equal(acik2, acik)
    # Küçültülmeyen kırpıntı da (olcekle aynı diziyi döner) kopya olmalı.
    kucuk = frame[:400, :600].copy()
    acik3, _ = kopru.acik_kirpik(kucuk, (10, 10, 200, 100), False)
    assert np.array_equal(acik3, kopru.kirp(kucuk, (10, 10, 200, 100)))
    assert not np.shares_memory(acik3, kucuk)


def test_izci_alani() -> None:
    """1.4.3: izcinin alanı yalnızca anahtar açık ve çokgen varken (kırpıntının pikselinde)."""
    import numpy as np
    _kopru_yuklu()
    import kopru
    fs, kutu, ks = (720, 1600, 3), (0, 0, 1600, 720), (705, 1568, 3)
    assert kopru.izci_alani(False, fs, kutu, PG_ALAN_N, ks) is None
    assert kopru.izci_alani(True, fs, kutu, None, ks) is None
    r = kopru.izci_alani(True, fs, kutu, PG_ALAN_N, ks)
    assert r is not None and np.allclose(r, kopru._alan_kirpintida(fs, kutu, PG_ALAN_N, ks)), r


def test_plaka_kipi_park_gorunur() -> None:
    """
    1.4.3 (sahip 19.11): PARK_GORUNUR=1 ile `--plaka` köprü gibi — modeller
    alanın dışını görür, yürüyen aracın plakası orada da okunur; alanın
    dışında park etmiş aracınki hiç okunmaz. Araç plakası yalnızca bütün
    gövdesi alanın dışındayken okunabilir (255); başka yerde bulanık (253).
    """
    yol = ([(-2000, -2000)] * 3 + [(50, 520, 253)] * 2
           + [(50 + 38 * i, 520 - 11 * i, 253) for i in range(1, 21)]          # → (810, 300)
           # Bütün gövdesi alanın dışında (x ≥ 900) yürürken okunabilir.
           + [(810 + 30 * i, 300 - 5 * i, 255 if i >= 3 else 253) for i in range(1, 11)]
           + [(1110, 250, 255)] * 30)
    ortak = {"KIRPMA": "", "KIRPMA_ALAN": PG_ALAN,
             "KAPI_ALANI": "0,400;500,400;600,720;0,720", "_park": [(1250, 480)]}
    kod, c, _ = _plaka_kipi([("34ABC123", 0.99), ("34ABC123", 0.99)],
                            ayar_ek={**ortak, "PARK_GORUNUR": "1", "_yol": list(yol)})
    assert "Park görünür" in c, c
    assert "ARAÇ GİRDİ" in c and "34ABC123 gönderilirdi" in c, c
    assert "35PARK99" not in c, c
    # Kapalı (bugün): araç alanın dışına girince gri; plakası hiç okunmaz, park aracı hiç görünmez.
    kod, c, _ = _plaka_kipi([("34ABC123", 0.99), ("34ABC123", 0.99)],
                            ayar_ek={**ortak, "_yol": list(yol)})
    assert "Park görünür" not in c and "35PARK99" not in c and "34ABC123" not in c, c


def test_plaka_kipi_arac_bulucu_yoksa_surer() -> None:
    """Araç bulucu yüklenemese de `--plaka` plakayı sınar (köprü de böyle sürer)."""
    kod, c, _ = _plaka_kipi([("34ABC123", 0.99), ("34ABC123", 0.97)], arac_hata=True)
    assert kod == 0 and "EMİN" in c, c
    assert "Araç bulucu çalışmıyor" in c and "araç 0." not in c, c
    assert "kare/sn" in c and "araç bulucu ortalama" not in c, c


def test_plaka_kipi_belirsiz_ve_kesik() -> None:
    """İki kırpıntı anlaşmazsa "belirsiz", kenara değen plaka "kesik"; emin okuma yoksa 2."""
    kod, c, _ = _plaka_kipi([("34ABC123", 0.99), ("34ABC128", 0.99)])
    assert kod == 2 and "belirsiz" in c and "EMİN" not in c, c
    import plaka
    kenar = plaka.Kutu(600, 2, 800, 40, 0.9)
    kod, c, _ = _plaka_kipi([("34ABC123", 0.99), ("34ABC123", 0.99)], kutular=[kenar])
    assert kod == 2 and "kesik" in c and "34ABC123" not in c, c


def test_plaka_kipi_okuyucu_yoksa_ve_bozuk_ayar() -> None:
    """Okuyucu yüklenemezse ya da kırpma ayarı bozuksa kamera hiç açılmadan 1 döner."""
    kod, c, acildi = _plaka_kipi([], yukle_hata=True)
    assert kod == 1 and "çalışmıyor" in c and acildi == [], c
    kod, c, acildi = _plaka_kipi([], ayar_ek={"KIRPMA": "a,b"})
    assert kod == 1 and "KIRPMA" in c and acildi == [], c
    kod, c, acildi = _plaka_kipi([], ayar_ek={"KIRPMA_HARIC": "0,0,1600,700"})
    assert kod == 1 and "KIRPMA_HARIC" in c and acildi == [], c


# --------------------------------------------- 1.3.0: paket ön/son kontrol ---

def test_paket_surum_sabitleri() -> None:
    """
    paketle derlemeden ÖNCE requirements.txt'deki her sabiti kurulu sürümle
    karşılaştırır: yanlış sürümle derlenmiş bir .exe, sınanmamış bir okuyucu
    demektir (altın çıktı 1.31.0'da ölçüldü). Sabitsiz satır da sorundur.
    """
    import importlib.metadata as md
    import paketle
    pins = paketle.sabitlenenler(os.path.join(BURASI, "requirements.txt"))
    for ad in ("onnxruntime", "flatbuffers", "packaging", "protobuf",
               "opencv-python-headless", "numpy", "requests"):
        assert ad in pins, (ad, pins)
    assert pins["onnxruntime"] == "1.31.0", pins

    d = tempfile.mkdtemp()
    yol = os.path.join(d, "requirements.txt")
    with open(yol, "w", encoding="utf-8") as f:
        f.write(f"# açıklama\nnumpy=={md.version('numpy')}   # BSD\n"
                "requests==0.0.1\nyok-boyle-bir-paket==1.0\n")
    sorunlar = paketle.surum_sorunlari(yol)
    assert len(sorunlar) == 2, sorunlar
    assert any("requests" in s for s in sorunlar) and any("yok-boyle-bir-paket" in s for s in sorunlar)
    with open(yol, "w", encoding="utf-8") as f:
        f.write("numpy\n")
    assert paketle.surum_sorunlari(yol), "sabitsiz satır kabul edildi"


def test_paket_model_kontrolu() -> None:
    """Paketlenecek modeller plaka.py'deki özetlerle birebir olmalı; eksik ya da farklıysa derleme durur."""
    import arac
    import paketle
    import plaka
    assert paketle.model_sorunlari(plaka.MODEL_DIZINI) == []
    d = tempfile.mkdtemp()
    with open(os.path.join(d, plaka.BULUCU.dosya), "wb") as f:
        f.write(b"bozuk")
    sorunlar = paketle.model_sorunlari(d)
    # 1.3.1: araç modeli ve öz sınama resmi de; 1.4.2: YOLO11s de (biri
    # bozuk, dördü eksik).
    assert len(sorunlar) == 5, sorunlar
    for m in (plaka.BULUCU, plaka.OKUYUCU, arac.MODEL, arac.SINAMA, arac.YOLO11S.model):
        assert any(m.dosya in s for s in sorunlar), (m.dosya, sorunlar)
    for ad in (arac.MODEL.dosya, arac.SINAMA.dosya, arac.YOLO11S.model.dosya):
        assert ad in paketle.MODEL_DOSYALARI, ad


def test_model_lisansi_yaninda() -> None:
    """
    Modellerin lisansı ve kaynağı modellerle birlikte durur ve pakete girer:
    iki MIT metni, sürümler, özetler ve bulucu ağırlıklarının lisansının
    belirtilmediği (sahibin 2026-11-06 kabulü).
    """
    import arac
    import plaka
    with open(os.path.join(plaka.MODEL_DIZINI, "LISANS.txt"), encoding="utf-8") as f:
        metin = f.read()
    assert metin.count("MIT License") == 2, metin[:200]
    for gerekli in ("open-image-models", "fast-plate-ocr", plaka.BULUCU.sha256,
                    plaka.OKUYUCU.sha256, plaka.BULUCU.dosya, plaka.OKUYUCU.dosya):
        assert gerekli in metin, gerekli
    # 1.3.1: araç bulucu (YOLOX, Apache-2.0) ve öz sınama resmi.
    # Apache-2.0'ın TAM metni bir kez (başlığı metinde tek geçer) ve YOLOX'un
    # telif satırı (lisans koşulu: bildirimler korunur).
    assert metin.count("TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION") == 1
    assert "Copyright (c) 2021-2022 Megvii Inc." in metin
    for gerekli in ("YOLOX", arac.MODEL.sha256, arac.MODEL.dosya, arac.MODEL.kaynak,
                    arac.SINAMA.sha256, arac.SINAMA.dosya):
        assert gerekli in metin, gerekli
    # 1.4.2: araç bulucu YOLO11s (Ultralytics, AGPL-3.0). AGPL'nin TAM metni bir
    # kez (lisans koşulu: alan herkese lisansın bir kopyası verilir), kaynak
    # kodun yeri, dışa aktarma ve sahibin kararı (yalnızca kendi otoparkımız;
    # satılırsa YOLOX-s) modelin yanında yazılı olmalı.
    y = arac.YOLO11S.model
    assert metin.count("GNU AFFERO GENERAL PUBLIC LICENSE") == 1
    assert "Version 3, 19 November 2007" in metin
    for gerekli in ("YOLO11s", "AGPL-3.0", y.sha256, y.dosya, y.kaynak,
                    "https://github.com/ultralytics/ultralytics", "ultralytics 8.4.210",
                    "yalnızca kendi otoparkımızda", "YOLOX-s"):
        assert gerekli in metin, gerekli


def test_paket_lisanslari_toplanir() -> None:
    """
    Pakete giren her çalışma paketinin lisansı derleme anında KURULU sürümden
    toplanır (elle kopyalanan metin sürümle ayrışırdı); modellerin lisansı da
    eklenir. Lisansı bulunamayan paket derlemeyi durdurur.
    """
    import importlib.metadata as md
    import re
    import paketle

    def kurulu(ad: str) -> bool:
        try:
            md.distribution(ad)
            return True
        except md.PackageNotFoundError:
            return False

    def normal(ad: str) -> str:
        return re.sub(r"[-_.]+", "-", ad).lower()

    # Bu Python'da hangileri kuruluysa (paket venv'inde hepsi; sistem
    # Python'unda requests olmayabilir).
    kokler = [ad for ad in ("numpy", "requests", "onnxruntime", "opencv-python",
                            "opencv-python-headless") if kurulu(ad)]
    assert "numpy" in kokler, kokler
    d = tempfile.mkdtemp()
    klasor = paketle.lisanslari_topla(d, kokler)
    # Paketin kökündeki bu klasör kurulumun izin listesinde olmalı; yoksa
    # program klasörü hiç kısıtlanmaz (sahada 2026-11-07).
    import kurulum
    assert os.path.basename(klasor).lower() in kurulum.PAKET_DOSYALARI, klasor
    dosyalar = sorted(os.listdir(klasor))
    with open(os.path.join(klasor, "LISANSLAR.txt"), encoding="utf-8") as f:
        dizin = f.read()
    satir_adlari = {normal(s.split()[0]) for s in dizin.splitlines()
                    if s and not s.startswith((" ", "Otopark", "("))}
    for ad in kokler:
        dist = md.distribution(ad)
        assert f"{dist.metadata['Name']} {dist.version}" in dizin, (ad, dizin)
        assert any(x.startswith(dist.metadata["Name"] + "-") for x in dosyalar), (ad, dosyalar)
        # Koşulsuz bağımlılıkları da pakete giriyor: onların lisansı da toplanmalı.
        for gereken in dist.requires or []:
            if "extra" in gereken or ";" in gereken:
                continue
            alt = re.match(r"\s*([A-Za-z0-9][A-Za-z0-9._-]*)", gereken).group(1)
            assert normal(alt) in satir_adlari, (ad, alt, sorted(satir_adlari))
    assert "modeller-LISANS.txt" in dosyalar and "fast-plate-ocr" in dizin, (dosyalar, dizin)
    assert "YOLOX" in dizin and "Apache-2.0" in dizin, dizin
    assert "YOLO11s" in dizin and "AGPL-3.0" in dizin, dizin            # 1.4.2
    try:
        paketle.lisanslari_topla(tempfile.mkdtemp(), ["yok-boyle-bir-paket"])
    except SystemExit as e:
        assert "yok-boyle-bir-paket" in str(e), e
    else:
        raise AssertionError("kurulu olmayan paket sessizce geçti")


def test_paket_openvino_secimi() -> None:
    """
    1.4.2: OpenVINO'nun PyInstaller kancası YOK — açıkça toplanmazsa GPU
    eklentisi pakete girmez ve köprü sahada SESSİZCE işlemcide çalışır.
    Hız aracında (sahada çalıştı) olduğu gibi gerekmeyenler girmez: NPU
    (~103 MB), ONNX / IR dışındaki model okuyucuları, .lib ve debug dosyaları.
    openvino_telemetry hiç girmez (OpenVINO onsuz çalışır).
    """
    import paketle
    for ad in ("openvino/libs/openvino_intel_gpu_plugin.dll", "openvino/libs/openvino.dll",
               "openvino/libs/openvino_onnx_frontend.dll", "openvino/libs/openvino_ir_frontend.dll",
               "openvino/libs/openvino_intel_cpu_plugin.dll", "openvino/libs/tbb12.dll",
               "openvino/libs/cache.json", "openvino/_pyopenvino.cp314-win_amd64.pyd"):
        assert paketle.ov_gerekli(ad), ad
    for ad in ("openvino/libs/openvino_intel_npu_compiler.dll",
               "openvino/libs/openvino_intel_npu_plugin.dll", "openvino/libs/openvino.lib",
               "openvino/libs/openvino_tensorflow_frontend.dll",
               "openvino/libs/openvino_pytorch_frontend.dll",
               "openvino/libs/openvino_paddle_frontend.dll", "openvino/libs/openvino_gguf_frontend.dll",
               "openvino/libs/openvino_jax_frontend.dll",
               "openvino/libs/openvino_tensorflow_lite_frontend.dll",
               "openvino\\libs\\tbb12_debug.dll", "cv2/opencv_videoio_ffmpeg4130_64.dll"):
        assert not paketle.ov_gerekli(ad), ad
    assert "openvino_telemetry" in paketle.HARIC
    assert "hizlandirici" in paketle.MODULLER

    def sahte_collect(ad):
        assert ad == "openvino", ad
        return ([("C:/sp/openvino/libs/cache.json", "openvino/libs"),
                 ("C:/sp/openvino/libs/openvino.lib", "openvino/libs")],
                [("C:/sp/openvino/libs/openvino_intel_gpu_plugin.dll", "openvino/libs"),
                 ("C:/sp/openvino/libs/openvino_intel_npu_compiler.dll", "openvino/libs")],
                ["openvino.runtime", "openvino_telemetry"])
    veriler, ikililer, gizli = paketle.ov_toplanacaklar(sahte_collect)
    assert ikililer == [("C:/sp/openvino/libs/openvino_intel_gpu_plugin.dll", "openvino/libs")]
    assert veriler == [("C:/sp/openvino/libs/cache.json", "openvino/libs")]
    assert gizli == ["openvino.runtime"], gizli
    # Seçim PyInstaller kancasıyla yapılır (pyi_kancalari/hook-openvino.py):
    # ~950 dosyayı komut satırına yazmak Windows'un sınırını aşıyordu
    # (WinError 206 — 2026-11-12 sınama derlemesinde görüldü).
    k = paketle.derleme_komutu()
    i = k.index("--additional-hooks-dir")
    kanca = os.path.join(k[i + 1], "hook-openvino.py")
    assert os.path.isfile(kanca), kanca
    with open(kanca, encoding="utf-8") as f:
        assert "ov_toplanacaklar" in f.read()
    assert "--hidden-import" in k and "openvino" in k and "openvino_telemetry" in k
    # Paket bilgisi de girsin (OpenVINO sürümünü kendi bilgisinden okur).
    assert any(k[i:i + 2] == ["--copy-metadata", "openvino"] for i in range(len(k))), k
    import subprocess
    assert len(subprocess.list2cmdline(k)) < 8000, len(subprocess.list2cmdline(k))


def test_paket_derleme_sinamasi_gpu() -> None:
    """
    1.4.2: derleyen bilgisayarda grafik işlemcisi VARSA paketlenmiş .exe'nin
    onu kullanabildiği görülmeli ("Grafik işlemcisi hazır") — yoksa eksik bir
    OpenVINO eklentisi sahada sessizce işlemciye düşerdi.
    """
    import paketle
    tam = ("  ✓ Plaka okuyucu hazır (…).\n  ✓ Araç bulucu hazır (…).\n"
           "  ✓ Grafik işlemcisi hazır (plaka okuyucu, YOLOX-tiny ve YOLO11s öz sınamayı geçti).\n")
    yok = ("  ✓ Plaka okuyucu hazır (…).\n  ✓ Araç bulucu hazır (…).\n"
           "  ! Grafik işlemcisi kullanılamıyor: grafik işlemcisi bulunamadı (aygıtlar: CPU)\n")
    assert paketle.sinama_hatasi(0, tam, gpu_var=True) is None
    assert paketle.sinama_hatasi(0, tam, gpu_var=False) is None
    assert paketle.sinama_hatasi(0, yok, gpu_var=False) is None
    h = paketle.sinama_hatasi(0, yok, gpu_var=True)
    assert h and "grafik işlemcisi" in h.lower(), h
    # Çıkış kodu 0 değilse ya da "hazır" hiç yoksa (1.4.1'in kuralı) yine hata.
    assert paketle.sinama_hatasi(1, tam, gpu_var=False)
    assert paketle.sinama_hatasi(0, "", gpu_var=False)


def test_paket_telemetri_lisansi_listelenmez() -> None:
    """openvino_telemetry pakete girmez: lisans listesinde de görünmez."""
    import importlib.util
    if importlib.util.find_spec("openvino") is None:
        return
    import paketle
    d = tempfile.mkdtemp()
    # requirements.txt'teki gibi: telemetri de sabitli (venv tekrar kurulabilsin).
    klasor = paketle.lisanslari_topla(d, ["openvino", "openvino-telemetry"])
    with open(os.path.join(klasor, "LISANSLAR.txt"), encoding="utf-8") as f:
        dizin = f.read()
    assert "openvino " in dizin.lower(), dizin
    assert "telemetry" not in dizin.lower(), dizin


def test_test_kalintilari_tek_klasorde() -> None:
    """
    Testler hiçbir şey SİLMEZ (sahibin kuralı); bıraktıkları her şey TEK bir
    klasörde toplanır, sahibi onu tek seferde siler: %TEMP%\\otopark-test-
    kalintilari. 2026-11-12'de dağınık 850 klasör 25 GB olmuştu. Alt süreçler
    de (mutasyon, senaryolar) aynı yere yazsın diye TEMP / TMP / TMPDIR da
    oraya çevrilir; iç içe çağrı kökü ikinci kez açmaz.
    """
    import subprocess
    kod = r"""
import os, sys, tempfile
sys.path.insert(0, sys.argv[1])
import kalinti
taban = tempfile.gettempdir()
k = kalinti.klasor("otopark-test-deneme-")
kok = os.path.join(taban, kalinti.KOK_AD)
assert os.path.dirname(k) == kok and os.path.basename(k).startswith("otopark-test-deneme-"), k
for ad in ("TEMP", "TMP", "TMPDIR"):
    assert os.environ[ad] == k, (ad, os.environ[ad])
assert tempfile.gettempdir() == k and os.path.dirname(tempfile.mkdtemp()) == k
ic = kalinti.klasor("otopark-test-ic-")          # alt süreç / iç içe: kök yine aynı
assert os.path.dirname(ic) == kok, ic
print("tamam")
"""
    # Alt süreç GERÇEK %TEMP%'ten başlar (bu dosya koşarken TEMP zaten kökün
    # içindedir); PROGRAMDATA da geçici (test_alt_surecler_programdata_devralmaz).
    import kalinti
    gercek = os.path.dirname(kalinti._kok())
    ortam = {**os.environ, "TEMP": gercek, "TMP": gercek, "TMPDIR": gercek,
             "PROGRAMDATA": tempfile.mkdtemp()}
    r = subprocess.run([sys.executable, "-c", kod, os.path.dirname(os.path.abspath(__file__))],
                       capture_output=True, text=True, encoding="utf-8", errors="replace",
                       env=ortam)
    assert r.returncode == 0 and "tamam" in r.stdout, r.stdout + r.stderr
    # Her test dosyasının koşucusu ve mutasyon / senaryo kökleri kalinti'yi
    # kullanır: %TEMP%'in tepesine doğrudan klasör açan kök kalmadı.
    import glob
    import re
    burasi = os.path.dirname(os.path.abspath(__file__))
    for yol in glob.glob(os.path.join(burasi, "test_*.py")):
        with open(yol, encoding="utf-8") as f:
            metin = f.read()
        assert not re.search(r"kok = tempfile\.mkdtemp\(", metin), yol
        assert 'os.environ["PROGRAMDATA"] = tempfile.mkdtemp(prefix="otopark-test-")' not in metin \
            or "kalinti.klasor" in metin, yol


def test_giris_plaka_sinama_kipi() -> None:
    """
    `--plaka-sina`: modelleri yükler ve öz sınamayı çalıştırır, başka hiçbir
    şey yapmaz. paketle derlenmiş .exe'yi bununla sınar (eksik DLL ya da model
    sahada değil, derlemede yakalanır); sahada da hızlı bir "okuyucu çalışıyor
    mu" sorusudur.
    """
    import io as _io
    from contextlib import redirect_stdout
    import arac
    import giris
    import plaka
    assert "--plaka-sina" in giris.KIPLER
    import hizlandirici
    eski = plaka.yukle, arac.yukle, hizlandirici.Hizlandirici.__dict__["ac"]

    def bozuk(ayar, dizin=None, **_k):
        raise plaka.PlakaHatasi("model dosyası bulunamadı: (test)")

    def kos() -> tuple[int, str]:
        yakala = _io.StringIO()
        with redirect_stdout(yakala):
            kod = giris.KIPLER["--plaka-sina"]()
        return kod, yakala.getvalue()

    def gpu_yok(cls, *a, **k):
        raise plaka.HizlandiriciHatasi("grafik işlemcisi bulunamadı (aygıtlar: CPU)")

    try:
        hizlandirici.Hizlandirici.ac = classmethod(gpu_yok)
        plaka.yukle = lambda ayar, dizin=None, hiz=None: object()
        arac.yukle = lambda ayar, dizin=None, profil=None, hiz=None: object()
        kod, c = kos()
        assert kod == 0 and "Plaka okuyucu hazır" in c and "Araç bulucu hazır" in c, c
        # 1.4.2: grafik işlemcisi yoksa derleme sınaması YİNE geçer (köprü
        # işlemcide çalışır) ama bunu açıkça söyler.
        assert "Grafik işlemcisi kullanılamıyor" in c and "aygıtlar: CPU" in c, c
        plaka.yukle = bozuk
        kod, c = kos()
        assert kod == 1 and "Plaka okuyucu çalışmıyor" in c, c
        # 1.3.1: paketteki araç modeli eksik/bozuksa derleme sınaması da düşmeli.
        plaka.yukle = lambda ayar, dizin=None, hiz=None: object()
        arac.yukle = bozuk
        kod, c = kos()
        assert kod == 1 and "Araç bulucu çalışmıyor" in c, c
        # 1.4.2: grafik işlemcisi varsa okuyucu ve İKİ araç modeli orada da
        # öz sınamadan geçer (paketteki OpenVINO eklentileri derlemede sınansın).
        istenen = []
        hizlandirici.Hizlandirici.ac = classmethod(lambda cls, *a, **k: "hiz")
        plaka.yukle = lambda ayar, dizin=None, hiz=None: istenen.append(("plaka", hiz)) or object()
        arac.yukle = lambda ayar, dizin=None, profil=None, hiz=None: (
            istenen.append(("arac", hiz, (profil or arac.YOLOX_TINY).ad)) or object())
        kod, c = kos()
        assert kod == 0, c
        assert ("plaka", "hiz") in istenen and ("arac", "hiz", "YOLOX-tiny") in istenen \
            and ("arac", "hiz", "YOLO11s") in istenen, istenen
        assert "Grafik işlemcisi hazır" in c and "YOLO11s" in c, c
        # GPU'da biri tutmazsa: derleme sınaması DÜŞER (paket bozuk demektir),
        # sebebi yazılır; işlemci kümesi ayrıca yazılır.
        arac.yukle = lambda ayar, dizin=None, profil=None, hiz=None: (
            bozuk(ayar) if hiz is not None and profil is arac.YOLO11S else object())
        kod, c = kos()
        assert kod == 1 and "Grafik işlemcisinde YOLO11s çalışmıyor" in c, c
    finally:
        plaka.yukle, arac.yukle = eski[:2]
        hizlandirici.Hizlandirici.ac = eski[2]


if __name__ == "__main__":
    testler = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    basarisiz: list[str] = []
    # Bu çalıştırmanın BÜTÜN geçici dosyaları tek klasörde toplanır: testlerin
    # mkdtemp'leri, tuzak, alt süreçlerinkiler (ortamlarını os.environ'dan
    # kurarlar). Eskiden her çalıştırma %TEMP%'e ~20 ayrı klasör bırakıyordu.
    # Klasör SİLİNMEZ; sonunda yolu yazılır, elle temizlenir. Python önce
    # TMPDIR'a bakar (Git Bash onu kurabilir), o yüzden üçü birden atanır.
    import kalinti
    kok = kalinti.klasor("otopark-test-kurulum-")     # tek klasörde; TEMP/TMP/TMPDIR da
    # Her test PROGRAMDATA olarak BOŞ bir tuzak klasörünü devralır. Kendi
    # geçici klasörünü kurmayı unutan test oraya yazar — makinenin gerçek
    # C:\ProgramData\Otopark klasörüne değil — ve o test FAIL olur. Her testten
    # önce yeniden atanır; yine de değiştirip GERİ KOYMAYAN test FAIL olur:
    # testi tek başına çağıran birinde sonraki kod başka klasöre bakardı.
    tuzak = tempfile.mkdtemp(prefix="otopark-test-")
    for t in testler:
        os.environ["PROGRAMDATA"] = tuzak
        hata = None
        try:
            t()
        except Exception as e:
            hata = str(e)
        ek = []
        if os.environ.get("PROGRAMDATA") != tuzak:
            ek.append("PROGRAMDATA'yı geri koymadı")
        sizan = _tuzaktakiler(tuzak)
        if sizan:
            ek.append("devralınan PROGRAMDATA'ya yazdı: " + ", ".join(sizan))
            tuzak = tempfile.mkdtemp(prefix="otopark-test-")   # sonrakiler temiz başlasın
        if ek:
            hata = " | ".join(([hata] if hata else []) + ek)
        if hata is None:
            print(f"  PASS  {t.__name__}")
        else:
            basarisiz.append(t.__name__)
            print(f"  FAIL  {t.__name__}: {hata}")
    print(f"\n{len(testler) - len(basarisiz)}/{len(testler)} geçti")
    print(f"Geçici dosyalar: {kok}")
    if basarisiz:
        # Uzun çıktıda tek bir FAIL satırı gözden kaçıyordu (10.10'daki 70/71'in
        # adı bu yüzden bilinmiyor); adlar sonda bir kez daha yazılır.
        print("BAŞARISIZ: " + ", ".join(basarisiz))
    sys.exit(1 if basarisiz else 0)
