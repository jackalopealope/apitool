import Foundation
import UserNotifications
import UIKit

struct ExpiryInfo {
    var expiration: Date?

    var hoursRemaining: Double? {
        guard let expiration else { return nil }
        return expiration.timeIntervalSinceNow / 3600
    }

    var isExpiringSoon: Bool {
        guard let hours = hoursRemaining else { return false }
        return hours < 48
    }

    var isExpired: Bool {
        guard let hours = hoursRemaining else { return false }
        return hours <= 0
    }

    var summaryText: String {
        guard let expiration else {
            return "No provisioning profile found. If this build came from the App Store or TestFlight, signing expiry does not apply."
        }
        if isExpired {
            return "Signing expired \(expiration.formatted(date: .abbreviated, time: .shortened)). Refresh in AltStore to reopen the app."
        }
        let hours = hoursRemaining ?? 0
        if hours < 48 {
            return "Signing expires in \(Int(hours)) hours (\(expiration.formatted(date: .abbreviated, time: .shortened))). Refresh in AltStore soon."
        }
        let days = Int(hours / 24)
        return "Signing is good for about \(days) more day\(days == 1 ? "" : "s") (expires \(expiration.formatted(date: .abbreviated, time: .shortened)))."
    }
}

enum ExpiryManager {
    static func current() -> ExpiryInfo {
        ExpiryInfo(expiration: provisioningExpirationDate())
    }

    /// Parses ExpirationDate out of the embedded provisioning profile.
    /// The .mobileprovision file is a CMS-signed plist; the plist XML sits
    /// inside it as plain text, so we extract and parse that substring.
    static func provisioningExpirationDate() -> Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>") else {
            return nil
        }
        let plistText = String(text[start.lowerBound..<end.upperBound])
        guard let plistData = plistText.data(using: .utf8),
              let object = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil),
              let dict = object as? [String: Any] else {
            return nil
        }
        return dict["ExpirationDate"] as? Date
    }

    static func scheduleNotifications() {
        let info = current()
        guard let expiration = info.expiration, !info.isExpired else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            center.removePendingNotificationRequests(withIdentifiers: ["wikinative.expiry48", "wikinative.expiry12"])
            schedule(center: center, identifier: "wikinative.expiry48", fireDate: expiration.addingTimeInterval(-48 * 3600),
                     title: "Wiki Native signing expires in 2 days",
                     body: "Open AltStore and refresh Wiki Native so it keeps opening.")
            schedule(center: center, identifier: "wikinative.expiry12", fireDate: expiration.addingTimeInterval(-12 * 3600),
                     title: "Wiki Native signing expires in 12 hours",
                     body: "Refresh Wiki Native in AltStore now to avoid a lockout.")
        }
    }

    private static func schedule(center: UNUserNotificationCenter, identifier: String, fireDate: Date, title: String, body: String) {
        guard fireDate > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        center.add(request)
    }

    /// Tries to open AltStore. Returns false when AltStore is not installed
    /// or its URL scheme is unavailable, so the UI can show fallback steps.
    @discardableResult
    static func openAltStore() -> Bool {
        guard let url = URL(string: "altstore://"),
              UIApplication.shared.canOpenURL(url) else {
            return false
        }
        UIApplication.shared.open(url)
        return true
    }

    static let refreshFallbackText = """
    Open AltStore on this iPhone, go to My Apps, and tap Refresh All. \
    Your Windows PC must be awake with AltServer running on the same Wi-Fi \
    (or use Remote AltServer if you set it up). Refreshing re-signs the app \
    for another 7 days and keeps your saved articles.
    """
}
