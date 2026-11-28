import CoreLocation
import XCTest

/// Runs the test build on a simulated iPhone and checks the things that matter:
///   1. the app opens the website,
///   2. the page can reach the app's helper (CaocaoNative),
///   3. the iPhone asks the driver for location, and the page's own GPS works once allowed,
///   4. sharing keeps reading GPS and calling the database with the app out of sight, and with the phone locked,
///   5. the app asks the page for a fresh login when the database refuses the old one, and the page can stop the sharing.
/// It has no real driver login, so the database answers "not allowed" (401). That still proves the whole path.
///
/// The test talks to the app through small files in a folder (see TestHook.swift in the app) and writes
/// what it finds to report.txt in the same folder.
final class DriverAppUITests: XCTestCase {
    private let folder = ProcessInfo.processInfo.environment["CAOCAO_TEST_DIR"] ?? "/tmp/caocao-ios-test"
    private let site = "pikapoketcgmy-lgtm.github.io/caocao.car.team/"
    private let ride = "00000000-0000-4000-8000-000000000001"
    private let key = "sb_publishable_cfkopJTYzWNrPkUXplfdcQ_WxSgBgwy"
    private var problems = 0
    private var questions = 0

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

    // MARK: - The test

    @MainActor
    func testDriverApp() throws {
        continueAfterFailure = true
        let files = FileManager.default
        try? files.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: nil)
        for old in (try? files.contentsOfDirectory(atPath: folder)) ?? [] {
            try? files.removeItem(atPath: folder + "/" + old)
        }

        let driverApp = XCUIApplication()
        let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let saved = "position not saved (401)"

        func shot(_ name: String) {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder + "/" + name + ".png"))
        }
        func move(_ lat: Double, _ lng: Double) {
            XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: lat, longitude: lng))
        }
        func drive(from start: Double) {
            for i in 1...5 {
                move(start + Double(i) / 1000, 101.69 + Double(i) / 1000)
                pause(3)
            }
        }
        let startSharing = "CaocaoNative.startRide(JSON.stringify({token:'not-a-real-login',key:'" + key + "',ride:'" + ride + "',title:'Test ride',text:'Sharing test'})); 'asked'"

        say("1. open the app")
        driverApp.launchEnvironment["CAOCAO_TEST_DIR"] = folder
        driverApp.launch()
        var where_ = ""
        for _ in 0..<40 {
            where_ = page("document.readyState + ' | ' + location.href + ' | ' + document.title + ' | ' + (document.body ? document.body.innerText.replace(/\\s+/g,' ').slice(0,160) : '')", wait: 3)
            if where_.hasPrefix("complete") && where_.contains(site) { break }
            pause(2)
        }
        pause(3)
        line("page: " + where_)
        shot("shot-1-open")
        if !(where_.hasPrefix("complete") && where_.contains(site)) {
            bad("the website did not load")
        }
        line("user agent: " + page("navigator.userAgent"))

        say("2. the page can reach the app; nothing is allowed yet")
        let bridge = page("typeof CaocaoNative + ' version ' + CaocaoNative.version() + ' ' + CaocaoNative.platform() + ' ' + CaocaoNative.status()")
        line("bridge: " + bridge)
        if bridge != "object version 1 ios {\"running\":false,\"perm\":false}" {
            bad("the helper is missing or gave an unexpected answer")
        }
        let mark = page("document.documentElement.getAttribute('data-app') + ' ' + typeof window.caocaoNativeWake + ' ' + typeof CaocaoNative.startRide + ' ' + typeof CaocaoNative.status + ' ' + typeof CaocaoNative.keepScreenOn")
        line("the website inside the app: " + mark)
        if mark != "ios function function function function" && mark != "android function function function function" {
            bad("the website did not recognise that it is inside the app")
        }
        let gps = page("String(navigator.geolocation.getCurrentPosition).indexOf('[native code]') < 0 ? 'answered by the app' : 'answered by the web view'")
        line("the page's GPS requests are: " + gps)
        if gps != "answered by the app" {
            bad("the page's GPS requests do not go through the app")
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
        pause(5)
        let geo = page("String(window.__geo)")
        line("the page's own GPS: " + geo)
        if !geo.hasPrefix("ok 3.139") {
            bad("the page did not get a position after the driver allowed it")
        }
        var status = page("CaocaoNative.status()")
        line("status: " + status)
        if status != "{\"running\":false,\"perm\":true}" {
            bad("the app does not report that location is allowed")
        }

        say("4. start sharing the way the page does")
        // Nobody is logged in here, so the website would rightly stop a share it knows nothing about.
        // Set its part aside for now and count how often the app asks it for a fresh login.
        line(page("window.__pageWake = window.caocaoNativeWake; window.__asked = 0; window.caocaoNativeWake = function(){ window.__asked++; }; 'website set aside for the test'"))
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
        let front = count(saved)
        line("database calls so far: \(front)")
        if front < 1 {
            bad("the app did not call the database")
        }
        let askedInFront = page("String(window.__asked)")
        line("times the app has asked the page for a fresh login: " + askedInFront)
        if (Int(askedInFront) ?? 0) < 1 {
            bad("the app did not ask the page for a fresh login when the database refused")
        }

        say("5. another app in front (home screen), car keeps moving")
        XCUIDevice.shared.press(.home)
        pause(3)
        line("the app is now: " + app("state"))
        drive(from: 3.14)
        let back = count(saved)
        line("database calls so far: \(back)")
        if back < front + 3 {
            bad("sharing slowed down or stopped with the app out of sight (\(front) -> \(back))")
        }
        line("status out of sight: " + app("status"))
        shot("shot-4-out-of-sight")
        // For information: can the web page still run while the app is out of sight?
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
        shot("shot-5-after-stop")

        say("8. share again, then lock the phone")
        _ = page("window.caocaoNativeWake = function(){}; 'website set aside again'")
        _ = page(startSharing)
        pause(2)
        move(3.1500, 101.7000)
        pause(4)
        status = page("CaocaoNative.status()")
        line("status in front: " + status)
        if !status.contains("\"running\":true") {
            bad("sharing did not start the second time")
        }
        let before = count(saved)
        let lock = NSSelectorFromString("pressLockButton")
        if XCUIDevice.shared.responds(to: lock) {
            _ = XCUIDevice.shared.perform(lock)
            pause(3)
            line("the app is now: " + app("state"))
            drive(from: 3.16)
            let locked = count(saved)
            line("database calls while locked: \(before) -> \(locked)")
            if locked < before + 3 {
                bad("sharing slowed down or stopped with the phone locked (\(before) -> \(locked))")
            }
            line("status with the phone locked: " + app("status"))
            shot("shot-6-locked")
        } else {
            line("this simulated iPhone cannot be locked by the test; skipped")
        }

        say("9. the app is still running")
        let state = driverApp.state
        line("state: \(state.rawValue) (4 = in front, 3 = running out of sight, 2 = asleep, 1 = not running)")
        if state == .notRunning || state == .unknown {
            bad("the app is not running any more")
        }

        say("RESULT: \(problems) problem(s)")
        XCTAssertEqual(problems, 0, "see report.txt")
    }
}
