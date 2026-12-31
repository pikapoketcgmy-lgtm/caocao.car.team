/* Screenshots only. Put into the page before the page's own code, in a test build on an emulator.
   It answers the page's questions to the company's database with made-up people and rides, so nothing here reaches
   the real database and no real customer, driver, phone number or plate can appear. The screens themselves, the map
   and the road routes are the app's own. The scene is chosen by localStorage "demo.scene". */
(function () {
  "use strict";
  if (window.__demo || !/^(www\.)?caocaocarteam\.com$/.test(location.hostname)) return;
  var HOST = "wxdvzqgewrtotnxkjwkx.supabase.co", REF = HOST.split(".")[0];
  var scene = localStorage.getItem("demo.scene") || "home";
  var zh = localStorage.getItem("demo.lang") === "zh";
  var driver = scene.charAt(0) === "d";
  /* for the short films Google asks for ("dfilm", "pfilm"): the app's own services run for real, talking to ci/fake-db.js,
     and the made-up ride moves on when the film's script says so (window.__film) */
  var film = /film$/.test(scene), F = window.__film = { online: false, offer: false, ride: null };
  var P = "00000000-0000-4000-8000-0000000000a1", D = "00000000-0000-4000-8000-0000000000d1", R = "00000000-0000-4000-8000-0000000000e1";
  var PN = zh ? "小雅" : "Alex", DN = zh ? "林师傅" : "Daniel", CAR = zh ? "白色轿车" : "White sedan", PLATE = "DEMO 88";
  var me = driver ? D : P;
  var sentral = { n: zh ? "KL Sentral" : "KL Sentral", lat: 3.1343, lng: 101.6865 };
  var klcc = { n: zh ? "KLCC 双峰塔" : "KLCC Twin Towers", lat: 3.1579, lng: 101.7123 };
  var mv = { n: zh ? "谷中城 Mid Valley" : "Mid Valley Megamall", lat: 3.1176, lng: 101.6775 };
  var trx = { n: zh ? "TRX 敦拉萨国际贸易中心" : "TRX (Tun Razak Exchange)", lat: 3.142, lng: 101.719 };
  var bangsar = { n: zh ? "孟沙 Bangsar" : "Bangsar", lat: 3.13, lng: 101.6705 };
  function ago(min) { return new Date(Date.now() - min * 60000).toISOString(); }
  function b64(o) { return btoa(JSON.stringify(o)).replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_"); }
  var exp = Math.floor(Date.now() / 1000) + 86400;
  var user = { id: me, aud: "authenticated", role: "authenticated", email: "demo@example.com", app_metadata: {}, user_metadata: {}, created_at: ago(9999) };
  localStorage.setItem("sb-" + REF + "-auth-token", JSON.stringify({
    access_token: b64({ alg: "none", typ: "JWT" }) + "." + b64({ sub: me, role: "authenticated", exp: exp }) + ".demo",
    token_type: "bearer", expires_in: 86400, expires_at: exp, refresh_token: "demo", user: user
  }));
  localStorage.setItem("caocao.lang", zh ? "zh" : "en");
  try { sessionStorage.removeItem("caocao.lang"); } catch (e) {}

  function ride(over) {
    var r = {
      id: R, passenger_id: P, passenger_name: PN, driver_id: D, driver_name: DN, driver_car: CAR, driver_plate: PLATE,
      pickup_name: sentral.n, pickup_lat: sentral.lat, pickup_lng: sentral.lng, dest_name: klcc.n, dest_lat: klcc.lat, dest_lng: klcc.lng,
      vehicle_type: "std", distance_km: 9.1, duration_min: 14, fare: 17.6, tip: 0, payment_method: "cash", status: "accepted",
      scheduled_for: null, rating: null, created_at: ago(4), accepted_at: ago(1), completed_at: null, driver_lat: null, driver_lng: null, driver_loc_at: null,
      company_percent: 5, discount: 0, promo_code: null, fee_due: 0, cancel_fee: 0, fee_settled: true, cancelled_by: null, share_token: null,
      credit_used: 0, paid_online: 0, desk: false, guest_name: null, toll: 0, toll_credit: 0, toll_ok: true, arrived_at: null, started_at: null,
      wait_fee: 0, wait_credit: 0, far_km: 0, far_fee: 0, far_credit: 0, peak: 1
    };
    for (var k in over) r[k] = over[k];
    return r;
  }
  var car = { coming: [3.12895, 101.68335], chat: [3.12895, 101.68335], trip: [3.14457, 101.69328] }[scene] || [3.1306, 101.6851];
  function active() {
    if (film) return F.ride ? [F.ride] : [];
    if (scene === "coming" || scene === "chat") return [ride({ driver_lat: car[0], driver_lng: car[1], driver_loc_at: new Date().toISOString() })];
    if (scene === "trip") return [ride({ status: "in_trip", accepted_at: ago(14), arrived_at: ago(9), started_at: ago(8), driver_lat: car[0], driver_lng: car[1], driver_loc_at: new Date().toISOString() })];
    if (scene === "djob") return [ride({ driver_lat: car[0], driver_lng: car[1], driver_loc_at: new Date().toISOString() })];
    return [];
  }
  function past() {
    if (scene !== "home" && scene !== "dearn" && scene !== "trips") return [];
    var at = [55, 130, 215, 1500, 1620, 2900], legs = [[sentral, klcc, 17.6, 9.1], [mv, bangsar, 8.4, 2.6], [trx, sentral, 12.3, 5.1], [bangsar, klcc, 16.2, 7.8], [klcc, mv, 18.7, 9.2], [sentral, trx, 12.3, 5.1]];
    return legs.map(function (l, i) {
      return ride({ id: R.slice(0, -1) + (i + 2), status: "completed", rating: 5, pickup_name: l[0].n, pickup_lat: l[0].lat, pickup_lng: l[0].lng, dest_name: l[1].n, dest_lat: l[1].lat, dest_lng: l[1].lng,
        fare: l[2], distance_km: l[3], created_at: ago(at[i]), completed_at: ago(at[i] - 20), passenger_name: [PN, zh ? "阿明" : "Sam", zh ? "美玲" : "Mia"][i % 3], payment_method: i % 2 ? "online" : "cash", paid_online: i % 2 ? l[2] : 0 });
    });
  }
  function chat() {
    if (scene !== "chat") return [];
    var a = zh ? [["d", "您好，我快到了。"], ["p", "好的，我在一楼的 B 出口。"], ["d", "收到，我开白色轿车。"], ["p", "看到您了，谢谢！"]]
               : [["d", "Hi, I'm almost there."], ["p", "Great. I'm at Exit B, ground floor."], ["d", "Got it. I'm in a white sedan."], ["p", "I can see you. Thanks!"]];
    return a.map(function (m, i) { return { id: i + 1, ride_id: R, sender_id: m[0] === "d" ? D : P, body: m[1], photo: null, created_at: ago(5 - i) }; }).reverse();
  }
  var FARES = { id: 1, start_fare: 5, per_km: 1, per_minute: 0.25, minimum_fare: 5, six_seater_times: 2, premium_times: 2.5, company_percent: 5, cancel_fee: 3, cancel_free_min: 3, offer_seconds: 20, online_pay: true, online_min: 10,
    toll_max: 50, wait_free_min: 5, wait_per_min: 0.5, wait_max: 15, noshow_min: 10, far_free_km: 5, far_per_km: 0.5, far_max_km: 75, peak_on: false, peak_times: 1.3, peak_days: "123456" };
  var DRIVER = { id: D, car_model: CAR, plate: PLATE, is_online: true, approved: true, car_class: "std", docs_status: "ok", paused_until: null, face_at: ago(9000), created_at: ago(9999) };
  if (film) DRIVER.is_online = false;
  var offerEnds = 0;
  function offers() {
    if (scene !== "doffer" && !(film && F.offer && !F.ride)) return [];
    if (!offerEnds) offerEnds = Date.now() + 21000;
    return [ride({ status: "requested", driver_id: null, driver_name: null, driver_car: null, driver_plate: null, accepted_at: null, offered_to: D, offer_expires: "demo", left: Math.max(14, Math.ceil((offerEnds - Date.now()) / 1000)), far_km: 0.5, far_fee: 0 })];
  }
  var RPC = {
    vehicle_types_available: function () { return ["std", "lux", "xl"]; }, session_alive: function () { return true; }, is_desk: function () { return false; }, my_credit: function () { return 0; },
    claim_device: function () { return null; }, push_save_app: function () { return true; }, call_poll: function () { return []; },
    driver_poll: function () { return { offers: offers(), paused_until: null, online: film ? F.online : true, seconds: 20, rate: { offers: 10, accepted: 10 } }; },
    accept_ride: function () { F.offer = false; F.ride = ride({ accepted_at: new Date().toISOString() }); return F.ride; },
    driver_statement: function () { return { spans: { today: { net: 36.38, rides: 3 }, week: { net: 412.3, rides: 28 }, month: { net: 986.4, rides: 67 } }, owed: 0, paid: 96.4, payments: [] }; }
  };
  function answer(url, init, headers) {
    if (film && init && init.method === "PATCH" && url.indexOf("/drivers") > 0) DRIVER.is_online = F.online = JSON.parse(init.body).is_online;
    if (film && init && init.method === "POST" && /\/rest\/v1\/rides/.test(url)) {
      F.ride = ride({ status: "requested", driver_id: null, driver_name: null, driver_car: null, driver_plate: null, accepted_at: null, created_at: new Date().toISOString() });
      try { var b = JSON.parse(init.body); b = b[0] || b; if (b.fare) F.ride.fare = b.fare; if (b.payment_method) F.ride.payment_method = b.payment_method; } catch (e) {}
      return F.ride;
    }
    var u = new URL(url), p = u.pathname, q = u.searchParams, one = /pgrst\.object/.test(String(headers.get("accept") || "")), rows = null, f;
    if (p.indexOf("/rest/v1/rpc/") === 0) { f = RPC[p.slice(13)]; return f ? f() : null; }
    if (p.indexOf("/auth/v1/user") === 0) return user;
    if (p.indexOf("/rest/v1/profiles") === 0) rows = [{ id: me, full_name: driver ? DN : PN, phone: null, role: driver ? "driver" : "passenger", created_at: ago(9999) }];
    else if (p.indexOf("/rest/v1/drivers") === 0) rows = [DRIVER];
    else if (p.indexOf("/rest/v1/fares") === 0) rows = [FARES];
    else if (p.indexOf("/rest/v1/messages") === 0) rows = chat();
    else if (p.indexOf("/rest/v1/rides") === 0) {
      var st = q.get("status") || "";
      if (q.get("fee_settled")) rows = [];
      else if (/completed/.test(st)) rows = past();
      else if (/requested|accepted/.test(st)) rows = active();
      else if (q.get("id")) rows = active();
      else rows = past();
    } else rows = [];
    return one ? rows[0] || null : rows;
  }
  var real = window.fetch.bind(window);
  window.fetch = function (input, init) {
    var url = typeof input === "string" ? input : input && input.url ? input.url : String(input);
    if (url.indexOf(HOST) < 0) return real(input, init);
    var h = new Headers((init && init.headers) || (input && input.headers) || {}), body;
    if (url.indexOf("/storage/") > 0) return Promise.resolve(new Response('{"message":"none"}', { status: 404, headers: { "Content-Type": "application/json" } }));
    if (url.indexOf("/functions/") > 0) return Promise.resolve(new Response("{}", { status: 200, headers: { "Content-Type": "application/json" } }));
    body = answer(url, init, h);
    return Promise.resolve(new Response(JSON.stringify(body === undefined ? null : body), { status: 200, headers: { "Content-Type": "application/json" } }));
  };
  /* the live feed of the database: stays quiet */
  var WS = window.WebSocket;
  function Quiet() { var s = this; s.readyState = 0; s.close = function () { s.readyState = 3; }; s.send = function () {}; s.addEventListener = s.removeEventListener = function () {}; }
  window.WebSocket = function (url, protocols) { return String(url).indexOf(HOST) >= 0 ? new Quiet() : protocols === undefined ? new WS(url) : new WS(url, protocols); };
  window.WebSocket.CONNECTING = 0; window.WebSocket.OPEN = 1; window.WebSocket.CLOSING = 2; window.WebSocket.CLOSED = 3;
  /* the app's own services would call the real database: here the page gets a stand-in that only says all is well */
  if (!film) window.CaocaoNative = {
    version: function () { return 7; }, platform: function () { return "android"; }, store: function () { return "play"; },
    locationKind: function () { return "fine"; }, canNotify: function () { return true; }, openAppSettings: function () {},
    startRide: function () {}, stopRide: function () {}, startWatch: function () {}, stopWatch: function () {}, share: function () {},
    watchStatus: function () { return '{"running":false}'; }, keepScreenOn: function () {},
    status: function () { return driver && scene === "djob" ? '{"running":true,"perm":true,"runFor":60000,"fixAge":900,"acc":5,"okAge":900,"failFor":0}' : '{"running":false,"perm":true}'; }
  };
  window.__demo = scene;
})();
