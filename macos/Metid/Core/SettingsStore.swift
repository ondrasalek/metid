import Foundation

enum ThemePreference: String, Codable, CaseIterable, Sendable {
    case system, light, dark
}

struct MetidSettings: Codable, Equatable, Sendable {
    var keepBackups = false
    var defaultBatchColumns = ["Title", "Artist", "Description"]
    var theme = ThemePreference.system
}

extension MetidSettings {
    /// Missing or unreadable fields fall back to their defaults, so an older settings file still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MetidSettings()
        keepBackups = (try? c.decodeIfPresent(Bool.self, forKey: .keepBackups)) ?? d.keepBackups
        defaultBatchColumns = (try? c.decodeIfPresent([String].self, forKey: .defaultBatchColumns)) ?? d.defaultBatchColumns
        theme = (try? c.decodeIfPresent(ThemePreference.self, forKey: .theme)) ?? d.theme
    }
}

/// Reads and writes `settings.json` in the format `tauri-plugin-store` used (`{"settings": {...}}`), so the Tauri
/// build and this one share their preferences.
struct SettingsStore: Sendable {
    let url: URL

    static func defaultURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dev.metid.desktop/settings.json")
    }

    init(url: URL = SettingsStore.defaultURL()) { self.url = url }

    func load() -> MetidSettings {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let stored = root["settings"],
              let settingsData = try? JSONSerialization.data(withJSONObject: stored),
              let settings = try? JSONDecoder().decode(MetidSettings.self, from: settingsData)
        else { return MetidSettings() }
        return settings
    }

    /// Replaces the `settings` entry, keeping any other keys already in the file.
    func save(_ settings: MetidSettings) throws {
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: url),
           let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            root = existing
        }
        root["settings"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic)
    }
}
