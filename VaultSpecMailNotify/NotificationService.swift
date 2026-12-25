import UserNotifications

/// Opens a new-mail push on the phone. The push carries only the message's sealed row (its wrapped key and sealed
/// summary); with the notification grant (see NotifyGrant) this unwraps the key, reads who it's from and the
/// subject, and sorts it with your rules. Mail in a section that doesn't alert is delivered quietly. Without the
/// grant, or if anything doesn't open, the push stays as it came: "New mail", with nothing about the message.
final class NotificationService: UNNotificationServiceExtension {
    private var handler: ((UNNotificationContent) -> Void)?
    private var fallback: UNMutableNotificationContent?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        handler = contentHandler
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else { return contentHandler(request.content) }
        fallback = content
        guard let raw = request.content.userInfo["vsm"],
              let data = try? JSONSerialization.data(withJSONObject: raw),
              let row = try? JSON.parse(data),
              let grant = NotifyGrant.load(),
              let shown = NewMailNotice.open(row, grant: grant)
        else { return contentHandler(content) }
        content.title = shown.title
        content.body = shown.body
        content.threadIdentifier = shown.sectionId
        content.userInfo = ["id": shown.id]
        if shown.quiet {
            content.interruptionLevel = .passive
            content.sound = nil
        }
        contentHandler(content)
    }

    override func serviceExtensionTimeWillExpire() {
        if let handler, let fallback { handler(fallback) }
    }
}
