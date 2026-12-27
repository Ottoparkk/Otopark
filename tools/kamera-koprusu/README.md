# Kamera köprüsü

Watches an IP camera from a computer at the car park, **reads the plate on that
computer** and posts the plate text to `kamera-webhook`. **Nothing in this
folder is part of the web app** — it is not built, typechecked or deployed with
it. It runs on hardware you own.

The camera never touches the internet. It talks to this machine over the LAN;
this machine talks out. That is the whole security argument for the bridge.

## How it reads plates (1.3.0)

Owner decision, 2026-11-06. Up to 1.2.6 the bridge sent a photo and the server
read it with a cloud model, and a camera event (SMD, "vehicle") decided which
passes were cars. On site the photos were often taken at the wrong moment (the
plate cut at the crop's edge), reads failed, and tuning the camera's SMD / IVS
settings cost far more time than it saved. Both are gone:

- **Plate finder:** YOLOv9 (`yolo-v9-t-640`, open-image-models, ONNX). Code MIT;
  the weights' licence is not stated upstream — the owner accepted that risk.
  Not YOLOv8 / Ultralytics (AGPL-3.0).
- **Plate reader:** fast-plate-ocr `cct-s-v2-global` (ONNX, weights MIT). It won
  the bake-off: 97.5 % fully correct on 2,359 Turkish plates (RapidOCR 74.3 %).
- **Only sure reads are sent as plates.** Every plate box is read twice — tight
  and widened — and counts only if both texts agree and every character is at
  least 95 % likely; across frames the plate needs votes from two different
  views (one view is enough only at ≥ 99 %). Measured: **0 confident-wrong reads** on the public set and the site's
  photos. Anything less sure goes to staff with the photo ("Çözülmemiş
  kayıtlar"); there is no cloud read and no guess.
- **Grammar-constrained:** the reader may only produce a valid Turkish plate
  (province 01–81, the same pattern as the server's `vlm.ts`), and it never
  "fixes" an O into a 0 blindly — a forced character keeps its low probability
  and makes the read unsure.
- No per-read cost, no internet wait for reading, no camera menu to tune. About
  100–150 ms per frame on the site laptop's CPU.

The crop still carries the accuracy: the plate must be big enough in it. Since
1.3.0 the box can be drawn taller, with a **cut-out** over parked cars (see
*Kırpma sayfası*).

### Every car followed, gate area, crop as a clicked shape (1.4.0)

Up to 1.3.4 a decision was made per **pass**: any motion in the crop opened
one. On site (2026-11-08, noon) 13 plates were sent in 75 minutes but 17 staff
cards were opened, 4 of them in 13 s — every stop-and-go or parking move
inside the yard was a new pass. Worse, staff moving a parked plated car could
close its ticket as an exit (the single-gate server ignores repeats only for
3 min after entry).

Since 1.4.0 the bridge **follows each car** (`takip.py`): the vehicle finder's
boxes are matched frame to frame into a track; a plate box is written to the
car it sits in (lower part preferred, smallest box; two equal candidates → the
plate counts for nobody); every track has its own vote (`okuma.Gecis`), so the
plate safety rules are unchanged, only per car instead of per pass. One
decision per car (`okuma.iz_karari`); its time is the event's moment, never an
hours-old first read.

With a **gate area** (`KAPI_ALANI`, drawn on the crop page over the gate
approach, touching the picture edge):

- **In** — the car appeared in the gate area (came from outside) and drove out
  of it into the yard by more than a margin for 2 frames; decided when it stops
  (2 s), is lost, or at the latest 30 s later. Back into the gate first = U-turn,
  nothing sent.
- **Out** — the car came from the yard into the gate area and was lost THERE,
  while moving, heading to (or touching) the picture edge. A car that stood in
  the gate area and vanished behind a person is not "out" (park memory: it is
  the same car when it reappears).
- **Not seen in the gate (1.4.1)** — at ~3–4 frames/s a fast car can cross the
  gate area between two frames, and at night or in blur the finder may not see
  it there. A car first seen in the yard, moving away from the gate by at least
  the margin, whose position one frame earlier (its speed × the gap since the
  previous frame) was in the gate area (within the margin) counts as **in**; a
  car last seen in the yard, moving toward the gate, whose position one frame
  later was in the gate area counts as **out**. It looks back / ahead at most
  1.5 measured steps (after an idle spell the bridge measures only every 2 s).
  The log line says `(iz N, …, kapıda görülmedi)`.
- **Seen in only one frame (1.4.1)** — no speed, direction unknown. If it was
  in the gate area or within one car-box diagonal of it AND its pixels changed
  against the previous frame (it really moved), it becomes a staff card
  (`araç tek karede görüldü — personele`): any plate read goes as the guess; no
  plate → from the finder's birth threshold (0.35 tiny / 0.30 YOLO11s) since
  1.4.2 (was 0.60: on site 2026-11-11 13:52 a fast car at 0.49 sent nothing)
  — unless another car track was seen within one car diagonal in the last
  second (`dogumda_komsu`): a car leaving over the bottom edge can show only
  its tail, a box too small to join its own track, seen once as a separate
  "car" (0.39 in the tests). That one stays at 0.60, as in 1.4.1.
  A one-frame box deep in the yard (the finder
  "blinking" on a parked car) is not sent; neither is one that overlaps
  another car's box in that frame (a car passing in front changes a parked
  car's pixels), nor the first frame after the camera comes back (compared
  with no stale picture). Car tracks only: a plate seen once is usually the
  front plate of a car whose body is found one frame later.
- **Plateless car through the gate (1.4.1)** — a tracked car that came in or
  went out through the gate area and whose plate was never read goes to staff
  from vehicle score **0.35** (the tracker's own birth threshold), not 0.60.
  Site log 2026-11-10: real cars at 0.46 / 0.54 were dropped silently; people
  scored at most 0.27 on the site photos. A car lost in the gate area and,
  since 1.4.2, a one-frame car at the gate use the same threshold. Other
  events (no gate area, car at the gate on start) keep 0.60. In practice every tracked car
  (tracks start at ≥ 0.35) that crosses the gate with no plate read becomes a
  staff card — more cards, never a ticket.
- **Lost in the gate area, never seen in the yard (1.4.2)** — site 2026-11-11:
  five exiting cars (07:38, 19:15, 19:39, 12:10, 12:38) left no ticket and no
  log line. A fast or dark car was first found AT the gate (or inside the
  margin just outside it) and left over the edge; it was never clearly in the
  yard, so it is not an "out", and the tracker dropped it silently. Now a car
  track lost in the gate area while moving, seen in ≥ 2 frames, with no
  decision, becomes a staff card (`araç kapı alanında kayboldu — yönü
  bilinmiyor — personele`): any plate read goes as the guess; no plate → from
  vehicle score 0.35 (it was seen in the gate, like in/out). A U-turn keeps
  `kapıdan geri döndü`; a car that WAS in the yard and is lost in the gate
  while not heading to the edge stays log-only. Plate-only tracks: no card.
- **No silent end (1.4.2)** — every other car track that ends with no event
  (and was moving: a stopped car goes to park memory) writes one line:
  `iz kararsız bitti (iz N, yer kapı|otopark, M görünüm, araç 0.xx, plaka
  görüldü|görülmedi)` — never the plate itself. Also for moving tracks
  dropped when the camera link breaks. `--durum` counts both lines for today.
- **Direction hint (1.4.2, B5; server 055/056)** — a plate sent for a tracked
  **in** / **out** carries `"hareket": "GIRDI" | "CIKTI"` in the JSON (`yon`
  stays the LANE). The single-gate server (`kamera_tek_kapi`) uses it ONLY to
  refuse a wrong guess, never to open or close on its own: a car seen leaving
  with no open ticket → Çözülmemiş kayıt (no ghost entry — site 11.11 11:35 /
  13:46); a car seen entering whose OLD ticket is open → Çözülmemiş kayıt
  `GIRISTE_ACIK_BILET` (the ticket is not closed; its Çıkış closes it at the
  card's time and opens the new ticket — server 104. Only an Abonman or
  Misafir ticket is closed by the server itself, 090 / 104). No hint (old queued files,
  the 1.3.4 pass rule, one-frame / lost-at-gate / gateless / start-up events,
  unknown value) → exactly the old decision. Staff cards never carry it.
- **Car moving inside the yard (1.4.2, B6, single gate only)** — `otopark
  içinde hareket` stays a log line; on `YON=ORTAK`, if that car's plate was
  read SURE it is also sent with `"hareket": "ICERIDE"` (`içeride görülen araç
  sunucuya soruldu`). The server never closes anything for it: open ticket →
  nothing; no ticket → Çözülmemiş kayıt `ICERIDE_BILETSIZ` with a "Giriş aç"
  button (entry time = when it was seen inside). Never a staff card for an
  unsure / missing plate, never on a GIRIS / CIKIS lane (there the server
  would open / close a ticket); the 60 s same-plate rule applies — except
  (1.4.3, owner 18.11) a plate sent as `CIKTI` does not block it: if the
  camera closed that ticket and the car is then seen inside within the exit
  window, the server opens a `CIKMAMIS_OLABILIR` card that leads staff to
  the ticket's "Araç çıkmadı" (migration 072). The other way round (1.4.6 A,
  owner 24.11): an inside query never blocks a later gate decision. A car
  read inside and then driving out (or in) through the gate within 60 s is
  still sent as `GIRDI` / `CIKTI`, a sure plate or a guess card. On site,
  23–24.11, 11 real passes were dropped this way, mostly exits whose
  tickets stayed open. Only `GIRDI` / `CIKTI` get this; a direction-unknown
  event (one frame, lost at the gate, at the gate at start-up) is still
  blocked by an inside query, and `GIRDI` / `CIKTI` / no-hint records still
  block everything as before.
- **Entered unseen, found standing at the gate (1.4.2, A4)** — site 11.11
  19:08: the finder missed an entering car in the gate area and first found
  it STANDING just past it; a standing birth is not an entry (a car parked by
  the gate looks the same), so nothing was sent. Now, at its second sighting,
  a freshly born car that stands, was born outside the gate within one box
  diagonal, has no other track next to it and whose pixels just changed is an
  **in** (`kapıda görülmedi`) IF the gate area changed in the last 3 s
  (`KAPI_GECIS_SN`) while no tracked car or plate was in it — something passed
  the gate unseen. No such gate motion → the old protection unchanged. Only
  with B5: if it is ever wrong for a ticketed car parked by the gate, the
  GIRDI hint makes the server open a card instead of closing that ticket.
- **Local-motion frame trigger (1.4.2)** — a car with no track yet used to get
  a model frame only every 2 s, when the gate area's pixels changed, or within
  3 s of whole-crop motion `d ≥ DURGUN_ESIGI` (≥ 2.0). At night a moving car
  measured d = 0.27 (still: 0.04): one car is a small share of the whole crop,
  so that trigger never fired and a fast car was first found at the gate.
  The trigger now also fires on LOCAL motion: the largest mean difference of
  the 16×15 px patches of the 160×120 grey picture (`yerel_kipirti`), same
  threshold. `DURGUN_ESIGI`'s other uses (stopped, view, the GPU restart's
  quiet moment) are unchanged. The `çalışıyor` line ends with `· K model
  karesi` (frames given to the models since the last such line): if night
  noise fires the trigger all the time, it shows there.
- **Plate read in several frames (1.4.1, `PLAKA_BIRLESIK`, default 1)** — the
  sure rule stays (two crops ≥ 95 % in two views, or 99 % once). In addition,
  a frame whose two crops read the SAME text with each ≥ 0.50 is a half vote;
  the text is sure when half + full votes come from ≥ 3 different views (a
  stopped car's frames are one view), one crop reached ≥ 0.90, no other text
  within one character was read anywhere in that car's track, and no OTHER
  plate has a vote, half vote or ≥ 0.50 guess in it (two cars mixed in one
  track must never bill the wrong one). Car tracks only — plate-only tracks
  (dark cars) keep the plain rule: their small box jitters into false views. Logged as
  `plaka birden çok karede aynı okundu (birleşik)`. Industry: Rekor plate
  groups, Axis update events; a frame-voting study: exact reads 66.7 → 81.8 %.
  On the 2026-11-10 staff-card photos the agreeing crops were always the right
  plate, and the one wrong read (55DAT642 beside 35DAT642) would block it.
  Tracking path only; `TAKIP=0` is unchanged.
- **Dark car, readable plate (1.4.1)** — a plate with no car box around it is
  followed on its own (as in 1.4.0). When the car's body becomes visible (a
  lamp in the yard), a NEWLY seen, undecided car track whose box holds that
  plate track takes it over — where it came from, whether it is already out of
  the gate, its reads. When the body goes dark again, the plate inside its
  expected box keeps the car track moving (box rebuilt from the plate). A car
  that was **stopped** when its body was last seen is never moved by a plate,
  so a dark car passing in front (even slowly) cannot drag a parked car's
  track to the gate. Known limit: a dark car that stops in the gate and then
  leaves still dark is not counted as out.
- **Moves inside the yard are not counted** (`otopark içinde hareket — sayılmadı`).
- A car already in the gate area when the bridge starts (or the camera comes
  back) that then drives in: we cannot know it came from outside → staff card.
- Lane: `GIRIS` sends only "in", `CIKIS` only "out", `ORTAK` both.

Without a gate area: a car that moved far enough is decided once when it stops
and once when it is lost while moving (each movement once); staff moves can
count, as before.

Measured on the 180 site photos before writing it: a parked car's box wobbles
on noise (IoU down to 0.845, anchor ~3 % of the diagonal), so "stopped" and
"new view" look at the car's **pixels** (the installer's `DURGUN_ESIGI`), the
box only cross-checks — a wobbling box must not count as a second view. A car
entering from the picture edge is found once about half of it is visible:
draw the gate area at least one car length deep. Plates with no car box
around them (2 of 18 on the photos) are followed on their own track, like
commercial plate cameras do.

Frames for the models: whenever a followed car or the gate area changed since
the models last looked, while any car moves or is missing, for 3 s after any
motion, and at least every 2 s. (The first version only watched whole-frame
motion; a parked car pulling away slowly changed too little per camera frame,
was never seen leaving, and its exit was lost — `test_kopru takip_ortulme`.)

A car hidden for a moment (a person walking past) keeps its track: a new box
continues an unmatched track within one car diagonal of its last position OR
of its speed-predicted position (up to 2 s ahead), within 4 s. That also keeps
one track on a busy laptop: checked with the scenarios at 0.25 / 0.4 / 0.5 s
model time per frame (site ≈ 0.15–0.25 s); before this fix, at 2 frames/s a
car jumped ~0.7 of its size per frame and every frame became a "new" car.

The **crop area** is now a clicked shape (≤ 8 corners, `KIRPMA_ALAN`): the
bridge crops its bounding rectangle and paints everything outside grey —
cut-outs are no longer needed. The plate edge rule becomes "the box plus its
margin is entirely inside the shape" (`plaka.AlanMaskesi`, integral image);
on rectangle and L-shaped areas it gives exactly the old answer
(`test_alan_maskesi_*`). Old `KIRPMA` + `KIRPMA_HARIC` keep working until the
crop is redrawn.

Fallback: `TAKIP=0`, a missing / broken vehicle finder or plate reader →
exactly 1.3.4 (all 39 old scenarios run with `TAKIP=0` and are unchanged).

### Plates read from the full-resolution crop (1.3.4)

