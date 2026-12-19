import Foundation

/// One-time, idempotent migration and read-only fallback helpers for legacy Freefall data/support/log folders
/// and environment variables during upgrade to xdive (V58).
/// This is the ONLY file in `app/Sources/` that references legacy Freefall paths or environment names.
public enum XdiveDataMove {
    @discardableResult
    public static func migrateFolder(from old: URL, to new: URL, fm: FileManager = .default) -> Bool {
        guard !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) else {
            return false
        }
        do {
            try fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: old, to: new)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    public static func migrateHomeDirs(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                       fm: FileManager = .default) -> [String: Bool] {
        [
            "data": migrateFolder(
                from: home.appendingPathComponent(".freefall"),
                to: home.appendingPathComponent(".xdive"),
                fm: fm
            ),
            "support": migrateFolder(
                from: home.appendingPathComponent("Library/Application Support/Freefall"),
                to: home.appendingPathComponent("Library/Application Support/xdive"),
                fm: fm
            ),
            "logs": migrateFolder(
                from: home.appendingPathComponent("Library/Logs/Freefall"),
                to: home.appendingPathComponent("Library/Logs/xdive"),
                fm: fm
            ),
        ]
    }

    // MARK: - Read-only legacy upgrade fallbacks

    public static func legacyHistoryURL(appSupport: URL) -> URL {
        appSupport.appendingPathComponent("Freefall/history.json")
    }

    public static func legacyBrainInstallURL(appSupport: URL) -> URL {
        appSupport.appendingPathComponent("Freefall/brain.json")
    }

    public static func legacyConfigURL(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                       fileName: String) -> URL {
        home.appendingPathComponent(".config/freefall/\(fileName)")
    }

    public static func legacyEnv(_ suffix: String, in env: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        env["FREEFALL_\(suffix)"]
    }

    /// Mirrors xdive child-brain control env vars under legacy names during the transition window
    /// so any running brain binary accepts them seamlessly.
    public static func mirrorLegacyBrainEnv(_ env: inout [String: String], appKeys: String, ownerToken: String?) {
        env.removeValue(forKey: "FREEFALL_OWNER_TOKEN")
        if let ownerToken { env["FREEFALL_OWNER_TOKEN"] = ownerToken }
        env["FREEFALL_APP_KEYS"] = appKeys
        env["FREEFALL_EXIT_WITH_APP"] = "1"
    }
}
