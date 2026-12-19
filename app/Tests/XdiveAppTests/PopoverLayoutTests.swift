import AppKit
import SwiftUI
import Testing
import XdiveCore
@testable import XdiveApp

/// Compact Liquid Glass popover layout invariants:
/// - Width 360 before AppKit places it (#854, #1007).
/// - Idle stays compact (<= 260 pt) even when 30 historical transcripts arrive.
/// - Long running tasks cap at `PopoverView.maxCompactHeight` (420 pt), scroll
///   inside the activity area with header/ask/mode/footer pinned, and shrink back.
@MainActor
@Test func commandBoxGrowsToFitThenScrollsWithinTheScreenAndShrinks() async throws {
    _ = NSApplication.shared
    let suite = "ai.xdive.popover-layout-tests"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    let state = AppState(store: store)
    state.keyIsSaved = { _ in true }
    state.provider = "OpenAI"
    state.model = "gpt-6-luna"
    state.chatgptSignIn = .missing
    state.status = .connected
    state.tasks = []
    state.actors = []
    let screenLimit: CGFloat = 937  // CommandBox.maxHeight on a 1920x1080 display with the Dock
    let compactLimit = min(screenLimit, PopoverView.maxCompactHeight)
    let host = PopoverView(state: state, maximumHeight: screenLimit).makeController()
    // AppKit places the popover from this size, before the first window layout.
    #expect(host.preferredContentSize.width == 360)
    #expect(host.view.frame.width == 360)
    let window = NSWindow(contentViewController: host)
    defer { window.orderOut(nil) }

    func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = scrollView(in: child) { return scroll }
        }
        return nil
    }

    func settleCompact(expectedMax: CGFloat) async throws -> CGSize {
        for _ in 0..<120 {
            host.view.layoutSubtreeIfNeeded()
            let size = host.sizeThatFits(in: CGSize(width: 360, height: screenLimit))
            if size.width == 360, size.height > 120, size.height <= expectedMax {
                return size
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("popover did not settle under \(expectedMax) pt")
        return host.sizeThatFits(in: CGSize(width: 360, height: screenLimit))
    }

    func settleOverflow() async throws -> CGSize {
        for _ in 0..<200 {
            host.view.layoutSubtreeIfNeeded()
            let size = host.sizeThatFits(in: CGSize(width: 360, height: screenLimit))
            if let scroll = scrollView(in: host.view), let doc = scroll.documentView,
               scroll.contentSize.height > 0, doc.frame.height > scroll.contentSize.height,
               abs(size.height - compactLimit) <= 1 {
                return size
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("popover did not settle into compact scroll overflow at \(compactLimit) pt")
        return host.sizeThatFits(in: CGSize(width: 360, height: screenLimit))
    }

    let idle = try await settleCompact(expectedMax: 260)
    #expect(idle.width == 360 && idle.height <= 260)

    // 30 dead historical transcripts must NEVER inflate the popover.
    state.actors = (1...30).map { i in
        ActorSeen(id: "actor:claude:hist-\(i)", name: "Claude Code in pf-work",
                  voice: nil, working_on: "Old message \(i)", speaking: false)
    }
    try await Task.sleep(for: .milliseconds(30))
    let withHistorical = try await settleCompact(expectedMax: 260)
    #expect(abs(withHistorical.height - idle.height) <= 1, "historical transcripts must not add vertical rows")

    // A 60-step active task caps at compactLimit (420 pt) and scrolls cleanly.
    var task = TaskRecord(id: "1", title: "Test", state: "active", started: Date(), mode: "background")
    task.steps = (1...60).map { Step(id: String($0), line: "test", text: "Step \($0)", status: .done) }
    state.tasks = [task]
    let tall = try await settleOverflow()
    #expect(abs(tall.height - compactLimit) <= 1, "never taller than the compact 420 pt ceiling")
    let scroll = try #require(scrollView(in: host.view))
    let document = try #require(scroll.documentView)
    document.scrollToVisible(CGRect(x: 0, y: document.frame.maxY - 1, width: 1, height: 1))
    #expect(scroll.documentVisibleRect.maxY >= document.frame.maxY - 1, "the last step is reachable")

    // Clearing the active task shrinks right back to idle.
    state.tasks = []
    state.actors = []
    var backToIdle = CGSize.zero
    for _ in 0..<120 {
        host.view.layoutSubtreeIfNeeded()
        backToIdle = host.sizeThatFits(in: CGSize(width: 360, height: screenLimit))
        if abs(backToIdle.height - idle.height) <= 1 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(abs(backToIdle.height - idle.height) <= 1, "expected backToIdle \(backToIdle.height) to match idle \(idle.height)")
}

@MainActor
@Test func progressiveDisclosureDrawerExpandsFromCalmRestingState() throws {
    _ = NSApplication.shared
    let suite = "ai.xdive.popover-disclosure-tests"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    let state = AppState(store: store)
    state.keyIsSaved = { _ in true }
    state.provider = "OpenAI"
    state.model = "gpt-6-luna"
    state.chatgptSignIn = .missing
    state.status = .connected
    state.tasks = []
    state.actors = [
        ActorSeen(id: "ai:a", name: "Ada", voice: "af_heart", working_on: "Editing", speaking: true),
        ActorSeen(id: "ai:b", name: "Theo", voice: "am_adam", working_on: nil, speaking: false),
    ]

    let restingHost = PopoverView(state: state, initialControlsOpen: false).makeController()
    let expandedHost = PopoverView(state: state, initialControlsOpen: true).makeController()
    let restingSize = restingHost.preferredContentSize
    let expandedSize = expandedHost.preferredContentSize
    #expect(restingSize.width == 360)
    #expect(expandedSize.width == 360)
    #expect(restingSize.height <= 200, "resting state should stay calm and ultra-compact (\(restingSize.height) pt)")
    #expect(expandedSize.height > restingSize.height + 60, "opening controls drawer should reveal mode/agents/capabilities")
}

@Test func activeActorsFilterDropsHistoricalTranscriptsAndCapsLiveChipsToFour() {
    let historical = (1...25).map { i in
        ActorSeen(id: "actor:claude:dead-\(i)", name: i.isMultiple(of: 2) ? "Claude Code in pf-work" : "Claude Code in brianakhtar",
                  voice: nil, working_on: "**Why it happens** old dump \(i)", speaking: false)
    }
    let emptyStrip = ActiveActors.strip(from: historical)
    #expect(emptyStrip.visible.isEmpty)
    #expect(emptyStrip.overflowCount == 0)

    let live: [ActorSeen] = [
        ActorSeen(id: "ai:1", name: "Mina", voice: "bf_emma", working_on: nil, speaking: false),
        ActorSeen(id: "ai:2", name: "Theo", voice: "am_adam", working_on: "Checking logs", speaking: false),
        ActorSeen(id: "ai:3", name: "Ada", voice: "af_heart", working_on: "Editing clip", speaking: true),
        ActorSeen(id: "ai:4", name: "Kai", voice: "am_michael", working_on: "Building app", speaking: false),
        ActorSeen(id: "ai:5", name: "Nora", voice: "af_bella", working_on: "Running tests", speaking: false),
        ActorSeen(id: "actor:claude:live-1", name: "Claude Code in xdive", voice: nil, working_on: "Fixing popover", speaking: false),
    ]
    let strip = ActiveActors.strip(from: historical + live, connectedNames: ["Claude Code in xdive"])
    #expect(strip.visible.count == 4)
    #expect(strip.overflowCount == 2)
    #expect(strip.visible.first?.name == "Ada", "speaking agent always comes first")
    #expect(ActiveActors.shortName(for: "Claude Code in xdive") == "xdive")
    #expect(ActiveActors.shortName(for: "Ada") == "Ada")
    #expect(ActiveActors.provider(for: ActorSeen(id: "ai:claude:a", name: "Ada", voice: "af_heart", working_on: nil, speaking: true, provider: "claude")) == "anthropic")
    #expect(ActiveActors.provider(for: ActorSeen(id: "ai:openai:b", name: "Theo", voice: "am_adam", working_on: nil, speaking: false, provider: "openai")) == "openai")
    #expect(ActiveActors.provider(for: ActorSeen(id: "ai:gemini:c", name: "Mina", voice: "bf_emma", working_on: nil, speaking: false, provider: "gemini")) == "gemini")
}

@MainActor
@Test func renameActorUpdatesTeammateNameCleanly() throws {
    let suite = "ai.xdive.popover-rename-tests"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    let state = AppState(store: store)
    let ada = ActorSeen(id: "ai:claude:a", name: "Ada", voice: "af_heart", working_on: "Editing", speaking: true, provider: "claude")
    state.actors = [ada]

    #expect(state.renameActor(ada, to: "  ") == false)
    #expect(state.renameActor(ada, to: "Nova") == true)
    #expect(state.actors.first?.name == "Nova")
}
