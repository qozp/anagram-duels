import UIKit
import UserNotifications

/// Receives the push events that SwiftUI has no equivalent for. It owns the app
/// model because a tapped notification can arrive before any screen exists.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    let model = AppModel()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await model.notifications.didRegister(deviceToken: deviceToken) }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // A banner over a running game would cost the player time.
        model.activeGame == nil ? [.banner, .sound] : []
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let matchID = response.notification.request.content.userInfo["match_id"] as? String
        if let matchID = matchID.flatMap(UUID.init(uuidString:)) {
            model.openDuel(matchID)
        }
    }
}
