import Foundation

/// Keys the Keychain does not hold, from a program the person names (a credential helper, like git's credential
/// helper or AWS credential_process): a password manager's command line, or a vault's reader. The program prints one
/// key's value on standard output; Freefall reads it through a pipe into the brain's environment only. The value is
/// never logged, written to a file or put on a command line. Off unless set (`defaults write ai.freefall.app keyHelper`).
public struct KeyHelper: Equatable, Sendable {
    /// The program and its arguments; "{name}" is replaced by the key's name in the helper (from `names`, else the
    /// environment variable's own name, e.g. GEMINI_API_KEY).
    public var command: [String]
    /// The helper's name for each key, e.g. {"GEMINI_API_KEY": "gemini-api-key"}.
    public var names: [String: String]

    public static let commandKey = "keyHelper"
    public static let namesKey = "keyHelperNames"
    /// A helper that has not answered by then is not waited for: the brain starts without that key.
    public static let timeout: TimeInterval = 15

    public init(command: [String], names: [String: String] = [:]) {
        self.command = command
        self.names = names
    }

    public static func load(from d: UserDefaults) -> KeyHelper? {
        guard let command = d.stringArray(forKey: commandKey), let first = command.first, first.hasPrefix("/") else { return nil }
        return KeyHelper(command: command, names: (d.dictionary(forKey: namesKey) as? [String: String]) ?? [:])
    }

    /// The command for one key: the program is never a placeholder, only its arguments are.
    public func arguments(for account: String) -> [String] {
        let name = names[account] ?? account
        return command.dropFirst().map { $0.replacingOccurrences(of: "{name}", with: name) }
    }

    /// The value the helper prints for `account`, trimmed; nil when it prints nothing, fails or takes too long.
    public func value(for account: String) -> String? {
        guard let program = command.first else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: program)
        p.arguments = arguments(for: account)
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        if done.wait(timeout: .now() + Self.timeout) == .timedOut { p.terminate(); return nil }
        guard p.terminationStatus == 0 else { return nil }
        let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// The Keychain's keys, then the helper's for the accounts the Keychain lacks.
    public static func keys(for accounts: [String], keychain: [String: String], helper: KeyHelper?) -> [String: String] {
        var out = keychain
        guard let helper else { return out }
        for account in accounts where out[account] == nil {
            if let v = helper.value(for: account) { out[account] = v }
        }
        return out
    }
}
