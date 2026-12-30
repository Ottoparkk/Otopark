# CLAUDE.md

Guidance for Claude Code (and for people) working on this repository.

**Otopark** — a mobile-first PWA for one paid car park: entry and exit, fee
calculation, collection, subscriptions, shift cash counts, and
an optional camera that reads plates. Turkish product UI; two roles only,
**Yönetici** and **Personel**. Read [README.md](README.md) for the product and
[SETUP.md](SETUP.md) for installing it from zero (Supabase → migrations →
smoke test → GitHub Pages → first Yönetici → optional camera).

## Stack

Vite + React 19 + TypeScript + Tailwind v4 + react-router 8 (`react-router`,
no `-dom`) + TanStack Query v5 + supabase-js. Supabase (Postgres, Auth,
Storage, Edge Functions, pg_cron, pg_net), EU region. GitHub Pages under
`/Otopark/` — the repo must be named `Otopark` (the path is in
`vite.config.ts`, `index.html`, `public/push-sw.js`, `SignIn.tsx`). The camera
bridge is Python, in `tools/kamera-koprusu/`.

## Rules

**Tests first, then the change.**
- Database change: add the new `PASS N` block to
  `supabase/tests/rls_smoke_test.sql` *before* writing the migration, then
  write the migration that makes it pass.
- Client logic (money, selectors, parsers, dates): write a Node check under
  `tests/*.check.mjs` that imports the real file, watch it fail for the right
  reason, then implement. There is no unit-test runner — the checks are plain
  `node tests/x.check.mjs`. A module a check imports must use only
  `import type` from other files (Node cannot resolve the app's extensionless
  imports); pass helpers in as arguments instead (see `src/features/gise/degistir.ts`).
- Bug fix: first a test that reproduces it.
- Pure layout work cannot be tested up front: say so, then verify in a browser
  at 360 / 375 / 430 px and in dark mode.

**Security lives in Postgres, never only in the UI.**
- Personel must not reach what they should not see: RLS policies, `SECURITY
  DEFINER` RPCs that re-check the role, and grants. Hiding a button is never the
  boundary.
- Personel read closed tickets only from their own open shift or with an
  exit in the last 3 Istanbul days (067, `biletler_select`); acting on a
  closed ticket (collect, free exit, "Araç çıkmadı") stays own shift only.
- Çözülmemiş kayıtlar (141, owner 31.12): Personel see all three tabs,
  Bekleyen / Çözülmüş / Kapatılan, with who closed a card and why, in both
  apps; deleting a card stays the Yönetici's. PASS 94, 261.
- New signups are `PENDING` with `rol = NULL` and see zero rows — keep that
  case tested.
- Header add buttons (owner 17.12): "Ekle +", the word first
  (`EkleDugmesi`; terminal `.ust-ekle`) on Abonman, Sabit Fiyatlı ve
  Misafirler and Personel (`tests/ekleDugmesi.check.mjs`).
- Personel yetkileri (132, owner 17.12): a Yönetici renames only themself
  and Personel, never another Yönetici (`personel_ad_degistir`); a name +
  PIN worker (`app_metadata.pin_personel`, `pin_personeli`) can never be
  made Yönetici (`set_role`, `approve_signup`). PASS 247. The screen
  (owner "A's list with B's menu"): rows grouped Yönetici / Personel /
  Silinen with initials, no buttons on rows; a tap opens one bottom menu
  whose actions come from `personelEylem.ts` (`tests/personelEylem.check.mjs`);
  `personel_listesi.pin_personeli` hides Rol değiştir.
