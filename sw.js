/* Caocao Car Team: shows a notification on the phone when the server sends one ("your driver has arrived"),
   also when the app is not open, and brings the app to the front when it is tapped. It keeps no copy of the
   site: every page still comes straight from the internet. */
self.addEventListener("install", function () { self.skipWaiting(); });
self.addEventListener("activate", function (e) { e.waitUntil(self.clients.claim()); });
self.addEventListener("push", function (e) {
  var d = {};
  try { d = e.data ? e.data.json() : {}; } catch (x) { d = {}; }
  e.waitUntil(self.clients.matchAll({ type: "window", includeUncontrolled: true }).then(function (list) {
    /* with the app on screen it makes its own sound and shows the news itself: the notification stays quiet */
    var inFront = list.some(function (c) { return c.visibilityState === "visible"; });
    return self.registration.showNotification(d.title || "Caocao Car Team", {
      body: d.body || "", tag: d.tag || "ride", renotify: !inFront, silent: inFront,
      icon: "/icon-192.png", badge: "/icon-192.png", data: { url: d.url || "/" },
      vibrate: inFront ? [] : d.ring ? [300, 150, 300, 150, 300] : [200], requireInteraction: !!d.ring && !inFront
    });
  }));
});
self.addEventListener("notificationclick", function (e) {
  e.notification.close();
  var url = (e.notification.data && e.notification.data.url) || "/";
  e.waitUntil(self.clients.matchAll({ type: "window", includeUncontrolled: true }).then(function (list) {
    for (var i = 0; i < list.length; i++) { if ("focus" in list[i]) return list[i].focus(); }
    return self.clients.openWindow(url);
  }));
});
