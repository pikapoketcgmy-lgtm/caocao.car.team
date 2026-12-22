import CoreLocation
import XCTest

/// Runs the test build on a simulated iPhone and checks the things that matter.
///
///   A. The app opens the website; the page can reach the app's helper (CaocaoNative); the iPhone asks the
///      driver for location and the page's own GPS works once allowed; sharing keeps reading GPS and calling
///      the database with the app out of sight; the app asks the page for a fresh login when the database
///      refuses the old one; the page can stop the sharing; other links open in Safari.
///   B. When the iPhone closes the web page to free memory, the app opens it again, and a ride that is being
///      shared carries on meanwhile.
///   C. When the driver does not allow location, the page is told so and nothing is shared.
///   D. Sharing carries on with the phone locked.
///   E. The page can have the iPhone ask about alerts, and an alert shows with the app out of sight and with the phone locked.
///
/// There is no real driver login here, so the database answers "not allowed" (401). That still proves the whole path.
/// The tests talk to the app through small files in a folder (see TestHook.swift in the app) and write what
/// they find to report.txt in the same folder. ios/ci/simulator-test.sh runs them one after another.
final class DriverAppUITests: XCTestCase {
    private let folder = ProcessInfo.processInfo.environment["CAOCAO_TEST_DIR"] ?? "/tmp/caocao-ios-test"
    private let site = "caocaocarteam.com/"
    private let ride = "00000000-0000-4000-8000-000000000001"
    private let key = "sb_publishable_cfkopJTYzWNrPkUXplfdcQ_WxSgBgwy"
    private let refused = "position not saved (401)"
    private var problems = 0
    private var questions = 0

    private var startSharing: String {
        return "CaocaoNative.startRide(JSON.stringify({token:'not-a-real-login',key:'" + key + "',ride:'" + ride + "',title:'Test ride',text:'Sharing test'})); 'asked'"
    }

    // MARK: - Notes

    private func line(_ text: String) {
        print(text)
        guard let data = (text + "\n").data(using: .utf8) else { return }
        let path = folder + "/report.txt"
        if let file = FileHandle(forWritingAtPath: path) {
            file.seekToEndOfFile()
            file.write(data)
            file.closeFile()
        } else {
            FileManager.default.createFile(atPath: path, contents: data, attributes: nil)
        }
    }

    private func say(_ text: String) {
        line("")
        line("=== " + text)
    }

    private func bad(_ text: String) {
        problems += 1
        line("PROBLEM: " + text)
    }

