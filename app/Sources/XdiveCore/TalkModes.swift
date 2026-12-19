import Foundation

/// How talking starts and ends. Every talk mode is a row of data (the app's talk-modes.json, plus any rows in
/// ~/.xdive/talk-modes.json), never a case in code: code knows only the events a Mac can observe, and a
/// mode is any pairing of them, so a new way to talk is a new row.
public struct TalkMode: Codable, Equatable, Identifiable, Sendable {
    /// What the app observes to open or close the microphone.
    public enum Event: String, Codable, Sendable {
        /// The talk shortcut went down.
        case keyDown = "key-down"
        /// The talk shortcut came back up.
        case keyUp = "key-up"
        /// The app is connected to its brain (the microphone opens by itself).
        case connected
        /// The Mac woke from sleep, its default microphone changed, or an open microphone stopped delivering sound:
        /// a microphone that closed without the person asking can open again.
        case woke
    }

    public var id: String
    /// What the menu shows.
    public var name: String
    /// Any of these opens the microphone while it is closed. A row may give one event or a list.
    public var starts: [Event]
    /// Any of these closes it while it is open; none means only silence (or quitting) ends it.
    public var stops: [Event]
    /// The brain ends each utterance after this much silence (its VAD) and transcribes it.
    public var end_on_silence_ms: Int?
    /// After the brain ends an utterance on silence the microphone stays open for the next one.
    public var keeps_listening: Bool?
    /// The brain answers only speech that names a listening agent: the agent's name is the wake word, and anything
    /// else said is neither sent to an agent nor planned.
    public var addressed_only: Bool?
    /// The mode a person who never picked one gets. One row is the default.
    public var `default`: Bool?

    public init(id: String, name: String, starts: [Event], stops: [Event], end_on_silence_ms: Int? = nil,
                keeps_listening: Bool? = nil, addressed_only: Bool? = nil, default: Bool? = nil) {
        self.id = id
        self.name = name
        self.starts = starts
        self.stops = stops
        self.end_on_silence_ms = end_on_silence_ms
        self.keeps_listening = keeps_listening
        self.addressed_only = addressed_only
        self.default = `default`
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, starts, stops, end_on_silence_ms, keeps_listening, addressed_only, `default`
    }

    /// `starts` is one event (a row written before lists) or a list of them.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        if let one = try? c.decode(Event.self, forKey: .starts) {
            starts = [one]
        } else {
            starts = try c.decode([Event].self, forKey: .starts)
        }
        stops = try c.decode([Event].self, forKey: .stops)
        end_on_silence_ms = try c.decodeIfPresent(Int.self, forKey: .end_on_silence_ms)
        keeps_listening = try c.decodeIfPresent(Bool.self, forKey: .keeps_listening)
        addressed_only = try c.decodeIfPresent(Bool.self, forKey: .addressed_only)
        `default` = try c.decodeIfPresent(Bool.self, forKey: .default)
    }
}

public enum TalkModes {
    public static let fileName = "talk-modes.json"
    /// The person's own rows: added to the app's, and one with the same id replaces the app's.
    public static var userFile: URL {
        let primary = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".xdive/\(fileName)")
        if FileManager.default.fileExists(atPath: primary.path) { return primary }
        let legacy = XdiveDataMove.legacyConfigURL(fileName: fileName)
        return FileManager.default.fileExists(atPath: legacy.path) ? legacy : primary
    }

    public struct File: Codable, Sendable { public var modes: [TalkMode] }

    public static func decode(_ data: Data) throws -> [TalkMode] { try JSONDecoder().decode(File.self, from: data).modes }

    /// The app's rows with the person's merged in (same id: theirs; new id: added after).
    public static func merged(shipped: [TalkMode], user: [TalkMode]) -> [TalkMode] {
        var out = shipped
        for row in user {
            if let i = out.firstIndex(where: { $0.id == row.id }) { out[i] = row } else { out.append(row) }
        }
        return out
    }

    /// Every row from the app's file and the person's file; a file that is missing or unreadable adds nothing.
    public static func load(shipped: URL?, user: URL = userFile) -> [TalkMode] {
        let read = { (url: URL?) in url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? decode($0) } ?? [] }
        return merged(shipped: read(shipped), user: read(user))
    }

    /// The mode picked by id, else the default row, else the first row.
    public static func chosen(_ id: String?, in modes: [TalkMode]) -> TalkMode? {
        modes.first { $0.id == id } ?? modes.first { $0.default == true } ?? modes.first
    }

    public enum Action: Equatable, Sendable { case start, stop, none }

    /// What one observed event does: a closed microphone opens on any of `starts`, an open one closes on any of `stops`.
    public static func action(_ event: TalkMode.Event, mode: TalkMode, listening: Bool) -> Action {
        if listening { return mode.stops.contains(event) ? .stop : .none }
        return mode.starts.contains(event) ? .start : .none
    }
}
