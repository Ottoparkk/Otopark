import { useMemo, useState, type ComponentType } from 'react'
import { useNavigate } from 'react-router'
import { Button, EmptyState, Input, LoadError, ScreenHeader, Select } from '../../components/ui/primitives'
import { FormModal } from '../../components/ui/FormModal'
import { AltSayfa } from '../../components/ui/AltSayfa'
import { basHarf, eylemler, gruplar, type Eylem } from './personelEylem'
import {
  usePersonelOlustur,
  usePersonelVardiyaSaati,
  usePinAyarla,
  useVardiyaSaatleri,
} from '../terminal/api'
import { SAAT_SECENEKLERI } from '../vardiya/vardiyaAyar'
import { pinGecerli } from '../terminal/terminal'
import { digitsOnly } from '../../lib/money'
import { Spinner } from '../../components/ui/Spinner'
import { ConfirmDialog } from '../../components/ui/ConfirmDialog'
import { RolBilgisi } from './RolBilgisi'
import {
  useApproveSignup,
  usePersonelAdDegistir,
  usePersonelListesi,
  useSetRole,
  useSetStatus,
  type PersonelSatiri,
} from './api'
import { useAuth } from '../../app/providers/AuthProvider'
import { formatGoreceli } from '../../lib/dates'
import { rpcErrorText } from '../../lib/errors'
import {
  IconArti,
  IconCop,
  IconIleri,
  IconKalem,
  IconKasa,
  IconKisi,
  IconTekrar,
  IconTerminal,
  IconVardiya,
} from '../../components/ui/icons'
import type { Rol } from '../../lib/types'