    private func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    private func begin(_ title: String) {
        continueAfterFailure = true
        let files = FileManager.default
        try? files.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: nil)
        for old in (try? files.contentsOfDirectory(atPath: folder)) ?? [] where old.hasPrefix("out-") || old.hasPrefix("cmd.") || old.hasPrefix("kill-page") {
            try? files.removeItem(atPath: folder + "/" + old)
        }
        line("")
        line("################ " + title)
    }

    private func finish() {
        say("RESULT: \(problems) problem(s)")
        XCTAssertEqual(problems, 0, "see report.txt")
    }

    // MARK: - Talking to the app

    /// Puts a question to the app and waits for its answer. `kind` is "page" (run this in the web page) or "app".
    private func ask(_ kind: String, _ what: String, wait: TimeInterval) -> String {
        questions += 1
        let id = String(questions), files = FileManager.default
        let draft = folder + "/cmd.tmp", question = folder + "/cmd.txt", answer = folder + "/out-" + id + ".txt"
        try? files.removeItem(atPath: question)
        try? (id + "\n" + kind + "\n" + what).write(toFile: draft, atomically: false, encoding: .utf8)
        try? files.moveItem(atPath: draft, toPath: question)
        let until = Date().addingTimeInterval(wait)
        while Date() < until {
            if let data = files.contents(atPath: answer) {
                try? files.removeItem(atPath: answer)
                return String(data: data, encoding: .utf8) ?? "UNREADABLE ANSWER"
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        try? files.removeItem(atPath: question)
        return "NO ANSWER"
    }

    private func page(_ js: String, wait: TimeInterval = 20) -> String {
        return ask("page", js, wait: wait)
    }

    private func app(_ question: String) -> String {
        return ask("app", question, wait: 10)
    }

    /// How many times this text is in the app's own notes.
    private func count(_ text: String) -> Int {
        guard let data = FileManager.default.contents(atPath: folder + "/log.txt"), let log = String(data: data, encoding: .utf8) else { return 0 }
        return log.components(separatedBy: text).count - 1
    }

    /// Database calls the app has finished so far, whatever the answer was (or even with no answer).
    private func calls() -> Int {
        return count("position not saved (") + count("position saved")
    }

    /// Waits until something is true, looking twice a second. Says whether it became true in time.
    private func wait(upTo seconds: TimeInterval, for done: () -> Bool) -> Bool {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            if done() { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return done()
    }

    /// A number out of the app's status, such as how old the newest GPS position is.
    private func number(_ name: String, in status: String) -> Int? {
        guard let from = status.range(of: "\"" + name + "\":") else { return nil }
        let digits = status[from.upperBound...].prefix { $0 == "-" || $0.isNumber }
        return Int(digits)
    }

    /// Checks that sharing kept going over a stretch: more database calls, and GPS positions still arriving.
    private func stillSharing(_ situation: String, callsBefore: Int, status: String) {
        let now = calls()
        line("database calls " + situation + ": \(callsBefore) -> \(now)")
        line("status " + situation + ": " + status)
        if now < callsBefore + 2 {
            bad("sharing slowed down or stopped " + situation + " (\(callsBefore) -> \(now) database calls)")
        }
        if !status.contains("\"running\":true") {
            bad("sharing is no longer running " + situation)
        }
        if let age = number("fixAge", in: status), age >= 0, age < 8000 {
            line("newest GPS position: \(age) ms old")
        } else {
            bad("GPS positions stopped arriving " + situation)
        }
    }

    /// Waits until the website is fully open in the app, with the app's helper in place. Gives back what the page reports.
    private func waitForSite(mark: String = "undefined") -> String {
        let want = mark + " | complete | https://" + site + " | object"
        var seen = ""
        for _ in 0..<40 {
            seen = page("String(window.__mark) + ' | ' + document.readyState + ' | ' + location.href + ' | ' + typeof CaocaoNative", wait: 3)
            if seen == want { break }
            pause(2)
        }
        pause(3)
        return seen
    }

    private func isOpen(_ seen: String) -> Bool {
        return seen == "undefined | complete | https://" + site + " | object"
    }

    /// Has the test's helper on the Mac close the web page's own process, the way an iPhone does when it needs memory.
    private func closePage() -> Bool {
        let files = FileManager.default, done = folder + "/kill-page-done"
        try? files.removeItem(atPath: done)
        files.createFile(atPath: folder + "/kill-page", contents: Data(), attributes: nil)
        let until = Date().addingTimeInterval(15)
        while Date() < until {
            if let data = files.contents(atPath: done) {
                line("closed the page's process: " + (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
                return true
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    @MainActor
    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder + "/" + name + ".png"))
    }

    @MainActor
    private func move(_ lat: Double, _ lng: Double) {
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: lat, longitude: lng))
    }

    /// Eight new positions, three seconds apart.
    @MainActor
    private func drive(from start: Double) {
        for i in 1...8 {
            move(start + Double(i) / 1000, 101.69 + Double(i) / 1000)
            pause(3)
        }
    }

    @MainActor
    private func open(_ driverApp: XCUIApplication) -> String {
        driverApp.launchEnvironment["CAOCAO_TEST_DIR"] = folder
        driverApp.launch()
        return waitForSite()
    }

    // MARK: - A. The whole path

    @MainActor
    func testA_DriverApp() throws {
        begin("A. opening the app, allowing location, sharing in front and out of sight")
        let driverApp = XCUIApplication()
        let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard")

        say("1. open the app")
        let seen = open(driverApp)
        line("page: " + seen + " | " + page("document.title + ' | ' + (document.body ? document.body.innerText.replace(/\\s+/g,' ').slice(0,120) : '')"))
        shot("shot-1-open")
        if !isOpen(seen) {
            bad("the website did not load")
        }
        line("user agent: " + page("navigator.userAgent"))

        say("1b. typing: the keyboard must not hide the box being typed in")
        let box = driverApp.webViews.textFields.firstMatch
        if box.waitForExistence(timeout: 10) {
            box.tap()
            pause(2)
            box.typeText("driver@example.com")
            pause(1)
            shot("shot-1b-typing")
            let typed = page("var f = document.querySelector('#f_email'); f.value + ' | in the box being typed in: ' + (document.activeElement === f)")
            line("typed: " + typed)
            if typed != "driver@example.com | in the box being typed in: true" {
                bad("typing into the website did not work")
            }
            // where the box and the keyboard are on the screen, in points from the top
            let keys = driverApp.keyboards.firstMatch
            if keys.exists {
                let boxAt = box.frame, keysAt = keys.frame
                line("the box is at \(Int(boxAt.minY)) to \(Int(boxAt.maxY)); the keyboard starts at \(Int(keysAt.minY))")
                if boxAt.maxY > keysAt.minY || boxAt.minY < 50 {
                    bad("the box being typed in is not in view")
                }
            } else {
                line("(this simulated iPhone showed no keyboard on screen, so there was nothing to hide the box)")
            }
            _ = page("var f = document.querySelector('#f_email'); f.value = ''; f.dispatchEvent(new Event('input', { bubbles: true })); f.blur(); 'cleared'")
            pause(2)
        } else {
            bad("no box to type in was found on the login screen")
        }

        say("2. the page can reach the app; nothing is allowed yet")
        let bridge = page("typeof CaocaoNative + ' version ' + CaocaoNative.version() + ' ' + CaocaoNative.platform() + ' ' + CaocaoNative.status()")
        line("bridge: " + bridge)
        if bridge != "object version 2 ios {\"running\":false,\"perm\":false}" {
            bad("the helper is missing or gave an unexpected answer")
        }
        let mark = page("document.documentElement.getAttribute('data-app') + ' ' + typeof window.caocaoNativeWake + ' ' + typeof CaocaoNative.startRide + ' ' + typeof CaocaoNative.status + ' ' + typeof CaocaoNative.keepScreenOn")
        line("the website inside the app: " + mark)
        if mark != "ios function function function function" {
            bad("the website did not recognise that it is inside the iPhone app")
        }
        let gps = page("String(navigator.geolocation.getCurrentPosition).indexOf('[native code]') < 0 ? 'answered by the app' : 'answered by the web view'")
        line("the page's GPS requests are: " + gps)
        if gps != "answered by the app" {
            bad("the page's GPS requests do not go through the app")
        }
        let idle = app("gps")
        line("the GPS while nothing has asked for a position: " + idle)
        if idle != "off" {
            bad("the GPS is on although nothing needs it")
        }
        _ = page("CaocaoNative.keepScreenOn(true); 'asked'")
        pause(1)
        let awake = app("screen")
        _ = page("CaocaoNative.keepScreenOn(false); 'asked'")
        pause(1)
        let rested = app("screen")
        line("the screen when the page asks to keep it on: " + awake + "; when it lets go: " + rested)
        if awake != "kept on" || rested != "may sleep" {
            bad("the page cannot keep the screen on through the app")
        }

        say("3. the page wants GPS: the iPhone asks the driver, the driver allows it")
        _ = page("navigator.geolocation.getCurrentPosition(function(p){window.__geo='ok '+p.coords.latitude.toFixed(3)},function(e){window.__geo='refused '+e.code},{enableHighAccuracy:true,timeout:25000}); 'asked'")
        let allow = phone.buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 15) {
            shot("shot-2-ask-location")
            allow.tap()
            line("tapped: Allow While Using App")
        } else {
            shot("shot-2-ask-location")
            bad("the iPhone did not ask for location")
            line("buttons on screen: " + phone.buttons.allElementsBoundByIndex.prefix(12).map { $0.label }.joined(separator: " / "))
        }
        pause(2)
        move(3.1390, 101.6869)
        var geo = ""
        _ = wait(upTo: 20) {
            geo = page("String(window.__geo)", wait: 5)
            return geo != "undefined"
        }
        line("the page's own GPS: " + geo)
        if !geo.hasPrefix("ok 3.139") {
            bad("the page did not get a position after the driver allowed it")
        }
        var status = page("CaocaoNative.status()")
        line("status: " + status)
        if status != "{\"running\":false,\"perm\":true}" {
            bad("the app does not report that location is allowed")
        }
        pause(1)
        let quiet = app("gps")
        line("the GPS once the page has its position and wants no more: " + quiet)
        if quiet != "off" {
            bad("the GPS stayed on after the page had what it asked for")
        }

        say("4. start sharing the way the page does")
        // Nobody is logged in here, so the website would rightly stop a share it knows nothing about.
        // Set its part aside for now and count how often the app asks it for a fresh login.
        line(page("window.__pageWake = window.caocaoNativeWake; window.__asked = 0; window.caocaoNativeWake = function(){ window.__asked++; }; 'website set aside for the test'"))
        let base = calls(), refusedBefore = count(refused)
        _ = page(startSharing)
        pause(2)
        move(3.1390, 101.6869)
        pause(3)
        move(3.1396, 101.6875)
        pause(4)
        status = page("CaocaoNative.status()")
        line("status in front: " + status)
        if !status.contains("\"running\":true") {
            bad("sharing did not start")
        }
        if status.contains("\"fixAge\":-1") {
            bad("no GPS position reached the sharing")
        }
        shot("shot-3-sharing")
        if app("gps") != "on" {
            bad("the GPS is not on while a ride is being shared")
        }
        // the database has no such login, so it must answer "not allowed" (401), and the app must then ask the page for a fresh login
        if !wait(upTo: 40, for: { count(refused) > refusedBefore }) {
            bad("the app's call did not reach the database, or the answer was not the expected one")
        }
        line("database calls so far: \(calls() - base), of which answered \"not allowed\": \(count(refused) - refusedBefore)")
        var askedInFront = ""
        _ = wait(upTo: 15) {
            askedInFront = page("String(window.__asked)", wait: 5)
            return (Int(askedInFront) ?? 0) >= 1
        }
        line("times the app has asked the page for a fresh login: " + askedInFront)
        if (Int(askedInFront) ?? 0) < 1 {
            bad("the app did not ask the page for a fresh login when the database refused")
        }

        say("5. another app in front (home screen), car keeps moving")
        XCUIDevice.shared.press(.home)
        pause(3)
        line("the app is now: " + app("state"))
        let front = calls()
        drive(from: 3.14)
        stillSharing("with the app out of sight", callsBefore: front, status: app("status"))
        shot("shot-4-out-of-sight")
        // For information: can the web page still run while the app is out of sight? (A real iPhone may be stricter than a simulated one.)
        line("the web page while the app is out of sight: " + page("'awake, asked ' + window.__asked + ' time(s)'", wait: 8))

        say("6. back to the app")
        driverApp.activate()
        pause(3)
        line("the app is now: " + app("state"))
        line("times the app has asked the page for a fresh login: " + page("String(window.__asked)"))

        say("7. stop")
        // the website's own rule: a share with no ride behind it (nobody is logged in) must be stopped
        _ = page("window.caocaoNativeWake = window.__pageWake; window.__pageWake(); 'website asked to look'")
        pause(3)
        status = page("CaocaoNative.status()")
        line("status after stop: " + status)
        if status != "{\"running\":false,\"perm\":true}" {
            bad("sharing did not stop")
        }
        let after = app("gps")
        line("the GPS after the stop: " + after)
        if after != "off" {
            bad("the GPS stayed on after sharing stopped")
        }
        shot("shot-5-after-stop")

        say("8. a link to anywhere else opens in the phone's browser, not here")
        _ = page("setTimeout(function(){ location.href = 'https://example.com/'; }, 100); 'asked'")
        pause(6)
        let browser = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        line("Safari: " + (browser.state == .runningForeground ? "in front" : "state \(browser.state.rawValue)"))
        if browser.state != .runningForeground {
            bad("the other link did not open in the phone's browser")
        }
        driverApp.activate()
        pause(3)
        let still = page("location.href + ' | ' + typeof window.__pageWake")
        line("the app still shows: " + still)
        if still != "https://" + site + " | function" {
            bad("the app left the company's website")
        }

        finish()
    }

    // MARK: - B. The iPhone closes the web page

    @MainActor
    func testB_PageComesBack() throws {
        begin("B. the iPhone closes the web page to free memory")
        let driverApp = XCUIApplication()
        let noticed = "the page was closed by the phone"

        say("1. with the app in front")
        var seen = open(driverApp)
        if !isOpen(seen) {
            bad("the website did not load: " + seen)
        }
        // the page keeps watching the position, as a logged-in driver's page does
        line(page("window.__mark = 'first'; navigator.geolocation.watchPosition(function(){}, function(){}); 'page marked, watching the position'"))
        pause(2)
        line("the GPS while the page watches: " + app("gps"))
        if app("gps") != "on" {
            bad("the GPS did not come on for the page's map")
        }
        var before = count(noticed)
        if !closePage() {
            bad("the test could not close the page")
        }
        seen = waitForSite()
        line("afterwards: " + seen)
        if !isOpen(seen) {
            bad("the app did not open the website again")
        }
        line("times the app noticed: \(count(noticed) - before)")
        let fresh = app("gps")
        line("the GPS for the fresh page, which has asked for nothing: " + fresh)
        if fresh != "off" {
            bad("the GPS stayed on for a page that no longer exists")
        }
        shot("shot-b1-reopened")

        say("2. while a ride is being shared, with the app out of sight")
        line(page("window.caocaoNativeWake = function(){}; window.__mark = 'second'; 'page marked, website set aside'"))
        _ = page(startSharing)
        pause(2)
        move(3.1390, 101.6869)
        pause(4)
        var status = page("CaocaoNative.status()")
        line("status in front: " + status)
        if !status.contains("\"running\":true") {
            bad("sharing did not start (location must have been allowed by test A)")
        }
        XCUIDevice.shared.press(.home)
        pause(3)
        before = count(noticed)
        if !closePage() {
            bad("the test could not close the page")
        }
        let earlier = calls()
        drive(from: 3.14)
        stillSharing("after the page was closed", callsBefore: earlier, status: app("status"))
        line("times the app noticed: \(count(noticed) - before)")

        say("3. back to the app: the website opens again")
        driverApp.activate()
        seen = waitForSite()
        line("afterwards: " + seen)
        if !isOpen(seen) {
            bad("the app did not open the website again after coming back")
        }
        // Nobody is logged in on the fresh page, so by the website's own rule it stops the share it finds running.
        // (A logged-in driver's page would find the ride and carry on sharing it.)
        pause(4)
        status = page("CaocaoNative.status()")
        line("status once the fresh page has looked: " + status)
        if status != "{\"running\":false,\"perm\":true}" {
            bad("the fresh page did not take charge of the sharing again")
        }
        shot("shot-b2-reopened")
        finish()
    }

    // MARK: - C. The driver does not allow location

    @MainActor
    func testC_LocationRefused() throws {
        begin("C. the driver does not allow location")
        let driverApp = XCUIApplication()
        let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let starts = count("sharing started")

        let seen = open(driverApp)
        if !isOpen(seen) {
            bad("the website did not load: " + seen)
        }
        var status = page("CaocaoNative.status()")
        line("status before: " + status)
        if status != "{\"running\":false,\"perm\":false}" {
            bad("location was not reset before this test")
        }
        _ = page("navigator.geolocation.getCurrentPosition(function(p){window.__geo='ok'},function(e){window.__geo='refused '+e.code},{enableHighAccuracy:true,timeout:25000}); 'asked'")
        let no = phone.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Don")).firstMatch
        if no.waitForExistence(timeout: 15) {
            line("tapped: " + no.label)
            no.tap()
        } else {
            shot("shot-c-no-question")
            bad("the iPhone did not ask for location")
        }
        pause(3)
        let geo = page("String(window.__geo)")
        line("the page's own GPS: " + geo)
        if geo != "refused 1" {
            bad("the page was not told that location is not allowed")
        }
        // asking again is refused at once, without the iPhone asking the driver a second time
        _ = page("navigator.geolocation.watchPosition(function(p){window.__geo2='ok'},function(e){window.__geo2='refused '+e.code},{enableHighAccuracy:true,timeout:25000}); 'asked'")
        pause(2)
        let again = page("String(window.__geo2)")
        line("asked again: " + again)
        if again != "refused 1" {
            bad("a second request was not refused straight away")
        }
        // and a ride cannot be shared
        _ = page(startSharing)
        pause(3)
        status = page("CaocaoNative.status()")
        line("status after the page asked to share a ride: " + status)
        if status != "{\"running\":false,\"perm\":false}" || count("sharing started") != starts {
            bad("sharing started without location being allowed")
        }
        shot("shot-c-refused")
        finish()
    }

    // MARK: - D. The phone is locked

    @MainActor
    func testD_LockedPhone() throws {
        begin("D. sharing with the phone locked")
        let driverApp = XCUIApplication()
        let seen = open(driverApp)
        if !isOpen(seen) {
            bad("the website did not load: " + seen)
        }
        line(page("window.caocaoNativeWake = function(){}; 'website set aside for the test'"))
        _ = page(startSharing)
        pause(2)
        move(3.1500, 101.7000)
        pause(4)
        let status = page("CaocaoNative.status()")
        line("status in front: " + status)
        if !status.contains("\"running\":true") {
            bad("sharing did not start (location must have been allowed by test A)")
        }
        let lock = NSSelectorFromString("pressLockButton")
        if XCUIDevice.shared.responds(to: lock) {
            _ = XCUIDevice.shared.perform(lock)
            pause(3)
            line("the app is now: " + app("state"))
            let before = calls()
            drive(from: 3.16)
            stillSharing("with the phone locked", callsBefore: before, status: app("status"))
            shot("shot-d-locked")
        } else {
            bad("this simulated iPhone cannot be locked by the test")
        }
        let state = driverApp.state
        line("the app: \(state.rawValue) (4 = in front, 3 = running out of sight, 2 = asleep, 1 = not running)")
        if state == .notRunning || state == .unknown {
            bad("the app is not running any more")
        }
        finish()
    }

    // MARK: - E. Alerts

    /// Has the test's helper on the Mac hand the simulated iPhone an alert, as Apple would.
    private func sendAlert() -> Bool {
        let files = FileManager.default, done = folder + "/send-alert-done"
        try? files.removeItem(atPath: done)
        files.createFile(atPath: folder + "/send-alert", contents: Data(), attributes: nil)
        let until = Date().addingTimeInterval(20)
        while Date() < until {
            if let data = files.contents(atPath: done) {
                line("sent an alert: " + (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
                return true
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    @MainActor
    func testE_Alerts() throws {
        begin("E. alerts with the app out of sight")
        let driverApp = XCUIApplication()
        let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let seen = open(driverApp)
        if !isOpen(seen) {
            bad("the website did not load: " + seen)
        }

        say("1. nothing is asked until the page wants it")
        var state = page("CaocaoNative.pushState()")
        line("before: " + state)
        if state != "{\"state\":\"default\",\"token\":\"\"}" {
            bad("alerts were already decided before the page asked")
        }
        _ = page("window.__told = 0; window.caocaoNativePush = function(){ window.__told++; }; CaocaoNative.pushAsk(); 'asked'")
        let allow = phone.buttons["Allow"]
        if allow.waitForExistence(timeout: 15) {
            shot("shot-e1-ask-alerts")
            allow.tap()
        } else {
            shot("shot-e1-ask-alerts")
            bad("the iPhone did not ask about alerts")
        }
        pause(4)
        state = page("CaocaoNative.pushState()")
        line("after: " + state + "; the page was told \(page("String(window.__told)")) time(s); " + app("alerts"))
        if !state.contains("\"state\":\"granted\"") {
            bad("the page does not see that alerts are allowed")
        }
        if page("String(window.__told)") == "0" {
            bad("the page was not told about the answer")
        }

        let words = phone.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Test pickup")).firstMatch

        say("2. another app in front")
        XCUIDevice.shared.press(.home)
        pause(2)
        if !sendAlert() { bad("the test could not send an alert") }
        if words.waitForExistence(timeout: 10) {
            shot("shot-e2-alert")
            words.tap()
            pause(3)
            line("after a tap on the alert the app is: " + app("state"))
            if app("state") != "active" {
                bad("a tap on the alert did not open the app")
            }
        } else {
            shot("shot-e2-alert")
            bad("the alert did not show with the app out of sight")
        }

        say("3. the app itself in front")
        driverApp.activate()
        pause(3)
        if !sendAlert() { bad("the test could not send an alert") }
        if words.waitForExistence(timeout: 10) {
            line("the alert shows over the app")
        } else {
            bad("the alert did not show with the app in front")
        }
        shot("shot-e3-in-front")
        pause(8)

        say("4. the phone locked")
        let lock = NSSelectorFromString("pressLockButton")
        if XCUIDevice.shared.responds(to: lock) {
            _ = XCUIDevice.shared.perform(lock)
            pause(3)
            if !sendAlert() { bad("the test could not send an alert") }
            if words.waitForExistence(timeout: 10) {
                line("the alert shows on the lock screen")
            } else {
                bad("the alert did not show with the phone locked")
            }
            shot("shot-e4-locked")
        } else {
            bad("this simulated iPhone cannot be locked by the test")
        }
        finish()
    }
}
