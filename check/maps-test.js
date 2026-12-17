// Loads Google's map library the way the website does (as a page of caocaocarteam.com) and asks for one route
// with and without traffic, to see which fields the library gives.
const { chromium } = require("playwright");
(async () => {
  const b = await chromium.launch(), ctx = await b.newContext(), pg = await ctx.newPage();
  await ctx.route("https://caocaocarteam.com/__maps_test", r => r.fulfill({ contentType: "text/html", body: "<!doctype html><title>t</title><div id=m></div>" }));
  await pg.goto("https://caocaocarteam.com/__maps_test");
  const out = await pg.evaluate(async (key) => {
    await new Promise((res, rej) => { window.__go = res; const s = document.createElement("script"); s.src = "https://maps.googleapis.com/maps/api/js?key=" + key + "&v=weekly&loading=async&callback=__go"; s.onerror = () => rej(new Error("script")); document.head.appendChild(s); });
    const lib = await google.maps.importLibrary("routes"), o = {};
    const base = { origin: { lat: 3.1579, lng: 101.7116 }, destination: { lat: 3.0733, lng: 101.6067 }, travelMode: "DRIVING" };
    const tryIt = async (name, extra) => { try { const r = (await lib.Route.computeRoutes(Object.assign({}, base, extra))).routes[0]; o[name] = { km: r.distanceMeters / 1000, min: r.durationMillis / 60000, staticMin: r.staticDurationMillis === undefined ? "undefined" : r.staticDurationMillis / 60000, path: (r.path || []).length }; } catch (e) { o[name] = "ERROR " + String(e && e.message || e).slice(0, 160); } };
    await tryIt("unaware", { routingPreference: "TRAFFIC_UNAWARE", fields: ["distanceMeters", "durationMillis", "path"] });
    await tryIt("aware", { routingPreference: "TRAFFIC_AWARE", fields: ["distanceMeters", "durationMillis", "staticDurationMillis", "path"] });
    await tryIt("aware_notoll", { routingPreference: "TRAFFIC_AWARE", routeModifiers: { avoidTolls: true }, fields: ["distanceMeters", "durationMillis", "staticDurationMillis", "path"] });
    await tryIt("optimal", { routingPreference: "TRAFFIC_AWARE_OPTIMAL", fields: ["distanceMeters", "durationMillis", "staticDurationMillis"] });
    return o;
  }, "AIzaSyAIb9WuZN1e34vIifeoPTEGiSn0ldmN20Y");
  console.log("MAPSJS " + JSON.stringify(out));
  await b.close();
})().catch(e => { console.log("MAPSJS FAILED " + String(e && e.message || e).slice(0, 300)); process.exit(0); });
