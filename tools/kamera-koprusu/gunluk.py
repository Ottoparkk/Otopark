# -*- coding: utf-8 -*-
"""
Köprünün ekrana yazdığı her şeyi bir dosyaya da yazar.

NEDEN: kurulan hâlinde köprüyü Görev Zamanlayıcı SYSTEM olarak başlatıyor ve o
sürecin konsolu YOK. `print()` çıktısı hiçbir yere gitmiyor — README'nin
"ilk günün kayıtlarını izleyin" tavsiyesi de, her gönderim ve reddin
yazdırılması da, kurulmuş sistemde karşılığı olmayan cümlelerdi.

Bu, sessiz arızanın en pahalı hâli: köprü 03:00'te ölürse girişler kaydedilmeyi
bırakır ve okumayı kesmiş bir kamera, arabası olmayan bir otoparka benzer.

`print` çağrılarını `logging`e çevirmek yerine `sys.stdout` sarmalanıyor: 60'tan
fazla çağrı yerine dokunmadan hepsi kayda giriyor, elle çalıştırma yolu da
birebir aynı kalıyor.
"""
from __future__ import annotations

import atexit
import io
import os
import re
import sys
import threading
import time

AZAMI_BOYUT = 2 * 1024 * 1024      # 2 MB; ~5 günlük yoğun trafik
YEDEK_SAYISI = 2                   # toplam ~6 MB tavan


# rtsp://kullanici:sifre@host[:port]/yol — yalnızca YETKİ bölümü, ilk "/"ye
# kadar. Yolun içine taşan bir kalıp, şifreyi gizlerken adresin tamamını da
# gizler ve kayıt tanı için işe yaramaz hâle gelir.
_YETKI = re.compile(r"(rtsp://)([^/\s]+)", re.IGNORECASE)


def _maskele(m: "re.Match[str]") -> str:
    sema, yetki = m.group(1), m.group(2)
    if "@" not in yetki:
        return m.group(0)
    # SON "@" — RFC 3986: kimlik bilgisi orada biter. `partition` ile ilki
    # alınsaydı "p@ss" gibi bir şifrenin "ss" kısmı kayda düşerdi ve "@"
    # şifrelerde yaygın.
    kimlik, _, host = yetki.rpartition("@")
    kullanici, ayrac, _ = kimlik.partition(":")
    if not ayrac:
        return m.group(0)                       # şifre yok, gizlenecek bir şey yok
    return f"{sema}{kullanici}:•••@{host}"


def gizle(metin: str) -> str:
    """
    Kamera şifresini RTSP adresinden siler.

    Kayıt dosyası eklenmeden önce bu şifre kimsenin bakmadığı bir konsola
    yazılıyordu; artık diske YAZILIYOR ve orada kalıyor — yani kaydı eklemek,
    düzelttiği görünürlük sorununun yanında yeni bir sızıntı açıyordu. Tek tek
    çağrı yerlerini düzeltmek yerine burada süzülüyor: sonradan eklenen bir
    `print` de kendiliğinden kapsanıyor.
    """
    return _YETKI.sub(_maskele, metin)


# Bir köprünün bağlanabileceği şeritler — TEK tanım. Kurulum, kaldırma ve
# köprünün kendisi buradan okur: liste altı ayrı yerde elle yazılıyken üçüncü
# şerit (ORTAK) eklendiğinde her birinin tek tek bulunması gerekti.
#
# ORTAK = tek kapı: araçlar aynı yerden girip çıkıyor. Köprü için bir fark
# yok (gördüğünü gönderir); giriş mi çıkış mı olduğuna SUNUCU bilet durumundan
# karar verir. O yüzden ORTAK hiçbir yerde GIRIS'e "yuvarlanmaz".
SERITLER = ("GIRIS", "CIKIS", "ORTAK")

# Soru ve hata metinlerinde aynı cümle: şeritler ve tek kapının ne demek olduğu.
SERIT_SECENEKLERI = "GIRIS / CIKIS / ORTAK (tek kapı: giriş ve çıkış aynı yerden)"


