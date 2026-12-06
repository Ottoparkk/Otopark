# Rapor: the 21:00 day, money first, one kasa sayımı a day

Date: 05.12.2026. Mockups (owner-approved): https://claude.ai/artifact/1baLFixX5UdMHhXAywBopE
(rows A+, Personel, Personel count / correction, Yönetici Onaylar).

Marked **(owner)** = the owner said it. Marked **(my call)** = Claude's
proposal, not yet confirmed — correct any of them.

## Why

The Rapor tab is where the owner checks "how much did we take today". Today it
shows a calendar day (00:00–24:00), adds rejected payments into the total, and
the cash count belongs to shifts, not to the day. The car park's day really
turns over at 21:00, and the owner wants one cash count a day at 21:00, done by
Personel on their own device, sometimes alone (owner).

Success: open Rapor → the day's money and its split by ödeme yöntemi are there
at once, without picking anything; the 21:00 count is in the same box; Personel
can count alone and the Yönetici approves it.

## Goals

1. **21:00 day** (owner): "Bugün" = yesterday 21:00 → today 21:00, Istanbul.
   At 21:00 a new day starts at 0 ₺.
2. **Money first** (owner picked A, then A+): one big total, a bar split
   Nakit / Kart / Havale, then the three rows (amount, payment count, %),
   ranked by amount. "Geçen <gün> bu saatte X ₺ ▲/▼ %N" under the total
   (same weekday last week, same elapsed time; whole day for a closed day).
3. **Total = approved + waiting; rejected left out** (owner).
   "N ₺ onay bekliyor · K ödeme ›" counts only this 21:00 day's waiting
   payments (owner), Yönetici only.
4. **Date picker** (owner): ‹ › step a day; tapping "Bugün ▾" opens a month
   calendar sheet with "Bugüne dön". No "Dün kapandı" card (owner).
5. **One kasa sayımı a day, at 21:00, at the bottom of the money box**
   (owner): "Kasa sayımı, 21:00" + state. Yönetici sees Sayılan, Olması
   gereken, Fark (red if short) and who counted. "Kasayı say" button stays
   for the Yönetici (owner).
6. **Pen to correct a count afterwards** (owner), for Yönetici and Personel
   (owner).
7. **Personel's count and correction wait for the Yönetici's approval in
   Sorunlu olaylar › Onaylar**; Personel sees "Onay bekliyor" on both (owner).
8. **Personel gets a Rapor tab, same design** (owner), minus "onay bekliyor"
   and "Günün ayrıntıları", and only the last 7 days (owner: "1 week before";
   on 05.12 that is 29.11–05.12).
9. **Gişe card for Personel** from 20:45 until the day's count is saved:
   "Kasa sayımı zamanı" + "Kasayı say" (drawn, owner said the screen looks good).

## Non-goals

- Finans › Raporlar (week / month, `gun_toplamlari`, 00:00–24:00) is not
  changed. Its numbers will differ from Rapor's (different window).
  Its rejected-payments-in-total bug is a follow-up (my call).
- No change to how shifts hand over (PIN Devral, 084/085).
- No new design for "Günün ayrıntıları": it keeps today's GunRaporu content,
  only on the 21:00 window.

## Anti-goals

- Personel must never get "olması gereken" or the difference from the server
  — not in the count screen, not in any RPC answer (security lives in
  Postgres). Hiding it in the UI only would be a failure.
- A Personel count must never change money or close a shift by itself.
- No float money; no raw hex in components; no Personel access beyond 7 days
  enforced only on the client.

## Approaches considered (for the kasa count)

1. **Day count as its own record** (chosen, my call): a new table
   `kasa_sayimlari`, one live row per 21:00 day. It records what was counted
   and what the till should have held at that moment. It does not close a
   shift and does not move money. Fits a Personel counting alone (nobody takes
   the cash), and fits approvals.
2. Reuse `vardiya_kapat` (count = close the shift). Rejected: a Personel count
   alone would "close" a shift with the cash still in the till, and the next
   shift's opening cash would be wrong (085 assumes a counted close emptied
   the till). Also counts would stay per shift, not per day.
3. Reuse the old 035 "kapatma talebi" columns on `vardiyalar`. Rejected: per
   shift again, no correction history, and its UI was removed (30.11).

## Design

### The day

`gun` (date) D = the window **D−1 21:00 → D 21:00**, Istanbul (fixed UTC+3).
Today's D = Istanbul date of now if before 21:00, else tomorrow's date. One
shared client helper (Node check first) and one SQL helper
(`rapor_gun_araligi(date)` or inline) — both tested on 20:59 / 21:00 / 00:30.

### Server

Migration **123** (122 must be run first). Smoke PASS blocks written first.

