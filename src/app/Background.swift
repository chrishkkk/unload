import AppKit
import UserNotifications

func notify(_ title: String, _ body: String) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
        guard ok else { exit(1) }
        let n = UNMutableNotificationContent()
        n.title = title; n.body = body
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: n, trigger: nil)) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { exit(0) }
        }
    }
    app.run()
}