# Sunucunun köprüyü REDDETTİĞİNİ söyleyen satırların sabit metinleri. Köprü
# (kopru.py) bunları yazar, `durum` (durum.py) bunları arar; ikisi aynı sabiti
# kullanmazsa bir taraftaki küçük bir yazım değişikliği, reddedilen bir köprüyü
# yeniden "ÇALIŞIYOR" gösterirdi.
RED_ISARETI = "sunucu kimliği reddetti"          # 401: kamera kaldırıldı / devre dışı
KAPALI_ISARETI = "sunucu kamera girişini kapalı bildirdi"   # 403: ayar kapalı
KABUL_ISARETI = "sunucu kimliği yeniden kabul etti"
# 410 + KAMERA_KAPALI (sahip kararı 20.11): kamera girişi kapalıyken görülen araç
# ATILDI, kuyrukta beklemez. Ret SAYILMAZ; `durum` kapalılığı kalbin 403'ünden
# (KAPALI_ISARETI) bilir.
KAMERA_KAPALI_ATILDI_ISARETI = "kamera girişi kapalı — araç atıldı"
# 409 + SERIT_UYUSMAZ: kamera uygulamada ÖBÜR şeride eşleştirilmiş.
SERIT_ISARETI = "sunucu şeridi reddetti"
# Kamera tarafı: köprü çalışıyor ve kayıt yazıyor ama görüntü alamıyor.
KAMERA_YOK_ISARETI = "kamera açılamadı"
KARE_YOK_ISARETI = "kare alınamadı"
KAMERA_VAR_ISARETI = "kamera bağlandı"
# 1.2.2: kamera, köprünün kayıtlı şifresini REDDETTİ (tek bir RTSP sınaması
# 401 aldı). Köprü o zaman akışı hiç açmaz ve uzun bekler — eski şifreyle
# her birkaç saniyede bir giriş denemek kameranın hesabını kilitli tutuyordu.
SIFRE_RED_ISARETI = "kamera şifreyi reddetti"
# Boş şerit öğrenme (1.2.0). Hata DEĞİLLER — "[i]" ile yazılır; `durum` onları
# ayrı sayar ve atlanan satırı kameranın görüntü verdiğinin kanıtı sayar.
BOS_GORUNTU_ISARETI = "boş şerit görüntüsü (sunucu: araç yok)"   # 422 + arac_yok
BOS_OGRENILDI_ISARETI = "boş şerit öğrenildi"
BOS_ATLANDI_ISARETI = "boş şerit — gönderilmedi"
# 1.2.5: durmadan geçen aracın en keskin karesi gönderiliyor (bariyersiz kapı).
# Duran araçta satır hâlâ "araç durdu". İkisi de kameranın çalıştığının işareti.
ARAC_GECTI_ISARETI = "araç geçti"
# 1.2.6: kameranın kendi araç olayları (olay.py) ve onlara bağlı gönderim kapısı.
OLAY_BAGLI_ISARETI = "kamera araç olaylarına bağlanıldı"
OLAY_YOK_ISARETI = "kamera araç olayları alınamıyor"
OLAY_DOGRULANDI_ISARETI = "araç olayları doğrulandı — yalnızca araçlar gönderilecek"
OLAY_ATLANDI_ISARETI = "araç olayı yok — gönderilmedi"
OLAY_GERI_DONUS_ISARETI = "araç olayı gelmiyor — hareketle çalışılıyor"
AYRILIS_ISARETI = "gönderilmiş araç — tekrar gönderilmedi"
# Açılışta kapının neden hiç açılmayacağı (durum ekranı okur).
OLAY_DINLENMIYOR_ISARETI = "kamera araç olayları dinlenmiyor"
OLAY_KAPALI_ISARETI = "araç olayı kapısı kapalı"
# 1.2.1. Sunucunun İLK kalp atışını kabul ettiği an (bir kez yazılır): kurulum
# sihirbazı köprüyü ancak bunu görünce "çalışıyor" sayar.
SUNUCU_TAMAM_ISARETI = "sunucu bağlantısı doğrulandı"
# Kalp atışı sunucuya hiç ulaşamadı (ağ / internet).
KALP_YOK_ISARETI = "kalp gönderilemedi"
# Araç gönderimi sunucuya hiç ulaşamadı (ağ / internet). Metin 1.2.4'ten önce
# de buydu; sabit olması `durum`un aynı kelimeyi araması için.
AG_HATASI_ISARETI = "ağ hatası"
# 1.2.4: ağ hatasından sonra sunucudan İLK cevap geldi (bir kez yazılır).
# Olmasaydı kayıttaki son ağ sözü hata olarak kalır, `durum` interneti dönmüş
# bir köprüyü "İNTERNET YOK" gösterirdi.
AG_DONDU_ISARETI = "internet bağlantısı geri geldi"
# 1.2.4: bekçi, yakalama döngüsünün BEKCI_SN boyunca hiç ilerlemediğini gördü
# ve süreci kapattı (görev onu bir dakika içinde yeniden başlatır).
TAKILDI_ISARETI = "köprü takıldı"
# 1.3.0: gönderim kutusu (giden.py). Her araç gönderilmeden önce diske yazılır;
# bunlar o kutunun sorunları. `durum` kutunun kendisini sayar (giden.ozet).
GIDEN_DOLU_ISARETI = "gönderim kutusu dolu"
GIDEN_YAZILAMADI_ISARETI = "gönderim kutusuna yazılamadı"
GIDEN_BOZUK_ISARETI = "gönderim kutusunda bozuk kayıt"
# 1.3.0: plaka okuyucu (plaka.py / okuma.py). "Plakasız hareket" hata değil
# ("[i]"): yaya, gölge, kadraja giren bir şey — sayılır, gönderilmez.
PLAKASIZ_ISARETI = "hareket — plaka görülmedi"
OKUYUCU_BOZUK_ISARETI = "plaka okuyucu çalışmıyor"
# 1.4.3: çalışırken bozulan okuyucu / bulucu bir süre sonra yeniden denenir;
# tutarsa bu satır yazılır (durum: SON söz, sağlık yeniden yeşil).
OKUYUCU_DONDU_ISARETI = "plaka okuyucu yeniden çalışıyor"
PLAKA_HAZIR_ISARETI = "plaka okuyucu hazır"
PLAKA_KAPALI_ISARETI = "plaka okuyucu kapalı"
# 1.3.1: araç bulucu (arac.py). Çalışmıyorsa köprü 1.3.0 kuralıyla sürer
# (duran plakasız her şey personele) — araç kaybolmaz, sağlık kırmızı olmaz.
ARAC_HAZIR_ISARETI = "araç bulucu hazır"
ARAC_BOZUK_ISARETI = "araç bulucu çalışmıyor"
ARAC_DONDU_ISARETI = "araç bulucu yeniden çalışıyor"
ARAC_KAPALI_ISARETI = "araç bulucu kapalı"
# 1.4.2: modeller hangi kümede çalışıyor ("GPU · YOLO11s" / "CPU · YOLOX-tiny").
# Grafik işlemcisi kullanılamazsa ya da çalışırken bozulursa köprü DÜŞMEZ:
# işlemcideki 1.4.1 kümesine geçer — araç kaybolmaz, yalnızca yavaşlar.
MODELLER_ISARETI = "modeller çalışıyor"
GPU_YOK_ISARETI = "grafik işlemcisi kullanılamıyor"
GPU_BIRAKILDI_ISARETI = "grafik işlemcisi bırakıldı"
# Geri dönüş (hizlandirici.GpuGeriDonus): işlemcideyken 30 sn'de bir denenir.
GPU_GERI_GELDI_ISARETI = "grafik işlemcisi geri geldi"
GPU_HALA_YOK_ISARETI = "grafik işlemcisi hâlâ kullanılamıyor"
# 10 dk'da dönmezse sakin anda (saatte en çok bir) — TAKILDI değil: durum
# ekranı bunu "durmuş" saymaz.
GPU_YENIDEN_BASLAT_ISARETI = "grafik işlemcisi için köprü yeniden başlatılıyor"
# Duran plakasız şeyde araç görülmedi: gönderilmez (PLAKASIZ ile aynı satırda).
ARAC_YOK_ISARETI = "araç görülmedi"
# Karar anında durulan kare henüz ölçülmemişti: 1.3.0 kuralı (personele).
# Sık görülürse dizüstü yavaş demektir.
ARAC_YETISMEDI_ISARETI = "araç bulucu durulan kareye yetişmedi"
# Durmadan geçen, plakası okunamayan araç personele bırakıldı. PLAKASIZ_ISARETI
# içermez: "plakasız hareket" sayımına girmesin.
PLAKASIZ_ARAC_ISARETI = "plakasız araç geçti"
# 1.4.0: araç izleme (takip.py). Kapalıysa köprü 1.3.4 geçiş kuralıyla sürer
# (TAKIP=0, araç bulucu yok/bozuk) — hata değil, sağlık kırmızı olmaz.
TAKIP_ACIK_ISARETI = "araç izleme açık"
TAKIP_KAPALI_ISARETI = "araç izleme kapalı"
TAKIP_KAPANDI_ISARETI = "araç izleme kapandı"
# Olaylar: hiçbiri plaka içermez. GİRDİ / ÇIKTI / ESKİ / KAPISIZ gönderir;
# ötekiler yalnızca kayda yazılır.
GIRDI_ISARETI = "araç girdi"
CIKTI_ISARETI = "araç çıktı"
ESKI_GIRDI_ISARETI = "araç kapıdan otoparka geçti (köprü açılırken kapıdaydı) — personele"
KAPISIZ_ISARETI = "araç hareketi bitti (kapı alanı yok)"
ICERIDE_ISARETI = "otopark içinde hareket — sayılmadı"
GERI_DONDU_ISARETI = "kapıdan geri döndü — sayılmadı"
KAPIDA_BEKLIYOR_ISARETI = "kapı alanında uzun bekleyen araç (kapı alanı park yerine mi çizildi?)"
# 1.4.1: giriş / çıkış kapıda görülmeden, aracın hızından anlaşıldı (hızlı ya
# da kapıda bulucunun göremediği araç). Girdi / çıktı satırının parantezinde.
KAPIDA_GORULMEDI_ISARETI = "kapıda görülmedi"
# 1.4.1: kapıda yalnızca BİR karede görülen hareketli araç — yönü bilinmez,
# plakası okunsa bile personele (Çözülmemiş kayıt) gider.
TEK_KARE_ISARETI = "araç tek karede görüldü — personele"
# 1.4.5 B (IZ_ONAY, sahibin kararı 22.11): tek karede görülen aracın plakası
# hiç okunmadı — kart AÇILMAZ (sahada çoğu bir aracın parçasıydı); klip kalır.
TEK_KARE_ONAYSIZ_ISARETI = "tek karede görüldü, plaka okunmadı — kart açılmadı"
# 1.4.11 (25.12 17:52-18:00): lamba titremesinin koyu bantları boş avluda araç
# gösterir; o sırada plakasız kart açılmaz (takip.IsikBandi).
ISIK_BOZUK_ISARETI = "ışık bozuk (görüntü bantlı), plaka okunmadı — kart açılmadı"
# 1.4.2 (A2): kapı alanında kaybolan, hiç otoparkta görülmemiş, kararsız araç
# (sahada 11.11 beş araç böyle iz bırakmadan kayboldu) — yönü bilinmez.
KAPIDA_KAYBOLDU_ISARETI = "araç kapı alanında kayboldu — yönü bilinmiyor — personele"
# 1.4.9 B (sahibin kararı 02.12; 35EK1468): otoparkın içinden kırpıntının çıkış
# kenarında (CIKIS_KENARI) hareket hâlinde kayboldu — olası çıkış, plakasız kart.
KENARDAN_CIKTI_ISARETI = "araç kenardan çıktı — olası çıkış — personele"
# 1.4.2 (A2): olay vermeden biten her araç izi bir satır (sessiz kayıp görünsün).
KARARSIZ_ISARETI = "iz kararsız bitti"
# 1.4.5 A (TEK_KARAR): kart olacak iz, aynı geçişin başka bir kararının
# (aynı aracın) parçası sayıldı — kart gönderilmedi, klibi yazılır.
EMILDI_ISARETI = "aynı aracın parçası sayıldı"
# 1.4.6 J (sahibin kararı 25.11): kenardan kapı alanına girip aynı kenardan
# dönen plakasız araç — kart açılmaz, klibi yazılır.
KAPIDA_DONDU_ISARETI = "kapı alanında dönüp gitti — kart açılmadı"
# 1.4.6 K: aynı iz kapıdan girip 2 dk içinde çıktı — çıkış işaretli gider.
AYNI_IZ_DONDU_ISARETI = "aynı iz girip çıktı — çıkış işaretli gönderildi"
# 1.4.11: az önce çıkan araç sokaktan geri geldi; girişinin saati ileri alındı.
GERI_GELDI_ISARETI = "az önce çıkan araç geri geldi — giriş gönderildi"
# 1.4.9 (55TA530, sahibin kararı 04.12): girişte tek görünümle giden plakanın
# izi sonra bir karakter farklı plakayı olağan kuralla okudu. Plaka yazılmaz.
AYNI_IZ_DUZELTME_ISARETI = "aynı izde daha iyi okuma — plaka düzeltmesi istendi"
# 1.4.6 E2: kapıda kararı bekleyen araç varken içeride sorusu bekletilir.
ICERIDE_ERTELENDI_ISARETI = "içeride sorusu ertelendi — kapıda karar bekleyen araç var"
# 1.4.6 L: kartın en iyi plaka kırpığı bu bilgisayara yazıldı (PLAKA_KIRPIK).
PLAKA_KIRPIK_YAZILDI_ISARETI = "plaka kırpığı yazıldı"
# 1.4.3 (1d): yönü bilinmeyen olayın klibi diske yazıldı (KLIP=1). Adında
# plaka YOK: İstanbul saati, iz, olay, islem_id'nin ilk 8'i.
KLIP_ISARETI = "klip yazıldı"
# 1.4.2 (B6): tek kapıda içeride gezen, plakası emin okunan araç "içeride"
# ipucuyla sunucuya soruldu (bileti yoksa sunucu çözülmemiş kayıt açar).
ICERIDE_SORULDU_ISARETI = "içeride görülen araç sunucuya soruldu"
# 1.4.1: plaka tek karede %95'e ulaşmadı ama en az üç farklı görünümde AYNI
# okundu (çok karede birleştirme, PLAKA_BIRLESIK) — denetim için kayda yazılır.
BIRLESIK_ISARETI = "plaka birden çok karede aynı okundu (birleşik)"
# 1.4.3 (sahibin kararı 17.11): tek kapıda yönü bilinmeyen olayın emin plakası
# kart değil PLAKA olarak gitti (sunucu bilet durumundan karar verir).
YON_BILINMIYOR_ISARETI = "yönü bilinmiyor — emin plaka gönderildi"

