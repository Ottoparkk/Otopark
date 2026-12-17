/* Web Push handlers — imported into the generated Workbox service worker
   via vite-plugin-pwa `workbox.importScripts`. Plain JS on purpose: this
   file is served as-is, it is never bundled. */

self.addEventListener('push', (event) => {
  if (!event.data) return
  let d = {}
  try {
    d = event.data.json()
  } catch {
    d = { title: 'Otopark', body: event.data.text() }
  }
  // Two shapes (send-push, 12.12): the top-level fields, and Declarative Web
  // Push's `notification` (iOS 18.4+). Read either, top level first.
  const n = d.notification || {}
  event.waitUntil(
    self.registration.showNotification(d.title || n.title || 'Otopark', {
      body: d.body || n.body || '',
      icon: '/Otopark/icons/icon-192.png',
      badge: '/Otopark/icons/icon-192.png',
      // Collapse repeats of the same kind rather than stacking them up.
      tag: d.tag || undefined,
      data: d.link || !n.navigate ? { link: d.link || '/' } : { url: n.navigate },
    }),
  )
})

self.addEventListener('notificationclick', (event) => {
  event.notification.close()
  const data = event.notification.data || {}
  const url = data.url || '/Otopark' + (data.link || '/')
  event.waitUntil(
    clients.matchAll({ type: 'window', includeUncontrolled: true }).then((list) => {
      // The main app's window, never the terminal's (same scope).
      const c = list.find((w) => 'focus' in w && w.url.indexOf('/Otopark/terminal/') < 0)
      if (!c) return clients.openWindow(url)
      // Owner 18.12: the app is open (on a phone, asleep in the background).
      // navigate() rejects for a page this worker does not control and was
      // never checked, so the app came to the front where it was. Its own
      // router goes to the page instead (src/lib/bildirimGit.ts).
      c.postMessage({ tur: 'OTOPARK_GIT', url })
      return c.focus()
    }),
  )
})
