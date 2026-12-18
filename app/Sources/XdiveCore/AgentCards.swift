import Foundation

/// One agent CLI's card text under "Signed in on this Mac": the name on the card, the button and the one line.
/// Every row is data (the app's agent-accounts.json), never a string in code.
public struct AgentCard: Codable, Sendable, Equatable {
    public var account_name: String
    public var button_title: String
    public var card_line: String
}

public enum AgentCards {
    public static let fileName = "agent-accounts.json"

    /// Rows keyed by the CLI's id (AgentCLI.rawValue).
    public static func decode(_ data: Data) throws -> [String: AgentCard] {
        try JSONDecoder().decode([String: AgentCard].self, from: data)
    }

    /// The rows in one file; a file that is missing or unreadable gives none, and the card then shows the CLI's id.
    public static func load(_ url: URL?) -> [String: AgentCard] {
        url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? decode($0) } ?? [:]
    }

    /// The rows the app ships with (Contents/Resources/agent-accounts.json).
    public static let rows: [String: AgentCard] = load(Bundle.main.url(forResource: "agent-accounts", withExtension: "json"))
}
