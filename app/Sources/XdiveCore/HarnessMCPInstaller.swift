import Foundation

/// Reads and writes real `xdive` MCP server registrations across local AI apps on this Mac.
/// Every `Connect` / `Connect all` button in Onboarding & Settings calls this directly so
/// `Connected` always reflects real on-disk MCP configuration — never fake UI state.
public enum HarnessMCPInstaller {
    public struct InstallOutcome: Equatable, Sendable {
        public let harnessID: String
        public let connected: Bool
        public let configPath: String?
        public let note: String?
    }

    public static func defaultPythonCommand(bundlePath: String = Bundle.main.bundlePath) -> (command: String, args: [String]) {
        let bundled = "/Applications/xdive.app/Contents/Resources/brain/python/bin/python3"
        if FileManager.default.isExecutableFile(atPath: bundled) {
            return (bundled, ["-I", "-m", "xdive.cli", "mcp"])
        }
        let local = (bundlePath as NSString).appendingPathComponent("Contents/Resources/brain/python/bin/python3")
        if bundlePath.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: local) {
            return (local, ["-I", "-m", "xdive.cli", "mcp"])
        }
        return (bundled, ["-I", "-m", "xdive.cli", "mcp"])
    }

    /// Canonical config file path on disk for a supported harness ID.
    public static func configPath(for harnessID: String, home: String = NSHomeDirectory()) -> String? {
        let h = home as NSString
        switch harnessID {
        case "claude-code", "cli:claude":
            return h.appendingPathComponent(".claude.json")
        case "codex", "cli:codex":
            return h.appendingPathComponent(".codex/config.toml")
        case "antigravity", "cli:antigravity":
            return h.appendingPathComponent(".gemini/config/mcp_config.json")
        case "t3-code":
            return h.appendingPathComponent(".t3/userdata/settings.json")
        case "cursor":
            return h.appendingPathComponent(".cursor/mcp.json")
        case "opencode":
            return h.appendingPathComponent(".config/opencode/opencode.json")
        case "windsurf":
            return h.appendingPathComponent(".codeium/windsurf/mcp_config.json")
        case "claude-desktop":
            return h.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        default:
            return nil
        }
    }

    /// Truthful disk check: returns true only if `xdive` MCP is genuinely registered in the harness's config file.
    public static func isConnected(harnessID: String, home: String = NSHomeDirectory()) -> Bool {
        guard let path = configPath(for: harnessID, home: home),
              FileManager.default.fileExists(atPath: path) else {
            return false
        }
        if path.hasSuffix(".toml") {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
            return text.contains("[mcp_servers.xdive]")
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        if harnessID == "opencode" {
            let mcp = root["mcp"] as? [String: Any]
            return mcp?["xdive"] != nil
        }
        let servers = root["mcpServers"] as? [String: Any]
        return servers?["xdive"] != nil
    }

    /// Atomically installs the real `xdive` MCP server into the harness's native config file,
    /// preserving all existing MCP servers and user settings, then reads back to verify.
    @discardableResult
    public static func connect(
        harnessID: String,
        home: String = NSHomeDirectory(),
        commandOverride: (command: String, args: [String])? = nil
    ) -> InstallOutcome {
        guard let path = configPath(for: harnessID, home: home) else {
            return InstallOutcome(harnessID: harnessID, connected: false, configPath: nil, note: "Uses live invite link")
        }
        let spec = commandOverride ?? defaultPythonCommand()
        let url = URL(fileURLWithPath: path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if path.hasSuffix(".toml") {
                try installToml(at: url, command: spec.command, args: spec.args)
            } else {
                try installJSON(harnessID: harnessID, at: url, command: spec.command, args: spec.args)
            }
            let verified = isConnected(harnessID: harnessID, home: home)
            return InstallOutcome(harnessID: harnessID, connected: verified, configPath: path, note: nil)
        } catch {
            return InstallOutcome(harnessID: harnessID, connected: false, configPath: path, note: error.localizedDescription)
        }
    }

    /// Connects every supported harness in `harnessIDs` in one pass and returns all verified connected IDs.
    @discardableResult
    public static func connectAll(
        harnessIDs: [String],
        home: String = NSHomeDirectory(),
        commandOverride: (command: String, args: [String])? = nil
    ) -> [InstallOutcome] {
        harnessIDs.map { connect(harnessID: $0, home: home, commandOverride: commandOverride) }
    }

    private static func installToml(at url: URL, command: String, args: [String]) throws {
        var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        if text.contains("[mcp_servers.xdive]") { return }
        let escapedArgs = args.map { "\"\($0.replacingOccurrences(of: "\"", with: "\\\""))\"" }.joined(separator: ", ")
        let escapedCmd = command.replacingOccurrences(of: "\"", with: "\\\"")
        let block = "\n[mcp_servers.xdive]\ncommand = \"\(escapedCmd)\"\nargs = [\(escapedArgs)]\n"
        if !text.isEmpty && !text.hasSuffix("\n") { text.append("\n") }
        text.append(block)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func installJSON(harnessID: String, at url: URL, command: String, args: [String]) throws {
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: url), !data.isEmpty,
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            root = parsed
        }
        switch harnessID {
        case "opencode":
            var mcp = (root["mcp"] as? [String: Any]) ?? [:]
            mcp["xdive"] = [
                "type": "local",
                "command": [command] + args,
                "enabled": true,
            ] as [String: Any]
            root["mcp"] = mcp
        case "t3-code":
            var servers = (root["mcpServers"] as? [String: Any]) ?? [:]
            servers["xdive"] = [
                "enabled": true,
                "transport": [
                    "type": "stdio",
                    "command": command,
                    "args": args,
                    "env": [] as [Any],
                ] as [String: Any],
            ] as [String: Any]
            root["mcpServers"] = servers
        case "claude-code", "cli:claude":
            var servers = (root["mcpServers"] as? [String: Any]) ?? [:]
            servers["xdive"] = [
                "type": "stdio",
                "command": command,
                "args": args,
            ] as [String: Any]
            root["mcpServers"] = servers
        default:
            var servers = (root["mcpServers"] as? [String: Any]) ?? [:]
            servers["xdive"] = [
                "command": command,
                "args": args,
            ] as [String: Any]
            root["mcpServers"] = servers
        }
        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        var str = String(decoding: out, as: UTF8.self)
        if !str.hasSuffix("\n") { str.append("\n") }
        try str.write(to: url, atomically: true, encoding: .utf8)
    }
}
