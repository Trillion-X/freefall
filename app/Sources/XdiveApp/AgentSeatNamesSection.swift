import Foundation
import SwiftUI
import XdiveClient

/// Real file-backed store for `~/.config/freefall/seat-names.json` (default agent names + voice gender)
/// and `~/.config/freefall/seats.json` (saved agent seat assignments).
enum AgentSeatNamesStore {
    struct DefaultSeatName: Identifiable, Codable, Equatable {
        var name: String
        var sex: String  // "female" | "male"
        var id: String { "\(name.lowercased())-\(sex)" }
    }

    struct SavedSeat: Identifiable, Equatable {
        var id: String     // seat key, e.g. "client:mcp_1"
        var name: String
        var voice: String
    }

    private struct SeatNamesFile: Codable {
        var _what: String?
        var names: [DefaultSeatName]
    }

    private struct SavedSeatPayload: Codable {
        var name: String
        var voice: String?
    }

    static var configDir: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/freefall")
    }

    static var namesURL: URL { configDir.appendingPathComponent("seat-names.json") }
    static var seatsURL: URL { configDir.appendingPathComponent("seats.json") }

    static func loadDefaultNames() -> [DefaultSeatName] {
        guard let data = try? Data(contentsOf: namesURL),
              let decoded = try? JSONDecoder().decode(SeatNamesFile.self, from: data) else {
            return [
                DefaultSeatName(name: "Lisa", sex: "female"),
                DefaultSeatName(name: "Cassandra", sex: "female"),
                DefaultSeatName(name: "Jennifer", sex: "female"),
                DefaultSeatName(name: "Robbie", sex: "male"),
                DefaultSeatName(name: "Alec", sex: "male"),
                DefaultSeatName(name: "Linda", sex: "female"),
            ]
        }
        return decoded.names
    }

    static func saveDefaultNames(_ names: [DefaultSeatName]) {
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let file = SeatNamesFile(
            _what: "Person-style names for AI seats, given in order to each new seat no saved seat holds. sex picks a voice of the same sex.",
            names: names
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(file) {
            try? data.write(to: namesURL, options: .atomic)
        }
    }

    static func loadSavedSeats() -> [SavedSeat] {
        guard let data = try? Data(contentsOf: seatsURL),
              let map = try? JSONDecoder().decode([String: SavedSeatPayload].self, from: data) else {
            return []
        }
        return map.keys.sorted().map { key in
            let row = map[key]!
            return SavedSeat(id: key, name: row.name, voice: row.voice ?? "")
        }
    }

    static func renameSavedSeat(id: String, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = try? Data(contentsOf: seatsURL),
              var map = try? JSONDecoder().decode([String: SavedSeatPayload].self, from: data),
              var row = map[id] else { return }
        row.name = trimmed
        map[id] = row
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let out = try? enc.encode(map) {
            try? out.write(to: seatsURL, options: .atomic)
        }
    }
}

/// Real UI in Settings > Models for viewing & renaming active agent seats and default agent names.
struct AgentSeatNamesSection: View {
    @ViewState private var defaultNames: [AgentSeatNamesStore.DefaultSeatName] = []
    @ViewState private var savedSeats: [AgentSeatNamesStore.SavedSeat] = []
    @ViewState private var showingAddName = false
    @ViewState private var newNameDraft = ""
    @ViewState private var newSexDraft = "female"
    @ViewState private var editingSeatID: String?
    @ViewState private var editingSeatName = ""

    var body: some View {
        SettingsSection(title: "Agent names") {
            SettingsRow(
                title: "Names for joining agents",
                subtitle: "Assigned in order to each AI session that joins your screen."
            ) {
                Button(showingAddName ? "Close" : "Add name") {
                    withAnimation(Theme.Motion.snappy) {
                        showingAddName.toggle()
                        newNameDraft = ""
                    }
                }
                .buttonStyle(SecondaryButton())
            }

            if showingAddName {
                HStack(spacing: Theme.Space.s8) {
                    TextField("Agent name (e.g. Neon, Atlas)", text: $newNameDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addDefaultName)

                    SettingsSegmentedControl(
                        selection: $newSexDraft,
                        options: [("female", "Female"), ("male", "Male")],
                        accessibilityLabel: "Voice style"
                    )
                    .frame(width: 148)

                    Button("Save", action: addDefaultName)
                        .buttonStyle(PrimaryButton())
                        .disabled(newNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
                .padding(.vertical, 10)
            }

            if !savedSeats.isEmpty {
                ForEach(savedSeats) { seat in
                    if editingSeatID == seat.id {
                        HStack(spacing: Theme.Space.s8) {
                            TextField("Seat name", text: $editingSeatName)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { commitSeatRename(seat.id) }
                            Button("Save") { commitSeatRename(seat.id) }
                                .buttonStyle(PrimaryButton())
                                .disabled(editingSeatName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Button("Cancel") { editingSeatID = nil }
                                .buttonStyle(SecondaryButton())
                        }
                        .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
                        .padding(.vertical, 9)
                    } else {
                        SettingsRow(
                            title: seat.name,
                            subtitle: seatVoiceSummary(seat.voice)
                        ) {
                            Button("Rename") {
                                editingSeatID = seat.id
                                editingSeatName = seat.name
                            }
                            .buttonStyle(SecondaryButton())
                        }
                    }
                }
            }

            if !defaultNames.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Default name pool")
                        .font(T.caption)
                        .foregroundStyle(P.ink3)
                        .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
                        .padding(.top, 8)

                    ForEach(defaultNames) { item in
                        SettingsRow(
                            title: item.name,
                            subtitle: item.sex == "male" ? "Male voice" : "Female voice"
                        ) {
                            GlassActionButton(
                                icon: "trash",
                                tooltip: "Remove \(item.name)",
                                destructive: true
                            ) {
                                defaultNames.removeAll { $0.id == item.id }
                                AgentSeatNamesStore.saveDefaultNames(defaultNames)
                            }
                        }
                    }
                }
            }
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        defaultNames = AgentSeatNamesStore.loadDefaultNames()
        savedSeats = AgentSeatNamesStore.loadSavedSeats()
    }

    private func addDefaultName() {
        let clean = newNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        defaultNames.append(.init(name: clean, sex: newSexDraft))
        AgentSeatNamesStore.saveDefaultNames(defaultNames)
        newNameDraft = ""
        withAnimation(Theme.Motion.snappy) { showingAddName = false }
    }

    private func commitSeatRename(_ id: String) {
        AgentSeatNamesStore.renameSavedSeat(id: id, to: editingSeatName)
        editingSeatID = nil
        savedSeats = AgentSeatNamesStore.loadSavedSeats()
    }

    private func seatVoiceSummary(_ voice: String) -> String {
        if voice.isEmpty { return "Saved agent seat" }
        let clean = voice
            .replacingOccurrences(of: "record:voice:", with: "")
            .replacingOccurrences(of: "kokoro-", with: "")
        return "Saved seat · voice \(clean)"
    }
}
