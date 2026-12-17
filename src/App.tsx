import { Suspense, lazy } from 'react'
import { Navigate, Outlet, Route, Routes, useParams } from 'react-router'
import { AppShell } from './app/AppShell'
import {
  HomeRedirect,
  RedirectIfActive,
  RedirectIfAuthed,
  RequireActive,
  RequireAuth,
  RequireRole,
} from './app/guards'
import { Spinner } from './components/ui/Spinner'
import { UpdatePrompt } from './components/ui/UpdatePrompt'
import { BildirimGecisi } from './lib/bildirimGit'

/**
 * Auth screens load eagerly — they are the first paint for a signed-out user
 * and a chunk fetch there is a blank screen at the worst moment. Everything
 * else is route-split.
 */
import SignIn from './features/auth/SignIn'
import SignUp from './features/auth/SignUp'
import ResetPassword from './features/auth/ResetPassword'
import PendingApproval from './features/auth/PendingApproval'
import AccountDisabled from './features/auth/AccountDisabled'

const Gise = lazy(() => import('./features/gise/Gise'))
const BiletDetay = lazy(() => import('./features/gise/BiletDetay'))
const Bildirimler = lazy(() => import('./features/settings/Bildirimler'))
const Ayarlar = lazy(() => import('./features/settings/Ayarlar'))

const Panel = lazy(() => import('./features/yonetim/Panel'))
const Tarifeler = lazy(() => import('./features/finans/Tarifeler'))
const Personel = lazy(() => import('./features/yonetim/Personel'))
const PersonelDetay = lazy(() => import('./features/yonetim/PersonelDetay'))
const OtoparkAyarlari = lazy(() => import('./features/yonetim/OtoparkAyarlari'))
const Kameralar = lazy(() => import('./features/yonetim/Kameralar'))
const Terminaller = lazy(() => import('./features/yonetim/Terminaller'))

const Finans = lazy(() => import('./features/finans/Finans'))
const Raporlar = lazy(() => import('./features/finans/Raporlar'))
const Kasa = lazy(() => import('./features/finans/Kasa'))
const Onay = lazy(() => import('./features/finans/Onay'))
const SorunluOlaylar = lazy(() => import('./features/sorunlu/SorunluOlaylar'))
const Biletler = lazy(() => import('./features/finans/Biletler'))
// Vardiyalar.tsx (the calendar-day list) stays on disk, unrouted since the
// 21:00 Rapor (Task 5) — a candidate for the owner to delete.
const Rapor = lazy(() => import('./features/rapor/Rapor'))
const SayimDuzelt = lazy(() => import('./features/rapor/SayimDuzelt'))
const VardiyaRaporu = lazy(() => import('./features/finans/VardiyaRaporu'))
const GunRaporu = lazy(() => import('./features/finans/GunRaporu'))
const AbonmanListe = lazy(() => import('./features/abonman/AbonmanListe'))
const AbonmanDetay = lazy(() => import('./features/abonman/AbonmanDetay'))
const MisafirListe = lazy(() => import('./features/misafir/MisafirListe'))
const Hesaplar = lazy(() => import('./features/hesap/Hesaplar'))
const HesapDetay = lazy(() => import('./features/hesap/HesapDetay'))
const Istisnalar = lazy(() => import('./features/istisna/Istisnalar'))
const Cop = lazy(() => import('./features/cop/Cop'))

function Yukleniyor() {
  return (
    <div className="flex min-h-[60dvh] items-center justify-center">
      <Spinner label="Yükleniyor" />
    </div>
  )
}

/** Signed in and active. Everything inside gets the shell. */
function Korumali({ children }: { children: React.ReactNode }) {
  return (
    <RequireAuth>
      <RequireActive>{children}</RequireActive>
    </RequireAuth>
  )
}

/**
 * A PATHLESS layout route that only guards — it must render <Outlet/>, not
 * another <AppShell/>. Nesting the shell inside itself would draw two navs
 * and two safe-area paddings on every Yönetim screen.
 */
/** `/yonetim/abonman/:id` → `/abonman/:id` (a plain <Navigate> cannot carry the id). */
function EskiAbonmanLinki() {
  const { id } = useParams()
  return <Navigate to={id ? `/abonman/${id}` : '/abonman'} replace />
}

function YoneticiRotalari() {
  return (
    <RequireRole roles={['YONETICI']}>
      <Outlet />
    </RequireRole>
  )
}

