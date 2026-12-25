import BackgroundTasks
import Foundation
import Observation
import UIKit
import UserNotifications
import VaultSpecAccount

/// New-mail notifications for one account on this device: off until turned on in Settings, then Primary alerts and
/// the other sections arrive quietly, unless chosen otherwise. Kept on this device only.
@Observable
final class NotifySettings {
    let accountId: String
    private(set) var on: Bool
    private(set) var sections: Set<String>
    /// iOS has notifications for VaultSpec Mail turned off.
    var deniedBySystem = false

    private var onKey: String { "notify.on.\(accountId)" }
    private var sectionsKey: String { "notify.sections.\(accountId)" }

    init(accountId: String) {
        self.accountId = accountId
        on = UserDefaults.standard.bool(forKey: "notify.on.\(accountId)")
        sections = Set(UserDefaults.standard.stringArray(forKey: "notify.sections.\(accountId)") ?? ["primary"])
    }

    func set(on value: Bool) {
        on = value
        UserDefaults.standard.set(value, forKey: onKey)
    }

    func set(_ section: String, alerts: Bool) {
        if alerts { sections.insert(section) } else { sections.remove(section) }
        UserDefaults.standard.set(Array(sections).sorted(), forKey: sectionsKey)
    }

    /// Where background checks start: the last message this device has seen.
    static func cursor(_ accountId: String) -> Int { UserDefaults.standard.integer(forKey: "notify.cursor.\(accountId)") }
    static func setCursor(_ accountId: String, _ value: Int) { UserDefaults.standard.set(value, forKey: "notify.cursor.\(accountId)") }

    /// Signing out: the choices, the grant and anything already shown go.
    static func erase(_ accountId: String) {
        for key in ["notify.on.", "notify.sections.", "notify.cursor."] { UserDefaults.standard.removeObject(forKey: key + accountId) }
        NotifyGrant.delete()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: BackgroundCheck.id)
    }
}

/// The device token Apple gives this install for pushes. It reaches the Mail server once the server takes device
/// tokens (with Android's notifications); until then it is only kept here.
enum PushToken {
    private static let key = "push.token"
    static var current: String? { UserDefaults.standard.string(forKey: key) }
    static func set(_ token: Data) { UserDefaults.standard.set(token.map { String(format: "%02x", $0) }.joined(), forKey: key) }
}

/// A notification tapped: the message to open once the mailbox is on screen.
@Observable
final class NotificationRoute {
    static let shared = NotificationRoute()
    var open: String?
}

/// Pushes and taps reach the app here.
final class MailAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        BackgroundCheck.register()
        #if DEBUG
        // Testing on a simulator, where pushes skip the extension and iOS won't schedule refreshes: -checkMailNow YES
        if UserDefaults.standard.bool(forKey: "checkMailNow") { Task { await BackgroundCheck.run() } }
        #endif
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushToken.set(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {}

    /// While Mail is open the mailbox shows new mail itself: only Notification Center gets it.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.content.userInfo["id"] as? String
            ?? (response.notification.request.content.userInfo["vsm"] as? [String: Any])?["id"] as? String
        guard let id else { return }
        await MainActor.run { NotificationRoute.shared.open = id }
    }
}

/// The fallback when a push is late or missing: iOS wakes Mail now and then, and new mail since the last look is
/// opened with the grant and shown the same way the extension shows a push.
enum BackgroundCheck {
    static let id = "com.vaultspec.mail.check"

    /// The open mailbox's session, when there is one: a background check uses it rather than renewing on its own.
    nonisolated(unsafe) static weak var live: MailSession?

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { task in
            let work = Task { @MainActor in
                await run()
                schedule()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func schedule() {
        guard NotifyGrant.load() != nil else { return }
        let request = BGAppRefreshTaskRequest(identifier: id)
        request.earliestBeginDate = .now.addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func run() async {
        guard let grant = NotifyGrant.load() else { return }
        let api: MailApi
        if let live {
            api = live.api
        } else {
            let device = Device()
            guard let refresh = device.loadRefreshToken() else { return }
            let accounts = AccountClient(baseURL: AccountModel.cloudBase, app: "mail", device: "ios")
            guard var session = try? await accounts.refresh(AccountSession(accessToken: "", refreshToken: refresh)) else { return }
            device.saveRefreshToken(session.refreshToken)
            api = MailApi(baseURL: AccountModel.mailBase, session: { session }, renew: { old in
                session = try await accounts.refresh(old)
                device.saveRefreshToken(session.refreshToken)
                return session
            })
        }
        var cursor = NotifySettings.cursor(grant.accountId)
        let shown = Set(await UNUserNotificationCenter.current().deliveredNotifications().map(\.request.identifier))
        for _ in 0..<5 {
            guard let page = try? await api.json("GET", "/v1/messages?after=\(cursor)&limit=100") else { return }
            for row in page["messages"]?.array ?? [] {
                guard let notice = NewMailNotice.open(row, grant: grant), !shown.contains(notice.id) else { continue }
                await post(notice)
            }
            cursor = page["cursor"]?.int ?? cursor
            NotifySettings.setCursor(grant.accountId, cursor)
            if page["more"]?.bool != true { return }
        }
    }

    static func post(_ n: NewMailNotice.Shown) async {
        let content = UNMutableNotificationContent()
        content.title = n.title
        content.body = n.body
        content.threadIdentifier = n.sectionId
        content.userInfo = ["id": n.id]
        content.interruptionLevel = n.quiet ? .passive : .active
        if !n.quiet { content.sound = .default }
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: n.id, content: content, trigger: nil))
    }
}
