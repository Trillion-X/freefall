import FreefallClient
import Foundation
import SwiftUI

/// The speed of each seat, each group and everyone, read from and written to the voice server's speed rows (V51).
/// The server is the one writer (tools/voice-local-server/serve.mjs: GET /v1/audio/speech-rows, POST /v1/audio/speed/set);
/// this view only shows the rows and asks the server for each change.
struct SpeechSpeedReply: Decodable {
    struct Seat: Decodable {
        let name: String
        let path: String
        let speed: Double
        let group: String?
    }
    struct Group: Decodable {
        let path: String
        let speed: Double
    }
    let everyone: Double
    let step: Double
    let seats: [Seat]
    let groups: [Group]
}

@MainActor
final class SpeechSpeedModel: ObservableObject {
    @Published private(set) var reply: SpeechSpeedReply?
    @Published private(set) var unreachable = false

    private let base = VoiceServerSpeech.base

    func load() async {
        do {
            let (data, _) = try await URLSession.shared.data(from: base.appendingPathComponent("audio/speech-rows"))
            reply = try JSONDecoder().decode(SpeechSpeedReply.self, from: data)
            unreachable = false
        } catch {
            unreachable = true
        }
    }

    /// One change: `op` is faster, slower, reset, join (with `group`) or leave.
    func change(path: String, op: String, group: String? = nil) async {
        var request = URLRequest(url: base.appendingPathComponent("audio/speed/set"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["path": path, "op": op]
        if let group { body["group"] = group }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            _ = try await URLSession.shared.data(for: request)
        } catch {
            unreachable = true
        }
        await load()
    }
}

struct SpeechSpeedView: View {
    @StateObject private var model = SpeechSpeedModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let reply = model.reply {
                speedLine(label: "Everyone", speed: reply.everyone, path: "speech", groupMenu: nil)
                ForEach(reply.seats, id: \.path) { seat in
                    speedLine(label: seat.name, speed: seat.speed, path: seat.path, groupMenu: (seat, reply.groups))
                }
                ForEach(reply.groups, id: \.path) { group in
                    speedLine(label: Self.label(group.path), speed: group.speed, path: group.path, groupMenu: nil)
                }
            } else if model.unreachable {
                Text("Voice server not answering on this Mac")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task { await model.load() }
    }

    /// One row: the name, its speed as a number, and the controls that change that row.
    private func speedLine(label: String, speed: Double, path: String,
                           groupMenu: (SpeechSpeedReply.Seat, [SpeechSpeedReply.Group])?) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.callout)
                .lineLimit(1)
            if let seat = groupMenu?.0, let group = seat.group {
                Text(Self.label(group))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(String(format: "%g", speed) + "x")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Button { Task { await model.change(path: path, op: "slower") } } label: {
                Image(systemName: "tortoise.fill")
            }
            .accessibilityLabel("Slower")
            .help("Slower")
            Button { Task { await model.change(path: path, op: "faster") } } label: {
                Image(systemName: "hare.fill")
            }
            .accessibilityLabel("Faster")
            .help("Faster")
            Button { Task { await model.change(path: path, op: "reset") } } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .accessibilityLabel("Reset speed")
            .help("Reset speed")
            if let seat = groupMenu?.0 {
                Menu {
                    ForEach(groupMenu?.1 ?? [], id: \.path) { group in
                        Button(Self.label(group.path)) { Task { await model.change(path: seat.path, op: "join", group: group.path) } }
                    }
                    if seat.group != nil {
                        Button("No group") { Task { await model.change(path: seat.path, op: "leave") } }
                    }
                } label: {
                    Image(systemName: "person.3")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Group")
                .help("Group")
            }
        }
        .buttonStyle(.borderless)
    }

    /// "speech.group.kids.school" -> "kids school".
    static func label(_ path: String) -> String {
        path.replacingOccurrences(of: "speech.group.", with: "").replacingOccurrences(of: ".", with: " ")
    }
}
