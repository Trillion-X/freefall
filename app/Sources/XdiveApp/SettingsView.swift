import XdiveClient
import XdiveCore
import SwiftUI

/// Centralized Grade-5 plain-English help popovers shared across Settings panes.
enum SettingsHelpCatalog {
    static let agentAvatars = SettingHelpContent(
        id: "settings.agent-avatars",
        title: "Agent avatars",
        summary: "Picks the visual style for every AI teammate across your menu bar, floating cursors, and shared layers — all loaded from your unified avatar style library."
    )

    static let inputMode = SettingHelpContent(
        id: "settings.input-mode",
        title: "Input mode",
        summary: "Pick how much control agents have over your mouse and keyboard.",
        items: [
            SettingHelpItem(
                label: "Keep mouse",
                detail: "Agents click and type in the background without touching your cursor."
            ),
            SettingHelpItem(
                label: "Guide",
                detail: "Agents highlight and point on screen while you do the clicking yourself."
            ),
            SettingHelpItem(
                label: "Take over",
                detail: "Agents move your real mouse and keyboard when an app needs direct control."
            ),
        ],
        maxWidth: 312
    )

    static let actionSpeed = SettingHelpContent(
        id: "settings.action-speed",
        title: "Action speed",
        summary: "Careful waits for your screen to settle after every step. Fast moves straight into the next action."
    )

    static let showBuddy = SettingHelpContent(
        id: "settings.show-buddy",
        title: "Show the buddy",
        summary: "Shows the small live floating companion badge on your screen so you can see when xdive is listening or working."
    )

    static let followCursor = SettingHelpContent(
        id: "settings.follow-cursor",
        title: "Follow my cursor when idle",
        summary: "Keeps the companion near your pointer while idle so you don't have to look across the screen."
    )

    static let modelSeesDrawings = SettingHelpContent(
        id: "settings.model-sees-drawings",
        title: "Let the model see its drawings",
        summary: "Includes xdive's arrows and boxes in screenshots so the agent can check where it pointed. Always off in Private mode."
    )

    static let countdown = SettingHelpContent(
        id: "settings.countdown",
        title: "Confirmation countdown",
        summary: "How many seconds xdive waits for your OK before canceling a risky step. Nothing happens unless you click Now."
    )

    static let allowDrive = SettingHelpContent(
        id: "settings.allow-drive",
        title: "Allow Drive mode",
        summary: "Lets agents use your real mouse and keyboard when an app needs direct control. Press Esc twice anytime to stop immediately."
    )

    static let pointerTolerance = SettingHelpContent(
        id: "settings.pointer-tolerance",
        title: "Pointer tolerance",
        summary: "How far you need to nudge your mouse before xdive pauses and hands control straight back to you."
    )

    static let voiceLocal = SettingHelpContent(
        id: "settings.voice-local",
        title: "Voice stays on this Mac",
        summary: "Turns your speech into words right on your Mac so no audio leaves your computer. Live streaming stays off while this is on."
    )

    static let voiceEngine = SettingHelpContent(
        id: "settings.voice-engine",
        title: "Voice engine",
        summary: "Choose whether spoken replies are generated locally on your Mac for free, or streamed from OpenAI using your API key."
    )

    static let shareScope = SettingHelpContent(
        id: "settings.share-scope",
        title: "What leaves your Mac",
        summary: "Whole screen lets agents help across any open window. Private mode shares only one chosen app and blacks out everything else."
    )

    static let modelSeesXdive = SettingHelpContent(
        id: "settings.model-sees-xdive",
        title: "Let the model see xdive",
        summary: "Turn this off to hide the buddy, floating pills, and popover from screenshots sent to the model."
    )

    static let localMemory = SettingHelpContent(
        id: "settings.local-memory",
        title: "Local memory",
        summary: "Saves a short summary of your recent tasks and preferences on this Mac so you don't have to repeat yourself."
    )

    static let allGeneral: [SettingHelpContent] = [
        agentAvatars, inputMode, actionSpeed, showBuddy, followCursor, modelSeesDrawings,
    ]
}

