import XdiveClient
import XdiveCore
import SwiftUI

/// Settings: Raycast-craft sidebar (Search + Active Profile + panes) + grouped forms.
struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general = "General", profiles = "Profiles", voice = "Voice", models = "Models", safety = "Safety", shortcuts = "Shortcuts", privacy = "Privacy", about = "About"
        var id: String { rawValue }
        var icon: (String, Color) {
            switch self {
            case .general: return ("gearshape.fill", .gray)
            case .profiles: return ("person.crop.circle.fill", P.sky)
            case .voice: return ("mic.fill", P.canopy)
            case .models: return ("cpu", P.sky)
            case .safety: return ("shield.fill", P.hold)
            case .shortcuts: return ("command", .gray)
            case .privacy: return ("lock.fill", P.landed)
            case .about: return ("info", .gray)
            }
        }

        /// Plain-language search terms matched by the Raycast-style sidebar filter.
        var searchKeywords: [String] {
            switch self {
            case .general:
                return ["general", "appearance", "avatar", "avatars", "globs", "characters", "notion", "input mode", "speed", "buddy", "cursor", "drawing", "startup", "login", "updates", "onboarding", "tour"]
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
        HStack(spacing: 0) {
            SettingsSidebarColumn(
                selectedPane: $pane,
                searchText: $sidebarSearch,
                profile: sidebarProfileSummary
            )
            .frame(width: 204)

            Rectangle()
                .fill(P.hairline)
                .frame(width: 1)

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
            .formStyle(.grouped)
            .toggleStyle(CanopySwitch())
            .safeAreaInset(edge: .top, spacing: 0) {
                if (pane ?? .general) != .profiles {
                    Text((pane ?? .general).rawValue).font(T.title).foregroundStyle(P.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.top, 14)
                }
            }
        }
        .tint(P.canopy)
        .frame(width: 720, height: 540)
    }

    var general: some View {
        Form {
            Section(header: FormHeader("Appearance")) {
                AvatarStylePickerRow()
            }
            Section(header: FormHeader("Behaviour")) {
                LabeledContent("Input mode") {
                    ModeSegments(mode: $state.mode, driveAllowed: state.driveConsent).frame(width: 320)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Speed").accessibilityHidden(true)
                        Spacer()
                        Text("Careful").font(T.caption).foregroundStyle(P.ink3)
                        Slider(value: $state.speed, in: 0...1, step: 0.5).frame(width: 150)
                            .accessibilityLabel("Speed")
                        Text("Fast").font(T.caption).foregroundStyle(P.ink3)
                    }
                    Text("Careful waits for the screen to settle after every step.").font(T.callout).foregroundStyle(P.ink2)
                }
                Toggle("Show the buddy", isOn: $state.showBuddy)
                Toggle("Follow my cursor when idle", isOn: $state.followCursor)
                LabeledContent("Listening pill position") {
                    Button("Reset to default") { state.resetFloatingPillPosition() }
                        .disabled(!state.hasCustomFloatingPillOffset)
                        .accessibilityHint("Moves the floating listening pill back to its default screen position.")
                }
            }
            Section(header: FormHeader("Drawing on screen")) {
                Toggle(isOn: $state.drawingOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Let xdive draw on my screen")
                        Text("Boxes, arrows, numbered steps, notes and written answers. Esc clears them; click one to dismiss it.")
                            .font(T.callout).foregroundStyle(P.ink2)
                    }
                }
                Toggle(isOn: $state.drawingsVisible) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Let the model see its drawings")
                        Text("On: the drawings are in the screenshots, so the model can check where it drew. Private mode never includes them.")
                            .font(T.callout).foregroundStyle(P.ink2)
                    }
                }
                Picker("Pointer speed", selection: $state.cursorSpeed) {
                    Text("Slow").tag(Theme.Buddy.Speed.slow)
                    Text("Normal").tag(Theme.Buddy.Speed.normal)
                    Text("Fast").tag(Theme.Buddy.Speed.fast)
                }
                .pickerStyle(.segmented)
            }
            startupSection
            safetySection
            brainSection
            Section(header: FormHeader("Setup")) {
                LabeledContent("Onboarding") {
                    Button("Run onboarding again") { state.runOnboarding() }
                        .accessibilityHint("Opens the first-run setup from the start. Your settings and consent stay.")
                }
                LabeledContent("Guided tour") {
                    Button("Start interactive tour") { state.openInteractiveGuide() }
                        .accessibilityHint("Starts the interactive guided walkthrough.")
                }
            }
        }
    }

    var safetySection: some View {
        Section(header: FormHeader("Safety")) {
            Toggle(isOn: $state.confirmRisky) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask before sending, deleting, paying or entering a password")
                    Text("Off: xdive asks only before quitting an app or closing a window or tab.").font(T.callout).foregroundStyle(P.ink2)
                }
            }
            Stepper(value: $state.countdown, in: 1...10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text("Countdown"); Spacer(); Text("\(state.countdown) s").font(T.mono.monospacedDigit()).foregroundStyle(P.ink2) }
                    Text("How long a confirmation waits. If you don't choose Now, xdive does not do it.").font(T.callout).foregroundStyle(P.ink2)
                }
            }
            Toggle(isOn: $state.driveConsent) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow Drive mode")
                    Text("Drive uses your real mouse and keyboard. Press Esc twice to stop.").font(T.callout).foregroundStyle(P.ink2)
                }
            }
            LabeledContent("Stop") { Text("Esc twice, always on").foregroundStyle(P.ink2) }
            VStack(alignment: .leading, spacing: 4) {
                Picker("Pointer tolerance", selection: $state.pointerTolerance) {
                    ForEach(PointerTolerance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(state.pointerTolerance.note + " Used in Drive and Dry-run.").font(T.callout).foregroundStyle(P.ink2)
            }
        }
    }

    var brainSection: some View {
        Section(header: FormHeader("Brain")) {
            LabeledContent("Brain") {
                HStack(spacing: 8) {
                    statusDot
                    TextField("", text: $state.brainURL).font(T.mono).textFieldStyle(.roundedBorder).frame(width: 230)
                    if case .unreachable = state.status { Button("Retry") { state.connect() } }
                }
            }
            if let note = state.brainNote {
                Text(note).font(T.callout).foregroundStyle(P.ink2).textSelection(.enabled)
            }
            Toggle(isOn: $state.autoStartBrain) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Start the brain automatically")
                    Text("When nothing answers at a local brain URL, xdive starts one with your model and keys.")
                        .font(T.callout).foregroundStyle(P.ink2)
                }
            }
            LabeledContent("Provider and model") {
                HStack(spacing: 8) {
                    ProviderLogoView(provider: state.provider, size: 16)
                    Picker("", selection: Binding(get: { state.provider }, set: { name in
                        state.provider = name
                        state.model = ModelChoice.preselectedModel(provider: name)
                        state.brainSettingsChanged()
                    })) {
                        ForEach(BrainLaunch.providers, id: \.name) { Text($0.name).tag($0.name) }
                    }.labelsHidden().frame(width: 110)
                    TextField("", text: $state.model).font(T.mono).textFieldStyle(.roundedBorder).frame(width: 130)
                        .onSubmit { state.brainSettingsChanged() }
                }
            }
            ModelPicksNote(provider: state.provider, model: state.model)
            ChatGPTPlanRow(state: state)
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

    @ViewState var keyDraft = KeychainDraft()
    @ViewState var keyAccount = "OPENAI_API_KEY"

    var models: some View {
        Form {
            brainSection
            HarnessesAndBYOModelsSection()
            Section(header: FormHeader("API keys")) {
                Picker("Key", selection: $keyAccount) {
                    ForEach(BrainLaunch.keyAccounts, id: \.self) { Text($0).font(T.mono) }
                }
                .onChange(of: keyAccount) { _, _ in
                    keyDraft = KeychainDraft()
                }
                if KeychainStore.has(account: keyAccount) && !keyDraft.replacing {
                    LabeledContent("Saved in Keychain") {
                        Button("Replace") { keyDraft.beginReplacement() }
                    }
                } else {
                    HStack {
                        SecureField("Paste the key", text: $keyDraft.value)
                        Button("Save") {
                            if keyDraft.save(using: { KeychainStore.save($0, account: keyAccount) }) {
                                state.keySaved(account: keyAccount)
                            }
                        }.disabled(!keyDraft.canSave)
                    }
                }
                if keyDraft.saveFailed { Text("Could not save to Keychain. Try again.").foregroundStyle(.red) }
                Text("Keys stay in your login Keychain. xdive hands the selected model's key (and the OpenAI key, for voice) only to the brain it starts on this Mac, as that process's environment: never over the network, never to files or logs. Saving a key or changing the model restarts that brain. A brain you start yourself, or a remote one, uses its own environment.")
                    .font(T.callout).foregroundStyle(P.ink2)
            }
        }
    }

    var safety: some View { Form { safetySection } }

    var privacy: some View {
        Form {
            Section(header: FormHeader("What leaves your Mac")) {
                Picker("Share", selection: $state.captureMode) {
                    Text("Whole screen").tag(CaptureMode.screen)
                    Text("Private mode: one app").tag(CaptureMode.app)
                }
                if state.captureMode == .app {
                    Picker("App to share", selection: $state.privateApp) {
                        Text("Pick an app").tag("")
                        ForEach(Self.appChoices(state.privateApp), id: \.self) { Text($0).tag($0) }
                    }
                }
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
            Section(header: FormHeader("What the model sees")) {
                Toggle("Let the model see xdive", isOn: $state.letModelSeeFreefall)
                Text("Off: the buddy, pills and popover are hidden from screen capture.").font(T.callout).foregroundStyle(P.ink2)
            }
            memorySection
            appNotesSection
            Section(header: FormHeader("Permissions")) {
                let granted = state.currentPermissions()
                permissionRow("Screen Recording", granted.screenRecordingWorks) {
                    PermissionsModel.open("Privacy_ScreenCapture")
                }
                permissionRow(ControlPermission.name(), granted.accessibility) {
                    PermissionsModel.open("Privacy_Accessibility")
                }
                if let note = ControlPermission.note() {
                    Text(note).font(T.callout).foregroundStyle(P.ink2)
                }
                if let stale = InputReadiness.staleGrantNote(granted) {
                    Text(stale).font(T.callout).foregroundStyle(P.ink2)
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
        LabeledContent(name) {
            HStack {
                Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? P.landed : P.ink3)
                Button(button, action: action)
            }
        }
    }

    var shortcuts: some View {
        Form {
            Section(header: FormHeader("Keys")) {
                LabeledContent("Push to talk (hold)") {
                    ShortcutRecorder(current: state.companion.talk, others: [state.companion.stop, state.companion.open],
                                     clearable: false) { s in
                        if let s { state.companion.talk = s }
                    }
                }
                LabeledContent("Open the command box") {
                    ShortcutRecorder(current: state.companion.open, others: [state.companion.talk, state.companion.stop],
                                     clearable: true) { s in
                        state.companion.open = s
                    }
                }
                if let note = state.openShortcutNote { Text(note).font(T.callout).foregroundStyle(P.cutaway) }
                LabeledContent("Stop everything") { Keycap(text: "Esc Esc") }
                LabeledContent("Also stop with") {
                    ShortcutRecorder(current: state.companion.stop, others: [state.companion.talk, state.companion.open],
                                     clearable: true) { s in
                        state.companion.stop = s
                    }
                }
                LabeledContent("Confirm / cancel") { HStack { Keycap(text: "Return"); Keycap(text: "Esc") } }
                if let note = state.shortcutNote { Text(note).font(T.callout).foregroundStyle(P.cutaway) }
                Text("Esc twice always stops everything and cannot be changed. Shortcuts macOS already uses (Spotlight, screenshots, app switching and others) are refused.")
                    .font(T.callout).foregroundStyle(P.ink2)
                if state.companion.talk != .defaultTalk {
                    Button("Restore ⌃⌥") { state.companion.talk = .defaultTalk }.buttonStyle(LinkButton())
                }
            }
        }
    }

    @ViewState var microphoneList: [AudioInputDevice] = []

    var voice: some View {
        Form {
            Section(header: FormHeader("Voice")) {
                Picker("Microphone", selection: Binding(get: { state.companion.microphoneUID ?? "" },
                                                        set: { state.companion.microphoneUID = $0.isEmpty ? nil : $0 })) {
                    Text("System default").tag("")
                    ForEach(microphoneList) { Text($0.name).tag($0.uid) }
                    if let uid = state.companion.microphoneUID, MicrophoneChoice.resolve(uid: uid, in: microphoneList) == nil {
                        Text("Not connected (system default)").tag(uid)
                    }
                }
                LabeledContent("Format") { Text("24 kHz mono, 40 ms chunks").font(T.mono).foregroundStyle(P.ink2) }
                Text("The microphone opens while you hold the talk keys, and stays open while Live is on. A chosen microphone that is unplugged falls back to the system default.")
                    .font(T.callout).foregroundStyle(P.ink2)
            }
            Section(header: FormHeader("Speech to text")) {
                Toggle(isOn: Binding(get: { state.voiceLocal }, set: { on in state.setVoiceLocal(on) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Voice stays on this Mac")
                        Text("Your speech is turned into text on this Mac, never sent to a cloud service (by the speech model the Workshop keeps, or by a Whisper server on this Mac when none is found, \(BrainLaunch.Voice.localURL)). The text of your request still goes to the model you picked. Live mode stays off while this is on, because it streams your voice to its model. Set up the server once: the README section Voice that stays on your Mac.")
                            .font(T.callout).foregroundStyle(P.ink2)
                        if let m = LocalSpeechModel.named(state.speechModel) {
                            // The model wins over this switch, so off here does not mean Live can start.
                            Text("\(m.name) is picked below, in Speech recognition. Live mode stays off while it is, even with this switch off.")
                                .font(T.callout).foregroundStyle(P.ink2)
                        }
                    }
                }
                Picker("Language", selection: Binding(get: { state.voiceLanguage }, set: { code in
                    state.voiceLanguage = code
                    state.brainSettingsChanged()
                })) {
                    ForEach(BrainLaunch.Voice.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                Text("The language you speak. It goes to speech to text and tells the model how to read your request. Applies to the brain xdive starts.")
                    .font(T.callout).foregroundStyle(P.ink2)
            }
            SpeechRecognitionSection(state: state)
            Section(header: FormHeader("Spoken replies")) {
                Toggle(isOn: $state.voiceOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Speak replies")
                        Text("Off by default. Answers are always written on screen; this reads them out loud too.")
                            .font(T.callout).foregroundStyle(P.ink2)
                    }
                }
                Picker("Voice engine", selection: $state.voiceEngine) {
                    Text("This Mac's voice server").tag(SpeechSettings.Engine.voiceServer)
                    Text("OpenAI (cloud)").tag(SpeechSettings.Engine.openai)
                }
                .disabled(!state.voiceOn)
                .onChange(of: state.voiceEngine) { _, _ in state.voiceName = "" }
                Picker("Voice", selection: $state.voiceName) {
                    Text("Default").tag("")
                    if state.voiceEngine == .voiceServer {
                        ForEach(serverVoices, id: \.id) { v in Text(v.label).tag(v.id) }
                    } else {
                        ForEach(SpeechSettings.cloudVoices, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                }
                .disabled(!state.voiceOn)
                .task { serverVoices = await VoiceServerSpeech.voices() }
                HStack {
                    Text("Rate").accessibilityHidden(true)
                    Spacer()
                    Text("Slow").font(T.caption).foregroundStyle(P.ink3)
                    Slider(value: $state.voiceRate, in: 0...1).frame(width: 150)
                        .accessibilityLabel("Speech rate")
                    Text("Fast").font(T.caption).foregroundStyle(P.ink3)
                }
                .disabled(!state.voiceOn)
                LabeledContent("Test") {
                    Button("Play a test reply") { state.playTestReply() }
                        .accessibilityHint("Speaks one sample line in the chosen voice. No microphone needed.")
                }
                .disabled(!state.voiceOn)
                Text(state.voiceEngine == .voiceServer
                     ? "Spoken by this Mac's voice server: no key, nothing leaves your computer. The talk keys or Esc stop it at once."
                     : (KeychainStore.has(account: "OPENAI_API_KEY")
                        ? "Each reply's text goes to OpenAI with your OpenAI key and plays as it streams. The talk keys or Esc stop it at once."
                        : "Needs an OpenAI key (Settings > Models). Until then replies are spoken by this Mac's voice server."))
                    .font(T.callout).foregroundStyle(P.ink2)
            }
        }
        .onAppear { microphoneList = state.microphones.inputDevices() }
    }

    @ViewState var launchAtLogin = false
    @ViewState var launchNote: String?

    var startupSection: some View {
        Section(header: FormHeader("Startup")) {
            Toggle("Open xdive at login", isOn: Binding(get: { launchAtLogin }, set: { on in
                state.loginItem.set(on)
                launchAtLogin = state.loginItem.isOn
                launchNote = state.loginItem.note
            }))
            if let launchNote { Text(launchNote).font(T.callout).foregroundStyle(P.ink2) }
            Toggle(isOn: $state.updateDaily) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Check for updates once a day")
                    Text("Asks GitHub for a newer signed release and only tells you; nothing downloads without your OK. Off: xdive checks only when you pick Check for Updates in the menu-bar icon's right-click menu.")
                        .font(T.callout).foregroundStyle(P.ink2)
                }
            }
        }
        .onAppear {
            launchAtLogin = state.loginItem.isOn
            launchNote = state.loginItem.note
        }
    }

    @ViewState var memoryContents = MemoryStore.Contents()

    var memorySection: some View {
        Section(header: FormHeader("Memory")) {
            Toggle(isOn: $state.companion.memoryEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remember my recent tasks and preferences")
                    Text("Kept only on this Mac in ~/.xdive/memory.json (readable by you alone). A short summary goes to the model you picked with each request, so it plans with your context. Nothing else leaves the Mac.")
                        .font(T.callout).foregroundStyle(P.ink2)
                }
            }
            if memoryContents.isEmpty {
                Text("Nothing remembered yet.").font(T.callout).foregroundStyle(P.ink3)
            } else {
                ForEach(memoryContents.preferences) { e in
                    LabeledContent("Preference") { Text(e.text).font(T.callout).lineLimit(2).textSelection(.enabled) }
                }
                ForEach(memoryContents.tasks) { e in
                    LabeledContent("Task") { Text(e.text).font(T.callout).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                }
            }
            Button("Clear memory") {
                state.clearMemory()
                memoryContents = state.memory.load()
            }
            .disabled(memoryContents.isEmpty)
        }
        .onAppear { memoryContents = state.memory.load() }
    }

    /// Per-app notes (#143): the brain keeps them and sends an app's notes
    /// only while that app is the one Freefall works in or the one in front.
    var appNotesSection: some View {
        Section(header: FormHeader("Notes for one app")) {
            Text("Instructions the model follows in one app only, such as how to sign emails in your mail app. An app's notes are sent only with requests while that app is the one xdive works in or the one in front, never for other apps. They never turn confirmations off.")
                .font(T.callout).foregroundStyle(P.ink2)
            Text(Disclosure.appNotesLine(recipient: state.notesRecipient)).font(T.callout).foregroundStyle(P.ink2)
            if !appNotes.answer.enabled {
                Text("Notes are off in the brain's config (app_notes = false), so none are sent.")
                    .font(T.callout).foregroundStyle(P.ink3)
            }
            ForEach(appNotes.answer.appNames, id: \.self) { app in
                LabeledContent(app) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            // Keyed by position, never by the text: two equal notes
                            // would make SwiftUI log a fault that quotes them.
                            ForEach(Array((appNotes.answer.apps[app] ?? []).enumerated()), id: \.offset) { _, line in
                                Text(line).font(T.callout).lineLimit(2).textSelection(.enabled)
                            }
                        }
                        Button("Remove") { removeNotesApp = app }
                            .disabled(appNotes.working)
                    }
                }
            }
            Picker("App", selection: $noteApp) {
                Text("Choose a running app").tag("")
                ForEach(appNotes.choices, id: \.self) { Text($0).tag($0) }
            }
            TextField("Note", text: $noteText, prompt: Text("One line, up to 200 characters"))
            Button("Add note") {
                appNotes.add(app: noteApp, note: noteText) { ok in if ok { noteText = "" } }
            }
            .disabled(appNotes.working || noteApp.isEmpty || noteText.trimmingCharacters(in: .whitespaces).isEmpty)
            if let why = appNotes.error { Text(why).font(T.callout).foregroundStyle(.red) }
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

    var about: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    DropMark(size: 36)
                    VStack(alignment: .leading) {
                        Text("xdive").font(T.title)
                        Text("Version \(Freefall.version). Open source, model-agnostic.").font(T.callout).foregroundStyle(P.ink2)
                    }
                    Spacer()
                    Button("Membership Card") { showingMembershipCard = true }.buttonStyle(SecondaryButton())
                }
            }
            .sheet(isPresented: $showingMembershipCard) { MembershipCardSheet(state: state) }
            Section(header: FormHeader("Something not working?")) {
                HStack {
                    Button("Copy a report") { reportNote = state.pasteboard.write(state.diagnosticReport()) ? "Copied" : "Could not copy" }
                    if let reportNote { Text(reportNote).font(T.caption).foregroundStyle(P.ink2) }
                }
                Text(DiagnosticReport.contents).font(T.callout).foregroundStyle(P.ink2)
            }
        }
    }
}

