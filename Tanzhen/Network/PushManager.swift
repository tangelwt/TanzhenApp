import Combine
import Foundation
import UIKit
import UserNotifications

/// 温和推送：只在收到慢信、收到同频邀请时提醒一次。
/// 无红点、不带正文、不重复催。首次装不索要权限；
/// 第一次成为同频或打开慢信页时才温和询问，拒绝不再问，设置页可开关。
@MainActor
final class PushManager: NSObject, ObservableObject {
    static let shared = PushManager()

    @Published private(set) var isEnabled = false

    private let askedKey = "tanzhen.push.asked"
    private let enabledKey = "tanzhen.push.enabled"
    private var defaults: UserDefaults { TanzhenEnvironment.defaults }

    override init() {
        super.init()
        isEnabled = defaults.bool(forKey: enabledKey)
    }

    /// 合适的时机调用（成为同频 / 打开慢信页）：没问过才问，问过不再打扰。
    func askGentlyIfNeeded() {
        guard !defaults.bool(forKey: askedKey) else {
            if isEnabled { registerForRemoteNotifications() }
            return
        }
        defaults.set(true, forKey: askedKey)
        Task {
            let granted = (try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])) ?? false
            setEnabled(granted)
        }
    }

    /// 设置页开关。
    func setEnabled(_ enabled: Bool) {
        defaults.set(true, forKey: askedKey)
        defaults.set(enabled, forKey: enabledKey)
        isEnabled = enabled
        if enabled {
            Task {
                let settings = await UNUserNotificationCenter.current().notificationSettings()
                if settings.authorizationStatus == .notDetermined {
                    let granted = (try? await UNUserNotificationCenter.current()
                        .requestAuthorization(options: [.alert, .sound])) ?? false
                    if !granted {
                        defaults.set(false, forKey: enabledKey)
                        isEnabled = false
                        return
                    }
                }
                registerForRemoteNotifications()
            }
        } else {
            Task { try? await API.shared.unregisterPushToken() }
        }
    }

    func registerForRemoteNotifications() {
        UIApplication.shared.registerForRemoteNotifications()
    }

    func didRegister(deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        Task { try? await API.shared.registerPushToken(token, environment: environment) }
    }
}

final class TanzhenAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task { @MainActor in PushManager.shared.didRegister(deviceToken: deviceToken) }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        // 静默失败：推送是锦上添花，绝不打扰用户。
    }

    /// App 在前台时不弹横幅，用户已经在里面了。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        []
    }
}