export default function App() {
  return (
    <>
      <UpdatePrompt />
      <BildirimGecisi />
      <Suspense fallback={<Yukleniyor />}>
        <Routes>
          {/* ------------------------------------------------------ auth */}
          <Route
            path="/giris"
            element={
              <RedirectIfAuthed>
                <SignIn />
              </RedirectIfAuthed>
            }
          />
          <Route
            path="/kayit"
            element={
              <RedirectIfAuthed>
                <SignUp />
              </RedirectIfAuthed>
            }
          />
          <Route path="/sifre-sifirla" element={<ResetPassword />} />

          {/* Gates for accounts that exist but cannot use the app yet.
              RedirectIfActive is what lets go again: these screens are reached
              by a redirect, so without it an account that turns out to be fine
              has no way back out. */}
          <Route
            path="/onay-bekliyor"
            element={
              <RequireAuth>
                <RedirectIfActive>
                  <PendingApproval />
                </RedirectIfActive>
              </RequireAuth>
            }
          />
          <Route
            path="/hesap-kapali"
            element={
              <RequireAuth>
                <RedirectIfActive>
                  <AccountDisabled />
                </RedirectIfActive>
              </RequireAuth>
            }
          />

          <Route path="/" element={<HomeRedirect />} />

          {/* --------------------------------------------------- the app */}
          <Route
            element={
              <Korumali>
                <AppShell />
              </Korumali>
            }
          >
            <Route path="/gise" element={<Gise />} />
            <Route path="/gise/giris" element={<Gise />} />
            <Route path="/gise/cikis" element={<Gise />} />
            <Route path="/gise/bilet/:id" element={<BiletDetay />} />
            {/* Park yerleri is gone (owner 10.12). Old bookmarks land on Gişe;
                OUTSIDE the Yönetici block so a Personel's old link does not
                hit the guard and bounce home. */}
            <Route path="/yonetim/yerler" element={<Navigate to="/gise" replace />} />
            <Route path="/bildirimler" element={<Bildirimler />} />
            <Route path="/ayarlar" element={<Ayarlar />} />
            <Route path="/istisnalar" element={<Istisnalar />} />
            {/* 062 (owner, 2026-11-15): every staff role follows and collects
                abonmans — Personel from their bottom tab, the Yönetici from
                the Yönetim menu. Düzenle / İptal / Sil stay Yönetici-only;
                RLS and the RPCs are what refuse a Personel. */}
            <Route path="/abonman" element={<AbonmanListe />} />
            <Route path="/abonman/:id" element={<AbonmanDetay />} />
            {/* The old address. Notifications already sent, and the nightly
                "Abonman bitiyor" job, still link here — outside the Yönetici
                block so a Personel following one lands on the page too. */}
            <Route path="/yonetim/abonman" element={<Navigate to="/abonman" replace />} />
            <Route path="/yonetim/abonman/:id" element={<EskiAbonmanLinki />} />
            {/* Rapor (owner 05.12): the 21:00 day, for both roles. Personel
                see only today and the 6 days before, and never onay /
                beklenen / fark — rapor_gunu enforces both. The count, the
                day's details and shift reports below stay Yönetici-only. */}
            <Route path="/vardiya" element={<Rapor />} />
            {/* Owner 16.12: Kasayı say is a pop-up on Rapor (both roles), so
                the old count screen only opens it there. The correction keeps
                its own screen. */}
            <Route path="/kasa-sayimi" element={<Navigate to="/vardiya?say=1" replace />} />
            <Route path="/kasa-sayimi/duzelt/:id" element={<SayimDuzelt />} />

            {/* Yönetici only. The guard mirrors RLS for UX; RLS and the RPCs
                are what actually refuse a Personel who types the URL. */}
            <Route element={<YoneticiRotalari />}>
              {/* 085/086: Personel no longer open or close shifts; the
                  Yönetici's "Kasayı say" is the close (and, 123, the day's
                  count). /vardiya itself is above, open to both roles. */}
              {/* Owner 16.12: no Kasa / Vardiya screen any more; the shift is
                  plumbing. Old links open the Kasayı say pop-up on Rapor.
                  Its two settings moved to Otopark ayarları. */}
              <Route path="/vardiya/kasa" element={<Navigate to="/vardiya?say=1" replace />} />
              <Route path="/vardiya/gun/:gun" element={<GunRaporu />} />
              <Route path="/vardiya/:id" element={<VardiyaRaporu />} />
              <Route path="/yonetim" element={<Panel />} />
              <Route path="/yonetim/personel" element={<Personel />} />
              {/* Pay is the most private thing stored about a person; the
                  guard here mirrors what every RPC behind it re-checks. */}
              <Route path="/yonetim/personel/:id" element={<PersonelDetay />} />
              {/* Yönetici-only: the bin exposes every deleted record,
                  money ones included. RLS on `cop` says the same. */}
              <Route path="/yonetim/cop" element={<Cop />} />
              <Route path="/yonetim/ayarlar" element={<OtoparkAyarlari />} />
              <Route path="/yonetim/kameralar" element={<Kameralar />} />
              <Route path="/yonetim/terminaller" element={<Terminaller />} />
              {/* 097: guest plates — RLS on `misafirler` is Yönetici-only too. */}
              <Route path="/yonetim/misafir" element={<MisafirListe />} />

              {/* Finans is its own section, but the same guard: every
                  table behind it is Yönetici-only in RLS. */}
              <Route path="/finans" element={<Finans />} />
              <Route path="/finans/raporlar" element={<Raporlar />} />
              <Route path="/finans/kasa" element={<Kasa />} />
              {/* Deciding what counts as revenue is the owner's call, not a
                  shared finance duty — and the RPCs behind it say the same. */}
              <Route path="/finans/onay" element={<Onay />} />
              {/* 108 (owner 02.12): requests waiting for the Yönetici —
                  Bilet iptali, Otopark ücreti. The RPCs re-check the role. */}
              <Route path="/sorunlu" element={<SorunluOlaylar />} />
              <Route path="/finans/biletler" element={<Biletler />} />
              <Route path="/finans/vardiyalar" element={<Navigate to="/vardiya" replace />} />
              <Route path="/finans/tarifeler" element={<Tarifeler />} />
              {/* Money moved out of /yonetim. Notification rows written before
                  the move still carry the old links and cannot be rewritten, so
                  these keep those taps landing on the right screen instead of
                  falling through to the catch-all and bouncing home. */}
              <Route path="/yonetim/raporlar" element={<Navigate to="/finans/raporlar" replace />} />
              <Route path="/yonetim/kasa" element={<Navigate to="/finans/kasa" replace />} />
              <Route path="/yonetim/biletler" element={<Navigate to="/finans/biletler" replace />} />
              <Route path="/yonetim/vardiyalar" element={<Navigate to="/vardiya" replace />} />

              <Route path="/yonetim/hesaplar" element={<Hesaplar />} />
              <Route path="/yonetim/hesaplar/:id" element={<HesapDetay />} />
            </Route>
          </Route>

          <Route path="*" element={<HomeRedirect />} />
        </Routes>
      </Suspense>
    </>
  )
}
