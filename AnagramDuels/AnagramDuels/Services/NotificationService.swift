import Foundation
import UIKit
import UserNotifications

/// Permission for push notifications, and this device's push address.
final class NotificationService {
    private let api: GameAPI
    private let defaults: UserDefaults

    init(api: GameAPI, defaults: UserDefaults = .standard) {
        self.api = api
        self.defaults = defaults
    }

    /// Asks the first time. After that iOS returns the earlier answer.
    @discardableResult
    func requestPermission() async -> Bool {
        let options: UNAuthorizationOptions = [.alert, .sound, .badge]
        let isGranted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: options)) ?? false
        if isGranted { UIApplication.shared.registerForRemoteNotifications() }
        return isGranted
    }

    /// Push addresses can change, so refresh ours at every launch if we may.
    func refreshRegistration() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if settings.authorizationStatus == .authorized {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func didRegister(deviceToken: Data) async {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        defaults.set(token, forKey: AppConfig.StorageKey.deviceToken)
        // If this fails, the next launch tries again.
        try? await api.registerDevice(token: token)
    }

    /// Call before signing out, so the next player doesn't get this player's messages.
    func unregister() async {
        guard let token = defaults.string(forKey: AppConfig.StorageKey.deviceToken) else { return }
        try? await api.unregisterDevice(token: token)
        defaults.removeObject(forKey: AppConfig.StorageKey.deviceToken)
    }
}
