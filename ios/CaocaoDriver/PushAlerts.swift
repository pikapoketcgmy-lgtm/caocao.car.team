import UIKit
import UserNotifications

/// Alerts that reach the phone with the app out of sight or the phone locked: a new ride request for a driver,
/// "your driver has arrived" for a passenger, and the like. The company's server sends them through Apple.
///
/// The website decides when to ask, because the iPhone only lets an app ask once. This hands the page the phone's
/// address for alerts (its "token"); the page gives that to the server for the person who is logged in.
/// Everything here runs on the main thread.
final class PushAlerts: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = PushAlerts()

    /// The answer or the address has changed: the page should look again.
    var changed: (() -> Void)?

    private(set) var state = "default"      // "default" (not asked yet), "granted" or "denied": the words a browser uses
    private var token = ""
    private var trouble = ""

    /// Called once, when the app starts.
    func start() {
        UNUserNotificationCenter.current().delegate = self
        look()
    }

    /// Finds out what the person has allowed. They can change it in the iPhone's settings at any time.
    func look() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let now: String
            switch settings.authorizationStatus {
            case .notDetermined: now = "default"
            case .denied: now = "denied"
            default: now = "granted"
            }
            DispatchQueue.main.async { PushAlerts.shared.take(now) }
        }
    }

    /// Has the iPhone ask the person. If they have answered before, it does not ask again.
    func ask() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
            DispatchQueue.main.async { PushAlerts.shared.look() }
        }
    }

    /// The person is looking at the app: alerts that are still on the lock screen are old news.
    func clear() {
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    private func take(_ now: String) {
        let news = now != state
        state = now
        // the address can change, so it is asked for each time the app comes to the front
        if now == "granted" { UIApplication.shared.registerForRemoteNotifications() }
        if news {
            Log.note("alerts: " + now)
            changed?()
        }
    }

    func gotAddress(_ data: Data) {
        let text = data.map { String(format: "%02x", $0) }.joined()
        if text == token { return }
        token = text
        trouble = ""
        Log.note("alerts: the phone has an address")
        changed?()
    }

    func noAddress(_ error: Error) {
        trouble = "\((error as NSError).code)"
        Log.note("alerts: no address from Apple (\(trouble))")
    }

    /// For the page, as a small piece of JSON. A test build's address works only with Apple's test service, so it is held back.
    func status() -> String {
        #if DEBUG
        let address = ""
        #else
        let address = token
        #endif
        return "{\"state\":\"" + state + "\",\"token\":\"" + address + "\"}"
    }

    #if DEBUG
    var testStatus: String {
        return state + ", " + (token.isEmpty ? (trouble.isEmpty ? "no address yet" : "no address (\(trouble))") : "has an address")
    }
    #endif

    // MARK: - An alert arrives, or is tapped

    /// Shown and heard with the app on screen too: the page does not make a sound in every case (before the first tap
    /// after opening, or with another list open), and a request nobody hears is worse than one heard twice.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    /// A tap brings the app to the front, and the page shows the ride by itself.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        Log.note("alerts: opened from an alert")
        completionHandler()
    }
}