`kopru.olcekle` shrinks the crop to `MAX_KENAR` (1568 px) before anything
looks at it. On site the crop is 2124 px wide → plates lost ~26 % of their
pixels, and square two-line plates (small top-row letters) stayed unsure:
night card "35CDJ06" — right guess, but "5"/"C" only 54–70 % sure. Since
1.3.4 the plate is still FOUND on the shrunk crop (the finder letterboxes to
640 anyway, and the edge / cut-out rule stays in those coordinates), but the
plate is CUT for reading from the full-resolution crop (cut-outs already
grey), the box scaled by the real shape ratio (`plaka.kutu_olcekle`). The
reader input is always 128×64, so the cost is one extra crop copy per job.
Evidence photos and the vehicle finder still use the shrunk crop. Safety
rules unchanged. Checked before release on the site photos: shrunk vs
full-res reads never disagreed when both were sure; one more plate became
sure (35KKM62, correct). `PLAKA_TAM=0` returns to 1.3.3; `--plaka` reads
every plate both ways and prints how many sure reads each gave.

### Plate reader and vehicle finder in parallel (1.3.3)

Up to 1.3.2 one worker read the plate and THEN ran YOLOX on each frame: on the
site laptop a frame cost ~410 ms (~2.4 frames/s), so a passing plate got only
3–4 chances, and the safety rule (2 sure views) was rarely met — cards like
"34MSN927 — plaka tam olarak okunamadı" although the guess was right. Since
1.3.3 `okuma.Isci` runs the two models in **separate threads, at the same
time**, each with its own queue: plate reading never waits for YOLOX (the
capture loop feeds a frame whenever the plate reader is free); YOLOX takes the
newest frame it can, and both still get the before-frame and the stopped frame
first (priority — now kept **in order**, up to 2, so a short pass cannot lose
the before-frame). The decision waits for both (`bekleme_suresi` uses the
slower one). On this PC: 1.6–1.8× more frames per second than one after the
other. `--plaka` prints both times and the expected frame rate.

### Vehicle finder (1.3.1)

On 1.3.0's first day (2026-11-07) two people standing still in front of the
camera became a "Çözülmemiş kayıt": 1.3.0's only model finds **plates**, and
"is it a car" was answered by how big the movement was. 1.3.1 adds a vehicle
finder that runs on **every frame**, after the plate work (owner decision —
no skipping: the plate finder once boxed something that was not a car).

- **Model:** YOLOX-tiny (Megvii, **Apache-2.0**), the official 0.1.1rc0 ONNX
  file, unchanged. COCO classes car / motorcycle / bus / truck count as a
  vehicle; person is logged only.
- **1.4.2: YOLO11s (Ultralytics, AGPL-3.0)** is the second vehicle model
  (`yolo11s_640.onnx`, official `yolo11s.pt` exported at **640**). Owner decision
  (2026-11-12): the bridge is used only at our own car park, so AGPL is
  accepted; if it is ever sold or given to another site, switch to YOLOX-s
  (Apache-2.0) or buy an Ultralytics licence. Full licence text, source and
  export command: `modeller/LISANS.txt` section 5. Its input is different —
  **centred** letterbox, RGB, /255 — and it has no objectness score; fed the
  wrong way it scores low with no error, so `test_arac` locks the centred input.
- **Why 640 (2026-11-13):** 25 real night evidence photos from the app (after
  the 11 Nov 20:00 camera settings, all checked by the owner to be cars) were
  scored with seven models. At 416 every model misses cars that are far away
  or cut by the crop edge (YOLO11s 416: 21/25, YOLOX-tiny: 20/25 at ≥ 0.30);
  YOLO11s 640 saw all 25 (lowest 0.34, the big dark car right under the
  camera). Cost: ~85 ms on the site GPU instead of 37 → about 6–7 frames/s.
  Limits 0.30 / 0.60. **False alarms**, measured the same day: the 25 night
  photos with every car painted over in the bridge's mask grey (114) — what
  is left is empty lane with headlight reflections, tyre marks and shadows —
  scored 0.00; in 48 photos with people every YOLO11s vehicle score came from
  a real car; 3 hand trucks with kegs / crates scored 0.00–0.01 on YOLO11s
  but **0.53 / 0.78 / 0.66 on tiny**. So YOLO11s 640 is the default
  (`ARAC_MODEL=otomatik`); `ARAC_MODEL=tiny` is only an emergency switch.
  Tool: `tools/hiz-testi/kalibrasyon.py`.
- **Bake-off on 180 real camera photos from this site:** real cars 0.40–0.94,
  people ≤ 0.27. YOLOX-nano was rejected — it missed close cars seen from
  above (0.01–0.12). ~55 ms per frame here on top of the plate finder (~84 ms);
  check the site laptop with `--plaka` (it prints ms per frame for both).
- **Input format matters and fails silently:** these files want raw BGR 0–255,
  top-left letterbox, pad 114. The older "legacy" format (RGB + ImageNet
  mean/std) found **zero** vehicles with no error. The start-up self-test
  (a real image must score 0.808 ± 0.05) and `test_arac` lock this.
- **Decisions** (see *When it sends*): a stopped plateless thing goes to staff
  only if a vehicle is seen; a rolling plateless **vehicle** now goes to staff
  too (1.3.0 dropped it silently). When the finder is missing, broken or off,
  every decision is exactly 1.3.0's — a car is never lost because of it.

**1.3.2 — only NEW vehicles count, and "new" is about WHERE.** On 1.3.1's
first evening two cars rolled through and nothing was recorded. The log
showed `araç durdu … gönderim yok` with vehicle 0.92–0.95: the frame
"before the pass" (the last frame that differed little from the one before
it) already held that same car, arriving slowly, so 1.3.0's departure rule
(a plate box in that frame) and 1.3.1's "a vehicle was already there" check
both said "nothing new" — and the empty lane afterwards did not match that
frame, so the pass even looked "stopped". Both checks also looked at the
whole picture, so a parked car in view would have blocked them too. Now the
finder returns boxes; a box counts only if it is not at the same place as a
box of the before-frame (IoU < 0.7 — a parked car overlaps itself ≥ 0.93
frame to frame, a car that moved 30 % of its length ~0.54). With the finder,
1.3.0's departure rule is not used (a sent car's departure is covered by the
disarm + `ayrilis`); an unsent car leaving the lane becomes a card — safe
direction. Every plateless decision logs what the before-frame held
(`önce: N araç, M plaka kutusu`).

Files: `plaka.py` (finder, reader, votes), `arac.py` (vehicle finder),
`okuma.py` (one decision per pass), `giden.py` (the outbox), models in
`modeller/` (licence and source: `modeller/LISANS.txt`, SHA-256 checked at
every start).

## What you need

- A Windows computer on the same network as the camera. An old laptop is the
  best choice available: it has a screen for diagnosis and the UPS is already
  inside it. The models run on the Intel graphics through OpenVINO (log:
  `modeller çalışıyor: GPU · YOLO11s`) and fall back to the CPU without it;
  a working Intel graphics driver is the only GPU need.
- The camera's username and password. **Not** its RTSP URL — the installer
  works that out.
- Nothing else. The packaged build carries its own Python; only building the
  package needs one installed (3.10+).

## Kurulum — paketlenmiş sürüm (önerilen)

Otoparktaki bilgisayara **hiçbir şey kurulmuyor**: ne Python, ne `pip`, ne
terminal. Bu üçü, teknik olmayan birinin kurulumu bırakmasına yol açan
adımlardı.

1. `OtoparkKamera-<sürüm>.zip` dosyasını indirin
2. **ZIP'ten çıkarın** — içinden doğrudan çalıştırmak sessizce başarısız olur
3. `OtoparkKamera.exe`'ye çift tıklayın, UAC sorusuna Evet deyin

Dört soru sorar, ikisi kameranın kendi kullanıcı adı ve şifresi:

1. **Kurulum kodu** — uygulamada Yönetim → Kamera kurulumu → "Yeni kamera"
   ile üretilen `XXXXX-XXXXX` biçiminde kısa bir kod. `kurulum-kodu.txt`
   .exe'nin yanına konmuşsa hiç sorulmaz. Kod okunduktan sonra dosyanın
   silinmesi teklif edilir (varsayılan: evet)
2. **Kamera** — ağda kendisi arar; şifreyi girin, RTSP adresini marka marka
   deneyerek bulur (Hikvision, Dahua, VIGI, Uniview, Axis, Reolink, ONVIF).
   1.2.1: şifre taramadan ÖNCE tek bir istekle sınanır — tarama her yolu ayrı
   bir giriş denemesi olarak yapar ve tek bir yazım hatası kamerayı (Dahua beş,
   Hikvision yedi yanlıştan sonra) kilitlerdi. Kabul edilmezse yeniden sorulur;
   iki soruda da Enter = aynı bilgilerle devam (kontrol asla tek başına
   durdurmaz). Elle yazılan RTSP adresi kabul edilmeden önce denenir.
   1.2.2: kamera kökte (`/`) şifre istemiyorsa sınama marka yollarında sürer —
   her yolun ilk isteği şifresiz, şifre isteyen ilk yola tek kimlikli istek;
   yani bir yazım hatası yine tek başarısız giriş. Arama bilgisayarın HER
   ağından ayrı gönderilir (tek gönderimde Windows çoğu kez Wi-Fi'yi seçiyor,
   kablodaki kamera aramayı hiç duymuyordu); birden çok cihaz cevap verirse
   Enter hiçbirini seçmez.
