// Notifications only: alerts the page asks for, and Web Push from the
// owner's own computer while the app is closed. No caching, no fetch handler.
self.addEventListener('push', (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) { d = { body: e.data && e.data.text() }; }
  e.waitUntil(self.registration.showNotification(d.title || 'Hostpocket', {
    body: d.body || '',
    tag: d.tag || 'hp',
    renotify: true,
    icon: '/icons/Icon-192.png',
    badge: '/icons/Icon-192.png',
    data: { url: '/' },
  }));
});

self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true })
    .then((all) => (all.length ? all[0].focus() : self.clients.openWindow('/'))));
});
