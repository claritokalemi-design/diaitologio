/* Klarita's Coaching — μόνο ειδοποιήσεις (χωρίς cache) */
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", e => e.waitUntil(self.clients.claim()));
self.addEventListener("push", e => {
  let d = {}; try{ d = e.data ? e.data.json() : {}; }catch(_){ d = { body: e.data && e.data.text() }; }
  e.waitUntil(self.registration.showNotification(d.title || "Klarita's Coaching", {
    body: d.body || "💬 Νέο μήνυμα από την Κλαρίτα", icon: "icon-192.png", badge: "icon-192.png",
    tag: d.tag || "msg", renotify: true, data: { url: d.url || "./#chat" }
  }));
});
self.addEventListener("notificationclick", e => {
  e.notification.close();
  const url = new URL((e.notification.data && e.notification.data.url) || "./#chat", self.registration.scope).href;
  e.waitUntil(self.clients.matchAll({ type: "window", includeUncontrolled: true }).then(list => {
    for(const c of list){ if(c.url.startsWith(self.registration.scope)){ c.postMessage({ go: "Chat" }); return c.focus(); } }
    return self.clients.openWindow(url);
  }));
});