3. **Kırpma kutusu** — tarayıcıda canlı görüntü açılır, şeridi kapsayan
   dikdörtgeni **fareyle sürüklersiniz** (sol/sağ kenar şeridin genişliği,
   üst kenar araçların durduğu yerin biraz üstü). Park etmiş araçlar kutuya
   giriyorsa **Hariç alan çiz** ile her birinin üstüne bir dikdörtgen (1.3.0;
   1.3.3'ten beri en çok 3, her biri ayrı silinir).
   Kutu 200 pikselin altına düşerse kırmızıya döner
4. **Test** — bağlantı ve gizli anahtar doğrulanır; 1.3.0'dan beri sunucunun
   "okunamadı" bildirimini tanıdığı da sınanır (eski `kamera-webhook` →
   durur, önce sunucuyu güncelleyin der); 1.2.1'den beri bu bilgisayarın
   saati de sunucununkiyle karşılaştırılır (bir dakikadan fazla fark = durur,
   ne yapılacağını söyler)

Kurulum, köprü başlayıp kameraya bağlandıktan **ve sunucu ilk kalp atışını
kabul ettikten** sonra "tamamlandı" der (1.2.1). Program `OtoparkKamera`
klasörünün kendisinden çalışıyorsa (ZIP'in klasörü, içinde yalnızca paket
dosyaları) o klasör yalnızca yöneticilerin değiştirebileceği hâle getirilir:
görev oradaki programı SYSTEM olarak çalıştırıyor. Başka bir klasörde (Masaüstü,
İndirilenler) izinlere DOKUNULMAZ, yalnızca uyarılır.

Yeniden kurulumda (1.2.2) o şeridin çalışan köprüsü, şerit belli olur olmaz —
kamera adımından ÖNCE — durdurulur; eskiden ancak 5. adımda duruyordu ve eski
şifreyle giriş denemeye devam edip sihirbazın şifre sınamasını kilide
sokuyordu. Kurulum yeni görevi kuramadan biterse (bırakıldı, Ctrl+C, hata,
görev oluşturulamadı) eskisi yeniden başlatılır. Öbür şeritlere dokunulmaz.

### Kurulum kodu neden var

`KAMERA_WEBHOOK_SECRET` yalnızca Edge Function ortamında duruyor ve
`.env.example` onun bir `VITE_` değişkenine dönüşmesini yasaklıyor — yani
uygulama onu OKUYAMAZ ve içinde anahtar taşıyan bir kod üretemez. Değiş tokuş
bu yüzden sunucuda, `kamera-eslestir` içinde oluyor.

Köprünün elinde kalan şey ortak anahtar DEĞİL, **o kameraya özel** bir anahtar;
veritabanında yalnızca sha256'sı duruyor. Üç sonucu var: veritabanını okuyan
biri çalışan bir kimlik elde edemez, bir kamera ötekine dokunmadan iptal
edilebilir, ve her şerit kendi kalp atışını vurduğu için **çıkış kamerasının
ölümü artık görünür** (önceden giriş köprüsü tek genel damgayı taze tutuyordu
ve ölen çıkış kamerası hiç uyarı üretmiyordu).

Kod 15 dakika geçerli, **tek bir kameraya** bağlı ve 50 bitlik. Kamera hiç
bağlanmadıysa aynı kod yeniden değiş tokuş edilebilir: cevabı yolda kaybolan
bir kurulum, yoksa hem kodu harcar hem de anahtarını kimsenin bilmediği ölü
bir cihaz bırakırdı. Yeniden deneme yeni cihaz AÇMAZ; aynı cihazın anahtarını
değiştirir ve eskisi o anda ölür. Kameranın ilk kalp atışından sonra kod biter.

Şeridi kodu üreten kişi seçer; kuruluma sorulmaz ve **asla tahmin edilmez** —
sunucudan anlaşılmaz bir şerit gelirse kurulum durur, çünkü giriş sanılan bir
çıkış kamerası giden araçlara bilet açar ve bunu kimse fark etmez. Aynı kural
sunucuda da tutuluyor: eşleştirilmiş kameranın şeridi **kendi satırından**
okunur ve başka şerit söyleyen bir istek 409 ile reddedilir (ayar dosyası elle
değiştirilse bile). Eski biçimli bir kodda şerit eksikse sihirbaz onu sorar,
`GIRIS` varsaymaz.

### Tek kapı (`ORTAK`)

Üçüncü bir şerit var: `ORTAK` — araçların **aynı kapıdan girip çıktığı**
otopark. Köprü için hiçbir şey değişmez (okuduğu plakayı `yon: ORTAK` ile
gönderir); fark sunucudadır. Şerit yönü söyleyemediği için
`kamera-webhook` olayı `kamera_tek_kapi`'ye (037) verir ve karar **bilet
durumundan** çıkar:

| Plaka… | Karar |
|---|---|
| açık bileti var, bilet az önce açıldı (varsayılan 2 dk) | yok sayılır — araç hâlâ kameranın önünde |
| açık bileti var, daha eski | çıkış: yalnızca "kapıda" damgası |
| bileti az önce kapandı (varsayılan 5 dk) | yok sayılır — ödeyip çıkan araç |
| içerideki bir plakaya bir karakter uzak | Çözülmemiş kayıtlar (`YON_BELIRSIZ`) — tahmin edilmez |
| okunamadı (köprü emin değil: `okunamadi: true`, 1.3.0) | Çözülmemiş kayıtlar (`OKUNAMADI`, 039) — fotoğraflı, girdi mi çıktı mı bilinmez |
| hiçbiri | giriş: bilet açılır |

Cevap gövdesi `karar` ve `sebep` taşır ve köprü cevabı kayda yazdığı için her
karar `kopru-ortak.log` içinde okunabilir (`"karar":"YOKSAY","sebep":"YENI_GIRIS"`).

Şerit listesi tek yerde: `gunluk.SERITLER`. Kurulum, kaldırma ve köprü oradan
okur; `ORTAK` hiçbir yerde `GIRIS`e yuvarlanmaz. 1.0.0 kurulum programı
`ORTAK`ı tanımaz ve "şerit anlaşılmadı" diye durur — tek kapı için **1.1.0**
gerekir.

Giriş süresi 2 dakikanın altına indirilemez (068'den önce 3); kameranın açtığı
ve elle yazılan bilet aynı süreye tabidir. Köprü bir aracı gönderdikten sonra
o araç gidene kadar susar; 1.3.0'da aynı plaka 60 sn içinde ikinci kez
gönderilmez ve gönderilmiş duran aracın **gidişi** tanınıp gönderilmez. Ama
kadrajda 60 sn'den uzun duran araç, önünde bir şey kıpırdayıp plakası yeniden
okunursa **yeniden gönderilir** — araç kaçırmamak için böyle. Tek kapıda o
ikinci gönderim, bilet 2 dakikadan eskiyse "çıkıyor" sayılır (para hareket
etmez, yalnızca "Kapıda" işareti). Kamerayı araçların **geçtiği** noktaya
çevirin; sıra beklenen ya da park edilen bir yeri hariç alanla dışarıda
bırakın.

**1.4.11 (sahibin isteği 27.12: "bulunan her durumu düzelt"; sunucu 137 ile):** 18, 22, 23, 24 ve 25.12'nin zor geçişlerinden 101 klip, köprünün kendi
kararıyla yeniden oynatıldı (1.4.10 → 1.4.11): doğru kayıt 88 → 108, eşleşen
kaydı olmayan geçiş 29 → 8 (dördünün yanında kart var), yalnızca "içeride" kalan 7 → 0, fazladan kart 45 → 8. Klipler
zor anlardır; olağan bir günün oranı değildir.
- **Kaçan çıkış.** Başka aracın örttüğü, kapıda bekleyen araç silinmez
  (`ORTULU_*`); görüntüyü kaplayan kamyon beklenir (`KOCA_*`); ortadan kenara giden
  ve önü kapanınca küçülen kutu doğru karara gider.
- **Kaçan / geç giriş.** Bir anda görüntüyü kaplayan kamyon (`KAPLADI_*`), dar doğup
  kenardan giren araç ve önündekinin gölgesinde doğan araç girişini kaybetmez;
  girişin saati aracın göründüğü andır.
- **Çıkıp hemen dönen araç** (`GERI_GELME_SN`): giriş gider, saati çıkıştan 61 sn
  sonradır (sunucu ilk 60 sn'yi aynı çıkış sayar). Girip aynı kenardan çıkan araç
  GİRDİ + ÇIKTI gider, açık bilet kalmaz.
- **Park aracının plakası.** Tek görünümde ve uzaktan okunan plaka bilet kapatmaz;
  araçtan önce orada duran plaka ona yazılmaz (`Iz.yerlesik`); izde iki plaka varsa
  araçla birlikte yürüyen sayılır; park aracıyla geçenin izi yer değiştirmez
  (`YERI_*`).
- **Yanlış olay.** Islak zemindeki yansıma (`YANSIMA_*`), son karede şişen kutu
  (`SISME_*`), kenara değen tek zayıf kutu giriş / çıkış değildir.
- **Gereksiz kart.** El arabası (`MOTO_PAY`), bira kasası (`TAHMINSIZ_KUTU_EN_AZ`),
  0.10'un altındaki tahmin ve lambanın koyu bantları (`IsikBandi`: 60 sn plakasız
  kart yok) kart açmaz.
- **Kartın fotoğrafı** plakanın en net okunduğu karedir (`_net_yaz`); ikinci okuma
  (138) onu okur.
- **Kameranın gündüz / gece saatleri** (`kamera_saat.py`, sahibin kararı 27.12: "her
  ay elle değiştirmek istemiyorum"). Köprü görüntü gelince ve her gece 03:00'te o
  günün güneşini hesaplar, kameranın kendi takvimine yalnız iki saati yazar:
  güneş 2 derecenin üstündeyken gündüz (28.12: 08:45–17:42, 21.06: 06:05–20:22).
  Tek satır yazılır, `VideoInMode[0].TimeSection[0][0]`; deklanşör, kazanç ve diğer
  görüntü ayarları değişmez. Önce okur, tanımadığı düzende hiçbir şey yazmaz, sonra
  geri okur. Reddedilen giriş ertesi geceye kadar tekrarlanmaz (kamera hesabı
  kilitlemesin); ulaşılamayan kamera saatte bir denenir. Laptop kapalıysa kamera son
  saatlerle kendisi geçer. Elle değiştirilen saat o gece yeniden yazılır;
  istenmiyorsa `KAMERA_SAAT=0`. Kameradaki `otopark` kullanıcısında **Canlı + Olay +
  Kamera** izni gerekir. Kayıt: `kamera saatleri ayarlandı` / `doğru` /
  `ayarlanmadı: <neden>`. `--video` ve `--sinav` kameraya dokunmaz.
- **Kesintide araç silinmez** (sahibin isteği 28.12). Supabase geçidinin 402 (kota
  aşıldı), 404 (işlev yok), 408 ve 425 cevapları artık kesin ret değildir: araç
  gönderim kutusunda bekler. Giriş ve çıkış sırayla, kendi saatleriyle gider.
  Uygulamadaki **Gecikme sınırı** (varsayılan 720 dk) dolmuş olay bilet değil kart olur.

Kalan: 25.12 17:59 (koyu bantların içinde, kameranın gece saatine bağlı)
ve plakası makineyle okunamayan araçlar — bunlar yönlü kart olur.

**1.4.10 (sahibin isteği 20.12, 18.12 tam sınavı; sunucu değişmez):** köprünün
kararları 1.4.9'la aynıdır; yalnız `--sinav` puanı değişti (video başı kayması
çıkışlardan düzeltilir, giriş penceresi +35 sn, görünüm oranı satırı). 18.12
sınavı: ham 31/52 çıkış, 39/49 giriş; düzeltilmiş 47/52 çıkış, 43/49 giriş (ayrıntılı
rapor plakalar içerdiği için depoda değil).

**1.4.9 (sahibin kararı 02.12: "araç kaybetmeyelim — çözülmemiş kart bile yeter"; sunucu değişmez):**
- **A** — kapıda kaybolan plakasız iz `KART_GORUNUM` (6) ya da daha çok
  görünümle izlendiyse, kart eşiği 0.75 yerine kapı eşiğidir (35BJG676 van,
  19:20: 6 görünüm, 0.63 → kart yoktu). Motosiklet sınıfı yine kart değil;
  6'nın altı 1.4.8 gibi. 15.11–02.12 kayıtlarında 18 günde 5 ek kart.
- **B** — araç park yerinden `CIKIS_KENARI` (sol) kenardan, kapı alanının
  dışından çıkarsa (35EK1468 Audi, 20:18 — iz ICERIDE bitmişti, bilet açık
  kaldı) yeni olay `KENARDAN_CIKTI`: **yalnızca çözülmemiş kart** gider
  (`okunamadi`, yön yok); okunan plaka yalnızca tahmin olur — asla PLAKA
  değil (yönsüz emin plaka sunucuda bileti kapatırdı). İçeride sorusu
  sorulmaz. Kenarda doğup kenardan giden, kenarda duran, 4 sn içinde geri
  gelip dikilen araç kart açmaz. Kayıt: `araç kenardan çıktı — olası çıkış —
  personele`.
- **C** — plaka gitmeyen her kapı olayında (kapıda kaybolan, tek kare,
  kenardan çıkan, plakasız giriş / çıkış) maskeli kırpıntının **tam boyu**
  (okuyucunun gördüğü, klipteki gibi 960 px değil): saniyede 2, son 25 sn
  bellekte, olaydan en çok 12 kare (ilki ve sonu dahil) →
  `C:\ProgramData\Otopark\tam-kare\<klibin adı>_NN.jpg`. Yalnızca bu
  bilgisayarda, asla gönderilmez, adı plaka taşımaz; `KLIP_GUN` gün / 2 GB.
  KLIP=1 ister; `TAM_KARE=0` kapatır. Sağlık satırı `· tam kare N`.
  `OtoparkKamera.exe --tam-kare iz981` o karelerin plakasını köprünün kendi
  adımlarıyla yeniden okur ve kare kare nedenini yazar (bulunmadı · kenara
  değiyor · dar/geniş uyuşmadı · eşik altı · EMİN, plaka maskeli).
- **D** (55TA530, 03.12 11:51; sahibin kararı 04.12; sunucu **118** ile) —
  girişte tek görünüm (F3c, 0.95) yalnızca hiçbir karede dar/geniş kırpıntı
  uyuşmadıysa: uyuşmayan kare varsa olağan karar (plakasız giriş kartı; aynı
  izin sonraki emin okuması kartı bağlar). Kayıt: `girişte tek görünüm yok
  sayıldı — uyuşmayan kare var`. Sahada tek görünümle emin sayılan 4 girişin
  3'ünde uyuşmayan kare vardı.
- **E** (aynı olay) — tek görünümle GİRDİ diye giden plakanın izi sonra bir
  karakter farklı plakayı olağan kuralla emin okursa o gönderim girişin
  `islem_id`'sini `duzelt_islem_id` olarak taşır; sunucu (118) açık, kamerayla
  açılmış, para alınmamış, kimsenin dokunmadığı biletin plakasını düzeltir,
  Yönetici'ye bildirir. Kayıt: `aynı izde daha iyi okuma — plaka düzeltmesi
  istendi`. 118'den önce sunucu anahtarı yok sayar.

**1.4.8 (1.4.7 saha kontrolü 28–29.11, sunucu 099 ile):**
- **F1** — giriş iki ize bölünüp aynı plakanın emin çıkışı 60 sn içinde
  gelirse (U dönüşü, 28.11 20:19) çıkış `ayni_iz_dondu` ile gider; kısa ikiz
  parça eskisi gibi düşer.
- **F3a** — tek karede iki kırpıntının da ≥0.95 okuduğu, izde başka ya da
  benzer metin olmayan plaka `tek_kare_emin` işaretiyle kart olarak gider; 099 yalnızca ÇIKTI kartında,
  o plakanın birebir tek açık bileti varsa çıkış yapar (Clio, 28.11 19:48).
- **F3b** — iz yürürken kutusu yerinde duran plaka (park etmiş komşu araç;
  izde tek plaka da olsa) düşer; kayıtta "yerinde duran plaka yok
  sayıldı" satırı çıkar (plaka yazılmaz).
- **F3c** — GİRDİ olayında tek görünümde okunan plaka 0.95 ile emin sayılır
  (sahibin kararı 30.11; 35CLS67 11:07, 0.9894 kart olmuştu): bilet açılır,
  kayıtta "girişte tek görünüm 0.95 ile emin sayıldı" satırı çıkar. Çıkış ve
  personele giden olaylar 0.99'da (`PLAKA_TEK_ESIK`) kalır; iki farklı plaka
  tek görünümle okunursa yine kart. Eşik ayardır (sahibin kararı 01.12):
  `kopru-ortak.json`'da `PLAKA_GIRIS_TEK_ESIK`; `0.99` yazılıp köprü yeniden
  başlatılınca kural kapanır (yeniden kurulum gerekmez). Üç yol (canlı izci,
  `--plaka`, izcisiz) oylamayı `kopru.oylama_kur` ile kurar.
- **F4** — en çok 2 görünümlük plakasız GİRDİ kart açmaz (19:18 insanlar).
  099: aynı izin 5 dk içindeki plakasız giriş ve çıkışı iki kartı da çözer.
- **F5** — klip olaydan en çok 15 sn önce başlar; 1 görünümlük, plaka kutusu
  olmayan TEK_KARE'ye klip yok (klasör ~22 saatte doluyordu).
- **F6** — gönderilen fotoğraf **aracın en büyük** göründüğü kare (iz
  kutusunun alanı; eşitse plaka genişliği, sonra güven — sahibin kararı 01.12;
  önceden en yüksek güvenli kare, çoğu zaman uzaktaki küçük araç). Emin
  plakada yalnızca **o metnin** emin okunduğu karelerden seçilir — okuma ile
  fotoğraf karışmaz. Plaka kutulu kartta da aynı kural; plakasız kartın karesi
  değişmez (N2). Oylama, eşikler ve gönderimler aynı.
  **Yakın plan** (101): seçilen karenin **tam çözünürlüklü** halinden araç
  kutusu + %10 kesilir (uzun kenar ≤1280, ≤100 KB) ve `foto_yakin_base64`
  olarak sahne fotoğrafıyla birlikte gider; uygulamada küçük foto yakın
  plandır, dokununca sahne tam ekran açılır. Kesim yalnız kare yeni en iyi
  olduğunda yapılır. Sıra: 101 → `kamera-webhook` → bu köprü (eski webhook
  yakın planı tanımaz, base64'ü `ham_yanit`'a yazar).
- **F7** — aynı izin ikinci mesajı ilk mesajın fotoğrafını yeniden göndermez
  (sahibin kararı 01.12; 35HIZ21: 04:54 içeride sorusu ile 04:59 ÇIKTI
  bayt bayt aynı fotoğrafı taşıdı, giriş ve çıkış fotoğrafı aynıydı). Mesaj
  gerçekten gönderilince (`iz_gonder`, `iceride_sor` → `foto_gonderildi`)
  fotoğraf seçimi baştan başlar: sonraki mesajın fotoğrafı o metnin bundan
  sonraki emin karelerinden en büyük araç; yoksa aracın son karesi (yakın
  plansız). `iz_karari` yan etkisiz kalır; oylama değişmez.
- **N1** — emin plakalı iz kaybolduğu anda, yerinde doğan plakasız araç izi o
  plakayı devralır (tek aday varsa; 29.11 22:54 34PJY918).
- **N2** — plakasız kartın fotoğrafı izin ömrü boyunca değil son hareket
  bölümünün en iyi karesidir (29.11 21:16, 2,5 saatlik iz mavi aracı gösterdi).
- **N3** — kapının hemen üstünde izi düşen, kapıya doğru yürüyen emin plakalı
  aracın plakasını kapıda doğan plakasız kuyruk (tek kare, kapıda kaybolan ya
  da çıkan iz) alır; olay ÇIKTI olur, bilet kapanır, kart yok (30.11 19:52:
  sarı araç beyaz aracın hemen ardından çıktı, kuyruğu kadraj kenarında yarıya
  indi, izci dikmedi, bilet açık kaldı). Aday dikişin uzaklığında (alan oranı
  aranmaz), DIKIS_SN içinde görülmüş, tek olmalı; değilse bugünkü gibi
  sessiz. Eski izin "içeride" kararı kuyruğunkini bekler.
- **N4** — park etmiş aracın plakası önünden geçen başka aracın kutusunda
  okunursa o araca verilmez (01.12 13:47, 09 ATM 856: kamyon kapının yanında
  park etmiş Clio'nun plakasını okudu; GİRDİ'si Clio'nun biletini kapatıp
  1 dakikalık bilet açtı). Başka izin (canlı ya da kayıp) emin plakası o izde
  yerinde durduysa (en az 3 konum, bir plaka genişliği içinde) ve bu izdeki
  okumalarının en az yarısı o yerdeyse kapı olayının oyundan düşer; kayıtta
  "park etmiş başka izin plakası yok sayıldı" satırı çıkar (plaka yazılmaz).
  F3b'den farkı: kamyon okurken duruyordu. Yanılırsa araç kart olur.
- **N5** — içeride sorusu yalnızca olaydan önceki `PLAKA_ICERIDE_TAZE_SN`
  (60) saniyede okunmuş plakayla sorulur (01.12 11:59, 35TN088: araç 11:54'te
  çıkmıştı, eski park izi 5 dk sonra onun plakasıyla içeride sordu ve yanlış
  `iceride_goruldu_at` yazıldı). Değilse sorulmaz; kayıtta "içeride sorusu
  sorulmadı — plaka eskiden okunmuştu" satırı çıkar. Kapı olayları değişmez.
- **N6** — F3b'nin aynası: iz yerinde dururken kutusu yürüyen plaka (önünden
  geçen başka araç) o izin değildir (01.12 15:19: RAV4 35CIC495 park etmiş
  Opel 35DGJ457'nin hemen önünden çıktı; Opel'in izi RAV4'ün plakasını taşıdı,
  15:21 / 15:25'te yanlış içeride sorusu ve bilet, 15:39'da Opel çıkarken iki
  plakalı kart, RAV4 tahmini ve fotoğrafıyla). En az 3 konum, plaka en az 1,5
  plaka genişliği yürümüş, iz bunun en çok %20'si kadar; kayıtta "yerinde
  duran izde geçen plaka yok sayıldı" satırı çıkar (plaka yazılmaz). İki
  plakalı kart yine olursa tahmini **en son okunan** plaka, fotoğrafı plakasız
  kart gibi son hareket bölümünün karesidir (çıkan araç).

**1.4.7 (28.11 teşhisi, sunucu 090 ile):**
- **F1** — eşik altı okumanın tahmin güveni iki kırpıntının **düşüğü** (teşhis
  satırı gibi); bir izde iki emin plaka varsa kart **güven taşımaz**. 090 ile
  çıkış tahmini hiçbir bileti kapatmaz (077 D kapandı: 26–28.11'de iki kez
  çalıştı, ikisi de yanlıştı).
- **F4** — plakasız GİRDİ kartı açan izin sonraki gönderimleri (çıkış, içeride
  sorusu) o kartın kimliğini taşır (`giris_islem_id`). 090: bilet kartın
  saatinden açılır, kart çözülür; çıkışta açılıp kapanır. 104: aracın eski
  açık bileti varsa bu yalnızca abonman / misafirde olur; normal bilette kart
  insana açık kalır.
- **F5** — içeride sorusu son kapı olayından 5 sn sonra, Gecitci'nin bekleyen
  kartı varken hiç gitmez (en çok 120 sn); bir karenin kapı olayları içeride
  olaylarından önce ele alınır. Kopan parçanın kartı sorudan önce gider.
- **F7** — plakasız şunlar kart açmaz (kayıt satırı ve klip kalır): motosiklet
  sınıfı iz, kapıda tek görünümde kaybolan parça, kapıda görülmeyen çıkış.
  Plakası okunan ya da tahmin edilen her olay eskisi gibi gider.
- **F8** — ele alınmış bir ÇIKTI kararının kutusunda 25 sn içinde doğan, en çok
  4 görünümlük plakasız GİRDİ o çıkışın ikizidir: kart gitmez, klip "emildi".

**1.4.6 (24.11 teşhisi, sunucu 077 ile):**
- **A** — kapıdan GİRDİ / ÇIKTI olayı, az önceki **içeride sorusuna** (ICERIDE
  kaydı) 60 sn kuralıyla takılmaz: içeride sorusu bilet açıp kapatmaz, ardından
  kapıdan geçen araç gerçek bir geçiştir (23–24.11'de 11 geçiş böyle düştü).
  Aynı izin girişi de kendi çıkışını susturmaz (K).
  Tek kapıda (ORTAK) kapı alanında doğup en az 2 görünümle kapıda kaybolan iz
  (yönü bilinmeyen emin plaka) da takılmaz — 23.11 13:06'daki gri Fiat böyle
  düşmüştü; sunucu bilete bakıp karar verir. Tek kare / eski giriş takılır.
- **Dikiş** — kapıdan resmin kenarına giderken kaybolan (en az 1.5 sn ve 3
  ölçülen karede görülmeyen) araç ya da plaka izine 4 sn içinde aynı yerden
  gelen yeni kutu dikilmez, eşleşmez de: o başka araçtır, çıkan ÇIKTI, giren
  kendi GİRDİ'sini alır. "Kayıp" o karede yargılanır (yavaş bilgisayarda
  seyrek kare de aynı sonucu verir). Kısa örtülme (1.5 sn'den az), kenara
  varmadan kaybolma ve kapıda duran iz eskisi gibi dikilir. Bedeli: aynı araç 4 sn içinde çıkıp
  geri girerse ÇIKTI + GİRDİ olur, GİRDİ 60 sn kuralıyla düşer; sonraki
  içeride sorusu "çıkmamış olabilir" kartını açar (Araç çıkmadı).
- **D** — kapıdan GİRDİ / ÇIKTI diye izlenen aracın kartı yönünü de taşır
  (`hareket`; yönü bilinmeyen kartta yok). Sunucu ≥ 0.90 tahminli ÇIKTI kartında,
  tahmin TAM bir açık bilete uyuyor, içeride ona bir karakter uzak başka bilet
  yok ve giriş penceresi geçtiyse kart yerine bileti kapatır (`CIKIS TAHMIN`,
  ödemesiz — tahsilat her zaman bir kişi).
- **E2** — kapıda girişi beklenen bir araç varken içeride sorusu en çok 120 sn
  ertelenir (`içeride sorusu ertelendi`); içeride emin okunan plaka son 15 dk'nın
  plakasız giriş kartına yazılır (`ICERIDE_GIRIS_KARTI`), ikinci kart açılmaz,
  bilet açılmaz.
- **J** — kenardan girip kapı alanında aynı kenardan dönen (en az 2 görünüm) ve çizgiyi geçmeyen
  plakasız iz kart açmaz (`kapı alanında dönüp gitti — kart açılmadı`; klip kalır).
- **K** — aynı iz plakayla girip 120 sn içinde plakayla çıkarsa çıkış
  `ayni_iz_dondu` işaretiyle gider; sunucu giriş penceresinde de bileti kapatır
  (`CIKIS AYNI_IZ_DONDU`). Ücret tarifeden — `ucretsiz_dakika` ≥ 2 ise 0.
- **H** — içeride emin görülen aracın bileti son görülme saatini taşır;
  İçeride listesinde `İçeride görüldü HH:MM`.

Gönderim kutusu (1.3.0) yüzünden olaylar gecikerek de gelebilir. Tek kapı
kararları bu yüzden olayın **kendi saatine** göre verilir (048): 10:00 girişi
ile 10:30 çıkışı internet dönünce 11:00'de birlikte gelse de çıkış çıkıştır.

Sihirbaz yeniden çalıştırıldığında `kopru-<şerit>.json` içindeki kimliği
sunucuya sorar; hâlâ geçerliyse **yeni kod istemeden** o şeridi yeniden kurmayı
teklif eder. Sorunun varsayılanı **hayır**, ve yanında yeni bir
`kurulum-kodu.txt` varsa hiç sorulmaz: ikinci şeridi kurmaya gelen kişinin
Enter'a basması, ilk şeridin kimliğini yeni kameraya bağlamamalı. Eşleştirme
yalnızca `https` üzerinden yapılır.

Bağlantı testi ve bu yoklama `x-kamera-deneme: 1` başlığı taşır; sunucu o
istekte kimliği doğrular ama **kalp atışı vurmaz**. Uygulamadaki "Çalışıyor"
bu yüzden köprünün KENDİSİ çalıştığında görünür (kurulumun ikinci adımında
değil), ve aynı kodla yeniden eşleştirme penceresi kurulum boyunca açık kalır.

Köprünün şerit için **varsayılanı yok**: `YON` verilmeden başlamaz (eskiden
`GIRIS`e düşüyordu). Sunucu bir aracı "bu kamera öbür şeride eşleştirilmiş"
diye reddederse (409 + `SERIT_UYUSMAZ`) köprü bunu ayrı bir satırla yazar ve
Durum ekranı `ŞERİT UYUŞMUYOR` der; sıradan bir 409 arıza sayılmaz.

Elle kurulum yolu duruyor: internetsiz ya da sunucu tarafı henüz hazır olmayan
bir kurulumda webhook adresi + `KAMERA_WEBHOOK_SECRET` hâlâ kabul ediliyor, ve
`kamera-webhook` o yolu **birebir eskisi gibi** değerlendiriyor (önce ortak
anahtar, veritabanına hiç dokunmadan).

Sonra kendisi: ayarları `C:\ProgramData\Otopark\` içine yazar (yalnızca SYSTEM
ve yöneticiler okuyabilecek şekilde — dosya **önce** kısıtlanır, anahtar sonra
yazılır; izinler SID ile verilir ki Windows'un dili fark etmesin, ve kısıtlama
tutmazsa sihirbaz bunu söyler), görev planlayıcıya ekler, **uykuyu ve
dizüstü kapağı ayarını kapatır**, sonra köprünün gerçekten başladığını kayıt
dosyasından **doğrular**.

O üç güç ayarı kurulumları haftalar sonra sessizce öldüren şeylerdir ve hiçbiri
teknik olmayan birinin aklına gelmez — özellikle kapak ayarı, çünkü önerilen
kutu eski bir dizüstü ve ilk yapılan şey kapağını kapatmaktır.

Yalnızca **prizdeyken** (AC) değerleri değişir; pil (DC) değerlerine bilerek
dokunulmaz (sahibin kararı). Pille çalışan dizüstü Windows varsayılanıyla
uyuyabilir ve elektrik gelince kendiliğinden uyanmaz — `OKU-BENI.txt` bunu
söyler.

Bağlantı testi bilerek **araç göndermez**: gerçek bir plaka gerçek bir bilet
açardı ve kurulum, kasada silinmesi gereken bir kayıt bırakmamalı. Sunucu
sürümü yoklaması da (`okunamadi` + `x-kamera-deneme`) hiçbir şey yazmaz.

Son adım "görev oluşturuldu" demekle yetinmez. Görev kurulup süreç kameraya
bağlanamadan ölebilir ve `schtasks` bunu **başarı** olarak bildirir; kurulumdan
çıkıp gitmiş birine bunu söyleyen hiçbir şey olmazdı.

### Çalışıyor mu?

`OtoparkKamera.exe`'ye tekrar çift tıklayın → **Durum**.

```
  ── GIRIS şeridi ──────────────────────────────
     Kamera       : rtsp://admin:•••@10.0.0.42:554/stream1
     Kırpma       : 31,613,2072,1100
     Hariç alan   : 31,613,500,300 (kesilen köşe)
     Otomatik başlatma: kurulu
     Son hareket  : 12 saniye önce
     Durum        : ÇALIŞIYOR
     Plaka okuma  : hazır
     Araç bulucu  : hazır
     Bugün        : 143 gönderim, 0 reddedilme, 6 personele, 21 plakasız hareket (araç görülmedi: 4)
```

`gönderim` sunucunun kabul ettiği her aracı sayar; `personele` onların
plakası emin okunamayıp fotoğrafıyla "Çözülmemiş kayıtlar"a düşenleridir.
`plakasız hareket` gönderilmeyen hareketlerdir (yaya, gölge, ışık — plaka hiç
görülmedi, araç da durmadı); kameranın görüntü verdiğinin kanıtı sayılır.
İnternet yokken bekleyen araç varsa `Bekleyen     : N araç (en eski …) —
internet gelince sırayla gönderilecek` satırı çıkar. 1.2.6'nın `Araç olayları`
ve `Boş şerit` satırları 1.3.0'da yok.

1.3.1: `Araç bulucu` satırı araç bulucunun hâlini söyler. `çalışmıyor` /
`kapalı` ise köprü 1.3.0 kuralıyla sürer (duran plakasız her şey personele) —
araç kaybolmaz, bu yüzden sağlık kırmızı **olmaz**, ama kameranın önünde duran
yaya yine kayıt açar. `araç görülmedi: N` = bugün duran ama araç olmadığı için
gönderilmeyen plakasız şeyler (insanlar); `plakasız hareket` sayısının içindedir.
Kayıtta sık sık `araç bulucu durulan kareye yetişmedi` görülürse dizüstü yavaştır.

Yedi koşulun **yedisi birden** aranır, çünkü her biri ötekinin kör noktasını
kapatıyor:

- **kamera görüntü veriyor mu** — kamerası olmayan köprü ölmez: açılışta
  kamerayı bekler, çalışırken yeniden bağlanır ve her denemede bir satır yazar,
  yani kayıt taze kalır. Durum ekranı `KAMERA YOK` der. Kamera köprünün
  şifresini reddediyorsa (1.2.2, `kamera şifreyi reddetti`) `KAMERA ŞİFRESİ
  REDDEDİLDİ` der ve "programı açıp Yeniden kur" der — sebep kablo değil

- **sunucu köprüyü reddetmiyor mu** — uygulamadan kaldırılan ya da devre dışı
  bırakılan kameranın köprüsü çalışmaya ve kayıt yazmaya devam eder; her isteği
  401 alır. Köprü bunu sabit bir satırla kaydeder (`sunucu kimliği reddetti`)
  ve durum ekranı `KİMLİK REDDEDİLDİ` der. 403 için ayrı: `KAMERA GİRİŞİ KAPALI`

- **kayıt dosyası taze mi** — köprü beş dakikada bir "çalışıyor" satırı yazar;
  boş bir otoparkta başka hiçbir şey yazmayabilir ve o sessizlik ölü bir
  köprüden ayırt edilemezdi
- **son işaret "durdu" değil mi** — başlar başlamaz ölen köprü de dosyayı
  tazeler, yani tek başına tazelik ölçütü onu on beş dakika "ÇALIŞIYOR"
  gösterirdi
- **görev kurulu mu** — şu an koşan ama açılışta dönmeyen bir köprü, ilk
  elektrik kesintisinde sessizce biter
- **internet var mı** (1.2.4) — internet gidince köprü ve kamera çalışmaya ve
  kayıt yazmaya devam eder, yani tazelik ölçütü kesintiyi görmez; oysa o sırada
  geçen hiçbir araç sunucuya ulaşmaz. Son ağ sözü `kalp gönderilemedi` ya da
  `ağ hatası` ise durum ekranı `İNTERNET YOK` der. Köprü ağ hatasından sonraki
  ilk sunucu cevabında bir kez `internet bağlantısı geri geldi` yazar; o,
  başarılı bir gönderim, sunucunun herhangi bir cevabı ya da yeniden başlama
  kesintiyi bitirir. **1.3.0'dan beri kesinti sırasında görülen araçlar
  kaybolmaz:** her araç gönderilmeden ÖNCE gönderim kutusuna
  (`kayit\giden-<şerit>\`) yazılır ve sunucu kesin cevap verene kadar orada
  kalır, internet dönünce sırayla (en az 3 sn arayla) gider ve ancak o zaman
  silinir (`giden.py`). Bu, sahibin 2026-10-31 "çevrimdışı tampon yok"
  kararını **2026-11-06'da sahibin kendisi değiştirmesidir** — yalnızca
  kamera köprüsü için, yalnızca gönderilene kadar. Sunucunun reddettiği
  araç (şerit uyuşmazlığı, bozuk gövde) diskte SAKLANMAZ — yalnızca günlük
  satırı ve kalp atışındaki `reddedilen` sayısı kalır (sahip 2026-11-18:
  30 günlük `reddedilen` klasörü istenmedi). Kamera yoksa önce `KAMERA
  YOK` söylenir.
- **plaka okuyucu çalışıyor mu** (1.3.0) — modeller açılamazsa köprü DÜŞMEZ:
  her araç-boyutlu geçiş fotoğrafıyla personele gider (araç kaybolmaz ama
  hepsi insana kalır). Durum ekranı `PLAKA OKUYUCU ÇALIŞMIYOR` der ve
  `Plaka okuma` satırı sebebi yazar.

Yanlış yönde yanılan bir sağlık göstergesi, göstergesizlikten kötüdür: kimse
bakmayı bırakmaz, herkes yanlış cevaba güvenir.

Köprü her yeniden bağlanmadan önce kameraya TEK bir şifre sınaması yapar
(1.2.2): her bağlanma bir giriştir ve eski sürüm şifresi değişmiş bir kamerayı
~3 sn'de bir deneyip Dahua hesabını kilitli tutuyordu. Sınama reddederse akış
hiç açılmaz ve `SIFRE_RED_BEKLEME_SN` (10 dk) beklenir — en çok 10 dakikada bir
başarısız giriş. Kalıcı durmaz: başkasının yol açtığı kilit de aynı cevabı
verir ve kilit bitince şerit kendiliğinden dönmeli. Başka her kopmada bekleme
3 sn'den 60 sn'ye katlanır, ilk iyi karede sıfırlanır.

#### Tam denetim (`denetim.ps1`, 30.11 Windows 11 geçişi)

`--durum` yalnızca köprüye bakar. `denetim.ps1` köprünün ihtiyaç duyduğu her
şeye bakar:
- Windows sürümü;
- Akıllı Uygulama Denetimi ve Defender;
- görevin XML değerleri;
- süreç, `--durum` ve `--plaka-sina`;
- Intel grafik sürücüsü;
- Ethernet sabit IP'si ve RTSP 554;
- internet, DNS ve HTTPS;
- saat dilimi ve sunucuya göre saat farkı;
- prizdeki uyku / kapak ayarları;
- disk;
- beklenmedik kapanmalar ve çökmeler;
- günlük işaretleri.

Ayrıca `-Gun` / `-Pencereler` / `-Plaka` için klipleri, plaka kırpıklarını ve
günlük satırlarını kanıt olarak toplar. Hiçbir şeyi değiştirmez ve silmez.
Sırlar `***` olur (`test_denetim.py`).

Dosya Masaüstüne konur; OtoparkKamera klasörüne **konmaz**, çünkü o klasördeki
yabancı bir dosya, kurulumun izin kilidini atlatır. Yönetici terminalinde:

```
powershell -ExecutionPolicy Bypass -File "$env:USERPROFILE\Desktop\denetim.ps1"
```

Sonuç `Desktop\otopark-denetim-<tarih>\` klasörüne yazılır: `rapor.txt` Not
Defteri'nde açılır, `kanit\` klasörü ve gönderilecek zip de oradadır.

### Kayıtlar

```
C:\ProgramData\Otopark\kayit\kopru-giris.log
```

Kurulan hâlinde köprüyü Görev Zamanlayıcı **SYSTEM** olarak başlatıyor ve o
sürecin konsolu yok — `print()` çıktısı hiçbir yere gitmiyordu. "İlk günün
kayıtlarını izleyin" tavsiyesinin karşılığı ancak bu dosyayla var.

2 MB'de döner, iki yedek tutulur (~6 MB tavan). Klasör yalnızca SYSTEM ve
yöneticilere açık. 1.3.0 kayda **plaka yazmaz** (kayıt yalnızca boyutla döner,
yani plaka orada süresiz kalırdı); araçlar `islem_id`'nin ilk sekiz hanesiyle
izlenir. Plaka ve fotoğraf yalnızca gönderim kutusunda (`kayit\giden-<şerit>\`)
durur, o da sunucu kabul edene kadar. 2000 aracı aşarsa `[!]` alarmı yazılır
ama yeni araçlar yine yazılır (asla sessizce düşmez). Bozuk bir dosya silinmez,
`.bozuk` olarak kenara ayrılır.

### Kaldırma

`OtoparkKamera.exe` → **Kaldır**. Görevi siler ve ayar dosyasını **gizli
anahtarıyla birlikte** kaldırır. Kayıtlar bilerek durur — arızayı anlamaya
çalışan kişinin elindeki tek iz; gönderim kutusunda bekleyen araç varsa o da
durur (`kayit\giden-<şerit>\`). Güç ayarları da durur; bilgisayarı başka bir
iş için kullanacaksanız Güç Seçenekleri'nden geri alın.

## Paketi üretmek (geliştirici)

Depo dışında bir venv'de (sürümler `requirements.txt` ile birebir olmalı):

```bash
python -m venv <venv>
<venv>\Scripts\python -m pip install -r requirements.txt pyinstaller pillow
<venv>\Scripts\python paketle.py
```

`dagitim/OtoparkKamera-<sürüm>-<tarih>.zip` (~180 MB; 1.4.9: 189.121.292 bayt) üretir ve SHA-256 özetini
yazar. Özeti dağıtımla birlikte verin: indirilen dosyanın yolda değişmediğini
doğrulamanın tek yolu.

1.3.0'dan beri `paketle.py` üç şeyi kendisi sınar ve tutmazsa durur:

- **Derlemeden önce:** `requirements.txt`'deki her sürüm kurulu olanla aynı mı
  (plaka okuyucunun altın çıktısı onnxruntime 1.31.0 ile ölçüldü) ve
  modellerin (1.3.1: araç modeli ve öz sınama resmi dâhil) SHA-256'sı
  `plaka.py` / `arac.py`'dekiyle aynı mı.
- **Derledikten sonra:** derlenen `.exe`'yi `--plaka-sina` ile GERÇEKTEN
  çalıştırır — modeller pakette mi, onnxruntime DLL'leriyle açılıyor mu, öz
  sınama geçiyor mu. Eksik bir DLL sahada değil burada görülür.
- **Lisanslar:** pakete giren her paketin lisans metni, derleme anında kurulu
  sürümden `lisanslar\` klasörüne toplanır (dizini `LISANSLAR.txt`); metni
  bulunamayan paket derlemeyi durdurur. Modellerin lisansı ve Python'unki de
  eklenir.

**onnxruntime telemetrisi:** resmî paket varsayılan olarak Microsoft'a
telemetri gönderir (paketin kendi `Privacy.md`'si). `plaka._ort_yukle` onu
ilk içe aktarmadan önce `ORT_DISABLE_TELEMETRY=1` ile ve ayrıca API ile kapatır;
onnxruntime'ı başka hiçbir yer içe aktarmaz (bir test bunu tutar).

- **`--onedir`, `--onefile` değil.** Tek dosyalı sürüm her açılışta ~120 MB'ı
  geçici klasöre açıyor; köprü bir servis olarak yeniden başlıyor ve bu her
  seferinde saniyeler demek. Ayrıca kendini geçici klasöre açan .exe, virüs
  tarayıcılarının en çok yanlış pozitif verdiği kalıp.
- **UPX kapalı.** Sıkıştırılmış bölüm ikinci bir şüphe sebebi, kazanç birkaç
  on MB.
- **`--uac-admin`.** Kurulum görev oluşturuyor, uyku ayarlarını değiştiriyor ve
  ProgramData'ya yazıyor. Manifest ile UAC kendiliğinden çıkıyor; "sağ tıklayıp
  yönetici olarak çalıştırın" adımı atlanınca kurulumun yarısı **sessizce**
  başarısız oluyordu.

**İmzalanmamış.** SmartScreen ilk çalıştırmada mavi ekran gösterir ("Daha fazla
bilgi" → "Yine de çalıştır"); `OKU-BENI.txt` bunu anlatıyor. Kod imzalama
sertifikası (~$200-400/yıl) bunu kaldırır ve alınmadı.

Aşağıdaki elle kurulum yolu duruyor — paketlenmiş sürüm onun yaptığını
otomatikleştirir, yerine geçmez. Kaynaktan çalıştırmak için:

```bash
pip install -r requirements.txt
python kurulum.py            # Windows'ta: yönetici olarak
```

## Elle kurulum — kırpma kutusunu ölçmek

*Sihirbazı kullandıysanız bu bölümü atlayın; kutuyu sizin için o seçti.*

```bash
python kopru.py --kare
```

Saves `kare.jpg` and prints the frame size. Open it, measure the lane's
rectangle and pass it as `x,y,w,h` in pixels: left and right edges at the
lane's width (no street), top edge a little above where cars stop. Frame it
**generously** — a plate touching the box's edge is treated as cut and is never
read; a box that only just fits will cut a tall van or a low sports car.

Parked cars inside the box? Add a **cut-out** over them, also `x,y,w,h` in
full-frame pixels. It must overlap the box and must not cover all of it; the
bridge paints it flat grey, so it brings no motion, no plate and no pixels into
the sent photo, and a plate touching its border counts as cut.

```bash
export KIRPMA="820,540,600,220"
export KIRPMA_HARIC="820,540,200,120"    # optional; up to 3: "a,b,c,d;e,f,g,h" (1.3.3)
python kopru.py --test
```

Saves `kirpik.jpg` (with the cut-out grey) — confirm the lane is actually inside
it — and then prints live `hareket` values. Watch them with the lane empty and
with a car pulling in: that tells you what to set `HAREKET_ESIGI` (moving) and
`DURGUN_ESIGI` (still) to, instead of guessing.

If `kirpik.jpg` comes back under 200 px on its long edge, the bridge warns you —
move the camera closer or zoom in; no reader recovers pixels that were never
captured. Then check real cars with `OtoparkKamera.exe --plaka` (as
administrator): it shows, live, every plate box, both reads, `EMİN` /
`belirsiz` / `kesik` and the milliseconds — and sends and saves nothing.
It runs 2 minutes per lane; `--plaka 10` runs 10 (1–60, 1.4.2 — a car once
fell exactly on a 2-minute boundary). Ctrl+C still prints the summary.

**Replay a recording (1.4.2): `OtoparkKamera.exe --video <file> [GIRIS|CIKIS|ORTAK]`.**
Runs the file through the REAL bridge loop (`video.py` → `kopru.main`), at the
file's own speed (the tracker measures seconds — stopping, losing a car, the
60 s rule — so a faster replay would decide differently), and sends nothing:
- the network is a recorder (no request leaves the PC);
- log and outbox go to a new temp folder, never the real `kayit`;
- the camera password check and the watchdog / GPU restarts are disabled;
- the GPU model cache is the real one, so models are not recompiled.

After the file ends, the last frame is held for a few seconds (lost cars can
end), then it prints what WOULD have been sent (plate + direction hint, or
staff card with guess) and the log counts. The summary is written to the
console only, never to the log (it contains plates). One lane installed → that
lane; several → name it. Use it to find out why a car was missed: export the
minute from the camera's recorder and replay it here.

**Exit test bench (1.4.9, owner 03.12): `OtoparkKamera.exe --sinav [folder]`.**
Exits go missing even with a clear plate, our camera keeps no full recording, and
our clips are cropped, so `--video` can't replay them. Instead, OTHER footage is
run through the real bridge: fixed-camera videos with Turkish plates (plate
recognition vendor demos at barriers fit best; moving cameras don't).

- **Folder:** default `Desktop\otopark-sinav`. Each video (`.mp4 .avi .mkv .mov .ts`)
  needs a side file with the same name, `.json`:
  `{"KIRPMA_ALAN": "x,y;…", "KAPI_ALANI": "x,y;…", "YON": "ORTAK", "araclar":
  [{"saniye": 12, "hareket": "CIKTI", "plaka": "34ABC123"}], "ayarlar": {}}`.
  Corners are in the video's own pixels; `saniye` is when the car crosses the gate.
- **Run:** thresholds and models come from the installed lane, so the decisions
  are the site bridge's own. Areas and direction come from the side file.
  `CIKIS_KENARI` is `yok` unless the side file's `ayarlar` sets it.
- **Isolation:** each video plays in its own process at real speed, and nothing
  is sent. The child's settings file never holds the real secret, webhook or
  camera address (placeholders instead). Clips, plate crops and full-size frames
  are off, so the site folders stay clean.
- **Report:** a Desktop file `otopark-sinav-<time>.txt`, opened in Notepad. Each
  car is marked YAKALANDI / YANLIŞ PLAKA / YANLIŞ YÖN / KART / KAÇTI. A send counts
  for a car only from 5 s before to 20 s after its `saniye` (an entry: 35 s after,
  1.4.10 — a car waiting at the gate is decided late; on 18.12 the live 1.4.8 sent
  four entries 29–33 s after the ticket time). Anything not caught
  also shows the bridge's own log lines from that window (event, views, plate
  diagnosis), so you can see why. Unmatched sends are listed as FAZLA, and there
  is a total per direction.
- **Video start offset (1.4.10, 18.12).** A VLC recording's first frame comes a
  few seconds after the time in its file name (18.12: +0.6, −5.4, −2.7 s), so the
  whole key is off by that much and right sends fall outside the window (18.12 raw
  31/52 exits, corrected 47/52). The bench measures the offset from the exits
  (median of send − key for the same plate and direction within ±30 s; at least 3
  exits, at most ±15 s), shifts the key by it, and prints `Videonun başı:
  anahtardan … sn kayık (N çıkış)`. Entries are left out of the measure: they
  are decided late.
- **View ratio (1.4.10).** For a site recording (`kayit-YYYYMMDD-….ts`) the bench
  reads that day's live log lines `araç girdi/çıktı (iz, N görünüm)` and, for
  caught cars, compares its own views with the live bridge's (same direction,
  0–40 s after the key car's `saat`): `Görünüm oranı: %68 …` (at least 5 cars).
  Under 80 % the report warns that some cards come from the bench being slower
  (it shares the GPU and skips late frames like a live camera), not from the
  bridge. The key's `saat` (HH:MM:SS) is kept for this.
- **Area check:** `<video>-alanlar.jpg` next to each video shows blue (crop) and
  yellow (gate) drawn on the frame.
- **The live bridge comes first (owner 06.12).** The bench shares the laptop's one GPU
  with the live bridge. The live bridge writes a `çalışıyor` line every 5 min with its
  car-finder time (`araç N ms`). Before a video starts, the median of the last 24 h's
  lines (idle lines with `0 model karesi` left out, at least 3) is "normal"; a line
  above 1.5 × normal by day, or above 2 × normal at night (22:00–07:00, owner 07.12:
  the bench runs day and night but pushes harder at night), is "slow". Each line is
  judged by its own time. The bench looks at the live log every 30 s. On a slow
  line it stops the video, waits for a line back under the threshold, then replays
  from the last good line's moment minus a 60 s warm-up; sends from the warm-up and
  from the stopped part after that point are dropped. Three stops in a row with
  under 10 min of progress → an extra 30 min wait. After 4 days per video it stops;
  cars after the read part are listed as OKUNMADI, outside the totals. The video
  runs at BelowNormal CPU priority. No live log on this PC → it runs unwatched and
  the report says so; a live log with no usable lines → the video is refused.
  Live bridge off or camera down (owner 07.12): no new line for 10 min means the
  GPU is free, so the safe point (and the 5-min save) moves to 10 min ago; with no
  lines in the last 24 h, "normal" is the last known one (the 24 h ending at the
  newest measured line).
  Known limit: the only signal is the 5-minute line, so the bench stops at most one
  line late — a car in between can still meet a slowed live bridge.
- **Power cut / restart (owner 07.12).** The place and everything read so far are
  saved next to the video in `<video>.ilerleme.json` after every part and every
  5 min (the child writes its sends every 60 s). Starting `--sinav` again continues
  from there, with the 60 s warm-up. A corrupt file is renamed `.bozuk-<time>` and
  one for another video `.eski-<time>`; then the video starts from 0. When a video
  is finished the file is renamed `<video>.ilerleme-bitti-<time>.json`, never
  deleted. The Desktop report is rewritten at every save, headed
  `DEVAM EDİYOR — <video>: okunan 00:00–<point>`, and opened only at the end.

## Run

```bash
export WEBHOOK_URL="https://<project-ref>.supabase.co/functions/v1/kamera-webhook"
export KAMERA_SECRET="<same value as the KAMERA_WEBHOOK_SECRET function secret>"
export RTSP_URL="rtsp://user:pass@10.0.0.42:554/stream1"
export YON="GIRIS"
export KIRPMA="820,540,600,220"
python kopru.py
```

**One process per lane.** Direction is configuration, never a guess — an exit
camera that thinks it is an entrance opens tickets for cars that are leaving.
The models must be in `modeller/` next to `plaka.py` (they are in git and in
the package).

On Windows, `set` instead of `export`, and use Task Scheduler ("run whether user
is logged on or not") instead of the systemd unit below.

### When it sends (1.3.0)

The bridge works in **passes**. A pass starts at the first strong motion in the
crop while the lane is armed. The last still frame *before* the pass (the
background) is read first, with priority; then frames of the pass go to the
reader (a single slot, newest frame wins, so a slow read never piles up). The
reader runs in its own thread — the capture loop never waits for it.

A pass is **decided** when the car has stopped (the crop is still and does not
look like the background), when the scene goes back to the background (a car
that rolled through), after `GECIS_BEKLE_SN` without strong motion if the
scene never settles (rain, night grain), or when the stream drops. At the
decision the bridge waits for the reads in flight — at least `PLAKA_BEKLE_SN`
(0.4 s), and since 1.3.1 up to 2.5 × the worker's measured time per frame
(at most 2 s), so the stopped frame's vehicle score is in on a slow laptop
too — then:

| What was seen | What is sent |
|---|---|
| a **sure** plate (see *How it reads plates*) | the plate, with the photo of its best read; `zaman` = when it was **first** read |
| two different sure plates | both, in time order |
| plate boxes in ≥ 2 frames, nothing sure | `okunamadi` + the best guess and its confidence + photo → staff |
| a car-sized thing **stopped**, no plate box at all (and none in the background) — **without the vehicle finder** (missing / broken / off, or the before-frame was not measured) | `okunamadi` + photo → staff (1.3.0) |
| **with the finder (1.3.2):** car-sized, no plate, stopped, and the stopped frame shows a **new** vehicle ≥ `ARAC_BUL_ESIK` | `okunamadi` + photo → staff (`plakasız araç durdu`) |
| **with the finder:** car-sized, no plate, a **new** vehicle ≥ `ARAC_GECIS_ESIK` anywhere in the pass — stopped or not ("stopped" can be wrong when the car was already in the before-frame) | `okunamadi` + the frame where it was seen best → staff (`plakasız araç geçti`) |
| **with the finder:** stopped, but the stopped frame was not measured in time | `okunamadi` + photo → staff (`araç bulucu durulan kareye yetişmedi`) |
| **with the finder:** no new vehicle (people standing in front of the camera, shadows, a parked car) | nothing; the log says `hareket — plaka görülmedi … — araç görülmedi (araç 0.00, insan 0.91; önce: 1 araç, 0 plaka kutusu)` |
| motion, no plate, nothing stopped (people, shadows, light) | nothing; the log says `hareket — plaka görülmedi` |
| the departure of a stopped car that was sent | nothing (`gönderilmiş araç — tekrar gönderilmedi`) |
| the same plate (or one character away) sent in the last 60 s | nothing |
| the reader is down | every car-sized pass → `okunamadi` + photo → staff |

"Car-sized" means the crop changed from the background by at least
`ARAC_KAPSAM_ESIGI` during the pass; it is what keeps people walking past from
flooding staff. A departure is recognised when the pass starts from the sent
car's own picture, or when the sent plate is read in the pass's background
frame. "No plate in the background either" matters: when a plated car leaves
and the lane goes empty, the change is that car's departure, not something
that stopped (`kuyruk` holds it).

On the **exit lane** (`YON=CIKIS`) an unsure car is only logged
(`çıkış şeridinde okunamayan araç`): the server has no exception row for an
exit and the money there is in a person's hands anyway.

Every decision goes to the outbox first (`giden.py`), then a sender thread
posts it; the file is deleted only on a definitive answer (2xx, or a final
400/409, which is logged as `reddedildi`). 429, 5xx and network errors keep
it and retry with the **same** `islem_id` (1, 2, 4 … 60 s), and the outbox
wakes at once when the internet comes back. The server is replay-safe on
`islem_id`, so a crash between "accepted" and "deleted" only re-sends a no-op.
A server that does not know `okunamadi` (older `kamera-webhook`) answers 422
without an exception: the bridge logs `[!] sunucu okunamadı kaydını yazmadı`
and drops that one (the installer refuses such a server up front).

Motion blur is the weak point of a moving car: set a **fast fixed shutter**
(about 1/500 s) in the camera, and check a car after dark with `--plaka` —
infrared night pictures use a slower shutter and may need light at the gate.

After a send the lane is **disarmed until that vehicle leaves the frame** — the
crop has to stop matching the one that was sent. It is not a timer, and that
distinction is load-bearing: a fixed 60s cooldown used to outlive the 12s
motion window, so the *next* car settled while sending was blocked and was
already stale by the time it lifted. `MAX_BEKLEME_SN` forces a re-arm as
insurance; a repeat of the same car is stopped by the 60 s rule and, past it,
by the one-open-ticket-per-plate index on the server.

### The stored photo

Each car carries **one** photo: a compressed copy of the crop
(`foto_kanit_base64`) that the server stores as the ticket / exit / exception
photo (migration 042). Since 1.3.0 there is no reading copy (`foto_base64`):
nothing is read on the server. The copy is ≤ 1280 px and ≤ 100 KB (102,400
bytes — the same number as `KANIT_FOTO_EN_COK_BAYT` in
`supabase/functions/_shared/serit.ts`; a test keeps the two equal). JPEG
quality 80 → 40, then the picture shrinks by ×0.75, at most four rounds; if it
still does not fit the car goes **without** a photo, never without its record.
The cut-out is grey in it.

**No `KIRPMA` box → no photo** (owner decision, KVKK): without a box the crop is
the whole street view. The bridge says so once at startup.

### Tuning

All of these can be set in the lane's config file (`kopru-<şerit>.json`) or as
environment variables. A bad `PLAKA_*` / `ARAC_*` value never stops the bridge — the
default is used and a `[!]` line says so; the motion and timing values are
numbers that must be valid, or the bridge stops at start (and `durum` says so).

| Variable | Default | What it does |
|---|---|---|
| `KIRPMA` | *(none)* | `x,y,w,h` in pixels. Unset = the whole frame, which works but reads worse, and no photo is stored. |
| `KIRPMA_HARIC` | *(none)* | Cut-outs inside the box, `x,y,w,h` full-frame pixels, up to 3 separated by `;` (1.3.3): painted grey, no motion, no plate, not in the photo. A single rectangle is the same text as 1.3.0. |
| `KIRPMA_ALAN` | *(none)* | 1.4.0: the crop as a shape, `x,y;x,y;…` full-frame pixels, 3–8 corners, edges must not cross. Outside is painted grey. When set, `KIRPMA` / `KIRPMA_HARIC` are ignored (with a `[!]` line); a bad value stops the bridge like a bad `KIRPMA`. |
| `KAPI_ALANI` | *(none)* | 1.4.0: the gate area, same format. In / out are counted only through it; unset = no gate rule. A bad value or one not overlapping the crop → `[!]` and tracking without a gate rule (never stops). |
| `TAKIP` | `1` | 1.4.0: follow each car. `0` = 1.3.4 pass rules exactly. The installer never writes it, so a hand-set `0` survives a reinstall. |
| `MAX_KENAR` | `1568` | Long-edge cap of the crop before anything looks at it. Thresholds measured by the installer assume this. |
| `HAREKET_ESIGI` | `6.0` | Above this, something is moving. |
| `DURGUN_ESIGI` | `2.0` | Below this, the scene is still. |
| `DURGUN_KARE` | `5` | Still frames required before believing the car stopped. |
| `MIN_BEKLEME_SN` | `2` | Floor after a send before the lane can re-arm. Keep it well under a plausible dwell at the barrier. |
| `MAX_BEKLEME_SN` | `120` | Re-arm after this even if the scene never changed. Insurance — a wedged disarm would lose every later car. |
| `SAHNE_ESIGI` | `6.0` | How different the crop must look from the sent frame before the vehicle counts as gone. |
| `GECIS_BEKLE_SN` | `2` | Safety net: decide a pass after this long without strong motion, if the lane looks as it did before the pass. |
| `ARAC_KAPSAM_ESIGI` | `15` | How much the crop must change during a pass to count as car-sized. |
| `PLAKA_BUL` | `1` | `0` switches local reading off: every car-sized pass goes to staff. |
| `PLAKA_BUL_ESIK` | `0.30` | Plate finder score floor. |
| `PLAKA_OKU_ESIK` | `0.95` | Both crops' lowest character probability must reach this. |
| `PLAKA_TEK_ESIK` | `0.99` | A plate seen in only one view counts as sure only at this. Since 1.4.8 (F3c, owner 30.11) a GİRDİ uses `PLAKA_GIRIS_TEK_ESIK` instead; exits and staff events keep this value. |
| `PLAKA_GIRIS_TEK_ESIK` | `0.95` | 1.4.8 F3c (owner 30.11; a setting since 01.12): on a GİRDİ (not a staff event) a plate seen in only one view counts as sure at this, and a ticket opens; the log says `girişte tek görünüm 0.95 ile emin sayıldı`. To turn the rule off on site, write `0.99` (same as `PLAKA_TEK_ESIK`) and restart the bridge; no reinstall. A bad value falls back to 0.95 with a warning line. |
| `KLIP_GUN` | `14` | 1.4.8 (owner 02.12): clips and plate crops are kept this many days. Valid 1–365; a bad value falls back to 14 with a warning line. Restart the bridge after changing it. Before 1.4.8: 7. |
| `KLIP_GB` | `10` | 1.4.8 (owner 02.12): the clip folder's size limit in GB; above it the oldest clips go first. Valid above 0, below 1000. Before 1.4.8: 2 GB, which filled in about a day. Clips are never written while the disk has less than 5 GB free. |
| `KART_GORUNUM` | `6` | 1.4.9 A (owner 02.12): a plateless track lost at the gate after at least this many views opens a staff card at the gate threshold instead of 0.75 (the 19:20 van: 6 views, 0.63, no card). Motorcycle class never. `0` turns it off (1.4.8 behaviour). Valid `0` or 2–100; a bad value falls back to 6 with a warning line. |
| `CIKIS_KENARI` | `sol` | 1.4.9 B (owner 02.12): crop edges (comma list of `sol`, `sag`, `ust`, `alt`) where a moving car that disappears counts as a **possible exit**: a staff card (`okunamadi`, no direction; a read plate goes only as the guess, never as PLAKA) instead of an "içeride" question (the 20:18 Audi). `yok` turns it off. A bad value falls back to `sol` with a warning line. |
| `TAM_KARE` | `1` | 1.4.9 C (owner 02.12): with `KLIP=1`, plateless gate events also save up to 12 full-size frames of the masked crop to `C:\ProgramData\Otopark\tam-kare\` (never sent; `KLIP_GUN` days, 2 GB). Re-read them with `--tam-kare <part of the clip name>`. `0` turns it off. |
| `KAMERA_SAAT` | `1` | 1.4.11 (owner 27.12): once a night the bridge writes the camera's day / night switch times from the sun (`kamera_saat.py`); nothing else on the camera changes. The camera user needs the "Kamera" permission. `0` = the bridge never touches the camera's settings. Restart the bridge after changing it. |
| `PLAKA_ICERIDE_TAZE_SN` | `60` | 1.4.8 N5 (01.12): an "içeride" question is sent only with a plate read in the last this-many seconds before the event (an old parked track whose car has left must not ask). The log says `içeride sorusu sorulmadı — plaka eskiden okunmuştu`. To turn the rule off, write `86400` and restart the bridge. Valid: above 0, at most 86400; a bad value falls back to 60 with a warning line. |
| `PLAKA_IPLIK` | `2` | Threads for the plate reader and the vehicle finder **on the CPU** (since 1.4.2 only the CPU set uses it). 1.3.2: on the site laptop (8 logical processors) a frame took 410 ms with 1, 268 ms with 2, 241 ms with 4 — 2 takes most of the gain and leaves cores for the camera stream. |
| `HIZLANDIRICI` | `GPU` | 1.4.2: run the three models on the Intel GPU (OpenVINO). The GPU self-test runs **without** a CPU fallback, so a broken GPU can't pass it on the CPU and be reported as "GPU". If the GPU is missing or fails its self-test the bridge starts on the CPU set (1.4.1: onnxruntime + YOLOX-tiny). While running, a GPU error is retried **3 times**; only then that model moves to the CPU and the same frame is measured there. **Every 30 s** while anything is on the CPU, a short background job opens a fresh GPU connection, self-tests all three models and hands them back (log: `grafik işlemcisi geri geldi`). If the GPU stays lost for **10 min**, the bridge restarts itself at a quiet moment (no car being tracked) — at most once an hour (`grafik işlemcisi için köprü yeniden başlatılıyor`). `--durum` warns after 1 h on the CPU. `CPU` = always 1.4.1's set, no retries. |
| `ARAC_MODEL` | `otomatik` | 1.4.2: the vehicle model on the GPU — `yolo11s`, `tiny`, or `otomatik` (= YOLO11s 640 since 2026-11-13; a profile still marked as a placeholder would fall back to tiny). The CPU set is always tiny. |
| `ARAC11_BUL_ESIK` / `ARAC11_GECIS_ESIK` | empty | 1.4.2: YOLO11s's own limits. Empty = the values in `arac.YOLO11S` (0.30 / 0.60, measured on night photos 2026-11-13). `ARAC_BUL_ESIK` / `ARAC_GECIS_ESIK` stay tiny's. |
| `ARAC11_MOTO_ESIK` | empty | 1.4.3 (owner, 20.11), widened in 1.4.4 (owner, 21.11): YOLO11s only. A plateless track of ANY kind (girdi, çıktı, tek kare, kapıda kayboldu …) whose best box scored as a **motorcycle** needs this score to become a staff card. Empty = 0.70 (`arac.YOLO11S.moto_esik`). Cars, buses and trucks keep their thresholds; a motorcycle whose plate is read is unaffected. Why 1.4.4: on 21.11 two hand trucks became "araç girdi" cards as motorcycles (0.61 at 18:00, 0.56 at 18:11). Why: on 19.11 a person pushing a hand truck made 5 cards at 0.37–0.52 (one card photo: motorcycle 0.50); the owner's scooter photos scored 0.77–0.92. A track the rule drops leaves its log line with the class, e.g. `plakasız … (araç 0.49 motosiklet)`; find them with `Select-String motosiklet`. To switch the rule off on site: `0.30`, then Yeniden başlat. tiny has no such rule. |
| `PLAKA_TAM` | `1` | 1.3.4: read the plate from the full-resolution crop (found on the shrunk one). `0` = 1.3.3. |
| `PLAKA_BIRLESIK` | `1` | 1.4.1: a plate read the same in ≥ 3 different views (both crops agree, each ≥ 0.50, one ≥ 0.90, no near-text in the track) is sure. `0` = only the single-frame 95 % rule. Tracking only. |
| `TEK_KARAR` | `1` | 1.4.5 A (owner 22.11): one passage = one decision. A second track of the same car (tyre, corner, edge piece, a box inside or beside the car's box) no longer opens a second staff card next to the car's ticket (`takip.Gecitci`). A track that would become a card (no sure plate) waits while a related track is still undecided (moving, standing in the gate, or born under 40 s ago) — at most **40 s**. It is dropped if the same passage already has a handled decision (sent plate, wrong-lane event, 60-s rule) whose plates cover its own; otherwise one card per direction goes (the one with a plate guess, then the higher vehicle score). Same passage = in the same frames its box is ≥ 50 % inside the other's in at least half of them and they don't move opposite ways, or (direction-unknown only) born ≤ 2 s after the other vanished at the same spot. GİRDİ and ÇIKTI are never the same passage; two different plate readings are two cars; a motorcycle card is never held. A dropped card leaves `aynı aracın parçası sayıldı: iz 7 → iz 6 (girdi, aynı karelerde) — girdi kartı gönderilmedi` and, with `KLIP=1`, a clip named `…_emildi.avi`; the heartbeat counts them (`emildi`). `0` = 1.4.4: every event is sent at once. Replaces 1.4.3's `PARCA_EMME` (now ignored). Tracking only. |
| `IZ_ONAY` | `1` | 1.4.5 B (owner 22.11): a car seen in only ONE frame (`TEK_KARE`) becomes a staff card only if a plate was read — a sure plate is sent as before (1.4.3), a guess makes a card. With no plate read the log says `tek karede görüldü, plaka okunmadı — kart açılmadı (araç 0.49 motosiklet)` and, with `KLIP=1`, the clip is still written. Most one-frame cards on site were pieces of cars. `0` = 1.4.4. Tracking only. |
| `BYTE_ESLES` | `1` | 1.4.5 C (owner 22.11): the vehicle tracker matches boxes like ByteTrack (`esles.py`, ported from Ultralytics 8.4.210 without PyTorch): first the boxes at or above the birth score, then the weaker ones only for the tracks still unmatched (a weak piece box can't steal the car's track and make the real box a second track), each round by the best one-to-one assignment instead of greedily, with a Kalman prediction (time-aware: model frames come 0.1–2 s apart). Overlap ≥ 0.30 is still required; the centre-distance round for fast cars, standing cars, stitching and park memory are unchanged; the plate tracker is unchanged. Helps a car missed for a frame or two (mostly at night); it does not remove twins on its own (`TEK_KARAR` does). If it misbehaves on site: `0` and Yeniden başlat. Tracking only. |
| `ARAC11_KART_ESIK` | empty | 1.4.6 B (owner 25.11): YOLO11s only. A plateless GİRDİ / ÇIKTI / KAPIDA_KAYBOLDU / TEK_KARE event becomes a staff card only at vehicle score ≥ **0.75** (`arac.YOLO11S.kart_esik`; below it the log line names the score and no card goes). A motorcycle keeps `ARAC11_MOTO_ESIK` (0.70). The tracker's birth score is unchanged. Empty = 0.75; `0.30` = rule off. |
| `IKIZ_SN` | `25` | 1.4.6 C (owner 25.11): a plateless KAPIDA_KAYBOLDU track with no plate guess, born ≤ 25 s after a handled GİRDİ / ÇIKTI was last seen, is that car's twin — dropped like a `TEK_KARAR` piece (`…_emildi.avi`). `0` = 1.4.5 (only the 2-s head / tail). No effect with `TEK_KARAR=0`. |
| `PLAKA_KIRPIK` | `1` | 1.4.6 L (owner 25.11): for every staff card the best plate crop (full resolution, JPEG) is kept on this computer only, in `%PROGRAMDATA%\Otopark\plaka-kirpik`, named like the clips (`YYYY-MM-DD_HH-MM-SS_iz{N}_{OLAY}_{islem8}.jpg`, never the plate), `KLIP_GUN` days, at most 200 MB, never overwritten, never uploaded. `0` = none. Every decision also logs one `plaka teşhisi:` line (why the plate was not sent: `bulunmadı`, `kenara değiyor`, `dar/geniş uyuşmadı`, `0.95 altı`, `tek görünüm`, `çok plaka`; widest box px, best confidence — never the plate text). |
| `KLIP` | `0` | 1.4.3 (1d, owner's choice 17.11): `1` records a short video of every direction-unknown event (TEK_KARE, KAPIDA_KAYBOLDU, ESKI_GIRDI — including sure plates sent without a direction, and edge pieces counted as part of a car) and, since 1.4.4 (owner's choice 21.11), of every staff card (a tracked GİRDİ / ÇIKTI / KAPISIZ with no sure plate) and of every ÇIKTI, including a sure plate that closed a ticket (owner 21.11: check night exits from the clips); only a sure-plate GİRDİ gets no clip: the crop, about 5 frames/s, from 5 s before the car was first seen (at most 15 s back since 1.4.8; 60 s before) to 5 s after the event, with the Istanbul time in the corner. Files go to `C:\ProgramData\Otopark\klipler\`, named `2026-11-18_22-26-05_iz368_KAPIDA_KAYBOLDU_ab12cd34.avi` (time, track, event, the first 8 characters of the sent `islem_id` — the same as the log's `gönderildi -> ab12cd34`; `gonderimyok` if nothing was sent, `emildi` if the piece was absorbed). The plate is never in the name or the log, but it is visible in the video: the clips stay on this computer only, are never sent, and are deleted after `KLIP_GUN` days (oldest first above `KLIP_GB`; nothing is written while the disk has less than 5 GB free) — a deliberate exception, chosen by the owner, to the outbox's "only until sent" rule. Clips still waiting when the bridge stops are lost. Open them with VLC. Uses about 30–65 MB of RAM (busier pictures take more) and ~15 ms of CPU per second. Tracking only. |
| `PARK_GORUNUR` | `0` | 1.4.3 (owner 19.11): `1` lets the two models see the WHOLE crop rectangle on tracking frames, including what is outside the blue crop area (`KIRPMA_ALAN`); the motion trigger and the 1.3.4 fallback rule (`TAKIP=0`, or tracking switched off) stay masked. 1.4.5 (owner 22.11): the clips, and while tracking the stored photo, are unmasked too, so a car outside the blue is no longer hidden behind the grey. Why: a car that drove through a grey part vanished and came back as a new track, and its plate was "cut" at the grey edge (the half-seen plates of 18–19.11). Events come only from tracks whose bottom-centre point has been in the blue area or the yellow gate; a track that never was gives no event, no `iz kararsız bitti` line, and asks for model frames only while it is clearly moving. The 1.4.1 speed rule and the 1.4.2 A4 rule apply only to tracks born in that zone (a parked car outside that switches its lights on at night is never "came through the gate"). A plate inside the blue is no longer cut at the blue edge (only the crop rectangle's edges cut); a plate further outside is read only inside a moving track's predicted box (widened 25 %) — a parked car's plate outside is never read. The tracker also follows the unmasked picture, so a car's views and stillness outside the blue count; whether a new model frame is needed is still decided on the masked picture. Polygon only: with the old rectangle crop the log says `PARK_GORUNUR=1 yalnızca kırpma alanıyla … kapalı` and nothing changes. Known limits: an exiting car parked outside the blue is looked at only every 2 s until it moves into the blue. Turn on after a `--plaka` check on site; compare the `· N model karesi` count on the `çalışıyor` line before and after. Tracking only. |
| `PLAKA_BEKLE_SN` | `0.4` | The least a decision waits for a read in flight (1.3.1: more on a slow laptop, see *When it sends*). |
| `ARAC_BUL` | `1` | `0` switches the vehicle finder (1.3.1) off: every decision is 1.3.0's. |
| `ARAC_BUL_ESIK` | `0.35` | A stopped plateless thing counts as a vehicle at this score. Bake-off: cars 0.40–0.94, people ≤ 0.27. |
| `ARAC_GECIS_ESIK` | `0.60` | A rolling plateless thing counts as a vehicle (→ staff) only at this score — shadows and car edges score up to ~0.55. |
| `YENIDEN_BAGLAN_SN` / `YENIDEN_BAGLAN_MAX_SN` | `3` / `60` | Wait before reconnecting after the stream drops; doubles up to the cap, back to the base on the first good frame (1.2.2). |
| `SIFRE_RED_BEKLEME_SN` | `600` | Wait after the camera rejects the stored password; the stream is not opened meanwhile (1.2.2). Keep it under 15 min, `durum`'s staleness limit. |

1.2.x settings that no longer do anything: `JPEG_KALITE`, `BOS_REFERANS`,
`BOS_ESIGI`, `BOS_OGREN`, `GECIS_YAKALA`, every `OLAY_*`, `ATLANAN_SAKLA`.
Left in an old config file they are simply ignored.

## Testler

```bash
python test_kopru.py            # yakalama döngüsü, 172 senaryo
python test_kopru.py iki_arac   # tek senaryo
python test_kurulum.py          # kurulum tarafı, 201 birim testi
python test_okuma.py            # kararlar + iki iş parçacığı + izleme karesi (okuma.py), 136 test
python test_plaka.py            # bulucu + okuyucu + oylama + çokgen alan (plaka.py), 76 test
python test_arac.py             # araç bulucu (arac.py), 38 test
python test_hizlandirici.py     # grafik işlemcisi + işlemciye geri dönüş (1.4.2), 35 test
python test_takip.py            # araç izleme, kapı kuralları (takip.py), 211 test (TAKIP_BYTE_ESLES=0 ile de)
python test_esles.py            # ByteTrack eşlemesi: Kalman + en iyi atama (esles.py), 8 test
python test_kamera_saat.py      # kameranın gündüz / gece saatleri (kamera_saat.py), 20 test
python test_giden.py            # gönderim kutusu (giden.py), 16 test
python test_sinav.py            # çıkış sınavı: yan dosya, puan, sır yok, rapor, canlı köprüye yol verme, kaldığı yerden, video kayması, giriş penceresi, görünüm oranı (sinav.py), 55 test
python test_klip.py             # klip kaydedici + tam boy kareler (klip.py), 35 test
python test_mutasyon.py         # 803 kural tek tek bozulur; her biri yakalanmalı
```

Testler hiçbir şey silmez; bıraktıkları her şey tek klasörde toplanır
(`kalinti.py`): `%TEMP%\otopark-test-kalintilari`. Ara sıra elle silin:

```powershell
Remove-Item "$env:TEMP\otopark-test-kalintilari" -Recurse -Force
```

`test_mutasyon.py` her kuralı (iki kırpıntı, kenar payı, oylama, 60 sn,
ayrılış, plakasız duran araç, bozuk okuyucu, kutudan silme, kayıtta plaka yok,
hariç alan, telemetri, eski sunucu, çıkış şeridi…) köprü klasörünün GEÇİCİ bir
kopyasında bozar ve onu tutan testin düştüğünü doğrular; önce her testin
bozulmamış kodda geçtiğini sınar. Depoya dokunmaz, hiçbir şey silmez.

`test_plaka.py`'nin iki testi ve `test_arac.py`'nin bir testi gerçek
modelleri çalıştırır ve yalnızca onnxruntime kuruluysa koşar (paket venv'i);
kurulu değilse "atlandı" der —
sürüm öncesi hepsi paket venv'inde de koşulmalı. 1.2.6'nın `olay.py` ve
`test_olay.py` dosyaları 1.3.0 ile kaldırıldı (kamera olayları kullanılmıyor).

Her çalıştırma bütün geçici dosyalarını `%TEMP%` altında TEK klasörde toplar
(`otopark-test-kurulum-…` / `-kopru-…` / `-giden-…` / `-plaka-…`) ve sonunda
yolunu yazar. Klasör silinmez; elle temizlenir. Hiçbir test bir şey silmez.

`test_kopru.py` gerçek `main()` döngüsünü sahte bir kamera, sahte bir ağ ve
sahte bir plaka okuyucuyla çalıştırır — karar mantığı (okuma.py, plaka.Oylama,
giden.py) taklit edilmez. Sahte plaka aracın altında işaret renginde
çizgilerdir; sahte okuyucu işareti bulur (bulanık karede bulamaz, gerçekte de
bulanık plaka okunmaz) ve numarasına göre plakayı okur. 1.3.1'den beri sahte
bir araç bulucu da var: açık gri gövde kırpıntının ne kadarını kaplıyorsa o
kadar "araç" der; koyu şekil (yaya, gölge) ve boş şerit 0 — gerçek model
test karelerindeki gri dikdörtgeni araç sanmazdı. `requests` kurulu
olmasa da koşar.

Bir zamanlar araç düşüren gerçek hatalardan gelenler: `iki_arac`, `429`,
`yavas`, `park`, `kuyruk` (sabit 60 sn'lik beklemenin olduğu sürümde dördü
kalıyordu); `gec_kamera` (elektrikten sonra bilgisayar kameradan önce açılır;
köprü kamerayı bekler ve beklerken kalp atışı GÖNDERMEZ); `kopma`;
`kalp_bloklamaz` (kalp atışı yakalamayı dondurmamalı); `sifre_degisti`,
`sifre_acilista`, `kopma_geri_cekilme` (kameranın hesabını kilitlememek,
1.2.2); `takilma` (bekçi, 1.2.4); `tek_kapi`; `kanit_fotografi` (kutuyla her
gönderim ≤ 100 KB geçerli JPEG; kutusuz hiçbir senaryoda fotoğraf yok);
`gecen_arac`, `gecen_iki_arac`, `gecen_gurultu`, `dokulu_zemin` (bariyersiz
kapı, 1.2.5/1.2.6); `duran_arac_degismez` (duran araç bir kez, gidişi hiç).

1.3.0'ın kuralları: `plakasiz_duran` (plakası görülmeyen duran araç
personele), `yaya_gecer` (plakasız, durmayan hareket hiçbir şey göndermez),
`anlasmazlik` (iki kırpıntı ayrı plaka → personele, tahminle), `kesik_plaka`
(kutunun kenarında kesik plaka hiç okunmaz → personele), `eski_sunucu`
(`okunamadi`yı tanımayan sunucu → `[!]`), `okuyucu_yok` (modeller yoksa köprü
düşmez, araç personele), `ag_yok_bekler` ve `internet_kesintisi` (kesintide
araçlar kutuda bekler, aynı `islem_id` ile ve SIRAYLA gider), `cikis_belirsiz`
(çıkışta okunamayan araç gönderilmez), `haric_alan` (hariç alanda duran araç
hiçbir şey üretmez), `ayni_plaka_60sn`. `kuyruk` 1.3.0'da yeni bir hatayı
yakaladı: plakalı araç gidip şerit boşalınca bu "plakasız bir şey durdu"
sanılıp personele yazılıyordu — artık geçişin arka plan karesi de okunuyor.

**Kesik plaka yalnızca tahmindir (1.4.3, sahibin kararı 19.11).** Kenara, kırpma
alanının kenarına ya da kesilen köşeye değen plaka hâlâ ASLA emin okunmaz ve
oya girmez: plakanın bir kısmı grinin altındaysa yarısı geçerli bir plaka gibi
görünebilir (35DEA86). Ama okunur ve izde başka hiçbir okuma yoksa kartın
tahmini olur — personel fotoğrafla doğrular. Sahada 19.11 14:53: 35DEA869 gri
köşeye 1 px yakındı (okuyucu 0.997 / 0.998 okurdu), kart tahminsiz gitti.
Asıl çare alanı çizmek: kırpma alanının kenarı araçların geçtiği yoldan
uzakta olsun; park yerlerini dışarıda bırakmak için köşe ekleyin (en çok 8).

`test_okuma.py` kararları tek tek tutar: kesik plaka oy almaz (yalnızca son çare tahmin), kesilen köşedeki
kutu düşer, iki kırpıntı kuralı, oylama, ayrılış, 60 sn, bozuk okuyucu,
kayıtta plaka yok. `test_plaka.py` ön işlemi ve kutu eşlemeyi yukarı akıştan
(open-image-models 0.5.1, fast-plate-ocr 1.1.0) ölçülmüş değerlere göre, Türk plaka kuralının
sunucununkiyle (`vlm.ts`) aynı metin olduğunu, model özetlerini, onnxruntime
telemetrisinin kapalı açıldığını ve gerçek okuyucunun sabit bir girdide sabit
çıktı verdiğini sınar. `test_giden.py` kutunun atomik yazımını, sırayı,
yalnızca kesin cevapta silmeyi, geçici hatada beklemeyi, dolu kutuda alarmı
(ama yazmayı) ve bozuk dosyanın silinmeyip ayrılmasını tutar.

`test_kurulum.py`'deki 142 birim testi kurulum tarafını tutuyor — ayar yükleme,
kayıt dosyası, durum ekranı, görev komutu, kırpma sayfası (hariç alan dâhil),
`--plaka` kipi, paket ön/son kontrolleri ve lisanslar. Orası bozulursa köprü
hiç **başlamaz** ve bunu kimse fark etmez: bariyerde sessizce duran bir süreç,
arabası olmayan bir otoparka benziyor.

Beşi, kurulumu yazarken gerçekten yapılmış hataları tutuyor:

- **`gorev_komutu` `--kopru` taşımalı.** Paketlenmiş sürümde tek bir .exe var
  ve argümansız çalıştırıldığında sihirbazı açıyor. Bu bayrak düşerse Görev
  Zamanlayıcı her açılışta SYSTEM olarak görünmez bir kurulum sihirbazı
  başlatır — `input()` bekleyen, kimsenin göremediği, köprüyü hiç
  çalıştırmayan bir süreç.
- **`durum` başlar başlamaz ölen köprüyü sağlıklı göstermemeli.** Tek ölçüt
  tazelikken ölmek de dosyayı tazeliyordu.
- **Kayıt satırları iş parçacığı başına tamponlanmalı.** `print()` metni ve
  satır sonunu ayrı çağrılarla yazıyor; yakalama döngüsü ile gönderici aynı
  anda yazınca satırlar birbirine geçiyordu.
- **Eşleştirme şeridi TAHMİN ETMEMELİ.** Sunucudan anlaşılmaz bir şerit
  gelirse kurulum durur. `GIRIS`e düşmek, çıkış kamerasının giden araçlara
  bilet açmasıyla biter ve bunu kimse fark etmez.
- **`kamera-eslestir` adresi düz `replace` ile türetilmemeli.** Eski
  kurulumlarda webhook adresi gizli anahtarı yol parçası olarak taşıyabiliyor
  (`.../kamera-webhook/<gizli>/giris`) ve düz replace onu yeni adrese de
  taşırdı.

Testlerin hatayı gerçekten yakaladığı, her düzeltme tek tek geri alınıp
sınanarak doğrulandı (9/9).

## Görev tanımı neden XML

`schtasks /create /sc onstart ...` bayraklarıyla kurulan görev Windows'un
varsayılanlarını taşır ve ikisi köprüyü sessizce durdurur (bu makinede ölçüldü):

| Varsayılan | Sonucu |
|---|---|
| `ExecutionTimeLimit = PT72H` | üç gün sonra "çok uzun koştu" diye sonlandırılır |
| `StopIfGoingOnBatteries = true` | dizüstünde elektrik bir an kesilince durur |

İkisinde de görev bir sonraki açılışa kadar geri gelmez. Bayrakla
değiştirilemedikleri için sihirbaz görevi bir XML tanımından kurar
(`kurulum.gorev_xml`): süre sınırı yok, pilde de çalışır, **ölürse bir dakika
sonra yeniden başlar**, açılışta 30 sn gecikmeyle başlar, aynı şerit için ikinci
kopya başlamaz. Yeniden kurulumda eski süreç önce durdurulur; yoksa köprü eski
ayarla koşmaya devam ederdi.

### Kendini toparlama (1.2.4)

Üç parça birlikte çalışır; biri olmadan öbürleri yetmez:

- **Çökme beklemez.** Beklenmeyen bir hata `giris.py`'de yakalanır, kayda yazılır
  ve süreç 1 ile çıkar. Eskiden paketlenmiş exe burada "Kapatmak için Enter'a
  basın" deyip bekliyordu — SYSTEM görevinde basacak kimse yok, süreç
  "çalışıyor" kalıyor, `IgnoreNew` yeni kopyayı engelliyordu. Çift tıklanan
  pencere beklemeye devam eder.
- **Dakikada bir yeniden başlatma.** Açılış tetiği dakikada bir, süresiz tekrar
  eder (`Repetition PT1M`). Köprü koşarken `IgnoreNew` tekrarı yok sayar;
  ölmüşse en geç bir dakikada başlar. `RestartOnFailure` tek başına yetmez:
  Görev Zamanlayıcı çalışmaya başlayıp sonra hata koduyla çıkan programı çoğu
  zaman "başarısız" saymaz ve 999 deneme sınırı vardır. Yan etki: ayar hatasıyla
  çıkan köprü dakikada bir yeniden dener ve her seferinde kayda yazar (kayıt
  boyutla döner).
- **Bekçi.** Yakalama döngüsü her karede canlılık damgası basar; uzun meşru
  beklemeler (`uyu`: yeniden bağlanma, 10 dk'lık şifre beklemesi, açılışta kamera
  beklemesi) dilim dilim basar. Damga `BEKCI_SN` (900 sn) boyunca hiç
  yenilenmezse — FFmpeg'in kendi ~30 sn'lik zaman aşımını da aşan ölü bir okuma,
  kilitlenme — bekçi `köprü takıldı` yazar ve `os._exit(3)` ile çıkar; tekrar
  tetiği yenisini başlatır. Bekçinin KENDİSİ zamanında uyanmadıysa bilgisayar
  uyumuştur: o zaman öldürmez, süreyi sıfırlar (`bekci_karari`, uykudan dönen
  sağlam köprü öldürülmez).

Uykudan dönüş (prizdeyken uyku kapalı; pil ya da elle uyutma): süreç uykudan
sağ çıkar, ölü okuma en geç FFmpeg zaman aşımında biter, yeniden bağlanma devreye
girer, kalp atışı en geç beş dakika içinde gider. Wi‑Fi gidip gelirse köprü
hiç durmaz; kalp atışı beş dakikalık sırasında kendiliğinden döner.

Kurulumun son adımı "köprü başladı" satırıyla yetinmez: köprü durmamış, kamerayı
açmış ve sunucu tarafından reddedilmemiş olmalı — Durum ekranıyla aynı ölçütler.
Değilse sihirbaz **"KURULUM TAMAMLANMADI"** der ve sebebi yazar.

## Kırpma sayfası

Yerel sayfa boş bir porta bağlanır (sabit 8099 doluysa sihirbaz çöküyordu),
`Host` başlığı yerel değilse hiçbir şey sunmaz ve `/kaydet` sayfaya gömülü
rastgele bir belirteç ister — aynı tarayıcıda açık başka bir site kırpma kutusunu
değiştiremez. Kare gelene kadar "Kameradan görüntü bekleniyor…" yazar; akış
koparsa yeniden bağlanır.

Reddedilen bir `/kaydet` isteğinin gövdesi 403'ten ÖNCE okunup atılır (1.2.2,
en çok 4096 bayt / 2 sn): Windows, okunmamış veri bekleyen soketi kapatırken
bağlantıyı sıfırlıyor ve istemci 403'ü okuyamadan "bağlantı kesildi"
alıyordu. Gerçek kullanımda yalnızca reddedilen istekler o yoldan geçer; testte
`test_kirpma_sunucusu_bos_port_ve_belirtec` bu yüzden ara sıra düşüyordu.

**Hariç alan (1.3.0; 1.3.3'ten beri en çok 3).** Kutu çizildikten sonra
**Hariç alan çiz**'e basıp kutunun içinde dikdörtgen çizilir (park etmiş
araçların üstü); kırmızı taralı ve numaralı görünür, kutunun dışına taşan
kısmı kesilir — görülen = kaydedilen. Üçüncüden sonra düğme kapanır. Her
alanın listede kendi **Hariç alanı sil** düğmesi vardır; **Tüm kareyi kullan**
hariç alan göndermez. Biri kutunun dışında kalan ya da kutunun tamamını
BİRLİKTE kaplayan alanlarla Kaydet kapalıdır (üst üste binenler iki kez
sayılmaz — sayfa, sunucu ve köprü aynı birleşim hesabını yapar); sunucu tarafı
(`_kutu_coz`) aynısını 400 ile reddeder ve köprünün kuralıyla
(`kopru.haric_metni_coz`) birebir aynıdır — 3000 rastgele kutu/liste ile
sınandı, sayfa gerçek tarayıcıda denendi. Gövde geriye uyumlu: `null` |
`{x,y,w,h}` | `{x,y,w,h,"haric":{x,y,w,h}}` | `{x,y,w,h,"haric":[{x,y,w,h}, …]}`.
**Neden 1.3.3:** plakası okunabilen park etmiş bir araç kadrajdaysa, başka bir
araç geçerken onun plakası da okunup gönderiliyordu (en çok dakikada bir) —
tek kapıda park etmiş araca bilet açar ya da kapatırdı (`test_kopru
ikinci_haric_park_plakali`). Sihirbaz `KIRPMA_HARIC`'i HER ZAMAN yazar (yoksa
`""`): yeniden kurulumda eski hariç alan yeni kutuya geri dönmesin.

**Kırpma alanı ve kapı alanı (1.4.0).** Sayfa artık dikdörtgen değil
**köşe köşe tıklanan** alan çizer (en çok 8; ilk köşeye yeniden tıklamak
alanı kapatır; **Son köşeyi sil**, **Alanı sil**). İki mod: **Kırpma alanı**
(izlenecek yer; park etmiş araçları DIŞARIDA bırakın — dışı karartılır, köprü
orayı griye boyar) ve **Kapı alanı** (kapının önü, araçların girip çıktığı
yer; resmin kenarına kadar, en az bir araç boyu derin, araçların park
etmediği bir yer). Karenin kenarına %3'ten yakın kırpma köşesi kenara, kapı
köşesi kırpmanın çevreleyen dikdörtgenine yapışır: kenardan giren aracın
alttan kesik kutusu alanın içinde kalsın. Kapı alanı kırpmanın dışına
taşabilir ama onunla hiç kesişmiyorsa kaydedilmez. Kurallar sunucuda
(`_alan_coz` → `plaka.cokgen_coz`, köprüyle aynı) esastır; sayfanın
yapıştırması ve denetimi aynı hesabın görüntüsüdür. Gövde: `{"alan":
[[x,y],…]|null, "kapi": [[x,y],…]|null}`; eski `{x,y,w,h,haric}` gövdesi
hâlâ kabul edilir. Sihirbaz `KIRPMA_ALAN` ve `KAPI_ALANI`'nı HER ZAMAN yazar
(yoksa `""`), alan çizildiyse `KIRPMA` / `KIRPMA_HARIC`'i boşaltır; `TAKIP`'e
dokunmaz. Sayfa gerçek tarayıcıda sahadaki görüntüyle denendi (köşe tıklama,
yapışma, son köşeyi sil, kaydet → sunucu iki alanı da sakladı).

**Köşe düzeltme, saha önerisi, kayıtlı alanlar (1.4.3).** Çizdikten sonra
baştan çizmek gerekmez: köşeyi **sürükleyin** (taşınır, aynı %3 yapışmasıyla),
çizginin üstüne **tıklayın** (araya köşe eklenir, en çok 8), köşeye **sağ
tıklayın** (silinir; 3'ten az köşe kalırsa alan yeniden açılır). Öteki alanın
köşesine tıklamak o alana geçer. Köşeler numaralıdır. **Öneriyi yükle**,
`kirpma_sunucu.SAHA_ONERISI`'ni (karenin oranı olarak; her çözünürlüğe uyar)
çizer: 19.11 sahası, bugünkü zum. Mavi alan 14:53 plakasının kesildiği sol
üst köşeyi açar, sağı kamyonun altına kadar açık, sol altı Mercedes yerini
dışarıda bırakır; sarı kapı alanı alt kenarda drenaj kanalında biter (18.11
19:44 / 19:57 araçları kanalın sağında kayboldu — öneride kapının dışında
kalırlar, yön bilinir). 1.4.6'dan beri sarı 5 köşelidir: sol üst köşesi
aşağıda (≈%83), araya bir köşe — sol sıraya park eden aracın kutusu, önünden
araç geçince sarıya kayıp giriyor / çıkıyor görünüyordu (22–24.11); sokaktan
giriş yine sarıda başlar. 1.4.6'nın önerisi 26.11 zumundadır (1.0926×, 20:15 / 20:39 anlık görüntülerinden ölçüldü): iki alan aynı dönüşümle taşındı, kare kenarında kırpıldı; 22–24.11 kutuları da taşınıp sınandı (giriş 6/6 sarıda doğar, çıkış 66/73 sarıda biter, park aracı sarıda 0). 1.4.8'de zum geri alındı (02.12, açıklık ve güvenlik için: 09:46 / 09:48 görüntülerinden 0.9833×, ilk zuma göre ≈ 1.074×): içteki köşeler aynı dönüşümle taşındı, kare kenarındaki köşeler kenarda kaldı. Zum yeniden değişirse öneri yalnızca başlangıçtır. **Kayıtlı alanları yükle**, Yeniden kur'da bugünkü
`KIRPMA_ALAN` / `KAPI_ALANI`'yı çizer (yoksa düğme görünmez; bozuk metin ya da
karenin dışına taşan köşe yüklenmez). İkisi de çizili alanın üstüne yazmadan
önce sorar. Kaydetme değişmedi: Python (`_alan_coz`) yine esastır. Tarayıcıda
denendi (sürükle, araya ekle, sağ tıkla sil, 3'ün altına inince açılma, iki
yükleme düğmesi, kaydet → sunucu düzeltilmiş köşeyi sakladı).

**Park görünür (1.4.3, `PARK_GORUNUR`).** Park etmiş araçları mavinin
DIŞINDA bırakmak hâlâ doğrudur: dışarıdaki araç olay vermez, plakası okunmaz,
fotoğrafta gri kalır. Anahtar açıkken değişen tek şey: boşken mavinin dışından
geçen bir araç artık griye girince kaybolmaz ve plakası kenarda kesilmez —
modeller dışarıyı da görür, olay kapıdan / maviden giren izden çıkar. Kapalıyken
(varsayılan) her şey bugünkü gibidir.

Eşikler **seçilen kutunun içinde** ölçülür (hariç alan griye boyanmış olarak): köprü hareketi kırpılmış görüntüde
ölçtüğü için tüm kareden çıkarılan eşik başka bir sinyalden çıkarılmış olurdu.
Kutu kaydedildikten sonra altı saniye izlenir. O sürede gerçek bir hareket
görülmediyse (çoğu zaman böyledir) eşik UYDURULMAZ: varsayılanlar (2.0 / 6.0)
korunur ve yalnızca gürültü tabanı onları aşıyorsa yukarı çekilir.

Kamera aranırken önce tek bir bağlantı denemesi yapılır; ulaşılamayan adreste on
şablon tek tek beklenmez. Her şablon denemesi OpenCV'nin açma zaman aşımıyla
6 sn'de kesilir — FFmpeg'in `stimeout` seçeneği burada işe yaramıyordu ve
cevapsız bir adreste tarama beş dakika asılı kalıyordu (ölçüldü).

## Keep it alive

The expensive failure is silent: if this process dies at 03:00, entries simply
stop being recorded, and a camera that stopped reading looks exactly like a car
park with no cars. Two things guard against it:

1. **systemd restarts it.** Save as `/etc/systemd/system/kopru.service`:

   ```ini
   [Unit]
   Description=Otopark kamera koprusu
   After=network-online.target

   [Service]
   EnvironmentFile=/etc/kopru.env
   ExecStart=/usr/bin/python3 /opt/kopru/kopru.py
   Restart=always
   RestartSec=10

   [Install]
   WantedBy=multi-user.target
   ```

   ```bash
   sudo systemctl enable --now kopru
   ```

2. **There is now a local record.** Every send, every refusal and a
   "çalışıyor" line every five minutes go to
   `C:\ProgramData\Otopark\kayit\kopru-<şerit>.log`. Before this the installed
   bridge printed to a console nobody had, so the README's "watch the first
   day's logs" had no object.

3. **The server notices anyway.** The bridge pings every five minutes, and
   `run_kamera_kontrol` raises a Yönetici notification when the heartbeat goes
   stale — so a box that is off, unplugged or off the network surfaces as a
   push notification rather than as revenue that quietly stopped.

## Before you trust it

- **Keep THIS PC's clock right** (Windows: Settings → Time & language → *Set
  time automatically*). The bridge stamps the time the car was *seen* with the
  PC's clock — not the camera's — and the server bills from it. More than five
  minutes fast and every entry becomes a "future" exception instead of a
  ticket; slow, and every car is billed long. The installer checks it against
  the server (1.2.1) and the bridge logs `bilgisayarın saati sunucudan farklı`
  (at most hourly) when it drifts more than a minute.
- **Turn the camera on in the app**: Yönetim → Otopark ayarları → *Kamera girişi
  açık*. Until then the webhook refuses everything with 403.
- **Deploy `kamera-webhook` first.** 1.3.0 needs the webhook that knows
  `okunamadi` (an older one would drop every unsure car); the installer checks
  and stops otherwise. The server's plate-reading setting (`plaka_saglayici`)
  no longer matters for the camera — it only drives the phone's OCR.
- **Run `--plaka` on installation day,** with cars, in daylight **and** after
  dark: every car should show `EMİN` with its correct plate at least once.
- **Watch the first days.** `durum`'s `personele` and `plakasız hareket`
  counts, and every camera ticket's plate against the car. Camera reads have
  no operator to confirm them, so this is where a drift in accuracy shows up.
  A wrong sure read is the one failure the design aims at zero; report any.
- **Rollback** is the released 1.2.6 package: the webhook change is additive,
  so 1.2.6 works against the new server unchanged — but it reads in the cloud
  again, so leave the server's plate reading and API key in place until 1.3.0
  has proven itself.
