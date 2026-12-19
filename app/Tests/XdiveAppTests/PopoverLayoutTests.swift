import AppKit
import SwiftUI
import Testing
import XdiveClient
import XdiveCore
@testable import XdiveApp

/// Calm Liquid Glass popover layout invariants:
/// - Width 360 before AppKit places it (#854, #1007).
/// - Idle stays compact (<= 260 pt) even when 30 historical transcripts arrive.
/// - Step trace is collapsed by default so active tasks stay serene and compact.
/// - Expanded long-running tasks cap at `PopoverView.maxCompactHeight` (420 pt),
///   scroll inside the activity area with header/wave/footer pinned, and shrink back.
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
    let host = PopoverView(state: state, maximumHeight: screenLimit, initialStepsExpanded: true).makeController()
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

    // A 60-step active task with expanded steps caps at compactLimit (420 pt) and scrolls cleanly.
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
@Test func stepsTraceIsCollapsedByDefaultAndExpandsCleanlyOnDemand() throws {
    _ = NSApplication.shared
    let suite = "ai.xdive.popover-steps-collapse-tests"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    let state = AppState(store: store)
    state.keyIsSaved = { _ in true }
    state.provider = "OpenAI"
    state.model = "gpt-6-luna"
    state.chatgptSignIn = .missing
    state.status = .connected
    state.label = .waiting
    var task = TaskRecord(id: "9", title: "Search for Jev", state: "active", started: Date(), mode: "background")
    task.steps = [
        Step(id: "c1", line: "say \"search for Jev\"", text: "Heard \"search for Jev\"", status: .done),
        Step(id: "c2", line: "click 712 116", text: "Clicked the search field", status: .done),
        Step(id: "c3", line: "type \"Jev\"", text: "Typed \"Jev\"", status: .done),
        Step(id: "c4", line: "click 852 116", text: "Press Search", status: .waiting),
        Step(id: "c5", line: "done", text: "Check the results", status: .todo),
    ]
    state.tasks = [task]
    state.actors = [
        ActorSeen(id: "ai:claude:a", name: "Ada", voice: "af_heart", working_on: "Editing", speaking: true, provider: "claude"),
        ActorSeen(id: "ai:openai:b", name: "Theo", voice: "am_adam", working_on: "Checking logs", speaking: false, provider: "openai"),
        ActorSeen(id: "ai:gemini:c", name: "Mina", voice: "bf_emma", working_on: nil, speaking: false, provider: "gemini"),
    ]

    let collapsedHost = PopoverView(state: state).makeController()
    let expandedHost = PopoverView(state: state, initialStepsExpanded: true).makeController()
    let collapsedSize = collapsedHost.preferredContentSize
    let expandedSize = expandedHost.preferredContentSize
    #expect(collapsedSize.width == 360)
    #expect(expandedSize.width == 360)
    #expect(collapsedSize.height <= 360, "default popover with collapsed steps must stay airy and compact (\(collapsedSize.height) pt)")
    #expect(expandedSize.height > collapsedSize.height + 100, "expanding the 5-step trace should reveal all step rows (\(expandedSize.height) vs \(collapsedSize.height))")
}

@Test func activeActorsFilterDropsHistoricalTranscriptsAndCapsLiveChipsToSix() {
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
        ActorSeen(id: "ai:6", name: "Neon", voice: "am_echo", working_on: "Checking UI", speaking: false),
        ActorSeen(id: "ai:7", name: "Sam", voice: "af_nova", working_on: "Shipping release", speaking: false),
        ActorSeen(id: "actor:claude:live-1", name: "Claude Code in xdive", voice: nil, working_on: "Fixing popover", speaking: false),
    ]
    let strip = ActiveActors.strip(from: historical + live, connectedNames: ["Claude Code in xdive"])
    #expect(strip.visible.count == 6)
    #expect(strip.overflowCount == 2)
    #expect(strip.visible.first?.name == "Ada", "speaking agent always comes first")
    #expect(ActiveActors.shortName(for: "Claude Code in xdive") == "xdive")
    #expect(ActiveActors.shortName(for: "Claude Code · ai-command-center") == "Claude Code")
    #expect(ActiveActors.shortName(for: "Antigravity · 7540c7ed") == "Antigravity")
    #expect(ActiveActors.shortName(for: "Ada") == "Ada")
    #expect(ActiveActors.provider(for: ActorSeen(id: "ai:claude:a", name: "Ada", voice: "af_heart", working_on: nil, speaking: true, provider: "claude")) == "anthropic")
    #expect(ActiveActors.provider(for: ActorSeen(id: "ai:openai:b", name: "Theo", voice: "am_adam", working_on: nil, speaking: false, provider: "openai")) == "openai")
    #expect(ActiveActors.provider(for: ActorSeen(id: "ai:gemini:c", name: "Mina", voice: "bf_emma", working_on: nil, speaking: false, provider: "gemini")) == "gemini")
}

