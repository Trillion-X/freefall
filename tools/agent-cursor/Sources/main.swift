// agent-cursor: a click-through overlay that shows one named pointer per acting AI on the whole screen.
// Reads one JSON object per line on stdin and writes "ready" to stdout once the overlay is up:
//   {"op":"point","agent":"Freefall","x":412.0,"y":220.0,"text":"click 412,220"}  move that agent's pointer tip to (x, y) in top-left screen points
//   {"op":"text","agent":"Freefall","text":"type hello"}                           change the bubble without moving
//   {"op":"hide","agent":"Freefall"}                                                  fade that agent's pointer out now
// End of stdin quits the helper.
import AppKit
import Foundation

struct Message: Decodable {
    let op: String
    let agent: String?
    let x: Double?
    let y: Double?
    let text: String?
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
@MainActor let companion = MainActor.assumeIsolated { CursorCompanion() }

@MainActor func handle(_ message: Message) {
    let agent = message.agent ?? "Freefall"
    switch message.op {
    case "point":
        let point: CGPoint? = {
            guard let x = message.x, let y = message.y else { return nil }
            return CGPoint(x: x, y: y)
        }()
        companion.follow(id: agent, agent: agent, point: point, text: message.text ?? "")
    case "text":
        companion.follow(id: agent, agent: agent, point: nil, text: message.text ?? "")
    case "hide":
        companion.dismiss(id: agent, after: 0.05)
    default:
        FileHandle.standardError.write("agent-cursor: unknown op \(message.op)\n".data(using: .utf8)!)
    }
}

DispatchQueue.global(qos: .userInitiated).async {
    let decoder = JSONDecoder()
    while let line = readLine() {
        guard let data = line.data(using: .utf8) else { continue }
        do {
            let message = try decoder.decode(Message.self, from: data)
            DispatchQueue.main.async { MainActor.assumeIsolated { handle(message) } }
        } catch {
            FileHandle.standardError.write("agent-cursor: bad line: \(error)\n".data(using: .utf8)!)
        }
    }
    DispatchQueue.main.async { NSApp.terminate(nil) }
}

print("ready")
fflush(stdout)
app.run()
