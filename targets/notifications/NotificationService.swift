import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(_ request: UNNotificationRequest, withContentHandler finish: @escaping (UNNotificationContent) -> Void) {
        guard let raw = request.content.userInfo["sealed"],
              let content = request.content.mutableCopy() as? UNMutableNotificationContent else { finish(request.content); return }
        // Synchronous and offline. On timeout iOS still has the original generic alert.
        defer { finish(content) }
        content.title = "New notification"
        content.body = "Open Kinwall to read it."
        guard let data = try? JSONSerialization.data(withJSONObject: raw, options: .fragmentsAllowed),
              let box = try? JSONDecoder().decode(PushBox.self, from: data),
              let message = try? PushStore.open(box), message.type == "alert",
              let title = message.title, let body = message.body, let url = message.url else { return }
        if PushStore.repeated(message.id) {
            content.sound = nil
            content.interruptionLevel = .passive
            return
        }
        content.title = title
        content.body = body
        content.userInfo["body"] = ["url": url, "server": message.server]
        if message.urgent { content.interruptionLevel = .timeSensitive }
    }
}
