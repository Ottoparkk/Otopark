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
      for (const c of list) {
        if ('focus' in c) {
          c.navigate(url)
          return c.focus()
        }
      }
      return clients.openWindow(url)
    }),
  )
})
