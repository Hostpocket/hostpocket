// Only shows alerts the page asks for. No caching, no fetch handler, no push:
// Android browsers refuse notifications that don't come from a service worker.
self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true })
    .then((all) => (all.length ? all[0].focus() : self.clients.openWindow('/'))));
});
