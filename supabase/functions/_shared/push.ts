/**
 * Pure Web Push rules for send-push. No imports, so Node runs this file as is
 * (tests/push.check.mjs).
 *
 * iPhone Home Screen web apps lose pushes in two ways: the push service sits on
 * a low-urgency message, and a subscription whose service worker died shows
 * nothing at all. The options below fix the first; the declarative body fixes
 * the second on iOS / iPadOS 18.4+.
 */

/** How long the push service keeps an undelivered message: 6 hours. */
const TTL_SANIYE = 6 * 60 * 60

/**
 * web-push 3.6.7 options. `topic` is RFC 8030's Topic header: at most 32
 * characters of the URL-safe base64 alphabet. One topic per notification type,
 * so a phone that was offline gets the newest of each type, not a backlog.
 */
export function pushSecenekleri(tur: string | null | undefined): {
  TTL: number
  urgency: 'high'
  topic: string
} {
  const konu = String(tur ?? '')
    .replace(/[^A-Za-z0-9_-]/g, '-')
    .slice(0, 32)
  return { TTL: TTL_SANIYE, urgency: 'high', topic: konu || 'otopark' }
}

/**
 * The app's root URL from ALLOWED_ORIGINS (the deployed origin, see SETUP.md):
 * the first https origin + `/Otopark/`. Null when none is set.
 */
export function uygulamaKoku(allowedOrigins: string | null | undefined): string | null {
  const koken = String(allowedOrigins ?? '')
    .split(',')
    .map((s) => s.trim().replace(/\/+$/, ''))
    .find((s) => s.startsWith('https://'))
  return koken ? `${koken}/Otopark/` : null
}

export interface PushIcerik {
  title: string
  body: string
  link: string | null
  tag: string
}

/**
 * The push message. The top-level fields are what public/push-sw.js reads.
 * `web_push: 8030` + `notification` is Declarative Web Push (WebKit, "Meet
 * Declarative Web Push", 2025): iOS 18.4+ shows it even when the service worker
 * is gone; when the worker runs, its own notification replaces it. `navigate`
 * must be a full URL, so without a known root the declarative part is left out
 * rather than sent with a wrong address.
 */
export function pushGovdesi(
  icerik: PushIcerik,
  kok: string | null,
): Record<string, unknown> {
  const link = icerik.link || '/'
  const govde: Record<string, unknown> = {
    title: icerik.title,
    body: icerik.body,
    link,
    tag: icerik.tag,
  }
  if (!kok) return govde
  const yol = link.startsWith('/') ? link : `/${link}`
  govde.web_push = 8030
  govde.notification = {
    title: icerik.title,
    body: icerik.body,
    navigate: kok.replace(/\/+$/, '') + yol,
  }
  return govde
}