**Table `kasa_sayimlari`** (my call on names):
- `id`, `gun date`, `sayilan_kurus int ≥ 0`, `beklenen_kurus int`,
  `fark_kurus int generated (sayilan − beklenen)`, `vardiya_id`,
  `sayan_id`, `sayim_at`, `notlar`,
  `durum` BEKLIYOR | ONAYLANDI | REDDEDILDI, `karar_by`, `karar_at`,
  `ret_sebep`.
- Unique: one row per `gun` with `durum <> 'REDDEDILDI'`.
- `beklenen_kurus` = the till at the moment of counting = open shift's
  `acilis_nakit_kurus` + its NAKIT `tahsilatlar` — the same formula as
  `vardiya_kapat` so the two never disagree. (Builder: check whether
  REDDEDILDI cash payments should be left out there too; if so, fix both.)
- Grants + `enable row level security` + policies in the same migration.
  Personel gets **no direct SELECT** (the row has `beklenen`/`fark`); only
  the RPCs below. Yönetici SELECT via policy or RPC only.

**Table `kasa_sayim_duzeltmeleri`** (correction requests and history):
`id`, `sayim_id`, `yeni_kurus`, `sebep` (required, my call), `isteyen_id`,
`istek_at`, `durum`, `karar_by`, `karar_at`, `ret_sebep`, `onceki_kurus`.
At most one BEKLIYOR per `sayim_id`; a new request replaces the waiting one
(my call).

**RPCs** (all `security definer`, re-check role, `revoke … from public, anon,
authenticated, service_role`, grant narrowly, `has_function_privilege` check
in the migration; PASS 41's anon / service_role surface list must stay
unchanged):
- `kasa_say(p_sayilan_kurus, p_not)` — the count is always for the
  **Istanbul calendar date of the moment of counting** (a count at 21:30 on
  05.12 is day 05.12, the day that just ended) (my call).
  - Personel: only between 20:30 and 23:59 Istanbul (my call); before 20:30
    the Rapor shows "Sayılmadı" without the button. Writes BEKLIYOR, audits,
    `notify_yonetici('KASA_SAYIM', …)` → `/sorunlu`.
    **Returns nothing about beklenen / fark.**
  - Yönetici does not call it: the Yönetici counts through `vardiya_kapat`
    (below).
- `vardiya_kapat` — **the Yönetici's "Kasayı say" stays the close: count +
  close the shift + say what stays in the till, and it also records the
  day's count** (owner 05.12). `create or replace` with the same signature,
  body copied from 085; in the Yönetici branch, when the close happens
  between 20:30 and 23:59 Istanbul, it also writes that date's
  `kasa_sayimlari` row as ONAYLANDI with its own `beklenen` / `sayilan`
  (my call: a close at another hour stays a plain close, as today, and the
  day stays "Sayılmadı"). If that date already has a row: a waiting Personel
  count is replaced (becomes REDDEDILDI with an automatic reason, Personel
  notified); an approved one is replaced by the newer count as an at-once
  correction, the old amount kept in history (my call). The Personel branch
  (035 kapatma talebi) is left as it is — no screen calls it.
- `kasa_sayim_duzelt(p_sayim_id, p_yeni_kurus, p_sebep)` — only the counted
  amount changes; `beklenen_kurus` stays the snapshot of the first count.
  Personel: any count inside the 7-day view (they share one till) → request
  (BEKLIYOR), Yönetici notified. Yönetici: applies at once. The old amount
  stays in history (audit + the correction row).
- `kasa_sayim_onayla(p_id)` / `kasa_sayim_reddet(p_id, p_sebep)` and the same
  pair for corrections — Yönetici only, Personel notified
  (`KASA_SAYIM_KARAR`). Reddet on a count → the day is "Sayılmadı" again and
  can be recounted only while that date's 20:30–23:59 window is still open
  (a later count would measure a different till); on a correction → the old
  amount stays (my call).
- `rapor_gunu(p_gun date)` — the Rapor screen's data, for both roles:
  totals by method (amount + payment count, REDDEDILDI left out), the
  comparison (same weekday last week; for today up to the same elapsed
  time), the kasa line, and for the **Yönetici only** `onay` (adet, tutar,
  this window) and the full count (beklenen, fark, who). For **Personel**:
  refuses `p_gun` older than today − 6; returns the count's amount, state
  and who counted, but no beklenen / fark / onay.
- `gun_raporu(p_gun)` (Günün ayrıntıları) moves to the 21:00 window and
  leaves REDDEDILDI out of `toplam` — `create or replace`, Yönetici only as
  now.
- `bildirim_tur`: add `KASA_SAYIM`, `KASA_SAYIM_KARAR` (035 pattern: add the
  enum value in its own statement, not used in the same transaction).

### Main app

- **Rapor** (`/vardiya`, today Yönetici-only): rebuilt as the A+ screen
  (`Aplus`, `Aplus-2105`, `Aplus-koyu`, `Aplus-tarih` boards). Opened for
  Personel too (route guard + nav: Personel nav becomes Gişe, Rapor, Abonman,
  Profil). Personel variant hides the onay row and Günün ayrıntıları and
  limits ‹ and the calendar to 7 days (server enforces it anyway).