@Test func chipLabelOmitsBareProviderNamesAndPreservesCustomNames() {
    // Bare provider/harness names with known logos render icon-only (nil label).
    let unnamedCases: [(String, String, String?)] = [
        ("live:1", "Claude Code", "claude"),
        ("live:2", "Claude Code · ai-command-center", "claude"),
        ("live:3", "Claude Code in xdive", "claude"),
        ("live:4", "Antigravity", "antigravity"),
        ("live:5", "Antigravity · 7540c7ed", "antigravity"),
        ("live:6", "Codex", "openai"),
        ("live:7", "OpenAI", "openai"),
        ("live:8", "ChatGPT", "openai"),
        ("live:9", "T3 Code", "t3-code"),
        ("live:10", "Gemini", "gemini"),
        ("live:11", "Cursor · xdive", "cursor"),
        ("live:12", "Claude Code", nil), // inferred from name
    ]
    for (id, name, provider) in unnamedCases {
        let actor = ActorSeen(id: id, name: name, voice: "af_heart", working_on: "Working", speaking: false, provider: provider)
        #expect(ActiveActors.chipLabel(for: actor) == nil, "expected nil chipLabel for unnamed harness \(name)")
    }

    // Custom / user-assigned names always show right beside the overlapping [Avatar]⫘[Logo] stack.
    let namedCases: [(String, String, String?, String)] = [
        ("ai:antigravity:neon", "Neon", "antigravity", "Neon"),
        ("ai:claude:ada", "Ada", "claude", "Ada"),
        ("ai:openai:builder", "Builder", "openai", "Builder"),
        ("ai:t3:sam", "Sam · xdive", "t3-code", "Sam"),
    ]
    for (id, name, provider, expected) in namedCases {
        let actor = ActorSeen(id: id, name: name, voice: "am_adam", working_on: "Shipping", speaking: false, provider: provider)
        #expect(ActiveActors.chipLabel(for: actor) == expected)
    }

    // Fallback to shortName when no official provider logo exists.
    let noLogoActor = ActorSeen(id: "live:unknown:1", name: "HelperBot", voice: "af_heart", working_on: nil, speaking: false, provider: nil)
    #expect(ActiveActors.chipLabel(for: noLogoActor) == "HelperBot")
    let customProviderActor = ActorSeen(id: "live:custom:1", name: "Claude Code", voice: "af_heart", working_on: nil, speaking: false, provider: "custom")
    #expect(ActiveActors.chipLabel(for: customProviderActor) == "Claude Code")
}