// MARK: - V80-7 Harnesses & BYO Models (Raycast-grade tonal Liquid Glass)

private struct HarnessesAndBYOModelsSection: View {
    @State private var harnesses: [HarnessStatus] = []
    @State private var showAllHarnesses = false

    @State private var providerTemplates: [BYOProviderTemplate] = []
    @State private var customModels: [BYOModelEntry] = []
    @State private var showingAddForm = false

    @State private var selectedPresetId = "ollama"
    @State private var draftDisplayName = ""
    @State private var draftBaseURL = "http://127.0.0.1:11434/v1"
    @State private var draftModelId = ""
    @State private var draftAPIStyle = "openai-compatible"
    @State private var draftAPIKey = ""
    @State private var draftError: String?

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
        Section(header: FormHeader("Harnesses & BYO Models")) {
            VStack(alignment: .leading, spacing: Theme.Space.s12) {
                harnessesCard
                byoModelsCard
            }
            .padding(.vertical, Theme.Space.s4)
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
        .padding(Theme.Space.s12)
        .background(GlassSurfaceBackground(elevated: false, cornerRadius: Theme.Radius.card))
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
        .padding(Theme.Space.s12)
        .background(GlassSurfaceBackground(elevated: false, cornerRadius: Theme.Radius.card))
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
                                .background(
                                    GlassSurfaceBackground(elevated: active, cornerRadius: Theme.Radius.chip)
                                )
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
        .background(GlassSurfaceBackground(elevated: true, cornerRadius: Theme.Radius.card))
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
        .background(GlassSurfaceBackground(elevated: true, cornerRadius: Theme.Radius.button))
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

// MARK: - V80-16M Raycast-Craft Settings Sidebar & Visual Avatar Style Picker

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
        let sidebarFill = isDark
            ? Color(.sRGB, red: 0.11, green: 0.115, blue: 0.125, opacity: 1.0)
            : Color(.sRGB, red: 0.96, green: 0.958, blue: 0.952, opacity: 1.0)

        VStack(alignment: .leading, spacing: 0) {
            // 1. Raycast-style top search filter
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
                        .onSubmit {
                            if let first = filteredPanes.first {
                                selectedPane = first
                            }
                        }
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
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .strokeBorder(P.hairline, lineWidth: 0.75)
            )
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 10)

