# 115–116: Abonman approval, Onay split, plate check, "3 gün" default

## Context

Owner, 03.12. Six requests:

1. **"3 gün" default.** Gişe › Çıkanlar opens on "3 gün", on the terminal and in the main app. In the main app's Yönetici chips, "3 gün" replaces "7 gün".
2. **New abonman needs approval.** A new abonman is approved before it counts. While it waits it is listed as "Onay bekliyor".
3. **Onay in two sections.** Finans › Onay splits into **Bilet** and **Abone**. Abone holds abonman payments and the new-abonman approvals.
4. **Plate in Düzenle.** An abonman's Düzenle can change the plate (Yönetici only).
5. **Plate check everywhere.** Every place a plate is typed gets the same check as Giriş, on both the terminal and the main app.
6. **Tickets switch to abonman.** When an abonman is approved, or its plate is changed, that plate's ticket switches to Abonman.

Owner's answers:
- Only the plate's **open ticket** (the car still inside) switches.
- A waiting abonman's car **pays normally** until approval.
- The plate is edited by the **Yönetici only**.
- "3 gün" is the default **on both apps**.

How it works today (from reading the code):
- `abonman_ekle` (062:100) inserts `durum='AKTIF'` at once, plus a BEKLIYOR `tahsilatlar` row. That row shows in Onay as "Abonman".
- `biletler.abonman_id` is set **only** in `bilet_ac` (030:364): exact plate, AKTIF, today's date. Nothing links a ticket later.
- Düzenle (`AbonmanDetay.tsx:460`) is a direct table update without the plate. The terminal has no Düzenle.
- Onay (`Onay.tsx`) is one list from `onay_listesi` (063), with Bekleyen / Onaylanan / Reddedilen tabs.
- Çıkanlar defaults to Bugün:
  - terminal: `Gise.tsx:41-51, 89`;
  - main app: `Gise.tsx` `useDonem('BUGUN', …)`, with Yönetici options `TUMU / BUGUN / HAFTA / OZEL`.
- Plate fields:
  - The main-app Giriş uses `PlakaInput`: it normalises as you type and shows the soft warning "Bu plaka alışılmadık görünüyor — yine de kaydedebilirsiniz." from `plakaOlagan`.
  - The Abonman, Misafir and Değiştir (`Cikis.tsx:1491`) forms use a plain Input, so they don't show that warning.
  - The terminal never shows the warning. Terminal Giriş shows only the formatted preview ("34 ABC 123").

## Server: migrations 115 (enum values) + 116 (logic). Smoke PASS 204+ written FIRST

**115 only adds enum values** (`abonman_durum` + `'BEKLIYOR'`, `bildirim_tur` + `'ABONMAN_KARAR'`). A new enum value can't be used in the same transaction, so 116 uses them. Before writing, check how 112 did this and follow that pattern.

**116 `abonman_onayi.sql`:**
- **Columns on `abonmanlar`:** `onaylayan uuid` (on delete set null), `onay_at`, `ret_sebep` (≤ 200).
- **`abonman_ekle`** (recreated from 062):
  - a Personel's new abonman is `BEKLIYOR`;
  - a Yönetici's is `AKTIF` at once (same pattern as 108–114; my call);
  - the notification `YENI_ABONMAN` links to `/finans/onay?bolum=abone`.
  - The first payment row is unchanged (it is BEKLIYOR in Onay as before).
- **`abonman_onayla(p_id)`** (Yönetici only; the row must be BEKLIYOR):
  - sets `AKTIF`, `onaylayan` and `onay_at`;
  - approves that abonman's BEKLIYOR payments in the same call (one decision; my call);
  - writes audit `abonman_onay` and `notify_kisi(olusturan, 'ABONMAN_KARAR')`.
- **`abonman_reddet(p_id, p_sebep)`:**
  - sets `IPTAL` with `ret_sebep`;
  - rejects its BEKLIYOR payments the way `tahsilat_reddet` does;
  - writes audit `abonman_ret` and the notification.