- Method rows: Yönetici — open that method's payments for the day (builder:
  reuse an existing Finans list if one filters by method + time; else plain
  rows). Personel — not tappable (my call; avoids a new Personel list).
- **Kasa sayımı section** at the bottom of the money box:
  - Sayılmadı → "Kasayı say" (Yönetici always on today; Personel inside
    the 20:30–23:59 window, on the day being counted). Owner 06.12 (review
    N1): from 21:00 to 23:59 the Yönetici has it on Dün **and** on Bugün,
    but on Bugün only while Dün (the day the count lands on) has no live
    count, so a second close cannot overwrite it (review I4).
  - Counted, Yönetici: Fark (red when short), "Sayılan X, olması gereken Y",
    "<ad> saydı, HH:MM", pen.
  - Counted, Personel: the amount, "Onay bekliyor" chip while waiting,
    "<ad> saydı, HH:MM", pen. Correction waiting: old amount struck, new
    amount, "Düzeltme onay bekliyor".
- **Count screen** (Personel, new route, e.g. `/kasa-sayimi`): "Kasadaki
  nakit" + optional Not, "Sayımı kaydet"; footer "Yönetici onaylayınca
  kesinleşir."; saved screen with "Onay bekliyor". The Yönetici's
  "Kasayı say" keeps opening `/vardiya/kasa` (owner).
- **Correction screen**: "Kaydedilen", "Doğru tutar", "Sebep",
  "Düzeltmeyi gönder" (Personel) — Yönetici's applies at once.
- **Gişe card** (Personel): from 20:45 to 23:59 while the count for that
  calendar date does not exist (waiting or approved) — note that after 21:00
  the Rapor's "Bugün" is already the next day, the card is not.
- **Sorunlu olaylar › Onaylar**: third kind "Kasa sayımı" (cash icon,
  "N bekliyor"), cards in the `IstekKarti` pattern: day + "Kasa sayımı" /
  "Sayım düzeltmesi", time, İsteyen, Sayılan (or Kaydedilen → Yeni tutar),
  Olması gereken, Fark, reason, Onayla / Reddet (reason optional). Onaylanan /
  Reddedilen tabs via the existing audit-based `useKararlar`. The Onaylar
  chip count includes them. Notification links → `/sorunlu`.
- All numbers via `src/lib/money.ts`; colours from `index.css` tokens, light
  and dark; ≥ 44 px targets; no horizontal scroll at 360 px.

### Terminal (`terminal/src/`, Chrome 56)

It gets (one app, two builds): the Gişe card, the count screen and the
saved screen, copied from the main app. Check in the Chromium 56 bench.

Owner 06.12 ("If I mention the Personel in use then you know the feature
should be in the terminal"): the earlier call "no Rapor on the terminal" was
wrong. The terminal now has the Personel Rapor too — a Rapor tab (Gişe,
Rapor, Abonman, Profil), `#/rapor[/gün]`, the pager, the day track, the money
box, the 7-day calendar, the kasa sayımı row with its pen, and Sayımı düzelt
(`#/duzelt/<id>/<gün>`, `kasa_sayim_duzelt`). Same pure modules as the main
app (`gorunum.ts` with rol PERSONEL, `gun.ts`, `takvim.ts`); the amount field
uses the terminal's own parser (`tutarKurus`).

## Tests first (CLAUDE.md)

- Smoke (PASS 224+), before migration 123:
  21:00 window edges; REDDEDILDI out of the total; Personel `rapor_gunu`
  refuses day −7 and returns no beklenen/fark/onay keys; Personel cannot
  SELECT `kasa_sayimlari` or the correction table; Personel count is
  BEKLIYOR and outside 20:30–23:59 refused; a correction keeps the first
  `beklenen`; a Yönetici `vardiya_kapat` at 20:30–23:59 closes the shift
  **and** writes the day's ONAYLANDI count (replacing a waiting Personel
  count), while one at 15:00 writes no day count; one live count per day; Yönetici count applies at once; approve /
  reject / correction paths and notifications; PENDING user sees nothing;
  function surface + grants (PASS 41 list).
- Node checks: the 21:00 day helper; the 7-day limit helper; the "Geçen …
  bu saatte" comparison; Gişe card visibility (20:45 → counted).
- Browser: 360 / 375 / 430 px and dark mode for every new screen; terminal
  bench for the three terminal screens.

## Decided after the first draft

1. The Yönetici's "Kasayı say" keeps today's close (`/vardiya/kasa`,
   `vardiya_kapat`) and also records the day's count (owner 05.12, "Keep
   close, also count").

## Left to the builder

Column and RPC names, the exact SQL of the window helper, whether the count
screen is a sheet or a page, and the Onaylanan / Reddedilen card copy — all
following the mockups and existing patterns (`SorunluOlaylar.tsx`,
`vardiya_kapat`, 109's request columns).
