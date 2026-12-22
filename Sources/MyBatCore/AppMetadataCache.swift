import AppKit
import Foundation

public protocol AppClassifying: AnyObject {
    func isUserFacingApp(bundleId: String, launchdName: String) -> Bool
    func displayName(bundleId: String, launchdName: String) -> String
}

public final class AppMetadataCache: AppClassifying {
    private struct Metadata {
        let isUserApp: Bool
        let displayName: String
        let icon: NSImage?
    }

    private var cache: [String: Metadata] = [:]
    private let workspace: NSWorkspace

    public init(workspace: NSWorkspace = .shared) {
        self.workspace = workspace
    }

    public func isUserFacingApp(bundleId: String, launchdName: String) -> Bool {
        resolve(bundleId: bundleId, launchdName: launchdName).isUserApp
    }

    public func displayName(bundleId: String, launchdName: String) -> String {
        resolve(bundleId: bundleId, launchdName: launchdName).displayName
    }

    public func icon(bundleId: String, launchdName: String) -> NSImage? {
        resolve(bundleId: bundleId, launchdName: launchdName).icon
    }

    private func resolve(bundleId: String, launchdName: String) -> Metadata {
        let key = bundleId.isEmpty ? launchdName : bundleId
        if let cached = cache[key] {
            return cached
        }

        let metadata = lookup(bundleId: bundleId, launchdName: launchdName)
        cache[key] = metadata
        return metadata
    }

    private func lookup(bundleId: String, launchdName: String) -> Metadata {
        guard !bundleId.isEmpty,
              let url = workspace.urlForApplication(withBundleIdentifier: bundleId) else {
            return Metadata(
                isUserApp: false,
                displayName: fallbackName(bundleId: bundleId, launchdName: launchdName),
                icon: nil
            )
        }

        let path = url.path
        let isUserApp = Self.isUserApplicationPath(path)
        let name = Self.readDisplayName(from: url) ?? url.deletingPathExtension().lastPathComponent
        let icon = isUserApp ? workspace.icon(forFile: path) : nil
        return Metadata(isUserApp: isUserApp, displayName: name, icon: icon)
    }

    public static func isUserApplicationPath(_ path: String) -> Bool {
        guard path.hasSuffix(".app") else { return false }

        // Reject nested helper/service/extension bundles inside frameworks or other apps.
        let excludedFragments = [
            "/Contents/Helpers/",
            "/Contents/Library/",
            "/Contents/XPCServices/",
            "/Contents/PlugIns/",
            "/Contents/Frameworks/",
            "/System/Library/PrivateFrameworks/",
            "/System/Library/Frameworks/"
        ]
        if excludedFragments.contains(where: { path.contains($0) }) {
            return false
        }

        let allowedPrefixes = [
            "/Applications/",
            "/System/Applications/",
            "/System/Volumes/Preboot/Cryptexes/App/System/Applications/",
            "/Library/Application Support/"
        ]
        if allowedPrefixes.contains(where: { path.hasPrefix($0) }) {
            return true
        }

        let homeApps = NSHomeDirectory() + "/Applications/"
        if path.hasPrefix(homeApps) {
            return true
        }

        // Finder is the only CoreServices app users directly recognize as a normal app.
        if path == "/System/Library/CoreServices/Finder.app" {
            return true
        }

        // Always recognize MyBat itself even while running from a local build directory.
        if path == Bundle.main.bundleURL.path || path.hasSuffix("/MyBat.app") {
            return true
        }

        return false
    }

    private static func readDisplayName(from bundleURL: URL) -> String? {
        guard let bundle = Bundle(url: bundleURL) else { return nil }
        if let display = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
           !display.isEmpty {
            return display
        }
        if let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
           !name.isEmpty {
            return name
        }
        return nil
    }

    private func fallbackName(bundleId: String, launchdName: String) -> String {
        let source = bundleId.isEmpty ? launchdName : bundleId
        let trimmed = source
            .replacingOccurrences(of: "com.apple.", with: "")
            .replacingOccurrences(of: "application.", with: "")
        return trimmed.isEmpty ? "Unknown" : trimmed
    }
}
