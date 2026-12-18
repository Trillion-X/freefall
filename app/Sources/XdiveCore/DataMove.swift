import Foundation

/// One-time, idempotent migration from legacy Freefall data/support/log folders to xdive (V58).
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
}