# 1.4.3: kalp atışında sunucuya giden sürüm. paketle.SURUM ile aynı (test_kurulum).
KOPRU_SURUMU = "1.4.11"
YON_DISI_ISARETI = "şeridin yönüne ters — gönderilmedi"
KAPI_ALANI_YOK_ISARETI = "kapı alanı kullanılamıyor"
# Emin olunamayan araç sunucuda "Çözülmemiş kayıt" oldu (422 + istisna).
PERSONELE_ISARETI = "personele bırakıldı"
# Sunucu "okunamadi"yı tanımıyor (webhook güncellenmemiş): araç KAYIT DIŞI.
ESKI_SUNUCU_ISARETI = "sunucu okunamadı kaydını yazmadı"
# Çıkış şeridinde okunamayan araç sunucuya gitmez (orada parayı insan alır).
CIKIS_OKUNAMADI_ISARETI = "çıkış şeridinde okunamayan araç"
# Bu bilgisayarın saati sunucununkinden SAAT_TOLERANS_SN'den fazla farklı.
# Köprü her aracı bu saatle damgalar ve ücret o damgadan hesaplanır.
SAAT_ISARETI = "bilgisayarın saati sunucudan farklı"
# 1.4.8 N5 (01.12 11:59, 35TN088): içeride sorusu sorulmadı — plaka son
# PLAKA_ICERIDE_TAZE_SN içinde okunmadı (araç gitmiş, eski iz kalmış olabilir).
ICERIDE_ESKI_PLAKA_ISARETI = "içeride sorusu sorulmadı — plaka eskiden okunmuştu"
SAAT_TOLERANS_SN = 60


