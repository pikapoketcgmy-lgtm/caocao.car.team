/* Put into the Caocao Car Team web page by the iPhone app, before the page's own code runs.

   1. It gives the page the helper the Android app gives it, under the same name (CaocaoNative), so the
      website needs no separate code for iPhone.
   2. It answers the page's GPS requests from the app. Without this the iPhone would ask the driver for
      location twice: once for the app and once more for the web page inside it. */
(function () {
  "use strict";
  if (window.CaocaoNative) return;
  if (location.protocol !== "https:" || !/^(www\.)?caocaocarteam\.com$/.test(location.hostname)) return;
  var app = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.caocao;
  if (!app) return;
  function tell(message) { try { app.postMessage(message); } catch (e) {} }

  // ---------- What the website can ask of the app ----------
  window.CaocaoNative = {
    version: function () { return 2; },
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
    keepScreenOn: function (on) { tell({ op: "keepScreenOn", on: !!on }); },
    /* Alerts with the app out of sight (from version 2): whether they are allowed, and the phone's address for them.
       The app calls window.caocaoNativePush() when either changes. */
    pushState: function () {
      var answer = null;
      try { answer = window.prompt("caocao-native:push"); } catch (e) {}
      return typeof answer === "string" && answer ? answer : '{"state":"default","token":""}';
    },
    pushAsk: function () { tell({ op: "pushAsk" }); }
  };

  // ---------- The page's own GPS (the dot on the map), answered by the app ----------
  var watches = {}, onces = [], nextId = 1, last = null, lastAt = 0;
  /* True once the app has said the driver allows location. As in a browser, the time a page is prepared to wait
     for a position only starts to count then, not while the driver is still reading the iPhone's question. */
  var allowed = false;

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
  /* Start counting the time a request is prepared to wait: once, and only when location is allowed. */
  function count(request) {
    if (!allowed || request.counting || request.wait < 0) return;
    request.counting = true;
    request.timer = setTimeout(request.late, request.wait);
  }

  var geo = {
    getCurrentPosition: function (ok, err, options) {
      if (typeof ok !== "function") throw new TypeError("getCurrentPosition needs a function to call");
      var maxAge = options && options.maximumAge > 0 ? options.maximumAge : 0, kept = last;
      if (kept && Date.now() - lastAt <= maxAge) { setTimeout(function () { give(ok, kept); }, 0); return; }
      var one = { ok: ok, err: err, timer: 0, wait: waitFor(options), counting: false };
      one.late = function () {
        var i = onces.indexOf(one);
        if (i < 0) return;
        onces.splice(i, 1);
        give(err, new GeoError(3, "No position in time"));
        settle();
      };
      onces.push(one);
      count(one);
      tell({ op: "geo", on: true });
    },
    watchPosition: function (ok, err, options) {
      if (typeof ok !== "function") throw new TypeError("watchPosition needs a function to call");
      var id = nextId++, watch = { ok: ok, err: err, timer: 0, wait: waitFor(options), counting: false };
      watch.late = function () {
        watch.timer = 0;
        if (watches[id] === watch) give(err, new GeoError(3, "No position in time"));
      };
      watches[id] = watch;
      count(watch);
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
    /* The driver allows location (said each time the page asks, and when the driver has just answered the iPhone). */
    allowed: function () {
      var i, id;
      allowed = true;
      for (i = 0; i < onces.length; i++) count(onces[i]);
      for (id in watches) count(watches[id]);
    },
    /* A new position from the phone's GPS. */
    fix: function (lat, lng, accuracy, altitude, altitudeAccuracy, heading, speed, at) {
      var position = {
        coords: { latitude: lat, longitude: lng, accuracy: accuracy, altitude: altitude, altitudeAccuracy: altitudeAccuracy, heading: heading, speed: speed },
        timestamp: at
      };
      last = position;
      lastAt = Date.now();
      allowed = true;
      var waiting = onces, i, id, watch;
      onces = [];
      for (i = 0; i < waiting.length; i++) {
        if (waiting[i].timer) clearTimeout(waiting[i].timer);
        give(waiting[i].ok, position);
      }
      for (id in watches) {
        watch = watches[id];
        watch.counting = true;          /* it has its position: no more waiting to report */
        if (watch.timer) { clearTimeout(watch.timer); watch.timer = 0; }
        give(watch.ok, position);
      }
      if (waiting.length) settle();
    },
    /* The driver has not allowed this app to use location. */
    refuse: function () {
      var waiting = onces, i, id, list = [];
      allowed = false;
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