/// Settings: Native macOS Liquid Glass `NavigationSplitView` sidebar + divider-free `UnifiedActionCard` panes.
struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general = "General", profiles = "Profiles", voice = "Voice", models = "Models", safety = "Safety", shortcuts = "Shortcuts", privacy = "Privacy", about = "About"
        var id: String { rawValue }

        var iconSymbol: String {
            switch self {
            case .general: return "gearshape.fill"
            case .profiles: return "person.crop.circle.fill"
            case .voice: return "mic.fill"
            case .models: return "cpu"
            case .safety: return "shield.fill"
            case .shortcuts: return "command"
            case .privacy: return "lock.fill"
            case .about: return "info"
            }
        }

        var badgeTone: TactileIconBadge.Tone {
            switch self {
            case .general: return .graphite
            case .profiles: return .cobalt
            case .voice: return .crimson
            case .models: return .indigo
            case .safety: return .amber
            case .shortcuts: return .slate
            case .privacy: return .emerald
            case .about: return .graphite
            }
        }

        /// Plain-language search terms matched by the sidebar filter.
        var searchKeywords: [String] {
            switch self {
            case .general:
                return ["general", "appearance", "avatar", "avatars", "globs", "characters", "notion", "geometric", "shapes", "vrm", "3d", "seed-san", "input mode", "speed", "buddy", "cursor", "drawing", "startup", "login", "updates", "onboarding", "tour"]
            case .profiles:
                return ["profiles", "profile", "voice signature", "face", "silent speech", "gestures", "biometrics", "account", "person"]
            case .voice:
                return ["voice", "microphone", "speech", "whisper", "language", "tts", "spoken", "replies", "rate", "local"]
            case .models:
                return ["models", "model", "provider", "openai", "claude", "anthropic", "gemini", "ollama", "lm studio", "mlx", "byo", "harness", "harnesses", "api key", "keychain", "chatgpt", "brain"]
            case .safety:
                return ["safety", "confirm", "risky", "countdown", "drive", "esc", "stop", "pointer tolerance"]
            case .shortcuts:
                return ["shortcuts", "keys", "hotkey", "push to talk", "command box", "stop"]
            case .privacy:
                return ["privacy", "private mode", "screen", "memory", "notes", "permissions", "accessibility", "recording"]
            case .about:
                return ["about", "version", "diagnostic", "report", "support"]
            }
        }

        /// Returns all panes matching `query` (case-insensitive across title and keywords).
        static func matching(_ query: String) -> [Pane] {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmed.isEmpty else { return allCases }
            let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            return allCases.filter { pane in
                let haystack = ([pane.rawValue.lowercased()] + pane.searchKeywords).joined(separator: " ")
                return tokens.allSatisfy { haystack.contains($0) }
            }
        }
    }

    @ObservedObject var state: AppState
    @ViewState var pane: Pane? = .general
    @ViewState var sidebarSearch = ""
    @StateObject var mic = MicrophonePermission()
    @StateObject var appNotes = AppNotesModel()
    @ViewState private var serverVoices: [VoiceChoice] = []
    @ViewState var reportNote: String?
    @ViewState var noteApp = ""
    @ViewState var noteText = ""
    /// The app whose notes Remove is about to delete (asks first).
    @ViewState var removeNotesApp: String?
    @ViewState private var showingMembershipCard = false

    private var activeProfileDisplayName: String {
        let trimmed = state.activeProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Primary Profile" : trimmed
    }

    private var sidebarProfileSummary: PersonProfileSummary {
        PersonProfileSummary(
            id: "human:\(activeProfileDisplayName.lowercased().replacingOccurrences(of: " ", with: "-"))",
            name: activeProfileDisplayName,
            actorKind: "human",
            active: true,
            voiceSamplesCount: 1,
            faceSamplesCount: 1,
            voiceSignature: .ready,
            faceRecognition: .ready,
            silentSpeech: .empty,
            customGestures: ProfileSetupStatus(completed: true, summary: "Ready", count: 5),
            gestures: PersonProfileSummary.defaultGestures(),
            voiceBands: [0.42, 0.72, 0.88, 0.76, 0.61, 0.54, 0.68, 0.44, 0.37, 0.29, 0.24, 0.19]
        )
    }

    var body: some View {
        NavigationSplitView {
            SettingsNativeSidebarList(
                selectedPane: $pane,
                searchText: $sidebarSearch,
                profile: sidebarProfileSummary
            )
            .navigationSplitViewColumnWidth(min: 204, ideal: 214, max: 236)
        } detail: {
            Group {
                switch pane ?? .general {
                case .general: general
                case .profiles: ProfileSetupView(state: state)
                case .models: models
                case .safety: safety
                case .privacy: privacy
                case .shortcuts: shortcuts
                case .voice: voice
                case .about: about
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toggleStyle(CanopySwitch())
            .safeAreaInset(edge: .top, spacing: 0) {
                if (pane ?? .general) != .profiles {
                    Text((pane ?? .general).rawValue)
                        .font(T.title)
                        .foregroundStyle(P.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 22)
                        .padding(.top, 14)
                        .padding(.bottom, 6)
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .tint(P.canopy)
        .frame(width: 760, height: 580)
        .settingHelpPopoverOverlay()
    }

    // MARK: - General

    var general: some View {
        SettingsPaneScroll {
            VStack(alignment: .leading, spacing: Theme.Space.s8) {
                Text("Appearance")
                    .font(T.caption)
                    .foregroundStyle(P.ink3)
                    .padding(.horizontal, Theme.Space.s4)

                AvatarStylePickerRow()
            }

            SettingsSection(title: "Behavior") {
                SettingsRow(
                    title: "Input mode",
                    help: SettingsHelpCatalog.inputMode
                ) {
                    ModeSegments(mode: $state.mode, driveAllowed: state.driveConsent)
                        .frame(width: 312)
                }

                SettingsRow(
                    title: "Speed",
                    subtitle: "Careful waits for the screen to settle after every step.",
                    help: SettingsHelpCatalog.actionSpeed
                ) {
                    HStack(spacing: 8) {
                        Text("Careful").font(T.caption).foregroundStyle(P.ink3)
                        Slider(value: $state.speed, in: 0...1, step: 0.5)
                            .frame(width: 140)
                            .accessibilityLabel("Speed")
                        Text("Fast").font(T.caption).foregroundStyle(P.ink3)
                    }
                }

                SettingsToggleRow(
                    title: "Show the buddy",
                    help: SettingsHelpCatalog.showBuddy,
                    isOn: $state.showBuddy
                )

                SettingsToggleRow(
                    title: "Follow my cursor when idle",
                    help: SettingsHelpCatalog.followCursor,
                    isOn: $state.followCursor
                )

                SettingsRow(title: "Listening pill position") {
                    Button("Reset to default") { state.resetFloatingPillPosition() }
                        .buttonStyle(SecondaryButton())
                        .disabled(!state.hasCustomFloatingPillOffset)
                        .accessibilityHint("Moves the floating listening pill back to its default screen position.")
                }
            }

            SettingsSection(title: "Drawing on screen") {
                SettingsToggleRow(
                    title: "Let xdive draw on my screen",
                    subtitle: "Boxes, arrows, numbered steps, notes and written answers. Esc clears them; click one to dismiss it.",
                    isOn: $state.drawingOn
                )

                SettingsToggleRow(
                    title: "Let the model see its drawings",
                    subtitle: "On: the drawings are in the screenshots, so the model can check where it drew. Private mode never includes them.",
                    help: SettingsHelpCatalog.modelSeesDrawings,
                    isOn: $state.drawingsVisible
                )

                SettingsRow(title: "Pointer speed") {
                    Picker("Pointer speed", selection: $state.cursorSpeed) {
                        Text("Slow").tag(Theme.Buddy.Speed.slow)
                        Text("Normal").tag(Theme.Buddy.Speed.normal)
                        Text("Fast").tag(Theme.Buddy.Speed.fast)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                }
            }

            startupSection
            safetySection
            brainSection

            SettingsSection(title: "Setup") {
                SettingsRow(title: "Onboarding") {
                    Button("Run onboarding again") { state.runOnboarding() }
                        .buttonStyle(SecondaryButton())
                        .accessibilityHint("Opens the first-run setup from the start. Your settings and consent stay.")
                }
                SettingsRow(title: "Guided tour") {
                    Button("Start interactive tour") { state.openInteractiveGuide() }
                        .buttonStyle(SecondaryButton())
                        .accessibilityHint("Starts the interactive guided walkthrough.")
                }
            }
        }
    }

    // MARK: - Safety

    var safetySection: some View {
        SettingsSection(title: "Safety") {
            SettingsToggleRow(
                title: "Ask before sending, deleting, paying or entering a password",
                subtitle: "Off: xdive asks only before quitting an app or closing a window or tab.",
                isOn: $state.confirmRisky
            )

            SettingsRow(
                title: "Countdown",
                subtitle: "How long a confirmation waits. If you don't choose Now, xdive does not do it.",
                help: SettingsHelpCatalog.countdown
            ) {
                HStack(spacing: 8) {
                    Text("\(state.countdown) s")
                        .font(T.mono.monospacedDigit())
                        .foregroundStyle(P.ink2)
                    Stepper("", value: $state.countdown, in: 1...10)
                        .labelsHidden()
                }
            }

            SettingsToggleRow(
                title: "Allow Drive mode",
                subtitle: "Drive uses your real mouse and keyboard. Press Esc twice to stop.",
                help: SettingsHelpCatalog.allowDrive,
                isOn: $state.driveConsent
            )

            SettingsRow(title: "Stop") {
                Text("Esc twice, always on")
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
            }

            SettingsRow(
                title: "Pointer tolerance",
                subtitle: state.pointerTolerance.note + " Used in Drive and Dry-run.",
                help: SettingsHelpCatalog.pointerTolerance
            ) {
                Picker("Pointer tolerance", selection: $state.pointerTolerance) {
                    ForEach(PointerTolerance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 220)
            }
        }
    }

    // MARK: - Brain

    var brainSection: some View {
        SettingsSection(title: "Brain") {
            SettingsRow(title: "Brain") {
                HStack(spacing: 8) {
                    statusDot
                    TextField("", text: $state.brainURL)
                        .font(T.mono)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 210)
                    if case .unreachable = state.status {
                        Button("Retry") { state.connect() }
                            .buttonStyle(SecondaryButton())
                    }
                }
            }

            if let note = state.brainNote {
                Text(note)
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }

            SettingsToggleRow(
                title: "Start the brain automatically",
                subtitle: "When nothing answers at a local brain URL, xdive starts one with your model and keys.",
                isOn: $state.autoStartBrain
            )

            SettingsRow(title: "Provider and model") {
                HStack(spacing: 8) {
                    ProviderLogoView(provider: state.provider, size: 16)
                    Picker("", selection: Binding(get: { state.provider }, set: { name in
                        state.provider = name
                        state.model = ModelChoice.preselectedModel(provider: name)
                        state.brainSettingsChanged()
                    })) {
                        ForEach(BrainLaunch.providers, id: \.name) { Text($0.name).tag($0.name) }
                    }
                    .labelsHidden()
                    .frame(width: 110)
                    TextField("", text: $state.model)
                        .font(T.mono)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 130)
                        .onSubmit { state.brainSettingsChanged() }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                ModelPicksNote(provider: state.provider, model: state.model)
                ChatGPTPlanRow(state: state)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }

    var statusDot: some View {
        let (text, color): (String, Color) = {
            switch state.status {
            case .connected: return ("Connected", P.landed)
            case .connecting: return ("Connecting", P.hold)
            case .unreachable: return ("Not reachable", P.cutaway)
            case .off: return ("Not connected", P.ink3)
            }
        }()
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(T.caption).foregroundStyle(P.ink2)
        }
    }

    // MARK: - Models

    @ViewState var keyDraft = KeychainDraft()
    @ViewState var keyAccount = "OPENAI_API_KEY"

    var models: some View {
        SettingsPaneScroll {
            brainSection
            HarnessesAndBYOModelsSection()
            SettingsSection(title: "API keys") {
                SettingsRow(title: "Key") {
                    Picker("Key", selection: $keyAccount) {
                        ForEach(BrainLaunch.keyAccounts, id: \.self) { Text($0).font(T.mono) }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                    .onChange(of: keyAccount) { _, _ in
                        keyDraft = KeychainDraft()
                    }
                }
                if KeychainStore.has(account: keyAccount) && !keyDraft.replacing {
                    SettingsRow(title: "Saved in Keychain") {
                        Button("Replace") { keyDraft.beginReplacement() }
                            .buttonStyle(SecondaryButton())
                    }
                } else {
                    HStack(spacing: 8) {
                        SecureField("Paste the key", text: $keyDraft.value)
                            .textFieldStyle(.roundedBorder)
                        Button("Save") {
                            if keyDraft.save(using: { KeychainStore.save($0, account: keyAccount) }) {
                                state.keySaved(account: keyAccount)
                            }
                        }
                        .buttonStyle(PrimaryButton())
                        .disabled(!keyDraft.canSave)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                if keyDraft.saveFailed {
                    Text("Could not save to Keychain. Try again.")
                        .font(T.callout)
                        .foregroundStyle(P.cutaway)
                        .padding(.horizontal, 10)
                }
                Text("Keys stay in your login Keychain. xdive hands the selected model's key (and the OpenAI key, for voice) only to the brain it starts on this Mac, as that process's environment: never over the network, never to files or logs. Saving a key or changing the model restarts that brain. A brain you start yourself, or a remote one, uses its own environment.")
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
        }
    }

    var safety: some View {
        SettingsPaneScroll { safetySection }
    }

    // MARK: - Privacy

    var privacy: some View {
        SettingsPaneScroll {
            SettingsSection(title: "What leaves your Mac") {
                SettingsRow(
                    title: "Share",
                    help: SettingsHelpCatalog.shareScope
                ) {
                    Picker("Share", selection: $state.captureMode) {
                        Text("Whole screen").tag(CaptureMode.screen)
                        Text("Private mode: one app").tag(CaptureMode.app)
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }
                if state.captureMode == .app {
                    SettingsRow(title: "App to share") {
                        Picker("App to share", selection: $state.privateApp) {
                            Text("Pick an app").tag("")
                            ForEach(Self.appChoices(state.privateApp), id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 210)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(state.sendingText + ".").font(T.callout).foregroundStyle(P.ink2)
                    Text(state.captureMode == .screen
                         ? "Every window on the display you are using streams to the model while xdive runs, plus your voice and the text of the app you are using."
                         : "Only that app's windows are sent; everything else is blacked out, and xdive reads and acts in that app only.")
                        .font(T.callout).foregroundStyle(P.ink2)
                    if state.companion.memoryEnabled {
                        Text(state.shownRecipients.isEmpty ? Disclosure.memoryLocal : Disclosure.memorySent)
                            .font(T.callout).foregroundStyle(P.ink2)
                    }
                    if appNotes.answer.enabled, !appNotes.answer.apps.isEmpty {
                        Text(Disclosure.appNotesLine(recipient: state.notesRecipient))
                            .font(T.callout).foregroundStyle(P.ink2)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }

            SettingsSection(title: "What the model sees") {
                SettingsToggleRow(
                    title: "Let the model see xdive",
                    subtitle: "Off: the buddy, pills and popover are hidden from screen capture.",
                    help: SettingsHelpCatalog.modelSeesXdive,
                    isOn: $state.letModelSeeFreefall
                )
            }

            memorySection
            appNotesSection

            SettingsSection(title: "Permissions") {
                let granted = state.currentPermissions()
                permissionRow("Screen Recording", granted.screenRecordingWorks) {
                    PermissionsModel.open("Privacy_ScreenCapture")
                }
                permissionRow(ControlPermission.name(), granted.accessibility) {
                    PermissionsModel.open("Privacy_Accessibility")
                }
                if let note = ControlPermission.note() {
                    Text(note).font(T.callout).foregroundStyle(P.ink2).padding(.horizontal, 10)
                }
                if let stale = InputReadiness.staleGrantNote(granted) {
                    Text(stale).font(T.callout).foregroundStyle(P.ink2).padding(.horizontal, 10)
                }
                permissionRow("Microphone", mic.status == .authorized,
                              button: mic.status == .notDetermined ? "Allow" : "Open") {
                    Task { await mic.resolve { PermissionsModel.open("Privacy_Microphone") } }
                }
                .disabled(mic.requesting)
                .onAppear { mic.refresh() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    mic.refresh()
                }
            }
        }
    }

    /// Running apps for the Private mode picker, keeping the saved one listed.
    static func appChoices(_ saved: String) -> [String] {
        var apps = AppState.shareableApps()
        if !saved.isEmpty, !apps.contains(saved) { apps.insert(saved, at: 0) }
        return apps
    }

    func permissionRow(_ name: String, _ ok: Bool, button: String = "Open", action: @escaping () -> Void) -> some View {
        SettingsRow(title: name) {
            HStack(spacing: 8) {
                Image(systemName: ok ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(ok ? P.landed : P.ink3)
                Button(button, action: action)
                    .buttonStyle(SecondaryButton())
            }
        }
    }

    // MARK: - Shortcuts

    var shortcuts: some View {
        SettingsPaneScroll {
            SettingsSection(title: "Keys") {
                SettingsRow(title: "Push to talk (hold)") {
                    ShortcutRecorder(current: state.companion.talk, others: [state.companion.stop, state.companion.open],
                                     clearable: false) { s in
                        if let s { state.companion.talk = s }
                    }
                }
                SettingsRow(title: "Open the command box") {
                    ShortcutRecorder(current: state.companion.open, others: [state.companion.talk, state.companion.stop],
                                     clearable: true) { s in
                        state.companion.open = s
                    }
                }
                if let note = state.openShortcutNote {
                    Text(note).font(T.callout).foregroundStyle(P.cutaway).padding(.horizontal, 10)
                }
                SettingsRow(title: "Stop everything") { Keycap(text: "Esc Esc") }
                SettingsRow(title: "Also stop with") {
                    ShortcutRecorder(current: state.companion.stop, others: [state.companion.talk, state.companion.open],
                                     clearable: true) { s in
                        state.companion.stop = s
                    }
                }
                SettingsRow(title: "Confirm / cancel") {
                    HStack { Keycap(text: "Return"); Keycap(text: "Esc") }
                }
                if let note = state.shortcutNote {
                    Text(note).font(T.callout).foregroundStyle(P.cutaway).padding(.horizontal, 10)
                }
                Text("Esc twice always stops everything and cannot be changed. Shortcuts macOS already uses (Spotlight, screenshots, app switching and others) are refused.")
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                if state.companion.talk != .defaultTalk {
                    Button("Restore ⌃⌥") { state.companion.talk = .defaultTalk }
                        .buttonStyle(LinkButton())
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                }
            }
        }
    }

    // MARK: - Voice

    @ViewState var microphoneList: [AudioInputDevice] = []

    var voice: some View {
        SettingsPaneScroll {
            SettingsSection(title: "Voice") {
                SettingsRow(title: "Microphone") {
                    Picker("Microphone", selection: Binding(get: { state.companion.microphoneUID ?? "" },
                                                            set: { state.companion.microphoneUID = $0.isEmpty ? nil : $0 })) {
                        Text("System default").tag("")
                        ForEach(microphoneList) { Text($0.name).tag($0.uid) }
                        if let uid = state.companion.microphoneUID, MicrophoneChoice.resolve(uid: uid, in: microphoneList) == nil {
                            Text("Not connected (system default)").tag(uid)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
                SettingsRow(title: "Format") {
                    Text("24 kHz mono, 40 ms chunks").font(T.mono).foregroundStyle(P.ink2)
                }
                Text("The microphone opens while you hold the talk keys, and stays open while Live is on. A chosen microphone that is unplugged falls back to the system default.")
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }

            SettingsSection(title: "Speech to text") {
                SettingsToggleRow(
                    title: "Voice stays on this Mac",
                    subtitle: "Your speech is turned into text on this Mac, never sent to a cloud service (by the speech model the Workshop keeps, or by a Whisper server on this Mac when none is found, \(BrainLaunch.Voice.localURL)). The text of your request still goes to the model you picked. Live mode stays off while this is on, because it streams your voice to its model.",
                    help: SettingsHelpCatalog.voiceLocal,
                    isOn: Binding(get: { state.voiceLocal }, set: { on in state.setVoiceLocal(on) })
                )
                if let m = LocalSpeechModel.named(state.speechModel) {
                    Text("\(m.name) is picked below, in Speech recognition. Live mode stays off while it is, even with this switch off.")
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                        .padding(.horizontal, 10)
                }
                SettingsRow(
                    title: "Language",
                    subtitle: "The language you speak. It goes to speech to text and tells the model how to read your request."
                ) {
                    Picker("Language", selection: Binding(get: { state.voiceLanguage }, set: { code in
                        state.voiceLanguage = code
                        state.brainSettingsChanged()
                    })) {
                        ForEach(BrainLaunch.Voice.languages, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
            }

            SpeechRecognitionSection(state: state)

            SettingsSection(title: "Spoken replies") {
                SettingsToggleRow(
                    title: "Speak replies",
                    subtitle: "Off by default. Answers are always written on screen; this reads them out loud too.",
                    isOn: $state.voiceOn
                )
                SettingsRow(
                    title: "Voice engine",
                    help: SettingsHelpCatalog.voiceEngine
                ) {
                    Picker("Voice engine", selection: $state.voiceEngine) {
                        Text("This Mac's voice server").tag(SpeechSettings.Engine.voiceServer)
                        Text("OpenAI (cloud)").tag(SpeechSettings.Engine.openai)
                    }
                    .labelsHidden()
                    .frame(width: 210)
                    .disabled(!state.voiceOn)
                    .onChange(of: state.voiceEngine) { _, _ in state.voiceName = "" }
                }
                SettingsRow(title: "Voice") {
                    Picker("Voice", selection: $state.voiceName) {
                        Text("Default").tag("")
                        if state.voiceEngine == .voiceServer {
                            ForEach(serverVoices, id: \.id) { v in Text(v.label).tag(v.id) }
                        } else {
                            ForEach(SpeechSettings.cloudVoices, id: \.self) { Text($0.capitalized).tag($0) }
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                    .disabled(!state.voiceOn)
                    .task { serverVoices = await VoiceServerSpeech.voices() }
                }
                SettingsRow(title: "Rate") {
                    HStack(spacing: 8) {
                        Text("Slow").font(T.caption).foregroundStyle(P.ink3)
                        Slider(value: $state.voiceRate, in: 0...1)
                            .frame(width: 140)
                            .accessibilityLabel("Speech rate")
                        Text("Fast").font(T.caption).foregroundStyle(P.ink3)
                    }
                    .disabled(!state.voiceOn)
                }
                SettingsRow(title: "Test") {
                    Button("Play a test reply") { state.playTestReply() }
                        .buttonStyle(SecondaryButton())
                        .disabled(!state.voiceOn)
                        .accessibilityHint("Speaks one sample line in the chosen voice. No microphone needed.")
                }
                Text(state.voiceEngine == .voiceServer
                     ? "Spoken by this Mac's voice server: no key, nothing leaves your computer. The talk keys or Esc stop it at once."
                     : (KeychainStore.has(account: "OPENAI_API_KEY")
                        ? "Each reply's text goes to OpenAI with your OpenAI key and plays as it streams. The talk keys or Esc stop it at once."
                        : "Needs an OpenAI key (Settings > Models). Until then replies are spoken by this Mac's voice server."))
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
        }
        .onAppear { microphoneList = state.microphones.inputDevices() }
    }

    // MARK: - Startup

    @ViewState var launchAtLogin = false
    @ViewState var launchNote: String?

    var startupSection: some View {
        SettingsSection(title: "Startup") {
            SettingsToggleRow(
                title: "Open xdive at login",
                subtitle: launchNote,
                isOn: Binding(get: { launchAtLogin }, set: { on in
                    state.loginItem.set(on)
                    launchAtLogin = state.loginItem.isOn
                    launchNote = state.loginItem.note
                })
            )
            SettingsToggleRow(
                title: "Check for updates once a day",
                subtitle: "Asks GitHub for a newer signed release and only tells you; nothing downloads without your OK. Off: xdive checks only when you pick Check for Updates in the menu-bar icon's right-click menu.",
                isOn: $state.updateDaily
            )
        }
        .onAppear {
            launchAtLogin = state.loginItem.isOn
            launchNote = state.loginItem.note
        }
    }

    // MARK: - Memory & App Notes

    @ViewState var memoryContents = MemoryStore.Contents()

    var memorySection: some View {
        SettingsSection(title: "Memory") {
            SettingsToggleRow(
                title: "Remember my recent tasks and preferences",
                subtitle: "Kept only on this Mac in ~/.xdive/memory.json (readable by you alone). A short summary goes to the model you picked with each request, so it plans with your context. Nothing else leaves the Mac.",
                help: SettingsHelpCatalog.localMemory,
                isOn: $state.companion.memoryEnabled
            )
            if memoryContents.isEmpty {
                Text("Nothing remembered yet.")
                    .font(T.callout)
                    .foregroundStyle(P.ink3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            } else {
                ForEach(memoryContents.preferences) { e in
                    SettingsRow(title: "Preference") {
                        Text(e.text).font(T.callout).lineLimit(2).textSelection(.enabled)
                    }
                }
                ForEach(memoryContents.tasks) { e in
                    SettingsRow(title: "Task") {
                        Text(e.text).font(T.callout).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    }
                }
            }
            HStack {
                Button("Clear memory") {
                    state.clearMemory()
                    memoryContents = state.memory.load()
                }
                .buttonStyle(SecondaryButton())
                .disabled(memoryContents.isEmpty)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .onAppear { memoryContents = state.memory.load() }
    }

    /// Per-app notes (#143): the brain keeps them and sends an app's notes
    /// only while that app is the one Freefall works in or the one in front.
    var appNotesSection: some View {
        SettingsSection(title: "Notes for one app") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Instructions the model follows in one app only, such as how to sign emails in your mail app. An app's notes are sent only with requests while that app is the one xdive works in or the one in front, never for other apps. They never turn confirmations off.")
                    .font(T.callout).foregroundStyle(P.ink2)
                Text(Disclosure.appNotesLine(recipient: state.notesRecipient))
                    .font(T.callout).foregroundStyle(P.ink2)
                if !appNotes.answer.enabled {
                    Text("Notes are off in the brain's config (app_notes = false), so none are sent.")
                        .font(T.callout).foregroundStyle(P.ink3)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            ForEach(appNotes.answer.appNames, id: \.self) { app in
                SettingsRow(title: app) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array((appNotes.answer.apps[app] ?? []).enumerated()), id: \.offset) { _, line in
                                Text(line).font(T.callout).lineLimit(2).textSelection(.enabled)
                            }
                        }
                        Button("Remove") { removeNotesApp = app }
                            .buttonStyle(SecondaryButton())
                            .disabled(appNotes.working)
                    }
                }
            }

            SettingsRow(title: "App") {
                Picker("App", selection: $noteApp) {
                    Text("Choose a running app").tag("")
                    ForEach(appNotes.choices, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(width: 210)
            }

            HStack(spacing: 8) {
                TextField("Note", text: $noteText, prompt: Text("One line, up to 200 characters"))
                    .textFieldStyle(.roundedBorder)
                Button("Add note") {
                    appNotes.add(app: noteApp, note: noteText) { ok in if ok { noteText = "" } }
                }
                .buttonStyle(SecondaryButton())
                .disabled(appNotes.working || noteApp.isEmpty || noteText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            if let why = appNotes.error {
                Text(why).font(T.callout).foregroundStyle(P.cutaway).padding(.horizontal, 10)
            }
        }
        .confirmationDialog(
            "Remove all notes for \(removeNotesApp ?? "this app")?",
            isPresented: Binding(get: { removeNotesApp != nil }, set: { if !$0 { removeNotesApp = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove all notes", role: .destructive) {
                if let app = removeNotesApp { appNotes.remove(app: app) }
                removeNotesApp = nil
            }
            Button("Cancel", role: .cancel) { removeNotesApp = nil }
        } message: {
            Text("Every note for this app is deleted. This cannot be undone.")
        }
        .onAppear {
            appNotes.refreshChoices()
            appNotes.refresh()
        }
    }

    // MARK: - About

    var about: some View {
        SettingsPaneScroll {
            UnifiedActionCard(spacing: 4) {
                HStack(spacing: 12) {
                    DropMark(size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("xdive").font(T.title).foregroundStyle(P.ink)
                        Text("Version \(Freefall.version). Open source, model-agnostic.")
                            .font(T.callout)
                            .foregroundStyle(P.ink2)
                    }
                    Spacer()
                    Button("Membership Card") { showingMembershipCard = true }
                        .buttonStyle(SecondaryButton())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .sheet(isPresented: $showingMembershipCard) { MembershipCardSheet(state: state) }

            SettingsSection(title: "Something not working?") {
                SettingsRow(title: "Diagnostic report", subtitle: DiagnosticReport.contents) {
                    HStack(spacing: 8) {
                        if let reportNote {
                            Text(reportNote).font(T.caption).foregroundStyle(P.ink2)
                        }
                        Button("Copy a report") {
                            reportNote = state.pasteboard.write(state.diagnosticReport()) ? "Copied" : "Could not copy"
                        }
                        .buttonStyle(SecondaryButton())
                    }
                }
            }
        }
    }
}

// MARK: - Shared Divider-Free Settings Layout Primitives (ZERO ALL-CAPS, ZERO Form Dividers)

struct SettingsPaneScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                content()
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 22)
        }
    }
}

/// Clean sentence-case section heading placed ABOVE a canonical divider-free `UnifiedActionCard`.
struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            Text(title)
                .font(T.caption)
                .foregroundStyle(P.ink3)
                .padding(.horizontal, Theme.Space.s4)

            UnifiedActionCard(spacing: 4) {
                content()
            }
        }
    }
}

/// Divider-free settings row inside `UnifiedActionCard` with optional `?` help popover button.
struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var help: SettingHelpContent? = nil
    @ViewBuilder let trailing: () -> Trailing

    @ViewState private var hovered = false

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.s12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(P.ink)
                    if let help {
                        SettingHelpButton(help)
                    }
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Theme.Space.s8)
            trailing()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .fill(hovered ? P.glassHover : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        .onHover { hovered = $0 }
    }
}

/// Divider-free toggle row reusing `SettingsRow` + `CanopySwitchTrack`.
struct SettingsToggleRow: View {
    let title: String
    var subtitle: String? = nil
    var help: SettingHelpContent? = nil
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle, help: help) {
            Button {
                isOn.toggle()
            } label: {
                CanopySwitchTrack(isOn: isOn)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(isOn ? "On" : "Off")
        }
    }
}

// MARK: - V80-7 Harnesses & BYO Models (Divider-Free UnifiedActionCard + @ViewState)

private struct HarnessesAndBYOModelsSection: View {
    @ViewState private var harnesses: [HarnessStatus] = []
    @ViewState private var showAllHarnesses = false

    @ViewState private var providerTemplates: [BYOProviderTemplate] = []
    @ViewState private var customModels: [BYOModelEntry] = []
    @ViewState private var showingAddForm = false

    @ViewState private var selectedPresetId = "ollama"
    @ViewState private var draftDisplayName = ""
    @ViewState private var draftBaseURL = "http://127.0.0.1:11434/v1"
    @ViewState private var draftModelId = ""
    @ViewState private var draftAPIStyle = "openai-compatible"
    @ViewState private var draftAPIKey = ""
    @ViewState private var draftError: String?

    private let store = BYOModelStore()
    private let featuredPresetIds = [
        "ollama", "lm-studio", "mlx-local", "muse-glimmer-local", "openrouter", "groq", "deepseek", "custom-openai-compatible",
    ]

    private var installedCount: Int { harnesses.filter(\.installed).count }

    private var visibleHarnesses: [HarnessStatus] {
        if showAllHarnesses { return harnesses }
        let highlighted = harnesses.filter { $0.installed || $0.definition.category == "protocol" }
        return highlighted.isEmpty ? Array(harnesses.prefix(6)) : highlighted
    }

    private var quickPresets: [BYOProviderTemplate] {
        let byId = Dictionary(uniqueKeysWithValues: providerTemplates.map { ($0.id, $0) })
        let ordered = featuredPresetIds.compactMap { byId[$0] }
        return ordered.isEmpty ? Array(providerTemplates.prefix(7)) : ordered
    }

    private var selectedTemplate: BYOProviderTemplate? {
        providerTemplates.first(where: { $0.id == selectedPresetId })
    }

    var body: some View {
        SettingsSection(title: "Harnesses & BYO Models") {
            VStack(alignment: .leading, spacing: Theme.Space.s12) {
                harnessesCard
                byoModelsCard
            }
            .padding(6)
        }
        .onAppear(perform: reloadAll)
    }

    private var harnessesCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            HStack(spacing: Theme.Space.s8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Agent Harnesses").font(T.headline).foregroundStyle(P.ink)
                    Text("Non-invasive local detection across CLI, IDE, and protocol harnesses.")
                        .font(T.caption).foregroundStyle(P.ink3)
                }
                Spacer()
                Text(installedCount == 1 ? "1 detected" : "\(installedCount) detected")
                    .font(T.caption)
                    .foregroundStyle(installedCount > 0 ? P.landed : P.ink3)
                    .padding(.horizontal, Theme.Space.s8)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                            .fill(installedCount > 0 ? P.landedSoft : P.glassWell)
                    )
                GlassActionButton(icon: "arrow.clockwise", tooltip: "Re-scan local harnesses") {
                    refreshHarnesses()
                }
            }

            if harnesses.isEmpty {
                Text("No harness catalog staged yet. Harnesses load automatically from route-model-calls.")
                    .font(T.callout).foregroundStyle(P.ink3)
                    .padding(.vertical, Theme.Space.s6)
            } else {
                VStack(spacing: Theme.Space.s4) {
                    ForEach(visibleHarnesses) { item in
                        harnessRow(item)
                    }
                }
                if harnesses.count > visibleHarnesses.count || showAllHarnesses {
                    Button(showAllHarnesses ? "Show detected only" : "Show all \(harnesses.count) harnesses") {
                        withAnimation(Theme.Motion.snappy) { showAllHarnesses.toggle() }
                    }
                    .buttonStyle(LinkButton(color: P.ink2))
                    .padding(.top, 2)
                }
            }
        }
        .padding(Theme.Space.s8)
    }

    private func harnessRow(_ item: HarnessStatus) -> some View {
        let isProtocolReady = !item.installed && item.definition.category == "protocol"
        let dotColor: Color = item.installed ? P.landed : (isProtocolReady ? P.sky : P.ink3.opacity(0.4))
        let badgeText: String = {
            if item.socketConfigured { return "Connected · Socket" }
            if item.installed { return "Installed · \(item.connectMode.uppercased())" }
            if isProtocolReady { return "Ready · \(item.connectMode.uppercased())" }
            return "Not installed"
        }()

        return HStack(spacing: Theme.Space.s8) {
            ProviderLogoView(provider: item.id, size: 17)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(P.glassWell)
                )
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                        .overlay(Circle().stroke(P.surface, lineWidth: 1))
                        .offset(x: 1.5, y: 1.5)
                }
            Text(item.definition.name)
                .font(T.body)
                .foregroundStyle(item.installed || isProtocolReady ? P.ink : P.ink2)
            Text(item.definition.category)
                .font(T.caption)
                .foregroundStyle(P.ink3)
            Spacer()
            Text(badgeText)
                .font(T.caption)
                .foregroundStyle(item.installed ? P.landed : (isProtocolReady ? P.sky : P.ink3))
                .padding(.horizontal, Theme.Space.s6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                        .fill(item.installed ? P.landedSoft : P.glassElevated.opacity(0.55))
                )
        }
        .padding(.horizontal, Theme.Space.s8)
        .padding(.vertical, Theme.Space.s6)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .fill(item.installed ? P.glassElevated.opacity(0.5) : Color.clear)
        )
        .help(item.definition.connectHint)
    }

    private var byoModelsCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            HStack(spacing: Theme.Space.s8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("BYO Models & Providers").font(T.headline).foregroundStyle(P.ink)
                    Text("Bring local or cloud OpenAI-compatible, Anthropic, or Gemini endpoints.")
                        .font(T.caption).foregroundStyle(P.ink3)
                }
                Spacer()
                Button(showingAddForm ? "Close" : "+ Add Model / Provider") {
                    withAnimation(Theme.Motion.snappy) {
                        showingAddForm.toggle()
                        draftError = nil
                        if showingAddForm { applyPreset(selectedPresetId) }
                    }
                }
                .buttonStyle(SecondaryButton())
            }

            if showingAddForm {
                addModelInlineForm
            }

            if customModels.isEmpty {
                Text("No custom models added yet. Add Ollama, LM Studio, MLX Local, Muse Glimmer 1.5, OpenRouter, Groq, DeepSeek, or any custom endpoint.")
                    .font(T.callout).foregroundStyle(P.ink3)
                    .padding(.vertical, Theme.Space.s6)
            } else {
                VStack(spacing: Theme.Space.s6) {
                    ForEach(customModels) { model in
                        byoModelRow(model)
                    }
                }
            }
        }
        .padding(Theme.Space.s8)
    }

    private var addModelInlineForm: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            if !quickPresets.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.s6) {
                        ForEach(quickPresets) { preset in
                            let active = selectedPresetId == preset.id
                            Button {
                                applyPreset(preset.id)
                            } label: {
                                HStack(spacing: 5) {
                                    ProviderLogoView(provider: preset.id, size: 12)
                                    Text(preset.name)
                                        .font(T.caption)
                                        .foregroundStyle(active ? P.ink : P.ink2)
                                }
                                .padding(.horizontal, Theme.Space.s8)
                                .padding(.vertical, 5)
                                .glassControlFace(elevated: active, cornerRadius: Theme.Radius.chip)
                            }
                            .buttonStyle(TactilePressStyle())
                        }
                    }
                }
            }

            if let meta = selectedPresetSubtitle {
                Text(meta)
                    .font(T.caption)
                    .foregroundStyle(P.ink3)
            }

            VStack(alignment: .leading, spacing: Theme.Space.s6) {
                TextField("Display Name", text: $draftDisplayName, prompt: Text("e.g. Local Qwen3 or OpenRouter Sonnet"))
                    .textFieldStyle(.roundedBorder)
                TextField("Base URL", text: $draftBaseURL, prompt: Text("https://openrouter.ai/api/v1 or http://127.0.0.1:11434/v1"))
                    .font(T.mono)
                    .textFieldStyle(.roundedBorder)
                TextField(
                    "Model ID",
                    text: $draftModelId,
                    prompt: Text(selectedTemplate?.exampleModels.first ?? "e.g. qwen3:8b")
                )
                .font(T.mono)
                .textFieldStyle(.roundedBorder)

                HStack(spacing: Theme.Space.s8) {
                    Picker("API Style", selection: $draftAPIStyle) {
                        Text("OpenAI-Compatible").tag("openai-compatible")
                        Text("Anthropic").tag("anthropic")
                        Text("Gemini").tag("gemini")
                    }
                    .labelsHidden()
                    .frame(width: 160)

                    SecureField("API Key (optional, saved in Keychain)", text: $draftAPIKey)
                        .textFieldStyle(.roundedBorder)
                }

                Text("Keys stay in your login Keychain via opaque account refs and are never written to preferences or JSON.")
                    .font(T.caption).foregroundStyle(P.ink3)

                if let draftError {
                    Text(draftError).font(T.caption).foregroundStyle(P.cutaway)
                }

                HStack(spacing: Theme.Space.s8) {
                    Button("Save Model") { saveDraftModel() }
                        .buttonStyle(PrimaryButton())
                    Button("Cancel") {
                        withAnimation(Theme.Motion.snappy) {
                            showingAddForm = false
                            draftError = nil
                            draftAPIKey = ""
                        }
                    }
                    .buttonStyle(LinkButton(color: P.ink2))
                    Spacer()
                }
                .padding(.top, 2)
            }
        }
        .padding(Theme.Space.s12)
        .glassControlFace(elevated: true, cornerRadius: Theme.Radius.card)
    }

    private func byoModelRow(_ model: BYOModelEntry) -> some View {
        let hasKey = model.apiKeyRef.map { KeychainStore.has(account: $0) } ?? false
        return HStack(spacing: Theme.Space.s8) {
            ProviderLogoView(provider: model.providerId, size: 17)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(P.glassWell))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Theme.Space.s6) {
                    Text(model.displayName).font(T.label).foregroundStyle(model.enabled ? P.ink : P.ink3)
                    Text(model.modelId).font(T.mono).foregroundStyle(P.ink2).lineLimit(1)
                    if hasKey {
                        Text("Key in Keychain")
                            .font(T.caption)
                            .foregroundStyle(P.landed)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                    .fill(P.landedSoft)
                            )
                    }
                }
                Text("\(model.baseURL) · \(model.apiStyle)")
                    .font(T.caption).foregroundStyle(P.ink3).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { model.enabled },
                set: { enabled in
                    if let next = try? store.setEnabled(id: model.id, enabled: enabled) {
                        customModels = next
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(CanopySwitch())
            .accessibilityLabel("Enable \(model.displayName)")

            GlassActionButton(icon: "trash", tooltip: "Remove \(model.displayName)", destructive: true) {
                removeModel(model)
            }
        }
        .padding(.horizontal, Theme.Space.s8)
        .padding(.vertical, Theme.Space.s6)
        .glassControlFace(elevated: true, cornerRadius: Theme.Radius.button)
    }

    private var selectedPresetSubtitle: String? {
        guard let preset = selectedTemplate else { return nil }
        let parts = [preset.license, preset.notes].compactMap { raw -> String? in
            let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func reloadAll() {
        providerTemplates = BYOProviderCatalog.loadOrDefault()
        customModels = store.load()
        refreshHarnesses()
    }

    private func refreshHarnesses() {
        harnesses = HarnessCatalog.probe()
    }

    private func applyPreset(_ presetId: String) {
        selectedPresetId = presetId
        guard let preset = providerTemplates.first(where: { $0.id == presetId }) else { return }
        draftBaseURL = preset.defaultBaseURL
        draftAPIStyle = preset.apiStyle
        let trimmedName = draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let knownPresetNames = Set(providerTemplates.map(\.name))
        if trimmedName.isEmpty || knownPresetNames.contains(trimmedName) {
            draftDisplayName = preset.name
        }
        let trimmedModel = draftModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        let knownExampleModels = Set(providerTemplates.flatMap(\.exampleModels))
        if (trimmedModel.isEmpty || knownExampleModels.contains(trimmedModel)),
           let sample = preset.exampleModels.first {
            draftModelId = sample
        }
    }

    private func saveDraftModel() {
        let modelId = draftModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let entryId = BYOModelEntry.makeId(providerId: selectedPresetId, modelId: modelId, displayName: displayName)
        let rawKey = draftAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyAccount = rawKey.isEmpty ? nil : BYOModelEntry.makeKeychainAccount(for: entryId)

        let draft = BYOModelEntry(
            id: entryId,
            displayName: displayName,
            providerId: selectedPresetId,
            baseURL: draftBaseURL,
            modelId: modelId,
            apiStyle: draftAPIStyle,
            apiKeyRef: keyAccount,
            enabled: true
        )

        switch draft.validated() {
        case .failure(let err):
            draftError = err.localizedDescription
        case .success(let valid):
            if let keyAccount, !rawKey.isEmpty {
                guard KeychainStore.save(rawKey, account: keyAccount) else {
                    draftError = "Could not save API key to Keychain. Try again."
                    return
                }
            }
            do {
                customModels = try store.upsert(valid)
                draftDisplayName = ""
                draftModelId = ""
                draftAPIKey = ""
                draftError = nil
                withAnimation(Theme.Motion.snappy) { showingAddForm = false }
            } catch {
                draftError = error.localizedDescription
            }
        }
    }

    private func removeModel(_ model: BYOModelEntry) {
        if let keyRef = model.apiKeyRef {
            KeychainStore.delete(account: keyRef)
        }
        if let next = try? store.remove(id: model.id) {
            customModels = next
        }
    }
}

// MARK: - Native Apple Liquid Glass Sidebar (`NavigationSplitView` + Borderless Search + Tactile 3D Icons)

/// Live macOS `NavigationSplitView` sidebar column using `.listStyle(.sidebar)` so macOS 26 Tahoe
/// renders the authentic floating Liquid Glass sidebar chrome (zero custom vertical hairline,
/// borderless translucent search capsule, tactile 3D beveled `TactileIconBadge` icons).
private struct SettingsNativeSidebarList: View {
    @Binding var selectedPane: SettingsView.Pane?
    @Binding var searchText: String
    let profile: PersonProfileSummary

    @ViewState private var profileHovered = false
    @Environment(\.colorScheme) private var colorScheme

    private var filteredPanes: [SettingsView.Pane] {
        SettingsView.Pane.matching(searchText)
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let profileSelected = (selectedPane ?? .general) == .profiles

        VStack(alignment: .leading, spacing: 8) {
            // 1. Borderless floating translucent search capsule (ZERO strokeBorder)
            SettingsSidebarSearchPill(
                searchText: $searchText,
                isStatic: false,
                onSubmitFirst: {
                    if let first = filteredPanes.first {
                        selectedPane = first
                    }
                }
            )
            .padding(.horizontal, 12)
            .padding(.top, 8)

            // 2. Active Profile card row (ZERO horizontal hairline divider below)
            Button {
                withAnimation(Theme.Motion.snappy) {
                    searchText = ""
                    selectedPane = .profiles
                }
            } label: {
                HStack(spacing: 9) {
                    PersonalSignatureOrb(profile: profile, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(profile.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(P.ink)
                            .lineLimit(1)
                        Text("Active profile")
                            .font(.system(size: 10.5))
                            .foregroundStyle(P.ink2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(P.ink3)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    Group {
                        if profileSelected {
                            TactileButtonFace(primary: false, pressed: false, cornerRadius: 10)
                        } else if profileHovered {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.045))
                        }
                    }
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { profileHovered = $0 }
            .padding(.horizontal, 10)
            .accessibilityLabel("Active profile: \(profile.name). Open Profiles settings.")

            // 3. Native sidebar list with tactile 3D beveled icons
            if filteredPanes.isEmpty {
                VStack(spacing: 6) {
                    Text("No matching settings")
                        .font(T.callout)
                        .foregroundStyle(P.ink3)
                    Button("Clear search") { searchText = "" }
                        .buttonStyle(LinkButton(color: P.ink2))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 24)
            } else {
                List(filteredPanes, id: \.self, selection: $selectedPane) { p in
                    HStack(spacing: 9) {
                        TactileIconBadge(symbol: p.iconSymbol, tone: p.badgeTone, size: 22)
                        Text(p.rawValue)
                            .font(.system(size: 12.5, weight: (selectedPane ?? .general) == p ? .semibold : .regular))
                            .foregroundStyle((selectedPane ?? .general) == p ? P.ink : P.ink2)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 2)
                    .tag(p)
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
        }
    }
}

/// Borderless translucent Liquid Glass search pill shared by live and static sidebars (ZERO outer border).
private struct SettingsSidebarSearchPill: View {
    @Binding var searchText: String
    let isStatic: Bool
    var onSubmitFirst: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(P.ink3)
            if isStatic {
                Text(searchText.isEmpty ? "Search settings…" : searchText)
                    .font(.system(size: 12))
                    .foregroundStyle(searchText.isEmpty ? P.ink3 : P.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
            } else {
                TextField("Search settings…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(P.ink)
                    .onSubmit { onSubmitFirst?() }
            }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(P.ink3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 29)
        .background(
            Capsule(style: .continuous)
                .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
        )
    }
}

/// Floating Liquid Glass sidebar column used in static snapshots (`ImageRenderer`) where AppKit's
/// `NSSplitView` cannot be rendered directly. Matches macOS 26 Tahoe's floating sidebar geometry:
/// borderless search capsule, tactile 3D beveled `TactileIconBadge` icons, zero harsh hairlines.
struct SettingsSidebarColumn: View {
    @Binding var selectedPane: SettingsView.Pane?
    @Binding var searchText: String
    let profile: PersonProfileSummary

    @ViewState private var hoveredPane: SettingsView.Pane?
    @ViewState private var profileHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.livingAvatarStatic) private var isStatic

    private var filteredPanes: [SettingsView.Pane] {
        SettingsView.Pane.matching(searchText)
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let glassFill = isDark
            ? Color(.sRGB, red: 0.125, green: 0.13, blue: 0.145, opacity: 0.94)
            : Color(.sRGB, red: 0.975, green: 0.975, blue: 0.978, opacity: 0.96)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        VStack(alignment: .leading, spacing: 0) {
            // 1. Borderless floating search pill (ZERO outer border)
            SettingsSidebarSearchPill(
                searchText: $searchText,
                isStatic: isStatic,
                onSubmitFirst: {
                    if let first = filteredPanes.first {
                        selectedPane = first
                    }
                }
            )
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 10)

            // 2. Active Profile summary row (ZERO hairline divider below)
            let profileSelected = (selectedPane ?? .general) == .profiles
            Button {
                withAnimation(Theme.Motion.snappy) {
                    searchText = ""
                    selectedPane = .profiles
                }
            } label: {
                HStack(spacing: 9) {
                    PersonalSignatureOrb(profile: profile, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(profile.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(P.ink)
                            .lineLimit(1)
                        Text("Active profile")
                            .font(.system(size: 10.5))
                            .foregroundStyle(P.ink2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(P.ink3)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(
                    Group {
                        if profileSelected {
                            TactileButtonFace(primary: false, pressed: false, cornerRadius: 9)
                        } else if profileHovered {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(P.glassHover)
                        }
                    }
                )
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { profileHovered = $0 }
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
            .accessibilityLabel("Active profile: \(profile.name). Open Profiles settings.")

            // 3. Filtered settings pane list with tactile 3D beveled icons
            if isStatic {
                paneListContent
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    paneListContent
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            ZStack {
                shape.fill(glassFill)
                    .shadow(color: Color.black.opacity(isDark ? 0.34 : 0.08), radius: 10, y: 4)
                shape.inset(by: 0.5)
                    .stroke(Color.white.opacity(isDark ? 0.14 : 0.85), lineWidth: 1)
                    .offset(y: 0.75)
                    .mask(shape)
                shape.strokeBorder(
                    isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06),
                    lineWidth: 0.75
                )
            }
        }
        .clipShape(shape)
    }

    @ViewBuilder
    private var paneListContent: some View {
        if filteredPanes.isEmpty {
            VStack(spacing: 6) {
                Text("No matching settings")
                    .font(T.callout)
                    .foregroundStyle(P.ink3)
                Button("Clear search") { searchText = "" }
                    .buttonStyle(LinkButton(color: P.ink2))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
        } else {
            VStack(spacing: 2) {
                ForEach(filteredPanes) { p in
                    let isSelected = (selectedPane ?? .general) == p
                    let isHovered = hoveredPane == p
                    Button {
                        withAnimation(Theme.Motion.snappy) {
                            selectedPane = p
                        }
                    } label: {
                        HStack(spacing: 9) {
                            TactileIconBadge(symbol: p.iconSymbol, tone: p.badgeTone, size: 22)
                            Text(p.rawValue)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? P.ink : P.ink2)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            Group {
                                if isSelected {
                                    TactileButtonFace(primary: false, pressed: false, cornerRadius: 8)
                                } else if isHovered {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(P.glassHover)
                                }
                            }
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredPane = hovering ? p : (hoveredPane == p ? nil : hoveredPane)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 12)
        }
    }
}

// MARK: - Unified DATA-Driven Multi-Style Avatar Picker (Characters, Globs, Geometric, 3D VRM, + Custom Packs)

/// Renders ALL styles loaded from `AvatarStyleRegistry` (`styles.json`) in a clean responsive
/// 2-column grid of unified lifted-vs-flat `TactileButtonFace` cards (pure `#FFFFFF` white in
/// light mode, zero red borders, zero checkmarks, zero card-in-card, zero splintering).
struct AvatarStylePickerRow: View {
    @ObservedObject private var styleStore = AvatarStyleStore.shared
    var overrideSelection: AvatarStylePreference? = nil
    var registry: AvatarStyleRegistry = .shared

    private var activeStyle: AvatarStylePreference {
        overrideSelection ?? styleStore.style
    }

    private let gridColumns = [
        GridItem(.flexible(minimum: 160), spacing: 10),
        GridItem(.flexible(minimum: 160), spacing: 10),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text("Agent avatars")
                        .font(T.headline)
                        .foregroundStyle(P.ink)
                    SettingHelpButton(SettingsHelpCatalog.agentAvatars)
                }
                Text("Choose how AI teammates appear across xdive.")
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
            }

            LazyVGrid(columns: gridColumns, spacing: 10) {
                ForEach(registry.styles) { definition in
                    let isSelected = definition.matches(activeStyle)
                    AvatarStyleOptionCard(
                        definition: definition,
                        selected: isSelected
                    ) {
                        withAnimation(Theme.Motion.snappy) {
                            styleStore.style = definition.preference
                        }
                    }
                }
            }
        }
        .padding(.vertical, Theme.Space.s4)
    }
}

private struct AvatarStyleOptionCard: View {
    let definition: AvatarStyleDefinition
    let selected: Bool
    let action: () -> Void

    @ViewState private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: Theme.Space.s8) {
                previewTrio
                    .frame(height: 48)
                    .frame(maxWidth: .infinity)

                VStack(spacing: 2) {
                    Text(definition.title)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? P.ink : P.ink2)
                        .lineLimit(1)
                    Text(definition.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(P.ink3)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Theme.Space.s12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .glassControlFace(elevated: selected, hovered: hovered, cornerRadius: Theme.Radius.card)
        }
        .buttonStyle(TactilePressStyle())
        .onHover { hovered = $0 }
        .accessibilityLabel("\(definition.title): \(definition.subtitle)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var previewTrio: some View {
        switch definition.kind {
        case .illustratedCharacter:
            HStack(alignment: .bottom, spacing: 8) {
                LivingActorAvatar(
                    actorId: "Ada",
                    size: 30,
                    speaking: false,
                    showCornerBadge: false,
                    lookOverride: CGPoint(x: 0.35, y: -0.05),
                    styleOverride: .illustratedCharacter
                )
                LivingActorAvatar(
                    actorId: "Neon",
                    size: 40,
                    speaking: true,
                    speechLevel: 0.65,
                    showCornerBadge: false,
                    lookOverride: CGPoint(x: 0.0, y: -0.06),
                    mouthOverride: 0.48,
                    styleOverride: .illustratedCharacter
                )
                LivingActorAvatar(
                    actorId: "Theo",
                    size: 30,
                    speaking: false,
                    showCornerBadge: false,
                    lookOverride: CGPoint(x: -0.35, y: -0.05),
                    styleOverride: .illustratedCharacter
                )
            }
        case .globs:
            HStack(alignment: .bottom, spacing: 6) {
                GlobsAvatarView(
                    actorId: "Peak",
                    kindOverride: .peak,
                    emotion: .neutral,
                    size: 32,
                    speaking: false,
                    circularFrame: false,
                    lookOverride: CGPoint(x: 0.42, y: -0.06)
                )
                GlobsAvatarView(
                    actorId: "Nimbus",
                    kindOverride: .nimbus,
                    emotion: .happy,
                    size: 42,
                    speaking: true,
                    speechLevel: 0.65,
                    circularFrame: false,
                    lookOverride: CGPoint(x: 0.0, y: -0.06),
                    mouthOverride: 0.50
                )
                GlobsAvatarView(
                    actorId: "Clover",
                    kindOverride: .clover,
                    emotion: .wink,
                    size: 32,
                    speaking: false,
                    circularFrame: false,
                    lookOverride: CGPoint(x: -0.42, y: -0.06)
                )
            }
        case .generated, .custom:
            HStack(alignment: .bottom, spacing: 7) {
                GeometricAvatarView(
                    actorId: "Ada",
                    shapeIdOverride: "diamond",
                    colorIdOverride: "teal",
                    size: 32,
                    speaking: false,
                    circularFrame: false,
                    lookOverride: CGPoint(x: 0.32, y: -0.05)
                )
                GeometricAvatarView(
                    actorId: "Neon",
                    shapeIdOverride: "flower",
                    colorIdOverride: "clay",
                    size: 42,
                    speaking: true,
                    speechLevel: 0.65,
                    circularFrame: false,
                    lookOverride: CGPoint(x: 0.0, y: -0.05),
                    mouthOverride: 0.48
                )
                GeometricAvatarView(
                    actorId: "Theo",
                    shapeIdOverride: "squircle",
                    colorIdOverride: "plum",
                    size: 32,
                    speaking: false,
                    circularFrame: false,
                    lookOverride: CGPoint(x: -0.32, y: -0.05)
                )
            }
        case .vrm:
            HStack(alignment: .bottom, spacing: 7) {
                VrmAvatarView(
                    actorId: "Ada",
                    modelIdOverride: "vrm1-constraint-twist",
                    size: 30,
                    speaking: false,
                    lookOverride: CGPoint(x: 0.30, y: -0.05)
                )
                VrmAvatarView(
                    actorId: "Seed-san",
                    modelIdOverride: "seed-san",
                    size: 40,
                    speaking: true,
                    speechLevel: 0.65,
                    lookOverride: CGPoint(x: 0.0, y: -0.04),
                    mouthOverride: 0.46
                )
                VrmAvatarView(
                    actorId: "Nova",
                    modelIdOverride: "coral-stage",
                    size: 30,
                    speaking: false,
                    lookOverride: CGPoint(x: -0.30, y: -0.05)
                )
            }
        }
    }
}