def saat_farki(tarih: str | None, simdi: float) -> float | None:
    """
    Bu bilgisayarın saati, sunucunun HTTP `Date` başlığına göre kaç saniye
    İLERİ (eksi: geri). Başlık yoksa ya da anlaşılmazsa None — o zaman hüküm
    verilmez.

    Sunucu tarafında saat hep doğru (Supabase NTP'li); dolayısıyla fark, bu
    bilgisayarın kaymasıdır. Yolculuk süresi birkaç saniyeyi geçmez, tolerans
    dakika ölçeğinde.
    """
    if not tarih:
        return None
    try:
        from email.utils import parsedate_to_datetime
        d = parsedate_to_datetime(tarih)
    except Exception:
        return None
    if d is None or d.tzinfo is None:
        return None
    return simdi - d.timestamp()


def saat_farki_metni(saniye: float) -> str:
    """'10 dakika ileri' / '45 saniye geri' — ekranda ve kayıtta aynı cümle."""
    yon = "ileri" if saniye > 0 else "geri"
    dakika = round(abs(saniye) / 60)
    if dakika >= 1:
        return f"{dakika} dakika {yon}"
    return f"{round(abs(saniye))} saniye {yon}"


def kayit_klasoru() -> str:
    return os.path.join(
        os.environ.get("PROGRAMDATA", os.path.expanduser("~")), "Otopark", "kayit"
    )


