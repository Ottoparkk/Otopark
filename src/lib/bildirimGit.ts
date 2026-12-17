import { useEffect } from 'react'
import { useNavigate } from 'react-router'

/**
 * Owner 18.12: tapping a push while the app is open (asleep in the
 * background on a phone) must open the notification's page. The service
 * worker (public/push-sw.js) posts `{ tur: 'OTOPARK_GIT', url }`; this turns
 * the address into a router path. Only this app's own pages: another origin,
 * anything outside /Otopark/ and the terminal give null.
 */
export function bildirimYolu(url: unknown, koken: string): string | null {
  if (typeof url !== 'string') return null
  let u: URL
  try {
    u = new URL(url, koken)
  } catch {
    return null
  }
  if (u.origin !== koken) return null
  if (u.pathname !== '/Otopark' && !u.pathname.startsWith('/Otopark/')) return null
  if (u.pathname.startsWith('/Otopark/terminal/')) return null
  return (u.pathname.slice('/Otopark'.length) || '/') + u.search + u.hash
}

/** Listens for the service worker's message and goes to the page. */
export function BildirimGecisi() {
  const navigate = useNavigate()
  useEffect(() => {
    const sw = navigator.serviceWorker
    if (!sw) return
    const dinle = (e: MessageEvent) => {
      const d = e.data as { tur?: string; url?: unknown } | null
      if (!d || d.tur !== 'OTOPARK_GIT') return
      const yol = bildirimYolu(d.url, window.location.origin)
      if (yol) navigate(yol)
    }
    sw.addEventListener('message', dinle)
    return () => sw.removeEventListener('message', dinle)
  }, [navigate])
  return null
}
