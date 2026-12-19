import XdiveClient
import SwiftUI

/// First-class History pane embedded inside Settings > History.
/// Uses the canonical `SettingsGroupCard` + `SettingsSection` + `SecondaryButton` system:
/// - Reads live `state.tasks` (persisted at `~/Library/Application Support/xdive/history.json`)
/// - Shows a crisp, helpful empty state when empty (never a blank void)
/// - Groups tasks cleanly by day (`Today`, `Yesterday`, `Earlier`) with inline search and rich six-clock inspection.
struct SettingsHistoryPane: View {
    @ObservedObject var state: AppState
    var onCompactTitleChange: ((Bool) -> Void)? = nil
    @ViewState var selection: String?
    @ViewState var query = ""
    @ViewState private var copiedTaskID: String?
    @ViewState private var hoveredTaskID: String?
    @Environment(\.colorScheme) private var colorScheme

    var filtered: [TaskRecord] {
        HistoryView.filter(state.tasks, matching: query)
    }

    var groups: [(String, [TaskRecord])] {
        HistoryView.grouped(filtered)
    }

    var selectedTask: TaskRecord? {
        HistoryView.detailTask(from: state.tasks, matching: query, selection: selection)
    }

    var body: some View {
        SettingsPaneScroll(pane: .history, onCompactTitleChange: onCompactTitleChange) {
            if state.tasks.isEmpty {
                emptyStateCard
            } else {
                searchBarRow

                if filtered.isEmpty {
                    noSearchMatchesCard
                } else {
                    if let task = selectedTask {
                        selectedTaskDetailSection(task)
                    }

                    ForEach(groups, id: \.0) { group in
                        SettingsSection(title: group.0) {
                            ForEach(group.1) { task in
                                historyListRow(task, isSelected: selectedTask?.id == task.id)
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            if state.tasks.isEmpty {
                let loaded = HistoryStore.load()
                if !loaded.isEmpty {
                    state.tasks = loaded
                }
            }
            if selection == nil {
                selection = HistoryView.detailTask(from: state.tasks, matching: query, selection: nil)?.id
            }
        }
    }

    private var searchBarRow: some View {
        let isDark = colorScheme == .dark
        return HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(P.ink3)
                TextField("Search history", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(P.ink)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(P.ink3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear history search")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.05))
            )

            Text(filtered.count == 1 ? "1 task" : "\(filtered.count) tasks")
                .font(T.caption.monospacedDigit())
                .foregroundStyle(P.ink3)
                .fixedSize()
        }
        .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
    }

    private var emptyStateCard: some View {
        SettingsGroupCard {
            VStack(spacing: 12) {
                SettingsSidebarIconTile(symbol: "clock.arrow.circlepath", selected: false, size: 36)
                VStack(spacing: 4) {
                    Text("No history yet")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(P.ink)
                    Text("Completed tasks and voice requests appear here automatically.")
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                        .multilineTextAlignment(.center)
                }
                Button("Start interactive tour") {
                    state.openInteractiveGuide()
                }
                .buttonStyle(SecondaryButton())
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
            .padding(.vertical, 36)
        }
    }

    private var noSearchMatchesCard: some View {
        SettingsGroupCard {
            VStack(spacing: 10) {
                Text("No tasks match \"\(query.trimmingCharacters(in: .whitespacesAndNewlines))\"")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(P.ink)
                Button("Clear search") {
                    query = ""
                }
                .buttonStyle(SecondaryButton())
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
            .padding(.vertical, 28)
        }
    }

    private func historyListRow(_ task: TaskRecord, isSelected: Bool) -> some View {
        let isDark = colorScheme == .dark
        let isHovered = hoveredTaskID == task.id
        let status: Step.Status = task.state == "active" ? .active : (task.landed ? .done : .failed)
        let subtitle = "\(task.started.formatted(date: .omitted, time: .shortened)) · \(task.mode.capitalized)"
            + (task.steps.isEmpty ? "" : " · \(task.steps.count) \(task.steps.count == 1 ? "step" : "steps")")

        return Button {
            withAnimation(Theme.Motion.snappy) {
                selection = task.id
            }
        } label: {
            HStack(spacing: 10) {
                StepGlyph(status: status)

                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(P.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(T.caption)
                        .foregroundStyle(P.ink3)
                        .lineLimit(1)
                }

                Spacer(minLength: 12)

                Text(formatDuration(task.duration))
                    .font(T.mono.monospacedDigit())
                    .foregroundStyle(isSelected ? P.ink : P.ink3)
                    .fixedSize()
            }
            .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
            .padding(.vertical, SettingsMetrics.rowVerticalPadding)
            .frame(minHeight: SettingsMetrics.rowMinHeight)
            .background(
                isSelected
                    ? (isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                    : (isHovered ? (isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.025)) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in
            hoveredTaskID = over ? task.id : (hoveredTaskID == task.id ? nil : hoveredTaskID)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func selectedTaskDetailSection(_ task: TaskRecord) -> some View {
        let scale = max(1, task.steps.map(\.totalMs).max() ?? 1)
        let waited = task.steps.compactMap(\.waitedMs).reduce(0, +)
        let status: Step.Status = task.state == "active" ? .active : (task.landed ? .done : .failed)

        return SettingsSection(title: "Selected task") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    StepGlyph(status: status)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(task.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(P.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(HistoryView.meta(task, waited: waited))
                            .font(T.caption)
                            .foregroundStyle(P.ink3)
                    }
                    Spacer(minLength: 8)
                }

                if !task.notes.isEmpty {
                    Text(task.notes.joined(separator: " "))
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !task.steps.isEmpty {
                    HistoryClockLegend()
                        .padding(.top, 2)

                    VStack(spacing: 6) {
                        ForEach(Array(task.steps.enumerated()), id: \.1.id) { index, step in
                            compactActionRow(index + 1, step, scale: scale)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button("Replay in Dry-run") {
                        state.mode = .dryRun
                        state.ask(task.title, replay: true)
                    }
                    .buttonStyle(SecondaryButton())

                    Button(copiedTaskID == task.id ? "Copied" : "Copy log") {
                        let log = task.steps.isEmpty
                            ? ([task.title] + task.notes).joined(separator: "\n")
                            : task.steps.map { "\(HistoryView.humanStepLabel(for: $0))\t\(String(format: "%.2f s", $0.totalMs / 1000))" }.joined(separator: "\n")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(log, forType: .string)
                        copiedTaskID = task.id
                    }
                    .buttonStyle(SecondaryButton())
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
            .padding(.vertical, 12)
        }
    }

    private func compactActionRow(_ n: Int, _ s: Step, scale: Double) -> some View {
        let values = [s.see, s.send, s.think, s.act, s.app, s.check].map { $0 ?? 0 }
        let barWidth: Double = 148
        let stepLabel = HistoryView.humanStepLabel(for: s)
        return HStack(spacing: 8) {
            Text("\(n)")
                .font(T.mono)
                .foregroundStyle(P.ink3)
                .frame(width: 16, alignment: .leading)
            Text(stepLabel)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(P.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: s.ok ? "checkmark" : "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(s.ok ? P.landed : P.cutaway)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 1) {
                    ForEach(0..<6, id: \.self) { i in
                        let w = max(0, values[i] / scale * barWidth)
                        if w > 0 {
                            if i == 3, let waited = s.waitedMs, waited > 0 {
                                let ww = min(w, waited / scale * barWidth)
                                HStack(spacing: 0) {
                                    RoundedRectangle(cornerRadius: 2).fill(HistoryView.clockColors[3]).frame(width: max(1, w - ww))
                                    Hatch().frame(width: ww).clipShape(RoundedRectangle(cornerRadius: 2))
                                }
                            } else {
                                RoundedRectangle(cornerRadius: 2).fill(HistoryView.clockColors[i]).frame(width: max(1.5, w))
                            }
                        }
                    }
                }
                .frame(width: barWidth, height: 8, alignment: .leading)
                if let waited = s.waitedMs, waited > 0 {
                    Text(String(format: "waited %.1f s", waited / 1000))
                        .font(.system(size: 9.5))
                        .foregroundStyle(P.hold)
                }
            }
            .help(zip(HistoryView.clockNames, values).map { "\($0) \(Int($1)) ms" }.joined(separator: "  "))
            Text(String(format: "%.2f s", s.totalMs / 1000))
                .font(T.monoStrong.monospacedDigit())
                .foregroundStyle(P.ink)
                .frame(width: 50, alignment: .trailing)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Action \(n), \(stepLabel), \(String(format: "%.1f", s.totalMs / 1000)) seconds")
    }
}

/// Shared compact six-clock legend for History timing bars.
struct HistoryClockLegend: View {
    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<6, id: \.self) { i in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(HistoryView.clockColors[i]).frame(width: 8, height: 8)
                    Text(HistoryView.clockNames[i]).font(T.caption).foregroundStyle(P.ink2)
                }
            }
            HStack(spacing: 4) {
                Hatch().frame(width: 8, height: 8).clipShape(RoundedRectangle(cornerRadius: 2))
                Text("Waited").font(T.caption).foregroundStyle(P.ink2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Standalone History view & pure filtering/selection helpers preserved for compatibility and tests.
struct HistoryView: View {
    @ObservedObject var state: AppState
    @ViewState var selection: String?
    @ViewState var query = ""

    var filtered: [TaskRecord] {
        Self.filter(state.tasks, matching: query)
    }

    static func searchTerm(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func filter(_ tasks: [TaskRecord], matching query: String) -> [TaskRecord] {
        let term = searchTerm(query)
        return term.isEmpty ? tasks : tasks.filter { $0.title.localizedCaseInsensitiveContains(term) }
    }

    static func grouped(_ tasks: [TaskRecord]) -> [(String, [TaskRecord])] {
        let cal = Calendar.current
        var today: [TaskRecord] = [], yesterday: [TaskRecord] = [], earlier: [TaskRecord] = []
        for t in tasks {
            if cal.isDateInToday(t.started) {
                today.append(t)
            } else if cal.isDateInYesterday(t.started) {
                yesterday.append(t)
            } else {
                earlier.append(t)
            }
        }
        return [("Today", today), ("Yesterday", yesterday), ("Earlier", earlier)].filter { !$0.1.isEmpty }
    }

    static func detailTask(from tasks: [TaskRecord], matching query: String, selection: String?) -> TaskRecord? {
        let visible = filter(tasks, matching: query)
        return visible.first { $0.id == selection } ?? visible.first { $0.state != "active" } ?? visible.first
    }

    static func meta(_ t: TaskRecord, waited: Double) -> String {
        let cal = Calendar.current
        let day = cal.isDateInToday(t.started) ? "Today" : cal.isDateInYesterday(t.started) ? "Yesterday"
            : t.started.formatted(.dateTime.day().month(.abbreviated))
        var s = "\(day) \(t.started.formatted(date: .omitted, time: .shortened)) · \(t.mode.capitalized) · \(t.steps.count) \(t.steps.count == 1 ? "action" : "actions") · \(String(format: "%.1f s", t.duration))"
        if waited > 0 { s += String(format: ", %.1f s waiting for you", waited / 1000) }
        return s
    }

    /// Plain human-readable description for a History step — never exposes raw pixel
    /// coordinate wire commands like `"click 852 116"` or `"move 400 200"`.
    static func humanStepLabel(for step: Step) -> String {
        let candidate = step.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !candidate.isEmpty, !looksLikeRawCoordinates(candidate) {
            return candidate
        }
        let raw = step.line.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()
        if lower.hasPrefix("double_click") || lower.hasPrefix("double-click") { return "Double-clicked on screen" }
        if lower.hasPrefix("right_click") || lower.hasPrefix("right-click") { return "Right-clicked on screen" }
        if lower.hasPrefix("click") { return "Clicked on screen" }
        if lower.hasPrefix("move") { return "Moved the pointer" }
        if lower.hasPrefix("drag") { return "Dragged on screen" }
        if lower.hasPrefix("scroll") { return "Scrolled the screen" }
        if lower.hasPrefix("type") { return "Typed text" }
        if lower.hasPrefix("press") || lower.hasPrefix("key") { return "Pressed a key" }
        return candidate.isEmpty ? "Completed step" : candidate
    }

    private static func looksLikeRawCoordinates(_ text: String) -> Bool {
        let pattern = #"^(click|double[_-]?click|right[_-]?click|move|drag|scroll)\s+\d+(\s+\d+)+"#
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static let clockNames = ["See", "Send", "Think", "Act", "App", "Check"]
    static let clockColors: [Color] = [P.ink3, P.ink3.opacity(0.5), P.canopy, P.canopyHi.opacity(0.6), P.sky, P.sky.opacity(0.45)]

    var body: some View {
        SettingsView(state: state, initialPane: .history)
    }
}

/// Amber diagonal stripes for time spent waiting on a confirmation.
struct Hatch: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(P.hold.opacity(0.25)))
            var x: CGFloat = -size.height
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                ctx.stroke(p, with: .color(P.hold), lineWidth: 1.6)
                x += 4
            }
        }
    }
}