def kayit_yolu(yon: str) -> str:
    ad = (yon or "kopru").lower().replace(os.sep, "_")
    return os.path.join(kayit_klasoru(), f"kopru-{ad}.log")


class _Kayit:
    """
    TEK kayıt dosyası: tutamaç, kilit, boyut ve döndürme.

    stdout ve stderr bunu PAYLAŞIR. Eskiden ikisi aynı dosyayı ayrı ayrı
    açıyordu ve Windows'ta Python dosyayı silme/yeniden adlandırma paylaşımı
    olmadan açar: biri döndürmeye kalkınca öbürünün açık tutamacı yüzünden
    yeniden adlandırma hep başarısız oluyor, dosya sınırsız büyüyor ve o andan
    sonra her satırda kapat/aç yapılıyordu (bu bilgisayarda ölçüldü).

    Hiçbir hata köprüyü öldürmemeli: dosya yazılamazsa sessizce devre dışı
    kalır ve konsol yolu sürer.
    """

    def __init__(self, yol: str, hata_akisi=None) -> None:
        self._yol = yol
        self._dosya = None
        self._boyut = 0
        self._kilit = threading.Lock()         # gönderici iş parçacığı da yazar
        self._ac(hata_akisi)

    def _ac(self, hata_akisi=None) -> None:
        try:
            os.makedirs(os.path.dirname(self._yol), exist_ok=True)
            self._dosya = open(self._yol, "a", encoding="utf-8", errors="replace")
            self._boyut = self._dosya.tell()
        except Exception as e:
            self._dosya = None
            # Asıl akışa yaz, kendimize değil: kendimize yazmak sonsuz döngü.
            if hata_akisi is not None:
                try:
                    hata_akisi.write(f"[!] kayıt dosyası açılamadı ({self._yol}): {e}\n")
                except Exception:
                    pass

    @property
    def acik(self) -> bool:
        return self._dosya is not None

    def _dondur(self) -> None:
        """
        Dosyayı sırayla kaydırır. Windows açık dosyayı yeniden adlandıramaz, o
        yüzden önce kapatılır; `os.replace` hedefin üstüne yazar (`os.rename`
        var olan dosyada patlar).

        Kaydırma başarısız olursa (biri dosyayı `Get-Content -Wait` ile
        izliyorsa olur) kayıt tutmaya devam edilir: dönmeyen bir dosya,
        kaybolan kayıtlardan iyidir.
        """
        try:
            self._dosya.close()
        except Exception:
            pass
        self._dosya = None
        try:
            # En eskiden başlayarak kaydır: .1 -> .2, sonra log -> .1.
            # Ters yönde dönülürse log her turda aynı .1'in üstüne yazar ve
            # YEDEK_SAYISI kaç olursa olsun tek yedek tutulur.
            for i in range(YEDEK_SAYISI, 0, -1):
                kaynak = f"{self._yol}.{i - 1}" if i > 1 else self._yol
                hedef = f"{self._yol}.{i}"
                if os.path.exists(kaynak):
                    os.replace(kaynak, hedef)   # rename var olan hedefte patlar
        except Exception:
            pass
        self._ac()

    def yaz(self, metin: str) -> None:
        with self._kilit:
            if self._dosya is None:
                return
            try:
                # Kaydırma yazmadan ÖNCE: sonra kaydırılırsa taşıran satır da
                # yedeğe gider ve etkin dosya BOŞ kalır. O an `durum` komutu
                # tail'i boş görür ve sağlıklı bir köprüyü "kayıt yok" diye
                # bildirir.
                if self._boyut and self._boyut + len(metin) > AZAMI_BOYUT:
                    self._dondur()
                if self._dosya is None:
                    return
                self._dosya.write(metin)
                self._dosya.flush()
                self._boyut += len(metin)
            except Exception:
                try:
                    self._dosya.close()
                except Exception:
                    pass
                self._dosya = None      # bir daha denenmez; köprü sürer

    def flush(self) -> None:
        with self._kilit:
            if self._dosya is not None:
                try:
                    self._dosya.flush()
                except Exception:
                    pass