            // 2. Active Profile summary row (macOS System Settings / Raycast pattern -> jumps to Profiles)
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
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
            .accessibilityLabel("Active profile: \(profile.name). Open Profiles settings.")

            Rectangle()
                .fill(P.hairline)
                .frame(height: 1)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            // 3. Filtered settings pane list
            if isStatic {
                paneListContent
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    paneListContent
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(sidebarFill)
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
                            Image(systemName: p.icon.0)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(
                                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                        .fill(p.icon.1.opacity(0.88))
                                )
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
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
    }
}

/// Raycast-inspired 2-card visual Avatar Style picker (`Characters` vs `Globs`) using ONE unified
/// `TactileButtonFace` lifted vs flat depth (zero red borders, zero checkmarks, zero card-in-card).
struct AvatarStylePickerRow: View {
    @ObservedObject private var styleStore = AvatarStyleStore.shared
    var overrideSelection: AvatarStylePreference? = nil

    private var activeStyle: AvatarStylePreference {
        overrideSelection ?? styleStore.style
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Agent avatars")
                    .font(T.headline)
                    .foregroundStyle(P.ink)
                Text("Choose how AI teammates appear across xdive.")
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
            }

            HStack(spacing: Theme.Space.s12) {
                AvatarStyleOptionCard(
                    style: .notion,
                    selected: activeStyle == .notion
                ) {
                    withAnimation(Theme.Motion.snappy) {
                        styleStore.style = .notion
                    }
                }

                AvatarStyleOptionCard(
                    style: .globs,
                    selected: activeStyle == .globs
                ) {
                    withAnimation(Theme.Motion.snappy) {
                        styleStore.style = .globs
                    }
                }
            }
        }
        .padding(.vertical, Theme.Space.s4)
    }
}