export default function Personel() {
  const navigate = useNavigate()
  const { profile: ben, refreshProfile } = useAuth()
  const { data: liste = [], isPending, error, refetch } = usePersonelListesi()

  const onayla = useApproveSignup()
  const rolDegistir = useSetRole()
  const durumDegistir = useSetStatus()

  const [onaylanan, setOnaylanan] = useState<PersonelSatiri | null>(null)
  const [secilenRol, setSecilenRol] = useState<Rol>('PERSONEL')
  const [rolHedef, setRolHedef] = useState<PersonelSatiri | null>(null)
  const [durumHedef, setDurumHedef] = useState<PersonelSatiri | null>(null)
  const [hata, setHata] = useState<string | null>(null)
  const [rolBilgisi, setRolBilgisi] = useState(false)
  const [secili, setSecili] = useState<PersonelSatiri | null>(null)

  // ---- 084: name + PIN workers for the shared terminal ------------------
  const olustur = usePersonelOlustur()
  const pinAyarla = usePinAyarla()
  const [ekleAcik, setEkleAcik] = useState(false)
  const [ekleAd, setEkleAd] = useState('')
  const [eklePin, setEklePin] = useState('')
  const [pinHedef, setPinHedef] = useState<PersonelSatiri | null>(null)
  const [yeniPin, setYeniPin] = useState('')
  const [formHata, setFormHata] = useState<string | null>(null)

  // ---- 092: the Yönetici corrects a name (a name + PIN worker can't) ---
  const adDegistir = usePersonelAdDegistir()
  const [adHedef, setAdHedef] = useState<PersonelSatiri | null>(null)
  const [yeniAd, setYeniAd] = useState('')
  const yeniAdTemiz = yeniAd.trim().replace(/\s+/g, ' ')

  // ---- 085: each worker's shift hours (drive the hand-over reminder) ----
  const { data: saatListesi = [] } = useVardiyaSaatleri()
  const saatKaydet = usePersonelVardiyaSaati()
  const [saatHedef, setSaatHedef] = useState<PersonelSatiri | null>(null)
  const [saatBas, setSaatBas] = useState('')
  const [saatBit, setSaatBit] = useState('')
  const saatler = useMemo(() => {
    const m = new Map<string, { bas: string; bit: string }>()
    for (const s of saatListesi) {
      if (s.vardiya_baslangic && s.vardiya_bitis) {
        m.set(s.id, { bas: s.vardiya_baslangic.slice(0, 5), bit: s.vardiya_bitis.slice(0, 5) })
      }
    }
    return m
  }, [saatListesi])
  // Both or neither (profiles_vardiya_saati_ck); equal ends would be no shift.
  const saatGecerli =
    (saatBas === '' && saatBit === '') || (saatBas !== '' && saatBit !== '' && saatBas !== saatBit)

  const bekleyen = useMemo(() => liste.filter((p) => p.durum === 'PENDING'), [liste])
  const gruplu = useMemo(() => gruplar(liste), [liste])

  if (error) {
    return (
      <div className="px-5">
        <ScreenHeader title="Personel" back="/yonetim" />
        <LoadError error={error} onRetry={() => void refetch()} />
      </div>
    )
  }

  return (
    <div>
      {/* Owner 17.12, "A's list with B's menu" (after Square / Shopify): a
          plain list grouped by role, no buttons on the rows; tapping a person
          opens one bottom menu. What it offers is `personelEylem.ts`. */}
      <ScreenHeader
        title="Personel"
        back="/yonetim"
        right={
          <button
            type="button"
            onClick={() => {
              setEkleAd('')
              setEklePin('')
              setFormHata(null)
              setEkleAcik(true)
            }}
            className="flex min-h-[44px] items-center gap-1.5 rounded-chip bg-accent px-3.5 text-label font-semibold text-accent-ink active:brightness-95"
          >
            <IconArti size={16} />
            Ekle
          </button>
        }
      />

      <div className="space-y-5 px-5">
        {/* The failed-load case already returned above, so this is only the
            genuine loading state — never an empty list standing in for one. */}
        {isPending ? (
          <div className="py-14">
            <Spinner label="Yükleniyor" />
          </div>
        ) : (
          <>
            {bekleyen.length > 0 && (
              <section>
                <Baslik>Onay bekleyen</Baslik>
                <div className="divide-y divide-divider rounded-card border border-border bg-surface">
                  {bekleyen.map((p) => (
                    <div key={p.id} className="flex min-h-[64px] items-center gap-3 px-4 py-2">
                      <Avatar ad={p.ad_soyad} rol={null} />
                      <div className="min-w-0 flex-1">
                        <p className="truncate text-body font-semibold text-ink">{p.ad_soyad || 'İsimsiz'}</p>
                        <p className="text-label text-soft">{formatGoreceli(p.created_at)}</p>
                      </div>
                      <Button
                        onClick={() => {
                          setSecilenRol('PERSONEL')
                          setHata(null)
                          setOnaylanan(p)
                        }}
                      >
                        Onayla
                      </Button>
                    </div>
                  ))}
                </div>
              </section>
            )}

            {gruplu.length === 0 && bekleyen.length === 0 ? (
              <EmptyState icon={<IconKisi size={40} />} title="Personel yok" />
            ) : (
              gruplu.map((g) => (
                <section key={g.etiket}>
                  <Baslik>{g.etiket}</Baslik>
                  <div className="divide-y divide-divider overflow-hidden rounded-card border border-border bg-surface">
                    {g.kisiler.map((p) => {
                      const s = p.rol === 'PERSONEL' && p.durum === 'ACTIVE' ? saatler.get(p.id) : undefined
                      return (
                        <button
                          key={p.id}
                          type="button"
                          onClick={() => setSecili(p)}
                          className="flex min-h-[64px] w-full items-center gap-3 px-4 py-2 text-left active:bg-field"
                        >
                          <Avatar ad={p.ad_soyad} rol={p.durum === 'ACTIVE' ? p.rol : null} />
                          <div className="min-w-0 flex-1">
                            <p className="truncate text-body font-semibold text-ink">
                              {p.ad_soyad || 'İsimsiz'}
                              {ben?.id === p.id && <span className="ml-1.5 font-normal text-soft">(siz)</span>}
                            </p>
                            {s && (
                              <p className="text-label text-soft tnum">
                                {s.bas} – {s.bit}
                              </p>
                            )}
                          </div>
                          <IconIleri size={18} className="shrink-0 text-soft" />
                        </button>
                      )
                    })}
                  </div>
                </section>
              ))
            )}

            <button
              type="button"
              onClick={() => setRolBilgisi(true)}
              className="min-h-[44px] w-full text-center text-label font-semibold text-soft"
            >
              Rol bilgisi
            </button>
          </>
        )}
      </div>

      {/* ---- one menu per person (owner 17.12, design "B") -------------- */}
      <AltSayfa
        open={secili !== null}
        onOpenChange={(v) => !v && setSecili(null)}
        baslik={secili?.ad_soyad || 'Personel'}
      >
        {secili && (
          <div className="divide-y divide-divider">
            {eylemler(secili, ben?.id === secili.id).map((e) => {
              const p = secili
              const s = saatler.get(p.id)
              const M = MENU[e]
              const kirmizi = e === 'SIL'
              return (
                <button
                  key={e}
                  type="button"
                  onClick={() => {
                    setSecili(null)
                    setHata(null)
                    setFormHata(null)
                    if (e === 'ODEMELER') navigate(`/yonetim/personel/${p.id}`)
                    else if (e === 'ISIM') {
                      setYeniAd(p.ad_soyad)
                      setAdHedef(p)
                    } else if (e === 'PIN') {
                      setYeniPin('')
                      setPinHedef(p)
                    } else if (e === 'SAAT') {
                      setSaatBas(s?.bas ?? '')
                      setSaatBit(s?.bit ?? '')
                      setSaatHedef(p)
                    } else if (e === 'ROL') {
                      setSecilenRol(p.rol === 'YONETICI' ? 'PERSONEL' : 'YONETICI')
                      setRolHedef(p)
                    } else setDurumHedef(p)
                  }}
                  className={`flex min-h-[52px] w-full items-center gap-3 text-left text-body font-medium active:bg-field ${kirmizi ? 'text-danger' : 'text-ink'}`}
                >
                  <M.ikon size={20} className={kirmizi ? 'text-danger' : 'text-soft'} />
                  <span className="flex-1">{M.etiket}</span>
                  {e === 'SAAT' && (
                    <span className="text-label text-soft tnum">{s ? `${s.bas} – ${s.bit}` : 'Yok'}</span>
                  )}
                  {e === 'ROL' && (
                    <span className="text-label text-soft">{p.rol === 'YONETICI' ? 'Yönetici' : 'Personel'}</span>
                  )}
                </button>
              )
            })}
          </div>
        )}
      </AltSayfa>

      {/* ---- approve ------------------------------------------------- */}
      <ConfirmDialog
        open={onaylanan !== null}
        onOpenChange={() => setOnaylanan(null)}
        title="Kaydı onayla"
        description={`${onaylanan?.ad_soyad || 'Bu kullanıcı'} için bir rol seçin.`}
        confirmLabel="Onayla"
        loading={onayla.isPending}
        error={hata}
        onConfirm={() => {
          if (!onaylanan) return
          void onayla
            .mutateAsync({ id: onaylanan.id, rol: secilenRol })
            .then(() => setOnaylanan(null))
            .catch((e) => setHata(rpcErrorText(e, 'Onaylanamadı.')))
        }}
      >
        <RolSecici value={secilenRol} onChange={setSecilenRol} />
      </ConfirmDialog>

      {/* ---- role change --------------------------------------------- */}
      <ConfirmDialog
        open={rolHedef !== null}
        onOpenChange={() => setRolHedef(null)}
        title="Rol değiştir"
        description={`${rolHedef?.ad_soyad || 'Kullanıcı'} için yeni rol seçin.`}
        confirmLabel="Değiştir"
        loading={rolDegistir.isPending}
        error={hata}
        onConfirm={() => {
          if (!rolHedef) return
          void rolDegistir
            .mutateAsync({ id: rolHedef.id, rol: secilenRol })
            .then(() => setRolHedef(null))
            .catch((e) => setHata(rpcErrorText(e, 'Rol değiştirilemedi.')))
        }}
      >
        <RolSecici value={secilenRol} onChange={setSecilenRol} />
      </ConfirmDialog>

      {/* ---- enable / disable ---------------------------------------- */}
      <ConfirmDialog
        open={durumHedef !== null}
        onOpenChange={() => setDurumHedef(null)}
        tone={durumHedef?.durum === 'ACTIVE' ? 'danger' : 'primary'}
        title={durumHedef?.durum === 'ACTIVE' ? 'Personeli sil' : 'Erişimi geri ver'}
        // Says what is kept, not only what is taken away. The records are the
        // whole point: tickets, shifts and payments stay exactly where they
        // are, and the person keeps their name on them.
        description={
          durumHedef?.durum === 'ACTIVE'
            ? (durumHedef?.ad_soyad || 'Bu kişi') +
              ' bir sonraki isteğinde tüm erişimini kaybeder. Geçmiş kayıtları — bilet, vardiya ve ödemeler — silinmez, listede Silinen altında kalır ve erişim geri verilebilir.'
            : 'Kullanıcı yeniden giriş yapabilir.'
        }
        confirmLabel={durumHedef?.durum === 'ACTIVE' ? 'Sil' : 'Geri ver'}
        loading={durumDegistir.isPending}
        error={hata}
        onConfirm={() => {
          if (!durumHedef) return
          void durumDegistir
            .mutateAsync({
              id: durumHedef.id,
              durum: durumHedef.durum === 'ACTIVE' ? 'DISABLED' : 'ACTIVE',
            })
            .then(() => setDurumHedef(null))
            .catch((e) => setHata(rpcErrorText(e, 'Durum değiştirilemedi.')))
        }}
      />

      {/* ---- 084: add a name + PIN worker ---------------------------- */}
      <FormModal
        open={ekleAcik}
        onOpenChange={setEkleAcik}
        title="Personel ekle"
        submitLabel="Ekle"
        loading={olustur.isPending}
        error={formHata}
        disabled={ekleAd.trim().length < 2 || !pinGecerli(eklePin)}
        onSubmit={() => {
          setFormHata(null)
          void olustur
            .mutateAsync({ adSoyad: ekleAd.trim(), pin: eklePin })
            .then(() => setEkleAcik(false))
            .catch((e) => setFormHata(rpcErrorText(e, 'Personel eklenemedi.')))
        }}
      >
        <div className="space-y-4">
          <p className="text-body text-soft">
            E-posta gerekmez. Personel ortak terminalde adını seçip bu PIN ile devralır.
          </p>
          <Input
            label="Ad soyad"
            name="ad_soyad"
            autoComplete="off"
            value={ekleAd}
            onChange={(e) => setEkleAd(e.target.value)}
          />
          <Input
            label="PIN (4 rakam)"
            name="pin"
            inputMode="numeric"
            autoComplete="off"
            maxLength={4}
            value={eklePin}
            onChange={(e) => setEklePin(digitsOnly(e.target.value).slice(0, 4))}
          />
        </div>
      </FormModal>

      {/* ---- 084: set / change a PIN ---------------------------------- */}
      <FormModal
        open={pinHedef !== null}
        onOpenChange={() => setPinHedef(null)}
        title="PIN belirle"
        loading={pinAyarla.isPending}
        error={formHata}
        disabled={!pinGecerli(yeniPin)}
        onSubmit={() => {
          if (!pinHedef) return
          setFormHata(null)
          void pinAyarla
            .mutateAsync({ profileId: pinHedef.id, pin: yeniPin })
            .then(() => setPinHedef(null))
            .catch((e) => setFormHata(rpcErrorText(e, 'PIN kaydedilemedi.')))
        }}
      >
        <div className="space-y-4">
          <p className="text-body text-soft">
            {(pinHedef?.ad_soyad || 'Bu kişi') +
              ' ortak terminalde bu PIN ile devralır. Eski PIN (varsa) geçersiz olur.'}
          </p>
          <Input
            label="Yeni PIN (4 rakam)"
            name="pin"
            inputMode="numeric"
            autoComplete="off"
            maxLength={4}
            value={yeniPin}
            onChange={(e) => setYeniPin(digitsOnly(e.target.value).slice(0, 4))}
          />
        </div>
      </FormModal>

      {/* ---- 092: correct a name ----------------------------------------- */}
      <FormModal
        open={adHedef !== null}
        onOpenChange={() => setAdHedef(null)}
        title="İsmi düzenle"
        loading={adDegistir.isPending}
        error={formHata}
        disabled={
          yeniAdTemiz.length < 2 || yeniAdTemiz.length > 80 || yeniAdTemiz === adHedef?.ad_soyad
        }
        onSubmit={() => {
          if (!adHedef) return
          const hedef = adHedef
          setFormHata(null)
          void adDegistir
            .mutateAsync({ id: hedef.id, adSoyad: yeniAdTemiz })
            .then(() => {
              // Your own name also sits in the header and the shift records.
              if (hedef.id === ben?.id) void refreshProfile()
              setAdHedef(null)
            })
            .catch((e) => setFormHata(rpcErrorText(e, 'İsim kaydedilemedi.')))
        }}
      >
        <div className="space-y-4">
          <p className="text-body text-soft">
            Yeni isim terminal listesinde, raporlarda ve geçmiş kayıtlarda görünür. PIN değişmez.
          </p>
          <Input
            label="Ad soyad"
            name="ad_soyad"
            autoComplete="off"
            maxLength={80}
            value={yeniAd}
            onChange={(e) => setYeniAd(e.target.value)}
          />
        </div>
      </FormModal>

      {/* ---- 085: shift hours ------------------------------------------- */}
      <FormModal
        open={saatHedef !== null}
        onOpenChange={() => setSaatHedef(null)}
        title="Vardiya saatleri"
        loading={saatKaydet.isPending}
        error={formHata}
        disabled={!saatGecerli}
        onSubmit={() => {
          if (!saatHedef) return
          setFormHata(null)
          void saatKaydet
            .mutateAsync({
              profileId: saatHedef.id,
              baslangic: saatBas || null,
              bitis: saatBit || null,
            })
            .then(() => setSaatHedef(null))
            .catch((e) => setFormHata(rpcErrorText(e, 'Saatler kaydedilemedi.')))
        }}
      >
        <div className="space-y-4">
          <p className="text-body text-soft">
            {(saatHedef?.ad_soyad || 'Bu kişi') +
              ' için bitiş saati geçince terminal devir hatırlatır. Vardiyayı saat değil, PIN ile devralma değiştirir.'}
          </p>
          <SaatSecimi label="Başlangıç" value={saatBas} onChange={setSaatBas} />
          <SaatSecimi label="Bitiş" value={saatBit} onChange={setSaatBit} />
          {!saatGecerli && (
            <p className="text-label text-danger">
              {saatBas !== '' && saatBas === saatBit
                ? 'Başlangıç ve bitiş aynı olamaz.'
                : 'İkisini birlikte seçin ya da ikisini de "Yok" yapın.'}
            </p>
          )}
        </div>
      </FormModal>

      <RolBilgisi open={rolBilgisi} onOpenChange={setRolBilgisi} />
    </div>
  )
}