- **`abonman_plaka_degistir(p_id, p_plaka)`** (Yönetici only):
  - normalises the plate;
  - the exclusion clash gives "Bu plakanın bu dönemde başka bir abonmanı var.";
  - writes audit `{eski, yeni}`.
- **Linking tickets: one trigger, `abonman_bilet_bagla`**, AFTER INSERT / UPDATE OF `durum, plaka` on `abonmanlar`.
  - When the row becomes AKTIF (insert as AKTIF, or BEKLIYOR → AKTIF) or its plate changes while AKTIF, and today is inside the period: the new plate's **open** tickets with `abonman_id` null get `abonman_id`.
  - On a plate change, the old plate's open tickets linked to this abonman are unlinked (my call: the wrong plate was never the subscriber).
  - Skipped: an open ticket with a collected Peşin, so money is never silently turned free (my call).
  - Audit `bilet_abonmana_baglandi`.
  - Check that `biletler_immutable_guard` allows `abonman_id` on ACIK tickets; if not, use a narrow `app.*` flag as 054/066 do.
  - Renewal (DOLDU → AKTIF) is left out on purpose.
- **What stays as it is:**
  - `bilet_ac` and `abonman_gecerli_mi` already need `AKTIF`, so a waiting abonman gets no benefit with no change.
  - The nightly DOLDU job touches only AKTIF rows.
  - `abonman_tahsil` refuses a BEKLIYOR row ("Abonman onay bekliyor.").
- **Grants:** revoke all from everyone, grant to `authenticated`, assert with `has_function_privilege`. Update PASS 41's list if it changes.
- **Smoke tests:**
  - **PASS 204:**
    - Personel adds → BEKLIYOR, with the payment BEKLIYOR, audit and notification;
    - entry for that plate gets no abonman and pays the tariff;
    - `abonman_gecerli_mi` is false;
    - collect / renew is refused.
  - **PASS 205:**
    - approve → AKTIF, payments ONAYLANDI;
    - the plate's open ticket is linked and `bilet_ucreti` is 0;
    - a closed ticket and a Peşin ticket are not linked;
    - Personel cannot approve.
  - **PASS 206:**
    - reject → IPTAL with its reason, payment REDDEDILDI;
    - a Yönetici's add is AKTIF and links at once.
  - **PASS 207:**
    - plate change: Yönetici only;
    - old ticket unlinked, new one linked;
    - clash message;
    - grants;
    - a PENDING user can do nothing.
  - **PASS 80e** is updated: a Personel's add is now BEKLIYOR. Only that assertion changes.

## Main app

- **Gişe "3 gün".** `src/features/gise/Gise.tsx`: Yönetici `['TUMU','BUGUN','UC_GUN','OZEL']`, default `'UC_GUN'` for both roles. Make sure an old stored `HAFTA` in sessionStorage falls back to the default. Check `useDonem` in `src/features/yonetim/components.tsx:119`.
- **Abonman list and detail:**
  - `AbonmanListe.tsx` and `liste.ts`: the **Aktif** tab also lists BEKLIYOR rows, with a warn chip "Onay bekliyor". The server filter becomes `in (AKTIF, BEKLIYOR)`.
  - `AbonmanDetay.tsx`: the chip "Onay bekliyor"; Tahsilat al is hidden while waiting.
  - Check first in `tests/abonmanListe.check.mjs`.
  - The add confirmation for Personel says "Yönetici onayına gider."
- **Düzenle:**
  - add a **Plaka** field (`PlakaInput`);
  - a changed plate goes through `abonman_plaka_degistir`, the other fields through today's update;
  - confirm dialog "Plaka X → Y".
