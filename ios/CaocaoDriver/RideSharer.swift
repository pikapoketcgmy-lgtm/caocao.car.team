import CoreLocation
import Foundation

/// The phone's GPS, used for two things.
///
/// 1. The website's own dot on the map, while the app is on screen.
/// 2. Sharing the driver's position with the passenger for one ride. That part carries on while the phone is
///    locked or another app is in front; the iPhone shows its blue location mark while it does.
///
/// Sharing follows the same rules as the website and the Android app: a moving car is saved at most every
/// 2 seconds, a standing one is confirmed every 5 seconds, and nothing is sent once the GPS has gone silent.
/// Everything here runs on the main thread.
final class RideSharer: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    static let shared = RideSharer()

    /// Positions only ever go to the company's own database.
    private static let database = "https://wxdvzqgewrtotnxkjwkx.supabase.co"
    private static let longest: Double = 6 * 60 * 60 * 1000         // no ride lasts longer: stop by then whatever happens
    private static let giveUp: Double = 20 * 60 * 1000              // nothing saved for this long: stop
    private static let plain = Locale(identifier: "en_US_POSIX")    // numbers written with a dot, whatever the phone's language

    // Set by the screen that shows the website.
    var pageFix: ((CLLocation) -> Void)?        // a new position for the page's map
    var pageAllowed: (() -> Void)?              // the driver allows location: positions are on their way
    var pageRefused: (() -> Void)?              // the driver has not allowed location
    var needLogin: (() -> Void)?                // the login has run out, or soon will: the page should hand over a fresh one

    private struct Share {
        let ride: String, token: String, key: String
    }

    private let places = CLLocationManager()
    private let net: URLSession

    private var inBackground = false
    private var pageWants = false
    private var updating = false
    private var newest: CLLocation?
    private var newestAt: Double = 0

    // The ride being shared. `beat` is set exactly while sharing is on.
    private var beat: Timer?
    private var ride: String?, token: String?, key: String?
    private var tokenEnds: Double = 0           // when the login runs out, in seconds since 1970; 0 when unknown
    private var waiting: Share?                 // a ride to share as soon as the driver allows location
    private var turn = 0                        // goes up whenever sharing starts or stops, so late answers are ignored

    // How the sharing is going. Times are milliseconds on the phone's steady clock; 0 means never.
    private var startedAt: Double = 0, fixAt: Double = 0, okAt: Double = 0, failingSince: Double = 0
    private var lat: Double = 0, lng: Double = 0, accuracy: Double = -1
    private var sentAt: Double = 0, checkedAt: Double = 0, askedLoginAt: Double = 0, loggedAt: Double = 0
    private var sentLat: Double = 0, sentLng: Double = 0
    private var sentOnce = false, sending = false, checking = false

    private override init() {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 12
        c.waitsForConnectivity = false
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        net = URLSession(configuration: c)
        super.init()
        places.delegate = self
        places.activityType = .automotiveNavigation
        places.distanceFilter = kCLDistanceFilterNone
        places.pausesLocationUpdatesAutomatically = false
    }

    static func clock() -> Double {
        return Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000
    }

    // MARK: - Permission

    var allowed: Bool {
        let s = places.authorizationStatus
        return s == .authorizedWhenInUse || s == .authorizedAlways
    }

    private var refused: Bool {
        let s = places.authorizationStatus
        return s == .denied || s == .restricted
    }

    /// Have the iPhone ask the driver, if it has not asked yet. It only asks while the app is on screen.
    private func askDriver() {
        if places.authorizationStatus == .notDetermined && !inBackground {
            places.requestWhenInUseAuthorization()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Log.note("location permission: " + (allowed ? "allowed" : refused ? "not allowed" : "not asked yet"))
        if allowed {
            if pageWants { pageAllowed?() }
            if let w = waiting, !inBackground {
                waiting = nil
                begin(w)
            }
        } else if refused {
            waiting = nil
            if pageWants { pageRefused?() }
        }
        apply()
    }

    // MARK: - The website's own GPS

    func pageWantsPositions(_ on: Bool) {
        pageWants = on
        if on {
            if refused {
                pageRefused?()
            } else if !allowed {
                askDriver()
            } else {
                pageAllowed?()
                if let l = current { pageFix?(l) }      // a position that came in a moment ago is still the current one
            }
        }
        apply()
    }

    /// Whether the GPS is switched on at this moment.
    var gpsOn: Bool {
        return updating
    }

    /// The newest position, if it is no more than a couple of seconds old.
    var current: CLLocation? {
        guard let l = newest, RideSharer.clock() - newestAt < 2000 else { return nil }
        return l
    }

    func movedToBackground() {
        inBackground = true
        apply()
    }

    func cameToFront() {
        inBackground = false
        if let w = waiting {
            if allowed {
                waiting = nil
                begin(w)
            } else {
                askDriver()
            }
        }
        apply()
    }

    /// Switch the GPS on or off to match what is needed right now.
    private func apply() {
        let sharing = beat != nil
        let want = allowed && (sharing || (pageWants && !inBackground))
        // Only a ride keeps the GPS going with the app out of sight.
        places.allowsBackgroundLocationUpdates = sharing
        places.showsBackgroundLocationIndicator = sharing
        places.desiredAccuracy = sharing ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyBest
        if want && !updating {
            updating = true
            places.startUpdatingLocation()
        } else if !want && updating {
            updating = false
            places.stopUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0, CLLocationCoordinate2DIsValid(l.coordinate) else { return }
        if l.timestamp.timeIntervalSinceNow < -10 { return }        // a position the phone had kept from earlier: wait for a current one
        newest = l
        newestAt = RideSharer.clock()
        if beat != nil { take(l) }
        if pageWants && !inBackground { pageFix?(l) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let e = error as NSError
        if e.domain == kCLErrorDomain && e.code == CLError.Code.locationUnknown.rawValue { return }     // no position just now; the phone keeps trying
        Log.note("GPS problem \(e.code)")
    }

    // MARK: - Sharing a ride

    var running: Bool {
        return beat != nil
    }

    /// Share the driver's position for this ride. The page asks again every few seconds with a fresh login.
    func start(ride r: String, token t: String, key k: String) {
        if beat != nil && ride == r {
            // already sharing this ride: it only needed the fresh login
            token = t
            key = k
            tokenEnds = RideSharer.end(of: t)
            if !allowed { askDriver() }         // the driver's "allow once" has run out in the meantime: ask again
            return
        }
        let s = Share(ride: r, token: t, key: k)
        if !allowed {
            waiting = s
            askDriver()
            return
        }
        if inBackground {
            // an iPhone does not let sharing begin with the app out of sight; the page asks again when it is back
            Log.note("sharing could not start now: the app is not on screen")
            return
        }
        begin(s)
    }

    /// The page says there is no ride to share any more.
    func stop() {
        waiting = nil
        if beat != nil { finish("the page said so") }
    }

    private func begin(_ s: Share) {
        beat?.invalidate()
        turn += 1
        ride = s.ride
        token = s.token
        key = s.key
        tokenEnds = RideSharer.end(of: s.token)
        let now = RideSharer.clock()
        startedAt = now
        fixAt = 0
        okAt = 0
        failingSince = 0
        accuracy = -1
        sentOnce = false
        sentAt = 0
        askedLoginAt = 0
        loggedAt = 0
        checkedAt = now
        sending = false
        checking = false
        let t = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
            self?.onBeat()
        }
        RunLoop.main.add(t, forMode: .common)
        beat = t
        apply()
        Log.note("sharing started for ride " + String(s.ride.prefix(8)))
        if let l = current { take(l) }
    }

    private func finish(_ why: String) {
        beat?.invalidate()
        beat = nil
        turn += 1
        sending = false
        checking = false
        ride = nil
        token = nil
        key = nil
        tokenEnds = 0
        apply()
        Log.note("sharing stopped: " + why)
    }

    private func take(_ l: CLLocation) {
        let now = RideSharer.clock(), a = l.horizontalAccuracy
        // while good positions keep coming, ignore much rougher ones
        if fixAt != 0 && now - fixAt < 6000 && a > accuracy * 1.3 + 5 { return }
        lat = l.coordinate.latitude
        lng = l.coordinate.longitude
        accuracy = a
        fixAt = now
        send()
    }

    private func onBeat() {
        guard beat != nil else { return }
        let now = RideSharer.clock()
        if now - startedAt > RideSharer.longest || (failingSince != 0 && now - failingSince > RideSharer.giveUp) {
            finish("gave up")
            return
        }
        send()
        if now - checkedAt > 60000 {
            checkedAt = now
            checkRide()
        }
        // the login will run out within ten minutes: ask the page for a fresh one in good time
        if tokenEnds > 0 && tokenEnds - Date().timeIntervalSince1970 < 600 {
            askForLogin(now, gap: 60000)
        }
    }

    /// Saves the newest position if it is time to.
    private func send() {
        guard beat != nil, let r = ride, let t = token, let k = key, fixAt != 0, !sending else { return }
        let now = RideSharer.clock(), since = now - sentAt
        let moved = !sentOnce || CLLocation(latitude: lat, longitude: lng).distance(from: CLLocation(latitude: sentLat, longitude: sentLng)) > 5
        if sentOnce && since < 2000 { return }
        if !moved && (since < 5000 || now - fixAt > 15000) { return }
        sentOnce = true
        sentAt = now
        sentLat = lat
        sentLng = lng
        let body = String(format: "{\"p_ride_id\":\"%@\",\"p_lat\":%.7f,\"p_lng\":%.7f}", locale: RideSharer.plain, r, sentLat, sentLng)
        let mine = turn, rough = accuracy
        sending = true
        call("POST", "/rest/v1/rpc/update_ride_location", body: body, token: t, key: k) { [weak self] code, _, trouble in
            guard let me = self, me.turn == mine else { return }
            me.sending = false
            let done = RideSharer.clock()
            if code >= 200 && code < 300 {
                me.okAt = done
                me.failingSince = 0
                if me.loggedAt == 0 || done - me.loggedAt > 30000 {
                    me.loggedAt = done
                    Log.note("position saved, accurate to \(Int(rough.rounded())) m")
                }
            } else {
                if me.failingSince == 0 { me.failingSince = done }
                if code == 401 || code == 403 { me.askForLogin(done, gap: 10000) }
                // an answer from the database carries its number; no answer at all carries the phone's reason
                Log.note(code != 0 ? "position not saved (\(code))" : "position not saved (no answer, \(trouble))")
            }
        }
    }

    /// Stops the sharing once the ride is finished or cancelled. If that cannot be found out, sharing carries on.
    private func checkRide() {
        guard let r = ride, let t = token, let k = key, !checking else { return }
        let mine = turn
        checking = true
        call("GET", "/rest/v1/rides?select=status&id=eq." + r, body: nil, token: t, key: k) { [weak self] code, text, _ in
            guard let me = self, me.turn == mine else { return }
            me.checking = false
            if code == 401 || code == 403 {
                me.askForLogin(RideSharer.clock(), gap: 10000)
                return
            }
            if code != 200 { return }
            if text.contains("\"accepted\"") || text.contains("\"arrived\"") || text.contains("\"in_trip\"") { return }
            me.finish("the ride is over")
        }
    }

    private func askForLogin(_ now: Double, gap: Double) {
        if askedLoginAt != 0 && now - askedLoginAt < gap { return }
        askedLoginAt = now
        needLogin?()
    }

    /// One request to the database. Answers on the main thread with the HTTP status and what came back,
    /// or with 0 and the phone's own reason (a number such as -1001 for "took too long") when there was no answer.
    private func call(_ method: String, _ path: String, body: String?, token: String, key: String, done: @escaping (Int, String, Int) -> Void) {
        guard let url = URL(string: RideSharer.database + path) else {
            done(0, "", 0)
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = body {
            request.httpBody = body.data(using: .utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let task = net.dataTask(with: request) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0.prefix(16384), encoding: .utf8) } ?? ""
            let trouble = (error as NSError?)?.code ?? 0
            DispatchQueue.main.async {
                done(code, text, trouble)
            }
        }
        task.resume()
    }

    /// When a login runs out, read from the login itself. 0 if it does not say.
    private static func end(of token: String) -> Double {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return 0 }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let any = try? JSONSerialization.jsonObject(with: data),
              let claims = any as? [String: Any],
              let exp = claims["exp"] as? NSNumber else { return 0 }
        return exp.doubleValue
    }

    // MARK: - For the page

    /// What the page shows the driver: whether sharing is running, how fresh and accurate the GPS is, whether saving works.
    /// The same fields, in the same order, as the Android app gives.
    func status() -> String {
        let now = RideSharer.clock()
        var s = "{\"running\":" + (beat != nil ? "true" : "false") + ",\"perm\":" + (allowed ? "true" : "false")
        if beat != nil, let r = ride {
            s += ",\"ride\":\"" + r + "\""
            s += ",\"runFor\":\(Int(now - startedAt))"
            s += ",\"fixAge\":\(fixAt == 0 ? -1 : Int(now - fixAt))"
            s += String(format: ",\"acc\":%.1f", locale: RideSharer.plain, accuracy)
            s += ",\"okAge\":\(okAt == 0 ? -1 : Int(now - okAt))"
            s += ",\"failFor\":\(failingSince == 0 ? 0 : Int(now - failingSince))"
            s += String(format: ",\"lat\":%.7f,\"lng\":%.7f", locale: RideSharer.plain, lat, lng)
        }
        return s + "}"
    }
}