- Fiş QR (125, owner 10.12): every Giriş fişi print gets a fresh code
  (`giris_fisi_qr`, table `bilet_qr`, one row per ticket, so a reprint
  kills the old code); the QR is plain text `OT1:` + 32 hex, never a URL,
  so another phone's scanner shows only that text. `bilet_qr_ac` returns
  the ticket id only if the caller may see the ticket (067's rule), else
  the same null for every miss, and audits each scan (tablo `bilet_qr`, not
  `biletler`, so Hareketler never sees it). `bilet_qr` is closed to every
  role; only the two RPCs touch it (PASS 235–237). The exit fiş has no QR.
- New function: `revoke all ... from public` **and** `from anon,
  authenticated, service_role`, then grant narrowly, then assert with
  `has_function_privilege` in the migration's own `do $$` block. PASS 41
  compares the whole `anon` / `service_role` function surface with a list.
- New table: write its `grant` lines, `enable row level security` and its
  policies in the same migration. Since 2026-10-30 Supabase gives new tables no
  automatic access, so a table without grants is invisible to the app
  ("permission denied"). An Edge Function that touches a table directly needs
  its own `service_role` grant (see `047`, checked by PASS 69).
- OWASP Top 10 (2025). Never put a secret in a `VITE_*` variable or in git:
  API keys live in Supabase Edge Function secrets.

**Money.**
- Server: integer kuruş or `numeric`; client: integer kuruş, one shared
  formatter (`src/lib/money.ts`). Never float arithmetic.
- The server prices every fee (`ucret_hesapla`); the client only displays it.
- Approved / closed records are immutable (`biletler_immutable_guard`);
  corrections are counter-entries or cancellations, never edits.
  Two narrow exceptions (owner), both "Araç çıkmadı": `bilet_kamera_geri_ac`
  (054) reopens a ticket the **camera** closed while nothing was collected;
  `bilet_cikis_geri_al` (060) reopens any other closed ticket — own shift for
  Personel, reason required, Yönetici notified, and any payment reversed by a
  counter-entry, never edited. No other reopen path.
  One narrow fee exception (owner, 066): `bilet_ucretsiz_cikis` on a closed,
  unpaid ticket (camera or "Çıkış Ver") sets only the fee to 0 with a reason
  and note (`app.bilet_ucretsiz` in the guard) — never the payment, never
  the exit.
- The camera closes a ticket only unpaid (054); collecting is always a
  person (`bilet_tahsil`). Whether a collection waits in Onay is 127's
  switch (below); off by default, so it goes straight into Kasa.
- Tahsilat onayı (127, owner 10.12): `otopark_ayarlari.onay_acik`, default
  **off**, a switch in Otopark ayarları (Yönetici). Off: `tahsilat_durum_ata`
  writes every tahsilat ONAYLANDI and `abonman_ekle` makes a Personel's
  abonman AKTIF; Finans › Onay is hidden (`/finans/onay` redirects) and every
  "Yönetici onayına gider" / Onay bekleyen line is hidden (`useOnayAcik`,
  terminal `onayAcik`). Turning it off approves everything waiting
  (`onay_bekleyenleri_onayla`, audited). On brings 017/115 back unchanged.
  Not this switch: Sorunlu olaylar › Onaylar (iptal, Misafir, kasa sayımı)
  and account approval.
- Finans (owner 10.12): the Net header is a plain card (owner 11.12 "C3"):
  Net, then Gelir / Gider in one row, each on a grey box
  (owner 17.12; gider red), then Nakit / Kredi Kartı /
  Havale as three columns; no % chip, no sparkline. No Kasa or Bilet card; under the chips (Tümü,
  Bugün, 7 gün, calendar — no 30 gün, shared with Kasa as one remembered
  period) the Kasa ledger's last 5 rows (`kasaDefteri.ts`,
  `KasaDefterListesi`) and Tümünü gör → Kasa; then only Tarifeler. Raporlar,
  Günlük rapor and `/finans/biletler` have no way in from Finans (routes kept).
  Ledger rows (Kasa and Finans, owner 10.12 "A2"): one header per day with
  its net; plate (or description) as title, person / category below, the
  amount with the method under it in its colour (`text-nakit/kart/havale`);
  an expense is ink, not red. A row opens a detail sheet; Sil (hand-made
  entries only) lives there. A ticket row's sheet (owner 17.12, design "A")
  starts with Giriş / Çıkış photos side by side with their times (tap =
  full screen; a missing one says "Fotoğraf yok", none = no photo row),
  then the amount with its method and İçeride (`FotoCifti`, the ledger
  query embeds the ticket's times and photo paths). Kasa's Düzenli is a tab (Tüm işlemler / Düzenli).
  The smoke test turns it on at the start; PASS 239–241 test it.
- Otopark ücreti switch (108, owner 02.12): on Normal and Sabit ücretli
  open tickets only, and off only while an oto yıkama is on (then only the
  wash is paid; Büyük araç goes with it). Off applies at once for everyone
  (119). The rules live in one trigger, `biletler_otopark_guard`; the
  price in `bilet_ucreti`. Bilet iptali requests moved from Finans › Onay
  to **Sorunlu olaylar** (`/sorunlu`, the Gişe button left of Giriş;
  dark-filled with a warning icon and the bell's red count, owner 17.12
  "C", so it never reads as a ticket card).
- "Sabit fiyatlı veya misafir" (109, owner 02.12): on a plain open ticket
  (no Abonman, Misafir, Peşin or indirim), Tahsilat sets a fixed price or 0
  with a reason (`bilet_misafir_iste`). Yönetici: applies at once and adds
  the plate to Misafirler. Personel: a request (`misafir_talebi_*`) the
  Yönetici approves in Sorunlu olaylar; the full fee stands until then.
  The terminal always sends a request.
- Sorunlu olaylar has two parts (owner 05.12, 119): **Onaylar** (Bilet
  iptali, Misafir & Sabit fiyat — still approved) and **Hareketler**. Four
  changes apply at once for everyone, Personel included (no approval):
  - 108 Otopark ücreti off (`bilet_otopark`);
  - 111 Anlaşmalı fiyat (`bilet_anlasma`);
  - 112 Değiştir's fee (`bilet_ucret_iste`): the price (`ucret_elle_kurus`)
    is the whole fee and locks the switches until removed
    (`bilet_ucret_kaldir`). A Personel's `p_ucret_override_kurus` at exit
    is refused;
  - 114 Çıkışı düzelt (`bilet_cikis_duzelt`), with a fee and an exit time.

  Their approve / reject / withdraw RPCs are open to nobody; the request
  columns and `cikis_duzeltme_talepleri` stay as history. Hareketler
  (`hareketler_listesi`, Yönetici, 7 days, everyone's changes) lists each
  change from its audit row's `detay.once`; **İptal et**
  (`hareket_geri_al`) puts the ticket back, after up to three warnings
  (fiş printed, money collected, Emin misiniz). Only the newest change on
  a ticket can be undone, never on an İPTAL ticket. On a closed ticket the
  fee is recomputed and `tahsil_kurus` stays, so a shortfall is **debt**
  (owner; only such a ticket may be part-paid — `fark_borcu`, set by a
  trigger under `app.hareket_geri`, 121 — and Ödeme topla collects only
  the rest, 120) and an excess is refunded by counter-entry; the maker is
  notified (`HAREKET_GERI`). Removals (deal, elle fee, Otopark back on) are
  not changes. A Yönetici sees what was changed by its own
  name, never "Değişim" (140, owner 31.12): **Anlaşmalı**, **Peşin** (a Peşin
  fiş is stored as a deal), **Sadece yıkama** (Otopark off), **Ücret değişti**
  (by hand), **Ücretsiz çıkış** (only if there was a fee); two changes, two
  badges. One rule, `rozetler` / `degisimler` in `src/lib/bilet.ts`, for Gişe
  cards, Rapor's Çıkan araçlar and the box under the price on Tahsilat and
  Bilet detay (`DegisimKutusu`); `acik_bilet_ara` returns the fields it needs
  (PASS 260, `tests/degisim.check.mjs`), and its `degisim` column is no longer
  read. The terminal shows neither badges nor box, since it does not know
  the role. List cards have no İçeride chip.
- Abonman approval (115, owner 03.12; only while 127's switch is on): a Personel's new abonman is
  `BEKLIYOR` (listed under Aktif as "Onay bekliyor", no benefit, no
  Tahsilat) until the Yönetici approves it in Finans › Onay › Abone
  (`abonman_onayla` / `abonman_reddet`); a Yönetici's is AKTIF at once.
  Approval or a plate change (`abonman_plaka_degistir`, Yönetici only)
  moves the plate's open ticket to Abonman (trigger `abonman_bilet_bagla`;
  never a Peşin, discounted or collected ticket). Gişe Çıkanlar opens on
  "3 gün" in both apps. Every typed plate uses `PlakaInput` (main app) or
  `PlakaNotu` (terminal): soft warning only.
- Expired abonman (139, owner 30.12): never switched to "Doldu". Past its
  end date it stays AKTIF, one per plate, and enters and leaves free (wash
  still charged) until it pays or the Yönetici cancels it; the screens only
  warn. Every payment is one month from the **old** end date, so two months
  late takes two (`abonman_tahsil`, client `yenilemeDonemi`); 136's
  `abonman_tam_ay` column stays but nothing reads it. DOLDU cannot be written
  (trigger `abonman_doldu_yok`), and the list has only Aktif / İptal.
  One rule for both apps, `src/features/abonman/doldu.ts`: one amber chip
  with a warning icon, "Abonman doldu", instead of the green Abonman (the car
  box and "Ücretsiz" stay green; Çıkanlar compares with the exit's own day),
  an amber line on Bilet that opens the abonman, amber text on Tahsilat and
  Giriş (PASS 80g, 251, 259, `tests/abonmanDoldu.check.mjs`).
- Abonman tahsilatı's "Dönemi uzat" is a switch with the new dates under it
  (owner 27.12, both apps), on by default (`tests/abonmanAnahtar.check.mjs`).
- An abonman ticket pays only its car wash (`bilet_ucreti`, 078; 112 lost
  it, 116 put it back — PASS 102c, 208).
- Tahsilat al (122, owner 05.12): on every open ticket except Abonman and
  Misafir (`onTahsilOlur`; also not twice, nor with a pending iptal /
  misafir request), the customer pays the **final fee** now — a Giriş fişi
  range (`on_tahsil_fiyatlari`: tariff + wash + Büyük araç, whatever deal
  or price the ticket had) or a typed price — and the car stays inside
  (`bilet_on_tahsil`). It is 112's `ucret_elle_kurus` (sebep "Tahsilat
  alındı") + a peşin row waiting in Onay + `biletler.on_tahsil`; a Peşin
  already paid and points used are deducted, only the rest is collected
  and the price must be above them (`onTahsilOnceden`); the exit collects
  nothing more. No fiş; no change badge; Hizmetler and Kaldır are hidden
  (`hizmetDegisir`, `elleUcret`); changes after exit go through Çıkışı
  düzelt. Rejecting it in Onay puts back the fee the ticket had before
  (audit `once_elle`) (PASS 218–223).
- No park yerleri (owner 29.11 terminal, 10.12 main app): no screen shows,
  picks or sets a bay (Gişe, Giriş, Bilet, Abonman "Ayrılmış yer", Otopark
  ayarları Engelli / Rezerve). Kapasite stays: Doluluk needs it. The tables
  and RPCs stay (the server still fills `park_yeri_id` on camera and
  card entries, `bos_park_yeri`), and so do `src/features/yerler/` and
  `src/lib/yerkodu.ts`, unused; removing them all is a later migration
  (owner 11.12);
  guard `tests/parkYeriYok.check.mjs`.
- Büyük oto yıkama (113, owner 03.12): its own tarife price
  (`buyuk_yikama_kurus`), a second switch (one on turns the other off), the
  price copied into `yikama_kurus` (`yikama_buyuk` marks it); the fiş still
  prints "Oto yıkama".
- Misafirler (097) holds two kinds (owner 02.12), told apart by the price
  alone, with no column of their own (`misafirTuru` in
  `src/features/misafir/liste.ts`):
  - 0 = **Misafir**: no price, pays nothing, yellow;
  - > 0 = **Sabit ücretli**: red.

  The form keeps this true: a Misafir always saves 0, and a Sabit ücretli
  refuses 0. "Misafir ticket" below means either kind
  (`misafir_kurus` not null).
- Gişe's top card (134, owner 17.12, "K1" after many tries: clean, small, no
  money, no type split, no average stay): İçeride with % dolu, n / kapasite,
  a thin separator, giriş and çıkış with a green / yellow arrow, then the
  21:00 line (`gunUclari`: after 21:00 it reads Bugün 21:00 – Yarın 21:00).
  The same for both roles and both apps (`DolulukKarti`); the Yönetici's
  chips scope only Çıkanlar. `gunluk_ozet.giris` / `cikis` count the 21:00
  day by the Günlük rapor's rule (PASS 248, `tests/dolulukKarti.check.mjs`).
- Gişe lists (owner 02.12), İçeride and Çıkanlar:
  - normal and Sabit ücretli first, then Misafir, then Abonman, each group
    newest first;
  - İçeride is sorted on the client (`grupluSirala`);
  - Çıkanlar is paged, so it is ordered by the server's computed field
    `liste_sirasi` (107).

  An Abonman or Misafir exit that owes nothing has no payment chip.
  Müşteri türü filter (owner 11.12, both apps; owner 17.12 design "A"):
  ends the İçeride / Çıkanlar row as plain text after a thin line, never a
  chip (`MusteriMenusu`; terminal `.musteri-metin`), always naming the
  choice with the short name (`kisa`: Tümü, Abone, Misafir, Sabit,
  Müşteri; the menu says Sabit ücretli), the type's colour under a choice.
  At 360 px it fits with ~4 px to spare at 16 px text: keep names short.
  One rule, `src/features/gise/musteriTuru.ts`: İçeride filters on the
  client, the paged Çıkanlar in the query (`musteriSorgusu` /
  `musteriParametreleri`, `tests/musteriTuru.check.mjs`).
  Rapor's "Çıkan araçlar" (Günün ayrıntıları and Vardiya raporu, owner
  10.12) is the same list: Gişe's `CikanKart`, ordered by `cikanSirala`;
  `gun_raporu` / `vardiya_raporu` return Gişe's row (`biletler.*` +
  `tahsilat`) since 126 (PASS 238).