- **Onay (`src/features/finans/Onay.tsx`):**
  - A section switch on top, **Bilet** | **Abone**, kept in `useEkranDurumu('onay.bolum')`. `?bolum=abone` opens Abone.
  - **Bilet:** rows with `tur` ≠ ABONMAN, the same as today.
  - **Abone:**
    - on Bekleyen, a "Yeni abone" group: cards with plate, name, price, payment day, first payment, who added it, and Onayla / Reddet (with an optional Sebep);
    - then the ABONMAN payment rows, with today's tick / approve / reject;
    - on Onaylanan / Reddedilen: decided new abones from `audit_log` (`abonman_onay` / `_ret`), plus the payment rows.
  - Counts on the two section buttons.
  - Hooks go in `src/features/finans/api.ts`: `useBekleyenAbonmanlar`, `useAbonmanOnayla`, `useAbonmanReddet`.
  - A split helper `onayBolumu(satir)` with its check first.
  - The Finans "Onay" card caption also counts new abones (`onayAltYazisi`, checked in `kararlar.check.mjs`).
- **Notifications:** `ABONMAN_KARAR` added to `types.ts`, `Ayarlar.tsx`, `Bildirimler.tsx` (main app + terminal), and the `bildirimLinki` route.

## Plate check everywhere (my reading of "like in the giriş section")

The same soft check as Giriş, everywhere a plate is typed:
- normalise as you type;
- a big plate field;
- the formatted preview;
- the warning "Bu plaka alışılmadık görünüyor — yine de kaydedebilirsiniz.";
- still never blocking an odd but valid plate, because the DB floor rules.

**Shared helper:** `plakaUyarisi(p)` in `src/lib/plaka.ts`, with its check first in a new `tests/plaka.check.mjs`. `PlakaInput` uses it.

**Main app:** `PlakaInput` replaces the plain plate Inputs in:
- `AbonmanListe.tsx` (new form);
- `AbonmanDetay.tsx` (Düzenle);
- `MisafirListe.tsx`;
- `Cikis.tsx:1491` (Değiştir).

**Terminal:**
- a new `PlakaAlani` in `terminal/src/parcalar.tsx`: preview plus warning, the same words;
- used in Giriş, Abonman (new), Bilet Değiştir, Kayıp and Istisnalar;
- checked in the Chromium 56 bench.

## Terminal (same change; it copies the main app)

- **Çıkanlar:** `terminal/src/ekranlar/Gise.tsx` sets `durum.donem` to `'UC_GUN'`.
- **Abonman list:** `Abonman.tsx` shows BEKLIYOR under Aktif with the chip "Onay bekliyor", and Tahsilat al is hidden.
- **Add:** after adding, the message says "Yönetici onayına gönderildi." (`abonmanIslem.ts`; check first in `tests/terminal*.check.mjs`).
- There is no Düzenle on the terminal (Personel never edits), so nothing changes there.

## Verification

- **Checks and build:**
  - every `node tests/*.check.mjs`: new assertions seen failing first;
  - `npm run typecheck` and `npm run build`.
- **Browser harness:** a copy of `harness-114` with fake RPCs, at 360 / 375 / 430 px and in dark mode:
  - Çıkanlar on 3 gün (both roles), no "7 gün";
  - a Personel adds an abonman → "Onay bekliyor" in the list;
  - Onay › Abone: approve and reject a new abone;
  - Bilet / Abone counts;
  - Düzenle plate change;
  - the warning on each plate field.
- **Chromium 56 bench:**
  - a copy of `tezgah-114.mjs`;
  - its terminal built with `VITE_SUPABASE_URL=http://127.0.0.1:5199`;
  - Çıkanlar opens on 3 gün;
  - abonman add → Onay bekliyor;
  - plate warnings.
- **Owner:** runs 111–114 (if not yet), then 115 and 116, each followed by the whole smoke test, which must end with `ALL TESTS PASSED (rolled back)`. Then the push. No commit unless the owner says.
- After approval, this plan is also saved as `docs/superpowers/specs/2026-12-03-abonman-onayi-design.md`.