@Test func actorStatusMappingCoversSpeakingNeedsYouWorkingAndIdle() {
    let speaking = ActorSeen(id: "a1", name: "Neon", voice: "am_michael", working_on: "Talking", speaking: true, provider: "antigravity")
    let working = ActorSeen(id: "a2", name: "Claude Code", voice: "af_heart", working_on: "Running tests", speaking: false, provider: "claude")
    let idle = ActorSeen(id: "a3", name: "Codex", voice: "am_adam", working_on: "   ", speaking: false, provider: "openai")

    #expect(ActiveActors.status(for: speaking) == .speaking)
    #expect(ActiveActors.status(for: speaking, needsAttention: true) == .speaking)
    #expect(ActiveActors.status(for: working, needsAttention: true) == .needsYou)
    #expect(ActiveActors.status(for: working) == .working)
    #expect(ActiveActors.status(for: idle) == .idle)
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

private final class StubLoginItemService: LoginItemService {
    var state: LoginItemState = .off
    func register() throws { state = .on }
    func unregister() throws { state = .off }
}

@MainActor
@Test func mouseModeAndGuidedTourStayAccessibleInSettings() throws {
    _ = NSApplication.shared
    let suite = "ai.xdive.settings-mode-tour-tests"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    let state = AppState(store: store, loginItem: LaunchAtLogin(service: StubLoginItemService()))
    state.keyIsSaved = { _ in false }
    state.driveConsent = true
    state.mode = .background
    state.mode = .guide
    #expect(state.mode == .guide)
    state.mode = .drive
    #expect(state.mode == .drive)

    var tourOpened = false
    state.openInteractiveGuide = { tourOpened = true }
    let settingsHost = NSHostingController(rootView: SettingsView(state: state))
    settingsHost.view.layoutSubtreeIfNeeded()
    state.openInteractiveGuide()
    #expect(tourOpened == true)
}

@MainActor
@Test func approvePendingActionClearsWaitingStepAndFiresOverlayConfirm() throws {
    _ = NSApplication.shared
    let suite = "ai.xdive.popover-approve-tests"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    let state = AppState(store: store)
    state.keyIsSaved = { _ in true }
    state.provider = "OpenAI"
    state.model = "gpt-6-luna"
    state.status = .connected
    state.label = .waiting

    var task = TaskRecord(id: "9", title: "Search for Jev", state: "active", started: Date(), mode: "background")
    task.steps = [
        Step(id: "c1", line: "type \"Jev\"", text: "Typed \"Jev\"", status: .done),
        Step(id: "c2", line: "click 852 116", text: "Press Search", status: .waiting),
        Step(id: "c3", line: "done", text: "Check the results", status: .todo),
    ]
    state.tasks = [task]

    #expect(state.hasPendingApproval == true)
    #expect(state.pendingApprovalSummary == "Press Search")

    // Popover renders cleanly with the primary Allow + Stop CTA inside the card.
    let host = PopoverView(state: state, maximumHeight: 937).makeController()
    #expect(host.preferredContentSize.width == 360)
    #expect(host.preferredContentSize.height <= PopoverView.maxCompactHeight)

    // Clicking Allow advances the waiting step and invokes the callback.
    var callbackFired = false
    state.onApprovePending = { callbackFired = true }
    let ok = state.approvePendingAction(source: .click)
    #expect(ok == true)
    #expect(callbackFired == true)
    #expect(state.hasPendingApproval == false)
    #expect(state.label == .working)
    #expect(state.current?.steps[1].status == .active)

    // When a live BuddyModel confirmation is open (past settle time), approvePendingAction answers it true.
    var confirmed: (String, Bool)?
    state.overlay.model.onConfirm = { id, approved in confirmed = (id, approved) }
    state.overlay.model.requestConfirm(id: "confirm-42", summary: "Press Search", countdown: 3)
    state.overlay.model.confirm?.start -= 2.0
    #expect(state.hasPendingApproval == true)
    #expect(state.approvePendingAction(source: .click) == true)
    #expect(confirmed?.0 == "confirm-42")
    #expect(confirmed?.1 == true)
    #expect(state.overlay.model.confirm == nil)
}

@MainActor
@Test func tenLongNamedLiveActorsAndLongAnswerNeverOverflowPopoverWidth() throws {
    _ = NSApplication.shared
    let suite = "ai.xdive.popover-ten-actors-overflow-tests"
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
    state.answerIsProblem = false
    state.answer = "You have ten live actors running across ai-command-center, xdive, and trillion-workshop right now. Claude Code is landing the popover width and Liquid Glass contrast fix while Codex verifies."
    #expect((state.answer?.count ?? 0) >= 180)

    state.actors = [
        ActorSeen(id: "live:1", name: "Claude Code · ai-command-center", voice: "af_heart", working_on: "Fixing popover overflow", speaking: true, provider: "claude"),
        ActorSeen(id: "live:2", name: "Antigravity · 7540c7ed", voice: "bf_emma", working_on: "Inspecting popover layout", speaking: false, provider: "antigravity"),
        ActorSeen(id: "live:3", name: "Codex", voice: "am_adam", working_on: "Running test suite", speaking: false, provider: "openai"),
        ActorSeen(id: "live:4", name: "Neon", voice: "am_michael", working_on: "Auditing contrast", speaking: false, provider: "gemini"),
        ActorSeen(id: "live:5", name: "T3 Code", voice: "af_bella", working_on: "Checking release notes", speaking: false, provider: "t3-code"),
        ActorSeen(id: "live:6", name: "Cursor · trillion-workshop-experimental-branch", voice: "am_echo", working_on: "Updating docs", speaking: false, provider: "cursor"),
        ActorSeen(id: "live:7", name: "Windsurf · enterprise-monorepo-workspace", voice: "af_nova", working_on: "Refactoring", speaking: false, provider: "windsurf"),
        ActorSeen(id: "live:8", name: "SuperLongUnseparatedCustomAgentNameWithoutDotsOrSpaces", voice: "am_fenrir", working_on: "Monitoring CI", speaking: false, provider: "ollama"),
        ActorSeen(id: "live:9", name: "Goose · production-deploy-pipeline", voice: "af_sky", working_on: "Verifying health", speaking: false, provider: "goose"),
        ActorSeen(id: "live:10", name: "Aider · voice-latency-benchmark", voice: "am_onyx", working_on: "Profiling audio", speaking: false, provider: "aider"),
    ]

    let unboundedHost = PopoverView(state: state).makeController()
    unboundedHost.view.layoutSubtreeIfNeeded()
    #expect(unboundedHost.preferredContentSize.width <= 360.5,
            "unbounded popover width overflowed 360pt: \(unboundedHost.preferredContentSize.width)")
    #expect(unboundedHost.view.frame.width <= 360.5)

    let boundedHost = PopoverView(state: state, maximumHeight: 937).makeController()
    boundedHost.view.layoutSubtreeIfNeeded()
    #expect(boundedHost.preferredContentSize.width <= 360.5,
            "bounded popover width overflowed 360pt: \(boundedHost.preferredContentSize.width)")
    #expect(boundedHost.view.frame.width <= 360.5)
    #expect(boundedHost.preferredContentSize.height <= PopoverView.maxCompactHeight)
}

