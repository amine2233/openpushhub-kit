import Foundation
import PushNotificationKit

/// The custom data of the sample's silent pushes, as the backend sends it:
/// `pushctl send --background --user <id> --data '{"kind":"refresh"}'` (openpushhub-cli) or
/// `openPushHub.sendSilent(data: RefreshPush(kind: "refresh"), to: .user(id))` with
/// PushNotificationServerKit.
/// In a real project this type lives in a module shared by the app and the backend.
struct RefreshPush: Codable, Hashable {
    var kind: String
}

/// The silent pushes received, persisted in `UserDefaults` so they are visible after the app ran in the
/// background (iOS wakes it for about 30 s, without any UI).
enum SilentPushLog {
    struct Entry: Codable, Hashable, Identifiable {
        var id = UUID()
        var date: Date
        /// The custom data as JSON text.
        var data: String
        /// The data decoded as ``RefreshPush``, when it matches.
        var refreshKind: String?
        /// Whether the app was in the background when it arrived.
        var wasInBackground: Bool
    }

    private static let key = "SilentPushLog.entries"
    private static let maxEntries = 50

    /// The entries, newest first.
    static func entries(defaults: UserDefaults = .standard) -> [Entry] {
        guard let data = defaults.data(forKey: key) else { return [] }

        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    /// Records a background notification. Called from the SDK's background handler, on any thread.
    static func record(
        _ payload: PushNotificationPayload,
        wasInBackground: Bool,
        defaults: UserDefaults = .standard
    ) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? encoder.encode(payload.data)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let entry = Entry(
            date: Date(),
            data: json,
            refreshKind: (try? payload.decode(RefreshPush.self))?.kind,
            wasInBackground: wasInBackground
        )
        var all = entries(defaults: defaults)
        all.insert(entry, at: 0)
        if let data = try? JSONEncoder().encode(Array(all.prefix(maxEntries))) {
            defaults.set(data, forKey: key)
        }
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}