function Baslik({ children }: { children: React.ReactNode }) {
  return (
    <p className="mb-2 text-label font-medium tracking-wide text-faint uppercase">{children}</p>
  )
}

// Two separate buttons, never a merged bar (owner 15.12).
function RolSecici({ value, onChange }: { value: Rol; onChange: (r: Rol) => void }) {
  return (
    <div className="flex gap-2">
      {(['PERSONEL', 'YONETICI'] as const).map((r) => (
        <button
          key={r}
          type="button"
          aria-pressed={value === r}
          onClick={() => onChange(r)}
          className={`min-h-[44px] flex-1 rounded-chip px-4 text-body font-semibold ${value === r ? 'bg-accent-soft text-accent ring-2 ring-accent ring-inset' : 'bg-field text-ink'}`}
        >
          {r === 'YONETICI' ? 'Yönetici' : 'Personel'}
        </button>
      ))}
    </div>
  )
}

const MENU: Record<Eylem, { etiket: string; ikon: ComponentType<{ size?: number; className?: string }> }> = {
  ODEMELER: { etiket: 'Ödemeler', ikon: IconKasa },
  ISIM: { etiket: 'İsmi düzenle', ikon: IconKalem },
  PIN: { etiket: 'PIN değiştir', ikon: IconTerminal },
  SAAT: { etiket: 'Vardiya saati', ikon: IconVardiya },
  ROL: { etiket: 'Rol değiştir', ikon: IconKisi },
  SIL: { etiket: 'Sil', ikon: IconCop },
  GERI_VER: { etiket: 'Erişimi geri ver', ikon: IconTekrar },
}

/** Initials in ink on the role's tint: Yönetici blue, Personel green, else
 *  grey (ink, not the role colour: the blue was only 4.6:1 in dark mode). */
function Avatar({ ad, rol }: { ad: string; rol: Rol | null }) {
  const renk =
    rol === 'YONETICI' ? 'bg-kart-soft text-ink' : rol === 'PERSONEL' ? 'bg-success-soft text-ink' : 'bg-field text-ink'
  return (
    <span
      aria-hidden="true"
      className={`flex size-10 shrink-0 items-center justify-center rounded-full text-label font-bold ${renk}`}
    >
      {basHarf(ad)}
    </span>
  )
}

function SaatSecimi({
  label,
  value,
  onChange,
}: {
  label: string
  value: string
  onChange: (v: string) => void
}) {
  // A value set some other way (not on the half hour) still shows.
  const secenekler =
    value && !SAAT_SECENEKLERI.includes(value) ? [value, ...SAAT_SECENEKLERI] : SAAT_SECENEKLERI
  return (
    <Select label={label} value={value} onChange={(e) => onChange(e.target.value)}>
      <option value="">Yok</option>
      {secenekler.map((s) => (
        <option key={s} value={s}>
          {s}
        </option>
      ))}
    </Select>
  )
}