private struct AvatarStyleOptionCard: View {
    let style: AvatarStylePreference
    let selected: Bool
    let action: () -> Void

    @ViewState private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: Theme.Space.s8) {
                previewTrio
                    .frame(height: 54)
                    .frame(maxWidth: .infinity)

                VStack(spacing: 2) {
                    Text(style.title)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? P.ink : P.ink2)
                    Text(style.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(P.ink3)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Theme.Space.s12)
            .padding(.vertical, Theme.Space.s12)
            .frame(maxWidth: .infinity)
            .glassControlFace(elevated: selected, hovered: hovered, cornerRadius: Theme.Radius.card)
        }
        .buttonStyle(TactilePressStyle())
        .onHover { hovered = $0 }
        .accessibilityLabel("\(style.title): \(style.subtitle)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var previewTrio: some View {
        switch style {
        case .notion:
            HStack(alignment: .bottom, spacing: 8) {
                LivingActorAvatar(
                    actorId: "Ada",
                    size: 32,
                    speaking: false,
                    showCornerBadge: false,
                    lookOverride: CGPoint(x: 0.35, y: -0.05),
                    styleOverride: .notion
                )
                LivingActorAvatar(
                    actorId: "Neon",
                    size: 42,
                    speaking: true,
                    speechLevel: 0.65,
                    showCornerBadge: false,
                    lookOverride: CGPoint(x: 0.0, y: -0.06),
                    mouthOverride: 0.48,
                    styleOverride: .notion
                )
                LivingActorAvatar(
                    actorId: "Theo",
                    size: 32,
                    speaking: false,
                    showCornerBadge: false,
                    lookOverride: CGPoint(x: -0.35, y: -0.05),
                    styleOverride: .notion
                )
            }
        case .globs:
            HStack(alignment: .bottom, spacing: 6) {
                GlobsAvatarView(
                    actorId: "Peak",
                    kindOverride: .peak,
                    emotion: .neutral,
                    size: 34,
                    speaking: false,
                    circularFrame: false,
                    lookOverride: CGPoint(x: 0.42, y: -0.06)
                )
                GlobsAvatarView(
                    actorId: "Nimbus",
                    kindOverride: .nimbus,
                    emotion: .happy,
                    size: 44,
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
                    size: 34,
                    speaking: false,
                    circularFrame: false,
                    lookOverride: CGPoint(x: -0.42, y: -0.06)
                )
            }
        }
    }
}
