import Foundation

public final class SessionStore {
    public let directoryURL: URL
    private let sessionURL: URL
    private let settingsURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directoryURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support")
            self.directoryURL = appSupport.appendingPathComponent("MyBat", isDirectory: true)
        }
        self.sessionURL = self.directoryURL.appendingPathComponent("session.json")
        self.settingsURL = self.directoryURL.appendingPathComponent("settings.json")

        self.encoder = JSONEncoder()
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.decoder = JSONDecoder()
    }

    public func loadSession() -> TrackingSession? {
        guard let data = try? Data(contentsOf: sessionURL) else { return nil }
        return try? decoder.decode(TrackingSession.self, from: data)
    }

    public func saveSession(_ session: TrackingSession) {
        ensureDirectory()
        guard let data = try? encoder.encode(session) else { return }
        try? data.write(to: sessionURL, options: .atomic)
    }

    public func loadSettings() -> AppSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let settings = try? decoder.decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return settings
    }

    public func saveSettings(_ settings: AppSettings) {
        ensureDirectory()
        guard let data = try? encoder.encode(settings) else { return }
        try? data.write(to: settingsURL, options: .atomic)
    }

    private func ensureDirectory() {
        try? fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }
}