class _Ikili(io.TextIOBase):
    """
    Bir akış (stdout ya da stderr): hem kendi konsoluna hem ORTAK kayda yazar.

    `kayit` verilmezse kendi kaydını açar (testler ve tek akışlı kullanım);
    `baslat` iki akışa AYNI kaydı verir — bkz. _Kayit.
    """

    def __init__(self, akis, yol: str, kayit: _Kayit | None = None) -> None:
        self._akis = akis                      # None olabilir (konsolsuz .exe)
        self._kayit = kayit if kayit is not None else _Kayit(yol, akis)
        self._yerel = threading.local()        # yarım satırlar, iş parçacığı başına

    def write(self, s: str) -> int:  # type: ignore[override]
        if not s:
            return 0
        if self._akis is not None:
            try:
                self._akis.write(s)
            except Exception:
                self._akis = None       # konsol gittiyse dosya yolu sürsün
        if not self._kayit.acik:
            return len(s)

        # Satırlar İŞ PARÇACIĞI BAŞINA tamponlanıyor. `print()` metni, ayracı
        # ve satır sonunu AYRI write() çağrılarıyla yazar: kilit tek çağrıyı korur
        # ama iki çağrı arasında öteki iş parçacığı araya girer ve satırlar
        # birbirinin içine geçer. Köprüde bu gerçek bir durum — yakalama
        # döngüsü "[i] araç durdu" yazarken gönderici "[+] gönderildi"
        # yazıyor — ve bozulan şey tek tanı kaydı oluyor.
        tampon = getattr(self._yerel, "metin", "") + s
        *tam, kalan = tampon.split("\n")
        self._yerel.metin = kalan
        if tam:
            damga = time.strftime("%d.%m %H:%M:%S")
            self._kayit.yaz(
                "".join((f"{damga}  {gizle(r)}\n" if r else "\n") for r in tam)
            )
        return len(s)

    def flush(self) -> None:  # type: ignore[override]
        kalan = getattr(self._yerel, "metin", "")
        if kalan:
            self._yerel.metin = ""
            damga = time.strftime("%d.%m %H:%M:%S")
            self._kayit.yaz(f"{damga}  {gizle(kalan)}\n")
        if self._akis is not None:
            try:
                self._akis.flush()
            except Exception:
                pass
        self._kayit.flush()

    def isatty(self) -> bool:  # type: ignore[override]
        return bool(self._akis is not None and getattr(self._akis, "isatty", bool)())


