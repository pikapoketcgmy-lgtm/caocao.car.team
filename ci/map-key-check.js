// Asks Google, from inside the app's web view, whether it accepts the website's map key on the address the page is at.
// Run on a page of the website that has no map of its own (the page for drivers). ci/emulator-test.sh fills in
// the last line with "real" or "wrong"; "wrong" spoils the key on purpose, to prove a refusal is noticed.
// A refused key is not an app fault: the website then shows its other map. It tells the owner to allow the
// address for the key in Google's console.
(function (which) {
  return fetch("../", { cache: "no-store" }).then(function (r) { return r.text(); }).then(function (text) {
    var key = (text.match(/AIza[0-9A-Za-z_-]{35}/) || [])[0];
    if (!key) return "no map key in the website";
    if (which === "wrong") key = key.slice(0, -4) + (key.slice(-4) === "0000" ? "1111" : "0000");
    return new Promise(function (done) {
      var over = false;
      function end(answer) { if (!over) { over = true; done(answer + " at " + location.origin); } }
      window.gm_authFailure = function () { end("refused"); };
      window.__mapsUp = function () {
        google.maps.importLibrary("maps").then(function (M) {
          var box = document.createElement("div");
          box.style.cssText = "position:fixed;left:-600px;top:0;width:300px;height:300px";
          document.body.appendChild(box);
          new M.Map(box, { center: { lat: 3.139, lng: 101.6869 }, zoom: 12 });
          setTimeout(function () { end("accepted"); }, 10000);     // Google says no within a few seconds, or not at all
        }, function (e) { end("no answer (" + e + ")"); });
      };
      var s = document.createElement("script");
      s.src = "https://maps.googleapis.com/maps/api/js?key=" + encodeURIComponent(key) + "&v=weekly&loading=async&callback=__mapsUp";
      s.onerror = function () { end("no answer (Google's map did not load)"); };
      document.head.appendChild(s);
      setTimeout(function () { end("no answer (too slow)"); }, 30000);
    });
  }, function (e) { return "no answer (the website did not answer: " + e + ")"; });
})("__WHICH__")
