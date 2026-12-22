import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    /// One screen for the life of the app, so the website stays open however often the iPhone rebuilds the window.
    static let screen = WebViewController()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        PushAlerts.shared.start()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushAlerts.shared.gotAddress(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushAlerts.shared.noAddress(error)
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let setup = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        setup.delegateClass = SceneDelegate.self
        return setup
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: windowScene)
        w.backgroundColor = WebViewController.background
        w.rootViewController = AppDelegate.screen
        w.makeKeyAndVisible()
        window = w
    }
}
