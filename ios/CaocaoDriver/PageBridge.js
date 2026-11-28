/* Put into the Caocao Car Team web page by the iPhone driver app, before the page's own code runs.

   1. It gives the page the helper the Android app gives it, under the same name (CaocaoNative), so the
      website needs no separate code for iPhone.
   2. It answers the page's GPS requests from the app. Without this the iPhone would ask the driver for
      location twice: once for the app and once more for the web page inside it. */
(function () {
  "use strict";
  if (window.CaocaoNative) return;
  if (location.protocol !== "https:" || location.hostname !== "pikapoketcgmy-lgtm.github.io") return;
  var app = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.caocao;
  if (!app) return;
  function tell(message) { try { app.postMessage(message); } catch (e) {} }

  // ---------- What the website can ask of the app ----------
  window.CaocaoNative = {
    version: function () { return 1; },
    platform: function () { return "ios"; },
    /* Share the driver's position for this ride, also while the phone is locked. */
    startRide: function (json) { tell({ op: "startRide", json: String(json) }); },
    stopRide: function () { tell({ op: "stopRide" }); },
    /* How the sharing is going, as a small piece of JSON. The app answers at once, through the one kind of
       question a web page can put to an iPhone app and wait for. */
    status: function () {
      var answer = null;
      try { answer = window.prompt("caocao-native:status"); } catch (e) {}
      return typeof answer === "string" && answer ? answer : '{"running":false,"perm":false}';
    },
    keepScreenOn: function (on) { tell({ op: "keepScreenOn", on: !!on }); }
  };

  // ---------- The page's own GPS (the dot on the map), answered by the app ----------
  var watches = {}, onces = [], nextId = 1, last = null, lastAt = 0;

  function GeoError(code, message) { this.code = code; this.message = message; }
  GeoError.prototype.PERMISSION_DENIED = 1;
  GeoError.prototype.POSITION_UNAVAILABLE = 2;
  GeoError.prototype.TIMEOUT = 3;

  function give(fn, value) { if (typeof fn === "function") { try { fn(value); } catch (e) {} } }
  function waitFor(options) {
    var t = options ? options.timeout : undefined;
    return typeof t === "number" && isFinite(t) ? Math.max(0, t) : -1;       // -1: wait as long as it takes
  }
  function nobodyWaiting() {
    for (var id in watches) return false;
    return onces.length === 0;
  }
  /* Tell the app when the page no longer needs positions, so it can switch the GPS off. */
  function settle() { if (nobodyWaiting()) tell({ op: "geo", on: false }); }

  var geo = {
    getCurrentPosition: function (ok, err, options) {
      if (typeof ok !== "function") throw new TypeError("getCurrentPosition needs a function to call");
      var maxAge = options && options.maximumAge > 0 ? options.maximumAge : 0, kept = last;
      if (kept && Date.now() - lastAt <= maxAge) { setTimeout(function () { give(ok, kept); }, 0); return; }
      var one = { ok: ok, err: err, timer: 0 }, wait = waitFor(options);
      if (wait >= 0) {
        one.timer = setTimeout(function () {
          var i = onces.indexOf(one);
          if (i < 0) return;
          onces.splice(i, 1);
          give(err, new GeoError(3, "No position in time"));
          settle();
        }, wait);
      }
      onces.push(one);
      tell({ op: "geo", on: true });
    },
    watchPosition: function (ok, err, options) {
      if (typeof ok !== "function") throw new TypeError("watchPosition needs a function to call");
      var id = nextId++, watch = { ok: ok, err: err, timer: 0 }, wait = waitFor(options);
      watches[id] = watch;
      if (wait >= 0) {
        watch.timer = setTimeout(function () {
          watch.timer = 0;
          if (watches[id] === watch) give(err, new GeoError(3, "No position in time"));
        }, wait);
      }
      tell({ op: "geo", on: true });
      return id;
    },
    clearWatch: function (id) {
      var watch = watches[id];
      if (!watch) return;
      if (watch.timer) clearTimeout(watch.timer);
      delete watches[id];
      settle();
    }
  };

  /* Called by the app. */
  window.__caocaoGeo = {
    /* A new position from the phone's GPS. */
    fix: function (lat, lng, accuracy, altitude, altitudeAccuracy, heading, speed, at) {
      var position = {
        coords: { latitude: lat, longitude: lng, accuracy: accuracy, altitude: altitude, altitudeAccuracy: altitudeAccuracy, heading: heading, speed: speed },
        timestamp: at
      };
      last = position;
      lastAt = Date.now();
      var waiting = onces, i, id, watch;
      onces = [];
      for (i = 0; i < waiting.length; i++) {
        if (waiting[i].timer) clearTimeout(waiting[i].timer);
        give(waiting[i].ok, position);
      }
      for (id in watches) {
        watch = watches[id];
        if (watch.timer) { clearTimeout(watch.timer); watch.timer = 0; }
        give(watch.ok, position);
      }
      if (waiting.length) settle();
    },
    /* The driver has not allowed this app to use location. */
    refuse: function () {
      var waiting = onces, i, id, list = [];
      onces = [];
      for (i = 0; i < waiting.length; i++) {
        if (waiting[i].timer) clearTimeout(waiting[i].timer);
        give(waiting[i].err, new GeoError(1, "Location is not allowed for this app"));
      }
      for (id in watches) list.push(watches[id]);
      for (i = 0; i < list.length; i++) give(list[i].err, new GeoError(1, "Location is not allowed for this app"));
      if (waiting.length || list.length) settle();
    }
  };

  /* Stand in for the web view's own GPS. */
  function replaceWhole() { Object.defineProperty(navigator, "geolocation", { value: geo, configurable: true }); }
  try {
    var real = navigator.geolocation, kind = real ? Object.getPrototypeOf(real) : null;
    if (kind && kind !== Object.prototype) {
      kind.getCurrentPosition = geo.getCurrentPosition;
      kind.watchPosition = geo.watchPosition;
      kind.clearWatch = geo.clearWatch;
    }
    if (!navigator.geolocation || navigator.geolocation.getCurrentPosition !== geo.getCurrentPosition) replaceWhole();
  } catch (e) {
    try { replaceWhole(); } catch (e2) {}
  }
})();