- "Büyük araç" (owner 02.12, 107) is the word the user sees: screens, fiş and
  server messages. Code and DB keep `ticari` (`ticari_kurus`,
  `bilet_ticari`, …).
- No süre aşımı (110, owner 02.12): the fee is always the full tariff for
  the time stayed (`bilet_ucreti`), with no first-tier cap and no decision.
  `bilet_asim_bekliyor` always returns false; `bilet_asim_karar` and
  `bilet_asim_onizle` are open to nobody. The `asim_karar*` columns and the
  `SURE_ASIMI` notification type stay only as history.
- Single gate, 090 (owner 28.11): an exit **guess** closes nothing
  (`kamera_tahmin_cikis` returns null). 137 (owner 27.12, replaces 104's
  "only Abonman or Misafir"): for **every** ticket, a sure entry (GIRDI) with an old open
  ticket closes it unpaid at its last inside sighting, else at its own entry
  time with the **smallest tariff** as the debt (owner 27.12; the first minute
  after the free time, note "en düşük tarife"; Abonman, Misafir and a fixed
  price keep their own), notes it, notifies the Yönetici and opens a new ticket. 102 (owner
  01.12): if exactly one open camera card lies between (plate or guess equal
  or one character off, not GIRDI/ICERIDE, not another open ticket's plate),
  it closes at that card's time with the card's photo and the card is
  resolved. A plateless
  entry card linked to a later sure plate (bridge `giris_islem_id`, else the
  single exact-guess card in 10 h, else 077 E2's 15-min card inside) opens
  the ticket from the card's time; a car seen inside with no ticket gets one,
  marked "girişi görülmedi". No new `ICERIDE_BILETSIZ` cards.
- Fewer camera cards (137, owner 27.12, "near zero"): a sure entry opens its
  ticket even if another open plate is one letter away (unless that one just
  entered); a sure exit closes the only look-alike when the letters are easily
  confused (`plaka_harf_karisir`: O/D/0, H/M/N, V/Y, …). A known direction
  counts inside the 3 / 5 minute ignore windows once 60 s have passed. "Seen
  inside" first and the entry seconds later: the entry corrects the ticket
  (`GIRIS_DUZELTILDI`). A `GIRISTE_ACIK_BILET` card is left only when the old
  ticket cannot be closed (PASS 252–255).
- Second reader (138, owner 27.12: "only haiku 5.5", only what the bridge
  cannot read): `otopark_ayarlari.kamera_ikinci_okuma` KAPALI (default) /
  DENEME (writes only, `istisnalar.ikinci_okuma`; also reads the last 14 days'
  cards) / ACIK. Cron `otopark-ikinci-okuma` calls the Edge Function `kart-oku`
  only while an OKUNAMADI single-gate card waits (90 s – 10 min old), with
  043's URL and secret. One request on `KART_MODELI`, never Sonnet or another
  fallback; 60 reads in 24 h. SQL alone decides (`ikinci_okuma_yaz`): it acts
  through `kamera_tek_kapi` when the read equals the bridge's guess, equals an
  open ticket on an exit, or is ≥ 0.95; a person / crate closes the card; no
  direction, or 3+ other such cards within 3 minutes, stays a suggestion.
  ACIK only after DENEME shows zero wrong plates (PASS 256–258,
  `tests/kartOku.check.mjs`).
- Camera plate correction (118, owner 04.12, 55TA530): bridge 1.4.9 sends
  `duzelt_islem_id` when the same track reads a one-character-different plate
  better than its one-view entry; `kamera_tek_kapi` (now a wrapper around
  099's `kamera_tek_kapi_099`) corrects the plate only on an open, camera-
  opened, unpaid ticket nobody touched (`kamera_plaka_duzelt`), notifies the
  Yönetici, and answers YOKSAY / PLAKA_DUZELTILDI (PASS 210).
- Rapor's day (124, owner 05.12): `gun` D = D−1 21:00 → D 21:00 Istanbul;
  at 21:00 a new day starts at 0 ₺. One rule, client `src/features/rapor/gun.ts`
  (the terminal imports the same file, since 17.12) and server
  `rapor_gunu_an`. Rapor (`/vardiya`, both roles, `rapor_gunu`) shows the
  total (approved + waiting, REDDEDILDI left out) and the split by ödeme
  yöntemi; `gun_raporu` (Günün ayrıntıları) is on the same window. Finans ›
  Raporlar stays on 00:00–24:00 and is not this.
- Personel's Rapor (owner 05.12): the last 7 days only (`rapor_gunu` refuses
  older), no "onay bekliyor", no Günün ayrıntıları, and never the till's
  "olması gereken" or the difference — not in any RPC answer.
  The terminal has the same Rapor (owner 06.12): a Personel feature always
  goes into `terminal/src/` too.
- Kasa sayımı (123, owner 05.12): one live count a day (`kasa_sayimlari`),
  "Kasa sayımı, 21:00". It records, never moves money or closes a shift.
  - Personel counts (`kasa_say`) only from the set start to 23:59 Istanbul,
    for that calendar date. The start is a setting (135, owner 27.12):
    `otopark_ayarlari.sayim_baslangic`, default 20:30, 21:00 at the latest,
    Otopark ayarları › Kasa; the client reads it with `useSayimBaslangici`
    and passes it to `sayimGunu` / `giseKartiGorunur` (missing = 20:30). The
    Gişe card "Kasa sayımı zamanı" shows from 15 minutes after the start
    until it is saved (main app and terminal). Counted before 21:00, the
    Rapor row and Sayımı düzelt say the real time ("Kasa sayımı, 19:42",
    `sayimSaati`), else 21:00. The count waits (BEKLIYOR) for the
    Yönetici in Sorunlu olaylar › Onaylar › Kasa sayımı.
  - The Yönetici's Kasayı say stays `vardiya_kapat` (close + count); between
    the set start and 23:59 it also writes the day's count, approved. The shift is
    plumbing only (owner 16.12): no Kasa / Vardiya screen, no "Kasada
    bırakılan" (the next shift opens with Açılış nakdi); Açılış nakdi
    lives in Otopark ayarları › Kasa. Kasa kapanma süresi left the screen
    (owner 17.12: an uncounted shift carries its cash on, so it changed
    nothing); the column and 025's job stay.
  - The pen corrects a count afterwards (`kasa_sayim_duzelt`): only the
    counted amount changes; Personel's waits for approval, the Yönetici's
    applies at once; the old amount stays in history. Reddet on a count
    makes the day "Sayılmadı" again (recount only inside that date's window).
  - The terminal's amount field (`tutarKurus`, `sayimIslem.ts`) reads "7.350"
    as 7.350 ₺ (a dot before exactly three digits groups thousands); the main
    app's `parseTLToKurus` refuses it. Known difference, left as is.
  - Kasayı say is a pop-up (owner 16.12, "A"), never a screen: a sheet over
    that day's Rapor (`KasaSayimPenceresi`, both roles; terminal the same,
    Personel only). Saved: it closes, Rapor shows the count day and outlines
    its "Kasa sayımı, 21:00" row for 3 s. Gişe's card, `/kasa-sayimi`,
    `/vardiya/kasa` and the terminal's `#/kasaSayimi` all open it
    (`/vardiya?say=1`). The Yönetici sees "Olması gereken nakit" and a live
    eksik / fazla under the field (`farkCumlesi`); Personel never does
    (`tests/kasaSayimPenceresi.check.mjs`).
  - Tahsilat kartı (130, owner 16.12, design "A"): at the top of the pop-up,
    the day's tahsilat (`rapor_gunu`: total, Nakit / Kart / Havale), shaped
    like Finans's Net card. With a gider that day the Yönetici sees Net big,
    Tahsilat / Gider under it; `rapor_gunu.gider` (Kasa ledger GIDER rows dated that day) goes to
    the Yönetici only (`tahsilatKarti.ts`, PASS 245). Personel now sees the
    day's nakit while counting, never "olması gereken" or the difference.
- Günlük rapor (128, owner 12.12): one push a day to every Yönetici
  (`GUNLUK_RAPOR`, link `/vardiya?gun=D`, Ayarlar switch). Layout (129,
  owner 12.12 after seeing it on the phone): title `Günlük rapor · Perşembe`
  (iPhone always adds "from Otopark" under it), then one line each with an
  icon: `💰 Ciro …`, `🧮 Kasa 17 ₺ eksik/fazla (sayılan …)` / `✅ Kasa tuttu
  (…)` / `❓ Kasa sayılmadı`, `💵 Nakit · Kart · Havale` (0 left out), a
  `──────────` divider, `🚗 N giriş · N çıkış · N içeride`, `⚠️ N ücretsiz ·
  N ödemesiz · N iptal` (0 left out). No comparison with another day
  (owner). Text is built in SQL (`gunluk_rapor_bicim`, PASS 242). Sent every
  day at 21:00 (131, owner 17.12), with "Kasa sayılmadı" if nobody has
  counted yet; once a day, so a later count or correction does not resend
  (`otopark-gunluk-rapor`, `0 18,21 * * *` UTC; the 00:00 run and the count
  trigger only send if 21:00 was missed, PASS 246). Not `notify_yonetici` (it skips
  the caller, so a Yönetici counting would not get it). `send-push` sends
  TTL 6 h, Urgency high, a Topic per type and a Declarative Web Push copy
  (`_shared/push.ts`, `tests/push.check.mjs`) for iPhones.
  A tap while the app is open (owner 18.12) never calls `navigate()` on the
  window: `push-sw.js` posts `OTOPARK_GIT` and the app's router goes there
  (`src/lib/bildirimGit.ts`; terminal windows are skipped).

**Migrations.**
- Numbered, run by hand in the Supabase SQL editor, in order. There is no
  migration-history table, so never edit a migration that has been run — fix
  forward with a new number.
- File format: a three-line banner (`-- ====`, `-- NNN  Title`, `-- ====`),
  then `begin;` … `commit;`. Explanations go inside, next to the code.
- **Migration before frontend deploy**: PostgREST rejects a whole query that
  names a column that does not exist yet, which blanks a screen.
- After each migration, run the whole smoke test: it must end with
  `ALL TESTS PASSED (rolled back)`. It runs against the live database inside
  one transaction and rolls back, so tests must not assume the car park is
  empty or that a test user still has the role its name suggests — read state
  at the moment you check it.
- The SQL editor refuses a query over about 1 MB ("Query is too large").
  972 KB ran, 1.07 MB did not. So the smoke test gets one `--` title line
  per PASS and no other comments; the explanation goes in the migration.
  Keep the file under 950 KB.

**UI.**
- Follow *Refactoring UI*. Every colour is a token from `src/styles/index.css`
  (light and dark); no raw hex in components.
- Tailwind scans the whole project for class names. `reports/` is left out
  (`@source not` in `index.css`, `tests/tailwindKaynak.check.mjs`): its camera
  clips end in `.ts`, and reading 19 GB of them made a build take 7 minutes.
- Mobile first; tap targets ≥ 44 px; no horizontal scroll at 360 px.
- Times are shown and entered in Istanbul time (fixed UTC+3), whatever the
  device's zone.
- **One app, two builds (owner 28.11).** The P2 terminal (`terminal/`) is the
  main app made to run on Chrome 56, not a second design. Its screens copy the
  main app's design and placement: same order, cards, chips, buttons and
  words, with only what Chrome 56 cannot do left out. So a main-app change
  that touches a screen the terminal also has (Gişe, Tahsilat, Bilet,
  Çözülmemiş kayıtlar, Abonman, Kayıp bilet, fiş, Profil, Rapor, Kasa
  sayımı, Sayımı düzelt) is made in
  `terminal/src/` in the same change, then checked in the Chromium 56 bench
  (`tools/cihaz-testi/`). Never invent a terminal-only layout.
  One owner-made exception (03.12): the terminal's "Sabit fiyatlı veya
  misafir" button is Misafir yellow (`dugme-sari`); the main app's stays
  grey. Leave both as they are.
  Second owner exception (09.12): **Okut**, terminal only. The Gişe
  button left of "+ Giriş" opens the camera; `plaka-oku` reads the plate
  (speed = the model in Ayarlar). An open ticket with exactly that plate
  opens its Tahsilat; anything else (one character off included) opens a
  MOBIL ticket at once, at the server's time, then its Giriş fişi. A weak
  read asks for the plate (`terminal/src/okutIslem.ts`,
  `tests/terminalOkut.check.mjs`). The terminal fiş keeps Yazdır in a
  bottom bar (then Tekrar yazdır + Gişe'ye dön).
  Third (owner 10.12, terminal first): **Fiş okut**, the QR button inside
  Gişe's search box. The camera reads the fiş QR (qr-scanner / jsQR,
  no BarcodeDetector on Chrome 56) and opens the ticket at once; a foreign
  QR says "Bu kod otopark fişi değil.", no camera falls back to Fotoğraf
  çek, and Plakayı yaz goes back to Gişe (`terminal/src/qrIslem.ts`,
  `tests/terminalQr.check.mjs`). Both apps print the QR.
  Owner 27.12: Fiş okut must never land on the photo app by surprise.
  `kameraAc` (`terminal/src/kameraIslem.ts`) opens the stream itself, asks
  again for ~4 s while the camera is busy, and names the reason; Fotoğraf çek
  shows only after a real failure, under "Kamerayı yeniden aç"
  (`tests/terminalKamera.check.mjs`).
  Terminal size budget (`tests/terminalDerleme.check.mjs`): only the two
  start files in `index.html` count (≤ 100 KB gzip); each lazy chunk
  ≤ 20 KB and all lazy chunks together ≤ 35 KB. New heavy code goes behind
  `import()` (the QR reader, the QR drawer), never into the start files.
  Speed layer (owner 18.12, "speed is the main goal"): Rapor, Fiş okut
  (31.12), Sayımı düzelt and the Kasa sayımı sheet load on open (`tembel.tsx`); `useYukle` takes a
  memory key (`onbellek.ts`: lists and summaries draw their last answer at
  once and refresh behind it, forgotten when the signed-in person changes;
  never a fee to collect); Bilet asks everything in one round trip
  (`biletYukle.ts`) and a Gişe card press starts that read (`biletVeri.ts`,
  first load only) (`tests/terminalOnbellek.check.mjs`). Feel: `:active`
  press on buttons / cards / tabs, a new page's content fades in 160 ms
  (never on return or tab switch, `kaydirma.ts` `geri`), sheets rise,
  `Iskelet` blocks instead of "Yükleniyor…", a spinner in busy buttons.
  Opacity / transform only; a transform on a screen wrapper would carry its
  fixed buttons, so screens only fade.
  Same day (owner picks): the bottom tabs carry the main app's icons on a
  tinted pill; Çözülmemiş kayıtlar is the main app's card (camera tile,
  orange while open, no count badge); while Gişe loads it shows no
  "Vardiya", no "olay yok" and no "İçeride 0"; Rapor's ‹ › are chevrons.
- Tahsilat's button bar (owner 26.12, design "A", both apps): the main
  button, then one row of up to three separate boxes, icon above the word:
  Tahsilat al, Sadece çıkış, Ücretsiz (`altEylemler` → `EylemSirasi`). The
  bar is white like the tabs, not page grey (`AltBar uclu`, `FloatingBar
  yuzey`), and the terminal's spacer follows its height so İptal İste is never
  under it (`tests/tahsilatCubugu.check.mjs`).
- Tahsilat's Giriş fişi yazdır (owner 31.12, "C, white", both apps): the
  tear-off end of the price panel, white, a dashed line and two notches
  between them, the last print ("23:33 · 2 kez") at the right, no line under
  it (`FisKoparma`; terminal `.fis-koparma`; one rule for the print text,
  `src/features/fis/sonBasim.ts`, `tests/fisKoparma.check.mjs`). It shows
  only where the old button did: never after Tahsilat al, nor on a card's exit.
- Bildirimler (owner 15.12, design "A, three tabs"): no Doluluk chip in
  Gişe's header. A bell with the unread count sits top right on the main
  screens only, the bottom tabs (owner 17.12, `src/app/anaEkranlar.ts`,
  `tests/anaEkran.check.mjs`), never on a page opened from one
  (`ScreenHeader` follows the route; hidden on desktop, where the top bar
  has one). Rapor is a main screen but has no bell (owner 17.12).
  Terminal: a bell left of Devral on Gişe only (`UstZil`).
  The screen has three tabs, Kamera / Personel / Diğer (separate buttons,
  never a merged bar), each with filters. Tümü groups the list under the
  filter names (owner "B", `tumuGruplari`; Kamera: Ödeme bekliyor,
  Çözülmemiş, Arıza, Giriş / çıkış), with "Dün 20:07" on
  older cards; a single filter shows day headers.
  One rule, `src/features/settings/bolumler.ts`: every type in exactly one
  filter (except KAMERA_GUNLUK: the camera's daily summary was dropped in
  133, owner 17.12, since Günlük rapor covers it; old rows show nowhere), `kartMetni` puts the plate first and formats amounts. Each tab
  is its own query (`tur=in.(…)`), so camera traffic never pushes Personel
  rows out of the 100 limit. Counts and dots come from the unread rows read
  as the screen opens, before it marks everything read
  (`tests/bildirimBolum.check.mjs`). The terminal screen is a lazy chunk
  (`bildirimTembel.tsx`) for the size budget.
  Profil's switches (owner 17.12, design "A", no list / phone split): the
  same three sections as cards (Kamera blue, Personel amber, Diğer green),
  each with its own switch, "Tüm bildirimler" above (one merged card was
  tried and undone); no "Bildirimler" card (Anlık bildirim, Gelen
  bildirimler) on Profil any more (owner 17.12); this phone's push is a
  status row with one button, not a switch (design "A": Açık + Kapat, or
  yellow Kapalı + Aç) above "Tüm bildirimler"; a row is only its name
  and switch, no description or count under it (owner 17.12: "too much
  text"); rows that wait for someone come first; the Doluluk limit is a
  "%90 ›" chip on its row.
  `ARAC_GIRISI` (135, owner 27.12): every ticket the camera opens also goes
  to each active Personel ("Araç girdi"); the Yönetici keeps KAMERA_HAREKET.
  A switch off means the row is never written. One list,
  `src/features/settings/bildirimAyar.ts` (no SURE_ASIMI; Personel also
  gets Bilet iptali / Misafir kararı and Değişiklik geri alındı);
  `tests/bildirimAyar.check.mjs`.

**Working style.**
- Keep it simple (SOLID / DRY / KISS / YAGNI). Small, reviewable changes.
- Don't delete files or data to "clean up" — say what could go and why, and let
  a person decide.
- Never `npm audit fix --force`: it downgrades `vite-plugin-pwa` to a version
  that does not support Vite 8.
- vite stays on 8.2.x (8.2.6 since 17.12, the dev-server RCE fix
  GHSA-p4f5-76q4-ffq7). 8.4.x's preload helper uses `new Set()`, so
  plugin-legacy adds the Set-method polyfills and the terminal's start files
  go over 100 KB (103,007 B). Run `tests/terminalDerleme.check.mjs` after
  any vite update.
- Chat in English is fine; everything the user sees in the product is Turkish.

## Commands

```bash
npm install
npm run dev          # local, needs .env.local (copy .env.example)
npm run typecheck
npm run build        # typecheck + production build
node tests/degistir.check.mjs   # each tests/*.check.mjs the same way
```

Camera bridge tests: see `tools/kamera-koprusu/README.md`.