def baslat(yon: str) -> str | None:
    """
    stdout/stderr'i kayıt dosyasına bağlar. Köprünün başında bir kez çağrılır.
    Dosya yolunu döndürür (açılamadıysa yine de yol döner — `durum` onu arar).
    """
    yol = kayit_yolu(yon)
    try:
        # İki akış, TEK kayıt: ayrı tutamaçlar Windows'ta döndürmeyi
        # imkânsız kılıyordu (bkz. _Kayit).
        kayit = _Kayit(yol, sys.stdout)
        sys.stdout = _Ikili(sys.stdout, yol, kayit)
        sys.stderr = _Ikili(sys.stderr, yol, kayit)
    except Exception:
        return None
    print(f"[i] ——— köprü başladı ({yon}) — pid {os.getpid()} ———", flush=True)

    # Çıkış izi. Bunsuz `durum` komutu, başlar başlamaz ölmüş bir köprüyü
    # SAĞLIKLI gösteriyordu: tek ölçüt kayıt dosyasının tazeliğiydi ve ölmek
    # de dosyayı tazeler. Yanlış yönde yanılan bir sağlık göstergesi,
    # göstergesizlikten kötüdür — kimse bakmayı bırakır.
    #
    # `atexit` sys.exit ve normal dönüşte çalışır; taskkill ya da elektrik
    # kesintisinde çalışmaz, ama o durumda dosya zaten bayatlar ve tazelik
    # ölçütü yakalar. İki kontrol birbirinin açığını kapatıyor.
    atexit.register(_bitis, yon)
    return yol


def _bitis(yon: str) -> None:
    try:
        print(f"[!] ——— köprü durdu ({yon}) ———", flush=True)
    except Exception:
        pass