private final class StubHandsFreeMic: MicrophoneStreaming {
    var onChunk: ((Data) -> Void)?
    var onLevel: ((Double) -> Void)?
    var deviceID: UInt32?
    private(set) var starts = 0
    private(set) var stops = 0
    func start() throws { starts += 1 }
    func stop() { stops += 1 }
}

@MainActor
@Test func handsFreeModeOpensMicAndDrivesLiveMicLevelEvenWhenTalkModeAlreadyAlwaysListening() throws {
    _ = NSApplication.shared
    let suite = "ai.xdive.popover-handsfree-mic-tests.\(UUID().uuidString)"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }

    let mic = StubHandsFreeMic()
    let state = AppState(store: store, mic: mic)
    state.keyIsSaved = { _ in true }
    state.provider = "OpenAI"
    state.model = "gpt-6-luna"
    state.status = .connected
    state.consent = Disclosure.Consent(accepted: Set(state.recipients(includeLive: true)))
    state.startAudioWatch = { _ in {} }
    state.readPermissions = { .init(screenRecording: true, accessibility: true, microphone: .allowed) }
    state.recordReadiness = { _ in }
    state.talkModes = [
        TalkMode(id: "always-listening", name: "Always listening, sends when you pause",
                 starts: [.connected, .keyDown, .woke], stops: [.keyDown],
                 end_on_silence_ms: 800, keeps_listening: true, default: true),
        TalkMode(id: "hold", name: "Hold to talk", starts: [.keyDown], stops: [.keyUp]),
    ]

    // Talk mode already set to hands-free, connected, but mic not yet running.
    let handsFreeRow = try #require(state.talkModes.first { $0.keeps_listening == true && $0.addressed_only != true })
    state.companion.talkMode = handsFreeRow.id
    if state.listening { state.stopListening() }
    state.status = .connected
    let startsBefore = mic.starts

    state.setHandsFree(true)
    #expect(state.handsFree == true)
    #expect(state.listening == true)
    #expect(mic.starts == startsBefore + 1)

    // Simulated conversational MacBook Pro speech (RMS 0.02 -> perceptual level ~0.54)
    // flows through mic.onLevel into overlay.model.micLevel.
    let speechLevel = AudioLevel.perceptualLevel(rms: 0.02)
    #expect(speechLevel >= 0.45 && speechLevel <= 0.70)
    mic.onLevel?(speechLevel)
    for i in 1...12 {
        state.overlay.model.advance(pointer: .zero, now: 200.0 + Double(i) * (1.0 / 60.0))
    }
    #expect(state.overlay.model.micLevel > 0.30, "hands-free speech must drive visible micLevel (>0.30), got \(state.overlay.model.micLevel)")

    state.setHandsFree(false)
    #expect(state.handsFree == false)
    #expect(state.listening == false)
}
